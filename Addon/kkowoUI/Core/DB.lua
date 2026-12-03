----------------------------------------------------------------------
--  kkowoUI — Core/DB.lua
--  账号级 / 角色级存档管理与 Schema v5 迁移（清洗旧版废弃键，恢复退役 CVar，保留有效偏好）
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local type, pairs, ipairs, tonumber, tostring, pcall = type, pairs, ipairs, tonumber, tostring, pcall

local DB = {}
F.DB = DB

local ACCOUNT_DEFAULTS = {
    version = 5,
    modules = {},
    positions = {},
}

local CHAR_DEFAULTS = {
    xpSession = {
        gainedXP = 0,
        startTime = 0,
        lastXP = 0,
        maxXP = 0,
    },
    modules = {},
}

local moduleDefaults = {}
local charModuleDefaults = {}

function DB.RegisterDefaults(key, defaults)
    moduleDefaults[key] = defaults or {}
    if type(F.db) == "table" then
        if type(F.db.modules) ~= "table" then F.db.modules = {} end
        F.db.modules[key] = F.MergeDefaults(F.db.modules[key], moduleDefaults[key])
    end
end

function DB.GetModule(key)
    if not F.db then DB.Init() end
    if type(F.db.modules) ~= "table" then F.db.modules = {} end
    if type(F.db.modules[key]) ~= "table" then
        F.db.modules[key] = F.DeepCopy(moduleDefaults[key] or {})
    end
    return F.db.modules[key]
end

function DB.GetCharModule(key, defaults)
    if not F.charDB then DB.Init() end
    if defaults then
        charModuleDefaults[key] = defaults
    end
    if type(F.charDB.modules) ~= "table" then
        F.charDB.modules = {}
    end
    if type(F.charDB.modules[key]) ~= "table" then
        F.charDB.modules[key] = F.DeepCopy(charModuleDefaults[key] or {})
    elseif defaults then
        F.charDB.modules[key] = F.MergeDefaults(F.charDB.modules[key], defaults)
    end
    return F.charDB.modules[key]
end

function DB.ResetModule(key, keepKeys)
    if not F.db then DB.Init() end
    if type(F.db.modules) ~= "table" then F.db.modules = {} end
    local old = F.db.modules[key]
    local defs = moduleDefaults[key]
    if not defs then
        local m = F.Modules and F.Modules.Get and F.Modules.Get(key)
        defs = m and m.defaults or {}
    end
    local fresh = F.DeepCopy(defs)
    if fresh.enabled == nil then
        fresh.enabled = true
    end
    if type(old) == "table" and type(keepKeys) == "table" then
        for i = 1, #keepKeys do
            local kk = keepKeys[i]
            if old[kk] ~= nil then
                fresh[kk] = old[kk]
            end
        end
    end
    F.db.modules[key] = fresh
    return fresh
end

local VALID_ANCHOR_POINTS = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true,
    LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}

local function IsFiniteNum(v)
    return type(v) == "number" and v == v and v > -1e6 and v < 1e6
end

function DB.GetPosition(key)
    if not F.db then DB.Init() end
    return F.db.positions[key]
end

function DB.SavePosition(key, point, relPoint, x, y)
    if not F.db then DB.Init() end
    local pt = F.PlainString(point, nil)
    local rpt = F.PlainString(relPoint, nil)
    local nx = F.PlainNumber(x, nil)
    local ny = F.PlainNumber(y, nil)
    if not (pt and VALID_ANCHOR_POINTS[pt]) then return end
    if not (IsFiniteNum(nx) and IsFiniteNum(ny)) then return end
    local finalRel = (rpt and VALID_ANCHOR_POINTS[rpt]) and rpt or pt
    F.db.positions[key] = {
        point = pt,
        relPoint = finalRel,
        x = nx,
        y = ny,
    }
end

function DB.ClearPosition(key)
    if F.db and F.db.positions then
        F.db.positions[key] = nil
    end
end

local function SanitizePositions()
    if type(F.db) ~= "table" or type(F.db.positions) ~= "table" then return end
    for k, pos in pairs(F.db.positions) do
        local pt = type(pos) == "table" and F.PlainString(pos.point, nil) or nil
        local rpt = type(pos) == "table" and pos.relPoint ~= nil and F.PlainString(pos.relPoint, nil) or nil
        local nx = type(pos) == "table" and F.PlainNumber(pos.x, nil) or nil
        local ny = type(pos) == "table" and F.PlainNumber(pos.y, nil) or nil
        local bad = type(pos) ~= "table"
            or not (pt and VALID_ANCHOR_POINTS[pt])
            or not (IsFiniteNum(nx) and IsFiniteNum(ny))
            or (pos.relPoint ~= nil and not (rpt and VALID_ANCHOR_POINTS[rpt]))
        if bad then
            F.db.positions[k] = nil
        end
    end
end

-- v2.0.0 退役模块键名清单（Schema v3 升级时先迁移有用偏好再清理）
local RETIRED_MODULE_KEYS = {
    "coreHUD",
    "castbarMotion",
    "swingTimerMotion",
    "actionBarMotion",
    "nameplateMotion",
    "auraBarSkin",
    "chatBar",
    "chatBubbles",
    "questBar",
    "questXP",
    "questAuto",
    "euiRuntimeFixes",
    "damageMeterSkin",
    "modernChrome",
    "immersiveHUD",
    "systemBar",
    "xpBar",
    "lootToast",
    "tooltipStyle",
    "buffReminder",
    "durability",
    "gearList",
    "extraFrameMover",
    "combatAlert",
    "motionFX",
    "auctionSkin",
    "companionSkin",
    "bagUtility",
    "socialTools",
    "zoneLabels",
    "waypointAutoTrack",
    "nameplateSmart",
    "perfAutoTier",
}

local MIGRATIONS = {
    [2] = function(db)
        -- 历史 v1 -> v2 占位（v3 会统一清洗旧模块键）
        if type(db.modules) ~= "table" then db.modules = {} end
    end,
    [3] = function(db)
        if type(db.modules) ~= "table" then db.modules = {} end
        local m = db.modules
        -- 1) 从旧 chatBar 保留频道条有效偏好（密语提示音由 DaylightUI_Chat 原生接管，不再迁移 whisperSound）
        if type(m.chatBar) == "table" then
            local cb = DB.GetModule("channelBar")
            if type(m.chatBar.worldChannelName) == "string" and m.chatBar.worldChannelName ~= "" then
                cb.worldChannelName = m.chatBar.worldChannelName
            end
            if m.chatBar.keywordAlert ~= nil then cb.keywordAlert = m.chatBar.keywordAlert == true end
            if type(m.chatBar.keywords) == "string" then cb.keywords = m.chatBar.keywords end
            if m.chatBar.loginQuiet ~= nil then cb.loginQuiet = m.chatBar.loginQuiet == true end
        end
        -- 2) 从旧 questAuto 保留自动选最贵奖励偏好
        if type(m.questAuto) == "table" and m.questAuto.pickBestReward ~= nil then
            local ms = DB.GetModule("macroAndSocial")
            ms.autoPickBestReward = m.questAuto.pickBestReward == true
        end
        -- 3) 从旧 nameplateSmart / perfAutoTier 保留偏好
        if type(m.nameplateSmart) == "table" then
            local np = DB.GetModule("nameplateAndPerf")
            if type(m.nameplateSmart.friendlyMode) == "string" then
                np.friendlyMode = m.nameplateSmart.friendlyMode
            end
        end
        if type(m.perfAutoTier) == "table" then
            local np = DB.GetModule("nameplateAndPerf")
            if m.perfAutoTier.enabled ~= nil then np.perfAutoTier = m.perfAutoTier.enabled == true end
        end
        -- 4) 从旧 modernChrome 保留音频偏好（伤害字体已改由 DaylightUI 原生接管）
        if type(m.modernChrome) == "table" then
            local pa = DB.GetModule("polishAndAudio")
            if m.modernChrome.muteHitGroan ~= nil then pa.muteHitGroan = m.modernChrome.muteHitGroan == true end
            if m.modernChrome.muteBowPull ~= nil then pa.muteBowPull = m.modernChrome.muteBowPull == true end
        end
        -- 4.5) 从旧 cdPresets 仅保留 enabled，清理废弃字段
        if type(m.cdPresets) == "table" then
            m.cdPresets.v1SmoothCooldownsSeeded = nil
        end
        -- 5) 清理旧版残留主题表与退役模块配置键
        db.theme = nil
        db.migratedFromHaaland = nil
        db.cdmReplacesArc = nil
        db.autoDisableDeadAddons = nil
        for _, rk in ipairs(RETIRED_MODULE_KEYS) do
            m[rk] = nil
        end
    end,
    [4] = function(db)
        if type(db.modules) ~= "table" then db.modules = {} end
        local m = db.modules

        -- 1) 一次性恢复已退役 nodeReminder 接管的软交互与拾取闪光 CVar
        if type(m.nodeReminder) == "table" then
            local nr = m.nodeReminder
            local savedCVars = type(nr.savedCVars) == "table" and F.DeepCopy(nr.savedCVars) or nil
            local savedSparkle = nr.savedSparkleCVar
            if savedCVars ~= nil or savedSparkle ~= nil then
                F.RunOutOfCombat("kkowoUI_DBv4_RestoreNodeReminderCVars", function()
                    local setCV = (_G.C_CVar and type(_G.C_CVar.SetCVar) == "function" and _G.C_CVar.SetCVar)
                        or (type(_G.SetCVar) == "function" and _G.SetCVar)
                    if type(setCV) ~= "function" then return end
                    if type(savedCVars) == "table" then
                        for cvarName, origVal in pairs(savedCVars) do
                            if type(cvarName) == "string" and origVal ~= nil then
                                pcall(setCV, cvarName, tostring(origVal))
                            end
                        end
                    end
                    if savedSparkle ~= nil then
                        pcall(setCV, "outlineModeShowLootEffectWhenDisabled", tostring(savedSparkle))
                    end
                end)
            end
        end

        -- 2) 清理 v4 退役模块键（已下线 Polestar 集成 / 采集提醒 / 猎人喂食）
        m["polestarSkin"] = nil -- kk-allow-migration: DB v4 retired module cleanup
        m["polestarNav"] = nil -- kk-allow-migration: DB v4 retired module cleanup
        m.nodeReminder = nil
        m.hunterPetFeed = nil

        -- 3) 清理各保留模块内已废弃子键
        if type(m.polishAndAudio) == "table" then
            local toDrop = {}
            for k in pairs(m.polishAndAudio) do
                if type(k) == "string" and k:sub(1, 10) == "damageFont" then
                    toDrop[#toDrop + 1] = k
                end
            end
            for _, k in ipairs(toDrop) do
                m.polishAndAudio[k] = nil
            end
        end
        if type(m.thirdPartySkins) == "table" then
            m.thirdPartySkins.skinForeverFishing = nil
            m.thirdPartySkins.skinOpenMap = nil
        end
        if type(m.waypointBridge) == "table" then
            m.waypointBridge["syncPinToPolestar"] = nil -- kk-allow-migration: DB v4 retired key cleanup
            m.waypointBridge["syncPolestarBeam"] = nil -- kk-allow-migration: DB v4 retired key cleanup
            m.waypointBridge["dedupPolestarPin"] = nil -- kk-allow-migration: DB v4 retired key cleanup
        end
        if type(m.patchAndGuard) == "table" then
            if m.patchAndGuard.fishingOverride == nil and m.patchAndGuard.foreverFishingOverride ~= nil then
                m.patchAndGuard.fishingOverride = m.patchAndGuard.foreverFishingOverride == true
            end
            m.patchAndGuard.foreverFishingOverride = nil
        end
        if type(db.positions) == "table" then
            db.positions.HunterPetFeed = nil
        end

        -- 4) 将 MarkBar 默认切换为目标头像圆环模式（"ring"）
        local mb = DB.GetModule("markBar")
        mb.mode = "ring"
    end,
    [5] = function(db)
        if type(db.modules) ~= "table" then db.modules = {} end
        local m = db.modules
        -- 1) 清理 v5 退役导航/插旗/航线模块键（已交由 Polestar 0.4.4.2 + OpenMap 接管）
        m.waypointBridge = nil
        m.groundPin = nil
        m.transportGuide = nil
        -- 2) 清理 MacroAndSocial 已移除的任务自动选赏子键
        if type(m.macroAndSocial) == "table" then
            m.macroAndSocial.autoPickBestReward = nil
        end
        -- 3) 清理 GroundPin / TransportGuide 遗留诊断与坐标键
        db._navprobe = nil
        if type(db.positions) == "table" then
            db.positions.TransportBanner = nil
        end
    end,
}

DB.MIGRATIONS = MIGRATIONS
DB.SCHEMA_VERSION = 5

function DB.RunMigrations()
    if not F.db then DB.Init() end
    local db = F.db
    local v = tonumber(db.version) or 1
    while v < DB.SCHEMA_VERSION do
        local nextV = v + 1
        local fn = MIGRATIONS[nextV]
        if fn then
            local ok, err = pcall(fn, db)
            if not ok then
                F.Print("|cffff5555存档迁移 v" .. tostring(nextV) .. " 失败：|r" .. tostring(err))
                return
            end
        end
        v = nextV
        db.version = v
    end
end

function DB.Init()
    if _G.kkowoUIDB == nil and type(_G.KkowoUIDB) == "table" then _G.kkowoUIDB = _G.KkowoUIDB end
    if _G.kkowoUICharDB == nil and type(_G.KkowoUICharDB) == "table" then _G.kkowoUICharDB = _G.KkowoUICharDB end
    _G.KkowoUIDB, _G.KkowoUICharDB = nil, nil

    local rawVer = type(_G.kkowoUIDB) == "table" and tonumber(_G.kkowoUIDB.version) or nil
    local isExisting = type(_G.kkowoUIDB) == "table" and (_G.kkowoUIDB.modules ~= nil or rawVer ~= nil)
    _G.kkowoUIDB = F.MergeDefaults(_G.kkowoUIDB, ACCOUNT_DEFAULTS)
    if isExisting and rawVer == nil then
        _G.kkowoUIDB.version = 1
    elseif rawVer ~= nil then
        _G.kkowoUIDB.version = rawVer
    end
    _G.kkowoUICharDB = F.MergeDefaults(_G.kkowoUICharDB, CHAR_DEFAULTS)
    F.db = _G.kkowoUIDB
    F.charDB = _G.kkowoUICharDB
    if type(F.db.modules) ~= "table" then F.db.modules = {} end
    if type(F.db.positions) ~= "table" then F.db.positions = {} end
    for k, defs in pairs(moduleDefaults) do
        F.db.modules[k] = F.MergeDefaults(F.db.modules[k], defs)
    end
    SanitizePositions()
end
