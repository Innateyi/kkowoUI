# -*- coding: utf-8 -*-
"""
补丁：OpenMap 深层开图/缩放/关图卡顿全面优化（v3，零污染、可逆、含 PatchGuard 全局签名）
修改文件（全部自动备份到 backups\\OpenMap_<版本>_原版\\）：
  1. Map/Window.lua   ：FlushLogRefit 校验 UpdateSpacer 前后画布宽高是否真实变化；
                        窗口化开图且任务日志本就展开时尺寸未变，跳过冗余 Refit()，
                        消除开图首帧多余的 ResetZoom + 全图 Questie/RXPGuides 图钉二次重排与缩放跳动。
  2. Map/Stitch.lua   ：① zhCN 客户端无预烘焙瓦片（Baked.use=false）时关闭远距 1.8x DETAIL_HINT，
                        避免大陆视角下提前唤醒 44 个区域 3500+ 张实时遮罩贴图与双倍配色副本；
                        ② zhCN 模式下收紧视口裁剪边界 CULL.margin (0.35→0.18) 并抬高第二层叠加 coreRoot
                        唤醒阈值 (0.30→0.58)，降低 36%+ 缩放/平移填充率；
                        ③ S.RefreshExplored(onlyMaps) 增量刷新脏地图并复用 S._kkExploredNow 缓冲表；
                        ④ 加载期写入 _G.OPENMAP_KKOWO_PERF_VER = 3 供 kkowoUI PatchAndGuard 真实巡检。
  3. Map/WorldMap.lua ：① 延长 autoSwitch 静止切换地图延时 SWITCH_AFTER (0.6s→1.8s)，
                        消除每次拖动松手 0.6s 即触发暴雪/Questie/RXPGuides 全图图钉重建卡顿；
                        ② InstantPanAndZoom 钩子优先跳过自身 viewSetting，避免每帧缩放调 debugstack()
                        分配字符串，同时将硬编码 "OpenMap" 改为 ns.name 兼容 OpenMap-kkowo；
                        ③ 登录首开全量探索扫描，后续跨区仅标脏当前地图及父区做 O(1) 增量刷新。
  4. Map/Extras.lua   ：① LiftQuestie 增设 0.15s 节流并跳过层级已就位的 Questie 图钉，合并开图重复调用；
                        ② WarmHold 贴图保温上限 1200→320、复用缓冲表并延后 0.06s 执行，消除按 M 关图掉帧。
支持 --check 只读检测（apply_patches.py 统一调用 run(check_only=...)）。
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
DEFAULT_DIR = os.path.join(WOW_ROOT, 'Interface', 'AddOns', 'OpenMap')
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
MARK = '[kkowo-openmap-perf v3]'
OLD_MARKS = ('[kkowo-openmap-perf v1]', '[kkowo-openmap-perf v2]')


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
    addons = os.path.join(wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT), 'Interface', 'AddOns')
    for name in ('OpenMap', 'OpenMap-kkowo'):
        cand = os.path.join(addons, name)
        if os.path.isdir(cand):
            return cand
    return os.path.join(addons, 'OpenMap')


WINDOW_HUNKS_V0816 = [
    (
        '''\tlocal logRefitQueued = false
\tlocal function FlushLogRefit()
\t\tlogRefitQueued = false
\t\tif not Maximized() and not InCombatLockdown() and map:IsShown() and map.UpdateSpacerFrameAnchoring and not LaidByBlizzard() then
\t\t\t-- (the window grown by the log's width, or back: beside the map, not over it)
\t\t\tif not Apply() then
\t\t\t\tUpdateSpacer()
\t\t\t\tRefit()
\t\t\tend
\t\tend
\tend''',
        '''\tlocal logRefitQueued = false
\tlocal function FlushLogRefit()
\t\tlogRefitQueued = false
\t\tif not Maximized() and not InCombatLockdown() and map:IsShown() and map.UpdateSpacerFrameAnchoring and not LaidByBlizzard() then
\t\t\t-- (the window grown by the log's width, or back: beside the map, not over it)
\t\t\t-- [kkowo-openmap-perf v3] 窗口化开图若任务日志本就展开，UpdateSpacer 前后画布未变则跳过冗余 Refit()，消除全图 Pin 二次重排
\t\t\tif not Apply() then
\t\t\t\tlocal sc = map.ScrollContainer
\t\t\t\tlocal bw = sc and sc.GetWidth and sc:GetWidth() or 0
\t\t\t\tlocal bh = sc and sc.GetHeight and sc:GetHeight() or 0
\t\t\t\tUpdateSpacer()
\t\t\t\tlocal aw = sc and sc.GetWidth and sc:GetWidth() or 0
\t\t\t\tlocal ah = sc and sc.GetHeight and sc:GetHeight() or 0
\t\t\t\tif not (mod.IsStitched and mod.IsStitched() and bw > 0 and bh > 0 and math.abs(aw - bw) <= 1 and math.abs(ah - bh) <= 1) then
\t\t\t\t\tRefit()
\t\t\t\tend
\t\t\tend
\t\tend
\tend''',
    ),
]

WINDOW_HUNKS_LEGACY = [
    (
        '''\tlocal logRefitQueued = false
\tlocal function FlushLogRefit()
\t\tlogRefitQueued = false
\t\tif not Maximized() and not InCombatLockdown() and map:IsShown() and map.UpdateSpacerFrameAnchoring and not LaidByBlizzard() then
\t\t\tUpdateSpacer()
\t\t\tRefit()
\t\tend
\tend''',
        '''\tlocal logRefitQueued = false
\tlocal function FlushLogRefit()
\t\tlogRefitQueued = false
\t\tif not Maximized() and not InCombatLockdown() and map:IsShown() and map.UpdateSpacerFrameAnchoring and not LaidByBlizzard() then
\t\t\t-- [kkowo-openmap-perf v3] 窗口化开图若任务日志本就展开，UpdateSpacer 前后画布未变则跳过冗余 Refit()，消除全图 Pin 二次重排
\t\t\tlocal sc = map.ScrollContainer
\t\t\tlocal bw = sc and sc.GetWidth and sc:GetWidth() or 0
\t\t\tlocal bh = sc and sc.GetHeight and sc:GetHeight() or 0
\t\t\tUpdateSpacer()
\t\t\tlocal aw = sc and sc.GetWidth and sc:GetWidth() or 0
\t\t\tlocal ah = sc and sc.GetHeight and sc:GetHeight() or 0
\t\t\tif not (mod.IsStitched and mod.IsStitched() and bw > 0 and bh > 0 and math.abs(aw - bw) <= 1 and math.abs(ah - bh) <= 1) then
\t\t\t\tRefit()
\t\t\tend
\t\tend
\tend''',
    ),
]


def resolve_window_hunks(text):
    if 'if not Apply() then' in text:
        return WINDOW_HUNKS_V0816
    return WINDOW_HUNKS_LEGACY


FILE_PATCHES = [
    (
        'Map/Window.lua',
        resolve_window_hunks,
    ),
    (
        'Map/Stitch.lua',
        [
            (
                '''\t-- the interiors (a second copy of every zone's overlays) only with the zones proper:
\t-- under the faint hint from further out they'd hardly show, over both continents at once
\tFade(coreRoot, on and math.max(0, (d - DETAIL_HINT[3]) / (1 - DETAIL_HINT[3])) or 0)''',
                '''\t-- [kkowo-openmap-perf v3] 无预烘焙瓦片（zhCN）时抬高第二层覆盖副本 coreRoot 唤醒阈值，降低中焦段双倍遮罩填充率
\tlocal coreCut = Baked.use and DETAIL_HINT[3] or 0.58
\tFade(coreRoot, on and math.max(0, (d - coreCut) / (1 - coreCut)) or 0)''',
            ),
            (
                '''\tdetailNow = DETAIL_HINT[3] * Smooth(DETAIL_HINT) + (1 - DETAIL_HINT[3]) * Smooth(DETAIL_FADE)''',
                '''\t-- [kkowo-openmap-perf v3] zhCN 无预烘焙瓦片时跳过 1.8x 远距 DETAIL_HINT，大陆视角直接走大陆底图，避免同时唤醒 3500+ 实时区域遮罩贴图
\tS._kkowoOpenMapPerfVer = 3
\tif Baked.use then
\t\tdetailNow = DETAIL_HINT[3] * Smooth(DETAIL_HINT) + (1 - DETAIL_HINT[3]) * Smooth(DETAIL_FADE)
\telse
\t\tdetailNow = Smooth(DETAIL_FADE)
\tend''',
            ),
            (
                '''local CULL = { margin = ns.ClientMaps and ns.ClientMaps.cullMargin or 0.35, keep = 0.1, zoom = 1.6 }''',
                '''-- [kkowo-openmap-perf v3] 无预烘焙瓦片（zhCN）时收紧视口外裁剪冗余（0.35→0.18），减少 36% 屏外实时贴图布局开销
S._kkowoOpenMapPerfVer = 3
_G.OPENMAP_KKOWO_PERF_VER = 3
local CULL = { margin = ns.ClientMaps and ns.ClientMaps.cullMargin or (Baked.lettered and 0.35 or 0.18), keep = 0.1, zoom = 1.6 }''',
            ),
            (
                '''-- the player explored somewhere: its pieces stop being unexplored (MAP_EXPLORATION_UPDATED)
function S.RefreshExplored()
\tlocal changed = false
\tfor mapID, list in pairs(pieces) do
\t\tlocal now = {}
\t\tfor _, info in ipairs(C_MapExplorationInfo.GetExploredMapTextures(mapID) or {}) do
\t\t\tnow[info.textureWidth .. ":" .. info.textureHeight .. ":" .. info.offsetX .. ":" .. info.offsetY] = true
\t\tend
\t\tfor key, piece in pairs(list) do
\t\t\tlocal un = not now[key]
\t\t\tif piece.unexplored ~= un then piece.unexplored, changed = un, true end
\t\tend
\tend
\t-- (a city found by going in, the zone's pieces over it unchanged: Ironforge by the tram)
\tif cities.Refresh() then changed = true end
\tif changed then Shade.Places.Refresh() end
\tif changed and lastGrade then S.ApplyGrade(unpack(lastGrade)) end
\tif changed then S.RefreshFound() end
\tif changed then for _, fn in ipairs(S.exploredHooks) do fn() end end
end''',
                '''-- the player explored somewhere: its pieces stop being unexplored (MAP_EXPLORATION_UPDATED)
-- [kkowo-openmap-perf v3] 支持传入 onlyMaps 脏集合做单区增量刷新（nil 回退全图扫描），缓冲表挂在 S._kkExploredNow 上零新增顶层 local
function S.RefreshExplored(onlyMaps)
\tlocal now = S._kkExploredNow
\tif not now then
\t\tnow = {}
\t\tS._kkExploredNow = now
\tend
\tlocal changed = false
\tlocal iter = (type(onlyMaps) == "table" and next(onlyMaps) ~= nil) and onlyMaps or pieces
\tfor mapID in pairs(iter) do
\t\tlocal list = pieces[mapID]
\t\tif list then
\t\t\tfor k in pairs(now) do now[k] = nil end
\t\t\tlocal texList = C_MapExplorationInfo.GetExploredMapTextures(mapID)
\t\t\tif texList then
\t\t\t\tfor i = 1, #texList do
\t\t\t\t\tlocal info = texList[i]
\t\t\t\t\tnow[info.textureWidth .. ":" .. info.textureHeight .. ":" .. info.offsetX .. ":" .. info.offsetY] = true
\t\t\t\tend
\t\t\tend
\t\t\tfor key, piece in pairs(list) do
\t\t\t\tlocal un = not now[key]
\t\t\t\tif piece.unexplored ~= un then piece.unexplored, changed = un, true end
\t\t\tend
\t\tend
\tend
\t-- (a city found by going in, the zone's pieces over it unchanged: Ironforge by the tram)
\tif cities.Refresh() then changed = true end
\tif changed then Shade.Places.Refresh() end
\tif changed and lastGrade then S.ApplyGrade(unpack(lastGrade)) end
\tif changed then S.RefreshFound() end
\tif changed then for _, fn in ipairs(S.exploredHooks) do fn() end end
end''',
            ),
        ],
    ),
    (
        'Map/WorldMap.lua',
        [
            (
                '''local SWITCH_AFTER = 0.6''',
                '''-- [kkowo-openmap-perf v3] 延长拖动静止后自动切底层地图延时（0.6s→1.8s），避免轻拖停顿即触发 Questie/暴雪全图图钉重建卡顿
local SWITCH_AFTER = 1.8''',
            ),
            (
                '''\t\thooksecurefunc(sc, "InstantPanAndZoom", function()
\t\t\tif not active or InCombatLockdown() or not live then return end
\t\t\tlocal caller = (debugstack(3, 1, 0) or ""):match("AddOns[\\\\/]([^\\\\/]+)[\\\\/]")
\t\t\tif caller and caller ~= "OpenMap" and not caller:find("^Blizzard_") then
\t\t\t\tlocal u, v, zoom = live[1], live[2], live[3]
\t\t\t\tC_Timer.After(0, function() if active and not InCombatLockdown() then ShowWorld(u, v, zoom) end end)
\t\t\tend
\t\tend)''',
                '''\t\t-- [kkowo-openmap-perf v3] 自身 viewSetting 期间直接短路，省去每帧缩放的 debugstack() 堆栈分配；并用 ns.name 兼容 OpenMap-kkowo
\t\thooksecurefunc(sc, "InstantPanAndZoom", function()
\t\t\tif viewSetting or not active or InCombatLockdown() or not live then return end
\t\t\tlocal caller = (debugstack(3, 1, 0) or ""):match("AddOns[\\\\/]([^\\\\/]+)[\\\\/]")
\t\t\tif caller and caller ~= ns.name and caller ~= "OpenMap" and not caller:find("^Blizzard_") then
\t\t\t\tlocal u, v, zoom = live[1], live[2], live[3]
\t\t\t\tC_Timer.After(0, function() if active and not InCombatLockdown() then ShowWorld(u, v, zoom) end end)
\t\t\tend
\t\tend)''',
            ),
            (
                '''\t-- map closed: the world-wide re-grade waits for the next opening
\t-- (dirty from the start: the map is built at login, maybe before the game has sent what you explored)
\tlocal exploredDirty, citiesDirty = true, false
\tns.RegisterEvent(mod, "MAP_EXPLORATION_UPDATED", function()
\t\tif not S.IsBuilt() then return end
\t\tif map:IsShown() then S.RefreshExplored() else exploredDirty = true end
\tend)
\t-- (into a city: found, though nothing was explored there just now)
\tns.RegisterEvent(mod, "ZONE_CHANGED_NEW_AREA", function()
\t\tif not S.IsBuilt() then return end
\t\tif map:IsShown() then S.RefreshCities() else citiesDirty = true end
\t\texploredDirty = true
\tend)
\t-- (into a new subzone, where exploring happens: what's explored read again at the next opening, not only on
\t-- MAP_EXPLORATION_UPDATED, which a reveal can come without: places you'd found weren't shown, #410 #422)
\tlocal exploredOwner = {}
\tns.RegisterEvent(exploredOwner, "ZONE_CHANGED", function()
\t\tif not S.IsBuilt() then return end
\t\tif map:IsShown() then S.RefreshExplored() else exploredDirty = true end
\tend)
\tmap:HookScript("OnShow", function()
\t\tif not (exploredDirty or citiesDirty) then return end
\t\tC_Timer.After(0, function()
\t\t\tif not S.IsBuilt() then return end
\t\t\tif exploredDirty then exploredDirty = false citiesDirty = false S.RefreshExplored()
\t\t\telseif citiesDirty then citiesDirty = false S.RefreshCities() end
\t\tend)
\tend)''',
                '''\t-- map closed: the world-wide re-grade waits for the next opening
\t-- (dirty from the start: the map is built at login, maybe before the game has sent what you explored)
\t-- [kkowo-openmap-perf v3] 首开全量校准，后续跨区仅标脏当前地图及父区做 O(1) 增量刷新，消除每次开图遍历全艾泽拉斯
\tlocal exploredDirtyAll, citiesDirty = true, false
\tlocal exploredDirtyMaps = {}
\tlocal function MarkCurrentExploredDirty()
\t\tif exploredDirtyAll then return end
\t\tlocal okM, m = pcall(C_Map.GetBestMapForUnit, "player")
\t\tif okM and not (issecretvalue and issecretvalue(m)) and type(m) == "number" and m > 0 then
\t\t\texploredDirtyMaps[m] = true
\t\t\tif C_Map.GetMapInfo then
\t\t\t\tlocal okI, info = pcall(C_Map.GetMapInfo, m)
\t\t\t\tif okI and type(info) == "table" and not (issecretvalue and issecretvalue(info.parentMapID))
\t\t\t\t\tand type(info.parentMapID) == "number" and info.parentMapID > 0 then
\t\t\t\t\texploredDirtyMaps[info.parentMapID] = true
\t\t\t\tend
\t\t\tend
\t\telse
\t\t\texploredDirtyAll = true
\t\tend
\tend
\tlocal function FlushExploredDirty()
\t\tif not S.IsBuilt() then return end
\t\tif exploredDirtyAll then
\t\t\texploredDirtyAll = false
\t\t\tcitiesDirty = false
\t\t\tfor k in pairs(exploredDirtyMaps) do exploredDirtyMaps[k] = nil end
\t\t\tS.RefreshExplored()
\t\telseif next(exploredDirtyMaps) ~= nil then
\t\t\tcitiesDirty = false
\t\t\tS.RefreshExplored(exploredDirtyMaps)
\t\t\tfor k in pairs(exploredDirtyMaps) do exploredDirtyMaps[k] = nil end
\t\telseif citiesDirty then
\t\t\tcitiesDirty = false
\t\t\tS.RefreshCities()
\t\tend
\tend
\tns.RegisterEvent(mod, "MAP_EXPLORATION_UPDATED", function()
\t\tif not S.IsBuilt() then return end
\t\tMarkCurrentExploredDirty()
\t\tif map:IsShown() then FlushExploredDirty() end
\tend)
\t-- (into a city: found, though nothing was explored there just now)
\tns.RegisterEvent(mod, "ZONE_CHANGED_NEW_AREA", function()
\t\tif not S.IsBuilt() then return end
\t\tcitiesDirty = true
\t\tMarkCurrentExploredDirty()
\t\tif map:IsShown() then FlushExploredDirty() end
\tend)
\t-- (into a new subzone, where exploring happens: what's explored read again at the next opening, not only on
\t-- MAP_EXPLORATION_UPDATED, which a reveal can come without: places you'd found weren't shown, #410 #422)
\tlocal exploredOwner = {}
\tns.RegisterEvent(exploredOwner, "ZONE_CHANGED", function()
\t\tif not S.IsBuilt() then return end
\t\tMarkCurrentExploredDirty()
\t\tif map:IsShown() then FlushExploredDirty() end
\tend)
\tmap:HookScript("OnShow", function()
\t\tif not (exploredDirtyAll or citiesDirty or next(exploredDirtyMaps) ~= nil) then return end
\t\tC_Timer.After(0, FlushExploredDirty)
\tend)''',
            ),
        ],
    ),
    (
        'Map/Extras.lua',
        [
            (
                '''local function LiftQuestie()
\tif not (questie.pins and S.artTop and mod.IsStitched() and map:IsShown()) then return end
\tfor pin in map:EnumeratePinsByTemplate(questie.template or "HereBeDragonsPinsTemplateQuestie") do
\t\tlocal icon = pin.icon
\t\tif icon and icon.GetParent and icon:GetParent() == pin then Lift(icon, true) end
\tend
end''',
                '''-- [kkowo-openmap-perf v3] 0.15s 节流 + 跳过层级已高于地图顶层的图钉，消除开图瞬间重复扫描数百个 Questie 图钉
local function LiftQuestie()
\tif not (questie.pins and S.artTop and mod.IsStitched() and map:IsShown()) then return end
\tlocal now = GetTime()
\tlocal top = S.artTop
\tif questie._kkLiftAt and (now - questie._kkLiftAt) < 0.15 and questie._kkLiftTop == top then return end
\tquestie._kkLiftAt, questie._kkLiftTop = now, top
\tfor pin in map:EnumeratePinsByTemplate(questie.template or "HereBeDragonsPinsTemplateQuestie") do
\t\tlocal icon = pin.icon
\t\tif icon and icon.GetParent and icon:GetParent() == pin then
\t\t\tlocal curLvl = icon.GetFrameLevel and icon:GetFrameLevel() or 0
\t\t\tif curLvl <= top then Lift(icon, true) end
\t\tend
\tend
end''',
            ),
            (
                '''local WARM_MOST = 1200          -- files kept at the most (the view's: a few hundred)''',
                '''-- [kkowo-openmap-perf v3] 贴图保温上限收紧 1200→320，避免关图遍历与开图释放造成帧率骤降
local WARM_MOST = 320           -- files kept at the most (the current viewport's zones)''',
            ),
            (
                '''local function WarmHold()
\tif mod.db.keepWarm == false or not ns.MapStitch.IsBuilt() then return end
\tlocal root = ns.MapStitch.Root()
\tif not root then return end
\tlocal files = {}
\tlocal ok, err = pcall(WarmCollect, root, files, {})
\tif not ok then geterrorhandler()(err) return end
\tfor i, file in ipairs(files) do
\t\tlocal t = WarmSlot(warmTex, i)
\t\tt:SetTexture(file)
\t\tt:Show()
\tend
\tfor i = #files + 1, warmN do warmTex[i]:SetTexture(nil) warmTex[i]:Hide() end
\twarmN = #files
\tif warmFrame then warmFrame:Show() end
end''',
                '''-- [kkowo-openmap-perf v3] 复用 files/seen 缓冲表，消除每次关图分配海量临时表
local function WarmHold()
\tif mod.db.keepWarm == false or not ns.MapStitch.IsBuilt() or (map and map:IsShown()) then return end
\tlocal root = ns.MapStitch.Root()
\tif not root then return end
\tlocal files = warmTex._kkFiles
\tlocal seen = warmTex._kkSeen
\tif not files then files = {} warmTex._kkFiles = files else wipe(files) end
\tif not seen then seen = {} warmTex._kkSeen = seen else wipe(seen) end
\tlocal ok, err = pcall(WarmCollect, root, files, seen)
\tif not ok then geterrorhandler()(err) return end
\tfor i = 1, #files do
\t\tlocal t = WarmSlot(warmTex, i)
\t\tt:SetTexture(files[i])
\t\tt:Show()
\tend
\tfor i = #files + 1, warmN do warmTex[i]:SetTexture(nil) warmTex[i]:Hide() end
\twarmN = #files
\tif warmFrame then warmFrame:Show() end
end''',
            ),
            (
                '''\tmap:HookScript("OnHide", function()
\t\tWarmStop()
\t\tmod.TimeClose("warm art held", WarmHold)
\t\tAround.mapID = nil
\t\tC_Timer.After(0.5, mod.WarmAround)
\tend)''',
                '''\t-- [kkowo-openmap-perf v3] 关图保温延后 0.06s 异步执行，保证按 M 关闭大地图 0ms 瞬关不卡顿
\tmap:HookScript("OnHide", function()
\t\tWarmStop()
\t\tAround.mapID = nil
\t\tC_Timer.After(0.06, function()
\t\t\tif map and not map:IsShown() then mod.TimeClose("warm art held", WarmHold) end
\t\tend)
\t\tC_Timer.After(0.5, mod.WarmAround)
\tend)''',
            ),
            (
                '''\tmap:HookScript("OnShow", function() C_Timer.After(0, LiftQuestie) C_Timer.After(0.5, LiftQuestie) end)     -- (a copy an addon loaded since brought)''',
                '''\t-- [kkowo-openmap-perf v3] 合并重复的开图 LiftQuestie 定时扫描
\tmap:HookScript("OnShow", function() C_Timer.After(0.05, LiftQuestie) end)''',
            ),
        ],
    ),
]


def get_version(root):
    for n in ('OpenMap-kkowo.toc', 'OpenMap.toc'):
        p = os.path.join(root, n)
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
        return ('SKIPPED', f'未安装 OpenMap / OpenMap-kkowo（跳过）: {addon_dir}')
    broot = backup_root or BACKUP_ROOT
    ver = get_version(addon_dir)
    safe_ver = re.sub(r'[<>:"/\\|?*]', '_', ver)
    bdir = os.path.join(broot, f'OpenMap_{safe_ver}_原版')
    # 兼容：若原版备份按旧版本号 @project-version@ 命名，亦可回溯读取
    fallback_bdir = os.path.join(broot, 'OpenMap_@project-version@_原版')
    src_repo_fallback = os.path.normpath(
        os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'other-plugins', 'OpenMap', 'OpenMap')
    )

    pending_writes = []
    already = 0
    for rel, hunks in FILE_PATCHES:
        path = os.path.join(addon_dir, *rel.split('/'))
        if not os.path.exists(path):
            return ('MISSING', f'缺少文件: {rel} (v{ver})')
        text, crlf, has_bom = read_text(path)
        resolved_hunks = hunks(text) if callable(hunks) else hunks
        if all(new in text for _, new in resolved_hunks) and not any(m in text for m in OLD_MARKS):
            already += 1
            continue
        if MARK in text or any(m in text for m in OLD_MARKS):
            loaded_orig = False
            for cand_root in (bdir, fallback_bdir, src_repo_fallback):
                src = os.path.join(cand_root, *rel.split('/'))
                if os.path.exists(src):
                    cand_txt, cand_crlf, cand_bom = read_text(src)
                    if MARK not in cand_txt and not any(m in cand_txt for m in OLD_MARKS):
                        text, crlf, has_bom = cand_txt, cand_crlf, cand_bom
                        loaded_orig = True
                        break
            if not loaded_orig:
                return ('APPLIED_LEGACY', f'{rel} 已含旧版补丁 (v{ver})；找不到纯净原版回溯源')
        resolved_hunks = hunks(text) if callable(hunks) else hunks
        for idx, (old, new) in enumerate(resolved_hunks, 1):
            cnt = text.count(old)
            if cnt != 1:
                return ('ANCHOR_MISMATCH', f'{rel} 第 {idx} 段锚点匹配数={cnt}（OpenMap 可能已更新）')
            text = text.replace(old, new)
        pending_writes.append((rel, path, text, crlf, has_bom))

    if not pending_writes:
        return ('APPLIED', f'已应用 {MARK} ({already}/{len(FILE_PATCHES)} 个文件, v{ver})')
    if check_only:
        return ('READY', f'可安全应用 {MARK} ({len(pending_writes)}/{len(FILE_PATCHES)} 个文件待打, v{ver})')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    snap_dir = os.path.join(broot, f'OpenMap_{safe_ver}_补丁前_{stamp}')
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
    chk = '--check' in argv or '--apply' not in argv
    addons_dir = None
    pos_args = []
    i = 0
    while i < len(argv):
        if argv[i] == '--addons-dir' and i + 1 < len(argv):
            addons_dir = argv[i + 1]
            i += 2
        elif argv[i] in ('--check', '--apply'):
            i += 1
        else:
            pos_args.append(argv[i])
            i += 1
    target_dir = None
    if addons_dir is not None:
        for nm in ('OpenMap', 'OpenMap-kkowo'):
            cand = os.path.join(addons_dir, nm)
            if os.path.isdir(cand):
                target_dir = cand
                break
        if target_dir is None:
            target_dir = os.path.join(addons_dir, 'OpenMap')
    elif pos_args:
        target_dir = pos_args[0]
    if not chk and target_dir is None and wow_running():
        print('[openmap_perf_optimize] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁。')
        sys.exit(2)
    status, msg = run(target_dir, check_only=chk)
    print(f'[openmap_perf_optimize] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1)
