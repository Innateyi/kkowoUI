# -*- coding: utf-8 -*-
r"""
kkowoUI — 受控上游插件更新管家（GitHub Releases + CurseForge 官方 API v1，安全备份 + 净包过滤 + Diff 报告）

用法：
  python -I Tools/update_upstream.py --check                             # 只读对比本地与 GitHub/CurseForge 最新版（游戏开着可用）
  python -I Tools/update_upstream.py --check --source curseforge         # 仅检查 CurseForge 插件
  python -I Tools/update_upstream.py --fetch [名称...]                   # 下载新版 zip 到 Upstream/downloads/ 并生成 Diff 报告（游戏开着可用）
  python -I Tools/update_upstream.py --apply [名称...]                   # 退出游戏后：全量备份旧目录 → 净包解压更新 → 检查补丁状态
  python -I Tools/update_upstream.py --apply --repatch --sync-manifest   # 同上，并自动重打补丁 + 同步 Profiles/third_party.json（绝不修改 DaylightUI-Plugins）
  python -I Tools/update_upstream.py --purge-dead                        # 退出游戏后：将实机中已确认无用的死目录移入 backups/
  python -I Tools/update_upstream.py --import-zip <本地.zip>             # 导入本地 zip（手动下载包/国服独有包），自动备份+净包+Diff

CurseForge API Key：
  - 自动下载需要 CurseForge 官方 Core API Key（格式 $2a$10$...，申请地址 https://console.curseforge.com/#/api-keys）
  - PowerShell 请用单引号设置，避免 $ 被展开：setx CURSEFORGE_API_KEY '$2a$10$...'
  - 未设置 Key 或鉴权失败时，--check 自动降级为 CFWidget 只读版本检查。

安全约定：
  - 绝不删除任何游戏文件与备份文件：被替换与被清理的旧目录全部整夹移入 backups/
  - 绝不修改 D:\code\wow\DaylightUI-Plugins\ 与 D:\code\wow\DaylightUI\ 源码目录
  - 所有 zip 解压前做 Zip Slip 越界路径校验
  - 写入游戏 AddOns 前强制检查 Wow.exe 未在运行
"""
import argparse
import fnmatch
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

try:
    import winreg
except ImportError:
    winreg = None

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
ADDONS_DIR = os.path.join(WOW_ROOT, 'Interface', 'AddOns')
BACKUP_ROOT = os.environ.get('WOW_BACKUP_ROOT', os.path.normpath(os.path.join(ROOT, '..', 'backups')))
DOWNLOADS_DIR = os.path.join(ROOT, 'Upstream', 'downloads')
REPORTS_DIR = os.path.join(ROOT, 'Upstream', 'reports')
THIRD_PARTY_JSON = os.path.join(ROOT, 'Profiles', 'third_party.json')

CF_API_BASE = 'https://api.curseforge.com/v1'
CF_WIDGET_BASE = 'https://api.cfwidget.com'
CF_FOREVER_GAME_VERSION = '1.60.1'
_CF_STATE = {'core_failed': False, 'warned': False, 'defer_warn': False, 'pending_notice': ''}

# 全局净包黑名单：无限服（16001 / camelot）下明确无效、冗余或正式服专属的子目录
DEAD_FOLDERS = {
    # 网易 DD 失效同步插件
    '163UI_Info',
    # BigWigs 正式服 Midnight 团本 8 个死目录（TOC 不含 16001）
    'BigWigs_MarchOnQuelDanas',
    'BigWigs_MidnightLairs',
    'BigWigs_MidnightWorld',
    'BigWigs_Sporefall',
    'BigWigs_TheDreamrift',
    'BigWigs_TheUnbindingOfKithix',
    'BigWigs_TheVenomousAbyss',
    'BigWigs_TheVoidspire',
    # LittleWigs 非无限服资料片死目录（保留支持 16001 的 LittleWigs 与 LittleWigs_Forever）
    'LittleWigs_BattleForAzeroth',
    'LittleWigs_BurningCrusade',
    'LittleWigs_Cataclysm',
    'LittleWigs_Classic',
    'LittleWigs_Dragonflight',
    'LittleWigs_Legion',
    'LittleWigs_MistsOfPandaria',
    'LittleWigs_Shadowlands',
    'LittleWigs_TheWarWithin',
    'LittleWigs_WarlordsOfDraenor',
    'LittleWigs_WrathOfTheLichKing',
    # 仅英文客户端使用的 DungeonsForever 强制中文开关及已退役的重叠子包（交由 DaylightRecipes / Questie+RXP）
    'DF_CNLocale',
    'DungeonsForeverProf',
    'DungeonsForeverQuest',
    # Polestar 小游戏（25.6MB）与 8 个非简体中文外语包（35.6MB）
    'Polestar_Arcade',
    'Polestar_deDE',
    'Polestar_esES',
    'Polestar_esMX',
    'Polestar_frFR',
    'Polestar_koKR',
    'Polestar_ptBR',
    'Polestar_ruRU',
    'Polestar_zhTW',
    # Questie 开发者调试包 & BlizzMove 调试包 & 无效迁移存根
    'QuestieTrace',
    'BlizzMove_Debug',
    'ArcUI',
}

# GitHub Releases 上游受控清单
UPSTREAM_SPECS = [
    {
        'key': 'DaylightUI',
        'repo': 'dayightt/DaylightUI',
        'asset_glob': 'DaylightUI-*.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightUI',
        'allow_folders': None,
        'mode': 'vendor_diff',
    },
    {
        'key': 'BigWigs',
        'repo': 'BigWigsMods/BigWigs',
        'asset_glob': 'BigWigs-*.zip',
        'exclude_glob': None,
        'primary_folder': 'BigWigs',
        'allow_folders': {'BigWigs', 'BigWigs_Core', 'BigWigs_Plugins', 'BigWigs_Options'},
        'mode': 'addon',
    },
    {
        'key': 'BigWigs_Classic',
        'repo': 'BigWigsMods/BigWigs_Classic',
        'asset_glob': 'BigWigs_Classic-*.zip',
        'exclude_glob': None,
        'primary_folder': 'BigWigs_Classic',
        'allow_folders': {'BigWigs_Classic'},
        # 注意：上游 v12.1.3 尚未将 16001/camelot 写进 BigWigs_Classic.toc，
        # 默认只下载做 Diff 审核，等官方支持 16001 后再切回 mode='addon'
        'mode': 'vendor_diff',
    },
    {
        'key': 'LittleWigs',
        'repo': 'BigWigsMods/LittleWigs',
        'asset_glob': 'LittleWigs-*.zip',
        'exclude_glob': None,
        'primary_folder': 'LittleWigs',
        'allow_folders': {'LittleWigs', 'LittleWigs_Forever'},
        'mode': 'addon',
    },
    {
        'key': 'Polestar',
        'repo': 'fitzforge/polestar',
        'asset_glob': 'Polestar-*.zip',
        'exclude_glob': 'Polestar_Recorder-*.zip',
        'primary_folder': 'Polestar',
        'allow_folders': None,
        'mode': 'addon',
    },
    {
        'key': 'Questie',
        'repo': 'Questie/Questie',
        'asset_glob': 'Questie-*.zip',
        'exclude_glob': None,
        'primary_folder': 'Questie',
        'allow_folders': {'Questie', 'QuestieDB'},
        'slim_forever_tocs': {'QuestieDB': 'QuestieDB_Forever.toc'},
        'mode': 'addon',
    },
    {
        'key': 'DungeonsForever',
        'repo': 'ayuanbro/DungeonsForever',
        'source_type': 'branch',
        'branch': 'master',
        'toc_rel': 'DungeonsForever/DungeonsForever.toc',
        'asset_glob': None,
        'exclude_glob': None,
        'primary_folder': 'DungeonsForever',
        'allow_folders': {
            'DungeonsForever',
            'DungeonsForeverClass',
            'DungeonsForeverExplore',
            'DungeonsForeverFaction',
            'DungeonsForeverGear',
            'DungeonsForeverPvP',
            'DungeonsForeverSpell',
        },
        'mode': 'addon',
    },
    {
        'key': 'BugSack',
        'repo': 'funkydude/BugSack',
        'asset_glob': 'BugSack-*.zip',
        'exclude_glob': None,
        'primary_folder': 'BugSack',
        'allow_folders': {'BugSack'},
        'mode': 'addon',
    },
    {
        'key': 'BugGrabber',
        'source_type': 'curseforge',
        'mod_id': 13344,
        'slug': 'bug-grabber',
        'game_version': CF_FOREVER_GAME_VERSION,
        'asset_glob': '*.zip',
        'exclude_glob': None,
        'primary_folder': '!BugGrabber',
        'allow_folders': {'!BugGrabber'},
        'mode': 'addon',
    },
    {
        'key': 'OpenMap',
        'repo': 'openmap-world/openmap',
        'asset_glob': 'OpenMap-*.zip',
        'exclude_glob': None,
        'primary_folder': 'OpenMap',
        'allow_folders': {'OpenMap'},
        # 已还原为标准名 OpenMap（保留 v3 深层性能补丁与非 zhCN 精简），只拉取做 Diff 审核，不盲目覆盖
        'mode': 'vendor_diff',
    },
    # 上游作者在 CurseForge 关闭第三方 API 分发（allowModDistribution=false），但均在官方 GitHub Releases 同步发布 *-forever.zip
    {
        'key': 'DaylightAddonSkins',
        'repo': 'Glowey-Glow/DaylightAddonSkins',
        'asset_glob': 'DaylightAddonSkins-*-forever.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightAddonSkins',
        'allow_folders': {'DaylightAddonSkins'},
        'mode': 'addon',
    },
    {
        'key': 'DaylightEssentials',
        'repo': 'Glowey-Glow/DaylightEssentials',
        'asset_glob': 'DaylightEssentials-*-forever.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightEssentials',
        'allow_folders': {'DaylightEssentials'},
        'mode': 'addon',
    },
    {
        'key': 'DaylightFishing',
        'repo': 'Glowey-Glow/DaylightFishing',
        'asset_glob': 'DaylightFishing-*-forever.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightFishing',
        'allow_folders': {'DaylightFishing'},
        'mode': 'addon',
    },
    {
        'key': 'DaylightRecipes',
        'repo': 'Glowey-Glow/DaylightRecipes',
        'asset_glob': 'DaylightRecipes-*-forever.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightRecipes',
        'allow_folders': {'DaylightRecipes', 'DaylightRecipes_Data', 'DaylightRecipes_GatherData'},
        'mode': 'addon',
    },
    {
        'key': 'DaylightJunkDrop',
        'repo': 'codewithbjim/DaylightJunkDrop',
        'asset_glob': 'DaylightJunkDrop-*-forever.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightJunkDrop',
        'allow_folders': {'DaylightJunkDrop'},
        'mode': 'addon',
    },
    # CurseForge 官方 API v1 受控清单（allowModDistribution=true，自动筛选无限服 1.60.1 正式版）
    {
        'key': 'LFGFilters_DUI',
        'source_type': 'curseforge',
        'mod_id': 1814853,
        'slug': 'daylight-lfg-filters',
        'game_version': CF_FOREVER_GAME_VERSION,
        'asset_glob': '*.zip',
        'exclude_glob': None,
        'primary_folder': 'LFGFilters_DUI',
        'allow_folders': {'LFGFilters_DUI'},
        'mode': 'addon',
    },
    {
        'key': 'DaylightFieldKit',
        'source_type': 'curseforge',
        'mod_id': 1810032,
        'slug': 'fieldkit-daylightui-plugin',
        'game_version': CF_FOREVER_GAME_VERSION,
        'asset_glob': '*.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightFieldKit',
        'allow_folders': {'DaylightFieldKit'},
        'mode': 'addon',
    },
    {
        'key': 'DaylightUI_HALO',
        'source_type': 'curseforge',
        'mod_id': 1833332,
        'slug': 'halo-daylightui-plugin',
        'game_version': CF_FOREVER_GAME_VERSION,
        'asset_glob': '*.zip',
        'exclude_glob': None,
        'primary_folder': 'DaylightUI_HALO',
        'allow_folders': {'DaylightUI_HALO'},
        'mode': 'addon',
    },
    {
        'key': 'GTFO',
        'source_type': 'curseforge',
        'mod_id': 20697,
        'slug': 'gtfo',
        'game_version': CF_FOREVER_GAME_VERSION,
        'asset_glob': '*.zip',
        'exclude_glob': None,
        'primary_folder': 'GTFO',
        'allow_folders': {'GTFO'},
        'mode': 'addon',
    },
    {
        'key': 'Scales',
        'repo': 'Rottgar85/Scales',
        'asset_glob': 'Scales-*.zip',
        'exclude_glob': None,
        'primary_folder': 'Scales-kkowo',
        'allow_folders': {'Scales'},
        # 本地为脱钩改名仓 D:\code\wow\Scales-kkowo，只拉取上游做 Diff 审核，不盲目覆盖
        'mode': 'vendor_diff',
    },
]

SPEC_BY_KEY = {s['key'].lower(): s for s in UPSTREAM_SPECS}


def load_tool(name):
    p = os.path.join(HERE, name + '.py')
    spec = importlib.util.spec_from_file_location(name, p)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def wow_running():
    try:
        res = subprocess.run(
            ['tasklist', '/FO', 'CSV', '/NH'],
            capture_output=True, text=True, encoding='mbcs', errors='replace', timeout=10,
        )
        if res.returncode != 0:
            return True
        return any(line.lower().startswith('"wow') for line in res.stdout.splitlines())
    except Exception:
        return True


def local_version(folder):
    p = os.path.join(ADDONS_DIR, folder)
    if not os.path.isdir(p):
        return None
    tocs = sorted(f for f in os.listdir(p) if f.endswith('.toc') and f != 'dd_author.toc')
    # 优先匹配 Forever / Camelot / 同名 TOC
    preferred = sorted(
        tocs,
        key=lambda f: (
            0 if ('forever' in f.lower() or 'camelot' in f.lower()) else (1 if f[:-4].lower() == folder.lower() else 2),
            f,
        ),
    )
    for fn in preferred:
        txt = open(os.path.join(p, fn), encoding='utf-8', errors='replace').read()
        m = re.search(r'^##\s*Version:\s*(.+)$', txt, re.M)
        if m and m.group(1).strip():
            return m.group(1).strip()
    return 'unknown'


def norm_ver(v):
    if not v:
        return ''
    s = v.strip().lower()
    s = re.sub(r'^bundle/', '', s)
    s = s.split('+')[0]
    return s.lstrip('v')


def github_latest(repo):
    url = f'https://api.github.com/repos/{repo}/releases/latest'
    headers = {'User-Agent': 'kkowoUI-updater/2.0', 'Accept': 'application/vnd.github+json'}
    tok = os.environ.get('GITHUB_TOKEN')
    if tok:
        headers['Authorization'] = f'Bearer {tok}'
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read().decode('utf-8'))


def github_branch_latest(spec):
    repo = spec['repo']
    branch = spec.get('branch', 'master')
    toc_rel = spec['toc_rel']
    raw_url = f'https://raw.githubusercontent.com/{repo}/{branch}/{toc_rel}'
    req = urllib.request.Request(raw_url, headers={'User-Agent': 'kkowoUI-updater/2.0'})
    with urllib.request.urlopen(req, timeout=15) as resp:
        toc_txt = resp.read().decode('utf-8', 'replace')
    m = re.search(r'^##\s*Version:\s*(.+)$', toc_txt, re.M)
    ver = m.group(1).strip() if m else ''
    dt = ''
    try:
        c_url = f'https://api.github.com/repos/{repo}/commits/{branch}'
        headers = {'User-Agent': 'kkowoUI-updater/2.0', 'Accept': 'application/vnd.github+json'}
        tok = os.environ.get('GITHUB_TOKEN')
        if tok:
            headers['Authorization'] = f'Bearer {tok}'
        creq = urllib.request.Request(c_url, headers=headers)
        with urllib.request.urlopen(creq, timeout=15) as resp:
            cdata = json.loads(resp.read().decode('utf-8'))
            dt = str(((cdata.get('commit') or {}).get('author') or {}).get('date') or '')[:10]
    except Exception:
        pass
    aname = f'{spec["key"]}-{ver or branch}.zip'
    dl_url = f'https://codeload.github.com/{repo}/zip/refs/heads/{branch}'
    return {
        'tag_name': f'v{ver}' if ver and not ver.lower().startswith('v') else (ver or branch),
        'published_at': dt,
        'assets': [{'name': aname, 'browser_download_url': dl_url}],
    }


def get_curseforge_api_key():
    """读取 CurseForge Core API Key（优先环境变量，Windows 兜底读取用户注册表环境变量以兼容未重启终端的 setx）。"""
    for env_name in ('CURSEFORGE_API_KEY', 'CF_API_KEY'):
        val = os.environ.get(env_name)
        if val and val.strip():
            return val.strip()
    if winreg is not None:
        reg_locations = (
            (winreg.HKEY_CURRENT_USER, r'Environment'),
            (winreg.HKEY_LOCAL_MACHINE, r'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'),
        )
        for hive, subkey in reg_locations:
            try:
                with winreg.OpenKey(hive, subkey) as rk:
                    for env_name in ('CURSEFORGE_API_KEY', 'CF_API_KEY'):
                        try:
                            val, _ = winreg.QueryValueEx(rk, env_name)
                            if val and str(val).strip():
                                return str(val).strip()
                        except FileNotFoundError:
                            pass
            except OSError:
                pass
    return ''


def _warn_cf_fallback(kind, api_key=''):
    if _CF_STATE['warned']:
        return
    _CF_STATE['warned'] = True
    if kind == 'pat':
        msg = (
            '[提示] 检测到当前 CURSEFORGE_API_KEY 为 Console Personal Access Token（cfc_pat_ 开头），\n'
            '       CurseForge Core API（api.curseforge.com/v1）需要 $2a$10$... 格式的 Core API Key。\n'
            '       请前往 https://console.curseforge.com/#/api-keys 复制 API Key，并在 PowerShell 用单引号设置：\n'
            "         setx CURSEFORGE_API_KEY '$2a$10$你的Key'\n"
            '       本次已自动降级为 CFWidget 只读版本检查（可查更新与直达链接，换好 Key 即可自动下载）。'
        )
    elif kind == 'forbidden':
        extra = ''
        if api_key and not api_key.startswith('$2'):
            extra = "（如 Key 原本以 $2a$10$ 开头，PowerShell 双引号会吃掉 $ 变量，请改用单引号：setx CURSEFORGE_API_KEY '$2a$10$...'）"
        msg = (
            f'[提示] CurseForge Core API 返回 HTTP 403（Key 无效或已失效）{extra}。\n'
            '       请核对 https://console.curseforge.com/#/api-keys 中的 Core API Key；本次已降级为 CFWidget 只读检查。'
        )
    elif kind == 'missing':
        msg = (
            '[提示] 未检测到 CURSEFORGE_API_KEY，CurseForge 插件已降级为 CFWidget 只读检查。\n'
            "       如需自动下载，请到 https://console.curseforge.com/#/api-keys 获取 Key 后执行：setx CURSEFORGE_API_KEY '$2a$10$你的Key'"
        )
    else:
        return
    if _CF_STATE.get('defer_warn'):
        _CF_STATE['pending_notice'] = msg
    else:
        print(msg)


def _flush_cf_notice():
    msg = _CF_STATE.get('pending_notice')
    if msg:
        print()
        print(msg)
        _CF_STATE['pending_notice'] = ''


def extract_cf_version(file_name, display_name=''):
    """从 CurseForge 文件名或展示名提取版本号（剥离 -forever/-classic 等后缀）。"""
    candidates = []
    if file_name:
        stem = re.sub(r'\.zip$', '', file_name, flags=re.I)
        stem = re.sub(r'[-_](?:forever|camelot|classic|vanilla|retail|mainline|nolib)$', '', stem, flags=re.I)
        candidates.append(stem)
    if display_name:
        disp = re.sub(r'\.zip$', '', display_name, flags=re.I)
        disp = re.sub(r'[-_](?:forever|camelot|classic|vanilla|retail|mainline|nolib)$', '', disp, flags=re.I)
        candidates.append(disp)
    for cand in candidates:
        m = re.search(r'(?:^|[-_\s])(v?\d+(?:\.\d+)+)', cand, re.I)
        if m:
            return m.group(1)
    return (display_name or file_name or '').strip()


def pick_cf_file(files, game_version=CF_FOREVER_GAME_VERSION, is_widget=False):
    """优先挑选匹配无限服 1.60.1 的最新正式版文件（无正式版再退回 beta/alpha）。"""
    if not files:
        return None
    ver_key = 'versions' if is_widget else 'gameVersions'
    date_key = 'uploaded_at' if is_widget else 'fileDate'
    matched = [f for f in files if (not game_version) or (game_version in (f.get(ver_key) or []))]
    pool = matched if matched else list(files)

    def rel_rank(f):
        if is_widget:
            t = str(f.get('type') or '').lower()
            return 0 if t == 'release' else (1 if t == 'beta' else 2)
        rt = f.get('releaseType')
        return 0 if rt == 1 else (1 if rt == 2 else 2)

    pool.sort(key=lambda f: (str(f.get(date_key) or ''), int(f.get('id') or 0)), reverse=True)
    stable = [f for f in pool if rel_rank(f) == 0]
    if stable:
        return stable[0]
    pool.sort(key=lambda f: (rel_rank(f), ), reverse=False)
    return pool[0]


def curseforge_core_latest(spec, api_key):
    mod_id = spec['mod_id']
    game_ver = spec.get('game_version', CF_FOREVER_GAME_VERSION)
    headers = {
        'Accept': 'application/json',
        'x-api-key': api_key,
        'User-Agent': 'kkowoUI-updater/2.0',
    }
    url = f'{CF_API_BASE}/mods/{mod_id}/files?pageSize=25'
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=15) as resp:
        payload = json.loads(resp.read().decode('utf-8'))
    files = payload.get('data') or []
    pick = pick_cf_file(files, game_version=game_ver, is_widget=False)
    if not pick:
        raise RuntimeError(f'CurseForge mod {mod_id} 无可用文件')
    file_id = pick.get('id')
    fname = pick.get('fileName') or f'{spec["key"]}.zip'
    disp = pick.get('displayName') or ''
    dl_url = pick.get('downloadUrl')
    if not dl_url and file_id:
        try:
            dreq = urllib.request.Request(f'{CF_API_BASE}/mods/{mod_id}/files/{file_id}/download-url', headers=headers)
            with urllib.request.urlopen(dreq, timeout=15) as dresp:
                dl_url = json.loads(dresp.read().decode('utf-8')).get('data')
        except urllib.error.HTTPError as e:
            if e.code not in (403, 404):
                raise
            dl_url = None
    slug = spec.get('slug') or str(mod_id)
    page_url = f'https://www.curseforge.com/wow/addons/{slug}/files/{file_id}' if file_id else f'https://www.curseforge.com/wow/addons/{slug}'
    ver = extract_cf_version(fname, disp)
    return {
        'tag_name': ver,
        'published_at': str(pick.get('fileDate') or '')[:10],
        'source_label': 'CurseForge',
        'assets': [{
            'name': fname,
            'browser_download_url': dl_url,
            'extra_headers': {'x-api-key': api_key} if dl_url else None,
            'page_url': page_url,
        }],
        'download_blocked_reason': (
            f'作者关闭了第三方 API 分发（allowModDistribution=false），请手动下载后用 --import-zip 导入：{page_url}'
            if not dl_url else None
        ),
    }


def curseforge_widget_latest(spec):
    mod_id = spec['mod_id']
    game_ver = spec.get('game_version', CF_FOREVER_GAME_VERSION)
    url = f'{CF_WIDGET_BASE}/{mod_id}'
    req = urllib.request.Request(url, headers={'User-Agent': 'kkowoUI-updater/2.0'})
    with urllib.request.urlopen(req, timeout=15) as resp:
        data = json.loads(resp.read().decode('utf-8'))
    files = data.get('files') or []
    if not files and data.get('download'):
        files = [data['download']]
    pick = pick_cf_file(files, game_version=game_ver, is_widget=True)
    if not pick:
        raise RuntimeError(f'CFWidget mod {mod_id} 无可用文件')
    fname = pick.get('name') or f'{spec["key"]}.zip'
    disp = pick.get('display') or ''
    page_url = pick.get('url') or f'https://www.curseforge.com/wow/addons/{spec.get("slug", mod_id)}'
    ver = extract_cf_version(fname, disp)
    return {
        'tag_name': ver,
        'published_at': str(pick.get('uploaded_at') or '')[:10],
        'source_label': 'CF(只读)',
        'assets': [{
            'name': fname,
            'browser_download_url': None,
            'extra_headers': None,
            'page_url': page_url,
        }],
        'download_blocked_reason': (
            f'需有效的 CurseForge Core API Key（$2a$10$...）才能自动下载；也可手动下载后 --import-zip 导入：{page_url}'
        ),
    }


def curseforge_latest(spec):
    api_key = get_curseforge_api_key()
    if api_key and not _CF_STATE['core_failed']:
        if api_key.startswith('cfc_pat_'):
            _CF_STATE['core_failed'] = True
            _warn_cf_fallback('pat', api_key)
        else:
            try:
                return curseforge_core_latest(spec, api_key)
            except urllib.error.HTTPError as e:
                if e.code == 403:
                    _CF_STATE['core_failed'] = True
                    _warn_cf_fallback('forbidden', api_key)
                else:
                    raise
    elif not api_key:
        _warn_cf_fallback('missing')
    return curseforge_widget_latest(spec)


def fetch_latest_meta(spec):
    st = spec.get('source_type')
    if st == 'curseforge':
        return curseforge_latest(spec)
    if st == 'branch':
        return github_branch_latest(spec)
    rel = github_latest(spec['repo'])
    rel.setdefault('source_label', 'GitHub')
    return rel


def spec_source_group(spec):
    return 'curseforge' if spec.get('source_type') == 'curseforge' else 'github'


def pick_asset_info(release, asset_glob, exclude_glob=None):
    for a in release.get('assets') or []:
        name = a.get('name', '')
        if asset_glob and not fnmatch.fnmatch(name, asset_glob):
            continue
        if exclude_glob and fnmatch.fnmatch(name, exclude_glob):
            continue
        return name, a.get('browser_download_url'), a.get('extra_headers'), a.get('page_url')
    return None, None, None, None


def pick_asset(release, asset_glob, exclude_glob=None):
    name, url, _, _ = pick_asset_info(release, asset_glob, exclude_glob)
    return name, url


def safe_url(url):
    p = urllib.parse.urlsplit(url)
    path = urllib.parse.quote(p.path, safe="/:@!$&'()*+,;=-._~%")
    query = urllib.parse.quote(p.query, safe="=&/:@!$'()*+,;-._~%")
    return urllib.parse.urlunsplit((p.scheme, p.netloc, path, query, p.fragment))


def download_file(url, dst, extra_headers=None):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    tmp = dst + '.part'
    headers = {'User-Agent': 'kkowoUI-updater/2.0'}
    if extra_headers:
        headers.update(extra_headers)
    req = urllib.request.Request(safe_url(url), headers=headers)
    with urllib.request.urlopen(req, timeout=120) as resp, open(tmp, 'wb') as fh:
        shutil.copyfileobj(resp, fh)
    os.replace(tmp, dst)


def safe_extract(zip_path, dst_dir):
    with zipfile.ZipFile(zip_path, 'r') as z:
        base = os.path.realpath(dst_dir)
        for info in z.infolist():
            target = os.path.realpath(os.path.join(base, info.filename))
            if target != base and not target.startswith(base + os.sep):
                raise RuntimeError(f'压缩包含越界路径，已拒绝解压：{info.filename}')
        z.extractall(dst_dir)


def find_addon_dirs(root):
    found = {}
    for dp, dns, fns in os.walk(root):
        if any(f.endswith('.toc') and f != 'dd_author.toc' for f in fns):
            name = os.path.basename(dp)
            found[name] = dp
            dns[:] = []
    return found


def select_specs(names, source='all'):
    pool = list(UPSTREAM_SPECS)
    if source and source != 'all':
        pool = [s for s in pool if spec_source_group(s) == source]
    if not names or 'all' in [n.lower() for n in names]:
        return pool
    out = []
    for n in names:
        spec = SPEC_BY_KEY.get(n.lower())
        if not spec:
            sys.exit(f'未知上游插件键名：{n}；可选：{", ".join(s["key"] for s in UPSTREAM_SPECS)}')
        if source and source != 'all' and spec_source_group(spec) != source:
            continue
        out.append(spec)
    return out


def cmd_check(specs):
    print(f'=== kkowoUI 受控上游版本检查（{ADDONS_DIR}） ===')
    print(f'{"插件":<22} | {"来源":<10} | {"本地版本":<16} | {"线上最新":<20} | {"发布日期":<10} | 状态')
    print('-' * 104)
    updates = []
    manual_links = []
    _CF_STATE['defer_warn'] = True
    try:
        for s in specs:
            loc = local_version(s['primary_folder']) or '(未安装)'
            src_hint = 'CurseForge' if spec_source_group(s) == 'curseforge' else 'GitHub'
            if s.get('source') == 'manual':
                print(f'{s["key"]:<22} | {"手动":<10} | {loc:<16} | {"(手动)":<20} | {"-":<10} | {s.get("note", "需手动检查")}')
                continue
            try:
                rel = fetch_latest_meta(s)
                src_lbl = rel.get('source_label') or src_hint
                tag = rel.get('tag_name') or ''
                dt = str(rel.get('published_at') or '')[:10]
                aname, dl_url, _, page_url = pick_asset_info(rel, s['asset_glob'], s['exclude_glob'])
                if not aname:
                    st = '未找到匹配 zip'
                elif loc == '(未安装)':
                    st = '未安装' if dl_url else '未安装（需手动或配 Key）'
                    updates.append((s, rel, aname))
                    if not dl_url and (rel.get('download_blocked_reason') or page_url):
                        manual_links.append((s['key'], tag, rel.get('download_blocked_reason') or page_url))
                elif norm_ver(loc) == norm_ver(tag):
                    st = '已是最新'
                else:
                    st = '有新版可更' if dl_url else '有新版可更（只读）'
                    updates.append((s, rel, aname))
                    if not dl_url and (rel.get('download_blocked_reason') or page_url):
                        manual_links.append((s['key'], tag, rel.get('download_blocked_reason') or page_url))
                print(f'{s["key"]:<22} | {src_lbl:<10} | {loc:<16} | {tag:<20} | {dt:<10} | {st}')
            except Exception as e:
                print(f'{s["key"]:<22} | {src_hint:<10} | {loc:<16} | {"(查询失败)":<20} | {"":<10} | {e}')
    finally:
        _CF_STATE['defer_warn'] = False
    _flush_cf_notice()
    if manual_links:
        print('\n以下可更新插件当前无法直接通过 API 下载：')
        for k, tag, reason in manual_links:
            print(f'  - {k} ({tag}): {reason}')
    return updates


def run_compare(zip_path, label):
    cmp_mod = load_tool('compare_update')
    os.makedirs(REPORTS_DIR, exist_ok=True)
    out = os.path.join(REPORTS_DIR, f'update_{label}_{time.strftime("%Y%m%d_%H%M%S")}.md')
    old_argv = sys.argv
    try:
        sys.argv = ['compare_update.py', zip_path, '--addons-dir', ADDONS_DIR, '--out', out]
        cmp_mod.main()
    finally:
        sys.argv = old_argv
    return out


def folder_supports_forever(addon_dir):
    """检查插件目录内是否存在支持无限服（Interface 16001 且未排除 camelot）的 .toc"""
    tocs = [f for f in os.listdir(addon_dir) if f.endswith('.toc') and f != 'dd_author.toc']
    if not tocs:
        return False
    for fn in tocs:
        txt = open(os.path.join(addon_dir, fn), encoding='utf-8', errors='replace').read()
        m_if = re.search(r'^##\s*Interface:\s*(.+)$', txt, re.M)
        if not (m_if and '16001' in m_if.group(1)):
            continue
        m_allow = re.search(r'^##\s*AllowLoadGameType:\s*(.+)$', txt, re.M)
        if m_allow:
            types = {x.strip().lower() for x in m_allow.group(1).split(',')}
            if 'camelot' not in types:
                continue
        m_excl = re.search(r'^##\s*ExcludeLoadGameType:\s*(.+)$', txt, re.M)
        if m_excl:
            ex = {x.strip().lower() for x in m_excl.group(1).split(',')}
            if 'camelot' in ex:
                continue
        return True
    return False


def slim_addon_by_forever_toc(addon_dir, toc_name):
    """在临时解压目录内按 Forever 专属 .toc 裁剪掉其他资料片的超大 .toc 与数据文件，避免无谓膨胀。"""
    toc_path = os.path.join(addon_dir, toc_name)
    if not os.path.isfile(toc_path):
        return 0
    keep_rel = {toc_name.lower()}
    txt = open(toc_path, encoding='utf-8', errors='replace').read()
    for ln in txt.splitlines():
        s = ln.strip()
        if not s:
            continue
        if s.startswith('#'):
            m_ic = re.match(r'^##\s*IconTexture:\s*(.+)$', s, re.I)
            if m_ic:
                p = m_ic.group(1).strip().replace('\\', '/')
                prefix = f'interface/addons/{os.path.basename(addon_dir).lower()}/'
                if p.lower().startswith(prefix):
                    keep_rel.add(p[len(prefix):].lower())
            continue
        # 去掉条件标签（如 [AllowLoadTextLocale zhCN]）
        rel = re.split(r'\s+\[', s, maxsplit=1)[0].strip().replace('\\', '/')
        if rel:
            keep_rel.add(rel.lower())
    keep_meta = {'changelog.md', 'license.md', 'license', 'gpl-3.0.md', 'readme.md', 'readme.txt'}
    removed = 0
    for dp, dns, fns in os.walk(addon_dir, topdown=False):
        for fn in fns:
            full = os.path.join(dp, fn)
            rel = os.path.relpath(full, addon_dir).replace(os.sep, '/').lower()
            if rel in keep_rel or rel in keep_meta or rel.startswith('icons/') or rel.startswith('types/'):
                continue
            os.unlink(full)
            removed += 1
        if dp != addon_dir and not os.listdir(dp):
            os.rmdir(dp)
    return removed


def install_zip_clean(zip_path, allow_folders=None, label='import', dry_run=False, force=False, slim_forever_tocs=None):
    with tempfile.TemporaryDirectory(prefix='kk_up_') as tmp:
        safe_extract(zip_path, tmp)
        dirs = find_addon_dirs(tmp)
        if not dirs:
            raise RuntimeError(f'压缩包内未检测到任何插件目录：{zip_path}')
        kept = {}
        skipped = []
        blocked_16001 = []
        for name, src in sorted(dirs.items()):
            if name in DEAD_FOLDERS:
                skipped.append(name)
                continue
            if allow_folders is not None and name not in allow_folders:
                skipped.append(name)
                continue
            dst_old = os.path.join(ADDONS_DIR, name)
            if (not force) and os.path.isdir(dst_old) and folder_supports_forever(dst_old) and not folder_supports_forever(src):
                blocked_16001.append(name)
                continue
            if slim_forever_tocs and name in slim_forever_tocs:
                n_trim = slim_addon_by_forever_toc(src, slim_forever_tocs[name])
                if n_trim:
                    print(f'[{label}] 无限服净包裁剪 {name}：移除非无限服资料片文件 {n_trim} 个')
            kept[name] = src
        if blocked_16001:
            raise RuntimeError(
                f'[{label}] 安全拦截：新版 {", ".join(blocked_16001)} 的 .toc 不再支持无限服 16001/camelot，'
                f'已拒绝覆盖（加 --force 才允许强行写入）！'
            )
        print(f'[{label}] 净包识别：保留 {len(kept)} 个目录，过滤死包/冗余 {len(skipped)} 个目录')
        if skipped:
            print('  已过滤：' + ', '.join(skipped))
        if dry_run:
            return kept, skipped
        stamp = time.strftime('%Y%m%d_%H%M%S')
        bk = os.path.join(BACKUP_ROOT, f'Upstream_{label}_{stamp}')
        backed = 0
        for name, src in kept.items():
            dst = os.path.join(ADDONS_DIR, name)
            if os.path.exists(dst):
                os.makedirs(bk, exist_ok=True)
                shutil.move(dst, os.path.join(bk, name))
                backed += 1
            shutil.copytree(src, dst)
        print(f'[{label}] 安装完成：{len(kept)} 个目录已写入（旧版 {backed} 个目录已移入 {bk if backed else "无需备份"}）')
        return kept, skipped


def sync_third_party_manifest(spec, tag, zip_path, dry_run=False):
    """同步 Profiles/third_party.json 至新版缓存（绝不修改 DaylightUI-Plugins，旧目录与旧清单均移入 backups/）。"""
    if not os.path.isfile(THIRD_PARTY_JSON):
        return False
    with open(THIRD_PARTY_JSON, 'r', encoding='utf-8') as f:
        manifest = json.load(f)
    manifest_id = spec.get('manifest_id', spec['key'])
    entry = next((a for a in manifest.get('addons', []) if a.get('id') == manifest_id), None)
    if not entry:
        return False

    new_ver = norm_ver(tag)
    layout = entry.get('layout')
    aname = os.path.basename(zip_path)
    zip_stem = os.path.splitext(aname)[0]
    targets = list(entry.get('targets') or [])

    if layout == 'retained':
        if entry.get('version') == 'retained' or entry.get('version') == new_ver:
            return False
        if dry_run:
            print(f'[DryRun][manifest] {manifest_id}: version {entry.get("version")} -> {new_ver}')
            return True
        old_ver = entry.get('version')
        entry['version'] = new_ver
    elif layout == 'zip':
        if dry_run:
            print(f'[DryRun][manifest] {manifest_id}: zip source -> Upstream/downloads/{aname} (version {new_ver})')
            return True
        old_ver = entry.get('version')
        entry['sourceRoot'] = 'upstreamDownloads'
        entry['source'] = aname
        entry['version'] = new_ver
    elif layout in ('unwrap', 'expand'):
        stage_dst = os.path.join(DOWNLOADS_DIR, zip_stem)
        if dry_run:
            print(f'[DryRun][manifest] {manifest_id}: 展开至 Upstream/downloads/{zip_stem}/ ({", ".join(targets)}) 并更新 third_party.json (version {new_ver})')
            return True
        with tempfile.TemporaryDirectory(prefix='kk_sync_') as tmp:
            safe_extract(zip_path, tmp)
            dirs = find_addon_dirs(tmp)
            missing = [t for t in targets if t not in dirs]
            if missing:
                raise RuntimeError(f'[manifest] {manifest_id} 压缩包缺少清单目标目录：{", ".join(missing)}')
            stamp = time.strftime('%Y%m%d_%H%M%S')
            if os.path.exists(stage_dst):
                bk_dir = os.path.join(BACKUP_ROOT, f'ManifestSync_{zip_stem}_{stamp}')
                os.makedirs(bk_dir, exist_ok=True)
                shutil.move(stage_dst, os.path.join(bk_dir, zip_stem))
            os.makedirs(stage_dst, exist_ok=True)
            for t in targets:
                shutil.copytree(dirs[t], os.path.join(stage_dst, t))
        old_ver = entry.get('version')
        entry['sourceRoot'] = 'upstreamDownloads'
        entry['source'] = zip_stem
        entry['version'] = new_ver
    else:
        return False

    stamp = time.strftime('%Y%m%d_%H%M%S')
    bk_manifest = os.path.join(BACKUP_ROOT, f'ManifestSync_json_{stamp}')
    os.makedirs(bk_manifest, exist_ok=True)
    shutil.copy2(THIRD_PARTY_JSON, os.path.join(bk_manifest, 'third_party.json'))
    with open(THIRD_PARTY_JSON, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write('\n')
    print(f'[manifest] 已同步 Profiles/third_party.json：{manifest_id} ({old_ver} -> {new_ver}，sourceRoot={entry["sourceRoot"]}，source={entry["source"]})')
    return True


def check_manifest_drift(spec, tag):
    """未开启 --sync-manifest 时，提醒 third_party.json 中仍指向旧源的条目（防止 deploy.ps1 回滚）。"""
    if not os.path.isfile(THIRD_PARTY_JSON):
        return
    try:
        with open(THIRD_PARTY_JSON, 'r', encoding='utf-8') as f:
            manifest = json.load(f)
    except Exception:
        return
    manifest_id = spec.get('manifest_id', spec['key'])
    entry = next((a for a in manifest.get('addons', []) if a.get('id') == manifest_id), None)
    if not entry or entry.get('layout') not in ('unwrap', 'expand', 'zip'):
        return
    new_ver = norm_ver(tag)
    if norm_ver(entry.get('version', '')) != new_ver:
        print(
            f'[提示] {manifest_id} 已更新至游戏目录（{new_ver}），但 Profiles/third_party.json 仍指向 '
            f'{entry.get("sourceRoot")}/{entry.get("source")}（{entry.get("version")}）；\n'
            f'       如需 deploy.ps1 与朋友整合包同步使用新版，请加 --sync-manifest 重新执行（不会改动 DaylightUI-Plugins）。'
        )


def cmd_fetch(specs, force=False):
    os.makedirs(DOWNLOADS_DIR, exist_ok=True)
    fetched = []
    for s in specs:
        loc = local_version(s['primary_folder']) or '(未安装)'
        if s.get('source') == 'manual':
            print(f'[SKIP] {s["key"]}: 本地 {loc}，{s.get("note", "仅支持手动更新")}')
            continue
        try:
            rel = fetch_latest_meta(s)
        except Exception as e:
            print(f'[ERR] {s["key"]}: 查询失败 {e}')
            continue
        tag = rel.get('tag_name') or ''
        aname, url, extra_headers, page_url = pick_asset_info(rel, s['asset_glob'], s['exclude_glob'])
        if not aname:
            print(f'[SKIP] {s["key"]}: Release {tag} 无匹配资产 ({s["asset_glob"]})')
            continue
        if not force and norm_ver(loc) == norm_ver(tag):
            print(f'[OK  ] {s["key"]}: 本地 {loc} 已是最新 {tag}（加 --force 可强制下载）')
            continue
        dst = os.path.join(DOWNLOADS_DIR, aname)
        if not os.path.exists(dst) or force:
            if not url:
                reason = rel.get('download_blocked_reason') or f'无直接下载地址：{page_url or "(未知)"}'
                print(f'[MANUAL] {s["key"]} ({loc} -> {tag}): {reason}')
                continue
            print(f'[DOWN] {s["key"]} ({loc} -> {tag}): 下载 {aname} ...')
            download_file(url, dst, extra_headers=extra_headers)
        else:
            print(f'[CACH] {s["key"]}: 复用已下载 {aname}')
        fetched.append((s, tag, dst))
        run_compare(dst, f'{s["key"]}_{norm_ver(tag)}')
    return fetched


def cmd_purge_dead(dry_run=False):
    present = sorted(d for d in os.listdir(ADDONS_DIR) if d in DEAD_FOLDERS and os.path.isdir(os.path.join(ADDONS_DIR, d)))
    if not present:
        print('实机 AddOns 目录已非常洁净，未发现任何已知死目录。')
        return 0
    total_mb = 0.0
    for d in present:
        p = os.path.join(ADDONS_DIR, d)
        sz = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(p) for f in fs)
        total_mb += sz / 1048576
    print(f'检测到 {len(present)} 个无限服无效/冗余死目录（共 {total_mb:.2f} MB）：')
    for d in present:
        print('  - ' + d)
    if dry_run:
        print('（--dry-run 预览模式，未移动任何目录）')
        return len(present)
    if wow_running():
        sys.exit('魔兽世界正在运行：请完全退出游戏后再清理死目录。')
    stamp = time.strftime('%Y%m%d_%H%M%S')
    bk = os.path.join(BACKUP_ROOT, f'DeadPurge_{stamp}')
    os.makedirs(bk, exist_ok=True)
    for d in present:
        shutil.move(os.path.join(ADDONS_DIR, d), os.path.join(bk, d))
    print(f'已将 {len(present)} 个死目录（{total_mb:.2f} MB）全部移入备份：{bk}')
    return len(present)


def main():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    if hasattr(sys.stderr, 'reconfigure'):
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    ap = argparse.ArgumentParser(description='kkowoUI 受控上游插件更新管家（GitHub + CurseForge）')
    ap.add_argument('--check', action='store_true', help='只读检查本地与 GitHub/CurseForge 最新版本')
    ap.add_argument('--fetch', action='store_true', help='下载新版 zip 并生成 Diff 对比报告')
    ap.add_argument('--apply', action='store_true', help='退出游戏后净包安装更新并备份旧版')
    ap.add_argument('--repatch', action='store_true', help='配合 --apply 自动重打极简补丁')
    ap.add_argument('--sync-manifest', action='store_true', help='配合 --apply 将新版展开至 Upstream/downloads 并同步 Profiles/third_party.json')
    ap.add_argument('--source', choices=('all', 'github', 'curseforge'), default='all', help='按上游来源筛选（默认 all）')
    ap.add_argument('--purge-dead', action='store_true', help='清理实机中的 34+ 个无限服无效/冗余死目录到 backups/')
    ap.add_argument('--import-zip', metavar='ZIP', help='导入本地 zip（手动下载包 / 无限副本手册等）')
    ap.add_argument('--force', action='store_true', help='即使版本一致也强制重新下载/应用')
    ap.add_argument('--dry-run', action='store_true', help='预览操作，不修改游戏目录')
    ap.add_argument('names', nargs='*', help='指定要处理的插件键名（省略或 all 表示全部）')
    args = ap.parse_args()

    if not any([args.check, args.fetch, args.apply, args.purge_dead, args.import_zip]):
        args.check = True

    if args.purge_dead:
        cmd_purge_dead(dry_run=args.dry_run)
        if not (args.check or args.fetch or args.apply or args.import_zip):
            return 0

    if args.import_zip:
        zp = os.path.abspath(args.import_zip)
        if not os.path.isfile(zp):
            sys.exit(f'找不到本地压缩包：{zp}')
        label = os.path.splitext(os.path.basename(zp))[0]
        run_compare(zp, label)
        if not args.dry_run:
            if wow_running():
                sys.exit('魔兽世界正在运行：请完全退出游戏后再导入安装。')
            install_zip_clean(zp, allow_folders=None, label=label, dry_run=False)
        return 0

    specs = select_specs(args.names, source=args.source)
    if args.check:
        cmd_check(specs)
    if args.fetch:
        cmd_fetch(specs, force=args.force)
    if args.apply:
        if not args.dry_run and wow_running():
            sys.exit('魔兽世界正在运行：请完全退出游戏后再应用更新。')
        fetched = cmd_fetch(specs, force=args.force)
        applied = []
        for s, tag, zp in fetched:
            if s['mode'] == 'vendor_diff':
                extra = '（可用 python -I Tools/sync_daylight_pr.py --analyze / --apply 同步到 DaylightUI-PR）' if s['key'] == 'DaylightUI' else ''
                print(f'[INFO] {s["key"]} 为人工审核基准包，已下载至 {zp} 并生成 Diff 报告，需人工审核后再同步。{extra}')
                continue
            install_zip_clean(
                zp,
                allow_folders=s['allow_folders'],
                label=f'{s["key"]}_{norm_ver(tag)}',
                dry_run=args.dry_run,
                slim_forever_tocs=s.get('slim_forever_tocs'),
            )
            applied.append((s, tag, zp))
            if args.sync_manifest:
                sync_third_party_manifest(s, tag, zp, dry_run=args.dry_run)
            elif not args.dry_run:
                check_manifest_drift(s, tag)
        if not args.dry_run and applied:
            ap_mod = load_tool('apply_patches')
            old_argv = sys.argv
            try:
                sys.argv = ['apply_patches.py', '--apply' if args.repatch else '--check']
                ap_mod.main()
            finally:
                sys.argv = old_argv
    return 0


if __name__ == '__main__':
    sys.exit(main())
