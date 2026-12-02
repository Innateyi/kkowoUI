----------------------------------------------------------------------
--  kkowoUI — CombatFX/CastManaPredict.lua
--  施法法力消耗预测呼吸（纯公开 API + 纯 AnimationGroup，零 OnUpdate）：
--    • 通过 PR-4 公开接口 me.Paint("castbar") 的 info.manaCost 读取施法法力消耗
--    • 附着于玩家框体 API.Attach(frame) + SetClipsChildren(true) 对齐 parts.power，
--      绝不访问 DaylightUI 内部字段（无 f.cost / Style.ClipLike / ns）
--    • 严格 12.x 机密值安全：manaCost / UnitPower / UnitPowerMax / UnitPowerType
--      任一值为机密值时立即隐藏，绝不做算术或比较
--    • 服从 DaylightUI.API.MotionOn() 与 /dui unlock 解锁静默
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local math_max, math_min, pcall, type = math.max, math.min, pcall, type
local CreateFrame = _G.CreateFrame

local mod = F.RegisterModule("fxCastManaPredict", {
    title = "施法法力消耗预测",
    desc = "施法期间在玩家法力条上叠加即将消耗法力段的柔和呼吸高亮（12.x 机密值安全，零常驻轮询）。",
    group = "combatfx",
    order = 25,
    defaults = {
        enabled = true,
        alpha = 0.65,
    },
})

local BAND_TEX = F.MEDIA .. "Textures\\MerfinMain.tga"

local playerFrame = nil
local playerPowerBar = nil
local clipFrame = nil
local bandTex = nil
local pulseAG = nil
local activeManaCost = nil

local unitPaintHandle = nil
local castPaintHandle = nil
local interruptHandle = nil
local styleHandle = nil
local unlockHandle = nil

local function HideBand()
    if F.AnimKit and F.AnimKit.SetPulsePlaying then
        F.AnimKit.SetPulsePlaying(pulseAG, false)
    elseif pulseAG and pulseAG.Stop then
        pcall(pulseAG.Stop, pulseAG)
    end
    if bandTex then
        bandTex:Hide()
    end
end

local function EnsureLayer(frame, parts)
    if not (frame and type(parts) == "table" and parts.power) or F.IsForbiddenFrame(frame) then
        return false
    end
    if playerFrame ~= frame or not clipFrame then
        playerFrame = frame
        local api = F.API()
        local host = (api and type(api.Attach) == "function" and api.Attach(frame)) or frame
        local clip = CreateFrame("Frame", nil, host)
        clip:SetClipsChildren(true)
        clip:EnableMouse(false)

        local band = clip:CreateTexture(nil, "OVERLAY", nil, 5)
        band:SetTexture(BAND_TEX)
        band:SetBlendMode("ADD")
        band:Hide()

        clipFrame = clip
        bandTex = band
        pulseAG = F.AnimKit and F.AnimKit.CreatePulseAG(band, clip, 0.22, 0.78, 0.75) or nil
    end
    playerPowerBar = parts.power
    clipFrame:ClearAllPoints()
    clipFrame:SetAllPoints(playerPowerBar)
    if playerPowerBar.GetFrameLevel then
        local lvl = F.PlainNumber(playerPowerBar:GetFrameLevel(), 2) or 2
        clipFrame:SetFrameLevel(lvl + 2)
    end
    return true
end

local function UpdateBand()
    if not (mod._active and F.MotionOn() and not F.IsUnlocked()) then
        HideBand()
        return false
    end
    if activeManaCost == nil or F.IsSecret(activeManaCost) then
        HideBand()
        return false
    end
    if type(activeManaCost) ~= "number" or activeManaCost <= 0 then
        HideBand()
        return false
    end
    if not (playerPowerBar and clipFrame and bandTex) then
        local api = F.API()
        local pf = api and type(api.GetUnitFrame) == "function" and api.GetUnitFrame("player") or nil
        local parts = pf and api and type(api.Parts) == "function" and api.Parts(pf) or nil
        if not (pf and parts and EnsureLayer(pf, parts)) then
            HideBand()
            return false
        end
    end

    -- 仅在玩家当前主能量条为法力值（powerType == 0）时显示
    if type(_G.UnitPowerType) == "function" then
        local okPt, pType = pcall(_G.UnitPowerType, "player")
        if not (okPt and not F.IsSecret(pType) and pType == 0) then
            HideBand()
            return false
        end
    end
    if type(_G.UnitPower) ~= "function" or type(_G.UnitPowerMax) ~= "function" then
        HideBand()
        return false
    end

    local okCur, cur = pcall(_G.UnitPower, "player", 0)
    local okMax, mx = pcall(_G.UnitPowerMax, "player", 0)
    if not (okCur and okMax) then
        HideBand()
        return false
    end
    -- 严格保密值红线：任一数值机密则立即收起，不做任何算术或比较
    if F.IsSecret(cur) or F.IsSecret(mx) then
        HideBand()
        return false
    end
    if type(cur) ~= "number" or type(mx) ~= "number" or mx <= 0 or cur <= 0 then
        HideBand()
        return false
    end

    local barW = playerPowerBar.GetWidth and F.PlainNumber(playerPowerBar:GetWidth(), 0) or 0
    if barW <= 1 then
        HideBand()
        return false
    end

    local curFrac = math_max(0, math_min(1, cur / mx))
    local costFrac = math_max(0, math_min(curFrac, activeManaCost / mx))
    if costFrac <= 0.001 then
        HideBand()
        return false
    end

    local leftX = math_max(0, (curFrac - costFrac) * barW)
    local segW = math_max(2, (curFrac * barW) - leftX)
    local alpha = math_max(0.20, math_min(1.0, F.PlainNumber(mod:GetDB().alpha, 0.65) or 0.65))

    bandTex:ClearAllPoints()
    bandTex:SetPoint("TOPLEFT", clipFrame, "TOPLEFT", leftX, 0)
    bandTex:SetPoint("BOTTOMLEFT", clipFrame, "BOTTOMLEFT", leftX, 0)
    bandTex:SetWidth(segW)
    if activeManaCost > cur then
        bandTex:SetVertexColor(1.00, 0.42, 0.36, alpha)
    else
        bandTex:SetVertexColor(0.46, 0.82, 1.00, alpha)
    end
    bandTex:SetAlpha(alpha)
    bandTex:Show()
    if F.AnimKit and F.AnimKit.SetPulsePlaying then
        F.AnimKit.SetPulsePlaying(pulseAG, true)
    elseif pulseAG and pulseAG.Play then
        pcall(pulseAG.Play, pulseAG)
    end
    return true
end

local function ClearPredict()
    activeManaCost = nil
    HideBand()
end

function mod:GetState()
    return {
        activeManaCost = activeManaCost,
        shown = bandTex and bandTex:IsShown() or false,
        band = bandTex,
        clip = clipFrame,
        pulseAG = pulseAG,
    }
end

function mod:OnEnable()
    if F.me and type(F.me.Paint) == "function" then
        unitPaintHandle = F.me.Paint("unit", function(frame, parts, unit)
            if unit == "player" then
                if EnsureLayer(frame, parts) and activeManaCost then
                    UpdateBand()
                end
            end
        end)
        castPaintHandle = F.me.Paint("castbar", function(_, _, cast)
            if type(cast) ~= "table" then return end
            local u = F.PlainString(cast.unit, nil)
            if u ~= "player" then return end
            if cast.interrupted == true then
                ClearPredict()
                return
            end
            local mc = F.PlainNumber(cast.manaCost, nil)
            if mc and mc > 0 then
                activeManaCost = mc
                UpdateBand()
            else
                ClearPredict()
            end
        end)
    end
    if F.me and type(F.me.On) == "function" then
        interruptHandle = F.me.On("CastInterrupted", function(unit)
            if F.PlainString(unit, nil) == "player" then
                ClearPredict()
            end
        end)
        styleHandle = F.me.On("StyleChanged", UpdateBand)
        unlockHandle = F.me.On("UnlockChanged", UpdateBand)
    end
    self:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player", ClearPredict)
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", ClearPredict)
    self:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player", ClearPredict)
    self:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player", ClearPredict)
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player", ClearPredict)
    self:RegisterUnitEvent("UNIT_POWER_UPDATE", "player", function()
        if activeManaCost then UpdateBand() end
    end)
    self:RegisterUnitEvent("UNIT_MAXPOWER", "player", function()
        if activeManaCost then UpdateBand() end
    end)
    self:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player", function()
        if activeManaCost then UpdateBand() end
    end)
end

function mod:OnDisable()
    ClearPredict()
    local api = F.API()
    if api and type(api.Off) == "function" then
        if unitPaintHandle then pcall(api.Off, unitPaintHandle); unitPaintHandle = nil end
        if castPaintHandle then pcall(api.Off, castPaintHandle); castPaintHandle = nil end
        if interruptHandle then pcall(api.Off, interruptHandle); interruptHandle = nil end
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
