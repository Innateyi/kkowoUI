----------------------------------------------------------------------
--  kkowoUI_CoreHUD — CoreHUD/CoreHUD_Wings.lua
--  居中双翼核心 HUD、中央旋转技能球、上方挥砍/副资源条与方案 A 增益减益带
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local CH = F._CoreHUD
if not CH then return end

local ipairs, math_cos, math_floor, math_max, math_min, math_pi, math_sin, pairs, pcall, select, setmetatable, tostring, type =
    ipairs, math.cos, math.floor, math.max, math.min, math.pi, math.sin, pairs, pcall, select, setmetatable, tostring, type
local string_format = string.format
local CreateFrame = CreateFrame
local GetTime = GetTime
local C_Timer = C_Timer
local InCombatLockdown = InCombatLockdown

local ST = F.StyleTokens
local M = F.Motion
local mod = CH.mod
local AIM_CLASSES, AIM_TIME = CH.AIM_CLASSES, CH.AIM_TIME
local ASPECT_SPELLS, DEBUFF_TYPE_COLORS = CH.ASPECT_SPELLS, CH.DEBUFF_TYPE_COLORS
local IsPermanentOrAspectSpell = CH.IsPermanentOrAspectSpell
local GetSpellNameSafe, GetSpellIconSafe = CH.GetSpellNameSafe, CH.GetSpellIconSafe
local GetSpellSchoolSafe, GetSpellSchoolColorSafe = CH.GetSpellSchoolSafe, CH.GetSpellSchoolColorSafe
local GetClassCrestIcon, GetActiveShapeshiftInfo = CH.GetClassCrestIcon, CH.GetActiveShapeshiftInfo
local swingState, orbState, trState = CH.swingState, CH.orbState, CH.trState
local wingShownInstanceIDs, wingShownIndices, wingShownIcons = CH.wingShownInstanceIDs, CH.wingShownIndices, CH.wingShownIcons
local dedupedAuraBtns, dedupedAuraBtnList, auraAlphaGuarded = CH.dedupedAuraBtns, CH.dedupedAuraBtnList, CH.auraAlphaGuarded

----------------------------------------------------------------------
--  1) 构建居中双翼核心 HUD（CoreHUD）
----------------------------------------------------------------------
local function GetBarRadius(barH)
    local r = ST.GetCornerRadius(6)
    if r <= 0 then return 0 end
    local cap = math_max(2, math_floor(barH * 0.50))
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
    local rad = radius or GetBarRadius(F.PlainNumber(holder:GetHeight(), 16) or 16)
    -- 2-T 自制明暗条体贴图联动（关闭 fx_barTexture 时换回 FLAT）
    local wantFill = ST.GetBarFillTexture and ST.GetBarFillTexture(false, fxOverride) or ST.TEX.FLAT
    if holder._bar and holder._bar._kkFillPath ~= wantFill then
        holder._bar:SetStatusBarTexture(wantFill)
        holder._bar._kkFillPath = wantFill
        holder._bar._kkGradCache = nil
    end
    -- 柔和微透色融玻璃底槽：统一到施法条的 0.44 半透明，避免冷却/挥砍/血条底槽黑度不一致
    if holder._bg then
        holder._bg:SetVertexColor(r1 * 0.16 + 0.06, g1 * 0.16 + 0.06, b1 * 0.16 + 0.08, 0.44)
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
        if holder._aimZone then ST.MaskTexture(holder, holder._aimZone, rad) end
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
        ST.ApplyRoundedBorder(holder, rad, 0.05, 0.06, 0.09, 0.86, 6)
    else
        if holder._spark and holder._spark.SyncMask then
            holder._spark:SyncMask(holder, 0)
        end
        F.Theme.StylePanel(holder, 0, 0.80)
        if holder._fuiBorders then
            for _, ln in ipairs(holder._fuiBorders) do ln:Show() end
        end
    end
    -- 重建圆角遮罩后，同步把治疗预估/吸收盾/超量线、条内轻流光与受击闪光叠层重挂到外层 holder 遮罩（或圆角归零时卸载）
    -- 注意：这里不能用 Refresh，否则每次换目标/重设样式都会把流光动画从 0 重播，表现为“闪一下”。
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

local SetCombatBadge -- 战斗徽章显隐（定义在技能球段）
local hasActiveDebuffs = false
CH.lastIdleAlpha = nil

local function IsPlayerInCombatSafe()
    if _G.InCombatLockdown and _G.InCombatLockdown() then return true end
    if _G.UnitAffectingCombat then
        local ok, cbt = pcall(_G.UnitAffectingCombat, "player")
        if ok and not F.IsSecret(cbt) and cbt == true then return true end
    end
    return false
end

local function UnitExistsSafeLocal(unit)
    if not _G.UnitExists then return false end
    local ok, ex = pcall(_G.UnitExists, unit)
    return ok and not F.IsSecret(ex) and ex == true
end

local ORB_STATE_STYLE = {
    cast = { 0.76, 0.58, 1.00, 0.98 }, -- 施法回退色：柔紫
}

-- PrettyTooltip 学派色的本地回退（工具提示插件未加载时也能分色）
local ORB_SCHOOL_FALLBACK = {
    Arcane    = { 0.92, 0.38, 0.84 },
    Fire      = { 1.00, 0.43, 0.11 },
    Frost     = { 0.30, 0.78, 0.97 },
    Holy      = { 0.98, 0.73, 0.22 },
    Nature    = { 0.50, 0.80, 0.28 },
    Shadow    = { 0.76, 0.45, 1.00 },
    Holyfire  = { 0.99, 0.58, 0.16 },
    Frostfire = { 0.18, 0.78, 0.72 },
    Physical  = { 0.86, 0.86, 0.90 },
}

-- 施法态取色：技能学派（PrettyTooltip 卡片同源）优先；读条 >= 2.4s 视为
-- “重施法”，额外加一圈外环强化。没有学派时回退柔紫，不破坏原观感。
local function ResolveCastOrbStyle(now)
    local name, school, duration
    if orbState.castActive then
        name = orbState.castName
        school = orbState.castSchool
        duration = orbState.castDuration or 0
    elseif now < (orbState.lastSpellUntil or 0) then
        name = orbState.lastSpellName
        school = orbState.lastSpellSchool
        duration = orbState.lastSpellDuration or 0
    else
        return nil
    end
    if (not school) and name then
        school = GetSpellSchoolSafe and GetSpellSchoolSafe(name, orbState.castSpellID) or nil
    end
    local r, g, b
    if GetSpellSchoolColorSafe then
        r, g, b = GetSpellSchoolColorSafe(school)
    end
    if not r then
        local fb = school and ORB_SCHOOL_FALLBACK[school]
        if fb then
            r, g, b = fb[1], fb[2], fb[3]
        else
            local st = ORB_STATE_STYLE.cast
            r, g, b = st[1], st[2], st[3]
        end
    end
    local major = (duration or 0) >= 2.4
    return r, g, b, major, school, duration
end

-- 技能球状态：纯净施法核心（不再与上方挥砍条重复显示挥砍计时）；施法取学派色，待机回职业色。
local function ResolveOrbState(now)
    if orbState.castActive or now < (orbState.lastSpellUntil or 0) then return "cast" end
    return "idle"
end

local function UpdateOrbAmbientGlow()
    if not (CH.coreFrame and CH.coreFrame._orb) then return end
    local orb = CH.coreFrame._orb
    local db = mod:GetDB()
    local glowOn = db.orbGlow ~= false
    local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
    local inCombat = IsPlayerInCombatSafe()
    local now = GetTime()
    local orbStateKey = ResolveOrbState(now)
    local isCastState = orbStateKey == "cast"
    local castR, castG, castB, castMajor = ResolveCastOrbStyle(now)
    local energized = inCombat or orbState.castActive or (now < (orbState.lastSpellUntil or 0))

    local unlockOn = M.IsUnlockQuiet() or ((F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked()) == true)
    local ringR, ringG, ringB, ringA
    local st = ORB_STATE_STYLE[orbStateKey]
    if isCastState and castR then
        ringR, ringG, ringB = castR, castG, castB
        ringA = castMajor and 0.98 or 0.94
    elseif st then
        ringR, ringG, ringB, ringA = st[1], st[2], st[3], st[4]
    else
        ringR, ringG, ringB = r2, g2, b2
        ringA = inCombat and 0.90 or 0.72
    end

    -- 饱和职业/学派色背光晕：脱战静止时保持柔和静态微光（零闪烁），进战/施法才呼吸脉动
    if orb._halo then
        if not glowOn then
            if orb._haloAG and orb._haloAG:IsPlaying() then orb._haloAG:Stop() end
            orb._halo:Hide()
        else
            orb._halo:SetVertexColor(ringR, ringG, ringB, 1)
            if unlockOn or not energized then
                if orb._haloAG and orb._haloAG:IsPlaying() then orb._haloAG:Stop() end
                orb._halo:SetAlpha(0.20)
            else
                if orb._haloAG and orb._haloAG._al then
                    orb._haloAG._al:SetFromAlpha(0.26)
                    orb._haloAG._al:SetToAlpha(0.46)
                    if not orb._haloAG:IsPlaying() then orb._haloAG:Play() end
                end
            end
            orb._halo:Show()
        end
    end
    -- 受控单层彩色旋转流光弧：仅在进战或施法激活时旋转显示，脱战静止/解锁/退出演示立刻停转隐藏
    if orb._spinArc then
        if (not glowOn) or (not energized) or unlockOn then
            if orb._spinAG and orb._spinAG:IsPlaying() then orb._spinAG:Stop() end
            orb._spinArc:Hide()
        else
            orb._spinArc:SetVertexColor(ringR, ringG, ringB, 0.64)
            orb._spinArc:Show()
            if orb._spinAG and not orb._spinAG:IsPlaying() then orb._spinAG:Play() end
        end
    end
    -- 外层副环仅在施法期间以克制学派色反向轻旋，强化读条流光质感
    if orb._spinArc2 then
        if glowOn and orbState.castActive and (db.orbCastRing ~= false) and not unlockOn then
            orb._spinArc2:SetVertexColor(ringR, ringG, ringB, castMajor and 0.46 or 0.32)
            orb._spinArc2:Show()
            if orb._spinAG2 and not orb._spinAG2:IsPlaying() then orb._spinAG2:Play() end
        else
            if orb._spinAG2 and orb._spinAG2:IsPlaying() then orb._spinAG2:Stop() end
            orb._spinArc2:Hide()
        end
    end
    if orb._burstRing then
        orb._burstRing:SetVertexColor(ringR, ringG, ringB, 0.82)
    end
    if orb._flash then
        orb._flash:SetVertexColor(ringR, ringG, ringB, 0.42)
    end
    if orb._stateRing then
        if orb._stateKey ~= orbStateKey or orb._stateCombat ~= inCombat
            or orb._stateR ~= ringR or orb._stateG ~= ringG or orb._stateB ~= ringB
            or orb._stateA ~= ringA then
            orb._stateKey = orbStateKey
            orb._stateCombat = inCombat
            orb._stateR, orb._stateG, orb._stateB, orb._stateA = ringR, ringG, ringB, ringA
            orb._stateRing:SetVertexColor(ringR, ringG, ringB, ringA)
        end
        orb._stateRing:SetShown(true)
    end
    if orb._majorRing then
        if glowOn and isCastState and castMajor and castR and not unlockOn then
            orb._majorRing:SetVertexColor(castR, castG, castB, 0.72)
            orb._majorRing:Show()
        else
            orb._majorRing:Hide()
        end
    end
end

-- 供本地场景测试/诊断直接读取或重刷技能球状态色（不改变正式事件链）
CH.GetOrbVisualState = ResolveOrbState
CH.RefreshOrbVisual = UpdateOrbAmbientGlow

-- 提案 #1：现代化「休息指示器（Rested Indicator）」
-- 主城/旅店脱战时在中球外缘亮起温润星蓝/淡金呼吸微光环 + 右下极简 Zzz 徽标，离城或进战 0.25s 平滑淡出
local function UpdateRestedIndicator(instant)
    local orb = CH.coreFrame and CH.coreFrame._orb
    if not (orb and orb._restRing and orb._restBadge) then return end
    local db = mod:GetDB()
    local resting = false
    if db.restedIndicator ~= false and _G.IsResting then
        local okR, v = pcall(_G.IsResting)
        if okR and not F.IsSecret(v) and v == true then
            resting = true
        end
    end
    local show = mod._active == true and resting and (not IsPlayerInCombatSafe())
    local unlockOn = M.IsUnlockQuiet()
    if show then
        if orb._restRingAG and orb._restRingAG:IsPlaying() then orb._restRingAG:Stop() end
        orb._restRing:Show()
        orb._restBadge:Show()
        -- 休息外环保持静谧温润静态星蓝（不循环闪烁），与右下角 Zzz 徽标形成克制的主城辨识
        F.Theme.FadeTo(orb._restRing, unlockOn and 0.30 or 0.36, 0, false)
        if instant then
            F.Theme.FadeTo(orb._restBadge, 1, 0, false)
        else
            F.Theme.FadeTo(orb._restBadge, 1, 0.25, false)
        end
    else
        if orb._restRingAG and orb._restRingAG:IsPlaying() then orb._restRingAG:Stop() end
        if instant then
            F.Theme.FadeTo(orb._restRing, 0, 0, true)
            F.Theme.FadeTo(orb._restBadge, 0, 0, true)
        else
            if orb._restRing:IsShown() then F.Theme.FadeTo(orb._restRing, 0, 0.25, true) end
            if orb._restBadge:IsShown() then F.Theme.FadeTo(orb._restBadge, 0, 0.25, true) end
        end
    end
end

-- 提案 #3 & #9 合并联动：副本 OT / 高仇恨边缘呼吸预警（联动敌对 ToT 指向自己）+ 有蓝职业低蓝柔和脉动
local function IsPlayerTankRoleSafe()
    if _G.GetSpecialization and _G.GetSpecializationRole then
        local okS, spec = pcall(_G.GetSpecialization)
        if okS and spec then
            local okR, role = pcall(_G.GetSpecializationRole, spec)
            if okR and F.PlainString(role, nil) == "TANK" then return true end
        end
    end
    local cls = F.GetPlayerClass()
    if cls == "WARRIOR" and _G.GetShapeshiftForm then
        local okF, f = pcall(_G.GetShapeshiftForm)
        if okF and F.PlainNumber(f, 0) == 2 then return true end -- 防御姿态
    elseif cls == "DRUID" then
        if _G.GetShapeshiftFormID then
            local okID, fid = pcall(_G.GetShapeshiftFormID)
            local idNum = okID and F.PlainNumber(fid, nil) or nil
            if idNum == 5 or idNum == 8 then return true end -- 熊形态 / 巨熊形态
            if idNum ~= nil then return false end
        end
        if _G.GetShapeshiftForm then
            local okF, f = pcall(_G.GetShapeshiftForm)
            if okF and F.PlainNumber(f, 0) == 1 then return true end -- 兼容兜底
        end
    end
    return false
end

local function UpdateThreatAndManaGlow()
    if not CH.coreFrame then return end
    local db = mod:GetDB()
    local unlockOn = M.IsUnlockQuiet()
    local inCombat = IsPlayerInCombatSafe()

    -- 1) 左翼血条边缘 OT / 失仇恨预警
    local hpGlow = CH.coreFrame._hpWing and CH.coreFrame._hpWing._otGlow
    local hpAG = CH.coreFrame._hpWing and CH.coreFrame._hpWing._otGlowAG
    if hpGlow then
        local level = 0 -- 0=无, 1=琥珀警告(将OT/坦克失仇恨), 2=珊瑚红危险(已OT/敌对ToT锁头)
        if mod._active and inCombat and not unlockOn and db.threatEdgeGlow ~= false then
            local sit = _G.UnitThreatSituation and F.PlainNumber(_G.UnitThreatSituation("player"), nil)
            local totMe = CH.topTargetFrame and CH.topTargetFrame._totBar
                and CH.topTargetFrame._totBar:IsShown() and CH.topTargetFrame._totBar._targetingMe == true
            local isTank = IsPlayerTankRoleSafe()
            if isTank then
                local inGroup = (_G.IsInGroup and _G.IsInGroup()) or (_G.IsInRaid and _G.IsInRaid())
                local hasHostile = false
                if UnitExistsSafeLocal("target") and _G.UnitCanAttack then
                    local okA, canAtk = pcall(_G.UnitCanAttack, "player", "target")
                    if okA and not F.IsSecret(canAtk) and canAtk == true then
                        hasHostile = true
                    end
                end
                if inGroup and hasHostile and sit ~= nil and sit <= 1 then
                    level = 1
                end
            else
                if (sit and sit >= 3) or totMe then
                    level = 2
                elseif sit and sit == 2 then
                    level = 1
                end
            end
        end
        if level > 0 then
            if level == 2 then
                hpGlow:SetVertexColor(1.00, 0.24, 0.28, 1)
            else
                hpGlow:SetVertexColor(0.98, 0.64, 0.20, 1)
            end
            hpGlow:Show()
            if hpAG and not hpAG:IsPlaying() then hpAG:Play() end
        else
            if hpAG and hpAG:IsPlaying() then hpAG:Stop() end
            hpGlow:Hide()
        end
    end

    -- 2) 右翼蓝条低蓝(<=25%)温和青紫微脉动
    local ppGlow = CH.coreFrame._ppWing and CH.coreFrame._ppWing._lowManaGlow
    local ppAG = CH.coreFrame._ppWing and CH.coreFrame._ppWing._lowManaAG
    if ppGlow then
        local showLowMana = false
        if mod._active and not unlockOn and db.lowManaPulse ~= false then
            local dead = _G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player")
            if not (not F.IsSecret(dead) and dead == true) then
                local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), -1) or -1
                if pType == 0 then
                    local cur = _G.UnitPower and F.PlainNumber(_G.UnitPower("player", 0), nil)
                    local mx = _G.UnitPowerMax and F.PlainNumber(_G.UnitPowerMax("player", 0), nil)
                    if cur and mx and mx > 0 then
                        local pct = cur / mx
                        showLowMana = (pct <= 0.25) or (ppGlow:IsShown() and pct <= 0.28)
                    end
                end
            end
        end
        if showLowMana then
            ppGlow:Show()
            if ppAG and not ppAG:IsPlaying() then ppAG:Play() end
        else
            if ppAG and ppAG:IsPlaying() then ppAG:Stop() end
            ppGlow:Hide()
        end
    end
end

SetCombatBadge = function(on, animate)
    local badge = CH.coreFrame and CH.coreFrame._orb and CH.coreFrame._orb._combatIcon
    if not badge then return end
    local quiet = M.IsUnlockQuiet()
    if on then
        F.Theme.FadeTo(badge, 1, 0) -- 中止可能仍在进行的淡出
        badge:Show()
        if quiet then
            if badge._glowAG and badge._glowAG:IsPlaying() then badge._glowAG:Stop() end
        else
            if badge._glowAG and not badge._glowAG:IsPlaying() then badge._glowAG:Play() end
            if animate then M.PlayScalePop(badge, 1.28, 0.22) end
        end
    elseif badge:IsShown() then
        if badge._glowAG then badge._glowAG:Stop() end
        if animate and not quiet then
            F.Theme.FadeTo(badge, 0, 0.28, true)
        else
            badge:Hide()
        end
    end
end

local function IsVectorClassEmblem(iconPath)
    if iconPath == ST.TEX.LOGO_FLAT then return true end
    if type(iconPath) == "string" and iconPath:find("Icons\\Classes\\Class_", 1, true) then
        return true
    end
    return false
end

local function SetOrbTexCoords(texObj, iconPath)
    if IsVectorClassEmblem(iconPath) then
        texObj:SetTexCoord(0, 1, 0, 1)
        if iconPath == ST.TEX.LOGO_FLAT then
            local _, _, _, r2, g2, b2 = ST.GetClassGradient()
            texObj:SetVertexColor(r2, g2, b2, 0.96)
        else
            -- 全 10 职业重绘全彩矢量徽标：原生全彩渲染，绝不单色染色覆盖细节
            texObj:SetVertexColor(1, 1, 1, 1)
        end
    else
        texObj:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        texObj:SetVertexColor(1, 1, 1, 1)
    end
end

local function UpdateOrbAppearance(triggerBurst)
    if not CH.coreFrame or not CH.coreFrame._orb then return end
    local orb = CH.coreFrame._orb
    local db = mod:GetDB()
    orb:SetShown(db.showOrb ~= false)
    if db.showOrb == false then return end

    local now = GetTime()
    local nextIcon
    local isSkillIcon = false
    if orbState.castActive and orbState.castIcon then
        nextIcon = orbState.castIcon
        isSkillIcon = true
    elseif orbState.lastSpellIcon and now < (orbState.lastSpellUntil or 0) then
        nextIcon = orbState.lastSpellIcon
        isSkillIcon = true
    else
        nextIcon = GetClassCrestIcon()
    end

    local prevIcon = orbState.currentIcon
    local changed = (nextIcon ~= prevIcon)
    if changed or triggerBurst then
        orbState.currentIcon = nextIcon
        if changed and prevIcon and orb._iconPrev then
            pcall(orb._iconPrev.SetTexture, orb._iconPrev, prevIcon)
            SetOrbTexCoords(orb._iconPrev, prevIcon)
        end
        pcall(orb._icon.SetTexture, orb._icon, nextIcon)
        SetOrbTexCoords(orb._icon, nextIcon)

        if not M.IsUnlockQuiet() then
            if changed then
                -- 丝滑双层交叉溶解：切入技能 0.20s 柔顺浮现，施法结束回默认图标 0.24s 平滑淡回，零跳切
                M.PlayIconCrossfade(orb._icon, (prevIcon and orb._iconPrev) or nil, isSkillIcon and 0.20 or 0.24, not isSkillIcon)
                if isSkillIcon then
                    M.PlayOrbBurst(orb._burstRing, orb._flash, 0.38)
                end
            elseif triggerBurst and isSkillIcon then
                M.PlayOrbBurst(orb._burstRing, orb._flash, 0.34)
            end
        elseif orb._iconPrev then
            orb._iconPrev:Hide()
            orb._icon:SetAlpha(1)
        end
    end
    UpdateOrbAmbientGlow()
end

local function HideOrbChannelTicks(orb)
    if not (orb and orb._tickDots) then return end
    for i = 1, #orb._tickDots do
        local dot = orb._tickDots[i]
        if dot then
            dot:Hide()
            if dot._shadow then dot._shadow:Hide() end
        end
    end
end

local function SetOrbChannelTicks(spellID, show, spellName, duration)
    local orb = CH.coreFrame and CH.coreFrame._orb
    if not (orb and orb._tickDots) then return end
    local count = (show and ST.GetChannelTicks and ST.GetChannelTicks(spellID, spellName, duration)) or 0
    if count <= 1 or count > 16 then
        HideOrbChannelTicks(orb)
        return
    end
    local orbW = F.PlainNumber(orb:GetWidth(), 44) or 44
    local r = orbW * 0.5 + 0.5
    local tickLen = (count > 8) and 6 or 7
    local tickThick = (count > 8) and 1.5 or 2
    local nTicks = math_min(#orb._tickDots, count - 1)
    for i = 1, #orb._tickDots do
        local dot = orb._tickDots[i]
        if i <= nTicks then
            local ang = (math_pi * 0.5) - (2 * math_pi * (i / count))
            local ox = math_cos(ang) * r
            local oy = math_sin(ang) * r
            dot:ClearAllPoints()
            dot:SetSize(tickLen, tickThick)
            dot:SetPoint("CENTER", orb, "CENTER", ox, oy)
            if dot.SetRotation then pcall(dot.SetRotation, dot, ang) end
            dot:Show()
            if dot._shadow then
                dot._shadow:ClearAllPoints()
                dot._shadow:SetSize(tickLen + 2, tickThick + 2)
                dot._shadow:SetPoint("CENTER", orb, "CENTER", ox, oy)
                if dot._shadow.SetRotation then pcall(dot._shadow.SetRotation, dot._shadow, ang) end
                dot._shadow:Show()
            end
        else
            dot:Hide()
            if dot._shadow then dot._shadow:Hide() end
        end
    end
end

local function SetOrbLatencyArc(duration, latencySec, isChannel)
    local orb = CH.coreFrame and CH.coreFrame._orb
    local latCD = orb and orb._latencyCD
    if not latCD then return end
    local db = mod:GetDB()
    if not (db.orbCastRing ~= false and db.orbCastLatency ~= false) or not duration or duration <= 0.15 or not latencySec or latencySec <= 0.015 then
        if latCD.Resume then pcall(latCD.Resume, latCD) end
        if latCD.Clear then pcall(latCD.Clear, latCD) end
        latCD:Hide()
        return
    end
    local frac = math_max(0.03, math_min(0.42, latencySec / duration))
    local now = GetTime()
    -- 利用 Cooldown 暂停切片：在圆环读条终点末端绘制精确珊瑚红延迟安全弧，零 OnUpdate
    if latCD.Resume then pcall(latCD.Resume, latCD) end
    if latCD.Clear then pcall(latCD.Clear, latCD) end
    if latCD.SetReverse then pcall(latCD.SetReverse, latCD, isChannel ~= true) end
    if latCD.SetSwipeColor then pcall(latCD.SetSwipeColor, latCD, 1.00, 0.34, 0.44, 0.86) end
    if latCD.SetCooldown then
        pcall(latCD.SetCooldown, latCD, now - duration * (1 - frac), duration)
        if latCD.Pause then pcall(latCD.Pause, latCD) end
        latCD:Show()
    end
end

local function SetOrbTimerArc(startTime, duration, activeColorR, activeColorG, activeColorB, opts)
    if not CH.coreFrame or not CH.coreFrame._orb then return end
    local orb = CH.coreFrame._orb
    local db = mod:GetDB()
    local cd = orb._cd
    local cdGlow = orb._cdGlow
    local isCast = opts and opts.isCast == true
    local isChannel = opts and opts.isChannel == true
    if startTime and duration and duration > 0.05 and (not isCast or db.orbCastRing ~= false) then
        local r, g, b = activeColorR, activeColorG, activeColorB
        if not r then
            local castR, castG, castB = ResolveCastOrbStyle(GetTime())
            if isCast and castR then
                r, g, b = castR, castG, castB
            else
                local _, _, _, cr, cg, cb = ST.GetClassGradient()
                r, g, b = cr, cg, cb
            end
        end
        if cd and cd.SetCooldown then
            if cd.SetReverse then pcall(cd.SetReverse, cd, not isChannel) end
            pcall(cd.SetCooldown, cd, startTime, duration)
            if cd.SetSwipeColor then
                pcall(cd.SetSwipeColor, cd, r, g, b, isCast and 0.96 or 0.84)
            end
            cd:Show()
        end
        if cdGlow and cdGlow.SetCooldown then
            if isCast and db.orbGlow ~= false and not M.IsUnlockQuiet() then
                if cdGlow.SetReverse then pcall(cdGlow.SetReverse, cdGlow, not isChannel) end
                pcall(cdGlow.SetCooldown, cdGlow, startTime, duration)
                if cdGlow.SetSwipeColor then
                    pcall(cdGlow.SetSwipeColor, cdGlow, r, g, b, 0.54)
                end
                cdGlow:Show()
            else
                cdGlow:Hide()
            end
        end
        if isCast then
            SetOrbLatencyArc(duration, opts and opts.latency or 0, isChannel)
            SetOrbChannelTicks(opts and opts.spellID, isChannel, opts and opts.spellName, duration)
        else
            SetOrbLatencyArc(nil, nil, false)
            SetOrbChannelTicks(nil, false, nil, nil)
        end
    else
        if cd then
            if cd.Clear then pcall(cd.Clear, cd) end
            cd:Hide()
        end
        if cdGlow then
            if cdGlow.Clear then pcall(cdGlow.Clear, cdGlow) end
            cdGlow:Hide()
        end
        SetOrbLatencyArc(nil, nil, false)
        SetOrbChannelTicks(nil, false, nil, nil)
    end
    UpdateOrbAmbientGlow()
end

-- 施法受击打退/延迟微回弹提示
local function PlayOrbDelayPulse()
    local orb = CH.coreFrame and CH.coreFrame._orb
    if not orb or M.IsUnlockQuiet() then return end
    if orb._flash then
        if F.Theme.StopFade then F.Theme.StopFade(orb._flash, 1) else orb._flash:SetAlpha(1) end
        orb._flash:SetVertexColor(1.00, 0.68, 0.24, 0.56)
        orb._flash:Show()
        F.Theme.FadeTo(orb._flash, 0, 0.22, true)
    end
    M.PlayScalePop(orb, 0.93, 0.14)
end

-- 施法完成爆闪 / 打断红闪抖动
local function PlayOrbCastFinish(kind)
    local orb = CH.coreFrame and CH.coreFrame._orb
    if not orb or M.IsUnlockQuiet() then return end
    if kind == "interrupt" or kind == "failed" then
        if orb._stateRing then
            orb._stateRing:SetVertexColor(1.00, 0.22, 0.26, 0.98)
            orb._stateKey = "interrupt_flash"
        end
        if orb._flash then
            if F.Theme.StopFade then F.Theme.StopFade(orb._flash, 1) else orb._flash:SetAlpha(1) end
            orb._flash:SetVertexColor(1.00, 0.20, 0.24, 0.72)
            orb._flash:Show()
            F.Theme.FadeTo(orb._flash, 0, 0.28, true)
        end
        if orb._shakeAG then
            if orb._shakeAG:IsPlaying() then orb._shakeAG:Stop() end
            orb._shakeAG:Play()
        end
        C_Timer.After(0.28, function()
            if mod._active and orb._stateKey == "interrupt_flash" then
                orb._stateKey = nil
                UpdateOrbAmbientGlow()
            end
        end)
    elseif kind == "success" then
        if orb._burstRing then
            orb._burstRing:SetVertexColor(1.00, 0.94, 0.76, 0.92)
        end
        if orb._flash then
            orb._flash:SetVertexColor(1.00, 0.96, 0.84, 0.55)
        end
        M.PlayOrbBurst(orb._burstRing, orb._flash, 0.32)
        M.PlayScalePop(orb, 1.08, 0.18)
    end
end

local function UpdateIdleFade(instant)
    if not CH.coreFrame then return end
    local db = mod:GetDB()
    if not mod._active then return end
    local unlockOn = (F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked()) == true
    local targetA = 1.0
    -- 脱战淡隐已统一到「脱战淡隐（统一开关）」：它接管时这里完全不碰透明度（两套淡隐会互相抢）；
    -- 不接管（总开关或「核心双翼」项关掉）时保持 100%，不再走下面这套独立淡隐
    local UF = F.UnifiedFade
    if UF then
        if UF.Owns("coreHUD") then
            CH.lastIdleAlpha = nil
            return
        end
    elseif db.idleFade ~= false and not unlockOn then
        local inCombat = IsPlayerInCombatSafe()
        local hasTarget = UnitExistsSafeLocal("target")
        local activeCast = orbState.castActive or (GetTime() < (orbState.lastSpellUntil or 0))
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
        if not inCombat and not hasTarget and not activeCast and not hasActiveDebuffs and not lowRes then
            targetA = math_max(0.15, math_min(0.90, F.PlainNumber(db.idleAlpha, 0.50) or 0.50))
        end
    end
    if not instant and CH.lastIdleAlpha == targetA then return end
    CH.lastIdleAlpha = targetA
    local dur = instant and 0.01 or ((targetA >= 0.99) and 0.14 or 0.42)
    if CH.coreFrame:IsShown() then
        F.Theme.FadeTo(CH.coreFrame, targetA, dur, false)
    end
    if CH.petFrame and CH.petFrame:IsShown() then
        F.Theme.FadeTo(CH.petFrame, targetA, dur, false)
    end
end

-- 方案 A：圆球正上方常驻 BUFF（守护/姿态/光环/无时长常驻）+ 正下方两行（增益 Buff / 自身减益 Debuff，均带 +N 溢出折叠）
local MAX_PERM_SLOTS = 6
local MAX_AURA_SLOTS = 8

-- 战斗中 12.x 光环可能受限（GetAuraDataByIndex 直接报错）或字段变成保密值（spellId / name / duration / auraInstanceID 不可读）：
-- 1) 未受限时记住每个 auraInstanceID 的常驻分类，并保存当前常驻 BUFF 快照与图标集；
-- 2) 战斗中扫表受限或字段保密导致顶部常驻排为空时，沿用快照 + 姿态栏（GetShapeshiftFormInfo，战斗始终可读）
--    + 施法事件（UNIT_SPELLCAST_SUCCEEDED，战斗中切守护/光环即时同步图标），避免顶部常驻 BUFF 消失。
CH.permState = {
    byInstance = {},
    byInstanceCount = 0,
    cached = {},
    cachedIcons = {},
    hasCleanScan = false,
}

function CH.permState.AreAurasRestricted()
    local S = _G.C_Secrets
    if S and S.ShouldAurasBeSecret then
        local ok, sec = pcall(S.ShouldAurasBeSecret)
        if not ok or F.IsSecret(sec) or sec == true then
            return true
        end
    end
    return false
end

function CH.permState.GetFamily(sid, nm)
    if sid and ASPECT_SPELLS[sid] then return "aspect" end
    if type(nm) == "string" and nm ~= "" then
        if nm:find("守护", 1, true) or nm:find("Aspect of", 1, true) then
            return "aspect"
        elseif nm:find("姿态", 1, true) or nm:find("形态", 1, true)
            or nm:find("Stance", 1, true) or nm:find("Form", 1, true) then
            return "stance"
        elseif (nm:find("光环", 1, true) or nm:find("Aura", 1, true)) and F.GetPlayerClass() == "PALADIN" then
            return "paladinaura"
        elseif nm:find("追踪", 1, true) or nm:find("寻找", 1, true)
            or nm:find("Track ", 1, true) or nm:find("Find ", 1, true) then
            return "tracking"
        end
    end
    return nil
end

function CH.permState.RebuildIcons()
    for k in pairs(CH.permState.cachedIcons) do CH.permState.cachedIcons[k] = nil end
    for _, e in ipairs(CH.permState.cached) do
        if not F.IsSecret(e.icon) and type(e.icon) ~= "nil" then
            CH.permState.cachedIcons[e.icon] = true
        end
    end
end

function CH.permState.SaveCleanSnapshot(permList)
    CH.permState.hasCleanScan = true
    local snap = {}
    for _, it in ipairs(permList) do
        local ic = (not F.IsSecret(it.icon) and type(it.icon) ~= "nil") and it.icon or nil
        if ic then
            local iid = (not F.IsSecret(it.auraInstanceID) and type(it.auraInstanceID) ~= "nil") and it.auraInstanceID or nil
            snap[#snap + 1] = {
                index = it.index,
                spellID = it.spellID,
                name = it.name,
                auraInstanceID = iid,
                icon = ic,
                applications = F.PlainNumber(it.applications, nil),
                family = CH.permState.GetFamily(it.spellID, it.name),
                isPerm = true,
            }
        end
    end
    CH.permState.cached = snap
    CH.permState.RebuildIcons()
end

function CH.permState.RecordSpellCast(sid, sName)
    if not sid or sid == 8690 then return end
    if type(sName) == "string" and (sName:find("炉石", 1, true) or sName:find("Hearthstone", 1, true)) then
        return
    end
    local ic = GetSpellIconSafe(sid)
    if not ic then return end
    local fam = CH.permState.GetFamily(sid, sName)
    local inCombat = IsPlayerInCombatSafe()
    local entry = {
        spellID = sid,
        name = sName,
        icon = ic,
        family = fam,
        isPerm = true,
        fromCache = true,
        castInCombat = inCombat == true,
    }
    local replaced = false
    if fam == "aspect" or fam == "paladinaura" or fam == "tracking" or fam == "stance" then
        for i, e in ipairs(CH.permState.cached) do
            if e.family == fam or CH.permState.GetFamily(e.spellID, e.name) == fam then
                CH.permState.cached[i] = entry
                replaced = true
                break
            end
        end
    else
        for i, e in ipairs(CH.permState.cached) do
            if (e.spellID and e.spellID == sid) or (e.icon == ic) then
                CH.permState.cached[i] = entry
                replaced = true
                break
            end
        end
    end
    if not replaced then
        CH.permState.cached[#CH.permState.cached + 1] = entry
    end
    CH.permState.RebuildIcons()
    if mod._queueAuraUpdate then mod._queueAuraUpdate() end
end

function CH.permState.BuildFallback()
    local out = {}
    for _, e in ipairs(CH.permState.cached) do
        out[#out + 1] = {
            index = e.index,
            spellID = e.spellID,
            name = e.name,
            auraInstanceID = e.auraInstanceID,
            icon = e.icon,
            applications = e.applications,
            family = e.family,
            isPerm = true,
            fromCache = true,
        }
    end

    -- 姿态/形态栏在战斗中始终实时可读：同步切换后的姿态/德鲁伊形态/圣骑光环/进姿态栏的守护
    local sIcon, sName, sSpellID = GetActiveShapeshiftInfo()
    if sIcon then
        local sFam = CH.permState.GetFamily(sSpellID, sName) or "stance"
        local matchedIdx = nil
        for i, e in ipairs(out) do
            if (sSpellID and e.spellID == sSpellID) or (e.icon == sIcon) or (e.family == sFam) then
                matchedIdx = i
                break
            end
        end
        if matchedIdx then
            local e = out[matchedIdx]
            e.icon = sIcon
            e.name = sName or e.name
            e.spellID = sSpellID or e.spellID
            e.family = sFam
        elseif not CH.permState.hasCleanScan then
            out[#out + 1] = {
                spellID = sSpellID,
                name = sName,
                icon = sIcon,
                family = sFam,
                isPerm = true,
                fromCache = true,
            }
        end
    elseif _G.GetNumShapeshiftForms and (F.PlainNumber(_G.GetNumShapeshiftForms(), 0) or 0) > 0 then
        -- 战斗中从熊/猫形态切回人形时清掉过期的形态缓存
        for i = #out, 1, -1 do
            if out[i].family == "stance" then
                table.remove(out, i)
            end
        end
    end

    -- 战中 /reload 尚未完成脱战扫描时，尝试用非保密白名单法术直查猎人守护
    if #out == 0 and not CH.permState.hasCleanScan and F.GetPlayerClass() == "HUNTER"
        and _G.C_UnitAuras and _G.C_UnitAuras.GetPlayerAuraBySpellID then
        local S = _G.C_Secrets
        for sid in pairs(ASPECT_SPELLS) do
            local isSec = false
            if S and S.ShouldSpellAuraBeSecret then
                local okS, sec = pcall(S.ShouldSpellAuraBeSecret, sid)
                if not okS or F.IsSecret(sec) or sec == true then isSec = true end
            end
            if not isSec then
                local okA, a = pcall(_G.C_UnitAuras.GetPlayerAuraBySpellID, sid)
                if okA and not F.IsSecret(a) and type(a) == "table" then
                    local ic = (not F.IsSecret(a.icon) and type(a.icon) ~= "nil") and a.icon or GetSpellIconSafe(sid)
                    if ic then
                        out[#out + 1] = {
                            spellID = sid,
                            name = F.PlainString(a.name, nil) or GetSpellNameSafe(sid),
                            icon = ic,
                            family = "aspect",
                            isPerm = true,
                            fromCache = true,
                        }
                        break
                    end
                end
            end
        end
    end
    return out
end

local function ClassifyPerm(iidKey, sid, nm, dur, durSecret, iconKey)
    local matched = IsPermanentOrAspectSpell(sid, nm)
    if matched or not durSecret then
        local isPerm = matched or (not dur or dur <= 0)
        if iidKey and CH.permState.byInstance[iidKey] ~= isPerm then
            if CH.permState.byInstance[iidKey] == nil then
                CH.permState.byInstanceCount = CH.permState.byInstanceCount + 1
                if CH.permState.byInstanceCount > 300 then
                    for k in pairs(CH.permState.byInstance) do CH.permState.byInstance[k] = nil end
                    CH.permState.byInstanceCount = 1
                end
            end
            CH.permState.byInstance[iidKey] = isPerm
        end
        return isPerm
    end
    if iidKey and CH.permState.byInstance[iidKey] ~= nil then
        return CH.permState.byInstance[iidKey]
    end
    if iconKey and CH.permState.cachedIcons[iconKey] then
        if iidKey then CH.permState.byInstance[iidKey] = true end
        return true
    end
    return false
end

local function CollectSplitBuffs(buffMode)
    local permOut = {}
    local timedOut = {}
    local scanBlocked = false
    local sawSecretAura = false
    local getByIdx = _G.C_UnitAuras and _G.C_UnitAuras.GetAuraDataByIndex
    if getByIdx then
        for i = 1, 60 do
            local ok, aura = pcall(getByIdx, "player", i, "HELPFUL")
            if not ok then
                scanBlocked = true
                break
            end
            if type(aura) == "nil" then break end
            if F.IsSecret(aura) or type(aura) ~= "table" then
                sawSecretAura = true
            elseif type(aura.icon) ~= "nil" then
                local sid = F.PlainNumber(aura.spellId, nil)
                local nm = F.PlainString(aura.name, nil)
                local dur = F.PlainNumber(aura.duration, nil)
                local durSecret = F.IsSecret(aura.duration)
                local iid = aura.auraInstanceID
                local iidKey = (not F.IsSecret(iid) and type(iid) ~= "nil") and iid or nil
                local iconKey = (not F.IsSecret(aura.icon)) and aura.icon or nil
                if durSecret or F.IsSecret(aura.spellId) or F.IsSecret(aura.name)
                    or F.IsSecret(iid) or F.IsSecret(aura.icon) then
                    sawSecretAura = true
                end
                local isPerm = ClassifyPerm(iidKey, sid, nm, dur, durSecret, iconKey)
                local item = {
                    index = i,
                    spellID = sid,
                    name = nm,
                    auraInstanceID = iid,
                    icon = aura.icon,
                    applications = aura.applications,
                    duration = aura.duration,
                    expirationTime = aura.expirationTime,
                    dispelName = F.PlainString(aura.dispelName, nil),
                    isPerm = isPerm,
                }
                if isPerm then
                    permOut[#permOut + 1] = item
                else
                    local keep = true
                    if not durSecret then
                        if buffMode == "short_2m" and (not dur or dur <= 0 or dur > 120) then
                            keep = false
                        elseif buffMode == "short_5m" and (not dur or dur <= 0 or dur > 300) then
                            keep = false
                        end
                    end
                    if keep then
                        timedOut[#timedOut + 1] = item
                    end
                end
            end
        end
    elseif _G.UnitBuff then
        for i = 1, 60 do
            local ok, nm, ic, count, dispelType, dur, expTime, _, _, _, sid = pcall(_G.UnitBuff, "player", i)
            if not ok then
                scanBlocked = true
                break
            end
            if not F.IsSecret(nm) and not nm then break end
            if type(ic) ~= "nil" then
                local pSid = F.PlainNumber(sid, nil)
                local pNm = F.PlainString(nm, nil)
                local pDur = F.PlainNumber(dur, nil)
                local durSecret = F.IsSecret(dur)
                local iconKey = (not F.IsSecret(ic)) and ic or nil
                if durSecret or F.IsSecret(sid) or F.IsSecret(nm) or F.IsSecret(ic) then
                    sawSecretAura = true
                end
                local isPerm = ClassifyPerm(nil, pSid, pNm, pDur, durSecret, iconKey)
                local item = {
                    index = i,
                    spellID = pSid,
                    name = pNm,
                    icon = ic,
                    applications = count,
                    duration = dur,
                    expirationTime = expTime,
                    dispelName = F.PlainString(dispelType, nil),
                    isPerm = isPerm,
                }
                if isPerm then
                    permOut[#permOut + 1] = item
                else
                    local keep = true
                    if not durSecret then
                        if buffMode == "short_2m" and (not pDur or pDur <= 0 or pDur > 120) then
                            keep = false
                        elseif buffMode == "short_5m" and (not pDur or pDur <= 0 or pDur > 300) then
                            keep = false
                        end
                    end
                    if keep then
                        timedOut[#timedOut + 1] = item
                    end
                end
            end
        end
    end

    local auraRestricted = scanBlocked or CH.permState.AreAurasRestricted()
    if not auraRestricted and not sawSecretAura then
        CH.permState.SaveCleanSnapshot(permOut)
    elseif scanBlocked or (#permOut == 0 and (sawSecretAura or auraRestricted)) then
        permOut = CH.permState.BuildFallback()
    elseif sawSecretAura then
        -- 战斗中已有其他常驻 BUFF 命中缓存，但新切出的守护/光环因新 instanceID + 保密图标漏掉时，补回本场战斗刚施放的常驻项
        for _, ce in ipairs(CH.permState.cached) do
            if ce.castInCombat and ce.icon then
                local found = false
                for _, pe in ipairs(permOut) do
                    local pIc = (not F.IsSecret(pe.icon) and type(pe.icon) ~= "nil") and pe.icon or nil
                    if (ce.spellID and pe.spellID == ce.spellID) or (pIc and pIc == ce.icon) then
                        found = true
                        break
                    end
                end
                if not found then
                    permOut[#permOut + 1] = {
                        spellID = ce.spellID,
                        name = ce.name,
                        icon = ce.icon,
                        family = ce.family,
                        isPerm = true,
                        fromCache = true,
                    }
                end
            end
        end
    end

    return permOut, timedOut
end

local function CollectUnitDebuffs()
    local out = {}
    local getByIdx = _G.C_UnitAuras and _G.C_UnitAuras.GetAuraDataByIndex
    if getByIdx then
        for i = 1, 40 do
            local ok, aura = pcall(getByIdx, "player", i, "HARMFUL")
            if not ok or type(aura) == "nil" then break end
            if not F.IsSecret(aura) and type(aura) == "table" and type(aura.icon) ~= "nil" then
                out[#out + 1] = {
                    index = i,
                    name = F.PlainString(aura.name, nil),
                    auraInstanceID = aura.auraInstanceID,
                    icon = aura.icon,
                    applications = aura.applications,
                    duration = aura.duration,
                    expirationTime = aura.expirationTime,
                    dispelName = F.PlainString(aura.dispelName, nil),
                }
            end
        end
    elseif _G.UnitDebuff then
        for i = 1, 40 do
            local ok, nm, ic, count, dispelType, dur, expTime = pcall(_G.UnitDebuff, "player", i)
            if not ok or (not F.IsSecret(nm) and not nm) then break end
            if type(ic) ~= "nil" then
                out[#out + 1] = {
                    index = i,
                    name = F.PlainString(nm, nil),
                    icon = ic,
                    applications = count,
                    duration = dur,
                    expirationTime = expTime,
                    dispelName = F.PlainString(dispelType, nil),
                }
            end
        end
    end
    return out
end

-- 精致化 Cooldown 原生倒计时字体（彻底解决暴雪默认 16px 巨字糊满图标：9px 清爽描边沉底居中留在框内，12.x 保密值安全）
local function StyleCooldownTimerFont(cd, slot)
    if not (cd and not F.IsForbiddenFrame(cd) and cd.GetRegions) then return end
    for _, reg in ipairs({ cd:GetRegions() }) do
        if reg and not F.IsForbiddenFrame(reg) and reg.GetObjectType then
            local okT, objType = pcall(reg.GetObjectType, reg)
            if okT and not F.IsSecret(objType) and objType == "FontString" then
                ST.ApplyText(reg, 9, 0.96, 0.98, 1.00, 1)
                reg:ClearAllPoints()
                reg:SetPoint("BOTTOM", slot, "BOTTOM", 0, 2)
                reg:SetJustifyH("CENTER")
                reg:SetShadowOffset(1, -1)
            end
        end
    end
end

local WING_AURA_EXPIRE_TICK_KEY = "kkowoUI_CoreHUD_AuraExpire"

local function ResolveAuraIdentityKey(data)
    if not data then return nil end
    if not F.IsSecret(data.auraInstanceID) and type(data.auraInstanceID) ~= "nil" then
        return "id:" .. tostring(data.auraInstanceID)
    end
    if data.spellID then
        return "sp:" .. tostring(data.spellID)
    end
    if not F.IsSecret(data.icon) and type(data.icon) ~= "nil" then
        return "ic:" .. tostring(data.icon)
    end
    return nil
end

local function TickWingExpiringAuras(now)
    if not (mod._active and CH.coreFrame and ST.IsFXEnabled("fx_auraFeel")) then
        if CH.coreFrame then
            for _, pool in ipairs({ CH.coreFrame._buffSlots, CH.coreFrame._debuffSlots }) do
                if pool then
                    for _, sl in ipairs(pool) do
                        if M.SyncAuraSlotExpireGlow then M.SyncAuraSlotExpireGlow(sl, false, 0) end
                    end
                end
            end
        end
        return false
    end
    local anyTimed = false
    for _, pool in ipairs({ CH.coreFrame._buffSlots, CH.coreFrame._debuffSlots }) do
        if pool then
            for _, sl in ipairs(pool) do
                if sl:IsShown() and sl._plainExpTime then
                    anyTimed = true
                    local rem = sl._plainExpTime - now
                    local expNow = (rem > 0 and rem <= 5.0)
                    if M.SyncAuraSlotExpireGlow then
                        M.SyncAuraSlotExpireGlow(sl, expNow, sl._lastRad or 0)
                    end
                elseif M.SyncAuraSlotExpireGlow then
                    M.SyncAuraSlotExpireGlow(sl, false, sl._lastRad or 0)
                end
            end
        end
    end
    return anyTimed
end

local function ApplyAuraSlotData(slot, data, isDebuff, size, isPerm)
    local wasShown = slot:IsShown()
    local prevKey = slot._auraFeelKey
    local newKey = ResolveAuraIdentityKey(data)
    slot._auraFeelKey = newKey

    slot:SetSize(size, size)
    slot._auraIndex = data.index
    slot._auraInstanceID = data.auraInstanceID
    slot._spellID = data.spellID
    slot._auraName = data.name
    slot._fromCache = data.fromCache == true
    slot._isDebuff = isDebuff
    slot._isPerm = isPerm == true
    pcall(slot._icon.SetTexture, slot._icon, data.icon)

    local cd = slot._cd
    local appliedCD = false
    local plainExp = nil
    if not isPerm then
        local dPlain = F.PlainNumber(data.duration, nil)
        local ePlain = F.PlainNumber(data.expirationTime, nil)
        if dPlain and ePlain and dPlain > 0 and ePlain > 0 then
            plainExp = ePlain
        end
        if type(data.auraInstanceID) ~= "nil" and _G.C_UnitAuras and _G.C_UnitAuras.GetAuraDuration and cd.SetCooldownFromDurationObject then
            local okD, durObj = pcall(_G.C_UnitAuras.GetAuraDuration, "player", data.auraInstanceID)
            if okD and type(durObj) ~= "nil" then
                appliedCD = pcall(cd.SetCooldownFromDurationObject, cd, durObj) == true
            end
        end
        if not appliedCD then
            if dPlain and ePlain and dPlain > 0 then
                pcall(cd.SetCooldown, cd, ePlain - dPlain, dPlain)
                appliedCD = true
            end
        end
    end
    slot._plainExpTime = plainExp
    cd:SetShown(appliedCD)
    if slot._timerShade then slot._timerShade:SetShown(appliedCD) end
    if appliedCD then
        StyleCooldownTimerFont(cd, slot)
    end

    local stacks = F.PlainNumber(data.applications, 0) or 0
    if stacks > 1 then
        slot._stacks:SetText(tostring(stacks))
        slot._stacks:Show()
    else
        slot._stacks:Hide()
    end

    local rad = math_min(ST.GetCornerRadius(5), isPerm and 5 or 6)
    if slot._lastRad ~= rad then
        slot._lastRad = rad
        ST.ClearRoundedMask(slot)
        if rad > 0 then
            ST.SetHostIconMode(slot, true)
            ST.MaskTexture(slot, slot._bg, rad)
            ST.MaskIcon(slot, slot._icon, rad)
            if slot._timerShade then ST.MaskTexture(slot, slot._timerShade, rad) end
        end
    end
    local br, bg, bb, ba
    if isDebuff then
        local dc = (data.dispelName and DEBUFF_TYPE_COLORS[data.dispelName]) or { 0.94, 0.28, 0.32 }
        br, bg, bb, ba = dc[1], dc[2], dc[3], 0.96
    elseif isPerm then
        local r1, g1, b1 = ST.GetClassGradient()
        br, bg, bb, ba = r1 * 0.45 + 0.24, g1 * 0.45 + 0.26, b1 * 0.45 + 0.30, 0.86
    else
        local _, _, _, r2, g2, b2 = ST.GetClassGradient()
        br, bg, bb, ba = r2 * 0.72 + 0.10, g2 * 0.72 + 0.10, b2 * 0.72 + 0.10, 0.92
    end
    if rad > 0 then
        if slot._fuiBg then slot._fuiBg:Hide() end
        if slot._fuiBorders then
            for _, ln in ipairs(slot._fuiBorders) do ln:Hide() end
        end
        ST.ApplyRoundedBorder(slot, rad, br, bg, bb, ba, 5)
    else
        ST.ApplyRoundedBorder(slot, 0)
        F.Theme.StylePanel(slot, 0, ba)
        if slot._fuiBorders then
            for _, ln in ipairs(slot._fuiBorders) do
                ln:SetColorTexture(br, bg, bb, ba)
                ln:Show()
            end
        end
    end
    slot:Show()
    if ST.IsFXEnabled("fx_auraFeel") then
        if (not wasShown) or (newKey ~= nil and prevKey ~= nil and newKey ~= prevKey) then
            if M.PlayAuraSlotSlideIn then
                M.PlayAuraSlotSlideIn(slot, isPerm and 0 or 5, isPerm and -4 or 4)
            end
        end
        if (not isPerm) and slot._plainExpTime and M.SyncAuraSlotExpireGlow then
            local rem = slot._plainExpTime - GetTime()
            M.SyncAuraSlotExpireGlow(slot, rem > 0 and rem <= 5.0, rad)
        elseif M.SyncAuraSlotExpireGlow then
            M.SyncAuraSlotExpireGlow(slot, false, rad)
        end
    elseif M.SyncAuraSlotExpireGlow then
        M.SyncAuraSlotExpireGlow(slot, false, rad)
    end
end

local function IsSafeBlizzFrame(f)
    return not F.IsForbiddenFrame(f)
end

local function SetAuraBtnMuted(btn, mute)
    if not IsSafeBlizzFrame(btn) then return end
    if not auraAlphaGuarded[btn] then
        auraAlphaGuarded[btn] = true
        if btn.SetAlpha then
            _G.hooksecurefunc(btn, "SetAlpha", function(self, a)
                if not trState.alphaBusy and dedupedAuraBtns[self] and F.PlainNumber(a, 1) ~= 0 then
                    trState.alphaBusy = true
                    pcall(self.SetAlpha, self, 0)
                    trState.alphaBusy = false
                end
            end)
        end
    end
    if mute then
        if not dedupedAuraBtns[btn] then
            dedupedAuraBtns[btn] = true
            dedupedAuraBtnList[#dedupedAuraBtnList + 1] = btn
        end
        trState.alphaBusy = true
        pcall(btn.SetAlpha, btn, 0)
        trState.alphaBusy = false
    elseif dedupedAuraBtns[btn] then
        dedupedAuraBtns[btn] = nil
        trState.alphaBusy = true
        pcall(btn.SetAlpha, btn, 1)
        trState.alphaBusy = false
    end
end

local function IsBuffBtnShownOnWing(btn)
    local info = btn.buttonInfo
    if type(info) == "table" then
        local iid = info.auraInstanceID
        if not F.IsSecret(iid) and type(iid) ~= "nil" and wingShownInstanceIDs[iid] then
            return true
        end
        local idx = F.PlainNumber(info.index, nil)
        if idx and wingShownIndices[idx] then
            return true
        end
        local tex = info.texture
        local expT = F.PlainNumber(info.expirationTime, nil)
        if not F.IsSecret(tex) and type(tex) ~= "nil" and wingShownIcons[tex] and expT and expT > 0 then
            return true
        end
    end
    -- 回退：仅对带有倒计时文本的限时增益做图标匹配，绝不误伤常驻守护/光环
    local durFS = btn.Duration or btn.duration
    local hasDurText = false
    if durFS and durFS.IsShown and durFS.GetText then
        local okS, sh = pcall(durFS.IsShown, durFS)
        if okS and not F.IsSecret(sh) and sh then
            local okT, rawT = pcall(durFS.GetText, durFS)
            if okT and type(rawT) ~= "nil" then
                if F.IsSecret(rawT) then
                    hasDurText = true
                else
                    local dt = F.PlainString(rawT, "") or ""
                    if dt ~= "" then hasDurText = true end
                end
            end
        end
    end
    if hasDurText then
        local icObj = btn.Icon or btn.icon
        if icObj and icObj.GetTexture then
            local okT, tex = pcall(icObj.GetTexture, icObj)
            if okT and not F.IsSecret(tex) and type(tex) ~= "nil" and wingShownIcons[tex] then
                return true
            end
        end
    end
    return false
end

local SyncTopRightAuraDedupe -- 前向声明

-- 动态测量小地图左上外侧已占用的指示器列宽度（EUI「追踪 / 日历 / 邮件」等贴在小地图左缘，宽约 25px），
-- 把「B」快捷开关摆在指示器列左侧 8px 之外，绝不遮挡「追踪」按钮
local function PositionTopRightMicroToggle(btn)
    if not btn then return end
    local mm = _G.Minimap
    btn:ClearAllPoints()
    if not mm then
        btn:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -240, -8)
        return
    end
    local minOffset = 6
    local edb = _G._EMM_DB
    local mp = edb and edb.profile and edb.profile.minimap
    if type(mp) == "table" then
        local bsz = F.PlainNumber(mp.interactableBtnSize, 25) or 25
        local dist = F.PlainNumber(mp.elementRowDistance, 0) or 0
        -- 仅当 EUI 指示器列可能位于小地图左侧时预留保底宽度（默认 left_top / left_bottom 等）
        local pos = mp.elementRowPos
        if pos == nil or (type(pos) == "string" and pos:find("left", 1, true)) then
            minOffset = math_max(minOffset, bsz + math_max(0, dist) + 8)
        end
    end

    local mmL = mm.GetLeft and F.PlainNumber(mm:GetLeft(), nil)
    local mmT = mm.GetTop and F.PlainNumber(mm:GetTop(), nil)
    local mmS = mm.GetEffectiveScale and F.PlainNumber(mm:GetEffectiveScale(), 1) or 1
    if mmL and mmT and mmS > 0 and mm.GetChildren then
        local leftMost = mmL
        for _, ch in ipairs({ mm:GetChildren() }) do
            if ch and ch ~= btn and not F.IsForbiddenFrame(ch)
                and F.SafeIsShown(ch) and ch.GetLeft and ch.GetRight and ch.GetTop then
                local l = F.PlainNumber(ch:GetLeft(), nil)
                local r = F.PlainNumber(ch:GetRight(), nil)
                local t = F.PlainNumber(ch:GetTop(), nil)
                local cs = ch.GetEffectiveScale and F.PlainNumber(ch:GetEffectiveScale(), mmS) or mmS
                if l and r and t and cs > 0 then
                    local k = cs / mmS
                    l, r, t = l * k, r * k, t * k
                    if r <= mmL + 8 and l >= mmL - 96 and l < leftMost and t >= mmT - 48 then
                        leftMost = l
                    end
                end
            end
        end
        local protruded = mmL - leftMost
        if protruded > 1 then
            minOffset = math_max(minOffset, math_floor(protruded + 0.5) + 8)
        end
    end

    btn:SetPoint("TOPRIGHT", mm, "TOPLEFT", -minOffset, -2)
end

local function HookMinimapApplyForMicroToggle()
    if trState.minimapHooked then return end
    if type(_G._EMM_ApplyMinimap) == "function" then
        trState.minimapHooked = true
        _G.hooksecurefunc("_EMM_ApplyMinimap", function()
            if mod._active and trState.microBtn and trState.microBtn:IsShown() then
                C_Timer.After(0, function()
                    if mod._active and trState.microBtn and trState.microBtn:IsShown() then
                        PositionTopRightMicroToggle(trState.microBtn)
                    end
                end)
            end
        end)
    end
end

local function EnsureTopRightMicroToggle()
    if trState.microBtn then return trState.microBtn end
    local btn = CreateFrame("Button", "kkowoUI_TopRightAuraToggle", _G.UIParent)
    btn:SetSize(22, 20)
    btn:SetFrameStrata("LOW")
    btn:SetFrameLevel(16)
    PositionTopRightMicroToggle(btn)
    HookMinimapApplyForMicroToggle()

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetTexture(ST.TEX.FLAT)
    bg:SetVertexColor(0.06, 0.08, 0.11, 0.76)
    btn._bg = bg

    local fs = btn:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(fs, 10, 0.88, 0.94, 0.98, 1)
    fs:SetPoint("CENTER", btn, "CENTER", 0, 0)
    fs:SetText("B")
    btn._label = fs

    ST.MaskTexture(btn, bg, 5)
    ST.ApplyRoundedBorder(btn, 5, ST.COLORS.info[1], ST.COLORS.info[2], ST.COLORS.info[3], 0.65, 4)

    btn:SetAlpha(0.24)
    btn:SetScript("OnEnter", function(self)
        self:SetAlpha(0.96)
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT", 0, -4)
            _G.GameTooltip:AddLine("右上角暴雪原生增益栏", ST.COLORS.info[1], ST.COLORS.info[2], ST.COLORS.info[3])
            if trState.tempExpanded then
                _G.GameTooltip:AddLine("当前：已临时展开原生增益与减益", 0.94, 0.96, 0.99)
                _G.GameTooltip:AddLine("点击再次收起，保持右上角清爽", 0.72, 0.78, 0.85)
            else
                _G.GameTooltip:AddLine("当前：已全部集成到双翼上下，右上角清爽收起", 0.94, 0.96, 0.99)
                _G.GameTooltip:AddLine("点击临时展开原生栏", 0.72, 0.78, 0.85)
            end
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetAlpha(trState.tempExpanded and 0.82 or 0.24)
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)
    btn:SetScript("OnClick", function()
        trState.tempExpanded = not trState.tempExpanded
        SyncTopRightAuraDedupe()
    end)
    btn:Hide()
    trState.microBtn = btn
    return btn
end

-- 透明度为 0 的框体仍会接收鼠标：收起/去重后的暴雪原生光环按钮必须同时关掉鼠标，
-- 否则右上角会残留「看不见却能悬停出提示、右键还能取消增益」的隐形按钮。
-- 光环按钮在 12.x 可能受保护，统一放到脱战窗口里改（战斗中新出现的按钮脱战后补齐）。
local auraMouseOff = setmetatable({}, { __mode = "k" })

local function ForEachBlizzAuraButton(root, fn)
    if not IsSafeBlizzFrame(root) then return end
    if type(root.auraFrames) == "table" then
        for _, btn in ipairs(root.auraFrames) do
            if IsSafeBlizzFrame(btn) then fn(btn) end
        end
    end
    local c = root.AuraContainer
    if IsSafeBlizzFrame(c) and c.GetChildren then
        for _, btn in ipairs({ c:GetChildren() }) do
            if IsSafeBlizzFrame(btn) and (btn.Icon or btn.icon) then fn(btn) end
        end
    end
end

local function SetBlizzAuraBtnMouse(btn, off)
    if not (btn.EnableMouse and btn.IsMouseEnabled) then return end
    if off then
        if not auraMouseOff[btn] then
            local okM, en = pcall(btn.IsMouseEnabled, btn)
            if okM and not F.IsSecret(en) and en == true then
                auraMouseOff[btn] = true
                pcall(btn.EnableMouse, btn, false)
            end
        end
    elseif auraMouseOff[btn] then
        auraMouseOff[btn] = nil
        pcall(btn.EnableMouse, btn, true)
    end
end

local function SyncTopRightAuraMouse()
    ForEachBlizzAuraButton(_G.BuffFrame, function(btn)
        SetBlizzAuraBtnMouse(btn, trState.buffFullMuted or dedupedAuraBtns[btn] == true)
    end)
    ForEachBlizzAuraButton(_G.DebuffFrame, function(btn)
        SetBlizzAuraBtnMouse(btn, trState.debuffMuted)
    end)
end

local function CanToggleBlizzFrameVisibility(f)
    if not (f and f.Hide and f.Show) then return false end
    if InCombatLockdown and InCombatLockdown() and f.IsProtected then
        local okP, prot = pcall(f.IsProtected, f)
        if not okP or F.IsSecret(prot) or prot == true then return false end
    end
    return true
end

local function NotifyMinimapAuraSkinRefresh()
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

local function SyncTopRightFrameVisibility()
    local restoredAny = false
    local bf = _G.BuffFrame
    if IsSafeBlizzFrame(bf) and CanToggleBlizzFrameVisibility(bf) then
        if trState.buffFullMuted then
            if F.SafeIsShown(bf) then trState.buffHiddenByUs = true end
            trState.showBusy = true
            pcall(bf.Hide, bf)
            trState.showBusy = false
        elseif trState.buffHiddenByUs then
            trState.buffHiddenByUs = false
            trState.showBusy = true
            pcall(bf.Show, bf)
            trState.showBusy = false
            restoredAny = true
        end
    end
    local df = _G.DebuffFrame
    if IsSafeBlizzFrame(df) and CanToggleBlizzFrameVisibility(df) then
        if trState.debuffMuted then
            if F.SafeIsShown(df) then trState.debuffHiddenByUs = true end
            trState.showBusy = true
            pcall(df.Hide, df)
            trState.showBusy = false
        elseif trState.debuffHiddenByUs then
            trState.debuffHiddenByUs = false
            trState.showBusy = true
            pcall(df.Show, df)
            trState.showBusy = false
            restoredAny = true
        end
    end
    if restoredAny then
        NotifyMinimapAuraSkinRefresh()
    end
end

SyncTopRightAuraDedupe = function(repositionMicro)
    local db = mod:GetDB()
    local hudOn = mod._active == true and db.showCoreHUD ~= false
    local wingOwn = db.wingOwnAuras ~= false
    -- 只有「双翼显示自身增益/减益」总开关打开且对应排启用时，才收起右上角原生栏；
    -- 关闭总开关时自动完整还原小地图左侧 BuffFrame / DebuffFrame 并通知增益栏美化刷新圆角。
    local wingShowsBuffs = wingOwn and (db.showCombatBuffs ~= false or db.showPermanentBuffs ~= false)
    local wingShowsDebuffs = wingOwn and (db.showCombatDebuffs ~= false)
    local hideTopRight = hudOn and wingOwn and (db.hideTopRightBlizzAuras ~= false)
    local wantFullHideOptionA = hideTopRight and (not trState.tempExpanded) and wingShowsBuffs
    local wantDebuffFullHide = hideTopRight and (not trState.tempExpanded) and wingShowsDebuffs
    local dedupeOn = hudOn and wingOwn and (not trState.tempExpanded) and (db.dedupeTopRightAuras ~= false)
    local wantBuffDedupe = dedupeOn and (not wantFullHideOptionA) and wingShowsBuffs
    local wantDebuffDedupe = wantDebuffFullHide or (dedupeOn and wingShowsDebuffs)

    local bf = _G.BuffFrame
    if IsSafeBlizzFrame(bf) then
        if not trState.buffFullGuarded and bf.SetAlpha then
            trState.buffFullGuarded = true
            _G.hooksecurefunc(bf, "SetAlpha", function(self, a)
                if not trState.alphaBusy and trState.buffFullMuted and F.PlainNumber(a, 1) ~= 0 then
                    trState.alphaBusy = true
                    pcall(self.SetAlpha, self, 0)
                    trState.alphaBusy = false
                end
            end)
        end
        if not trState.buffShowGuarded and bf.Show then
            trState.buffShowGuarded = true
            _G.hooksecurefunc(bf, "Show", function(self)
                if not trState.showBusy and trState.buffFullMuted and CanToggleBlizzFrameVisibility(self) then
                    trState.showBusy = true
                    pcall(self.Hide, self)
                    trState.showBusy = false
                end
            end)
        end

        if wantFullHideOptionA then
            -- 方案 A：彻底收起右上角暴雪原生 BuffFrame（Hide + Show 钩子 + SetAlpha(0) 双保险，
            -- 解决 12.1 仅靠 SetAlpha(0) 时 BuffFrame/折叠箭头仍露出的问题，停用或点 B 瞬间复原）
            trState.buffFullMuted = true
            trState.alphaBusy = true
            pcall(bf.SetAlpha, bf, 0)
            if bf.CollapseAndExpandButton and bf.CollapseAndExpandButton.SetAlpha then
                pcall(bf.CollapseAndExpandButton.SetAlpha, bf.CollapseAndExpandButton, 0)
            end
            trState.alphaBusy = false
            for _, btn in ipairs(dedupedAuraBtnList) do
                SetAuraBtnMuted(btn, false)
            end
        else
            if trState.buffFullMuted or trState.buffHiddenByUs then
                trState.buffFullMuted = false
                trState.alphaBusy = true
                pcall(bf.SetAlpha, bf, 1)
                if bf.CollapseAndExpandButton and bf.CollapseAndExpandButton.SetAlpha then
                    pcall(bf.CollapseAndExpandButton.SetAlpha, bf.CollapseAndExpandButton, 1)
                end
                trState.alphaBusy = false
            end
            if wantBuffDedupe and not trState.buffDedupeHooked then
                trState.buffDedupeHooked = true
                local reSync = F.Debounce(0.02, function()
                    if mod._active then SyncTopRightAuraDedupe() end
                end)
                if type(bf.UpdateAuras) == "function" then
                    _G.hooksecurefunc(bf, "UpdateAuras", reSync)
                end
                if type(bf.Update) == "function" then
                    _G.hooksecurefunc(bf, "Update", reSync)
                end
            end
            if wantBuffDedupe then
                if type(bf.auraFrames) == "table" then
                    for _, btn in ipairs(bf.auraFrames) do
                        if IsSafeBlizzFrame(btn) then
                            SetAuraBtnMuted(btn, IsBuffBtnShownOnWing(btn))
                        end
                    end
                elseif IsSafeBlizzFrame(bf.AuraContainer) and bf.AuraContainer.GetChildren then
                    for _, btn in ipairs({ bf.AuraContainer:GetChildren() }) do
                        if IsSafeBlizzFrame(btn) and (btn.Icon or btn.icon) then
                            SetAuraBtnMuted(btn, IsBuffBtnShownOnWing(btn))
                        end
                    end
                end
            else
                for _, btn in ipairs(dedupedAuraBtnList) do
                    SetAuraBtnMuted(btn, false)
                end
            end
        end
    end

    local df = _G.DebuffFrame
    if IsSafeBlizzFrame(df) then
        if not trState.debuffGuarded and df.SetAlpha then
            trState.debuffGuarded = true
            _G.hooksecurefunc(df, "SetAlpha", function(self, a)
                if not trState.alphaBusy and trState.debuffMuted and F.PlainNumber(a, 1) ~= 0 then
                    trState.alphaBusy = true
                    pcall(self.SetAlpha, self, 0)
                    trState.alphaBusy = false
                end
            end)
        end
        if not trState.debuffShowGuarded and df.Show then
            trState.debuffShowGuarded = true
            _G.hooksecurefunc(df, "Show", function(self)
                if not trState.showBusy and trState.debuffMuted and CanToggleBlizzFrameVisibility(self) then
                    trState.showBusy = true
                    pcall(self.Hide, self)
                    trState.showBusy = false
                end
            end)
        end
        if wantDebuffDedupe then
            trState.debuffMuted = true
            trState.alphaBusy = true
            pcall(df.SetAlpha, df, 0)
            trState.alphaBusy = false
        elseif trState.debuffMuted or trState.debuffHiddenByUs then
            trState.debuffMuted = false
            trState.alphaBusy = true
            pcall(df.SetAlpha, df, 1)
            trState.alphaBusy = false
        end
    end

    -- 战斗中延迟执行受保护的 BuffFrame/DebuffFrame Show/Hide，确保停用或点 [B] 脱战后必恢复，绝不卡死隐藏
    F.CombatDefer("kkowoUI_CoreHUD_TopRightVis", SyncTopRightFrameVisibility)
    F.CombatDefer("kkowoUI_CoreHUD_TopRightAuraMouse", SyncTopRightAuraMouse)

    -- 右上角极简悬停微开关（方案 A 激活且未关闭微开关时显示；默认 24% 低调隐匿，悬停清晰）
    local showMicro = hideTopRight and (wingShowsBuffs or wingShowsDebuffs) and (db.showTopRightMicroToggle ~= false)
    if showMicro then
        local mb = EnsureTopRightMicroToggle()
        HookMinimapApplyForMicroToggle()
        local wasShown = mb:IsShown()
        if repositionMicro or not wasShown then
            PositionTopRightMicroToggle(mb)
        end
        local over = false
        if mb.IsMouseOver then
            local okOver, isOver = pcall(mb.IsMouseOver, mb)
            if okOver and not F.IsSecret(isOver) and isOver == true then over = true end
        end
        if trState.tempExpanded then
            mb._bg:SetVertexColor(0.10, 0.24, 0.14, 0.86)
            ST.ApplyRoundedBorder(mb, 5, ST.COLORS.info[1], ST.COLORS.info[2], ST.COLORS.info[3], 0.92, 4)
            mb._label:SetTextColor(0.62, 1.00, 0.72, 1)
            if not over then mb:SetAlpha(0.82) end
        else
            mb._bg:SetVertexColor(0.06, 0.08, 0.11, 0.72)
            ST.ApplyRoundedBorder(mb, 5, 0.38, 0.44, 0.52, 0.55, 4)
            mb._label:SetTextColor(0.84, 0.90, 0.96, 1)
            if not over then mb:SetAlpha(0.24) end
        end
        mb:Show()
    elseif trState.microBtn then
        trState.microBtn:Hide()
    end
end

local function LayoutAuraRowWithOverflow(slots, overflowBadge, list, maxSlots, sz, gap, anchorTarget, anchorPoint, relPoint, yOff, isDebuff, isPerm, trackShown)
    local total = #list
    local hasOverflow = total > maxSlots
    local showSlots = hasOverflow and (maxSlots - 1) or total
    local itemCount = hasOverflow and maxSlots or showSlots
    local totalW = itemCount > 0 and (itemCount * sz + (itemCount - 1) * gap) or 0
    local startX = -totalW * 0.5 + sz * 0.5

    for i = 1, maxSlots do
        local slot = slots[i]
        local data = (i <= showSlots) and list[i] or nil
        if data then
            if trackShown then
                if not F.IsSecret(data.auraInstanceID) and type(data.auraInstanceID) ~= "nil" then
                    wingShownInstanceIDs[data.auraInstanceID] = true
                end
                if data.index then wingShownIndices[data.index] = true end
                if not F.IsSecret(data.icon) and type(data.icon) ~= "nil" then
                    wingShownIcons[data.icon] = true
                end
            end
            slot:ClearAllPoints()
            slot:SetPoint(anchorPoint, anchorTarget, relPoint, startX + (i - 1) * (sz + gap), yOff)
            ApplyAuraSlotData(slot, data, isDebuff, sz, isPerm)
        else
            slot._auraFeelKey = nil
            slot._plainExpTime = nil
            if M.SyncAuraSlotExpireGlow then M.SyncAuraSlotExpireGlow(slot, false, 0) end
            slot:Hide()
        end
    end

    if overflowBadge then
        if hasOverflow then
            local hiddenList = {}
            for i = showSlots + 1, total do
                local d = list[i]
                hiddenList[#hiddenList + 1] = d
                if trackShown then
                    if not F.IsSecret(d.auraInstanceID) and type(d.auraInstanceID) ~= "nil" then
                        wingShownInstanceIDs[d.auraInstanceID] = true
                    end
                    if d.index then wingShownIndices[d.index] = true end
                    if not F.IsSecret(d.icon) and type(d.icon) ~= "nil" then
                        wingShownIcons[d.icon] = true
                    end
                end
            end
            overflowBadge._hiddenList = hiddenList
            overflowBadge._isDebuff = isDebuff
            overflowBadge._isPerm = isPerm
            overflowBadge:SetSize(sz, sz)
            overflowBadge:ClearAllPoints()
            overflowBadge:SetPoint(anchorPoint, anchorTarget, relPoint, startX + showSlots * (sz + gap), yOff)
            overflowBadge._text:SetFormattedText("+%d", #hiddenList)
            local rad = math_min(ST.GetCornerRadius(5), isPerm and 5 or 6)
            if overflowBadge._lastRad ~= rad then
                overflowBadge._lastRad = rad
                ST.ClearRoundedMask(overflowBadge)
                if rad > 0 then ST.MaskTexture(overflowBadge, overflowBadge._bg, rad) end
            end
            local obr, obg, obb, oba
            if isDebuff then
                obr, obg, obb, oba = 0.94, 0.30, 0.34, 0.92
            else
                local _, _, _, r2, g2, b2 = ST.GetClassGradient()
                obr, obg, obb, oba = r2 * 0.65 + 0.14, g2 * 0.65 + 0.14, b2 * 0.65 + 0.14, 0.88
            end
            if rad > 0 then
                if overflowBadge._fuiBg then overflowBadge._fuiBg:Hide() end
                if overflowBadge._fuiBorders then
                    for _, ln in ipairs(overflowBadge._fuiBorders) do ln:Hide() end
                end
                ST.ApplyRoundedBorder(overflowBadge, rad, obr, obg, obb, oba, 5)
            else
                ST.ApplyRoundedBorder(overflowBadge, 0)
                F.Theme.StylePanel(overflowBadge, 0, oba)
                if overflowBadge._fuiBorders then
                    for _, ln in ipairs(overflowBadge._fuiBorders) do
                        ln:SetColorTexture(obr, obg, obb, oba)
                        ln:Show()
                    end
                end
            end
            overflowBadge:Show()
        else
            overflowBadge._hiddenList = nil
            overflowBadge:Hide()
        end
    end
    return itemCount
end

local function UpdateCombatAuras()
    if not (CH.coreFrame and CH.coreFrame._buffSlots and CH.coreFrame._debuffSlots) then return end
    local db = mod:GetDB()
    local sz = math_max(20, math_min(34, F.PlainNumber(db.auraIconSize, 26) or 26))
    local permSz = sz
    local gap = 5
    local permGap = gap
    local anchorTarget = CH.coreFrame._orb or CH.coreFrame

    for k in pairs(wingShownInstanceIDs) do wingShownInstanceIDs[k] = nil end
    for k in pairs(wingShownIndices) do wingShownIndices[k] = nil end
    for k in pairs(wingShownIcons) do wingShownIcons[k] = nil end

    local activeHUD = mod._active == true and db.showCoreHUD ~= false
    local wingOwn = activeHUD and db.wingOwnAuras ~= false
    local permBuffs, timedBuffs = {}, {}
    if wingOwn and (db.showPermanentBuffs ~= false or db.showCombatBuffs ~= false) then
        permBuffs, timedBuffs = CollectSplitBuffs(db.buffFilter or "non_permanent")
    end

    -- 顶冠排（中央能量球正上方 +6px，距上方挥砍条留足 15px 空间零遮挡）：常驻 BUFF（守护/姿态/光环/追踪）
    if CH.coreFrame._permSlots then
        local showPerm = wingOwn and db.showPermanentBuffs ~= false
        LayoutAuraRowWithOverflow(
            CH.coreFrame._permSlots, CH.coreFrame._permOverflow,
            showPerm and permBuffs or {}, MAX_PERM_SLOTS,
            permSz, permGap, anchorTarget, "BOTTOM", "TOP", 6,
            false, true, true
        )
    end

    -- 下方第一排（紧贴中央能量球正下方）：限时增益 Buff 动态水平居中平衡（超 8 个自动 +N 折叠）
    local nBuffShown = LayoutAuraRowWithOverflow(
        CH.coreFrame._buffSlots, CH.coreFrame._buffOverflow,
        (wingOwn and db.showCombatBuffs ~= false) and timedBuffs or {}, MAX_AURA_SLOTS,
        sz, gap, anchorTarget, "TOP", "BOTTOM", -8,
        false, false, true
    )

    -- 下方第二排（有增益时在增益排正下方，无增益时自动上提至能量球正下方）：自身 Debuff 动态居中 + +N 折叠
    local debuffs = (wingOwn and db.showCombatDebuffs ~= false) and CollectUnitDebuffs() or {}
    hasActiveDebuffs = (#debuffs > 0)
    local debuffY = (nBuffShown > 0) and -(8 + sz + 9) or -8
    LayoutAuraRowWithOverflow(
        CH.coreFrame._debuffSlots, CH.coreFrame._debuffOverflow,
        debuffs, MAX_AURA_SLOTS,
        sz, gap, anchorTarget, "TOP", "BOTTOM", debuffY,
        true, false, false
    )

    if mod._active and ST.IsFXEnabled("fx_auraFeel") and M.RegisterTextTick then
        if TickWingExpiringAuras(GetTime()) then
            M.RegisterTextTick(WING_AURA_EXPIRE_TICK_KEY, 0.25, TickWingExpiringAuras)
        else
            M.UnregisterTextTick(WING_AURA_EXPIRE_TICK_KEY)
        end
    elseif M.UnregisterTextTick then
        M.UnregisterTextTick(WING_AURA_EXPIRE_TICK_KEY)
        TickWingExpiringAuras(GetTime())
    end

    SyncTopRightAuraDedupe()
    UpdateIdleFade(false)
end

-- 挥砍计时独立轻量驱动（仅在平砍/自动射击计时中激活，停止立刻 Hide）
CH.swingTicker = CreateFrame("Frame")
CH.swingTicker:Hide()

local function SyncUpperSwingVisual()
    if not (CH.coreFrame and CH.coreFrame._swingWing) then return end
    local sw = CH.coreFrame._swingWing
    local now = GetTime()
    local kind = swingState.activeKind
    local s, e, d
    if kind == "ranged" and swingState.rEnd > now then
        s, e, d = swingState.rStart, swingState.rEnd, swingState.rDur
    elseif swingState.mhEnd > now then
        s, e, d = swingState.mhStart, swingState.mhEnd, swingState.mhDur
        kind = "mh"
    elseif swingState.rEnd > now then
        s, e, d = swingState.rStart, swingState.rEnd, swingState.rDur
        kind = "ranged"
    else
        s = nil
    end

    local ohActive = swingState.ohEnd > now and swingState.ohDur > 0
    local db = mod:GetDB()
    local showSwing = db.showUpperSwing ~= false
    if not s and not ohActive then
        sw._bar:SetValue(0)
        if sw._spark then sw._spark:SetShown(false) end
        if sw._aimZone then sw._aimZone:Hide() end
        if sw._flow then sw._flow:SetEnabled(false) end
        -- 空闲时彻底收起上方左翼挥砍条，不残留突兀的半透明空灰槽
        sw:Hide()
        if CH.coreFrame._ohWing and CH.coreFrame._ohWing._isOHMode then
            CH.coreFrame._ohWing._bar:SetValue(0)
            if CH.coreFrame._ohWing._flow then CH.coreFrame._ohWing._flow:SetEnabled(false) end
            CH.coreFrame._ohWing:Hide()
        end
        CH.swingTicker:Hide()
        UpdateOrbAmbientGlow()
        return
    end

    if showSwing and s and d and d > 0.01 then
        sw:SetAlpha(1.0)
        sw:Show()
        if sw._flow and not sw._flow._enabled then sw._flow:SetEnabled(true) end
    else
        sw:Hide()
    end
    if s and d and d > 0.01 then
        local prog = math_max(0, math_min(1, (now - s) / d))
        local rem = e - now
        sw._bar:SetMinMaxValues(0, 1)
        sw._bar:SetValue(prog)

        -- 猎人/法杖远程自动射击防卡平射染色区间（仅在状态切换时刷新渐变，减少每帧调用）
        if kind == "ranged" and AIM_CLASSES[F.GetPlayerClass()] then
            if sw._aimZone then
                local aimFrac = math_min(0.65, AIM_TIME / d)
                local w = F.PlainNumber(sw:GetWidth(), 120) or 120
                sw._aimZone:SetWidth(math_max(4, w * aimFrac))
                sw._aimZone:Show()
            end
            local cKey
            if rem <= AIM_TIME then
                cKey = swingState.moving and "clip" or "still"
            else
                cKey = "go"
            end
            if sw._lastColorKey ~= cKey then
                sw._lastColorKey = cKey
                local c = (cKey == "clip") and ST.COLORS.aimClip
                    or (cKey == "still" and ST.COLORS.aimStill or ST.COLORS.aimGo)
                local mul = (cKey == "go") and 0.72 or 0.80
                ST.ApplyBarGradient(sw._bar, c[1] * mul, c[2] * mul, c[3] * mul, c[1], c[2], c[3], 0.96, false)
            end
        else
            if sw._aimZone then sw._aimZone:Hide() end
            if sw._lastColorKey ~= "class" then
                sw._lastColorKey = "class"
                local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
                ST.ApplyBarGradient(sw._bar, r1 * 0.85, g1 * 0.85, b1 * 0.85, r2, g2, b2, 0.96, false)
            end
        end

        if sw._spark then
            sw._spark:SetShown(prog > 0.02 and prog < 0.99)
            if rem <= 0.25 then
                sw._spark:SetIntensity(1.0, 1.35)
            else
                sw._spark:SetIntensity(0.75, 0.95)
            end
        end
    end

    if ohActive and CH.coreFrame._ohWing and CH.coreFrame._ohWing._isOHMode and db.showUpperClassPower ~= false then
        local ohProg = math_max(0, math_min(1, (now - swingState.ohStart) / swingState.ohDur))
        CH.coreFrame._ohWing:SetAlpha(1.0)
        CH.coreFrame._ohWing:Show()
        CH.coreFrame._ohWing._bar:SetMinMaxValues(0, 1)
        CH.coreFrame._ohWing._bar:SetValue(ohProg)
        if CH.coreFrame._ohWing._flow and not CH.coreFrame._ohWing._flow._enabled then
            CH.coreFrame._ohWing._flow:SetEnabled(true)
        end
    elseif CH.coreFrame._ohWing and CH.coreFrame._ohWing._isOHMode then
        CH.coreFrame._ohWing:Hide()
        if CH.coreFrame._ohWing._flow and CH.coreFrame._ohWing._flow._enabled then
            CH.coreFrame._ohWing._flow:SetEnabled(false)
        end
    end
end

local swingTickAccum = 0
CH.swingTicker:SetScript("OnUpdate", function(_, elapsed)
    if not mod._active then
        CH.swingTicker:Hide()
        return
    end
    if F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked() then
        CH.swingTicker:Hide()
        return
    end
    swingTickAccum = swingTickAccum + (elapsed or 0.016)
    if swingTickAccum < 0.016 then return end
    swingTickAccum = 0
    SyncUpperSwingVisual()
end)

local lastClassPowerSig = nil

local function UpdateUpperRightClassPower()
    if not (CH.coreFrame and CH.coreFrame._classPips) then return end
    local db = mod:GetDB()
    local show = db.showUpperClassPower ~= false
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
            -- 经典/无限服连击点绑定在当前目标上，优先走 GetComboPoints("player", "target")
            curPips = F.PlainNumber(_G.GetComboPoints("player", "target"), 0) or 0
        elseif _G.UnitPower then
            curPips = F.PlainNumber(_G.UnitPower("player", pt), 0) or 0
        end
    end

    local pipsHolder = CH.coreFrame._classPips
    local ohWing = CH.coreFrame._ohWing
    if show and maxPips > 0 and maxPips <= 7 then
        local totalW = F.PlainNumber(pipsHolder:GetWidth(), 120) or 120
        local sig = "C:" .. tostring(maxPips) .. ":" .. tostring(curPips) .. ":" .. tostring(math_floor(totalW + 0.5))
        if sig == lastClassPowerSig and pipsHolder:IsShown() then return end
        lastClassPowerSig = sig
        pipsHolder:Show()
        if ohWing then ohWing:Hide(); ohWing._isOHMode = false end
        if CH.coreFrame._rightTopGroove then CH.coreFrame._rightTopGroove:Hide() end
        local gap = 3
        local pipW = math_max(8, (totalW - gap * (maxPips - 1)) / maxPips)
        local r1, g1, b1, r2, g2, b2 = ST.GetClassGradient()
        for i = 1, 7 do
            local p = pipsHolder._pips[i]
            if i <= maxPips then
                p:ClearAllPoints()
                p:SetSize(pipW, 5)
                p:SetPoint("LEFT", pipsHolder, "LEFT", (i - 1) * (pipW + gap), 0)
                if i <= curPips then
                    ST.ApplyGradient(p._fill, "HORIZONTAL", r1, g1, b1, 0.98, r2, g2, b2, 0.98)
                    p._fill:Show()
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
        pipsHolder:Hide()
        -- 非连击点职业：双持副手有挥砍速度时自动切换为副手极细挥砍条，否则展示对称暗色空槽
        -- 注意：`A and f()` 只会保留 f 的第一个返回值，副手速度必须单独多值赋值
        local ohSpeed = nil
        if _G.UnitAttackSpeed then
            local _, oh = _G.UnitAttackSpeed("player")
            ohSpeed = F.PlainNumber(oh, nil)
        end
        local manaTop = CH.coreFrame._manaTopWing
        if show and ohWing and ohSpeed and ohSpeed > 0.1 then
            ohWing._isOHMode = true
            local now = GetTime()
            ohWing:SetShown(swingState.ohEnd > now and swingState.ohDur > 0)
            if manaTop then manaTop._isManaTopMode = false; manaTop:Hide() end
            if CH.coreFrame._rightTopGroove then CH.coreFrame._rightTopGroove:Hide() end
        else
            if ohWing then
                ohWing._isOHMode = false
                ohWing:Hide()
            end
            -- 有蓝职业：上方右翼自适应为「5秒回蓝规则 / 2秒回蓝节拍」精致指示条（满蓝闲置自动隐藏，不留空灰槽）
            local pType = _G.UnitPowerType and F.PlainNumber(_G.UnitPowerType("player"), 0) or 0
            local useManaTop = show and manaTop ~= nil and (db.manaRegenSpark ~= "off") and pType == 0
                and cls ~= "WARRIOR" and cls ~= "ROGUE" and cls ~= "DEATHKNIGHT"
            if manaTop then
                manaTop._isManaTopMode = useManaTop == true
                if not useManaTop then manaTop:Hide() end
            end
            if CH.coreFrame._rightTopGroove then
                CH.coreFrame._rightTopGroove:Hide()
            end
        end
    end
end

local function BuildCoreHUD()
    if CH.coreFrame then return end
    local db = mod:GetDB()
    local wingW = F.PlainNumber(db.wingWidth, 136) or 136
    local barH = F.PlainNumber(db.barHeight, 16) or 16
    local orbSz = F.PlainNumber(db.orbSize, 44) or 44
    local orbHalfGap = math_floor(orbSz * 0.34)
    local totalW = wingW * 2 + orbHalfGap * 2
    local totalH = math_max(orbSz + 6, barH + 34)

    local f = CreateFrame("Frame", "kkowoUI_CoreHUD", _G.UIParent)
    f:SetSize(totalW, totalH)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(12)
    f:EnableMouse(false)

    -- 1) 左翼反向血条（严格对称，且上方挥砍条与数字完整落在框体包围盒内）
    local hpWing = CreateWingBar(f, wingW, barH, true)
    hpWing:SetPoint("RIGHT", f, "CENTER", -orbHalfGap, -6)
    hpWing._trail = M.AttachHealthTrail(hpWing._bar, {
        delay = db.trailDelay or 0.16,
        reverse = true,
        color = ST.COLORS.trail,
    })
    hpWing._spark = M.AttachEdgeSpark(hpWing._bar, {
        reverse = true, width = 18, extraHeight = 4, a = 0.72, maskHost = hpWing,
    })
    hpWing._spark:SetShown(false)
    hpWing._flow = M.AttachBarLivingFlow(hpWing, hpWing._bar, {
        reverse = true, widthHint = wingW, heightHint = barH, period = 3.2, peakAlpha = 0.30, softAlpha = 0.16, depthAlpha = 0.24, depthSoftAlpha = 0.13,
    })
    -- 提案 #3 & #9：左翼外缘 OT / 高仇恨呼吸红光（不参与解锁包围盒扩张）
    local hpOtGlow = hpWing:CreateTexture(nil, "BACKGROUND", nil, -8)
    hpOtGlow:SetPoint("TOPLEFT", hpWing, "TOPLEFT", -8, 6)
    hpOtGlow:SetPoint("BOTTOMRIGHT", hpWing, "BOTTOMRIGHT", 8, -6)
    hpOtGlow:SetTexture(ST.TEX.SOFT_GLOW)
    hpOtGlow:SetBlendMode("ADD")
    hpOtGlow:SetVertexColor(1.00, 0.24, 0.28, 1)
    hpOtGlow._kkMoverIgnore = true
    hpOtGlow:Hide()
    hpWing._otGlow = hpOtGlow
    hpWing._otGlowAG = M.EnsurePulseAlpha(hpOtGlow, 0.24, 0.72, 1.15)
    M.RegisterLoopAnim(hpWing._otGlowAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and hpOtGlow:IsVisible()
    end)
    f._hpWing = hpWing

    -- 2) 右翼正向主资源条
    local ppWing = CreateWingBar(f, wingW, barH, false)
    ppWing:SetPoint("LEFT", f, "CENTER", orbHalfGap, -6)
    ppWing._trail = M.AttachHealthTrail(ppWing._bar, {
        delay = 0.18,
        reverse = false,
        color = { 0.14, 0.24, 0.42, 0.75 },
    })
    ppWing._spark = M.AttachEdgeSpark(ppWing._bar, {
        reverse = false, width = 18, extraHeight = 4, a = 0.72, maskHost = ppWing,
    })
    ppWing._spark:SetShown(false)
    ppWing._flow = M.AttachBarLivingFlow(ppWing, ppWing._bar, {
        reverse = false, widthHint = wingW, heightHint = barH, period = 3.2, peakAlpha = 0.30, softAlpha = 0.16, depthAlpha = 0.24, depthSoftAlpha = 0.13,
    })
    -- 提案 #3：右翼有蓝职业低蓝(<=25%)温和青紫微脉动
    local ppLowGlow = ppWing:CreateTexture(nil, "BACKGROUND", nil, -8)
    ppLowGlow:SetPoint("TOPLEFT", ppWing, "TOPLEFT", -7, 5)
    ppLowGlow:SetPoint("BOTTOMRIGHT", ppWing, "BOTTOMRIGHT", 7, -5)
    ppLowGlow:SetTexture(ST.TEX.SOFT_GLOW)
    ppLowGlow:SetBlendMode("ADD")
    ppLowGlow:SetVertexColor(0.42, 0.66, 1.00, 1)
    ppLowGlow._kkMoverIgnore = true
    ppLowGlow:Hide()
    ppWing._lowManaGlow = ppLowGlow
    ppWing._lowManaAG = M.EnsurePulseAlpha(ppLowGlow, 0.18, 0.56, 1.65)
    M.RegisterLoopAnim(ppWing._lowManaAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and ppLowGlow:IsVisible()
    end)
    f._ppWing = ppWing

    -- 3) 上方左翼极细挥砍/自动射击条（仅平砍/平射激活时显示，闲置自动收起不留空灰槽）
    local swingWing = CreateWingBar(f, wingW - 4, 5, false)
    swingWing:SetPoint("BOTTOMRIGHT", hpWing, "TOPRIGHT", 0, 2)
    swingWing._bar:SetValue(0)
    swingWing:Hide()
    local aimZone = swingWing._bar:CreateTexture(nil, "ARTWORK", nil, 2)
    aimZone:SetPoint("TOPRIGHT", swingWing._bar, "TOPRIGHT", 0, 0)
    aimZone:SetPoint("BOTTOMRIGHT", swingWing._bar, "BOTTOMRIGHT", 0, 0)
    aimZone:SetColorTexture(1, 0.82, 0.25, 0.30)
    aimZone:Hide()
    swingWing._aimZone = aimZone
    swingWing._spark = M.AttachEdgeSpark(swingWing._bar, {
        reverse = false, width = 10, extraHeight = 3, a = 0.85, maskHost = swingWing,
    })
    swingWing._spark:SetShown(false)
    swingWing._flow = M.AttachBarLivingFlow(swingWing, swingWing._bar, {
        reverse = false, period = 1.8, peakAlpha = 0.28, softAlpha = 0.15, depthAlpha = 0.20, enabled = false,
    })
    f._swingWing = swingWing

    -- 4) 上方右翼语义自适应条：连击点分格 / 双持副手挥砍 / 有蓝职业 5秒规则+2秒回蓝节拍条（无空灰槽残留）
    local rightGroove = CreateWingBar(f, wingW - 4, 5, false)
    rightGroove:SetPoint("BOTTOMLEFT", ppWing, "TOPLEFT", 0, 2)
    rightGroove._bar:SetValue(0)
    rightGroove:Hide()
    f._rightTopGroove = rightGroove

    local manaTopWing = CreateWingBar(f, wingW - 4, 5, false)
    manaTopWing:SetPoint("BOTTOMLEFT", ppWing, "TOPLEFT", 0, 2)
    manaTopWing._bar:SetMinMaxValues(0, 1)
    manaTopWing._bar:SetValue(0)
    manaTopWing:Hide()
    f._manaTopWing = manaTopWing

    local pipsHolder = CreateFrame("Frame", nil, f)
    pipsHolder:SetSize(wingW - 4, 5)
    pipsHolder:SetPoint("BOTTOMLEFT", ppWing, "TOPLEFT", 0, 2)
    pipsHolder._pips = {}
    for i = 1, 7 do
        local p = CreateFrame("Frame", nil, pipsHolder)
        p:SetSize(20, 5)
        local bg = p:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.04, 0.045, 0.06, 0.90)
        local fill = p:CreateTexture(nil, "ARTWORK")
        fill:SetPoint("TOPLEFT", p, "TOPLEFT", 1, -1)
        fill:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -1, 1)
        fill:SetTexture(ST.TEX.FLAT)
        fill:Hide()
        p._fill = fill
        p:Hide()
        pipsHolder._pips[i] = p
    end
    f._classPips = pipsHolder

    local ohWing = CreateWingBar(f, wingW - 4, 5, false)
    ohWing:SetPoint("BOTTOMLEFT", ppWing, "TOPLEFT", 0, 2)
    ohWing._bar:SetValue(0)
    ohWing._flow = M.AttachBarLivingFlow(ohWing, ohWing._bar, {
        reverse = false, period = 1.8, peakAlpha = 0.26, softAlpha = 0.14, depthAlpha = 0.18, enabled = false,
    })
    ohWing:Hide()
    f._ohWing = ohWing

    -- 5) 独立高层级文字承载层（高于血蓝条填充与圆角描边、低于中央球体，支持内嵌条内与条外上方无缝切换）
    local textLayer = CreateFrame("Frame", nil, f)
    textLayer:SetAllPoints(f)
    textLayer:SetFrameLevel(f:GetFrameLevel() + 9)
    textLayer:EnableMouse(false)
    f._textLayer = textLayer

    local hpText = textLayer:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(hpText, 11, 0.98, 0.99, 1.00, 1)
    hpText:SetShadowOffset(1, -1)
    hpText:SetPoint("RIGHT", hpWing, "RIGHT", -15, 0)
    hpText:SetJustifyH("RIGHT")
    hpText:SetWordWrap(false)
    f._hpText = hpText

    local ppText = textLayer:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(ppText, 11, 0.96, 0.98, 1.00, 1)
    ppText:SetShadowOffset(1, -1)
    ppText:SetPoint("LEFT", ppWing, "LEFT", 15, 0)
    ppText:SetJustifyH("LEFT")
    ppText:SetWordWrap(false)
    f._ppText = ppText

    -- 6) 中央炫光动态能量球（柔和背光晕 + 双层反向流光环 + 双层图标丝滑交叉溶解 + C端弧形计时）
    local orb = CreateFrame("Frame", nil, f)
    orb:SetSize(orbSz, orbSz)
    orb:SetPoint("CENTER", f, "CENTER", 0, -3)
    orb:SetFrameLevel(f:GetFrameLevel() + 10)
    orb:EnableMouse(false)

    -- 球体背后饱和学派/职业色呼吸光晕（不参与解锁框体包围盒扩张）
    local orbHalo = orb:CreateTexture(nil, "BACKGROUND", nil, -5)
    orbHalo:SetSize(orbSz * 1.76, orbSz * 1.76)
    orbHalo:SetPoint("CENTER", orb, "CENTER", 0, 0)
    orbHalo:SetTexture(ST.TEX.SOFT_GLOW)
    orbHalo:SetBlendMode("ADD")
    orbHalo:SetAlpha(0.24)
    orbHalo._kkMoverIgnore = true
    orb._halo = orbHalo
    orb._haloAG = M.EnsurePulseAlpha(orbHalo, 0.26, 0.46, 2.4)
    M.RegisterLoopAnim(orb._haloAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and mod:GetDB().orbGlow ~= false
            and orbHalo:IsVisible() and (IsPlayerInCombatSafe() or orbState.castActive == true)
    end)

    -- 提案 #1：休息指示器外环（主城/旅店克制静谧星蓝外环，零闪烁）
    local restRing = orb:CreateTexture(nil, "BACKGROUND", nil, -4)
    restRing:SetPoint("TOPLEFT", orb, "TOPLEFT", -4, 4)
    restRing:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 4, -4)
    restRing:SetTexture(ST.TEX.CIRCLE_RING)
    restRing:SetBlendMode("BLEND")
    restRing:SetVertexColor(0.46, 0.78, 1.00, 1)
    restRing._kkMoverIgnore = true
    restRing:Hide()
    orb._restRing = restRing
    orb._restRingAG = M.EnsurePulseAlpha(restRing, 0.28, 0.42, 4.0)
    M.RegisterLoopAnim(orb._restRingAG, function()
        return false
    end)

    local orbBg = orb:CreateTexture(nil, "BACKGROUND", nil, -2)
    orbBg:SetAllPoints()
    orbBg:SetTexture(ST.TEX.CIRCLE_MASK)
    orbBg:SetVertexColor(0.04, 0.045, 0.065, 0.96)

    local orbMask = orb:CreateMaskTexture()
    if orbMask.SetBlockingLoadsRequested then pcall(orbMask.SetBlockingLoadsRequested, orbMask, true) end
    orbMask:SetPoint("TOPLEFT", orb, "TOPLEFT", 4, -4)
    orbMask:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", -4, 4)
    orbMask:SetTexture(ST.TEX.CIRCLE_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")

    -- 底层前序图标缓存（切换技能或施法结束回默认图标时丝滑淡出溶解，绝不生硬跳切）
    local orbIconPrev = orb:CreateTexture(nil, "ARTWORK", nil, 0)
    orbIconPrev:SetPoint("TOPLEFT", orb, "TOPLEFT", 4, -4)
    orbIconPrev:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", -4, 4)
    ST.AttachCustomMask(orb, orbIconPrev, orbMask, { isIcon = true, keepIfLoaded = true })
    orbIconPrev:Hide()
    orb._iconPrev = orbIconPrev

    local orbIcon = orb:CreateTexture(nil, "ARTWORK", nil, 1)
    orbIcon:SetPoint("TOPLEFT", orb, "TOPLEFT", 4, -4)
    orbIcon:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", -4, 4)
    ST.AttachCustomMask(orb, orbIcon, orbMask, { isIcon = true, keepIfLoaded = true })
    orb._icon = orbIcon

    -- 切换技能瞬间内核高光闪耀层
    local orbFlash = orb:CreateTexture(nil, "OVERLAY", nil, 1)
    orbFlash:SetPoint("TOPLEFT", orb, "TOPLEFT", 3, -3)
    orbFlash:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", -3, 3)
    orbFlash:SetTexture(ST.TEX.CIRCLE_MASK)
    orbFlash:SetBlendMode("ADD")
    orbFlash:SetVertexColor(1, 1, 1, 0.72)
    orbFlash:Hide()
    orb._flash = orbFlash

    -- 外围 C 端弧形施法进度条（原生 Cooldown Frame 零 OnUpdate 驱动）+ 伴随光晕环 + 末端珊瑚红延迟安全弧
    local cd = CreateFrame("Cooldown", nil, orb, "CooldownFrameTemplate")
    cd:SetPoint("TOPLEFT", orb, "TOPLEFT", -2, 2)
    cd:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 2, -2)
    cd:SetFrameLevel(orb:GetFrameLevel() + 2)
    if cd.SetSwipeTexture then pcall(cd.SetSwipeTexture, cd, ST.TEX.CIRCLE_RING) end
    if cd.SetDrawEdge then pcall(cd.SetDrawEdge, cd, false) end
    if cd.SetDrawBling then pcall(cd.SetDrawBling, cd, false) end
    if cd.SetHideCountdownNumbers then pcall(cd.SetHideCountdownNumbers, cd, true) end
    if cd.SetReverse then pcall(cd.SetReverse, cd, true) end
    if cd.HookScript then
        cd:HookScript("OnCooldownDone", function(self)
            if self.Clear then pcall(self.Clear, self) end
            self:Hide()
            if orb._cdGlow then
                if orb._cdGlow.Clear then pcall(orb._cdGlow.Clear, orb._cdGlow) end
                orb._cdGlow:Hide()
            end
            SetOrbLatencyArc(nil, nil, false)
            SetOrbChannelTicks(nil, false, nil, nil)
        end)
    end
    cd:Hide()
    orb._cd = cd

    local cdGlow = CreateFrame("Cooldown", nil, orb, "CooldownFrameTemplate")
    cdGlow:SetPoint("TOPLEFT", orb, "TOPLEFT", -5, 5)
    cdGlow:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 5, -5)
    cdGlow:SetFrameLevel(orb:GetFrameLevel() + 1)
    if cdGlow.SetSwipeTexture then pcall(cdGlow.SetSwipeTexture, cdGlow, ST.TEX.CIRCLE_ARC) end
    if cdGlow.SetDrawEdge then pcall(cdGlow.SetDrawEdge, cdGlow, false) end
    if cdGlow.SetDrawBling then pcall(cdGlow.SetDrawBling, cdGlow, false) end
    if cdGlow.SetHideCountdownNumbers then pcall(cdGlow.SetHideCountdownNumbers, cdGlow, true) end
    if cdGlow.SetReverse then pcall(cdGlow.SetReverse, cdGlow, true) end
    cdGlow._kkMoverIgnore = true
    cdGlow:Hide()
    orb._cdGlow = cdGlow

    local latCD = CreateFrame("Cooldown", nil, orb, "CooldownFrameTemplate")
    latCD:SetPoint("TOPLEFT", orb, "TOPLEFT", -2, 2)
    latCD:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 2, -2)
    latCD:SetFrameLevel(orb:GetFrameLevel() + 3)
    if latCD.SetSwipeTexture then pcall(latCD.SetSwipeTexture, latCD, ST.TEX.CIRCLE_RING) end
    if latCD.SetDrawEdge then pcall(latCD.SetDrawEdge, latCD, false) end
    if latCD.SetDrawBling then pcall(latCD.SetDrawBling, latCD, false) end
    if latCD.SetHideCountdownNumbers then pcall(latCD.SetHideCountdownNumbers, latCD, true) end
    latCD:Hide()
    orb._latencyCD = latCD

    -- 引导法术圆环径向分段刻度（独立置于 Cooldown 施法环之上 +5 层，2px 白线 + 暗底描边，最多支持 15 跳）
    local tickHost = CreateFrame("Frame", nil, orb)
    tickHost:SetAllPoints(orb)
    tickHost:SetFrameLevel(orb:GetFrameLevel() + 5)
    tickHost:EnableMouse(false)
    tickHost._kkMoverIgnore = true
    orb._tickHost = tickHost
    local tickDots = {}
    for ti = 1, 15 do
        local tdBg = tickHost:CreateTexture(nil, "OVERLAY", nil, 1)
        tdBg:SetSize(9, 4)
        tdBg:SetTexture(ST.TEX.FLAT)
        tdBg:SetVertexColor(0.02, 0.03, 0.05, 0.78)
        if M.DisablePixelSnap then M.DisablePixelSnap(tdBg) end
        tdBg:Hide()
        local td = tickHost:CreateTexture(nil, "OVERLAY", nil, 2)
        td:SetSize(7, 2)
        td:SetTexture(ST.TEX.FLAT)
        td:SetVertexColor(1.00, 0.98, 0.92, 0.96)
        if M.DisablePixelSnap then M.DisablePixelSnap(td) end
        td:Hide()
        td._shadow = tdBg
        tickDots[ti] = td
    end
    orb._tickDots = tickDots

    -- 施法打断短促水平抖动动画组（零 OnUpdate）
    local shakeAG = orb:CreateAnimationGroup()
    local sh1 = shakeAG:CreateAnimation("Translation")
    sh1:SetOrder(1); sh1:SetOffset(-4, 0); sh1:SetDuration(0.04)
    local sh2 = shakeAG:CreateAnimation("Translation")
    sh2:SetOrder(2); sh2:SetOffset(8, 0); sh2:SetDuration(0.05)
    local sh3 = shakeAG:CreateAnimation("Translation")
    sh3:SetOrder(3); sh3:SetOffset(-6, 0); sh3:SetDuration(0.05)
    local sh4 = shakeAG:CreateAnimation("Translation")
    sh4:SetOrder(4); sh4:SetOffset(2, 0); sh4:SetDuration(0.04)
    orb._shakeAG = shakeAG

    -- 受控单层彩色旋转流光弧（BLEND 着色，解锁静默）与施法反向副环
    local spinArc = orb:CreateTexture(nil, "OVERLAY", nil, 3)
    spinArc:SetPoint("TOPLEFT", orb, "TOPLEFT", -3, 3)
    spinArc:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 3, -3)
    spinArc:SetTexture(ST.TEX.CIRCLE_ARC)
    spinArc:SetBlendMode("BLEND")
    spinArc._kkMoverIgnore = true
    spinArc:Hide()
    orb._spinArc = spinArc
    orb._spinAG = M.EnsureSpinRing(spinArc, 2.4, false)
    M.RegisterLoopAnim(orb._spinAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and mod:GetDB().orbGlow ~= false
            and spinArc:IsVisible() and (IsPlayerInCombatSafe() or orbState.castActive == true)
    end)

    local spinArc2 = orb:CreateTexture(nil, "OVERLAY", nil, 2)
    spinArc2:SetPoint("TOPLEFT", orb, "TOPLEFT", -5, 5)
    spinArc2:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 5, -5)
    spinArc2:SetTexture(ST.TEX.CIRCLE_ARC)
    spinArc2:SetBlendMode("BLEND")
    spinArc2._kkMoverIgnore = true
    spinArc2:Hide()
    orb._spinArc2 = spinArc2
    orb._spinAG2 = M.EnsureSpinRing(spinArc2, 4.6, true)
    M.RegisterLoopAnim(orb._spinAG2, function()
        return mod._active == true and not M.IsUnlockQuiet() and mod:GetDB().orbGlow ~= false
            and orbState.castActive == true and spinArc2:IsVisible()
    end)

    -- 切技能外扩光波环（克制技能色淡出）
    local burstRing = orb:CreateTexture(nil, "OVERLAY", nil, 5)
    burstRing:SetPoint("TOPLEFT", orb, "TOPLEFT", -2, 2)
    burstRing:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 2, -2)
    burstRing:SetTexture(ST.TEX.CIRCLE_ARC)
    burstRing:SetBlendMode("BLEND")
    burstRing._kkMoverIgnore = true
    burstRing:Hide()
    orb._burstRing = burstRing

    local orbRing = orb:CreateTexture(nil, "OVERLAY", nil, 4)
    orbRing:SetAllPoints()
    orbRing:SetTexture(ST.TEX.CIRCLE_RING)
    orbRing:SetVertexColor(0.08, 0.10, 0.14, 0.96)
    orb._ring = orbRing

    -- 单层高饱和技能学派外环（BLEND 替代 ADD，饱和通透、零纯白过爆）
    local stateRing = orb:CreateTexture(nil, "OVERLAY", nil, 5)
    stateRing:SetAllPoints()
    stateRing:SetTexture(ST.TEX.CIRCLE_RING)
    stateRing:SetBlendMode("BLEND")
    stateRing:SetVertexColor(0.30, 0.32, 0.38, 0.72)
    orb._stateRing = stateRing
    orb._stateKey = nil

    -- 重施法外环（读条 >= 2.4s，BLEND 同学派色强调环）
    local majorRing = orb:CreateTexture(nil, "OVERLAY", nil, 6)
    majorRing:SetPoint("TOPLEFT", orb, "TOPLEFT", -3, 3)
    majorRing:SetPoint("BOTTOMRIGHT", orb, "BOTTOMRIGHT", 3, -3)
    majorRing:SetTexture(ST.TEX.CIRCLE_RING)
    majorRing:SetBlendMode("BLEND")
    majorRing:SetVertexColor(0.55, 0.55, 0.62, 0.68)
    majorRing._kkMoverIgnore = true
    majorRing:Hide()
    orb._majorRing = majorRing

    -- 右上角小交叉双剑战斗标识
    -- 战斗徽章：与技能球同风格的小圆章（暗底 + 战斗红细环 + 柔光呼吸 + 居中小剑），进战弹入、脱战淡出
    local badge = CreateFrame("Frame", nil, orb)
    badge:SetSize(16, 16)
    badge:SetPoint("CENTER", orb, "TOPRIGHT", -3, -3)
    badge:SetFrameLevel(orb:GetFrameLevel() + 12)
    badge:EnableMouse(false)
    local cIn = ST.COLORS.combatIn
    local bGlow = badge:CreateTexture(nil, "BACKGROUND", nil, -4)
    bGlow:SetSize(34, 34)
    bGlow:SetPoint("CENTER", badge, "CENTER", 0, 0)
    bGlow:SetTexture(ST.TEX.SOFT_GLOW)
    bGlow:SetBlendMode("ADD")
    bGlow:SetVertexColor(cIn[1], cIn[2], cIn[3], 1)
    badge._glowAG = M.EnsurePulseAlpha(bGlow, 0.18, 0.55, 1.6)
    M.RegisterLoopAnim(badge._glowAG, function()
        return mod._active == true and not M.IsUnlockQuiet() and badge:IsVisible()
    end)
    local bDisc = badge:CreateTexture(nil, "ARTWORK", nil, 1)
    bDisc:SetAllPoints(badge)
    bDisc:SetTexture(ST.TEX.CIRCLE_MASK)
    bDisc:SetVertexColor(0.07, 0.05, 0.06, 0.96)
    local bRing = badge:CreateTexture(nil, "ARTWORK", nil, 2)
    bRing:SetAllPoints(badge)
    bRing:SetTexture(ST.TEX.CIRCLE_RING)
    bRing:SetVertexColor(cIn[1], cIn[2], cIn[3], 0.95)
    local bIcon = badge:CreateTexture(nil, "OVERLAY", nil, 3)
    bIcon:SetSize(9, 9)
    bIcon:SetPoint("CENTER", badge, "CENTER", 0, 0)
    bIcon:SetTexture(F.MEDIA .. "CombatAlert\\Sword.tga")
    bIcon:SetVertexColor(1.00, 0.90, 0.86, 1)
    badge:Hide()
    orb._combatIcon = badge

    -- 提案 #1：右下角极简休息徽标（暗玻璃圆章 + 星蓝细环 + Zzz 矢量图标，与右上战斗剑徽对角呼应）
    local rBadge = CreateFrame("Frame", nil, orb)
    rBadge:SetSize(16, 16)
    rBadge:SetPoint("CENTER", orb, "BOTTOMRIGHT", -2, 2)
    rBadge:SetFrameLevel(orb:GetFrameLevel() + 12)
    rBadge:EnableMouse(false)
    local rDisc = rBadge:CreateTexture(nil, "ARTWORK", nil, 1)
    rDisc:SetAllPoints(rBadge)
    rDisc:SetTexture(ST.TEX.CIRCLE_MASK)
    rDisc:SetVertexColor(0.05, 0.08, 0.14, 0.96)
    local rRing = rBadge:CreateTexture(nil, "ARTWORK", nil, 2)
    rRing:SetAllPoints(rBadge)
    rRing:SetTexture(ST.TEX.CIRCLE_RING)
    rRing:SetVertexColor(0.50, 0.80, 1.00, 0.94)
    local rIcon = rBadge:CreateTexture(nil, "OVERLAY", nil, 3)
    rIcon:SetSize(10, 10)
    rIcon:SetPoint("CENTER", rBadge, "CENTER", 0, 0)
    rIcon:SetTexture(ST.TEX.REST_ZZZ)
    rIcon:SetVertexColor(0.76, 0.92, 1.00, 1)
    rBadge:Hide()
    orb._restBadge = rBadge
    f._orb = orb

    -- 7) 方案 A：圆球正上方常驻 BUFF 池 + 正下方增益 / 减益双行池（均含 +N 溢出折叠与脱战右键取消 Buff）
    local function CreateAuraSlot(isDebuff)
        local slot = CreateFrame("Frame", nil, f)
        slot:SetSize(24, 24)
        slot:SetFrameLevel(f:GetFrameLevel() + 6)
        slot:EnableMouse(true)

        local sBg = slot:CreateTexture(nil, "BACKGROUND", nil, -2)
        sBg:SetAllPoints()
        sBg:SetColorTexture(0.03, 0.035, 0.05, 0.92)
        slot._bg = sBg

        local sIcon = slot:CreateTexture(nil, "ARTWORK", nil, 1)
        sIcon:SetPoint("TOPLEFT", slot, "TOPLEFT", 1, -1)
        sIcon:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -1, 1)
        sIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        slot._icon = sIcon

        -- 底部柔和暗色渐变托底，让 9px 小倒计时数字既清晰又不遮挡图标主体画面
        local tShade = slot:CreateTexture(nil, "ARTWORK", nil, 3)
        tShade:SetPoint("BOTTOMLEFT", slot, "BOTTOMLEFT", 1, 1)
        tShade:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -1, 1)
        tShade:SetHeight(12)
        tShade:SetTexture(ST.TEX.FLAT)
        ST.ApplyGradient(tShade, "VERTICAL", 0, 0, 0, 0.78, 0, 0, 0, 0.0)
        tShade:Hide()
        slot._timerShade = tShade

        local sCD = CreateFrame("Cooldown", nil, slot, "CooldownFrameTemplate")
        sCD:SetPoint("TOPLEFT", slot, "TOPLEFT", 1, -1)
        sCD:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -1, 1)
        if sCD.SetDrawEdge then pcall(sCD.SetDrawEdge, sCD, false) end
        if sCD.SetDrawBling then pcall(sCD.SetDrawBling, sCD, false) end
        if sCD.SetReverse then pcall(sCD.SetReverse, sCD, true) end
        if sCD.SetSwipeColor then pcall(sCD.SetSwipeColor, sCD, 0, 0, 0, 0.45) end
        if sCD.SetHideCountdownNumbers then pcall(sCD.SetHideCountdownNumbers, sCD, false) end
        sCD:HookScript("OnShow", function(self) StyleCooldownTimerFont(self, slot) end)
        sCD:Hide()
        slot._cd = sCD

        -- 堆叠层数放在冷却层之上的独立子框体右上角，确保不被冷却扇形遮住，且与底部计时分离
        local stHost = CreateFrame("Frame", nil, slot)
        stHost:SetAllPoints(slot)
        stHost:SetFrameLevel(slot:GetFrameLevel() + 7)
        stHost:EnableMouse(false)
        local stFS = stHost:CreateFontString(nil, "OVERLAY")
        F.Theme.ApplyFont(stFS, 9, "OUTLINE", 1, 0.92, 0.56, 1)
        stFS:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -1, -1)
        stFS:Hide()
        slot._stacks = stFS

        slot:SetScript("OnEnter", function(self)
            if not _G.GameTooltip then return end
            _G.GameTooltip:SetOwner(self, self._isPerm and "ANCHOR_TOP" or "ANCHOR_BOTTOM", 0, self._isPerm and 4 or -4)
            local shownTip = false
            if not self._fromCache then
                if type(self._auraInstanceID) ~= "nil" then
                    if self._isDebuff and _G.GameTooltip.SetUnitDebuffByAuraInstanceID then
                        shownTip = pcall(_G.GameTooltip.SetUnitDebuffByAuraInstanceID, _G.GameTooltip, "player", self._auraInstanceID)
                    elseif (not self._isDebuff) and _G.GameTooltip.SetUnitBuffByAuraInstanceID then
                        shownTip = pcall(_G.GameTooltip.SetUnitBuffByAuraInstanceID, _G.GameTooltip, "player", self._auraInstanceID)
                    elseif self._auraIndex and _G.GameTooltip.SetUnitAura then
                        shownTip = pcall(_G.GameTooltip.SetUnitAura, _G.GameTooltip, "player", self._auraIndex, self._isDebuff and "HARMFUL" or "HELPFUL")
                    end
                elseif self._auraIndex and _G.GameTooltip.SetUnitAura then
                    shownTip = pcall(_G.GameTooltip.SetUnitAura, _G.GameTooltip, "player", self._auraIndex, self._isDebuff and "HARMFUL" or "HELPFUL")
                end
            end
            local tipLines = _G.GameTooltip.NumLines and F.PlainNumber(_G.GameTooltip:NumLines(), 0) or 0
            if (not shownTip or tipLines == 0) then
                if self._spellID and _G.GameTooltip.SetSpellByID then
                    pcall(_G.GameTooltip.SetSpellByID, _G.GameTooltip, self._spellID)
                elseif self._auraName then
                    _G.GameTooltip:AddLine(self._auraName, 1, 1, 1)
                end
            end
            if not self._isDebuff and not (InCombatLockdown and InCombatLockdown()) then
                _G.GameTooltip:AddLine("右键点击取消该增益（脱战可用）", 0.52, 0.88, 0.62)
            end
            _G.GameTooltip:Show()
        end)
        slot:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        slot:SetScript("OnMouseUp", function(self, btn)
            if btn ~= "RightButton" or self._isDebuff then return end
            if InCombatLockdown and InCombatLockdown() then return end
            if self._auraIndex and _G.CancelUnitBuff then
                pcall(_G.CancelUnitBuff, "player", self._auraIndex)
            end
        end)
        slot:Hide()
        return slot
    end

    local function CreateOverflowBadge()
        local ov = CreateFrame("Frame", nil, f)
        ov:SetSize(24, 24)
        ov:SetFrameLevel(f:GetFrameLevel() + 6)
        ov:EnableMouse(true)

        local oBg = ov:CreateTexture(nil, "BACKGROUND", nil, -2)
        oBg:SetAllPoints()
        oBg:SetTexture(ST.TEX.FLAT)
        oBg:SetVertexColor(0.06, 0.08, 0.12, 0.84)
        ov._bg = oBg

        local oTxt = ov:CreateFontString(nil, "OVERLAY")
        ST.ApplyText(oTxt, 10, 0.94, 0.97, 1.00, 1)
        oTxt:SetPoint("CENTER", ov, "CENTER", 0, 0)
        ov._text = oTxt

        ov:SetScript("OnEnter", function(self)
            if not (_G.GameTooltip and type(self._hiddenList) == "table" and #self._hiddenList > 0) then return end
            _G.GameTooltip:SetOwner(self, self._isPerm and "ANCHOR_TOP" or "ANCHOR_BOTTOM", 0, self._isPerm and 4 or -4)
            local title = self._isDebuff and "折叠的更多减益" or (self._isPerm and "折叠的更多常驻状态" or "折叠的更多增益")
            _G.GameTooltip:AddLine(string_format("%s（+%d）", title, #self._hiddenList), 0.32, 0.84, 0.42)
            local now = GetTime()
            for _, item in ipairs(self._hiddenList) do
                local nm = item.name or "未知效果"
                local expT = F.PlainNumber(item.expirationTime, nil)
                local remStr = ""
                if expT and expT > now then
                    local rem = math_floor(expT - now + 0.5)
                    if rem >= 3600 then
                        remStr = string_format("  %d时", math_floor(rem / 3600))
                    elseif rem >= 60 then
                        remStr = string_format("  %d分", math_floor(rem / 60))
                    else
                        remStr = string_format("  %d秒", rem)
                    end
                end
                _G.GameTooltip:AddLine("• " .. nm .. remStr, 0.92, 0.95, 0.98)
            end
            _G.GameTooltip:Show()
        end)
        ov:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        ov:Hide()
        return ov
    end

    f._permSlots = {}
    for i = 1, MAX_PERM_SLOTS do
        f._permSlots[i] = CreateAuraSlot(false)
    end
    f._permOverflow = CreateOverflowBadge()

    f._buffSlots = {}
    f._debuffSlots = {}
    for i = 1, MAX_AURA_SLOTS do
        f._buffSlots[i] = CreateAuraSlot(false)
        f._debuffSlots[i] = CreateAuraSlot(true)
    end
    f._buffOverflow = CreateOverflowBadge()
    f._debuffOverflow = CreateOverflowBadge()

    F.Mover.Register({
        key = "CoreHUD",
        label = "核心双翼血蓝条",
        frame = f,
        order = 12,
        defaultPoint = "CENTER",
        defaultRelPoint = "CENTER",
        defaultX = 0,
        defaultY = -238,
        allowShiftDrag = false,
        getInsets = function() return F.Mover.ContentInsets(f, 2) end,
        isHidden = function() return not (mod._active and mod:GetDB().showCoreHUD ~= false) end,
    })
    f:EnableMouse(false)

    CH.coreFrame = f
end


CH.GetBarRadius = GetBarRadius
CH.CreateWingBar = CreateWingBar
CH.ApplyWingStyle = ApplyWingStyle
CH.UpdateOrbAmbientGlow = UpdateOrbAmbientGlow
CH.UpdateOrbAppearance = UpdateOrbAppearance
CH.UpdateRestedIndicator = UpdateRestedIndicator
CH.UpdateThreatAndManaGlow = UpdateThreatAndManaGlow
CH.UpdateIdleFade = UpdateIdleFade
CH.SetOrbTimerArc = SetOrbTimerArc
CH.SetOrbLatencyArc = SetOrbLatencyArc
CH.SetOrbChannelTicks = SetOrbChannelTicks
CH.PlayOrbDelayPulse = PlayOrbDelayPulse
CH.PlayOrbCastFinish = PlayOrbCastFinish
CH.SetCombatBadge = SetCombatBadge
CH.SyncTopRightAuraDedupe = SyncTopRightAuraDedupe
CH.UpdateCombatAuras = UpdateCombatAuras
CH.SyncUpperSwingVisual = SyncUpperSwingVisual
CH.UpdateUpperRightClassPower = UpdateUpperRightClassPower
CH.BuildCoreHUD = BuildCoreHUD
