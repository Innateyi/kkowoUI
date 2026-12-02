----------------------------------------------------------------------
--  kkowoUI_CoreHUD — CoreHUD/CoreHUD_Init.lua
--  现代动作 MMO 极简核心 HUD 系统（全部独立可选，关闭一键还原 EUI 头像）：
--    1) 玩家棱镜双翼横轴（居中一体圆角暗玻璃底盘）：
--       • 左翼反向填充玩家血条（职业色渐变 + 受击延迟残影 + 预治疗/吸收盾 + 前沿光刃）
--       • 右翼正向填充主资源条（蓝/能/怒/集中渐变 + 消耗残影 + 5秒/2秒回蓝火花）
--       • 中央 4px 垂直状态光棱 + 外框纯色温状态（脱战暗灰 / 进战暗绯红扫光 / 休息星蓝微光）
--       • 连击点/副资源分格细轨（按需浮现，支持双翼上方/下方自由切换）
--       • 自身增益/减益统一交由小地图左侧原生栏 + AuraBarSkin 呈现
--    2) 独立宠物圆角微舱（全内嵌血蓝条 + 猎人齐平快乐度方槽与安全喂食菜单，支持上下自由摆位）
--    3) 顶部居中动作式目标/首领长条（无头像纯几何一体舱 + 右上顶沿 ToT 迷你胶囊 + 全幅目标光环）
--    4) 原地为 EllesmereUI 玩家/目标单位框体注入掉血残影与平滑过渡
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local math_floor, pcall, setmetatable, tostring, type =
    math.floor, pcall, setmetatable, tostring, type

local ST = F.StyleTokens

local CH = {}
F._CoreHUD = CH

local mod = F.RegisterModule("coreHUD", {
    title = "双翼与目标",
    desc = "启用棱镜双翼血蓝条、宠物条与顶部目标条，关闭即恢复 EUI 头像。",
    group = "motion",
    order = 10,
    masterKey = "motionFX",
    defaults = {
        enabled = true,
        showCoreHUD = true,
        showClassPower = true,
        showUpperClassPower = true,
        comboPosition = "below",   -- "above" | "below"
        petDockPreset = "below",   -- "below" | "above" | "left"
        showTrail = true,
        trailDelay = 0.16,
        wingWidth = 142,
        barHeight = 20,
        scale = 1.0,
        -- 3 组独立几何等比缩放（框体 SetScale 锁 1.0，实时重采样字号与物理 1px 边框）
        wingsScale = 1.0,
        targetScale = 1.0,
        petScale = 1.0,
        textInsideBars = true,
        -- 双翼血/蓝文字格式（默认镜像靠内：左「血量百分比 | 血量」，右「蓝量 | 蓝量百分比」，贴近中央光棱）
        wingTextFormat = "mirror",  -- "mirror" | "num_pct" | "pct_num" | "mirror_outer" | "num" | "pct"
        wingTextAnchor = "inner",   -- "inner" | "center" | "outer"
        -- 默认启用新版即自动隐藏对应 EUI 原生框体（仅在需要同屏对比时可开启保留）
        keepOriginalEUI = false,
        -- 进入 EUI 解锁模式时自动隐藏已被 kkowoUI 接管及未启用的冗余 EUI 占位框
        suppressExtraUnlockFrames = true,
        -- 双翼 / 宠物 / 目标条可点击：左键选中、右键单位菜单（安全按钮，战斗中同样可用）
        clickableHUD = true,
        -- 无限服蓝条 5 秒规则 + 2 秒回蓝节拍火花（"ticks" | "fsr" | "off"）
        manaRegenSpark = "ticks",
        -- 脱战空闲柔和淡隐（默认开启，优先由 UnifiedFade 接管）
        idleFade = true,
        idleAlpha = 0.50,
        v9PrismRedesignMigrated = false,
        -- 独立宠物微舱
        showPetFrame = true,
        -- 顶部居中动作式目标条（默认开启）
        enableTopTarget = true,
        showTargetBuffs = true,
        showTargetDebuffs = true,
        -- 顶部目标长舱内嵌施法细条（接管目标后 EUI 目标施法条随框体隐藏，这里补上）
        showTargetCastbar = true,
        targetAuraSize = 22,
        -- 按目标类型决定「姓名板 / 目标条 / 两者」与目标条大小
        targetModeNormal = "both",
        targetModeElite = "both",
        targetModeBoss = "both",
        targetModeNpc = "both",
        targetModeOther = "both",
        targetModePlayer = "both",
        targetSizeNormal = "std",
        targetSizeElite = "std",
        targetSizeBoss = "large",
        targetSizeNpc = "std",
        targetSizeOther = "std",
        targetSizePlayer = "std",
        -- 原地增强 EUI 单位框体（保留原框体或回退时提供掉血残影与微淡入）
        enhanceEUIFrames = true,
        -- 状态色温与战斗警示（全部独立开关）
        restedIndicator = true,
        rangeFade = true,
        threatEdgeGlow = true,
        lowManaPulse = true,
        totLockHighlight = true,
        petUnhappyPulse = true,
    },
})

local DEBUFF_TYPE_COLORS = {
    Magic   = { 0.30, 0.64, 1.00 },
    Curse   = { 0.72, 0.40, 1.00 },
    Poison  = { 0.24, 0.88, 0.44 },
    Disease = { 0.80, 0.56, 0.26 },
}

local SCALE_TO_100 = _G.CurveConstants and _G.CurveConstants.ScaleTo100 or nil

local function AbbreviateSafe(val, valueType)
    local EUI = _G.EllesmereUI
    if EUI and type(EUI.AbbreviateValue) == "function" then
        local ok, s = pcall(EUI.AbbreviateValue, val, valueType or "health")
        if ok and type(s) ~= "nil" then return s end
    end
    if _G.AbbreviateNumbers then
        local ok, s = pcall(_G.AbbreviateNumbers, val)
        if ok and type(s) ~= "nil" then return s end
    end
    local p = F.PlainNumber(val, nil)
    if p then return F.FormatShortNumber(p) end
    return val
end

local function ResolveWingTextModes()
    local fmt = mod:GetDB().wingTextFormat or "mirror"
    if fmt == "mirror" then
        return "pct_num", "num_pct", "num_pct"
    elseif fmt == "mirror_outer" then
        return "num_pct", "pct_num", "num_pct"
    elseif fmt == "pct_num" or fmt == "num" or fmt == "pct" then
        return fmt, fmt, fmt
    end
    return "num_pct", "num_pct", "num_pct"
end

local function UnitExistsSafe(unit)
    if not _G.UnitExists then return false end
    local ok, ex = pcall(_G.UnitExists, unit)
    return ok and (not F.IsSecret(ex)) and ex == true
end

local function SetHealthText(fs, unit, mode)
    if not fs then return end
    if not UnitExistsSafe(unit) then
        fs:SetText("")
        return
    end
    local m = (mode == true and "pct") or (type(mode) == "string" and mode) or "num_pct"
    if _G.UnitIsDead then
        local okD, dead = pcall(_G.UnitIsDead, unit)
        if okD and not F.IsSecret(dead) and dead == true then
            if m == "pct" then
                fs:SetText("0%")
            elseif m == "num" then
                fs:SetText("死亡")
            elseif m == "pct_num" then
                fs:SetText("0% | 死亡")
            else
                fs:SetText("死亡 | 0%")
            end
            return
        end
    end
    local hp = _G.UnitHealth and _G.UnitHealth(unit)
    local mx = _G.UnitHealthMax and _G.UnitHealthMax(unit)
    local pHp = F.PlainNumber(hp, nil)
    local pMx = F.PlainNumber(mx, nil)
    if pHp and pMx and pMx > 0 then
        local pct = math_floor(pHp / pMx * 100 + 0.5)
        if m == "pct" then
            fs:SetFormattedText("%d%%", pct)
        elseif m == "num" then
            fs:SetFormattedText("%s", AbbreviateSafe(pHp, "health"))
        elseif m == "pct_num" then
            fs:SetFormattedText("%d%% | %s", pct, AbbreviateSafe(pHp, "health"))
        else
            fs:SetFormattedText("%s | %d%%", AbbreviateSafe(pHp, "health"), pct)
        end
        return
    end
    -- 12.x 保密值 C 端安全通路：直接由 C 端格式化，绝不在 Lua 中对保密值做运算或分支
    if m == "num" then
        if type(hp) ~= "nil" then
            pcall(fs.SetFormattedText, fs, "%s", AbbreviateSafe(hp, "health"))
        end
        return
    end
    if _G.UnitHealthPercent then
        local okP, pct
        if SCALE_TO_100 ~= nil then
            okP, pct = pcall(_G.UnitHealthPercent, unit, true, SCALE_TO_100)
        else
            okP, pct = pcall(_G.UnitHealthPercent, unit)
        end
        if okP and type(pct) ~= "nil" then
            if m == "pct" then
                if pcall(fs.SetFormattedText, fs, "%d%%", pct) then return end
            elseif type(hp) ~= "nil" then
                local hpStr = AbbreviateSafe(hp, "health")
                if m == "pct_num" then
                    if pcall(fs.SetFormattedText, fs, "%d%% | %s", pct, hpStr) then return end
                else
                    if pcall(fs.SetFormattedText, fs, "%s | %d%%", hpStr, pct) then return end
                end
            end
            if pcall(fs.SetFormattedText, fs, "%d%%", pct) then return end
        end
    end
    if type(hp) ~= "nil" then
        pcall(fs.SetFormattedText, fs, "%s", AbbreviateSafe(hp, "health"))
    end
end

local function SetPowerText(fs, unit, powerType, mode)
    if not fs then return end
    if not UnitExistsSafe(unit) then
        fs:SetText("")
        return
    end
    local m = (type(mode) == "string" and mode) or "num_pct"
    -- 怒气/能量/集中等上限通常为 100，默认仅显示数值避免冗余；法力（蓝）完整显示数字与百分比
    local effMode = (powerType == 0) and m or ((m == "pct") and "pct" or "num")
    local cur = _G.UnitPower and _G.UnitPower(unit, powerType)
    local mx = _G.UnitPowerMax and _G.UnitPowerMax(unit, powerType)
    local pCur = F.PlainNumber(cur, nil)
    local pMx = F.PlainNumber(mx, nil)
    if pCur and pMx then
        if pMx <= 0 then
            fs:SetText("")
            return
        end
        local pct = math_floor(pCur / pMx * 100 + 0.5)
        if effMode == "pct" then
            fs:SetFormattedText("%d%%", pct)
        elseif effMode == "num" then
            if powerType == 0 then
                fs:SetFormattedText("%s", AbbreviateSafe(pCur, "power"))
            else
                fs:SetFormattedText("%d", math_floor(pCur + 0.5))
            end
        elseif effMode == "pct_num" then
            fs:SetFormattedText("%d%% | %s", pct, AbbreviateSafe(pCur, "power"))
        else
            fs:SetFormattedText("%s | %d%%", AbbreviateSafe(pCur, "power"), pct)
        end
        return
    end
    -- 12.x 保密值 C 端安全通路
    if effMode == "num" then
        if type(cur) ~= "nil" then
            if powerType == 0 then
                pcall(fs.SetFormattedText, fs, "%s", AbbreviateSafe(cur, "power"))
            else
                pcall(fs.SetFormattedText, fs, "%d", cur)
            end
        end
        return
    end
    if _G.UnitPowerPercent then
        local okP, pct
        if SCALE_TO_100 ~= nil then
            okP, pct = pcall(_G.UnitPowerPercent, unit, powerType, true, SCALE_TO_100)
        else
            okP, pct = pcall(_G.UnitPowerPercent, unit, powerType)
        end
        if okP and type(pct) ~= "nil" then
            if effMode == "pct" then
                if pcall(fs.SetFormattedText, fs, "%d%%", pct) then return end
            elseif type(cur) ~= "nil" then
                local ppStr = AbbreviateSafe(cur, "power")
                if effMode == "pct_num" then
                    if pcall(fs.SetFormattedText, fs, "%d%% | %s", pct, ppStr) then return end
                else
                    if pcall(fs.SetFormattedText, fs, "%s | %d%%", ppStr, pct) then return end
                end
            end
            if pcall(fs.SetFormattedText, fs, "%d%%", pct) then return end
        end
    end
    if type(cur) ~= "nil" then
        if powerType == 0 then
            pcall(fs.SetFormattedText, fs, "%s", AbbreviateSafe(cur, "power"))
        else
            pcall(fs.SetFormattedText, fs, "%d", cur)
        end
    end
end

local function GetClassCrestIcon()
    local cls = F.GetPlayerClass()
    if ST and type(ST.GetClassIcon) == "function" then
        return ST.GetClassIcon(cls)
    end
    return ST and ST.TEX and ST.TEX.LOGO_FLAT or nil
end

----------------------------------------------------------------------
--  状态对象与框体引用
----------------------------------------------------------------------
CH.coreFrame = nil
CH.petFrame = nil
CH.topTargetFrame = nil
CH.petEventFrame = nil
CH.lastIdleAlpha = nil

-- EUI 原生框体显隐状态与弱表防复原锁（关闭开关瞬间还原）
local hiddenEUI = {
    player = false,
    pet = false,
    target = false,
    targettarget = false,
}
local alphaGuardedEUI = setmetatable({}, { __mode = "k" })
CH.alphaGuardBusy = false
local euiHiddenByUs = {}
local euiWatchRemoved = {}

CH.euiTrailPlayer = nil
CH.euiTrailTarget = nil
CH.euiHooksDone = false

CH.mod = mod
CH.DEBUFF_TYPE_COLORS = DEBUFF_TYPE_COLORS
CH.GetClassCrestIcon = GetClassCrestIcon
CH.UnitExistsSafe = UnitExistsSafe
CH.ResolveWingTextModes = ResolveWingTextModes
CH.SetHealthText = SetHealthText
CH.SetPowerText = SetPowerText
CH.hiddenEUI = hiddenEUI
CH.alphaGuardedEUI = alphaGuardedEUI
CH.euiHiddenByUs = euiHiddenByUs
CH.euiWatchRemoved = euiWatchRemoved
