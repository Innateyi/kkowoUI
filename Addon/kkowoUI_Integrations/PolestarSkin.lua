----------------------------------------------------------------------
--  kkowoUI_Integrations — PolestarSkin.lua
--  Polestar Skin API v2 联动皮肤：
--    • 从 DaylightUI 实时读取 API.CardColors() / API.Accent() / API.Colors() / API.Font()
--    • 通过 Polestar.Theme.RegisterScheme + RegisterSkin 注册「kkowo · Daylight」暗色暖金皮肤
--    • 监听 DaylightUI StyleChanged 事件自动重算配色，实现视觉一体化
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local pcall, type = pcall, type

local mod = F.RegisterModule("polestarSkin", {
    title = "北极星 Daylight 联动皮肤",
    desc = "通过 Polestar Skin API v2 为北极星指南注册跟随 DaylightUI 实时配色的暗色皮肤。",
    group = "integrations",
    order = 15,
    defaults = {
        enabled = true,
        autoSelect = false,
    },
})

local SCHEME_ID = "kkowo_daylight"
local SKIN_ID   = "kkowo_daylight"
local styleHandle = nil
local lastRegistered = false

local function Clamp01(v, fb)
    if type(v) ~= "number" or v ~= v then return fb end
    if v < 0 then return 0 elseif v > 1 then return 1 end
    return v
end

local function RGBA(c, r, g, b, a)
    if type(c) == "table" then
        return {
            Clamp01(c.r or c[1], r),
            Clamp01(c.g or c[2], g),
            Clamp01(c.b or c[3], b),
            Clamp01(c.a or c[4], a or 1),
        }
    end
    return { r, g, b, a or 1 }
end

local function BuildSchemeSpec()
    local cards = F.GetCardColors() or {}
    local cols = F.GetColors() or {}
    local ar, ag, ab = F.GetAccent()
    ar, ag, ab = Clamp01(ar, 0.86), Clamp01(ag, 0.65), Clamp01(ab, 0.50)

    return {
        name = "kkowo · Daylight",
        addon = "kkowoUI_Integrations",
        author = "Mei",
        version = F.VERSION or "3.0.0",
        desc = "跟随 DaylightUI 卡片表面与主题强调色的暗色高对比配色方案。",
        api = 2,
        tokens = {
            bg        = RGBA(cards.window,    0.07, 0.08, 0.10, 0.94),
            panel     = RGBA(cards.card,      0.10, 0.11, 0.14, 0.94),
            panelAlt  = RGBA(cards.list,      0.08, 0.09, 0.12, 0.94),
            sidebar   = RGBA(cards.sidebar,   0.06, 0.07, 0.09, 0.96),
            footer    = RGBA(cards.stage,     0.06, 0.07, 0.09, 0.96),
            sky       = RGBA(cards.control,   0.13, 0.15, 0.19, 0.94),
            text      = RGBA(cols.VALUE,      0.95, 0.95, 0.97, 1.00),
            textDim   = RGBA(cols.TEXT,       0.78, 0.80, 0.84, 1.00),
            textMuted = RGBA(cols.LABEL,      0.66, 0.62, 0.54, 1.00),
        },
        accent = { ar, ag, ab, 1.00 },
    }
end

local function BuildSkinSpec()
    local ar, ag, ab = F.GetAccent()
    ar, ag, ab = Clamp01(ar, 0.86), Clamp01(ag, 0.65), Clamp01(ab, 0.50)
    local cards = F.GetCardColors() or {}
    return {
        name = "kkowo · Daylight",
        addon = "kkowoUI_Integrations",
        author = "Mei",
        version = F.VERSION or "3.0.0",
        desc = "与 DaylightUI 视觉统一的暗色暖金北极星皮肤（跟随 DaylightUI 外观设置）。",
        api = 2,
        scheme = SCHEME_ID,
        tokens = {
            accent       = { ar, ag, ab, 1.00 },
            windowBorder = RGBA(cards.cardEdge, 0.28, 0.26, 0.24, 0.92),
            glow         = { ar, ag, ab, 0.55 },
            pinRing      = { ar, ag, ab, 0.92 },
        },
    }
end

local function RegisterWithPolestar()
    local P = _G.Polestar
    local Theme = type(P) == "table" and P.Theme or nil
    if type(Theme) ~= "table" then return false end

    local okScheme, okSkin = false, false
    if type(Theme.RegisterScheme) == "function" then
        local ok, res = pcall(Theme.RegisterScheme, SCHEME_ID, BuildSchemeSpec())
        okScheme = ok and (res ~= false)
    end
    if type(Theme.RegisterSkin) == "function" then
        local ok, res = pcall(Theme.RegisterSkin, SKIN_ID, BuildSkinSpec())
        okSkin = ok and (res ~= false)
    end
    if okScheme or okSkin then
        lastRegistered = true
        if mod:GetDB().autoSelect == true and type(P.Set) == "function" then
            pcall(P.Set, "ui.skin", SKIN_ID)
        end
        if type(Theme.Apply) == "function" then
            pcall(Theme.Apply)
        end
    end
    return okScheme or okSkin
end

function mod:RegisterNow()
    return RegisterWithPolestar()
end

function mod:IsRegistered()
    return lastRegistered == true
end

function mod:OnEnable()
    RegisterWithPolestar()
    self:RegisterEvent("ADDON_LOADED", function(_, _, name)
        if F.PlainString(name, "") == "Polestar" then
            RegisterWithPolestar()
        end
    end)
    if F.me and type(F.me.On) == "function" then
        styleHandle = F.me.On("StyleChanged", function()
            if mod._active then RegisterWithPolestar() end
        end)
    end
end

function mod:OnDisable()
    if styleHandle then
        local api = F.API()
        if api and type(api.Off) == "function" then pcall(api.Off, styleHandle) end
        styleHandle = nil
    end
end
