----------------------------------------------------------------------
--  kkowoUI — QoL/TransportGuide.lua
--  WoW Forever 15 区域飞艇 / 航船航线三维清晰指引（零污染）：
--    • 世界地图区域页分离式「飞艇 / 航船航线」标牌（大陆区域等级标签已由 DaylightUI_Skins/MapLevels 接管）
--    • 飞艇塔 / 码头「当前泊位」顶部悬浮卡片（仅在含航线区域移动时 0.45s 轻量检测，原地静止 0 Ticker）
--    • 飞艇管理员头顶姓名板航线标牌 + DaylightUI Tooltip 公开 API（me.AddTooltipLines("unit", ...)）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_max, math_sqrt, pcall, setmetatable, tonumber, tostring, type =
    ipairs, math.floor, math.max, math.sqrt, pcall, setmetatable, tonumber, tostring, type
local string_format = string.format
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local InCombatLockdown = InCombatLockdown

local mod = F.RegisterModule("transportGuide", {
    title = "飞艇航船航线指引",
    desc = "在 15 张航线区域地图、码头泊位与管理员头顶/提示卡片标注飞艇与航船目的地。",
    group = "qol",
    order = 60,
    defaults = {
        enabled = true,
        showTransportMap = true,
        showTransportBanner = true,
        showTransportNameplates = true,
    },
})

local COL_EMERALD = { 0.37, 0.83, 0.65 }
local COL_AMBER   = { 0.94, 0.72, 0.34 }
local COL_CORAL   = { 0.90, 0.42, 0.46 }
local COL_SKY     = { 0.44, 0.86, 0.94 }
local COL_AZURE   = { 0.48, 0.74, 0.98 }

local TRANSPORT_MAP_ROUTES = {
    [1411] = {
        { x = 50.5, y = 12.7, kind = "飞艇", dest = "格罗姆高（荆棘谷）", shortDest = "格罗姆高", side = "西侧泊位", dx = -68, dy = 20, color = COL_AMBER },
        { x = 51.0, y = 13.9, kind = "飞艇", dest = "幽暗城（提瑞斯法）", shortDest = "幽暗城", side = "东侧泊位", dx = 68, dy = -18, color = COL_EMERALD },
    },
    [1420] = {
        { x = 60.6, y = 58.9, kind = "飞艇", dest = "奥格瑞玛（杜隆塔尔）", shortDest = "奥格瑞玛", side = "西侧泊位", dx = -66, dy = 18, color = COL_CORAL },
        { x = 61.9, y = 58.9, kind = "飞艇", dest = "格罗姆高（荆棘谷）", shortDest = "格罗姆高", side = "东侧泊位", dx = 66, dy = -18, color = COL_AMBER },
    },
    [1434] = {
        { x = 31.5, y = 29.1, kind = "飞艇", dest = "幽暗城（提瑞斯法）", shortDest = "幽暗城", side = "北侧泊位", dx = 66, dy = 18, color = COL_EMERALD },
        { x = 31.2, y = 30.4, kind = "飞艇", dest = "奥格瑞玛（杜隆塔尔）", shortDest = "奥格瑞玛", side = "南侧泊位", dx = -66, dy = -18, color = COL_CORAL },
        { x = 25.7, y = 73.1, kind = "航船", dest = "棘齿城（贫瘠之地）", shortDest = "棘齿城", side = "藏宝海湾码头", dx = -60, dy = -16, color = COL_SKY },
    },
    [1412] = {
        { x = 34.3, y = 26.1, kind = "飞艇", dest = "泽弗拉斯岛", shortDest = "泽弗拉斯岛", side = "雷霆崖泊位", dx = -62, dy = 16, color = COL_EMERALD },
    },
    [2521] = {
        { x = 57.7, y = 81.0, kind = "飞艇", dest = "雷霆崖（莫高雷）", shortDest = "雷霆崖", side = "飞艇泊位", dx = -64, dy = 16, color = COL_AMBER },
        { x = 65.8, y = 83.8, kind = "航船", dest = "奥特兰克山脉", shortDest = "奥特兰克", side = "码头泊位", dx = 64, dy = -16, color = COL_SKY },
    },
    [1413] = {
        { x = 63.8, y = 38.8, kind = "航船", dest = "藏宝海湾（荆棘谷）", shortDest = "藏宝海湾", side = "棘齿城码头", dx = 62, dy = -14, color = COL_SKY },
    },
    [1437] = {
        { x = 4.5, y = 56.7, kind = "航船", dest = "南海镇 / 奥伯丁", shortDest = "南海/奥伯丁", side = "北侧码头", dx = 72, dy = 18, color = COL_SKY },
        { x = 4.7, y = 63.8, kind = "航船", dest = "塞拉摩（尘泥沼泽）", shortDest = "塞拉摩", side = "南侧码头", dx = 66, dy = -18, color = COL_EMERALD },
    },
    [1439] = {
        { x = 33.3, y = 39.8, kind = "航船", dest = "鲁瑟兰村（泰达希尔）", shortDest = "鲁瑟兰村", side = "北侧码头", dx = 66, dy = 20, color = COL_EMERALD },
        { x = 30.5, y = 40.9, kind = "航船", dest = "暴风城", shortDest = "暴风城", side = "西侧码头", dx = -64, dy = 6, color = COL_AZURE },
        { x = 32.3, y = 44.1, kind = "航船", dest = "米奈希尔港 / 南海镇", shortDest = "米奈希尔", side = "南侧码头", dx = 66, dy = -18, color = COL_AMBER },
    },
    [1438] = {
        { x = 54.8, y = 97.2, kind = "航船", dest = "奥伯丁（黑海岸）", shortDest = "奥伯丁", side = "鲁瑟兰码头", dx = -60, dy = 16, color = COL_SKY },
    },
    [1445] = {
        { x = 71.7, y = 56.7, kind = "航船", dest = "米奈希尔港（湿地）", shortDest = "米奈希尔", side = "塞拉摩码头", dx = 62, dy = -14, color = COL_SKY },
    },
    [1453] = {
        { x = 21.8, y = 56.9, kind = "航船", dest = "奥伯丁（黑海岸）", shortDest = "奥伯丁", side = "暴风城港口", dx = 60, dy = 14, color = COL_SKY },
    },
    [1424] = {
        { x = 50.7, y = 70.4, kind = "航船", dest = "奥伯丁 / 米奈希尔港", shortDest = "奥伯丁/米奈", side = "南海镇码头", dx = 68, dy = -14, color = COL_SKY },
    },
    [1446] = {
        { x = 68.6, y = 23.0, kind = "航船", dest = "河谷地", shortDest = "河谷地", side = "热砂港码头", dx = 56, dy = 14, color = COL_SKY },
    },
    [2548] = {
        { x = 80.6, y = 54.6, kind = "航船", dest = "塔纳利斯", shortDest = "塔纳利斯", side = "河谷地码头", dx = -56, dy = -14, color = COL_SKY },
    },
    [1416] = {
        { x = 80.1, y = 77.9, kind = "航船", dest = "泽弗拉斯岛", shortDest = "泽弗拉斯岛", side = "奥特兰克码头", dx = -60, dy = 16, color = COL_EMERALD },
    },
}

local TRANSPORT_NPC_ENTRIES = {
    { names = { "弗雷萨", "Frezza" },                                           ids = { [9564] = true },  kind = "飞艇", dest = "幽暗城（提瑞斯法）", shortDest = "幽暗城", color = COL_EMERALD },
    { names = { "斯努尔克", "斯纳尔克", "思娜克", "Snurk Bucksquick", "Snurk" }, ids = { [12136] = true }, kind = "飞艇", dest = "格罗姆高（荆棘谷）", shortDest = "格罗姆高", color = COL_AMBER },
    { names = { "萨匹塔", "扎佩塔", "Zapetta" },                                 ids = { [9566] = true },  kind = "飞艇", dest = "奥格瑞玛（杜隆塔尔）", shortDest = "奥格瑞玛", color = COL_CORAL },
    { names = { "兴登堡", "欣登堡", "辛登堡", "Hin Denburg" },                   ids = {},                 kind = "飞艇", dest = "格罗姆高（荆棘谷）", shortDest = "格罗姆高", color = COL_AMBER },
    { names = { "内兹拉斯", "奈兹拉兹", "Nez'raz" },                             ids = {},                 kind = "飞艇", dest = "奥格瑞玛（杜隆塔尔）", shortDest = "奥格瑞玛", color = COL_CORAL },
    { names = { "斯奎比", "思奎比", "Squibby Overspeck", "Squibby" },            ids = {},                 kind = "飞艇", dest = "幽暗城（提瑞斯法）", shortDest = "幽暗城", color = COL_EMERALD },
}

local function GetUnitCreatureID(unit)
    if not (unit and _G.UnitGUID) then return nil end
    local ok, guid = pcall(_G.UnitGUID, unit)
    if not ok then return nil end
    guid = F.PlainString(guid, nil)
    if not guid then return nil end
    local idStr = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    return idStr and tonumber(idStr) or nil
end

local function ResolveTransportNPC(unit)
    unit = F.PlainString(unit, nil)
    if not (unit and _G.UnitExists) then return nil end
    local okE, exists = pcall(_G.UnitExists, unit)
    if not okE or F.IsSecret(exists) or not exists then return nil end
    if _G.UnitIsPlayer then
        local okP, isPlayer = pcall(_G.UnitIsPlayer, unit)
        if not okP or F.IsSecret(isPlayer) or isPlayer then return nil end
    end
    local okN, rawName = pcall(_G.UnitName, unit)
    local name = okN and F.PlainString(rawName, nil) or nil
    local cid = GetUnitCreatureID(unit)

    if name then
        for _, entry in ipairs(TRANSPORT_NPC_ENTRIES) do
            for _, kw in ipairs(entry.names) do
                if name == kw or name:find(kw, 1, true) then
                    return entry
                end
            end
        end
    end
    if cid then
        for _, entry in ipairs(TRANSPORT_NPC_ENTRIES) do
            if entry.ids[cid] then
                return entry
            end
        end
    end
    return nil
end

mod.ResolveTransportNPC = ResolveTransportNPC
mod.ROUTES = TRANSPORT_MAP_ROUTES

local overlayLayer = nil
local routePinPool = {}
local routesShown = false
local hookedMap = false
local tooltipRegistered = false
local platformBanner = nil
local platformTicker = nil
local inTransportZone = false
local lastBannerKey = nil
local npBadgeMap = setmetatable({}, { __mode = "k" })
local hookedNP = setmetatable({}, { __mode = "k" })
local npBadgeList = {}
local redrawQueued = false

local function HideAllRoutePins()
    if not routesShown then return end
    routesShown = false
    for _, pin in ipairs(routePinPool) do
        pin:Hide()
        if pin._line then pin._line:Hide() end
        if pin._anchorDot then pin._anchorDot:Hide() end
    end
end

local function AcquireRoutePin(idx)
    local pin = routePinPool[idx]
    if pin then return pin end

    pin = CreateFrame("Frame", nil, overlayLayer)
    pin:SetSize(110, 22)
    pin:EnableMouse(false)
    pin:SetFrameLevel(overlayLayer:GetFrameLevel() + 12)
    F.SkinFrame(pin, { rounded = true })

    local txt = F.CreateText(pin, "small", "CENTER")
    txt:SetPoint("CENTER", pin, "CENTER", 0, 0)
    txt:SetWordWrap(false)

    local anchorDot = overlayLayer:CreateTexture(nil, "ARTWORK", nil, 5)
    anchorDot:SetSize(6, 6)
    anchorDot:SetColorTexture(1, 1, 1, 0.92)

    local line = overlayLayer:CreateLine(nil, "ARTWORK", nil, 4)
    line:SetThickness(1.2)

    pin._txt = txt
    pin._anchorDot = anchorDot
    pin._line = line
    routePinPool[idx] = pin
    return pin
end

local ScheduleRedraw

local function EnsureMapLayer()
    local wmf = _G.WorldMapFrame
    if not (wmf and wmf.ScrollContainer) then return false end
    local canvas = (wmf.GetCanvas and wmf:GetCanvas()) or wmf.ScrollContainer.Child
    if not canvas then return false end
    if not overlayLayer then
        overlayLayer = CreateFrame("Frame", nil, canvas)
        overlayLayer:SetAllPoints(canvas)
        overlayLayer:EnableMouse(false)
        overlayLayer:SetFrameLevel(canvas:GetFrameLevel() + 30)
        overlayLayer:SetScript("OnSizeChanged", function()
            if mod._active and ScheduleRedraw then ScheduleRedraw() end
        end)
    end
    return true
end

local function RedrawMapRoutes()
    HideAllRoutePins()
    local db = mod:GetDB()
    if not (mod._active and db.showTransportMap ~= false) then return end
    local wmf = _G.WorldMapFrame
    if not (wmf and wmf:IsShown()) then return end
    if not EnsureMapLayer() then return end

    local om = _G.OpenMapAPI
    if type(om) == "table" and om.major == 1 and om.IsStitched then
        local okSt, st = pcall(om.IsStitched)
        if okSt and st == true then return end
    end

    local mapID = wmf.GetMapID and F.PlainNumber(wmf:GetMapID(), nil)
    local routes = mapID and TRANSPORT_MAP_ROUTES[mapID] or nil
    if not routes then return end

    local cw = F.PlainNumber(overlayLayer:GetWidth(), 0) or 0
    local ch = F.PlainNumber(overlayLayer:GetHeight(), 0) or 0
    if cw <= 10 or ch <= 10 then return end

    routesShown = true
    for i, r in ipairs(routes) do
        local pin = AcquireRoutePin(i)
        local px = (r.x / 100) * cw
        local py = -(r.y / 100) * ch
        local bx = px + (r.dx or 56)
        local by = py + (r.dy or 14)
        local cr, cg, cb = r.color[1], r.color[2], r.color[3]
        local hex = F.RGBToHex(cr, cg, cb)

        pin._txt:SetText(string_format("|cff9aa4b2%s|r · |cff%s%s|r", r.kind, hex, r.shortDest or r.dest))
        pin:Show()
        local tw = F.PlainNumber(pin._txt:GetStringWidth(), 82) or 82
        pin:SetSize(math_max(84, math_floor(tw + 18)), 22)
        pin:ClearAllPoints()
        pin:SetPoint("CENTER", overlayLayer, "TOPLEFT", bx, by)
        F.SkinFrame(pin, { rounded = true })

        pin._anchorDot:SetColorTexture(cr, cg, cb, 0.92)
        pin._anchorDot:ClearAllPoints()
        pin._anchorDot:SetPoint("CENTER", overlayLayer, "TOPLEFT", px, py)
        pin._anchorDot:Show()

        pin._line:SetColorTexture(cr, cg, cb, 0.55)
        pin._line:SetStartPoint("TOPLEFT", overlayLayer, px, py)
        pin._line:SetEndPoint("CENTER", pin, 0, 0)
        pin._line:Show()
    end
end

ScheduleRedraw = function()
    if redrawQueued then return end
    redrawQueued = true
    C_Timer.After(0, function()
        redrawQueued = false
        RedrawMapRoutes()
    end)
end

----------------------------------------------------------------------
--  码头 / 飞艇塔泊位临近悬浮提示
----------------------------------------------------------------------
local function EnsurePlatformBanner()
    if platformBanner then return platformBanner end
    local f = CreateFrame("Frame", "kkowoUI_TransportBanner", _G.UIParent)
    f:SetSize(280, 50)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(80)
    f:EnableMouse(false)
    F.SkinFrame(f, { rounded = true })

    local title = F.CreateText(f, "body", "CENTER")
    title:SetPoint("TOP", f, "TOP", 0, -8)
    title:SetWordWrap(false)

    local sub = F.CreateText(f, "small", "CENTER")
    sub:SetPoint("BOTTOM", f, "BOTTOM", 0, 7)
    sub:SetWordWrap(false)

    f._title = title
    f._sub = sub
    f:Hide()
    F.RegisterMover(f, "TransportBanner", "飞艇泊位提示", { "TOP", _G.UIParent, "TOP", 0, -112 })
    platformBanner = f
    return f
end

local function StopPlatformTicker()
    if platformTicker then
        platformTicker:Cancel()
        platformTicker = nil
    end
end

local function HidePlatformBanner()
    lastBannerKey = nil
    if platformBanner then platformBanner:Hide() end
end

local function UpdatePlatformProximity()
    local db = mod:GetDB()
    if not (mod._active and db.showTransportBanner ~= false and _G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetPlayerMapPosition) then
        HidePlatformBanner()
        StopPlatformTicker()
        return
    end
    local okM, mapID = pcall(_G.C_Map.GetBestMapForUnit, "player")
    mapID = okM and F.PlainNumber(mapID, nil) or nil
    local routes = mapID and TRANSPORT_MAP_ROUTES[mapID] or nil
    if not routes then
        inTransportZone = false
        HidePlatformBanner()
        StopPlatformTicker()
        return
    end
    local okPos, pos = pcall(_G.C_Map.GetPlayerMapPosition, mapID, "player")
    if not (okPos and pos and pos.GetXY) then
        HidePlatformBanner()
        return
    end
    local okXY, px, py = pcall(pos.GetXY, pos)
    px = okXY and F.PlainNumber(px, nil) or nil
    py = okXY and F.PlainNumber(py, nil) or nil
    if not (px and py) then
        HidePlatformBanner()
        return
    end
    px, py = px * 100, py * 100

    local best, bestDist = nil, 999
    for _, r in ipairs(routes) do
        local dx, dy = px - r.x, py - r.y
        local d = math_sqrt(dx * dx + dy * dy)
        if d < bestDist then bestDist, best = d, r end
    end
    if not best or bestDist > 2.6 then
        HidePlatformBanner()
        return
    end

    local other, otherDist = nil, 999
    for _, r in ipairs(routes) do
        if r ~= best then
            local dx, dy = best.x - r.x, best.y - r.y
            local d = math_sqrt(dx * dx + dy * dy)
            if d < 10 and d < otherDist then otherDist, other = d, r end
        end
    end

    local key = tostring(mapID) .. ":" .. best.dest .. ":" .. (other and other.dest or "")
    local f = EnsurePlatformBanner()
    if key ~= lastBannerKey or not f:IsShown() then
        lastBannerKey = key
        local hex = F.RGBToHex(best.color[1], best.color[2], best.color[3])
        f._title:SetText(string_format("|cff9aa4b2%s|r · %s前往 |cff%s%s|r", best.side or "当前泊位", best.kind, hex, best.dest))
        if other then
            local oHex = F.RGBToHex(other.color[1], other.color[2], other.color[3])
            f._sub:SetText(string_format("另一侧（%s）：前往 |cff%s%s|r", other.side or "对侧", oHex, other.dest))
            f._sub:Show()
            f._title:ClearAllPoints()
            f._title:SetPoint("TOP", f, "TOP", 0, -8)
            local w = math_max(F.PlainNumber(f._title:GetStringWidth(), 180) or 180, F.PlainNumber(f._sub:GetStringWidth(), 180) or 180)
            f:SetSize(math_max(236, math_floor(w + 34)), 48)
        else
            f._sub:Hide()
            f._title:ClearAllPoints()
            f._title:SetPoint("CENTER", f, "CENTER", 0, 0)
            local w = F.PlainNumber(f._title:GetStringWidth(), 180) or 180
            f:SetSize(math_max(210, math_floor(w + 34)), 30)
        end
        F.SkinFrame(f, { rounded = true })
        f:Show()
    end
end

local function StartPlatformTickerIfMoving()
    if platformTicker or not inTransportZone or not mod._active then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if mod:GetDB().showTransportBanner == false then return end
    if C_Timer and C_Timer.NewTicker then
        platformTicker = C_Timer.NewTicker(0.45, UpdatePlatformProximity)
    end
end

local function SyncPlatformZoneWatch()
    local db = mod:GetDB()
    if not (mod._active and db.showTransportBanner ~= false and _G.C_Map and _G.C_Map.GetBestMapForUnit) then
        inTransportZone = false
        StopPlatformTicker()
        HidePlatformBanner()
        return
    end
    local okM, mapID = pcall(_G.C_Map.GetBestMapForUnit, "player")
    mapID = okM and F.PlainNumber(mapID, nil) or nil
    if mapID and TRANSPORT_MAP_ROUTES[mapID] then
        inTransportZone = true
        UpdatePlatformProximity()
        local moving = false
        if _G.GetUnitSpeed then
            local okS, spd = pcall(_G.GetUnitSpeed, "player")
            moving = okS and (F.PlainNumber(spd, 0) or 0) > 0.1
        end
        if moving then StartPlatformTickerIfMoving() else StopPlatformTicker() end
    else
        inTransportZone = false
        StopPlatformTicker()
        HidePlatformBanner()
    end
end

----------------------------------------------------------------------
--  飞艇管理员姓名板标牌 + DaylightUI Tooltip 公开 API 接入
----------------------------------------------------------------------
local function HideNameplateBadge(np)
    local b = np and npBadgeMap[np]
    if b then b:Hide() end
end

local function HideAllNameplateBadges()
    for _, b in ipairs(npBadgeList) do b:Hide() end
end

local function UpdateTransportNameplate(unit)
    if not (unit and _G.C_NamePlate and _G.C_NamePlate.GetNamePlateForUnit) then return end
    local okNP, np = pcall(_G.C_NamePlate.GetNamePlateForUnit, unit)
    if not (okNP and np) or F.IsForbiddenFrame(np) then return end
    local db = mod:GetDB()
    if not (mod._active and db.showTransportNameplates ~= false) then
        HideNameplateBadge(np)
        return
    end
    local info = ResolveTransportNPC(unit)
    if not info then
        HideNameplateBadge(np)
        return
    end
    if not hookedNP[np] and np.HookScript then
        hookedNP[np] = true
        pcall(np.HookScript, np, "OnHide", HideNameplateBadge)
    end
    local b = npBadgeMap[np]
    if not b then
        b = CreateFrame("Frame", nil, _G.UIParent)
        b:SetFrameStrata("LOW")
        b:SetFrameLevel(20)
        b:EnableMouse(false)
        F.SkinFrame(b, { rounded = true })
        local txt = F.CreateText(b, "small", "CENTER")
        txt:SetPoint("CENTER", b, "CENTER", 0, 0)
        txt:SetWordWrap(false)
        b._txt = txt
        npBadgeMap[np] = b
        npBadgeList[#npBadgeList + 1] = b
    end
    local hex = F.RGBToHex(info.color[1], info.color[2], info.color[3])
    b._txt:SetText(string_format("|cff9aa4b2%s|r · 前往 |cff%s%s|r", info.kind, hex, info.shortDest or info.dest))
    b:Show()
    local tw = F.PlainNumber(b._txt:GetStringWidth(), 96) or 96
    b:SetSize(math_max(106, math_floor(tw + 22)), 22)
    b:ClearAllPoints()
    b:SetPoint("BOTTOM", np, "TOP", 0, 22)
    F.SkinFrame(b, { rounded = true })
end

local function SweepTransportNameplates()
    HideAllNameplateBadges()
    if not (mod._active and mod:GetDB().showTransportNameplates ~= false and _G.C_NamePlate and _G.C_NamePlate.GetNamePlates) then
        return
    end
    local ok, plates = pcall(_G.C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end
    for _, np in ipairs(plates) do
        if not F.IsForbiddenFrame(np) then
            local u = F.PlainString(np.namePlateUnitToken or (np.UnitFrame and np.UnitFrame.unit), nil)
            if u then UpdateTransportNameplate(u) end
        end
    end
end

local function RegisterTooltipLinesOnce()
    if tooltipRegistered then return end
    tooltipRegistered = true
    local me = F.me
    if me and type(me.AddTooltipLines) == "function" then
        pcall(me.AddTooltipLines, "unit", function(ctx)
            if not mod._active then return nil end
            local unit = type(ctx) == "table" and F.PlainString(ctx.unit, nil) or nil
            if not unit then return nil end
            local info = ResolveTransportNPC(unit)
            if not info then return nil end
            return {
                {
                    left = info.kind .. "航线",
                    right = "前往 " .. info.dest,
                    color = info.color,
                },
            }
        end)
    end
end

function mod:OnEnable()
    local wmf = _G.WorldMapFrame
    if wmf and not hookedMap then
        hookedMap = true
        wmf:HookScript("OnShow", function() if mod._active then ScheduleRedraw() end end)
        local reg = _G.EventRegistry
        if reg and type(reg.RegisterCallback) == "function" then
            pcall(reg.RegisterCallback, reg, "MapCanvas.MapSet", function()
                if mod._active then ScheduleRedraw() end
            end, mod)
        end
    end
    RegisterTooltipLinesOnce()

    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        SyncPlatformZoneWatch()
        C_Timer.After(0.3, function()
            if mod._active then
                SyncPlatformZoneWatch()
                SweepTransportNameplates()
            end
        end)
    end)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", SyncPlatformZoneWatch)
    self:RegisterEvent("ZONE_CHANGED", SyncPlatformZoneWatch)
    self:RegisterEvent("PLAYER_STARTED_MOVING", StartPlatformTickerIfMoving)
    self:RegisterEvent("PLAYER_STOPPED_MOVING", function()
        StopPlatformTicker()
        if inTransportZone and mod._active then UpdatePlatformProximity() end
    end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", StopPlatformTicker)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", SyncPlatformZoneWatch)
    self:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, _, unit)
        if mod._active and unit then UpdateTransportNameplate(unit) end
    end)
    self:RegisterEvent("NAME_PLATE_UNIT_REMOVED", function(_, _, unit)
        unit = F.PlainString(unit, nil)
        if unit and _G.C_NamePlate and _G.C_NamePlate.GetNamePlateForUnit then
            local ok, np = pcall(_G.C_NamePlate.GetNamePlateForUnit, unit)
            if ok and not F.IsForbiddenFrame(np) then HideNameplateBadge(np) end
        end
    end)

    if wmf and wmf:IsShown() then ScheduleRedraw() end
    SyncPlatformZoneWatch()
    SweepTransportNameplates()
end

function mod:OnDisable()
    StopPlatformTicker()
    inTransportZone = false
    HideAllRoutePins()
    HideAllNameplateBadges()
    HidePlatformBanner()
end

function mod:OnThemeChanged()
    if platformBanner then F.SkinFrame(platformBanner, { rounded = true }) end
    SweepTransportNameplates()
    ScheduleRedraw()
end
