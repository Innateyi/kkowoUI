----------------------------------------------------------------------
--  kkowoUI — QoL/NameplateAndPerf.lua
--  合并两个场景化性能与减卡模块（无任何第三方内部钩子，纯官方 CVar）：
--    1) 主城 / 休整区智能隐藏友方玩家名、公会/头衔与友方 NPC 姓名板（支持 /kk friendly）
--    2) 场景稳帧（主城 / 团本自动降低天气与法术粒子、副本战斗静默公屏、低帧自动保护，支持 /kk perf）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local math_floor = math.floor
local C_Timer = C_Timer

local mod = F.RegisterModule("nameplateAndPerf", {
    title = "主城减卡与场景稳帧",
    desc = "主城自动隐藏友方玩家名/公会、团本与低帧自动精简特效、副本战斗静默综合/交易频道。",
    group = "qol",
    order = 55,
    defaults = {
        enabled = true,
        -- 友方姓名板减卡
        friendlyMode = "city_hide",     -- "city_hide" | "instance_only" | "always_hide" | "keep"
        hideGuildTitle = true,
        guildTitleAlways = false,
        hideCityNpcPlates = false,
        distantNpcMode = "keep",        -- "keep" | "quest_only" | "hide_all"
        savedFriendly = nil,
        savedGuild = nil,
        savedNpcPlates = nil,
        savedDistantNpc = nil,
        userFriendly = nil,
        -- 场景稳帧
        perfAutoTier = true,
        autoCityTier = true,
        autoRaidTier = true,
        quietInstanceChat = true,
        fpsGuard = true,
        fpsThreshold = 24,
        forceBoost = false,
        savedPerfCVars = nil,
    },
})

local FRIENDLY_NAME_CVARS = {
    "UnitNameFriendlyPlayerName",
    "nameplateShowFriendlyPlayers",
    "nameplateShowFriends",
}
local FRIENDLY_EXTRA_CVARS = {
    "UnitNamePlayerGuild",
    "UnitNamePlayerPVPTitle",
}
local FRIENDLY_NPC_PLATE_CVARS = {
    "nameplateShowFriendlyNPCs",
    "nameplateShowFriendlyNpcs",
}
local WATCHED_NP_CVARS = {
    UnitNameFriendlyPlayerName = true,
    nameplateShowFriendlyPlayers = true,
    nameplateShowFriends = true,
    nameplateShowFriendlyNPCs = true,
    nameplateShowFriendlyNpcs = true,
    UnitNamePlayerGuild = true,
    UnitNamePlayerPVPTitle = true,
}
local DISTANT_NPC_CVARS = {
    "UnitNameNPC",
    "UnitNameHostleNPC",
    "UnitNameInteractiveNPC",
    "UnitNameFriendlySpecialNPCName",
    "UnitNameNonCombatCreatureName",
}
local PERF_CVARS = {
    "weatherDensity",
    "spellClutter",
    "ffxDeath",
}
local CVAR_ALIAS_PARTNER = {
    nameplateShowFriendlyPlayers = "nameplateShowFriends",
    nameplateShowFriends         = "nameplateShowFriendlyPlayers",
    nameplateShowFriendlyNPCs    = "nameplateShowFriendlyNpcs",
    nameplateShowFriendlyNpcs    = "nameplateShowFriendlyNPCs",
}

local writingSelf = false
local selfWrites = {}
local manualOverrides = {}
local lastShouldHide = false
local chatFilterRegistered = false
local currentTier = "normal"
local fpsTicker = nil
local lowFpsStreak = 0
local fpsGuarded = false

local function SafeGetCVar(name)
    local CV = _G.C_CVar
    if CV and CV.GetCVar then
        local ok, v = pcall(CV.GetCVar, name)
        if ok then return F.PlainString(v, nil) end
    elseif _G.GetCVar then
        local ok, v = pcall(_G.GetCVar, name)
        if ok then return F.PlainString(v, nil) end
    end
    return nil
end

local function SafeSetCVar(name, value, allowWhenDisabled)
    local cur = SafeGetCVar(name)
    if cur == nil then return false end
    local want = tostring(value)
    if cur == want then return true end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_NPPerf_" .. tostring(name), function()
            if not allowWhenDisabled and not mod._active then return end
            SafeSetCVar(name, want, allowWhenDisabled)
        end)
        return false
    end
    writingSelf = true
    local now = _G.GetTime and _G.GetTime() or 0
    selfWrites[name] = { value = want, t = now }
    local partner = CVAR_ALIAS_PARTNER[name]
    if partner then selfWrites[partner] = { value = want, t = now } end
    local ok = false
    local CV = _G.C_CVar
    if CV and CV.SetCVar then
        ok = pcall(CV.SetCVar, name, want)
    elseif _G.SetCVar then
        ok = pcall(_G.SetCVar, name, want)
    end
    writingSelf = false
    return ok
end

local function IsInCombatInstance()
    if not _G.GetInstanceInfo then return false end
    local ok, _, rawType = pcall(_G.GetInstanceInfo)
    local iType = ok and F.PlainString(rawType, nil) or nil
    return iType == "party" or iType == "raid" or iType == "scenario" or iType == "arena" or iType == "pvp"
end

local function IsInCityOrRest()
    if IsInCombatInstance() then return false end
    if not _G.IsResting then return false end
    local ok, rest = pcall(_G.IsResting)
    return ok and (not F.IsSecret(rest)) and rest == true
end

local function SnapshotCVars(store, list)
    local snap = type(store) == "table" and store or {}
    for _, name in ipairs(list) do
        if snap[name] == nil then
            local cur = SafeGetCVar(name)
            if cur ~= nil then snap[name] = cur end
        end
    end
    return snap
end

local function RestoreCVars(store)
    if type(store) ~= "table" then return end
    for name, orig in pairs(store) do
        if orig ~= nil then SafeSetCVar(name, orig, true) end
    end
end

local function AliasesFor(cvar)
    if cvar == "nameplateShowFriends" or cvar == "nameplateShowFriendlyPlayers" then
        return { "nameplateShowFriends", "nameplateShowFriendlyPlayers" }
    end
    if cvar == "nameplateShowFriendlyNPCs" or cvar == "nameplateShowFriendlyNpcs" then
        return { "nameplateShowFriendlyNPCs", "nameplateShowFriendlyNpcs" }
    end
    return { cvar }
end

local function ClearManualOverrides()
    for k in pairs(manualOverrides) do manualOverrides[k] = nil end
end

local function RememberFriendlyChoice(db, cvar, value)
    if value == nil then return end
    if type(db.userFriendly) ~= "table" then db.userFriendly = {} end
    for _, k in ipairs(AliasesFor(cvar)) do
        db.userFriendly[k] = value
        if type(db.savedFriendly) == "table" and db.savedFriendly[k] ~= nil then db.savedFriendly[k] = value end
        if type(db.savedGuild) == "table" and db.savedGuild[k] ~= nil then db.savedGuild[k] = value end
        if type(db.savedNpcPlates) == "table" and db.savedNpcPlates[k] ~= nil then db.savedNpcPlates[k] = value end
    end
end

local function IsFriendlyChoiceCVar(cvar)
    for _, name in ipairs(FRIENDLY_NAME_CVARS) do if name == cvar then return true end end
    for _, name in ipairs(FRIENDLY_EXTRA_CVARS) do if name == cvar then return true end end
    return false
end

----------------------------------------------------------------------
--  1. 友方姓名板与远处 NPC 名称策略
----------------------------------------------------------------------
local function ApplyFriendlyPolicy(db)
    local mode = db.friendlyMode or "city_hide"
    local shouldHide = false
    if mode == "always_hide" then
        shouldHide = true
    elseif mode == "city_hide" then
        shouldHide = IsInCityOrRest()
    elseif mode == "instance_only" then
        shouldHide = not IsInCombatInstance()
    end

    if lastShouldHide and not shouldHide then ClearManualOverrides() end
    lastShouldHide = shouldHide

    local alwaysGuild = db.hideGuildTitle ~= false and db.guildTitleAlways == true
    if alwaysGuild then
        db.savedGuild = SnapshotCVars(db.savedGuild, FRIENDLY_EXTRA_CVARS)
        for _, name in ipairs(FRIENDLY_EXTRA_CVARS) do
            if not manualOverrides[name] then SafeSetCVar(name, "0") end
        end
    elseif db.savedGuild then
        RestoreCVars(db.savedGuild)
        db.savedGuild = nil
    end

    if type(db.userFriendly) ~= "table" then db.userFriendly = {} end
    local function ManualWantsOn(name)
        return manualOverrides[name] or db.userFriendly[name] == "1"
    end
    local function ApplyRemembered(name)
        local want = db.userFriendly[name]
        if want == nil and type(db.savedFriendly) == "table" then want = db.savedFriendly[name] end
        if want ~= nil and not manualOverrides[name] then SafeSetCVar(name, want) end
    end

    if shouldHide then
        db.savedFriendly = SnapshotCVars(db.savedFriendly, FRIENDLY_NAME_CVARS)
        if db.hideGuildTitle ~= false and not alwaysGuild then
            db.savedFriendly = SnapshotCVars(db.savedFriendly, FRIENDLY_EXTRA_CVARS)
        end
        for _, name in ipairs(FRIENDLY_NAME_CVARS) do
            SafeSetCVar(name, ManualWantsOn(name) and "1" or "0")
        end
        if db.hideGuildTitle ~= false then
            for _, name in ipairs(FRIENDLY_EXTRA_CVARS) do
                SafeSetCVar(name, ManualWantsOn(name) and "1" or "0")
            end
        end
    else
        for _, name in ipairs(FRIENDLY_NAME_CVARS) do ApplyRemembered(name) end
        for _, name in ipairs(FRIENDLY_EXTRA_CVARS) do ApplyRemembered(name) end
        db.savedFriendly = nil
    end

    local hideNpcPlates = (db.hideCityNpcPlates == true) and IsInCityOrRest()
    if hideNpcPlates then
        db.savedNpcPlates = SnapshotCVars(db.savedNpcPlates, FRIENDLY_NPC_PLATE_CVARS)
        for _, name in ipairs(FRIENDLY_NPC_PLATE_CVARS) do
            if not manualOverrides[name] then SafeSetCVar(name, "0") end
        end
    elseif db.savedNpcPlates then
        RestoreCVars(db.savedNpcPlates)
        db.savedNpcPlates = nil
    end
end

local function ApplyDistantNpcPolicy(db)
    local mode = db.distantNpcMode or "keep"
    if mode == "keep" then
        if db.savedDistantNpc then
            RestoreCVars(db.savedDistantNpc)
            db.savedDistantNpc = nil
        end
        return
    end
    db.savedDistantNpc = SnapshotCVars(db.savedDistantNpc, DISTANT_NPC_CVARS)
    SafeSetCVar("UnitNameNPC", "0")
    SafeSetCVar("UnitNameHostleNPC", "0")
    SafeSetCVar("UnitNameInteractiveNPC", "0")
    SafeSetCVar("UnitNameNonCombatCreatureName", "0")
    SafeSetCVar("UnitNameFriendlySpecialNPCName", mode == "quest_only" and "1" or "0")
end

----------------------------------------------------------------------
--  2. 场景稳帧与副本战斗安静模式
----------------------------------------------------------------------
local function DetectTier(db)
    if db.perfAutoTier == false then return "normal" end
    if db.forceBoost then return "raid" end
    local iType = "none"
    if _G.GetInstanceInfo then
        local ok, _, rawT = pcall(_G.GetInstanceInfo)
        local t = ok and F.PlainString(rawT, nil) or nil
        if t then iType = t end
    end
    local members = (_G.GetNumGroupMembers and F.PlainNumber(_G.GetNumGroupMembers(), 0)) or 0
    if db.autoRaidTier ~= false and (iType == "raid" or members >= 15) then
        return "raid"
    end
    if db.autoCityTier ~= false and IsInCityOrRest() then
        return "city"
    end
    return "normal"
end

local function ApplyPerfTier(db)
    local tier = DetectTier(db)
    if tier == "normal" then
        if fpsGuarded and db.fpsGuard ~= false then return end
        fpsGuarded = false
        if db.savedPerfCVars then
            RestoreCVars(db.savedPerfCVars)
            db.savedPerfCVars = nil
        end
        currentTier = "normal"
        return
    end
    fpsGuarded = false
    db.savedPerfCVars = SnapshotCVars(db.savedPerfCVars, PERF_CVARS)
    if tier == "raid" then
        SafeSetCVar("weatherDensity", "0")
        SafeSetCVar("spellClutter", "100")
        SafeSetCVar("ffxDeath", "0")
    elseif tier == "city" then
        SafeSetCVar("weatherDensity", "1")
        SafeSetCVar("spellClutter", "80")
        if db.savedPerfCVars and db.savedPerfCVars.ffxDeath ~= nil then
            SafeSetCVar("ffxDeath", db.savedPerfCVars.ffxDeath)
        end
    end
    currentTier = tier
end

local function ApplyAll()
    if not mod._active then return end
    F.RunOutOfCombat("kkowoUI_NameplateAndPerf", function()
        if not mod._active then return end
        local db = mod:GetDB()
        ApplyFriendlyPolicy(db)
        ApplyDistantNpcPolicy(db)
        ApplyPerfTier(db)
    end)
end

local function RestoreAll()
    F.RunOutOfCombat("kkowoUI_NameplateAndPerf", function()
        local db = mod:GetDB()
        if db.savedFriendly then RestoreCVars(db.savedFriendly); db.savedFriendly = nil end
        if db.savedNpcPlates then RestoreCVars(db.savedNpcPlates); db.savedNpcPlates = nil end
        if db.savedGuild then RestoreCVars(db.savedGuild); db.savedGuild = nil end
        if db.savedDistantNpc then RestoreCVars(db.savedDistantNpc); db.savedDistantNpc = nil end
        if db.savedPerfCVars then RestoreCVars(db.savedPerfCVars); db.savedPerfCVars = nil end
    end)
end

local function InstanceChatFilter(_, _, _, _, _, _, _, _, zoneChanID, _, chanBaseName)
    if not (_G.InCombatLockdown and _G.InCombatLockdown()) then return false end
    if not (mod._active and mod:GetDB().quietInstanceChat ~= false) then return false end
    if not IsInCombatInstance() then return false end
    local zid = F.PlainNumber(zoneChanID, 0)
    if zid == 1 or zid == 2 then return true end
    local base = F.PlainString(chanBaseName, nil)
    if base and (base:find("综合", 1, true) or base:find("交易", 1, true)
        or base:find("General", 1, true) or base:find("Trade", 1, true)) then
        return true
    end
    return false
end

local MODE_ORDER = { "city_hide", "always_hide", "instance_only", "keep" }
local MODE_LABELS = {
    city_hide     = "主城/休整区自动隐藏",
    always_hide   = "全局隐藏友方名字",
    instance_only = "仅副本内显示（主城+野外隐藏）",
    keep          = "不干预（交由游戏默认）",
}

function mod:CycleFriendlyMode(explicitMode)
    local db = self:GetDB()
    local alias = {
        city = "city_hide",
        off = "always_hide",
        hide = "always_hide",
        dungeon = "instance_only",
        instance = "instance_only",
        on = "keep",
        keep = "keep",
    }
    local target = explicitMode and (alias[explicitMode] or (MODE_LABELS[explicitMode] and explicitMode)) or nil
    if not target then
        local cur = db.friendlyMode or "city_hide"
        local idx = 1
        for i, m in ipairs(MODE_ORDER) do
            if m == cur then idx = i; break end
        end
        target = MODE_ORDER[(idx % #MODE_ORDER) + 1]
    end
    db.friendlyMode = target
    db.userFriendly = nil
    ClearManualOverrides()
    ApplyAll()
    F.Print("友方玩家名字策略已切换为：|cff5fd3a6" .. (MODE_LABELS[target] or target) .. "|r")
end

function mod:ToggleForceBoost()
    local db = self:GetDB()
    db.forceBoost = not (db.forceBoost == true)
    fpsGuarded = false
    ApplyAll()
    F.Print("强力稳帧预设已" .. (db.forceBoost and "|cff5fd3a6开启|r（团本级精简特效）" or "|cff888888恢复自动|r") .. "。")
end

function mod:OnEnable()
    local addFilter = (_G.ChatFrameUtil and _G.ChatFrameUtil.AddMessageEventFilter) or _G.ChatFrame_AddMessageEventFilter
    if not chatFilterRegistered and addFilter then
        chatFilterRegistered = true
        pcall(addFilter, "CHAT_MSG_CHANNEL", InstanceChatFilter)
    end

    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        lowFpsStreak = 0
        fpsGuarded = false
        ApplyAll()
        C_Timer.After(1.0, function() if mod._active then ApplyAll() end end)
    end)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", function()
        lowFpsStreak = 0
        fpsGuarded = false
        ApplyAll()
    end)
    self:RegisterEvent("PLAYER_UPDATE_RESTING", ApplyAll)
    self:RegisterEvent("GROUP_ROSTER_UPDATE", F.Debounce(0.5, ApplyAll))
    self:RegisterEvent("PLAYER_REGEN_ENABLED", ApplyAll)
    self:RegisterEvent("CVAR_UPDATE", function(_, _, cvar, val)
        if not WATCHED_NP_CVARS[cvar] then return end
        local written = F.PlainString(val, nil) or SafeGetCVar(cvar)
        local pendingSelf = selfWrites[cvar]
        selfWrites[cvar] = nil
        if writingSelf then return end
        if pendingSelf and written == pendingSelf.value
            and ((_G.GetTime and _G.GetTime() or 0) - pendingSelf.t) < 2 then
            return
        end
        local db = mod:GetDB()
        if IsFriendlyChoiceCVar(cvar) and written ~= nil then
            RememberFriendlyChoice(db, cvar, written)
            for _, k in ipairs(AliasesFor(cvar)) do
                manualOverrides[k] = (written == "1") or nil
            end
        end
    end)

    if fpsTicker then fpsTicker:Cancel() end
    if C_Timer and C_Timer.NewTicker then
        fpsTicker = C_Timer.NewTicker(5, function()
            if not (mod._active and mod:GetDB().perfAutoTier ~= false and mod:GetDB().fpsGuard ~= false) then return end
            if F.IsUnlocked() or (_G.InCombatLockdown and _G.InCombatLockdown()) or currentTier == "raid" then return end
            local fps = math_floor((_G.GetFramerate and _G.GetFramerate() or 60) + 0.5)
            local thr = mod:GetDB().fpsThreshold or 24
            if fps > 5 and fps < thr then
                lowFpsStreak = lowFpsStreak + 1
                if lowFpsStreak >= 2 and not fpsGuarded then
                    lowFpsStreak = 0
                    fpsGuarded = true
                    local db = mod:GetDB()
                    db.savedPerfCVars = SnapshotCVars(db.savedPerfCVars, PERF_CVARS)
                    SafeSetCVar("weatherDensity", "0")
                    SafeSetCVar("spellClutter", "100")
                    F.PrintOnce("perf_fps_guard", "|cff5fd3a6已触发低帧保护|r：临时调低部分特效，离开拥挤区自动恢复。")
                end
            else
                lowFpsStreak = 0
                if fpsGuarded and fps >= thr + 12 then
                    fpsGuarded = false
                    ApplyAll()
                end
            end
        end)
    end

    ApplyAll()
end

function mod:OnDisable()
    if fpsTicker then fpsTicker:Cancel(); fpsTicker = nil end
    local remFilter = (_G.ChatFrameUtil and _G.ChatFrameUtil.RemoveMessageEventFilter) or _G.ChatFrame_RemoveMessageEventFilter
    if chatFilterRegistered and remFilter then
        pcall(remFilter, "CHAT_MSG_CHANNEL", InstanceChatFilter)
        chatFilterRegistered = false
    end
    ClearManualOverrides()
    lastShouldHide = false
    fpsGuarded = false
    currentTier = "normal"
    RestoreAll()
end
