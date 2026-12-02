----------------------------------------------------------------------
--  kkowoUI_CoreHUD — CoreHUD/CoreHUD_Runtime.lua
--  数据实时刷新、EUI 原框体隐藏与安全点击层、生命周期与 /kk 选项面板
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local CH = F._CoreHUD
if not CH then return end

local ipairs, math_abs, math_floor, math_max, math_min, pairs, pcall, select, setmetatable, tostring, type =
    ipairs, math.abs, math.floor, math.max, math.min, pairs, pcall, select, setmetatable, tostring, type
local CreateFrame = CreateFrame
local GetTime = GetTime
local C_Timer = C_Timer
local InCombatLockdown = InCombatLockdown

local ST = F.StyleTokens
local M = F.Motion
local mod = CH.mod
local ResolveWingTextModes, SetHealthText, SetPowerText = CH.ResolveWingTextModes, CH.SetHealthText, CH.SetPowerText
local UnitExistsSafe = CH.UnitExistsSafe
local hiddenEUI, alphaGuardedEUI, euiHiddenByUs, euiWatchRemoved = CH.hiddenEUI, CH.alphaGuardedEUI, CH.euiHiddenByUs, CH.euiWatchRemoved
local GetBarRadius, ApplyWingStyle = CH.GetBarRadius, CH.ApplyWingStyle
local IsPlayerInCombatSafe = CH.IsPlayerInCombatSafe
local UpdatePrismState, UpdateIdleFade = CH.UpdatePrismState, CH.UpdateIdleFade
local UpdateUpperRightClassPower = CH.UpdateUpperRightClassPower
local BuildCoreHUD, BuildPetHUD, BuildTopTargetHUD, HidePetFeedMenu = CH.BuildCoreHUD, CH.BuildPetHUD, CH.BuildTopTargetHUD, CH.HidePetFeedMenu

----------------------------------------------------------------------
--  4) 数据刷新（核心棱镜双翼、宠物微舱、顶部目标、EUI 原框体残影）
----------------------------------------------------------------------
local function UpdateBarSparkVis(wing, cur, mx, doPulse)
    if not (wing and wing._spark) then return end
    local pCur = F.PlainNumber(cur, nil)
    local pMx = F.PlainNumber(mx, nil)
    if pCur and pMx and pMx > 0 then
        local frac = pCur / pMx
        local show = (frac > 0.01 and frac < 0.995)
        wing._spark:SetShown(show)
        if show and doPulse and wing._spark.Pulse then
            wing._spark:Pulse(1.0)
        end
    else
        wing._spark:SetShown(false)
    end
end

-- 零 GC 颜色缓存：仅在颜色/方向变化时重刷渐变，避免每次血蓝事件重复 SetGradient
local function ApplyCachedBarGradient(bar, r1, g1, b1, r2, g2, b2, alpha, reverse)
    if not bar then return end
    local a = alpha or 0.98
    local rev = reverse == true
    local c = bar._kkGradCache
    if c and c[1] == r1 and c[2] == g1 and c[3] == b1
        and c[4] == r2 and c[5] == g2 and c[6] == b2
        and c[7] == a and c[8] == rev then
        return
    end
    if not c then c = {}; bar._kkGradCache = c end
    c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8] = r1, g1, b1, r2, g2, b2, a, rev
    ST.ApplyBarGradient(bar, r1, g1, b1, r2, g2, b2, a, rev)
end

-- 统一主条赋值（fx_smoothMain 关闭时严格退回旧路径 SetMinMaxValues + 1 参 SetValue）
local function SetHUDMainBar(bar, val, mx, unit, instant, extraChanged)
    if not bar then return end
    if M.CancelBarArriveGlide then M.CancelBarArriveGlide(bar) end
    if not ST.IsFXEnabled("fx_smoothMain") then
        pcall(bar.SetMinMaxValues, bar, 0, mx)
        M.SetBarValue(bar, val, { fxKey = "fx_smoothMain" })
        return
    end
    local maxChanged = M.SetBarMinMax(bar, 0, mx)
    M.SetBarValue(bar, val, {
        fxKey = "fx_smoothMain",
        unit = unit,
        instant = instant == true,
        maxChanged = maxChanged or extraChanged == true,
    })
end

-- 大额受击与治疗柔光闪光（UNIT_COMBAT：绝不对机密数值做算术或比较）
local hitFlashCooldowns = setmetatable({}, { __mode = "k" })

local function HandleUnitCombatFlash(unit, action, flags, amount)
    if not (mod._active and ST.IsFXEnabled("fx_hitFlash")) then return end
    local act = F.PlainString(action, nil)
    if act ~= "WOUND" and act ~= "HEAL" then return end

    local holder, bar = nil, nil
    if unit == "player" then
        holder = CH.coreFrame and CH.coreFrame:IsShown() and CH.coreFrame._hpWing or nil
    elseif unit == "target" then
        holder = CH.topTargetFrame and CH.topTargetFrame:IsShown() and CH.topTargetFrame._hpBar or nil
    elseif unit == "pet" then
        holder = CH.petFrame and CH.petFrame:IsShown() and CH.petFrame._hpBar or nil
    end
    bar = holder and holder._bar or nil
    if not bar then return end

    local alphaMul = 1.0
    local plainAmt = (not F.IsSecret(amount)) and F.PlainNumber(amount, nil) or nil
    local rawMx = _G.UnitHealthMax and _G.UnitHealthMax(unit) or nil
    local plainMx = (not F.IsSecret(rawMx)) and F.PlainNumber(rawMx, nil) or nil

    if plainAmt and plainMx and plainMx > 0 then
        local ratio = plainAmt / plainMx
        local lightThresh = (act == "HEAL") and 0.04 or 0.03
        if ratio < lightThresh then
            return
        end
        if ratio < 0.10 then
            alphaMul = 0.72
        end
    else
        if (not F.IsSecret(flags)) and type(flags) == "string" then
            if not flags:find("CRITICAL", 1, true) then
                return
            end
        else
            local now = GetTime()
            local last = hitFlashCooldowns[bar] or -10
            if (now - last) < 0.35 then
                return
            end
            hitFlashCooldowns[bar] = now
            alphaMul = 0.5
        end
    end

    local h = F.PlainNumber(holder.GetHeight and holder:GetHeight(), nil)
        or F.PlainNumber(bar.GetHeight and bar:GetHeight(), 16) or 16
    M.TriggerBarHitFlash(bar, act, {
        alphaMul = alphaMul,
        radius = GetBarRadius(h),
        maskHost = holder,
        reverse = holder._reverse == true,
    })
end

local function UpdatePlayerHealth(instant)
    if CH.coreFrame and CH.coreFrame:IsShown() then
        local hp = _G.UnitHealth and _G.UnitHealth("player")
        if type(hp) == "nil" then hp = 0 end
        local mx = _G.UnitHealthMax and _G.UnitHealthMax("player")
        if type(mx) == "nil" then mx = 1 end
        SetHUDMainBar(CH.coreFrame._hpWing._bar, hp, mx, "player", instant)
        UpdateBarSparkVis(CH.coreFrame._hpWing, hp, mx, not instant)
        if CH.coreFrame._hpWing._trail then
            CH.coreFrame._hpWing._trail:SetEnabled(mod:GetDB().showTrail ~= false)
            CH.coreFrame._hpWing._trail:SetValue(hp, mx, instant)
        end
        if CH.coreFrame._hpWing._healPred then
            CH.coreFrame._hpWing._healPred:QueueUpdate("player", instant)
        end
        local hpMode = ResolveWingTextModes()
        SetHealthText(CH.coreFrame._hpText, "player", hpMode)
    end
    if CH.euiTrailPlayer then
        CH.euiTrailPlayer:SetEnabled(mod._active and mod:GetDB().enhanceEUIFrames ~= false and mod:GetDB().showTrail ~= false)
        CH.euiTrailPlayer:UpdateFromUnit("player", instant)
    end
end

-- 无限服蓝条 5 秒规则 + 2 秒回蓝节拍火花（0-OnUpdate、12.x 机密安全控制器）
local MANA_POWER_TYPE = (_G.Enum and _G.Enum.PowerType and _G.Enum.PowerType.Mana) or 0
local MANA_FSR_SEC = 5
local MANA_TICK_SEC = 2
local euiLegacySparkDetached = false

local mrState = {
    active = false,
    mode = "off",
    isMana = false,
    inWindow = false,
    regenSeen = false,
    sweepEnd = nil,
    evFrame = nil,
    timerAG = nil,
    timerAnim = nil,
    durObj = nil,
    fullCurve = nil,
    gateFrame = nil,
    clipFrame = nil,
    overlay = nil,
    spark = nil,
    ppWing = nil,
}
CH.manaRegenState = mrState

local function IsNoManaClass()
    if type(_G.UnitClass) ~= "function" then return false end
    local ok, _, cls = pcall(_G.UnitClass, "player")
    if ok and not F.IsSecret(cls) then
        return cls == "WARRIOR" or cls == "ROGUE"
    end
    return false
end

local function SpellCostsMana(spellID)
    if F.IsSecret(spellID) or type(spellID) == "nil" then return false end
    local getter = (_G.C_Spell and _G.C_Spell.GetSpellPowerCost) or _G.GetSpellPowerCost
    if type(getter) ~= "function" then return false end
    local ok, costs = pcall(getter, spellID)
    if not (ok and not F.IsSecret(costs) and type(costs) == "table") then return false end
    for i = 1, #costs do
        local c = costs[i]
        if type(c) == "table" and not F.IsSecret(c.type) and c.type == MANA_POWER_TYPE then
            local amt = c.cost
            if F.IsSecret(amt) then return true end
            if type(amt) == "number" and amt > 0 then return true end
        end
    end
    return false
end

local function IsPlainManaFull()
    if type(_G.UnitPower) ~= "function" or type(_G.UnitPowerMax) ~= "function" then
        return false, false
    end
    local okC, rawCur = pcall(_G.UnitPower, "player", MANA_POWER_TYPE)
    local okM, rawMx = pcall(_G.UnitPowerMax, "player", MANA_POWER_TYPE)
    if not (okC and okM) then return false, false end
    if F.IsSecret(rawCur) or F.IsSecret(rawMx) then
        return false, false
    end
    local cur = F.PlainNumber(rawCur, nil)
    local mx = F.PlainNumber(rawMx, nil)
    if cur ~= nil and mx ~= nil and mx > 0 then
        return (cur >= mx), true
    end
    return false, false
end

local function EnsureFullManaHideCurve()
    if mrState.fullCurve ~= nil then
        return mrState.fullCurve or nil
    end
    mrState.fullCurve = false
    local CU = _G.C_CurveUtil
    if CU and type(CU.CreateCurve) == "function" then
        local okC, curve = pcall(CU.CreateCurve)
        if okC and curve then
            local stepType = _G.Enum and _G.Enum.LuaCurveType and _G.Enum.LuaCurveType.Step
            if stepType ~= nil and type(curve.SetType) == "function" then
                pcall(curve.SetType, curve, stepType)
            end
            if type(curve.AddPoint) == "function" then
                pcall(curve.AddPoint, curve, 0, 1)
                pcall(curve.AddPoint, curve, 0.999, 0)
                pcall(curve.AddPoint, curve, 1, 0)
            end
            mrState.fullCurve = curve
            return curve
        end
    end
    return nil
end

local function ManaRegenIdle()
    if mrState.timerAG and mrState.timerAG.Stop then
        pcall(mrState.timerAG.Stop, mrState.timerAG)
    end
    mrState.sweepEnd = nil
    mrState.inWindow = false
    mrState.regenSeen = false
    if mrState.overlay then
        mrState.overlay:Hide()
    end
end

local function UpdateManaRegenFullGate()
    local gate = mrState.gateFrame
    local isFull, isPlain = IsPlainManaFull()
    if isPlain then
        if gate then pcall(gate.SetAlpha, gate, 1) end
        if isFull then
            ManaRegenIdle()
            return true
        end
        return false
    end
    if gate then
        local curve = EnsureFullManaHideCurve()
        if curve and type(_G.UnitPowerPercent) == "function" then
            local okP, alpha = pcall(_G.UnitPowerPercent, "player", MANA_POWER_TYPE, false, curve)
            if okP and type(alpha) ~= "nil" then
                pcall(gate.SetAlpha, gate, alpha)
            else
                pcall(gate.SetAlpha, gate, 1)
            end
        else
            pcall(gate.SetAlpha, gate, 1)
        end
    end
    return false
end

local function ApplyManaRegenSparkTint()
    local sp = mrState.spark
    if not sp then return end
    if mrState.inWindow then
        sp:SetVertexColor(0.78, 0.92, 1.00, 0.85)
    else
        sp:SetVertexColor(0.55, 0.98, 1.00, 0.95)
    end
end

local function ArmManaRegenOverlay()
    local ov = mrState.overlay
    local wing = mrState.ppWing
    if not (ov and wing and wing._bar) then return end
    local wantDraw = mrState.active and mrState.isMana and mrState.sweepEnd ~= nil
        and (mrState.inWindow or mrState.mode == "ticks")
        and wing:IsVisible()
        and not M.IsUnlockQuiet()
    if not wantDraw then
        ov:Hide()
        return
    end
    ApplyManaRegenSparkTint()
    ov:Show()
    local imm = _G.Enum and _G.Enum.StatusBarInterpolation and _G.Enum.StatusBarInterpolation.Immediate or nil
    local elapsedDir = _G.Enum and _G.Enum.StatusBarTimerDirection and _G.Enum.StatusBarTimerDirection.ElapsedTime or nil
    if mrState.durObj and type(ov.SetTimerDuration) == "function" then
        pcall(ov.SetTimerDuration, ov, mrState.durObj, imm, elapsedDir)
    end
end

local function StartManaRegenSweep(len, startAt)
    if not (mrState.active and mrState.isMana) then return end
    if UpdateManaRegenFullGate() then return end
    local now = GetTime()
    local s = startAt
    if not s or (s + len) <= now then s = now end
    mrState.sweepEnd = s + len

    if not mrState.durObj and _G.C_DurationUtil and type(_G.C_DurationUtil.CreateDuration) == "function" then
        local okD, d = pcall(_G.C_DurationUtil.CreateDuration)
        if okD and d then mrState.durObj = d end
    end
    if mrState.durObj then
        if type(mrState.durObj.SetTimeFromStart) == "function" then
            pcall(mrState.durObj.SetTimeFromStart, mrState.durObj, s, len)
        elseif type(mrState.durObj.SetTimeSpan) == "function" then
            pcall(mrState.durObj.SetTimeSpan, mrState.durObj, s, s + len)
        end
    end

    ArmManaRegenOverlay()
    if mrState.timerAG and mrState.timerAnim then
        pcall(mrState.timerAG.Stop, mrState.timerAG)
        pcall(mrState.timerAnim.SetDuration, mrState.timerAnim, math_max(0.05, mrState.sweepEnd - now))
        pcall(mrState.timerAG.Play, mrState.timerAG)
    end
end

local function EnsureManaRegenController(ppWing)
    if not (ppWing and ppWing._bar) then return false end
    if not mrState.evFrame then
        local ev = CreateFrame("Frame")
        local ag = ev:CreateAnimationGroup()
        local anim = ag:CreateAnimation("Animation")
        ag:SetScript("OnFinished", function()
            if not (mrState.active and mrState.isMana) then
                ManaRegenIdle()
                return
            end
            if UpdateManaRegenFullGate() then return end
            if mrState.mode == "ticks" and (mrState.inWindow or mrState.regenSeen) then
                mrState.inWindow = false
                mrState.regenSeen = false
                StartManaRegenSweep(MANA_TICK_SEC, mrState.sweepEnd)
            else
                ManaRegenIdle()
            end
        end)
        ev:SetScript("OnEvent", function(_, event, _, arg2, arg3)
            if not mrState.active then return end
            if event == "UNIT_SPELLCAST_SUCCEEDED" then
                if SpellCostsMana(arg3) then
                    mrState.inWindow = true
                    mrState.regenSeen = false
                    StartManaRegenSweep(MANA_FSR_SEC)
                end
            elseif event == "UNIT_POWER_UPDATE" then
                if not F.IsSecret(arg2) and arg2 == "MANA" then
                    if UpdateManaRegenFullGate() then return end
                    if mrState.mode == "ticks" and mrState.isMana and not mrState.inWindow then
                        if mrState.sweepEnd then
                            mrState.regenSeen = true
                        else
                            StartManaRegenSweep(MANA_TICK_SEC)
                        end
                    end
                end
            end
        end)
        mrState.evFrame = ev
        mrState.timerAG = ag
        mrState.timerAnim = anim
    end

    if mrState.ppWing ~= ppWing or not mrState.overlay then
        local bar = ppWing._bar
        local barLvl = F.PlainNumber(bar.GetFrameLevel and bar:GetFrameLevel(), 12) or 12

        local gate = CreateFrame("Frame", nil, ppWing)
        gate:SetAllPoints(bar)
        gate:SetFrameLevel(barLvl + 2)
        gate:EnableMouse(false)

        local clip = CreateFrame("Frame", nil, gate)
        clip:SetPoint("TOPLEFT", gate, "TOPLEFT", 1, -1)
        clip:SetPoint("BOTTOMRIGHT", gate, "BOTTOMRIGHT", -1, 1)
        clip:SetClipsChildren(true)
        clip:EnableMouse(false)

        local ov = CreateFrame("StatusBar", nil, clip)
        ov:SetPoint("TOPLEFT", clip, "TOPLEFT", 2, 0)
        ov:SetPoint("BOTTOMRIGHT", clip, "BOTTOMRIGHT", -2, 0)
        ov:SetStatusBarTexture(ST.TEX.FLAT)
        local ovFill = ov:GetStatusBarTexture()
        if ovFill then ovFill:SetAlpha(0) end
        ov:SetMinMaxValues(0, 1)
        ov:SetValue(0)
        ov:EnableMouse(false)
        if M.DisablePixelSnap then
            M.DisablePixelSnap(ov)
            if ovFill then M.DisablePixelSnap(ovFill) end
        end
        ov:Hide()

        local sp = ov:CreateTexture(nil, "OVERLAY", nil, 3)
        sp:SetTexture(ST.TEX.SPARK_SOFT or "Interface\\AddOns\\EllesmereUI\\media\\cast_spark.tga")
        sp:SetBlendMode("ADD")
        sp:SetWidth(5)
        if ovFill then
            sp:SetPoint("TOP", ovFill, "TOPRIGHT", 0, -1)
            sp:SetPoint("BOTTOM", ovFill, "BOTTOMRIGHT", 0, 1)
        else
            sp:SetPoint("TOP", ov, "TOPLEFT", 0, -1)
            sp:SetPoint("BOTTOM", ov, "BOTTOMLEFT", 0, 1)
        end
        if M.DisablePixelSnap then M.DisablePixelSnap(sp) end

        ppWing._manaRegenGate = gate
        ppWing._manaRegenClip = clip
        ppWing._manaRegenOverlay = ov
        ppWing._manaRegenSparkTex = sp

        local h = F.PlainNumber(ppWing.GetHeight and ppWing:GetHeight(), 18) or 18
        local rad = math_max(2, GetBarRadius(h) - 2)
        if rad > 0 then
            ST.MaskTexture(ppWing, sp, rad)
        end

        mrState.ppWing = ppWing
        mrState.gateFrame = gate
        mrState.clipFrame = clip
        mrState.overlay = ov
        mrState.spark = sp
    end
    return true
end

local function SyncManaRegenSpark(forcePowerType)
    if not euiLegacySparkDetached then
        local EUI = _G.EllesmereUI
        local MRS = EUI and EUI.ManaRegenSpark
        if MRS and type(MRS.Detach) == "function" then
            pcall(MRS.Detach, "kkowo_corehud")
            euiLegacySparkDetached = true
        end
    end

    local db = mod:GetDB()
    local mode = db.manaRegenSpark or "ticks"
    local ppWing = CH.coreFrame and CH.coreFrame._ppWing or nil
    local pType = forcePowerType
    if pType == nil then
        pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), 0) or 0
    end
    local want = mod._active == true and db.showCoreHUD ~= false and mode ~= "off"
        and ppWing ~= nil and (not IsNoManaClass())

    mrState.mode = want and mode or "off"
    mrState.isMana = (pType == MANA_POWER_TYPE)

    if want then
        EnsureManaRegenController(ppWing)
        mrState.active = true
        if mrState.evFrame then
            pcall(mrState.evFrame.RegisterUnitEvent, mrState.evFrame, "UNIT_SPELLCAST_SUCCEEDED", "player")
            pcall(mrState.evFrame.RegisterUnitEvent, mrState.evFrame, "UNIT_POWER_UPDATE", "player")
        end
        if not mrState.isMana then
            ManaRegenIdle()
        else
            if not UpdateManaRegenFullGate() then
                ArmManaRegenOverlay()
            end
        end
    else
        mrState.active = false
        ManaRegenIdle()
        if mrState.evFrame then
            pcall(mrState.evFrame.UnregisterAllEvents, mrState.evFrame)
        end
    end
end

local function UpdatePlayerPower(instant)
    if not (CH.coreFrame and CH.coreFrame:IsShown()) then return end
    local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), 0) or 0
    local cur = _G.UnitPower and _G.UnitPower("player", pType)
    if type(cur) == "nil" then cur = 0 end
    local mx = _G.UnitPowerMax and _G.UnitPowerMax("player", pType)
    if type(mx) == "nil" then mx = 1 end
    local bar = CH.coreFrame._ppWing._bar
    local ptChanged = (bar._kkLastPowerType ~= nil and bar._kkLastPowerType ~= pType)
    bar._kkLastPowerType = pType
    SetHUDMainBar(bar, cur, mx, "player", instant, ptChanged)
    UpdateBarSparkVis(CH.coreFrame._ppWing, cur, mx, not instant)
    if CH.coreFrame._ppWing._trail then
        CH.coreFrame._ppWing._trail:SetEnabled(mod:GetDB().showTrail ~= false)
        CH.coreFrame._ppWing._trail:SetValue(cur, mx, instant or ptChanged)
    end
    if mrState.active then
        local isNowMana = (pType == MANA_POWER_TYPE)
        if mrState.isMana ~= isNowMana then
            mrState.isMana = isNowMana
            if not isNowMana then
                ManaRegenIdle()
            else
                if not UpdateManaRegenFullGate() then
                    ArmManaRegenOverlay()
                end
            end
        elseif isNowMana then
            UpdateManaRegenFullGate()
        end
    end
    local r1, g1, b1, r2, g2, b2 = ST.GetPowerGradient(pType)
    ApplyCachedBarGradient(bar, r1, g1, b1, r2, g2, b2, 0.98, false)
    if ptChanged and CH.coreFrame._ppWing._bg then
        local bgA = (r1 + g1 + b1 < 0.25) and 0.36 or 0.44
        CH.coreFrame._ppWing._bg:SetVertexColor(r1 * 0.16 + 0.055, g1 * 0.16 + 0.055, b1 * 0.16 + 0.075, bgA)
    end
    local _, ppMode = ResolveWingTextModes()
    SetPowerText(CH.coreFrame._ppText, "player", pType, ppMode)
end

local function UpdatePetHUD(instant)
    if not CH.petFrame then return end
    local db = mod:GetDB()
    local exists = UnitExistsSafe("pet")
    if not (mod._active and db.showPetFrame ~= false and exists) then
        HidePetFeedMenu()
        CH.petFrame._kkOutOfRange = false
        if F.Theme and F.Theme.StopFade then F.Theme.StopFade(CH.petFrame, CH.lastIdleAlpha or 1) end
        CH.petFrame:Hide()
        return
    end
    local wasShown = CH.petFrame:IsShown()
    CH.petFrame:Show()
    if not wasShown then
        if CH.lastIdleAlpha then CH.petFrame:SetAlpha(CH.lastIdleAlpha) end
        if CH.SyncClickLayers then CH.SyncClickLayers() end
    end
    local snap = instant == true or (not wasShown)
    local hp = _G.UnitHealth and _G.UnitHealth("pet")
    if type(hp) == "nil" then hp = 0 end
    local mx = _G.UnitHealthMax and _G.UnitHealthMax("pet")
    if type(mx) == "nil" then mx = 1 end
    local hpBar = CH.petFrame._hpBar._bar
    SetHUDMainBar(hpBar, hp, mx, "pet", snap)
    if CH.petFrame._hpBar._trail then
        CH.petFrame._hpBar._trail:SetEnabled(db.showTrail ~= false)
        CH.petFrame._hpBar._trail:SetValue(hp, mx, snap)
    end
    local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
    ApplyCachedBarGradient(hpBar, r1, g1, b1, r2, g2, b2, 0.98, false)

    local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("pet"), 2) or 2
    local pCur = _G.UnitPower and _G.UnitPower("pet", pType)
    if type(pCur) == "nil" then pCur = 0 end
    local pMx = _G.UnitPowerMax and _G.UnitPowerMax("pet", pType)
    if type(pMx) == "nil" then pMx = 1 end
    local ppBar = CH.petFrame._ppBar._bar
    local ptChanged = (ppBar._kkLastPowerType ~= nil and ppBar._kkLastPowerType ~= pType)
    ppBar._kkLastPowerType = pType
    SetHUDMainBar(ppBar, pCur, pMx, "pet", snap, ptChanged)
    local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pType)
    ApplyCachedBarGradient(ppBar, pr1, pg1, pb1, pr2, pg2, pb2, 0.98, false)

    local petName = _G.UnitName and _G.UnitName("pet")
    if type(petName) ~= "nil" then
        pcall(CH.petFrame._nameText.SetText, CH.petFrame._nameText, petName)
    else
        CH.petFrame._nameText:SetText("宠物")
    end
    SetHealthText(CH.petFrame._hpText, "pet", true)

    -- 猎人左侧齐平快乐度方槽（非猎人隐藏，零空白）
    local ib = CH.petFrame._iconBox
    if ib and CH.petFrame._isHunter then
        local happy = _G.C_PetInfo and _G.C_PetInfo.GetPetHappiness and F.PlainNumber(_G.C_PetInfo.GetPetHappiness(), nil)
            or (_G.GetPetHappiness and F.PlainNumber(_G.GetPetHappiness(), nil))
        if happy == 3 then
            ib._tex:SetTexture(F.MEDIA .. "Icons\\PetHappy.tga")
            ib._tex:SetTexCoord(0, 1, 0, 1)
        elseif happy == 2 then
            ib._tex:SetTexture(F.MEDIA .. "Icons\\PetNeutral.tga")
            ib._tex:SetTexCoord(0, 1, 0, 1)
        elseif happy == 1 then
            ib._tex:SetTexture(F.MEDIA .. "Icons\\PetMad.tga")
            ib._tex:SetTexCoord(0, 1, 0, 1)
        elseif _G.SetPortraitTexture then
            pcall(_G.SetPortraitTexture, ib._tex, "pet")
            ST.NotifyTextureChanged(ib._tex)
            ib._tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        if ib._unhappyGlow then
            local wantPulse = (happy == 1) and (db.petUnhappyPulse ~= false) and (not M.IsUnlockQuiet())
            if wantPulse then
                ib._unhappyGlow:Show()
                if ib._unhappyAG and not ib._unhappyAG:IsPlaying() then ib._unhappyAG:Play() end
                ST.ApplyRoundedBorder(ib, 4, 0.98, 0.54, 0.22, 0.96, 4)
            else
                if ib._unhappyAG and ib._unhappyAG:IsPlaying() then ib._unhappyAG:Stop() end
                ib._unhappyGlow:Hide()
                local over = false
                if ib.IsMouseOver then
                    local okOver, isOver = pcall(ib.IsMouseOver, ib)
                    if okOver and not F.IsSecret(isOver) and isOver == true then over = true end
                end
                if not over then
                    ST.ApplyRoundedBorder(ib, 4, 0.16, 0.18, 0.24, 0.88, 4)
                end
            end
        end
    end
end
CH.UpdatePetHUD = UpdatePetHUD

-- 敌对阵营玩家显示红名（与怪物区分）；其余单位保持传入的默认文字色
CH.UnitNameColor = function(unit, r, g, b)
    local npMod = F.Modules.Get("nameplateMotion")
    if npMod and npMod:GetDB().redHostilePlayers == false then return r, g, b, 1 end
    local okP, isP = pcall(_G.UnitIsPlayer, unit)
    if okP and not F.IsSecret(isP) and isP == true and _G.UnitIsFriend then
        local okF, isFriend = pcall(_G.UnitIsFriend, "player", unit)
        if okF and not F.IsSecret(isFriend) and isFriend == false then
            local h = ST.COLORS.hostile
            return h[1], h[2], h[3], 1
        end
    end
    return r, g, b, 1
end

local function UpdateTargetOfTarget(instant)
    if not (CH.topTargetFrame and CH.topTargetFrame._totBar) then return end
    local tot = CH.topTargetFrame._totBar
    if not UnitExistsSafe("targettarget") then
        local wasTargetingMe = tot._targetingMe == true
        tot._targetingMe = false
        tot._lastLockMe = nil
        tot._nameText:SetText("")
        tot:Hide()
        if wasTargetingMe and CH.UpdateThreatAndManaGlow then
            CH.UpdateThreatAndManaGlow()
        end
        return
    end
    local wasShown = tot:IsShown()
    tot:Show()
    local hp = _G.UnitHealth and _G.UnitHealth("targettarget")
    if type(hp) == "nil" then hp = 0 end
    local mx = _G.UnitHealthMax and _G.UnitHealthMax("targettarget")
    if type(mx) == "nil" then mx = 1 end
    SetHUDMainBar(tot._bar, hp, mx, "targettarget", instant == true or (not wasShown))
    local r1, g1, b1, r2, g2, b2 = ST.GetUnitGradient("targettarget")
    ApplyCachedBarGradient(tot._bar, r1, g1, b1, r2, g2, b2, 0.98, false)
    local rawName = _G.UnitName and _G.UnitName("targettarget")
    local nm = F.PlainString(rawName, nil)
    if nm then
        tot._nameText:SetText(nm)
    elseif type(rawName) ~= "nil" then
        pcall(tot._nameText.SetText, tot._nameText, rawName)
    else
        tot._nameText:SetText("")
    end
    tot._nameText:SetTextColor(0.98, 0.99, 1.00, 1)

    local db = mod:GetDB()
    local targetingMe = false
    if db.totLockHighlight ~= false and _G.UnitIsUnit and _G.UnitCanAttack then
        local okU, isMe = pcall(_G.UnitIsUnit, "targettarget", "player")
        local okA, canAtk = pcall(_G.UnitCanAttack, "player", "target")
        if okU and not F.IsSecret(isMe) and isMe == true
            and okA and not F.IsSecret(canAtk) and canAtk == true then
            targetingMe = true
        end
    end
    tot._targetingMe = targetingMe
    if tot._lastLockMe ~= targetingMe then
        tot._lastLockMe = targetingMe
        local rad = GetBarRadius(F.PlainNumber(tot:GetHeight(), 16) or 16)
        if targetingMe then
            ST.ApplyRoundedBorder(tot, rad, 1.00, 0.28, 0.30, 0.98, 6)
            if tot._arrow then tot._arrow:SetVertexColor(1.00, 0.42, 0.38, 1) end
        else
            ST.ApplyRoundedBorder(tot, rad, 0.20, 0.23, 0.30, 0.90, 6)
            if tot._arrow then tot._arrow:SetVertexColor(0.96, 0.98, 1.00, 0.94) end
        end
    end
    if CH.UpdateThreatAndManaGlow then
        CH.UpdateThreatAndManaGlow()
    end
end
CH.UpdateTargetOfTarget = UpdateTargetOfTarget

local function SyncTargetChassisHeight(f, showPP)
    if not (f and f._chassis) then return end
    local wantH = showPP and f._kkFullH or f._kkNoPpH
    if wantH and f._kkCurH ~= wantH then
        f._kkCurH = wantH
        f._chassis:SetHeight(wantH)
        f:SetHeight(wantH)
    end
end

-- 目标条拆成三条刷新路径：
--   · 身份（名字/分类/边框/渐变/目标的目标/光环/姓名板）只在换目标、最大值变化、阵营变化等低频事件刷新；
--   · 血量路径只动血条/残影/火花/治疗预估/数值文字；
--   · 资源路径只动资源条与底盘高度。
-- 高频 UNIT_HEALTH / UNIT_POWER_FREQUENT 只走后两者，不再每跳重拼名字、重算 ToT 与姓名板。
local function IsTopTargetLive()
    local f = CH.topTargetFrame
    if not (f and mod._active and f:IsShown()) then return false end
    return UnitExistsSafe("target")
end

local function RefreshTopTargetHealth(instant, isTargetSwitch)
    local f = CH.topTargetFrame
    local db = mod:GetDB()
    local hp = _G.UnitHealth and _G.UnitHealth("target")
    if type(hp) == "nil" then hp = 0 end
    local mx = _G.UnitHealthMax and _G.UnitHealthMax("target")
    if type(mx) == "nil" then mx = 1 end
    local hpBar = f._hpBar._bar
    local trail = f._hpBar._trail
    if trail and isTargetSwitch ~= nil then
        trail:SetEnabled(db.showTrail ~= false)
    end
    local didArrive = isTargetSwitch == true
        and M.PlayBarArriveGlide(hpBar, hp, mx, trail, { unit = "target" })
    if not didArrive then
        SetHUDMainBar(hpBar, hp, mx, "target", instant)
        if trail then
            trail:SetValue(hp, mx, instant)
        end
    end
    UpdateBarSparkVis(f._hpBar, hp, mx, not instant)
    if f._hpBar._healPred then
        f._hpBar._healPred:QueueUpdate("target", instant)
    end
    -- 全内嵌单块排布：右独立血量数值 + 百分比（12.1 机密值安全）
    SetHealthText(f._hpText, "target", "num")
    if f._hpPctText then
        SetHealthText(f._hpPctText, "target", "pct")
    end
end

local function RefreshTopTargetPower(instant)
    local f = CH.topTargetFrame
    local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("target"), 0) or 0
    local pCur = _G.UnitPower and _G.UnitPower("target", pType)
    if type(pCur) == "nil" then pCur = 0 end
    local pMx = _G.UnitPowerMax and _G.UnitPowerMax("target", pType)
    if type(pMx) == "nil" then pMx = 1 end
    local plainPMx = F.PlainNumber(pMx, nil)
    local ppHolder = f._ppBar
    local showPP = (plainPMx == nil) or (plainPMx > 0)
    if ppHolder:IsShown() ~= showPP then
        ppHolder:SetShown(showPP)
    end
    SyncTargetChassisHeight(f, showPP)
    if showPP then
        local ppBar = ppHolder._bar
        local ptChanged = (ppBar._kkLastPowerType ~= nil and ppBar._kkLastPowerType ~= pType)
        ppBar._kkLastPowerType = pType
        SetHUDMainBar(ppBar, pCur, pMx, "target", instant, ptChanged)
        if ppBar._kkGradPType ~= pType then
            ppBar._kkGradPType = pType
            local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pType)
            ApplyCachedBarGradient(ppBar, pr1, pg1, pb1, pr2, pg2, pb2, 0.98, false)
        end
    end
end

local function RefreshTopTargetIdentity()
    local f = CH.topTargetFrame
    if CH.UpdateTargetChassisBorder then
        CH.UpdateTargetChassisBorder("target")
    end
    local r1, g1, b1, r2, g2, b2 = ST.GetUnitGradient("target")
    ApplyCachedBarGradient(f._hpBar._bar, r1, g1, b1, r2, g2, b2, 0.98, false)
    if f._ppBar and f._ppBar._bar then
        -- 换目标后资源渐变强制重算一次（下一次资源路径会重新着色）
        f._ppBar._bar._kkGradPType = nil
    end

    -- 左「等级(难度色) · 分类徽章 · 名字」
    CH.ApplyTargetIdentity(f, "target")
end

-- 目标的目标没有自己的单位事件：血量随目标高频事件做 0.25s 节流的轻量刷新（只动血条）
local totHealthNextAt = 0
local function RefreshTargetOfTargetHealthThrottled()
    local tot = CH.topTargetFrame and CH.topTargetFrame._totBar
    if not (tot and tot:IsShown()) then return end
    local now = GetTime()
    if now < totHealthNextAt then return end
    totHealthNextAt = now + 0.25
    if not UnitExistsSafe("targettarget") then return end
    local hp = _G.UnitHealth and _G.UnitHealth("targettarget")
    if type(hp) == "nil" then hp = 0 end
    local mx = _G.UnitHealthMax and _G.UnitHealthMax("targettarget")
    if type(mx) == "nil" then mx = 1 end
    SetHUDMainBar(tot._bar, hp, mx, "targettarget", false)
end

local function UpdateTopTargetHUD(instant, isTargetSwitch)
    if CH.topTargetFrame then
        local db = mod:GetDB()
        local exists = UnitExistsSafe("target")
        local showBar = db.enableTopTarget ~= false
        if CH.GetTargetBarVisible then showBar = CH.GetTargetBarVisible("target") == true end
        if not (mod._active and showBar and exists) then
            if M.CancelBarArriveGlide and CH.topTargetFrame._hpBar and CH.topTargetFrame._hpBar._bar then
                M.CancelBarArriveGlide(CH.topTargetFrame._hpBar._bar)
            end
            local tot = CH.topTargetFrame._totBar
            if tot then
                tot._targetingMe = false
                tot._lastLockMe = nil
                if tot._nameText then tot._nameText:SetText("") end
                tot:Hide()
            end
            CH.topTargetFrame._kkOutOfRange = false
            if F.Theme and F.Theme.StopFade then F.Theme.StopFade(CH.topTargetFrame, 1) end
            CH.topTargetFrame:Hide()
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        else
            local wasShown = CH.topTargetFrame:IsShown()
            if isTargetSwitch == true then
                CH.topTargetFrame:Show()
            elseif instant and not wasShown then
                CH.topTargetFrame:SetAlpha(0)
                CH.topTargetFrame:Show()
                F.Theme.FadeTo(CH.topTargetFrame, 1.0, 0.10, false)
            else
                CH.topTargetFrame:Show()
            end
            RefreshTopTargetIdentity()
            RefreshTopTargetHealth(instant, isTargetSwitch == true)
            RefreshTopTargetPower(instant)
            UpdateTargetOfTarget(instant)
        end
        if instant and CH.SyncTargetAuras then
            CH.SyncTargetAuras()
        end
    end

    if CH.SyncTargetPlateVisibility then
        local hidePlate = mod._active and UnitExistsSafe("target") and CH.GetTargetBarVisible and CH.GetTargetBarVisible("target")
            and CH.IsTargetPlateHidden and CH.IsTargetPlateHidden("target")
        CH.SyncTargetPlateVisibility("target", hidePlate == true)
    end

    if CH.euiTrailTarget then
        CH.euiTrailTarget:SetEnabled(mod._active and mod:GetDB().enhanceEUIFrames ~= false and mod:GetDB().showTrail ~= false)
        CH.euiTrailTarget:UpdateFromUnit("target", instant)
        if instant and mod._active and mod:GetDB().enhanceEUIFrames ~= false then
            local tf = _G.EllesmereUIUnitFrames_Target
            local curA = tf and tf.GetAlpha and F.PlainNumber(tf:GetAlpha(), nil) or nil
            if tf and tf:IsShown() and not hiddenEUI.target and not tf._euiVisDriver
                and curA and curA >= 0.99 then
                tf:SetAlpha(0.15)
                F.Theme.FadeTo(tf, 1.0, 0.10, false)
            end
        end
    end
end

-- 高频血量事件：目标条可见时只走血量路径；不可见/刚失去目标时回退完整刷新处理显隐
local function UpdateTopTargetHealthTick()
    if not IsTopTargetLive() then
        UpdateTopTargetHUD(false)
        return
    end
    RefreshTopTargetHealth(false, nil)
    RefreshTargetOfTargetHealthThrottled()
    if CH.euiTrailTarget then
        CH.euiTrailTarget:UpdateFromUnit("target", false)
    end
end

-- 高频资源事件：只动资源条；目标条不可见时无事可做（显隐由血量/换目标路径负责）
local function UpdateTopTargetPowerTick()
    if not IsTopTargetLive() then return end
    RefreshTopTargetPower(false)
    RefreshTargetOfTargetHealthThrottled()
end
CH.UpdateTopTargetHealthTick = UpdateTopTargetHealthTick
CH.UpdateTopTargetPowerTick = UpdateTopTargetPowerTick
CH.UpdateTopTargetHUD = UpdateTopTargetHUD

----------------------------------------------------------------------
--  5) EUI 原生单位框体残影挂钩与可选联动隐藏（战斗安全、可还原）
----------------------------------------------------------------------
local SyncHiddenEUIFrames
local InstallEUIUnlockSuppression

local euiOrigSmoothing = setmetatable({}, { __mode = "k" })
local NIL_SMOOTH_SENTINEL = {}

local function SyncEUISmoothing()
    local want = mod._active == true and ST.IsFXEnabled("fx_smoothMain")
    local interp = _G.Enum and _G.Enum.StatusBarInterpolation and _G.Enum.StatusBarInterpolation.ExponentialEaseOut or nil
    local frames = { _G.EllesmereUIUnitFrames_Player, _G.EllesmereUIUnitFrames_Target }
    for fi = 1, 2 do
        local uf = frames[fi]
        if uf then
            local elems = { uf.Health, uf.Power }
            for ei = 1, 2 do
                local elem = elems[ei]
                if elem then
                    if want and interp ~= nil then
                        if euiOrigSmoothing[elem] == nil then
                            euiOrigSmoothing[elem] = (elem.smoothing == nil) and NIL_SMOOTH_SENTINEL or elem.smoothing
                        end
                        elem.smoothing = interp
                    elseif euiOrigSmoothing[elem] ~= nil then
                        local orig = euiOrigSmoothing[elem]
                        if orig == NIL_SMOOTH_SENTINEL then
                            elem.smoothing = nil
                        else
                            elem.smoothing = orig
                        end
                        euiOrigSmoothing[elem] = nil
                    end
                end
            end
        end
    end
end

local function AttachEUITrails()
    local pf = _G.EllesmereUIUnitFrames_Player
    if pf and pf.Health and not CH.euiTrailPlayer then
        CH.euiTrailPlayer = M.AttachHealthTrail(pf.Health, {
            delay = mod:GetDB().trailDelay or 0.16,
            color = ST.COLORS.trail,
        })
    end
    local tf = _G.EllesmereUIUnitFrames_Target
    if tf and tf.Health and not CH.euiTrailTarget then
        CH.euiTrailTarget = M.AttachHealthTrail(tf.Health, {
            delay = mod:GetDB().trailDelay or 0.16,
            color = ST.COLORS.trail,
        })
    end
    SyncEUISmoothing()
    if not CH.euiHooksDone and type(_G._EUF_ReloadFrames) == "function" then
        CH.euiHooksDone = true
        _G.hooksecurefunc("_EUF_ReloadFrames", function()
            if mod._active then
                C_Timer.After(0.1, function()
                    if mod._active then
                        if CH.euiTrailPlayer then CH.euiTrailPlayer:SyncAnchor() end
                        if CH.euiTrailTarget then CH.euiTrailTarget:SyncAnchor() end
                        SyncEUISmoothing()
                        SyncHiddenEUIFrames()
                        InstallEUIUnlockSuppression()
                    end
                end)
            end
        end)
    end
    InstallEUIUnlockSuppression()
end

local EUI_UF_GLOBALS = {
    player       = "EllesmereUIUnitFrames_Player",
    pet          = "EllesmereUIUnitFrames_Pet",
    target       = "EllesmereUIUnitFrames_Target",
    targettarget = "EllesmereUIUnitFrames_TargetTarget",
}

local function GetEUIUnitFrame(key)
    local gName = EUI_UF_GLOBALS[key]
    local fr = gName and _G[gName] or nil
    if not fr then
        local EUI = _G.EllesmereUI
        local ns = EUI and EUI._ModuleNS and EUI._ModuleNS.EllesmereUIUnitFrames
        fr = ns and ns.frames and ns.frames[key] or nil
    end
    return fr
end

local function EnsureEUIAlphaGuard(fr, key)
    if not (fr and not alphaGuardedEUI[fr]) then return end
    alphaGuardedEUI[fr] = key
    local function ClampZero(self)
        if not CH.alphaGuardBusy and hiddenEUI[key] then
            CH.alphaGuardBusy = true
            pcall(self.SetAlpha, self, 0)
            CH.alphaGuardBusy = false
        end
    end
    if fr.SetAlpha then
        _G.hooksecurefunc(fr, "SetAlpha", function(self, a)
            if not CH.alphaGuardBusy and hiddenEUI[key] and F.PlainNumber(a, 1) ~= 0 then
                ClampZero(self)
            end
        end)
    end
    if fr.SetAlphaFromBoolean then
        _G.hooksecurefunc(fr, "SetAlphaFromBoolean", ClampZero)
    end
    if fr.HookScript then
        fr:HookScript("OnShow", ClampZero)
    end
    if fr.Show then
        _G.hooksecurefunc(fr, "Show", ClampZero)
    end
end

local EUI_UNLOCK_SUPPRESS_KEYS = {
    player = true, pet = true, target = true, targettarget = true,
    target_castbar = true,
    XPBar = true, RepBar = true, ERB_ClassResource = true,
}

local function IsEUIUnitReplacedByKkowo(key)
    local db = mod:GetDB()
    if db.suppressExtraUnlockFrames == false then return false end
    if not (mod._active and db.keepOriginalEUI ~= true) then return false end
    if key == "player" then return db.showCoreHUD ~= false end
    if key == "pet" then return db.showPetFrame ~= false end
    if key == "target" or key == "targettarget" or key == "target_castbar" then return db.enableTopTarget ~= false end
    if key == "XPBar" or key == "RepBar" then
        local xp = F.Modules and F.Modules.Get and F.Modules.Get("xpBar")
        return (xp and xp._active == true) and true or false
    end
    if key == "ERB_ClassResource" then
        return (db.showClassPower ~= false) and (db.showUpperClassPower ~= false)
    end
    return false
end

local function IsInactiveEUIPlaceholder(key)
    local db = mod:GetDB()
    if db.suppressExtraUnlockFrames == false or db.keepOriginalEUI == true then return false end
    if type(key) ~= "string" then return false end
    if key == "boss" then
        local EUI = _G.EllesmereUI
        local ns = EUI and EUI._ModuleNS and EUI._ModuleNS.EllesmereUIUnitFrames
        local prof = ns and ns.db and ns.db.profile
        if prof and type(prof.boss) == "table" and prof.boss.enabled == false then
            return true
        end
    end
    if key:sub(1, 4) == "CDM_" then
        local barKey = key:sub(5)
        local EUI = _G.EllesmereUI
        local cdmNS = EUI and EUI._ModuleNS and EUI._ModuleNS.EllesmereUICooldownManager
        local barDataByKey = cdmNS and (cdmNS.barDataByKey or (cdmNS._internals and cdmNS._internals.barDataByKey))
        local bd = type(barDataByKey) == "table" and barDataByKey[barKey] or nil
        if type(bd) == "table" and bd.enabled == false then
            return true
        end
    end
    return false
end

InstallEUIUnlockSuppression = function()
    local EUI = _G.EllesmereUI
    local elems = EUI and EUI._unlockRegisteredElements
    if type(elems) ~= "table" then return end
    for key, elem in pairs(elems) do
        if type(elem) == "table" and not elem._kkUnlockSuppressed
            and (EUI_UNLOCK_SUPPRESS_KEYS[key] or key == "boss" or (type(key) == "string" and key:sub(1, 4) == "CDM_")) then
            local orig = elem.isHidden
            elem.isHidden = function(k)
                if EUI_UNLOCK_SUPPRESS_KEYS[key] and IsEUIUnitReplacedByKkowo(key) then return true end
                if IsInactiveEUIPlaceholder(key) then return true end
                if type(orig) == "function" then return orig(k) end
                return false
            end
            elem._kkUnlockSuppressed = true
        end
    end
end
CH.InstallEUIUnlockSuppression = InstallEUIUnlockSuppression

SyncHiddenEUIFrames = function()
    local db = mod:GetDB()
    local active = mod._active == true
    local autoHide = active and (db.keepOriginalEUI ~= true)
    local targetOwnedByKkowo = db.enableTopTarget ~= false

    local wantHide = {
        player       = autoHide and (db.showCoreHUD ~= false),
        pet          = autoHide and (db.showPetFrame ~= false),
        target       = autoHide and targetOwnedByKkowo,
        targettarget = autoHide and targetOwnedByKkowo,
    }

    local combatNow = (InCombatLockdown and InCombatLockdown()) == true
    for key, hide in pairs(wantHide) do
        local fr = GetEUIUnitFrame(key)
        local wasHidden = hiddenEUI[key] == true
        hiddenEUI[key] = hide == true
        if fr then
            local targetObj = fr._visWrap or fr
            if hide then
                local mouseStillOn = false
                if combatNow and not euiHiddenByUs[key] and fr.IsMouseEnabled then
                    local okM, en = pcall(fr.IsMouseEnabled, fr)
                    if okM and not F.IsSecret(en) and en == true then mouseStillOn = true end
                end
                if not mouseStillOn then
                    EnsureEUIAlphaGuard(fr, key)
                    if targetObj ~= fr then EnsureEUIAlphaGuard(targetObj, key) end
                    CH.alphaGuardBusy = true
                    pcall(fr.SetAlpha, fr, 0)
                    if targetObj ~= fr then pcall(targetObj.SetAlpha, targetObj, 0) end
                    CH.alphaGuardBusy = false
                end
            elseif wasHidden or euiHiddenByUs[key] then
                CH.alphaGuardBusy = true
                pcall(fr.SetAlpha, fr, 1)
                if targetObj ~= fr then pcall(targetObj.SetAlpha, targetObj, 1) end
                CH.alphaGuardBusy = false
            end
        end
    end

    F.CombatDefer("kkowoUI_CoreHUD_SyncEUIMouse", function()
        for key, hide in pairs(hiddenEUI) do
            local fr = GetEUIUnitFrame(key)
            if fr then
                if hide then
                    euiHiddenByUs[key] = true
                    if not fr._euiVisDriver then
                        if key ~= "player" and _G.UnregisterUnitWatch then
                            local wasWatched = true
                            if _G.UnitWatchRegistered then
                                local okW, reg = pcall(_G.UnitWatchRegistered, fr)
                                if okW and not F.IsSecret(reg) then wasWatched = (reg == true) end
                            end
                            if wasWatched then
                                pcall(_G.UnregisterUnitWatch, fr)
                                euiWatchRemoved[key] = true
                            end
                        end
                        if fr.Hide then pcall(fr.Hide, fr) end
                    end
                    if fr.EnableMouse then pcall(fr.EnableMouse, fr, false) end
                    CH.alphaGuardBusy = true
                    pcall(fr.SetAlpha, fr, 0)
                    CH.alphaGuardBusy = false
                elseif euiHiddenByUs[key] then
                    euiHiddenByUs[key] = nil
                    if fr.EnableMouse then pcall(fr.EnableMouse, fr, true) end
                    CH.alphaGuardBusy = true
                    pcall(fr.SetAlpha, fr, 1)
                    if fr._visWrap and fr._visWrap ~= fr then pcall(fr._visWrap.SetAlpha, fr._visWrap, 1) end
                    CH.alphaGuardBusy = false
                    if euiWatchRemoved[key] then
                        euiWatchRemoved[key] = nil
                        if _G.RegisterUnitWatch and not fr._euiVisDriver then pcall(_G.RegisterUnitWatch, fr) end
                    elseif key == "player" and not fr._euiVisDriver and fr.GetAttribute then
                        local okU, u = pcall(fr.GetAttribute, fr, "unit")
                        if okU and not F.IsSecret(u) and type(u) ~= "nil" and fr.Show then pcall(fr.Show, fr) end
                    end
                end
            end
        end
    end)
    InstallEUIUnlockSuppression()
end

----------------------------------------------------------------------
--  5b) 安全点击层（SecureUnitButton：左键选中 / 右键菜单 / 点击施法）
----------------------------------------------------------------------
local CLICK_SPECS = {
    { key = "player",       unit = "player",       watch = false },
    { key = "pet",          unit = "pet",          watch = true },
    { key = "target",       unit = "target",       watch = true },
    { key = "targettarget", unit = "targettarget", watch = true },
}
local clickLayers = {}

local function ClickRegionsFor(key)
    if key == "player" then
        if CH.coreFrame and CH.coreFrame:IsShown() then return CH.coreFrame end
    elseif key == "pet" then
        if CH.petFrame and CH.petFrame._isHunter and CH.petFrame._hpBar and CH.petFrame._ppBar then
            return CH.petFrame._hpBar, CH.petFrame._ppBar
        end
        return CH.petFrame
    elseif key == "target" then
        return CH.topTargetFrame
    elseif key == "targettarget" then
        if CH.topTargetFrame and CH.topTargetFrame._totBar then
            return CH.topTargetFrame._totBar
        end
    end
    return nil
end

local function WantClickLayer(key)
    if not mod._active then return false end
    local db = mod:GetDB()
    if db.clickableHUD == false then return false end
    if key == "player" then return db.showCoreHUD ~= false end
    if key == "pet" then return db.showPetFrame ~= false end
    if CH.HasAnyTargetBarEnabled then return CH.HasAnyTargetBarEnabled() == true end
    return db.enableTopTarget ~= false
end

local function UnionRectInUIParent(...)
    local ui = _G.UIParent
    local uiS = ui and F.PlainNumber(ui:GetEffectiveScale(), nil)
    if not uiS or uiS <= 0 then return nil end
    local L, B, R, T
    for i = 1, select("#", ...) do
        local rg = select(i, ...)
        if rg and rg.GetLeft and rg.GetEffectiveScale then
            local es = F.PlainNumber(rg:GetEffectiveScale(), nil)
            local l = F.PlainNumber(rg:GetLeft(), nil)
            local r = F.PlainNumber(rg:GetRight(), nil)
            local t = F.PlainNumber(rg:GetTop(), nil)
            local b = F.PlainNumber(rg:GetBottom(), nil)
            if es and l and r and t and b and r > l and t > b then
                local k = es / uiS
                l, r, t, b = l * k, r * k, t * k, b * k
                L = L and math_min(L, l) or l
                R = R and math_max(R, r) or r
                T = T and math_max(T, t) or t
                B = B and math_min(B, b) or b
            end
        end
    end
    if not (L and R and T and B) then return nil end
    return L, B, R - L, T - B
end

local function EnsureClickLayer(spec)
    local btn = clickLayers[spec.key]
    if btn then return btn end
    local ok, b = pcall(CreateFrame, "Button", "kkowoUI_HUDClick_" .. spec.key, _G.UIParent, "SecureUnitButtonTemplate")
    if not (ok and b) then return nil end
    btn = b
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(11)
    btn:RegisterForClicks("AnyUp")
    btn:SetAttribute("unit", spec.unit)
    local EUI = _G.EllesmereUI
    if EUI and type(EUI.SetLeftClickTarget) == "function" then
        if not pcall(EUI.SetLeftClickTarget, btn) then
            btn:SetAttribute("*type1", "target")
        end
    else
        btn:SetAttribute("*type1", "target")
    end
    if EUI and type(EUI.AttachSecureUnitMenu) == "function" then
        if not pcall(EUI.AttachSecureUnitMenu, btn) then
            btn:SetAttribute("*type2", "togglemenu")
        end
    else
        btn:SetAttribute("*type2", "togglemenu")
    end
    btn.unit = spec.unit
    btn:SetScript("OnEnter", function(self)
        if _G.UnitFrame_OnEnter then
            pcall(_G.UnitFrame_OnEnter, self)
        elseif _G.GameTooltip then
            _G.GameTooltip_SetDefaultAnchor(_G.GameTooltip, self)
            _G.GameTooltip:SetUnit(self.unit)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        if _G.UnitFrame_OnLeave then
            pcall(_G.UnitFrame_OnLeave, self)
        elseif _G.GameTooltip then
            _G.GameTooltip:Hide()
        end
    end)
    if type(_G.ClickCastFrames) ~= "table" then _G.ClickCastFrames = {} end
    _G.ClickCastFrames[btn] = true
    btn:Hide()
    clickLayers[spec.key] = btn
    return btn
end

local function SyncClickLayersNow()
    for _, spec in ipairs(CLICK_SPECS) do
        local want = WantClickLayer(spec.key)
        local btn = clickLayers[spec.key] or (want and EnsureClickLayer(spec)) or nil
        if btn then
            local l, b, w, h = nil, nil, nil, nil
            if want then l, b, w, h = UnionRectInUIParent(ClickRegionsFor(spec.key)) end
            if want and l then
                btn:ClearAllPoints()
                btn:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", l, b)
                btn:SetSize(math_max(4, w), math_max(4, h))
                if spec.watch then
                    if not btn._kkWatched and _G.RegisterUnitWatch then
                        _G.RegisterUnitWatch(btn)
                        btn._kkWatched = true
                    end
                else
                    btn:Show()
                end
            elseif not want then
                if btn._kkWatched and _G.UnregisterUnitWatch then
                    _G.UnregisterUnitWatch(btn)
                    btn._kkWatched = false
                end
                btn:Hide()
            end
        end
    end
end

CH.SyncClickLayers = function()
    F.CombatDefer("kkowoUI_CoreHUD_ClickLayers", function()
        SyncClickLayersNow()
        C_Timer.After(0, function()
            F.CombatDefer("kkowoUI_CoreHUD_ClickLayers", SyncClickLayersNow)
        end)
    end)
end

local function ScalePx(base, factor, minV)
    local v = math_floor(base * factor + 0.5)
    if minV and v < minV then v = minV end
    return v
end

local function ResolveGroupScale(db, key)
    local raw = F.PlainNumber(db[key], nil)
    if raw == nil then
        raw = F.PlainNumber(db.scale, 1.0) or 1.0
    end
    return math_max(0.70, math_min(1.60, raw))
end

-- 宠物微舱快捷上下/左侧定位（写入 Mover 坐标后仍可随时自由拖动）
local function ApplyPetDockPreset(preset)
    if InCombatLockdown and InCombatLockdown() then return end
    local cx, cy = 0, -205
    local savedCore = F.DB and F.DB.GetPosition and F.DB.GetPosition("CoreHUD")
    if type(savedCore) == "table" and savedCore.point == "CENTER" then
        cx = F.PlainNumber(savedCore.x, 0) or 0
        cy = F.PlainNumber(savedCore.y, -205) or -205
    end
    local coreW = (CH.coreFrame and F.PlainNumber(CH.coreFrame:GetWidth(), 300)) or 300
    local coreH = (CH.coreFrame and F.PlainNumber(CH.coreFrame:GetHeight(), 26)) or 26
    local petW = (CH.petFrame and F.PlainNumber(CH.petFrame:GetWidth(), 168)) or 168
    local petH = (CH.petFrame and F.PlainNumber(CH.petFrame:GetHeight(), 30)) or 30
    local px, py
    if preset == "above" then
        px = math_floor(cx - (coreW - petW) * 0.5 + 0.5)
        py = math_floor(cy + (coreH + petH) * 0.5 + 14 + 0.5)
    elseif preset == "left" then
        px = math_floor(cx - (coreW + petW) * 0.5 - 12 + 0.5)
        py = cy
    else
        px = math_floor(cx - (coreW - petW) * 0.5 + 0.5)
        py = math_floor(cy - (coreH + petH) * 0.5 - 14 + 0.5)
    end
    if F.DB and F.DB.SavePosition then
        F.DB.SavePosition("PetHUD", "CENTER", "CENTER", px, py)
    end
    if F.Mover and F.Mover.ApplyRegistered then
        F.Mover.ApplyRegistered("PetHUD")
    end
    if CH.SyncClickLayers then CH.SyncClickLayers() end
end
CH.ApplyPetDockPreset = ApplyPetDockPreset

-- 目标条预设：6 类目标的「显示方式 / 大小」（键后缀与 CoreHUD_PetAndTarget 的 TARGET_DB_SUFFIX 一致）
local TARGET_PRESET_SUFFIXES = { "Normal", "Elite", "Boss", "Npc", "Other", "Player" }
local TARGET_PRESETS = {
    minimal = {
        mode = { Normal = "plate", Elite = "both", Boss = "both", Npc = "plate", Other = "plate", Player = "both" },
        size = { Normal = "std", Elite = "std", Boss = "large", Npc = "std", Other = "std", Player = "std" },
    },
    balanced = {
        mode = { Normal = "both", Elite = "both", Boss = "both", Npc = "both", Other = "both", Player = "both" },
        size = { Normal = "std", Elite = "std", Boss = "large", Npc = "std", Other = "std", Player = "std" },
    },
    boss = {
        mode = { Normal = "both", Elite = "both", Boss = "both", Npc = "both", Other = "both", Player = "both" },
        size = { Normal = "small", Elite = "std", Boss = "large", Npc = "small", Other = "small", Player = "std" },
    },
}
CH.TARGET_PRESETS = TARGET_PRESETS

local function EffectiveTargetRule(db, suffix)
    local m = db["targetMode" .. suffix] or "both"
    -- 普通怪 / NPC 不提供「仅目标条」，旧存档残留 bar 按 both 处理（与 GetTargetDisplayMode 一致）
    if m == "bar" and (suffix == "Normal" or suffix == "Npc") then m = "both" end
    local sz = db["targetSize" .. suffix] or (suffix == "Boss" and "large" or "std")
    return m, sz
end

function CH.DetectTargetPreset(db)
    for _, name in ipairs({ "balanced", "minimal", "boss" }) do
        local pr = TARGET_PRESETS[name]
        local match = true
        for _, suf in ipairs(TARGET_PRESET_SUFFIXES) do
            local m, sz = EffectiveTargetRule(db, suf)
            if m ~= pr.mode[suf] or sz ~= pr.size[suf] then
                match = false
                break
            end
        end
        if match then return name end
    end
    return "custom"
end

-- 返回 true 表示写入了新值（选「自定义」不改动任何项）
function CH.ApplyTargetPreset(db, name)
    local pr = TARGET_PRESETS[name]
    if not pr then return false end
    for _, suf in ipairs(TARGET_PRESET_SUFFIXES) do
        db["targetMode" .. suf] = pr.mode[suf]
        db["targetSize" .. suf] = pr.size[suf]
    end
    return true
end

local function ApplyTargetGeometry(forceStyle)
    local f = CH.topTargetFrame
    if not f then return end
    local db = mod:GetDB()
    local userTS = ResolveGroupScale(db, "targetScale")
    local preset = (CH.GetTargetBarScale and CH.GetTargetBarScale("target")) or 1
    local ts = math_max(0.70, math_min(2.00, userTS * preset))
    local prevTS = f._kkTargetScale
    if not forceStyle and prevTS and math_abs(prevTS - ts) < 0.005 then
        return
    end
    f._kkTargetScale = ts

    f:SetScale(1)
    local pad = ScalePx(3, ts, 2)
    local barW = ScalePx(264, ts, 168)
    local tHpH = ScalePx(24, ts, 16)
    local tPpH = ScalePx(6, ts, 4)
    local tGap = ScalePx(2, ts, 1)
    local totalW = barW + pad * 2
    local fullH = tHpH + tGap + tPpH + pad * 2
    local noPpH = tHpH + pad * 2
    -- 信息层级：百分比最大最亮（一眼读血），名字次之，等级与血量数值更小更暗；最小 10px（ST.FONT.min）
    local tNameFont = math_max(10, math_min(20, ScalePx(12, ts, 10)))
    local tLevelFont = math_max(10, math_min(18, ScalePx(11, ts, 10)))
    local tHpFont = math_max(10, math_min(16, ScalePx(10, ts, 10)))
    local tPctFont = math_max(10, math_min(20, ScalePx(13, ts, 10)))
    local tBadgeFont = math_max(10, math_min(14, ScalePx(10, ts, 10)))
    local tTotFont = math_max(10, math_min(16, ScalePx(10, ts, 10)))
    local tTotW = ScalePx(108, ts, 72)
    local tTotH = ScalePx(16, ts, 12)

    f._kkFullH = fullH
    f._kkNoPpH = noPpH
    local showPP = (f._ppBar and f._ppBar:IsShown()) ~= false
    local curH = showPP and fullH or noPpH
    f._kkCurH = curH

    f:SetSize(totalW, curH)
    if f._chassis then
        f._chassis:SetSize(totalW, curH)
        local cRad = GetBarRadius(fullH)
        f._chassis._kkRad = cRad
        ST.ClearRoundedMask(f._chassis)
        if cRad > 0 then
            ST.MaskTexture(f._chassis, f._chassis._bg, cRad)
            ST.MaskTexture(f._chassis, f._chassis._topSpec, cRad)
        end
        if CH.UpdateTargetChassisBorder then CH.UpdateTargetChassisBorder("target") end
    end

    f._hpBar:SetSize(barW, tHpH)
    f._hpBar:ClearAllPoints()
    f._hpBar:SetPoint("TOPLEFT", f._chassis, "TOPLEFT", pad, -pad)
    f._ppBar:SetSize(barW, tPpH)
    f._ppBar:ClearAllPoints()
    f._ppBar:SetPoint("TOPLEFT", f._hpBar, "BOTTOMLEFT", 0, -tGap)

    local edgePad = ScalePx(8, ts, 5)
    -- 百分比固定为「100%」宽度防抖；血量数值不再限宽（SetWidth(0) = 按文字自适应），长数字不再被截成「…」
    local pctW = ScalePx(40, ts, 30)
    ST.ApplyText(f._hpPctText, tPctFont, 0.98, 0.99, 1.00, 1)
    ST.ApplyText(f._hpText, tHpFont, 0.86, 0.90, 0.96, 0.78)
    ST.ApplyText(f._nameText, tNameFont, 0.98, 0.99, 1.00, 1)
    if f._levelText then ST.ApplyText(f._levelText, tLevelFont, 0.98, 0.99, 1.00, 1) end
    if f._badge and f._badge._text then
        ST.ApplyText(f._badge._text, tBadgeFont, 0.08, 0.06, 0.04, 1)
        f._badge._text:SetShadowColor(0, 0, 0, 0)
    end
    f._hpPctText:ClearAllPoints()
    f._hpPctText:SetPoint("RIGHT", f._hpBar, "RIGHT", -edgePad, 0)
    f._hpPctText:SetWidth(pctW)
    f._hpPctText:SetJustifyH("RIGHT")
    f._hpText:ClearAllPoints()
    f._hpText:SetPoint("RIGHT", f._hpPctText, "LEFT", -ScalePx(6, ts, 4), 0)
    f._hpText:SetWidth(0)
    f._hpText:SetJustifyH("RIGHT")
    f._nameText:SetJustifyH("LEFT")
    if CH.LayoutTargetIdentityRow then
        CH.LayoutTargetIdentityRow(f)
    end
    -- 等级文字颜色在 ApplyText 里被重置为白色：重新按难度着色
    if CH.ApplyTargetIdentity and f:IsShown() then
        CH.ApplyTargetIdentity(f, "target")
    end

    if f._totBar then
        f._totBar:SetSize(tTotW, tTotH)
        f._totBar:ClearAllPoints()
        f._totBar:SetPoint("BOTTOMRIGHT", f._chassis, "TOPRIGHT", 0, ScalePx(4, ts, 3))
        if f._totBar._arrow then
            local aSz = ScalePx(8, ts, 7)
            f._totBar._arrow:SetSize(aSz, aSz)
        end
        if f._totBar._nameText then
            ST.ApplyText(f._totBar._nameText, tTotFont, 0.98, 0.99, 1.00, 1)
        end
    end

    local castReserve = (CH.LayoutTargetCastStrip and CH.LayoutTargetCastStrip(f, ts, totalW)) or 0
    if f._auraHost then
        f._auraHost:ClearAllPoints()
        f._auraHost:SetPoint("TOPLEFT", f._chassis, "BOTTOMLEFT", 0, -(ScalePx(6, ts, 4) + castReserve))
        f._auraHost:SetHeight(ScalePx(52, ts, 36))
        if CH.UpdateTargetAuraWidth then
            CH.UpdateTargetAuraWidth(f._totBar and f._totBar:IsShown() == true)
        else
            f._auraHost:SetWidth(totalW)
        end
    end

    local innerHpRad = math_max(2, GetBarRadius(tHpH) - 2)
    local innerPpRad = math_min(2, GetBarRadius(tPpH))
    local tr1, tg1, tb1, tr2, tg2, tb2 = ST.GetUnitGradient("target")
    if f._hpBar._flow then f._hpBar._flow._enabled = true end
    ApplyWingStyle(f._hpBar, tr1, tg1, tb1, tr2, tg2, tb2, innerHpRad)
    local tpt = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("target"), 0) or 0
    local tpr1, tpg1, tpb1, tpr2, tpg2, tpb2 = ST.GetPowerGradient(tpt)
    if f._ppBar._flow then f._ppBar._flow._enabled = true end
    ApplyWingStyle(f._ppBar, tpr1, tpg1, tpb1, tpr2, tpg2, tpb2, innerPpRad)
    local totr1, totg1, totb1, totr2, totg2, totb2 = ST.GetUnitGradient("targettarget")
    if f._totBar._flow then f._totBar._flow._enabled = true end
    ApplyWingStyle(f._totBar, totr1, totg1, totb1, totr2, totg2, totb2, GetBarRadius(tTotH))
    if f._totBar then f._totBar._lastLockMe = nil end
    if f._hpBar._trail then
        f._hpBar._trail:SetDelay(db.trailDelay or 0.16)
        f._hpBar._trail:SyncAnchor()
    end
    if f._hpBar._spark then f._hpBar._spark:SyncAnchor() end
    f._hpBar._bar._kkGradCache = nil
    f._ppBar._bar._kkGradCache = nil
    f._totBar._bar._kkGradCache = nil
    if f:IsShown() and UnitExistsSafe("target") then
        UpdateTopTargetHUD(true, false)
    end
    if CH.SyncClickLayers then CH.SyncClickLayers() end
end
CH.ApplyTargetGeometry = ApplyTargetGeometry

-- 超距平滑淡出（0.55，静默表达，无外飘文字）
local RANGE_PROBES_BY_CLASS = {
    HUNTER      = { 3044, 75, 1978, 1130 },
    MAGE        = { 116, 133, 2136 },
    WARLOCK     = { 686, 172, 980 },
    PRIEST      = { 585, 589, 2050 },
    SHAMAN      = { 403, 8042, 331 },
    DRUID       = { 5176, 8921, 5185 },
    PALADIN     = { 20271, 635, 879 },
    WARRIOR     = { 100, 355, 78 },
    ROGUE       = { 1752, 2764, 3018 },
    DEATHKNIGHT = { 49576, 45477, 45462 },
}
local RANGE_TICK_KEY = "kkowoUI_CoreHUD_RangeFade"

local function IsUnitOutOfRangeSafe(unit)
    if not UnitExistsSafe(unit) then return false end
    if _G.UnitIsUnit then
        local okSelf, isSelf = pcall(_G.UnitIsUnit, unit, "player")
        if okSelf and not F.IsSecret(isSelf) and isSelf == true then return false end
    end
    if _G.UnitInRange then
        local okR, inRange, checked = pcall(_G.UnitInRange, unit)
        if okR and not F.IsSecret(checked) and checked == true and not F.IsSecret(inRange) then
            return inRange == false
        end
    end
    local probes = RANGE_PROBES_BY_CLASS[F.GetPlayerClass()]
    if probes then
        local api = _G.C_Spell and _G.C_Spell.IsSpellInRange
        for _, sid in ipairs(probes) do
            if api then
                local okS, res = pcall(api, sid, unit)
                if okS and not F.IsSecret(res) and type(res) == "boolean" then
                    return res == false
                end
            elseif _G.IsSpellInRange and _G.GetSpellInfo then
                local okN, nm = pcall(_G.GetSpellInfo, sid)
                nm = okN and F.PlainString(nm, nil) or nil
                if nm then
                    local okS, res = pcall(_G.IsSpellInRange, nm, unit)
                    res = okS and F.PlainNumber(res, nil) or nil
                    if res == 0 or res == 1 then
                        return res == 0
                    end
                end
            end
        end
    end
    local inCombat = InCombatLockdown and InCombatLockdown()
    if _G.CheckInteractDistance and not inCombat then
        local okC, near = pcall(_G.CheckInteractDistance, unit, 4)
        if okC and not F.IsSecret(near) and type(near) == "boolean" then
            return near == false
        end
    end
    return false
end

local function ApplyFrameRangeFade(frame, unit, enabled)
    if not frame then return end
    local unlockOn = M.IsUnlockQuiet()
    local oocAlpha = (frame == CH.petFrame and CH.lastIdleAlpha) or 1.0
    local shown = F.SafeIsShown(frame)
    if not enabled or unlockOn or not shown or not UnitExistsSafe(unit) then
        if frame._kkOutOfRange then
            frame._kkOutOfRange = false
            if shown then
                F.Theme.FadeTo(frame, oocAlpha, 0.14, false)
            elseif F.Theme and F.Theme.StopFade then
                F.Theme.StopFade(frame, oocAlpha)
            else
                frame:SetAlpha(oocAlpha)
            end
        end
        return
    end
    local out = IsUnitOutOfRangeSafe(unit)
    if out ~= frame._kkOutOfRange then
        frame._kkOutOfRange = out
        local targetA = out and math_min(oocAlpha, 0.55) or oocAlpha
        F.Theme.FadeTo(frame, targetA, out and 0.22 or 0.12, false)
    end
end

local function UpdateRangeFade()
    if not mod._active then return end
    local on = mod:GetDB().rangeFade ~= false
    ApplyFrameRangeFade(CH.topTargetFrame, "target", on)
    ApplyFrameRangeFade(CH.petFrame, "pet", on)
end
CH.UpdateRangeFade = UpdateRangeFade

local function SyncRangeFadeTicker()
    local unlockOn = M.IsUnlockQuiet()
    local hasTarget = UnitExistsSafe("target") and CH.topTargetFrame and CH.topTargetFrame:IsShown()
    local hasPet = UnitExistsSafe("pet") and CH.petFrame and CH.petFrame:IsShown()
    local hasUnit = hasTarget or hasPet
    local want = mod._active and (mod:GetDB().rangeFade ~= false) and hasUnit and not unlockOn
    if want and M.RegisterTextTick then
        M.RegisterTextTick(RANGE_TICK_KEY, 0.20, UpdateRangeFade)
        UpdateRangeFade()
    else
        if M.UnregisterTextTick then M.UnregisterTextTick(RANGE_TICK_KEY) end
        ApplyFrameRangeFade(CH.topTargetFrame, "target", false)
        ApplyFrameRangeFade(CH.petFrame, "pet", false)
    end
end
CH.SyncRangeFadeTicker = SyncRangeFadeTicker

local function ApplyLayoutAndTheme()
    local db = mod:GetDB()
    local insideBars = (db.textInsideBars ~= false)
    if CH.coreFrame then
        local show = mod._active and db.showCoreHUD ~= false
        CH.coreFrame:SetShown(show)
        if show then
            local ws = ResolveGroupScale(db, "wingsScale")
            local baseWingW = math_max(100, math_min(200, F.PlainNumber(db.wingWidth, 142) or 142))
            local baseBarH = math_max(14, math_min(28, F.PlainNumber(db.barHeight, 20) or 20))
            local wingW = ScalePx(baseWingW, ws, 80)
            local barH = ScalePx(baseBarH, ws, 12)
            local pad = ScalePx(3, ws, 2)
            local prismW = ScalePx(4, ws, 3)
            local innerGap = ScalePx(2, ws, 1)
            local chassisW = wingW * 2 + prismW + innerGap * 2 + pad * 2
            local chassisH = barH + pad * 2

            CH.coreFrame:SetScale(1)
            CH.coreFrame:SetSize(chassisW, chassisH)

            local chassis = CH.coreFrame._chassis
            chassis:SetSize(chassisW, chassisH)
            local outerRad = GetBarRadius(chassisH)
            local innerRad = math_max(2, outerRad - 2)
            chassis._kkRad = outerRad
            ST.ClearRoundedMask(chassis)
            if outerRad > 0 then
                ST.MaskTexture(chassis, chassis._bg, outerRad)
                ST.MaskTexture(chassis, chassis._topSpec, outerRad)
            end

            local prism = CH.coreFrame._prism
            prism:SetSize(prismW, barH)
            if prism._glow then
                prism._glow:SetSize(ScalePx(22, ws, 14), barH + ScalePx(16, ws, 10))
            end
            ST.ClearRoundedMask(prism)
            local pRad = math_min(2, math_max(1, math_floor(prismW * 0.5)))
            if outerRad > 0 and pRad > 0 then
                ST.MaskTexture(prism, prism._core, pRad)
            end

            CH.coreFrame._hpWing:SetSize(wingW, barH)
            CH.coreFrame._ppWing:SetSize(wingW, barH)
            CH.coreFrame._hpWing:ClearAllPoints()
            CH.coreFrame._hpWing:SetPoint("RIGHT", prism, "LEFT", -innerGap, 0)
            CH.coreFrame._ppWing:ClearAllPoints()
            CH.coreFrame._ppWing:SetPoint("LEFT", prism, "RIGHT", innerGap, 0)

            -- 数值排版（高分屏锐利重采样字号，默认靠中央光棱镜像内嵌）
            local innerPad = ScalePx(8, ws, 5)
            local outerPad = ScalePx(8, ws, 5)
            local textAnchor = db.wingTextAnchor or "inner"
            local availW = math_max(48, wingW - innerPad - outerPad)
            local inFontSz = math_max(9, math_min(20, math_floor(barH * 0.58 + 0.5)))
            local outFontSz = math_max(10, math_min(22, ScalePx(12, ws, 10)))

            CH.coreFrame._hpText:ClearAllPoints()
            CH.coreFrame._ppText:ClearAllPoints()
            if insideBars then
                ST.ApplyText(CH.coreFrame._hpText, inFontSz, 0.98, 0.99, 1.00, 1)
                ST.ApplyText(CH.coreFrame._ppText, inFontSz, 0.96, 0.98, 1.00, 1)
                CH.coreFrame._hpText:SetWidth(availW)
                CH.coreFrame._ppText:SetWidth(availW)
                if textAnchor == "outer" then
                    CH.coreFrame._hpText:SetJustifyH("LEFT")
                    CH.coreFrame._ppText:SetJustifyH("RIGHT")
                    CH.coreFrame._hpText:SetPoint("LEFT", CH.coreFrame._hpWing, "LEFT", outerPad, 0)
                    CH.coreFrame._ppText:SetPoint("RIGHT", CH.coreFrame._ppWing, "RIGHT", -outerPad, 0)
                elseif textAnchor == "center" then
                    CH.coreFrame._hpText:SetJustifyH("CENTER")
                    CH.coreFrame._ppText:SetJustifyH("CENTER")
                    CH.coreFrame._hpText:SetPoint("CENTER", CH.coreFrame._hpWing, "CENTER", 0, 0)
                    CH.coreFrame._ppText:SetPoint("CENTER", CH.coreFrame._ppWing, "CENTER", 0, 0)
                else
                    CH.coreFrame._hpText:SetJustifyH("RIGHT")
                    CH.coreFrame._ppText:SetJustifyH("LEFT")
                    CH.coreFrame._hpText:SetPoint("RIGHT", CH.coreFrame._hpWing, "RIGHT", -innerPad, 0)
                    CH.coreFrame._ppText:SetPoint("LEFT", CH.coreFrame._ppWing, "LEFT", innerPad, 0)
                end
            else
                ST.ApplyText(CH.coreFrame._hpText, outFontSz, 0.96, 0.97, 0.99, 1)
                ST.ApplyText(CH.coreFrame._ppText, outFontSz, 0.94, 0.96, 0.99, 1)
                CH.coreFrame._hpText:SetWidth(0)
                CH.coreFrame._ppText:SetWidth(0)
                local outY = ScalePx(4, ws, 3)
                if textAnchor == "outer" then
                    CH.coreFrame._hpText:SetJustifyH("LEFT")
                    CH.coreFrame._ppText:SetJustifyH("RIGHT")
                    CH.coreFrame._hpText:SetPoint("BOTTOMLEFT", chassis, "TOPLEFT", outerPad, outY)
                    CH.coreFrame._ppText:SetPoint("BOTTOMRIGHT", chassis, "TOPRIGHT", -outerPad, outY)
                elseif textAnchor == "center" then
                    CH.coreFrame._hpText:SetJustifyH("CENTER")
                    CH.coreFrame._ppText:SetJustifyH("CENTER")
                    CH.coreFrame._hpText:SetPoint("BOTTOM", CH.coreFrame._hpWing, "TOP", 0, outY + pad)
                    CH.coreFrame._ppText:SetPoint("BOTTOM", CH.coreFrame._ppWing, "TOP", 0, outY + pad)
                else
                    CH.coreFrame._hpText:SetJustifyH("RIGHT")
                    CH.coreFrame._ppText:SetJustifyH("LEFT")
                    CH.coreFrame._hpText:SetPoint("BOTTOMRIGHT", CH.coreFrame._hpWing, "TOPRIGHT", -innerPad, outY + pad)
                    CH.coreFrame._ppText:SetPoint("BOTTOMLEFT", CH.coreFrame._ppWing, "TOPLEFT", innerPad, outY + pad)
                end
            end

            -- 连击点细轨缩放与上下位置对齐
            local pipH = ScalePx(5, ws, 4)
            CH.coreFrame._classPips:SetSize(math_floor(chassisW * 0.62), pipH)
            if CH.AnchorComboBar then CH.AnchorComboBar() end

            local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
            CH.coreFrame._hpWing._bar._kkGradCache = nil
            CH.coreFrame._ppWing._bar._kkGradCache = nil
            if CH.coreFrame._hpWing._flow then CH.coreFrame._hpWing._flow._enabled = true end
            if CH.coreFrame._ppWing._flow then CH.coreFrame._ppWing._flow._enabled = true end
            ApplyWingStyle(CH.coreFrame._hpWing, r1, g1, b1, r2, g2, b2, innerRad)
            if CH.coreFrame._hpWing._trail then
                CH.coreFrame._hpWing._trail:SetDelay(db.trailDelay or 0.16)
                CH.coreFrame._hpWing._trail:SyncAnchor()
            end
            if CH.coreFrame._hpWing._spark then CH.coreFrame._hpWing._spark:SyncAnchor() end

            local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), 0) or 0
            local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pType)
            ApplyWingStyle(CH.coreFrame._ppWing, pr1, pg1, pb1, pr2, pg2, pb2, innerRad)
            if CH.coreFrame._ppWing._trail then CH.coreFrame._ppWing._trail:SyncAnchor() end
            if CH.coreFrame._ppWing._spark then CH.coreFrame._ppWing._spark:SyncAnchor() end
            SyncManaRegenSpark(pType)

            UpdatePrismState(false, true)
            UpdatePlayerHealth(true)
            UpdatePlayerPower(true)
            UpdateUpperRightClassPower()
        else
            SyncManaRegenSpark()
        end
    end

    if CH.euiTrailPlayer then
        CH.euiTrailPlayer:SetDelay(db.trailDelay or 0.16)
        CH.euiTrailPlayer:SetEnabled(mod._active and db.enhanceEUIFrames ~= false and db.showTrail ~= false)
        if mod._active and db.enhanceEUIFrames ~= false and db.showTrail ~= false then
            CH.euiTrailPlayer:UpdateFromUnit("player", true)
        end
    end

    if CH.petFrame then
        local ps = ResolveGroupScale(db, "petScale")
        CH.petFrame:SetScale(1)
        local pad = ScalePx(3, ps, 2)
        local pHpH = ScalePx(18, ps, 12)
        local pPpH = ScalePx(4, ps, 3)
        local pGap = ScalePx(2, ps, 1)
        local innerH = pHpH + pGap + pPpH
        local isHunter = CH.petFrame._isHunter == true
        local iconGap = isHunter and ScalePx(3, ps, 2) or 0
        local pBarW = ScalePx(136, ps, 96)
        local pTotalW = pad * 2 + (isHunter and (innerH + iconGap) or 0) + pBarW
        local pTotalH = pad * 2 + innerH
        local pFont = math_max(9, math_min(17, ScalePx(10, ps, 9)))

        CH.petFrame:SetSize(pTotalW, pTotalH)
        if CH.petFrame._chassis then
            CH.petFrame._chassis:SetSize(pTotalW, pTotalH)
            local cRad = GetBarRadius(pTotalH)
            ST.ClearRoundedMask(CH.petFrame._chassis)
            if cRad > 0 then
                ST.MaskTexture(CH.petFrame._chassis, CH.petFrame._chassis._bg, cRad)
                ST.MaskTexture(CH.petFrame._chassis, CH.petFrame._chassis._topSpec, cRad)
                ST.ApplyRoundedBorder(CH.petFrame._chassis, cRad, 0.22, 0.25, 0.32, 0.88, 8)
            else
                F.Theme.StylePanel(CH.petFrame._chassis, 0, 0.86)
            end
        end
        if CH.petFrame._iconBox then
            if isHunter then
                CH.petFrame._iconBox:SetSize(innerH, innerH)
                CH.petFrame._iconBox:ClearAllPoints()
                CH.petFrame._iconBox:SetPoint("TOPLEFT", CH.petFrame._chassis, "TOPLEFT", pad, -pad)
                CH.petFrame._iconBox:Show()
            else
                CH.petFrame._iconBox:Hide()
            end
        end
        CH.petFrame._hpBar:SetSize(pBarW, pHpH)
        CH.petFrame._hpBar:ClearAllPoints()
        if isHunter then
            CH.petFrame._hpBar:SetPoint("TOPLEFT", CH.petFrame._iconBox, "TOPRIGHT", iconGap, 0)
        else
            CH.petFrame._hpBar:SetPoint("TOPLEFT", CH.petFrame._chassis, "TOPLEFT", pad, -pad)
        end
        CH.petFrame._ppBar:SetSize(pBarW, pPpH)
        CH.petFrame._ppBar:ClearAllPoints()
        CH.petFrame._ppBar:SetPoint("TOPLEFT", CH.petFrame._hpBar, "BOTTOMLEFT", 0, -pGap)

        ST.ApplyText(CH.petFrame._hpText, pFont, 0.96, 0.98, 1.00, 1)
        ST.ApplyText(CH.petFrame._nameText, pFont, 0.96, 0.98, 1.00, 1)
        CH.petFrame._hpText:ClearAllPoints()
        CH.petFrame._hpText:SetPoint("RIGHT", CH.petFrame._hpBar, "RIGHT", -ScalePx(6, ps, 4), 0)
        CH.petFrame._hpText:SetWidth(ScalePx(38, ps, 28))
        CH.petFrame._nameText:ClearAllPoints()
        CH.petFrame._nameText:SetPoint("LEFT", CH.petFrame._hpBar, "LEFT", ScalePx(6, ps, 4), 0)
        CH.petFrame._nameText:SetPoint("RIGHT", CH.petFrame._hpText, "LEFT", -ScalePx(4, ps, 3), 0)

        local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
        if CH.petFrame._hpBar._flow then CH.petFrame._hpBar._flow._enabled = true end
        ApplyWingStyle(CH.petFrame._hpBar, r1, g1, b1, r2, g2, b2, math_max(2, GetBarRadius(pHpH) - 2))
        local pt = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("pet"), 2) or 2
        local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pt)
        if CH.petFrame._ppBar._flow then CH.petFrame._ppBar._flow._enabled = true end
        ApplyWingStyle(CH.petFrame._ppBar, pr1, pg1, pb1, pr2, pg2, pb2, math_min(2, GetBarRadius(pPpH)))
        if CH.petFrame._hpBar._trail then
            CH.petFrame._hpBar._trail:SetDelay(db.trailDelay or 0.16)
            CH.petFrame._hpBar._trail:SyncAnchor()
        end
        CH.petFrame._hpBar._bar._kkGradCache = nil
        CH.petFrame._ppBar._bar._kkGradCache = nil
        UpdatePetHUD(true)
    end

    if CH.topTargetFrame then
        ApplyTargetGeometry(true)
        UpdateTopTargetHUD(true)
    end
    if CH.euiTrailTarget then CH.euiTrailTarget:SetDelay(db.trailDelay or 0.16) end
    if CH.coreFrame and CH.coreFrame._hpWing and CH.coreFrame._hpWing._healPred then
        CH.coreFrame._hpWing._healPred:SyncLayout()
        CH.coreFrame._hpWing._healPred:UpdateFromUnit("player", true)
    end
    if CH.topTargetFrame and CH.topTargetFrame._hpBar and CH.topTargetFrame._hpBar._healPred then
        CH.topTargetFrame._hpBar._healPred:SyncLayout()
        CH.topTargetFrame._hpBar._healPred:UpdateFromUnit("target", true)
    end
    SyncEUISmoothing()
    SyncHiddenEUIFrames()
    if CH.EnsureTopRightAurasRestored then CH.EnsureTopRightAurasRestored() end
    CH.SyncClickLayers()
    UpdateIdleFade(true)
    if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
    SyncRangeFadeTicker()
end

----------------------------------------------------------------------
--  6) 生命周期与事件注册（关闭时 0 事件 / 0 Ticker）
----------------------------------------------------------------------
function mod:OnEnable()
    local db = self:GetDB()
    if not db.v9PrismRedesignMigrated then
        db.v9PrismRedesignMigrated = true
        if db.wingWidth == 136 then db.wingWidth = 142 end
        if db.barHeight == 18 then db.barHeight = 20 end
        if db.comboPosition == nil then db.comboPosition = "below" end
        if db.petDockPreset == nil then db.petDockPreset = "below" end
    end

    BuildCoreHUD()
    BuildPetHUD()
    BuildTopTargetHUD()
    if CH.coreFrame and CH.coreFrame._hpWing and not CH.coreFrame._hpWing._healPred then
        CH.coreFrame._hpWing._healPred = M.AttachHealPrediction(CH.coreFrame._hpWing._bar, {
            reverse = true,
            maskHost = CH.coreFrame._hpWing,
        })
    end
    if CH.topTargetFrame and CH.topTargetFrame._hpBar and not CH.topTargetFrame._hpBar._healPred then
        CH.topTargetFrame._hpBar._healPred = M.AttachHealPrediction(CH.topTargetFrame._hpBar._bar, {
            reverse = false,
            maskHost = CH.topTargetFrame._hpBar,
        })
    end
    AttachEUITrails()

    local function OnUnlockStateChanged(active)
        if mod._active then
            if active then
                if mrState.timerAG and mrState.timerAG.Stop then pcall(mrState.timerAG.Stop, mrState.timerAG) end
                ArmManaRegenOverlay()
                mod:SetLowHealthPulse(false, true)
            else
                SyncManaRegenSpark()
                if mod._wantLowHealthPulse then
                    mod:SetLowHealthPulse(true)
                end
            end
            UpdateIdleFade(active == true)
            UpdatePrismState(false, false)
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
            UpdatePetHUD(true)
            SyncRangeFadeTicker()
            CH.SyncClickLayers()
        end
    end
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback("kkowoUI_CoreHUD_Unlock", OnUnlockStateChanged)
    end
    self:RegisterEvent("UI_SCALE_CHANGED", function() CH.SyncClickLayers() end)
    self:RegisterEvent("DISPLAY_SIZE_CHANGED", function() CH.SyncClickLayers() end)

    self:RegisterUnitEvent("UNIT_HEALTH", "player", "target", function(_, _, unit)
        if unit == "player" then
            UpdatePlayerHealth(false)
            UpdateIdleFade(false)
        elseif unit == "target" then
            UpdateTopTargetHealthTick()
        end
    end)
    self:RegisterUnitEvent("UNIT_MAXHEALTH", "player", "target", function(_, _, unit)
        if unit == "player" then
            UpdatePlayerHealth(true)
            UpdateIdleFade(false)
        elseif unit == "target" then
            UpdateTopTargetHUD(true)
        end
    end)

    local lastFreqPowerAtPlayer = -1
    local lastFreqPowerAtTarget = -1
    local function OnPowerEvent(_, ev, unit, powerType)
        local now = GetTime()
        if unit == "player" then
            if ev == "UNIT_POWER_FREQUENT" then
                lastFreqPowerAtPlayer = now
            elseif ev == "UNIT_POWER_UPDATE" and now == lastFreqPowerAtPlayer then
                return
            end
            UpdatePlayerPower(false)
            if powerType == nil or powerType == "COMBO_POINTS" then
                UpdateUpperRightClassPower()
            end
            UpdateIdleFade(false)
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        elseif unit == "target" then
            if ev == "UNIT_POWER_FREQUENT" then
                lastFreqPowerAtTarget = now
            elseif ev == "UNIT_POWER_UPDATE" and now == lastFreqPowerAtTarget then
                return
            end
            UpdateTopTargetPowerTick()
        end
    end
    self:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player", "target", OnPowerEvent)
    self:RegisterUnitEvent("UNIT_POWER_UPDATE", "player", "target", OnPowerEvent)
    self:RegisterUnitEvent("UNIT_MAXPOWER", "player", "target", function(_, _, unit)
        if unit == "player" then
            UpdatePlayerPower(true)
            UpdateUpperRightClassPower()
            UpdateIdleFade(false)
        elseif unit == "target" then
            UpdateTopTargetHUD(true)
        end
    end)
    self:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player", function()
        UpdatePlayerPower(true)
        UpdateUpperRightClassPower()
        UpdateIdleFade(false)
    end)
    self:RegisterUnitEvent("UNIT_COMBAT", "player", "target", function(_, _, unit, action, flags, amount)
        if unit == "player" or unit == "target" then
            HandleUnitCombatFlash(unit, action, flags, amount)
        end
    end)
    local function OnHealPredEvent(_, _, unit)
        if not mod._active then return end
        if unit == "player" and CH.coreFrame and CH.coreFrame._hpWing and CH.coreFrame._hpWing._healPred then
            CH.coreFrame._hpWing._healPred:QueueUpdate("player", false)
        elseif unit == "target" and CH.topTargetFrame and CH.topTargetFrame._hpBar and CH.topTargetFrame._hpBar._healPred then
            CH.topTargetFrame._hpBar._healPred:QueueUpdate("target", false)
        end
    end
    self:RegisterUnitEvent("UNIT_HEAL_PREDICTION", "player", "target", OnHealPredEvent)
    self:RegisterUnitEvent("UNIT_ABSORB_AMOUNT_CHANGED", "player", "target", OnHealPredEvent)
    self:RegisterUnitEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED", "player", "target", OnHealPredEvent)

    local EUI = _G.EllesmereUI
    if not mod._numFmtHooked and EUI and type(EUI.RegisterNumberFormatCallback) == "function" then
        mod._numFmtHooked = true
        pcall(EUI.RegisterNumberFormatCallback, function()
            if mod._active then
                UpdatePlayerHealth(true)
                UpdatePlayerPower(true)
                UpdateTopTargetHUD(true)
            end
        end)
    end

    if not CH.petEventFrame then
        CH.petEventFrame = CreateFrame("Frame")
        CH.petEventFrame:SetScript("OnEvent", function(_, ev, unit, action, flags, amount)
            if not mod._active then return end
            if ev == "UNIT_COMBAT" then
                if unit == "pet" then
                    HandleUnitCombatFlash(unit, action, flags, amount)
                end
                return
            end
            UpdatePetHUD(ev == "UNIT_MAXHEALTH")
        end)
    end
    pcall(CH.petEventFrame.RegisterUnitEvent, CH.petEventFrame, "UNIT_HEALTH", "pet")
    pcall(CH.petEventFrame.RegisterUnitEvent, CH.petEventFrame, "UNIT_MAXHEALTH", "pet")
    pcall(CH.petEventFrame.RegisterUnitEvent, CH.petEventFrame, "UNIT_POWER_UPDATE", "pet")
    pcall(CH.petEventFrame.RegisterUnitEvent, CH.petEventFrame, "UNIT_HAPPINESS", "pet")
    pcall(CH.petEventFrame.RegisterUnitEvent, CH.petEventFrame, "UNIT_COMBAT", "pet")

    local QueuePetHideSync = F.Debounce(0.08, function()
        if mod._active then SyncHiddenEUIFrames() end
    end)
    self:RegisterUnitEvent("UNIT_PET", "player", function()
        if not mod._active then return end
        UpdatePetHUD(true)
        SyncRangeFadeTicker()
        SyncHiddenEUIFrames()
        QueuePetHideSync()
    end)

    self:RegisterEvent("PLAYER_TARGET_CHANGED", function()
        ApplyTargetGeometry(false)
        UpdateTopTargetHUD(true, true)
        SyncRangeFadeTicker()
        UpdateUpperRightClassPower()
        SyncHiddenEUIFrames()
        UpdateIdleFade(false)
        C_Timer.After(0, function()
            if mod._active and CH.SyncTargetPlateVisibility then
                local hide = CH.GetTargetBarVisible and CH.GetTargetBarVisible("target")
                    and CH.IsTargetPlateHidden and CH.IsTargetPlateHidden("target")
                CH.SyncTargetPlateVisibility("target", hide == true)
            end
        end)
    end)

    self:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, _, unit)
        if not CH.SyncTargetPlateVisibility then return end
        unit = F.PlainString(unit, nil)
        if not unit or not unit:match("^nameplate") then return end
        if not UnitExistsSafe("target") then
            CH.SyncTargetPlateVisibility("target", false)
            return
        end
        if _G.UnitIsUnit then
            local okU, isT = pcall(_G.UnitIsUnit, unit, "target")
            if okU and not F.IsSecret(isT) and isT ~= true then return end
        end
        local hide = mod._active and CH.GetTargetBarVisible("target")
            and CH.IsTargetPlateHidden and CH.IsTargetPlateHidden("target")
        CH.SyncTargetPlateVisibility("target", hide == true)
    end)

    self:RegisterUnitEvent("UNIT_TARGET", "target", function()
        UpdateTargetOfTarget(nil)
    end)
    -- 敌我关系/名字/分类变化（被控、变阵营、改名）：低频完整刷新身份层
    self:RegisterUnitEvent("UNIT_FACTION", "target", function()
        UpdateTopTargetHUD(false)
    end)
    self:RegisterUnitEvent("UNIT_NAME_UPDATE", "target", function()
        UpdateTopTargetHUD(false)
    end)
    self:RegisterUnitEvent("UNIT_CLASSIFICATION_CHANGED", "target", function()
        UpdateTopTargetHUD(false)
    end)

    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        UpdatePrismState(true, false)
        if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        UpdateIdleFade(false)
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        UpdatePrismState(false, false)
        if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        UpdateIdleFade(false)
    end)
    self:RegisterEvent("PLAYER_UPDATE_RESTING", function()
        UpdatePrismState(false, false)
    end)
    self:RegisterEvent("UNIT_THREAT_SITUATION_UPDATE", function(_, _, unit)
        if unit == nil or unit == "player" or unit == "target" then
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        end
    end)
    self:RegisterEvent("UPDATE_SHAPESHIFT_FORM", UpdateUpperRightClassPower)
    self:RegisterEvent("UPDATE_SHAPESHIFT_FORMS", UpdateUpperRightClassPower)

    local OnZoneOrPetSync = F.Debounce(0.05, function()
        if not mod._active then return end
        AttachEUITrails()
        ApplyLayoutAndTheme()
        SyncHiddenEUIFrames()
        C_Timer.After(0.15, function() if mod._active then SyncHiddenEUIFrames() end end)
        C_Timer.After(0.65, function() if mod._active then SyncHiddenEUIFrames() end end)
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", OnZoneOrPetSync)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", OnZoneOrPetSync)
    self:RegisterEvent("PET_BAR_UPDATE", QueuePetHideSync)

    local function OnStateResetRefresh()
        if not mod._active then return end
        UpdatePrismState(false, false)
        if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        UpdateIdleFade(false)
    end
    self:RegisterEvent("PLAYER_DEAD", OnStateResetRefresh)
    self:RegisterUnitEvent("UNIT_ENTERED_VEHICLE", "player", OnStateResetRefresh)
    self:RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player", OnStateResetRefresh)

    ApplyLayoutAndTheme()
    if CH.SetTargetCastEnabled then CH.SetTargetCastEnabled(true) end
    -- 通知施法条同步左图标显示（已移除中央圆球）
    local cm = F.Modules and F.Modules.Get and F.Modules.Get("castbarMotion")
    if cm and cm._active and cm.OnRefresh then pcall(cm.OnRefresh, cm) end
    C_Timer.After(0.8, function()
        if mod._active then
            AttachEUITrails()
            ApplyLayoutAndTheme()
        end
    end)
end

function mod:OnDisable()
    if CH.petEventFrame then CH.petEventFrame:UnregisterAllEvents() end
    self:SetLowHealthPulse(false)
    CH.lastIdleAlpha = nil
    if CH.coreFrame then
        if CH.coreFrame._hpWing and CH.coreFrame._hpWing._flow then CH.coreFrame._hpWing._flow:SetEnabled(false) end
        if CH.coreFrame._ppWing and CH.coreFrame._ppWing._flow then CH.coreFrame._ppWing._flow:SetEnabled(false) end
        if CH.coreFrame._prism and CH.coreFrame._prism._glowAG then
            CH.coreFrame._prism._glowAG:Stop()
            if CH.coreFrame._prism._glow then CH.coreFrame._prism._glow:Hide() end
        end
        if CH.coreFrame._hpWing and CH.coreFrame._hpWing._otGlowAG then
            CH.coreFrame._hpWing._otGlowAG:Stop()
            CH.coreFrame._hpWing._otGlow:Hide()
        end
        if CH.coreFrame._ppWing and CH.coreFrame._ppWing._lowManaAG then
            CH.coreFrame._ppWing._lowManaAG:Stop()
            CH.coreFrame._ppWing._lowManaGlow:Hide()
        end
        CH.coreFrame:Hide()
    end
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback("kkowoUI_CoreHUD_Unlock", nil)
    end
    if M.UnregisterTextTick then
        M.UnregisterTextTick(RANGE_TICK_KEY)
    end
    HidePetFeedMenu()
    if CH.SetTargetCastEnabled then CH.SetTargetCastEnabled(false) end
    if CH.ReleaseTargetAuras then CH.ReleaseTargetAuras() end
    if CH.petFrame then
        if CH.petFrame._iconBox and CH.petFrame._iconBox._unhappyAG then
            CH.petFrame._iconBox._unhappyAG:Stop()
            if CH.petFrame._iconBox._unhappyGlow then CH.petFrame._iconBox._unhappyGlow:Hide() end
        end
        CH.petFrame._kkOutOfRange = false
        if CH.petFrame._hpBar and CH.petFrame._hpBar._flow then CH.petFrame._hpBar._flow:SetEnabled(false) end
        if CH.petFrame._ppBar and CH.petFrame._ppBar._flow then CH.petFrame._ppBar._flow:SetEnabled(false) end
        CH.petFrame:Hide()
    end
    if CH.topTargetFrame then
        CH.topTargetFrame._kkOutOfRange = false
        if CH.topTargetFrame._hpBar and CH.topTargetFrame._hpBar._flow then CH.topTargetFrame._hpBar._flow:SetEnabled(false) end
        if CH.topTargetFrame._ppBar and CH.topTargetFrame._ppBar._flow then CH.topTargetFrame._ppBar._flow:SetEnabled(false) end
        if CH.topTargetFrame._totBar and CH.topTargetFrame._totBar._flow then CH.topTargetFrame._totBar._flow:SetEnabled(false) end
        CH.topTargetFrame:Hide()
    end
    if CH.euiTrailPlayer then CH.euiTrailPlayer:SetEnabled(false) end
    if CH.euiTrailTarget then CH.euiTrailTarget:SetEnabled(false) end
    if CH.CleanupTargetPlate then CH.CleanupTargetPlate() end
    SyncManaRegenSpark()
    SyncEUISmoothing()
    SyncHiddenEUIFrames()
    if CH.EnsureTopRightAurasRestored then CH.EnsureTopRightAurasRestored() end
    CH.SyncClickLayers()
end

function mod:OnRefresh()
    ApplyLayoutAndTheme()
end

function mod:OnThemeChanged()
    ApplyLayoutAndTheme()
end

-- 供低血量预警模块触发血条微频警报脉冲
function mod:SetLowHealthPulse(active, suppressSave)
    if not suppressSave then
        self._wantLowHealthPulse = active == true
    end
    if not (CH.coreFrame and CH.coreFrame._hpWing) then return end
    local ag = M.EnsurePulseAlpha(CH.coreFrame._hpWing._bar, 0.55, 1.0, 0.72)
    if not ag then return end
    if not ag._kkLoopReg then
        ag._kkLoopReg = true
        M.RegisterLoopAnim(ag, function()
            return mod._active == true and mod._wantLowHealthPulse == true and not M.IsUnlockQuiet()
        end)
    end
    if active and not M.IsUnlockQuiet() then
        if not ag:IsPlaying() then ag:Play() end
    else
        if ag:IsPlaying() then ag:Stop() end
        CH.coreFrame._hpWing._bar:SetAlpha(1)
    end
end

-- 已移除冗余中央圆球：水平施法条自动恢复左侧圆角技能图标
function mod:IsOrbActive()
    return false
end

function mod:IsOrbCastRingActive()
    return false
end

function mod:GetAnchorFrame()
    return (CH.coreFrame and CH.coreFrame:IsShown()) and CH.coreFrame or nil
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "棱镜双翼",
        tooltip = "显示棱镜双翼血蓝条并隐藏 EUI 玩家头像，关闭即还原。",
        getValue = function() return db.showCoreHUD ~= false end,
        setValue = function(v) db.showCoreHUD = v == true; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "独立宠物条",
        tooltip = "显示宠物微舱并隐藏 EUI 宠物头像，关闭即还原。",
        getValue = function() return db.showPetFrame ~= false end,
        setValue = function(v) db.showPetFrame = v == true; ApplyLayoutAndTheme() end,
    }, {
        type = "toggle",
        text = "顶部目标条",
        tooltip = "显示顶部动作目标条与右上目标的目标，并隐藏 EUI 目标框。",
        getValue = function() return db.enableTopTarget ~= false end,
        setValue = function(v) db.enableTopTarget = v == true; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "双翼缩放",
        tooltip = "等比缩放棱镜双翼底盘、血蓝条与字体。",
        min = 0.70, max = 1.60, step = 0.05,
        disabled = function() return db.showCoreHUD == false end,
        getValue = function() return ResolveGroupScale(db, "wingsScale") end,
        setValue = function(v) db.wingsScale = v; ApplyLayoutAndTheme() end,
    }, {
        type = "slider",
        text = "目标条缩放",
        tooltip = "等比缩放顶部目标条与字号（首领自动叠大）。",
        min = 0.70, max = 1.60, step = 0.05,
        disabled = function() return db.enableTopTarget == false end,
        getValue = function() return ResolveGroupScale(db, "targetScale") end,
        setValue = function(v) db.targetScale = v; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "宠物条缩放",
        tooltip = "等比缩放宠物微舱、快乐度方槽与字体。",
        min = 0.70, max = 1.60, step = 0.05,
        disabled = function() return db.showPetFrame == false end,
        getValue = function() return ResolveGroupScale(db, "petScale") end,
        setValue = function(v) db.petScale = v; ApplyLayoutAndTheme() end,
    }, {
        type = "dropdown",
        text = "连击点位置",
        tooltip = "切换盗贼与猫德连击点细轨放在双翼上方或下方。",
        values = {
            above = "双翼上方",
            below = "双翼下方",
        },
        order = { "above", "below" },
        disabled = function() return db.showCoreHUD == false or db.showClassPower == false end,
        getValue = function() return (db.comboPosition == "above") and "above" or "below" end,
        setValue = function(v)
            db.comboPosition = v
            if CH.AnchorComboBar then CH.AnchorComboBar() end
            UpdateUpperRightClassPower()
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "dropdown",
        text = "宠物条对齐",
        tooltip = "一键把宠物微舱对齐到双翼上方、下方或左侧，仍可自由拖动。",
        values = {
            below = "双翼左下方",
            above = "双翼左上方",
            left  = "双翼左侧",
        },
        order = { "below", "above", "left" },
        disabled = function() return db.showPetFrame == false end,
        getValue = function() return db.petDockPreset or "below" end,
        setValue = function(v)
            db.petDockPreset = v
            ApplyPetDockPreset(v)
        end,
    }, {
        type = "dropdown",
        text = "回蓝节拍",
        tooltip = "在右翼蓝条内显示 5 秒回蓝规则与每 2 秒回蓝火花。",
        values = {
            ticks = "5秒规则 + 2秒回蓝（推荐）",
            fsr   = "仅5秒回蓝规则",
            off   = "关闭",
        },
        order = { "ticks", "fsr", "off" },
        getValue = function() return db.manaRegenSpark or "ticks" end,
        setValue = function(v) db.manaRegenSpark = v; SyncManaRegenSpark() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "目标显示减益",
        tooltip = "在顶部目标条下方优先显示自身与队友的减益图标。",
        disabled = function() return db.enableTopTarget == false end,
        getValue = function() return db.showTargetDebuffs ~= false end,
        setValue = function(v)
            db.showTargetDebuffs = v == true
            if CH.SyncTargetAuras then CH.SyncTargetAuras() end
        end,
    }, {
        type = "toggle",
        text = "目标显示增益",
        tooltip = "在顶部目标条下方显示目标增益，怪物与队友均支持。",
        disabled = function() return db.enableTopTarget == false end,
        getValue = function() return db.showTargetBuffs ~= false end,
        setValue = function(v)
            db.showTargetBuffs = v == true
            if CH.SyncTargetAuras then CH.SyncTargetAuras() end
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "目标施法条",
        tooltip = "目标条下方显示读条：可打断金色，不可打断灰色带锁，被打断闪红。",
        disabled = function() return db.enableTopTarget == false end,
        getValue = function() return db.showTargetCastbar ~= false end,
        setValue = function(v)
            db.showTargetCastbar = v == true
            ApplyTargetGeometry(true)
            if CH.SetTargetCastEnabled then CH.SetTargetCastEnabled(mod._active) end
        end,
    }, blank)
    y = y - h

    local TARGET_RULE_UI = {
        { label = "普通怪", suffix = "Normal" },
        { label = "精英怪", suffix = "Elite"  },
        { label = "首领",   suffix = "Boss"   },
        { label = "NPC",    suffix = "Npc"    },
        { label = "其它怪", suffix = "Other"  },
        { label = "玩家",   suffix = "Player" },
    }
    -- 3 个预设一次写入 12 项（6 类目标 × 显示方式/大小）；与任何预设都不一致时显示「自定义」
    _, h = W:DualRow(parent, y, {
        type = "dropdown",
        text = "目标条预设",
        tooltip = "一键设置 6 类目标的显示方式与大小，也可在下方逐项微调。",
        values = {
            minimal  = "简洁（小怪只看姓名板）",
            balanced = "均衡（推荐默认）",
            boss     = "首领强化（小怪缩小）",
            custom   = "自定义（见下方逐项设置）",
        },
        order = { "minimal", "balanced", "boss", "custom" },
        disabled = function() return db.enableTopTarget == false end,
        getValue = function() return CH.DetectTargetPreset(db) end,
        setValue = function(v)
            if CH.ApplyTargetPreset(db, v) and mod._active then ApplyLayoutAndTheme() end
        end,
    }, blank)
    y = y - h

    local function buildTargetRules(w, p, curY)
        local _, rh
        for _, rule in ipairs(TARGET_RULE_UI) do
            local modeKey = "targetMode" .. rule.suffix
            local sizeKey = "targetSize" .. rule.suffix
            local simpleMode = (rule.suffix == "Normal" or rule.suffix == "Npc")
            _, rh = w:DualRow(p, curY, {
                type = "dropdown",
                text = rule.label .. "显示",
                tooltip = simpleMode
                    and "仅姓名板：隐藏顶部目标条；姓名板 + 目标条：两者都显示。"
                    or "仅姓名板藏目标条；仅目标条压暗该目标姓名板；两者同时显示。",
                values = simpleMode
                    and { plate = "仅姓名板", both = "姓名板 + 目标条" }
                    or  { plate = "仅姓名板", bar = "仅目标条", both = "姓名板 + 目标条" },
                order = simpleMode and { "plate", "both" } or { "plate", "bar", "both" },
                getValue = function()
                    local v = db[modeKey] or "both"
                    return (simpleMode and v == "bar") and "both" or v
                end,
                setValue = function(v)
                    db[modeKey] = v
                    if mod._active then ApplyLayoutAndTheme() end
                end,
            }, {
                type = "dropdown",
                text = rule.label .. "大小",
                tooltip = "设置该类目标条大小：紧凑、标准、醒目三档。",
                values = { small = "紧凑 (90%)", std = "标准 (100%)", large = "醒目 (125%)" },
                order = { "small", "std", "large" },
                disabled = function() return (db[modeKey] or "both") == "plate" end,
                getValue = function() return db[sizeKey] or (rule.suffix == "Boss" and "large" or "std") end,
                setValue = function(v)
                    db[sizeKey] = v
                    if mod._active then ApplyLayoutAndTheme() end
                end,
            })
            curY = curY - rh
        end
        return curY
    end
    y = F.BuildCollapsibleSection("coreHUD:targetRules", "按目标类型逐项设置", W, parent, y, buildTargetRules, blank)

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "休息星蓝边",
        tooltip = "主城或旅店脱战时，双翼边框与中央光棱柔和亮起星蓝色。",
        disabled = function() return db.showCoreHUD == false end,
        getValue = function() return db.restedIndicator ~= false end,
        setValue = function(v) db.restedIndicator = v == true; if mod._active then UpdatePrismState(false, true) end end,
    }, {
        type = "toggle",
        text = "超距淡出",
        tooltip = "目标或宠物超出距离时整框柔和淡至半透明。",
        getValue = function() return db.rangeFade ~= false end,
        setValue = function(v) db.rangeFade = v == true; if mod._active then SyncRangeFadeTicker() end end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "仇恨锁头预警",
        tooltip = "高仇恨或敌对目标转向自己时，左翼与目标的目标亮红光。",
        getValue = function() return db.threatEdgeGlow ~= false end,
        setValue = function(v)
            db.threatEdgeGlow = v == true
            db.totLockHighlight = v == true
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
            UpdateTargetOfTarget(true)
        end,
    }, {
        type = "toggle",
        text = "低蓝喂宠提醒",
        tooltip = "法力低于 25% 时右翼蓝光脉动，宠物不开心时方槽微闪。",
        getValue = function() return db.lowManaPulse ~= false end,
        setValue = function(v)
            db.lowManaPulse = v == true
            db.petUnhappyPulse = v == true
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
            UpdatePetHUD(true)
        end,
    })
    y = y - h

    local function buildAdv(w, p, curY)
        local _, rh
        _, rh = w:DualRow(p, curY, {
            type = "dropdown",
            text = "双翼数值格式",
            tooltip = "设置双翼血蓝的数值与百分比排布，怒气和能量仅显示数值。",
            values = {
                mirror       = "镜像靠内（左 % | 血，右 蓝 | %）",
                num_pct      = "数字 | 百分比",
                pct_num      = "百分比 | 数字",
                mirror_outer = "镜像靠外（左 血 | %，右 % | 蓝）",
                num          = "仅显示数字",
                pct          = "仅显示百分比",
            },
            order = { "mirror", "num_pct", "pct_num", "mirror_outer", "num", "pct" },
            getValue = function() return db.wingTextFormat or "mirror" end,
            setValue = function(v) db.wingTextFormat = v; ApplyLayoutAndTheme() end,
        }, {
            type = "dropdown",
            text = "双翼数值位置",
            tooltip = "选择双翼数值靠中央光棱、条内居中或外侧两端显示。",
            values = {
                inner  = "紧贴中央光棱两侧",
                center = "双翼条内居中",
                outer  = "双翼外侧两端",
            },
            order = { "inner", "center", "outer" },
            getValue = function() return db.wingTextAnchor or "inner" end,
            setValue = function(v) db.wingTextAnchor = v; ApplyLayoutAndTheme() end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "数值内嵌",
            tooltip = "把血蓝数值嵌在双翼条内，关闭则显示在条上方。",
            getValue = function() return db.textInsideBars ~= false end,
            setValue = function(v) db.textInsideBars = v == true; ApplyLayoutAndTheme() end,
        }, {
            type = "toggle",
            text = "显示连击点",
            tooltip = "盗贼与猫德按需显示连击点分格细轨。",
            getValue = function() return db.showClassPower ~= false end,
            setValue = function(v)
                db.showClassPower = v == true
                db.showUpperClassPower = v == true
                UpdateUpperRightClassPower()
            end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "掉血延迟残影",
            tooltip = "受击掉血时留出半透明残影并平滑追赶，不遮挡护盾。",
            getValue = function() return db.showTrail ~= false end,
            setValue = function(v) db.showTrail = v == true; ApplyLayoutAndTheme() end,
        }, {
            type = "slider",
            text = "残影延迟",
            min = 0.08, max = 0.35, step = 0.02,
            disabled = function() return db.showTrail == false end,
            getValue = function() return F.PlainNumber(db.trailDelay, 0.16) or 0.16 end,
            setValue = function(v) db.trailDelay = v; ApplyLayoutAndTheme() end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "slider",
            text = "单翼宽度",
            min = 100, max = 180, step = 4,
            disabled = function() return db.showCoreHUD == false end,
            getValue = function() return F.PlainNumber(db.wingWidth, 142) or 142 end,
            setValue = function(v) db.wingWidth = math_floor(v + 0.5); ApplyLayoutAndTheme() end,
        }, {
            type = "slider",
            text = "血蓝条高度",
            min = 14, max = 28, step = 1,
            disabled = function() return db.showCoreHUD == false end,
            getValue = function() return F.PlainNumber(db.barHeight, 20) or 20 end,
            setValue = function(v) db.barHeight = math_floor(v + 0.5); ApplyLayoutAndTheme() end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "框体可点击",
            tooltip = "允许左键选中与右键开菜单，关闭后鼠标直接穿透。",
            getValue = function() return db.clickableHUD ~= false end,
            setValue = function(v) db.clickableHUD = v == true; CH.SyncClickLayers() end,
        }, {
            type = "toggle",
            text = "解锁藏冗余框",
            tooltip = "解锁界面时隐藏已被接管的 EUI 占位框，关闭即恢复。",
            getValue = function() return db.suppressExtraUnlockFrames ~= false end,
            setValue = function(v) db.suppressExtraUnlockFrames = v == true; InstallEUIUnlockSuppression() end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "toggle",
            text = "保留原头像",
            tooltip = "同时保留 EUI 原生头像，方便对比布局。",
            getValue = function() return db.keepOriginalEUI == true end,
            setValue = function(v) db.keepOriginalEUI = v == true; SyncHiddenEUIFrames() end,
        }, blank)
        curY = curY - rh
        return curY
    end

    if type(F.BuildAdvancedSection) == "function" then
        y = F.BuildAdvancedSection("coreHUD", W, parent, y, buildAdv, blank)
    else
        y = buildAdv(W, parent, y)
    end
    return y
end
