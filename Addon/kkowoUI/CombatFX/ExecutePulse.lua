----------------------------------------------------------------------
--  kkowoUI — CombatFX/ExecutePulse.lua
--  目标斩杀阶段呼吸脉冲描边（默认关闭，可选开启）：
--    • 100% 公开 API：me.Paint("unit", ...) 捕获 target，画在 API.Attach(targetFrame) 上
--    • 12.x 机密血量：C_CurveUtil.CreateCurve() + UnitHealthPercent C 端控制 alpha，零 Lua 比较
--    • 零 OnUpdate；服从 DaylightUI.API.MotionOn() 与解锁静默
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local math_max, math_min, pcall, type = math.max, math.min, pcall, type
local CreateFrame = _G.CreateFrame

local mod = F.RegisterModule("fxExecutePulse", {
    title = "目标斩杀脉冲描边",
    desc = "敌对目标血量低于斩杀线（默认 20%）时在目标框外缘亮起珊瑚红呼吸描边（默认关闭）。",
    group = "combatfx",
    order = 50,
    defaults = {
        enabled = false,      -- 按决策补充 §2.7 默认关闭
        threshold = 0.20,
    },
})

local PULSE_RGB = { 0.96, 0.30, 0.36 }

local targetFrame = nil
local gateHost = nil
local pulseHost = nil
local pulseAG = nil
local cachedCurve = nil
local cachedThr = nil
local paintHandle = nil
local styleHandle = nil
local unlockHandle = nil

local function StopPulse()
    if F.AnimKit and F.AnimKit.SetPulsePlaying then
        F.AnimKit.SetPulsePlaying(pulseAG, false)
    elseif pulseAG and pulseAG.Stop then
        pcall(pulseAG.Stop, pulseAG)
    end
    if pulseHost then
        pulseHost:SetAlpha(0)
        pulseHost:Hide()
    end
    if gateHost then
        gateHost:SetAlpha(0)
        gateHost:Hide()
    end
end

local function EnsureTargetPulse(frame)
    if not frame or F.IsForbiddenFrame(frame) then return nil end
    if targetFrame == frame and gateHost and pulseHost then return gateHost end
    StopPulse()
    targetFrame = frame
    local api = F.API()
    local host = (api and type(api.Attach) == "function" and api.Attach(frame)) or frame
    -- 外层 gateHost 专职接收 C_CurveUtil 机密血量门控 alpha（0 或 1），
    -- 内层 pulseHost 专职播放 BOUNCE 呼吸动画，利用父子 alpha 相乘彻底避免呼吸动画覆写 0 透明度
    local gate = CreateFrame("Frame", nil, host)
    gate:SetAllPoints(host)
    gate:EnableMouse(false)
    gate:SetAlpha(0)
    gate:Hide()

    local p = CreateFrame("Frame", nil, gate)
    p:SetAllPoints(gate)
    p:EnableMouse(false)
    p:SetAlpha(0)
    p:Hide()

    local edgeSpecs = {
        { "TOPLEFT",    "TOPRIGHT",    0,  2, nil, 2 },
        { "BOTTOMLEFT", "BOTTOMRIGHT", 0, -2, nil, 2 },
        { "TOPLEFT",    "BOTTOMLEFT", -2,  0, 2, nil },
        { "TOPRIGHT",   "BOTTOMRIGHT", 2,  0, 2, nil },
    }
    for _, sp in ipairs(edgeSpecs) do
        local ln = p:CreateTexture(nil, "OVERLAY", nil, 6)
        ln:SetPoint(sp[1], p, sp[1], sp[3], sp[4])
        ln:SetPoint(sp[2], p, sp[2], sp[3], sp[4])
        if sp[5] then ln:SetWidth(sp[5]) end
        if sp[6] then ln:SetHeight(sp[6]) end
        ln:SetColorTexture(PULSE_RGB[1], PULSE_RGB[2], PULSE_RGB[3], 0.95)
    end
    gateHost = gate
    pulseHost = p
    pulseAG = F.AnimKit and F.AnimKit.CreatePulseAG(p, p, 0.25, 0.95, 0.65) or nil
    return gate
end

local function EnsureCurve(thr)
    if cachedCurve and cachedThr == thr then return cachedCurve end
    if not (F.AnimKit and F.AnimKit.CreateAlphaCurve) then return nil end
    local curve = F.AnimKit.CreateAlphaCurve({
        { 0.0,                         1.0 },
        { thr,                         1.0 },
        { math_min(1.0, thr + 0.0005), 0.0 },
        { 1.0,                         0.0 },
    })
    if curve then
        cachedCurve = curve
        cachedThr = thr
    end
    return curve
end

local function IsHostileAliveTarget()
    if type(_G.UnitExists) ~= "function" then return false end
    local okE, ex = pcall(_G.UnitExists, "target")
    if not (okE and not F.IsSecret(ex) and ex == true) then return false end
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "target")
        if okD and not F.IsSecret(dead) and dead == true then return false end
    end
    if _G.UnitCanAttack then
        local okA, atk = pcall(_G.UnitCanAttack, "player", "target")
        if okA and not F.IsSecret(atk) and atk == false then return false end
    end
    return true
end

local function EvaluateTarget()
    if not (mod._active and F.MotionOn() and not F.IsUnlocked()) then
        StopPulse()
        return
    end
    if not targetFrame then
        local api = F.API()
        local tf = api and type(api.GetUnitFrame) == "function" and api.GetUnitFrame("target") or nil
        if tf then EnsureTargetPulse(tf) end
    end
    if not (gateHost and pulseHost) then return end
    if not IsHostileAliveTarget() then
        StopPulse()
        return
    end

    local thr = math_max(0.05, math_min(0.45, F.PlainNumber(mod:GetDB().threshold, 0.20) or 0.20))
    local hp = _G.UnitHealth and _G.UnitHealth("target") or nil
    local mx = _G.UnitHealthMax and _G.UnitHealthMax("target") or nil
    if hp == nil or mx == nil then StopPulse(); return end

    if F.IsSecret(hp) or F.IsSecret(mx) then
        local curve = EnsureCurve(thr)
        if curve and type(_G.UnitHealthPercent) == "function" then
            local ok, alphaVal = pcall(_G.UnitHealthPercent, "target", false, curve)
            if ok and alphaVal ~= nil then
                gateHost:Show()
                pcall(gateHost.SetAlpha, gateHost, alphaVal)
                pulseHost:SetAlpha(0.85)
                pulseHost:Show()
                if F.AnimKit and F.AnimKit.SetPulsePlaying then
                    F.AnimKit.SetPulsePlaying(pulseAG, true)
                elseif pulseAG then
                    pcall(pulseAG.Play, pulseAG)
                end
                return
            end
        end
        StopPulse()
        return
    end

    if type(hp) == "number" and type(mx) == "number" and mx > 0 and hp > 0 and (hp / mx) <= thr then
        gateHost:SetAlpha(1.0)
        gateHost:Show()
        pulseHost:SetAlpha(0.85)
        pulseHost:Show()
        if F.AnimKit and F.AnimKit.SetPulsePlaying then
            F.AnimKit.SetPulsePlaying(pulseAG, true)
        elseif pulseAG then
            pcall(pulseAG.Play, pulseAG)
        end
    else
        StopPulse()
    end
end

function mod:EvaluateNow()
    EvaluateTarget()
    return gateHost
end

function mod:GetLayers()
    return gateHost, pulseHost, pulseAG
end

function mod:OnEnable()
    if F.me and type(F.me.Paint) == "function" then
        paintHandle = F.me.Paint("unit", function(frame, _, unit)
            if unit == "target" then
                EnsureTargetPulse(frame)
                EvaluateTarget()
            end
        end)
    end
    if F.me and type(F.me.On) == "function" then
        styleHandle = F.me.On("StyleChanged", EvaluateTarget)
        unlockHandle = F.me.On("UnlockChanged", EvaluateTarget)
    end
    self:RegisterUnitEvent("UNIT_HEALTH", "target", EvaluateTarget)
    self:RegisterUnitEvent("UNIT_MAXHEALTH", "target", EvaluateTarget)
    self:RegisterEvent("PLAYER_TARGET_CHANGED", EvaluateTarget)
    EvaluateTarget()
end

function mod:OnDisable()
    StopPulse()
    local api = F.API()
    if api and type(api.Off) == "function" then
        if paintHandle then pcall(api.Off, paintHandle); paintHandle = nil end
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
