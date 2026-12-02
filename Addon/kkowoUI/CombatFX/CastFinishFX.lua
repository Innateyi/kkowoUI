----------------------------------------------------------------------
--  kkowoUI — CombatFX/CastFinishFX.lua
--  玩家施法成功完成闪光与横扫光带（纯 AnimationGroup，零 OnUpdate）：
--    • 通过公开 API me.Paint("castbar", ...) 发现玩家施法条，在 API.Attach(bar) 上叠加
--    • 永不平移或缩放 DaylightUI 施法条本身，绝不访问内部模块字段
--    • 监听 UNIT_SPELLCAST_SUCCEEDED("player") 触发；服从 API.MotionOn() 与解锁静默
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local pcall, setmetatable = pcall, setmetatable
local CreateFrame = _G.CreateFrame

local mod = F.RegisterModule("fxCastFinish", {
    title = "施法完成光带",
    desc = "玩家施法成功瞬间在施法条上播放柔和闪光与横扫光带（零常驻轮询）。",
    group = "combatfx",
    order = 20,
    defaults = {
        enabled = true,
    },
})

local GLOW_TEX  = F.MEDIA .. "Textures\\SoftGlow.tga"
local SPARK_TEX = F.MEDIA .. "Textures\\SparkSoft.tga"

local fxByBar = setmetatable({}, { __mode = "k" })
local playerCastBar = nil
local paintHandle = nil
local styleHandle = nil
local unlockHandle = nil

local function StopBarFX(fx)
    if not fx then return end
    if fx.flashAG and fx.flashAG.Stop then pcall(fx.flashAG.Stop, fx.flashAG) end
    if fx.sweepAG and fx.sweepAG.Stop then pcall(fx.sweepAG.Stop, fx.sweepAG) end
    if fx.flash then fx.flash:Hide() end
    if fx.sweep then fx.sweep:Hide() end
end

local function EnsureCastFX(bar)
    if not bar or F.IsForbiddenFrame(bar) then return nil end
    local fx = fxByBar[bar]
    if not fx then
        local api = F.API()
        local host = (api and type(api.Attach) == "function" and api.Attach(bar)) or bar
        local clip = CreateFrame("Frame", nil, host)
        clip:SetAllPoints(host)
        clip:SetClipsChildren(true)
        clip:EnableMouse(false)

        local flash = clip:CreateTexture(nil, "OVERLAY", nil, 5)
        flash:SetAllPoints(clip)
        flash:SetTexture(GLOW_TEX)
        flash:SetBlendMode("ADD")
        flash:Hide()

        local sweep = clip:CreateTexture(nil, "OVERLAY", nil, 6)
        sweep:SetWidth(36)
        sweep:SetPoint("TOPLEFT", clip, "TOPLEFT", -36, 0)
        sweep:SetPoint("BOTTOMLEFT", clip, "BOTTOMLEFT", -36, 0)
        sweep:SetTexture(SPARK_TEX)
        sweep:SetBlendMode("ADD")
        sweep:Hide()

        fx = {
            clip = clip,
            flash = flash,
            sweep = sweep,
            flashAG = F.AnimKit and F.AnimKit.CreateFlashAG(flash, 0.72, 0, 0.24, true),
            sweepAG = F.AnimKit and F.AnimKit.CreateSweepAG(sweep, 220, 0.22),
            playCount = 0,
        }
        fxByBar[bar] = fx
    end
    return fx
end

local function PlayFinishEffect()
    if not (mod._active and F.MotionOn() and not F.IsUnlocked()) then return false end
    local bar = playerCastBar
    if not bar then
        local api = F.API()
        if api and type(api.Frames) == "function" then
            for fr, unit in api.Frames("castbar") do
                if unit == "player" then bar = fr; playerCastBar = fr; break end
            end
        end
    end
    if not bar then return false end
    local fx = EnsureCastFX(bar)
    if not fx then return false end

    local ar, ag, ab = F.GetAccent()
    fx.flash:SetVertexColor(ar, ag, ab, 0.85)
    fx.sweep:SetVertexColor(1, 0.96, 0.86, 0.90)

    local w = (bar.GetWidth and F.PlainNumber(bar:GetWidth(), 220)) or 220
    if fx.sweepAG and fx.sweepAG._trans and fx.sweepAG._trans.SetOffset then
        fx.sweepAG._trans:SetOffset(w + 40, 0)
    end

    StopBarFX(fx)
    fx.flash:SetAlpha(0.72)
    fx.flash:Show()
    fx.sweep:SetAlpha(0.90)
    fx.sweep:Show()
    if fx.flashAG then pcall(fx.flashAG.Play, fx.flashAG) end
    if fx.sweepAG then pcall(fx.sweepAG.Play, fx.sweepAG) end
    fx.playCount = (fx.playCount or 0) + 1
    return true
end

function mod:GetPlayerFX()
    return playerCastBar and fxByBar[playerCastBar] or nil
end

function mod:OnEnable()
    if F.me and type(F.me.Paint) == "function" then
        paintHandle = F.me.Paint("castbar", function(bar, _, cast)
            local u = type(cast) == "table" and F.PlainString(cast.unit, nil) or nil
            if u == "player" then
                playerCastBar = bar
                EnsureCastFX(bar)
            end
        end)
    end
    if F.me and type(F.me.On) == "function" then
        styleHandle = F.me.On("StyleChanged", function()
            if not F.MotionOn() and playerCastBar then StopBarFX(fxByBar[playerCastBar]) end
        end)
        unlockHandle = F.me.On("UnlockChanged", function()
            if F.IsUnlocked() and playerCastBar then StopBarFX(fxByBar[playerCastBar]) end
        end)
    end
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", function()
        PlayFinishEffect()
    end)
end

function mod:OnDisable()
    if playerCastBar then StopBarFX(fxByBar[playerCastBar]) end
    local api = F.API()
    if api and type(api.Off) == "function" then
        if paintHandle then pcall(api.Off, paintHandle); paintHandle = nil end
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
