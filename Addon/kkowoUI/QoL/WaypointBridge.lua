----------------------------------------------------------------------
--  kkowoUI — QoL/WaypointBridge.lua
--  大地图 / 小地图快捷插旗 + 大地图 X, Y 坐标输入框 + 一键发坐标链接（直连 DaylightUI 导航）
--  • 3D 光柱直接复用 DaylightUI_Quests 原生 Nav 渲染器，零冗余图形开销
--  • 绝不拦截暴雪原生 Ctrl+左键放点/移除；空地 Shift+左键直接插旗，黄标旁 Shift+左键保持分享链接
--  • 小地图 Ctrl/Shift+左键支持方形/旋转小地图零污染放点
--  • 大地图嵌入 DUI 风格紧凑坐标输入框（兼容 42.5, 68.1 / 42 68 / 中文逗号与越界保护）+ 一键分享按钮，
--    停靠于世界地图左下外沿（最大化时切入左下内沿），避开 OpenMap 顶栏与 Recipes 控件
--  • 为 QoL/GroundPin.lua 提供 IsReadyForGroundPin / SetGroundSolving / CommitManualPin 接口
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local math_abs, math_cos, math_sin, pcall, tonumber, type =
    math.abs, math.cos, math.sin, pcall, tonumber, type
local string_format = string.format
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GetTime = GetTime
local GameTooltip = _G.GameTooltip
local InCombatLockdown = InCombatLockdown

local mod = F.RegisterModule("waypointBridge", {
    title = "地图标点与坐标导航",
    desc = "大地图 X, Y 坐标输入框与一键分享、大小地图 Shift+左键插旗、聊天坐标链接自动追踪，直连 DaylightUI 导航。",
    group = "qol",
    order = 20,
    yieldIfLoaded = "WaypointUI",
    defaults = {
        enabled = true,
        autoTrackPlacedPin = true,
        shiftClickPlacePin = true,
        beamSound = true,
        autoTrackChatLink = true,
        showCoordInput = true,
    },
})

local PIN_EPS = 0.0008
local SHIFT_SHARE_DIST = 0.025

local MINIMAP_RADIUS_OUTDOOR = { [0] = 700 / 3, 200, 500 / 3, 400 / 3, 100, 200 / 3 }
local MINIMAP_RADIUS_INDOOR  = { [0] = 150, 120, 90, 60, 40, 25 }

local setItemRefHooked = false
local insertLinkHooked = false
local worldMapShareHooked = false
local worldMapShareWaiter = nil
local minimapPinHooked = false
local userWpQueued = false
local suppressOwnPinEvent = false
local groundSolving = false
local lastOpenedLinkAt = 0
local openingChatLink = false
local manualPin = nil
local lastManualPinIntentAt = 0
local lastPinSoundAt = -10
local coordBar = nil
local coordEditBox = nil
local coordMapHooked = false

local function PlayPinPlaceSound()
    if mod:GetDB().beamSound == false then return end
    local now = GetTime()
    if (now - lastPinSoundAt) < 0.25 then return end
    lastPinSoundAt = now
    if type(_G.PlaySound) ~= "function" then return end
    local kit = (_G.SOUNDKIT and (_G.SOUNDKIT.UI_MAP_WAYPOINT_SUPER_TRACK_ON or _G.SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)) or 170270
    pcall(_G.PlaySound, kit, "Master")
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

local function GetMapDisplayName(mapID)
    local CM = _G.C_Map
    if CM and type(CM.GetMapInfo) == "function" and mapID then
        local ok, info = pcall(CM.GetMapInfo, mapID)
        local name = ok and type(info) == "table" and F.PlainString(info.name, nil)
        if name and name ~= "" then return name end
    end
    return "地图坐标"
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

----------------------------------------------------------------------
--  1. 坐标字符串解析（支持 "42.5, 68.1" / "42 68" / 中文逗号 + 越界保护）
----------------------------------------------------------------------
local function ParseCoords(input)
    local raw = F.PlainString(input, nil)
    if not raw then return nil, "empty" end
    local s = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil, "empty" end
    -- 兼容可选 /way 前缀与全角逗号/括号
    s = s:gsub("^/[Ww][Aa][Yy]%s+", "")
    s = s:gsub("，", ","):gsub("（", "("):gsub("）", ")"):gsub("；", ";")
    -- 若包含负号直接按越界拒绝
    if s:find("%-%s*%d") then
        return nil, "out_of_range"
    end
    local xs, ys = s:match("^%(?%s*(%d+%.?%d*)%s*[,%s/;]+%s*(%d+%.?%d*)%s*%)?$")
    if not (xs and ys) then
        return nil, "format"
    end
    local x = tonumber(xs)
    local y = tonumber(ys)
    if not (x and y) or x ~= x or y ~= y then
        return nil, "format"
    end
    if x < 0 or x > 100 or y < 0 or y > 100 then
        return nil, "out_of_range"
    end
    return x / 100, y / 100, x, y
end

mod.ParseCoords = ParseCoords

----------------------------------------------------------------------
--  2. 暴雪地图标记事件同步（直连 C_SuperTrack / DaylightUI Nav）
----------------------------------------------------------------------
local function HandleUserWaypointChanged()
    userWpQueued = false
    if not mod._active or groundSolving then return end
    if InCombatLockdown and InCombatLockdown() then return end

    local db = mod:GetDB()
    local wpMap, wpX, wpY = GetCurrentUserWaypointCoords()
    local ST = _G.C_SuperTrack

    if wpMap then
        local now = GetTime()
        local isManual = ((now - lastManualPinIntentAt) <= 0.85)
            or F.SafeIsShown(_G.WorldMapFrame)
            or (manualPin ~= nil and manualPin.map == wpMap and math_abs(manualPin.x - wpX) < PIN_EPS and math_abs(manualPin.y - wpY) < PIN_EPS)
        if isManual then
            manualPin = { map = wpMap, x = wpX, y = wpY }
            PlayPinPlaceSound()
            if db.autoTrackPlacedPin ~= false and ST and type(ST.SetSuperTrackedUserWaypoint) == "function" then
                if type(ST.SetSuperTrackedQuestID) == "function" then
                    pcall(ST.SetSuperTrackedQuestID, 0)
                end
                pcall(ST.SetSuperTrackedUserWaypoint, true)
            end
        else
            manualPin = nil
        end
    else
        manualPin = nil
        if ST and type(ST.IsSuperTrackingUserWaypoint) == "function" and type(ST.SetSuperTrackedUserWaypoint) == "function" then
            local okS, isUT = pcall(ST.IsSuperTrackingUserWaypoint)
            if okS and not F.IsSecret(isUT) and isUT == true then
                pcall(ST.SetSuperTrackedUserWaypoint, false)
            end
        end
    end
end

local function QueueUserWaypointChanged()
    if groundSolving or userWpQueued or not mod._active then return end
    userWpQueued = true
    C_Timer.After(0, HandleUserWaypointChanged)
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
        if mod:GetDB().autoTrackPlacedPin ~= false then
            local ST = _G.C_SuperTrack
            if ST and type(ST.SetSuperTrackedUserWaypoint) == "function" then
                if type(ST.SetSuperTrackedQuestID) == "function" then
                    pcall(ST.SetSuperTrackedQuestID, 0)
                end
                pcall(ST.SetSuperTrackedUserWaypoint, true)
            end
        end
        QueueUserWaypointChanged()
        return true
    end
    return false
end

local function ResolveTargetMapID(overrideMapID)
    local id = F.PlainNumber(overrideMapID, nil)
    if id and id > 0 then return id end
    local wm = _G.WorldMapFrame
    if wm and type(wm.GetMapID) == "function" then
        local ok, wid = pcall(wm.GetMapID, wm)
        wid = ok and F.PlainNumber(wid, nil) or nil
        if wid and wid > 0 then return wid end
    end
    local CM = _G.C_Map
    if CM and type(CM.GetBestMapForUnit) == "function" then
        local ok, pid = pcall(CM.GetBestMapForUnit, "player")
        pid = ok and F.PlainNumber(pid, nil) or nil
        if pid and pid > 0 then return pid end
    end
    return nil
end

function mod:SetWaypointFromCoords(text, overrideMapID)
    local nx, ny, rx, ry = ParseCoords(text)
    if not (nx and ny) then
        F.Print("|cffe0a24b坐标格式无效，请输入 0–100 范围内的 X, Y（如 42.5, 68.1 或 42 68）。|r")
        return false
    end
    if InCombatLockdown and InCombatLockdown() then
        F.Print("|cffe0a24b战斗中暂不设置地图航点，脱战后再试。|r")
        return false
    end
    local mapID = ResolveTargetMapID(overrideMapID)
    if not mapID then
        F.Print("|cffe0a24b当前地图不支持设置航点。|r")
        return false
    end
    local CM = _G.C_Map
    if CM and type(CM.CanSetUserWaypointOnMap) == "function" then
        local okCan, can = pcall(CM.CanSetUserWaypointOnMap, mapID)
        if not (okCan and not F.IsSecret(can) and can == true) then
            F.Print("|cffe0a24b当前地图不支持放置玩家航点。|r")
            return false
        end
    end
    local ok = CommitManualPinInternal(mapID, nx, ny)
    if ok then
        F.Print(string_format("已设置航点：|cff5fd3a6%s %.1f, %.1f|r", GetMapDisplayName(mapID), rx, ry))
    end
    return ok
end

function mod:ShareWaypointLink(overrideMapID)
    local CM = _G.C_Map
    local hasWp = false
    if CM and type(CM.HasUserWaypoint) == "function" then
        local okH, has = pcall(CM.HasUserWaypoint)
        hasWp = okH and not F.IsSecret(has) and has == true
    end
    -- 1) 仅当尚无用户航点（或输入框正处于聚焦编辑态）且输入框内有有效坐标时才落点，避免陈旧输入覆盖新标点
    if coordEditBox and type(coordEditBox.GetText) == "function" then
        local focused = type(coordEditBox.HasFocus) == "function" and coordEditBox:HasFocus() == true
        if (not hasWp) or focused then
            local txt = F.PlainString(coordEditBox:GetText(), "") or ""
            local nx, ny = ParseCoords(txt)
            if nx and ny then
                if self:SetWaypointFromCoords(txt, overrideMapID) then
                    hasWp = true
                end
            end
        end
    end
    -- 2) 优先发送暴雪原生可点击地图航点链接
    if hasWp and CM and type(CM.GetUserWaypointHyperlink) == "function" then
        local okL, link = pcall(CM.GetUserWaypointHyperlink)
        local plain = okL and F.PlainString(link, nil) or nil
        if plain and plain ~= "" then
            OpenChatWithWaypointLink(plain)
            return true, plain
        end
    end
    -- 3) 兜底：发送玩家当前所在地图与坐标文本
    local mapID = ResolveTargetMapID(overrideMapID)
    if CM and mapID and type(CM.GetPlayerMapPosition) == "function" then
        local okP, pos = pcall(CM.GetPlayerMapPosition, mapID, "player")
        if okP and type(pos) == "table" then
            local px, py = pos.x, pos.y
            if pos.GetXY then
                local okXY, gx, gy = pcall(pos.GetXY, pos)
                if okXY then px, py = gx, gy end
            end
            px, py = F.PlainNumber(px, nil), F.PlainNumber(py, nil)
            if px and py then
                local text = string_format("[%s %.1f, %.1f]", GetMapDisplayName(mapID), px * 100, py * 100)
                OpenChatWithWaypointLink(text)
                return true, text
            end
        end
    end
    return false, nil
end

----------------------------------------------------------------------
--  4. 大地图 DUI 风格紧凑坐标输入框（避开 OpenMap 顶栏与 Recipes 控件）
----------------------------------------------------------------------
local function PositionCoordBar()
    if not coordBar then return end
    local wm = _G.WorldMapFrame
    if not wm or F.IsForbiddenFrame(wm) then return end
    local maximized = false
    if type(wm.IsMaximized) == "function" then
        local ok, m = pcall(wm.IsMaximized, wm)
        maximized = ok and not F.IsSecret(m) and m == true
    end
    coordBar:ClearAllPoints()
    if maximized then
        -- 全屏地图时置于左下内沿，避开顶部工具栏与右侧任务栏
        coordBar:SetPoint("BOTTOMLEFT", wm, "BOTTOMLEFT", 14, 12)
    else
        -- 窗口化地图时紧贴左下外沿，零遮挡 OpenMap 顶栏、画布图钉与 Recipes 控件
        coordBar:SetPoint("TOPLEFT", wm, "BOTTOMLEFT", 6, -4)
    end
end

local function SyncCoordBarVisibility()
    if not coordBar then return end
    local want = mod._active and mod:GetDB().showCoordInput ~= false
    if want then
        PositionCoordBar()
        coordBar:Show()
    else
        coordBar:Hide()
    end
end

local function EnsureWorldMapCoordBar()
    local wm = _G.WorldMapFrame
    if not wm or F.IsForbiddenFrame(wm) then return end
    if not coordBar then
        local bar = CreateFrame("Frame", "kkowoUI_WorldMapCoordBar", wm)
        bar:SetSize(222, 28)
        bar:SetFrameStrata("HIGH")
        bar:SetFrameLevel(40)
        bar:EnableMouse(true)
        F.SkinFrame(bar, { rounded = true, bgAlpha = 0.92 })

        local lbl = F.CreateText(bar, "small", "LEFT")
        lbl:SetPoint("LEFT", bar, "LEFT", 8, 0)
        lbl:SetText("坐标")
        local ar, ag, ab = F.GetAccent()
        lbl:SetTextColor(ar, ag, ab, 1)

        local eb = CreateFrame("EditBox", "kkowoUI_WorldMapCoordInput", bar)
        eb:SetSize(92, 20)
        eb:SetPoint("LEFT", lbl, "RIGHT", 6, 0)
        eb:SetAutoFocus(false)
        if eb.SetMaxLetters then pcall(eb.SetMaxLetters, eb, 24) end
        if eb.SetFont then pcall(eb.SetFont, eb, F.GetFont(), 12, "") end
        if eb.SetTextInsets then pcall(eb.SetTextInsets, eb, 5, 5, 0, 0) end
        local ebBg = eb:CreateTexture(nil, "BACKGROUND", nil, -1)
        ebBg:SetAllPoints()
        ebBg:SetColorTexture(0.05, 0.06, 0.08, 0.90)
        local ph = F.CreateText(eb, "tiny", "LEFT")
        ph:SetPoint("LEFT", eb, "LEFT", 5, 0)
        ph:SetText("42.5, 68.1")
        ph:SetTextColor(0.50, 0.54, 0.60, 0.85)
        eb._placeholder = ph

        local function syncPlaceholder()
            local t = F.PlainString(eb:GetText(), "") or ""
            ph:SetShown(t == "")
        end
        eb:SetScript("OnTextChanged", syncPlaceholder)
        eb:SetScript("OnEscapePressed", function(self)
            self:ClearFocus()
        end)
        eb:SetScript("OnEnterPressed", function(self)
            local txt = F.PlainString(self:GetText(), "") or ""
            if mod:SetWaypointFromCoords(txt) then
                self:ClearFocus()
            end
        end)
        eb:SetScript("OnEnter", function(self)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_TOP", 0, 4)
                GameTooltip:AddLine("快速输入坐标", 1, 1, 1)
                GameTooltip:AddLine("支持 42.5, 68.1 或 42 68，回车立即插旗并追踪。", 0.78, 0.84, 0.88, true)
                GameTooltip:Show()
            end
        end)
        eb:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)

        local pinBtn = F.CreateButton(bar, "标点", 20)
        pinBtn:SetWidth(38)
        pinBtn:SetPoint("LEFT", eb, "RIGHT", 4, 0)
        pinBtn:SetScript("OnClick", function()
            local txt = F.PlainString(eb:GetText(), "") or ""
            if mod:SetWaypointFromCoords(txt) then
                eb:ClearFocus()
            end
        end)

        local shareBtn = F.CreateButton(bar, "分享", 20)
        shareBtn:SetWidth(38)
        shareBtn:SetPoint("LEFT", pinBtn, "RIGHT", 4, 0)
        shareBtn:SetScript("OnClick", function()
            mod:ShareWaypointLink()
        end)
        shareBtn:SetScript("OnEnter", function(self)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_TOP", 0, 4)
                GameTooltip:AddLine("一键发坐标链接", 1, 1, 1)
                GameTooltip:AddLine("将当前航点（或输入框/自身位置）插入聊天框。", 0.78, 0.84, 0.88, true)
                GameTooltip:Show()
            end
        end)
        shareBtn:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)

        coordBar = bar
        coordEditBox = eb
    end
    if not coordMapHooked and type(wm.HookScript) == "function" then
        coordMapHooked = true
        wm:HookScript("OnShow", SyncCoordBarVisibility)
        wm:HookScript("OnSizeChanged", PositionCoordBar)
    end
    SyncCoordBarVisibility()
end

function mod:GetCoordBar()
    return coordBar, coordEditBox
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
    local wm = _G.WorldMapFrame
    if wm then
        EnsureWorldMapCoordBar()
        if not worldMapShareHooked and type(wm.AddCanvasClickHandler) == "function" then
            worldMapShareHooked = true
            pcall(wm.AddCanvasClickHandler, wm, OnWorldMapCanvasClick, 10000)
        end
        if worldMapShareHooked then return end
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
--  5. 供 GroundPin.lua 调用的桥接接口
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
    self:RegisterEvent("PLAYER_ENTERING_WORLD", EnsureNavigationCVar)
end

function mod:OnDisable()
    groundSolving = false
    if coordBar then coordBar:Hide() end
end

function mod:OnThemeChanged()
    if coordBar then F.SkinFrame(coordBar, { rounded = true, bgAlpha = 0.92 }) end
end
