----------------------------------------------------------------------
--  kkowoUI — CombatFX/LowHealthVignette.lua
--  低血量沉浸深红呼吸暗角（双通道 12.x 保密值安全 + 纯 AnimationGroup）：
--    • 常规可读血量：低于阈值时激活全屏四边深红暗角 + 呼吸脉冲 + 可选提示音
--    • 战斗机密血量：C_CurveUtil.CreateColorCurve + UnitHealthPercent C 端求值零报错
--    • 贴图源自 kkowoUI_Media\Media\Textures\VignetteEdge.tga；服从 API.MotionOn()
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local math_max, math_min, pcall, type = math.max, math.min, pcall, type
local CreateFrame = _G.CreateFrame
local GetTime = _G.GetTime

local mod = F.RegisterModule("fxLowHealthVignette", {
    title = "低血量屏幕暗角",
    desc = "血量低于阈值时在屏幕四周亮起深红呼吸暗角，全程兼容 12.x 保密值。",
    group = "combatfx",
    order = 30,
    defaults = {
        enabled = true,
        threshold = 30,       -- 10% ~ 60%
        combatOnly = false,
        maxAlpha = 0.72,
        edgeDepth = 150,
        playSound = false,
        soundKit = 8959,
    },
})

local VIGNETTE_TEX = F.MEDIA .. "Textures\\VignetteEdge.tga"
local VIGNETTE_RGB = { 0.86, 0.12, 0.16 }

local vignetteFrame = nil
local pulseAG = nil
local isLowNow = false
local inSecretMode = false
local cachedCurve = nil
local cachedCurveThr = nil
local lastSoundAt = 0
local styleHandle = nil
local unlockHandle = nil

local function BuildVignette()
    if vignetteFrame then return end
    local f = CreateFrame("Frame", "kkowoUI_LowHealthVignette", _G.UIParent)
    f:SetAllPoints(_G.UIParent)
    f:SetFrameStrata("LOW")
    f:SetFrameLevel(0)
    f:EnableMouse(false)
    f:SetAlpha(0)
    f:Hide()

    local function MakeEdge()
        local t = f:CreateTexture(nil, "BACKGROUND")
        t:SetTexture(VIGNETTE_TEX)
        t:SetBlendMode("ADD")
        return t
    end

    local topE = MakeEdge()
    topE:SetPoint("TOPLEFT", f, "TOPLEFT")
    topE:SetPoint("TOPRIGHT", f, "TOPRIGHT")
    topE:SetTexCoord(0, 1, 0, 1)

    local botE = MakeEdge()
    botE:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT")
    botE:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT")
    botE:SetTexCoord(0, 1, 1, 0)

    local leftE = MakeEdge()
    leftE:SetPoint("TOPLEFT", f, "TOPLEFT")
    leftE:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT")
    leftE:SetTexCoord(0, 0, 1, 0, 0, 1, 1, 1)

    local rightE = MakeEdge()
    rightE:SetPoint("TOPRIGHT", f, "TOPRIGHT")
    rightE:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT")
    rightE:SetTexCoord(0, 1, 1, 1, 0, 0, 1, 0)

    f._edges = { topE, botE, leftE, rightE }
    pulseAG = F.AnimKit and F.AnimKit.CreatePulseAG(f, f, 0.28, 0.72, 1.15) or nil
    vignetteFrame = f
end

local function ApplyGeom()
    if not vignetteFrame then return end
    local db = mod:GetDB()
    local depth = math_max(60, math_min(280, F.PlainNumber(db.edgeDepth, 150) or 150))
    local e = vignetteFrame._edges
    e[1]:SetHeight(depth)
    e[2]:SetHeight(depth)
    e[3]:SetWidth(depth)
    e[4]:SetWidth(depth)
end

local function PaintEdges(r, g, b, a)
    if not vignetteFrame then return end
    if type(a) == "nil" then a = 1 end
    for i = 1, 4 do
        vignetteFrame._edges[i]:SetVertexColor(r, g, b, a)
    end
end

local function EnsureSecretCurve(thrFrac)
    if cachedCurve and cachedCurveThr == thrFrac then return cachedCurve end
    if not (F.AnimKit and F.AnimKit.CreateColorCurve) then return nil end
    local curve = F.AnimKit.CreateColorCurve({
        { 0.0,                             VIGNETTE_RGB[1], VIGNETTE_RGB[2], VIGNETTE_RGB[3], 1 },
        { thrFrac,                         VIGNETTE_RGB[1], VIGNETTE_RGB[2], VIGNETTE_RGB[3], 1 },
        { math_min(1.0, thrFrac + 0.0005), 0, 0, 0, 0 },
        { 1.0,                             0, 0, 0, 0 },
    })
    if curve then
        cachedCurve = curve
        cachedCurveThr = thrFrac
    end
    return curve
end

local function SetActive(on)
    if not vignetteFrame then return end
    local quiet = F.IsUnlocked() or not F.MotionOn()
    local maxA = math_max(0.20, math_min(1.0, F.PlainNumber(mod:GetDB().maxAlpha, 0.72) or 0.72))
    if on and not quiet then
        PaintEdges(VIGNETTE_RGB[1], VIGNETTE_RGB[2], VIGNETTE_RGB[3], 1)
        vignetteFrame:SetAlpha(maxA * 0.70)
        vignetteFrame:Show()
        if F.AnimKit and F.AnimKit.SetPulsePlaying then
            F.AnimKit.SetPulsePlaying(pulseAG, true)
        elseif pulseAG then
            pcall(pulseAG.Play, pulseAG)
        end
    else
        if F.AnimKit and F.AnimKit.SetPulsePlaying then
            F.AnimKit.SetPulsePlaying(pulseAG, false)
        elseif pulseAG then
            pcall(pulseAG.Stop, pulseAG)
        end
        vignetteFrame:SetAlpha(0)
        vignetteFrame:Hide()
    end
end

local function EvaluateHealth()
    if not mod._active then
        isLowNow, inSecretMode = false, false
        SetActive(false)
        return
    end
    if not F.MotionOn() or F.IsUnlocked() then
        SetActive(false)
        return
    end
    BuildVignette()
    ApplyGeom()

    local db = mod:GetDB()
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown()) == true
    if not inCombat and _G.UnitAffectingCombat then
        local okC, cbt = pcall(_G.UnitAffectingCombat, "player")
        if okC and not F.IsSecret(cbt) and cbt == true then inCombat = true end
    end
    local isDead = false
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "player")
        if okD and not F.IsSecret(dead) and dead == true then isDead = true end
    end
    if isDead or (db.combatOnly == true and not inCombat) then
        isLowNow, inSecretMode = false, false
        SetActive(false)
        return
    end

    local thr = math_max(10, math_min(60, F.PlainNumber(db.threshold, 30) or 30))
    local hp = _G.UnitHealth and _G.UnitHealth("player") or nil
    local mx = _G.UnitHealthMax and _G.UnitHealthMax("player") or nil
    if hp == nil or mx == nil then return end

    if F.IsSecret(hp) or F.IsSecret(mx) then
        isLowNow = false
        local curve = EnsureSecretCurve(thr / 100)
        if curve and type(_G.UnitHealthPercent) == "function" then
            local ok, col = pcall(_G.UnitHealthPercent, "player", false, curve)
            if ok and col and col.GetRGBA then
                local okR, r, g, b, a = pcall(col.GetRGBA, col)
                if okR then
                    PaintEdges(r, g, b, a)
                    local maxA = math_max(0.20, math_min(1.0, F.PlainNumber(db.maxAlpha, 0.72) or 0.72))
                    vignetteFrame:SetAlpha(maxA * 0.70)
                    vignetteFrame:Show()
                    if F.AnimKit and F.AnimKit.SetPulsePlaying then
                        F.AnimKit.SetPulsePlaying(pulseAG, true)
                    end
                    inSecretMode = true
                    return
                end
            end
        end
        inSecretMode = false
        SetActive(false)
        return
    end

    local wasSecret = inSecretMode
    inSecretMode = false
    if type(hp) == "number" and type(mx) == "number" and mx > 0 then
        local pct = (hp / mx) * 100
        local want = hp > 0 and pct <= thr
        if wasSecret or want ~= isLowNow then
            isLowNow = want
            SetActive(want)
            if want and db.playSound == true and _G.PlaySound then
                local now = GetTime()
                if (now - lastSoundAt) >= 4.0 then
                    lastSoundAt = now
                    pcall(_G.PlaySound, F.PlainNumber(db.soundKit, 8959) or 8959, "Master")
                end
            end
        elseif want and not vignetteFrame:IsShown() then
            SetActive(true)
        elseif (not want) and vignetteFrame:IsShown() then
            SetActive(false)
        end
    elseif wasSecret or vignetteFrame:IsShown() then
        isLowNow = false
        SetActive(false)
    end
end

function mod:EvaluateNow()
    EvaluateHealth()
    return vignetteFrame
end

function mod:OnEnable()
    BuildVignette()
    ApplyGeom()
    self:RegisterUnitEvent("UNIT_HEALTH", "player", EvaluateHealth)
    self:RegisterUnitEvent("UNIT_MAXHEALTH", "player", EvaluateHealth)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", EvaluateHealth)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", EvaluateHealth)
    self:RegisterEvent("PLAYER_DEAD", EvaluateHealth)
    self:RegisterEvent("PLAYER_UNGHOST", EvaluateHealth)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", EvaluateHealth)
    if F.me and type(F.me.On) == "function" then
        styleHandle = F.me.On("StyleChanged", EvaluateHealth)
        unlockHandle = F.me.On("UnlockChanged", EvaluateHealth)
    end
    EvaluateHealth()
end

function mod:OnDisable()
    isLowNow, inSecretMode = false, false
    SetActive(false)
    local api = F.API()
    if api and type(api.Off) == "function" then
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
