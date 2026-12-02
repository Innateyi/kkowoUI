----------------------------------------------------------------------
--  kkowoUI — CombatFX/CastFinishFX.lua
--  施法完成闪光横扫 + 打断抖动动效（纯 AnimationGroup，零 OnUpdate）：
--    • 通过公开 API me.Paint("castbar", ...) 发现施法条，全部绘于 API.Attach(bar) 上
--    • 永不平移或缩放 DaylightUI 施法条本身，绝不访问内部模块字段
--    • 玩家施法成功（UNIT_SPELLCAST_SUCCEEDED）：柔和闪光 + 横扫光带
--    • 任意施法被打断（PR-4 公开事件 me.On("CastInterrupted", unit, bar)）：
--      在附着层上播放红光边缘闪爆 + 轻盈水平微抖动效
--    • 严格服从 API.MotionOn() 与 /dui unlock 解锁静默
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local ipairs, pairs, pcall, setmetatable, type = ipairs, pairs, pcall, setmetatable, type
local CreateFrame = _G.CreateFrame

local mod = F.RegisterModule("fxCastFinish", {
    title = "施法完成光带与打断抖动",
    desc = "玩家施法成功瞬间播放柔和闪光与横扫光带，施法被打断时播放红光微抖反馈（零常驻轮询）。",
    group = "combatfx",
    order = 20,
    defaults = {
        enabled = true,
        interruptShake = true,
    },
})

local GLOW_TEX  = F.MEDIA .. "Textures\\SoftGlow.tga"
local SPARK_TEX = F.MEDIA .. "Textures\\SparkSoft.tga"

local fxByBar = setmetatable({}, { __mode = "k" })
local castBarByUnit = {}
local playerCastBar = nil
local paintHandle = nil
local interruptHandle = nil
local styleHandle = nil
local unlockHandle = nil

local function StopBarFX(fx)
    if not fx then return end
    if fx.flashAG and fx.flashAG.Stop then pcall(fx.flashAG.Stop, fx.flashAG) end
    if fx.sweepAG and fx.sweepAG.Stop then pcall(fx.sweepAG.Stop, fx.sweepAG) end
    if fx.shakeAG and fx.shakeAG.Stop then pcall(fx.shakeAG.Stop, fx.shakeAG) end
    if fx.flash then fx.flash:Hide() end
    if fx.sweep then fx.sweep:Hide() end
    if fx.shakeFrame then fx.shakeFrame:Hide() end
end

local function StopAllFX()
    for _, fx in pairs(fxByBar) do
        StopBarFX(fx)
    end
end

local function CreateInterruptShakeAG(frame)
    if not (frame and frame.CreateAnimationGroup) then return nil end
    local ag = frame:CreateAnimationGroup()
    local steps = {
        { order = 1, dx = -5, dur = 0.045 },
        { order = 2, dx = 10, dur = 0.055 },
        { order = 3, dx = -8, dur = 0.055 },
        { order = 4, dx =  5, dur = 0.050 },
        { order = 5, dx = -2, dur = 0.045 },
    }
    for _, st in ipairs(steps) do
        local tr = ag:CreateAnimation("Translation")
        tr:SetOrder(st.order)
        tr:SetOffset(st.dx, 0)
        tr:SetDuration(st.dur)
    end
    local fade = ag:CreateAnimation("Alpha")
    fade:SetOrder(5)
    fade:SetFromAlpha(0.92)
    fade:SetToAlpha(0)
    fade:SetDuration(0.18)
    fade:SetSmoothing("OUT")
    ag:SetScript("OnFinished", function()
        if frame.Hide then pcall(frame.Hide, frame) end
    end)
    ag:SetScript("OnStop", function()
        if frame.Hide then pcall(frame.Hide, frame) end
    end)
    return ag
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

        -- 打断抖动覆盖层挂在 API.Attach(bar) 上，仅抖动该覆盖层自身，绝不平移受控施法条本体
        local shakeFrame = CreateFrame("Frame", nil, host)
        shakeFrame:SetAllPoints(host)
        shakeFrame:EnableMouse(false)
        shakeFrame:Hide()

        local shakeGlow = shakeFrame:CreateTexture(nil, "OVERLAY", nil, 6)
        shakeGlow:SetAllPoints(shakeFrame)
        shakeGlow:SetTexture(GLOW_TEX)
        shakeGlow:SetBlendMode("ADD")
        shakeGlow:SetVertexColor(0.96, 0.22, 0.24, 0.85)

        local rimSpecs = {
            { "TOPLEFT",    "TOPRIGHT",    0,  1, nil, 2 },
            { "BOTTOMLEFT", "BOTTOMRIGHT", 0, -1, nil, 2 },
            { "TOPLEFT",    "BOTTOMLEFT", -1,  0, 2, nil },
            { "TOPRIGHT",   "BOTTOMRIGHT", 1,  0, 2, nil },
        }
        for _, sp in ipairs(rimSpecs) do
            local edge = shakeFrame:CreateTexture(nil, "OVERLAY", nil, 7)
            edge:SetPoint(sp[1], shakeFrame, sp[1], sp[3], sp[4])
            edge:SetPoint(sp[2], shakeFrame, sp[2], sp[3], sp[4])
            if sp[5] then edge:SetWidth(sp[5]) end
            if sp[6] then edge:SetHeight(sp[6]) end
            edge:SetColorTexture(1.00, 0.28, 0.28, 0.92)
        end

        fx = {
            clip = clip,
            flash = flash,
            sweep = sweep,
            shakeFrame = shakeFrame,
            flashAG = F.AnimKit and F.AnimKit.CreateFlashAG(flash, 0.72, 0, 0.24, true),
            sweepAG = F.AnimKit and F.AnimKit.CreateSweepAG(sweep, 220, 0.22),
            shakeAG = CreateInterruptShakeAG(shakeFrame),
            playCount = 0,
            interruptCount = 0,
        }
        fxByBar[bar] = fx
    end
    return fx
end

local function FindCastBarForUnit(unit)
    if unit == "player" and playerCastBar then return playerCastBar end
    if unit and castBarByUnit[unit] then return castBarByUnit[unit] end
    local api = F.API()
    if api and type(api.Frames) == "function" then
        for fr, u in api.Frames("castbar") do
            if u == unit then
                castBarByUnit[u] = fr
                if u == "player" then playerCastBar = fr end
                return fr
            end
        end
    end
    return nil
end

local function PlayFinishEffect()
    if not (mod._active and F.MotionOn() and not F.IsUnlocked()) then return false end
    local bar = FindCastBarForUnit("player")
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

local function PlayInterruptShake(unit, bar)
    if not (mod._active and mod:GetDB().interruptShake ~= false and F.MotionOn() and not F.IsUnlocked()) then
        return false
    end
    local u = F.PlainString(unit, nil)
    local targetBar = (bar and not F.IsForbiddenFrame(bar)) and bar or (u and FindCastBarForUnit(u)) or nil
    if not targetBar then return false end
    if u then
        castBarByUnit[u] = targetBar
        if u == "player" then playerCastBar = targetBar end
    end
    local fx = EnsureCastFX(targetBar)
    if not fx then return false end

    StopBarFX(fx)
    fx.shakeFrame:SetAlpha(0.92)
    fx.shakeFrame:Show()
    if fx.shakeAG then pcall(fx.shakeAG.Play, fx.shakeAG) end
    fx.interruptCount = (fx.interruptCount or 0) + 1
    return true
end

function mod:GetPlayerFX()
    return playerCastBar and fxByBar[playerCastBar] or nil
end

function mod:GetBarFX(bar)
    return bar and fxByBar[bar] or nil
end

function mod:OnEnable()
    if F.me and type(F.me.Paint) == "function" then
        paintHandle = F.me.Paint("castbar", function(bar, _, cast)
            local u = type(cast) == "table" and F.PlainString(cast.unit, nil) or nil
            if u and bar and not F.IsForbiddenFrame(bar) then
                castBarByUnit[u] = bar
                if u == "player" then
                    playerCastBar = bar
                    EnsureCastFX(bar)
                end
            end
        end)
    end
    if F.me and type(F.me.On) == "function" then
        interruptHandle = F.me.On("CastInterrupted", function(unit, bar)
            PlayInterruptShake(unit, bar)
        end)
        styleHandle = F.me.On("StyleChanged", function()
            if not F.MotionOn() then StopAllFX() end
        end)
        unlockHandle = F.me.On("UnlockChanged", function()
            if F.IsUnlocked() then StopAllFX() end
        end)
    end
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", function()
        PlayFinishEffect()
    end)
end

function mod:OnDisable()
    StopAllFX()
    local api = F.API()
    if api and type(api.Off) == "function" then
        if paintHandle then pcall(api.Off, paintHandle); paintHandle = nil end
        if interruptHandle then pcall(api.Off, interruptHandle); interruptHandle = nil end
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
