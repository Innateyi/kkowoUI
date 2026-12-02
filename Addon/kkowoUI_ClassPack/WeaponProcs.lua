----------------------------------------------------------------------
--  kkowoUI — Modules/WeaponProcs.lua
--  武器附魔与攻击特效计时条：
--    • 攻击特效（十字军「神圣力量」、菲斯克等武器触发的自身 Buff）：触发后显示圆角持续时间条。
--      无限服在战斗中把光环字段变成保密值，因此优先交给 EllesmereUI AuraKit 的引擎光环容器
--      （AuraContainer）按法术 ID 匹配：条的进度与倒计时由引擎绘制，战斗中照常显示。
--      12.x（无限服 16001）客户端禁止插件注册 COMBAT_LOG_EVENT_UNFILTERED：一旦注册，
--      客户端立刻抛 ADDON_ACTION_FORBIDDEN（BugSack 里就是「插件 'kkowoUI' 尝试调用保护功能
--      'UNKNOWN()'」），而且该事件在 12.x 分支根本不给数据（BigWigs 的 isModern、SAO 的
--      AURASTACKS.MODERN 都直接跳过 CLEU）。因此这里默认不注册，只保留同一条 CLEU 解析路径
--      供离线回放/单测用 mod:FeedCLEU 注入；线上可用信号为 UNIT_SPELLCAST_SUCCEEDED、
--      SPELL_ACTIVATION_OVERLAY_GLOW_SHOW 与 EUI AuraKit 光环容器（飘字仍按触发显示，
--      只是没有伤害数字，也没有「光环不可读时的 CLEU 兜底条」）。
--    • 武器附魔（毒药 / 磨刀石 / 武器油 / 萨满灌注）：装备数据可读，自绘剩余时间条。
--    • 两组各自接入 EUI 解锁模式移动；每个附魔 / 特效可单独设颜色；圆角跟随全局圆角半径。
--  引擎按钮的子框体只在「创建窗口」（initializeFrame 回调）里允许插件读写，
--  所以引擎条的全部贴图都在创建时一次性画好（静态 9 宫格圆角，不挂任何延迟回调）。
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, pairs, pcall, type, tostring, tonumber = ipairs, pairs, pcall, type, tostring, tonumber
local math_floor, math_max, math_min, math_ceil, math_abs = math.floor, math.max, math.min, math.ceil, math.abs
local string_format = string.format
local table_sort, table_remove = table.sort, table.remove
local CreateFrame = CreateFrame
local GetTime = GetTime

local ST = F.StyleTokens

local mod = F.RegisterModule("weaponProcs", {
    title = "武器特效",
    desc = "追踪武器触发增益与临时附魔剩余时间，以圆角计时条显示。",
    group = "combat",
    order = 12,
    defaults = {
        enabled = true,
        width = 190,
        height = 16,
        spacing = 3,
        showIcon = true,
        showName = true,
        procGrow = "up",          -- "up" | "down"
        enchantMode = "always",   -- "always" | "combat" | "low" | "off"
        enchantLowMinutes = 5,
        procTextEnabled = true,       -- 精准 2D 学派色特效飘字（有 Buff/Debuff/亮灯/施法事件触发时）
        fieryCombatSummary = true,    -- 脱战后利用 C_DamageMeter 精准汇总「灼热武器」等直伤附魔触发次数与总伤（副本可用）
        fierySoloApprox = false,      -- 实验开关（默认关）：单人野外+非火系+已附魔灼热时近似弹出橙红「灼热武器 <伤害>」（组队/副本自动静默）
        presetOn = {},                -- [presetKey] = false 表示关闭（nil = 默认开启）
        colors = {},                  -- [entryKey] = { r, g, b }（nil = 默认色）
        custom = {},                  -- { { key, id, name }, ... }
        learned = {},                 -- [entryKey] = { [spellID] = true }（按名称识别到的无限服法术 ID）
    },
})

----------------------------------------------------------------------
-- 3 大分类预设数据库（武器特效[含自身增益 + 目标减益 + 直伤飘字] / 职业触发爆发 / 目标关键减益[术士诅咒等]）
----------------------------------------------------------------------
local INSTANT_DAMAGE_PROCS = {
    [13897] = { label = "灼热武器", school = "Fire",   color = { 1.00, 0.42, 0.16 } },
    [20004] = { label = "生命偷取", school = "Shadow", color = { 0.78, 0.44, 1.00 } },
    [13907] = { label = "屠魔",     school = "Fire",   color = { 1.00, 0.50, 0.24 } },
    [13899] = { label = "冰寒",     school = "Frost",  color = { 0.42, 0.86, 1.00 } },
}

local PRESET_CATEGORY_TITLES = {
    weapon = "武器附魔与触发特效",
    class  = "职业天赋与爆发特效",
    debuff = "目标关键减益（怪死自动清零）",
}

local PRESETS = {
    -- 一、武器特效（自身增益 / 目标减益 / 12.1 直伤附魔）
    { key = "crusader",      cat = "weapon", ids = { 20007 }, fallback = "神圣力量",         aliases = { "神圣力量", "Holy Strength" }, source = "附魔：十字军",              learnByName = true, color = { 0.98, 0.80, 0.34 }, school = "Holy" },
    { key = "sulthraze",     cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 11658 }, fallback = "苏萨斯", aliases = { "苏萨斯", "鞭笞者苏萨斯", "苏萨斯之怒", "Sul'thraze" }, source = "武器：鞭笞者苏萨斯（目标减益）", learnByName = true, color = { 0.76, 0.44, 0.98 }, school = "Shadow", duration = 15, detonateDelay = 5, detonateLabel = "暗影引爆" },
    { key = "felstriker",    cat = "weapon", ids = { 16551 }, fallback = "恶魔之击",         aliases = { "恶魔之击", "Felstriker" }, item = 12590,                        learnByName = true, color = { 0.62, 0.92, 0.36 }, school = "Shadow" },
    { key = "nightfall",     cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 23605 }, fallback = "法术易伤", aliases = { "法术易伤", "夜幕", "Spell Vulnerability" }, source = "武器：夜幕（目标减益）", learnByName = true, color = { 0.68, 0.46, 0.98 }, school = "Shadow" },
    { key = "thunderfury",   cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 21992 }, fallback = "逐风者之怒", aliases = { "逐风者之怒", "雷霆之怒", "Thunderfury" }, source = "武器：雷霆之怒（目标减益）", learnByName = true, color = { 0.36, 0.84, 0.98 }, school = "Nature" },
    { key = "annihilator",   cat = "weapon", unit = "target", filter = "HARMFUL", ids = { 16928 }, fallback = "护甲削弱", aliases = { "护甲削弱", "歼灭者", "Armor Shatter" }, source = "武器：歼灭者（目标减益）", learnByName = true, color = { 0.92, 0.68, 0.38 }, school = "Physical" },
    { key = "empyrean",      cat = "weapon", ids = { 21165 }, fallback = "苍穹急速",         item = 17112,                                            color = { 0.98, 0.56, 0.30 }, school = "Holy" },
    { key = "untamed",       cat = "weapon", ids = { 23719 }, fallback = "狂野之怒",         item = 19334,                        learnByName = true, color = { 0.94, 0.38, 0.42 }, school = "Physical" },
    { key = "bonereaver",    cat = "weapon", ids = { 21153 }, fallback = "削骨之刃",         item = 17076,                        learnByName = true, color = { 0.78, 0.84, 0.94 }, school = "Physical" },
    { key = "eskhandar",     cat = "weapon", ids = { 22640 }, fallback = "艾斯卡达尔之怒",   item = 18203,                        learnByName = true, color = { 0.86, 0.52, 0.98 }, school = "Physical" },
    { key = "fiery_weapon",  cat = "weapon", instantProc = true, ids = { 13897 }, fallback = "灼热武器", aliases = { "灼热武器", "烈焰武器", "Fiery Weapon" }, source = "附魔：灼热武器（野外触发飘字与脱战统计）", learnByName = true, color = { 1.00, 0.42, 0.16 }, school = "Fire" },
    { key = "lifestealing",  cat = "weapon", instantProc = true, ids = { 20004 }, fallback = "生命偷取", aliases = { "生命偷取", "Lifestealing" }, source = "附魔：生命偷取（脱战伤害统计）", learnByName = true, color = { 0.78, 0.44, 1.00 }, school = "Shadow" },

    -- 二、职业触发与爆发特效
    { key = "quickshots",    cat = "class", ids = { 6150 },   fallback = "快速射击", source = "猎人天赋：强化雄鹰守护", classes = { HUNTER = true }, learnByName = true, color = { 0.40, 0.86, 0.98 }, school = "Nature" },
    { key = "rapidfire",     cat = "class", ids = { 3045 },   fallback = "急速射击", source = "猎人技能：急速射击",     classes = { HUNTER = true }, learnByName = true, color = { 0.96, 0.76, 0.32 }, school = "Physical" },
    { key = "bestialwrath",  cat = "class", ids = { 19574 },  fallback = "狂野怒火", source = "猎人天赋：狂野怒火",     classes = { HUNTER = true }, learnByName = true, color = { 0.96, 0.36, 0.32 }, school = "Physical" },
    { key = "rapidkilling",  cat = "class", ids = { 415407 }, fallback = "急速杀戮", source = "猎人天赋：疾速杀戮",     classes = { HUNTER = true }, learnByName = true, color = { 0.98, 0.50, 0.36 }, school = "Physical" },
    { key = "flurry",        cat = "class", ids = { 12966, 12967, 12968, 12969, 12970, 16257, 16277, 16278, 16279, 16280 }, fallback = "乱舞", source = "战士/萨满天赋：乱舞", classes = { WARRIOR = true, SHAMAN = true }, learnByName = true, color = { 0.96, 0.56, 0.28 }, school = "Physical" },
    { key = "enrage",        cat = "class", ids = { 12880, 14201, 14202, 14203, 14204 }, fallback = "激怒", source = "战士天赋：激怒", classes = { WARRIOR = true }, learnByName = true, color = { 0.94, 0.30, 0.30 }, school = "Physical" },
    { key = "clearcasting",  cat = "class", ids = { 12536, 16870, 16246 }, fallback = "节能施法", source = "法系天赋：节能施法", classes = { MAGE = true, DRUID = true, SHAMAN = true }, learnByName = true, color = { 0.42, 0.88, 1.00 }, school = "Arcane" },
    { key = "sliceanddice",  cat = "class", ids = { 5171, 6774 }, fallback = "切割", source = "盗贼技能：切割", classes = { ROGUE = true }, learnByName = true, color = { 0.98, 0.82, 0.30 }, school = "Physical" },
    { key = "bladeflurry",   cat = "class", ids = { 13877 }, fallback = "剑刃乱舞", source = "盗贼天赋：剑刃乱舞", classes = { ROGUE = true }, learnByName = true, color = { 0.96, 0.52, 0.28 }, school = "Physical" },
    { key = "adrenalinerush",cat = "class", ids = { 13750 }, fallback = "冲动", source = "盗贼天赋：冲动", classes = { ROGUE = true }, learnByName = true, color = { 0.98, 0.68, 0.24 }, school = "Physical" },
    { key = "shadowtrance",  cat = "class", ids = { 17941 }, fallback = "暗影冥思", source = "术士天赋：夜幕瞬发暗影箭", classes = { WARLOCK = true }, learnByName = true, color = { 0.74, 0.42, 1.00 }, school = "Shadow" },
    { key = "naturesgrace",  cat = "class", ids = { 16886 }, fallback = "自然之赐", source = "德鲁伊天赋：自然之赐", classes = { DRUID = true }, learnByName = true, color = { 0.42, 0.92, 0.52 }, school = "Nature" },
    { key = "powerinfusion", cat = "class", ids = { 10060 }, fallback = "能量灌注", source = "牧师天赋：能量灌注", classes = { PRIEST = true }, learnByName = true, color = { 0.98, 0.84, 0.42 }, school = "Holy" },

    -- 三、目标关键减益（直接挂目标 HARMFUL 光环容器，怪死 / 切目标 0 秒清零）
    { key = "curse_elements",cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 1490, 11721, 11722 }, fallback = "元素诅咒", source = "术士：元素诅咒（目标减益）", classes = { WARLOCK = true }, learnByName = true, color = { 0.74, 0.44, 1.00 }, school = "Shadow" },
    { key = "curse_shadow",  cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 17862, 17937 }, fallback = "暗影诅咒", source = "术士：暗影诅咒（目标减益）", classes = { WARLOCK = true }, learnByName = true, color = { 0.62, 0.36, 0.96 }, school = "Shadow" },
    { key = "curse_reckless",cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 704, 7658, 7659, 11717 }, fallback = "鲁莽诅咒", source = "术士：鲁莽诅咒（目标减益）", classes = { WARLOCK = true }, learnByName = true, color = { 0.94, 0.44, 0.36 }, school = "Shadow" },
    { key = "curse_tongues", cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 1714, 11719 }, fallback = "语言诅咒", source = "术士：语言诅咒（目标减益）", classes = { WARLOCK = true }, learnByName = true, color = { 0.86, 0.54, 0.92 }, school = "Shadow" },
    { key = "faeriefire",    cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 770, 778, 9749, 9907, 16857, 17390, 17391, 17392 }, fallback = "精灵之火", source = "德鲁伊：精灵之火（目标减益）", classes = { DRUID = true }, learnByName = true, color = { 0.68, 0.48, 0.98 }, school = "Nature" },
    { key = "sunderarmor",   cat = "debuff", unit = "target", filter = "HARMFUL", ids = { 7386, 7405, 8380, 11596, 11597 }, fallback = "破甲攻击", source = "战士：破甲攻击（目标减益）", classes = { WARRIOR = true }, learnByName = true, color = { 0.92, 0.68, 0.34 }, school = "Physical" },
}

local ENCH_COLOR_DEFAULTS = {
    ench_mh_temp  = { 0.40, 0.76, 0.98 },
    ench_oh_temp  = { 0.64, 0.56, 0.98 },
    ench_rg_temp  = { 0.42, 0.88, 0.60 },
    ench_mh_imbue = { 0.30, 0.86, 0.84 },
    ench_oh_imbue = { 0.98, 0.64, 0.34 },
}
local CUSTOM_PALETTE = {
    { 0.98, 0.48, 0.62 }, { 0.50, 0.70, 1.00 }, { 0.96, 0.86, 0.40 },
    { 0.56, 0.94, 0.76 }, { 0.88, 0.60, 0.98 }, { 1.00, 0.66, 0.40 },
}

local WEAPONS = {
    { slot = "mh", inv = 16, ws = "MainHand", wsIdx = 0, label = "主手" },
    { slot = "oh", inv = 17, ws = "OffHand",  wsIdx = 1, label = "副手" },
    { slot = "rg", inv = 18, ws = "Ranged",   wsIdx = 2, label = "远程" },
}

local MAX_PER_ENTRY = 2     -- 同一特效最多并列两条（双持两把都带十字军时各自触发）
local MAX_RECENT = 16

----------------------------------------------------------------------
-- 运行状态
----------------------------------------------------------------------
local procAnchor, enchAnchor, driver = nil, nil, nil
local entries, entryByKey, idIndex, nameIndex, aliasEntries = {}, {}, {}, {}, {}
local layout = nil
local layoutGen = 0
local procRows, enchRows = {}, {}
local engineRows = {} -- 追踪 AuraKit 引擎按钮构建出的 row；ReleaseEngine 统一停流光并清空，避免弱引用提前丢失导致停用后动画残留
local scanItems = {}        -- 兼容扫描模式下当前显示的特效 { entry, exp, dur, icon, stacks }
local previewItems = nil    -- 预览中的示例条
local previewOn, previewByUnlock = false, false
local enchItems = {}
local enchTrack = {}        -- [slot..kind] = { id, exp, total }
local enchNameCache = {}    -- [inv .. ":" .. enchantID] = 名称（false = 认不出）
local enchSessionStart = 0
local inCombat = false
local recent, recentOrder = {}, {}
local engine = {
    container = nil,
    targetContainer = nil,
    targetGroupKeys = {},
    targetCap = nil,
    fp = nil,
    failed = false,
    styleKeys = {},
    gen = 0,
    initErr = nil,
}
local rt = {
    scanPending = false,
    tick = 0,
    color = 0,
    scanFound = {},
    scanSeen = {},
    scanOrder = {},
    scanPerEntry = {},
    scanPool = {},
    lastTargetAlive = nil,
    flushAuraScan = nil,
}   -- 轻量运行态：扫描防抖 / tick 累加 / 颜色代数 / 复用扫描缓冲（零顶层 local 增长）

-- CLEU（战斗日志）运行态集中在一个表里，避免继续增加文件顶层 local（Lua 5.1 上限 200）。
local cleu = {
    available = false,      -- 12.x 客户端不允许注册 CLEU：本机恒为 false，仅离线注入（FeedCLEU）时解析
    guid = nil,             -- 当前角色 GUID：PLAYER_LOGIN / OnEnable 时取，取不到则每次事件兜底重试
    debuffs = {},           -- [destGUID] = { [entryKey] = { exp, applied, label, colorKey, icon } }
    detonations = {},       -- [destGUID .. "|" .. entryKey] = { exp, dur, label, ... } 延迟引爆倒计时
    items = {},             -- Render 复用的兜底条列表
    anchor = nil,           -- 独立锚点：挂在特效条左侧，避免与 AuraKit 容器重叠
    rows = {},
    stats = { total = 0, aura = 0, damage = 0, died = 0, matched = 0, unknown = 0, err = nil, last = nil },
    unknownSeen = {},       -- 未知法术去重键：只记首次，防刷日志
    unknownCount = 0,       -- 未知法术现场日志条数上限（/reload 或重新启用模块时重置）
    detEarly = 1.5,         -- 引爆归属：允许早于倒计时结束 1.5 秒（实机若偏差大可只调这里）
    detLate = 2.0,          -- 引爆归属：允许晚于倒计时结束 2.0 秒
    maxRows = 6,            -- CLEU 兜底条最多 6 行：AoE 多目标时防铺满屏幕（记录仍保留，飘字不受影响）
    warned = false,
}

local function GetAK()
    local EUI = _G.EllesmereUI
    return EUI and EUI.AuraKit or nil
end

----------------------------------------------------------------------
-- 通用小工具
----------------------------------------------------------------------
local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function PlainIcon(v)
    if F.IsSecret(v) then return nil end
    if type(v) == "number" and v > 0 then return v end
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

local function SpellName(id)
    if not id then return nil end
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
    if not id then return nil end
    local CS = _G.C_Spell
    if CS and CS.GetSpellTexture then
        local ok, ic = pcall(CS.GetSpellTexture, id)
        if ok then return PlainIcon(ic) end
    end
    return nil
end

local function ItemName(itemID)
    if not itemID then return nil end
    local CI = _G.C_Item
    if CI and CI.GetItemNameByID then
        local ok, n = pcall(CI.GetItemNameByID, itemID)
        if ok then return F.PlainString(n, nil) end
    end
    return nil
end

local function RequestItemData()
    local CI = _G.C_Item
    if not (CI and CI.RequestLoadItemDataByID) then return end
    for _, p in ipairs(PRESETS) do
        if p.item then pcall(CI.RequestLoadItemDataByID, p.item) end
    end
end

local function ClassOK(p)
    return not p.classes or p.classes[F.GetPlayerClass()] == true
end

local function AurasRestricted()
    local AK = GetAK()
    if AK and AK.AurasRestricted then
        local ok, r = pcall(AK.AurasRestricted)
        if ok then return r == true end
    end
    local S = _G.C_Secrets
    if S and S.ShouldAurasBeSecret then
        local ok, sec = pcall(S.ShouldAurasBeSecret)
        if not ok or F.IsSecret(sec) or sec == true then return true end
    end
    return false
end

local function DisablePixelSnap(obj)
    if not obj then return end
    if obj.SetSnapToPixelGrid then pcall(obj.SetSnapToPixelGrid, obj, false) end
    if obj.SetTexelSnappingBias then pcall(obj.SetTexelSnappingBias, obj, 0) end
end

local function FormatRemain(rem)
    if rem >= 5400 then
        return string_format("%dh", math_ceil(rem / 3600))
    elseif rem >= 90 then
        return string_format("%dm", math_ceil(rem / 60))
    elseif rem < 10 then
        return string_format("%.1f", math_max(0, rem))
    end
    return string_format("%d", math_max(0, math_ceil(rem)))
end

local tenthsFormatter = nil -- false = 客户端拒绝小数规则，退回 AuraKit 默认格式器
local function GetProcDurationFormatter(AK)
    if tenthsFormatter == nil then
        tenthsFormatter = false
        local SU = _G.C_StringUtil
        local R = _G.Enum and _G.Enum.NumericRuleFormatRounding
        if SU and SU.CreateNumericRuleFormatter and R and R.Nearest and R.Up then
            local okF, nf = pcall(SU.CreateNumericRuleFormatter)
            if okF and nf and nf.SetBreakpoints then
                local okB = pcall(nf.SetBreakpoints, nf, {
                    { threshold = 0,    format = "%.1f", step = 0.1, rounding = R.Nearest },
                    { threshold = 10,   format = "%d",   step = 1,   rounding = R.Up },
                    { threshold = 90,   format = "%dm",  step = 60,  rounding = R.Up, components = { { div = 60 } } },
                    { threshold = 5401, format = "%dh",  step = 3600, rounding = R.Up, components = { { div = 3600 } } },
                })
                if okB then tenthsFormatter = nf end
            end
        end
    end
    if tenthsFormatter then return tenthsFormatter end
    return AK and AK.GetDurationFormatter and AK.GetDurationFormatter() or nil
end

----------------------------------------------------------------------
-- 颜色
----------------------------------------------------------------------
local function DefaultColor(key)
    for _, p in ipairs(PRESETS) do
        if p.key == key then return p.color end
    end
    if ENCH_COLOR_DEFAULTS[key] then return ENCH_COLOR_DEFAULTS[key] end
    local db = mod:GetDB()
    for i, c in ipairs(db.custom) do
        if c.key == key then return CUSTOM_PALETTE[(i - 1) % #CUSTOM_PALETTE + 1] end
    end
    return CUSTOM_PALETTE[1]
end

local function GetColor(key)
    local c = mod:GetDB().colors[key]
    if type(c) == "table" then
        local r, g, b = F.PlainNumber(c[1], nil), F.PlainNumber(c[2], nil), F.PlainNumber(c[3], nil)
        if r and g and b then return r, g, b end
    end
    local d = DefaultColor(key)
    return d[1], d[2], d[3]
end

----------------------------------------------------------------------
-- 条目（预设 + 自定义）
----------------------------------------------------------------------
local function AddID(e, id)
    if not id or e.ids[id] then return end
    e.ids[id] = true
    e.idList[#e.idList + 1] = id
    if not idIndex[id] then idIndex[id] = e end
end

local function BuildEntries()
    local db = mod:GetDB()
    for i = #entries, 1, -1 do entries[i] = nil end
    for i = #aliasEntries, 1, -1 do aliasEntries[i] = nil end
    for k in pairs(entryByKey) do entryByKey[k] = nil end
    for k in pairs(idIndex) do idIndex[k] = nil end
    for k in pairs(nameIndex) do nameIndex[k] = nil end

    local function Add(e)
        entries[#entries + 1] = e
        entryByKey[e.key] = e
        local learned = type(db.learned[e.key]) == "table" and db.learned[e.key] or nil
        if learned then
            for id in pairs(learned) do
                if type(id) == "number" then AddID(e, id) end
            end
        end
    end

    for _, p in ipairs(PRESETS) do
        if ClassOK(p) then
            local e = {
                key = p.key, preset = p, cat = p.cat or "weapon",
                unit = p.unit or "player", filter = p.filter or "HELPFUL",
                instantProc = p.instantProc == true, school = p.school,
                ids = {}, idList = {}, enabled = db.presetOn[p.key] ~= false,
            }
            for _, id in ipairs(p.ids) do AddID(e, id) end
            e.label = SpellName(p.ids[1]) or p.fallback
            e.icon = SpellIcon(p.ids[1])
            -- 名称无歧义的预设允许脱战按名称/别名自动学习无限服新法术 ID，避免客户端改 ID 后追踪失效
            if p.learnByName then
                if e.label and e.label ~= "" and not nameIndex[e.label] then nameIndex[e.label] = e end
                if p.fallback and p.fallback ~= "" and not nameIndex[p.fallback] then nameIndex[p.fallback] = e end
                if type(p.aliases) == "table" then
                    local needles = {}
                    for _, al in ipairs(p.aliases) do
                        if type(al) == "string" and al ~= "" then
                            if not nameIndex[al] then nameIndex[al] = e end
                            -- 子串别名至少 9 字节（约 3 个汉字）：两字泛化别名（如「夜幕」）只走全名精确匹配，
                            -- 否则「深渊夜幕」这类无关法术会被误认成武器特效
                            if #al >= 9 then
                                needles[#needles + 1] = al:lower()
                            end
                        end
                    end
                    if #needles > 0 then
                        aliasEntries[#aliasEntries + 1] = { entry = e, needles = needles }
                    end
                end
            end
            Add(e)
        end
    end
    for _, c in ipairs(db.custom) do
        if type(c) == "table" and type(c.key) == "string" then
            local id = F.PlainNumber(c.id, nil)
            local e = {
                key = c.key, custom = c, cat = "custom",
                unit = c.unit or "player", filter = c.filter or "HELPFUL",
                instantProc = (id and INSTANT_DAMAGE_PROCS[id] ~= nil) or false,
                ids = {}, idList = {}, enabled = true,
            }
            if id then AddID(e, id) end
            e.label = (id and SpellName(id)) or F.PlainString(c.name, nil) or ("法术 #" .. tostring(id or "?"))
            e.icon = id and SpellIcon(id) or nil
            -- 只有自定义条目按名称识别（预设名称如「急速」可能撞名，按 ID 匹配更可靠）
            local nm = F.PlainString(c.name, nil) or e.label
            if nm and nm ~= "" then nameIndex[nm] = e end
            Add(e)
        end
    end
end

local function Learn(e, sid)
    if not (e and sid) or e.ids[sid] then return end
    local db = mod:GetDB()
    if type(db.learned[e.key]) ~= "table" then db.learned[e.key] = {} end
    db.learned[e.key][sid] = true
    AddID(e, sid)
    if not e.icon then e.icon = SpellIcon(sid) end
    if mod.ScheduleEngineBuild then mod:ScheduleEngineBuild() end
end

----------------------------------------------------------------------
-- 布局
----------------------------------------------------------------------
local function ComputeLayout()
    local db = mod:GetDB()
    local w = math_floor(Clamp(F.PlainNumber(db.width, 190) or 190, 120, 360) + 0.5)
    local h = math_floor(Clamp(F.PlainNumber(db.height, 16) or 16, 10, 30) + 0.5)
    local sp = math_floor(Clamp(F.PlainNumber(db.spacing, 3) or 3, 0, 12) + 0.5)
    local showIcon = db.showIcon ~= false
    local radius = math_min(ST.GetCornerRadius(6), math_floor(h * 0.5))
    if radius < 0 then radius = 0 end
    local px = ST.GetPixel(_G.UIParent)
    if not px or px <= 0 or px > 2 then px = 1 end
    local L = {
        rowW = w, h = h, spacing = sp,
        showIcon = showIcon, showName = db.showName ~= false,
        gap = showIcon and math_max(2, math_floor(h * 0.18 + 0.5)) or 0,
        radius = radius, px = px,
        font = (h >= 20) and ST.FONT.body or ((h >= 14) and 11 or ST.FONT.caption),
        up = db.procGrow ~= "down",
    }
    L.iconW = showIcon and h or 0
    L.fp = table.concat({ w, h, sp, showIcon and 1 or 0, L.showName and 1 or 0, radius, L.up and 1 or 0,
        string_format("%.4f", px) }, ":")
    return L
end

----------------------------------------------------------------------
-- 圆角条外观（引擎按钮与自绘条共用；全部静态，创建后不再需要回调）
--   外层圆角 = 1px 深色描边，内缩 1 物理像素的圆角 = 轨道底色，填充条用同半径圆角遮罩裁切
----------------------------------------------------------------------
local SLICE_STRETCH = _G.Enum and _G.Enum.UITextureSliceMode and _G.Enum.UITextureSliceMode.Stretched
-- 与核心双翼血条（CoreHUD ApplyWingStyle）同一描边色
local WING_BORDER = { 0.05, 0.06, 0.09, 0.86 }

local function ApplyShape(tex, radius, wrap)
    if radius and radius > 0 then
        local path, _, r = ST.ResolveMaskPath(radius)
        if tex.SetBlockingLoadsRequested then pcall(tex.SetBlockingLoadsRequested, tex, true) end
        if wrap then
            pcall(tex.SetTexture, tex, path, wrap, wrap)
        else
            pcall(tex.SetTexture, tex, path)
        end
        if tex.SetTextureSliceMargins then pcall(tex.SetTextureSliceMargins, tex, r, r, r, r) end
        if SLICE_STRETCH ~= nil and tex.SetTextureSliceMode then pcall(tex.SetTextureSliceMode, tex, SLICE_STRETCH) end
    else
        pcall(tex.SetTexture, tex, ST.TEX.FLAT)
    end
end

local function AddRoundMask(owner, tex, anchor, radius, directOnly)
    if not (radius and radius > 0 and owner.CreateMaskTexture and tex.AddMaskTexture) then return nil end
    local m = owner:CreateMaskTexture()
    m:SetAllPoints(anchor)
    ApplyShape(m, radius, "CLAMPTOBLACKADDITIVE")
    if not directOnly and ST and ST.AttachCustomMask then
        ST.AttachCustomMask(owner, tex, m)
    else
        pcall(tex.AddMaskTexture, tex, m)
    end
    return m
end

local function BuildRowRegions(host, L, isEngine)
    local row = {}
    local px, r = L.px, L.radius
    local inner = math_max(1, r - 1)
    local bc = WING_BORDER
    local barLeft = L.showIcon and (L.iconW + L.gap) or 0

    if L.showIcon then
        local ib = host:CreateTexture(nil, "BACKGROUND", nil, 1)
        ib:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
        ib:SetSize(L.iconW, L.h)
        ApplyShape(ib, r)
        ib:SetVertexColor(bc[1], bc[2], bc[3], bc[4])
        local icon = host:CreateTexture(nil, "ARTWORK", nil, 1)
        icon:SetPoint("TOPLEFT", ib, "TOPLEFT", px, -px)
        icon:SetPoint("BOTTOMRIGHT", ib, "BOTTOMRIGHT", -px, px)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local iconRad = (r > 0) and inner or 0
        if isEngine then
            -- 引擎按钮：等 EngineInitButton 给 icon 赋图后再挂 64x64 整图安全遮罩，避免空图/9宫格切片导致首次触发变空白
            row._iconMaskRad = iconRad
            row._iconW = math_max(2, L.iconW - 2 * px)
            row._iconH = math_max(2, L.h - 2 * px)
        elseif iconRad > 0 then
            local iconWrap = CreateFrame("Frame", nil, host)
            iconWrap:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
            iconWrap:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
            iconWrap:EnableMouse(false)
            row._iconWrap = iconWrap
            ST.MaskIcon(iconWrap, icon, iconRad)
        end
        row.iconBorder, row.icon = ib, icon
    end

    -- 1px 描边必须是「空心」的：底槽是半透明玻璃，实心的深色描边底会从底槽里透出来把它压暗
    local bd = host:CreateTexture(nil, "BACKGROUND", nil, 1)
    bd:SetPoint("TOPLEFT", host, "TOPLEFT", barLeft, 0)
    bd:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    bd:SetVertexColor(bc[1], bc[2], bc[3], bc[4])
    local _, invPath = ST.ResolveMaskPath(r)
    if r > 0 and invPath and host.CreateMaskTexture then
        -- 与 EUI 圆角描边同法：外圈圆角实心 + 内缩 1px 的反向圆角遮罩挖空中间（走统一孔洞等待队列，避免首帧未加载画成实心色块）
        ApplyShape(bd, r)
        local hole = host:CreateMaskTexture()
        hole:SetPoint("TOPLEFT", bd, "TOPLEFT", px, -px)
        hole:SetPoint("BOTTOMRIGHT", bd, "BOTTOMRIGHT", -px, px)
        if hole.SetBlockingLoadsRequested then pcall(hole.SetBlockingLoadsRequested, hole, true) end
        pcall(hole.SetTexture, hole, invPath, "CLAMPTOWHITE", "CLAMPTOWHITE")
        if hole.SetTextureSliceMargins then pcall(hole.SetTextureSliceMargins, hole, inner, inner, inner, inner) end
        if SLICE_STRETCH ~= nil and hole.SetTextureSliceMode then pcall(hole.SetTextureSliceMode, hole, SLICE_STRETCH) end
        -- 引擎光环按钮（isEngine）严禁挂任何 OnShow/OnSizeChanged 脚本钩子：
        -- WoW 12.1 C++ AuraContainer 会以保密布尔值调用 button:SetShown(secret)，
        -- 若按钮存在脚本处理器会直接抛出 "Cannot be called with secrets due to existing script handlers"。
        -- bd 与 hole 均已开启阻塞加载（SetBlockingLoadsRequested），创建期直接绑定即可。
        if not isEngine and ST and ST.AttachBorderHole then
            ST.AttachBorderHole(bd, bd, hole, nil, host)
        else
            pcall(bd.AddMaskTexture, bd, hole)
        end
    else
        -- 直角：四条 1px 边线
        bd:Hide()
        local edges = {}
        for i = 1, 4 do
            local e = host:CreateTexture(nil, "BACKGROUND", nil, 1)
            e:SetColorTexture(bc[1], bc[2], bc[3], bc[4])
            edges[i] = e
        end
        edges[1]:SetPoint("TOPLEFT", bd, "TOPLEFT"); edges[1]:SetPoint("TOPRIGHT", bd, "TOPRIGHT"); edges[1]:SetHeight(px)
        edges[2]:SetPoint("BOTTOMLEFT", bd, "BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT", bd, "BOTTOMRIGHT"); edges[2]:SetHeight(px)
        edges[3]:SetPoint("TOPLEFT", bd, "TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT", bd, "BOTTOMLEFT"); edges[3]:SetWidth(px)
        edges[4]:SetPoint("TOPRIGHT", bd, "TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT", bd, "BOTTOMRIGHT"); edges[4]:SetWidth(px)
        row.edges = edges
    end

    -- 底槽颜色随条色在 PaintRow 里设（与核心双翼血条掉血后露出的底色同一算法）
    local track = host:CreateTexture(nil, "BACKGROUND", nil, 2)
    track:SetPoint("TOPLEFT", bd, "TOPLEFT", px, -px)
    track:SetPoint("BOTTOMRIGHT", bd, "BOTTOMRIGHT", -px, px)
    ApplyShape(track, (r > 0) and inner or 0)

    local bar = CreateFrame("StatusBar", nil, host)
    -- 直接锚定到宿主 Frame（不锚定到 Texture region），避免引擎按钮创建期布局尺寸为 0 导致进度条不显示
    bar:SetPoint("TOPLEFT", host, "TOPLEFT", barLeft + px, -px)
    bar:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -px, px)
    local fillTexPath = (ST.GetBarFillTexture and ST.GetBarFillTexture(false)) or ST.TEX.FLAT
    bar:SetStatusBarTexture(fillTexPath)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(1)
    bar:SetClipsChildren(true)
    if bar.EnableMouse then bar:EnableMouse(false) end
    DisablePixelSnap(bar)
    local fill = bar:GetStatusBarTexture()
    local innerRad = (r > 0) and inner or 0
    local barMask = nil
    local sheen = nil
    local spark = nil
    local bloom = nil
    local flow = nil
    local barLvl = F.PlainNumber(bar:GetFrameLevel(), 1) or 1
    local barW = math_max(20, L.rowW - barLeft - 2 * px)
    local barH = math_max(6, L.h - 2 * px)
    local texOn = ST.IsFXEnabled and ST.IsFXEnabled("fx_barTexture")
    local fxScale = (ST.GetFXScale and ST.GetFXScale()) or 1.0
    local function AttachRowBarMask(tex)
        if not (tex and barMask) then return end
        if not isEngine and ST and ST.AttachCustomMask then
            ST.AttachCustomMask(bar, tex, barMask)
        elseif tex.AddMaskTexture then
            pcall(tex.AddMaskTexture, tex, barMask)
        end
    end
    if fill then
        if fill.SetBlockingLoadsRequested then pcall(fill.SetBlockingLoadsRequested, fill, true) end
        -- 关掉像素吸附：否则慢速缩短的填充边缘按整像素跳格（15 秒的条每秒才缩约 10 像素），看起来一顿一顿的
        DisablePixelSnap(fill)
        barMask = AddRoundMask(bar, fill, bar, innerRad, isEngine)

        -- 顶部 1px 玻璃高光线（与施法条 / 挥砍条 / 冷却追踪条完全同源）
        sheen = bar:CreateTexture(nil, "OVERLAY", nil, 2)
        if ST.Hairline then ST.Hairline(sheen) else sheen:SetHeight(1) end
        sheen:SetPoint("TOPLEFT", bar, "TOPLEFT", 2, -1)
        sheen:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -2, -1)
        sheen:SetColorTexture(1, 1, 1, 0.14)
        sheen:SetShown(texOn == true)
        AttachRowBarMask(sheen)

        -- 双层连续液态流动（引擎按钮与自绘条完全统一；引擎按钮通过 noHooks+rawMask+ignoreVisibility 保持零脚本钩子，12.1 100% 安全）
        if F.Motion and F.Motion.AttachBarLivingFlow then
            flow = F.Motion.AttachBarLivingFlow(bar, bar, {
                reverse = false,
                period = 2.2,
                peakAlpha = 0.28,
                softAlpha = 0.15,
                depthAlpha = 0.22,
                levelOffset = 1,
                noHooks = isEngine == true,
                rawMask = isEngine and barMask or nil,
                customMask = (not isEngine) and barMask or nil,
                ignoreVisibility = isEngine == true,
                widthHint = barW,
                heightHint = barH,
            })
            if flow and innerRad > 0 then flow:Refresh(innerRad) end
        end

        -- 前沿柔和羽化光刃 + Bloom（与施法条同源，柔化克制亮度避免在浅色条上过曝泛白，纯锚定 fill 右沿零 OnUpdate）
        local sparkHost = CreateFrame("Frame", nil, bar)
        sparkHost:SetAllPoints(bar)
        sparkHost:SetClipsChildren(true)
        sparkHost:SetFrameLevel(barLvl + 3)
        if sparkHost.EnableMouse then sparkHost:EnableMouse(false) end

        bloom = sparkHost:CreateTexture(nil, "OVERLAY", nil, 4)
        if bloom.SetBlockingLoadsRequested then pcall(bloom.SetBlockingLoadsRequested, bloom, true) end
        bloom:SetTexture(ST.GetEdgeBloomTexture and ST.GetEdgeBloomTexture() or ST.TEX.BAR_EDGE_BLOOM)
        bloom:SetBlendMode("ADD")
        bloom:SetSize(20, L.h + 6)
        bloom:SetPoint("CENTER", fill, "RIGHT", -3, 0)
        bloom:SetVertexColor(1, 1, 1, 0.42 * fxScale)
        DisablePixelSnap(bloom)
        AttachRowBarMask(bloom)
        bloom:SetShown(texOn == true and fxScale > 0)

        spark = sparkHost:CreateTexture(nil, "OVERLAY", nil, 5)
        if spark.SetBlockingLoadsRequested then pcall(spark.SetBlockingLoadsRequested, spark, true) end
        spark:SetTexture((ST.GetSparkTexture and ST.GetSparkTexture()) or ST.TEX.SPARK_SOFT)
        spark:SetBlendMode("ADD")
        spark:SetSize(16, L.h + 4)
        spark:SetPoint("CENTER", fill, "RIGHT", -2, 0)
        spark:SetVertexColor(1, 1, 1, 0.78 * math_max(0.55, fxScale))
        DisablePixelSnap(spark)
        AttachRowBarMask(spark)
    end

    -- 文字载体放在填充条、液态流与光刃之上（直接锚定 Frame bar，避免锚定到 Texture region bd 导致布局尺寸为 0）
    local carrier = CreateFrame("Frame", nil, host)
    carrier:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    carrier:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    carrier:SetFrameLevel(barLvl + 5)
    if carrier.EnableMouse then carrier:EnableMouse(false) end

    local timeFS = carrier:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(timeFS, L.font)
    timeFS:SetPoint("RIGHT", carrier, "RIGHT", -5, 0)
    timeFS:SetJustifyH("RIGHT")
    timeFS:SetWordWrap(false)
    timeFS:SetText("")

    local nameFS = carrier:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(nameFS, L.font)
    nameFS:SetPoint("LEFT", carrier, "LEFT", 5, 0)
    nameFS:SetPoint("RIGHT", carrier, "RIGHT", -math_floor(L.font * 2.8 + 6), 0)
    nameFS:SetJustifyH("LEFT")
    nameFS:SetWordWrap(false)
    nameFS:SetText("")
    nameFS:SetShown(L.showName)

    local countHost = row.iconBorder or bd
    local countFS = carrier:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(countFS, ST.FONT.caption)
    countFS:SetPoint("BOTTOMRIGHT", countHost, "BOTTOMRIGHT", -1, 1)
    countFS:SetJustifyH("RIGHT")
    countFS:SetText("")

    row.border, row.track, row.bar, row.sheen, row.spark, row.bloom, row.flow, row.carrier =
        bd, track, bar, sheen, spark, bloom, flow, carrier
    row._barMask, row._innerRad, row._isEngine = barMask, innerRad, isEngine == true
    row._appliedFillTex = fillTexPath
    row._appliedSparkTex = (ST.GetSparkTexture and ST.GetSparkTexture()) or ST.TEX.SPARK_SOFT
    row._appliedBloomTex = (ST.GetEdgeBloomTexture and ST.GetEdgeBloomTexture()) or ST.TEX.BAR_EDGE_BLOOM
    row.time, row.name, row.count = timeFS, nameFS, countFS
    return row
end

local function PaintRow(row, r, g, b)
    if not row then return end
    row._lastRGB = { r, g, b }
    if not row._snapOff and row.bar then
        row._snapOff = true
        if row.bar.SetSnapToPixelGrid then pcall(row.bar.SetSnapToPixelGrid, row.bar, false) end
        if row.bar.SetTexelSnappingBias then pcall(row.bar.SetTexelSnappingBias, row.bar, 0) end
        local ft = row.bar.GetStatusBarTexture and row.bar:GetStatusBarTexture()
        if ft then
            if ft.SetSnapToPixelGrid then pcall(ft.SetSnapToPixelGrid, ft, false) end
            if ft.SetTexelSnappingBias then pcall(ft.SetTexelSnappingBias, ft, 0) end
        end
        if row.spark then
            if row.spark.SetSnapToPixelGrid then pcall(row.spark.SetSnapToPixelGrid, row.spark, false) end
            if row.spark.SetTexelSnappingBias then pcall(row.spark.SetTexelSnappingBias, row.spark, 0) end
        end
        if row.bloom then
            if row.bloom.SetSnapToPixelGrid then pcall(row.bloom.SetSnapToPixelGrid, row.bloom, false) end
            if row.bloom.SetTexelSnappingBias then pcall(row.bloom.SetTexelSnappingBias, row.bloom, 0) end
        end
    end
    local lr, lg, lb = r * 0.74, g * 0.74, b * 0.74
    local rr, rg, rb = math_min(1, r * 0.84 + 0.20), math_min(1, g * 0.84 + 0.20), math_min(1, b * 0.84 + 0.20)
    local ft = row.bar and row.bar.GetStatusBarTexture and row.bar:GetStatusBarTexture() or nil
    if ft and ft.SetVertexColor then pcall(ft.SetVertexColor, ft, 1, 1, 1, 1) end
    ST.ApplyBarGradient(row.bar, lr, lg, lb, rr, rg, rb, 0.96, false)
    local fxScale = (ST.GetFXScale and ST.GetFXScale()) or 1.0
    if row.spark then
        row.spark:SetVertexColor(
            math_min(1, r * 0.45 + 0.55),
            math_min(1, g * 0.45 + 0.55),
            math_min(1, b * 0.45 + 0.55),
            0.78 * math_max(0.55, fxScale))
    end
    if row.bloom then
        row.bloom:SetVertexColor(
            math_min(1, r * 0.65 + 0.35),
            math_min(1, g * 0.65 + 0.35),
            math_min(1, b * 0.65 + 0.35),
            0.42 * fxScale)
    end
    -- 底槽统一成施法条那套半透明玻璃：不跟条目颜色走，避免附魔/特效条一块深一块浅
    local cr, cg, cb = ST.GetClassGradient()
    row.track:SetVertexColor(cr * 0.14 + 0.06, cg * 0.14 + 0.06, cb * 0.14 + 0.08, 0.44)
end

local function RefreshRowFX(row)
    if not row then return end
    if row._isEngine and AurasRestricted() then return end
    local texOn = ST.IsFXEnabled and ST.IsFXEnabled("fx_barTexture")
    local fxScale = (ST.GetFXScale and ST.GetFXScale()) or 1.0
    local wantFill = (ST.GetBarFillTexture and ST.GetBarFillTexture(false)) or ST.TEX.FLAT
    if row.bar and row._appliedFillTex ~= wantFill then
        local ft = row.bar.GetStatusBarTexture and row.bar:GetStatusBarTexture() or nil
        if ft and ft.SetTexture then
            pcall(ft.SetTexture, ft, wantFill)
        else
            pcall(row.bar.SetStatusBarTexture, row.bar, wantFill)
        end
        row._appliedFillTex = wantFill
    end
    if row.sheen then
        pcall(row.sheen.SetShown, row.sheen, texOn == true)
    end
    local wantSpark = (ST.GetSparkTexture and ST.GetSparkTexture()) or ST.TEX.SPARK_SOFT
    if row.spark and row._appliedSparkTex ~= wantSpark then
        pcall(row.spark.SetTexture, row.spark, wantSpark)
        row._appliedSparkTex = wantSpark
    end
    local wantBloom = (ST.GetEdgeBloomTexture and ST.GetEdgeBloomTexture()) or ST.TEX.BAR_EDGE_BLOOM
    if row.bloom then
        if row._appliedBloomTex ~= wantBloom then
            pcall(row.bloom.SetTexture, row.bloom, wantBloom)
            row._appliedBloomTex = wantBloom
        end
        local showBloom = texOn == true and fxScale > 0
        if not row._isEngine and row.spark and row.spark.IsShown then
            local okS, spVis = pcall(row.spark.IsShown, row.spark)
            if okS and not F.IsSecret(spVis) then
                showBloom = showBloom and (spVis == true)
            end
        end
        pcall(row.bloom.SetShown, row.bloom, showBloom)
    end
    if row._lastRGB then
        PaintRow(row, row._lastRGB[1], row._lastRGB[2], row._lastRGB[3])
    end
    if row.flow and row.flow.Refresh then
        pcall(row.flow.Refresh, row.flow, row._innerRad)
    end
end

----------------------------------------------------------------------
-- 自绘条（武器附魔、兼容扫描模式下的特效、预览）
----------------------------------------------------------------------
local function AcquireRow(pool, parent, i)
    local row = pool[i]
    if row and row._gen ~= layoutGen then
        row.frame:Hide()
        row = nil
    end
    if not row then
        local f = CreateFrame("Frame", nil, parent)
        f:SetSize(layout.rowW, layout.h)
        f:EnableMouse(false)
        row = BuildRowRegions(f, layout)
        row.frame = f
        row._gen = layoutGen
        if row.flow then
            local fl = row.flow
            local ir = row._innerRad
            f:HookScript("OnShow", function() fl:SetEnabled(true, ir) end)
            f:HookScript("OnHide", function() fl:SetEnabled(false) end)
        end
        pool[i] = row
    end
    return row
end

-- 每帧都会调用：只在换了条目 / 颜色改过（rt.color 变化）时才重设文字与上色，不在每帧拼字符串
local function SetupRow(row, it)
    local isNew = (row._item ~= it)
    local refreshed = (not isNew) and it.exp and row._lastPulseExp and (it.exp - row._lastPulseExp) > 0.35
    if isNew then
        row._item = it
        row._sec = nil
        row._colorGen = nil
        row.name:SetText(it.label or "")
        if row.icon then row.icon:SetTexture(it.icon or 134400) end
        local st = F.PlainNumber(it.stacks, 0) or 0
        row.count:SetText(st > 1 and tostring(st) or "")
    end
    if row._colorGen ~= rt.color then
        row._colorGen = rt.color
        PaintRow(row, GetColor(it.colorKey))
    end
    if (isNew or refreshed) and not row._isEngine and not rt.preview
        and F.Motion and F.Motion.PlayProcPulse and row.frame then
        row._lastPulseExp = it.exp
        local r, g, b = GetColor(it.colorKey)
        F.Motion.PlayProcPulse(row.frame, {
            r = r, g = g, b = b,
            radius = row._innerRad or 4,
            peakAlpha = 0.26,
            throttle = 0.45,
        })
    elseif it.exp then
        row._lastPulseExp = it.exp
    end
end

local WP_TICK_KEY = "kkowoUI_WeaponProcs_Timer"

local function UseNativeRowTimer()
    return (ST and ST.IsFXEnabled and ST.IsFXEnabled("fx_timerBars")) == true
        and F.Motion ~= nil and type(F.Motion.ArmClientTimerBar) == "function"
        and _G.C_DurationUtil ~= nil and type(_G.C_DurationUtil.CreateDuration) == "function"
end

local function FillRow(row, it, now, useNative)
    local dur = (it.dur and it.dur > 0) and it.dur or 1
    local rem = (it.exp or now) - now
    if rem < 0 then rem = 0 end
    local val = math_min(rem, dur)
    if useNative then
        if (not row._nativeTimer) or row._armedExp ~= it.exp or row._armedDur ~= dur then
            local okArm = F.Motion.ArmClientTimerBar(row.bar, (it.exp or now) - dur, dur, false)
            if okArm then
                row._nativeTimer = true
                row._armedExp = it.exp
                row._armedDur = dur
                row._max = dur
            else
                row._nativeTimer = false
                row.bar:SetMinMaxValues(0, dur)
                row.bar:SetValue(val)
            end
        end
    else
        row._nativeTimer = false
        row._armedExp = nil
        if row._max ~= dur then
            row._max = dur
            row.bar:SetMinMaxValues(0, dur)
        end
        row.bar:SetValue(val)
    end
    local edgeOn = (val / dur) > 0.005 and (val / dur) < 0.995
    if row.spark then
        row.spark:SetShown(edgeOn)
    end
    if row.bloom then
        local fxOn = (ST.IsFXEnabled and ST.IsFXEnabled("fx_barTexture")) == true
            and ((ST.GetFXScale and ST.GetFXScale()) or 1) > 0
        row.bloom:SetShown(edgeOn and fxOn)
    end
    -- < 10s 按 0.1s 刷新（与施法条 / 追踪条同节奏）；>= 10s 每整秒最多刷新一次
    local key = (rem < 10) and math_floor(rem * 10 + 0.5) or (1000 + math_ceil(rem))
    if row._sec ~= key then
        row._sec = key
        local t = FormatRemain(rem)
        if row._t ~= t then
            row._t = t
            row.time:SetText(t)
        end
    end
    return rem
end

local function PlaceRows(pool, anchor, count, up)
    if pool._n == count and pool._gen == layoutGen and pool._up == up then return end
    pool._n, pool._gen, pool._up = count, layoutGen, up
    local step = layout.h + layout.spacing
    for i = 1, count do
        local row = pool[i]
        local f = row.frame
        f:ClearAllPoints()
        if up then
            f:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, (i - 1) * step)
        else
            f:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -(i - 1) * step)
        end
        f:Show()
    end
    for i = count + 1, #pool do
        if pool[i] then pool[i].frame:Hide() end
    end
end

local function HideRows(pool)
    for _, row in ipairs(pool) do row.frame:Hide() end
    pool._n = nil
end

----------------------------------------------------------------------
-- 武器附魔读取
----------------------------------------------------------------------
local ENCH_UNITS = {
    { "小时", 3600 }, { "分钟", 60 }, { "分", 60 }, { "秒", 1 },
    { "hour", 3600 }, { "hr", 3600 }, { "min", 60 }, { "sec", 1 },
}
local ENCH_SKIP_PREFIX = { "使用", "装备", "击中时", "Use:", "Equip:", "Chance on hit" }

-- 鼠标提示里的临时附魔行形如「致命毒药 V (29 分钟)」：去掉末尾带时间的括号，剩下的就是附魔名
local function ParseEnchantLine(text)
    local s = text:gsub("|c%x%x%x%x%x%x%x%x", "")
    s = s:gsub("|r", "")
    for _, p in ipairs(ENCH_SKIP_PREFIX) do
        if s:sub(1, #p) == p then return nil end
    end
    if s:find("冷却", 1, true) or s:lower():find("cooldown", 1, true) then return nil end
    local secs = nil
    for _ = 1, 3 do
        local head, inner = s:match("^(.-)%s*%(([^%(%)]*)%)%s*$")
        if not head then head, inner = s:match("^(.-)%s*（(.-)）%s*$") end
        if not head then break end
        local n = tonumber(inner:match("(%d+)") or "")
        if n and not secs then
            local low = inner:lower()
            for _, u in ipairs(ENCH_UNITS) do
                if low:find(u[1], 1, true) then
                    secs = n * u[2]
                    break
                end
            end
        end
        s = head
    end
    if secs and s ~= "" and #s <= 60 then return s, secs end
    return nil
end

local function TooltipEnchantLines(inv)
    local TI = _G.C_TooltipInfo
    if not (TI and TI.GetInventoryItem) then return nil end
    local ok, data = pcall(TI.GetInventoryItem, "player", inv)
    if not ok or F.IsSecret(data) or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
    local out = {}
    for _, line in ipairs(data.lines) do
        if type(line) == "table" then
            local text = F.PlainString(line.leftText, nil)
            local col = line.leftColor
            local green = true
            if type(col) == "table" and not F.IsSecret(col) then
                local cr, cg = F.PlainNumber(col.r, nil), F.PlainNumber(col.g, nil)
                if cr and cg then green = (cg > 0.7 and cr < 0.4) end
            end
            if text and green then
                local name, secs = ParseEnchantLine(text)
                if name then out[#out + 1] = { name = name, secs = secs } end
            end
        end
    end
    return out
end

-- 每把武器的附魔名只在附魔 ID 变化时读一次鼠标提示，按剩余时间最接近的行配对
local function ResolveEnchantNames(list)
    local byInv = {}
    for _, it in ipairs(list) do
        local canCache = (it.enchantID or 0) > 0
        local ck = it.inv .. ":" .. tostring(it.enchantID)
        local cached = canCache and enchNameCache[ck] or nil
        if cached ~= nil then
            -- false = 读过鼠标提示但没认出名称，不再反复读
            it.enchName = cached or nil
        else
            byInv[it.inv] = byInv[it.inv] or {}
            byInv[it.inv][#byInv[it.inv] + 1] = it
        end
    end
    for inv, items in pairs(byInv) do
        local lines = TooltipEnchantLines(inv)
        -- 这把武器只剩一个待认的附魔、提示里也只有一行候选：直接对上（提示里的分钟数是取整显示的）
        local single = lines and #lines == 1 and #items == 1
        for _, it in ipairs(items) do
            local bestI, bestD = nil, nil
            if single then
                bestI = 1
            elseif lines then
                for i, ln in ipairs(lines) do
                    local d = math_abs(ln.secs - it.left)
                    if d <= math_max(120, it.left * 0.15) and (not bestD or d < bestD) then
                        bestI, bestD = i, d
                    end
                end
            end
            local canCache = (it.enchantID or 0) > 0
            local ck = inv .. ":" .. tostring(it.enchantID)
            if bestI then
                it.enchName = lines[bestI].name
                if canCache then enchNameCache[ck] = it.enchName end
                table_remove(lines, bestI)
            elseif lines and #lines > 0 then
                if canCache then enchNameCache[ck] = false end
            end
        end
    end
end

local function ReadEnchants()
    local out = {}
    local seen = {}
    local seenSlotKind = {}
    local function AddEnchant(slot, inv, weapon, kind, eid, leftSec, charges, icon)
        if not (leftSec and leftSec > 0) then return end
        local idNum = eid or 0
        local k1 = slot .. ":" .. kind .. ":" .. tostring(idNum)
        local k2 = slot .. ":" .. tostring(idNum)
        local kSK = slot .. ":" .. kind
        if seen[k1] or (idNum > 0 and seen[k2]) or (idNum == 0 and seenSlotKind[kSK]) then return end
        -- 双路探针同一武器槽位有一方返回 enchantID==0 且剩余时间近似相同时去重
        for _, ex in ipairs(out) do
            if ex.slot == slot then
                local sameId = (idNum > 0 and ex.enchantID == idNum)
                local zeroNear = (idNum == 0 or ex.enchantID == 0) and math_abs((ex.left or 0) - leftSec) <= 5
                if sameId or zeroNear then return end
            end
        end
        seen[k1] = true
        seenSlotKind[kSK] = true
        if idNum > 0 then seen[k2] = true end
        out[#out + 1] = {
            slot = slot, inv = inv, weapon = weapon,
            kind = kind,
            enchantID = idNum,
            left = leftSec,
            charges = charges or 0,
            icon = icon,
        }
    end

    -- 1) 无限服主通路：C_Item.GetWeaponEnchantInfo（同时返回临时附魔与萨满/盗贼灌注）
    local CI = _G.C_Item
    local WS = _G.Enum and _G.Enum.WeaponSlot
    local ET = _G.Enum and _G.Enum.ItemEnchantType
    if CI and CI.GetWeaponEnchantInfo then
        for _, w in ipairs(WEAPONS) do
            local wsv = (WS and WS[w.ws] ~= nil) and WS[w.ws] or w.wsIdx
            if wsv ~= nil then
                local ok, list = pcall(CI.GetWeaponEnchantInfo, wsv)
                if ok and not F.IsSecret(list) and type(list) == "table" then
                    for _, e in ipairs(list) do
                        if type(e) == "table" and not F.IsSecret(e) then
                            -- 无限服 C_Item.GetWeaponEnchantInfo(wsv) 返回的 slotID 为 Enum.WeaponSlot (0/1/2) 而非装备槽位 (16/17/18)
                            local eSlot = F.PlainNumber(e.slotID, nil)
                            if not eSlot or eSlot == w.inv or eSlot == wsv or eSlot == w.wsIdx then
                                local has = e.hasEnchant
                                local leftMs = F.PlainNumber(e.timeLeft, nil) or F.PlainNumber(e.timeRemaining, nil)
                                if not F.IsSecret(has) and has == true and leftMs and leftMs > 0 then
                                    local et = F.PlainNumber(e.enchantType, nil)
                                    local imbue = ET ~= nil and ET.Imbue ~= nil and et ~= nil and et == ET.Imbue
                                    AddEnchant(
                                        w.slot, w.inv, w.label,
                                        imbue and "imbue" or "temp",
                                        F.PlainNumber(e.enchantID, 0) or 0,
                                        leftMs / 1000,
                                        F.PlainNumber(e.charges, 0) or 0,
                                        PlainIcon(e.enchantIconID)
                                    )
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 2) 补齐通路：C_PaperDollInfo.GetTemporaryEnchantmentInfo（暴雪原生 AuraContainer 武器附魔同源接口）
    local PD = _G.C_PaperDollInfo
    if PD and PD.GetTemporaryEnchantmentInfo then
        for _, w in ipairs(WEAPONS) do
            local ok, info = pcall(PD.GetTemporaryEnchantmentInfo, w.inv)
            if ok and type(info) == "table" and not F.IsSecret(info) then
                local hasExp = info.hasExpirationTime
                local leftMs = F.PlainNumber(info.remainingTimeMs, nil)
                local expTime = F.PlainNumber(info.expirationTime, nil)
                local leftSec = (leftMs and leftMs > 0) and (leftMs / 1000)
                    or (expTime and expTime > GetTime() and (expTime - GetTime()))
                    or nil
                local expOK = (hasExp == nil) or ((not F.IsSecret(hasExp)) and hasExp == true)
                if expOK and leftSec and leftSec > 0 then
                    AddEnchant(
                        w.slot, w.inv, w.label,
                        "temp",
                        F.PlainNumber(info.enchantID, 0) or 0,
                        leftSec,
                        F.PlainNumber(info.chargesRemaining, 0) or 0,
                        nil
                    )
                end
            end
        end
    end

    -- 3) 经典全局兜底：GetWeaponEnchantInfo（以上两路均未读到时补底）
    if #out == 0 and _G.GetWeaponEnchantInfo then
        local ok, hasMH, mhExp, mhCh, mhID, hasOH, ohExp, ohCh, ohID, hasR, rExp, rCh, rID = pcall(_G.GetWeaponEnchantInfo)
        if ok then
            local raw = {
                { WEAPONS[1], hasMH, mhExp, mhCh, mhID },
                { WEAPONS[2], hasOH, ohExp, ohCh, ohID },
                { WEAPONS[3], hasR, rExp, rCh, rID },
            }
            for _, t in ipairs(raw) do
                local w, has, exp = t[1], t[2], F.PlainNumber(t[3], nil)
                if not F.IsSecret(has) and has and exp and exp > 0 then
                    AddEnchant(
                        w.slot, w.inv, w.label,
                        "temp",
                        F.PlainNumber(t[5], 0) or 0,
                        exp / 1000,
                        F.PlainNumber(t[4], 0) or 0,
                        nil
                    )
                end
            end
        end
    end
    return out
end

-- 登录时已有的附魔不知道总时长：按常见时长档位（1/5/10/15/30/60/120 分钟）取整，进度条才不会从满格开始
local DURATION_BUCKETS = { 60, 300, 600, 900, 1800, 3600, 7200 }
local function BucketTotal(left)
    for _, b in ipairs(DURATION_BUCKETS) do
        if left <= b + 5 then return b end
    end
    return left
end

local function InvTexture(inv)
    if not _G.GetInventoryItemTexture then return nil end
    local ok, tex = pcall(_G.GetInventoryItemTexture, "player", inv)
    return ok and PlainIcon(tex) or nil
end

local function RefreshEnchants()
    local now = GetTime()
    local list = ReadEnchants()
    ResolveEnchantNames(list)
    for k in pairs(enchItems) do enchItems[k] = nil end
    -- 登录 / 过图后的头几秒读到的附魔是「早就涂上的」，总时长未知；之后新出现的才是刚涂上的
    local settled = (now - enchSessionStart) > 5
    for _, it in ipairs(list) do
        local tk = it.slot .. it.kind
        local exp = now + it.left
        local tr = enchTrack[tk]
        -- 同一个附魔：ID 相同且到期时间没有往后跳（重新涂抹会让到期时间变晚）。
        -- 读不到的附魔条目不删：过图时接口可能短暂返回空，回来后仍按原总时长续上
        local same = tr ~= nil and tr.id == it.enchantID and exp <= tr.exp + 3
        if not same then
            tr = { id = it.enchantID, total = settled and it.left or BucketTotal(it.left) }
            enchTrack[tk] = tr
        end
        tr.exp = exp
        if it.left > tr.total then tr.total = it.left end
        local kindLabel = (it.kind == "imbue") and "武器灌注" or "临时附魔"
        local label = it.weapon .. " · " .. (it.enchName or kindLabel)
        if it.charges and it.charges > 0 then label = label .. " ×" .. it.charges end
        enchItems[#enchItems + 1] = {
            label = label,
            icon = it.icon or InvTexture(it.inv),
            colorKey = "ench_" .. it.slot .. "_" .. ((it.kind == "imbue" and it.slot ~= "rg") and "imbue" or "temp"),
            exp = exp, dur = tr.total,
            order = (it.slot == "mh" and 1 or (it.slot == "oh" and 2 or 3)) * 10 + (it.kind == "imbue" and 0 or 1),
        }
    end
    table_sort(enchItems, function(a, b) return a.order < b.order end)
end

----------------------------------------------------------------------
-- 光环扫描（未受限时）：兼容模式下画特效条；引擎模式下只做「按名称识别 ID」与「最近出现的 Buff」列表
----------------------------------------------------------------------
local function RememberRecent(sid, name, icon, dur)
    if recent[sid] then
        recent[sid].t = GetTime()
        return
    end
    recent[sid] = { id = sid, name = name, icon = icon, dur = dur, t = GetTime() }
    recentOrder[#recentOrder + 1] = sid
    if #recentOrder > MAX_RECENT then
        local old = table_remove(recentOrder, 1)
        recent[old] = nil
    end
end

----------------------------------------------------------------------
-- 2D 醒目学派色特效飘字（0 OnUpdate 原生 AnimationGroup + 解锁静默）
--   1) 精准实时飘字：自身 Buff / 目标减益新触发、技能亮灯、施法触发事件（副本/野外全场景零误报）
--   2) 灼热武器等直伤附魔脱战战报：脱战瞬间利用 C_DamageMeter 解秘精准汇总触发总伤（副本可用）
--   3) 可选实验开关（默认关）：仅单人野外 + 非火系 + 武器附魔灼热时，借 UNIT_COMBAT 火伤近似飘出橙红伤害
----------------------------------------------------------------------
local floatPool = { next = 0 }
local lastProcFloatAt = {}
local activeAuraSnapshot = {}

local function ResolveProcSchoolRGB(entry)
    local api = _G.kkowoUI_TooltipAPI
    if api and type(api.SchoolColor) == "function" and entry and entry.school then
        local ok, r, g, b = pcall(api.SchoolColor, entry.school)
        if ok and not F.IsSecret(r) and type(r) == "number" then
            return r, g, b
        end
    end
    if entry and entry.key then
        local r, g, b = GetColor(entry.key)
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            return r, g, b
        end
    end
    return 1.00, 0.72, 0.28
end

local function StopFloatPool()
    -- floatPool 同时含 next（数字游标）与数字槽位；pairs 会遍历到 next=0，直接索引会报错，
    -- 导致 OnDisable 在 StopFloatPool 中断、后续引擎流光/容器清理全部跳过。
    -- 遍历固定容量 1..6，不能只到 next：游标回绕后 next 可能小于已创建的最大槽位，
    -- 那样解锁/停用会漏停 2~5 号飘字，残留动画正好违反「解锁静默」。
    for i = 1, 6 do
        local slot = floatPool[i]
        if type(slot) == "table" then
            if slot.ag then pcall(slot.ag.Stop, slot.ag) end
            if slot.frame then pcall(slot.frame.Hide, slot.frame) end
        end
    end
end

local FLOAT_SCHOOL_RGB = {
    fire = { 1.00, 0.44, 0.16 },
    shadow = { 0.72, 0.44, 0.98 },
    frost = { 0.34, 0.80, 0.98 },
    nature = { 0.38, 0.88, 0.56 },
    holy = { 1.00, 0.86, 0.42 },
    arcane = { 0.76, 0.62, 1.00 },
}

local function PopProcFloatText(label, r, g, b, fmt, secretArg, bypassToggle)
    if not mod._active then return false end
    if not bypassToggle and mod:GetDB().procTextEnabled == false then return false end
    if F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked() then return false end
    if type(r) == "string" then
        local c = FLOAT_SCHOOL_RGB[r:lower()] or { 1.00, 0.72, 0.28 }
        if type(g) == "string" and g ~= "" then
            label = tostring(label or "") .. " " .. g
        end
        r, g, b = c[1], c[2], c[3]
    end
    floatPool.next = (floatPool.next % 6) + 1
    local slot = floatPool[floatPool.next]
    if not slot then
        local f = CreateFrame("Frame", nil, _G.UIParent)
        f:SetSize(280, 26)
        f:SetFrameStrata("HIGH")
        f:SetFrameLevel(40)
        f:EnableMouse(false)
        local fs = f:CreateFontString(nil, "OVERLAY")
        fs:SetPoint("CENTER", f, "CENTER", 0, 0)
        if ST and ST.ApplyText then
            ST.ApplyText(fs, 16, 1, 1, 1, 1)
        elseif F.Theme and F.Theme.ApplyFont then
            F.Theme.ApplyFont(fs, 16, "OUTLINE", 1, 1, 1, 1)
        end
        local ag = f:CreateAnimationGroup()
        local mv = ag:CreateAnimation("Translation")
        mv:SetOrder(1); mv:SetDuration(1.35); mv:SetOffset(0, 42); mv:SetSmoothing("OUT")
        local fadeIn = ag:CreateAnimation("Alpha")
        fadeIn:SetOrder(1); fadeIn:SetDuration(0.14); fadeIn:SetFromAlpha(0); fadeIn:SetToAlpha(1)
        local fadeOut = ag:CreateAnimation("Alpha")
        fadeOut:SetOrder(1); fadeOut:SetStartDelay(0.75); fadeOut:SetDuration(0.60); fadeOut:SetFromAlpha(1); fadeOut:SetToAlpha(0)
        ag:SetScript("OnFinished", function() f:Hide() end)
        slot = { frame = f, text = fs, ag = ag }
        floatPool[floatPool.next] = slot
    end
    local anchorY = 128 + ((floatPool.next % 3) * 24)
    local anchorX = ((floatPool.next % 2 == 0) and 14 or -14)
    slot.frame:ClearAllPoints()
    slot.frame:SetPoint("CENTER", _G.UIParent, "CENTER", anchorX, anchorY)
    slot.text:SetTextColor(r or 1, g or 0.72, b or 0.28, 1)
    if fmt and type(secretArg) ~= "nil" then
        pcall(slot.text.SetFormattedText, slot.text, fmt, secretArg)
    else
        slot.text:SetText(tostring(label or ""))
    end
    slot.ag:Stop()
    slot.frame:SetAlpha(1)
    slot.frame:Show()
    slot.ag:Play()
    return true
end

mod.PopProcFloatText = PopProcFloatText

local function TriggerProcFloatIfNew(entry, keyTag)
    if not (entry and entry.enabled) then return end
    local now = GetTime()
    local k = keyTag or entry.key
    if (now - (lastProcFloatAt[k] or 0)) < 1.2 then return end
    lastProcFloatAt[k] = now
    local r, g, b = ResolveProcSchoolRGB(entry)
    PopProcFloatText(entry.label, r, g, b)
end

local function IsSoloNonFireWithFieryEnchant()
    if mod:GetDB().fierySoloApprox ~= true then return false end
    if type(_G.IsInGroup) == "function" then
        local okG, inGrp = pcall(_G.IsInGroup)
        if not okG or F.IsSecret(inGrp) or inGrp == true then return false end
    end
    if type(_G.GetInstanceInfo) == "function" then
        local okI, _, iType = pcall(_G.GetInstanceInfo)
        local cleanType = okI and F.PlainString(iType, "none") or nil
        if not okI or not cleanType or cleanType ~= "none" then return false end
    end
    local cls = F.GetPlayerClass()
    if cls == "MAGE" or cls == "WARLOCK" or cls == "SHAMAN" then return false end
    local now = GetTime()
    if rt.fieryEnchantCache ~= nil and (now - (rt.fieryEnchantCacheAt or 0)) < 10 then
        return rt.fieryEnchantCache
    end
    -- 检测主/副手武器鼠标提示是否含「灼热武器」/「Fiery」永久附魔（10s 缓存，避免每次火伤重扫）
    local TI = _G.C_TooltipInfo
    if not (TI and TI.GetInventoryItem) then return false end
    local found = false
    for _, inv in ipairs({ 16, 17 }) do
        local ok, data = pcall(TI.GetInventoryItem, "player", inv)
        if ok and type(data) == "table" and not F.IsSecret(data) and type(data.lines) == "table" then
            for _, ln in ipairs(data.lines) do
                local t = type(ln) == "table" and F.PlainString(ln.leftText, nil) or nil
                if t and (t:find("灼热武器", 1, true) or t:find("Fiery Weapon", 1, true) or t:find("烈焰武器", 1, true)) then
                    found = true
                    break
                end
            end
        end
        if found then break end
    end
    rt.fieryEnchantCache = found
    rt.fieryEnchantCacheAt = now
    return found
end

local function ReportPostCombatInstantProcs()
    if not (mod._active and mod:GetDB().fieryCombatSummary ~= false) then return end
    local now = GetTime()
    if (now - (rt.lastCombatSummaryAt or 0)) < 1.0 then return end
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
                    rt.lastCombatSummaryAt = now
                    local col = info.color
                    local msg = string_format("%s · 本场总伤 %s", info.label, F.FormatShortNumber(total))
                    PopProcFloatText(msg, col[1], col[2], col[3], nil, nil, true)
                end
            end
        end
    end
end

local function IsTargetAliveSafe()
    if not _G.UnitExists then return false end
    local okE, ex = pcall(_G.UnitExists, "target")
    if not (okE and not F.IsSecret(ex) and ex == true) then return false end
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "target")
        if okD and not F.IsSecret(dead) and dead == true then return false end
    end
    return true
end

local function IsTargetHostileAliveSafe()
    if not IsTargetAliveSafe() then return false end
    if _G.UnitCanAssist then
        local okA, canAssist = pcall(_G.UnitCanAssist, "player", "target", true, true)
        if okA and not F.IsSecret(canAssist) and canAssist == true then
            return false
        end
    elseif _G.UnitIsFriend then
        local okF, isFriend = pcall(_G.UnitIsFriend, "player", "target")
        if okF and not F.IsSecret(isFriend) and isFriend == true then
            return false
        end
    end
    return true
end

local function MatchEntryByAlias(name, unit)
    if type(name) ~= "string" or name == "" then return nil end
    local low = name:lower()
    for _, rec in ipairs(aliasEntries) do
        local e = rec.entry
        if e and e.enabled and (e.unit or "player") == unit then
            for _, needle in ipairs(rec.needles) do
                if low:find(needle, 1, true) then
                    return e
                end
            end
        end
    end
    return nil
end

do
    local function SortScanFound(a, b)
        local order = rt.scanOrder
        local oa, ob = order[a.entry] or 99, order[b.entry] or 99
        if oa ~= ob then return oa < ob end
        return a.exp < b.exp
    end
    local function ScanUnitFilter(get, unit, filter)
        local found = rt.scanFound
        local seenNow = rt.scanSeen
        local pool = rt.scanPool
        for i = 1, 40 do
            local ok, a = pcall(get, unit, i, filter)
            if not ok then return false end
            if not a then break end
            if type(a) == "table" and not F.IsSecret(a) then
                local sid = F.PlainNumber(a.spellId, nil)
                local name = F.PlainString(a.name, nil)
                local dur = F.PlainNumber(a.duration, nil)
                local exp = F.PlainNumber(a.expirationTime, nil)
                if unit == "player" and sid and dur and dur > 0 and dur <= 180 then
                    RememberRecent(sid, name, PlainIcon(a.icon), dur)
                end
                local e = (sid and idIndex[sid]) or (name and nameIndex[name]) or (name and MatchEntryByAlias(name, unit)) or nil
                if e and e.enabled and (e.unit or "player") == unit and not e.instantProc then
                    if sid and not e.ids[sid] then Learn(e, sid) end
                    if dur and exp and dur > 0 then
                        local snapKey = e.key .. ":" .. tostring(math_floor(exp + 0.5))
                        seenNow[snapKey] = true
                        if not activeAuraSnapshot[snapKey] then
                            TriggerProcFloatIfNew(e, snapKey)
                        end
                        local idx = #found + 1
                        local item = pool[idx]
                        if not item then
                            item = {}
                            pool[idx] = item
                        end
                        item.entry = e
                        item.label = e.label
                        item.colorKey = e.key
                        item.icon = PlainIcon(a.icon) or e.icon
                        item.stacks = F.PlainNumber(a.applications, 0) or 0
                        item.exp = exp
                        item.dur = dur
                        found[idx] = item
                    end
                end
            end
        end
        return true
    end
    rt._sortScanFound = SortScanFound
    rt._scanUnitFilter = ScanUnitFilter
end

local function ScanAuras()
    if AurasRestricted() then return false end
    local CU = _G.C_UnitAuras
    local get = CU and CU.GetAuraDataByIndex
    if not get then return false end
    local found = rt.scanFound
    local seenNow = rt.scanSeen
    local order = rt.scanOrder
    local perEntry = rt.scanPerEntry
    for i = #found, 1, -1 do found[i] = nil end
    for k in pairs(seenNow) do seenNow[k] = nil end

    if not rt._scanUnitFilter(get, "player", "HELPFUL") then return false end
    if IsTargetHostileAliveSafe() then
        rt._scanUnitFilter(get, "target", "HARMFUL")
    end
    for k in pairs(activeAuraSnapshot) do
        if not seenNow[k] then activeAuraSnapshot[k] = nil end
    end
    for k in pairs(seenNow) do activeAuraSnapshot[k] = true end
    -- 兼容模式：按条目顺序排，同一条目最多两条（全复用静态缓冲表，零 GC）
    for k in pairs(order) do order[k] = nil end
    for i = 1, #entries do order[entries[i]] = i end
    if #found > 1 then
        table_sort(found, rt._sortScanFound)
    end
    for i = #scanItems, 1, -1 do scanItems[i] = nil end
    for k in pairs(perEntry) do perEntry[k] = nil end
    for i = 1, #found do
        local it = found[i]
        local n = (perEntry[it.entry] or 0) + 1
        perEntry[it.entry] = n
        if n <= MAX_PER_ENTRY then scanItems[#scanItems + 1] = it end
    end
    return true
end

----------------------------------------------------------------------
-- 引擎光环容器（EllesmereUI AuraKit）
----------------------------------------------------------------------
local function EngineAvailable()
    local AK = GetAK()
    return AK ~= nil and type(AK.CreateContainerShell) == "function"
        and type(AK.AddGroupToContainer) == "function"
        and type(AK.FinishContainer) == "function"
        and type(AK.styles) == "table"
end

local function EngineActiveForUnit(unit)
    if unit == "target" then return engine.targetContainer ~= nil end
    return engine.container ~= nil
end

local function EngineActive()
    return engine.container ~= nil or engine.targetContainer ~= nil
end

engine.StopRowFlow = function(row)
    local fl = row and row.flow
    if not fl or not fl.SetEnabled then return end
    -- 只走 Motion 的公开启停接口；不直接改动画组/内部 mover，避免与 EUI 动画状态机抢控制权报错
    pcall(fl.SetEnabled, fl, false)
end

local function ReleaseEngine()
    local c = engine.container
    local tc = engine.targetContainer
    engine.container = nil
    engine.targetContainer = nil
    engine.targetCap = nil
    for i = #engine.targetGroupKeys, 1, -1 do engine.targetGroupKeys[i] = nil end
    engine.hiddenForPreview = false
    for row in pairs(engineRows) do
        engine.StopRowFlow(row)
        engineRows[row] = nil
    end
    local AK = GetAK()
    for k, styleKey in pairs(engine.styleKeys) do
        if AK and type(AK.styles) == "table" then AK.styles[styleKey] = nil end
        engine.styleKeys[k] = nil
    end
    for _, cont in ipairs({ c, tc }) do
        if cont then
            local targetCont = cont
            local function doRelease()
                local akNow = GetAK()
                if akNow and akNow.ReleaseContainer then
                    pcall(akNow.ReleaseContainer, targetCont)
                elseif targetCont.Hide then
                    pcall(targetCont.Hide, targetCont)
                end
            end
            if _G.InCombatLockdown and _G.InCombatLockdown() and F.CombatDefer then
                F.CombatDefer("kkowoUI_WP_Release_" .. tostring(targetCont), doRelease)
            else
                doRelease()
            end
        end
    end
end

-- 12.1 引擎约束：目标容器不会随 PLAYER_TARGET_CHANGED 自动重扫，且对友方可协助目标会跳过 HARMFUL 的 includeSpellIDs 白名单；
-- 与 EUI UnitFrames_AuraContainers 同法：友方/无目标/死目标时把各组上限置 0（IncGate），敌对存活目标时恢复上限并主动 UpdateAllAuras。
local function RefreshTargetEngineContainer(forceUpdate)
    local tc = engine.targetContainer
    if not tc then return end
    local AK = GetAK()
    local allow = IsTargetHostileAliveSafe()
    local wantCap = allow and MAX_PER_ENTRY or 0
    local capChanged = (engine.targetCap ~= wantCap)
    if capChanged or forceUpdate then
        engine.targetCap = wantCap
        for _, gKey in ipairs(engine.targetGroupKeys) do
            if AK and type(AK.SetGroupCap) == "function" then
                pcall(AK.SetGroupCap, tc, gKey, wantCap)
            elseif tc.SetAuraGroupMaxFrameCount then
                pcall(tc.SetAuraGroupMaxFrameCount, tc, gKey, wantCap)
            end
        end
    end
    if allow and not engine.hiddenForPreview and (capChanged or forceUpdate) and tc.UpdateAllAuras then
        pcall(tc.UpdateAllAuras, tc)
    end
end

local function RefreshAllEngineContainers()
    local c = engine.container
    if c and not engine.hiddenForPreview and c.UpdateAllAuras then
        pcall(c.UpdateAllAuras, c)
    end
    RefreshTargetEngineContainer(true)
end

-- 引擎按钮的创建窗口：此刻按钮子框体可读写，之后（光环受限时）一律被引擎拒绝
local function EngineInitButton(button, d, style)
    local ok, err = pcall(function()
        local AK = GetAK()
        local L = style.kkLayout
        if button.SetMouseClickEnabled then button:SetMouseClickEnabled(false) end
        if button.SetMouseMotionEnabled then button:SetMouseMotionEnabled(false) end
        local row = BuildRowRegions(button, L, true)
        d.kkRow = row
        engineRows[row] = true
        PaintRow(row, GetColor(style.kkEntryKey))
        row.name:SetText(style.kkLabel or "")
        if row.icon then
            if row.icon.SetBlockingLoadsRequested then pcall(row.icon.SetBlockingLoadsRequested, row.icon, true) end
            row.icon:SetTexture(style.kkIcon or 134400)
            if row._iconMaskRad and row._iconMaskRad > 0 and button.CreateMaskTexture then
                local m = button:CreateMaskTexture()
                m:SetAllPoints(row.icon)
                if not (ST and ST.SetWholeIconMask and ST.SetWholeIconMask(m, row._iconMaskRad, row._iconW or 16, row._iconH or 16, 0)) then
                    ApplyShape(m, row._iconMaskRad, "CLAMPTOBLACKADDITIVE")
                end
                -- 引擎按钮严禁走 ST.AttachCustomMask（会给 button 挂 OnShow/OnSizeChanged 导致 SetShown(secret) 报错）；
                -- 与 EllesmereUI AuraKit 同法：在创建窗口内直接绑定无 9 宫格切片的 64x64 整图遮罩。
                pcall(row.icon.AddMaskTexture, row.icon, m)
            end
            pcall(button.SetIcon, button, row.icon)
        end
        local E = _G.Enum
        local remDir = E and E.StatusBarTimerDirection and E.StatusBarTimerDirection.RemainingTime or nil
        local immInterp = E and E.StatusBarInterpolation and E.StatusBarInterpolation.Immediate or nil
        -- 多级探测（完整参数 -> 仅 direction -> 空表 -> 裸调用）；与 EUI 全部 SetDurationBar 实现一致，不叠加冲突的 SetDurationCooldown
        local okBar = false
        if button.SetDurationBar then
            if immInterp ~= nil or remDir ~= nil then
                local fullOpts = {}
                if immInterp ~= nil then fullOpts.interpolation = immInterp end
                if remDir ~= nil then fullOpts.direction = remDir end
                okBar = pcall(button.SetDurationBar, button, row.bar, fullOpts)
            end
            if not okBar and remDir ~= nil then
                okBar = pcall(button.SetDurationBar, button, row.bar, { direction = remDir })
            end
            if not okBar then okBar = pcall(button.SetDurationBar, button, row.bar, {}) end
            if not okBar then okBar = pcall(button.SetDurationBar, button, row.bar) end
        end
        if not okBar then
            engine.barUnsupported = true
            engine.initErr = "原生计时接口不可用（已自动回退扫描模式）"
        end
        local fmt = GetProcDurationFormatter(AK)
        if AK.SetDurationTextSafe and AK.BuildDurationTextOpts then
            -- AuraKit 签名：BuildDurationTextOpts(formatter, colorCurve, updateInterval)
            AK.SetDurationTextSafe(button, row.time, AK.BuildDurationTextOpts(fmt, nil, AK.DECIMAL_UPDATE_INTERVAL or 0.1))
        else
            pcall(button.SetDurationText, button, row.time, { textFormatter = fmt })
        end
        if button.SetApplicationCount then pcall(button.SetApplicationCount, button, row.count, {}) end
    end)
    if not ok then engine.initErr = tostring(err) end
end

-- AuraKit 重新套用样式时（只在光环未受限时执行；受限时它自己推迟到解除后）同步颜色与流光材质
local function EngineApplyExtra(button, d, style)
    if d and d.kkRow and style and style.kkEntryKey then
        PaintRow(d.kkRow, GetColor(style.kkEntryKey))
        RefreshRowFX(d.kkRow)
    end
end

local function EngineFingerprint(list)
    local parts = { layout.fp }
    for _, e in ipairs(list) do
        local ids = {}
        for _, id in ipairs(e.idList) do ids[#ids + 1] = id end
        table_sort(ids)
        parts[#parts + 1] = e.key .. "=" .. table.concat(ids, ",") .. "=" .. tostring(e.label)
    end
    return table.concat(parts, "|")
end

local function BuildEngine()
    if not mod._active or engine.failed or not EngineAvailable() or not procAnchor then return end
    local playerList, targetList = {}, {}
    for _, e in ipairs(entries) do
        if e.enabled and e.idList[1] and not e.instantProc then
            if e.unit == "target" then
                targetList[#targetList + 1] = e
            else
                playerList[#playerList + 1] = e
            end
        end
    end
    local allList = {}
    for _, e in ipairs(playerList) do allList[#allList + 1] = e end
    for _, e in ipairs(targetList) do allList[#allList + 1] = e end
    local fp = EngineFingerprint(allList)
    if (engine.container or engine.targetContainer) and engine.fp == fp then return end
    ReleaseEngine()
    engine.fp = fp
    if #allList == 0 then return end

    local AK = GetAK()
    local L = layout
    local corner = L.up and "BOTTOMLEFT" or "TOPLEFT"
    engine.gen = engine.gen + 1
    engine.initErr = nil
    engine.barUnsupported = nil
    local function BuildUnitContainer(unit, filterTbl, list, yOffset)
        local container = AK.CreateContainerShell(procAnchor, {
            point = { corner, procAnchor, corner, 0, yOffset or 0 },
        })
        if container.SetSize then pcall(container.SetSize, container, L.rowW, L.h) end
        local FlowDir = _G.AnchorUtil and _G.AnchorUtil.FlowDirection
        local useVerticalAxis = (container.SetFlowLayoutAxis ~= nil)
            and (_G.AnchorUtil ~= nil and _G.AnchorUtil.FlowLayoutAxis ~= nil)
        if AK.SetContainerAxis then
            pcall(AK.SetContainerAxis, container, useVerticalAxis)
        end
        local containerLayout = {
            anchorPoint = corner,
            padding = { 0, 0, 0, 0 },
            growthH = FlowDir and FlowDir.Right or nil,
            growthV = FlowDir and (L.up and FlowDir.Up or FlowDir.Down) or nil,
        }
        if not useVerticalAxis then
            containerLayout.rowWidth = L.rowW + 0.4
        end
        AK.ApplyContainerLayout(container, containerLayout)
        local SM, SD = _G.AuraContainerSortMethod, _G.AuraContainerSortDirection
        local sortMethod = SM and SM.ExpirationOnly or nil
        local sortDir = SD and SD.Reverse or nil
        for idx, e in ipairs(list) do
            local styleKey = "kkowoUI_wp_" .. e.key .. "_" .. engine.gen
            AK.styles[styleKey] = {
                noRegions = true,
                width = L.rowW,
                height = L.h,
                applyExtra = EngineApplyExtra,
                kkEntryKey = e.key,
                kkLabel = e.label,
                kkIcon = e.icon,
                kkLayout = L,
            }
            engine.styleKeys[e.key] = styleKey
            local ids = {}
            for _, id in ipairs(e.idList) do ids[id] = true end
            local gKey = "kk_" .. e.key
            if unit == "target" then
                engine.targetGroupKeys[#engine.targetGroupKeys + 1] = gKey
            end
            local entryLayout = {
                elementWidth = L.rowW,
                elementHeight = L.h,
                elementSpacing = L.spacing,
                lineSpacing = L.spacing,
                groupSpacing = 0,
                groupLineSpacing = L.spacing,
                layoutIndex = idx,
            }
            AK.AddGroupToContainer(container, {
                key = gKey,
                filter = filterTbl,
                maxFrameCount = MAX_PER_ENTRY,
                sortMethod = sortMethod,
                sortDirection = sortDir,
                candidateFilters = { includeSpellIDs = ids },
                style = styleKey,
                extraInit = EngineInitButton,
                layout = entryLayout,
            })
            if container.SetAuraGroupLayout then
                pcall(container.SetAuraGroupLayout, container, gKey, entryLayout)
            end
        end
        if container.SetEnabled then pcall(container.SetEnabled, container, true) end
        AK.FinishContainer(container, unit)
        return container
    end

    local ok, err = pcall(function()
        if #playerList > 0 then
            engine.container = BuildUnitContainer("player", { "HELPFUL" }, playerList, 0)
        end
        if #targetList > 0 then
            local tY = (#playerList > 0) and ((L.up and 1 or -1) * (L.h + L.spacing)) or 0
            engine.targetContainer = BuildUnitContainer("target", { "HARMFUL" }, targetList, tY)
        end
    end)
    if not ok or engine.barUnsupported then
        local combatTransient = (not engine.barUnsupported) and (_G.InCombatLockdown and _G.InCombatLockdown())
        ReleaseEngine()
        engine.fp = nil
        if combatTransient then
            engine.retryOnOOC = true
            F.RunOutOfCombat("kkowoUI_WeaponProcs_Engine", BuildEngine)
        else
            engine.failed = true
            if not ok then
                F.Print("|cffe05263武器特效已切换兼容模式，战斗中部分新触发可能延迟显示。|r " .. tostring(err))
            end
        end
    else
        engine.retryOnOOC = nil
        RefreshTargetEngineContainer(true)
        if engine.initErr then
            F.PrintOnce("kkowoUI_wp_initErr", "|cffe05263武器特效条初始化失败，请重载界面重试：|r" .. engine.initErr)
        end
    end
    if mod.SyncEngineVisibility then mod.SyncEngineVisibility() end
end

-- 尾随防抖：连续改动（拖滑块、连续识别到 ID）只在停下 0.35 秒后重建一次。
-- 每次重建都会新建一批引擎按钮（框体无法销毁），所以绝不能每一步都建
local engineBuildToken = 0
local structuralToken = 0
function mod:ScheduleEngineBuild()
    engineBuildToken = engineBuildToken + 1
    local my = engineBuildToken
    _G.C_Timer.After(0.35, function()
        if my ~= engineBuildToken then return end
        if mod._active then BuildEngine() end
    end)
end

local function RestyleEngine()
    local AK = GetAK()
    if not (AK and (engine.container or engine.targetContainer)) then return end
    for _, styleKey in pairs(engine.styleKeys) do
        if AK.RestyleSoon then
            pcall(AK.RestyleSoon, styleKey)
        elseif AK.Restyle and not AurasRestricted() then
            pcall(AK.Restyle, styleKey)
        end
    end
end

----------------------------------------------------------------------
-- 显示与刷新
----------------------------------------------------------------------
local function EnchantVisible(it, now)
    local mode = mod:GetDB().enchantMode or "always"
    if mode == "off" then return false end
    if mode == "combat" then return inCombat end
    if mode == "low" then
        local lim = (F.PlainNumber(mod:GetDB().enchantLowMinutes, 5) or 5) * 60
        return (it.exp - now) <= lim
    end
    return true
end

local visibleEnch = {}
local fallbackProcItems = {}
local function CurrentProcItems()
    if previewItems then return previewItems.procs end
    if engine.container and engine.targetContainer then return nil end
    if not engine.container and not engine.targetContainer then return scanItems end
    for i = #fallbackProcItems, 1, -1 do fallbackProcItems[i] = nil end
    for _, it in ipairs(scanItems) do
        local u = (it.entry and it.entry.unit) or "player"
        if not EngineActiveForUnit(u) then
            fallbackProcItems[#fallbackProcItems + 1] = it
        end
    end
    return fallbackProcItems
end

local fastEnchantLive = false

local function Render()
    if not (mod._active and layout) then return false, 9999 end
    local now = GetTime()
    local live = false
    local minRem = 9999
    local useNative = UseNativeRowTimer()
    fastEnchantLive = false

    -- 特效：预览 / 兼容扫描时自绘；引擎模式下由引擎绘制
    local procs = CurrentProcItems()
    local np = 0
    if procs then
        for i = #procs, 1, -1 do
            local it = procs[i]
            if not it.loop and it.exp <= now then table_remove(procs, i) end
        end
        for _, it in ipairs(procs) do
            if it.loop and it.exp <= now then it.exp = now + it.dur end
            np = np + 1
            local row = AcquireRow(procRows, procAnchor, np)
            SetupRow(row, it)
            local r = FillRow(row, it, now, useNative)
            if r < minRem then minRem = r end
        end
        live = np > 0
    end
    PlaceRows(procRows, procAnchor, np, layout.up)

    -- CLEU 兜底条：5 秒延迟引爆 + 光环接口受限时的目标减益（按 destGUID 各占一条，互不覆盖）
    local cn = 0
    local citems = cleu.CollectItems(now)
    if cleu.anchor then
        for _, it in ipairs(citems) do
            cn = cn + 1
            local row = AcquireRow(cleu.rows, cleu.anchor, cn)
            SetupRow(row, it)
            local r = FillRow(row, it, now, useNative)
            if r < minRem then minRem = r end
        end
        PlaceRows(cleu.rows, cleu.anchor, cn, false)
    end
    if cn > 0 then live = true end

    -- 武器附魔
    local src = previewItems and previewItems.ench or enchItems
    local enchOff = (mod:GetDB().enchantMode == "off")
    for k in pairs(visibleEnch) do visibleEnch[k] = nil end
    for _, it in ipairs(src) do
        if it.loop and it.exp <= now then it.exp = now + it.dur end
        if it.exp > now and not enchOff and (previewItems or EnchantVisible(it, now)) then
            visibleEnch[#visibleEnch + 1] = it
            if (it.exp - now) <= 120 then fastEnchantLive = true end
        end
    end
    for i, it in ipairs(visibleEnch) do
        local row = AcquireRow(enchRows, enchAnchor, i)
        SetupRow(row, it)
        local r = FillRow(row, it, now, useNative)
        if r < minRem then minRem = r end
    end
    PlaceRows(enchRows, enchAnchor, #visibleEnch, false)
    -- 附魔条显示中要刷新剩余时间；「剩余不足」模式下还要盯着门槛，其它情况靠事件唤醒
    local mode = mod:GetDB().enchantMode
    local keep = live or #visibleEnch > 0 or (#src > 0 and mode == "low")
    return keep, minRem
end

local function OnTick(self, elapsed)
    rt.tick = rt.tick + (elapsed or 0)
    -- 任意特效条或武器附魔条显示期间均全帧率平滑推进（文字已在 FillRow 内按 0.1s/1s 缓存节流，无重排开销）；
    -- 仅在「剩余不足」待机监控（当前无可见条）时降频至 10Hz 轻量检测
    local anyVisible = (previewItems ~= nil) or (not EngineActive() and #scanItems > 0) or (#visibleEnch > 0) or fastEnchantLive or (#cleu.items > 0)
    if not anyVisible and rt.tick < 0.10 then return end
    rt.tick = 0
    if not Render() then self:SetScript("OnUpdate", nil) end
end

local function OnNativeTextTick()
    if not (mod._active and UseNativeRowTimer()) then return false end
    local keep, minRem = Render()
    if not keep then return false end
    local iv = (minRem > 60) and 1.0 or ((minRem <= 10) and 0.1 or 0.5)
    if F.Motion and F.Motion.SetTextTickInterval then
        F.Motion.SetTextTickInterval(WP_TICK_KEY, iv)
    end
    return true
end

local function Wake()
    if not driver then return end
    local keep, minRem = Render()
    if not keep then
        driver:SetScript("OnUpdate", nil)
        if F.Motion and F.Motion.UnregisterTextTick then
            F.Motion.UnregisterTextTick(WP_TICK_KEY)
        end
        return
    end
    if UseNativeRowTimer() and F.Motion and F.Motion.RegisterTextTick then
        -- 原生客户端计时：不再跑每帧 OnUpdate，仅用共享低频文字 ticker（>60s 1Hz，<=10s 10Hz）
        driver:SetScript("OnUpdate", nil)
        local iv = (minRem > 60) and 1.0 or ((minRem <= 10) and 0.1 or 0.5)
        F.Motion.RegisterTextTick(WP_TICK_KEY, iv, OnNativeTextTick)
    else
        if F.Motion and F.Motion.UnregisterTextTick then
            F.Motion.UnregisterTextTick(WP_TICK_KEY)
        end
        driver:SetScript("OnUpdate", OnTick)
    end
end

----------------------------------------------------------------------
-- 战斗日志（CLEU）：GUID 过滤 / 真实 ID 学习 / 伤害飘字 / 延迟引爆
----------------------------------------------------------------------
-- 12.1（含无限服）CombatLogGetCurrentEventInfo 的 1 基位序与经典 1.12 / BigWigs 一致：
--   1 time, 2 subEvent, 3 hideCaster, 4 sourceGUID, 5 sourceName, 6 sourceFlags,
--   7 sourceRaidFlags, 8 destGUID, 9 destName, 10 destFlags, 11 destRaidFlags,
--   12 spellId, 13 spellName, 14 spellSchool, 15 amount, 16 overkill, 17 school,
--   18 resisted, 19 blocked, 20 absorbed, 21 critical.
-- 下面用 pcall 包裹后整体后移 1 位：subEvent=3、sourceGUID=5、destGUID=9、
-- spellId=13、spellName=14、amount=16、critical=22。不要凭记忆改位序。
cleu.PlainUnitGUID = function(unit)
    if type(_G.UnitGUID) ~= "function" then return nil end
    local ok, guid = pcall(_G.UnitGUID, unit)
    if not ok then return nil end
    return F.PlainString(guid, nil)
end

-- 禁止在文件顶层缓存 UnitGUID("player")：登录前/副本内可能为 nil 或机密值，
-- 一旦缓存 nil 会让所有 GUID 比对永久失效。这里按需取，取到才缓存。
cleu.GetPlayerGUID = function()
    if cleu.guid then return cleu.guid end
    local guid = cleu.PlainUnitGUID("player")
    if guid then cleu.guid = guid end
    return guid
end

do
local function PlainUnitGUID(unit) return cleu.PlainUnitGUID(unit) end
local function GetPlayerGUID() return cleu.GetPlayerGUID() end

-- 返回 entry, weak；weak=true 表示仅靠别名子串命中（可信度低，不写入 db.learned）
local function MatchEntryBySpellName(name)
    if type(name) ~= "string" or name == "" then return nil, false end
    local e = nameIndex[name]
    if e and e.enabled then return e, false end
    for _, en in ipairs(entries) do
        if en.enabled and en.label == name then return en, false end
    end
    local low = name:lower()
    local hit
    for _, rec in ipairs(aliasEntries) do
        local en = rec.entry
        if en and en.enabled then
            for _, needle in ipairs(rec.needles) do
                if low:find(needle, 1, true) then
                    -- 多条目同时命中视为歧义：宁可不动，也不猜错归属
                    if hit and hit ~= en then return nil, false end
                    hit = en
                    break
                end
            end
        end
    end
    return hit, hit ~= nil
end

-- 优先 spellId；无限服若拆分子法术/重分配 ID，则用 spellName 全名或别名兜底
local function MatchCLEUEntry(spellId, spellName)
    local byID = false
    local e = spellId and idIndex[spellId] or nil
    local weak = false
    if e and e.enabled then
        byID = true
    else
        e, weak = MatchEntryBySpellName(spellName)
    end
    return e, byID, weak
end

local function LearnFromCLEU(e, spellId, byID, weak)
    -- 只有 ID 命中或全名精确命中才允许学习；别名子串命中不落库，避免泛化别名永久污染 db.learned
    if e and spellId and not byID and not weak and not e.ids[spellId] then
        Learn(e, spellId)
    end
end

local function RecordCLEU(subEvent, sourceGUID, destGUID, spellId, spellName, amount, critical)
    local FL = F.FieldLog
    if FL and type(FL.CombatLog) == "function" then
        pcall(FL.CombatLog, subEvent, sourceGUID, destGUID, spellId, spellName, amount, critical)
    end
end

-- 未知法术首次出现时记一条现场日志（只记与玩家相关的事件，去重 + 上限 60 条），
-- 让 /kk rec log cleu 能反查无限服改过 ID 的真实法术，而不是只剩一个计数。
local function LogUnknownSpell(subEvent, sg, dg, sid, sname, amount, critical, pGUID)
    if not sid or not pGUID then return end
    if not (sg == pGUID or dg == pGUID) then return end
    local key = tostring(sid) .. "|" .. tostring(sname or "")
    if cleu.unknownSeen[key] then return end
    if cleu.unknownCount >= 60 then return end
    cleu.unknownSeen[key] = true
    cleu.unknownCount = cleu.unknownCount + 1
    RecordCLEU("UNKNOWN:" .. tostring(subEvent), sg, dg, sid, sname, amount, critical)
end

local function CLEUIsCrit(critical)
    if F.IsSecret(critical) then return false end
    return critical == true or critical == 1
end

local function CLEUFloatDamage(e, amount, critical, missed)
    if not (e and e.enabled) then return end
    if not (mod._active and mod:GetDB().procTextEnabled ~= false) then return end
    local now = GetTime()
    local k = "cleu-dmg:" .. e.key
    if (now - (lastProcFloatAt[k] or 0)) < 0.20 then return end
    lastProcFloatAt[k] = now
    local r, g, b = ResolveProcSchoolRGB(e)
    if missed then
        PopProcFloatText(e.label .. " · 未命中", r, g, b)
        return
    end
    local n = F.PlainNumber(amount, nil)
    if n and n > 0 then
        local txt = F.FormatShortNumber(n) or tostring(math_floor(n))
        if CLEUIsCrit(critical) then txt = txt .. " 暴击" end
        PopProcFloatText(e.label, r, g, b, e.label .. " %s", txt)
    else
        PopProcFloatText(e.label, r, g, b)
    end
end

local function CLEUFloatDetonation(d, amount, critical)
    if not d then return end
    local now = GetTime()
    local k = "cleu-detonate"
    if (now - (lastProcFloatAt[k] or 0)) < 0.20 then return end
    lastProcFloatAt[k] = now
    local e = entryByKey[d.entryKey]
    local r, g, b = 0.76, 0.44, 0.98
    if e then r, g, b = ResolveProcSchoolRGB(e) end
    local n = F.PlainNumber(amount, nil)
    if n and n > 0 then
        local txt = F.FormatShortNumber(n) or tostring(math_floor(n))
        if CLEUIsCrit(critical) then txt = txt .. " 暴击" end
        local label = d.label or "暗影引爆"
        PopProcFloatText(label, r, g, b, label .. " %s", txt)
    else
        PopProcFloatText(d.label or "暗影引爆", r, g, b)
    end
end

local function ClearDetonations(destGUID, entryKey)
    for k, d in pairs(cleu.detonations) do
        if d.destGUID == destGUID and (not entryKey or d.entryKey == entryKey) then
            cleu.detonations[k] = nil
        end
    end
end

local function TrackCLEUDebuff(guid, e, now, spellId)
    -- 瞬发伤害类（灼热武器/生命偷取）没有可计时减益，绝不强行挂倒计时条
    if not e or e.instantProc then return end
    -- 只对预设里明确写了 duration 的减益计时；未知时长不猜 15 秒，避免强行覆盖真实光环
    local dur = F.PlainNumber(e.preset and e.preset.duration, nil)
    if not dur or dur <= 0 then return end
    -- 同一减益重新挂上，说明上一次“结束后引爆”的窗口已失效：先撤销旧倒计时，
    -- 否则减益条与旧引爆条会并存，旧窗口还会误认领后续伤害
    ClearDetonations(guid, e.key)
    local t = cleu.debuffs[guid]
    if not t then t = {}; cleu.debuffs[guid] = t end
    local rec = t[e.key]
    if not rec then
        rec = {}
        t[e.key] = rec
    end
    rec.exp = now + dur
    rec.applied = now
    rec.dur = dur
    rec.sid = spellId
    rec.label = e.label
    rec.colorKey = e.key
    rec.icon = e.icon
end

local function StartDetonation(guid, e, now, spellId)
    local p = e and e.preset
    local delay = p and F.PlainNumber(p.detonateDelay, 0) or 0
    if delay <= 0 then return end
    local k = guid .. "|" .. e.key
    local d = cleu.detonations[k]
    if not d then
        d = {}
        cleu.detonations[k] = d
    end
    d.destGUID = guid
    d.entryKey = e.key
    d.sid = spellId
    d.label = F.PlainString(p.detonateLabel, nil) or "暗影引爆"
    d.colorKey = e.key
    d.icon = e.icon
    d.dur = delay
    d.exp = now + delay
end

local function TakeDetonation(destGUID, entryKey, now, spellId, allowTimeFallback)
    local fallbackK, fallbackD
    for k, d in pairs(cleu.detonations) do
        if d.destGUID == destGUID and (not entryKey or d.entryKey == entryKey) then
            -- 1) 伤害法术 ID 与减益/引爆法术 ID 相同：最可信，提前到也不拦；
            --    但超过 detLate 后仍不得认领（记录可能因没有 Render 而残留，不能拿很久以前的倒计时当引爆）
            if spellId and d.sid and spellId == d.sid
                and ((not d.exp) or (not now) or now <= d.exp + cleu.detLate) then
                cleu.detonations[k] = nil
                return d
            end
            -- 2) 时间兜底：只有临近倒计时结束（默认 exp-1.5s ~ exp+2.0s）的直伤才可能是引爆本身。
            --    DoT 跳伤不参与兜底（否则倒计时末段任意一跳都会抢走「暗影引爆」的伤害数字）；
            --    同一目标上的普通技能（英勇打击 / 旋风斩等）也不会在窗口外被误认领。
            if allowTimeFallback and ((not d.exp) or (not now)
                or (now >= d.exp - cleu.detEarly and now <= d.exp + cleu.detLate)) then
                if not fallbackD then fallbackK, fallbackD = k, d end
            end
        end
    end
    if fallbackK then
        cleu.detonations[fallbackK] = nil
        return fallbackD
    end
    return nil
end

local function HandleCLEU()
    local fn = _G.CombatLogGetCurrentEventInfo
    if type(fn) ~= "function" then return end
    local ok, _ts, subEvent, _hide, sourceGUID, _sn, _sf, _srf, destGUID, _dn, _df, _drf,
        spellId, spellName, _school, amount, _over, _sch, _res, _blk, _abs, critical = pcall(fn)
    if not ok then return end
    subEvent = F.PlainString(subEvent, nil)
    if not subEvent then return end
    cleu.stats.total = cleu.stats.total + 1
    cleu.stats.last = subEvent

    -- 死亡清理：只清对应 destGUID 的减益与引爆条，切目标/多目标互不误删
    if subEvent == "UNIT_DIED" or subEvent == "UNIT_DESTROYED" then
        local dg = F.PlainString(destGUID, nil)
        if not dg then return end
        cleu.stats.died = cleu.stats.died + 1
        cleu.debuffs[dg] = nil
        ClearDetonations(dg, nil)
        local tg = PlainUnitGUID("target")
        if tg and tg == dg then RefreshTargetEngineContainer(true) end
        Wake()
        return
    end

    local isAura = (subEvent == "SPELL_AURA_APPLIED" or subEvent == "SPELL_AURA_REFRESH"
        or subEvent == "SPELL_AURA_APPLIED_DOSE" or subEvent == "SPELL_AURA_REMOVED"
        or subEvent == "SPELL_AURA_REMOVED_DOSE" or subEvent == "SPELL_AURA_BROKEN"
        or subEvent == "SPELL_AURA_BROKEN_SPELL")
    local isDamage = (subEvent == "SPELL_DAMAGE" or subEvent == "SPELL_PERIODIC_DAMAGE")
    local isMiss = (subEvent == "SPELL_MISSED")
    if not (isAura or isDamage or isMiss) then return end

    local pGUID = GetPlayerGUID()
    if not pGUID then return end
    local sg = F.PlainString(sourceGUID, nil)
    local dg = F.PlainString(destGUID, nil)

    -- 直伤附魔 / 延迟引爆：sourceGUID 必须是自己，destGUID 是目标（绝不能拿 destGUID ~= player 误过滤）
    if isDamage or isMiss then
        -- 先按 sourceGUID 过滤再匹配：团本战斗日志里绝大多数伤害事件与自己无关，
        -- 提前 return 可避免每条事件都遍历 entries / aliases
        if not sg or sg ~= pGUID or not dg then return end
        local sid = F.PlainNumber(spellId, nil)
        local sname = F.PlainString(spellName, nil)
        local e, byID, weak = MatchCLEUEntry(sid, sname)
        if e then cleu.stats.damage = cleu.stats.damage + 1 end
        if e and e.instantProc then
            CLEUFloatDamage(e, amount, critical, isMiss)
        end
        local consumed = false
        -- 未命中不产生伤害，不能吞掉待结算的引爆倒计时
        if not isMiss then
            -- 时间窗兜底只认直伤：DoT 跳伤在倒计时末段同样会落在时间窗内，不能让它抢走「暗影引爆」的伤害数字
            local det = TakeDetonation(dg, e and e.key or nil, GetTime(), sid, subEvent == "SPELL_DAMAGE")
            if det then
                consumed = true
                -- 实机核对用：非同一法术 ID 而靠时间窗认领时留一条证据，方便确认服务端真实引爆 ID / 时点
                if not (sid and det.sid and sid == det.sid) then
                    RecordCLEU("DETONATE-FALLBACK", sg, dg, sid, sname, amount, critical)
                end
                CLEUFloatDetonation(det, amount, critical)
            end
        end
        if e then
            LearnFromCLEU(e, sid, byID, weak)
            RecordCLEU(subEvent, sg, dg, sid, sname, amount, critical)
        else
            LogUnknownSpell(subEvent, sg, dg, sid, sname, amount, critical, pGUID)
        end
        -- 只有真的消费了引爆条才需要重排/重绘；普通伤害不必触发整帧 Render（团本每秒十几条伤害事件）
        if consumed then Wake() end
        return
    end

    -- 光环：先判归属再做名称匹配；队友 / 别的术士的光环直接忽略，不再空跑匹配与 unknown 统计
    local selfSide = (dg ~= nil and dg == pGUID)
    local targetSide = (sg ~= nil and sg == pGUID and dg ~= nil and dg ~= pGUID)
    if not selfSide and not targetSide then return end
    local sid = F.PlainNumber(spellId, nil)
    local sname = F.PlainString(spellName, nil)
    local e, byID, weak = MatchCLEUEntry(sid, sname)
    if not e then
        cleu.stats.unknown = cleu.stats.unknown + 1
        LogUnknownSpell(subEvent, sg, dg, sid, sname, amount, critical, pGUID)
        return
    end
    if selfSide and e.unit == "target" then return end
    if targetSide and e.unit == "player" and not e.instantProc then return end

    cleu.stats.matched = cleu.stats.matched + 1
    cleu.stats.aura = cleu.stats.aura + 1
    LearnFromCLEU(e, sid, byID, weak)
    RecordCLEU(subEvent, sg, dg, sid, sname, amount, critical)

    local now = GetTime()
    local applied = (subEvent == "SPELL_AURA_APPLIED" or subEvent == "SPELL_AURA_REFRESH" or subEvent == "SPELL_AURA_APPLIED_DOSE")
    -- 掉层（REMOVED_DOSE）不等于光环结束：不清条、不触发引爆，避免叠层减益被当成提前结束
    local removed = (subEvent == "SPELL_AURA_REMOVED"
        or subEvent == "SPELL_AURA_BROKEN" or subEvent == "SPELL_AURA_BROKEN_SPELL")

    if selfSide then
        -- 十字军等自身增益：刷新引擎容器（引擎会重新读光环）；只在获得/刷新时弹一次学派色飘字，
        -- 光环结束（REMOVED/BROKEN）不再误报成一次新触发
        if applied then TriggerProcFloatIfNew(e, "cleu:" .. e.key) end
        local c = engine.container
        if c and c.UpdateAllAuras and not engine.hiddenForPreview then pcall(c.UpdateAllAuras, c) end
    elseif e.instantProc then
        if applied then TriggerProcFloatIfNew(e, "cleu:" .. e.key) end
    else
        if applied then
            TrackCLEUDebuff(dg, e, now, sid)
            TriggerProcFloatIfNew(e, "cleu:" .. e.key)
            local tg = PlainUnitGUID("target")
            if tg and tg == dg then RefreshTargetEngineContainer(true) end
        elseif removed then
            local t = cleu.debuffs[dg]
            if t then t[e.key] = nil end
            local tg = PlainUnitGUID("target")
            if tg and tg == dg then RefreshTargetEngineContainer(true) end
            -- 减益结束后进入延迟引爆窗口（苏萨斯：5 秒暗影引爆）；目标死亡由 UNIT_DIED 立即清掉
            StartDetonation(dg, e, now, sid)
        end
    end
    Wake()
end

local function OnCLEUEvent()
    local ok, err = pcall(HandleCLEU)
    if not ok then
        cleu.stats.err = tostring(err)
        if not cleu.warned then
            cleu.warned = true
            if F.PrintOnce then
                F.PrintOnce("kkowoUI_wp_cleu", "|cffe05263武器特效战斗日志解析异常（已跳过该条）：|r " .. tostring(err))
            end
        end
    end
end

cleu.CollectItems = function(now)
    local out = cleu.items
    for i = #out, 1, -1 do out[i] = nil end
    -- 12.x 客户端拿不到 CLEU：debuffs / detonations 永远是空表，直接返回，省掉每帧遍历。
    -- 用「有没有数据」判断而不是 available，离线注入（FeedCLEU）的用例同样能画出兜底条。
    if next(cleu.debuffs) == nil and next(cleu.detonations) == nil then return out end
    if previewItems or not mod._active then return out end

    for k, d in pairs(cleu.detonations) do
        -- 到期后不画，但保留 detLate 秒抓迟到伤害：真实引爆常常略晚于倒计时结束后才进战斗日志，
        -- 一到点就删会让「暗影引爆」永远看不到数字
        if (d.exp or 0) <= now - cleu.detLate then
            cleu.detonations[k] = nil
        elseif (d.exp or 0) > now and #out < cleu.maxRows then
            out[#out + 1] = d
        end
    end

    local restrictedTarget = AurasRestricted() and PlainUnitGUID("target") or nil
    for guid, t in pairs(cleu.debuffs) do
        local alive = false
        for key, rec in pairs(t) do
            if (rec.exp or 0) + 30 < now then
                t[key] = nil
            else
                alive = true
                -- 光环接口被加密时，CLEU 记录就是唯一可信的 15 秒减益条来源。
                -- 复用 rec.item：CollectItems 每帧都会跑，若每帧新建表，SetupRow 会误判为“换了新条目”
                -- 从而每帧重设文字/图标并整条重绘（PaintRow），在团本里是纯浪费。
                if restrictedTarget and guid == restrictedTarget and (rec.exp or 0) > now and #out < cleu.maxRows then
                    local it = rec.item
                    if not it then it = {}; rec.item = it end
                    it.label = rec.label
                    it.colorKey = rec.colorKey
                    it.icon = rec.icon
                    it.stacks = 0
                    it.exp = rec.exp
                    it.dur = rec.dur or 15
                    out[#out + 1] = it
                end
            end
        end
        if not alive then cleu.debuffs[guid] = nil end
    end
    if #out > 1 then
        table_sort(out, function(a, b) return (a.exp or 0) < (b.exp or 0) end)
    end
    return out
end

cleu.OnEvent = OnCLEUEvent
end

local function FullRefresh(immediate)
    if not mod._active then return end
    local L = ComputeLayout()
    -- 只有外观参数真的变了才换新一代自绘条（过图等刷新不重建，避免白白多建框体）
    if not layout or layout.fp ~= L.fp or layout.font ~= L.font then
        layoutGen = layoutGen + 1
    end
    layout = L
    procAnchor:SetSize(layout.rowW, layout.h)
    enchAnchor:SetSize(layout.rowW, layout.h)
    if cleu.anchor then
        cleu.anchor:ClearAllPoints()
        cleu.anchor:SetPoint("TOPRIGHT", procAnchor, "TOPLEFT", -6, 0)
        cleu.anchor:SetSize(layout.rowW, layout.h)
    end
    BuildEntries()
    RefreshEnchants()
    ScanAuras()
    -- 登录 / 过图立即建；设置页改动走尾随防抖（指纹没变时 BuildEngine 直接返回，不会重建）
    if immediate then BuildEngine() else mod:ScheduleEngineBuild() end
    for _, row in ipairs(procRows) do RefreshRowFX(row) end
    for _, row in ipairs(enchRows) do RefreshRowFX(row) end
    if cleu.rows then
        for _, row in ipairs(cleu.rows) do RefreshRowFX(row) end
    end
    for row in pairs(engineRows) do RefreshRowFX(row) end
    Wake()
end

----------------------------------------------------------------------
-- 预览（设置页开关 / EUI 解锁模式）
----------------------------------------------------------------------
local function BuildPreviewItems()
    local now = GetTime()
    local procs, n = {}, 0
    for _, e in ipairs(entries) do
        if e.enabled and n < 4 then
            n = n + 1
            procs[#procs + 1] = {
                label = e.label, colorKey = e.key, icon = e.icon,
                stacks = (e.key == "bonereaver") and 2 or 0,
                dur = 15, exp = now + 15 - n * 3.5, loop = true,
            }
        end
    end
    if n == 0 then
        procs[1] = { label = "攻击特效示例", colorKey = "crusader", icon = SpellIcon(20007), dur = 15, exp = now + 11, loop = true }
    end
    local ench = {
        { label = "主手 · 临时附魔（示例）", colorKey = "ench_mh_temp", icon = InvTexture(16), dur = 1800, exp = now + 1500, loop = true },
        { label = "副手 · 武器灌注（示例）", colorKey = "ench_oh_imbue", icon = InvTexture(17), dur = 300, exp = now + 140, loop = true },
    }
    return { procs = procs, ench = ench }
end

-- 预览时把引擎容器藏起来，示例条画在同一位置；预览结束再显示并让引擎重新读一遍光环
local function SyncEngineVisibility()
    local c = engine.container
    local tc = engine.targetContainer
    if not (c or tc) then return end
    local hide = previewItems ~= nil
    if hide and not engine.hiddenForPreview then
        if _G.InCombatLockdown and _G.InCombatLockdown() then
            if F.CombatDefer then F.CombatDefer("kkowoUI_WP_SyncEngineVis", SyncEngineVisibility) end
            return
        end
        local okH = true
        if c then okH = pcall(c.Hide, c) and okH end
        if tc then okH = pcall(tc.Hide, tc) and okH end
        if okH then
            engine.hiddenForPreview = true
        elseif F.CombatDefer then
            F.CombatDefer("kkowoUI_WP_SyncEngineVis", SyncEngineVisibility)
        end
    elseif not hide and engine.hiddenForPreview then
        if _G.InCombatLockdown and _G.InCombatLockdown() then
            if F.CombatDefer then F.CombatDefer("kkowoUI_WP_SyncEngineVis", SyncEngineVisibility) end
            return
        end
        local okS = true
        if c then okS = pcall(c.Show, c) and okS end
        if tc then okS = pcall(tc.Show, tc) and okS end
        if okS then
            engine.hiddenForPreview = false
            if c and c.UpdateAllAuras then pcall(c.UpdateAllAuras, c) end
            RefreshTargetEngineContainer(true)
        elseif F.CombatDefer then
            F.CombatDefer("kkowoUI_WP_SyncEngineVis", SyncEngineVisibility)
        end
    end
end
mod.SyncEngineVisibility = SyncEngineVisibility

local function ApplyPreviewState()
    local want = mod._active and (previewOn or previewByUnlock)
    if want then
        if not previewItems then previewItems = BuildPreviewItems() end
    else
        previewItems = nil
    end
    SyncEngineVisibility()
    if mod._active then Wake() end
end

function mod:IsPreviewActive()
    return previewOn == true
end

function mod:SetPreview(on)
    previewOn = on == true
    if previewOn and _G.InCombatLockdown and _G.InCombatLockdown() then previewOn = false end
    if previewOn and F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked() then previewOn = false end
    mod._previewOn = previewOn
    previewItems = nil   -- 条目可能变了：按当前设置重建示例
    ApplyPreviewState()
end

function mod:TogglePreview()
    if not self._active then
        F.Print("武器附魔与特效计时条未启用。")
        return
    end
    self:SetPreview(not previewOn)
    F.Print(previewOn and "已开启武器特效示例条，进战或进入解锁界面时自动收起，再输 /kk wp 关闭。" or "已关闭武器特效计时条示例。")
end

function mod:DumpDiagnostics()
    RefreshEnchants()
    local sul = entryByKey["sulthraze"]
    local sulIDs = {}
    if sul and type(sul.idList) == "table" then
        for _, id in ipairs(sul.idList) do sulIDs[#sulIDs + 1] = tostring(id) end
    end
    F.Print(string_format(
        "WeaponProcs 诊断: active=%s engAvail=%s failed=%s playerC=%s targetC=%s targetCap=%s restricted=%s err=%s",
        tostring(self._active == true),
        tostring(EngineAvailable()),
        tostring(engine.failed == true),
        tostring(engine.container ~= nil),
        tostring(engine.targetContainer ~= nil),
        tostring(engine.targetCap),
        tostring(AurasRestricted()),
        tostring(engine.initErr or "none")
    ))
    F.Print(string_format(
        "  目标状态: alive=%s hostileAllowed=%s | sulthraze(en=%s ids=[%s])",
        tostring(IsTargetAliveSafe()),
        tostring(IsTargetHostileAliveSafe()),
        tostring(sul and sul.enabled == true),
        table.concat(sulIDs, ",")
    ))
    F.Print(string_format("  武器附魔(%d, mode=%s):", #enchItems, tostring(self:GetDB().enchantMode or "always")))
    local now = GetTime()
    for _, it in ipairs(enchItems) do
        F.Print(string_format("    - %s (rem=%.1fs / total=%.1fs)", tostring(it.label), math_max(0, (it.exp or 0) - now), it.dur or 0))
    end
    -- CLEU 诊断：实机核对真实 ID / GUID / 伤害的关键入口（/kk wp debug 或 /kk rec log dump）
    F.Print(string_format("  CLEU 注册: %s（12.x 客户端禁止插件注册战斗日志；停用时不会再有伤害数字/引爆倒计时）",
        cleu.available and "已注册" or "停用"))
    local pG = cleu.GetPlayerGUID()
    local nDeb, nDet = 0, 0
    for _ in pairs(cleu.debuffs) do nDeb = nDeb + 1 end
    for _ in pairs(cleu.detonations) do nDet = nDet + 1 end
    F.Print(string_format(
        "  CLEU: guid=%s total=%d aura=%d dmg=%d died=%d matched=%d unknown=%d debuffs=%d detonations=%d last=%s err=%s",
        tostring(pG or "nil"), cleu.stats.total, cleu.stats.aura, cleu.stats.damage, cleu.stats.died,
        cleu.stats.matched, cleu.stats.unknown, nDeb, nDet, tostring(cleu.stats.last or "-"),
        tostring(cleu.stats.err or "none")
    ))
    local tg = cleu.PlainUnitGUID("target")
    local tt = tg and cleu.debuffs[tg] or nil
    if tt then
        for key, rec in pairs(tt) do
            F.Print(string_format("    CLEU目标减益: %s(%s) rem=%.1fs applied=%.1fs",
                tostring(rec.label or key), tostring(key), math_max(0, (rec.exp or 0) - now), math_max(0, now - (rec.applied or now))))
        end
    end
    for _, d in pairs(cleu.detonations) do
        F.Print(string_format("    CLEU引爆倒计时: %s dest=%s sid=%s rem=%.1fs",
            tostring(d.label or "?"), tostring(d.destGUID or "?"), tostring(d.sid or "-"),
            math_max(0, (d.exp or 0) - now)))
    end
end

-- 离线回放 / 单测注入入口：本客户端禁止注册 CLEU，真实事件永远到不了解析函数。
-- 测试先用 SetCombatLogInfo 摆好现场再调这里，走与线上事件回调完全相同的解析路径；
-- 返回 false 表示模块未启用，什么也没消费。
function mod:FeedCLEU()
    if not mod._active or not cleu.OnEvent then return false end
    cleu.OnEvent()
    return true
end

-- 测试/诊断只读快照（不暴露写入口，避免外部改坏运行态）
function mod:GetCLEUState()
    return {
        available = cleu.available,
        guid = cleu.guid,
        stats = cleu.stats,
        debuffs = cleu.debuffs,
        detonations = cleu.detonations,
        items = cleu.items,
    }
end

----------------------------------------------------------------------
-- 自定义条目
----------------------------------------------------------------------
local function NewCustomKey()
    local db = mod:GetDB()
    local n = 1
    while true do
        local key = "custom" .. n
        local used = false
        for _, c in ipairs(db.custom) do
            if c.key == key then used = true break end
        end
        if not used then return key end
        n = n + 1
    end
end

local function HasEntryForID(id)
    return id and idIndex[id] ~= nil
end

function mod:AddCustom(id, name)
    local db = self:GetDB()
    id = F.PlainNumber(id, nil)
    name = F.PlainString(name, nil)
    if id and HasEntryForID(id) then
        return false, "这个法术已经在列表里了：" .. tostring(idIndex[id].label)
    end
    if not id and name and nameIndex[name] then
        return false, "这个名称已经在列表里了：" .. name
    end
    if not id and not name then return false, nil end
    db.custom[#db.custom + 1] = { key = NewCustomKey(), id = id, name = name or SpellName(id) }
    FullRefresh()
    return true, nil
end

local function ResolveSpellID(text)
    local CS = _G.C_Spell
    if CS and CS.GetSpellIDForSpellIdentifier then
        local ok, sid = pcall(CS.GetSpellIDForSpellIdentifier, text)
        sid = ok and F.PlainNumber(sid, nil) or nil
        if sid then return sid end
    end
    if CS and CS.GetSpellInfo then
        local ok, info = pcall(CS.GetSpellInfo, text)
        if ok and type(info) == "table" and not F.IsSecret(info) then
            local sid = F.PlainNumber(info.spellID, nil)
            if sid then return sid end
        end
    end
    for _, sid in ipairs(recentOrder) do
        if recent[sid] and recent[sid].name == text then return sid end
    end
    return nil
end

function mod:AddCustomFromText(text)
    text = F.PlainString(text, "") or ""
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return false, nil end
    local id = tonumber(text)
    if id then
        id = math_floor(id)
        if id <= 0 then return false, "请输入有效的正整数法术编号。" end
        local inst = INSTANT_DAMAGE_PROCS[id]
        local nm = SpellName(id)
        if not nm then
            -- 异步预加载未缓存的法术数据，同时立刻入库避免“输入编号无效”
            local CS = _G.C_Spell
            if CS and type(CS.RequestLoadSpellData) == "function" then
                pcall(CS.RequestLoadSpellData, id)
            end
            nm = (inst and inst.label) or ("法术 #" .. tostring(id))
        end
        local ok, msg = self:AddCustom(id, nm)
        if ok and inst then
            return true, "已添加直伤武器附魔「" .. inst.label .. "」(" .. id .. ")：该类特效无光环计时条，将通过脱战战报与醒目飘字呈现。"
        elseif ok and nm == ("法术 #" .. tostring(id)) then
            return true, "已添加法术编号 " .. id .. "（客户端正在异步加载名称，就绪后自动更新）。"
        end
        return ok, msg
    end
    local sid = ResolveSpellID(text)
    if sid then return self:AddCustom(sid, text) end
    local ok, msg = self:AddCustom(nil, text)
    if ok then
        msg = "已添加「" .. text .. "」，下次脱战触发后自动识别并追踪。"
    end
    return ok, msg
end

function mod:RemoveCustom(key)
    local db = self:GetDB()
    for i = #db.custom, 1, -1 do
        if db.custom[i].key == key then table_remove(db.custom, i) end
    end
    db.colors[key] = nil
    db.learned[key] = nil
    FullRefresh()
end

----------------------------------------------------------------------
-- 生命周期
----------------------------------------------------------------------
local function EnsureFrames()
    if procAnchor then return end
    procAnchor = CreateFrame("Frame", "kkowoUI_WeaponProcBars", _G.UIParent)
    procAnchor:SetSize(190, 16)
    procAnchor:SetFrameStrata("MEDIUM")
    procAnchor:SetFrameLevel(20)
    procAnchor:EnableMouse(false)

    enchAnchor = CreateFrame("Frame", "kkowoUI_WeaponEnchantBars", _G.UIParent)
    enchAnchor:SetSize(190, 16)
    enchAnchor:SetFrameStrata("MEDIUM")
    enchAnchor:SetFrameLevel(20)
    enchAnchor:EnableMouse(false)

    cleu.anchor = CreateFrame("Frame", "kkowoUI_WeaponProcCLEUBars", _G.UIParent)
    cleu.anchor:SetSize(190, 16)
    cleu.anchor:SetFrameStrata("MEDIUM")
    cleu.anchor:SetFrameLevel(21)
    cleu.anchor:EnableMouse(false)

    driver = CreateFrame("Frame")
end

local function RegisterMovers()
    F.Mover.Register({
        key = "WeaponProcBars",
        label = "武器攻击特效计时条",
        frame = procAnchor,
        order = 17,
        defaultPoint = "CENTER",
        defaultRelPoint = "CENTER",
        defaultX = 285,
        defaultY = -215,
        allowShiftDrag = false,
        isHidden = function() return not mod._active end,
    })
    F.Mover.Register({
        key = "WeaponEnchantBars",
        label = "武器附魔计时条",
        frame = enchAnchor,
        order = 18,
        defaultPoint = "CENTER",
        defaultRelPoint = "CENTER",
        defaultX = 285,
        defaultY = -241,
        allowShiftDrag = false,
        isHidden = function() return not (mod._active and mod:GetDB().enchantMode ~= "off") end,
    })
end

rt.flushAuraScan = function()
    rt.scanPending = false
    if not mod._active then return end
    if ScanAuras() and (not engine.container or not engine.targetContainer) then Wake() end
end

local function QueueAuraScan()
    if rt.scanPending then return end
    rt.scanPending = true
    _G.C_Timer.After(0.05, rt.flushAuraScan)
end

function mod:OnEnable()
    -- CLEU 是否可用由核心统一裁定（Core/Modules.lua 的 BLOCKED_EVENTS 红线）：
    -- 12.x 客户端返回 false，此时连框体都不显示，避免留一条永远空着的兜底条。
    cleu.available = (F.Modules and F.Modules.IsEventAllowed
        and F.Modules.IsEventAllowed("COMBAT_LOG_EVENT_UNFILTERED")) == true
    EnsureFrames()
    procAnchor:Show()
    enchAnchor:Show()
    if cleu.available and cleu.anchor then cleu.anchor:Show() end
    RegisterMovers()
    RequestItemData()
    -- GUID 只在启用/登录时取一次；取不到则保留 nil，由每次 CLEU 触发时兜底重试
    cleu.guid = cleu.PlainUnitGUID("player")
    for k in pairs(cleu.debuffs) do cleu.debuffs[k] = nil end
    for k in pairs(cleu.detonations) do cleu.detonations[k] = nil end
    for i = #cleu.items, 1, -1 do cleu.items[i] = nil end
    cleu.stats.err = nil
    cleu.warned = false
    -- unknownSeen 有 60 条上限；重新启用模块时清空，否则一次会话里见过的未知法术
    -- 会把后续诊断永久挤掉（用户切开关后无法再看到新的未知 ID）
    for k in pairs(cleu.unknownSeen) do cleu.unknownSeen[k] = nil end
    cleu.unknownCount = 0
    inCombat = (_G.InCombatLockdown and _G.InCombatLockdown()) == true
    engine.failed = false
    enchSessionStart = GetTime()
    FullRefresh(true)

    local enchDeferredPending = false
    local lastSpellCastScanAt = 0
    local function ClearEnchantNameCache()
        for k in pairs(enchNameCache) do enchNameCache[k] = nil end
    end
    local function OnEnchantChanged(clearCache)
        if clearCache then ClearEnchantNameCache() end
        RefreshEnchants()
        Wake()
        -- 涂抹磨刀石/武器油/毒药/鱼饵时客户端状态与鼠标提示常晚 1 帧就绪，延迟补刷一次确保立即显示与识别名称
        if not enchDeferredPending and _G.C_Timer and _G.C_Timer.After then
            enchDeferredPending = true
            _G.C_Timer.After(0.25, function()
                enchDeferredPending = false
                if mod._active then
                    if clearCache then ClearEnchantNameCache() end
                    RefreshEnchants()
                    Wake()
                end
            end)
        end
    end
    local function OnEnchantChangedReset() OnEnchantChanged(true) end
    local function OnSpellcastSucceeded(_, _, _, _, spellID)
        -- 12.1 黑暗深渊实测：player 的 UNIT_SPELLCAST_SUCCEEDED 中 spellID 未加密；
        -- 若服务端对追踪中的武器/职业触发技派发施法事件，副本内也能 0 误报实时弹飘字！
        local sid = F.PlainNumber(spellID, nil)
        if sid then
            local ent = idIndex[sid]
            if ent and ent.enabled and (ent.instantProc or ent.cat == "weapon") then
                TriggerProcFloatIfNew(ent, "cast:" .. tostring(sid))
            elseif INSTANT_DAMAGE_PROCS[sid] then
                local info = INSTANT_DAMAGE_PROCS[sid]
                PopProcFloatText(info.label, info.color[1], info.color[2], info.color[3])
            end
        end
        if inCombat then return end
        local now = GetTime()
        if (now - lastSpellCastScanAt) < 0.5 then return end
        lastSpellCastScanAt = now
        OnEnchantChanged(false)
    end

    self:RegisterEvent("PLAYER_LOGIN", function()
        cleu.guid = cleu.PlainUnitGUID("player")
    end)
    -- 禁止直接注册 CLEU：12.x 客户端会报 ADDON_ACTION_FORBIDDEN（实机 BugSack 已复现）。
    -- 走核心红线判断，客户端将来放开时这里自动恢复，无需再改本文件。
    if cleu.available then
        self:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED", cleu.OnEvent)
    end
    self:RegisterUnitEvent("UNIT_AURA", "player", "target", QueueAuraScan)
    self:RegisterEvent("PLAYER_TARGET_CHANGED", function()
        rt.lastTargetAlive = IsTargetHostileAliveSafe()
        RefreshTargetEngineContainer(true)
        QueueAuraScan()
    end)
    local function OnTargetStateChanged()
        local alive = IsTargetHostileAliveSafe()
        -- 战斗中 Boss 每跳掉血都会触发 UNIT_HEALTH：仅存活/敌对态翻转时才刷新容器与重扫光环
        if alive == rt.lastTargetAlive then return end
        rt.lastTargetAlive = alive
        RefreshTargetEngineContainer(false)
        if not alive then
            QueueAuraScan()
        end
    end
    self:RegisterUnitEvent("UNIT_FACTION", "target", OnTargetStateChanged)
    self:RegisterUnitEvent("UNIT_FLAGS", "target", OnTargetStateChanged)
    self:RegisterUnitEvent("UNIT_HEALTH", "target", OnTargetStateChanged)
    self:RegisterUnitEvent("UNIT_FACTION", "player", RefreshAllEngineContainers)
    self:RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player", RefreshAllEngineContainers)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", RefreshAllEngineContainers)
    self:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", function(_, _, spellID)
        local sid = F.PlainNumber(spellID, nil)
        if not sid then return end
        local ent = idIndex[sid]
        if ent and ent.enabled then
            TriggerProcFloatIfNew(ent, "glow:" .. tostring(sid))
        end
    end)
    self:RegisterUnitEvent("UNIT_COMBAT", "target", function(_, _, _, action, _, amount, school)
        if not (mod._active and mod:GetDB().fierySoloApprox == true) then return end
        local act = F.PlainString(action, nil)
        local sch = F.PlainNumber(school, nil)
        -- amount 在 12.x 战斗中可能是机密值：先过 PlainNumber，绝不把原值塞进 string.format
        local amt = F.PlainNumber(amount, nil)
        if act == "WOUND" and sch == 4 and amt and IsSoloNonFireWithFieryEnchant() then
            PopProcFloatText("灼热武器", 1.00, 0.42, 0.16, "灼热武器 %s", amt)
        end
    end)
    self:RegisterEvent("SPELL_DATA_LOAD_RESULT", function(_, _, spellID, success)
        if not success then return end
        local sid = F.PlainNumber(spellID, nil)
        if sid and idIndex[sid] then
            local nm = SpellName(sid)
            if nm and nm ~= "" then
                idIndex[sid].label = nm
                if idIndex[sid].custom then idIndex[sid].custom.name = nm end
                mod:ScheduleEngineBuild()
            end
        end
    end)
    self:RegisterEvent("WEAPON_ENCHANT_CHANGED", OnEnchantChangedReset)
    self:RegisterEvent("WEAPON_SLOT_CHANGED", OnEnchantChangedReset)
    self:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player", OnEnchantChangedReset)
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", OnSpellcastSucceeded)
    self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED", function()
        rt.fieryEnchantCache = nil
        OnEnchantChangedReset()
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        enchSessionStart = GetTime()
        FullRefresh(true)
    end)
    self:RegisterEvent("SPELLS_CHANGED", function()
        -- 法术数据到齐后补上名称 / 图标（登录首帧 GetSpellName 可能还没缓存）
        local before = {}
        for _, e in ipairs(entries) do before[e.key] = e.label end
        BuildEntries()
        for _, e in ipairs(entries) do
            if before[e.key] ~= e.label then mod:ScheduleEngineBuild() break end
        end
    end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        inCombat = true
        if previewOn then
            previewOn = false
            mod._previewOn = false
            ApplyPreviewState()
        end
        Wake()
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        inCombat = false
        SyncEngineVisibility()
        if engine.retryOnOOC then
            engine.retryOnOOC = nil
            BuildEngine()
        end
        QueueAuraScan()
        RefreshEnchants()
        Wake()
        if _G.C_Timer and _G.C_Timer.After then
            _G.C_Timer.After(0.25, ReportPostCombatInstantProcs)
        end
    end)

    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback("kkowoUI_WeaponProcs", function(active)
            -- 解锁模式严禁播放假特效演示动画，仅保留清晰的静态定位锚点，退出后无损恢复
            previewByUnlock = false
            if active then
                if previewOn then
                    previewOn = false
                    mod._previewOn = false
                    previewItems = nil
                end
                if driver then driver:SetScript("OnUpdate", nil) end
                if F.Motion and F.Motion.UnregisterTextTick then
                    F.Motion.UnregisterTextTick(WP_TICK_KEY)
                end
                StopFloatPool()
                HideRows(procRows)
                HideRows(enchRows)
                -- CLEU 兜底条同样要静默：解锁时 OnUpdate 已停，留着的条会冻结在屏幕上
                HideRows(cleu.rows)
                if procAnchor then procAnchor:Show() end
                if enchAnchor then enchAnchor:Show() end
            elseif mod._active then
                ApplyPreviewState()
                QueueAuraScan()
                RefreshEnchants()
                Wake()
            end
        end)
    end
end

function mod:OnDisable()
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback("kkowoUI_WeaponProcs", nil)
    end
    StopFloatPool()
    engineBuildToken = engineBuildToken + 1
    structuralToken = structuralToken + 1
    rt.scanPending = false
    previewOn, previewByUnlock, previewItems = false, false, nil
    mod._previewOn = false
    ReleaseEngine()
    engine.fp = nil
    engine.retryOnOOC = nil
    if driver then driver:SetScript("OnUpdate", nil) end
    if F.Motion and F.Motion.UnregisterTextTick then
        F.Motion.UnregisterTextTick(WP_TICK_KEY)
    end
    for _, row in ipairs(procRows) do
        engine.StopRowFlow(row)
    end
    for _, row in ipairs(enchRows) do
        engine.StopRowFlow(row)
    end
    for _, row in ipairs(cleu.rows) do
        engine.StopRowFlow(row)
    end
    HideRows(procRows)
    HideRows(enchRows)
    HideRows(cleu.rows)
    for k in pairs(cleu.debuffs) do cleu.debuffs[k] = nil end
    for k in pairs(cleu.detonations) do cleu.detonations[k] = nil end
    for i = #cleu.items, 1, -1 do cleu.items[i] = nil end
    for k in pairs(scanItems) do scanItems[k] = nil end
    for k in pairs(enchItems) do enchItems[k] = nil end
    for k in pairs(enchTrack) do enchTrack[k] = nil end
    for k in pairs(enchNameCache) do enchNameCache[k] = nil end
    if procAnchor then procAnchor:Hide() end
    if enchAnchor then enchAnchor:Hide() end
    if cleu.anchor then cleu.anchor:Hide() end
end

function mod:OnRefresh()
    FullRefresh()
end

function mod:OnThemeChanged()
    FullRefresh()
end

-- 设置页改动后调用：只改颜色走轻量重绘，结构性改动（条目 / 尺寸 / 方向）整体重建。
-- 结构性改动同样尾随防抖：拖滑块时只在停下后重建一次自绘条
local function QueueStructural()
    structuralToken = structuralToken + 1
    local my = structuralToken
    _G.C_Timer.After(0.15, function()
        if my == structuralToken and mod._active then FullRefresh() end
    end)
end

local function ColorsChanged()
    rt.color = rt.color + 1
    RestyleEngine()
    if mod._active then Wake() end
end

----------------------------------------------------------------------
-- 设置页
----------------------------------------------------------------------
local function EntrySourceText(e)
    local p = e.preset
    if p then
        if p.source then return p.source end
        if p.item then return "武器：" .. (ItemName(p.item) or ("物品 #" .. p.item)) end
    end
    return "自定义"
end

local function ColorSwatch(key)
    return {
        tooltip = nil,
        hasAlpha = false,
        getValue = function() return GetColor(key) end,
        setValue = function(r, g, b)
            mod:GetDB().colors[key] = { r, g, b }
            ColorsChanged()
        end,
    }
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local EUI = _G.EllesmereUI
    local function RebuildPage()
        if EUI and EUI.RefreshPage then pcall(EUI.RefreshPage, EUI, true) end
    end
    local Structural = QueueStructural
    if not self._active then BuildEntries() end
    local _, h

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "显示示例条",
        tooltip = "脱战预览计时条样式，进战或进入解锁模式时自动收起。",
        disabled = function() return not mod._active end,
        getValue = function() return previewOn end,
        setValue = function(v) mod:SetPreview(v == true) end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider", text = "条宽度", min = 120, max = 340, step = 5,
        getValue = function() return F.PlainNumber(db.width, 190) or 190 end,
        setValue = function(v) db.width = math_floor(v + 0.5); Structural() end,
    }, {
        type = "slider", text = "条高度", min = 10, max = 28, step = 1,
        getValue = function() return F.PlainNumber(db.height, 16) or 16 end,
        setValue = function(v) db.height = math_floor(v + 0.5); Structural() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider", text = "条间距", min = 0, max = 10, step = 1,
        getValue = function() return F.PlainNumber(db.spacing, 3) or 3 end,
        setValue = function(v) db.spacing = math_floor(v + 0.5); Structural() end,
    }, {
        type = "dropdown", text = "堆叠方向",
        values = { up = "向上叠加", down = "向下叠加" },
        order = { "up", "down" },
        getValue = function() return db.procGrow == "down" and "down" or "up" end,
        setValue = function(v) db.procGrow = v; Structural() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle", text = "显示图标",
        getValue = function() return db.showIcon ~= false end,
        setValue = function(v) db.showIcon = v == true; Structural() end,
    }, {
        type = "toggle", text = "显示名称",
        getValue = function() return db.showName ~= false end,
        setValue = function(v) db.showName = v == true; Structural() end,
    })
    y = y - h

    -- 武器附魔
    _, h = W:DualRow(parent, y, {
        type = "dropdown", text = "武器附魔条",
        tooltip = "显示毒药、磨刀石、武器油与职业灌注的剩余时间。",
        values = { always = "有附魔时始终显示", combat = "仅战斗中显示", low = "剩余不足时才显示", off = "不显示" },
        order = { "always", "combat", "low", "off" },
        getValue = function() return db.enchantMode or "always" end,
        setValue = function(v) db.enchantMode = v; if mod._active then Wake() end end,
    }, {
        type = "slider", text = "到期预警", min = 1, max = 30, step = 1,
        disabled = function() return db.enchantMode ~= "low" end,
        getValue = function() return F.PlainNumber(db.enchantLowMinutes, 5) or 5 end,
        setValue = function(v) db.enchantLowMinutes = math_floor(v + 0.5); if mod._active then Wake() end end,
    })
    y = y - h

    -- 攻击特效列表（预设）
    local modeText
    if engine.container then
        modeText = "攻击特效：已启用战斗追踪"
    elseif engine.failed or not EngineAvailable() then
        modeText = "攻击特效：兼容模式（战斗中新触发可能延迟）"
    else
        modeText = "攻击特效：勾选下方特效生效"
    end
    _, h = W:DualRow(parent, y, {
        type = "label", text = modeText,
        tooltip = "支持追踪自身与目标特效、职业触发及武器临时附魔。",
    }, blank)
    y = y - h

    -- 特效飘字与灼热武器战报（方案 2）
    _, h = W:DualRow(parent, y, {
        type = "toggle", text = "触发特效飘字",
        tooltip = "触发武器或职业特效时，在人物上方弹出学派色提示文字。",
        getValue = function() return db.procTextEnabled ~= false end,
        setValue = function(v) db.procTextEnabled = v == true end,
    }, {
        type = "toggle", text = "灼热脱战战报",
        tooltip = "脱战时在人物上方飘字汇总本场灼热与吸血总伤。",
        getValue = function() return db.fieryCombatSummary ~= false end,
        setValue = function(v) db.fieryCombatSummary = v == true end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle", text = "野外灼热飘字",
        tooltip = "单人野外附魔灼热时实时弹出伤害字，组队或进本自动静默。",
        disabled = function() return db.procTextEnabled == false end,
        getValue = function() return db.fierySoloApprox == true end,
        setValue = function(v) db.fierySoloApprox = v == true end,
    }, blank)
    y = y - h

    -- 3 大分类预设列表
    for _, catKey in ipairs({ "weapon", "class", "debuff" }) do
        local catEntries = {}
        for _, e in ipairs(entries) do
            if e.preset and (e.cat or "weapon") == catKey then
                catEntries[#catEntries + 1] = e
            end
        end
        if #catEntries > 0 then
            _, h = W:SectionHeader(parent, PRESET_CATEGORY_TITLES[catKey] or catKey, y)
            y = y - h
            for _, ent in ipairs(catEntries) do
                _, h = W:DualRow(parent, y, {
                    type = "toggle",
                    text = ent.label,
                    tooltip = EntrySourceText(ent),
                    getValue = function() return db.presetOn[ent.key] ~= false end,
                    setValue = function(v)
                        if v then db.presetOn[ent.key] = nil else db.presetOn[ent.key] = false end
                        Structural()
                    end,
                }, {
                    type = "colorpicker", text = "条颜色",
                    getValue = function() return GetColor(ent.key) end,
                    setValue = function(r, g, b)
                        db.colors[ent.key] = { r, g, b }
                        ColorsChanged()
                    end,
                })
                y = y - h
            end
        end
    end

    local function buildAdv(w, p, curY)
        local _, rh
        _, rh = w:DualRow(p, curY, {
            type = "multiSwatch", text = "临时附魔颜色",
            swatches = { ColorSwatch("ench_mh_temp"), ColorSwatch("ench_oh_temp"), ColorSwatch("ench_rg_temp") },
        }, {
            type = "multiSwatch", text = "职业灌注颜色",
            swatches = { ColorSwatch("ench_mh_imbue"), ColorSwatch("ench_oh_imbue") },
        })
        curY = curY - rh

        for _, e in ipairs(entries) do
            local ent = e
            if ent.custom then
                local idText = ent.idList[1] and table.concat(ent.idList, " / ") or "待识别"
                _, rh = w:DualRow(p, curY, {
                    type = "colorpicker",
                    text = ent.label,
                    tooltip = "自定义特效，法术编号：" .. idText,
                    getValue = function() return GetColor(ent.key) end,
                    setValue = function(r, g, b)
                        db.colors[ent.key] = { r, g, b }
                        ColorsChanged()
                    end,
                }, {
                    type = "button", text = "删除", width = 110, noCapture = true,
                    onClick = function()
                        mod:RemoveCustom(ent.key)
                        RebuildPage()
                    end,
                })
                curY = curY - rh
            end
        end

        local recentValues, recentKeys = { ["_"] = "选择一项增益…" }, { "_" }
        for i = #recentOrder, 1, -1 do
            local sid = recentOrder[i]
            local r = recent[sid]
            if r and not HasEntryForID(sid) then
                local k = tostring(sid)
                local icon = r.icon and ("|T" .. tostring(r.icon) .. ":14:14:0:0:64:64:5:59:5:59|t ") or ""
                recentValues[k] = icon .. (r.name or ("法术 " .. k)) .. " (" .. k .. ")"
                recentKeys[#recentKeys + 1] = k
            end
        end
        _, rh = w:DualRow(p, curY, {
            type = "input", text = "添加特效",
            inputWidth = 140, inputStyle = "popup", placeholder = "例如 20007",
            getValue = function() return "" end,
            setValue = function(text)
                local ok, msg = mod:AddCustomFromText(text)
                if msg then F.Print(msg) end
                if ok then RebuildPage() end
            end,
        }, {
            type = "dropdown", text = "近期增益添加",
            tooltip = "列出本次登录后脱战时记录的 3 分钟以内自身增益。",
            values = recentValues,
            order = recentKeys,
            getValue = function() return "_" end,
            setValue = function(v)
                local sid = tonumber(v)
                if sid then
                    local r = recent[sid]
                    local ok, msg = mod:AddCustom(sid, r and r.name or nil)
                    if msg then F.Print(msg) end
                    if ok then RebuildPage() end
                end
            end,
        })
        curY = curY - rh

        _, rh = w:WideButton(p, "恢复全部默认颜色", curY, function()
            for k in pairs(db.colors) do db.colors[k] = nil end
            ColorsChanged()
            RebuildPage()
        end)
        curY = curY - rh
        return curY
    end

    if type(F.BuildAdvancedSection) == "function" then
        y = F.BuildAdvancedSection("weaponProcs", W, parent, y, buildAdv, blank)
    else
        y = buildAdv(W, parent, y)
    end
    return y
end
