----------------------------------------------------------------------
--  kkowoUI_CoreHUD — CoreHUD/CoreHUD_Wings.lua
--  现代动作 MMO 极简玩家棱镜双翼横轴（CoreHUD）：
--    • 统一圆角暗玻璃一体底盘（左血翼反向贴中 + 中央 4px 垂直状态光棱 + 右资源翼正向贴中）
--    • 纯边框色温 + 中央状态光棱（脱战冷灰 / 进战暗绯红 + 边缘扫光 / 休息静谧星蓝 / OT 威胁红）
--    • 零外挂圆球、零贴片圆章、零自身光环排（玩家增益/减益统一归小地图左侧原生栏 + AuraBarSkin）
--    • 按需浮现的连击点/副资源分格细轨（支持双翼上方 / 下方自由切换，零空槽）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local CH = F._CoreHUD
if not CH then return end

local ipairs, math_floor, math_max, math_min, pcall, tostring, type =
    ipairs, math.floor, math.max, math.min, pcall, tostring, type
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local InCombatLockdown = InCombatLockdown

local ST = F.StyleTokens
local M = F.Motion
local mod = CH.mod

----------------------------------------------------------------------
--  1) 公共圆角渐变条构建与样式（CoreHUD / Pet / Target / MotionDemo 复用）
----------------------------------------------------------------------
local function GetBarRadius(barH)
    local r = ST.GetCornerRadius(6)
    if r <= 0 then return 0 end
    local cap = math_max(2, math_floor(barH * 0.48))
    return math_min(r, cap)
end

local function CreateWingBar(parent, w, h, reverse)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(w, h)
    holder:EnableMouse(false)

    local bg = holder:CreateTexture(nil, "BACKGROUND", nil, -6)
    bg:SetAllPoints()
    bg:SetTexture(ST.TEX.FLAT)
    local tc = ST.COLORS.track
    bg:SetVertexColor(tc[1], tc[2], tc[3], tc[4])
    holder._bg = bg

    local sb = CreateFrame("StatusBar", nil, holder)
    sb:SetAllPoints()
    local fillPath = ST.GetBarFillTexture and ST.GetBarFillTexture(false) or ST.TEX.FLAT
    sb:SetStatusBarTexture(fillPath)
    sb._kkFillPath = fillPath
    sb:SetMinMaxValues(0, 1)
    sb:SetValue(1)
    if reverse and sb.SetReverseFill then
        sb:SetReverseFill(true)
    end
    sb:EnableMouse(false)
    holder._bar = sb

    local sheen = sb:CreateTexture(nil, "OVERLAY", nil, 2)
    ST.Hairline(sheen)
    sheen:SetPoint("TOPLEFT", sb, "TOPLEFT", 2, -1)
    sheen:SetPoint("TOPRIGHT", sb, "TOPRIGHT", -2, -1)
    sheen:SetColorTexture(1, 1, 1, 0.14)
    holder._sheen = sheen

    holder._reverse = reverse == true
    return holder
end

local function ApplyWingStyle(holder, r1, g1, b1, r2, g2, b2, radius, fxOverride)
    if not holder then return end
    local rad = (radius ~= nil) and radius or GetBarRadius(F.PlainNumber(holder:GetHeight(), 16) or 16)
    local wantFill = ST.GetBarFillTexture and ST.GetBarFillTexture(false, fxOverride) or ST.TEX.FLAT
    if holder._bar and holder._bar._kkFillPath ~= wantFill then
        holder._bar:SetStatusBarTexture(wantFill)
        holder._bar._kkFillPath = wantFill
        holder._bar._kkGradCache = nil
    end
    if holder._bg then
        holder._bg:SetVertexColor(r1 * 0.16 + 0.055, g1 * 0.16 + 0.055, b1 * 0.16 + 0.075, 0.46)
    end
    ST.ClearRoundedMask(holder)
    if rad > 0 then
        if holder._fuiBg then holder._fuiBg:Hide() end
        if holder._fuiBorders then
            for _, ln in ipairs(holder._fuiBorders) do ln:Hide() end
        end
        ST.MaskTexture(holder, holder._bg, rad)
        local fillTex = holder._bar:GetStatusBarTexture()
        if fillTex then ST.MaskTexture(holder, fillTex, rad) end
        if holder._sheen then ST.MaskTexture(holder, holder._sheen, rad) end
        if holder._spark then
            if holder._spark.SyncMask then
                holder._spark:SyncMask(holder, rad)
            elseif holder._spark._spark then
                ST.MaskTexture(holder, holder._spark._spark, rad)
            end
        end
        if holder._manaRegenSparkTex then
            ST.MaskTexture(holder, holder._manaRegenSparkTex, rad)
        end
        if holder._trail and holder._trail._bar then
            local tTex = holder._trail._bar:GetStatusBarTexture()
            if tTex then ST.MaskTexture(holder, tTex, rad) end
        end
        if not holder._noOwnBorder then
            ST.ApplyRoundedBorder(holder, rad, 0.05, 0.06, 0.09, 0.86, 6)
        end
    else
        if holder._spark and holder._spark.SyncMask then
            holder._spark:SyncMask(holder, 0)
        end
        if not holder._noOwnBorder then
            F.Theme.StylePanel(holder, 0, 0.80)
            if holder._fuiBorders then
                for _, ln in ipairs(holder._fuiBorders) do ln:Show() end
            end
        end
    end
    if holder._flow then
        if holder._flow.RefreshLayout then
            holder._flow:RefreshLayout(rad)
        elseif holder._flow.Refresh then
            holder._flow:Refresh(rad)
        end
    end
    if holder._healPred and holder._healPred.SyncLayout then
        holder._healPred:SyncLayout(true)
    end
    if M.SyncBarHitFlashMask and holder._bar then
        M.SyncBarHitFlashMask(holder._bar, holder, rad)
    end
    ST.ApplyBarGradient(holder._bar, r1, g1, b1, r2, g2, b2, 0.98, holder._reverse)
end

----------------------------------------------------------------------
--  2) 玩家状态安全读取与一体底盘纯色温 + 中央光棱控制
----------------------------------------------------------------------
local function IsPlayerInCombatSafe()
    if InCombatLockdown and InCombatLockdown() then return true end
    if _G.UnitAffectingCombat then
        local ok, cbt = pcall(_G.UnitAffectingCombat, "player")
        if ok and not F.IsSecret(cbt) and cbt == true then return true end
    end
    return false
end

local function IsPlayerRestingSafe()
    if _G.IsResting then
        local ok, r = pcall(_G.IsResting)
        return ok and not F.IsSecret(r) and r == true
    end
    return false
end

local function UnitExistsSafeLocal(unit)
    if not _G.UnitExists then return false end
    local ok, ex = pcall(_G.UnitExists, unit)
    return ok and not F.IsSecret(ex) and ex == true
end

local function IsPlayerThreatHighSafe()
    local ot = false
    if _G.UnitThreatSituation then
        local okT, sit = pcall(_G.UnitThreatSituation, "player")
        sit = okT and F.PlainNumber(sit, nil) or nil
        if sit and sit >= 2 then ot = true end
    end
    if not ot and CH.topTargetFrame and CH.topTargetFrame._totBar and CH.topTargetFrame._totBar._targetingMe then
        ot = true
    end
    return ot
end

-- 底盘纯色温 + 中央 4px 垂直状态光棱更新（脱战暗灰 / 休息星蓝 / 进战暗绯红 + 扫光 / OT 威胁红）
local function UpdatePrismState(triggerCombatSweep, forceStyle)
    local f = CH.coreFrame
    if not (f and f._chassis and f._prism) then return end
    local db = mod:GetDB()
    local unlockOn = M.IsUnlockQuiet() or ((F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked()) == true)
    local inCombat = IsPlayerInCombatSafe()
    local resting = (not inCombat) and (db.restedIndicator ~= false) and IsPlayerRestingSafe()
    local ot = inCombat and (db.threatEdgeGlow ~= false) and IsPlayerThreatHighSafe()

    local stateKey
    if ot then
        stateKey = "ot"
    elseif inCombat then
        stateKey = "combat"
    elseif resting then
        stateKey = "rested"
    else
        stateKey = "normal"
    end

    local chassis = f._chassis
    local prism = f._prism
    local rad = chassis._kkRad or 7
    local changed = (f._prismStateKey ~= stateKey) or (forceStyle == true)
    f._prismStateKey = stateKey

    if changed then
        local br, bg, bb, ba
        local sr, sg, sb, sa
        local pr1, pg1, pb1, pr2, pg2, pb2, pa
        if stateKey == "ot" then
            br, bg, bb, ba = 1.00, 0.24, 0.28, 0.98
            sr, sg, sb, sa = 1.00, 0.40, 0.42, 0.34
            pr1, pg1, pb1, pr2, pg2, pb2, pa = 0.96, 0.16, 0.20, 1.00, 0.56, 0.52, 0.98
        elseif stateKey == "combat" then
            local cIn = ST.COLORS.combatIn
            br, bg, bb, ba = cIn[1] * 0.94, cIn[2] * 0.78, cIn[3] * 0.80, 0.94
            sr, sg, sb, sa = 1.00, 0.44, 0.44, 0.24
            pr1, pg1, pb1, pr2, pg2, pb2, pa = 0.84, 0.22, 0.26, 1.00, 0.54, 0.48, 0.94
        elseif stateKey == "rested" then
            local rc = ST.COLORS.rested or { 0.46, 0.78, 1.00 }
            br, bg, bb, ba = rc[1], rc[2], rc[3], 0.92
            sr, sg, sb, sa = 0.62, 0.88, 1.00, 0.34
            pr1, pg1, pb1, pr2, pg2, pb2, pa = 0.34, 0.68, 0.96, 0.74, 0.92, 1.00, 0.90
        else
            br, bg, bb, ba = 0.22, 0.25, 0.32, 0.88
            sr, sg, sb, sa = 1.00, 1.00, 1.00, 0.11
            pr1, pg1, pb1, pr2, pg2, pb2, pa = 0.26, 0.30, 0.38, 0.44, 0.48, 0.58, 0.74
        end

        if rad > 0 then
            ST.ApplyRoundedBorder(chassis, rad, br, bg, bb, ba, 8)
            if chassis._fuiBorders then
                for _, ln in ipairs(chassis._fuiBorders) do ln:Hide() end
            end
        else
            F.Theme.StylePanel(chassis, 0, ba)
            if chassis._fuiBorders then
                for _, ln in ipairs(chassis._fuiBorders) do
                    ln:SetColorTexture(br, bg, bb, ba)
                    ln:Show()
                end
            end
        end
        if chassis._topSpec then
            chassis._topSpec:SetColorTexture(sr, sg, sb, sa)
        end
        if prism._core then
            ST.ApplyGradient(prism._core, "VERTICAL", pr1, pg1, pb1, pa, pr2, pg2, pb2, pa)
        end
        if prism._glow then
            prism._glow:SetVertexColor(pr2, pg2, pb2, 1)
        end
    end

    -- 中央光棱背光：进战/OT 才克制柔和脉动；脱战/休息/解锁/精简档完全静态零闪烁
    if prism._glow then
        local fxOff = (ST.GetFXIntensity() == "off")
        if unlockOn or fxOff or stateKey == "normal" then
            if prism._glowAG and prism._glowAG:IsPlaying() then prism._glowAG:Stop() end
            prism._glow:Hide()
        elseif stateKey == "rested" then
            if prism._glowAG and prism._glowAG:IsPlaying() then prism._glowAG:Stop() end
            prism._glow:SetAlpha(0.28)
            prism._glow:Show()
        else
            prism._glow:Show()
            if prism._glowAG and not prism._glowAG:IsPlaying() then
                prism._glowAG:Play()
            end
        end
    end

    -- 进战瞬间触发克制的 0.22s 暗绯红边缘微脉冲（纯 AnimationGroup，解锁静默）
    if triggerCombatSweep == true and inCombat and not unlockOn and M.PlayProcPulse then
        local cIn = ST.COLORS.combatIn
        M.PlayProcPulse(chassis, {
            r = cIn[1], g = cIn[2], b = cIn[3],
            radius = rad,
            peakAlpha = 0.22,
            duration = 0.22,
            throttle = 0.35,
        })
    end
end
CH.UpdatePrismState = UpdatePrismState
CH.UpdateRestedIndicator = function() UpdatePrismState(false, false) end
CH.RefreshPrismVisual = function() UpdatePrismState(false, true) end

-- OT / 高仇恨左翼警示 + 低法力（<=25%）右翼柔蓝脉动（解锁静默）
local function UpdateThreatAndManaGlow()
    if not CH.coreFrame then return end
    local db = mod:GetDB()
    local unlockOn = M.IsUnlockQuiet()
    local inCombat = IsPlayerInCombatSafe()

    local hpWing = CH.coreFrame._hpWing
    if hpWing and hpWing._otGlow then
        local ot = false
        if mod._active and db.threatEdgeGlow ~= false and not unlockOn and inCombat then
            ot = IsPlayerThreatHighSafe()
        end
        if ot then
            hpWing._otGlow:Show()
            if hpWing._otGlowAG and not hpWing._otGlowAG:IsPlaying() then hpWing._otGlowAG:Play() end
        else
            if hpWing._otGlowAG and hpWing._otGlowAG:IsPlaying() then hpWing._otGlowAG:Stop() end
            hpWing._otGlow:Hide()
        end
    end

    local ppWing = CH.coreFrame._ppWing
    if ppWing and ppWing._lowManaGlow then
        local lowMana = false
        if mod._active and db.lowManaPulse ~= false and not unlockOn then
            local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), nil) or nil
            if pType == 0 then
                local cur = _G.UnitPower and F.PlainNumber(_G.UnitPower("player", 0), nil) or nil
                local mx = _G.UnitPowerMax and F.PlainNumber(_G.UnitPowerMax("player", 0), nil) or nil
                if cur and mx and mx > 0 and (cur / mx) <= 0.25 and cur > 0 then
                    lowMana = true
                end
            end
        end
        if lowMana then
            ppWing._lowManaGlow:Show()
            if ppWing._lowManaAG and not ppWing._lowManaAG:IsPlaying() then ppWing._lowManaAG:Play() end
        else
            if ppWing._lowManaAG and ppWing._lowManaAG:IsPlaying() then ppWing._lowManaAG:Stop() end
            ppWing._lowManaGlow:Hide()
        end
    end

    UpdatePrismState(false, false)
end
CH.UpdateThreatAndManaGlow = UpdateThreatAndManaGlow

----------------------------------------------------------------------
--  3) 脱战柔和淡隐（优先由 UnifiedFade 接管）
----------------------------------------------------------------------
local function UpdateIdleFade(instant)
    if not CH.coreFrame then return end
    local db = mod:GetDB()
    if not mod._active then return end
    local unlockOn = (F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked()) == true
    local targetA = 1.0
    local UF = F.UnifiedFade
    if UF then
        if UF.Owns("coreHUD") then
            CH.lastIdleAlpha = nil
            return
        end
    elseif db.idleFade ~= false and not unlockOn then
        local inCombat = IsPlayerInCombatSafe()
        local hasTarget = UnitExistsSafeLocal("target")
        local activeCast = F.UnitIsCasting and (F.UnitIsCasting("player") or F.UnitIsCasting("player", true)) or false
        local lowRes = false
        local hp = F.PlainNumber(_G.UnitHealth and _G.UnitHealth("player"), nil)
        local mx = F.PlainNumber(_G.UnitHealthMax and _G.UnitHealthMax("player"), nil)
        if hp and mx and mx > 0 and (hp / mx) < 0.99 then lowRes = true end
        local pType = F.PlainNumber(_G.UnitPowerType and _G.UnitPowerType("player"), 0) or 0
        if pType == 0 then
            local pp = F.PlainNumber(_G.UnitPower and _G.UnitPower("player", 0), nil)
            local pmx = F.PlainNumber(_G.UnitPowerMax and _G.UnitPowerMax("player", 0), nil)
            if pp and pmx and pmx > 0 and (pp / pmx) < 0.99 then lowRes = true end
        end
        if not inCombat and not hasTarget and not activeCast and not lowRes then
            targetA = math_max(0.15, math_min(0.90, F.PlainNumber(db.idleAlpha, 0.50) or 0.50))
        end
    end
    if not instant and CH.lastIdleAlpha == targetA then return end
    CH.lastIdleAlpha = targetA
    local dur = instant and 0 or (targetA > 0.9 and 0.18 or 0.45)
    if CH.coreFrame:IsShown() then
        F.Theme.FadeTo(CH.coreFrame, targetA, dur, false)
    end
    if CH.petFrame and CH.petFrame:IsShown() then
        local petTarget = CH.petFrame._kkOutOfRange and math_min(targetA, 0.55) or targetA
        F.Theme.FadeTo(CH.petFrame, petTarget, dur, false)
    end
end

----------------------------------------------------------------------
--  4) 恢复小地图左侧原生 BuffFrame / DebuffFrame（统一归右上角，由 AuraBarSkin 美化）
----------------------------------------------------------------------
local function EnsureTopRightAurasRestored()
    local function DoRestore()
        local restoredAny = false
        for _, name in ipairs({ "BuffFrame", "DebuffFrame" }) do
            local fr = _G[name]
            if fr and not F.IsForbiddenFrame(fr) then
                local curA = fr.GetAlpha and F.PlainNumber(fr:GetAlpha(), 1) or 1
                if curA < 0.99 and fr.SetAlpha then
                    pcall(fr.SetAlpha, fr, 1)
                    restoredAny = true
                end
                if fr.CollapseAndExpandButton and fr.CollapseAndExpandButton.SetAlpha then
                    pcall(fr.CollapseAndExpandButton.SetAlpha, fr.CollapseAndExpandButton, 1)
                end
                if not F.SafeIsShown(fr) and fr.Show then
                    if not (fr.IsProtected and fr:IsProtected() and InCombatLockdown and InCombatLockdown()) then
                        pcall(fr.Show, fr)
                        restoredAny = true
                    end
                end
            end
        end
        if restoredAny then
            local skinMod = F.Modules and F.Modules.Get and F.Modules.Get("auraBarSkin") or nil
            if skinMod and skinMod._active and skinMod.OnRefresh then
                if C_Timer and C_Timer.After then
                    C_Timer.After(0, function()
                        if skinMod._active then pcall(skinMod.OnRefresh, skinMod) end
                    end)
                else
                    pcall(skinMod.OnRefresh, skinMod)
                end
            end
        end
    end
    F.CombatDefer("kkowoUI_CoreHUD_RestoreTopRightAuras", DoRestore)
end
CH.EnsureTopRightAurasRestored = EnsureTopRightAurasRestored

----------------------------------------------------------------------
--  5) 连击点/副资源分格细轨（支持双翼上方 / 下方自由切换，按需浮现）
----------------------------------------------------------------------
local lastClassPowerSig = nil
local lastComboCount = 0

local function AnchorComboBar()
    local f = CH.coreFrame
    if not (f and f._classPips and f._chassis) then return end
    local db = mod:GetDB()
    local pos = (db.comboPosition == "above") and "above" or "below"
    local gap = 5
    f._classPips:ClearAllPoints()
    if pos == "above" then
        f._classPips:SetPoint("BOTTOM", f._chassis, "TOP", 0, gap)
    else
        f._classPips:SetPoint("TOP", f._chassis, "BOTTOM", 0, -gap)
    end
end
CH.AnchorComboBar = AnchorComboBar

local function UpdateUpperRightClassPower()
    if not (CH.coreFrame and CH.coreFrame._classPips) then return end
    local db = mod:GetDB()
    local show = (db.showClassPower ~= false) and (db.showUpperClassPower ~= false)
    local cls = F.GetPlayerClass()
    local isCatDruid = (cls == "DRUID") and (_G.GetShapeshiftFormID and F.PlainNumber(_G.GetShapeshiftFormID(), 0) == 1)
    local hasCombo = (cls == "ROGUE" or isCatDruid)
    local maxPips = 0
    local curPips = 0

    if hasCombo then
        local pt = (_G.Enum and _G.Enum.PowerType and _G.Enum.PowerType.ComboPoints) or 4
        maxPips = (_G.UnitPowerMax and F.PlainNumber(_G.UnitPowerMax("player", pt), 5)) or 5
        if maxPips <= 0 then maxPips = 5 end
        if _G.GetComboPoints then
            curPips = F.PlainNumber(_G.GetComboPoints("player", "target"), 0) or 0
        elseif _G.UnitPower then
            curPips = F.PlainNumber(_G.UnitPower("player", pt), 0) or 0
        end
    end

    local pipsHolder = CH.coreFrame._classPips
    if show and maxPips > 0 and maxPips <= 7 then
        local totalW = F.PlainNumber(pipsHolder:GetWidth(), 180) or 180
        local pipH = F.PlainNumber(pipsHolder:GetHeight(), 5) or 5
        local pos = (db.comboPosition == "above") and "above" or "below"
        local sig = "C:" .. tostring(maxPips) .. ":" .. tostring(curPips) .. ":" .. tostring(math_floor(totalW + 0.5)) .. ":" .. pos
        if sig == lastClassPowerSig and pipsHolder:IsShown() then return end
        local prevCount = lastComboCount
        lastComboCount = curPips
        lastClassPowerSig = sig

        AnchorComboBar()
        pipsHolder:Show()
        local gap = 4
        local pipW = math_max(12, (totalW - gap * (maxPips - 1)) / maxPips)
        local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
        local rad = math_min(2, math_max(1, math_floor(pipH * 0.45)))
        for i = 1, 7 do
            local p = pipsHolder._pips[i]
            if i <= maxPips then
                p:ClearAllPoints()
                p:SetSize(pipW, pipH)
                p:SetPoint("LEFT", pipsHolder, "LEFT", (i - 1) * (pipW + gap), 0)
                if i <= curPips then
                    ST.ApplyGradient(p._fill, "HORIZONTAL", r1, g1, b1, 0.98, r2, g2, b2, 0.98)
                    p._fill:Show()
                    if i > prevCount and not M.IsUnlockQuiet() and M.PlayProcPulse then
                        M.PlayProcPulse(p, { r = r2, g = g2, b = b2, radius = rad, peakAlpha = 0.42, duration = 0.18, throttle = 0 })
                    end
                else
                    p._fill:Hide()
                end
                p:Show()
            else
                p:Hide()
            end
        end
    else
        lastClassPowerSig = nil
        lastComboCount = 0
        pipsHolder:Hide()
    end
end

----------------------------------------------------------------------
--  6) 构建玩家棱镜双翼横轴（kkowoUI_CoreHUD）
----------------------------------------------------------------------
local function BuildCoreHUD()
    if CH.coreFrame then return end
    local db = mod:GetDB()
    local wingW = F.PlainNumber(db.wingWidth, 142) or 142
    local barH = F.PlainNumber(db.barHeight, 20) or 20
    local pad = 3
    local prismW = 4
    local innerGap = 2
    local chassisW = wingW * 2 + prismW + innerGap * 2 + pad * 2
    local chassisH = barH + pad * 2

    local f = CreateFrame("Frame", "kkowoUI_CoreHUD", _G.UIParent)
    f:SetSize(chassisW, chassisH)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(12)
    f:EnableMouse(false)

    -- 一体圆角暗玻璃底盘（封装左血翼 + 4px 中央光棱 + 右资源翼，外框纯色温表征进战/休息/OT）
    local chassis = CreateFrame("Frame", nil, f)
    chassis:SetSize(chassisW, chassisH)
    chassis:SetAllPoints(f)
    chassis:SetFrameLevel(f:GetFrameLevel())
    chassis:EnableMouse(false)
    local chBg = chassis:CreateTexture(nil, "BACKGROUND", nil, -7)
    chBg:SetAllPoints(chassis)
    chBg:SetTexture(ST.TEX.FLAT)
    ST.ApplyGradient(chBg, "VERTICAL", 0.024, 0.028, 0.040, 0.92, 0.062, 0.068, 0.092, 0.88)
    chassis._bg = chBg
    local chSpec = chassis:CreateTexture(nil, "BORDER", nil, 1)
    ST.Hairline(chSpec, false)
    chSpec:SetPoint("TOPLEFT", chassis, "TOPLEFT", 2, -1)
    chSpec:SetPoint("TOPRIGHT", chassis, "TOPRIGHT", -2, -1)
    chSpec:SetColorTexture(1, 1, 1, 0.11)
    chassis._topSpec = chSpec
    chassis._kkRad = 7
    f._chassis = chassis

    -- 1) 中央 4px 垂直状态光棱（无圆球、无贴片，纯色温导光结构）
    local prism = CreateFrame("Frame", nil, chassis)
    prism:SetSize(prismW, barH)
    prism:SetPoint("CENTER", chassis, "CENTER", 0, 0)
    prism:SetFrameLevel(chassis:GetFrameLevel() + 5)
    prism:EnableMouse(false)

    local pGlow = prism:CreateTexture(nil, "BACKGROUND", nil, -3)
    pGlow:SetSize(22, barH + 16)
    pGlow:SetPoint("CENTER", prism, "CENTER", 0, 0)
    pGlow:SetTexture(ST.TEX.SOFT_GLOW)
    pGlow:SetBlendMode("ADD")
    pGlow:SetAlpha(0.28)
    pGlow._kkMoverIgnore = true
    pGlow:Hide()
    prism._glow = pGlow
    prism._glowAG = M.EnsurePulseAlpha(pGlow, 0.20, 0.46, 1.9)
    M.RegisterLoopAnim(prism._glowAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and ST.GetFXIntensity() ~= "off"
            and pGlow:IsVisible() and IsPlayerInCombatSafe()
    end)

    local pCore = prism:CreateTexture(nil, "ARTWORK", nil, 2)
    pCore:SetAllPoints(prism)
    pCore:SetTexture(ST.TEX.FLAT)
    ST.ApplyGradient(pCore, "VERTICAL", 0.26, 0.30, 0.38, 0.74, 0.44, 0.48, 0.58, 0.74)
    prism._core = pCore

    local pHi = prism:CreateTexture(nil, "OVERLAY", nil, 2)
    ST.Hairline(pHi, true)
    pHi:SetPoint("TOP", prism, "TOP", 0, -1)
    pHi:SetPoint("BOTTOM", prism, "BOTTOM", 0, 1)
    pHi:SetColorTexture(1, 1, 1, 0.24)
    prism._hi = pHi
    f._prism = prism

    -- 2) 左翼玩家血条（反向贴中填充）
    local hpWing = CreateWingBar(chassis, wingW, barH, true)
    hpWing._noOwnBorder = true
    hpWing:SetPoint("RIGHT", prism, "LEFT", -innerGap, 0)
    hpWing:SetFrameLevel(chassis:GetFrameLevel() + 2)
    hpWing._trail = M.AttachHealthTrail(hpWing._bar, {
        delay = db.trailDelay or 0.16,
        reverse = true,
        color = ST.COLORS.trail,
        levelOffset = -1,
    })
    hpWing._spark = M.AttachEdgeSpark(hpWing._bar, {
        reverse = true, width = 18, extraHeight = 4, a = 0.78, maskHost = hpWing,
    })
    hpWing._spark:SetShown(false)
    hpWing._flow = M.AttachBarLivingFlow(hpWing, hpWing._bar, {
        reverse = true, period = 2.8, peakAlpha = 0.32, softAlpha = 0.18, depthAlpha = 0.26, depthSoftAlpha = 0.14,
    })
    local otGlow = hpWing:CreateTexture(nil, "OVERLAY", nil, 5)
    otGlow:SetAllPoints(hpWing)
    otGlow:SetTexture(ST.TEX.FLAT)
    otGlow:SetBlendMode("ADD")
    otGlow:SetVertexColor(1.00, 0.22, 0.24, 1)
    otGlow._kkMoverIgnore = true
    otGlow:Hide()
    hpWing._otGlow = otGlow
    hpWing._otGlowAG = M.EnsurePulseAlpha(otGlow, 0.10, 0.30, 1.05)
    M.RegisterLoopAnim(hpWing._otGlowAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and otGlow:IsVisible()
    end)
    f._hpWing = hpWing

    -- 3) 右翼主资源条（正向贴中填充，内嵌 5s/2s 回蓝火花）
    local ppWing = CreateWingBar(chassis, wingW, barH, false)
    ppWing._noOwnBorder = true
    ppWing:SetPoint("LEFT", prism, "RIGHT", innerGap, 0)
    ppWing:SetFrameLevel(chassis:GetFrameLevel() + 2)
    ppWing._trail = M.AttachHealthTrail(ppWing._bar, {
        delay = 0.14,
        reverse = false,
        color = { 0.85, 0.92, 1.00, 0.55 },
        levelOffset = -1,
    })
    ppWing._spark = M.AttachEdgeSpark(ppWing._bar, {
        reverse = false, width = 16, extraHeight = 4, a = 0.68, maskHost = ppWing,
    })
    ppWing._spark:SetShown(false)
    ppWing._flow = M.AttachBarLivingFlow(ppWing, ppWing._bar, {
        reverse = false, period = 3.2, peakAlpha = 0.30, softAlpha = 0.16, depthAlpha = 0.24, depthSoftAlpha = 0.13,
    })
    local lowManaGlow = ppWing:CreateTexture(nil, "OVERLAY", nil, 5)
    lowManaGlow:SetAllPoints(ppWing)
    lowManaGlow:SetTexture(ST.TEX.FLAT)
    lowManaGlow:SetBlendMode("ADD")
    lowManaGlow:SetVertexColor(0.26, 0.62, 1.00, 1)
    lowManaGlow._kkMoverIgnore = true
    lowManaGlow:Hide()
    ppWing._lowManaGlow = lowManaGlow
    ppWing._lowManaAG = M.EnsurePulseAlpha(lowManaGlow, 0.08, 0.26, 1.45)
    M.RegisterLoopAnim(ppWing._lowManaAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and lowManaGlow:IsVisible()
    end)
    f._ppWing = ppWing

    -- 4) 按需浮现的连击点/副资源分格细轨（支持双翼上方 / 下方自由切换）
    local classPips = CreateFrame("Frame", nil, f)
    classPips:SetSize(math_floor(chassisW * 0.62), 5)
    classPips:SetPoint("TOP", chassis, "BOTTOM", 0, -5)
    classPips:SetFrameLevel(chassis:GetFrameLevel() + 4)
    classPips:EnableMouse(false)
    classPips._pips = {}
    for i = 1, 7 do
        local p = CreateFrame("Frame", nil, classPips)
        p:SetSize(24, 5)
        local pbg = p:CreateTexture(nil, "BACKGROUND")
        pbg:SetAllPoints()
        pbg:SetColorTexture(0.035, 0.040, 0.056, 0.88)
        local pfill = p:CreateTexture(nil, "ARTWORK")
        pfill:SetAllPoints()
        pfill:SetTexture(ST.TEX.FLAT)
        pfill:Hide()
        ST.MaskTexture(p, pbg, 2)
        ST.MaskTexture(p, pfill, 2)
        ST.ApplyRoundedBorder(p, 2, 0.12, 0.14, 0.19, 0.88, 3)
        p._bg = pbg
        p._fill = pfill
        p:Hide()
        classPips._pips[i] = p
    end
    classPips:Hide()
    f._classPips = classPips

    -- 5) 独立高层级文字承载层（高于血蓝填充与光棱）
    local textLayer = CreateFrame("Frame", nil, f)
    textLayer:SetAllPoints(f)
    textLayer:SetFrameLevel(chassis:GetFrameLevel() + 9)
    textLayer:EnableMouse(false)
    f._textLayer = textLayer

    local hpText = textLayer:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(hpText, 12, 0.98, 0.99, 1.00, 1)
    hpText:SetShadowOffset(1, -1)
    hpText:SetPoint("RIGHT", hpWing, "RIGHT", -8, 0)
    hpText:SetJustifyH("RIGHT")
    hpText:SetWordWrap(false)
    f._hpText = hpText

    local ppText = textLayer:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(ppText, 12, 0.96, 0.98, 1.00, 1)
    ppText:SetShadowOffset(1, -1)
    ppText:SetPoint("LEFT", ppWing, "LEFT", 8, 0)
    ppText:SetJustifyH("LEFT")
    ppText:SetWordWrap(false)
    f._ppText = ppText

    F.Mover.Register({
        key = "CoreHUD",
        label = "棱镜双翼血蓝条",
        frame = f,
        order = 12,
        defaultPoint = "CENTER",
        defaultRelPoint = "CENTER",
        defaultX = 0,
        defaultY = -205,
        allowShiftDrag = false,
        getInsets = function() return F.Mover.ContentInsets(f, 3) end,
        isHidden = function() return not (mod._active and mod:GetDB().showCoreHUD ~= false) end,
    })
    f:EnableMouse(false)

    f:Hide()
    CH.coreFrame = f
end

CH.GetBarRadius = GetBarRadius
CH.CreateWingBar = CreateWingBar
CH.ApplyWingStyle = ApplyWingStyle
CH.IsPlayerInCombatSafe = IsPlayerInCombatSafe
CH.UpdateIdleFade = UpdateIdleFade
CH.UpdateUpperRightClassPower = UpdateUpperRightClassPower
CH.BuildCoreHUD = BuildCoreHUD
