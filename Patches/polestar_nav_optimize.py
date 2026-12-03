# -*- coding: utf-8 -*-
"""
补丁：Polestar 0.4.4.2 导航重算提速 + 温和弯道平滑 + 任务怪就近选点 + DaylightUI 拍卖行搜索桥接（v7，零污染、可逆、无 MobMarkers 侵入）
修改文件（全部自动备份到 backups\\Polestar_<版本>_原版\\）：
  1. Polestar.toc     ：设置中文标题 ## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）与 v7 标记
  2. Nav/Walk.lua     ：防抖动重算与失败快速重试（STRAY=25, JOIN=45, ASK_EVERY=1.8, ASK_FAR_EVERY=4.0,
                        FAIL_RETRY=6, FAIL_MOVED=4, FAIL_AGAIN=1.8；保留 0.4.4+ moved 防原地重算，
                        偏离 >42 码时无视 fstate.sighted 触发重算）
  3. Nav/Follow.lua   ：温和道路走廊与平缓拐角容差（PAD=16, CORNER_PAD=8, OPEN=85, SIGHT_AHEAD=120,
                        LOOK_AHEAD=38, SMOOTH_SPAN=120）
  4. Core/Engine.lua  ：写入 ns._kkowoNavOpt = true 供 PatchAndGuard 巡检；怪区选点优化
                        （SWITCH=25, FORGET=90, ABOVE=3, DWELL=20；仅 spread 巡逻点按 workedNear 跳过；
                        近身 alt 怪区纳入自动候选；彻底移除旧 v5 废弃全局回调 _G.kkowoUI_PolestarHasNearbyQuestMob）
  5. Core/Materials.lua：DaylightUI 拍卖行开启并接管原版窗口时，Materials.AuctionFrame 锚定
                        DaylightUIAuctionHouse，Materials.Search 通过 DaylightUI.AuctionHouseSearch
                        直接搜索并展开目标物品与预填数量（切回原版拍卖行时自动回退原生逻辑）
注：Polestar 0.4.4.2 官方已内置 Maps/MobMarkers.lua 战斗保护（passPending + PLAYER_REGEN_ENABLED），
    本补丁刻意跳过 Maps/MobMarkers.lua。
支持 --check / --dry-run 只读检测、--apply 写入与 --addons-dir 指定目标目录。
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
DEFAULT_DIR = os.path.join(WOW_ROOT, 'Interface', 'AddOns', 'Polestar')
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
MARK = '[kkowo-polestar-nav v7]'
OLD_MARKS = (
    '[kkowo-polestar-nav v1]',
    '[kkowo-polestar-nav v2]',
    '[kkowo-polestar-nav v3]',
    '[kkowo-polestar-nav v4]',
    '[kkowo-polestar-nav v5]',
    '[kkowo-polestar-nav v6]',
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


def resolve_default_dir(wow_root=None):
    return os.path.join(wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT), 'Interface', 'AddOns', 'Polestar')


FILE_PATCHES = [
    (
        'Polestar.toc',
        [
            (
                '## Title: Polestar\n',
                '# [kkowo-polestar-nav v7]\n## Title: Polestar\n',
            ),
            (
                '## Title-zhCN: Polestar\n',
                '## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）\n',
            ),
        ],
    ),
    (
        'Nav/Walk.lua',
        [
            (
                '''local STRAY = 25            -- yards off the path: ask again
local JOIN = 50             -- yards from a path's start: its first turn there, outdoors, is joining a road (Nav/Follow.lua)
local ASK_EVERY = 2         -- seconds between asks for the same goal
local ASK_FAR, ASK_FAR_EVERY = 2000, 10 -- yards left along the path past which a stray is asked again at most this often
local GOAL_MOVED = 1        -- yards: the goal is another one
local FAIL_RETRY, FAIL_MOVED, FAIL_AGAIN = 15, 5, 2 -- a failed search is asked again this late, this far away; a refusal for no policy reason once this soon''',
                '''local STRAY = 25            -- [kkowo-polestar-nav v7] yards off the path: ask again (自然容差 25，避免路线抖动折返)
local JOIN = 45             -- [kkowo-polestar-nav v7] yards from a path's start (温和接入大路)
local ASK_EVERY = 1.8       -- [kkowo-polestar-nav v7] seconds between asks for the same goal
local ASK_FAR, ASK_FAR_EVERY = 2000, 4.0 -- [kkowo-polestar-nav v7] 长路偏离后 4.0s 重算
local GOAL_MOVED = 1        -- yards: the goal is another one
local FAIL_RETRY, FAIL_MOVED, FAIL_AGAIN = 6, 4, 1.8 -- [kkowo-polestar-nav v7] 寻路失败后适度加快重试''',
            ),
            (
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\tlocal ax0, ay0 = Walk.askX, Walk.askY
\tlocal moved = not ax0 or (px - ax0) * (px - ax0) + (py - ay0) * (py - ay0) > FAIL_MOVED * FAIL_MOVED
\tif moved and fstate.off > STRAY and not fstate.sighted and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\tlocal ax0, ay0 = Walk.askX, Walk.askY
\tlocal moved = not ax0 or (px - ax0) * (px - ax0) + (py - ay0) * (py - ay0) > FAIL_MOVED * FAIL_MOVED
\t-- [kkowo-polestar-nav v7] 保留 0.4.4+ moved 防原地重算，偏离超过 42 码时再无视 fstate.sighted 重算
\tif moved and (fstate.off > 42 or (fstate.off > STRAY and not fstate.sighted)) and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
            ),
        ],
    ),
    (
        'Nav/Follow.lua',
        [
            (
                '''local PAD = 20         -- yards: path points this close to the line to the aim lie on the way (a road's wiggles)
local CORNER_PAD = 10  -- yards: how far the aim may cut inside a real corner''',
                '''local PAD = 16         -- [kkowo-polestar-nav v7] 温和道路走廊容差（原 20），兼顾顺滑与山路
local CORNER_PAD = 8   -- [kkowo-polestar-nav v7] 温和拐角内切（原 10）''',
            ),
            (
                '''local OPEN = 100       -- yards beside the path the player may run with the arrow aiming ahead by sight (open ground)
local SIGHT_AHEAD = 150 -- yards along the path past the projection the sight aim may lie''',
                '''local OPEN = 85        -- [kkowo-polestar-nav v7] 保留开阔地自然直瞄（原 100），避免强行绕回大路
local SIGHT_AHEAD = 120 -- [kkowo-polestar-nav v7] 自然前瞻距离（原 150）''',
            ),
            (
                '''local LOOK_AHEAD = 40  -- yards along the path the aim may lie ahead on it, at a point the player can walk to straight (open ground)
local SMOOTH_SPAN = 150 -- yards: the longest straightened line''',
                '''local LOOK_AHEAD = 38  -- [kkowo-polestar-nav v7] 路上直线前瞻（原 40）
local SMOOTH_SPAN = 120 -- [kkowo-polestar-nav v7] 温和路径平滑跨度（原 150），消除碎折线''',
            ),
        ],
    ),
    (
        'Core/Engine.lua',
        [
            (
                '''local Spots = {
\tSWITCH = 40, -- yards
\tLEAVE = 4, -- yards past the arrival radius
\tFORGET = 300, -- seconds a visited spot is skipped
\tABOVE = 1, -- levels above the player a spot's mobs may be
\tDWELL = 7, -- seconds in a place with no progress before the arrow moves on
\tSTILL = 10, -- yards the player may move while a dwell is counted''',
                '''ns._kkowoNavOpt = true -- [kkowo-polestar-nav v7]
local Spots = {
\tSWITCH = 25, -- [kkowo-polestar-nav v7] yards (原 40，更灵敏切换就近怪区)
\tLEAVE = 4, -- yards past the arrival radius
\tFORGET = 90, -- [kkowo-polestar-nav v7] seconds (原 300，缩短拉黑时长)
\tABOVE = 3, -- [kkowo-polestar-nav v7] levels (原 1，避免怪高 2 级就跳过脚下怪区)
\tDWELL = 20, -- [kkowo-polestar-nav v7] seconds (原 7，避免喝水/找怪/等刷新 7 秒被踢去别区)
\tSTILL = 10, -- yards the player may move while a dwell is counted''',
            ),
            (
                '''\tlocal function fresh(s)
\t\tif Spots.isLeft(goal, s, now) then return false end
\t\t-- Ground worked lately (a camp cleared) counts as visited unless the
\t\t-- player is on it, where it holds; moving on after a dwell, always.
\t\tif not exact and Own.workedNear(goal, s, now) then
\t\t\tlocal d = not moveOn and c and Spots.edge(goal, s, c, px, py)
\t\t\tif not (d and d <= reach + Spots.SWITCH) then return false end
\t\tend
\t\tlocal t = (spread or moveOn) and Spots.seen[s]
\t\tif not t or now - t > Spots.FORGET then return true end
\t\tif moveOn or not c or exact then return false end
\t\tlocal d = Spots.edge(goal, s, c, px, py)
\t\treturn d ~= nil and d <= reach
\tend
\t-- Nearest fresh spot (unknown distances rank after known ones, in order
\t-- from the current spot); with none fresh, the one visited longest ago.
\tlocal at = 0
\tfor i, s in ipairs(spots) do
\t\tif s == cur then at = i end
\tend
\tlocal best, bestKey, old, oldT
\tfor i, s in ipairs(spots) do
\t\tif not (moveOn and s == cur) and (manual or not s.alt) and not (cap and (s.lvl or lvl or 0) > cap) then''',
                '''\tlocal function fresh(s)
\t\tif Spots.isLeft(goal, s, now) then return false end
\t\t-- [kkowo-polestar-nav v7] 仅对 spread 巡逻搜索点按 workedNear 跳过；普通刷怪营地刚打过怪说明此地有怪，不拉黑
\t\tif spread and not exact and Own.workedNear(goal, s, now) then
\t\t\tlocal d = not moveOn and c and Spots.edge(goal, s, c, px, py)
\t\t\tif not (d and d <= reach + Spots.SWITCH) then return false end
\t\tend
\t\tlocal t = (spread or moveOn) and Spots.seen[s]
\t\tif not t or now - t > Spots.FORGET then return true end
\t\tif moveOn or not c or exact then return false end
\t\tlocal d = Spots.edge(goal, s, c, px, py)
\t\treturn d ~= nil and d <= reach
\tend
\t-- Nearest fresh spot (unknown distances rank after known ones, in order
\t-- from the current spot); with none fresh, the one visited longest ago.
\tlocal at = 0
\tfor i, s in ipairs(spots) do
\t\tif s == cur then at = i end
\tend
\tlocal best, bestKey, old, oldT
\tfor i, s in ipairs(spots) do
\t\t-- [kkowo-polestar-nav v7] 玩家正位于或紧邻备选怪区（alt，<= 48 码）时纳入自动候选，不再硬拖去远处主点
\t\tlocal altNear = s.alt and not moveOn and c and (Spots.edge(goal, s, c, px, py) or 1e9) <= reach + 40
\t\tif not (moveOn and s == cur) and (manual or not s.alt or altNear) and not (cap and (s.lvl or lvl or 0) > cap) then''',
            ),
        ],
    ),
    (
        'Core/Materials.lua',
        [
            (
                '''function Materials.AuctionFrame()
\tif shown(AuctionHouseFrame) then return AuctionHouseFrame end
\tif shown(AuctionFrame) then return AuctionFrame end
end

local function nativeSearch()
\tlocal AH = C_AuctionHouse
\tif not (shown(AuctionHouseFrame) and AH and AH.MakeItemKey and AH.GetItemKeyInfo) then return false end
\tif ns.GamepadUI() then return AH.SendBrowseQuery ~= nil end
\treturn AuctionHouseFrame.SelectBrowseResult ~= nil
end

local function auctionatorSearch()
\tif ns.GamepadUI() then return nil end
\tlocal api = Auctionator and Auctionator.API and Auctionator.API.v1
\treturn api and api.MultiSearchAdvanced
end

function Materials.CanSearch()
\treturn not not (nativeSearch() or (Materials.AuctionFrame() and auctionatorSearch()))
end''',
                '''-- [kkowo-polestar-nav v7] 接入 DaylightUI 拍卖行：DUI 接管拍卖行时优先锚定并搜索 DaylightUIAuctionHouse
local function daylightSearch()
\tlocal D = _G.DaylightUI
\tif type(D) == "table" and type(D.AuctionHouseShown) == "function"
\t\tand type(D.AuctionHouseSearch) == "function" and D.AuctionHouseShown() then
\t\treturn D
\tend
end

function Materials.AuctionFrame()
\tif daylightSearch() and shown(_G.DaylightUIAuctionHouse) then return _G.DaylightUIAuctionHouse end
\tif shown(AuctionHouseFrame) then return AuctionHouseFrame end
\tif shown(AuctionFrame) then return AuctionFrame end
end

local function nativeSearch()
\tif daylightSearch() then return false end
\tlocal AH = C_AuctionHouse
\tif not (shown(AuctionHouseFrame) and AH and AH.MakeItemKey and AH.GetItemKeyInfo) then return false end
\tif ns.GamepadUI() then return AH.SendBrowseQuery ~= nil end
\treturn AuctionHouseFrame.SelectBrowseResult ~= nil
end

local function auctionatorSearch()
\tif ns.GamepadUI() then return nil end
\tlocal api = Auctionator and Auctionator.API and Auctionator.API.v1
\treturn api and api.MultiSearchAdvanced
end

function Materials.CanSearch()
\treturn not not (daylightSearch() or nativeSearch() or (Materials.AuctionFrame() and auctionatorSearch()))
end''',
            ),
            (
                '''function Materials.Search(item, count)
\tif type(item) ~= "number" or not Materials.AuctionFrame() then return false end
\tcount = max(1, count or 1)
\tif nativeSearch() then''',
                '''-- [kkowo-polestar-nav v7] DaylightUI 拍卖行一键搜索（自动按 itemID 展开目标行并预填数量；未缓存物品等回调重试）
local function daylightOpen(dui, item, count, noRetry)
\tlocal name = Compat.GetItemName(item)
\tlocal AH = C_AuctionHouse
\tif not name and AH and AH.MakeItemKey and AH.GetItemKeyInfo then
\t\tlocal info = AH.GetItemKeyInfo(AH.MakeItemKey(item))
\t\tif type(info) == "table" and type(info.itemName) == "string" and info.itemName ~= "" then
\t\t\tname = info.itemName
\t\tend
\tend
\tif not name then
\t\tif noRetry then
\t\t\tsearching[item] = nil
\t\t\treturn false
\t\tend
\t\tkeyWait = item
\t\tsearching[item] = count
\t\tif C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(item) end
\t\treturn true
\tend
\tkeyWait = nil
\tsearching[item] = count
\treturn dui.AuctionHouseSearch(name, item, count) ~= false
end

function Materials.Search(item, count)
\tif type(item) ~= "number" or not Materials.AuctionFrame() then return false end
\tcount = max(1, count or 1)
\tlocal dui = daylightSearch()
\tif dui then return daylightOpen(dui, item, count, false) end
\tif nativeSearch() then''',
            ),
            (
                '''ns.RegisterEvent("ITEM_KEY_ITEM_INFO_RECEIVED", function(_, item)
\tif keyWait and Compat.Readable(item) == keyWait and nativeSearch() then openItem(keyWait) end
end)''',
                '''-- [kkowo-polestar-nav v7] 物品名称异步加载就绪后，补发 DaylightUI 拍卖行搜索
local function retryDaylight(item)
\tlocal dui = keyWait and daylightSearch()
\tif not (dui and Compat.Readable(item) == keyWait) then return false end
\tlocal id, cnt = keyWait, searching[keyWait] or 1
\tkeyWait = nil
\tdaylightOpen(dui, id, cnt, true)
\treturn true
end
ns.RegisterEvent("ITEM_KEY_ITEM_INFO_RECEIVED", function(_, item)
\tif retryDaylight(item) then return end
\tif keyWait and Compat.Readable(item) == keyWait and nativeSearch() then openItem(keyWait) end
end)
ns.RegisterEvent("ITEM_DATA_LOAD_RESULT", function(_, item, ok)
\tif ok then retryDaylight(item) end
end)''',
            ),
        ],
    ),
]


def get_version(root):
    p = os.path.join(root, 'Polestar.toc')
    if os.path.isfile(p):
        m = re.search(
            r'^## Version:\s*(\S+)',
            open(p, encoding='utf-8-sig', errors='replace').read(),
            re.M,
        )
        if m:
            return m.group(1)
    return 'unknown'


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


def run(addon_dir=None, check_only=False, backup_root=None):
    if addon_dir is None:
        addon_dir = resolve_default_dir()
    if not os.path.isdir(addon_dir):
        return ('SKIPPED', f'未安装 Polestar（跳过）: {addon_dir}')
    broot = backup_root or BACKUP_ROOT
    ver = get_version(addon_dir)
    safe_ver = re.sub(r'[<>:"/\\|?*]', '_', ver)
    bdir = os.path.join(broot, f'Polestar_{safe_ver}_原版')

    pending_writes = []
    already = 0
    for rel, hunks in FILE_PATCHES:
        path = os.path.join(addon_dir, *rel.split('/'))
        if not os.path.exists(path):
            return ('MISSING', f'缺少文件: {rel} (v{ver})')
        text, crlf, has_bom = read_text(path)
        if all(new in text for _, new in hunks) and not any(m in text for m in OLD_MARKS):
            already += 1
            continue
        if MARK in text or any(m in text for m in OLD_MARKS):
            src = os.path.join(bdir, *rel.split('/'))
            if os.path.exists(src):
                cand_txt, cand_crlf, cand_bom = read_text(src)
                if MARK not in cand_txt and not any(m in cand_txt for m in OLD_MARKS):
                    text, crlf, has_bom = cand_txt, cand_crlf, cand_bom
                else:
                    return ('APPLIED_LEGACY', f'{rel} 已含旧版补丁 (v{ver})，且原版备份不可用')
            else:
                return ('APPLIED_LEGACY', f'{rel} 已含旧版补丁 (v{ver})；找不到纯净原版回溯源 ({bdir})')
        for idx, (old, new) in enumerate(hunks, 1):
            cnt = text.count(old)
            if cnt != 1:
                return ('ANCHOR_MISMATCH', f'{rel} 第 {idx} 段锚点匹配数={cnt}（Polestar 可能已更新）')
            text = text.replace(old, new, 1)
        pending_writes.append((rel, path, text, crlf, has_bom))

    if not pending_writes:
        return ('APPLIED', f'已应用 {MARK} ({already}/{len(FILE_PATCHES)} 个文件, v{ver})')
    if check_only:
        return ('READY', f'可安全应用 {MARK} ({len(pending_writes)}/{len(FILE_PATCHES)} 个文件待打, v{ver})')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    snap_dir = os.path.join(broot, f'Polestar_{safe_ver}_补丁前_{stamp}')
    for rel, path, text, crlf, has_bom in pending_writes:
        dst = os.path.join(bdir, *rel.split('/'))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        cur, _, _ = read_text(path)
        if not os.path.exists(dst) and MARK not in cur and not any(m in cur for m in OLD_MARKS):
            shutil.copy2(path, dst)
        else:
            s_dst = os.path.join(snap_dir, *rel.split('/'))
            os.makedirs(os.path.dirname(s_dst), exist_ok=True)
            shutil.copy2(path, s_dst)
        write_text(path, text, crlf, has_bom)
    return ('PATCHED', f'已成功打补丁 {MARK} ({len(pending_writes)} 个文件, v{ver})')


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    argv = list(sys.argv[1:])
    chk = '--check' in argv or '--dry-run' in argv or '--apply' not in argv
    addons_dir = None
    pos_args = []
    i = 0
    while i < len(argv):
        if argv[i] == '--addons-dir' and i + 1 < len(argv):
            addons_dir = argv[i + 1]
            i += 2
        elif argv[i] in ('--check', '--dry-run', '--apply'):
            i += 1
        else:
            pos_args.append(argv[i])
            i += 1
    target_dir = None
    if addons_dir is not None:
        target_dir = os.path.join(addons_dir, 'Polestar')
    elif pos_args:
        target_dir = pos_args[0]
    if not chk and target_dir is None and wow_running():
        print('[polestar_nav_optimize] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁。')
        sys.exit(2)
    status, msg = run(target_dir, check_only=chk)
    print(f'[polestar_nav_optimize] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1)
