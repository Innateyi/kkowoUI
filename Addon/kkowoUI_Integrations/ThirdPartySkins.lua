----------------------------------------------------------------------
--  kkowoUI_Integrations — ThirdPartySkins.lua
--  第三方保留插件克制皮肤（纯 DaylightUI me.RegisterSkin 公开接口）：
--    • BugSack（错误日志窗）
--    • ForeverFishing-kkowo / ForeverFishing（仅设置/诊断/图鉴窗口，严禁碰受保护钓鱼条）
--    • OpenMap-kkowo / OpenMap（仅菜单/图钉/笔记弹窗，绝不触碰地图画布）
--    • DungeonsForever（地下城面板克制外框与字体）
--    • 注：按决策不写 Auctionator 皮肤（由 DaylightUI_AuctionHouse 接管拍卖行）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pcall = ipairs, pcall

local mod = F.RegisterModule("thirdPartySkins", {
    title = "第三方插件克制皮肤",
    desc = "通过 DaylightUI 皮肤框架统一 BugSack、ForeverFishing、OpenMap 与 DungeonsForever 窗口风格。",
    group = "integrations",
    order = 25,
    defaults = {
        enabled = true,
    },
})

-- 严禁触碰受保护的钓鱼施法条与世界地图画布
local PROTECTED_SKIP = {
    ForeverFishingBar = true,
    ForeverFishingTools = true,
    ForeverFishingCastActionButton = true,
    WorldMapFrame = true,
}

local OPENMAP_FRAMES = {
    "OpenMapMenu", "OpenMapPins", "OpenMapPinEditor", "OpenMapPinsCode",
    "OpenMapNoteEditor", "OpenMapNotesExport", "OpenMapNews",
    "OpenMapReport", "OpenMapDungeonChooser",
}

local FISHING_FULL_FRAMES = {
    "ForeverFishingSettings", "ForeverFishingScanDiagnostics",
}

local FISHING_LIGHT_FRAMES = {
    "ForeverFishingJournal", "ForeverFishingJournalRoutePicker",
}

local DUNGEONS_FRAMES = {
    "DungeonsForeverFrame", "DungeonsForeverOptionsFrame",
}

local skinsRegistered = false

local function IsSafe(frame, name)
    if not frame or F.IsForbiddenFrame(frame) then return false end
    if name and PROTECTED_SKIP[name] then return false end
    if frame.IsProtected then
        local okP, prot = pcall(frame.IsProtected, frame)
        if okP and not F.IsSecret(prot) and prot == true then return false end
    end
    return true
end

local function DressWindow(Kit, frame, lightOnly)
    if not (Kit and frame) then return false end
    if not lightOnly then
        if Kit.Window then pcall(Kit.Window, frame) end
        if Kit.Auto then pcall(Kit.Auto, frame) end
    else
        -- 羊皮纸插画类页面只统一字体与按钮，保留原底图
        if Kit.Auto then pcall(Kit.Auto, frame, { controlsOnly = true }) end
    end
    return true
end

local function RegisterAllSkinsOnce()
    if skinsRegistered then return end
    if not (F.me and type(F.me.RegisterSkin) == "function") then return end
    skinsRegistered = true

    -- 1) BugSack
    pcall(F.me.RegisterSkin, "BugSack", function(Kit)
        local f = _G.BugSackFrame
        if not IsSafe(f, "BugSackFrame") then return false end
        return DressWindow(Kit, f, false)
    end)

    -- 2) ForeverFishing（严禁碰受保护钓鱼条）
    local function skinFishing(Kit)
        local hit = false
        for _, nm in ipairs(FISHING_FULL_FRAMES) do
            local f = _G[nm]
            if IsSafe(f, nm) then
                DressWindow(Kit, f, false)
                hit = true
            end
        end
        for _, nm in ipairs(FISHING_LIGHT_FRAMES) do
            local f = _G[nm]
            if IsSafe(f, nm) then
                DressWindow(Kit, f, true)
                hit = true
            end
        end
        return hit
    end
    pcall(F.me.RegisterSkin, "ForeverFishing-kkowo", skinFishing)
    pcall(F.me.RegisterSkin, "ForeverFishing", skinFishing)

    -- 3) OpenMap（仅弹窗，不碰世界地图画布）
    local function skinOpenMap(Kit)
        local hit = false
        for _, nm in ipairs(OPENMAP_FRAMES) do
            local f = _G[nm]
            if IsSafe(f, nm) then
                DressWindow(Kit, f, false)
                hit = true
            end
        end
        return hit
    end
    pcall(F.me.RegisterSkin, "OpenMap-kkowo", skinOpenMap)
    pcall(F.me.RegisterSkin, "OpenMap", skinOpenMap)

    -- 4) DungeonsForever
    pcall(F.me.RegisterSkin, "DungeonsForever", function(Kit)
        local hit = false
        for _, nm in ipairs(DUNGEONS_FRAMES) do
            local f = _G[nm]
            if IsSafe(f, nm) then
                DressWindow(Kit, f, false)
                hit = true
            end
        end
        return hit
    end)
end

function mod:IsProtectedSkipName(name)
    return PROTECTED_SKIP[name] == true
end

function mod:OnEnable()
    RegisterAllSkinsOnce()
end
