# -*- coding: utf-8 -*-
"""
补丁：Polestar 导航重算提速 + 减少山路切弯 + 任务怪就近选点防赶人（v2，极简 3 文件版）
修改文件（全部自动备份到 backups\\Polestar_<版本>_原版\\）：
  1. Nav/Walk.lua   ：缩短偏离重算冷却（10s→2.5s / 2s→1s）、缩小 STRAY（25→18）、
                      偏离超过 32 码时无视 fstate.sighted 强制重算，走上正确道路立即贴合
  2. Nav/Follow.lua ：收紧山路过度拉直与切弯（SMOOTH_SPAN 150→65, SIGHT_AHEAD 150→75,
                      OPEN 100→45, PAD 20→12, CORNER_PAD 10→6）
  3. Core/Engine.lua：优化任务怪 Spots 选点（DWELL 7→20s, FORGET 300→90s, ABOVE 1→3, SWITCH 40→25），
                      普通刷怪营地不再因 workedNear 被拉黑，身处备选怪区（alt）时允许就近锁定，
                      并支持 kkowoUI 实时视野任务怪回调禁止 Own.dwelt 赶人
注：原 v1 中的 UI/DungeonToast.lua（350 行进入副本所在地图提醒）已整体迁入
    kkowoUI/Modules/PolestarNavPlus.lua 零补丁驱动，不再修改 DungeonToast.lua。
支持 --check 只读检测（apply_patches.py 统一调用 run(check_only=...)）。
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
MARK = '[kkowo-polestar-nav v5]'
OLD_MARKS = (
    '[kkowo-polestar-nav v1]',
    '[kkowo-polestar-nav v2]',
    '[kkowo-polestar-nav v3]',
    '[kkowo-polestar-nav v4]',
)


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

FILE_PATCHES = [
    (
        'Polestar.toc',
        [
            (
                '## Title: Polestar\n',
                '# [kkowo-polestar-nav v5]\n## Title: Polestar by kkowo\n',
            ),
            (
                '## Title-zhCN: Polestar\n',
                '## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）\n',
            ),
            (
                '## Title-zhTW: Polestar\n',
                '## Title-zhTW: Polestar by kkowo\n',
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
                '''local STRAY = 25            -- [kkowo-polestar-nav v5] yards off the path: ask again (回调至自然容差 25，避免路线抖动折返)
local JOIN = 45             -- [kkowo-polestar-nav v5] yards from a path's start (温和接入大路)
local ASK_EVERY = 1.8       -- [kkowo-polestar-nav v5] seconds between asks for the same goal
local ASK_FAR, ASK_FAR_EVERY = 2000, 4.0 -- [kkowo-polestar-nav v5] 长路偏离后 4.0s 重算
local GOAL_MOVED = 1        -- yards: the goal is another one
local FAIL_RETRY, FAIL_MOVED, FAIL_AGAIN = 6, 4, 1.8 -- [kkowo-polestar-nav v5] 寻路失败后适度加快重试''',
            ),
            (
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\tif fstate.off > STRAY and not fstate.sighted and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\t-- [kkowo-polestar-nav v5] 偏离超过 42 码时再无视 fstate.sighted 重算，避免正常绕障触发折返
\tif (fstate.off > 42 or (fstate.off > STRAY and not fstate.sighted)) and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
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
                '''local PAD = 16         -- [kkowo-polestar-nav v5] 温和道路走廊容差（原 20），兼顾顺滑与山路
local CORNER_PAD = 8   -- [kkowo-polestar-nav v5] 温和拐角内切（原 10）''',
            ),
            (
                '''local OPEN = 100       -- yards beside the path the player may run with the arrow aiming ahead by sight (open ground)
local SIGHT_AHEAD = 150 -- yards along the path past the projection the sight aim may lie''',
                '''local OPEN = 85        -- [kkowo-polestar-nav v5] 保留开阔地自然直瞄（原 100），避免强行绕回大路
local SIGHT_AHEAD = 120 -- [kkowo-polestar-nav v5] 自然前瞻距离（原 150）''',
            ),
            (
                '''local LOOK_AHEAD = 40  -- yards along the path the aim may lie ahead on it, at a point the player can walk to straight (open ground)
local SMOOTH_SPAN = 150 -- yards: the longest straightened line''',
                '''local LOOK_AHEAD = 38  -- [kkowo-polestar-nav v5] 路上直线前瞻（原 40）
local SMOOTH_SPAN = 120 -- [kkowo-polestar-nav v5] 温和路径平滑跨度（原 150），消除碎折线''',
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
                '''ns._kkowoNavOpt = true -- [kkowo-polestar-nav v5]
local Spots = {
\tSWITCH = 25, -- [kkowo-polestar-nav v5] yards (原 40，更灵敏切换就近怪区)
\tLEAVE = 4, -- yards past the arrival radius
\tFORGET = 90, -- [kkowo-polestar-nav v5] seconds (原 300，缩短拉黑时长)
\tABOVE = 3, -- [kkowo-polestar-nav v5] levels (原 1，避免怪高 2 级就跳过脚下怪区)
\tDWELL = 20, -- [kkowo-polestar-nav v5] seconds (原 7，避免喝水/找怪/等刷新 7 秒被踢去别区)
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
\t\t-- [kkowo-polestar-nav v5] 仅对 spread 巡逻搜索点按 workedNear 跳过；普通刷怪营地刚打过怪说明此地有怪，不拉黑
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
\t\t-- [kkowo-polestar-nav v5] 玩家正位于或紧邻备选怪区（alt，<= 48 码）时纳入自动候选，不再硬拖去远处主点
\t\tlocal altNear = s.alt and not moveOn and c and (Spots.edge(goal, s, c, px, py) or 1e9) <= reach + 40
\t\tif not (moveOn and s == cur) and (manual or not s.alt or altNear) and not (cap and (s.lvl or lvl or 0) > cap) then''',
            ),
            (
                '''\tif Own.workedNear(goal, place, now) then return false end
\tif now - st.since < Spots.DWELL then return false end
\tSpots.left[place], Spots.seen[place] = now, now''',
                '''\tif Own.workedNear(goal, place, now) then return false end
\t-- [kkowo-polestar-nav v5] 周围视野/目标存在存活任务怪时重置停留计时，绝不把玩家从怪堆里赶走
\tif type(_G.kkowoUI_PolestarHasNearbyQuestMob) == "function" then
\t\tlocal okNear, hasMob = pcall(_G.kkowoUI_PolestarHasNearbyQuestMob, goal)
\t\tif okNear and not (issecretvalue and issecretvalue(hasMob)) and hasMob == true then
\t\t\tst.since, st.x, st.y = now, px, py
\t\t\treturn false
\t\tend
\tend
\tif now - st.since < Spots.DWELL then return false end
\tSpots.left[place], Spots.seen[place] = now, now''',
            ),
        ],
    ),
    (
        'Maps/MobMarkers.lua',
        [
            (
                '''local mmDots, mmPlaced = {}, 0
local mmOn = false''',
                '''local mmDots, mmPlaced = {}, 0 -- [kkowo-polestar-nav v5] 战斗安全对象池，消除小地图新建帧触发 ADDON_ACTION_BLOCKED
local mmOn = false
local mmCombatDeferred = false''',
            ),
            (
                '''\t\t\t\t\t\t\tn = n + 1
\t\t\t\t\t\t\tlocal f = mmDots[n]
\t\t\t\t\t\t\tif not f then
\t\t\t\t\t\t\t\tf = newDot(Minimap)
\t\t\t\t\t\t\t\tf:SetFrameLevel(Minimap:GetFrameLevel() + 5)
\t\t\t\t\t\t\t\tmmDots[n] = f
\t\t\t\t\t\t\tend
\t\t\t\t\t\t\tpaint(f, m, size)
\t\t\t\t\t\t\tf:SetAlpha(look.mmAlpha)
\t\t\t\t\t\t\tf:SetPoint("CENTER", Minimap, "CENTER", x, y)
\t\t\t\t\t\t\tif not f:IsShown() then f:Show() end''',
                '''\t\t\t\t\t\t\tlocal f = mmDots[n + 1]
\t\t\t\t\t\t\tif not f then
\t\t\t\t\t\t\t\t-- [kkowo-polestar-nav v5] 战斗中禁止在受保护 Minimap 下新建交互帧，延后至脱战补绘
\t\t\t\t\t\t\t\tif InCombatLockdown and InCombatLockdown() then
\t\t\t\t\t\t\t\t\tmmCombatDeferred = true
\t\t\t\t\t\t\t\telse
\t\t\t\t\t\t\t\t\tf = newDot(Minimap)
\t\t\t\t\t\t\t\t\tf:SetFrameLevel(Minimap:GetFrameLevel() + 5)
\t\t\t\t\t\t\t\t\tmmDots[n + 1] = f
\t\t\t\t\t\t\t\tend
\t\t\t\t\t\t\tend
\t\t\t\t\t\t\tif f then
\t\t\t\t\t\t\t\tn = n + 1
\t\t\t\t\t\t\t\tpaint(f, m, size)
\t\t\t\t\t\t\t\tf:SetAlpha(look.mmAlpha)
\t\t\t\t\t\t\t\tf:SetPoint("CENTER", Minimap, "CENTER", x, y)
\t\t\t\t\t\t\t\tif not f:IsShown() then f:Show() end
\t\t\t\t\t\t\tend''',
            ),
            (
                '''ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
\tif not passPending then return end
\tlocal list = passPending
\tpassPending = nil
\tfor f in pairs(list) do passRightButton(f) end
end)''',
                '''ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
\t-- [kkowo-polestar-nav v5] 脱战补齐穿透权限并重绘战斗期延后的小地图标记
\tif passPending then
\t\tlocal list = passPending
\t\tpassPending = nil
\t\tfor f in pairs(list) do passRightButton(f) end
\tend
\tif mmCombatDeferred then
\t\tmmCombatDeferred = false
\t\tminimapRedraw()
\tend
end)''',
            ),
        ],
    ),
]

# 兼容 Polestar 0.4.4.1+ 的演进锚点（保留 0.4.4.1 新增的 moved 驻留防重算与新版 minimapRedraw）
ALT_HUNKS = {
    ('Nav/Walk.lua', 2): [
        (
            '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\tlocal ax0, ay0 = Walk.askX, Walk.askY
\tlocal moved = not ax0 or (px - ax0) * (px - ax0) + (py - ay0) * (py - ay0) > FAIL_MOVED * FAIL_MOVED
\tif moved and fstate.off > STRAY and not fstate.sighted and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
            '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\tlocal ax0, ay0 = Walk.askX, Walk.askY
\tlocal moved = not ax0 or (px - ax0) * (px - ax0) + (py - ay0) * (py - ay0) > FAIL_MOVED * FAIL_MOVED
\t-- [kkowo-polestar-nav v5] 保留 0.4.4+ moved 防原地重算，偏离超过 42 码时再无视 fstate.sighted 重算
\tif moved and (fstate.off > 42 or (fstate.off > STRAY and not fstate.sighted)) and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
        ),
    ],
    ('Maps/MobMarkers.lua', 3): [
        (
            '''function minimapRedraw()
\tif mmOn or mmPlaced > 0 then drawMinimap() end
end''',
            '''function minimapRedraw()
\tif mmOn or mmPlaced > 0 then drawMinimap() end
end
-- [kkowo-polestar-nav v5] 脱战重绘战斗期延后的小地图标记
ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
\tif mmCombatDeferred then
\t\tmmCombatDeferred = false
\t\tminimapRedraw()
\tend
end)''',
        ),
    ],
}


# 支持从 v2/v3/v4 及旧英文标题 v5 原地无损升级至 v5（清理旧注释与统一中文标题）
LEGACY_UPGRADES = [
    {
        'Polestar.toc': [
            ('## Title-zhCN: Polestar by kkowo\n', '## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）\n'),
        ],
    },
    {
        'Polestar.toc': [
            ('# [kkowo-polestar-nav v4]\n## Title: Polestar by kkowo\n', '# [kkowo-polestar-nav v5]\n## Title: Polestar by kkowo\n'),
            ('## Title-zhCN: Polestar by kkowo\n', '## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）\n'),
        ],
        'Nav/Walk.lua': [
            (
                '''local STRAY = 25            -- [kkowo-polestar-nav v4] yards off the path: ask again (回调至自然容差 25，避免路线抖动折返)
local JOIN = 45             -- [kkowo-polestar-nav v4] yards from a path's start (温和接入大路)
local ASK_EVERY = 1.8       -- [kkowo-polestar-nav v4] seconds between asks for the same goal
local ASK_FAR, ASK_FAR_EVERY = 2000, 4.0 -- [kkowo-polestar-nav v4] 长路偏离后 4.0s 重算
local GOAL_MOVED = 1        -- yards: the goal is another one
local FAIL_RETRY, FAIL_MOVED, FAIL_AGAIN = 6, 4, 1.8 -- [kkowo-polestar-nav v4] 寻路失败后适度加快重试''',
                FILE_PATCHES[1][1][0][1],
            ),
            (
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\t-- [kkowo-polestar-nav v4] 偏离超过 42 码时再无视 fstate.sighted 重算，避免正常绕障触发折返
\tif (fstate.off > 42 or (fstate.off > STRAY and not fstate.sighted)) and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
                FILE_PATCHES[1][1][1][1],
            ),
        ],
        'Nav/Follow.lua': [
            (
                '''local PAD = 16         -- [kkowo-polestar-nav v4] 温和道路走廊容差（原 20），兼顾顺滑与山路
local CORNER_PAD = 8   -- [kkowo-polestar-nav v4] 温和拐角内切（原 10）''',
                FILE_PATCHES[2][1][0][1],
            ),
            (
                '''local OPEN = 85        -- [kkowo-polestar-nav v4] 保留开阔地自然直瞄（原 100），避免强行绕回大路
local SIGHT_AHEAD = 120 -- [kkowo-polestar-nav v4] 自然前瞻距离（原 150）''',
                FILE_PATCHES[2][1][1][1],
            ),
            (
                '''local LOOK_AHEAD = 38  -- [kkowo-polestar-nav v4] 路上直线前瞻（原 40）
local SMOOTH_SPAN = 120 -- [kkowo-polestar-nav v4] 温和路径平滑跨度（原 150），消除碎折线''',
                FILE_PATCHES[2][1][2][1],
            ),
        ],
        'Core/Engine.lua': [
            (
                '''ns._kkowoNavOpt = true -- [kkowo-polestar-nav v4]
local Spots = {
\tSWITCH = 25, -- [kkowo-polestar-nav v4] yards (原 40，更灵敏切换就近怪区)
\tLEAVE = 4, -- yards past the arrival radius
\tFORGET = 90, -- [kkowo-polestar-nav v4] seconds (原 300，缩短拉黑时长)
\tABOVE = 3, -- [kkowo-polestar-nav v4] levels (原 1，避免怪高 2 级就跳过脚下怪区)
\tDWELL = 20, -- [kkowo-polestar-nav v4] seconds (原 7，避免喝水/找怪/等刷新 7 秒被踢去别区)
\tSTILL = 10, -- yards the player may move while a dwell is counted''',
                FILE_PATCHES[3][1][0][1],
            ),
            (
                '''\tlocal function fresh(s)
\t\tif Spots.isLeft(goal, s, now) then return false end
\t\t-- [kkowo-polestar-nav v4] 仅对 spread 巡逻搜索点按 workedNear 跳过；普通刷怪营地刚打过怪说明此地有怪，不拉黑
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
\t\t-- [kkowo-polestar-nav v4] 玩家正位于或紧邻备选怪区（alt，<= 48 码）时纳入自动候选，不再硬拖去远处主点
\t\tlocal altNear = s.alt and not moveOn and c and (Spots.edge(goal, s, c, px, py) or 1e9) <= reach + 40
\t\tif not (moveOn and s == cur) and (manual or not s.alt or altNear) and not (cap and (s.lvl or lvl or 0) > cap) then''',
                FILE_PATCHES[3][1][1][1],
            ),
            (
                '''\tif Own.workedNear(goal, place, now) then return false end
\t-- [kkowo-polestar-nav v4] 周围视野/目标存在存活任务怪时重置停留计时，绝不把玩家从怪堆里赶走
\tif type(_G.kkowoUI_PolestarHasNearbyQuestMob) == "function" then
\t\tlocal okNear, hasMob = pcall(_G.kkowoUI_PolestarHasNearbyQuestMob, goal)
\t\tif okNear and not (issecretvalue and issecretvalue(hasMob)) and hasMob == true then
\t\t\tst.since, st.x, st.y = now, px, py
\t\t\treturn false
\t\tend
\tend
\tif now - st.since < Spots.DWELL then return false end
\tSpots.left[place], Spots.seen[place] = now, now''',
                FILE_PATCHES[3][1][2][1],
            ),
        ],
    },
    {
        'Polestar.toc': [
            ('# [kkowo-polestar-nav v3]\n## Title: Polestar by kkowo\n', '# [kkowo-polestar-nav v5]\n## Title: Polestar by kkowo\n'),
            ('## Title-zhCN: Polestar by kkowo\n', '## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）\n'),
        ],
        'Nav/Walk.lua': [
            (
                '''local STRAY = 18            -- [kkowo-polestar-nav v3] yards off the path: ask again (原 25)
local JOIN = 30             -- [kkowo-polestar-nav v3] yards from a path's start (原 50，避免斜穿山坡)
local ASK_EVERY = 1.0       -- [kkowo-polestar-nav v3] seconds between asks for the same goal (原 2)
local ASK_FAR, ASK_FAR_EVERY = 2000, 2.5 -- [kkowo-polestar-nav v3] 长路偏离后最快 2.5s 重算（原 10s）
local GOAL_MOVED = 1        -- yards: the goal is another one
local FAIL_RETRY, FAIL_MOVED, FAIL_AGAIN = 4, 4, 1.5 -- [kkowo-polestar-nav v3] 寻路失败后更快重试（原 15, 5, 2）''',
                FILE_PATCHES[1][1][0][1],
            ),
            (
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\t-- [kkowo-polestar-nav v3] 偏离超过 32 码时无视 fstate.sighted 强制重算，走上正确山路后立刻贴合新路线
\tif (fstate.off > 32 or (fstate.off > STRAY and not fstate.sighted)) and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
                FILE_PATCHES[1][1][1][1],
            ),
        ],
        'Nav/Follow.lua': [
            (
                '''local PAD = 12         -- [kkowo-polestar-nav v3] 收紧道路走廊容差（原 20），减少山路切弯
local CORNER_PAD = 6   -- [kkowo-polestar-nav v3] 减少拐角内切（原 10）''',
                FILE_PATCHES[2][1][0][1],
            ),
            (
                '''local OPEN = 45        -- [kkowo-polestar-nav v3] 缩小允许离路直瞄的范围（原 100），避免走上另一条路不重算
local SIGHT_AHEAD = 75 -- [kkowo-polestar-nav v3] 缩短直线前瞻距离（原 150），贴合弯道与山路''',
                FILE_PATCHES[2][1][1][1],
            ),
            (
                '''local LOOK_AHEAD = 32  -- [kkowo-polestar-nav v3] 路上直线前瞻（原 40）
local SMOOTH_SPAN = 65 -- [kkowo-polestar-nav v3] 限制路径拉直跨度（原 150），保留山路与盘山拐弯''',
                FILE_PATCHES[2][1][2][1],
            ),
        ],
        'Core/Engine.lua': [
            (
                '''ns._kkowoNavOpt = true -- [kkowo-polestar-nav v3]
local Spots = {
\tSWITCH = 25, -- [kkowo-polestar-nav v3] yards (原 40，更灵敏切换就近怪区)
\tLEAVE = 4, -- yards past the arrival radius
\tFORGET = 90, -- [kkowo-polestar-nav v3] seconds (原 300，缩短拉黑时长)
\tABOVE = 3, -- [kkowo-polestar-nav v3] levels (原 1，避免怪高 2 级就跳过脚下怪区)
\tDWELL = 20, -- [kkowo-polestar-nav v3] seconds (原 7，避免喝水/找怪/等刷新 7 秒被踢去别区)
\tSTILL = 10, -- yards the player may move while a dwell is counted''',
                FILE_PATCHES[3][1][0][1],
            ),
            (
                '''\tlocal function fresh(s)
\t\tif Spots.isLeft(goal, s, now) then return false end
\t\t-- [kkowo-polestar-nav v3] 仅对 spread 巡逻搜索点按 workedNear 跳过；普通刷怪营地刚打过怪说明此地有怪，不拉黑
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
\t\t-- [kkowo-polestar-nav v3] 玩家正位于或紧邻备选怪区（alt，<= 48 码）时纳入自动候选，不再硬拖去远处主点
\t\tlocal altNear = s.alt and not moveOn and c and (Spots.edge(goal, s, c, px, py) or 1e9) <= reach + 40
\t\tif not (moveOn and s == cur) and (manual or not s.alt or altNear) and not (cap and (s.lvl or lvl or 0) > cap) then''',
                FILE_PATCHES[3][1][1][1],
            ),
            (
                '''\tif Own.workedNear(goal, place, now) then return false end
\t-- [kkowo-polestar-nav v3] 周围视野/目标存在存活任务怪时重置停留计时，绝不把玩家从怪堆里赶走
\tif type(_G.kkowoUI_PolestarHasNearbyQuestMob) == "function" then
\t\tlocal okNear, hasMob = pcall(_G.kkowoUI_PolestarHasNearbyQuestMob, goal)
\t\tif okNear and not (issecretvalue and issecretvalue(hasMob)) and hasMob == true then
\t\t\tst.since, st.x, st.y = now, px, py
\t\t\treturn false
\t\tend
\tend
\tif now - st.since < Spots.DWELL then return false end
\tSpots.left[place], Spots.seen[place] = now, now''',
                FILE_PATCHES[3][1][2][1],
            ),
        ],
    },
    {
        'Polestar.toc': [
            ('# [kkowo-polestar-nav v2]\n## Title: Polestar by kkowo\n', '# [kkowo-polestar-nav v5]\n## Title: Polestar by kkowo\n'),
            ('## Title-zhCN: Polestar by kkowo\n', '## Title-zhCN: |cff74b9ff北极星任务导航|r（kkowoUI 优化版）\n'),
        ],
        'Nav/Walk.lua': [
            (
                '''local STRAY = 18            -- [kkowo-polestar-nav v2] yards off the path: ask again (原 25)
local JOIN = 30             -- [kkowo-polestar-nav v2] yards from a path's start (原 50，避免斜穿山坡)
local ASK_EVERY = 1.0       -- [kkowo-polestar-nav v2] seconds between asks for the same goal (原 2)
local ASK_FAR, ASK_FAR_EVERY = 2000, 2.5 -- [kkowo-polestar-nav v2] 长路偏离后最快 2.5s 重算（原 10s）
local GOAL_MOVED = 1        -- yards: the goal is another one
local FAIL_RETRY, FAIL_MOVED, FAIL_AGAIN = 4, 4, 1.5 -- [kkowo-polestar-nav v2] 寻路失败后更快重试（原 15, 5, 2）''',
                FILE_PATCHES[1][1][0][1],
            ),
            (
                '''\tlocal every = lastLeft > ASK_FAR and ASK_FAR_EVERY or ASK_EVERY
\t-- [kkowo-polestar-nav v1] 偏离超过 32 码时无视 fstate.sighted 强制重算，走上正确山路后立刻贴合新路线
\tif (fstate.off > 32 or (fstate.off > STRAY and not fstate.sighted)) and token == nil and not wanted and GetTime() - askedAt >= every then ask(P, pc, px, py) end
\treturn pc, ax, ay, lastLeft''',
                FILE_PATCHES[1][1][1][1],
            ),
        ],
        'Nav/Follow.lua': [
            (
                '''local PAD = 12         -- [kkowo-polestar-nav v2] 收紧道路走廊容差（原 20），减少山路切弯
local CORNER_PAD = 6   -- [kkowo-polestar-nav v2] 减少拐角内切（原 10）''',
                FILE_PATCHES[2][1][0][1],
            ),
            (
                '''local OPEN = 45        -- [kkowo-polestar-nav v1] 缩小允许离路直瞄的范围（原 100），避免走上另一条路不重算
local SIGHT_AHEAD = 75 -- [kkowo-polestar-nav v1] 缩短直线前瞻距离（原 150），贴合弯道与山路''',
                FILE_PATCHES[2][1][1][1],
            ),
            (
                '''local LOOK_AHEAD = 32  -- [kkowo-polestar-nav v1] 路上直线前瞻（原 40）
local SMOOTH_SPAN = 65 -- [kkowo-polestar-nav v1] 限制路径拉直跨度（原 150），保留山路与盘山拐弯''',
                FILE_PATCHES[2][1][2][1],
            ),
        ],
        'Core/Engine.lua': [
            (
                '''ns._kkowoNavOpt = true -- [kkowo-polestar-nav v2]
local Spots = {
\tSWITCH = 25, -- [kkowo-polestar-nav v2] yards (原 40，更灵敏切换就近怪区)
\tLEAVE = 4, -- yards past the arrival radius
\tFORGET = 90, -- [kkowo-polestar-nav v2] seconds (原 300，缩短拉黑时长)
\tABOVE = 3, -- [kkowo-polestar-nav v2] levels (原 1，避免怪高 2 级就跳过脚下怪区)
\tDWELL = 20, -- [kkowo-polestar-nav v2] seconds (原 7，避免喝水/找怪/等刷新 7 秒被踢去别区)
\tSTILL = 10, -- yards the player may move while a dwell is counted''',
                FILE_PATCHES[3][1][0][1],
            ),
            (
                '''\tlocal function fresh(s)
\t\tif Spots.isLeft(goal, s, now) then return false end
\t\t-- [kkowo-polestar-nav v1] 仅对 spread 巡逻搜索点按 workedNear 跳过；普通刷怪营地刚打过怪说明此地有怪，不拉黑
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
\t\t-- [kkowo-polestar-nav v1] 玩家正位于或紧邻备选怪区（alt，<= 48 码）时纳入自动候选，不再硬拖去远处主点
\t\tlocal altNear = s.alt and not moveOn and c and (Spots.edge(goal, s, c, px, py) or 1e9) <= reach + 40
\t\tif not (moveOn and s == cur) and (manual or not s.alt or altNear) and not (cap and (s.lvl or lvl or 0) > cap) then''',
                FILE_PATCHES[3][1][1][1],
            ),
            (
                '''\tif Own.workedNear(goal, place, now) then return false end
\t-- [kkowo-polestar-nav v1] 周围视野/目标存在存活任务怪时重置停留计时，绝不把玩家从怪堆里赶走
\tif type(_G.kkowoUI_PolestarHasNearbyQuestMob) == "function" then
\t\tlocal okNear, hasMob = pcall(_G.kkowoUI_PolestarHasNearbyQuestMob, goal)
\t\tif okNear and hasMob then
\t\t\tst.since, st.x, st.y = now, px, py
\t\t\treturn false
\t\tend
\tend
\tif now - st.since < Spots.DWELL then return false end
\tSpots.left[place], Spots.seen[place] = now, now''',
                FILE_PATCHES[3][1][2][1],
            ),
        ],
    },
]


def get_version(root):
    for n in os.listdir(root):
        if n.endswith('.toc'):
            m = re.search(
                r'^## Version:\s*(\S+)',
                open(os.path.join(root, n), encoding='utf-8-sig', errors='replace').read(),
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


def run(addon_dir=None, check_only=False):
    if addon_dir is None:
        addon_dir = os.path.join(os.environ.get('WOW_FOREVER_DIR', WOW_ROOT), 'Interface', 'AddOns', 'Polestar')
    if not os.path.isdir(addon_dir):
        return ('MISSING', f'未找到目录: {addon_dir}')
    ver = get_version(addon_dir)
    bdir = os.path.join(BACKUP_ROOT, f'Polestar_{ver}_原版')

    pending_writes = []
    already = 0
    for rel, hunks in FILE_PATCHES:
        path = os.path.join(addon_dir, *rel.split('/'))
        if not os.path.exists(path):
            return ('MISSING', f'缺少文件: {rel} (v{ver})')
        text, crlf, has_bom = read_text(path)
        def _hunk_variants(idx_1, primary_pair):
            return [primary_pair] + list(ALT_HUNKS.get((rel, idx_1), ()))

        if all(
            any(new in text for _, new in _hunk_variants(idx_1, pair))
            for idx_1, pair in enumerate(hunks, 1)
        ) and not any(m in text for m in OLD_MARKS):
            already += 1
            continue
        if MARK in text or any(m in text for m in OLD_MARKS):
            src = os.path.join(bdir, *rel.split('/'))
            if os.path.exists(src):
                text, crlf, has_bom = read_text(src)
            else:
                upgraded = False
                for up_map in LEGACY_UPGRADES:
                    up = up_map.get(rel)
                    if up and all(text.count(o) == 1 for o, _ in up):
                        cand = text
                        for o, n in up:
                            cand = cand.replace(o, n, 1)
                        if all(
                            any(new in cand for _, new in _hunk_variants(idx_1, pair))
                            for idx_1, pair in enumerate(hunks, 1)
                        ) and not any(m in cand for m in OLD_MARKS):
                            pending_writes.append((rel, path, cand, crlf, has_bom))
                            upgraded = True
                            break
                if upgraded:
                    continue
                return ('APPLIED_LEGACY', f'{rel} 已含旧版补丁 (v{ver})；下次 Polestar 更新后自动应用新版 {MARK}')
        for idx, pair in enumerate(hunks, 1):
            matched = None
            last_cnt = 0
            for old, new in _hunk_variants(idx, pair):
                cnt = text.count(old)
                if cnt == 1:
                    matched = (old, new)
                    break
                if cnt > last_cnt:
                    last_cnt = cnt
            if not matched:
                return ('ANCHOR_MISMATCH', f'{rel} 第 {idx} 段锚点匹配数={last_cnt}（Polestar 可能已更新）')
            text = text.replace(matched[0], matched[1], 1)
        pending_writes.append((rel, path, text, crlf, has_bom))

    if not pending_writes:
        return ('APPLIED', f'已应用 {MARK} ({already}/{len(FILE_PATCHES)} 个文件, v{ver})')
    if check_only:
        return ('READY', f'可安全应用 {MARK} ({len(pending_writes)}/{len(FILE_PATCHES)} 个文件待打, v{ver})')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    snap_dir = os.path.join(BACKUP_ROOT, f'Polestar_{ver}_补丁前_{stamp}')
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
    chk = '--check' in sys.argv
    args = [a for a in sys.argv[1:] if a != '--check']
    if not chk and wow_running():
        print('[polestar_nav_optimize] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁。')
        sys.exit(2)
    status, msg = run(args[0] if args else None, check_only=chk)
    print(f'[polestar_nav_optimize] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED') else 1)
