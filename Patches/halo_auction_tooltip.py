# -*- coding: utf-8 -*-
"""
补丁：让 DaylightUI_HALO 不再吞掉 DaylightUI 拍卖行的物品价格行。

背景：
  HALO 1.0.2 的 DataTooltipSources.lua（D.InstallAuctionTooltip）用 me.Wrap 包住
  DaylightUI_AuctionHouse 的 ns.Tooltip.Lines 与 ns.Tooltip.FillLines，HALO 开着时直接返回空，
  本意是由 HALO 统一管理价格/补货行；但 HALO 自己的数据提示只在 制作材料 / 手工艺订单 / 补给箱
  里用拍卖价，从不给物品本身画价格行，结果所有物品的「拍卖 / 上次看到」行都消失。
  本补丁只把 Lines 从包裹列表中去掉（保留 FillLines：补给箱清单仍由 HALO 自己画，不重复）。
  仅作用于部署副本或打包暂存副本（绝不修改 DaylightUI-Plugins 原始包），自动备份原文件到
  backups\\DaylightUI_HALO_<版本>_原版\\，可逆且幂等；HALO 改动该段后报 ANCHOR_MISMATCH，需人工复核
  （新版若自带物品价格行，再套本补丁会出现两行价格）。

用法：
  python -I Patches/halo_auction_tooltip.py --check [--addons-dir <AddOns目录>]
  python -I Patches/halo_auction_tooltip.py --apply [--addons-dir <AddOns目录>]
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
ADDON = 'DaylightUI_HALO'
TARGET = 'DataTooltipSources.lua'
MARK = '-- [kkowo-halo-ah-tooltip v1]'
ANCHOR = 'for _, name in ipairs({"Lines", "FillLines"}) do'
REPLACEMENT = (
    'for _, name in ipairs({"FillLines"}) do '
    + MARK
    + ' 不再包 Lines：HALO 不画物品本身的拍卖价，保留 DaylightUI 拍卖行价格行'
)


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


def get_version(addon_dir):
    toc = os.path.join(addon_dir, ADDON + '.toc')
    if not os.path.isfile(toc):
        return 'unknown'
    text = open(toc, 'rb').read().decode('utf-8-sig', errors='replace')
    m = re.search(r'^##\s*Version:\s*(\S+)', text, re.M)
    return m.group(1).lstrip('v') if m else 'unknown'


def transform(text):
    """返回 (new_text, status)。status: APPLIED / READY / ANCHOR_MISMATCH。"""
    if MARK in text:
        return text, 'APPLIED'
    if text.count(ANCHOR) != 1:
        return None, 'ANCHOR_MISMATCH'
    return text.replace(ANCHOR, REPLACEMENT, 1), 'READY'


def run(addon_dir=None, addons_dir=None, check_only=False, wow_root=None, backup_root=None):
    if addon_dir is None:
        if addons_dir is None:
            base = wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT)
            addons_dir = os.path.join(base, 'Interface', 'AddOns')
        addon_dir = os.path.join(addons_dir, ADDON)
    if not os.path.isdir(addon_dir):
        return ('SKIPPED', f'未安装 {ADDON}（跳过）: {addon_dir}')
    path = os.path.join(addon_dir, TARGET)
    if not os.path.isfile(path):
        return ('MISSING', f'缺少 {TARGET}: {addon_dir}')

    ver = get_version(addon_dir)
    raw = open(path, 'rb').read()
    # 按字节处理：只替换锚点所在的一行，保留原文件编码、BOM 与换行
    text = raw.decode('utf-8')
    new_text, status = transform(text)
    if status == 'APPLIED':
        return ('APPLIED', f'{MARK} (HALO v{ver})')
    if status == 'ANCHOR_MISMATCH':
        return ('ANCHOR_MISMATCH', f'{TARGET} 锚点失配 (HALO v{ver})：HALO 可能已改动价格行接管逻辑，请人工复核')
    if check_only:
        return ('READY', f'可恢复 DaylightUI 拍卖行物品价格行 (HALO v{ver})')

    broot = backup_root or BACKUP_ROOT
    safe_ver = re.sub(r'[<>:"/\\|?*]', '_', ver)
    bdir = os.path.join(broot, f'{ADDON}_{safe_ver}_原版')
    os.makedirs(bdir, exist_ok=True)
    orig_dst = os.path.join(bdir, TARGET)
    if not os.path.exists(orig_dst):
        shutil.copy2(path, orig_dst)
    else:
        snap = os.path.join(broot, f'{ADDON}_{safe_ver}_补丁前_{time.strftime("%Y%m%d_%H%M%S")}')
        os.makedirs(snap, exist_ok=True)
        shutil.copy2(path, os.path.join(snap, TARGET))

    with open(path, 'wb') as fh:
        fh.write(new_text.encode('utf-8'))
    return ('PATCHED', f'已恢复 DaylightUI 拍卖行物品价格行 (HALO v{ver})')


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
        print('[halo_auction_tooltip] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁'
              '（或用 --addons-dir 明确指定目录后再 /reload）。')
        return 2
    status, msg = run(addon_dir=addon_dir, addons_dir=addons_dir, check_only=check_only)
    print(f'[halo_auction_tooltip] {status}: {msg}')
    return 0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1


if __name__ == '__main__':
    sys.exit(main())
