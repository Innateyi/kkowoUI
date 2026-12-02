----------------------------------------------------------------------
--  kkowoUI — Core/DB.lua
--  账号级 / 角色级存档管理 + 首次启动自动继承旧哈兰德关键偏好
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local type, pairs = type, pairs

local DB = {}
F.DB = DB

local ACCOUNT_DEFAULTS = {
    version = 1,
    migratedFromHaaland = false,
    autoDisableDeadAddons = true,
    cdmReplacesArc = nil,
    modules = {},
    positions = {},
    theme = {
        accentMode = "class",      -- "class" = 职业主题色（默认）, "eui" = 跟随 EllesmereUI 主色
        combatFadeAlpha = 0.18,
    },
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
    if F.db then
        F.db.modules[key] = F.MergeDefaults(F.db.modules[key], moduleDefaults[key])
    end
end

function DB.GetModule(key)
    if not F.db then
        DB.Init()
    end
    if not F.db.modules[key] then
        F.db.modules[key] = F.DeepCopy(moduleDefaults[key] or {})
    end
    return F.db.modules[key]
end

function DB.GetCharModule(key, defaults)
    if not F.charDB then
        DB.Init()
    end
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

function DB.GetTheme()
    if not F.db then
        DB.Init()
    end
    if type(F.db.theme) ~= "table" then
        F.db.theme = F.DeepCopy(ACCOUNT_DEFAULTS.theme)
    end
    return F.db.theme
end

function DB.ResetModule(key, keepKeys)
    if not F.db then
        DB.Init()
    end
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

function DB.GetPosition(key)
    if not F.db then
        DB.Init()
    end
    return F.db.positions[key]
end

local VALID_ANCHOR_POINTS = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true,
    LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}

local function IsFiniteNum(v)
    return type(v) == "number" and v == v and v > -1e6 and v < 1e6
end

function DB.SavePosition(key, point, relPoint, x, y)
    if not F.db then
        DB.Init()
    end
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

function DB.ClearPosition(key)
    if F.db and F.db.positions then
        F.db.positions[key] = nil
    end
end

-- 首次登录如果存在旧哈兰德存档，安全导入关键设置（不改写旧存档）
local function ImportLegacyIfPresent()
    if F.db.migratedFromHaaland then
        return
    end
    local old = _G.EllesmereUIPlusAccountDB
    if type(old) ~= "table" then
        F.db.migratedFromHaaland = true
        return
    end

    local gp = type(old.gameplay) == "table" and old.gameplay or {}

    -- 1. 自动任务
    if type(gp.automation) == "table" then
        local q = DB.GetModule("questAuto")
        if gp.automation.autoAcceptQuestEnabled ~= nil then
            q.autoAccept = gp.automation.autoAcceptQuestEnabled == true
        end
        if gp.automation.autoTurnInQuestEnabled ~= nil then
            q.autoTurnIn = gp.automation.autoTurnInQuestEnabled == true
        end
        if gp.automation.autoQuestSkipTrivial ~= nil then
            q.skipTrivial = gp.automation.autoQuestSkipTrivial ~= false
        end
        if gp.automation.autoQuestPickBestReward ~= nil then
            q.pickBestReward = gp.automation.autoQuestPickBestReward == true
        end
    end

    -- 2. 技能音效
    if type(gp.spellSounds) == "table" then
        local ss = DB.GetModule("spellSounds")
        if gp.spellSounds.enabled ~= nil then
            ss.enabled = gp.spellSounds.enabled ~= false
        end
        if type(gp.spellSounds.channel) == "string" then
            ss.channel = gp.spellSounds.channel
        end
        if type(gp.spellSounds.off) == "table" then
            ss.off = F.DeepCopy(gp.spellSounds.off)
        end
    end

    -- 3. 进/脱战警报文字与音效偏好
    if type(gp.combatAlert) == "table" then
        local ca = DB.GetModule("combatAlert")
        if type(gp.combatAlert.enterText) == "string" then ca.enterText = gp.combatAlert.enterText end
        if type(gp.combatAlert.leaveText) == "string" then ca.leaveText = gp.combatAlert.leaveText end
        if gp.combatAlert.sound ~= nil then ca.sound = gp.combatAlert.sound == true end
        if type(gp.combatAlert.soundEnter) == "string" then ca.soundEnter = gp.combatAlert.soundEnter end
        if type(gp.combatAlert.soundLeave) == "string" then ca.soundLeave = gp.combatAlert.soundLeave end
    end

    -- 注意：不再从旧哈兰德存档导入 favorites（里面常混有原作者整合包自带的陌生联系人，避免污染玩家快捷收件人）

    F.db.migratedFromHaaland = true
end

----------------------------------------------------------------------
--  存档结构版本迁移（F.db.version）：PLAYER_LOGIN 时、启用模块之前按版本号依次执行一次。
--  新增迁移：在 MIGRATIONS 末尾追加 [n] = function(db) ... end，n 必须连续递增。
----------------------------------------------------------------------
local MIGRATIONS = {
    -- 2：「圆角与动效」不再是 7 个模块的总开关。旧版关闭它会连带停用这些模块；
    --    已经关着它的玩家，把这 7 个模块各自设为关闭，进游戏看到的与迁移前一致。
    [2] = function(db)
        local mf = db.modules and db.modules.motionFX
        if not (type(mf) == "table" and mf.enabled == false) then return end
        local keys = { "coreHUD", "lowHealthAlert", "castbarMotion", "swingTimerMotion",
                       "actionBarMotion", "auraBarSkin", "nameplateMotion" }
        for i = 1, #keys do
            local m = DB.GetModule(keys[i])
            m.enabled = false
        end
    end,
}
DB.MIGRATIONS = MIGRATIONS
-- 当前存档结构版本（= MIGRATIONS 最大下标；表从 [2] 开始，不能用 # 取长度）
DB.SCHEMA_VERSION = 2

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
                F.Print("|cffff5555存档迁移 v" .. nextV .. " 失败：|r" .. tostring(err))
                return
            end
        end
        v = nextV
        db.version = v
    end
end

function DB.Init()
    -- 插件改名为 kkowoUI（区分大小写）后存档变量也改了名：旧存档里是 KkowoUIDB / KkowoUICharDB
    -- （.toc 同时声明了旧名，旧存档才读得进来）。搬到新名字后把旧变量清空，下次存盘就只剩新名字。
    if _G.kkowoUIDB == nil and type(_G.KkowoUIDB) == "table" then _G.kkowoUIDB = _G.KkowoUIDB end
    if _G.kkowoUICharDB == nil and type(_G.KkowoUICharDB) == "table" then _G.kkowoUICharDB = _G.KkowoUICharDB end
    _G.KkowoUIDB, _G.KkowoUICharDB = nil, nil
    _G.kkowoUIDB = F.MergeDefaults(_G.kkowoUIDB, ACCOUNT_DEFAULTS)
    _G.kkowoUICharDB = F.MergeDefaults(_G.kkowoUICharDB, CHAR_DEFAULTS)
    F.db = _G.kkowoUIDB
    F.charDB = _G.kkowoUICharDB
    -- 清理旧测试主题残留并确保主题色回归职业色/跟随 EUI
    if type(F.db.theme) == "table" then
        F.db.theme.style = nil
        F.db.theme.polestarSkinApplied = nil
        F.db.theme.polestarStyleV2 = nil
        if F.db.theme.accentMode ~= "class" and F.db.theme.accentMode ~= "eui" then
            F.db.theme.accentMode = "class"
        end
    end
    for k, defs in pairs(moduleDefaults) do
        F.db.modules[k] = F.MergeDefaults(F.db.modules[k], defs)
    end
    SanitizePositions()
    ImportLegacyIfPresent()
end
