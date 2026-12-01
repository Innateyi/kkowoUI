# -*- coding: utf-8 -*-
"""
ForeverFishing 标准化重建为 ForeverFishing-kkowo（1A 连字符统一规范，界面显示为 Forever Fishing by kkowo）

为什么：脱离网易 DD / CurseForge 自动覆盖，统一受控 -kkowo 命名规范。

做什么（--apply，必须先退出游戏）：
  1. 若存在原名 ForeverFishing（或未完成改写的 ForeverFishing-kkowo）：
     - 归档移除 dd_author.toc / addon_version.txt（绝不删除）；
     - 重写全部 15 个文件 / 83 处硬编码 Interface\\AddOns\\ForeverFishing\\ 路径为 ForeverFishing-kkowo；
     - 重命名 ForeverFishing.toc → ForeverFishing-kkowo.toc，更新 ## Title、追加 -kkowo 版本后缀、
       注释 ## X-Curse-Project-ID、添加 ## X-KkowoUI-RenamedFrom: ForeverFishing；
     - 断言 0 处旧路径残留后切换生效，原目录整夹移入 backups。
  2. 存档：账号与角色 SavedVariables 下的 ForeverFishing.lua 复制为 ForeverFishing-kkowo.lua（目标已存在不动）。
  3. 各角色 AddOns.txt：先备份，再照抄启用状态写入 ForeverFishing-kkowo 并停用 ForeverFishing。

支持 --check 只读检测（apply_patches.py 统一调用 run(check_only=...)）。
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
OLD_NAME = 'ForeverFishing'
NEW_NAME = 'ForeverFishing-kkowo'
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
TITLE = 'Forever Fishing by kkowo'
TITLE_ZHCN = '|cff4db8ff钓鱼助手|r（kkowoUI 版）'
MARK = 'X-KkowoUI-RenamedFrom'
DD_META_FILES = ('dd_author.toc', 'addon_version.txt')
TEXT_EXT = ('.lua', '.xml', '.toc')

PATH_RE = re.compile(rb'AddOns(\\\\|\\|/)ForeverFishing(\\\\|\\|/)', re.I)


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
    for base, _, files in os.walk(d):
        for f in files:
            if f.lower().endswith(TEXT_EXT) and f.lower() != 'dd_author.toc':
                data = open(os.path.join(base, f), 'rb').read()
                if PATH_RE.search(data):
                    hits.append(os.path.relpath(os.path.join(base, f), d))
    return hits


def has_dd_meta(d):
    return [fn for fn in DD_META_FILES if os.path.exists(os.path.join(d, fn))]


def toc_needs_update(d):
    expected = os.path.join(d, NEW_NAME + '.toc')
    if not os.path.isfile(expected):
        return True
    if os.path.isfile(os.path.join(d, OLD_NAME + '.toc')):
        return True
    txt = open(expected, encoding='utf-8', errors='replace').read()
    if TITLE not in txt or TITLE_ZHCN not in txt or '## X-Curse-Project-ID:' in txt or ('## ' + MARK) not in txt:
        return True
    return False


def rewrite_toc(toc_path):
    raw = open(toc_path, 'rb').read().decode('utf-8-sig')
    crlf = '\r\n' in raw
    lines = raw.replace('\r\n', '\n').split('\n')
    out, has_mark, has_zhcn_title = [], False, False
    for ln in lines:
        if re.match(r'^## Title-zhCN:', ln):
            ln = f'## Title-zhCN: {TITLE_ZHCN}'
            has_zhcn_title = True
        elif re.match(r'^## Title(?:-[A-Za-z]{4})?:', ln):
            key = ln.split(':', 1)[0]
            ln = f'{key}: {TITLE}'
        elif re.match(r'^## Version:', ln):
            ver = ln.split(':', 1)[1].strip()
            if ver and not ver.endswith('-kkowo'):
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
    for fn in DD_META_FILES:
        p = os.path.join(d, fn)
        if os.path.exists(p):
            if meta_backup_dir:
                os.makedirs(meta_backup_dir, exist_ok=True)
                shutil.move(p, os.path.join(meta_backup_dir, fn))
            else:
                os.replace(p, p + '.disabled_meta')

    for base, _, files in os.walk(d):
        for f in files:
            if not f.lower().endswith(TEXT_EXT):
                continue
            p = os.path.join(base, f)
            data = open(p, 'rb').read()
            new = PATH_RE.sub(lambda m: b'AddOns' + m.group(1) + NEW_NAME.encode() + m.group(2), data)
            if new != data:
                open(p, 'wb').write(new)

    old_toc = os.path.join(d, OLD_NAME + '.toc')
    new_toc = os.path.join(d, NEW_NAME + '.toc')
    if os.path.isfile(old_toc):
        if os.path.isfile(new_toc):
            if meta_backup_dir:
                os.makedirs(meta_backup_dir, exist_ok=True)
                shutil.move(old_toc, os.path.join(meta_backup_dir, OLD_NAME + '.toc.old'))
            else:
                os.replace(old_toc, old_toc + '.old')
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
        bool(has_dd_meta(new_dir))
        or toc_needs_update(new_dir)
        or bool(leftover_paths(new_dir))
    )

    if not has_old and not old_empty and not sv_todo and not txt_todo and not new_dirty:
        return ('APPLIED', f'已重建为 {NEW_NAME} (v{toc_version(new_dir)})')

    what = []
    if has_old:
        what.append(f'{OLD_NAME}(v{toc_version(old_dir)}) 待重建为 {NEW_NAME}')
    if old_empty:
        what.append(f'空残留目录 {OLD_NAME} 待移入备份')
    if new_dirty and not has_old:
        what.append(f'{NEW_NAME} 待重写 83 处贴图路径与 TOC')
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
        tmp = os.path.join(bk_session, f'_foreverfishing_build_{stamp}')
        shutil.copytree(old_dir, tmp)
        rewrite_tree(tmp, meta_backup_dir=os.path.join(bk_session, 'removed_meta'))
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
        rewrite_tree(new_dir, meta_backup_dir=os.path.join(bk_session, 'removed_meta'))
        left = leftover_paths(new_dir)
        if left:
            return ('ANCHOR_MISMATCH', f'重写后仍有文件指向旧目录：{left[:4]}')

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
    print(f'[foreverfishing_kkowo_rename] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1)
