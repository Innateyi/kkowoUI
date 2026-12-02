----------------------------------------------------------------------
--  kkowoUI — QoL/WaypointBridge.lua
--  大地图 / 小地图 Ctrl/Shift+左键快捷插旗 + 聊天坐标链接自动追踪 + Polestar 单标去重桥接
--  • 3D 光柱直接复用 DaylightUI_Quests 原生 Nav 渲染器，零冗余图形开销
--  • 绝不拦截暴雪原生 Ctrl+左键放点/移除；空地 Shift+左键直接插旗，黄标旁 Shift+左键保持分享链接
--  • 小地图 Ctrl/Shift+左键支持方形/旋转小地图零污染放点
--  • 与 Polestar.Nav.API 双向联动并通过 Pins.SetLayerVisible("nav.target", false) 消除双标重合
--  • 为 QoL/GroundPin.lua 提供 IsReadyForGroundPin / SetGroundSolving / CommitManualPin 接口
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_abs, math_cos, math_sin, pcall, tonumber, type =
    ipairs, math.abs, math.cos, math.sin, pcall, tonumber, type
local string_format = string.format
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GetTime = GetTime
local InCombatLockdown = InCombatLockdown

local mod = F.RegisterModule("waypointBridge", {
    title = "地图标点与北极星联动",
    desc = "大地图/小地图 Shift+左键插旗、聊天坐标自动追踪，并与 Polestar 路线联动去重。",
    group = "qol",
    order = 20,
    yieldIfLoaded = "WaypointUI",
    defaults = {
        enabled = true,
        autoTrackPlacedPin = true,
        syncPinToPolestar = true,
        syncPolestarBeam = false,
        shiftClickPlacePin = true,
        beamSound = true,
        dedupPolestarPin = true,
        autoTrackChatLink = true,
    },
})

local FOLLOW_OWNER = "kkowoUI"
local PIN_EPS = 0.0008
local DEDUP_EPS = 0.015
local SHIFT_SHARE_DIST = 0.025

local MINIMAP_RADIUS_OUTDOOR = { [0] = 700 / 3, 200, 500 / 3, 400 / 3, 100, 200 / 3 }
local MINIMAP_RADIUS_INDOOR  = { [0] = 150, 120, 90, 60, 40, 25 }

local setItemRefHooked = false
local insertLinkHooked = false
local worldMapShareHooked = false
local worldMapShareWaiter = nil
local minimapPinHooked = false
local polestarFollowed = false
local userWpQueued = false
local polestarSyncQueued = false
local suppressOwnPinEvent = false
local groundSolving = false
local polestarPinHidden = false
local manualNavActive = false
local ignoreNextPolestarUntil = 0
local lastOpenedLinkAt = 0
local openingChatLink = false
local polestarPin = nil
local manualPin = nil
local lastManualPinIntentAt = 0
local lastPinSoundAt = -10

local function PlayPinPlaceSound()
    if mod:GetDB().beamSound == false then return end
    local now = GetTime()
    if (now - lastPinSoundAt) < 0.25 then return end
    lastPinSoundAt = now
    if type(_G.PlaySound) ~= "function" then return end
    local kit = (_G.SOUNDKIT and (_G.SOUNDKIT.UI_MAP_WAYPOINT_SUPER_TRACK_ON or _G.SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)) or 170270
    pcall(_G.PlaySound, kit, "Master")
end

local function GetPolestarAPI()
    local ps = _G.Polestar
    local api = type(ps) == "table" and type(ps.Nav) == "table" and ps.Nav.API
    return type(api) == "table" and api or nil
end

local function SetPolestarTargetPinHidden(hide)
    hide = hide == true
    if hide == polestarPinHidden then return end
    local ps = _G.Polestar
    local pins = type(ps) == "table" and ps.Pins
    if type(pins) == "table" and type(pins.SetLayerVisible) == "function" then
        pcall(pins.SetLayerVisible, "nav.target", not hide)
        polestarPinHidden = hide
    elseif not hide then
        polestarPinHidden = false
    end
end

local function MakeUiMapPoint(mapID, x, y)
    local UMP = _G.UiMapPoint
    if UMP and type(UMP.CreateFromCoordinates) == "function" then
        local ok, pt = pcall(UMP.CreateFromCoordinates, mapID, x, y)
        if ok and pt then return pt end
    end
    local CreateVec = _G.CreateVector2D
    if CreateVec and UMP and type(UMP.CreateFromVector2D) == "function" then
        local okV, vec = pcall(CreateVec, x, y)
        if okV and vec then
            local okP, pt = pcall(UMP.CreateFromVector2D, mapID, vec)
            if okP and pt then return pt end
        end
    end
    return nil
end

local function GetCurrentUserWaypointCoords()
    local CM = _G.C_Map
    if not (CM and type(CM.HasUserWaypoint) == "function" and type(CM.GetUserWaypoint) == "function") then
        return nil
    end
    local okH, has = pcall(CM.HasUserWaypoint)
    if not (okH and not F.IsSecret(has) and has == true) then return nil end
    local okG, wp = pcall(CM.GetUserWaypoint)
    if not (okG and not F.IsSecret(wp) and type(wp) == "table" and wp.uiMapID and wp.position) then
        return nil
    end
    local x, y = wp.position.x, wp.position.y
    if wp.position.GetXY then
        local okXY, gx, gy = pcall(wp.position.GetXY, wp.position)
        if okXY then x, y = gx, gy end
    end
    x = F.PlainNumber(x, nil)
    y = F.PlainNumber(y, nil)
    local m = F.PlainNumber(wp.uiMapID, nil)
    if not (m and x and y) then return nil end
    return m, x, y
end

local function IsCurrentPinPolestarOwned()
    if not polestarPin then return false end
    local m, x, y = GetCurrentUserWaypointCoords()
    if not m then return false end
    return m == polestarPin.map
        and math_abs(x - polestarPin.x) < PIN_EPS
        and math_abs(y - polestarPin.y) < PIN_EPS
end

local function EnsureNavigationCVar()
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_NavCVar", EnsureNavigationCVar)
        return
    end
    local CCV = _G.C_CVar
    if CCV and type(CCV.GetCVar) == "function" and type(CCV.SetCVar) == "function" then
        local ok, cur = pcall(CCV.GetCVar, "showInGameNavigation")
        if ok and F.PlainString(cur, nil) == "0" then
            pcall(CCV.SetCVar, "showInGameNavigation", "1")
        end
    end
end

local function GetMapDisplayName(mapID)
    local CM = _G.C_Map
    if CM and type(CM.GetMapInfo) == "function" then
        local ok, info = pcall(CM.GetMapInfo, mapID)
        local name = ok and type(info) == "table" and F.PlainString(info.name, nil)
        if name and name ~= "" then return name end
    end
    return "地图标记"
end

local function UpdatePolestarPinDedup(target, wpMap, wpX, wpY)
    if not (mod._active and mod:GetDB().dedupPolestarPin ~= false) then
        SetPolestarTargetPinHidden(false)
        return
    end
    if not wpMap then
        wpMap, wpX, wpY = GetCurrentUserWaypointCoords()
    end
    if not wpMap then
        SetPolestarTargetPinHidden(false)
        return
    end
    if not target then
        local api = GetPolestarAPI()
        if api and type(api.Target) == "function" then
            local okT, t = pcall(api.Target)
            if okT and type(t) == "table" then target = t end
        end
    end
    if type(target) ~= "table" then
        SetPolestarTargetPinHidden(false)
        return
    end
    local tm = F.PlainNumber(target.map, nil)
    local tx = F.PlainNumber(target.x, nil)
    local ty = F.PlainNumber(target.y, nil)
    if not (tm and tx and ty) then
        SetPolestarTargetPinHidden(false)
        return
    end
    if tx > 1 or ty > 1 then
        tx = tx / 100
        ty = ty / 100
    end
    local sameSpot = (tm == wpMap) and (math_abs(tx - wpX) < DEDUP_EPS) and (math_abs(ty - wpY) < DEDUP_EPS)
    SetPolestarTargetPinHidden(sameSpot)
end

local function ClearPolestarPinIfOwned()
    if not polestarPin then return end
    local owned = IsCurrentPinPolestarOwned()
    polestarPin = nil
    if not owned then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local CM = _G.C_Map
    local ST = _G.C_SuperTrack
    if ST and type(ST.IsSuperTrackingUserWaypoint) == "function" and type(ST.SetSuperTrackedUserWaypoint) == "function" then
        local ok, isUT = pcall(ST.IsSuperTrackingUserWaypoint)
        if ok and not F.IsSecret(isUT) and isUT == true then
            pcall(ST.SetSuperTrackedUserWaypoint, false)
        end
    end
    if CM and type(CM.ClearUserWaypoint) == "function" then
        suppressOwnPinEvent = true
        local ok = pcall(CM.ClearUserWaypoint)
        if not ok then suppressOwnPinEvent = false end
    end
end

----------------------------------------------------------------------
--  1. 暴雪地图标记事件同步
----------------------------------------------------------------------
local function HandleUserWaypointChanged()
    userWpQueued = false
    if not mod._active or groundSolving then return end
    if InCombatLockdown and InCombatLockdown() then return end

    local db = mod:GetDB()
    local wpMap, wpX, wpY = GetCurrentUserWaypointCoords()
    local ST = _G.C_SuperTrack
    local api = GetPolestarAPI()

    if wpMap then
        local now = GetTime()
        local isManual = ((now - lastManualPinIntentAt) <= 0.85)
            or F.SafeIsShown(_G.WorldMapFrame)
            or (manualPin ~= nil and manualPin.map == wpMap and math_abs(manualPin.x - wpX) < PIN_EPS and math_abs(manualPin.y - wpY) < PIN_EPS)
        if not isManual and api and type(api.Target) == "function" then
            local okT, pt = pcall(api.Target)
            if okT and type(pt) == "table" then
                local tm = F.PlainNumber(pt.map, nil)
                local tx = F.PlainNumber(pt.x, nil)
                local ty = F.PlainNumber(pt.y, nil)
                if tx and ty and (tx > 1 or ty > 1) then tx, ty = tx / 100, ty / 100 end
                if not (tm == wpMap and tx and ty and math_abs(tx - wpX) < DEDUP_EPS and math_abs(ty - wpY) < DEDUP_EPS) then
                    isManual = true
                end
            else
                isManual = true
            end
        end

        if isManual then
            manualPin = { map = wpMap, x = wpX, y = wpY }
            polestarPin = nil
            PlayPinPlaceSound()
            if db.autoTrackPlacedPin ~= false and ST and type(ST.SetSuperTrackedUserWaypoint) == "function" then
                if type(ST.SetSuperTrackedQuestID) == "function" then
                    pcall(ST.SetSuperTrackedQuestID, 0)
                end
                pcall(ST.SetSuperTrackedUserWaypoint, true)
            end
            if db.syncPinToPolestar ~= false and api and type(api.Navigate) == "function" then
                local label = string_format("%s %.1f, %.1f", GetMapDisplayName(wpMap), wpX * 100, wpY * 100)
                local okNav, started = pcall(api.Navigate, FOLLOW_OWNER, wpMap, wpX, wpY, label)
                if okNav and started then
                    manualNavActive = true
                    SetPolestarTargetPinHidden(db.dedupPolestarPin ~= false)
                else
                    UpdatePolestarPinDedup(nil, wpMap, wpX, wpY)
                end
            else
                UpdatePolestarPinDedup(nil, wpMap, wpX, wpY)
            end
        else
            manualPin = nil
            UpdatePolestarPinDedup(nil, wpMap, wpX, wpY)
        end
    else
        manualPin = nil
        if ST and type(ST.IsSuperTrackingUserWaypoint) == "function" and type(ST.SetSuperTrackedUserWaypoint) == "function" then
            local okS, isUT = pcall(ST.IsSuperTrackingUserWaypoint)
            if okS and not F.IsSecret(isUT) and isUT == true then
                pcall(ST.SetSuperTrackedUserWaypoint, false)
            end
        end
        if manualNavActive then
            manualNavActive = false
            ignoreNextPolestarUntil = GetTime() + 0.6
            if api and type(api.Cancel) == "function" then
                pcall(api.Cancel, FOLLOW_OWNER)
            end
        elseif polestarPin ~= nil then
            polestarPin = nil
            ignoreNextPolestarUntil = GetTime() + 0.6
            if api and type(api.Dismiss) == "function" then
                pcall(api.Dismiss, FOLLOW_OWNER)
            end
        end
        SetPolestarTargetPinHidden(false)
    end
end

local function QueueUserWaypointChanged()
    if groundSolving or userWpQueued or not mod._active then return end
    userWpQueued = true
    C_Timer.After(0, HandleUserWaypointChanged)
end

----------------------------------------------------------------------
--  2. Polestar 目标变化联动与去重
----------------------------------------------------------------------
local function HandlePolestarTargetChanged()
    polestarSyncQueued = false
    if not mod._active then return end
    if InCombatLockdown and InCombatLockdown() then return end

    local api = GetPolestarAPI()
    if not (api and type(api.Target) == "function") then
        SetPolestarTargetPinHidden(false)
        return
    end

    if type(api.Active) == "function" then
        local okA, isActive, owner = pcall(api.Active)
        if okA and isActive and owner == FOLLOW_OWNER then
            local okT, target = pcall(api.Target)
            UpdatePolestarPinDedup(okT and target or nil)
            return
        end
    end
    manualNavActive = false

    local okT, target = pcall(api.Target)
    if not okT or type(target) ~= "table" then
        ClearPolestarPinIfOwned()
        SetPolestarTargetPinHidden(false)
        return
    end

    if GetTime() < ignoreNextPolestarUntil then
        UpdatePolestarPinDedup(target)
        return
    end

    local db = mod:GetDB()
    if db.syncPolestarBeam ~= true then
        ClearPolestarPinIfOwned()
        UpdatePolestarPinDedup(target)
        return
    end

    local leg = (type(target.next) == "table" and target.next.map and target.next.x and target.next.y)
        and target.next or target
    local mapID = F.PlainNumber(leg.map, nil)
    local x = F.PlainNumber(leg.x, nil)
    local y = F.PlainNumber(leg.y, nil)
    if not (mapID and x and y) then
        ClearPolestarPinIfOwned()
        SetPolestarTargetPinHidden(false)
        return
    end
    if x > 1 or y > 1 then x, y = x / 100, y / 100 end
    if x < 0 or x > 1 or y < 0 or y > 1 then return end

    local CM = _G.C_Map
    local ST = _G.C_SuperTrack
    if not (CM and type(CM.SetUserWaypoint) == "function" and ST and type(ST.SetSuperTrackedUserWaypoint) == "function") then
        return
    end
    if type(CM.CanSetUserWaypointOnMap) == "function" then
        local okCan, can = pcall(CM.CanSetUserWaypointOnMap, mapID)
        if not (okCan and not F.IsSecret(can) and can == true) then
            ClearPolestarPinIfOwned()
            SetPolestarTargetPinHidden(false)
            return
        end
    end

    local pt = MakeUiMapPoint(mapID, x, y)
    if not pt then return end
    suppressOwnPinEvent = true
    local okSet = pcall(CM.SetUserWaypoint, pt)
    if okSet then
        polestarPin = { map = mapID, x = x, y = y }
        pcall(ST.SetSuperTrackedUserWaypoint, true)
        UpdatePolestarPinDedup(target, mapID, x, y)
    else
        suppressOwnPinEvent = false
    end
end

local function QueuePolestarSync()
    if polestarSyncQueued or not mod._active then return end
    polestarSyncQueued = true
    C_Timer.After(0, HandlePolestarTargetChanged)
end

local function EnsurePolestarFollower()
    if polestarFollowed or not mod._active then return end
    local api = GetPolestarAPI()
    if api and type(api.Follow) == "function" then
        local ok = pcall(api.Follow, FOLLOW_OWNER, QueuePolestarSync, { pin = true })
        if ok then
            polestarFollowed = true
            QueuePolestarSync()
        end
    end
end

local function DetachPolestarFollower()
    local api = GetPolestarAPI()
    if manualNavActive and api and type(api.Cancel) == "function" then
        pcall(api.Cancel, FOLLOW_OWNER)
    end
    manualNavActive = false
    if polestarFollowed then
        polestarFollowed = false
        if api and type(api.Unfollow) == "function" then
            pcall(api.Unfollow, FOLLOW_OWNER)
        end
    end
    ClearPolestarPinIfOwned()
    SetPolestarTargetPinHidden(false)
end

----------------------------------------------------------------------
--  3. 大地图 / 小地图快捷插旗 + 聊天坐标链接自动追踪
----------------------------------------------------------------------
local function GetActiveChatEditBox()
    local fn = (_G.ChatFrameUtil and _G.ChatFrameUtil.GetActiveWindow) or _G.ChatEdit_GetActiveWindow
    if type(fn) ~= "function" then return nil end
    local ok, box = pcall(fn)
    return ok and box or nil
end

local function OpenChatWithWaypointLink(link)
    if openingChatLink then return end
    local plain = F.PlainString(link, nil)
    if not plain or plain == "" then return end
    local now = GetTime()
    if (now - lastOpenedLinkAt) < 0.15 then return end
    lastOpenedLinkAt = now
    openingChatLink = true
    local box = GetActiveChatEditBox()
    if box and type(box.Insert) == "function" then
        pcall(box.Insert, box, plain)
    else
        local openChat = (_G.ChatFrameUtil and _G.ChatFrameUtil.OpenChat) or _G.ChatFrame_OpenChat
        if type(openChat) == "function" then
            pcall(openChat, plain, _G.DEFAULT_CHAT_FRAME)
        end
    end
    openingChatLink = false
end

local function OnInsertLinkHook(text)
    if openingChatLink or not mod._active then return end
    local plain = F.PlainString(text, nil)
    if not plain or not plain:find("|Hworldmap:", 1, true) then return end
    if GetActiveChatEditBox() then return end
    C_Timer.After(0, function()
        if mod._active and not GetActiveChatEditBox() then
            OpenChatWithWaypointLink(plain)
        end
    end)
end

local function EnsureInsertLinkHook()
    if insertLinkHooked or type(_G.hooksecurefunc) ~= "function" then return end
    insertLinkHooked = true
    if _G.ChatFrameUtil and type(_G.ChatFrameUtil.InsertLink) == "function" then
        _G.hooksecurefunc(_G.ChatFrameUtil, "InsertLink", OnInsertLinkHook)
    elseif type(_G.ChatEdit_InsertLink) == "function" then
        _G.hooksecurefunc("ChatEdit_InsertLink", OnInsertLinkHook)
    end
end

local function CommitManualPinInternal(mapID, tx, ty)
    local CM = _G.C_Map
    if not (CM and type(CM.SetUserWaypoint) == "function") then return false end
    local pt = MakeUiMapPoint(mapID, tx, ty)
    if not pt then return false end
    lastManualPinIntentAt = GetTime()
    manualPin = { map = mapID, x = tx, y = ty }
    local okSet = pcall(CM.SetUserWaypoint, pt)
    if okSet then
        PlayPinPlaceSound()
        QueueUserWaypointChanged()
        return true
    end
    return false
end

local function OnWorldMapCanvasClick(canvas, button)
    if not mod._active or button ~= "LeftButton" then return false end
    local shift = _G.IsShiftKeyDown and _G.IsShiftKeyDown() or false
    local ctrl = _G.IsControlKeyDown and _G.IsControlKeyDown() or false
    local alt = _G.IsAltKeyDown and _G.IsAltKeyDown() or false

    if ctrl and not shift and not alt then
        lastManualPinIntentAt = GetTime()
        return false
    end
    if not shift or ctrl or alt then return false end

    local mapID = canvas and canvas.GetMapID and F.PlainNumber(canvas:GetMapID(), nil)
    if not mapID then return false end
    local nx, ny = nil, nil
    if canvas and canvas.GetNormalizedCursorPosition then
        local okC, cx, cy = pcall(canvas.GetNormalizedCursorPosition, canvas)
        if okC then
            nx = F.PlainNumber(cx, nil)
            ny = F.PlainNumber(cy, nil)
        end
    end
    if not (nx and ny) or nx < 0 or nx > 1 or ny < 0 or ny > 1 then return false end

    local wpMap, wpX, wpY = GetCurrentUserWaypointCoords()
    if wpMap == mapID and math_abs(nx - wpX) <= SHIFT_SHARE_DIST and math_abs(ny - wpY) <= SHIFT_SHARE_DIST then
        local CM = _G.C_Map
        local okL, link = false, nil
        if CM and type(CM.GetUserWaypointHyperlink) == "function" then
            okL, link = pcall(CM.GetUserWaypointHyperlink)
        end
        if okL and F.PlainString(link, nil) then
            C_Timer.After(0, function()
                if mod._active then OpenChatWithWaypointLink(link) end
            end)
            return true
        end
    end

    if mod:GetDB().shiftClickPlacePin == false then return false end
    if InCombatLockdown and InCombatLockdown() then return false end
    local CM = _G.C_Map
    if not (CM and type(CM.SetUserWaypoint) == "function") then return false end
    if type(CM.CanSetUserWaypointOnMap) == "function" then
        local okCan, can = pcall(CM.CanSetUserWaypointOnMap, mapID)
        if not (okCan and not F.IsSecret(can) and can == true) then return false end
    end
    return CommitManualPinInternal(mapID, nx, ny)
end

local function EnsureWorldMapShareHook()
    if worldMapShareHooked then return end
    local wm = _G.WorldMapFrame
    if wm and type(wm.AddCanvasClickHandler) == "function" then
        worldMapShareHooked = true
        pcall(wm.AddCanvasClickHandler, wm, OnWorldMapCanvasClick, 10000)
        return
    end
    if not worldMapShareWaiter then
        worldMapShareWaiter = CreateFrame("Frame")
        worldMapShareWaiter:SetScript("OnEvent", function(self, _, name)
            if name == "Blizzard_WorldMap" then
                self:UnregisterEvent("ADDON_LOADED")
                EnsureWorldMapShareHook()
            end
        end)
    end
    worldMapShareWaiter:RegisterEvent("ADDON_LOADED")
end

local function PlacePinFromMinimapClick(minimap, button)
    if not mod._active or button ~= "LeftButton" then return end
    if mod:GetDB().shiftClickPlacePin == false then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local ctrl = _G.IsControlKeyDown and _G.IsControlKeyDown() or false
    local shift = _G.IsShiftKeyDown and _G.IsShiftKeyDown() or false
    local alt = _G.IsAltKeyDown and _G.IsAltKeyDown() or false
    if alt or not (ctrl or shift) or (ctrl and shift) then return end

    local CM = _G.C_Map
    if not (CM and CM.GetBestMapForUnit and CM.GetPlayerMapPosition and CM.GetMapWorldSize and CM.SetUserWaypoint) then return end
    local mapID = F.PlainNumber(CM.GetBestMapForUnit("player"), nil)
    if not mapID then return end
    if CM.CanSetUserWaypointOnMap then
        local okCan, can = pcall(CM.CanSetUserWaypointOnMap, mapID)
        if not (okCan and not F.IsSecret(can) and can == true) then return end
    end
    local pos = CM.GetPlayerMapPosition(mapID, "player")
    if not pos then return end
    local px, py = pos.x, pos.y
    if pos.GetXY then
        local okXY, gx, gy = pcall(pos.GetXY, pos)
        if okXY then px, py = gx, gy end
    end
    px, py = F.PlainNumber(px, nil), F.PlainNumber(py, nil)
    if not (px and py) then return end

    local wYards, hYards = CM.GetMapWorldSize(mapID)
    wYards, hYards = F.PlainNumber(wYards, nil), F.PlainNumber(hYards, nil)
    if not (wYards and hYards and wYards > 0 and hYards > 0) then return end

    if not (minimap and minimap.GetCenter and _G.GetCursorPosition) then return end
    local cx, cy = minimap:GetCenter()
    local scale = minimap.GetEffectiveScale and F.PlainNumber(minimap:GetEffectiveScale(), 1) or 1
    local mw = minimap.GetWidth and F.PlainNumber(minimap:GetWidth(), 0) or 0
    local mh = minimap.GetHeight and F.PlainNumber(minimap:GetHeight(), 0) or 0
    cx, cy = F.PlainNumber(cx, nil), F.PlainNumber(cy, nil)
    if not (cx and cy and scale > 0 and mw > 10 and mh > 10) then return end

    local mx, my = _G.GetCursorPosition()
    mx, my = F.PlainNumber(mx, nil), F.PlainNumber(my, nil)
    if not (mx and my) then return end

    local nx = (mx / scale - cx) / (mw * 0.5)
    local ny = (my / scale - cy) / (mh * 0.5)
    if math_abs(nx) > 1 or math_abs(ny) > 1 then return end
    local shape = _G.GetMinimapShape and _G.GetMinimapShape() or "ROUND"
    if shape == "ROUND" and (nx * nx + ny * ny) > 1 then return end

    local radius = _G.C_Minimap and _G.C_Minimap.GetViewRadius and F.PlainNumber(_G.C_Minimap.GetViewRadius(), nil)
    if not (radius and radius > 0) then
        local zoom = minimap.GetZoom and F.PlainNumber(minimap:GetZoom(), 0) or 0
        local cvZoom = _G.GetCVar and tonumber(F.PlainString(_G.GetCVar("minimapZoom"), "")) or nil
        radius = (cvZoom == zoom and MINIMAP_RADIUS_OUTDOOR or MINIMAP_RADIUS_INDOOR)[zoom]
    end
    if not (radius and radius > 0) then return end

    local eastYards = nx * radius
    local northYards = ny * radius
    local rotOn = _G.GetCVar and F.PlainString(_G.GetCVar("rotateMinimap"), "0") == "1"
    if rotOn and not (_G.C_Minimap and _G.C_Minimap.IsRotateMinimapIgnored and _G.C_Minimap.IsRotateMinimapIgnored()) then
        local facing = _G.GetPlayerFacing and F.PlainNumber(_G.GetPlayerFacing(), nil)
        if not facing then return end
        local c, s = math_cos(facing), math_sin(facing)
        eastYards, northYards = eastYards * c - northYards * s, eastYards * s + northYards * c
    end

    local tx = px + eastYards / wYards
    local ty = py - northYards / hYards
    if tx < 0 or tx > 1 or ty < 0 or ty > 1 then return end

    CommitManualPinInternal(mapID, tx, ty)
end

local function EnsureMinimapPinHook()
    if minimapPinHooked then return end
    local mm = _G.Minimap
    if mm and type(mm.HookScript) == "function" then
        minimapPinHooked = true
        mm:HookScript("OnMouseUp", PlacePinFromMinimapClick)
    end
end

local function OnSetItemRef(link)
    if not (mod._active and mod:GetDB().autoTrackChatLink ~= false) then return end
    local plain = F.PlainString(link, nil)
    if not plain or plain:sub(1, 9) ~= "worldmap:" then return end
    lastManualPinIntentAt = GetTime()
    QueueUserWaypointChanged()
end

----------------------------------------------------------------------
--  4. 供 GroundPin.lua 调用的桥接接口
----------------------------------------------------------------------
function mod:IsReadyForGroundPin()
    EnsureNavigationCVar()
    local CCV = _G.C_CVar
    if CCV and type(CCV.GetCVar) == "function" then
        local ok, v = pcall(CCV.GetCVar, "showInGameNavigation")
        if ok and F.PlainString(v, "1") == "0" then return false end
    end
    return true
end

function mod:SetGroundSolving(flag)
    groundSolving = flag == true
end

function mod:CommitManualPin(mapID, tx, ty)
    return CommitManualPinInternal(mapID, tx, ty)
end

function mod:OnEnable()
    EnsureNavigationCVar()
    EnsureWorldMapShareHook()
    EnsureMinimapPinHook()
    EnsureInsertLinkHook()

    if not setItemRefHooked and type(_G.hooksecurefunc) == "function" and type(_G.SetItemRef) == "function" then
        setItemRefHooked = true
        _G.hooksecurefunc("SetItemRef", OnSetItemRef)
    end

    self:RegisterEvent("USER_WAYPOINT_UPDATED", function()
        if suppressOwnPinEvent then
            suppressOwnPinEvent = false
            return
        end
        QueueUserWaypointChanged()
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        EnsureNavigationCVar()
        EnsurePolestarFollower()
    end)
    self:RegisterEvent("ADDON_LOADED", function(_, _, name)
        if name == "Polestar" then
            C_Timer.After(0.5, EnsurePolestarFollower)
        end
    end)

    EnsurePolestarFollower()
end

function mod:OnDisable()
    groundSolving = false
    DetachPolestarFollower()
end
