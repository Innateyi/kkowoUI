----------------------------------------------------------------------
--  kkowoUI — Core/StyleTokens.lua
--  统一视觉 Token、全职业横向渐变色表、GPU 9 宫格圆角遮罩与战斗队列封装
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local math_ceil, math_floor, math_max, math_min, pairs, pcall, setmetatable, type =
    math.ceil, math.floor, math.max, math.min, pairs, pcall, setmetatable, type
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown

local ST = {}
F.StyleTokens = ST

ST.TEX = {
    FLAT         = "Interface\\Buttons\\WHITE8x8",
    PILL_MASK    = F.MEDIA .. "Textures\\BarPillMask.tga",
    PILL_RIM     = F.MEDIA .. "Textures\\BarPillRim.tga",
    PILL_MASK_6  = F.MEDIA .. "Textures\\BarPillMask6.tga",
    PILL_RIM_6   = F.MEDIA .. "Textures\\BarPillRim6.tga",
    CIRCLE_MASK  = F.MEDIA .. "Textures\\CircleMask.tga",
    CIRCLE_RING  = F.MEDIA .. "Textures\\CircleRing.tga",
    CIRCLE_ARC   = F.MEDIA .. "Textures\\CircleArcGlow.tga",
    SPARK_BLADE  = F.MEDIA .. "Textures\\SparkBlade.tga",
    SPARK_SOFT   = F.MEDIA .. "Textures\\SparkSoft.tga",
    BAR_FILL_SHADED   = F.MEDIA .. "Textures\\BarFillShaded.tga",
    BAR_FILL_SEAMLESS = F.MEDIA .. "Textures\\BarFillSeamless.tga",
    BAR_FLOW_SHEEN    = F.MEDIA .. "Textures\\BarFlowSheen.tga",
    BAR_FLOW_LIQUID   = F.MEDIA .. "Textures\\BarFlowLiquid.tga",
    BAR_FLOW_CURRENT  = F.MEDIA .. "Textures\\BarFlowCurrent.tga",
    BAR_EDGE_BLOOM    = F.MEDIA .. "Textures\\BarEdgeBloom.tga",
    SOFT_GLOW    = F.MEDIA .. "Textures\\SoftGlow.tga",
    VIGNETTE     = F.MEDIA .. "Textures\\VignetteEdge.tga",
    DIAG_STRIPES = F.MEDIA .. "Textures\\DiagStripes.tga",
    LOGO_FLAT    = F.MEDIA .. "Icons\\kkowoUI.tga",
    ARROW_RIGHT  = F.MEDIA .. "Icons\\ArrowRight.tga",
    REST_ZZZ     = F.MEDIA .. "Icons\\RestZzz.tga",
    LOCK_SHIELD  = F.MEDIA .. "Icons\\LockShield.tga",
    WP_DISC      = F.MEDIA .. "Waypoint\\WaypointDisc.tga",
    WP_RIM       = F.MEDIA .. "Waypoint\\WaypointCrescentRim.tga",
    WP_SWEEP     = F.MEDIA .. "Waypoint\\WaypointSweep.tga",
    WP_BEAM_CORE = F.MEDIA .. "Waypoint\\WaypointBeamCore.tga",
    WP_BEAM_HALO = F.MEDIA .. "Waypoint\\WaypointBeamHalo.tga",
    WP_RIPPLE    = F.MEDIA .. "Waypoint\\WaypointRipple.tga",
    WP_PIN       = F.MEDIA .. "Waypoint\\WaypointPin.tga",
    WP_QUEST     = F.MEDIA .. "Waypoint\\WaypointQuest.tga",
    WP_CORPSE    = F.MEDIA .. "Waypoint\\WaypointCorpse.tga",
    WP_ARROW     = F.MEDIA .. "Waypoint\\WaypointArrow.tga",
}

ST.CLASS_ICONS = {
    WARRIOR     = F.MEDIA .. "Icons\\Classes\\Class_WARRIOR.tga",
    PALADIN     = F.MEDIA .. "Icons\\Classes\\Class_PALADIN.tga",
    HUNTER      = F.MEDIA .. "Icons\\Classes\\Class_HUNTER.tga",
    ROGUE       = F.MEDIA .. "Icons\\Classes\\Class_ROGUE.tga",
    PRIEST      = F.MEDIA .. "Icons\\Classes\\Class_PRIEST.tga",
    SHAMAN      = F.MEDIA .. "Icons\\Classes\\Class_SHAMAN.tga",
    MAGE        = F.MEDIA .. "Icons\\Classes\\Class_MAGE.tga",
    WARLOCK     = F.MEDIA .. "Icons\\Classes\\Class_WARLOCK.tga",
    DRUID       = F.MEDIA .. "Icons\\Classes\\Class_DRUID.tga",
    DEATHKNIGHT = F.MEDIA .. "Icons\\Classes\\Class_DEATHKNIGHT.tga",
}

function ST.GetClassIcon(classToken)
    local cls = F.PlainString(classToken, nil) or F.GetPlayerClass()
    return (cls and ST.CLASS_ICONS[cls]) or ST.TEX.LOGO_FLAT
end

-- 单一数据源 PixelPerfect 1px 计算：适配 1080p / 2K / 4K 与 0.5333~1.0 任意 UI 缩放
function ST.GetPixelSize(frame)
    local h = 1080
    if _G.GetPhysicalScreenSize then
        local ok, _, ph = pcall(_G.GetPhysicalScreenSize)
        if ok then
            local p = F.PlainNumber(ph, nil)
            if p and p > 0 then h = p end
        end
    end
    local es = 1
    if frame and frame.GetEffectiveScale then
        local ok, s = pcall(frame.GetEffectiveScale, frame)
        if ok then es = F.PlainNumber(s, 1) or 1 end
    elseif _G.UIParent and _G.UIParent.GetEffectiveScale then
        local ok, s = pcall(_G.UIParent.GetEffectiveScale, _G.UIParent)
        if ok then es = F.PlainNumber(s, 1) or 1 end
    end
    if es <= 0 then es = 1 end
    return 768 / (h * es)
end

function ST.SnapPixel(val, frame)
    local px = ST.GetPixelSize(frame)
    if px <= 0 then return val end
    return math_floor((val / px) + 0.5) * px
end

local EUI_ROUND_DIR = "Interface\\AddOns\\EllesmereUI\\media\\rounded\\"
local EUI_AURA_MASK_DIR = EUI_ROUND_DIR .. "aura-masks\\"
local EUI_AURA_SWIPE = EUI_AURA_MASK_DIR .. "aura-swipe.tga"
local SWIPE_UV_ZERO = { x = 0, y = 0 }
local SWIPE_UV_ONE = { x = 1, y = 1 }

ST.COLORS = {
    brand       = { 0.322, 0.839, 0.412, 1.00 }, -- 青草绿 #52D669
    track       = { 0.045, 0.050, 0.065, 0.88 },
    trackDeep   = { 0.030, 0.034, 0.046, 0.92 },
    border      = { 0.020, 0.022, 0.030, 0.96 },
    borderLight = { 0.240, 0.260, 0.310, 0.85 },
    trail       = { 0.960, 0.880, 0.880, 0.72 },
    latency     = { 0.960, 0.580, 0.450, 0.86 },
    interrupt   = { 0.920, 0.220, 0.260, 0.96 },
    channel     = { 0.280, 0.820, 0.680, 1.00 },
    aimGo       = { 0.360, 0.860, 0.560, 0.92 },
    aimStill    = { 0.980, 0.780, 0.280, 0.94 },
    aimClip     = { 0.940, 0.340, 0.380, 0.92 },
    combatIn    = { 0.960, 0.360, 0.380, 1.00 },
    combatOut   = { 0.340, 0.880, 0.700, 1.00 },
    vignette    = { 0.780, 0.060, 0.090, 1.00 },
    -- 语义强调色（统一规则）：战斗 HUD 用职业色；信息卡片 / 提示类用 info 青绿；
    -- positive 只表示「正面状态」（已附魔、增益、满耐久）；hostile 用于敌对玩家红名
    info        = { 0.440, 0.900, 0.920, 1.00 },
    positive    = { 0.360, 0.920, 0.560, 1.00 },
    hostile     = { 1.000, 0.300, 0.300, 1.00 },
    rested      = { 0.460, 0.780, 1.000, 1.00 },
    bossGold    = { 0.900, 0.740, 0.360, 1.00 },
    -- 全 UI 共用的「清透玻璃」底色：比全透明略深，能看清文字又不挡场景
    glass       = { 0.040, 0.046, 0.062, 0.24 },
}

-- 字号三档：说明 / 正文 / 标题（数值大字另用 value）；min = 自有文字的最小字号（2K 下 9px 中文发糊难读）
ST.FONT = { caption = 10, body = 12, title = 14, value = 16, min = 10 }

-- 圆角三档（默认圆角设置下的像素值；玩家在「圆角与动效」里改全局圆角时按比例缩放，设为 0 即全部直角）
ST.RADIUS = { sm = 4, md = 6, lg = 8 }

-- 暗玻璃表面三档：全套件面板只从这里取底板透明度 / 描边透明度 / 圆角，不再各写各的数字
--   window：独立窗口与弹出面板（副本追踪、复制框、诊断、扩展插件窗口……）
--   bar   ：工具条、抽屉、贴边小条（收件条、邮件抽屉、宏助手条……）
--   input ：内嵌输入框与内容框
ST.SURFACE = {
    window = { alpha = 0.93, borderAlpha = 0.88, radius = "lg" },
    bar    = { alpha = 0.92, borderAlpha = 0.86, radius = "md" },
    input  = { alpha = 0.96, borderAlpha = 0.70, radius = "sm" },
    -- 职业渐变流光卡（StyleLuminousCard / PaintLuminousCard）：card = 信息卡片，cardBar = 贴边工具条
    card    = { alpha = 0.82, borderAlpha = 0.72, radius = "lg" },
    cardBar = { alpha = 0.76, borderAlpha = 0.74, radius = "md" },
}

-- 圆角档位 -> 实际像素：未自定义全局圆角时直接用档位值；自定义后按「自定义值 / 默认 7」等比缩放
function ST.GetRadius(key)
    local base = ST.RADIUS[key] or ST.RADIUS.md
    local r = ST.GetCornerRadius(nil)
    if r == nil then return base end
    if r <= 0 then return 0 end
    return math_max(2, math_floor(base * r / 7 + 0.5))
end

-- 生成 Theme.StyleRoundedPanel 的选项：kind 取 ST.SURFACE 档位，extra 只放非视觉参数（accentBorder / fade 等）
function ST.SurfaceOpts(kind, extra)
    local s = ST.SURFACE[kind] or ST.SURFACE.window
    local o = { alpha = s.alpha, borderAlpha = s.borderAlpha, radius = ST.GetRadius(s.radius), surface = kind }
    if extra then
        for k, v in pairs(extra) do o[k] = v end
    end
    return o
end

-- 条内 / 卡片文字统一排版：无硬描边 + 1px 柔和投影（叠在亮色渐变条上依旧锐利，
-- OUTLINE + 投影两层叠加会把中文字形糊成一团）
function ST.ApplyText(fs, size, r, g, b, a)
    if not fs then return end
    local sz = size or ST.FONT.body
    if sz < ST.FONT.min then sz = ST.FONT.min end
    F.Theme.ApplyFont(fs, sz, "", r or 0.96, g or 0.97, b or 0.99, a or 1)
    if fs.SetShadowColor then
        fs:SetShadowColor(0, 0, 0, 0.78)
        fs:SetShadowOffset(1, -1)
    end
end

-- 全职业双端横向渐变色表：
--   bright = 左职业本色 -> 右向柔和亮白高光过渡（通透现代）
--   dark   = 左深沉暗职业基调 -> 右标准职业亮色（沉稳暗黑）
local CLASS_GRADIENTS = {
    HUNTER      = {
        bright = { 0.34, 0.68, 0.30,  0.76, 0.96, 0.68 },
        dark   = { 0.16, 0.38, 0.16,  0.60, 0.84, 0.45 },
    },
    MAGE        = {
        bright = { 0.20, 0.62, 0.86,  0.84, 0.95, 1.00 },
        dark   = { 0.10, 0.34, 0.58,  0.34, 0.78, 0.96 },
    },
    ROGUE       = {
        bright = { 0.84, 0.62, 0.22,  1.00, 0.93, 0.66 },
        dark   = { 0.48, 0.34, 0.10,  0.98, 0.86, 0.36 },
    },
    WARRIOR     = {
        bright = { 0.64, 0.42, 0.28,  0.94, 0.78, 0.62 },
        dark   = { 0.36, 0.22, 0.14,  0.78, 0.58, 0.42 },
    },
    PRIEST      = {
        bright = { 0.70, 0.74, 0.82,  0.98, 0.99, 1.00 },
        dark   = { 0.42, 0.46, 0.54,  0.92, 0.94, 0.98 },
    },
    WARLOCK     = {
        bright = { 0.46, 0.32, 0.74,  0.84, 0.74, 1.00 },
        dark   = { 0.26, 0.16, 0.46,  0.64, 0.50, 0.90 },
    },
    PALADIN     = {
        bright = { 0.86, 0.44, 0.62,  1.00, 0.82, 0.90 },
        dark   = { 0.52, 0.22, 0.36,  0.96, 0.58, 0.74 },
    },
    SHAMAN      = {
        bright = { 0.12, 0.42, 0.84,  0.56, 0.82, 1.00 },
        dark   = { 0.06, 0.22, 0.52,  0.22, 0.58, 0.96 },
    },
    DRUID       = {
        bright = { 0.86, 0.42, 0.12,  1.00, 0.78, 0.44 },
        dark   = { 0.50, 0.22, 0.06,  0.98, 0.54, 0.18 },
    },
    DEATHKNIGHT = {
        bright = { 0.70, 0.16, 0.24,  0.98, 0.54, 0.58 },
        dark   = { 0.40, 0.08, 0.12,  0.82, 0.22, 0.30 },
    },
    MONK        = {
        bright = { 0.12, 0.74, 0.52,  0.64, 0.98, 0.84 },
        dark   = { 0.06, 0.42, 0.30,  0.18, 0.88, 0.62 },
    },
    DEMONHUNTER = {
        bright = { 0.58, 0.20, 0.74,  0.90, 0.64, 1.00 },
        dark   = { 0.32, 0.10, 0.44,  0.72, 0.32, 0.88 },
    },
    EVOKER      = {
        bright = { 0.18, 0.58, 0.52,  0.62, 0.94, 0.86 },
        dark   = { 0.10, 0.34, 0.30,  0.28, 0.72, 0.64 },
    },
}

-- 主资源类型渐变（蓝/怒气/集中/能量/符能等）
local POWER_GRADIENTS = {
    [0] = { -- MANA
        bright = { 0.18, 0.50, 0.88,  0.64, 0.88, 1.00 },
        dark   = { 0.10, 0.28, 0.58,  0.28, 0.66, 0.98 },
    },
    [1] = { -- RAGE
        bright = { 0.78, 0.20, 0.22,  0.98, 0.56, 0.44 },
        dark   = { 0.44, 0.10, 0.12,  0.88, 0.28, 0.28 },
    },
    [2] = { -- FOCUS
        bright = { 0.82, 0.46, 0.18,  1.00, 0.80, 0.48 },
        dark   = { 0.48, 0.24, 0.08,  0.94, 0.58, 0.24 },
    },
    [3] = { -- ENERGY
        bright = { 0.86, 0.64, 0.18,  1.00, 0.92, 0.58 },
        dark   = { 0.50, 0.36, 0.08,  0.98, 0.82, 0.28 },
    },
    [6] = { -- RUNIC_POWER
        bright = { 0.12, 0.64, 0.82,  0.66, 0.95, 1.00 },
        dark   = { 0.06, 0.36, 0.50,  0.22, 0.82, 0.96 },
    },
}

local REACTION_GRADIENTS = {
    hostile  = { 0.78, 0.24, 0.28,  0.96, 0.52, 0.54 },
    neutral  = { 0.82, 0.64, 0.22,  0.98, 0.86, 0.48 },
    friendly = { 0.26, 0.72, 0.42,  0.62, 0.94, 0.70 },
}

-- 全局设置读取（未建档前自动回退合理默认）
function ST.GetMotionDB()
    if F.Modules and F.Modules.Get then
        local m = F.Modules.Get("motionFX")
        if m then return m:GetDB() end
    end
    return nil
end

function ST.IsMasterEnabled()
    local db = ST.GetMotionDB()
    return (not db) or (db.enabled ~= false)
end

-- 动效分项元数据（统一总控与设置页使用，新增/回退一目了然）
ST.FX_DEFAULTS = {
    intensity       = "standard", -- "off" | "soft" | "standard"
    smoothBars      = true,
    fx_smoothMain   = true,
    fx_trailTune    = true,
    fx_hitFlash     = true,
    fx_castTimer    = true,
    fx_castFinish   = true,
    fx_healPredict  = true,
    fx_targetArrive = true,
    fx_xpSmooth     = true,
    fx_timerBars    = true,
    fx_buttonPress  = true,
    fx_auraFeel     = true,
    fx_fadeCurve    = true,
    fx_plateOutline = true,
    fx_barTexture   = true,
    fx_barFlow      = true,
    fx_panelFade    = true,
    fx_buttonHover  = true,
    fx_procFeedback = true,
}

ST.FX_ITEMS = {
    { key = "fx_smoothMain",   label = "主条平滑",     tip = "血蓝条变化时平滑过渡，换目标或死亡时瞬切。" },
    { key = "fx_trailTune",    label = "掉血拖尾",     tip = "受击掉血后留出柔和残影并平滑追赶。" },
    { key = "fx_hitFlash",     label = "受击治疗闪",   tip = "掉血时血条短闪，受治疗时扫过柔绿光波。" },
    { key = "fx_castTimer",    label = "施法原生计时", tip = "施法条走客户端计时，省性能且副本内保样式。" },
    { key = "fx_castFinish",   label = "施法收尾",     tip = "施法完成、打断或失败时播放简短收尾动效。" },
    { key = "fx_healPredict",  label = "治疗护盾预估", tip = "血条上叠加即将到账的治疗、吸收盾与溢出标。" },
    { key = "fx_targetArrive", label = "换目标滑入",   tip = "切换目标时目标框轻滑到位，血条顺滑推进。" },
    { key = "fx_xpSmooth",     label = "经验条平滑",   tip = "经验与声望条平滑推进，涨经验时亮起增益段。" },
    { key = "fx_timerBars",    label = "计时原生驱动", tip = "掷点、武器特效和灵魂石条走原生计时，更省性能。" },
    { key = "fx_buttonPress",  label = "按键下沉",     tip = "按下技能时图标微沉并弹性回弹。" },
    { key = "fx_auraFeel",     label = "光环动效",     tip = "光环出现时轻柔滑入，剩余不足 5 秒时闪烁提醒。" },
    { key = "fx_fadeCurve",    label = "淡隐缓动",     tip = "让脱战淡隐的淡入淡出过渡更自然顺滑。" },
    { key = "fx_plateOutline", label = "目标板描边",   tip = "切目标时为当前目标姓名板顺滑画出细边框。" },
    { key = "fx_barTexture",   label = "条体立体感",   tip = "血蓝条使用立体明暗材质与边缘光晕（需重启游戏）。" },
    { key = "fx_barFlow",      label = "条内流光",     tip = "血蓝、目标、施法等进度条内持续流动光纹。" },
    { key = "fx_panelFade",    label = "面板淡入",     tip = "打开或关闭工具面板与弹窗时平滑淡入淡出。" },
    { key = "fx_buttonHover",  label = "按钮悬停",     tip = "鼠标移入按钮与关闭键时平滑浮现微光边框。" },
    { key = "fx_procFeedback", label = "触发脉冲",     tip = "武器与技能特效触发或刷新时播放轻柔高亮反馈。" },
}

local SMOOTH_GATED_KEYS = {
    fx_smoothMain = true,
    fx_xpSmooth   = true,
}

function ST.GetFXIntensity(override)
    if type(override) == "table" then
        if override.forceOff then return "off" end
        if override.intensity then return override.intensity end
    end
    if not ST.IsMasterEnabled() then return "off" end
    local db = ST.GetMotionDB()
    local val = db and db.intensity or "standard"
    if val ~= "off" and val ~= "soft" and val ~= "standard" then
        return "standard"
    end
    return val
end

function ST.GetFXScale(override)
    local inten = ST.GetFXIntensity(override)
    if inten == "off" then return 0 end
    if inten == "soft" then return 0.6 end
    return 1.0
end

function ST.IsSmoothBarsEnabled(override)
    if type(override) == "table" then
        if override.forceOff then return false end
        if override.smoothBars ~= nil then return override.smoothBars == true end
        if override.intensity == "off" then return false end
        if override.forceAll then return true end
    end
    if ST.GetFXIntensity(override) == "off" then return false end
    local db = ST.GetMotionDB()
    return (not db) or (db.smoothBars ~= false)
end

function ST.IsFXEnabled(fxKey, override)
    if type(override) == "table" then
        if override.forceOff then return false end
        if override.intensity == "off" then return false end
        if fxKey and override[fxKey] ~= nil then return override[fxKey] == true end
        if override.forceAll then return true end
    end
    if ST.GetFXIntensity() == "off" then return false end
    local db = ST.GetMotionDB()
    if fxKey and SMOOTH_GATED_KEYS[fxKey] and db and db.smoothBars == false then
        return false
    end
    if not fxKey then return true end
    return (not db) or (db[fxKey] ~= false)
end

-- 2-T 自制条体与火花贴图解析（fx_barTexture 关闭时完全退回 FLAT / SPARK_BLADE）
function ST.GetBarFillTexture(seamless, override)
    if ST.IsFXEnabled("fx_barTexture", override) then
        return seamless and ST.TEX.BAR_FILL_SEAMLESS or ST.TEX.BAR_FILL_SHADED
    end
    return ST.TEX.FLAT
end

function ST.GetSparkTexture(override)
    if ST.IsFXEnabled("fx_barTexture", override) then
        return ST.TEX.SPARK_SOFT
    end
    return ST.TEX.SPARK_BLADE
end

function ST.GetEdgeBloomTexture(override)
    if ST.IsFXEnabled("fx_barTexture", override) then
        return ST.TEX.BAR_EDGE_BLOOM
    end
    return ST.TEX.SOFT_GLOW
end

function ST.GetGradientMode()
    local db = ST.GetMotionDB()
    return (db and db.gradientStyle) or "bright"
end

function ST.GetCornerRadius(fallback)
    local db = ST.GetMotionDB()
    local r = db and F.PlainNumber(db.cornerRadius, nil) or nil
    if r == nil then return fallback or 7 end
    if r <= 0 then return 0 end
    -- 低于 7 的圆角在 1px 实机下几乎看不出来，统一抬到 7 起，边缘更顺。
    return math_max(7, math_min(12, math_floor(r + 0.5)))
end

function ST.GetClassGradient(classToken, mode)
    local cls = classToken or F.GetPlayerClass()
    local m = mode or ST.GetGradientMode()
    local entry = CLASS_GRADIENTS[cls]
    if entry then
        local g = entry[m] or entry.bright
        return g[1], g[2], g[3], g[4], g[5], g[6]
    end
    local r, g, b = F.Theme.GetAccent()
    if m == "dark" then
        return r * 0.5, g * 0.5, b * 0.5, r, g, b
    end
    return r * 0.85, g * 0.85, b * 0.85, math_min(1, r * 0.45 + 0.55), math_min(1, g * 0.45 + 0.55), math_min(1, b * 0.45 + 0.55)
end

function ST.GetPowerGradient(powerType, mode)
    local pt = F.PlainNumber(powerType, 0) or 0
    local m = mode or ST.GetGradientMode()
    local entry = POWER_GRADIENTS[pt]
    if entry then
        local g = entry[m] or entry.bright
        return g[1], g[2], g[3], g[4], g[5], g[6]
    end
    return ST.GetClassGradient(nil, m)
end

function ST.GetUnitGradient(unit, mode)
    if not unit then
        return ST.GetClassGradient(nil, mode)
    end
    local okP, isPlayer = pcall(_G.UnitIsPlayer, unit)
    if okP and not F.IsSecret(isPlayer) and isPlayer then
        local okC, _, cls = pcall(_G.UnitClass, unit)
        if okC and not F.IsSecret(cls) and cls then
            return ST.GetClassGradient(cls, mode)
        end
    end
    local okR, react = pcall(_G.UnitReaction, unit, "player")
    react = okR and F.PlainNumber(react, nil) or nil
    local g
    if react and react <= 3 then
        g = REACTION_GRADIENTS.hostile
    elseif react == 4 then
        g = REACTION_GRADIENTS.neutral
    elseif react and react >= 5 then
        g = REACTION_GRADIENTS.friendly
    else
        g = REACTION_GRADIENTS.hostile
    end
    return g[1], g[2], g[3], g[4], g[5], g[6]
end

-- 零 GC 复用 Color 对象，安全应用水平/垂直渐变
local c1 = _G.CreateColor and _G.CreateColor(1, 1, 1, 1) or nil
local c2 = _G.CreateColor and _G.CreateColor(1, 1, 1, 1) or nil

function ST.ApplyGradient(tex, orient, r1, g1, b1, a1, r2, g2, b2, a2)
    if not tex then return false end
    if c1 and c2 and tex.SetGradient then
        c1:SetRGBA(r1, g1, b1, a1 or 1)
        c2:SetRGBA(r2, g2, b2, a2 or 1)
        local ok = pcall(tex.SetGradient, tex, orient or "HORIZONTAL", c1, c2)
        if ok then return true end
    end
    if tex.SetVertexColor then
        pcall(tex.SetVertexColor, tex, (r1 + r2) * 0.5, (g1 + g2) * 0.5, (b1 + b2) * 0.5, a1 or 1)
    end
    return false
end

function ST.ApplyBarGradient(statusBar, r1, g1, b1, r2, g2, b2, alpha, reverse)
    if not statusBar then return end
    local tex = statusBar.GetStatusBarTexture and statusBar:GetStatusBarTexture() or nil
    if not tex then return end
    local a = alpha or 1
    if reverse then
        ST.ApplyGradient(tex, "HORIZONTAL", r2, g2, b2, a, r1, g1, b1, a)
    else
        ST.ApplyGradient(tex, "HORIZONTAL", r1, g1, b1, a, r2, g2, b2, a)
    end
end

-- 规范化贴图路径比较（WoW 实机 GetTexture() 对自定义 .tga 常返回小写、无 .tga 后缀或数字 FileID）
function ST.SameTexturePath(a, b)
    if F.IsSecret(a) or F.IsSecret(b) then return false end
    if a == b then return true end
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    local na = a:lower():gsub("/", "\\"):gsub("%.tga$", ""):gsub("%.blp$", "")
    local nb = b:lower():gsub("/", "\\"):gsub("%.tga$", ""):gsub("%.blp$", "")
    return na == nb
end

-- 将纯色填充升级为与施法条同源的柔和横向渐变（自动跳过机密值、透明色与纯白渐变复位色）
function ST.ApplySoftFlatGradient(tex, r, g, b, a, reverse)
    if not tex then return false end
    if F.IsSecret(r) or F.IsSecret(g) or F.IsSecret(b) or F.IsSecret(a) then return false end
    local nr = F.PlainNumber(r, nil)
    local ng = F.PlainNumber(g, nil)
    local nb = F.PlainNumber(b, nil)
    local na = (a == nil) and 1 or F.PlainNumber(a, nil)
    if not (nr and ng and nb and na) then return false end
    if na <= 0.05 then return false end
    if nr >= 0.995 and ng >= 0.995 and nb >= 0.995 then return false end
    if nr <= 0.005 and ng <= 0.005 and nb <= 0.005 then return false end
    local r1, g1, b1 = nr * 0.76, ng * 0.76, nb * 0.76
    local r2 = math_min(1, nr * 0.80 + 0.24)
    local g2 = math_min(1, ng * 0.80 + 0.24)
    local b2 = math_min(1, nb * 0.80 + 0.24)
    if reverse then
        return ST.ApplyGradient(tex, "HORIZONTAL", r2, g2, b2, na, r1, g1, b1, na)
    end
    return ST.ApplyGradient(tex, "HORIZONTAL", r1, g1, b1, na, r2, g2, b2, na)
end

-- 物理 1:1 像素对齐系数与整像素吸附
local function GetPerfectScale()
    local EUI = _G.EllesmereUI
    if EUI and EUI.PP and type(EUI.PP.perfect) == "number" and EUI.PP.perfect > 0 then
        return EUI.PP.perfect
    end
    local ph = nil
    if _G.GetPhysicalScreenSize then
        local _, h = _G.GetPhysicalScreenSize()
        ph = h
    end
    ph = F.PlainNumber(ph, 1080) or 1080
    if ph <= 0 then ph = 1080 end
    return 768 / ph
end

function ST.GetPixel(frame)
    local perfect = GetPerfectScale()
    local sc = nil
    if frame and frame.GetEffectiveScale then
        local ok, es = pcall(frame.GetEffectiveScale, frame)
        if ok then sc = F.PlainNumber(es, nil) end
    end
    if not sc or sc <= 0 then
        local EUI = _G.EllesmereUI
        if EUI and EUI.PP and type(EUI.PP.mult) == "number" and EUI.PP.mult > 0 then
            return EUI.PP.mult
        end
        sc = _G.UIParent and F.PlainNumber(_G.UIParent:GetScale(), 1) or 1
    end
    if sc <= 0 then sc = 1 end
    return perfect / sc
end

function ST.Snap(v)
    local px = ST.GetPixel()
    return math_floor(v / px + 0.5) * px
end

-- 1 物理像素细线：按宿主有效缩放算出恰好 1 物理像素的粗细，并关闭像素吸附，
-- 非整数 UI 缩放下也不会发虚或忽粗忽细。vertical = true 时设置宽度，否则设置高度。
function ST.Hairline(tex, vertical)
    if not tex then return end
    local px = ST.GetPixel(tex.GetParent and tex:GetParent() or nil)
    if vertical then tex:SetWidth(px) else tex:SetHeight(px) end
    local PP = _G.EllesmereUI and _G.EllesmereUI.PP
    if PP and PP.DisablePixelSnap then
        pcall(PP.DisablePixelSnap, tex)
    elseif tex.SetSnapToPixelGrid then
        pcall(tex.SetSnapToPixelGrid, tex, false)
        if tex.SetTexelSnappingBias then pcall(tex.SetTexelSnappingBias, tex, 0) end
    end
end

-- GPU 9 宫格物理像素级圆角遮罩与 1px 同心抗锯齿细描边
-- （复用 EllesmereUI/media/rounded 1~16px 资产，border 运行于 1:1 物理像素层 + 整像素边吸附 +
--  正文遮罩内缩 1px 杜绝高光色渗透黑边形成毛边/锯齿；每次改半径前严格先分离再重绑，弱表零污染）
local roundState = setmetatable({}, { __mode = "k" })
local activePixelBorders = setmetatable({}, { __mode = "k" })
local hookedMaskedTex = setmetatable({}, { __mode = "k" })
local hookedHostShow = setmetatable({}, { __mode = "k" })
local hookedHostSize = setmetatable({}, { __mode = "k" })
local roundedSwipes = setmetatable({}, { __mode = "k" })
local maskedTexHost = setmetatable({}, { __mode = "kv" })
local attachedMask = setmetatable({}, { __mode = "kv" })
local isIconTex = setmetatable({}, { __mode = "k" })
local keepLoadedTex = setmetatable({}, { __mode = "k" })
local customMaskSpec = setmetatable({}, { __mode = "k" })
local hostCustomTex = setmetatable({}, { __mode = "k" })
local pendingMasks = {}
local pendingBorderHoles = {}
local stalledMasks = setmetatable({}, { __mode = "k" })
local stalledBorderHoles = setmetatable({}, { __mode = "k" })
local borderHoleTokens = setmetatable({}, { __mode = "k" })
local borderHoleSeq = 0
local maskWaitFrame = nil
local scaleWatchFrame = nil

-- 贴图加载三态：true = 已加载；false = 确定未加载；nil = 读不到（12.x 保密布尔值或调用失败）。
-- 读不到或确定未加载时绝不能强行挂圆角遮罩，否则 WoW 12.1 引擎会把该贴图整格画成空白且加载完也不重绘。
local function TextureLoadState(obj)
    if not obj then return false end
    if not obj.IsObjectLoaded then return true end
    local ok, loaded = pcall(obj.IsObjectLoaded, obj)
    if not ok then return nil end
    if F.IsSecret(loaded) then return nil end
    return loaded == true
end

local function IsVisibleSafe(obj)
    if not obj then return false end
    if not obj.IsVisible then return true end
    local ok, vis = pcall(obj.IsVisible, obj)
    if not ok or F.IsSecret(vis) then return false end
    return vis == true
end

-- 判断贴图对象当前是否处于「完全没赋图」的空槽状态（例如空动作条格的 icon）：
-- 空槽不需要挂遮罩，也绝不能在超时后强挂（否则之后拖入新技能或换页时遮罩已经挂在未加载的新图上）。
local function IsEmptyUnassignedTex(tex)
    if not tex or not tex.GetTexture then return false end
    local okT, t = pcall(tex.GetTexture, tex)
    if not okT or F.IsSecret(t) or t ~= nil then return false end
    if tex.GetAtlas then
        local okA, a = pcall(tex.GetAtlas, tex)
        if not okA or F.IsSecret(a) or a ~= nil then return false end
    end
    return true
end

-- 贴图确定没加载完时最多等约 10 秒（600 帧）；读不到（保密值）最多试 12 帧避免战斗中空转 OnUpdate；
-- 隐藏态最多等 5 帧即转入 stalledMasks（由 OnShow / Show / SetShown 瞬间唤醒，零后台轮询）。
-- 任何超时分支都绝不强行挂遮罩（宁可暂时直角，绝不空白）。
local MASK_WAIT_MAX = 600
local MASK_SECRET_MAX = 12
local MASK_HIDDEN_MAX = 5

local function DetachMaskTrack(tex, mask)
    if not (tex and mask) then return end
    if tex.RemoveMaskTexture then
        pcall(tex.RemoveMaskTexture, tex, mask)
    end
    if attachedMask[tex] == mask then
        attachedMask[tex] = nil
    end
end

local function ApplyMaskNow(tex, mask, forceRebind)
    if not (tex and mask and tex.AddMaskTexture) then return end
    if attachedMask[tex] == mask then
        if not forceRebind then return end
        if tex.RemoveMaskTexture then
            pcall(tex.RemoveMaskTexture, tex, mask)
        end
        attachedMask[tex] = nil
    end
    local ok = pcall(tex.AddMaskTexture, tex, mask)
    if ok then
        attachedMask[tex] = mask
    end
end

local function ResolveTexTarget(tex)
    local spec = customMaskSpec[tex]
    if spec and spec.mask then
        return spec.host, spec.mask, spec.isIcon == true, spec.keepIfLoaded == true
    end
    local h = maskedTexHost[tex]
    local st = h and roundState[h]
    if st and st.mask and st.masked[tex] then
        return h, st.mask, isIconTex[tex] == true, keepLoadedTex[tex] == true
    end
    return nil, nil, false, false
end

local function EnsureMaskWaitFrame()
    if maskWaitFrame then return maskWaitFrame end
    maskWaitFrame = CreateFrame("Frame")
    maskWaitFrame:Hide()
    maskWaitFrame:SetScript("OnUpdate", function(self)
        local anyLeft = false
        for tex, entry in pairs(pendingMasks) do
            local mask = entry.mask
            if not (tex and mask)
                or F.IsForbiddenFrame(tex)
                or F.IsForbiddenFrame(mask) then
                pendingMasks[tex] = nil
            else
                entry.tries = entry.tries + 1
                local ls, lm = TextureLoadState(tex), TextureLoadState(mask)
                local needVis = (entry.settleNeed or 1) >= 2
                if ls == false and IsEmptyUnassignedTex(tex) then
                    -- 空技能格：不必每帧空轮询，等真正 SetTexture / SetAtlas / Show 时再挂
                    pendingMasks[tex] = nil
                    stalledMasks[tex] = mask
                elseif needVis and not IsVisibleSafe(tex) then
                    -- 隐藏中的动态图标不提交 GPU 渲染：短暂宽限几帧（覆盖 SetTexture 后紧接 Show），仍隐藏则停轮询等 OnShow 唤醒
                    entry.visibleReady = 0
                    entry.hiddenTicks = (entry.hiddenTicks or 0) + 1
                    if entry.hiddenTicks >= MASK_HIDDEN_MAX then
                        pendingMasks[tex] = nil
                        stalledMasks[tex] = mask
                    else
                        anyLeft = true
                    end
                else
                    entry.hiddenTicks = 0
                    if ls == true and lm == true then
                        entry.visibleReady = (entry.visibleReady or 0) + 1
                        -- 动态图标/换图后必须先在可见态完整绘制至少 1 帧无遮罩原图，确保 GPU 纹理上传就绪后再挂圆角遮罩
                        if entry.visibleReady >= (entry.settleNeed or 1) then
                            pendingMasks[tex] = nil
                            stalledMasks[tex] = nil
                            ApplyMaskNow(tex, mask, false)
                        else
                            anyLeft = true
                        end
                    elseif (ls == nil or lm == nil) and entry.tries >= MASK_SECRET_MAX then
                        pendingMasks[tex] = nil
                        stalledMasks[tex] = mask
                    elseif entry.tries < MASK_WAIT_MAX then
                        entry.visibleReady = 0
                        anyLeft = true
                    else
                        -- 绝不强挂遮罩：留在 stalledMasks 等后续事件/显形补挂
                        pendingMasks[tex] = nil
                        stalledMasks[tex] = mask
                    end
                end
            end
        end
        for keyObj, entry in pairs(pendingBorderHoles) do
            local fill, hole, outer = entry.fill, entry.hole, entry.outer
            if not (keyObj and fill and hole)
                or borderHoleTokens[keyObj] ~= entry.token
                or F.IsForbiddenFrame(keyObj)
                or F.IsForbiddenFrame(fill) then
                pendingBorderHoles[keyObj] = nil
            else
                entry.tries = entry.tries + 1
                local lf = TextureLoadState(fill)
                local lh = TextureLoadState(hole)
                local lo = outer and TextureLoadState(outer) or true
                if lf == true and lh == true and lo == true then
                    pendingBorderHoles[keyObj] = nil
                    stalledBorderHoles[keyObj] = nil
                    if borderHoleTokens[keyObj] == entry.token then
                        if outer and fill.AddMaskTexture then
                            pcall(fill.AddMaskTexture, fill, outer)
                        end
                        if fill.AddMaskTexture then
                            pcall(fill.AddMaskTexture, fill, hole)
                        end
                        fill:Show()
                        if entry.onReady then pcall(entry.onReady, keyObj) end
                    end
                elseif (lf == nil or lh == nil or lo == nil) and entry.tries >= MASK_SECRET_MAX then
                    pendingBorderHoles[keyObj] = nil
                    stalledBorderHoles[keyObj] = entry
                elseif entry.tries < MASK_WAIT_MAX then
                    anyLeft = true
                else
                    -- 孔遮罩超时仍未就绪：保持 fill 隐藏，记入 stalledBorderHoles 等后续重试，绝不画成实心色块盖住图标
                    pendingBorderHoles[keyObj] = nil
                    stalledBorderHoles[keyObj] = entry
                end
            end
        end
        if not anyLeft then
            self:Hide()
        end
    end)
    return maskWaitFrame
end

-- WoW 12.1 异步贴图 + 遮罩引擎保护：
-- 1) 绝不对暴雪/外部图标强行调用 SetBlockingLoadsRequested(true)（仅用于我们自己的遮罩/描边 .tga）；
-- 2) 贴图未就绪、处于隐藏态、或刚经历 SetTexture/SetAtlas 换图时，一律先卸除遮罩，
--    待可见且 IsObjectLoaded() == true 后至少完整绘制 1 帧（settleNeed=2）再无感补回圆角，彻底根治整格变空与左上碎块。
local function AttachMaskSafely(tex, mask, host, fromSwap, isIcon, keepIfLoaded)
    if not (tex and mask and tex.AddMaskTexture) then return end
    stalledMasks[tex] = nil
    local ls, lm = TextureLoadState(tex), TextureLoadState(mask)
    if ls == false and IsEmptyUnassignedTex(tex) then
        DetachMaskTrack(tex, mask)
        pendingMasks[tex] = nil
        stalledMasks[tex] = mask
        return
    end
    local vis = IsVisibleSafe(tex)
    -- 圆形技能球/目标头像等高频切换图标：已挂遮罩且新图与遮罩均已加载且可见时直接保持，避免每次施法闪一帧方角
    if keepIfLoaded and attachedMask[tex] == mask and ls == true and lm == true and vis then
        pendingMasks[tex] = nil
        return
    end
    local needSettle = (isIcon == true) or (fromSwap == true)
    if not needSettle and ls == true and lm == true then
        pendingMasks[tex] = nil
        ApplyMaskNow(tex, mask, false)
        return
    end
    DetachMaskTrack(tex, mask)
    local settleNeed = needSettle and 2 or 1
    pendingMasks[tex] = {
        mask = mask,
        host = host,
        tries = 0,
        visibleReady = 0,
        hiddenTicks = 0,
        settleNeed = settleNeed,
    }
    EnsureMaskWaitFrame():Show()
end

local function RetryStalledBorderHole(keyObj, entry)
    if not (keyObj and entry and entry.fill and entry.hole) then return end
    if borderHoleTokens[keyObj] ~= entry.token then
        stalledBorderHoles[keyObj] = nil
        return
    end
    stalledBorderHoles[keyObj] = nil
    local fill, hole, outer = entry.fill, entry.hole, entry.outer
    local lf = TextureLoadState(fill)
    local lh = TextureLoadState(hole)
    local lo = outer and TextureLoadState(outer) or true
    if lf == true and lh == true and lo == true then
        if outer and fill.AddMaskTexture then pcall(fill.AddMaskTexture, fill, outer) end
        if fill.AddMaskTexture then pcall(fill.AddMaskTexture, fill, hole) end
        fill:Show()
        if entry.onReady then pcall(entry.onReady, keyObj) end
    else
        entry.tries = 0
        pendingBorderHoles[keyObj] = entry
        EnsureMaskWaitFrame():Show()
    end
end

local ReseatHostBodyMask -- 前向声明
local FitPixelRoundedBorder -- 前向声明
local SyncRoundedCooldownSwipe -- 前向声明

local function WakeHostStalled(host)
    if not host then return end
    local st = roundState[host]
    if st then
        if st.borderFrame and st.borderFrame:IsShown() and st.borderReqRadius and st.borderReqRadius > 0 then
            st.maskSizePending = nil
            FitPixelRoundedBorder(host, st)
        elseif st.maskSizePending and st.radius and st.radius > 0 then
            st.maskSizePending = nil
            ReseatHostBodyMask(host, st, st.maskReqR or st.radius, st.maskInset or 0)
        elseif st.roundedSwipeCDs then
            SyncRoundedCooldownSwipe(host, st)
        end
        if st.mask then
            for tex in pairs(st.masked) do
                if stalledMasks[tex] == st.mask then
                    AttachMaskSafely(tex, st.mask, host, false, isIconTex[tex] == true, keepLoadedTex[tex] == true)
                end
            end
        end
        if st.borderFrame and stalledBorderHoles[st.borderFrame] then
            RetryStalledBorderHole(st.borderFrame, stalledBorderHoles[st.borderFrame])
        end
    end
    local customSet = hostCustomTex[host]
    if customSet then
        for tex in pairs(customSet) do
            if stalledMasks[tex] then
                local h, m, ic, kl = ResolveTexTarget(tex)
                if m then AttachMaskSafely(tex, m, h, false, ic, kl) end
            end
        end
    end
    if stalledBorderHoles[host] then
        RetryStalledBorderHole(host, stalledBorderHoles[host])
    end
end

local function OnHostSizeChanged(host)
    if F.IsForbiddenFrame(host) then return end
    local st = roundState[host]
    if not st then return end
    if st.borderFrame and st.borderFrame:IsShown() and st.borderReqRadius and st.borderReqRadius > 0 then
        FitPixelRoundedBorder(host, st)
    elseif st.radius and st.radius > 0 then
        ReseatHostBodyMask(host, st, st.maskReqR or st.radius, st.maskInset or 0)
    elseif st.roundedSwipeCDs then
        SyncRoundedCooldownSwipe(host, st)
    end
end

local function EnsureHostSizeHook(host)
    if not host or hookedHostSize[host] or F.IsForbiddenFrame(host) then return end
    if host.HookScript and host.HasScript and host:HasScript("OnSizeChanged") then
        hookedHostSize[host] = true
        host:HookScript("OnSizeChanged", OnHostSizeChanged)
    end
end

local function EnsureHostShowHook(host)
    if F.IsForbiddenFrame(host) then return end
    EnsureHostSizeHook(host)
    if hookedHostShow[host] then return end
    if host.HookScript and host.HasScript and host:HasScript("OnShow") then
        hookedHostShow[host] = true
        host:HookScript("OnShow", WakeHostStalled)
    end
end

local function OnMaskedTexChanged(self)
    local h, m, ic, kl = ResolveTexTarget(self)
    if m then
        AttachMaskSafely(self, m, h, true, ic, kl)
    end
end

local function OnMaskedColorChanged(self)
    local h, m, ic, kl = ResolveTexTarget(self)
    if not m then return end
    -- SetColorTexture 保留既有遮罩且无异步文件流；仅在未挂上或挂起时补挂，避免反复卸挂造成闪烁
    if attachedMask[self] == m and not pendingMasks[self] and not stalledMasks[self] then
        return
    end
    AttachMaskSafely(self, m, h, false, ic, kl)
end

local function OnMaskedTexShown(self)
    if not stalledMasks[self] then return end
    local h, m, ic, kl = ResolveTexTarget(self)
    if m then
        AttachMaskSafely(self, m, h, false, ic, kl)
    end
end

local function OnMaskedTexSetShown(self, shown)
    if not stalledMasks[self] then return end
    if not F.IsSecret(shown) and shown == false then return end
    local h, m, ic, kl = ResolveTexTarget(self)
    if m then
        AttachMaskSafely(self, m, h, false, ic, kl)
    end
end

local function EnsureTexHooks(tex)
    if not tex or hookedMaskedTex[tex] or F.IsForbiddenFrame(tex) then return end
    hookedMaskedTex[tex] = true
    if tex.SetTexture then _G.hooksecurefunc(tex, "SetTexture", OnMaskedTexChanged) end
    if tex.SetAtlas then _G.hooksecurefunc(tex, "SetAtlas", OnMaskedTexChanged) end
    if tex.SetColorTexture then _G.hooksecurefunc(tex, "SetColorTexture", OnMaskedColorChanged) end
    if tex.Show then _G.hooksecurefunc(tex, "Show", OnMaskedTexShown) end
    if tex.SetShown then _G.hooksecurefunc(tex, "SetShown", OnMaskedTexSetShown) end
end

-- 脱战 / 过图 / 法术与动作条变动后，把此前因受限态、隐藏或未加载而暂缓的圆角与描边孔洞补挂上
do
    local retryTexBuf, retryMaskBuf = {}, {}
    local retryHoleKeyBuf, retryHoleEntryBuf = {}, {}
    local retry = CreateFrame("Frame")
    retry:RegisterEvent("PLAYER_REGEN_ENABLED")
    retry:RegisterEvent("PLAYER_ENTERING_WORLD")
    retry:RegisterEvent("SPELLS_CHANGED")
    retry:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
    retry:RegisterEvent("ACTIONBAR_PAGE_CHANGED")
    retry:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
    retry:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")
    retry:RegisterEvent("PET_BAR_UPDATE")
    retry:SetScript("OnEvent", function()
        -- 复用静态缓冲并跳过仍为空槽的图标贴图，彻底消除战斗中 PET_BAR_UPDATE 频繁拷表与唤醒 maskWaitFrame 空转
        if next(stalledMasks) ~= nil then
            local n = 0
            for tex, mask in pairs(stalledMasks) do
                if not IsEmptyUnassignedTex(tex) then
                    n = n + 1
                    retryTexBuf[n] = tex
                    retryMaskBuf[n] = mask
                end
            end
            for i = 1, n do
                local tex, mask = retryTexBuf[i], retryMaskBuf[i]
                retryTexBuf[i], retryMaskBuf[i] = nil, nil
                local h, curMask, ic, kl = ResolveTexTarget(tex)
                if curMask == mask then
                    stalledMasks[tex] = nil
                    AttachMaskSafely(tex, mask, h, false, ic, kl)
                else
                    stalledMasks[tex] = nil
                end
            end
        end
        if next(stalledBorderHoles) ~= nil then
            local m = 0
            for keyObj, entry in pairs(stalledBorderHoles) do
                m = m + 1
                retryHoleKeyBuf[m] = keyObj
                retryHoleEntryBuf[m] = entry
            end
            for i = 1, m do
                local keyObj, entry = retryHoleKeyBuf[i], retryHoleEntryBuf[i]
                retryHoleKeyBuf[i], retryHoleEntryBuf[i] = nil, nil
                RetryStalledBorderHole(keyObj, entry)
            end
        end
    end)
end

local function HasEUIRounded()
    return _G.EllesmereUI ~= nil or F.IsAddOnLoaded("EllesmereUI")
end
ST.HasEUIRounded = HasEUIRounded
ST.EUI_ROUND_DIR = EUI_ROUND_DIR
ST.EUI_AURA_MASK_DIR = EUI_AURA_MASK_DIR

local function SetNineSlice(obj, path, margin, wrap)
    if not obj then return end
    if obj.SetBlockingLoadsRequested then
        pcall(obj.SetBlockingLoadsRequested, obj, true)
    end
    if wrap then
        pcall(obj.SetTexture, obj, path, wrap, wrap)
    else
        pcall(obj.SetTexture, obj, path)
    end
    if obj.SetTextureSliceMargins then
        pcall(obj.SetTextureSliceMargins, obj, margin, margin, margin, margin)
    end
    local sm = _G.Enum and _G.Enum.UITextureSliceMode and _G.Enum.UITextureSliceMode.Stretched
    if sm and obj.SetTextureSliceMode then
        pcall(obj.SetTextureSliceMode, obj, sm)
    end
end
ST.SetNineSlice = SetNineSlice

-- WoW 12.1 (D3D12) 引擎铁律：绝不对整图 MaskTexture 调用 SetTextureSliceMargins（哪怕传 0,0,0,0）！
-- 只要对一个 MaskTexture 调过一次 SetTextureSliceMargins，引擎就会永久激活其 9 宫格着色器路径，
-- 导致部分 CASC 技能图标（例如「极速再生」FileDataID 1850550）在动作条整格空白、在 Tooltip 碎成左上残片。
local function SetWholeMask(obj, path)
    if not obj then return end
    if obj.SetBlockingLoadsRequested then
        pcall(obj.SetBlockingLoadsRequested, obj, true)
    end
    pcall(obj.SetTexture, obj, path, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
end
ST.SetWholeMask = SetWholeMask

local function GetSizeSafe(region)
    if not (region and region.GetSize) then return nil, nil end
    local ok, w, h = pcall(region.GetSize, region)
    if not ok then return nil, nil end
    w = F.PlainNumber(w, nil)
    h = F.PlainNumber(h, nil)
    if not (w and h) or w <= 0 or h <= 0 then return nil, nil end
    return w, h
end

local function GetHalfSideSafe(region)
    local w, h = GetSizeSafe(region)
    if not (w and h) then return nil end
    return math_min(w, h) * 0.5
end

-- 为正方形/近正方形图标计算 64x64 整图圆角遮罩（aura-masks/round-1..16.tga）编号，
-- 与 EllesmereUI.RoundAuraCorners 使用同一算法：绝不对动态游戏图标使用 9 宫格切片遮罩，
-- 且让圆角弧略微嵌进 1px 描边内沿，做到零缝隙、零锯齿、零空白。
local function ComputeWholeIconShape(innerRadius, w, h, edge)
    local ins = edge or 0
    local bodyW = math_max(2, (w or 36) - 2 * ins)
    local bodyH = math_max(2, (h or 36) - 2 * ins)
    local inner = math_max(1, innerRadius or 4)
    local outerR = inner + ins
    local shape = math_min(16, math_max(1, math_ceil(64 * inner / math_max(2, bodyW + bodyH))))
    if ins > 0 and shape > 1 and (shape - 1) * math_min(bodyW, bodyH) / 32 >= outerR - 3 * ins then
        shape = shape - 1
    end
    return shape
end

function ST.SetWholeIconMask(mask, innerRadius, w, h, edge)
    if not (mask and HasEUIRounded()) then return nil end
    local shape = ComputeWholeIconShape(innerRadius, w, h, edge)
    SetWholeMask(mask, EUI_AURA_MASK_DIR .. "round-" .. shape .. ".tga")
    return shape
end

local function SeatPixelLayer(bf, host, k)
    if not (bf and host and host.GetLeft) then return end
    local okL, l = pcall(host.GetLeft, host)
    if not okL then return end
    local okT, t = pcall(host.GetTop, host)
    local okR, r = pcall(host.GetRight, host)
    local okB, b = pcall(host.GetBottom, host)
    if not (okT and okR and okB) then return end
    l = F.PlainNumber(l, nil); t = F.PlainNumber(t, nil)
    r = F.PlainNumber(r, nil); b = F.PlainNumber(b, nil)
    if not (l and t and r and b) then return end
    if (r - l) <= 0.01 or (t - b) <= 0.01 then return end
    l, t, r, b = l * k, t * k, r * k, b * k
    local dl = math_floor(l + 0.5) - l
    local dt = math_floor(t + 0.5) - t
    local dr = math_floor(r + 0.5) - r
    local db = math_floor(b + 0.5) - b
    if bf._sl == dl and bf._st == dt and bf._sr == dr and bf._sb == db then return end
    bf._sl, bf._st, bf._sr, bf._sb = dl, dt, dr, db
    bf:ClearAllPoints()
    bf:SetPoint("TOPLEFT", host, "TOPLEFT", dl, dt)
    bf:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", dr, db)
end

function ST.ResolveMaskPath(radius)
    local r = math_max(1, math_min(16, math_floor((radius or 6) + 0.5)))
    if HasEUIRounded() then
        return EUI_ROUND_DIR .. "rounded-" .. r .. ".tga",
               EUI_ROUND_DIR .. "rounded-inv-" .. math_max(1, r - 1) .. ".tga",
               r
    end
    if r >= 5 then
        return ST.TEX.PILL_MASK_6, nil, 6
    end
    return ST.TEX.PILL_MASK, nil, 3
end

-- 统一重塑宿主正文遮罩（严格遵循 WoW 引擎：先从全部贴图分离 -> 改贴图与锚点 -> 重新绑定）
-- 图标宿主（st.iconMode == true 且纵横比 <= 1.65）使用独立的纯净 st.wholeMask（64x64 整图 aura-masks/round-N.tga，
-- 终生不碰 SetTextureSliceMargins）；条形/面板宿主使用独立的 st.sliceMask（9 宫格 rounded-N.tga），两者绝不混用。
ReseatHostBodyMask = function(host, st, reqRadius, insetPx)
    if not (host and st and host.CreateMaskTexture) then return end
    local ins = insetPx or 0
    local w, h = GetSizeSafe(host)
    local half = (w and h) and (math_min(w, h) * 0.5) or nil
    local useWhole = st.iconMode == true and HasEUIRounded()
    if useWhole and w and h and math_max(w, h) > math_min(w, h) * 1.65 then
        useWhole = false
    end

    local rFloat = math_max(1, math_min(16, reqRadius or 6))
    if half and half >= 1 then
        local cap = math_max(1, half - ins - 0.5)
        if rFloat > cap then rFloat = cap end
    end
    local r = math_max(1, math_min(16, math_floor(rFloat + 0.5)))
    local shapeKey, wholeShape
    if useWhole then
        if not (w and h) then
            st.maskSizePending = true
        else
            st.maskSizePending = nil
        end
        wholeShape = ComputeWholeIconShape(rFloat, w or 36, h or 36, ins)
        shapeKey = "W:" .. wholeShape
    else
        st.maskSizePending = nil
        shapeKey = "S:" .. r
    end
    st.maskReqR = reqRadius

    local targetMask
    if useWhole then
        if not st.wholeMask then
            local okM, m = pcall(host.CreateMaskTexture, host)
            if not (okM and m) then return end
            st.wholeMask = m
        end
        targetMask = st.wholeMask
    else
        if not st.sliceMask then
            local okM, m = pcall(host.CreateMaskTexture, host)
            if not (okM and m) then return end
            st.sliceMask = m
        end
        targetMask = st.sliceMask
    end

    if st.mask == targetMask and st.maskShapeKey == shapeKey and st.maskInset == ins then return end
    local oldMask = st.mask
    st.maskShapeKey = shapeKey
    st.maskActualR = r
    st.maskInset = ins
    st.mask = targetMask

    for tex in pairs(st.masked) do
        if oldMask then DetachMaskTrack(tex, oldMask) end
        if targetMask ~= oldMask then DetachMaskTrack(tex, targetMask) end
        if oldMask and pendingMasks[tex] and pendingMasks[tex].mask == oldMask then
            pendingMasks[tex] = nil
        end
        if oldMask and stalledMasks[tex] == oldMask then
            stalledMasks[tex] = nil
        end
    end
    if useWhole then
        SetWholeMask(targetMask, EUI_AURA_MASK_DIR .. "round-" .. wholeShape .. ".tga")
    else
        local maskPath, _, actualR = ST.ResolveMaskPath(r)
        SetNineSlice(targetMask, maskPath, actualR, "CLAMPTOBLACKADDITIVE")
    end
    targetMask:ClearAllPoints()
    if ins > 0 then
        targetMask:SetPoint("TOPLEFT", host, "TOPLEFT", ins, -ins)
        targetMask:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -ins, ins)
    else
        targetMask:SetAllPoints(host)
    end
    for tex in pairs(st.masked) do
        if tex and tex.AddMaskTexture then
            AttachMaskSafely(tex, targetMask, host, false, isIconTex[tex] == true, keepLoadedTex[tex] == true)
        end
    end
    if st.roundedSwipeCDs then
        SyncRoundedCooldownSwipe(host, st)
    end
end

-- 统一的空心描边孔洞保护：任一遮罩/填充未加载完前先隐藏 fill，绝不画成未挖空的实心方块盖住图标或卡片文字
function ST.CancelBorderHole(keyObj)
    if not keyObj then return end
    borderHoleSeq = borderHoleSeq + 1
    borderHoleTokens[keyObj] = borderHoleSeq
    pendingBorderHoles[keyObj] = nil
    stalledBorderHoles[keyObj] = nil
end

function ST.AttachBorderHole(keyObj, fillTex, holeMask, outerMask, host, onReady)
    if not (keyObj and fillTex and holeMask) then return false end
    if host then EnsureHostShowHook(host) end
    borderHoleSeq = borderHoleSeq + 1
    local token = borderHoleSeq
    borderHoleTokens[keyObj] = token
    pendingBorderHoles[keyObj] = nil
    stalledBorderHoles[keyObj] = nil

    local lf = TextureLoadState(fillTex)
    local lh = TextureLoadState(holeMask)
    local lo = outerMask and TextureLoadState(outerMask) or true
    if lf == true and lh == true and lo == true then
        if outerMask and fillTex.AddMaskTexture then
            pcall(fillTex.AddMaskTexture, fillTex, outerMask)
        end
        if fillTex.AddMaskTexture then
            pcall(fillTex.AddMaskTexture, fillTex, holeMask)
        end
        fillTex:Show()
        if onReady then pcall(onReady, keyObj) end
        return true
    end
    fillTex:Hide()
    pendingBorderHoles[keyObj] = {
        fill = fillTex,
        hole = holeMask,
        outer = outerMask,
        host = host,
        token = token,
        onReady = onReady,
        tries = 0,
    }
    EnsureMaskWaitFrame():Show()
    return false
end

SyncRoundedCooldownSwipe = function(host, st)
    if not (host and st and st.roundedSwipeCDs and HasEUIRounded()) then return end
    local rad = st.roundedSwipeRadius or st.maskReqR or st.radius or 0
    if rad <= 0 then return end
    local w, h = GetSizeSafe(host)
    if not (w and h) then return end
    local ins = st.maskInset or 0
    local bodyW = math_max(2, w - 2 * ins)
    local bodyH = math_max(2, h - 2 * ins)
    local inner = math_max(1, math_min(16, st.maskReqR or rad))
    local half = math_min(bodyW, bodyH) * 0.5
    if half >= 1 and inner > half then inner = half end
    local gx = math_min(16, math_max(1, math_ceil(32 * inner / bodyW))) - 1
    local gy = math_min(16, math_max(1, math_ceil(32 * inner / bodyH))) - 1
    local uvKey = gx * 32 + gy
    local uvS = st._swipeStart
    local uvE = st._swipeEnd
    if not uvS then
        uvS = { x = 0, y = 0 }
        uvE = { x = 1, y = 1 }
        st._swipeStart = uvS
        st._swipeEnd = uvE
    end
    uvS.x, uvS.y = gx / 16, gy / 16
    uvE.x, uvE.y = (gx + 1) / 16, (gy + 1) / 16
    for cd, lastKey in pairs(st.roundedSwipeCDs) do
        if cd and cd.SetSwipeTexture and cd.SetTexCoordRange
            and not F.IsForbiddenFrame(cd) then
            if lastKey ~= uvKey or roundedSwipes[cd] ~= host then
                pcall(cd.SetSwipeTexture, cd, EUI_AURA_SWIPE)
                pcall(cd.SetTexCoordRange, cd, uvS, uvE)
                st.roundedSwipeCDs[cd] = uvKey
                roundedSwipes[cd] = host
            end
        end
    end
end

function ST.ApplyRoundedCooldownSwipe(host, cd, radius)
    if not (host and cd and cd.SetSwipeTexture and cd.SetTexCoordRange and HasEUIRounded()) then return end
    if F.IsForbiddenFrame(cd) then return end
    local r = math_floor((radius or 6) + 0.5)
    local st = roundState[host]
    if not st then
        st = { masked = setmetatable({}, { __mode = "k" }) }
        roundState[host] = st
    end
    EnsureHostShowHook(host)
    if r <= 0 then
        ST.ClearRoundedCooldownSwipe(cd)
        if st.roundedSwipeCDs then
            st.roundedSwipeCDs[cd] = nil
            if next(st.roundedSwipeCDs) == nil then
                st.roundedSwipeCDs = nil
                st.roundedSwipeRadius = nil
            end
        end
        return
    end
    if not st.roundedSwipeCDs then
        st.roundedSwipeCDs = setmetatable({}, { __mode = "k" })
    end
    if st.roundedSwipeCDs[cd] == nil then
        st.roundedSwipeCDs[cd] = -1
    end
    st.roundedSwipeRadius = r
    SyncRoundedCooldownSwipe(host, st)
end

function ST.ClearRoundedCooldownSwipe(cd, fallbackSwipe)
    if not cd then return end
    if not roundedSwipes[cd] then return end
    roundedSwipes[cd] = nil
    if F.IsForbiddenFrame(cd) then return end
    if cd.SetSwipeTexture then
        pcall(cd.SetSwipeTexture, cd, fallbackSwipe or "")
    end
    if cd.SetTexCoordRange then
        pcall(cd.SetTexCoordRange, cd, SWIPE_UV_ZERO, SWIPE_UV_ONE)
    end
end

FitPixelRoundedBorder = function(host, st)
    local bf = st and st.borderFrame
    if not (bf and bf:IsShown() and st.borderReqRadius and st.borderReqRadius > 0) then return end
    local rad = st.borderReqRadius
    local useEUI = HasEUIRounded() and bf.CreateMaskTexture ~= nil
    if not useEUI then return end

    local perfect = GetPerfectScale()
    bf._kkMoverIgnore = true
    if bf._pxScale ~= perfect then
        bf._pxScale = perfect
        pcall(bf.SetIgnoreParentScale, bf, true)
        pcall(bf.SetScale, bf, perfect)
        bf._sl = nil
    end

    local okS, hs = pcall(host.GetEffectiveScale, host)
    hs = okS and F.PlainNumber(hs, nil) or nil
    if not hs or hs <= 0 then
        hs = _G.UIParent and F.PlainNumber(_G.UIParent:GetScale(), 1) or 1
    end
    local k = hs / perfect
    if k <= 0 then k = 1 end

    SeatPixelLayer(bf, host, k)

    local half = GetHalfSideSafe(host)
    local rPx = math_floor(rad * k + 0.5)
    if half then
        local capPx = math_floor(half * k - 0.5)
        if rPx > capPx then rPx = capPx end
    end
    if rPx > 16 then rPx = 16 elseif rPx < 2 then rPx = 2 end

    if bf._fittedRPx ~= rPx or (not bf._holeAttached and not pendingBorderHoles[bf]) then
        local fill = bf._tex
        local hole = bf._innerHole
        if not hole then
            hole = bf:CreateMaskTexture()
            bf._innerHole = hole
        end
        ST.CancelBorderHole(bf)
        -- 严格先分离孔遮罩，再重设外圈圆角贴图与内孔 1px 物理内缩同心反遮罩，杜绝圆角发粗发虚
        if bf._holeAttached and fill.RemoveMaskTexture then
            pcall(fill.RemoveMaskTexture, fill, hole)
            bf._holeAttached = false
        end
        local innerPx = math_max(1, rPx - 1)
        SetNineSlice(fill, EUI_ROUND_DIR .. "rounded-" .. rPx .. ".tga", rPx, nil)
        SetNineSlice(hole, EUI_ROUND_DIR .. "rounded-inv-" .. innerPx .. ".tga", innerPx, "CLAMPTOWHITE")
        hole:ClearAllPoints()
        hole:SetPoint("TOPLEFT", bf, "TOPLEFT", 1, -1)
        hole:SetPoint("BOTTOMRIGHT", bf, "BOTTOMRIGHT", -1, 1)
        bf._fittedRPx = rPx
        ST.AttachBorderHole(bf, fill, hole, nil, host, function(frame)
            frame._holeAttached = true
        end)
    end

    -- 同步把宿主内部贴图遮罩精确内缩 1 物理像素（px = 1/k），使填充边缘恰好藏在 1px 清晰圆角细框内侧：
    -- 0 渗色灰晕、0 锯齿、0 缝隙！
    if st.radius and st.radius > 0 then
        local pxHost = 1 / k
        local innerBodyR = math_max(1, math_min(16, (rPx - 1) / k))
        ReseatHostBodyMask(host, st, innerBodyR, pxHost)
    end
    if st.roundedSwipeCDs then
        SyncRoundedCooldownSwipe(host, st)
    end
end

local function EnsureScaleWatcher()
    if scaleWatchFrame then return end
    scaleWatchFrame = CreateFrame("Frame")
    scaleWatchFrame:RegisterEvent("UI_SCALE_CHANGED")
    scaleWatchFrame:RegisterEvent("DISPLAY_SIZE_CHANGED")
    scaleWatchFrame:SetScript("OnEvent", function()
        for host, st in pairs(activePixelBorders) do
            if host and st and st.borderFrame and st.borderFrame:IsShown() then
                FitPixelRoundedBorder(host, st)
            end
        end
    end)
end

function ST.SetHostIconMode(host, enabled)
    if not host then return end
    local st = roundState[host]
    if not st then
        st = { masked = setmetatable({}, { __mode = "k" }) }
        roundState[host] = st
    end
    local want = enabled == true
    if st.iconMode ~= want then
        st.iconMode = want
        st.maskShapeKey = nil
        if st.radius and st.radius > 0 then
            if st.borderFrame and st.borderFrame:IsShown() and st.borderReqRadius and st.borderReqRadius > 0 and HasEUIRounded() then
                FitPixelRoundedBorder(host, st)
            else
                ReseatHostBodyMask(host, st, st.radius, st.maskInset or 0)
            end
        end
    end
end

local function IsObjForbidden(obj)
    return F.IsForbiddenFrame(obj)
end

function ST.EnsureRoundedMask(host, radius)
    if IsObjForbidden(host) or not host.CreateMaskTexture then return nil end
    local r = math_floor((radius or 6) + 0.5)
    local st = roundState[host]
    if not st then
        st = { masked = setmetatable({}, { __mode = "k" }) }
        roundState[host] = st
    end
    EnsureHostShowHook(host)
    if r <= 0 then
        for tex in pairs(st.masked) do
            pendingMasks[tex] = nil
            stalledMasks[tex] = nil
            maskedTexHost[tex] = nil
            isIconTex[tex] = nil
            keepLoadedTex[tex] = nil
            if st.mask then DetachMaskTrack(tex, st.mask) end
            if st.wholeMask and st.wholeMask ~= st.mask then DetachMaskTrack(tex, st.wholeMask) end
            if st.sliceMask and st.sliceMask ~= st.mask then DetachMaskTrack(tex, st.sliceMask) end
        end
        st.masked = setmetatable({}, { __mode = "k" })
        st.radius = 0
        st.maskActualR = nil
        st.maskShapeKey = nil
        st.maskInset = nil
        st.maskReqR = nil
        st.maskSizePending = nil
        return nil
    end
    if st.radius ~= r or not st.mask or not st.maskShapeKey then
        st.radius = r
        if st.borderFrame and st.borderFrame:IsShown() and st.borderReqRadius and st.borderReqRadius > 0 and HasEUIRounded() then
            FitPixelRoundedBorder(host, st)
        end
        if not st.mask or not st.maskShapeKey then
            ReseatHostBodyMask(host, st, r, 0)
        end
    end
    return st.mask
end

function ST.MaskTexture(host, tex, radius, opts)
    if IsObjForbidden(host) or IsObjForbidden(tex) or not tex.AddMaskTexture then return end
    local isIcon = (opts and opts.isIcon == true) or isIconTex[tex] == true
    local keepIfLoaded = (opts and opts.keepIfLoaded == true) or keepLoadedTex[tex] == true
    if opts and opts.isIcon ~= nil then isIconTex[tex] = opts.isIcon == true or nil end
    if opts and opts.keepIfLoaded ~= nil then keepLoadedTex[tex] = opts.keepIfLoaded == true or nil end
    local mask = ST.EnsureRoundedMask(host, radius)
    local st = roundState[host]
    if not (mask and st) then return end
    maskedTexHost[tex] = host
    EnsureTexHooks(tex)
    local pend = pendingMasks[tex]
    if not st.masked[tex] then
        st.masked[tex] = true
        AttachMaskSafely(tex, mask, host, false, isIcon, keepIfLoaded)
    elseif (pend and pend.mask ~= mask) or stalledMasks[tex] or (not pend and attachedMask[tex] ~= mask) then
        AttachMaskSafely(tex, mask, host, false, isIcon, keepIfLoaded)
    end
end

-- 专用于正方形/近正方形动态图标（动作条、冷却管理器、BUFF、Roll 条、拾取、装备一览、武器特效等）：
-- 自动启用 64x64 整图圆角遮罩（无 9 宫格切片）+ 2 帧可见稳态保护。
function ST.MaskIcon(host, tex, radius, opts)
    if IsObjForbidden(host) or IsObjForbidden(tex) or not tex.AddMaskTexture then return end
    if not (opts and opts.keepHostMode) then
        ST.SetHostIconMode(host, true)
    end
    ST.MaskTexture(host, tex, radius, {
        isIcon = true,
        keepIfLoaded = opts and opts.keepIfLoaded == true or false,
    })
end

-- 供自带独立 MaskTexture 的模块（Theme / TooltipStyle / WeaponProcs / CoreHUD / XPBar）复用同一套安全等待与唤醒机制
function ST.AttachCustomMask(host, tex, mask, opts)
    if (host and IsObjForbidden(host)) or IsObjForbidden(tex) or not (mask and tex.AddMaskTexture) then return end
    local isIcon = opts and opts.isIcon == true or false
    local keepIfLoaded = opts and opts.keepIfLoaded == true or false
    local fromSwap = opts and opts.fromSwap == true or false
    local prev = customMaskSpec[tex]
    if prev and prev.mask and prev.mask ~= mask then
        DetachMaskTrack(tex, prev.mask)
    end
    customMaskSpec[tex] = {
        host = host,
        mask = mask,
        isIcon = isIcon,
        keepIfLoaded = keepIfLoaded,
    }
    if host then
        EnsureHostShowHook(host)
        local set = hostCustomTex[host]
        if not set then
            set = setmetatable({}, { __mode = "k" })
            hostCustomTex[host] = set
        end
        set[tex] = true
    end
    EnsureTexHooks(tex)
    local pend = pendingMasks[tex]
    if fromSwap or (pend and pend.mask ~= mask) or stalledMasks[tex] or (not pend and attachedMask[tex] ~= mask) then
        AttachMaskSafely(tex, mask, host, fromSwap, isIcon, keepIfLoaded)
    end
end

function ST.DetachCustomMask(tex, mask)
    if not tex then return end
    local spec = customMaskSpec[tex]
    local m = mask or (spec and spec.mask)
    if spec then
        if spec.host and hostCustomTex[spec.host] then
            hostCustomTex[spec.host][tex] = nil
        end
        customMaskSpec[tex] = nil
    end
    pendingMasks[tex] = nil
    stalledMasks[tex] = nil
    if m then DetachMaskTrack(tex, m) end
end

-- 全局 C 函数（如 SetPortraitTexture）改图不会走 tex:SetTexture 钩子，调用此接口显式通知重新走安全稳态流程
function ST.NotifyTextureChanged(tex)
    if not tex then return end
    OnMaskedTexChanged(tex)
end

function ST.UnmaskTexture(host, tex)
    if not tex then return end
    local h = host or maskedTexHost[tex]
    local st = h and roundState[h]
    pendingMasks[tex] = nil
    stalledMasks[tex] = nil
    if maskedTexHost[tex] == h then maskedTexHost[tex] = nil end
    isIconTex[tex] = nil
    keepLoadedTex[tex] = nil
    if st then
        if st.masked then st.masked[tex] = nil end
        if st.mask then DetachMaskTrack(tex, st.mask) end
        if st.wholeMask and st.wholeMask ~= st.mask then DetachMaskTrack(tex, st.wholeMask) end
        if st.sliceMask and st.sliceMask ~= st.mask then DetachMaskTrack(tex, st.sliceMask) end
    end
end

function ST.ClearRoundedMask(host)
    local st = host and roundState[host]
    if not st then return end
    for tex in pairs(st.masked) do
        pendingMasks[tex] = nil
        stalledMasks[tex] = nil
        maskedTexHost[tex] = nil
        isIconTex[tex] = nil
        keepLoadedTex[tex] = nil
        if st.mask then DetachMaskTrack(tex, st.mask) end
        if st.wholeMask and st.wholeMask ~= st.mask then DetachMaskTrack(tex, st.wholeMask) end
        if st.sliceMask and st.sliceMask ~= st.mask then DetachMaskTrack(tex, st.sliceMask) end
    end
    st.masked = setmetatable({}, { __mode = "k" })
    if st.borderFrame then
        ST.CancelBorderHole(st.borderFrame)
        st.borderFrame:Hide()
    end
    if st.roundedSwipeCDs then
        for cd in pairs(st.roundedSwipeCDs) do
            ST.ClearRoundedCooldownSwipe(cd)
        end
        st.roundedSwipeCDs = nil
    end
    st.roundedSwipeRadius = nil
    activePixelBorders[host] = nil
    st.radius = 0
    st.borderReqRadius = 0
    st.maskActualR = nil
    st.maskShapeKey = nil
    st.maskInset = nil
    st.maskReqR = nil
    st.maskSizePending = nil
end

-- 导出给其它直接管遮罩的模块复用（如 TooltipStyle）
ST.TextureLoadState = TextureLoadState

-- 为任意框体建立 1:1 物理像素锐利圆角 1px 同心描边（不修改宿主边框或 NineSlice）
function ST.ApplyRoundedBorder(host, radius, r, g, b, a, levelOffset)
    if IsObjForbidden(host) or not host.CreateTexture then return nil end
    local rad = math_floor((radius or 6) + 0.5)
    local st = roundState[host]
    if not st then
        st = { masked = setmetatable({}, { __mode = "k" }) }
        roundState[host] = st
    end
    EnsureHostShowHook(host)
    if rad <= 0 then
        st.borderReqRadius = 0
        activePixelBorders[host] = nil
        if st.borderFrame then
            ST.CancelBorderHole(st.borderFrame)
            st.borderFrame:Hide()
        end
        if st.radius and st.radius > 0 then
            ReseatHostBodyMask(host, st, st.radius, 0)
        end
        return nil
    end

    local useEUI = HasEUIRounded()
    local bf = st.borderFrame
    if not bf then
        bf = CreateFrame("Frame", nil, host)
        bf:SetAllPoints(host)
        bf:EnableMouse(false)
        local tex = bf:CreateTexture(nil, "OVERLAY", nil, 6)
        tex:SetAllPoints(bf)
        bf._tex = tex
        bf:SetScript("OnShow", function()
            if st.borderReqRadius and st.borderReqRadius > 0 then
                FitPixelRoundedBorder(host, st)
            end
        end)
        st.borderFrame = bf
    end
    local okL, rawLvl = false, nil
    if host.GetFrameLevel then okL, rawLvl = pcall(host.GetFrameLevel, host) end
    local hostLvl = okL and F.PlainNumber(rawLvl, 10) or 10
    bf:SetFrameLevel(math_max(0, hostLvl + (levelOffset or 6)))
    st.borderReqRadius = rad

    if useEUI and bf.CreateMaskTexture then
        EnsureScaleWatcher()
        activePixelBorders[host] = st
        bf:Show()
        FitPixelRoundedBorder(host, st)
        -- 新建尚未完成首帧锚定的框体在下一帧补做一次物理像素吸附
        if not bf._postFitDone then
            bf._postFitDone = true
            if _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(0, function()
                    if bf and bf:IsShown() and st.borderReqRadius and st.borderReqRadius > 0 then
                        FitPixelRoundedBorder(host, st)
                    end
                end)
            end
        end
    else
        local rimPath = (rad >= 5) and ST.TEX.PILL_RIM_6 or ST.TEX.PILL_RIM
        local rimR = (rad >= 5) and 6 or 3
        if st.borderRadius ~= rimR then
            st.borderRadius = rimR
            SetNineSlice(bf._tex, rimPath, rimR, nil)
        end
        bf:Show()
    end
    bf._tex:SetVertexColor(r or 0.02, g or 0.02, b or 0.03, a or 0.96)
    return bf
end

-- 战斗安全延迟：与 F.RunOutOfCombat 共用同一条有序队列（不再另走 EUI 队列，两条队列之间顺序不可控）
function F.CombatDefer(key, fn)
    F.RunOutOfCombat(key, fn)
end

-- 经典 / 无限服引导法术分段跳数共享表（施法横条与中央施法圆环共源，避免双份维护失步）
ST.CHANNEL_TICKS_BY_ID = {
    -- 牧师：精神鞭笞 (3s/1s=3)、精神灼烧 (6)、苦修 (2s/1s=2 间隔 3 箭)、神圣赞美诗 (4)
    [15407] = 3, [17311] = 3, [17312] = 3, [17313] = 3, [17314] = 3, [18807] = 3,
    [48045] = 6, [64843] = 4,
    [47540] = 2, [47757] = 2, [47758] = 2, [373129] = 2, [400171] = 2,
    [402261] = 2, [402277] = 2, [402174] = 2,
    [1240734] = 2, [1240732] = 2, [1240720] = 2,
    [1240736] = 2, [1240733] = 2, [1240721] = 2,
    [1316994] = 2, [1316992] = 2, [1316995] = 2,
    -- 术士：折磨 Wrack (6s/1s=6)、吸取生命 (5s/1s=5 与无限服 15s 版=15)、吸取灵魂 (15s/3s=5)、
    --      吸取法力 (5s/1s=5)、生命通道 (10s/1s=10)、火焰之雨 (8s/2s=4)、地狱烈焰 (15s/1s=15)
    [1316697] = 6,
    [689] = 5, [699] = 5, [709] = 5, [7651] = 5, [11699] = 5, [11700] = 5, [27219] = 5, [27220] = 5, [234153] = 5,
    [403677] = 15, [403685] = 15, [403686] = 15, [403687] = 15, [403688] = 15, [403689] = 15,
    [1120] = 5, [8288] = 5, [8289] = 5, [11675] = 5, [27217] = 5, [198590] = 5,
    [5138] = 5, [6226] = 5, [11703] = 5, [11704] = 5, [27221] = 5, [30908] = 5,
    [755] = 10, [3698] = 10, [3699] = 10, [3700] = 10, [11693] = 10, [11694] = 10, [11695] = 10, [27259] = 10,
    [5740] = 4, [6219] = 4, [11677] = 4, [11678] = 4, [27212] = 4,
    [1949] = 15, [11683] = 15, [11684] = 15, [27213] = 15,
    -- 法师：奥术飞弹 (3/4/5)、暴风雪 (8)、唤醒 (4)
    [5143] = 3, [5144] = 4, [5145] = 5, [8416] = 5, [8417] = 5, [10211] = 5, [10212] = 5, [25345] = 5, [27075] = 5, [38699] = 5, [38704] = 5,
    [10] = 8, [6141] = 8, [8427] = 8, [10185] = 8, [10186] = 8, [10187] = 8, [27085] = 8,
    [12051] = 4,
    -- 猎人：乱射 (6)
    [1510] = 6, [14294] = 6, [14295] = 6, [27022] = 6,
    -- 德鲁伊：宁静 (5)、飓风 (10)
    [740] = 5, [8918] = 5, [9862] = 5, [9863] = 5, [26983] = 5,
    [16914] = 10, [17401] = 10, [17402] = 10, [27012] = 10,
}

ST.CHANNEL_TICKS_BY_NAME = {
    ["精神鞭笞"] = 3, ["精神鞭挞"] = 3, ["Mind Flay"] = 3,
    ["精神灼烧"] = 6, ["Mind Sear"] = 6,
    ["苦修"] = 2, ["Penance"] = 2,
    ["神圣赞美诗"] = 4, ["Divine Hymn"] = 4,
    ["折磨"] = 6, ["痛苦折磨"] = 6, ["Wrack"] = 6,
    ["吸取生命"] = 5, ["Drain Life"] = 5,
    ["吸取灵魂"] = 5, ["Drain Soul"] = 5,
    ["吸取法力"] = 5, ["Drain Mana"] = 5,
    ["生命通道"] = 10, ["Health Funnel"] = 10,
    ["火焰之雨"] = 4, ["Rain of Fire"] = 4,
    ["地狱烈焰"] = 15, ["Hellfire"] = 15,
    ["奥术飞弹"] = 5, ["Arcane Missiles"] = 5,
    ["暴风雪"] = 8, ["Blizzard"] = 8,
    ["唤醒"] = 4, ["Evocation"] = 4,
    ["乱射"] = 6, ["Volley"] = 6,
    ["宁静"] = 5, ["Tranquility"] = 5,
    ["飓风"] = 10, ["Hurricane"] = 10,
}

function ST.GetChannelTicks(spellID, spellName, duration)
    local sid = F.PlainNumber(spellID, nil)
    if sid then
        local n = ST.CHANNEL_TICKS_BY_ID[sid]
        if n and n > 1 then return n end
    end
    local sname = F.PlainString(spellName, nil)
    if sname and sname ~= "" then
        local n = ST.CHANNEL_TICKS_BY_NAME[sname]
        if n and n > 1 then
            local dur = F.PlainNumber(duration, nil)
            if (sname == "吸取生命" or sname == "Drain Life") and dur and dur >= 12 then
                return 15
            end
            return n
        end
    end
    return 0
end
