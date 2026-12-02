----------------------------------------------------------------------
--  kkowoUI_ClassPack — WeaponProcs.lua
--  武器与饰品触发监控（DaylightUI PR-2 官方战斗通道版）：
--    • 临时武器附魔（毒药/油/磨刀石）已交由 DaylightUI_Buffs 接管，本模块不再绘附魔条
--    • 优先接入 DaylightUI PR-2 公开 API：me.AddProcAlert(..., { buffIds, unit, filter })
--      由 DaylightUI_Procs/Game.lua 安全注册进受信任的客户端 AuraContainer 槽位，
--      战斗内 0 taint 自动亮灯并复用 DaylightUI 12 套光效与统一车道
--    • 与兜底 WeaponProcsContainer / 脱战手动光效严格互斥，绝不双显；
--      若玩家在 DaylightUI_Procs 中已手动启用同名内置 GEAR 触发，也自动避让防双显
--    • 严禁注册 COMBAT_LOG_EVENT_UNFILTERED；保留 2D 学派色飘字与脱战 C_DamageMeter
--      直伤附魔（灼热武器/生命偷取等）本场战报汇总
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local math_floor = math.floor
local string_format = string.format
local CreateFrame = _G.CreateFrame
local C_Timer = _G.C_Timer
local GetTime = _G.GetTime
local InCombatLockdown = _G.InCombatLockdown

local WPC = F.ClassPack and F.ClassPack.WeaponProcsContainer

local mod = F.RegisterModule("weaponProcs", {
    title = "武器触发监控",
    desc = "监控十字军、恶魔之击、夜幕、风剑等武器与饰品触发，优先复用 DaylightUI 官方光效通道，并汇总灼热武器脱战伤害。",
    group = "class",
    order = 12,
    defaults = {
        enabled = true,
        width = 196,
        height = 18,
        spacing = 4,
        showIcon = true,
        showName = true,
        growUp = true,
        useOfficialProcs = true,      -- 优先走 DaylightUI PR-2 buffIds 官方光效通道
        useDaylightFlareOOC = false,  -- 仅在旧版 DUI 兜底且原生容器不可用时用于脱战手动光效
        procTextEnabled = true,
        fieryCombatSummary = true,
        presetOn = {},
        colors = {},
        learned = {},
    },
})

local INSTANT_DAMAGE_PROCS = {
    [13897] = { label = "灼热武器", school = "Fire",   color = { 1.00, 0.42, 0.16 } },
    [20004] = { label = "生命偷取", school = "Shadow", color = { 0.78, 0.44, 1.00 } },
    [13907] = { label = "屠魔",     school = "Fire",   color = { 1.00, 0.50, 0.24 } },
    [13899] = { label = "冰寒",     school = "Frost",  color = { 0.42, 0.86, 1.00 } },
}

-- DaylightUI PR-2 已内置同键 GEAR 触发清单（默认关闭，若玩家手动启用则自动避让防双显）
local DUI_BUILTIN_GEAR_KEYS = {
    crusader = true,
    felstriker = true,
    empyrean = true,
    untamed = true,
    bonereaver = true,
    eskhandar = true,
}

-- 武器/饰品触发与关键目标减益库（DUI_Procs 已覆盖职业核心触发，此处聚焦装备触发与目标减益）
local PRESETS = {
    { key = "crusader",      cat = "weapon", ids = { 20007 }, fallback = "神圣力量",       aliases = { "神圣力量", "Holy Strength" },          source = "附魔：十字军",              learnByName = true, color = { 0.98, 0.80, 0.34 }, design = "sun",     anim = "flash" },
    { key = "sulthraze",     cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 11658 }, fallback = "苏萨斯", aliases = { "苏萨斯", "鞭笞者苏萨斯", "Sul'thraze" }, source = "武器：鞭笞者苏萨斯（目标减益）", learnByName = true, color = { 0.76, 0.44, 0.98 }, design = "shards", anim = "pulse" },
    { key = "felstriker",    cat = "weapon", ids = { 16551 }, fallback = "恶魔之击",       aliases = { "恶魔之击", "Felstriker" }, item = 12590, learnByName = true, color = { 0.62, 0.92, 0.36 }, design = "talons",  anim = "impact" },
    { key = "nightfall",     cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 23605 }, fallback = "法术易伤", aliases = { "法术易伤", "夜幕", "Spell Vulnerability" }, source = "武器：夜幕（目标减益）", learnByName = true, color = { 0.68, 0.46, 0.98 }, design = "sigil", anim = "pulse" },
    { key = "thunderfury",   cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 21992 }, fallback = "逐风者之怒", aliases = { "逐风者之怒", "雷霆之怒", "Thunderfury" }, source = "武器：雷霆之怒（目标减益）", learnByName = true, color = { 0.36, 0.84, 0.98 }, design = "bolt", anim = "impact" },
    { key = "annihilator",   cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 16928 }, fallback = "护甲削弱", aliases = { "护甲削弱", "歼灭者", "Armor Shatter" }, source = "武器：歼灭者（目标减益）", learnByName = true, color = { 0.92, 0.68, 0.38 }, design = "wave", anim = "impact" },
    { key = "empyrean",      cat = "weapon", ids = { 21165 }, fallback = "苍穹急速",       item = 17112,                                         color = { 0.98, 0.56, 0.30 }, design = "wings",   anim = "flash" },
    { key = "untamed",       cat = "weapon", ids = { 23719 }, fallback = "狂野之怒",       item = 19334,                                         learnByName = true, color = { 0.94, 0.38, 0.42 }, design = "flames", anim = "pulse" },
    { key = "bonereaver",    cat = "weapon", ids = { 21153 }, fallback = "削骨之刃",       item = 17076,                                         learnByName = true, color = { 0.78, 0.84, 0.94 }, design = "shards", anim = "pulse" },
    { key = "eskhandar",     cat = "weapon", ids = { 22640 }, fallback = "艾斯卡达尔之怒", item = 18203,                                         learnByName = true, color = { 0.86, 0.52, 0.98 }, design = "talons", anim = "impact" },
    { key = "fiery_weapon",  cat = "weapon", instantProc = true, ids = { 13897 }, fallback = "灼热武器", aliases = { "灼热武器", "Fiery Weapon" }, source = "附魔：灼热武器（脱战战报）", learnByName = true, color = { 1.00, 0.42, 0.16 } },
    { key = "lifestealing",  cat = "weapon", instantProc = true, ids = { 20004 }, fallback = "生命偷取", aliases = { "生命偷取", "Lifestealing" }, source = "附魔：生命偷取（脱战战报）", learnByName = true, color = { 0.78, 0.44, 1.00 } },
    -- 关键团队减益（5 职业常用：术士诅咒 + 战士破甲）
    { key = "curse_elements",cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 1490, 11721, 11722 }, fallback = "元素诅咒", classes = { WARLOCK = true }, learnByName = true, color = { 0.74, 0.44, 1.00 }, design = "sigil", anim = "pulse" },
    { key = "curse_shadow",  cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 17862, 17937 }, fallback = "暗影诅咒", classes = { WARLOCK = true }, learnByName = true, color = { 0.62, 0.36, 0.96 }, design = "sigil", anim = "pulse" },
    { key = "curse_reckless",cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 704, 7658, 7659, 11717 }, fallback = "鲁莽诅咒", classes = { WARLOCK = true }, learnByName = true, color = { 0.94, 0.44, 0.36 }, design = "flames", anim = "pulse" },
    { key = "sunderarmor",   cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 7386, 7405, 8380, 11596, 11597 }, fallback = "破甲攻击", classes = { WARRIOR = true }, learnByName = true, color = { 0.92, 0.68, 0.34 }, design = "wave", anim = "impact" },
}

local entries = {}
local entryByKey = {}
local idIndex = {}
local nameIndex = {}
local officialMode = false
local officialProcs = {}       -- entry.key -> procKey（由 DaylightUI PR-2 AuraContainer 接管）
local registeredLegacyProcs = {}
local shownDaylightProcs = {}  -- 仅旧版兜底手动光效使用，与 officialProcs 严格隔离
local activeAuraSnapshot = {}
local scanSeenKeys = {}
local scanSeenFlareKeys = {}
local lastProcFloatAt = {}
local lastCombatSummaryAt = 0
local floatPool = { next = 0 }
local unlockHandle = nil
local settingHandle = nil

local function SpellName(id)
    local CS = _G.C_Spell
    if CS and CS.GetSpellName then
        local ok, n = pcall(CS.GetSpellName, id)
        if ok then return F.PlainString(n, nil) end
    elseif _G.GetSpellInfo then
        local ok, n = pcall(_G.GetSpellInfo, id)
        if ok then return F.PlainString(n, nil) end
    end
    return nil
end

local function SpellIcon(id)
    local CS = _G.C_Spell
    if CS and CS.GetSpellTexture then
        local ok, ic = pcall(CS.GetSpellTexture, id)
        if ok and not F.IsSecret(ic) and ic then return ic end
    end
    return nil
end

local function ClassOK(p)
    return not p.classes or p.classes[F.GetPlayerClass()] == true
end

local function IsTargetHostileAliveSafe()
    if type(_G.UnitExists) ~= "function" then return false end
    local okE, ex = pcall(_G.UnitExists, "target")
    if not (okE and not F.IsSecret(ex) and ex == true) then return false end
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "target")
        if okD and not F.IsSecret(dead) and dead == true then return false end
    end
    if _G.UnitCanAssist then
        local okA, canAssist = pcall(_G.UnitCanAssist, "player", "target", true, true)
        if okA and not F.IsSecret(canAssist) and canAssist == true then return false end
    elseif _G.UnitIsFriend then
        local okF, isFriend = pcall(_G.UnitIsFriend, "player", "target")
        if okF and not F.IsSecret(isFriend) and isFriend == true then return false end
    end
    return true
end

-- 通过公开 API 探测 DaylightUI 是否支持 PR-2 buffIds 官方通道（绝不触碰内部 ns）
local function SupportsOfficialProcBuffs()
    local db = mod:GetDB()
    if db.useOfficialProcs == false then return false end
    if not (F.me and type(F.me.AddProcAlert) == "function") then return false end
    local api = F.API()
    if api and type(api.IsModuleEnabled) == "function" then
        local okE, en = pcall(api.IsModuleEnabled, "Procs")
        if okE and en == false then return false end
    end
    -- PR-2..4 配套能力检查：AddCooldownPreset 与扩展 AddProcAlert 同批提供
    return type(F.me.AddCooldownPreset) == "function"
end

-- 若玩家在 DaylightUI_Procs 自身选项里已手动启用同名内置 GEAR 触发，则本模块主动让位防双显
local function IsBuiltinGearEnabledInDUI(key)
    if not DUI_BUILTIN_GEAR_KEYS[key] then return false end
    local api = F.API()
    if not (api and type(api.GetSetting) == "function") then return false end
    local ok, alerts = pcall(api.GetSetting, "Procs", "alerts")
    if ok and type(alerts) == "table" and type(alerts[key]) == "table" and alerts[key].enabled == true then
        return true
    end
    return false
end

----------------------------------------------------------------------
--  2D 学派色特效飘字（纯 AnimationGroup，零 OnUpdate）
----------------------------------------------------------------------
local function StopFloatPool()
    for i = 1, 6 do
        local slot = floatPool[i]
        if type(slot) == "table" then
            if slot.ag then pcall(slot.ag.Stop, slot.ag) end
            if slot.frame then pcall(slot.frame.Hide, slot.frame) end
        end
    end
end

local function PopProcFloatText(label, r, g, b, bypassToggle)
    if not mod._active then return false end
    if not bypassToggle and mod:GetDB().procTextEnabled == false then return false end
    if F.IsUnlocked() or not F.MotionOn() then return false end
    floatPool.next = (floatPool.next % 6) + 1
    local slot = floatPool[floatPool.next]
    if not slot then
        local f = CreateFrame("Frame", nil, _G.UIParent)
        f:SetSize(280, 26)
        f:SetFrameStrata("HIGH")
        f:SetFrameLevel(40)
        f:EnableMouse(false)
        local fs = F.CreateText(f, "head", "CENTER")
        fs:SetPoint("CENTER", f, "CENTER", 0, 0)
        local ag = f:CreateAnimationGroup()
        local mv = ag:CreateAnimation("Translation")
        mv:SetOrder(1); mv:SetDuration(1.30); mv:SetOffset(0, 40); mv:SetSmoothing("OUT")
        local fadeIn = ag:CreateAnimation("Alpha")
        fadeIn:SetOrder(1); fadeIn:SetDuration(0.14); fadeIn:SetFromAlpha(0); fadeIn:SetToAlpha(1)
        local fadeOut = ag:CreateAnimation("Alpha")
        fadeOut:SetOrder(1); fadeOut:SetStartDelay(0.70); fadeOut:SetDuration(0.60); fadeOut:SetFromAlpha(1); fadeOut:SetToAlpha(0)
        ag:SetScript("OnFinished", function() f:Hide() end)
        slot = { frame = f, text = fs, ag = ag }
        floatPool[floatPool.next] = slot
    end
    local anchorY = 128 + ((floatPool.next % 3) * 24)
    local anchorX = ((floatPool.next % 2 == 0) and 14 or -14)
    slot.frame:ClearAllPoints()
    slot.frame:SetPoint("CENTER", _G.UIParent, "CENTER", anchorX, anchorY)
    slot.text:SetTextColor(r or 1, g or 0.72, b or 0.28, 1)
    slot.text:SetText(tostring(label or ""))
    slot.ag:Stop()
    slot.frame:SetAlpha(1)
    slot.frame:Show()
    slot.ag:Play()
    return true
end
mod.PopProcFloatText = PopProcFloatText

local function TriggerFloat(entry, snapKey)
    if not (entry and entry.enabled) then return end
    local now = GetTime()
    local k = snapKey or entry.key
    if (now - (lastProcFloatAt[k] or 0)) < 1.2 then return end
    lastProcFloatAt[k] = now
    PopProcFloatText(entry.label, entry.r, entry.g, entry.b, false)
end

----------------------------------------------------------------------
--  脱战直伤附魔汇总（C_DamageMeter，如灼热武器/生命偷取本场总伤）
----------------------------------------------------------------------
local function ReportPostCombatInstantProcs()
    if not (mod._active and mod:GetDB().fieryCombatSummary ~= false) then return end
    local now = GetTime()
    if (now - lastCombatSummaryAt) < 1.0 then return end
    local DM = _G.C_DamageMeter
    local EnumDM = _G.Enum and _G.Enum.DamageMeterType
    local EnumSess = _G.Enum and _G.Enum.DamageMeterSessionType
    if not (DM and DM.GetCombatSessionSourceFromType and EnumDM and EnumSess and _G.UnitGUID) then return end
    local okG, guid = pcall(_G.UnitGUID, "player")
    if not (okG and not F.IsSecret(guid) and guid) then return end
    local okS, srcData = pcall(DM.GetCombatSessionSourceFromType, EnumSess.Current, EnumDM.DamageDone, guid)
    if not (okS and type(srcData) == "table" and not F.IsSecret(srcData) and type(srcData.combatSpells) == "table") then return end
    for _, sp in ipairs(srcData.combatSpells) do
        if type(sp) == "table" and not F.IsSecret(sp) then
            local sid = F.PlainNumber(sp.spellID, nil)
            local info = sid and INSTANT_DAMAGE_PROCS[sid] or nil
            if info then
                local total = F.PlainNumber(sp.totalAmount, nil)
                if total and total > 0 then
                    lastCombatSummaryAt = now
                    local col = info.color
                    local msg = string_format("%s · 本场总伤 %s", info.label, F.FormatShortNumber(total))
                    PopProcFloatText(msg, col[1], col[2], col[3], true)
                end
            end
        end
    end
end

----------------------------------------------------------------------
--  官方 PR-2 buffIds 通道管理 & 旧版兜底互斥桥接
----------------------------------------------------------------------
local function HideAllLegacyFlares()
    if not (F.me and type(F.me.HideProcAlert) == "function") then return end
    for procKey in pairs(shownDaylightProcs) do
        pcall(F.me.HideProcAlert, procKey)
        shownDaylightProcs[procKey] = nil
    end
end

local function DisableAllOfficialProcs()
    if F.me and type(F.me.HideProcAlert) == "function" then
        for _, pKey in pairs(officialProcs) do
            pcall(F.me.HideProcAlert, pKey)
        end
    end
    for k in pairs(officialProcs) do
        officialProcs[k] = nil
    end
    officialMode = false
end

local function RegisterOfficialEntry(e, targetAllowed)
    if not (e and not e.instantProc and e.idList and e.idList[1]) then return false end
    if not (F.me and type(F.me.AddProcAlert) == "function") then return false end
    local pKey = "wp_" .. e.key
    local wantOn = e.enabled and not IsBuiltinGearEnabledInDUI(e.key)
    if e.unit == "target" then
        wantOn = wantOn and (targetAllowed == true)
    end
    local ok, added = pcall(F.me.AddProcAlert, pKey, {
        name = e.label,
        design = (e.preset and e.preset.design) or "sun",
        anim = (e.preset and e.preset.anim) or "pulse",
        buffIds = e.idList,
        unit = e.unit or "player",
        filter = e.filter or (e.unit == "target" and "HARMFUL" or "HELPFUL"),
        sound = "none",
        enabled = wantOn,
    })
    if ok and added == true then
        officialProcs[e.key] = pKey
        return true
    end
    return false
end

-- 战斗安全：按目标阵营切换目标减益 AuraContainer 槽位（绝不误在友方目标上亮灯）
local function SyncOfficialTargetProcs()
    if not officialMode then return end
    if not (F.me and type(F.me.ShowProcAlert) == "function" and type(F.me.HideProcAlert) == "function") then return end
    local allow = IsTargetHostileAliveSafe()
    for _, e in ipairs(entries) do
        if e.unit == "target" and not e.instantProc then
            local pKey = officialProcs[e.key]
            if pKey then
                if allow and e.enabled and not IsBuiltinGearEnabledInDUI(e.key) then
                    pcall(F.me.ShowProcAlert, pKey)
                else
                    pcall(F.me.HideProcAlert, pKey)
                end
            end
        end
    end
end

local function SyncOfficialGearYield()
    if not officialMode then return end
    if not (F.me and type(F.me.ShowProcAlert) == "function" and type(F.me.HideProcAlert) == "function") then return end
    for _, e in ipairs(entries) do
        if DUI_BUILTIN_GEAR_KEYS[e.key] and officialProcs[e.key] then
            local pKey = officialProcs[e.key]
            if e.enabled and not IsBuiltinGearEnabledInDUI(e.key) then
                pcall(F.me.ShowProcAlert, pKey)
            else
                pcall(F.me.HideProcAlert, pKey)
            end
        end
    end
end

local function SetupTrackingBackend()
    HideAllLegacyFlares()
    if SupportsOfficialProcBuffs() then
        -- 优先使用 DaylightUI PR-2 官方 AuraContainer 通道，并彻底释放兜底容器（严格互斥、绝不双显）
        if WPC then WPC.Release() end
        local allowTarget = IsTargetHostileAliveSafe()
        local count = 0
        for _, e in ipairs(entries) do
            if not e.instantProc and e.idList and e.idList[1] then
                if RegisterOfficialEntry(e, allowTarget) then
                    count = count + 1
                end
            end
        end
        if count > 0 then
            officialMode = true
            return true
        end
        DisableAllOfficialProcs()
    else
        DisableAllOfficialProcs()
    end

    -- 仅在旧版 DaylightUI 不支持 buffIds 或 Procs 模块关闭时，降级至本地 AuraContainer 兜底
    if WPC and mod._active then
        WPC.BuildNow(entries, mod:GetDB())
        WPC.SetTargetActive(IsTargetHostileAliveSafe())
    end
    return false
end

local function EnsureLegacyProcRegistered(e)
    local pKey = "wp_" .. e.key
    if registeredLegacyProcs[pKey] then return pKey end
    if F.me and type(F.me.AddProcAlert) == "function" then
        local ok, added = pcall(F.me.AddProcAlert, pKey, {
            name = e.label,
            design = (e.preset and e.preset.design) or "sun",
            anim = (e.preset and e.preset.anim) or "pulse",
            sound = "none",
        })
        if ok and added == true then
            registeredLegacyProcs[pKey] = true
            return pKey
        end
    end
    return nil
end

local function BuildEntries()
    local db = mod:GetDB()
    for i = #entries, 1, -1 do entries[i] = nil end
    for k in pairs(entryByKey) do entryByKey[k] = nil end
    for k in pairs(idIndex) do idIndex[k] = nil end
    for k in pairs(nameIndex) do nameIndex[k] = nil end

    for _, p in ipairs(PRESETS) do
        if ClassOK(p) then
            local col = (type(db.colors[p.key]) == "table" and db.colors[p.key]) or p.color or { 0.98, 0.80, 0.34 }
            local e = {
                key = p.key,
                preset = p,
                cat = p.cat or "weapon",
                unit = p.unit or "player",
                filter = p.filter or "HELPFUL",
                instantProc = p.instantProc == true,
                enabled = db.presetOn[p.key] ~= false,
                ids = {},
                idList = {},
                r = col[1] or 0.98,
                g = col[2] or 0.80,
                b = col[3] or 0.34,
            }
            for _, id in ipairs(p.ids) do
                e.ids[id] = true
                e.idList[#e.idList + 1] = id
                if not idIndex[id] then idIndex[id] = e end
            end
            local learned = type(db.learned[p.key]) == "table" and db.learned[p.key] or nil
            if learned then
                for id in pairs(learned) do
                    if type(id) == "number" and not e.ids[id] then
                        e.ids[id] = true
                        e.idList[#e.idList + 1] = id
                        if not idIndex[id] then idIndex[id] = e end
                    end
                end
            end
            e.label = SpellName(p.ids[1]) or p.fallback
            e.icon = SpellIcon(p.ids[1]) or 134400
            if p.learnByName then
                if e.label and e.label ~= "" and not nameIndex[e.label] then nameIndex[e.label] = e end
                if p.fallback and p.fallback ~= "" and not nameIndex[p.fallback] then nameIndex[p.fallback] = e end
                if p.aliases then
                    for _, a in ipairs(p.aliases) do
                        if not nameIndex[a] then nameIndex[a] = e end
                    end
                end
            end
            entries[#entries + 1] = e
            entryByKey[e.key] = e
        end
    end
end

local function LearnSpellID(entry, sid)
    if not (entry and sid and not entry.ids[sid]) then return end
    entry.ids[sid] = true
    entry.idList[#entry.idList + 1] = sid
    idIndex[sid] = entry
    local db = mod:GetDB()
    db.learned[entry.key] = type(db.learned[entry.key]) == "table" and db.learned[entry.key] or {}
    db.learned[entry.key][sid] = true
    if not mod._active then return end
    if officialMode then
        RegisterOfficialEntry(entry, IsTargetHostileAliveSafe())
    elseif WPC then
        WPC.ScheduleBuild(entries, db)
    end
end

local legacyFlareInfo = { left = 0, dur = 0, stacks = 1 }

local function ScanUnitAuras(get, unit, filter, now, db, containerActive)
    for i = 1, 40 do
        local ok, a = pcall(get, unit, i, filter)
        if not ok or type(a) == "nil" then break end
        if type(a) == "table" and not F.IsSecret(a) then
            local sid = F.PlainNumber(a.spellId, nil)
            local name = F.PlainString(a.name, nil)
            local dur = F.PlainNumber(a.duration, nil)
            local exp = F.PlainNumber(a.expirationTime, nil)
            local e = (sid and idIndex[sid]) or (name and nameIndex[name]) or nil
            if e and e.enabled and (e.unit or "player") == unit and not e.instantProc then
                if sid and not e.ids[sid] then LearnSpellID(e, sid) end
                if dur and exp and dur > 0 and exp > now then
                    local snapKey = e.key .. ":" .. tostring(math_floor(exp + 0.5))
                    scanSeenKeys[snapKey] = true
                    if not activeAuraSnapshot[snapKey] then
                        TriggerFloat(e, snapKey)
                    end
                    -- 严格互斥：官方 PR-2 通道或兜底原生容器已接管时，绝不手动 ShowProcAlert
                    local handledByOfficial = officialMode and officialProcs[e.key] ~= nil
                    local handledByContainer = containerActive and WPC.HasEntry(e.key)
                    if not handledByOfficial and not handledByContainer and (not containerActive or db.useDaylightFlareOOC == true) then
                        local pKey = EnsureLegacyProcRegistered(e)
                        if pKey and F.me and type(F.me.ShowProcAlert) == "function" then
                            legacyFlareInfo.left = exp - now
                            legacyFlareInfo.dur = dur
                            legacyFlareInfo.stacks = F.PlainNumber(a.applications, 1) or 1
                            pcall(F.me.ShowProcAlert, pKey, legacyFlareInfo)
                            shownDaylightProcs[pKey] = true
                            scanSeenFlareKeys[pKey] = true
                        end
                    end
                end
            end
        end
    end
end

-- 脱战/光环可读扫描：
--   1) 识别新触发并按需弹出 2D 飘字 + 自动学习无限服新法术 ID
--   2) 仅在非官方通道且兜底容器未接管该条目（且非战斗）时，才走旧版手动 ShowProcAlert，绝不双显！
local function ScanReadableAuras()
    if not mod._active then return end
    if F.IsRestricted() or (InCombatLockdown and InCombatLockdown()) then
        if not officialMode then
            HideAllLegacyFlares()
        end
        return
    end
    local CU = _G.C_UnitAuras
    local get = CU and CU.GetAuraDataByIndex
    if type(get) ~= "function" then return end

    local now = GetTime()
    local db = mod:GetDB()
    local containerActive = (not officialMode) and WPC and WPC.IsActive()
    local seenKeys = scanSeenKeys
    local seenFlareKeys = scanSeenFlareKeys
    for k in pairs(seenKeys) do seenKeys[k] = nil end
    for k in pairs(seenFlareKeys) do seenFlareKeys[k] = nil end

    ScanUnitAuras(get, "player", "HELPFUL", now, db, containerActive)
    if IsTargetHostileAliveSafe() then
        ScanUnitAuras(get, "target", "HARMFUL", now, db, containerActive)
    end

    for k in pairs(activeAuraSnapshot) do
        if not seenKeys[k] then activeAuraSnapshot[k] = nil end
    end
    for k in pairs(seenKeys) do activeAuraSnapshot[k] = true end

    if not officialMode and F.me and type(F.me.HideProcAlert) == "function" then
        for pKey in pairs(shownDaylightProcs) do
            if not seenFlareKeys[pKey] then
                pcall(F.me.HideProcAlert, pKey)
                shownDaylightProcs[pKey] = nil
            end
        end
    end
end

function mod:RebuildContainer()
    BuildEntries()
    if mod._active then
        SetupTrackingBackend()
    end
end

function mod:GetStatus()
    local officialCount = 0
    for _ in pairs(officialProcs) do officialCount = officialCount + 1 end
    local rep = WPC and WPC.GetStopLossReport() or { supported = false, reason = "WeaponProcsContainer 未加载" }
    local containerActive = (not officialMode) and (WPC and WPC.IsActive() or false) or false
    return {
        entryCount = #entries,
        mode = officialMode and "official" or (containerActive and "container" or "fallback"),
        officialActive = officialMode,
        officialCount = officialCount,
        containerActive = containerActive,
        supported = officialMode or (rep.supported == true),
        stopLossReason = officialMode and nil or rep.reason,
        shownFlares = shownDaylightProcs,
    }
end

function mod:ScanNow()
    ScanReadableAuras()
end

function mod:OnEnable()
    BuildEntries()
    SetupTrackingBackend()

    self:RegisterUnitEvent("UNIT_AURA", "player", ScanReadableAuras)
    self:RegisterUnitEvent("UNIT_AURA", "target", ScanReadableAuras)
    self:RegisterEvent("PLAYER_TARGET_CHANGED", function()
        if officialMode then
            SyncOfficialTargetProcs()
        elseif WPC then
            WPC.SetTargetActive(IsTargetHostileAliveSafe())
        end
        ScanReadableAuras()
    end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        -- 仅清理旧版脱战手动光效；官方 PR-2 buffIds 通道由受信任 AuraContainer 战斗内全自动渲染
        if not officialMode then
            HideAllLegacyFlares()
        end
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        if C_Timer and C_Timer.After then
            C_Timer.After(0.35, function()
                if mod._active then
                    ReportPostCombatInstantProcs()
                    ScanReadableAuras()
                end
            end)
        else
            ReportPostCombatInstantProcs()
            ScanReadableAuras()
        end
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        if officialMode then
            SyncOfficialTargetProcs()
        elseif WPC then
            WPC.SetTargetActive(IsTargetHostileAliveSafe())
        end
        ScanReadableAuras()
    end)

    if F.me and type(F.me.On) == "function" then
        unlockHandle = F.me.On("UnlockChanged", function()
            if F.IsUnlocked() then StopFloatPool() end
        end)
        settingHandle = F.me.On("SettingChanged", function(scope)
            if scope == "Procs" and mod._active then
                SyncOfficialGearYield()
            end
        end)
    end
    ScanReadableAuras()
end

function mod:OnDisable()
    local api = F.API()
    if api and type(api.Off) == "function" then
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
        if settingHandle then pcall(api.Off, settingHandle); settingHandle = nil end
    end
    StopFloatPool()
    HideAllLegacyFlares()
    DisableAllOfficialProcs()
    if WPC then WPC.Release() end
end
