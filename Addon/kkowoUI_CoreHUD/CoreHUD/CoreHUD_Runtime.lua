----------------------------------------------------------------------
--  kkowoUI_CoreHUD — CoreHUD/CoreHUD_Runtime.lua
--  数据实时刷新、EUI 原框体无损隐藏与安全点击层、生命周期与 /kk 选项面板
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local CH = F._CoreHUD
if not CH then return end

local ipairs, math_abs, math_floor, math_max, math_min, pairs, pcall, select, tostring, type =
    ipairs, math.abs, math.floor, math.max, math.min, pairs, pcall, select, tostring, type
local CreateFrame = CreateFrame
local GetTime = GetTime
local C_Timer = C_Timer
local InCombatLockdown = InCombatLockdown

local ST = F.StyleTokens
local M = F.Motion
local mod = CH.mod
local SWING_ENUM = CH.SWING_ENUM
local IsPermanentOrAspectSpell = CH.IsPermanentOrAspectSpell
local GetSpellCastTimeSafe, GetSpellCooldownSafe = CH.GetSpellCastTimeSafe, CH.GetSpellCooldownSafe
local GetSpellIconSafe, GetSpellNameSafe = CH.GetSpellIconSafe, CH.GetSpellNameSafe
local ResolveWingTextModes, SetHealthText, SetPowerText = CH.ResolveWingTextModes, CH.SetHealthText, CH.SetPowerText
local UnitExistsSafe = CH.UnitExistsSafe
local swingState, orbState, trState = CH.swingState, CH.orbState, CH.trState
local hiddenEUI, alphaGuardedEUI, euiHiddenByUs, euiWatchRemoved = CH.hiddenEUI, CH.alphaGuardedEUI, CH.euiHiddenByUs, CH.euiWatchRemoved
local GetBarRadius, ApplyWingStyle = CH.GetBarRadius, CH.ApplyWingStyle
local UpdateOrbAmbientGlow, UpdateOrbAppearance, UpdateIdleFade = CH.UpdateOrbAmbientGlow, CH.UpdateOrbAppearance, CH.UpdateIdleFade
local SetOrbTimerArc, SetCombatBadge = CH.SetOrbTimerArc, CH.SetCombatBadge
local SyncTopRightAuraDedupe, UpdateCombatAuras = CH.SyncTopRightAuraDedupe, CH.UpdateCombatAuras
local SyncUpperSwingVisual, UpdateUpperRightClassPower = CH.SyncUpperSwingVisual, CH.UpdateUpperRightClassPower
local BuildCoreHUD, BuildPetHUD, BuildTopTargetHUD, HidePetFeedMenu = CH.BuildCoreHUD, CH.BuildPetHUD, CH.BuildTopTargetHUD, CH.HidePetFeedMenu

----------------------------------------------------------------------
--  4) 数据刷新（核心血蓝、宠物、顶部目标、EUI 原框体残影）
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
        -- 数值或血量上限为机密值：若标志字段明文可用则仅暴击触发；标志也不可读时退化为 0.35s 限流半透轻闪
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

-- 无限服蓝条 5 秒规则 + 2 秒回蓝节拍火花（自建轻量 0-OnUpdate、12.x 机密安全控制器）
-- • 火花建在 ppWing 外层圆角宿主下并共用 1px 内缩圆角遮罩（不改 ppWing._bar 的 SetClipsChildren），零溢出
-- • 脱战明文满蓝瞬间立即 Idle() 隐藏，零 2 秒空扫；副本战斗机密态用 C_CurveUtil 阶跃曲线在 GPU 侧满蓝瞬间透明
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
    local mt = CH.coreFrame and CH.coreFrame._manaTopWing
    if mt then
        mt:Hide()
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
    -- 副本战斗机密蓝量：交由 GPU 阶跃曲线控制 gateFrame 透明度，满蓝当帧归零、零 Lua 读取机密值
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
        -- 5 秒规则期：冷白浅蓝光
        sp:SetVertexColor(0.78, 0.92, 1.00, 0.85)
    else
        -- 2 秒精神/喝水快速回蓝期：明快淡青白脉冲光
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
        if CH.coreFrame and CH.coreFrame._manaTopWing then
            CH.coreFrame._manaTopWing:Hide()
        end
        return
    end
    ApplyManaRegenSparkTint()
    ov:Show()
    local imm = _G.Enum and _G.Enum.StatusBarInterpolation and _G.Enum.StatusBarInterpolation.Immediate or nil
    local elapsedDir = _G.Enum and _G.Enum.StatusBarTimerDirection and _G.Enum.StatusBarTimerDirection.ElapsedTime or nil
    if mrState.durObj and type(ov.SetTimerDuration) == "function" then
        pcall(ov.SetTimerDuration, ov, mrState.durObj, imm, elapsedDir)
    end
    -- 同步驱动蓝条上方右侧「5秒规则 / 2秒回蓝节拍」对称指示条（0 OnUpdate，满蓝或停用自动隐藏）
    local mt = CH.coreFrame and CH.coreFrame._manaTopWing
    if mt and mt._isManaTopMode and mt._bar then
        if mrState.inWindow then
            ApplyCachedBarGradient(mt._bar, 0.72, 0.48, 0.92, 0.96, 0.78, 1.00, 0.96, false)
        else
            ApplyCachedBarGradient(mt._bar, 0.22, 0.62, 0.94, 0.56, 0.96, 1.00, 0.96, false)
        end
        mt:Show()
        if mrState.durObj and type(mt._bar.SetTimerDuration) == "function" then
            pcall(mt._bar.SetTimerDuration, mt._bar, mrState.durObj, imm, elapsedDir)
        else
            mt._bar:SetMinMaxValues(0, 1)
            mt._bar:SetValue(mrState.inWindow and 0.65 or 0.85)
        end
    elseif mt then
        mt:Hide()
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

        -- 3 层极简非鼠子结构，挂在 ppWing 外层圆角宿主下，不改 ppWing / bar 任何尺寸与 SetClipsChildren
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

        local h = F.PlainNumber(ppWing.GetHeight and ppWing:GetHeight(), 16) or 16
        local rad = GetBarRadius(h)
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
    -- 彻底解绑旧版 EUI 托管（若存在）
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
        local bgA = (r1 + g1 + b1 < 0.25) and 0.34 or 0.42
        CH.coreFrame._ppWing._bg:SetVertexColor(r1 * 0.16 + 0.06, g1 * 0.16 + 0.06, b1 * 0.16 + 0.08, bgA)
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
        if CH.petFrame._rangeBadge then CH.petFrame._rangeBadge:Hide() end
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

    -- 宠物快乐度图标（猎人优先，其它宠物自动显示头像）+ 不开心(1)温和琥珀脉冲提醒
    local happy = _G.C_PetInfo and _G.C_PetInfo.GetPetHappiness and F.PlainNumber(_G.C_PetInfo.GetPetHappiness(), nil)
        or (_G.GetPetHappiness and F.PlainNumber(_G.GetPetHappiness(), nil))
    local ib = CH.petFrame._iconBox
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
    if ib and ib._unhappyGlow then
        local wantPulse = (happy == 1) and (db.petUnhappyPulse ~= false) and (not M.IsUnlockQuiet())
        if wantPulse then
            ib._unhappyGlow:Show()
            if ib._unhappyAG and not ib._unhappyAG:IsPlaying() then ib._unhappyAG:Play() end
            ST.ApplyRoundedBorder(ib, 5, 0.98, 0.54, 0.22, 0.96, 4)
        else
            if ib._unhappyAG and ib._unhappyAG:IsPlaying() then ib._unhappyAG:Stop() end
            ib._unhappyGlow:Hide()
            local over = false
            if ib.IsMouseOver then
                local okOver, isOver = pcall(ib.IsMouseOver, ib)
                if okOver and not F.IsSecret(isOver) and isOver == true then over = true end
            end
            if not over then
                ST.ApplyRoundedBorder(ib, 5, 0.02, 0.022, 0.03, 0.95, 4)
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
        local wasShown = tot:IsShown()
        local wasTargetingMe = tot._targetingMe == true
        tot._targetingMe = false
        tot._lastLockMe = nil
        tot._nameText:SetText("")
        tot:Hide()
        if wasShown and CH.UpdateTargetAuraWidth then
            CH.UpdateTargetAuraWidth(false)
        end
        if wasTargetingMe and CH.UpdateThreatAndManaGlow then
            CH.UpdateThreatAndManaGlow()
        end
        return
    end
    local wasShown = tot:IsShown()
    tot:Show()
    if (not wasShown) and CH.UpdateTargetAuraWidth then
        CH.UpdateTargetAuraWidth(true)
    end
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
    -- 胶囊内文字叠加在渐变血条上，用高对比度纯白 + 柔和阴影确保任何职业色下清晰可读
    tot._nameText:SetTextColor(0.98, 0.99, 1.00, 1)

    -- 提案 #9：敌对目标正在看自己（targettarget == player）时，胶囊边框亮起珊瑚红锁定微光并联动左翼 OT 预警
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
        local rad = GetBarRadius(F.PlainNumber(tot:GetHeight(), 14) or 14)
        if targetingMe then
            ST.ApplyRoundedBorder(tot, rad, 1.00, 0.28, 0.30, 0.98, 6)
            if tot._arrow then tot._arrow:SetVertexColor(1.00, 0.42, 0.38, 1) end
        else
            ST.ApplyRoundedBorder(tot, rad, 0.05, 0.06, 0.09, 0.86, 6)
            if tot._arrow then tot._arrow:SetVertexColor(0.96, 0.98, 1.00, 0.94) end
        end
    end
    if CH.UpdateThreatAndManaGlow then
        CH.UpdateThreatAndManaGlow()
    end
end
CH.UpdateTargetOfTarget = UpdateTargetOfTarget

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
            if CH.topTargetFrame._rangeBadge then CH.topTargetFrame._rangeBadge:Hide() end
            if F.Theme and F.Theme.StopFade then F.Theme.StopFade(CH.topTargetFrame, 1) end
            CH.topTargetFrame:Hide()
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        else
            local wasShown = CH.topTargetFrame:IsShown()
            if isTargetSwitch == true then
                -- 换目标时不再做整框淡入/滑入：整框 alpha 从 0.72→1 会被看成“目标条闪一下”，
                -- 和条内流光叠在一起更像闪断。目标条只负责持续流光，出现/切换都保持稳定。
                CH.topTargetFrame:Show()
            elseif instant and not wasShown then
                CH.topTargetFrame:SetAlpha(0)
                CH.topTargetFrame:Show()
                F.Theme.FadeTo(CH.topTargetFrame, 1.0, 0.10, false)
            else
                CH.topTargetFrame:Show()
            end
            local hp = _G.UnitHealth and _G.UnitHealth("target")
            if type(hp) == "nil" then hp = 0 end
            local mx = _G.UnitHealthMax and _G.UnitHealthMax("target")
            if type(mx) == "nil" then mx = 1 end
            local hpBar = CH.topTargetFrame._hpBar._bar
            local trail = CH.topTargetFrame._hpBar._trail
            if trail then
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
            UpdateBarSparkVis(CH.topTargetFrame._hpBar, hp, mx, not instant)
            if CH.topTargetFrame._hpBar._healPred then
                CH.topTargetFrame._hpBar._healPred:QueueUpdate("target", instant)
            end
            local r1, g1, b1, r2, g2, b2 = ST.GetUnitGradient("target")
            ApplyCachedBarGradient(hpBar, r1, g1, b1, r2, g2, b2, 0.98, false)

            local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("target"), 0) or 0
            local pCur = _G.UnitPower and _G.UnitPower("target", pType)
            if type(pCur) == "nil" then pCur = 0 end
            local pMx = _G.UnitPowerMax and _G.UnitPowerMax("target", pType)
            if type(pMx) == "nil" then pMx = 1 end
            local plainPMx = F.PlainNumber(pMx, nil)
            local ppHolder = CH.topTargetFrame._ppBar
            local showPP = (plainPMx == nil) or (plainPMx > 0)
            if ppHolder:IsShown() ~= showPP then
                ppHolder:SetShown(showPP)
            end
            if showPP then
                local ppBar = ppHolder._bar
                local ptChanged = (ppBar._kkLastPowerType ~= nil and ppBar._kkLastPowerType ~= pType)
                ppBar._kkLastPowerType = pType
                SetHUDMainBar(ppBar, pCur, pMx, "target", instant, ptChanged)
                local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pType)
                ApplyCachedBarGradient(ppBar, pr1, pg1, pb1, pr2, pg2, pb2, 0.98, false)
            end

            -- 目标血条固定现代双区排版：正中间显示当前血量数字，最右侧独立显示百分比（12.1 机密值全兼容）
            SetHealthText(CH.topTargetFrame._hpText, "target", "num")
            if CH.topTargetFrame._hpPctText then
                SetHealthText(CH.topTargetFrame._hpPctText, "target", "pct")
            end
            local rawName = _G.UnitName and _G.UnitName("target")
            local tName = F.PlainString(rawName, nil)
            local tLvl = _G.UnitLevel and F.PlainNumber(_G.UnitLevel("target"), nil)
            local lvlStr = (tLvl and tLvl > 0) and tostring(tLvl) or (tLvl == -1 and "??" or "")
            if tName then
                CH.topTargetFrame._nameText:SetText(lvlStr ~= "" and (tName .. " · " .. lvlStr) or tName)
            elseif type(rawName) ~= "nil" then
                pcall(CH.topTargetFrame._nameText.SetText, CH.topTargetFrame._nameText, rawName)
            end
            CH.topTargetFrame._nameText:SetTextColor(CH.UnitNameColor("target", 0.98, 0.99, 1.00))

            if _G.SetPortraitTexture and CH.topTargetFrame._portrait then
                pcall(_G.SetPortraitTexture, CH.topTargetFrame._portrait._tex, "target")
                ST.NotifyTextureChanged(CH.topTargetFrame._portrait._tex)
            end
            UpdateTargetOfTarget(instant)
        end
        if instant and CH.SyncTargetAuras then
            CH.SyncTargetAuras()
        end
    end

    -- 「仅目标条」模式：目标姓名板临时压透明；其它模式/关闭目标条时立刻还原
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
            -- 只在 EUI 当前让目标框完全可见时补一个微淡入：EUI 的「仅悬停 / 仅战斗显示」与距离淡隐
            -- 都是用透明度实现的，透明度不是 1（或是保密值）时绝不把它强行拉满
            local curA = tf and tf.GetAlpha and F.PlainNumber(tf:GetAlpha(), nil) or nil
            if tf and tf:IsShown() and not hiddenEUI.target and not tf._euiVisDriver
                and curA and curA >= 0.99 then
                tf:SetAlpha(0.15)
                F.Theme.FadeTo(tf, 1.0, 0.10, false)
            end
        end
    end
end
CH.UpdateTopTargetHUD = UpdateTopTargetHUD

----------------------------------------------------------------------
--  5) EUI 原生单位框体残影挂钩与可选联动隐藏（战斗安全、可无损还原）
----------------------------------------------------------------------
local SyncHiddenEUIFrames -- 前向声明
local InstallEUIUnlockSuppression -- 前向声明

-- EUI 玩家/目标框体平滑联动：仅在 fx_smoothMain 开启时写入 smoothing，关闭或停用时完整还原用户 EUI 原值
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
    -- 12.x 距离淡隐会走 SetAlphaFromBoolean 绕过 SetAlpha 钩子（召唤宠物/距离刷新后直接把框体拉回 1）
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

local function IsPlayerInCombatSafe()
    if _G.InCombatLockdown and _G.InCombatLockdown() then return true end
    if _G.UnitAffectingCombat then
        local ok, cbt = pcall(_G.UnitAffectingCombat, "player")
        if ok and not F.IsSecret(cbt) and cbt == true then return true end
    end
    return false
end

-- EUI 解锁模式会把「正常运行中被 kkowoUI 接管的 EUI 框体」也摆出来让你拖。
-- 这些框体在正常界面里根本看不见，继续出现只会挡住真正要调的 kkowoUI 元素。
-- 这里只给 EUI 已注册的玩家/宠物/目标/目标的目标元素加一个只读 isHidden 包装，
-- 不删除注册、不改 EUI 设置；关掉 kkowo 对应模块或打开「保留原始 EUI」就自动恢复。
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
        return db.showUpperClassPower ~= false
    end
    return false
end

local function IsInactiveEUIPlaceholder(key, elem)
    local db = mod:GetDB()
    if db.suppressExtraUnlockFrames == false or db.keepOriginalEUI == true then return false end
    if type(key) ~= "string" then return false end
    -- 未启用的 Boss 占位或空 CDM 占位条仅在未配置任何法术且当前无实体时压制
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
                if IsInactiveEUIPlaceholder(key, elem) then return true end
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
    -- 只要 kkowoUI 接管了目标显示（含「仅姓名板」），EUI 目标框与目标的目标都必须一起让位。
    -- 以前只在 GetTargetBarVisible()==true 时隐藏，导致「普通怪=仅姓名板」时 EUI 目标框又冒出来。
    local wantHide = {
        player       = autoHide and (db.showCoreHUD ~= false),
        pet          = autoHide and (db.showPetFrame ~= false),
        target       = autoHide and targetOwnedByKkowo,
        targettarget = autoHide and targetOwnedByKkowo,
    }

    local combatNow = (_G.InCombatLockdown and _G.InCombatLockdown()) == true
    -- SetAlpha 战斗内也 100% 安全，但若战斗中首次隐藏尚未关鼠的 EUI 框体，跳过 Alpha=0 等脱战原子 Hide+关鼠，防隐形吃点击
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

    -- 脱战安全窗口：注销单位监视 + Hide + 鼠标穿透，杜绝「召唤宠物」或切目标把 EUI 原版框体重新唤出。
    -- 只还原本模块确实动过的框体；EUI 用属性驱动（state-visibility，如「仅战斗中显示」）管显隐的框体
    -- 只靠透明度与鼠标穿透隐藏，绝不叠加 RegisterUnitWatch 抢 EUI 的显隐控制。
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
                        -- EUI 里停用玩家框时它没有 unit：这种情况绝不把空框体重新显示出来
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
--  5b) 安全点击层：新版 HUD 本身是普通框体（战斗中可自由淡入淡出、显隐），EUI 原框体被收起并穿透鼠标后，
--      用 SecureUnitButton 补回「左键选中 / 右键单位菜单 / 点击施法」。
--      点击层挂在 UIParent 上、只按屏幕坐标对齐 HUD，绝不锚定到 HUD 内部框体——
--      否则 HUD 在战斗中改布局会被判定为移动受保护框体而被拦截。显隐交给 RegisterUnitWatch。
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
        if CH.coreFrame and CH.coreFrame:IsShown() then return CH.coreFrame._hpWing, CH.coreFrame._ppWing end
    elseif key == "pet" then
        -- 猎人左侧宠物快乐度按钮独立承担点击喂食，点击选中层只覆盖右侧血蓝条
        if CH.petFrame and F.GetPlayerClass() == "HUNTER" and CH.petFrame._hpBar and CH.petFrame._ppBar then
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
    -- 目标/目标的目标点击层在战斗中无法动态注册 UnitWatch，只要任意目标类型启用了目标条即常备点击层
    if CH.HasAnyTargetBarEnabled then return CH.HasAnyTargetBarEnabled() == true end
    return db.enableTopTarget ~= false
end

-- 把若干区域的并集换算成 UIParent 坐标（任一边为保密值 / 未布局时返回 nil，保持上次位置）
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
    btn:SetFrameLevel(11) -- 低于 HUD 光环图标（可悬停取消），高于场景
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
        -- 12.0.7+ 的 togglemenu 有门控：沿用 EUI 已验证的安全菜单代理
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
        -- 刚改过锚点 / 尺寸的 HUD 下一帧才完成布局，再对齐一次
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

local function ApplyTargetGeometry(forceStyle)
    local f = CH.topTargetFrame
    if not f then return end
    local db = mod:GetDB()
    local userTS = ResolveGroupScale(db, "targetScale")
    local preset = (CH.GetTargetBarScale and CH.GetTargetBarScale("target")) or 1
    -- 解除旧版 320/256=1.25 死上限：Boss 相对放大倍率与用户独立缩放自由叠加（最高保护 2.0x）
    local ts = math_max(0.70, math_min(2.00, userTS * preset))
    local prevTS = f._kkTargetScale
    if not forceStyle and prevTS and math_abs(prevTS - ts) < 0.005 then
        return
    end
    f._kkTargetScale = ts

    -- 真·无损几何等比缩放：框体本身锁 SetScale(1)，按倍率重算全部像素尺寸与重采样字号
    f:SetScale(1)
    local tW = ScalePx(256, ts, 160)
    local tHpH = ScalePx(18, ts, 12)
    local tPpH = ScalePx(5, ts, 4)
    local tGap = ScalePx(2, ts, 1)
    local tNameFont = math_max(9, math_min(20, ScalePx(11, ts, 9)))
    local tHpFont = math_max(9, math_min(20, ScalePx(11, ts, 9)))
    local tPctFont = math_max(8, math_min(18, ScalePx(10, ts, 8)))
    local tTotFont = math_max(8, math_min(16, ScalePx(10, ts, 8)))
    local tPortSz = ScalePx(34, ts, 22)
    local tTotW = ScalePx(98, ts, 68)
    local tTotH = ScalePx(14, ts, 10)
    local tTotalH = tHpH + tPpH + tGap + tNameFont + ScalePx(7, ts, 5)

    f:SetSize(tW, tTotalH)
    f._ppBar:SetSize(tW, tPpH)
    f._hpBar:SetSize(tW, tHpH)
    f._hpBar:ClearAllPoints()
    f._hpBar:SetPoint("BOTTOMLEFT", f._ppBar, "TOPLEFT", 0, tGap)

    if f._portrait then
        f._portrait:SetSize(tPortSz, tPortSz)
        f._portrait:ClearAllPoints()
        f._portrait:SetPoint("RIGHT", f._hpBar, "LEFT", ScalePx(4, ts, 2), 0)
    end

    f._hpText:ClearAllPoints()
    f._nameText:ClearAllPoints()
    ST.ApplyText(f._hpText, tHpFont, 0.98, 0.99, 1.00, 1)
    ST.ApplyText(f._nameText, tNameFont, 0.98, 0.99, 1.00, 1)
    local pctPad = ScalePx(8, ts, 5)
    local pctW = ScalePx(52, ts, 36)
    f._hpText:SetPoint("CENTER", f._hpBar, "CENTER", 0, 0)
    f._hpText:SetWidth(math_max(60, tW - (pctW + pctPad) * 2))
    f._hpText:SetJustifyH("CENTER")
    if f._hpPctText then
        f._hpPctText:ClearAllPoints()
        ST.ApplyText(f._hpPctText, tPctFont, 0.94, 0.96, 1.00, 0.96)
        f._hpPctText:SetPoint("RIGHT", f._hpBar, "RIGHT", -pctPad, 0)
        f._hpPctText:SetWidth(pctW)
        f._hpPctText:SetJustifyH("RIGHT")
    end
    f._nameText:SetPoint("BOTTOM", f._hpBar, "TOP", 0, tGap)
    f._nameText:SetWidth(math_max(100, tW - 12))
    f._nameText:SetJustifyH("CENTER")

    if f._totBar then
        f._totBar:SetSize(tTotW, tTotH)
        f._totBar:ClearAllPoints()
        f._totBar:SetPoint("TOPRIGHT", f._ppBar, "BOTTOMRIGHT", ScalePx(14, ts, 6), -ScalePx(5, ts, 3))
        if f._totBar._arrow then
            local aSz = ScalePx(8, ts, 7)
            f._totBar._arrow:SetSize(aSz, aSz)
        end
        if f._totBar._nameText then
            ST.ApplyText(f._totBar._nameText, tTotFont, 0.98, 0.99, 1.00, 1)
        end
    end

    if f._auraHost then
        f._auraHost:ClearAllPoints()
        f._auraHost:SetPoint("TOPLEFT", f._ppBar, "BOTTOMLEFT", 0, -ScalePx(6, ts, 4))
        f._auraHost:SetHeight(ScalePx(52, ts, 36))
        if CH.UpdateTargetAuraWidth then
            CH.UpdateTargetAuraWidth(f._totBar and f._totBar:IsShown() == true)
        else
            f._auraHost:SetWidth(tW)
        end
    end

    local tr1, tg1, tb1, tr2, tg2, tb2 = ST.GetUnitGradient("target")
    if f._hpBar._flow then f._hpBar._flow._enabled = true end
    ApplyWingStyle(f._hpBar, tr1, tg1, tb1, tr2, tg2, tb2, GetBarRadius(tHpH))
    local tpt = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("target"), 0) or 0
    local tpr1, tpg1, tpb1, tpr2, tpg2, tpb2 = ST.GetPowerGradient(tpt)
    if f._ppBar._flow then f._ppBar._flow._enabled = true end
    ApplyWingStyle(f._ppBar, tpr1, tpg1, tpb1, tpr2, tpg2, tpb2, math_min(2, GetBarRadius(tPpH)))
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
    -- 缩放后立即以无延迟模式刷新一次目标数值与流光裁剪，避免放大瞬间蓝条未刷新
    if f:IsShown() and UnitExistsSafe("target") then
        UpdateTopTargetHUD(true, false)
    end
    -- Boss 1.25x 等预设变化后同步脱战点击区尺寸
    if CH.SyncClickLayers then CH.SyncClickLayers() end
end
CH.ApplyTargetGeometry = ApplyTargetGeometry

-- 提案 #2：目标 / 宠物超距平滑淡出（0.55）+ 角落微距离标（12.1 机密安全降级、零假阳性）
local RANGE_PROBES_BY_CLASS = {
    HUNTER      = { 3044, 75, 1978, 1130 },     -- 奥术射击 / 自动射击 / 毒蛇钉刺 / 猎人印记
    MAGE        = { 116, 133, 2136 },           -- 寒冰箭 / 火球术 / 火焰冲击
    WARLOCK     = { 686, 172, 980 },            -- 暗影箭 / 腐蚀术 / 痛苦诅咒
    PRIEST      = { 585, 589, 2050 },           -- 惩击 / 暗言术：痛 / 次级治疗术
    SHAMAN      = { 403, 8042, 331 },           -- 闪电箭 / 大地震击 / 治疗波
    DRUID       = { 5176, 8921, 5185 },         -- 愤怒 / 月火术 / 治疗之触
    PALADIN     = { 20271, 635, 879 },          -- 审判 / 圣光术 / 驱邪术
    WARRIOR     = { 100, 355, 78 },             -- 冲锋 / 嘲讽 / 英勇打击
    ROGUE       = { 1752, 2764, 3018 },         -- 邪恶攻击 / 投掷 / 射击
    DEATHKNIGHT = { 49576, 45477, 45462 },      -- 死亡之握 / 冰冷触摸 / 暗影打击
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
    -- CheckInteractDistance 在 Forever 战斗中受保护（BigWigs Proximity 同样用
    -- InCombatLockdown 关掉它）：战斗中跳过，退化为“在范围内”，不触发拦截事件。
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
        if frame._rangeBadge then frame._rangeBadge:Hide() end
        return
    end
    local out = IsUnitOutOfRangeSafe(unit)
    if out ~= frame._kkOutOfRange then
        frame._kkOutOfRange = out
        local targetA = out and math_min(oocAlpha, 0.55) or oocAlpha
        F.Theme.FadeTo(frame, targetA, out and 0.22 or 0.12, false)
    end
    if frame._rangeBadge then
        frame._rangeBadge:SetShown(out)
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
            local baseWingW = math_max(90, math_min(200, F.PlainNumber(db.wingWidth, 136) or 136))
            local baseBarH = math_max(12, math_min(26, F.PlainNumber(db.barHeight, 18) or 18))
            local baseOrbSz = math_max(34, math_min(58, F.PlainNumber(db.orbSize, 44) or 44))
            local wingW = ScalePx(baseWingW, ws, 70)
            local barH = ScalePx(baseBarH, ws, 10)
            local orbSz = ScalePx(baseOrbSz, ws, 26)
            local upperH = ScalePx(5, ws, 4)

            local orbHalfGap = math_floor(orbSz * 0.34)
            -- 真·无损几何缩放：核心双翼框体锁 SetScale(1.0)，绝不做模糊光栅拉伸
            CH.coreFrame:SetScale(1)
            CH.coreFrame:SetSize(wingW * 2 + orbHalfGap * 2, math_max(orbSz + 6, barH + ScalePx(insideBars and 22 or 34, ws, 18)))
            CH.coreFrame._hpWing:SetSize(wingW, barH)
            CH.coreFrame._ppWing:SetSize(wingW, barH)
            local wingY = -ScalePx(6, ws, 4)
            CH.coreFrame._hpWing:ClearAllPoints()
            CH.coreFrame._hpWing:SetPoint("RIGHT", CH.coreFrame, "CENTER", -orbHalfGap, wingY)
            CH.coreFrame._ppWing:ClearAllPoints()
            CH.coreFrame._ppWing:SetPoint("LEFT", CH.coreFrame, "CENTER", orbHalfGap, wingY)

            -- 数值文字位置：按真实几何倍率重采样字号，放大 1.6x 依然刀锋锐利
            local showOrb = (db.showOrb ~= false)
            local orbOverlap = showOrb and math_max(0, math_floor(orbSz * 0.5 + 0.5) - orbHalfGap) or 0
            local innerPad = orbOverlap + ScalePx(showOrb and 7 or 8, ws, 5)
            local outerPad = ScalePx(8, ws, 5)
            local textAnchor = db.wingTextAnchor or "inner"
            local availW = math_max(48, wingW - innerPad - outerPad)
            local centerShift = math_floor(orbOverlap * 0.5)

            local inFontSz = math_max(9, math_min(20, math_floor(barH * 0.62 + 0.5)))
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
                    CH.coreFrame._hpText:SetPoint("CENTER", CH.coreFrame._hpWing, "CENTER", -centerShift, 0)
                    CH.coreFrame._ppText:SetPoint("CENTER", CH.coreFrame._ppWing, "CENTER", centerShift, 0)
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
                local outY = ScalePx(9, ws, 6)
                if textAnchor == "outer" then
                    CH.coreFrame._hpText:SetJustifyH("LEFT")
                    CH.coreFrame._ppText:SetJustifyH("RIGHT")
                    CH.coreFrame._hpText:SetPoint("BOTTOMLEFT", CH.coreFrame._hpWing, "TOPLEFT", 2, outY)
                    CH.coreFrame._ppText:SetPoint("BOTTOMRIGHT", CH.coreFrame._ppWing, "TOPRIGHT", -2, outY)
                elseif textAnchor == "center" then
                    CH.coreFrame._hpText:SetJustifyH("CENTER")
                    CH.coreFrame._ppText:SetJustifyH("CENTER")
                    CH.coreFrame._hpText:SetPoint("BOTTOM", CH.coreFrame._hpWing, "TOP", -centerShift, outY)
                    CH.coreFrame._ppText:SetPoint("BOTTOM", CH.coreFrame._ppWing, "TOP", centerShift, outY)
                else
                    CH.coreFrame._hpText:SetJustifyH("RIGHT")
                    CH.coreFrame._ppText:SetJustifyH("LEFT")
                    CH.coreFrame._hpText:SetPoint("BOTTOMRIGHT", CH.coreFrame._hpWing, "TOPRIGHT", -innerPad, outY)
                    CH.coreFrame._ppText:SetPoint("BOTTOMLEFT", CH.coreFrame._ppWing, "TOPLEFT", innerPad, outY)
                end
            end

            local upperW = math_max(40, wingW - 4)
            CH.coreFrame._swingWing:SetSize(upperW, upperH)
            if db.showUpperSwing == false then
                CH.coreFrame._swingWing:Hide()
            end
            if CH.coreFrame._rightTopGroove then
                CH.coreFrame._rightTopGroove:SetSize(upperW, upperH)
                CH.coreFrame._rightTopGroove:Hide()
            end
            if CH.coreFrame._manaTopWing then
                CH.coreFrame._manaTopWing:SetSize(upperW, upperH)
                ApplyWingStyle(CH.coreFrame._manaTopWing, 0.22, 0.62, 0.94, 0.56, 0.96, 1.00, GetBarRadius(upperH))
            end
            CH.coreFrame._classPips:SetSize(upperW, upperH)
            CH.coreFrame._ohWing:SetSize(upperW, upperH)
            CH.coreFrame._orb:SetSize(orbSz, orbSz)
            if CH.coreFrame._orb._halo then
                CH.coreFrame._orb._halo:SetSize(orbSz * 1.55, orbSz * 1.55)
            end

            local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
            local rad = GetBarRadius(barH)
            CH.coreFrame._hpWing._bar._kkGradCache = nil
            CH.coreFrame._ppWing._bar._kkGradCache = nil
            if CH.coreFrame._hpWing._flow then CH.coreFrame._hpWing._flow._enabled = true end
            if CH.coreFrame._ppWing._flow then CH.coreFrame._ppWing._flow._enabled = true end
            ApplyWingStyle(CH.coreFrame._hpWing, r1, g1, b1, r2, g2, b2, rad)
            if CH.coreFrame._hpWing._trail then
                CH.coreFrame._hpWing._trail:SetDelay(db.trailDelay or 0.16)
                CH.coreFrame._hpWing._trail:SyncAnchor()
            end
            if CH.coreFrame._hpWing._spark then CH.coreFrame._hpWing._spark:SyncAnchor() end

            local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), 0) or 0
            local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pType)
            ApplyWingStyle(CH.coreFrame._ppWing, pr1, pg1, pb1, pr2, pg2, pb2, rad)
            if CH.coreFrame._ppWing._trail then CH.coreFrame._ppWing._trail:SyncAnchor() end
            if CH.coreFrame._ppWing._spark then CH.coreFrame._ppWing._spark:SyncAnchor() end
            SyncManaRegenSpark(pType)

            ApplyWingStyle(CH.coreFrame._swingWing, r1 * 0.85, g1 * 0.85, b1 * 0.85, r2, g2, b2, GetBarRadius(upperH))
            CH.coreFrame._swingWing._lastColorKey = "class"
            ApplyWingStyle(CH.coreFrame._ohWing, r1 * 0.72, g1 * 0.72, b1 * 0.72, r2 * 0.9, g2 * 0.9, b2 * 0.9, GetBarRadius(upperH))
            if CH.coreFrame._orb._ring then
                CH.coreFrame._orb._ring:SetVertexColor(0.08, 0.10, 0.14, 0.96)
            end

            if CH.coreFrame._orb._cd and CH.coreFrame._orb._cd.SetSwipeColor then
                pcall(CH.coreFrame._orb._cd.SetSwipeColor, CH.coreFrame._orb._cd, r2, g2, b2, 0.92)
            end
            local inCombat = IsPlayerInCombatSafe()
            SetCombatBadge(inCombat, false)

            UpdatePlayerHealth(true)
            UpdatePlayerPower(true)
            UpdateUpperRightClassPower()
            UpdateOrbAppearance(false)
            UpdateCombatAuras()
        else
            CH.swingTicker:Hide()
            SyncManaRegenSpark()
            SyncTopRightAuraDedupe(true)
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
        -- 真·无损几何等比缩放：宠物框体锁 SetScale(1.0)，同步重算宽高、头像与字号
        CH.petFrame:SetScale(1)
        local pW = ScalePx(156, ps, 110)
        local pBarW = ScalePx(130, ps, 90)
        local pHpH = ScalePx(16, ps, 11)
        local pPpH = ScalePx(4, ps, 3)
        local pFont = math_max(9, math_min(18, ScalePx(10, ps, 9)))
        local pTotalH = ScalePx(42, ps, 30)
        CH.petFrame:SetSize(pW, pTotalH)
        CH.petFrame._hpBar:SetSize(pBarW, pHpH)
        CH.petFrame._ppBar:SetSize(pBarW, pPpH)
        if CH.petFrame._iconBox then
            local hSz = ScalePx(22, ps, 16)
            CH.petFrame._iconBox:SetSize(hSz, hSz)
        end
        CH.petFrame._nameText:ClearAllPoints()
        CH.petFrame._hpText:ClearAllPoints()
        -- 统一版式：名字居中在血条上方，血量数字居中压在血条内
        ST.ApplyText(CH.petFrame._nameText, pFont, 0.96, 0.98, 1.00, 1)
        ST.ApplyText(CH.petFrame._hpText, pFont, 0.96, 0.98, 1.00, 1)
        CH.petFrame._nameText:SetPoint("BOTTOM", CH.petFrame._hpBar, "TOP", 0, ScalePx(2, ps, 1))
        CH.petFrame._nameText:SetWidth(math_max(72, pBarW - 4))
        CH.petFrame._nameText:SetJustifyH("CENTER")
        CH.petFrame._hpText:SetPoint("CENTER", CH.petFrame._hpBar, "CENTER", 0, 0)
        CH.petFrame._hpText:SetWidth(math_max(72, pBarW - 4))
        CH.petFrame._hpText:SetJustifyH("CENTER")
        local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
        if CH.petFrame._hpBar._flow then CH.petFrame._hpBar._flow._enabled = true end
        ApplyWingStyle(CH.petFrame._hpBar, r1, g1, b1, r2, g2, b2, GetBarRadius(pHpH))
        local pt = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("pet"), 2) or 2
        local pr1, pg1, pb1, pr2, pg2, pb2 = ST.GetPowerGradient(pt)
        if CH.petFrame._ppBar._flow then CH.petFrame._ppBar._flow._enabled = true end
        ApplyWingStyle(CH.petFrame._ppBar, pr1, pg1, pb1, pr2, pg2, pb2, GetBarRadius(pPpH))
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
    SyncTopRightAuraDedupe(true)
    CH.SyncClickLayers()
    UpdateIdleFade(true)
    if CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(true) end
    if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
    SyncRangeFadeTicker()
end

----------------------------------------------------------------------
--  6) 生命周期与事件注册（关闭时 0 事件 / 0 Ticker）
----------------------------------------------------------------------
local function MeasureOrbLatency()
    local lat = 0
    if orbState.castSentTime and orbState.castSentTime > 0 then
        local dt = GetTime() - orbState.castSentTime
        if dt > 0.005 and dt < 0.85 then lat = dt end
    end
    if lat <= 0 and _G.GetNetStats then
        local okN, _, _, _, lagWorld = pcall(_G.GetNetStats)
        local lw = okN and F.PlainNumber(lagWorld, 0) or 0
        if lw > 0 then lat = lw / 1000 end
    end
    return lat
end

local function OnCastBegin(isChannel, castGUID, spellID, isUpdate, retried)
    local fn = isChannel and _G.UnitChannelInfo or _G.UnitCastingInfo
    if not fn then return end
    local ok, name, _, tex, startMS, endMS, _, r7, r8, r9 = pcall(fn, "player")
    if not ok or type(tex) == "nil" then
        if isChannel and not isUpdate and not retried then
            C_Timer.After(0, function()
                if mod._active then OnCastBegin(true, castGUID, spellID, false, true) end
            end)
        end
        return
    end
    local pName = F.PlainString(name, nil)
    -- UnitChannelInfo 第 8 返为 spellID；UnitCastingInfo 第 9 返为 spellID
    local infoSid = isChannel and F.PlainNumber(r8, nil) or F.PlainNumber(r9, nil)
    local pSid = F.PlainNumber(spellID, nil) or infoSid
    if IsPermanentOrAspectSpell(pSid, pName) then return end
    local sMS = F.PlainNumber(startMS, nil)
    local eMS = F.PlainNumber(endMS, nil)
    local dur = (sMS and eMS and eMS > sMS) and ((eMS - sMS) / 1000)
        or ((CH.GetSpellCastTimeSafe and CH.GetSpellCastTimeSafe(pSid) or 0) / 1000)
    orbState.castActive = true
    orbState.castSpellID = pSid or (isUpdate and orbState.castSpellID or nil)
    orbState.castName = pName or (isUpdate and orbState.castName or nil)
    orbState.castIsChannel = isChannel == true
    orbState.castSchool = CH.GetSpellSchoolSafe and CH.GetSpellSchoolSafe(orbState.castName, orbState.castSpellID) or nil
    orbState.castDuration = dur
    if not isUpdate then
        orbState.castLatency = MeasureOrbLatency()
        orbState.castGUID = (not F.IsSecret(castGUID) and type(castGUID) ~= "nil") and castGUID or nil
        orbState.lastSpellIcon = nil
        orbState.lastSpellUntil = 0
        if not F.IsSecret(tex) then orbState.castIcon = tex end
        UpdateOrbAppearance(true)
        UpdateIdleFade(false)
    else
        if CH.PlayOrbDelayPulse then CH.PlayOrbDelayPulse() end
    end
    if sMS and eMS and eMS > sMS then
        SetOrbTimerArc(sMS / 1000, (eMS - sMS) / 1000, nil, nil, nil, {
            isCast = true,
            isChannel = isChannel == true,
            latency = orbState.castLatency or 0,
            spellID = orbState.castSpellID,
            spellName = orbState.castName,
        })
    end
end

local function OnCastEnd(_, event, _, castGUID, spellID)
    if event ~= "UNIT_SPELLCAST_CHANNEL_STOP" then
        if not F.IsSecret(castGUID) and type(castGUID) ~= "nil" and orbState.castGUID and castGUID ~= orbState.castGUID then
            return
        end
        local sid = F.PlainNumber(spellID, nil)
        if sid and orbState.castSpellID and sid ~= orbState.castSpellID then
            return
        end
        if F.UnitIsCasting("player") or F.UnitIsCasting("player", true) then
            return
        end
    else
        if F.UnitIsCasting("player") then
            return
        end
    end
    local wasCastActive = orbState.castActive == true
    -- 读条/引导技能（如剥皮、采矿、瞄准射击等）结束瞬间立刻归位，绝不滞留 5 秒！
    orbState.castActive = false
    orbState.castIcon = nil
    orbState.castSpellID = nil
    orbState.castName = nil
    orbState.castSchool = nil
    orbState.castDuration = 0
    orbState.castIsChannel = false
    orbState.castGUID = nil
    orbState.castLatency = 0
    orbState.lastSpellIcon = nil
    orbState.lastSpellUntil = 0
    orbState.lastCastEndTime = GetTime()
    if wasCastActive and CH.PlayOrbCastFinish then
        if event == "UNIT_SPELLCAST_INTERRUPTED" then
            CH.PlayOrbCastFinish("interrupt")
        elseif event == "UNIT_SPELLCAST_FAILED" then
            CH.PlayOrbCastFinish("failed")
        elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
            CH.PlayOrbCastFinish("success")
        end
    end
    local inCombat = IsPlayerInCombatSafe()
    if inCombat then
        local s, d = GetSpellCooldownSafe(61304)
        if s > 0 and d > 0.1 then
            SetOrbTimerArc(s, d)
        else
            SetOrbTimerArc(nil, nil)
        end
    else
        SetOrbTimerArc(nil, nil)
    end
    UpdateOrbAppearance(false)
    UpdateIdleFade(false)
end

function mod:OnEnable()
    local db = self:GetDB()
    if not db.v2AuraStripMigrated then
        db.v2AuraStripMigrated = true
        db.showCombatBuffs = true
        db.showCombatDebuffs = true
        db.buffFilter = "non_permanent"
        db.idleFade = true
        db.idleAlpha = 0.50
    end
    if not db.v5MirrorDefaultMigrated then
        db.v5MirrorDefaultMigrated = true
        if db.wingTextFormat == nil or db.wingTextFormat == "num_pct" then
            db.wingTextFormat = "mirror"
        end
    end
    if not db.v3UnifiedTargetMigrated then
        db.v3UnifiedTargetMigrated = true
        db.enableTopTarget = true
    end
    if not db.v4CenteredBoundsMigrated then
        db.v4CenteredBoundsMigrated = true
        if F.DB and F.DB.ClearPosition then
            F.DB.ClearPosition("TopTargetHUD")
        end
    end
    if not db.v5AutoReplaceMigrated then
        db.v5AutoReplaceMigrated = true
        db.keepOriginalEUI = false
        db.dedupeTopRightAuras = true
    end
    if not db.v6AuraRefined then
        db.v6AuraRefined = true
        db.auraIconSize = 26
    end
    if not db.v7OptionAAndInsideText then
        db.v7OptionAAndInsideText = true
        db.textInsideBars = true
        if (F.PlainNumber(db.barHeight, 16) or 16) < 18 then
            db.barHeight = 18
        end
        db.showPermanentBuffs = true
        db.hideTopRightBlizzAuras = true
        db.showTopRightMicroToggle = true
    end
    if not db.v8UnifiedOwnAuraToggle then
        db.v8UnifiedOwnAuraToggle = true
        local anyWing = (db.showPermanentBuffs ~= false) or (db.showCombatBuffs ~= false) or (db.showCombatDebuffs ~= false)
        db.wingOwnAuras = anyWing
        if not anyWing then
            db.hideTopRightBlizzAuras = false
        end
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
                if CH.swingTicker then CH.swingTicker:Hide() end
                if mrState.timerAG and mrState.timerAG.Stop then pcall(mrState.timerAG.Stop, mrState.timerAG) end
                ArmManaRegenOverlay()
                mod:SetLowHealthPulse(false, true)
            else
                local now = GetTime()
                if CH.swingTicker and (swingState.mhEnd > now or swingState.ohEnd > now or swingState.rEnd > now or swingState.autoRepeat) then
                    CH.swingTicker:Show()
                end
                SyncManaRegenSpark()
                if mod._wantLowHealthPulse then
                    mod:SetLowHealthPulse(true)
                end
            end
            UpdateIdleFade(active == true)
            UpdateOrbAmbientGlow()
            if CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(true) end
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
            UpdatePetHUD(true)
            SyncRangeFadeTicker()
            CH.SyncClickLayers() -- 解锁模式拖动 HUD 后，点击层跟随新位置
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
            UpdateTopTargetHUD(false)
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
    -- 同帧去重：暴雪会在同一帧连续派发 UNIT_POWER_FREQUENT 与 UNIT_POWER_UPDATE，
    -- 记录 FREQUENT 的时间戳即可跳过同帧重复的 UPDATE，同时完整兼容仅派发 UPDATE 的场景与单测。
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
            UpdateTopTargetHUD(false)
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

    -- 宠物事件走独立事件帧，避免与 player/target 的 UNIT_HEALTH 在同一模块事件帧上互相覆盖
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
        -- 姓名板在 TARGET_CHANGED 的同一帧可能还没建好，下一帧再压一次
        C_Timer.After(0, function()
            if mod._active and CH.SyncTargetPlateVisibility then
                local hide = CH.GetTargetBarVisible and CH.GetTargetBarVisible("target")
                    and CH.IsTargetPlateHidden and CH.IsTargetPlateHidden("target")
                CH.SyncTargetPlateVisibility("target", hide == true)
            end
        end)
    end)
    -- 事件回调签名是 fn(self, event, ...)：unit 在第三位，写成 function(_, unit) 会把事件名当成 unit
    self:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, _, unit)
        if not CH.SyncTargetPlateVisibility then return end
        unit = F.PlainString(unit, nil)
        if not unit or not unit:match("^nameplate") then return end
        if not UnitExistsSafe("target") then
            CH.SyncTargetPlateVisibility("target", false)
            return
        end
        -- 仅当新出现的姓名板就是当前目标时才同步隐藏策略，避免群拉时非目标杂兵反复触发
        if _G.UnitIsUnit then
            local okU, isT = pcall(_G.UnitIsUnit, unit, "target")
            if okU and not F.IsSecret(isT) and isT ~= true then return end
        end
        local hide = mod._active and CH.GetTargetBarVisible("target")
            and CH.IsTargetPlateHidden and CH.IsTargetPlateHidden("target")
        CH.SyncTargetPlateVisibility("target", hide == true)
    end)
    -- 直接传函数会把 self 当成 instant（fn(self, event, unit)），包一层保持原有「非首次显示才即时」的行为
    self:RegisterUnitEvent("UNIT_TARGET", "target", function()
        UpdateTargetOfTarget(nil)
    end)

    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        SetCombatBadge(true, true)
        UpdateOrbAmbientGlow()
        if CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(false) end
        if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        if mod._queueAuraUpdate then mod._queueAuraUpdate() end
        UpdateIdleFade(false)
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        SetCombatBadge(false, true)
        UpdateOrbAmbientGlow()
        if CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(false) end
        if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        if mod._queueAuraUpdate then mod._queueAuraUpdate() end
        C_Timer.After(0.35, function()
            if mod._active then UpdateCombatAuras() end
        end)
        UpdateIdleFade(false)
    end)
    self:RegisterEvent("PLAYER_UPDATE_RESTING", function()
        if CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(false) end
    end)
    -- 同上：UNIT_THREAT_SITUATION_UPDATE 的 unit 在第三位，旧写法永远拿不到 unit，
    -- 导致威胁/法力光晕在仇恨变化时从不刷新
    self:RegisterEvent("UNIT_THREAT_SITUATION_UPDATE", function(_, _, unit)
        if unit == nil or unit == "player" or unit == "target" then
            if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        end
    end)

    -- 动态技能球：纯净施法星环（无重复挥砍计时；读条含延迟安全弧/引导刻度/打退回弹/完成爆闪/打断抖动）
    self:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player", function()
        orbState.castSentTime = GetTime()
    end)
    self:RegisterUnitEvent("UNIT_SPELLCAST_START", "player", function(_, _, _, castGUID, spellID)
        OnCastBegin(false, castGUID, spellID, false)
    end)
    self:RegisterUnitEvent("UNIT_SPELLCAST_DELAYED", "player", function(_, _, _, castGUID, spellID)
        if orbState.castActive and not orbState.castIsChannel then
            OnCastBegin(false, castGUID, spellID, true)
        end
    end)
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player", function(_, _, _, castGUID, spellID)
        OnCastBegin(true, castGUID, spellID, false)
    end)
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_UPDATE", "player", function(_, _, _, castGUID, spellID)
        if orbState.castActive and orbState.castIsChannel then
            OnCastBegin(true, castGUID, spellID, true)
        end
    end)
    self:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player", OnCastEnd)
    self:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player", OnCastEnd)
    self:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player", OnCastEnd)
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player", OnCastEnd)
    local function ClearExpiredLastSpellOrb()
        if mod._active and GetTime() >= (orbState.lastSpellUntil or 0) - 0.04 then
            orbState.lastSpellIcon = nil
            orbState.lastSpellUntil = 0
            orbState.lastSpellName = nil
            orbState.lastSpellSchool = nil
            orbState.lastSpellDuration = 0
            UpdateOrbAppearance(false)
            UpdateIdleFade(false)
        end
    end
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", function(_, _, _, castGUID, spellID)
        local sid = F.PlainNumber(spellID, nil)
        if not sid or sid == 6603 or sid == 75 then return end
        local sName = GetSpellNameSafe(sid)
        if IsPermanentOrAspectSpell(sid, sName) then
            CH.permState.RecordSpellCast(sid, sName)
            return
        end
        -- 读条/引导技能（如剥皮、采矿、炉石、瞄准射击）施法完成时同步触发 SUCCEEDED：播放完成爆闪并由 OnCastEnd 归位
        local now = GetTime()
        if orbState.castActive
            or (not F.IsSecret(castGUID) and type(castGUID) ~= "nil" and castGUID == orbState.castGUID)
            or ((now - (orbState.lastCastEndTime or 0)) < 0.30)
            or (GetSpellCastTimeSafe(sid) > 0) then
            if orbState.castActive and not orbState.castIsChannel and CH.PlayOrbCastFinish then
                CH.PlayOrbCastFinish("success")
            end
            return
        end
        local ic = GetSpellIconSafe(sid)
        if ic then
            local s, d = GetSpellCooldownSafe(61304)
            local holdDur = (s > 0 and d > 0.2 and d <= 2.0) and math_max(0.75, (s + d) - now) or 1.25
            orbState.lastSpellIcon = ic
            orbState.lastSpellUntil = now + holdDur
            orbState.lastSpellName = sName
            orbState.lastSpellSchool = CH.GetSpellSchoolSafe and CH.GetSpellSchoolSafe(sName, sid) or nil
            orbState.lastSpellDuration = (GetSpellCastTimeSafe(sid) or 0) / 1000
            UpdateOrbAppearance(true)
            UpdateIdleFade(false)
            if s > 0 and d > 0.1 then
                SetOrbTimerArc(s, d)
            end
            C_Timer.After(holdDur + 0.04, ClearExpiredLastSpellOrb)
        end
    end)
    local QueueAuraUpdate = F.Debounce(0.10, UpdateCombatAuras)
    self:RegisterUnitEvent("UNIT_AURA", "player", QueueAuraUpdate)
    self:RegisterEvent("UPDATE_SHAPESHIFT_FORM", function()
        QueueAuraUpdate()
        UpdateUpperRightClassPower()
    end)
    self:RegisterEvent("UPDATE_SHAPESHIFT_FORMS", function()
        QueueAuraUpdate()
        UpdateUpperRightClassPower()
    end)
    self._queueAuraUpdate = QueueAuraUpdate

    -- 无限服原生挥砍事件（驱动左上极细挥砍翼与空闲外环计时）
    self:RegisterEvent("PLAYER_SWING", function(_, _, duration, swingType)
        local dur = F.PlainNumber(duration, nil)
        local stype = F.PlainNumber(swingType, nil)
        if not dur or dur <= 0.05 then return end
        local now = GetTime()
        local isOffHand = SWING_ENUM and stype == SWING_ENUM.OffHand
        if SWING_ENUM and stype == SWING_ENUM.Ranged then
            swingState.rStart, swingState.rEnd, swingState.rDur = now, now + dur, dur
            swingState.activeKind = "ranged"
        elseif isOffHand then
            swingState.ohStart, swingState.ohEnd, swingState.ohDur = now, now + dur, dur
        else
            swingState.mhStart, swingState.mhEnd, swingState.mhDur = now, now + dur, dur
            swingState.activeKind = "mh"
        end
        if mod:GetDB().showUpperSwing ~= false and CH.coreFrame and CH.coreFrame:IsShown() and not M.IsUnlockQuiet() then
            CH.swingTicker:Show()
            SyncUpperSwingVisual()
        end
        -- 中央技能球不再重复绘制挥砍外环计时（由左翼上方挥砍条专职承担）
    end)
    self:RegisterEvent("START_AUTOREPEAT_SPELL", function()
        swingState.autoRepeat = true
        if CH.RefreshOrbVisual then CH.RefreshOrbVisual() end
    end)
    self:RegisterEvent("STOP_AUTOREPEAT_SPELL", function()
        swingState.autoRepeat = false
        if CH.RefreshOrbVisual then CH.RefreshOrbVisual() end
    end)
    self:RegisterEvent("PLAYER_STARTED_MOVING", function() swingState.moving = true end)
    self:RegisterEvent("PLAYER_STOPPED_MOVING", function() swingState.moving = false end)

    local OnZoneOrPetSync = F.Debounce(0.05, function()
        if not mod._active then return end
        swingState.moving = false
        AttachEUITrails()
        ApplyLayoutAndTheme()
        SyncHiddenEUIFrames()
        C_Timer.After(0.15, function() if mod._active then SyncHiddenEUIFrames() end end)
        C_Timer.After(0.65, function() if mod._active then SyncHiddenEUIFrames(); UpdateCombatAuras() end end)
        C_Timer.After(1.50, function() if mod._active then SyncHiddenEUIFrames(); UpdateCombatAuras() end end)
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", OnZoneOrPetSync)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", OnZoneOrPetSync)
    self:RegisterEvent("PET_BAR_UPDATE", QueuePetHideSync)

    local function OnStateResetRefresh()
        if not mod._active then return end
        swingState.moving = false
        swingState.autoRepeat = false
        orbState.castActive = false
        if CH.UpdateThreatAndManaGlow then CH.UpdateThreatAndManaGlow() end
        if CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(false) end
        UpdateOrbAppearance(false)
        UpdateIdleFade(false)
        QueueAuraUpdate()
    end
    self:RegisterEvent("PLAYER_DEAD", OnStateResetRefresh)
    self:RegisterUnitEvent("UNIT_ENTERED_VEHICLE", "player", OnStateResetRefresh)
    self:RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player", OnStateResetRefresh)

    ApplyLayoutAndTheme()
    C_Timer.After(0.8, function()
        if mod._active then
            AttachEUITrails()
            ApplyLayoutAndTheme()
        end
    end)
end

function mod:OnDisable()
    if CH.petEventFrame then CH.petEventFrame:UnregisterAllEvents() end
    CH.swingTicker:Hide()
    self:SetLowHealthPulse(false)
    SetOrbTimerArc(nil, nil)
    CH.lastIdleAlpha = nil
    orbState.castActive = false
    orbState.castIcon = nil
    orbState.castSpellID = nil
    orbState.castName = nil
    orbState.castSchool = nil
    orbState.castDuration = 0
    orbState.castIsChannel = false
    orbState.castGUID = nil
    orbState.lastSpellIcon = nil
    orbState.lastSpellUntil = 0
    orbState.lastSpellName = nil
    orbState.lastSpellSchool = nil
    orbState.lastSpellDuration = 0
    orbState.currentIcon = nil
    swingState.mhEnd = 0
    swingState.ohEnd = 0
    swingState.rEnd = 0
    swingState.autoRepeat = false
    swingState.moving = false
    trState.tempExpanded = false
    CH.permState.cached = {}
    CH.permState.hasCleanScan = false
    CH.permState.RebuildIcons()
    if CH.coreFrame then
        if CH.coreFrame._hpWing and CH.coreFrame._hpWing._flow then CH.coreFrame._hpWing._flow:SetEnabled(false) end
        if CH.coreFrame._ppWing and CH.coreFrame._ppWing._flow then CH.coreFrame._ppWing._flow:SetEnabled(false) end
        if CH.coreFrame._swingWing and CH.coreFrame._swingWing._flow then CH.coreFrame._swingWing._flow:SetEnabled(false) end
        if CH.coreFrame._ohWing and CH.coreFrame._ohWing._flow then CH.coreFrame._ohWing._flow:SetEnabled(false) end
        if CH.coreFrame._orb then
            if CH.coreFrame._orb._haloAG then CH.coreFrame._orb._haloAG:Stop() end
            if CH.coreFrame._orb._spinAG then CH.coreFrame._orb._spinAG:Stop() end
            if CH.coreFrame._orb._spinAG2 then CH.coreFrame._orb._spinAG2:Stop() end
            if CH.coreFrame._orb._restRingAG then CH.coreFrame._orb._restRingAG:Stop() end
            if CH.coreFrame._orb._restRing then CH.coreFrame._orb._restRing:Hide() end
            if CH.coreFrame._orb._restBadge then CH.coreFrame._orb._restBadge:Hide() end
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
        M.UnregisterTextTick("kkowoUI_CoreHUD_AuraExpire")
        M.UnregisterTextTick(RANGE_TICK_KEY)
    end
    HidePetFeedMenu()
    if CH.ReleaseTargetAuras then CH.ReleaseTargetAuras() end
    if CH.petFrame then
        if CH.petFrame._iconBox and CH.petFrame._iconBox._unhappyAG then
            CH.petFrame._iconBox._unhappyAG:Stop()
            if CH.petFrame._iconBox._unhappyGlow then CH.petFrame._iconBox._unhappyGlow:Hide() end
        end
        if CH.petFrame._rangeBadge then CH.petFrame._rangeBadge:Hide() end
        CH.petFrame._kkOutOfRange = false
        if CH.petFrame._hpBar and CH.petFrame._hpBar._flow then CH.petFrame._hpBar._flow:SetEnabled(false) end
        if CH.petFrame._ppBar and CH.petFrame._ppBar._flow then CH.petFrame._ppBar._flow:SetEnabled(false) end
        CH.petFrame:Hide()
    end
    if CH.topTargetFrame then
        if CH.topTargetFrame._rangeBadge then CH.topTargetFrame._rangeBadge:Hide() end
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
    SyncTopRightAuraDedupe()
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

function mod:IsOrbActive()
    return self._active == true and self:GetDB().showCoreHUD ~= false and self:GetDB().showOrb ~= false
end

function mod:IsOrbCastRingActive()
    return self:IsOrbActive() and self:GetDB().orbCastRing ~= false
end

function mod:GetAnchorFrame()
    return (CH.coreFrame and CH.coreFrame:IsShown()) and CH.coreFrame or nil
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h

    local function GetTopRightMode()
        if db.hideTopRightBlizzAuras ~= false then
            return (db.showTopRightMicroToggle ~= false) and "hide_with_toggle" or "hide_all"
        end
        return (db.dedupeTopRightAuras ~= false) and "dedupe" or "keep"
    end

    local function SetTopRightMode(v)
        if v == "hide_with_toggle" then
            db.hideTopRightBlizzAuras = true
            db.showTopRightMicroToggle = true
        elseif v == "hide_all" then
            db.hideTopRightBlizzAuras = true
            db.showTopRightMicroToggle = false
        elseif v == "dedupe" then
            db.hideTopRightBlizzAuras = false
            db.dedupeTopRightAuras = true
        else
            db.hideTopRightBlizzAuras = false
            db.dedupeTopRightAuras = false
        end
        trState.tempExpanded = false
        UpdateCombatAuras()
        SyncTopRightAuraDedupe()
    end

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "双翼血蓝条",
        tooltip = "显示双翼血蓝条并隐藏 EUI 玩家头像，关闭即还原。",
        getValue = function() return db.showCoreHUD ~= false end,
        setValue = function(v) db.showCoreHUD = v == true; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "独立宠物条",
        tooltip = "显示圆角宠物条并隐藏 EUI 宠物头像，关闭即还原。",
        getValue = function() return db.showPetFrame ~= false end,
        setValue = function(v) db.showPetFrame = v == true; ApplyLayoutAndTheme() end,
    }, {
        type = "toggle",
        text = "顶部目标条",
        tooltip = "显示顶部目标与目标的目标条，并隐藏 EUI 原目标头像。",
        getValue = function() return db.enableTopTarget ~= false end,
        setValue = function(v) db.enableTopTarget = v == true; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "双翼缩放",
        tooltip = "等比缩放双翼血蓝条、中球与字体。",
        min = 0.70, max = 1.60, step = 0.05,
        disabled = function() return db.showCoreHUD == false end,
        getValue = function() return ResolveGroupScale(db, "wingsScale") end,
        setValue = function(v) db.wingsScale = v; ApplyLayoutAndTheme() end,
    }, {
        type = "slider",
        text = "目标条缩放",
        tooltip = "等比缩放顶部目标条、头像与字号（首领自动叠大）。",
        min = 0.70, max = 1.60, step = 0.05,
        disabled = function() return db.enableTopTarget == false end,
        getValue = function() return ResolveGroupScale(db, "targetScale") end,
        setValue = function(v) db.targetScale = v; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "宠物条缩放",
        tooltip = "等比缩放宠物条、快乐度图标与字体。",
        min = 0.70, max = 1.60, step = 0.05,
        disabled = function() return db.showPetFrame == false end,
        getValue = function() return ResolveGroupScale(db, "petScale") end,
        setValue = function(v) db.petScale = v; ApplyLayoutAndTheme() end,
    }, {
        type = "toggle",
        text = "数值内嵌",
        tooltip = "把血蓝、宠物名与目标信息放在条内，减少遮挡。",
        getValue = function() return db.textInsideBars ~= false end,
        setValue = function(v) db.textInsideBars = v == true; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "中央技能球",
        tooltip = "平时显职业图标，施法或放技能时切为技能图标与学派外环。",
        disabled = function() return db.showCoreHUD == false end,
        getValue = function() return db.showOrb ~= false end,
        setValue = function(v) db.showOrb = v == true; ApplyLayoutAndTheme() end,
    }, {
        type = "toggle",
        text = "解锁藏冗余框",
        tooltip = "解锁界面时隐藏已被接管的 EUI 占位框，关闭即恢复。",
        getValue = function() return db.suppressExtraUnlockFrames ~= false end,
        setValue = function(v) db.suppressExtraUnlockFrames = v == true; InstallEUIUnlockSuppression() end,
    })
    y = y - h

    local function SetWingOwnAuras(on)
        local en = on == true
        db.wingOwnAuras = en
        db.showPermanentBuffs = en
        db.showCombatBuffs = en
        db.showCombatDebuffs = en
        db.hideTopRightBlizzAuras = en
        trState.tempExpanded = false
        UpdateCombatAuras()
        SyncTopRightAuraDedupe(true)
        if not en then
            local skinMod = F.Modules and F.Modules.Get and F.Modules.Get("auraBarSkin") or nil
            if skinMod and skinMod._active and skinMod.OnRefresh then
                pcall(skinMod.OnRefresh, skinMod)
            end
        end
    end

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "双翼自身光环",
        tooltip = "在双翼上下显示自身增益和减益，自动收起右上原栏。",
        getValue = function() return db.wingOwnAuras ~= false end,
        setValue = SetWingOwnAuras,
    }, {
        type = "dropdown",
        text = "回蓝节拍",
        tooltip = "在右翼蓝条上显示 5 秒回蓝规则与每 2 秒回蓝脉冲。",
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

    -- 按目标类型分别决定「姓名板 / 目标条 / 两者」与目标条大小。
    -- 「仅目标条」只压暗当前目标的 EUI 姓名板，其他单位姓名板不受影响，切目标自动还原。
    local TARGET_RULE_UI = {
        { label = "普通怪", suffix = "Normal" },
        { label = "精英怪", suffix = "Elite"  },
        { label = "首领",   suffix = "Boss"   },
        { label = "NPC",    suffix = "Npc"    },
        { label = "其它怪", suffix = "Other"  },
        { label = "玩家",   suffix = "Player" },
    }
    for _, rule in ipairs(TARGET_RULE_UI) do
        local modeKey = "targetMode" .. rule.suffix
        local sizeKey = "targetSize" .. rule.suffix
        -- 普通怪 / NPC 只保留「仅姓名板」和「姓名板 + 目标条」：
        -- 「仅目标条」对这两类没有实际收益，还容易和姓名板/EUI 目标框打架。
        local simpleMode = (rule.suffix == "Normal" or rule.suffix == "Npc")
        _, h = W:DualRow(parent, y, {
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
        y = y - h
    end

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "左翼挥砍条",
        tooltip = "左翼上方显示挥砍条，猎人自动射击区分移动与读瞄段。",
        getValue = function() return db.showUpperSwing ~= false end,
        setValue = function(v) db.showUpperSwing = v == true; ApplyLayoutAndTheme() end,
    }, {
        type = "toggle",
        text = "右翼副手条",
        tooltip = "右翼上方显示连击点或双持副手挥砍条。",
        getValue = function() return db.showUpperClassPower ~= false end,
        setValue = function(v) db.showUpperClassPower = v == true; ApplyLayoutAndTheme() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "中球光效",
        tooltip = "中球常显职业色缓动光晕与旋转弧，解锁时自动静止。",
        disabled = function() return db.showOrb == false end,
        getValue = function() return db.orbGlow ~= false end,
        setValue = function(v) db.orbGlow = v == true; UpdateOrbAmbientGlow() end,
    }, {
        type = "toggle",
        text = "中球施法环",
        tooltip = "施法或引导时在中球外环显示进度、延迟弧与打断抖动。",
        disabled = function() return db.showOrb == false end,
        getValue = function() return db.orbCastRing ~= false end,
        setValue = function(v)
            db.orbCastRing = v == true
            local cm = F.Modules.Get("castbarMotion")
            if cm and cm._active and cm.OnRefresh then pcall(cm.OnRefresh, cm) end
            UpdateOrbAmbientGlow()
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "休息指示器",
        tooltip = "在主城或旅店脱战时，中球亮起星蓝光环与休眠图标。",
        disabled = function() return db.showOrb == false end,
        getValue = function() return db.restedIndicator ~= false end,
        setValue = function(v) db.restedIndicator = v == true; if mod._active and CH.UpdateRestedIndicator then CH.UpdateRestedIndicator(false) end end,
    }, {
        type = "toggle",
        text = "超距淡出",
        tooltip = "目标或宠物超出距离时淡至半透明，并显示「超距」标记。",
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
        tooltip = "法力低于 25% 时右翼蓝光脉动，宠物不开心时图标闪烁。",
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
            tooltip = "选择双翼数值靠中央图标、条内居中或外侧两端显示。",
            values = {
                inner  = "紧贴中央图标两侧",
                center = "双翼条内居中",
                outer  = "双翼外侧两端",
            },
            order = { "inner", "center", "outer" },
            getValue = function() return db.wingTextAnchor or "inner" end,
            setValue = function(v) db.wingTextAnchor = v; ApplyLayoutAndTheme() end,
        })
        curY = curY - rh

        _, rh = w:DualRow(p, curY, {
            type = "dropdown",
            text = "下方增益过滤",
            tooltip = "按持续时间过滤下方增益，守护与姿态仍归类到圆球上方。",
            values = {
                non_permanent = "除常驻外全部增益",
                short_2m      = "短期触发（≤2分钟）",
                short_5m      = "中短期增益（≤5分钟）",
                all           = "全部限时增益",
            },
            order = { "non_permanent", "short_2m", "short_5m", "all" },
            disabled = function() return db.wingOwnAuras == false end,
            getValue = function() return db.buffFilter or "non_permanent" end,
            setValue = function(v) db.buffFilter = v; UpdateCombatAuras() end,
        }, {
            type = "dropdown",
            text = "原光环栏行为",
            tooltip = "双翼显示光环开启时，设置小地图左侧原栏的收起方式。",
            values = {
                hide_with_toggle = "收起并保留 [B] 开关",
                hide_all         = "完全收起",
                dedupe           = "保留并隐藏已显示项",
                keep             = "保持原样",
            },
            order = { "hide_with_toggle", "hide_all", "dedupe", "keep" },
            disabled = function() return db.wingOwnAuras == false end,
            getValue = GetTopRightMode,
            setValue = SetTopRightMode,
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
            getValue = function() return F.PlainNumber(db.wingWidth, 136) or 136 end,
            setValue = function(v) db.wingWidth = math_floor(v + 0.5); ApplyLayoutAndTheme() end,
        }, {
            type = "slider",
            text = "血蓝条高度",
            min = 12, max = 26, step = 1,
            disabled = function() return db.showCoreHUD == false end,
            getValue = function() return F.PlainNumber(db.barHeight, 18) or 18 end,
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
            text = "保留原头像",
            tooltip = "同时保留 EUI 原生头像，方便对比布局。",
            getValue = function() return db.keepOriginalEUI == true end,
            setValue = function(v) db.keepOriginalEUI = v == true; SyncHiddenEUIFrames() end,
        })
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
