----------------------------------------------------------------------
--  kkowoUI_Integrations — ThirdPartySkins.lua
--  第三方保留插件克制皮肤（纯 DaylightUI me.RegisterSkin 公开接口）：
--    • DungeonsForever（地下城面板克制外框与字体）
--    • BugSack（错误日志窗；若检测到 DaylightAddonSkins 活跃则自动让路）
--    • 注：OpenMap 已还原标准名直享 DaylightAddonSkins 完整皮肤；
--          ForeverFishing 已退役，Auctionator 由 DaylightUI_AuctionHouse 接管
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pcall = ipairs, pcall

local mod = F.RegisterModule("thirdPartySkins", {
    title = "第三方插件克制皮肤",
    desc = "通过 DaylightUI 皮肤框架统一 DungeonsForever 与 BugSack 窗口风格（安装 Addon Skins 时自动让路 BugSack）。",
    group = "integrations",
    order = 25,
    defaults = {
        enabled = true,
    },
})

-- 严禁触碰受保护窗口与世界地图画布
local PROTECTED_SKIP = {
    WorldMapFrame = true,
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
        if Kit.Auto then pcall(Kit.Auto, frame, { controlsOnly = true }) end
    end
    return true
end

local function RegisterAllSkinsOnce()
    if skinsRegistered then return end
    if not (F.me and type(F.me.RegisterSkin) == "function") then return end
    skinsRegistered = true

    -- 1) BugSack（DaylightAddonSkins 活跃时自动让路）
    pcall(F.me.RegisterSkin, "BugSack", function(Kit)
        if F.IsPluginActive and F.IsPluginActive("DaylightAddonSkins") then return false end
        local f = _G.BugSackFrame
        if not IsSafe(f, "BugSackFrame") then return false end
        return DressWindow(Kit, f, false)
    end)

    -- 2) DungeonsForever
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
