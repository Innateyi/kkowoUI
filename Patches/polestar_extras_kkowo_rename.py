# -*- coding: utf-8 -*-
"""
Polestar_Extras_Mei 标准化改名为 Polestar_Extras-kkowo（1A 连字符统一规范）

硬性约束（不可违反）：
  1. 文件夹名必须在字母序上排在 Polestar_Guides 之前（Polestar_Extras-kkowo < Polestar_Guides），
     确保部落指南注册前完成挂钩插入。
  2. .toc 严禁写入 ## Version: 行（Polestar 启动校验会比对所有 Polestar_* 目录版本号，
     写了版本行会导致登录提示「安装不完整」）。

做什么（--apply，必须先退出游戏）：
  1. 复制 Polestar_Extras_Mei → Polestar_Extras-kkowo：
     - 重命名 Polestar_Extras_Mei.toc → Polestar_Extras-kkowo.toc，更新 ## Title，添加 ## X-KkowoUI-RenamedFrom，
       并校验不含 ## Version: 行；
     - 同步更新 Core.lua 中的文件夹名提示文字；
     - 原目录整夹移入 backups（绝不删除）。
  2. 各角色 AddOns.txt：先备份，再照抄启用状态写入 Polestar_Extras-kkowo 并停用 Polestar_Extras_Mei。

支持 --check 只读检测（apply_patches.py 统一调用 run(check_only=...)）。
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
OLD_NAME = 'Polestar_Extras_Mei'
NEW_NAME = 'Polestar_Extras-kkowo'
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
TITLE = 'Polestar 附加任务（睡袋 / 图书馆 / 18 格包） by kkowo'
TITLE_ZHCN = '|cff74b9ff北极星扩展任务|r（睡袋 / 图书馆 / 18 格包 · kkowoUI 版）'
MARK = 'X-KkowoUI-RenamedFrom'
TEXT_EXT = ('.lua', '.xml', '.toc')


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


def leftover_refs(d):
    hits = []
    for base, _, files in os.walk(d):
        for f in files:
            if not f.lower().endswith(TEXT_EXT):
                continue
            txt = open(os.path.join(base, f), encoding='utf-8', errors='replace').read()
            # 允许 ## X-KkowoUI-RenamedFrom: Polestar_Extras_Mei 审计标头，其它正文不得残留旧名
            cleaned = re.sub(r'^##\s*' + re.escape(MARK) + r':.*$', '', txt, flags=re.M)
            if OLD_NAME in cleaned:
                hits.append(os.path.relpath(os.path.join(base, f), d))
    return hits


def toc_needs_update(d):
    expected = os.path.join(d, NEW_NAME + '.toc')
    if not os.path.isfile(expected):
        return True
    if os.path.isfile(os.path.join(d, OLD_NAME + '.toc')):
        return True
    txt = open(expected, encoding='utf-8', errors='replace').read()
    if TITLE not in txt or TITLE_ZHCN not in txt or ('## ' + MARK) not in txt:
        return True
    if re.search(r'^##\s*Version:', txt, re.M):
        return True
    return False


def rewrite_toc(toc_path):
    raw = open(toc_path, 'rb').read().decode('utf-8-sig')
    crlf = '\r\n' in raw
    lines = raw.replace('\r\n', '\n').split('\n')
    out, has_mark, has_zhcn_title = [], False, False
    for ln in lines:
        # 严格禁止 ## Version:（防 Polestar 版本一致性误报）
        if re.match(r'^##\s*Version:', ln):
            continue
        if re.match(r'^## Title-zhCN:', ln):
            ln = f'## Title-zhCN: {TITLE_ZHCN}'
            has_zhcn_title = True
        elif re.match(r'^## Title(?:-[A-Za-z]{4})?:', ln):
            key = ln.split(':', 1)[0]
            ln = f'{key}: {TITLE}'
        if ln.startswith('## ' + MARK):
            has_mark = True
        out.append(ln)
    if not has_zhcn_title:
        idx_t = next((i for i, ln in enumerate(out) if ln.startswith('## Title:')), 0)
        out.insert(idx_t + 1, f'## Title-zhCN: {TITLE_ZHCN}')
    if not has_mark:
        idx = next((i for i, ln in enumerate(out) if ln.startswith('## Dependencies:')), 0)
        out.insert(idx + 1, f'## {MARK}: {OLD_NAME}')
    text = '\n'.join(out)
    if crlf:
        text = text.replace('\n', '\r\n')
    open(toc_path, 'wb').write(text.encode('utf-8'))


def rewrite_tree(d):
    for base, _, files in os.walk(d):
        for f in files:
            if not f.lower().endswith(TEXT_EXT):
                continue
            p = os.path.join(base, f)
            raw = open(p, 'rb').read().decode('utf-8', errors='replace')
            new = raw.replace(OLD_NAME, NEW_NAME)
            if new != raw:
                open(p, 'wb').write(new.encode('utf-8'))

    old_toc = os.path.join(d, OLD_NAME + '.toc')
    new_toc = os.path.join(d, NEW_NAME + '.toc')
    if os.path.isfile(old_toc):
        if os.path.isfile(new_toc):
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
    assert NEW_NAME < 'Polestar_Guides', 'NEW_NAME 必须按字母序排在 Polestar_Guides 之前'
    w_root = wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT)
    b_root = backup_root or os.environ.get('WOW_BACKUP_ROOT', BACKUP_ROOT)
    addons_dir = os.path.join(w_root, 'Interface', 'AddOns')
    old_dir = os.path.join(addons_dir, OLD_NAME)
    new_dir = os.path.join(addons_dir, NEW_NAME)

    has_old = os.path.isdir(old_dir) and dir_has_files(old_dir)
    old_empty = os.path.isdir(old_dir) and not has_old
    has_new = os.path.isdir(new_dir) and dir_has_files(new_dir)
    if not has_old and not old_empty and not has_new:
        return ('SKIPPED', f'未安装 {OLD_NAME}（本地可选扩展，已跳过）')

    txt_todo, _ = migrate_addons_txt(True, w_root)
    new_dirty = has_new and (toc_needs_update(new_dir) or bool(leftover_refs(new_dir)))

    if not has_old and not old_empty and not txt_todo and not new_dirty:
        return ('APPLIED', f'已改名为 {NEW_NAME}（字母序 < Polestar_Guides，无 Version 行）')

    what = []
    if has_old:
        what.append(f'{OLD_NAME} 待改名为 {NEW_NAME}')
    if old_empty:
        what.append(f'空残留目录 {OLD_NAME} 待移入备份')
    if new_dirty and not has_old:
        what.append(f'{NEW_NAME} 待清理 TOC/旧名引用')
    if txt_todo:
        what.append(f'{txt_todo} 个角色 AddOns.txt 待更新')
    if check_only:
        return ('READY', '；'.join(what))

    if not wow_root and wow_running():
        return ('GAME_RUNNING', '游戏正在运行：请完全退出魔兽世界后再执行（AddOns.txt 会在退出时被覆盖）')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    bk_session = os.path.join(b_root, f'{OLD_NAME}_rename_{stamp}')
    os.makedirs(bk_session, exist_ok=True)
    lock_note = ''

    if has_old:
        tmp = os.path.join(bk_session, f'_polestar_extras_build_{stamp}')
        shutil.copytree(old_dir, tmp)
        rewrite_tree(tmp)
        left = leftover_refs(tmp)
        if left:
            return ('ANCHOR_MISMATCH', f'改名后仍有旧名残留：{left[:4]}，未做改动')
        if has_new:
            shutil.move(new_dir, os.path.join(bk_session, f'{NEW_NAME}_替换前'))
        shutil.move(tmp, new_dir)
        ok_mv, err_mv = move_retry(old_dir, os.path.join(bk_session, f'{OLD_NAME}_迁移前原文件夹'))
        if not ok_mv:
            lock_note += f'（旧目录 {OLD_NAME} 仍被占用：{err_mv}）'
    elif old_empty:
        ok_mv, err_mv = move_retry(old_dir, os.path.join(bk_session, f'{OLD_NAME}_空残留目录'))
        if not ok_mv:
            lock_note += f'（空目录 {OLD_NAME} 仍被占用：{err_mv}）'

    if new_dirty and not has_old:
        rewrite_tree(new_dir)

    _, txt_done = migrate_addons_txt(False, w_root, bk_dir=bk_session)
    status = 'WARN_LOCKED' if lock_note else 'PATCHED'
    return (status, f'{NEW_NAME} 就绪（无 Version 行）；更新 AddOns.txt {txt_done} 个{lock_note}')


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    status, msg = run(check_only='--apply' not in sys.argv)
    print(f'[polestar_extras_kkowo_rename] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1)
