# -*- coding: utf-8 -*-
"""
OpenMap 标准化重建为 OpenMap-kkowo（1A 连字符统一规范，界面显示为 OpenMap by kkowo）

为什么：
  1. 脱离网易 DD / CurseForge 自动覆盖，保护本地深层性能补丁（openmap_perf_optimize.py v2）。
  2. 精简正式服与非 zhCN 预烘焙 MapZones（deDE/ptBR/ruRU 共约 224MB）与 9 份非简体中文翻译文件，
     全部移入 backups 归档（绝不删除）。

做什么（--apply，必须先退出游戏）：
  1. 若存在原名 OpenMap 目录（或未完成改写的 OpenMap-kkowo 目录）：
     - 归档移除 dd_author.toc / addon_version.txt / OpenMap_Mainline.toc、Data/Retail、
       Media/Textures/Retail、Media/Textures/Forever/MapZones/{deDE,ptBR,ruRU}、非 zhCN Locales/*.lua；
     - 重命名 TOC 为 OpenMap-kkowo.toc，更新 ## Title 为 |cffe6b85cOpen|rMap by kkowo，
       修正 @project-version@ 占位版本为 0.8.15-kkowo（或追加 -kkowo），注释 ## X-Curse-Project-ID，
       添加 ## X-KkowoUI-RenamedFrom: OpenMap，移除已归档的非 zhCN Locale 行；
     - 重写全部硬编码 Interface\\AddOns\\OpenMap\\ 路径为 Interface\\AddOns\\OpenMap-kkowo\\；
     - 修正 Map/Combat.lua 中 addon ~= "OpenMap" 为兼容 ns.name（保留 _G.OpenMap / _G.OpenMapAPI / 通讯前缀）；
     - 校验 0 残留硬编码路径后切换生效，原目录整夹移入 backups。
  2. 存档：账号级与角色级 SavedVariables 下的 OpenMap.lua 复制为 OpenMap-kkowo.lua（目标已存在不动）。
  3. 各角色 AddOns.txt：先备份，再照抄启用状态写入 OpenMap-kkowo 并停用 OpenMap。

支持 --check 只读检测（apply_patches.py 统一调用 run(check_only=...)）。
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
OLD_NAME = 'OpenMap'
NEW_NAME = 'OpenMap-kkowo'
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
TITLE = '|cffe6b85cOpen|rMap by kkowo'
TITLE_ZHCN = '|cffe6b85c大地图无缝拼接|r（kkowoUI 版）'
FALLBACK_VER = '0.8.15-kkowo'
MARK = 'X-KkowoUI-RenamedFrom'
DD_META_FILES = ('dd_author.toc', 'addon_version.txt')
EXCLUDE_TOCS = ('OpenMap_Mainline.toc',)
EXCLUDE_REL_DIRS = (
    os.path.join('Data', 'Retail'),
    os.path.join('Media', 'Textures', 'Retail'),
    os.path.join('Media', 'Textures', 'Forever', 'MapZones', 'deDE'),
    os.path.join('Media', 'Textures', 'Forever', 'MapZones', 'ptBR'),
    os.path.join('Media', 'Textures', 'Forever', 'MapZones', 'ruRU'),
)
EXCLUDE_LOCALES = (
    'deDE.lua', 'esES.lua', 'esMX.lua', 'frFR.lua',
    'itIT.lua', 'koKR.lua', 'ptBR.lua', 'ruRU.lua', 'zhTW.lua',
)
TEXT_EXT = ('.lua', '.xml', '.toc')

PATH_FIXES = [
    (b'AddOns\\\\OpenMap\\\\', b'AddOns\\\\OpenMap-kkowo\\\\'),
    (b'AddOns\\OpenMap\\', b'AddOns\\OpenMap-kkowo\\'),
    (b'AddOns/OpenMap/', b'AddOns/OpenMap-kkowo/'),
]

COMBAT_OLD = 'if said or addon ~= "OpenMap" or not map or not InPvP() then return end'
COMBAT_NEW = 'if said or (addon ~= ns.name and addon ~= "OpenMap") or not map or not InPvP() then return end'


def wow_running():
    try:
        r = subprocess.run(
            ['tasklist', '/FI', 'IMAGENAME eq Wow.exe'],
            capture_output=True, text=True, encoding='mbcs', errors='replace', timeout=10,
        )
        if r.returncode != 0:
            return True
        return 'Wow.exe' in r.stdout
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
    for n in sorted(os.listdir(d)):
        if n.lower().endswith('.toc') and n.lower() != 'dd_author.toc':
            txt = open(os.path.join(d, n), encoding='utf-8', errors='replace').read()
            m = re.search(r'^## Version:\s*(\S+)', txt, re.M)
            if m:
                return m.group(1)
    return 'unknown'


def leftover_paths(d):
    hits = []
    pat = re.compile(rb'AddOns(?:\\\\|\\|/)OpenMap(?:\\\\|\\|/)', re.I)
    for base, _, files in os.walk(d):
        for f in files:
            if f.lower().endswith(TEXT_EXT) and f.lower() != 'dd_author.toc':
                data = open(os.path.join(base, f), 'rb').read()
                if pat.search(data):
                    hits.append(os.path.relpath(os.path.join(base, f), d))
    return hits


def has_bloat(d):
    found = []
    for fn in DD_META_FILES + EXCLUDE_TOCS:
        if os.path.exists(os.path.join(d, fn)):
            found.append(fn)
    for rel in EXCLUDE_REL_DIRS:
        if os.path.exists(os.path.join(d, rel)):
            found.append(rel.replace('\\', '/'))
    loc_dir = os.path.join(d, 'Locales')
    if os.path.isdir(loc_dir):
        for fn in EXCLUDE_LOCALES:
            if os.path.exists(os.path.join(loc_dir, fn)):
                found.append('Locales/' + fn)
    return found


def combat_needs_fix(d):
    p = os.path.join(d, 'Map', 'Combat.lua')
    if not os.path.isfile(p):
        return False
    txt = open(p, encoding='utf-8', errors='replace').read()
    return COMBAT_OLD in txt


def toc_needs_update(d):
    expected = os.path.join(d, NEW_NAME + '.toc')
    if not os.path.isfile(expected):
        return True
    if os.path.isfile(os.path.join(d, OLD_NAME + '.toc')):
        return True
    txt = open(expected, encoding='utf-8', errors='replace').read()
    if TITLE not in txt or TITLE_ZHCN not in txt or '## X-Curse-Project-ID:' in txt or ('## ' + MARK) not in txt:
        return True
    if '@project-version@' in txt:
        return True
    for loc in EXCLUDE_LOCALES:
        if f'Locales\\{loc}' in txt or f'Locales/{loc}' in txt:
            return True
    return False


def archive_path(src, bk_root, rel_name):
    if not os.path.exists(src):
        return
    if bk_root:
        dst = os.path.join(bk_root, rel_name)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.move(src, dst)
    else:
        os.replace(src, src + '.disabled_meta')


def rewrite_toc(toc_path):
    raw = open(toc_path, 'rb').read().decode('utf-8-sig')
    crlf = '\r\n' in raw
    lines = raw.replace('\r\n', '\n').split('\n')
    out, has_mark, has_zhcn_title = [], False, False
    excl_loc_set = set(EXCLUDE_LOCALES)
    for ln in lines:
        # 跳过已归档的非 zhCN 翻译文件加载行
        m_loc = re.match(r'^\s*Locales[\\/]([^\\\s/]+)', ln)
        if m_loc and m_loc.group(1) in excl_loc_set:
            continue
        if re.match(r'^## Title-zhCN:', ln):
            ln = f'## Title-zhCN: {TITLE_ZHCN}'
            has_zhcn_title = True
        elif re.match(r'^## Title(?:-[A-Za-z]{4})?:', ln):
            key = ln.split(':', 1)[0]
            ln = f'{key}: {TITLE}'
        elif re.match(r'^## Version:', ln):
            ver = ln.split(':', 1)[1].strip()
            if not ver or ver.startswith('@'):
                ver = FALLBACK_VER
            elif not ver.endswith('-kkowo'):
                ver = ver + '-kkowo'
            ln = f'## Version: {ver}'
        elif re.match(r'^## X-Curse-Project-ID:', ln):
            ln = '# Upstream-Curse-Project-ID:' + ln.split(':', 1)[1]
        if ln.startswith('## ' + MARK):
            has_mark = True
        out.append(ln)
    if not has_zhcn_title:
        idx_t = next((i for i, ln in enumerate(out) if ln.startswith('## Title:')), 0)
        out.insert(idx_t + 1, f'## Title-zhCN: {TITLE_ZHCN}')
    if not has_mark:
        idx = next((i for i, ln in enumerate(out) if ln.startswith('## Version:')), 0)
        out.insert(idx + 1, f'## {MARK}: {OLD_NAME}')
    text = '\n'.join(out)
    if crlf:
        text = text.replace('\n', '\r\n')
    open(toc_path, 'wb').write(text.encode('utf-8'))


def rewrite_tree(d, meta_backup_dir=None):
    # 1. 归档 DD 元文件、正式服 TOC、Retail 数据与非 zhCN MapZones/Locales（绝不删除）
    for fn in DD_META_FILES + EXCLUDE_TOCS:
        archive_path(os.path.join(d, fn), meta_backup_dir, fn)
    for rel in EXCLUDE_REL_DIRS:
        archive_path(os.path.join(d, rel), meta_backup_dir, rel)
    loc_dir = os.path.join(d, 'Locales')
    if os.path.isdir(loc_dir):
        for fn in EXCLUDE_LOCALES:
            archive_path(os.path.join(loc_dir, fn), meta_backup_dir, os.path.join('Locales', fn))

    # 2. 重写硬编码路径
    for base, _, files in os.walk(d):
        for f in files:
            if not f.lower().endswith(TEXT_EXT):
                continue
            p = os.path.join(base, f)
            data = open(p, 'rb').read()
            new = data
            for old, rep in PATH_FIXES:
                new = new.replace(old, rep)
            if new != data:
                open(p, 'wb').write(new)

    # 3. 修正 Map/Combat.lua 中的插件名自检
    combat_p = os.path.join(d, 'Map', 'Combat.lua')
    if os.path.isfile(combat_p):
        raw_c = open(combat_p, 'rb').read().decode('utf-8', errors='replace')
        if COMBAT_OLD in raw_c:
            open(combat_p, 'wb').write(raw_c.replace(COMBAT_OLD, COMBAT_NEW, 1).encode('utf-8'))

    # 4. 重命名 OpenMap.toc -> OpenMap-kkowo.toc 并改写元信息
    old_toc = os.path.join(d, OLD_NAME + '.toc')
    new_toc = os.path.join(d, NEW_NAME + '.toc')
    if os.path.isfile(old_toc):
        if os.path.isfile(new_toc):
            archive_path(old_toc, meta_backup_dir, OLD_NAME + '.toc.old')
        else:
            os.replace(old_toc, new_toc)
    if os.path.isfile(new_toc):
        rewrite_toc(new_toc)


def account_dirs(wow_root):
    acc_root = os.path.join(wow_root, 'WTF', 'Account')
    if not os.path.isdir(acc_root):
        return []
    return [
        os.path.join(acc_root, a) for a in os.listdir(acc_root)
        if os.path.isdir(os.path.join(acc_root, a)) and a != 'SavedVariables'
    ]


def char_dirs(acc):
    res = []
    for realm in os.listdir(acc):
        rp = os.path.join(acc, realm)
        if not os.path.isdir(rp) or realm == 'SavedVariables':
            continue
        for ch in os.listdir(rp):
            cp = os.path.join(rp, ch)
            if os.path.isdir(cp):
                res.append(cp)
    return res


def migrate_saved_variables(check_only, wow_root):
    todo = done = 0
    for acc in account_dirs(wow_root):
        places = [os.path.join(acc, 'SavedVariables')] + [os.path.join(c, 'SavedVariables') for c in char_dirs(acc)]
        for sv in places:
            src = os.path.join(sv, OLD_NAME + '.lua')
            dst = os.path.join(sv, NEW_NAME + '.lua')
            if os.path.isfile(src) and not os.path.exists(dst):
                todo += 1
                if not check_only:
                    shutil.copy2(src, dst)
                    done += 1
    return todo, done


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
            state = None
            has_new = False
            has_enabled_old = False
            for ln in lines:
                if ':' in ln:
                    k, s = (x.strip() for x in ln.split(':', 1))
                    if k == OLD_NAME:
                        state = s
                        if s.lower() == 'enabled':
                            has_enabled_old = True
                    elif k == NEW_NAME:
                        has_new = True
            if (state and not has_new) or has_enabled_old:
                todo += 1
                if not check_only:
                    if bk_dir:
                        rel = os.path.relpath(p, acc_root)
                        b_dst = os.path.join(bk_dir, 'AddOnsTxt', rel)
                        os.makedirs(os.path.dirname(b_dst), exist_ok=True)
                        shutil.copy2(p, b_dst)
                    out_lines = []
                    for ln in lines:
                        if ':' in ln:
                            k = ln.split(':', 1)[0].strip()
                            if k == OLD_NAME:
                                out_lines.append(f'{OLD_NAME}: disabled')
                                continue
                        out_lines.append(ln)
                    while out_lines and out_lines[-1] == '':
                        out_lines.pop()
                    if not has_new and state:
                        out_lines.append(f'{NEW_NAME}: {state}')
                    text = '\n'.join(out_lines) + '\n'
                    if crlf:
                        text = text.replace('\n', '\r\n')
                    open(p, 'wb').write(text.encode('utf-8'))
                    done += 1
    return todo, done


def move_retry(src, dst, retries=6, delay=0.4):
    last_err = None
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    for _ in range(retries):
        try:
            shutil.move(src, dst)
            return True, None
        except OSError as e:
            last_err = e
            time.sleep(delay)
    return False, last_err


def run(check_only=False, wow_root=None, backup_root=None):
    w_root = wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT)
    b_root = backup_root or os.environ.get('WOW_BACKUP_ROOT', BACKUP_ROOT)
    addons_dir = os.path.join(w_root, 'Interface', 'AddOns')
    old_dir = os.path.join(addons_dir, OLD_NAME)
    new_dir = os.path.join(addons_dir, NEW_NAME)

    has_old = os.path.isdir(old_dir) and dir_has_files(old_dir)
    old_empty = os.path.isdir(old_dir) and not has_old
    has_new = os.path.isdir(new_dir) and dir_has_files(new_dir)
    if not has_old and not old_empty and not has_new:
        return ('SKIPPED', f'未安装 {OLD_NAME}（可选插件，已跳过）')

    sv_todo, _ = migrate_saved_variables(True, w_root)
    txt_todo, _ = migrate_addons_txt(True, w_root)
    new_dirty = has_new and (
        bool(has_bloat(new_dir))
        or toc_needs_update(new_dir)
        or combat_needs_fix(new_dir)
        or bool(leftover_paths(new_dir))
    )

    if not has_old and not old_empty and not sv_todo and not txt_todo and not new_dirty:
        return ('APPLIED', f'已重建为 {NEW_NAME} (v{toc_version(new_dir)})')

    what = []
    if has_old:
        what.append(f'{OLD_NAME}(v{toc_version(old_dir)}) 待重建并精简为 {NEW_NAME}')
    if old_empty:
        what.append(f'空残留目录 {OLD_NAME} 待移入备份')
    if new_dirty and not has_old:
        what.append(f'{NEW_NAME} 待重写路径/标题并清理非 zhCN 冗余')
    if sv_todo:
        what.append(f'{sv_todo} 份存档待复制')
    if txt_todo:
        what.append(f'{txt_todo} 个角色 AddOns.txt 待更新')
    if check_only:
        return ('READY', '；'.join(what))

    if not wow_root and wow_running():
        return ('GAME_RUNNING', '游戏正在运行：请完全退出魔兽世界后再执行（存档与 AddOns.txt 会在退出时被覆盖）')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    bk_session = os.path.join(b_root, f'{OLD_NAME}_rename_{stamp}')
    os.makedirs(bk_session, exist_ok=True)
    lock_note = ''

    if has_old:
        tmp = os.path.join(bk_session, f'_openmap_build_{stamp}')
        shutil.copytree(old_dir, tmp)
        rewrite_tree(tmp, meta_backup_dir=os.path.join(bk_session, 'removed_bloat'))
        left = leftover_paths(tmp)
        if left:
            return ('ANCHOR_MISMATCH', f'改名后仍有文件指向旧目录：{left[:4]}，未做改动（暂存见 {tmp}）')
        if has_new:
            shutil.move(new_dir, os.path.join(bk_session, f'{NEW_NAME}_v{toc_version(new_dir)}_替换前'))
        shutil.move(tmp, new_dir)
        ok_mv, err_mv = move_retry(old_dir, os.path.join(bk_session, f'{OLD_NAME}_v{toc_version(old_dir)}_迁移前原文件夹'))
        if not ok_mv:
            lock_note += f'（旧目录 {OLD_NAME} 仍被占用：{err_mv}）'
    elif old_empty:
        ok_mv, err_mv = move_retry(old_dir, os.path.join(bk_session, f'{OLD_NAME}_空残留目录'))
        if not ok_mv:
            lock_note += f'（空目录 {OLD_NAME} 仍被占用：{err_mv}）'

    if new_dirty and not has_old:
        rewrite_tree(new_dir, meta_backup_dir=os.path.join(bk_session, 'removed_bloat'))
        left = leftover_paths(new_dir)
        if left:
            return ('ANCHOR_MISMATCH', f'清理后仍有文件指向旧目录：{left[:4]}')

    _, sv_done = migrate_saved_variables(False, w_root)
    _, txt_done = migrate_addons_txt(False, w_root, bk_dir=bk_session)
    status = 'WARN_LOCKED' if lock_note else 'PATCHED'
    return (
        status,
        f'{NEW_NAME} (v{toc_version(new_dir)}) 就绪；复制存档 {sv_done} 份，更新 AddOns.txt {txt_done} 个{lock_note}',
    )


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    status, msg = run(check_only='--apply' not in sys.argv)
    print(f'[openmap_kkowo_rename] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1)
