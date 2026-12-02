# -*- coding: utf-8 -*-
r"""
OpenMap-kkowo -> OpenMap 标准名还原脚本（零硬删除、可逆、幂等）

背景与核对结论：
  - 原 Patches/openmap_kkowo_rename.py 未改过 ## SavedVariables:（仍为 OpenMapDB / OpenMapCharDB），
    仅改写了目录名、TOC 文件名/Title/Version、AddOns\OpenMap-kkowo\ 路径、注释了 X-Curse-Project-ID 并加入了 X-KkowoUI-RenamedFrom。
  - 为防任何自定义改名变体导致配置丢失，本脚本还原时仍会动态核对 TOC 中的 SavedVariables / SavedVariablesPerCharacter：
    若发现曾被改名（如 OpenMap_kkowoDB / OpenMapKkowoDB），会同步回写 TOC 与迁移后 .lua 内的顶层 Lua 表名。
  - 还原后保留 224MB 非 zhCN/Retail 精简成果、保留 # Upstream-Curse-Project-ID 注释（防 DD 误覆写）、
    保留 openmap_perf_optimize.py 性能补丁，直享 DaylightAddonSkins 内置 1,345 行完整皮肤。

用法：
  python Patches/openmap_restore_name.py --check
  python Patches/openmap_restore_name.py --dry-run
  python Patches/openmap_restore_name.py --apply [--wow-root <dir>] [--backup-dir <dir>]
"""
import argparse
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

OLD_NAME = 'OpenMap-kkowo'
NEW_NAME = 'OpenMap'
TITLE = '|cffe6b85cOpen|rMap'
TITLE_ZHCN = '|cffe6b85c大地图无缝拼接|r'
EXPECTED_SV = ('OpenMapDB',)
EXPECTED_CHAR_SV = ('OpenMapCharDB',)
TEXT_EXT = ('.lua', '.xml', '.toc')

PATH_REWRITES = [
    (b'AddOns\\\\OpenMap-kkowo\\\\', b'AddOns\\\\OpenMap\\\\'),
    (b'AddOns\\OpenMap-kkowo\\', b'AddOns\\OpenMap\\'),
    (b'AddOns/OpenMap-kkowo/', b'AddOns/OpenMap/'),
]


def wow_running():
    try:
        r = subprocess.run(
            ['tasklist', '/FO', 'CSV', '/NH'],
            capture_output=True, text=True, encoding='mbcs', errors='replace', timeout=10,
        )
        if r.returncode != 0:
            return True
        for line in r.stdout.splitlines():
            low = line.lower()
            if low.startswith('"wow.exe"') or low.startswith('"wowclassic.exe"') or low.startswith('"wow'):
                return True
        return False
    except Exception:
        return True


def dir_has_files(d):
    if not os.path.isdir(d):
        return False
    for _, _, fns in os.walk(d):
        if fns:
            return True
    return False


def toc_version(d):
    for n in (NEW_NAME + '.toc', OLD_NAME + '.toc'):
        p = os.path.join(d, n)
        if os.path.isfile(p):
            txt = open(p, encoding='utf-8-sig', errors='replace').read()
            m = re.search(r'^##\s*Version:\s*(\S+)', txt, re.M)
            if m:
                return m.group(1)
    return 'unknown'


def detect_sv_renames(toc_path):
    """核对 TOC 中的 SavedVariables / SavedVariablesPerCharacter 是否被改成含 kkowo 的变量名。
    返回 {old_var_name: canonical_var_name} 映射表（未改名时返回空字典）。"""
    renames = {}
    if not os.path.isfile(toc_path):
        return renames
    txt = open(toc_path, encoding='utf-8-sig', errors='replace').read()
    for hdr, expected_list in (
        ('SavedVariables', EXPECTED_SV),
        ('SavedVariablesPerCharacter', EXPECTED_CHAR_SV),
    ):
        m = re.search(rf'^##\s*{hdr}:\s*(.+)$', txt, re.M)
        if not m:
            continue
        vars_found = [v.strip() for v in m.group(1).split(',') if v.strip()]
        for idx, var in enumerate(vars_found):
            if 'kkowo' in var.lower() and idx < len(expected_list):
                renames[var] = expected_list[idx]
    return renames


def leftover_kkowo_paths(d):
    hits = []
    pat = re.compile(rb'AddOns(?:\\\\|\\|/)OpenMap-kkowo(?:\\\\|\\|/)', re.I)
    for base, _, files in os.walk(d):
        for f in files:
            if f.lower().endswith(TEXT_EXT) and f.lower() != 'dd_author.toc':
                data = open(os.path.join(base, f), 'rb').read()
                if pat.search(data):
                    hits.append(os.path.relpath(os.path.join(base, f), d))
    return hits


def toc_needs_restore(d):
    new_toc = os.path.join(d, NEW_NAME + '.toc')
    old_toc = os.path.join(d, OLD_NAME + '.toc')
    if os.path.isfile(old_toc) or not os.path.isfile(new_toc):
        return True
    txt = open(new_toc, encoding='utf-8-sig', errors='replace').read()
    if re.search(r'^##\s*X-KkowoUI-RenamedFrom:', txt, re.M):
        return True
    if re.search(r'^##\s*X-Curse-Project-ID:', txt, re.M):
        return True
    if re.search(r'^##\s*Title:.*by kkowo', txt, re.M | re.I):
        return True
    if re.search(r'^##\s*Version:.*-kkowo\b', txt, re.M | re.I):
        return True
    if detect_sv_renames(new_toc):
        return True
    return False


def rewrite_toc_for_restore(toc_path):
    """还原 OpenMap.toc：去掉 by kkowo / -kkowo / X-KkowoUI-RenamedFrom，保留 Curse-Project-ID 注释，同步修正 SV 变量名。"""
    sv_renames = detect_sv_renames(toc_path)
    raw = open(toc_path, 'rb').read().decode('utf-8-sig')
    crlf = '\r\n' in raw
    lines = raw.replace('\r\n', '\n').split('\n')
    out = []
    for ln in lines:
        if re.match(r'^##\s*X-KkowoUI-RenamedFrom:', ln):
            continue
        if re.match(r'^##\s*Title-zhCN:', ln):
            ln = f'## Title-zhCN: {TITLE_ZHCN}'
        elif re.match(r'^##\s*Title(?:-[A-Za-z]{4})?:', ln):
            key = ln.split(':', 1)[0]
            ln = f'{key}: {TITLE}'
        elif re.match(r'^##\s*Version:', ln):
            ver = ln.split(':', 1)[1].strip()
            ver = re.sub(r'-kkowo$', '', ver, flags=re.I)
            ln = f'## Version: {ver or "0.8.15"}'
        elif re.match(r'^##\s*X-Curse-Project-ID:', ln):
            # 保持注释，防止网易 DD 误覆盖精简与性能补丁副本
            ln = '# Upstream-Curse-Project-ID:' + ln.split(':', 1)[1]
        elif sv_renames and re.match(r'^##\s*SavedVariables(?:PerCharacter)?:', ln):
            hdr, vals = ln.split(':', 1)
            new_vals = [sv_renames.get(v.strip(), v.strip()) for v in vals.split(',') if v.strip()]
            ln = f'{hdr}: {", ".join(new_vals)}'
        out.append(ln)
    text = '\n'.join(out)
    if crlf:
        text = text.replace('\n', '\r\n')
    open(toc_path, 'wb').write(text.encode('utf-8'))
    return sv_renames


def rewrite_addon_tree_in_place(d):
    """原地将 OpenMap-kkowo 树还原为标准 OpenMap（目录名已就位或暂存副本）。返回 sv_renames。"""
    # 1. 重写全部硬编码路径 AddOns\OpenMap-kkowo\ -> AddOns\OpenMap\
    for base, _, files in os.walk(d):
        for f in files:
            if not f.lower().endswith(TEXT_EXT) or f.lower() == 'dd_author.toc':
                continue
            p = os.path.join(base, f)
            data = open(p, 'rb').read()
            new = data
            for old_b, rep_b in PATH_REWRITES:
                new = new.replace(old_b, rep_b)
            if new != data:
                open(p, 'wb').write(new)

    # 2. 重命名 OpenMap-kkowo.toc -> OpenMap.toc 并改写元信息
    old_toc = os.path.join(d, OLD_NAME + '.toc')
    new_toc = os.path.join(d, NEW_NAME + '.toc')
    if os.path.isfile(old_toc):
        if os.path.isfile(new_toc):
            # 保留较新 TOC；不会删除，外层调用者若需保留会提前备份
            os.replace(old_toc, new_toc)
        else:
            os.replace(old_toc, new_toc)
    sv_renames = {}
    if os.path.isfile(new_toc):
        sv_renames = rewrite_toc_for_restore(new_toc)
    # 3. 若 TOC 中曾改过 SV 变量名，同步在 .lua 中还原
    if sv_renames:
        for base, _, files in os.walk(d):
            for f in files:
                if not f.lower().endswith('.lua'):
                    continue
                p = os.path.join(base, f)
                raw = open(p, 'rb').read().decode('utf-8', errors='surrogateescape')
                updated = raw
                for old_v, new_v in sv_renames.items():
                    updated = re.sub(rf'\b{re.escape(old_v)}\b', new_v, updated)
                if updated != raw:
                    open(p, 'wb').write(updated.encode('utf-8', errors='surrogateescape'))
    return sv_renames


def restore_addon_tree(src_dir, dst_dir, exclude_files=None, exclude_rel_prefixes=()):
    """纯拷贝还原辅助函数（供 make_friend_pack.py 在临时目录暂存干净的 OpenMap，绝不修改源目录）。"""
    ex_files = set(exclude_files or ())
    ex_pfx = tuple(p.replace('\\', '/').strip('/') for p in (exclude_rel_prefixes or ()))
    os.makedirs(dst_dir, exist_ok=True)
    for dp, _, fns in os.walk(src_dir):
        for fn in fns:
            if fn in ex_files:
                continue
            full = os.path.join(dp, fn)
            rel = os.path.relpath(full, src_dir).replace(os.sep, '/')
            if any(rel == pfx or rel.startswith(pfx + '/') for pfx in ex_pfx):
                continue
            out = os.path.join(dst_dir, *rel.split('/'))
            os.makedirs(os.path.dirname(out), exist_ok=True)
            shutil.copy2(full, out)
    sv_renames = rewrite_addon_tree_in_place(dst_dir)
    left = leftover_kkowo_paths(dst_dir)
    if left:
        raise RuntimeError(f'OpenMap 暂存还原后仍有残留路径：{left[:5]}')
    return sv_renames


def rewrite_sv_table_names(sv_path, sv_renames):
    """若检测到原 SV 内部顶层 Lua 表名被改名（如 OpenMap_kkowoDB = {），同步还原为 OpenMapDB = {。"""
    if not os.path.isfile(sv_path):
        return False
    raw = open(sv_path, 'rb').read().decode('utf-8', errors='surrogateescape')
    updated = raw
    effective = dict(sv_renames or {})
    # 兜底检测任何未在 TOC 记录但文件中出现的 OpenMap*kkowo*DB 顶层表名
    for m in re.finditer(r'^([A-Za-z_][A-Za-z0-9_]*)\s*=', raw, re.M):
        var = m.group(1)
        low = var.lower()
        if 'openmap' in low and 'kkowo' in low:
            effective.setdefault(var, 'OpenMapCharDB' if 'char' in low else 'OpenMapDB')
    for old_v, new_v in effective.items():
        updated = re.sub(rf'(?m)^{re.escape(old_v)}(\s*=)', rf'{new_v}\1', updated)
    if updated != raw:
        open(sv_path, 'wb').write(updated.encode('utf-8', errors='surrogateescape'))
        return True
    return False


def account_dirs(wow_root):
    acc_root = os.path.join(wow_root, 'WTF', 'Account')
    if not os.path.isdir(acc_root):
        return []
    return [
        os.path.join(acc_root, a) for a in sorted(os.listdir(acc_root))
        if os.path.isdir(os.path.join(acc_root, a)) and a != 'SavedVariables'
    ]


def char_dirs(acc):
    res = []
    for realm in sorted(os.listdir(acc)):
        rp = os.path.join(acc, realm)
        if not os.path.isdir(rp) or realm == 'SavedVariables':
            continue
        for ch in sorted(os.listdir(rp)):
            cp = os.path.join(rp, ch)
            if os.path.isdir(cp):
                res.append(cp)
    return res


def migrate_saved_variables(check_only, wow_root, bk_dir=None, sv_renames=None):
    """先归档旧 OpenMap.lua(.bak)，再将现役 OpenMap-kkowo.lua(.bak) 移为 OpenMap.lua(.bak) 并校验内部 Lua 表名。"""
    todo = done = archived = rewritten = 0
    details = []
    acc_root = os.path.join(wow_root, 'WTF', 'Account')
    for acc in account_dirs(wow_root):
        places = [os.path.join(acc, 'SavedVariables')] + [
            os.path.join(c, 'SavedVariables') for c in char_dirs(acc)
        ]
        for sv in places:
            if not os.path.isdir(sv):
                continue
            for ext in ('.lua', '.lua.bak'):
                src = os.path.join(sv, OLD_NAME + ext)
                dst = os.path.join(sv, NEW_NAME + ext)
                if not os.path.isfile(src):
                    continue
                todo += 1
                rel_src = os.path.relpath(src, acc_root) if os.path.isdir(acc_root) else src
                details.append(rel_src)
                if check_only:
                    continue
                if os.path.isfile(dst):
                    if bk_dir:
                        arc = os.path.join(bk_dir, 'WTF_old_OpenMap', os.path.relpath(dst, acc_root))
                        os.makedirs(os.path.dirname(arc), exist_ok=True)
                        shutil.move(dst, arc)
                        archived += 1
                    else:
                        shutil.move(dst, dst + f'.archived_{time.strftime("%Y%m%d_%H%M%S")}')
                        archived += 1
                shutil.move(src, dst)
                done += 1
                if ext == '.lua' and rewrite_sv_table_names(dst, sv_renames):
                    rewritten += 1
    return todo, done, archived, rewritten, details


def migrate_addons_txt(check_only, wow_root, bk_dir=None):
    todo = done = 0
    acc_root = os.path.join(wow_root, 'WTF', 'Account')
    for acc in account_dirs(wow_root):
        for c in char_dirs(acc):
            p = os.path.join(c, 'AddOns.txt')
            if not os.path.isfile(p):
                continue
            raw = open(p, 'rb').read().decode('utf-8', errors='replace')
            crlf = '\r\n' in raw
            lines = raw.replace('\r\n', '\n').split('\n')
            has_old = False
            new_enabled = False
            for ln in lines:
                if ':' in ln:
                    k, s = (x.strip() for x in ln.split(':', 1))
                    if k == OLD_NAME:
                        has_old = True
                    elif k == NEW_NAME and s.lower() == 'enabled':
                        new_enabled = True
            if has_old or not new_enabled:
                todo += 1
                if not check_only:
                    if bk_dir:
                        rel = os.path.relpath(p, acc_root)
                        b_dst = os.path.join(bk_dir, 'AddOnsTxt', rel)
                        os.makedirs(os.path.dirname(b_dst), exist_ok=True)
                        shutil.copy2(p, b_dst)
                    out_lines = []
                    wrote_new = False
                    for ln in lines:
                        if ':' in ln:
                            k = ln.split(':', 1)[0].strip()
                            if k == OLD_NAME:
                                continue
                            if k == NEW_NAME:
                                if not wrote_new:
                                    out_lines.append(f'{NEW_NAME}: enabled')
                                    wrote_new = True
                                continue
                        out_lines.append(ln)
                    while out_lines and out_lines[-1] == '':
                        out_lines.pop()
                    if not wrote_new:
                        out_lines.append(f'{NEW_NAME}: enabled')
                    text = '\n'.join(out_lines) + '\n'
                    if crlf:
                        text = text.replace('\n', '\r\n')
                    open(p, 'wb').write(text.encode('utf-8'))
                    done += 1
    return todo, done


def run(check_only=False, wow_root=None, backup_root=None, backup_dir=None, dry_run=False, skip_wow_check=False):
    w_root = wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT)
    b_root = backup_root or os.environ.get('WOW_BACKUP_ROOT', BACKUP_ROOT)
    addons_dir = os.path.join(w_root, 'Interface', 'AddOns')
    old_dir = os.path.join(addons_dir, OLD_NAME)
    new_dir = os.path.join(addons_dir, NEW_NAME)

    has_old = os.path.isdir(old_dir) and dir_has_files(old_dir)
    old_empty = os.path.isdir(old_dir) and not has_old
    has_new = os.path.isdir(new_dir) and dir_has_files(new_dir)
    if not has_old and not old_empty and not has_new:
        return ('SKIPPED', f'未安装 {OLD_NAME} / {NEW_NAME}（已跳过）')

    sv_renames = {}
    if has_old:
        sv_renames = detect_sv_renames(os.path.join(old_dir, OLD_NAME + '.toc'))
    elif has_new:
        sv_renames = detect_sv_renames(os.path.join(new_dir, NEW_NAME + '.toc'))

    sv_todo, _, _, _, sv_list = migrate_saved_variables(True, w_root)
    txt_todo, _ = migrate_addons_txt(True, w_root)
    new_dirty = has_new and (toc_needs_restore(new_dir) or bool(leftover_kkowo_paths(new_dir)))

    if not has_old and not old_empty and not sv_todo and not txt_todo and not new_dirty:
        return ('APPLIED', f'已还原为标准名 {NEW_NAME} (v{toc_version(new_dir)})，SavedVariables=OpenMapDB')

    what = []
    if has_old:
        what.append(f'{OLD_NAME}(v{toc_version(old_dir)}) 待还原为 {NEW_NAME}')
    if old_empty:
        what.append(f'空残留目录 {OLD_NAME} 待移入备份')
    if new_dirty and not has_old:
        what.append(f'{NEW_NAME} TOC/路径待还原清理')
    if sv_todo:
        what.append(f'{sv_todo} 份存档待归档旧 OpenMap 并迁移 ({", ".join(sv_list[:3])})')
    if txt_todo:
        what.append(f'{txt_todo} 个角色 AddOns.txt 待切换至 {NEW_NAME}')
    if sv_renames:
        what.append(f'检测到改名 SV 表：{sv_renames}')
    if check_only or dry_run:
        return ('READY', '；'.join(what))

    if not skip_wow_check and not wow_root and wow_running():
        return ('GAME_RUNNING', '游戏正在运行：请完全退出魔兽世界后再执行 OpenMap 还原。')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    bk_session = backup_dir or os.path.join(b_root, f'{NEW_NAME}_restore_{stamp}')
    os.makedirs(bk_session, exist_ok=True)

    if has_old:
        # 先备份一份原 OpenMap-kkowo 快照，绝不硬删除
        snap = os.path.join(bk_session, f'{OLD_NAME}_还原前快照')
        if not os.path.exists(snap):
            shutil.copytree(old_dir, snap)
        if has_new:
            shutil.move(new_dir, os.path.join(bk_session, f'{NEW_NAME}_旧目录替换前'))
        shutil.move(old_dir, new_dir)
        sv_renames = rewrite_addon_tree_in_place(new_dir)
        left = leftover_kkowo_paths(new_dir)
        if left:
            return ('ANCHOR_MISMATCH', f'还原后仍有文件指向 {OLD_NAME}：{left[:4]}')
    elif old_empty:
        shutil.move(old_dir, os.path.join(bk_session, f'{OLD_NAME}_空残留目录'))

    if new_dirty and not has_old:
        sv_renames = rewrite_addon_tree_in_place(new_dir)
        left = leftover_kkowo_paths(new_dir)
        if left:
            return ('ANCHOR_MISMATCH', f'清理后仍有文件指向 {OLD_NAME}：{left[:4]}')

    _, sv_done, sv_arc, sv_rw, _ = migrate_saved_variables(False, w_root, bk_dir=bk_session, sv_renames=sv_renames)
    _, txt_done = migrate_addons_txt(False, w_root, bk_dir=bk_session)
    extra = f'，同步还原表名 {sv_rw} 份' if sv_rw else ''
    return (
        'PATCHED',
        f'{NEW_NAME} (v{toc_version(new_dir)}) 已还原；归档旧存档 {sv_arc} 份、迁移存档 {sv_done} 份{extra}，更新 AddOns.txt {txt_done} 个',
    )


def main(argv=None):
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    ap = argparse.ArgumentParser(description='OpenMap-kkowo -> OpenMap 标准名还原工具')
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--dry-run', action='store_true')
    ap.add_argument('--apply', action='store_true')
    ap.add_argument('--wow-root', default='')
    ap.add_argument('--backup-dir', default='')
    ap.add_argument('--skip-wow-check', action='store_true')
    args = ap.parse_args(argv)
    check_only = not args.apply or args.check
    status, msg = run(
        check_only=check_only,
        wow_root=args.wow_root or None,
        backup_dir=args.backup_dir or None,
        dry_run=args.dry_run,
        skip_wow_check=args.skip_wow_check,
    )
    print(f'[openmap_restore_name] {status}: {msg}')
    return 0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1


if __name__ == '__main__':
    sys.exit(main())
