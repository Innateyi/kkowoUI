----------------------------------------------------------------------
--  kkowoUI_Integrations — PolestarNavPlus.lua
--  Polestar 导航与任务怪零侵入增强 + 27 地下城入图提醒 + 大地图图钉悬停测距
--    • 道路优先模式无损切换与还原
--    • 自动开启北极星原生任务怪/物品刷新点图标 + 金边任务物品图钉高亮
--    • 视野/姓名板实时检测任务怪，防止 Polestar 把玩家赶去远处，必要时自动切近刷怪点
--    • 27 个地下城/团本所在地图到达提醒卡片（零补丁复用 Polestar.UI.ClassToast）
--    • 世界地图图钉悬停距离测算（兼容 OpenMapAPI 拼接地图）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_abs, math_floor, math_max, math_sqrt, pairs, pcall, rawget, select, setmetatable, tonumber, tostring, type =
    ipairs, math.abs, math.floor, math.max, math.sqrt, pairs, pcall, rawget, select, setmetatable, tonumber, tostring, type
local string_format = string.format
local table_concat, table_sort = table.concat, table.sort
local CreateFrame = _G.CreateFrame
local C_Timer = _G.C_Timer
local GetTime = _G.GetTime

local mod = F.RegisterModule("polestarNav", {
    title = "北极星导航优化",
    desc = "优化北极星地图怪点图钉、任务怪就近锁定、大地图悬停测距与 27 地下城入图提醒。",
    group = "integrations",
    order = 20,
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
        pinHoverDistance = true,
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
            if ok and type(m) == "table" then questieTT = m end
        end
    end
    return questieTT or nil
end

----------------------------------------------------------------------
--  1) 道路优先与原生怪点图标同步
----------------------------------------------------------------------
local function SyncRouteStyle(wantOn)
    local P = GetPolestar()
    if not (P and type(P.Get) == "function" and type(P.Set) == "function") then return end
    local db = mod:GetDB()
    local want = (wantOn ~= nil) and wantOn or (mod._active and db.preferRoads == true)
    if want then
        local okG, cur = pcall(P.Get, "nav.routeStyle")
        cur = okG and F.PlainString(cur, nil) or nil
        if db.savedRouteStyle == nil then db.savedRouteStyle = cur or "balanced" end
        if cur ~= "roads" then pcall(P.Set, "nav.routeStyle", "roads") end
    elseif type(db.savedRouteStyle) == "string" and db.savedRouteStyle ~= "" then
        pcall(P.Set, "nav.routeStyle", db.savedRouteStyle)
        db.savedRouteStyle = nil
    end
end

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

local objIdsBuf, seenCoordBuf, objPinsBuf, objPinPool = {}, {}, {}, {}
local lastObjGoalRef, lastObjWpMap, lastObjWpX, lastObjWpY, lastObjCodexLoaded = nil, nil, nil, nil, nil
local lastMobPinMap, lastMobPinX, lastMobPinY, lastMobPinName = nil, nil, nil, nil
local nearbyMobPinEntry = {
    map = 0, x = 0, y = 0,
    icon = "Interface\\AddOns\\Polestar\\Media\\UI\\icon-kill",
    size = 16, minimapSize = 14, glow = true,
    ring = NEARBY_MOB_RING, color = NEARBY_MOB_COLOR, tooltip = "",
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
            size = 18, minimapSize = 15, glow = true, pulse = true,
            ring = QUEST_OBJ_RING, color = QUEST_OBJ_COLOR,
        }
        objPinPool[idx] = entry
    end
    entry.map, entry.x, entry.y, entry.f = mapID, x, y, f
    entry.tooltip = "任务物品 · " .. objLabel
    objPinsBuf[idx] = entry
end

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
    if goal == lastObjGoalRef and wp.map == lastObjWpMap and wp.x == lastObjWpX
        and wp.y == lastObjWpY and codexLoaded == lastObjCodexLoaded then
        return
    end
    lastObjGoalRef, lastObjWpMap, lastObjWpX, lastObjWpY, lastObjCodexLoaded = goal, wp.map, wp.x, wp.y, codexLoaded

    for i = #objIdsBuf, 1, -1 do objIdsBuf[i] = nil end
    if type(goal.object) == "number" and goal.object > 0 then objIdsBuf[#objIdsBuf + 1] = goal.object end
    if type(goal.item) == "number" and codexLoaded and type(X.Item) == "function" then
        local okI, rec = pcall(X.Item, goal.item)
        if okI and type(rec) == "table" and type(rec.sources) == "table" then
            for _, src in ipairs(rec.sources) do
                if type(src) == "table" and (src.kind == "object" or src.type == "object") then
                    local oid = tonumber(src.object or src.id)
                    if oid and oid > 0 then objIdsBuf[#objIdsBuf + 1] = oid end
                end
            end
        end
    end
    if #objIdsBuf == 0 and goal.t ~= "interact" then
        if lastObjPinSig ~= nil then pcall(Pins.ClearLayer, "kkowoQuestObjects"); lastObjPinSig = nil end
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
            if type(sp) == "table" then AppendQuestObjPin(sp.map or wp.map, sp.x, sp.y, sp.f or wp.f, objLabel) end
        end
    end
    if wp.map and wp.x and wp.y then AppendQuestObjPin(wp.map, wp.x, wp.y, wp.f, objLabel) end
    if #objPinsBuf < 8 and #objIdsBuf > 0 and codexLoaded and type(X.Object) == "function" then
        local curMap = wp.map
        for _, oid in ipairs(objIdsBuf) do
            local okR, orec = pcall(X.Object, oid)
            local list = okR and type(orec) == "table" and type(orec.spawns) == "table" and curMap and orec.spawns[curMap]
            if type(list) == "table" then
                for _, pt in ipairs(list) do
                    if type(pt) == "table" then AppendQuestObjPin(curMap, pt[1] or pt.x, pt[2] or pt.y, wp.f, objLabel) end
                end
            end
        end
    end
    if #objPinsBuf == 0 then
        if lastObjPinSig ~= nil then pcall(Pins.ClearLayer, "kkowoQuestObjects"); lastObjPinSig = nil end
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
    if px <= 1.0 and py <= 1.0 then px, py = px * 100, py * 100 end
    local nm = tostring(mobName or "任务目标")
    if lastMobPinSig ~= nil and mapID == lastMobPinMap and nm == lastMobPinName and lastMobPinX and lastMobPinY then
        local dx, dy = px - lastMobPinX, py - lastMobPinY
        if (dx * dx + dy * dy) < 0.16 then return end
    end
    lastMobPinMap, lastMobPinX, lastMobPinY, lastMobPinName = mapID, px, py, nm
    lastMobPinSig = true
    nearbyMobPinEntry.map, nearbyMobPinEntry.x, nearbyMobPinEntry.y = mapID, px, py
    nearbyMobPinEntry.tooltip = "附近任务怪 · " .. nm
    pcall(Pins.SetLayer, "kkowoNearbyMob", nearbyMobPinsBuf, NEARBY_MOB_LAYER_OPTS)
end

local function PolishPolestarGuideWrap()
    local P = GetPolestar()
    local gf = (P and P.UI and P.UI.GuideFrame and P.UI.GuideFrame.frame) or _G.PolestarGuideFrame
    if not gf or F.IsForbiddenFrame(gf) or guideWrapPolished[gf] then return end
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

function mod:ForceReplanNow()
    local P = GetPolestar()
    if not (P and type(P.Nav) == "table") then
        F.Print("未检测到北极星指南插件。")
        return false
    end
    local walk = P.Nav.walk
    if type(walk) == "table" and type(walk.Clear) == "function" then pcall(walk.Clear) end
    if type(P.Nav.Refresh) == "function" then pcall(P.Nav.Refresh) end
    F.Print("已重算北极星指南路线。")
    return true
end

----------------------------------------------------------------------
--  2) 附近任务怪检测 & 顶部胶囊提示（DaylightUI 外壳 + Mover）
----------------------------------------------------------------------
local function IsMobHuntGoal(goal)
    if type(goal) ~= "table" then return false end
    return goal.t == "kill" or goal.t == "collect" or goal.grind == true
end

local function GetActiveGoal()
    local P = GetPolestar()
    local E = P and P.Engine
    if not (E and type(E.GetWaypoint) == "function" and type(E.GetGuide) == "function") then return nil, nil end
    local okW, wp = pcall(E.GetWaypoint)
    if not (okW and type(wp) == "table") then return nil, nil end
    local okG, guide = pcall(E.GetGuide)
    if not (okG and type(guide) == "table" and type(guide.steps) == "table") then return wp, nil end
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
            if locName and locName ~= "" then names[locName] = true; label = label or locName end
        end
    end
    if type(goal.target) == "string" and goal.target ~= "" then
        names[goal.target] = true
        label = label or goal.target
    end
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
    local info = { ids = ids, names = names, quest = type(goal.quest) == "number" and goal.quest or nil, label = label }
    goalInfoCache[goal] = info
    return info
end

local function UnitMatchesGoal(unit, info)
    if not unit or type(_G.UnitExists) ~= "function" then return false, nil end
    local okE, exists = pcall(_G.UnitExists, unit)
    if not (okE and SafeBool(exists)) then return false, nil end
    if _G.UnitIsPlayer then
        local okP, isPlayer = pcall(_G.UnitIsPlayer, unit)
        if okP and SafeBool(isPlayer) then return false, nil end
    end
    local deadFn = _G.UnitIsDeadOrGhost or _G.UnitIsDead
    if deadFn then
        local okD, isDead = pcall(deadFn, unit)
        if okD and SafeBool(isDead) then return false, nil end
    end
    local okN, rawName = pcall(_G.UnitName, unit)
    local uname = okN and F.PlainString(rawName, nil) or nil
    local npcId = nil
    if _G.UnitGUID then
        local okG, rawGuid = pcall(_G.UnitGUID, unit)
        local guid = okG and F.PlainString(rawGuid, nil) or nil
        if guid then npcId = tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")) end
    end
    if npcId and info.ids[npcId] then return true, uname or info.label or ("NPC #" .. npcId) end
    if uname and uname ~= "" and info.names[uname] then return true, uname end
    if npcId and info.quest then
        local qtt = GetQuestieTooltips()
        local entries = qtt and type(qtt.lookupByKey) == "table" and qtt.lookupByKey["m_" .. npcId]
        if type(entries) == "table" then
            for _, entry in pairs(entries) do
                if type(entry) == "table" and entry.questId == info.quest then
                    if type(entry.objective) ~= "table" or entry.objective.Completed ~= true then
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
                if type(plate) == "table" and not F.IsForbiddenFrame(plate) then
                    local uf = plate.UnitFrame
                    local u = plate.namePlateUnitToken or (uf and not F.IsForbiddenFrame(uf) and uf.unit)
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

local function EnsureNearbyBanner()
    if nearbyBanner then return nearbyBanner end
    local f = CreateFrame("Frame", "kkowoUI_NearbyQuestMobBanner", _G.UIParent)
    f:SetSize(286, 50)
    f:SetPoint("TOP", _G.UIParent, "TOP", 0, -172)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(78)
    f:EnableMouse(false)
    F.SkinFrame(f, { bgAlpha = 0.88 })

    local title = F.CreateText(f, "body", "CENTER")
    title:SetPoint("TOP", f, "TOP", 0, -8)
    title:SetWordWrap(false)

    local sub = F.CreateText(f, "tiny", "CENTER")
    sub:SetPoint("BOTTOM", f, "BOTTOM", 0, 7)
    sub:SetWordWrap(false)

    f._title, f._sub = title, sub
    F.RegisterMover(f, "PolestarNearbyBanner", "北极星附近任务怪提示", { "TOP", _G.UIParent, "TOP", 0, -172 })
    f:Hide()
    nearbyBanner = f
    return f
end

local function HideNearbyBanner()
    lastBannerKey = nil
    if nearbyBanner then nearbyBanner:Hide() end
end

local function ShowNearbyBanner(mobName, distYards)
    local f = EnsureNearbyBanner()
    local distRounded = math_floor((distYards or 0) / 10 + 0.5) * 10
    local key = tostring(mobName) .. ":" .. tostring(distRounded)
    if key ~= lastBannerKey or not f:IsShown() then
        lastBannerKey = key
        local hex = F.RGBToHex(COL_EMERALD[1], COL_EMERALD[2], COL_EMERALD[3])
        f._title:SetText(string_format("|cff%s附近已有任务怪|r  ·  %s", hex, tostring(mobName)))
        f._sub:SetText(string_format("北极星导航指向 %d 码外，可直接在附近击杀", math_floor(distYards + 0.5)))
        local w = math_max(
            F.PlainNumber(f._title:GetStringWidth(), 200) or 200,
            F.PlainNumber(f._sub:GetStringWidth(), 200) or 200
        )
        f:SetSize(math_max(250, math_floor(w + 36)), 50)
        F.SkinFrame(f, { bgAlpha = 0.88 })
        f:Show()
    end
end

local function TrySnapCloserSpot(P, wp, goal, pc, px, py)
    if mod:GetDB().autoSnapSpot == false then return false end
    if type(goal.spots) ~= "table" or #goal.spots < 2 then return false end
    local E, C = P and P.Engine, P and P.Compat
    if not (E and C and type(E.CycleSpot) == "function" and type(C.MapToWorld) == "function") then return false end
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
                if d < bestDist then bestDist, bestIdx = d, i end
            end
        end
    end
    if bestIdx and bestIdx ~= curIdx and wp.stepIndex and wp.goalIndex then
        lastSnapAt[goal] = now
        return pcall(E.CycleSpot, wp.stepIndex, wp.goalIndex, bestIdx) == true
    end
    return false
end

local function ScanNearbyQuestMobs()
    local db = mod:GetDB()
    if not mod._active then
        HideNearbyBanner(); ClearCustomPolestarPins(); return
    end
    if _G.IsInInstance then
        local okI, inInst = pcall(_G.IsInInstance)
        if okI and SafeBool(inInst) then HideNearbyBanner(); ClearCustomPolestarPins(); return end
    end
    local P = GetPolestar()
    if not P then HideNearbyBanner(); return end
    PolishPolestarGuideWrap()
    local wp, goal = GetActiveGoal()
    UpdateQuestObjectPins(P, wp, goal)
    if db.nearbyQuestMob == false or not (wp and goal and IsMobHuntGoal(goal)) then
        HideNearbyBanner(); ClearCustomPolestarPins("kkowoNearbyMob"); return
    end
    local now = GetTime()
    local hit, mobName = DetectNearbyQuestMob(goal)
    if hit then
        lastMobGoal, lastMobName, lastMobAt = goal, mobName, now
    elseif lastMobGoal == goal and (now - lastMobAt) <= MOB_HOLD_SEC then
        hit, mobName = true, lastMobName
    else
        HideNearbyBanner(); ClearCustomPolestarPins("kkowoNearbyMob"); return
    end
    local C = P.Compat
    if not (C and type(C.GetPlayerWorldPosition) == "function" and type(C.MapToWorld) == "function") then
        HideNearbyBanner(); ClearCustomPolestarPins("kkowoNearbyMob"); return
    end
    local okP, pc, px, py = pcall(C.GetPlayerWorldPosition)
    local okT, tc, tx, ty = pcall(C.MapToWorld, wp.map, wp.x, wp.y, wp.f)
    pc, px, py = okP and F.PlainNumber(pc, nil), okP and F.PlainNumber(px, nil), okP and F.PlainNumber(py, nil)
    tc, tx, ty = okT and F.PlainNumber(tc, nil), okT and F.PlainNumber(tx, nil), okT and F.PlainNumber(ty, nil)
    if not (pc and tc and pc == tc and px and py and tx and ty) then
        HideNearbyBanner(); ClearCustomPolestarPins("kkowoNearbyMob"); return
    end
    local effDist = math_max(0, math_sqrt((tx - px) * (tx - px) + (ty - py) * (ty - py)) - (tonumber(wp.area) or 0))
    if effDist > FAR_WAYPOINT_YD then
        if TrySnapCloserSpot(P, wp, goal, pc, px, py) then
            HideNearbyBanner(); ClearCustomPolestarPins("kkowoNearbyMob"); return
        end
        if db.nearbyMobBanner == true then
            ShowNearbyBanner(mobName or "任务目标", effDist)
            ClearCustomPolestarPins("kkowoNearbyMob")
        else
            HideNearbyBanner()
            UpdateNearbyMobMapPin(P, mobName)
        end
    else
        HideNearbyBanner()
        ClearCustomPolestarPins("kkowoNearbyMob")
    end
end

----------------------------------------------------------------------
--  3) 27 个地下城所在地图到达卡片提醒（复用 Polestar.UI.ClassToast）
----------------------------------------------------------------------
local ZONE_DUNGEON_MAPS = {
    [1413] = true, [1416] = true, [1418] = true, [1420] = true, [1421] = true,
    [1422] = true, [1423] = true, [1426] = true, [1427] = true, [1428] = true,
    [1434] = true, [1435] = true, [1436] = true, [1437] = true, [1440] = true,
    [1443] = true, [1444] = true, [1445] = true, [1446] = true, [1447] = true,
    [1449] = true, [1451] = true, [1453] = true, [1454] = true, [1455] = true,
    [1458] = true, [2548] = true,
}
mod.ZONE_DUNGEON_MAPS = ZONE_DUNGEON_MAPS

local SIDE_MAP = { Alliance = "A", Horde = "H" }
local ZONE_ALERT_COOLDOWN = 1800
local zoneShownAt, zoneDismissed = {}, {}
local lastZoneMap, pendingZoneMap = nil, nil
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

local function CheckZoneDungeonAlert(force)
    local db = mod:GetDB()
    if not force and not (mod._active and db.zoneDungeonAlert ~= false) then return false end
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
    if not (P and Dg and type(Dg.List) == "function" and CT and type(CT.ShowCard) == "function") then return false end
    local codexLoaded = SafeBool(SafeCall1(P.Codex and P.Codex.IsLoaded))
    if not force and not codexLoaded and not ZONE_DUNGEON_MAPS[mapID] then return false end
    if SafeBool(SafeCall1(C and C.InCombat)) or (not force and CT.current) then
        pendingZoneMap = mapID
        return false
    end
    if not codexLoaded and type(Dg.Load) == "function" then
        local okL, loaded = pcall(Dg.Load)
        if not (okL and loaded) then return false end
    end
    local pInfo = SafeCall1(C and C.GetPlayerInfo)
    if type(pInfo) ~= "table" then return false end
    local level = F.PlainNumber(pInfo.level, nil)
    local side = SIDE_MAP[pInfo.faction or ""]
    if not (level and side) then return false end
    local okList, list = pcall(Dg.List)
    if not (okList and type(list) == "table") then return false end

    local now = GetTime()
    local found = {}
    for _, d in ipairs(list) do
        if type(d) == "table" and DungeonMatchesZone(d, mapID) then
            local isRaid = d.kind == "raid"
            local kindOk = (not isRaid) or (db.zoneDungeonIncludeRaids == true) or force
            local enemyCap = SafeCall1(Dg.EnemyCapital, d.key, side)
            local lo, hi = d.minLevel or 1, d.maxLevel or d.minLevel or 60
            local levelOk = force or (db.zoneDungeonLevelOnly == false)
                or (isRaid and level >= 58) or (not isRaid and level >= lo - 2 and level <= hi + 5)
            local cooled = force or ((now - (zoneShownAt[d.key] or -1e9)) >= ZONE_ALERT_COOLDOWN and not zoneDismissed[d.key])
            if kindOk and not enemyCap and levelOk and cooled then
                local plan = SafeCall1(Dg.PickupPlan, d.key)
                local take = type(plan) == "table" and type(plan.take) == "table" and #plan.take or 0
                local best = F.PlainNumber(SafeCall1(Dg.BestAt, d.key), nil) or lo
                found[#found + 1] = {
                    key = d.key, name = d.name, kind = d.kind, zoneName = d.zoneName,
                    minLevel = d.minLevel, maxLevel = d.maxLevel, best = best, take = take,
                    hasEntrance = d.entrance ~= nil, pickLabel = plan and SafeCall1(Dg.PickupLabel, plan) or nil,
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
    local DT = P.UI and P.UI.DungeonToast
    local L = type(P.L) == "table" and P.L or {}
    local isRaid = pick.kind == "raid"
    local m = {
        kkowoZoneDungeon = pick.key,
        kkowoPreview = force == true,
        art = SafeCall1(Dg.Art, pick.key),
        head = isRaid and "当前地图 · 团队副本" or "当前地图 · 地下城",
        title = string_format("本图副本：%s", tostring(pick.name)),
        giver = (pick.take > 0 and string_format("%d 个可接任务", pick.take) or "已到达副本所在地图")
            .. (pick.zoneName and ("  ·  " .. pick.zoneName) or ""),
        act = {
            label = rawget(L, "Open in Dungeons") or "打开副本页",
            run = function() return DT and DT.SeePage and DT.SeePage(pick.key) end,
        },
        later = {
            label = rawget(L, "Later") or "稍后",
            run = function() zoneDismissed[pick.key] = GetTime() end,
        },
    }
    local okShow, shown = pcall(CT.ShowCard, m)
    if okShow and shown then
        if not force then
            for i = 1, #found do zoneShownAt[found[i].key] = now end
        end
        return true
    end
    return false
end

local function ScheduleZoneDungeonCheck(delay)
    zoneTimerGen = zoneTimerGen + 1
    local gen = zoneTimerGen
    if C_Timer and C_Timer.After then
        C_Timer.After(delay or 1.2, function()
            if gen ~= zoneTimerGen or not mod._active then return end
            local mapID = GetCurrentOutdoorMapID()
            if not mapID or mapID == lastZoneMap then return end
            lastZoneMap = mapID
            pendingZoneMap = nil
            CheckZoneDungeonAlert(false)
        end)
    end
end

local function RetryPendingZoneAlert()
    if not (mod._active and pendingZoneMap) then return end
    local m = pendingZoneMap
    pendingZoneMap = nil
    if C_Timer and C_Timer.After then
        C_Timer.After(0.6, function()
            if mod._active and GetCurrentOutdoorMapID() == m then CheckZoneDungeonAlert(false) end
        end)
    end
end

----------------------------------------------------------------------
--  4) 悬停世界地图图钉实时测距（兼容 OpenMapAPI）
----------------------------------------------------------------------
local pinDistHooked = false
local pinDistAppended = false
local pinVec2D = nil
local cachedPPosAt = -1
local cachedPInst, cachedPX, cachedPY = nil, nil, nil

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

local function AppendPinHoverDistance(tt)
    if pinDistAppended or not (mod._active and mod:GetDB().pinHoverDistance ~= false) then return end
    if F.IsForbiddenFrame(tt) then return end
    local wmf = _G.WorldMapFrame
    if not F.SafeIsShown(wmf) then return end
    local CM = _G.C_Map
    if not (CM and CM.GetBestMapForUnit and CM.GetPlayerMapPosition and CM.GetWorldPosFromMapPos) then return end
    local okO, owner = pcall(tt.GetOwner, tt)
    if not okO or F.IsForbiddenFrame(owner) or owner == _G.UIParent or owner == wmf then return end
    if not IsMapPinOwner(owner, wmf) then return end

    local now = GetTime()
    if (now - cachedPPosAt) >= 0.25 or not (cachedPInst and cachedPX and cachedPY) then
        local okM, rawMap = pcall(CM.GetBestMapForUnit, "player")
        local pMap = okM and F.PlainNumber(rawMap, nil) or nil
        if not pMap then return end
        local okP, pPos = pcall(CM.GetPlayerMapPosition, pMap, "player")
        if not (okP and not F.IsSecret(pPos) and pPos) then return end
        local okPW, pInst, pWPos = pcall(CM.GetWorldPosFromMapPos, pMap, pPos)
        if not (okPW and not F.IsSecret(pWPos) and pWPos and pWPos.GetXY) then return end
        local okPXY, px, py = pcall(pWPos.GetXY, pWPos)
        pInst = F.PlainNumber(pInst, nil)
        px = okPXY and F.PlainNumber(px, nil) or nil
        py = okPXY and F.PlainNumber(py, nil) or nil
        if not (pInst and px and py) then return end
        cachedPPosAt, cachedPInst, cachedPX, cachedPY = now, pInst, px, py
    end

    local odata = (not F.IsSecret(owner.data) and type(owner.data) == "table") and owner.data or nil
    local nx = F.PlainNumber(owner.normalizedX, nil) or F.PlainNumber(owner.x, nil) or (odata and F.PlainNumber(odata.x, nil))
    local ny = F.PlainNumber(owner.normalizedY, nil) or F.PlainNumber(owner.y, nil) or (odata and F.PlainNumber(odata.y, nil))
    local mapID = F.PlainNumber(owner.mapID, nil) or F.PlainNumber(owner.uiMapID, nil)
        or (odata and (F.PlainNumber(odata.mapID, nil) or F.PlainNumber(odata.uiMapID, nil)))
        or (wmf.GetMapID and F.PlainNumber(select(2, pcall(wmf.GetMapID, wmf)), nil))
    if nx and ny and (nx > 1 or ny > 1) then nx, ny = nx / 100, ny / 100 end
    if not (mapID and nx and ny and nx >= 0 and nx <= 1 and ny >= 0 and ny <= 1 and _G.CreateVector2D) then return end

    if pinVec2D and type(pinVec2D.SetXY) == "function" then
        pinVec2D:SetXY(nx, ny)
    else
        pinVec2D = _G.CreateVector2D(nx, ny)
    end
    local okW, tInst, wPos = pcall(CM.GetWorldPosFromMapPos, mapID, pinVec2D)
    if not (okW and not F.IsSecret(wPos) and wPos and wPos.GetXY) then return end
    local okXY, tx, ty = pcall(wPos.GetXY, wPos)
    tInst = F.PlainNumber(tInst, nil)
    tx = okXY and F.PlainNumber(tx, nil) or nil
    ty = okXY and F.PlainNumber(ty, nil) or nil
    if not (tInst and tx and ty and tInst == cachedPInst) then return end
    local dist = math_floor(math_sqrt((tx - cachedPX) ^ 2 + (ty - cachedPY) ^ 2) + 0.5)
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
    tt:HookScript("OnHide", function() pinDistAppended = false end)
end

local function InstallBridges()
    _G.kkowoUI_PolestarHasNearbyQuestMob = function(goal)
        if not (mod._active and mod:GetDB().nearbyQuestMob ~= false) then return false end
        if goal == lastMobGoal and (GetTime() - lastMobAt) <= MOB_HOLD_SEC then return true end
        local hit, name = DetectNearbyQuestMob(goal)
        if hit then lastMobGoal, lastMobName, lastMobAt = goal, name, GetTime(); return true end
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

local function StopTicker()
    if scanTicker then scanTicker:Cancel(); scanTicker = nil end
end

local function SyncTickerForInstance()
    if not mod._active then StopTicker(); return end
    local inInst = false
    if _G.IsInInstance then
        local okI, res = pcall(_G.IsInInstance)
        inInst = okI and SafeBool(res)
    end
    if inInst then
        StopTicker(); HideNearbyBanner(); ClearCustomPolestarPins()
    elseif not scanTicker and C_Timer and C_Timer.NewTicker then
        scanTicker = C_Timer.NewTicker(SCAN_INTERVAL, ScanNearbyQuestMobs)
    end
end

function mod:PreviewZoneDungeon()
    if not self._active then return false end
    local ok = CheckZoneDungeonAlert(true)
    if not ok then F.Print("当前所在地图未检测到地下城/副本。") end
    return ok
end

function mod:OnEnable()
    InstallBridges()
    HookPinHoverDistanceOnce()
    SyncTickerForInstance()
    if not bootSyncDone and C_Timer and C_Timer.After then
        bootSyncDone = true
        C_Timer.After(1.5, function()
            if mod._active then SyncRouteStyle(); SyncPolestarMobMarkers(); PolishPolestarGuideWrap() end
        end)
    else
        SyncRouteStyle(); SyncPolestarMobMarkers(); PolishPolestarGuideWrap()
    end
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        cachedPPosAt = -1
        lastZoneMap = GetCurrentOutdoorMapID()
        SyncTickerForInstance()
        if C_Timer and C_Timer.After then
            C_Timer.After(1.0, function()
                if mod._active then SyncRouteStyle(); SyncPolestarMobMarkers(); PolishPolestarGuideWrap() end
            end)
        end
    end)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", function()
        cachedPPosAt = -1
        HideNearbyBanner(); ClearCustomPolestarPins(); lastMobGoal = nil
        SyncTickerForInstance()
        ScheduleZoneDungeonCheck(1.2)
    end)
    self:RegisterEvent("PLAYER_CONTROL_GAINED", function() ScheduleZoneDungeonCheck(0.8) end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", RetryPendingZoneAlert)
end

function mod:OnDisable()
    StopTicker()
    HideNearbyBanner()
    ClearCustomPolestarPins()
    lastMobGoal, lastMobName, lastMobAt, pendingZoneMap = nil, nil, 0, nil
    _G.kkowoUI_PolestarHasNearbyQuestMob = nil
    SyncRouteStyle(false)
    SyncPolestarMobMarkers(false)
end
