----------------------------------------------------------------------
--  kkowoUI — Modules/PolestarNavPlus.lua
--  Polestar 导航与任务怪零侵入增强 + 原生副本到达提醒配置联动：
--    1) 自动切换 Polestar 为「道路优先」寻路模式（山路/盘山路优先大路，停用无损还原）
--    2) 实时扫描周围视野/姓名板/目标：发现当前引导任务的存活任务怪时：
--       • 通过回调阻止 Polestar 的 Own.dwelt 把玩家从怪堆赶走
--       • 若 Polestar 箭头指向 65 码外的其它刷怪区，自动尝试切回更近的刷怪点并弹出轻提示胶囊
--    3) 统一在 /kk 面板控制 Polestar 原生「进入地下城所在地图」卡片提醒（适级过滤 / 团本 / 一键预览）
--    4) 提供「立即重算 Polestar 路线」快捷按钮，解决走上新道路后等待重算的问题
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, math_abs, math_floor, math_max, math_sqrt, pairs, pcall, select, setmetatable, tonumber, tostring, type =
    ipairs, math.abs, math.floor, math.max, math.sqrt, pairs, pcall, select, setmetatable, tonumber, tostring, type
local string_format = string.format
local table_concat, table_sort = table.concat, table.sort
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GetTime = GetTime

local ST = F.StyleTokens

local mod = F.RegisterModule("polestarNav", {
    title = "北极星导航优化",
    desc = "优化北极星地图怪点图钉、任务怪就近锁定与本图副本提醒。",
    group = "quest",
    order = 65,
    defaults = {
        enabled = true,
        preferRoads = false,
        savedRouteStyle = nil,
        enableNativeMobMarkers = true,
        savedMobMarkers = nil,
        boostQuestObjectPins = true,
        nearbyQuestMob = true,
        nearbyMobBanner = false,
        autoSnapSpot = true,
        zoneDungeonAlert = true,
        zoneDungeonLevelOnly = true,
        zoneDungeonIncludeRaids = false,
        pinHoverDistance = true, -- 提案 #10：世界地图悬停图钉时底部追加当前距码数（兼容 OpenMapAPI 无缝地图）
    },
})

local COL_EMERALD = { 0.37, 0.83, 0.65 }
local SCAN_INTERVAL = 0.8
local MOB_HOLD_SEC = 5.0
local FAR_WAYPOINT_YD = 65
local SNAP_NEAR_YD = 55
local SNAP_COOLDOWN = 12

local questieTT = nil
local goalInfoCache = setmetatable({}, { __mode = "k" })
local lastSnapAt = setmetatable({}, { __mode = "k" })

local nearbyBanner = nil
local lastBannerKey = nil
local lastMobGoal = nil
local lastMobName = nil
local lastMobAt = 0

local scanTicker = nil
local bootSyncDone = false
local lastObjPinSig = nil
local lastMobPinSig = nil
local guideWrapPolished = setmetatable({}, { __mode = "k" })

local function GetPolestar()
    local P = _G.Polestar
    return type(P) == "table" and P or nil
end

local function SafeBool(v)
    if F.IsSecret(v) then return false end
    return type(v) == "boolean" and v
end

local function IsObjForbidden(obj)
    if not obj then return true end
    if obj.IsForbidden then
        local ok, forb = pcall(obj.IsForbidden, obj)
        if not ok or forb then return true end
    end
    return false
end

local function SafeCall1(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, res = pcall(fn, ...)
    if not ok then return nil end
    return res
end

local function GetQuestieTooltips()
    if questieTT == nil then
        questieTT = false
        local loader = _G.QuestieLoader
        if type(loader) == "table" and type(loader.ImportModule) == "function" then
            local ok, m = pcall(loader.ImportModule, loader, "QuestieTooltips")
            if ok and type(m) == "table" then
                questieTT = m
            end
        end
    end
    return questieTT or nil
end

----------------------------------------------------------------------
--  1) 道路优先寻路模式同步（无损记录与还原）
----------------------------------------------------------------------
local function SyncRouteStyle(wantOn)
    local P = GetPolestar()
    if not (P and type(P.Get) == "function" and type(P.Set) == "function") then return end
    local db = mod:GetDB()
    local want = (wantOn ~= nil) and wantOn or (mod._active and db.preferRoads == true)
    if want then
        local okG, cur = pcall(P.Get, "nav.routeStyle")
        cur = okG and F.PlainString(cur, nil) or nil
        if db.savedRouteStyle == nil then
            db.savedRouteStyle = cur or "balanced"
        end
        if cur ~= "roads" then
            pcall(P.Set, "nav.routeStyle", "roads")
        end
    else
        if type(db.savedRouteStyle) == "string" and db.savedRouteStyle ~= "" then
            pcall(P.Set, "nav.routeStyle", db.savedRouteStyle)
            db.savedRouteStyle = nil
        end
    end
end

-- 自动开启北极星自带零污染地图/小地图任务怪与物品刷新点图标（修复旧存档默认关闭问题）
local function SyncPolestarMobMarkers(wantOn)
    local P = GetPolestar()
    if not (P and type(P.Get) == "function" and type(P.Set) == "function") then return end
    local db = mod:GetDB()
    local want = (wantOn ~= nil) and wantOn or (mod._active and db.enableNativeMobMarkers ~= false)
    if want then
        local okE, curE = pcall(P.Get, "mobMarkers.enabled")
        local okM, curM = pcall(P.Get, "mobMarkers.showMinimap")
        if db.savedMobMarkers == nil then
            db.savedMobMarkers = {
                enabled = okE and (curE == true) or false,
                showMinimap = okM and (curM == true) or false,
            }
        end
        if not (okE and curE == true) then pcall(P.Set, "mobMarkers.enabled", true) end
        if not (okM and curM == true) then pcall(P.Set, "mobMarkers.showMinimap", true) end
    elseif type(db.savedMobMarkers) == "table" then
        pcall(P.Set, "mobMarkers.enabled", db.savedMobMarkers.enabled == true)
        pcall(P.Set, "mobMarkers.showMinimap", db.savedMobMarkers.showMinimap == true)
        db.savedMobMarkers = nil
    end
end

local QUEST_OBJ_RING = { r = 0.99, g = 0.80, b = 0.34, a = 0.92 }
local QUEST_OBJ_COLOR = { r = 1.0, g = 0.88, b = 0.45, a = 1.0 }
local QUEST_OBJ_LAYER_OPTS = { world = true, minimap = true, edge = true, scale = 1.15 }
local NEARBY_MOB_RING = { r = COL_EMERALD[1], g = COL_EMERALD[2], b = COL_EMERALD[3], a = 0.92 }
local NEARBY_MOB_COLOR = { r = 0.45, g = 0.94, b = 0.72, a = 1.0 }
local NEARBY_MOB_LAYER_OPTS = { world = true, minimap = true, edge = false, scale = 1.10 }

local objIdsBuf = {}
local seenCoordBuf = {}
local objPinsBuf = {}
local objPinPool = {}
local lastObjGoalRef = nil
local lastObjWpMap = nil
local lastObjWpX = nil
local lastObjWpY = nil
local lastObjCodexLoaded = nil
local lastMobPinMap = nil
local lastMobPinX = nil
local lastMobPinY = nil
local lastMobPinName = nil
local nearbyMobPinEntry = {
    map = 0,
    x = 0,
    y = 0,
    icon = "Interface\\AddOns\\Polestar\\Media\\UI\\icon-kill",
    size = 16,
    minimapSize = 14,
    glow = true,
    ring = NEARBY_MOB_RING,
    color = NEARBY_MOB_COLOR,
    tooltip = "",
}
local nearbyMobPinsBuf = { nearbyMobPinEntry }

local function ClearCustomPolestarPins(layerName)
    local P = GetPolestar()
    local Pins = P and P.Pins
    if not layerName or layerName == "kkowoQuestObjects" then
        lastObjGoalRef, lastObjWpMap, lastObjWpX, lastObjWpY, lastObjCodexLoaded = nil, nil, nil, nil, nil
        if Pins and type(Pins.ClearLayer) == "function" and lastObjPinSig ~= nil then
            pcall(Pins.ClearLayer, "kkowoQuestObjects")
            lastObjPinSig = nil
        end
    end
    if not layerName or layerName == "kkowoNearbyMob" then
        lastMobPinMap, lastMobPinX, lastMobPinY, lastMobPinName = nil, nil, nil, nil
        if Pins and type(Pins.ClearLayer) == "function" and lastMobPinSig ~= nil then
            pcall(Pins.ClearLayer, "kkowoNearbyMob")
            lastMobPinSig = nil
        end
    end
end

local function AppendQuestObjPin(mapID, x, y, f, objLabel)
    local n = #objPinsBuf
    if n >= 24 then return end
    if not (type(mapID) == "number" and mapID > 0 and type(x) == "number" and type(y) == "number") then return end
    local qx = math_floor(x * 10 + 0.5)
    local qy = math_floor(y * 10 + 0.5)
    local key = mapID * 100000000 + qx * 10000 + qy
    if seenCoordBuf[key] then return end
    seenCoordBuf[key] = true
    local idx = n + 1
    local entry = objPinPool[idx]
    if not entry then
        entry = {
            icon = "Interface\\AddOns\\Polestar\\Media\\UI\\icon-collect",
            size = 18,
            minimapSize = 15,
            glow = true,
            pulse = true,
            ring = QUEST_OBJ_RING,
            color = QUEST_OBJ_COLOR,
        }
        objPinPool[idx] = entry
    end
    entry.map = mapID
    entry.x = x
    entry.y = y
    entry.f = f
    entry.tooltip = "任务物品 · " .. objLabel
    objPinsBuf[idx] = entry
end

-- 为当前步骤的任务交互物品推送高对比度金边小地图边缘吸附图钉（解决稍远看不清任务物品）
local function UpdateQuestObjectPins(P, wp, goal)
    local db = mod:GetDB()
    local Pins = P and P.Pins
    if not (mod._active and db.boostQuestObjectPins ~= false and Pins and type(Pins.SetLayer) == "function") then
        ClearCustomPolestarPins("kkowoQuestObjects")
        return
    end
    if not (wp and goal) then
        ClearCustomPolestarPins("kkowoQuestObjects")
        return
    end
    local X = P.Codex
    local codexLoaded = (X and X.IsLoaded and X.IsLoaded()) == true
    -- O(1) 前置短路：目标/坐标/Codex 加载状态均未变化时零表分配、零闭包、零 Codex 查询直接返回
    if goal == lastObjGoalRef and wp.map == lastObjWpMap and wp.x == lastObjWpX
        and wp.y == lastObjWpY and codexLoaded == lastObjCodexLoaded then
        return
    end
    lastObjGoalRef = goal
    lastObjWpMap = wp.map
    lastObjWpX = wp.x
    lastObjWpY = wp.y
    lastObjCodexLoaded = codexLoaded

    for i = #objIdsBuf, 1, -1 do objIdsBuf[i] = nil end
    if type(goal.object) == "number" and goal.object > 0 then
        objIdsBuf[#objIdsBuf + 1] = goal.object
    end
    if type(goal.item) == "number" and codexLoaded and type(X.Item) == "function" then
        local okI, rec = pcall(X.Item, goal.item)
        if okI and type(rec) == "table" and type(rec.sources) == "table" then
            for _, src in ipairs(rec.sources) do
                if type(src) == "table" and (src.kind == "object" or src.type == "object") then
                    local oid = tonumber(src.object or src.id)
                    if oid and oid > 0 then
                        objIdsBuf[#objIdsBuf + 1] = oid
                    end
                end
            end
        end
    end
    if #objIdsBuf == 0 and goal.t ~= "interact" then
        if lastObjPinSig ~= nil then
            pcall(Pins.ClearLayer, "kkowoQuestObjects")
            lastObjPinSig = nil
        end
        return
    end

    local N = P.Names
    local objLabel = nil
    if #objIdsBuf > 0 and N and type(N.Object) == "function" then
        local okO, nm = pcall(N.Object, objIdsBuf[1])
        nm = okO and F.PlainString(nm, nil) or nil
        if nm and nm ~= "" then objLabel = nm end
    end
    objLabel = objLabel or F.PlainString(goal.objName, nil) or F.PlainString(goal.itemName, nil) or "任务物品"

    for i = #objPinsBuf, 1, -1 do objPinsBuf[i] = nil end
    for k in pairs(seenCoordBuf) do seenCoordBuf[k] = nil end

    if type(goal.spots) == "table" then
        for _, sp in ipairs(goal.spots) do
            if type(sp) == "table" then
                AppendQuestObjPin(sp.map or wp.map, sp.x, sp.y, sp.f or wp.f, objLabel)
            end
        end
    end
    if wp.map and wp.x and wp.y then
        AppendQuestObjPin(wp.map, wp.x, wp.y, wp.f, objLabel)
    end
    if #objPinsBuf < 8 and #objIdsBuf > 0 and codexLoaded and type(X.Object) == "function" then
        local curMap = wp.map
        for _, oid in ipairs(objIdsBuf) do
            local okR, orec = pcall(X.Object, oid)
            local spByMap = okR and type(orec) == "table" and orec.spawns
            local list = type(spByMap) == "table" and curMap and spByMap[curMap]
            if type(list) == "table" then
                for _, pt in ipairs(list) do
                    if type(pt) == "table" then
                        AppendQuestObjPin(curMap, pt[1] or pt.x, pt[2] or pt.y, wp.f, objLabel)
                    end
                end
            end
        end
    end

    if #objPinsBuf == 0 then
        if lastObjPinSig ~= nil then
            pcall(Pins.ClearLayer, "kkowoQuestObjects")
            lastObjPinSig = nil
        end
        return
    end
    local sig = tostring(wp.map or 0) .. ":" .. tostring(objIdsBuf[1] or 0) .. ":" .. tostring(#objPinsBuf) .. ":" .. objLabel
    if sig == lastObjPinSig then return end
    lastObjPinSig = sig
    pcall(Pins.SetLayer, "kkowoQuestObjects", objPinsBuf, QUEST_OBJ_LAYER_OPTS)
end

local function UpdateNearbyMobMapPin(P, mobName)
    local Pins = P and P.Pins
    if not (Pins and type(Pins.SetLayer) == "function") then return end
    local C = P.Compat
    if not (C and type(C.GetPlayerMapPosition) == "function") then return end
    local okM, mapID, px, py = pcall(C.GetPlayerMapPosition)
    mapID = okM and F.PlainNumber(mapID, nil) or nil
    px = okM and F.PlainNumber(px, nil) or nil
    py = okM and F.PlainNumber(py, nil) or nil
    if not (mapID and mapID > 0 and px and py) then return end
    -- Polestar 地图坐标使用 0..100 百分制；兼容 0..1 归一化返回
    if px <= 1.0 and py <= 1.0 then
        px = px * 100
        py = py * 100
    end
    local nm = tostring(mobName or "任务目标")
    -- 位移阈值 >= 0.4 地图单位（约 12~15 码）才重建图层，避免打怪微动每 0.8s 触发双地图图层重绘
    if lastMobPinSig ~= nil and mapID == lastMobPinMap and nm == lastMobPinName and lastMobPinX and lastMobPinY then
        local dx, dy = px - lastMobPinX, py - lastMobPinY
        if (dx * dx + dy * dy) < 0.16 then
            return
        end
    end
    lastMobPinMap, lastMobPinX, lastMobPinY, lastMobPinName = mapID, px, py, nm
    lastMobPinSig = true
    nearbyMobPinEntry.map = mapID
    nearbyMobPinEntry.x = px
    nearbyMobPinEntry.y = py
    nearbyMobPinEntry.tooltip = "附近任务怪 · " .. nm
    pcall(Pins.SetLayer, "kkowoNearbyMob", nearbyMobPinsBuf, NEARBY_MOB_LAYER_OPTS)
end

-- 修复北极星指南框体中文长行与「步骤 X」行距拥挤/裁切问题
local function PolishPolestarGuideWrap()
    local P = GetPolestar()
    local gf = (P and P.UI and P.UI.GuideFrame and P.UI.GuideFrame.frame) or _G.PolestarGuideFrame
    if not gf or IsObjForbidden(gf) or guideWrapPolished[gf] then return end
    if gf.GetRegions then
        local regs = { gf:GetRegions() }
        for i = 1, #regs do
            local r = regs[i]
            if r and r.GetObjectType and r:GetObjectType() == "FontString" and r.SetSpacing then
                pcall(r.SetSpacing, r, 1.5)
            end
        end
    end
    guideWrapPolished[gf] = true
end

local function ForceReplanNow()
    local P = GetPolestar()
    if not (P and type(P.Nav) == "table") then
        F.Print("未检测到北极星指南插件。")
        return false
    end
    local walk = P.Nav.walk
    if type(walk) == "table" and type(walk.Clear) == "function" then
        pcall(walk.Clear)
    end
    if type(P.Nav.Refresh) == "function" then
        pcall(P.Nav.Refresh)
    end
    F.Print("已重算北极星指南路线。")
    return true
end

----------------------------------------------------------------------
--  2) 任务怪目标解析与视野/姓名板实时检测（12.x 保密值安全）
----------------------------------------------------------------------
local function IsMobHuntGoal(goal)
    if type(goal) ~= "table" then return false end
    local t = goal.t
    return t == "kill" or t == "collect" or goal.grind == true
end

local function GetActiveGoal()
    local P = GetPolestar()
    local E = P and P.Engine
    if not (E and type(E.GetWaypoint) == "function" and type(E.GetGuide) == "function") then
        return nil, nil
    end
    local okW, wp = pcall(E.GetWaypoint)
    if not (okW and type(wp) == "table") then return nil, nil end
    local okG, guide = pcall(E.GetGuide)
    if not (okG and type(guide) == "table" and type(guide.steps) == "table") then
        return wp, nil
    end
    local step = wp.stepIndex and guide.steps[wp.stepIndex]
    local goal = step and type(step.goals) == "table" and wp.goalIndex and step.goals[wp.goalIndex]
    return wp, goal
end

local function ResolveGoalMobs(goal)
    local cached = goalInfoCache[goal]
    if cached ~= nil then return cached end

    local ids, names = {}, {}
    local label = nil
    local P = GetPolestar()
    local N = P and P.Names

    if type(goal.npc) == "number" and goal.npc > 0 then
        ids[goal.npc] = true
        if N and type(N.Npc) == "function" then
            local okN, locName = pcall(N.Npc, goal.npc)
            locName = okN and F.PlainString(locName, nil) or nil
            if locName and locName ~= "" then
                names[locName] = true
                label = label or locName
            end
        end
    end
    if type(goal.target) == "string" and goal.target ~= "" then
        names[goal.target] = true
        label = label or goal.target
    end

    -- 若 Codex 已在内存中，补充掉落该任务物品的怪物 ID（绝不在战斗中触发 Codex 加载）
    local X = P and P.Codex
    if type(goal.item) == "number" and X and X.IsLoaded and X.IsLoaded() and type(X.Item) == "function" then
        local okI, rec = pcall(X.Item, goal.item)
        if okI and type(rec) == "table" and type(rec.sources) == "table" then
            for _, src in ipairs(rec.sources) do
                if type(src) == "table" and (src.kind == "drop" or src.kind == "d") and type(src.id) == "number" then
                    ids[src.id] = true
                end
            end
        end
    end

    local info = {
        ids = ids,
        names = names,
        quest = type(goal.quest) == "number" and goal.quest or nil,
        label = label,
    }
    goalInfoCache[goal] = info
    return info
end

local function UnitMatchesGoal(unit, info)
    if not unit then return false, nil end
    local okE, exists = pcall(_G.UnitExists, unit)
    if not (okE and SafeBool(exists)) then return false, nil end
    local okP, isPlayer = pcall(_G.UnitIsPlayer, unit)
    if okP and SafeBool(isPlayer) then return false, nil end
    local okD, isDead = pcall(_G.UnitIsDeadOrGhost or _G.UnitIsDead, unit)
    if okD and SafeBool(isDead) then return false, nil end

    local okN, rawName = pcall(_G.UnitName, unit)
    local uname = okN and F.PlainString(rawName, nil) or nil

    local npcId = nil
    if _G.UnitGUID then
        local okG, rawGuid = pcall(_G.UnitGUID, unit)
        local guid = okG and F.PlainString(rawGuid, nil) or nil
        if guid then
            local idStr = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
            if idStr then npcId = tonumber(idStr) end
        end
    end

    if npcId and info.ids[npcId] then
        return true, uname or info.label or ("NPC #" .. npcId)
    end
    if uname and uname ~= "" and info.names[uname] then
        return true, uname
    end

    -- 联动 QuestieTooltips：O(1) 反查该怪物是否属于当前任务的击杀/掉落目标（覆盖多怪共掉物品任务）
    if npcId and info.quest then
        local qtt = GetQuestieTooltips()
        local lookup = qtt and qtt.lookupByKey
        local entries = type(lookup) == "table" and lookup["m_" .. npcId]
        if type(entries) == "table" then
            for _, entry in pairs(entries) do
                if type(entry) == "table" and entry.questId == info.quest then
                    local obj = entry.objective
                    if type(obj) ~= "table" or obj.Completed ~= true then
                        return true, uname or info.label or ("NPC #" .. npcId)
                    end
                end
            end
        end
    end

    return false, nil
end

local function DetectNearbyQuestMob(goal)
    if not IsMobHuntGoal(goal) then return false, nil end
    local info = ResolveGoalMobs(goal)

    local hit, name = UnitMatchesGoal("target", info)
    if hit then return true, name end
    hit, name = UnitMatchesGoal("mouseover", info)
    if hit then return true, name end

    local NP = _G.C_NamePlate
    if NP and type(NP.GetNamePlates) == "function" then
        local okL, plates = pcall(NP.GetNamePlates)
        if okL and type(plates) == "table" then
            for i = 1, #plates do
                local plate = plates[i]
                if type(plate) == "table" and not IsObjForbidden(plate) then
                    local uf = plate.UnitFrame
                    local u = plate.namePlateUnitToken or (uf and not IsObjForbidden(uf) and uf.unit)
                    if not F.IsSecret(u) and u then
                        hit, name = UnitMatchesGoal(u, info)
                        if hit then return true, name end
                    end
                end
            end
        end
    end

    return false, nil
end

----------------------------------------------------------------------
--  3) 顶部轻提示胶囊（PrettyTooltip / ZoneLabels 同源黑曜石柔光风格）
----------------------------------------------------------------------
local function EnsureNearbyBanner()
    if nearbyBanner then return nearbyBanner end
    local f = CreateFrame("Frame", "kkowoUI_NearbyQuestMobBanner", _G.UIParent)
    f:SetSize(286, 50)
    f:SetPoint("TOP", _G.UIParent, "TOP", 0, -172)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(78)
    f:EnableMouse(false)

    local title = f:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(title, 13, 0.96, 0.97, 0.99, 1)
    title:SetPoint("TOP", f, "TOP", 0, -8)
    title:SetJustifyH("CENTER")
    title:SetWordWrap(false)

    local divider = f:CreateTexture(nil, "OVERLAY", nil, 2)
    ST.Hairline(divider)
    divider:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -27)
    divider:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -27)
    divider:SetColorTexture(1, 1, 1, 0.08)

    local sub = f:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(sub, 11, 0.72, 0.76, 0.83, 0.95)
    sub:SetPoint("BOTTOM", f, "BOTTOM", 0, 7)
    sub:SetJustifyH("CENTER")
    sub:SetWordWrap(false)

    f._title = title
    f._divider = divider
    f._sub = sub
    f:Hide()
    nearbyBanner = f
    return f
end

local function HideNearbyBanner(instant)
    lastBannerKey = nil
    if not nearbyBanner then return end
    if instant then
        F.Theme.FadeTo(nearbyBanner, 0, 0, true)
    elseif nearbyBanner:IsShown() then
        F.Theme.FadeTo(nearbyBanner, 0, 0.22, true)
    end
end

local function ShowNearbyBanner(mobName, distYards)
    local f = EnsureNearbyBanner()
    local distRounded = math_floor((distYards or 0) / 10 + 0.5) * 10
    local key = tostring(mobName) .. ":" .. tostring(distRounded)
    if key ~= lastBannerKey or not f:IsShown() then
        local wasShown = f:IsShown() and (F.PlainNumber(f:GetAlpha(), 0) or 0) > 0.05
        lastBannerKey = key
        local cr, cg, cb = COL_EMERALD[1], COL_EMERALD[2], COL_EMERALD[3]
        local hex = F.RGBToHex(cr, cg, cb)
        ST.ApplyText(f._title, 13, 0.96, 0.97, 0.99, 1)
        ST.ApplyText(f._sub, 11, 0.72, 0.76, 0.83, 0.95)
        f._title:SetText(string_format("|cff%s附近已有任务怪|r  |cff556070·|r  %s", hex, tostring(mobName)))
        f._sub:SetText(string_format("北极星导航指向 %d 码外，可直接在附近击杀", math_floor(distYards + 0.5)))
        if not wasShown then
            f:SetAlpha(0)
            f:Show()
        end
        local w = math_max(
            F.PlainNumber(f._title:GetStringWidth(), 200) or 200,
            F.PlainNumber(f._sub:GetStringWidth(), 200) or 200
        )
        f:SetSize(math_max(250, math_floor(w + 36)), 50)
        F.Theme.PaintPrettyCardOverlay(f, cr, cg, cb, 24, {
            alpha = 0.88,
            haloAlpha = 0.16,
            haloSpread = 12,
            headerTopAlpha = 0.28,
            headerBottomAlpha = 0.00,
        })
        F.Theme.FadeTo(f, 1, 0.18, false)
    elseif f:IsShown() then
        F.Theme.FadeTo(f, 1, 0.18, false)
    end
end

----------------------------------------------------------------------
--  4) 若当前目标在附近有更近的刷怪点，自动切回就近点
----------------------------------------------------------------------
local function TrySnapCloserSpot(P, wp, goal, pc, px, py)
    local db = mod:GetDB()
    if db.autoSnapSpot == false then return false end
    if type(goal.spots) ~= "table" or #goal.spots < 2 then return false end
    local E = P and P.Engine
    local C = P and P.Compat
    if not (E and C and type(E.CycleSpot) == "function" and type(C.MapToWorld) == "function") then
        return false
    end
    local now = GetTime()
    if (now - (lastSnapAt[goal] or 0)) < SNAP_COOLDOWN then return false end

    local curIdx = SafeCall1(E.SpotIndexOf, goal)
    local bestIdx, bestDist = nil, SNAP_NEAR_YD
    for i, s in ipairs(goal.spots) do
        if type(s) == "table" and s.x and s.y then
            local okM, sc, wx, wy = pcall(C.MapToWorld, goal.map, s.x, s.y, goal.f)
            sc = okM and F.PlainNumber(sc, nil) or nil
            wx = okM and F.PlainNumber(wx, nil) or nil
            wy = okM and F.PlainNumber(wy, nil) or nil
            if sc and sc == pc and wx and wy then
                local d = math_sqrt((wx - px) * (wx - px) + (wy - py) * (wy - py)) - (F.PlainNumber(s.r, 0) or 0)
                if d < 0 then d = 0 end
                if d < bestDist then
                    bestDist = d
                    bestIdx = i
                end
            end
        end
    end
    if bestIdx and bestIdx ~= curIdx and wp.stepIndex and wp.goalIndex then
        lastSnapAt[goal] = now
        local ok = pcall(E.CycleSpot, wp.stepIndex, wp.goalIndex, bestIdx)
        return ok
    end
    return false
end

local function ScanNearbyQuestMobs()
    local db = mod:GetDB()
    if not mod._active then
        HideNearbyBanner(true)
        ClearCustomPolestarPins()
        return
    end
    if _G.IsInInstance then
        local okI, inInst = pcall(_G.IsInInstance)
        if okI and SafeBool(inInst) then
            HideNearbyBanner(true)
            ClearCustomPolestarPins()
            return
        end
    end
    local P = GetPolestar()
    if not P then
        HideNearbyBanner(true)
        return
    end
    PolishPolestarGuideWrap()
    local wp, goal = GetActiveGoal()
    UpdateQuestObjectPins(P, wp, goal)
    if db.nearbyQuestMob == false then
        HideNearbyBanner(true)
        ClearCustomPolestarPins("kkowoNearbyMob")
        return
    end
    if not (wp and goal and IsMobHuntGoal(goal)) then
        HideNearbyBanner(false)
        ClearCustomPolestarPins("kkowoNearbyMob")
        return
    end

    local now = GetTime()
    local hit, mobName = DetectNearbyQuestMob(goal)
    if hit then
        lastMobGoal = goal
        lastMobName = mobName
        lastMobAt = now
    elseif lastMobGoal == goal and (now - lastMobAt) <= MOB_HOLD_SEC then
        hit = true
        mobName = lastMobName
    else
        HideNearbyBanner(false)
        ClearCustomPolestarPins("kkowoNearbyMob")
        return
    end

    local C = P.Compat
    if not (C and type(C.GetPlayerWorldPosition) == "function" and type(C.MapToWorld) == "function") then
        HideNearbyBanner(false)
        ClearCustomPolestarPins("kkowoNearbyMob")
        return
    end
    local okP, pc, px, py = pcall(C.GetPlayerWorldPosition)
    local okT, tc, tx, ty = pcall(C.MapToWorld, wp.map, wp.x, wp.y, wp.f)
    pc = okP and F.PlainNumber(pc, nil) or nil
    px = okP and F.PlainNumber(px, nil) or nil
    py = okP and F.PlainNumber(py, nil) or nil
    tc = okT and F.PlainNumber(tc, nil) or nil
    tx = okT and F.PlainNumber(tx, nil) or nil
    ty = okT and F.PlainNumber(ty, nil) or nil
    if not (pc and tc and pc == tc and px and py and tx and ty) then
        HideNearbyBanner(false)
        ClearCustomPolestarPins("kkowoNearbyMob")
        return
    end
    local dist = math_sqrt((tx - px) * (tx - px) + (ty - py) * (ty - py))
    local wpArea = tonumber(wp.area) or 0
    local effDist = dist - wpArea
    if effDist < 0 then effDist = 0 end

    if effDist > FAR_WAYPOINT_YD then
        if TrySnapCloserSpot(P, wp, goal, pc, px, py) then
            HideNearbyBanner(false)
            ClearCustomPolestarPins("kkowoNearbyMob")
            return
        end
        if db.nearbyMobBanner == true then
            ShowNearbyBanner(mobName or "任务目标", effDist)
            ClearCustomPolestarPins("kkowoNearbyMob")
        else
            HideNearbyBanner(false)
            UpdateNearbyMobMapPin(P, mobName)
        end
    else
        HideNearbyBanner(false)
        ClearCustomPolestarPins("kkowoNearbyMob")
    end
end

----------------------------------------------------------------------
--  5) 原生进入副本所在地图提醒（零文件补丁：直接复用 Polestar.UI.ClassToast）
--     使用 kkowoZoneDungeon 字段而非 m.dungeon，避免污染原版 DungeonToast 的 seen()
----------------------------------------------------------------------
local ZONE_DUNGEON_MAPS = {
    [1413] = true, [1416] = true, [1418] = true, [1420] = true, [1421] = true,
    [1422] = true, [1423] = true, [1426] = true, [1427] = true, [1428] = true,
    [1434] = true, [1435] = true, [1436] = true, [1437] = true, [1440] = true,
    [1443] = true, [1444] = true, [1445] = true, [1446] = true, [1447] = true,
    [1449] = true, [1451] = true, [1453] = true, [1454] = true, [1455] = true,
    [1458] = true, [2548] = true,
}
local SIDE_MAP = { Alliance = "A", Horde = "H" }
local ZONE_ALERT_COOLDOWN = 1800
local zoneShownAt = {}
local zoneDismissed = {}
local lastZoneMap = nil
local pendingZoneMap = nil
local zoneTimerGen = 0
local psHeadsUpHooked = false

local function GetCurrentOutdoorMapID()
    if _G.IsInInstance then
        local okI, inInst = pcall(_G.IsInInstance)
        if okI and SafeBool(inInst) then return nil end
    end
    local P = GetPolestar()
    local C = P and P.Compat
    if C and type(C.GetPlayerMapPosition) == "function" then
        local okM, m = pcall(C.GetPlayerMapPosition)
        m = okM and F.PlainNumber(m, nil) or nil
        if m and m > 0 then return m end
    end
    local CM = _G.C_Map
    if CM and type(CM.GetBestMapForUnit) == "function" then
        local okM, m = pcall(CM.GetBestMapForUnit, "player")
        m = okM and F.PlainNumber(m, nil) or nil
        if m and m > 0 then return m end
    end
    return nil
end

local function DungeonMatchesZone(d, mapID)
    if d.zone == mapID then return true end
    if type(d.entrance) == "table" and d.entrance.map == mapID then return true end
    if (mapID == 1427 or mapID == 1428) and (d.zone == 1427 or d.zone == 1428) then return true end
    return false
end

local function BuildZoneDungeonCardModel(P, c, isPreview)
    local Dg = P.Dungeons
    local DT = P.UI and P.UI.DungeonToast
    local CT = P.UI and P.UI.ClassToast
    local Theme = P.Theme
    local L = type(P.L) == "table" and P.L or {}
    local pInfo = SafeCall1(P.Compat and P.Compat.GetPlayerInfo)
    if type(pInfo) ~= "table" then pInfo = {} end
    local side = SIDE_MAP[pInfo.faction or ""]

    local isRaid = c.kind == "raid"
    local m = {
        kkowoZoneDungeon = c.key,
        kkowoPreview = isPreview == true,
        art = SafeCall1(Dg and Dg.Art, c.key),
        icon = SafeCall1(Theme and Theme.Media, "icon-dungeon"),
        iconColor = "dungeon",
        titleColor = "text",
        head = isRaid and "当前地图 · 团队副本" or "当前地图 · 地下城",
        title = string_format("本图副本：%s", tostring(c.name)),
    }
    m.facts = m.head

    local where = {}
    if (c.take or 0) > 0 then
        if c.take == 1 then
            where[#where + 1] = rawget(L, "1 quest to pick up") or "1 个可接任务"
        else
            where[#where + 1] = string_format(rawget(L, "%d quests to pick up") or "%d 个可接任务", c.take)
        end
    else
        where[#where + 1] = "已到达副本所在地图"
    end
    local range = SafeCall1(P.UI and P.UI.LevelRange, c.minLevel, c.maxLevel)
    if range then
        where[#where + 1] = string_format(rawget(L, "Levels %s") or "等级 %s", range)
    end
    if c.zoneName then
        where[#where + 1] = c.zoneName
    end
    m.giver = table_concat(where, "  \194\183  ")
    if c.extraNames and c.extraNames ~= "" then
        m.giver = m.giver .. "\n同图另有：" .. c.extraNames
    end
    local enemy = side and SafeCall1(Dg and Dg.EnemyEntrance, c.key, side) or nil
    local warnHex = enemy and SafeCall1(Theme and Theme.Hex, "warning") or nil
    if enemy and warnHex then
        m.giver = m.giver .. "\n|c" .. warnHex .. enemy .. "|r"
    end
    local LT = P.UI and P.UI.LevelTip
    local xs = (c.take or 0) > 0 and SafeCall1(Dg and Dg.QuestXP, c.key) or nil
    if type(xs) == "table" and not xs.maxed and (xs.levels or 0) > 0 and LT and LT.Text then
        local txt = SafeCall1(LT.Text, xs.levels)
        if txt then m.badge = SafeCall1(P.Upper, txt) or txt end
    end

    local pickBtn = {
        label = c.pickLabel or rawget(L, "Pick up the quests") or "接取任务",
        run = function() return DT and DT.PickUp and DT.PickUp(c.key) end,
    }
    local pageBtn = {
        label = rawget(L, "Open in Dungeons") or "打开副本页",
        run = function() return DT and DT.SeePage and DT.SeePage(c.key) end,
    }
    local guideBtn = {
        label = "导航至入口",
        run = function()
            local ok = Dg and Dg.GuideTo and Dg.GuideTo(c.key)
            if ok and CT and CT.Hide then CT.Hide() end
            return ok
        end,
    }
    if enemy then
        m.act = pageBtn
        m.more = (c.take or 0) > 0 and pickBtn or (c.hasEntrance and guideBtn or nil)
    elseif (c.take or 0) > 0 then
        m.act = pickBtn
        m.more = c.hasEntrance and guideBtn or pageBtn
    elseif c.hasEntrance then
        m.act = guideBtn
        m.more = pageBtn
    else
        m.act = pageBtn
        m.more = nil
    end
    m.off = {
        label = "关闭本图副本提醒",
        run = function()
            mod:GetDB().zoneDungeonAlert = false
            if CT and CT.Hide then CT.Hide() end
            F.Print("已关闭「入图副本提醒」，可在 /kk 中随时重新开启。")
        end,
    }
    m.later = {
        label = rawget(L, "Later") or "稍后",
        run = function() zoneDismissed[c.key] = GetTime() end,
    }
    return m
end

local function CheckZoneDungeonAlert(force)
    local db = mod:GetDB()
    if not force and not (mod._active and db.zoneDungeonAlert ~= false) then
        return false
    end
    if not force and _G.UnitOnTaxi then
        local okT, onTaxi = pcall(_G.UnitOnTaxi, "player")
        if okT and SafeBool(onTaxi) then return false end
    end
    local mapID = GetCurrentOutdoorMapID()
    if not mapID then return false end

    local P = GetPolestar()
    local Dg = P and P.Dungeons
    local CT = P and P.UI and P.UI.ClassToast
    local C = P and P.Compat
    if not (P and Dg and type(Dg.List) == "function" and CT and type(CT.ShowCard) == "function") then
        return false
    end
    local codexLoaded = SafeBool(SafeCall1(P.Codex and P.Codex.IsLoaded))
    if not force and not codexLoaded and not ZONE_DUNGEON_MAPS[mapID] then
        return false
    end
    local inCombat = SafeBool(SafeCall1(C and C.InCombat))
    if inCombat or (not force and CT.current) then
        pendingZoneMap = mapID
        return false
    end
    if not codexLoaded and type(Dg.Load) == "function" then
        local okL, loaded = pcall(Dg.Load)
        if not (okL and loaded) then return false end
    end

    local pInfo = SafeCall1(C and C.GetPlayerInfo)
    if type(pInfo) ~= "table" then pInfo = nil end
    local level = pInfo and F.PlainNumber(pInfo.level, nil) or nil
    local side = pInfo and SIDE_MAP[pInfo.faction or ""] or nil
    if not (level and side) then return false end

    local now = GetTime()
    local found = {}
    local okList, list = pcall(Dg.List)
    if not (okList and type(list) == "table") then return false end

    for _, d in ipairs(list) do
        if type(d) == "table" and DungeonMatchesZone(d, mapID) then
            local isRaid = d.kind == "raid"
            local kindOk = (not isRaid) or (db.zoneDungeonIncludeRaids == true) or force
            local enemyCap = SafeCall1(Dg.EnemyCapital, d.key, side)
            local lo = d.minLevel or 1
            local hi = d.maxLevel or lo or 60
            local levelOk = force
                or (db.zoneDungeonLevelOnly == false)
                or (isRaid and level >= 58)
                or (not isRaid and level >= lo - 2 and level <= hi + 5)
            local cooled = force
                or ((now - (zoneShownAt[d.key] or -1e9)) >= ZONE_ALERT_COOLDOWN and not zoneDismissed[d.key])
            if kindOk and not enemyCap and levelOk and cooled then
                local plan = SafeCall1(Dg.PickupPlan, d.key)
                local take = type(plan) == "table" and type(plan.take) == "table" and #plan.take or 0
                local best = F.PlainNumber(SafeCall1(Dg.BestAt, d.key), nil) or lo
                found[#found + 1] = {
                    key = d.key,
                    name = d.name,
                    kind = d.kind,
                    zoneName = d.zoneName,
                    minLevel = d.minLevel,
                    maxLevel = d.maxLevel,
                    best = best,
                    take = take,
                    hasEntrance = d.entrance ~= nil,
                    pickLabel = plan and SafeCall1(Dg.PickupLabel, plan) or nil,
                    gap = math_abs((best or lo) - level),
                }
            end
        end
    end
    if #found == 0 then return false end

    table_sort(found, function(a, b)
        if (a.kind == "raid") ~= (b.kind == "raid") then return a.kind ~= "raid" end
        if (a.take > 0) ~= (b.take > 0) then return a.take > 0 end
        if a.gap ~= b.gap then return a.gap < b.gap end
        return tostring(a.key) < tostring(b.key)
    end)

    local pick = found[1]
    if #found > 1 then
        local extras = {}
        for i = 2, #found do extras[#extras + 1] = found[i].name end
        pick.extraNames = table_concat(extras, "、")
    end
    local model = BuildZoneDungeonCardModel(P, pick, force == true)
    local okShow, shown = pcall(CT.ShowCard, model)
    if okShow and shown then
        -- 预览模式（force=true）绝不写入 30 分钟冷却，避免阻断后续真实进图提醒（P2-27）
        if not force then
            zoneShownAt[pick.key] = now
            for i = 2, #found do
                zoneShownAt[found[i].key] = now
            end
        end
        return true
    end
    return false
end

local function ScheduleZoneDungeonCheck(delay)
    zoneTimerGen = zoneTimerGen + 1
    local gen = zoneTimerGen
    C_Timer.After(delay or 1.2, function()
        if gen ~= zoneTimerGen or not mod._active then return end
        if _G.UnitOnTaxi then
            local okT, onTaxi = pcall(_G.UnitOnTaxi, "player")
            if okT and SafeBool(onTaxi) then return end
        end
        local mapID = GetCurrentOutdoorMapID()
        if not mapID or mapID == lastZoneMap then return end
        lastZoneMap = mapID
        pendingZoneMap = nil
        CheckZoneDungeonAlert(false)
    end)
end

local function RetryPendingZoneAlert()
    if not (mod._active and pendingZoneMap) then return end
    local m = pendingZoneMap
    pendingZoneMap = nil
    C_Timer.After(0.6, function()
        if mod._active and GetCurrentOutdoorMapID() == m then
            CheckZoneDungeonAlert(false)
        end
    end)
end

----------------------------------------------------------------------
--  6) 与 Polestar 极简导航参数补丁的轻量全局回调桥接（停用时彻底摘除）
----------------------------------------------------------------------
local function InstallBridges()
    _G.kkowoUI_PolestarHasNearbyQuestMob = function(goal)
        local db = mod:GetDB()
        if not (mod._active and db.nearbyQuestMob ~= false) then return false end
        if goal == lastMobGoal and (GetTime() - lastMobAt) <= MOB_HOLD_SEC then
            return true
        end
        local hit, name = DetectNearbyQuestMob(goal)
        if hit then
            lastMobGoal = goal
            lastMobName = name
            lastMobAt = GetTime()
            return true
        end
        return false
    end

    if not psHeadsUpHooked then
        local P = GetPolestar()
        if P and type(P.On) == "function" then
            psHeadsUpHooked = true
            P.On("HEADS_UP_HIDDEN", function(m)
                if not mod._active then return end
                if type(m) == "table" and m.kkowoZoneDungeon and not m.kkowoPreview then
                    zoneDismissed[m.kkowoZoneDungeon] = GetTime()
                end
                RetryPendingZoneAlert()
            end)
        end
    end
end

-- 提案 #10：世界地图图钉悬停实时距码数（兼容暴雪地图与 OpenMapAPI 无缝拼接地图，12.1 机密安全）
local pinDistHooked = false
local pinDistAppended = false
local pinVec2D = nil
local cachedPPosAt = -1
local cachedPInst, cachedPX, cachedPY = nil, nil, nil

local function GetOpenMapAPI()
    local om = _G.OpenMapAPI
    if type(om) == "table" and om.major == 1 then return om end
    return nil
end

local function IsMapPinOwner(owner, wmf)
    if type(owner) ~= "table" or F.IsSecret(owner) or F.IsForbiddenFrame(owner) then return false end
    if owner.normalizedX ~= nil or owner.mapID ~= nil or owner.uiMapID ~= nil
        or (not F.IsSecret(owner.data) and type(owner.data) == "table") then
        return true
    end
    local p = owner.GetParent and owner:GetParent() or nil
    local depth = 0
    while p and depth < 8 do
        if p == wmf then return true end
        if F.IsForbiddenFrame(p) or not p.GetParent then break end
        local okPar, par = pcall(p.GetParent, p)
        if not okPar then break end
        p = par
        depth = depth + 1
    end
    return false
end

local function GetCachedPlayerWorldPos()
    local now = GetTime()
    if (now - cachedPPosAt) < 0.25 and cachedPInst and cachedPX and cachedPY then
        return cachedPInst, cachedPX, cachedPY
    end
    local CM = _G.C_Map
    local okM, rawMap = pcall(CM.GetBestMapForUnit, "player")
    local pMap = okM and F.PlainNumber(rawMap, nil) or nil
    if not pMap then return nil, nil, nil end
    local okP, pPos = pcall(CM.GetPlayerMapPosition, pMap, "player")
    if not (okP and not F.IsSecret(pPos) and pPos) then return nil, nil, nil end
    local okPW, pInst, pWPos = pcall(CM.GetWorldPosFromMapPos, pMap, pPos)
    if not (okPW and not F.IsSecret(pWPos) and pWPos and pWPos.GetXY) then return nil, nil, nil end
    local okPXY, px, py = pcall(pWPos.GetXY, pWPos)
    pInst = F.PlainNumber(pInst, nil)
    px = okPXY and F.PlainNumber(px, nil) or nil
    py = okPXY and F.PlainNumber(py, nil) or nil
    if not (pInst and px and py) then return nil, nil, nil end
    cachedPPosAt, cachedPInst, cachedPX, cachedPY = now, pInst, px, py
    return pInst, px, py
end

local function ResolvePinWorldPos(owner, wmf)
    if F.IsForbiddenFrame(owner) then return nil, nil, nil end
    local mapID = nil
    local nx, ny = nil, nil
    if type(owner) == "table" and not F.IsSecret(owner) then
        local odata = (not F.IsSecret(owner.data) and type(owner.data) == "table") and owner.data or nil
        nx = F.PlainNumber(owner.normalizedX, nil) or F.PlainNumber(owner.x, nil)
            or (odata and F.PlainNumber(odata.x, nil))
        ny = F.PlainNumber(owner.normalizedY, nil) or F.PlainNumber(owner.y, nil)
            or (odata and F.PlainNumber(odata.y, nil))
        mapID = F.PlainNumber(owner.mapID, nil) or F.PlainNumber(owner.uiMapID, nil)
            or (odata and (F.PlainNumber(odata.mapID, nil) or F.PlainNumber(odata.uiMapID, nil)))
        if nx and ny and (nx > 1 or ny > 1) then
            nx, ny = nx / 100, ny / 100
        end
    end
    local overMap = (wmf and wmf.IsMouseOver) and (select(2, pcall(wmf.IsMouseOver, wmf)) == true) or false
    local om = GetOpenMapAPI()
    local omStitched = false
    if om and om.IsStitched then
        local okSt, st = pcall(om.IsStitched)
        omStitched = okSt and (not F.IsSecret(st)) and st == true
    end
    if (not nx or not ny) and overMap and omStitched and om.CursorPosition and om.MapAt then
        local okC, u, v = pcall(om.CursorPosition)
        if okC and type(u) == "number" and type(v) == "number" then
            local okM, mAt = pcall(om.MapAt, u, v)
            if okM and type(mAt) == "number" and om.MapFromWorld then
                local okXY, mx, my = pcall(om.MapFromWorld, mAt, u, v)
                if okXY and type(mx) == "number" and type(my) == "number" then
                    mapID, nx, ny = mAt, mx, my
                end
            end
        end
    end
    if not mapID and wmf and wmf.GetMapID then
        local okM, mid = pcall(wmf.GetMapID, wmf)
        mapID = okM and F.PlainNumber(mid, nil) or nil
    end
    if (not nx or not ny) and overMap and owner and wmf and wmf.GetCanvas then
        local canvas = wmf:GetCanvas()
        if canvas and not F.IsForbiddenFrame(canvas) and canvas.GetLeft and owner.GetCenter then
            local okL, cl = pcall(canvas.GetLeft, canvas)
            local okT, ct = pcall(canvas.GetTop, canvas)
            local okW, cw = pcall(canvas.GetWidth, canvas)
            local okH, ch = pcall(canvas.GetHeight, canvas)
            local okC, cx, cy = pcall(owner.GetCenter, owner)
            cl = okL and F.PlainNumber(cl, nil); ct = okT and F.PlainNumber(ct, nil)
            cw = okW and F.PlainNumber(cw, nil); ch = okH and F.PlainNumber(ch, nil)
            cx = okC and F.PlainNumber(cx, nil); cy = okC and F.PlainNumber(cy, nil)
            if cl and ct and cw and ch and cw > 10 and ch > 10 and cx and cy then
                nx = (cx - cl) / cw
                ny = (ct - cy) / ch
            end
        end
    end
    if not (mapID and nx and ny and nx >= 0 and nx <= 1 and ny >= 0 and ny <= 1) then
        return nil, nil, nil
    end
    if _G.C_Map and _G.C_Map.GetWorldPosFromMapPos and _G.CreateVector2D then
        local vec = pinVec2D
        if vec and type(vec.SetXY) == "function" then
            vec:SetXY(nx, ny)
        else
            vec = _G.CreateVector2D(nx, ny)
            if type(vec) == "table" and type(vec.SetXY) == "function" then
                pinVec2D = vec
            end
        end
        local okW, inst, wPos = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, vec)
        if okW and not F.IsSecret(wPos) and wPos and wPos.GetXY then
            local okXY, wx, wy = pcall(wPos.GetXY, wPos)
            return F.PlainNumber(inst, nil), F.PlainNumber(wx, nil), F.PlainNumber(wy, nil)
        end
    end
    return nil, nil, nil
end

local function AppendPinHoverDistance(tt)
    if pinDistAppended or not (mod._active and mod:GetDB().pinHoverDistance ~= false) then return end
    if F.IsForbiddenFrame(tt) then return end
    local wmf = _G.WorldMapFrame
    if not F.SafeIsShown(wmf) then return end
    if not (_G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetPlayerMapPosition and _G.C_Map.GetWorldPosFromMapPos) then
        return
    end
    local okO, owner = pcall(tt.GetOwner, tt)
    if not okO or F.IsForbiddenFrame(owner) or owner == _G.UIParent or owner == wmf then return end
    -- 先判 owner 是否隶属世界地图/图钉，非地图悬停（技能栏/小地图/任务栏按钮）立即返回零坐标查询
    if not IsMapPinOwner(owner, wmf) then return end

    local pInst, px, py = GetCachedPlayerWorldPos()
    if not (pInst and px and py) then return end

    local tInst, tx, ty = ResolvePinWorldPos(owner, wmf)
    if not (tInst and tx and ty and tInst == pInst) then return end
    local dx, dy = tx - px, ty - py
    local dist = math_floor(math_sqrt(dx * dx + dy * dy) + 0.5)
    if dist >= 0 and dist <= 25000 then
        pinDistAppended = true
        pcall(tt.AddLine, tt, string_format("当前距离 ≈ %d 码", dist), 0.44, 0.86, 0.94)
        pcall(tt.Show, tt)
    end
end

local function HookPinHoverDistanceOnce()
    if pinDistHooked then return end
    local tt = _G.GameTooltip
    if not (tt and tt.HookScript) then return end
    pinDistHooked = true
    tt:HookScript("OnShow", function(self)
        pinDistAppended = false
        AppendPinHoverDistance(self)
    end)
    tt:HookScript("OnHide", function()
        pinDistAppended = false
    end)
end

local function RemoveBridges()
    _G.kkowoUI_PolestarHasNearbyQuestMob = nil
end

function mod:PreviewZoneDungeon()
    if not self._active then return end
    if not CheckZoneDungeonAlert(true) then
        F.Print("当前所在地图未检测到地下城/副本。")
    end
end

local function StartTicker()
    if scanTicker or not (C_Timer and C_Timer.NewTicker) then return end
    scanTicker = C_Timer.NewTicker(SCAN_INTERVAL, ScanNearbyQuestMobs)
end

local function StopTicker()
    if scanTicker then
        scanTicker:Cancel()
        scanTicker = nil
    end
end

-- 副本内彻底停止 0.8s 后台轮询，出本后再自动恢复（副本战斗零开销）
local function SyncTickerForInstance()
    if not mod._active then
        StopTicker()
        return
    end
    local inInst = false
    if _G.IsInInstance then
        local okI, res = pcall(_G.IsInInstance)
        inInst = okI and SafeBool(res)
    end
    if inInst then
        StopTicker()
        HideNearbyBanner(true)
        ClearCustomPolestarPins()
    else
        StartTicker()
    end
end

----------------------------------------------------------------------
--  生命周期与 /kk 面板选项
----------------------------------------------------------------------
function mod:OnEnable()
    local db = self:GetDB()
    if not db.v2MapMarkersMigrated then
        db.v2MapMarkersMigrated = true
        if db.preferRoads == true and db.savedRouteStyle ~= nil then
            db.preferRoads = false
        end
        if db.nearbyMobBanner == true then
            db.nearbyMobBanner = false
        end
    end
    InstallBridges()
    HookPinHoverDistanceOnce()
    SyncTickerForInstance()
    if not bootSyncDone then
        bootSyncDone = true
        C_Timer.After(1.5, function()
            if mod._active then
                SyncRouteStyle()
                SyncPolestarMobMarkers()
                PolishPolestarGuideWrap()
            end
        end)
    else
        SyncRouteStyle()
        SyncPolestarMobMarkers()
        PolishPolestarGuideWrap()
    end
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        cachedPPosAt = -1
        lastZoneMap = GetCurrentOutdoorMapID()
        SyncTickerForInstance()
        C_Timer.After(1.0, function()
            if mod._active then
                SyncRouteStyle()
                SyncPolestarMobMarkers()
                PolishPolestarGuideWrap()
            end
        end)
    end)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", function()
        cachedPPosAt = -1
        HideNearbyBanner(true)
        ClearCustomPolestarPins()
        lastMobGoal = nil
        SyncTickerForInstance()
        ScheduleZoneDungeonCheck(1.2)
    end)
    self:RegisterEvent("PLAYER_CONTROL_GAINED", function()
        ScheduleZoneDungeonCheck(0.8)
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", RetryPendingZoneAlert)
end

function mod:OnDisable()
    StopTicker()
    HideNearbyBanner(true)
    ClearCustomPolestarPins()
    lastMobGoal = nil
    lastMobName = nil
    lastMobAt = 0
    pendingZoneMap = nil
    RemoveBridges()
    SyncRouteStyle(false)
    SyncPolestarMobMarkers(false)
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "地图怪点图标",
        tooltip = "在大地图和小地图显示北极星任务怪与物品刷新点。",
        getValue = function() return db.enableNativeMobMarkers ~= false end,
        setValue = function(v)
            db.enableNativeMobMarkers = v == true
            SyncPolestarMobMarkers()
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "任务物品高亮",
        tooltip = "为当前任务交互物品加上醒目金色图钉，远处也能一眼看到。",
        getValue = function() return db.boostQuestObjectPins ~= false end,
        setValue = function(v)
            db.boostQuestObjectPins = v == true
            if not db.boostQuestObjectPins then ClearCustomPolestarPins("kkowoQuestObjects") end
        end,
    }, {
        type = "toggle",
        text = "任务怪锁定",
        tooltip = "视野内还有任务怪时不切去远处，并在地图标注就近怪点。",
        getValue = function() return db.nearbyQuestMob ~= false end,
        setValue = function(v)
            db.nearbyQuestMob = v == true
            if not db.nearbyQuestMob then
                HideNearbyBanner(true)
                ClearCustomPolestarPins("kkowoNearbyMob")
            end
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "入图副本提醒",
        tooltip = "进入含地下城的地图时弹出卡片，显示可接任务与导航入口。",
        getValue = function() return db.zoneDungeonAlert ~= false end,
        setValue = function(v) db.zoneDungeonAlert = v == true end,
    }, {
        type = "toggle",
        text = "仅适级副本",
        tooltip = "只提醒适合当前等级的地下城，避免路过低级图反复弹窗。",
        disabled = function() return db.zoneDungeonAlert == false end,
        getValue = function() return db.zoneDungeonLevelOnly ~= false end,
        setValue = function(v) db.zoneDungeonLevelOnly = v == true end,
    })
    y = y - h

    local function buildAdv(w, p, curY)
        local _, rh
        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "优先走大路",
            tooltip = "默认关闭保持均衡寻路；开启后强制优先走大路。",
            getValue = function() return db.preferRoads == true end,
            setValue = function(v)
                db.preferRoads = v == true
                SyncRouteStyle()
            end,
        }, {
            type = "toggle",
            text = "旧版怪点横幅",
            tooltip = "默认关闭（已改用地图图标）；需要顶部文字横幅时再开启。",
            disabled = function() return db.nearbyQuestMob == false end,
            getValue = function() return db.nearbyMobBanner == true end,
            setValue = function(v)
                db.nearbyMobBanner = v == true
                if not db.nearbyMobBanner then HideNearbyBanner(true) end
            end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "包含团队副本",
            tooltip = "进入熔火之心、黑翼之巢等团本所在地图时一并提醒。",
            disabled = function() return db.zoneDungeonAlert == false end,
            getValue = function() return db.zoneDungeonIncludeRaids == true end,
            setValue = function(v) db.zoneDungeonIncludeRaids = v == true end,
        }, {
            type = "toggle",
            text = "自动切近怪点",
            tooltip = "附近发现任务怪且 55 码内有备选怪区时自动切换导航点。",
            disabled = function() return db.nearbyQuestMob == false end,
            getValue = function() return db.autoSnapSpot ~= false end,
            setValue = function(v) db.autoSnapSpot = v == true end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "图钉悬停测距",
            tooltip = "悬停大地图任务怪或图钉时显示距离码数，兼容 OpenMap。",
            getValue = function() return db.pinHoverDistance ~= false end,
            setValue = function(v) db.pinHoverDistance = v == true end,
        }, blank)
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "labeledButton",
            text = "重算导航路线",
            buttonText = "立即重算",
            width = 110,
            tooltip = "清空寻路缓存并按当前位置重新规划北极星路线与箭头。",
            onClick = ForceReplanNow,
        }, {
            type = "labeledButton",
            text = "预览副本提醒",
            buttonText = "立即预览",
            width = 110,
            tooltip = "立即预览当前所在地图的地下城提醒卡片。",
            onClick = function()
                mod:PreviewZoneDungeon()
            end,
        })
        curY = curY - rh
        return curY
    end

    if type(F.BuildAdvancedSection) == "function" then
        y = F.BuildAdvancedSection("polestarNav", W, parent, y, buildAdv, blank)
    else
        y = buildAdv(W, parent, y)
    end
    return y
end
