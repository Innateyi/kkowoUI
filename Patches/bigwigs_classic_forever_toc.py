# -*- coding: utf-8 -*-
"""
补丁：为 BigWigs_Classic (v12.1.3+) 补回 WoW Forever (Interface 16001 / camelot) 兼容声明。

背景：
  BigWigs_Classic v12.1.3 将多 TOC 合并为单一 BigWigs_Classic.toc 后，
  遗漏了 16001 接口号与 camelot 游戏类型（v12.1.2 的 BigWigs_Classic_Mainline.toc 原有 16001
  且开放 MC 409 / BWL 469 / AQ20 509 / AQ40 531 团本模块），导致客户端完全不加载 BigWigs_Classic。
  本补丁仅作用于部署副本或打包暂存副本（绝不修改 Upstream/downloads/*.zip 原始包），
  自动备份原 TOC 到 backups\\BigWigs_Classic_<版本>_原版\\，可逆且幂等；
  若上游后续新版已原生加入 16001 + camelot，则自动识别为 APPLIED 并零改动放行。

用法：
  python -I Patches/bigwigs_classic_forever_toc.py --check [--addons-dir <AddOns目录>]
  python -I Patches/bigwigs_classic_forever_toc.py --apply [--addons-dir <AddOns目录>]
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
MARK = '# [kkowo-bigwigs-classic-forever v1]'


def wow_running():
    try:
        r = subprocess.run(
            ['tasklist', '/FO', 'CSV', '/NH'],
            capture_output=True, text=True, encoding='mbcs', errors='replace', timeout=10,
        )
        if r.returncode != 0:
            return True
        return any(line.lower().startswith('"wow') for line in r.stdout.splitlines())
    except Exception:
        return True


def read_text(path):
    raw_bytes = open(path, 'rb').read()
    has_bom = raw_bytes.startswith(b'\xef\xbb\xbf')
    raw = raw_bytes.decode('utf-8-sig')
    return raw.replace('\r\n', '\n'), '\r\n' in raw, has_bom


def write_text(path, text, crlf, has_bom):
    out = text.replace('\n', '\r\n') if crlf else text
    data = out.encode('utf-8')
    if has_bom:
        data = b'\xef\xbb\xbf' + data
    open(path, 'wb').write(data)


def get_version(toc_text):
    m = re.search(r'^##\s*Version:\s*(\S+)', toc_text, re.M)
    return m.group(1).lstrip('v') if m else 'unknown'


def _has_token(csv_text, token):
    return any(p.strip().lower() == token.lower() for p in csv_text.split(','))


def _check_native_forever(text):
    m_if = re.search(r'^##\s*Interface:\s*(.+)$', text, re.M)
    if not m_if or not _has_token(m_if.group(1), '16001'):
        return False
    m_allow = re.search(r'^##\s*AllowLoadGameType:\s*(.+)$', text, re.M)
    if m_allow and not _has_token(m_allow.group(1), 'camelot'):
        return False
    # 校验至少存在一条对 camelot（或无 gameType 限制）生效的 LoadOn-InstanceId
    inst_lines = re.findall(r'^##\s*X-BigWigs-LoadOn-InstanceId:\s*(.+)$', text, re.M)
    if inst_lines:
        ok_inst = False
        for ln in inst_lines:
            m_tag = re.search(r'\[AllowLoadGameType\s+([^\]]+)\]', ln)
            if not m_tag or _has_token(m_tag.group(1), 'camelot'):
                ok_inst = True
                break
        if not ok_inst:
            return False
    return True


def transform_toc(text):
    """对 BigWigs_Classic.toc 应用 Forever 16001 / camelot 补丁，返回 (new_text, error_or_None)。"""
    out = text

    # 1) ## Interface: 补入 16001
    def _add_iface(m):
        prefix, vals = m.group(1), m.group(2).strip()
        if _has_token(vals, '16001'):
            return m.group(0)
        if re.search(r'\b11509\b', vals):
            vals = re.sub(r'(\b11509\b)', r'\1, 16001', vals, count=1)
        else:
            vals = vals + ', 16001'
        return f'{prefix}{vals}'

    out, n_if = re.subn(r'^(##\s*Interface:\s*)(.+)$', _add_iface, out, count=1, flags=re.M)
    if n_if != 1:
        return None, '缺少 ## Interface: 行'

    # 2) ## AllowLoadGameType: 补入 camelot（并追加补丁标记）
    def _add_allow(m):
        prefix, vals = m.group(1), m.group(2).strip()
        if not _has_token(vals, 'camelot'):
            vals = vals + ', camelot'
        return f'{prefix}{vals}\n{MARK}'

    out, n_allow = re.subn(r'^(##\s*AllowLoadGameType:\s*)(.+)$', _add_allow, out, count=1, flags=re.M)
    if n_allow == 0:
        # 若上游取消了 AllowLoadGameType 行，只在 Interface 后加标记即可
        out = re.sub(r'^(##\s*Interface:\s*.+)$', r'\1\n' + MARK, out, count=1, flags=re.M)

    # 3) ## X-BigWigs-LoadOn-InstanceId: 为 409, 469, 509, 531 (standard) 行追加 camelot
    def _add_inst_camelot(m):
        before, tags, after = m.group(1), m.group(2).strip(), m.group(3)
        if _has_token(tags, 'camelot'):
            return m.group(0)
        return f'{before}{tags}, camelot{after}'

    out, n_inst = re.subn(
        r'^(##\s*X-BigWigs-LoadOn-InstanceId:\s*409,\s*469,\s*509,\s*531\s*\[AllowLoadGameType\s+)([^\]]+)(\])$',
        _add_inst_camelot,
        out,
        count=1,
        flags=re.M,
    )
    if n_inst == 0:
        # 校验是否已存在对 camelot 开放的 LoadOn-InstanceId
        if not _check_native_forever(out):
            return None, '未匹配到 X-BigWigs-LoadOn-InstanceId (409, 469, 509, 531) 锚点'

    if not _check_native_forever(out):
        return None, '转换后校验未通过（缺少 16001 或 camelot 声明）'
    return out, None


def run(addon_dir=None, addons_dir=None, check_only=False, wow_root=None, backup_root=None):
    if addon_dir is None:
        if addons_dir is None:
            base = wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT)
            addons_dir = os.path.join(base, 'Interface', 'AddOns')
        addon_dir = os.path.join(addons_dir, 'BigWigs_Classic')
    if not os.path.isdir(addon_dir):
        return ('SKIPPED', f'未安装 BigWigs_Classic（跳过）: {addon_dir}')

    toc_path = os.path.join(addon_dir, 'BigWigs_Classic.toc')
    if not os.path.isfile(toc_path):
        # 兼容旧版多 TOC（如 BigWigs_Classic_Mainline.toc 原生含 16001）
        legacy = os.path.join(addon_dir, 'BigWigs_Classic_Mainline.toc')
        if os.path.isfile(legacy):
            txt, _, _ = read_text(legacy)
            ver = get_version(txt)
            if _check_native_forever(txt):
                return ('APPLIED', f'旧版多 TOC 已支持 Forever 16001 (v{ver})')
        return ('MISSING', f'缺少 BigWigs_Classic.toc: {addon_dir}')

    text, crlf, has_bom = read_text(toc_path)
    ver = get_version(text)
    if _check_native_forever(text):
        tag = f'{MARK} ' if MARK in text else '上游已原生支持 Forever 16001 '
        return ('APPLIED', f'{tag}(BigWigs_Classic v{ver})')

    new_text, err = transform_toc(text)
    if err:
        return ('ANCHOR_MISMATCH', f'BigWigs_Classic.toc 锚点失配 (v{ver}): {err}')

    if check_only:
        return ('READY', f'可安全补回 Forever 16001/camelot 声明 (BigWigs_Classic v{ver})')

    broot = backup_root or BACKUP_ROOT
    safe_ver = re.sub(r'[<>:"/\\|?*]', '_', ver)
    bdir = os.path.join(broot, f'BigWigs_Classic_{safe_ver}_原版')
    os.makedirs(bdir, exist_ok=True)
    orig_dst = os.path.join(bdir, 'BigWigs_Classic.toc')
    if not os.path.exists(orig_dst) and MARK not in text:
        shutil.copy2(toc_path, orig_dst)
    else:
        snap = os.path.join(broot, f'BigWigs_Classic_{safe_ver}_补丁前_{time.strftime("%Y%m%d_%H%M%S")}')
        os.makedirs(snap, exist_ok=True)
        shutil.copy2(toc_path, os.path.join(snap, 'BigWigs_Classic.toc'))

    write_text(toc_path, new_text, crlf, has_bom)
    return ('PATCHED', f'已补回 Forever 16001/camelot 声明 (BigWigs_Classic v{ver})')


def main(argv=None):
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    argv = list(sys.argv[1:] if argv is None else argv)
    apply_mode = '--apply' in argv
    check_only = not apply_mode
    addons_dir = None
    addon_dir = None
    i = 0
    while i < len(argv):
        if argv[i] == '--addons-dir' and i + 1 < len(argv):
            addons_dir = argv[i + 1]
            i += 2
        elif argv[i] == '--addon-dir' and i + 1 < len(argv):
            addon_dir = argv[i + 1]
            i += 2
        else:
            i += 1
    if apply_mode and addons_dir is None and addon_dir is None and wow_running():
        print('[bigwigs_classic_forever_toc] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁。')
        return 2
    status, msg = run(addon_dir=addon_dir, addons_dir=addons_dir, check_only=check_only)
    print(f'[bigwigs_classic_forever_toc] {status}: {msg}')
    return 0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1


if __name__ == '__main__':
    sys.exit(main())
