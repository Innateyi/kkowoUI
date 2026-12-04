# -*- coding: utf-8 -*-
"""
统一本地补丁管理脚本（DaylightUI 版）：
  python Tools/apply_patches.py --check   # 只读检查全部补丁状态（玩游戏期间可安全运行）
  python Tools/apply_patches.py --apply   # 退出游戏后一键应用全部补丁（带自动备份）
注意：严禁修改 DaylightUI 任何源文件；DaylightUI zhCN 补齐由 kkowoUI/Core/LocaleFix.lua 运行时完成。
"""
import importlib.util
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATCH_DIR = os.path.join(ROOT, 'Patches')
PATCH_LIST = [
    'openmap_restore_name.py',
    'openmap_perf_optimize.py',
    'polestar_nav_optimize.py',
    'plugin_zhcn_patch.py',
    'halo_auction_tooltip.py',
    'bigwigs_classic_forever_toc.py',
    'scales_kkowo_rename.py',
]


def load_patch(path):
    spec = importlib.util.spec_from_file_location(os.path.basename(path), path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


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


def main():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    apply_mode = '--apply' in sys.argv
    check_only = not apply_mode
    if apply_mode and wow_running():
        print('魔兽世界正在运行：请完全退出游戏后再打补丁（改名会动存档与 AddOns.txt，游戏退出时会覆盖它们）。')
        return 2
    print('=== kkowoUI 补丁检查（只读） ===' if check_only else '=== kkowoUI 一键应用补丁 ===')
    failed = 0
    for name in PATCH_LIST:
        try:
            mod = load_patch(os.path.join(PATCH_DIR, name))
            status, msg = mod.run(check_only=check_only)
        except Exception as e:
            status, msg = 'ERROR', f'{type(e).__name__}: {e}'
        ok = status in ('APPLIED', 'PATCHED', 'SKIPPED')
        if ok:
            mark = 'OK  '
        elif check_only and status == 'READY':
            mark = 'TODO'
        else:
            mark = 'WARN'
            failed += 1
        print(f'[{mark}] {name:<30} | {status:<15} | {msg}')
    if check_only:
        print('\n提示：以上为只读检查，未修改游戏文件。退出游戏后加 --apply 即可写入。')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
