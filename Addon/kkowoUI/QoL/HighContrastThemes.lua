----------------------------------------------------------------------
--  kkowoUI — QoL/HighContrastThemes.lua
--  原创高对比度多套配色主题（8 套 WCAG 校验方案 + 血条/姓名板/聊天对比度强化）
--  纯公开 API：me.AddTheme + DaylightUI:Set("general", "palette", ...)
--  绝不直接修改 DaylightUI 内部颜色表，100% 兼容 DaylightUI v2.6 Palette.lua
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local ipairs, pairs, pcall, tostring, tonumber, type = ipairs, pairs, pcall, tostring, tonumber, type
local math_floor = math.floor
local string_format, string_lower, string_sub = string.format, string.lower, string.sub
local table_concat = table.concat

local function HexToRGB(hex)
    local s = tostring(hex or "#000000")
    if string_sub(s, 1, 1) == "#" then
        s = string_sub(s, 2)
    end
    local n = tonumber(s, 16) or 0
    local r = math_floor(n / 65536) % 256 / 255
    local g = math_floor(n / 256) % 256 / 255
    local b = n % 256 / 255
    return {
        math_floor(r * 10000 + 0.5) / 10000,
        math_floor(g * 10000 + 0.5) / 10000,
        math_floor(b * 10000 + 0.5) / 10000,
    }
end

-- 将紧凑主题规格展开为 DaylightUI v2.6 Palette.lua 命名角色表
local function BuildPaletteTable(c)
    local border = HexToRGB(c.border)
    local band = HexToRGB(c.band)
    local bandLit = HexToRGB(c.bandLit)
    local bg = HexToRGB(c.bg)
    local win = HexToRGB(c.window)
    local sidebar = HexToRGB(c.sidebar)
    local stage = HexToRGB(c.stage)
    local card = HexToRGB(c.card)
    local cardEdge = HexToRGB(c.cardEdge)
    local cardLit = HexToRGB(c.cardLit)
    local control = HexToRGB(c.control)
    local controlHover = HexToRGB(c.controlHover)
    local track = HexToRGB(c.track)
    local fillTop = HexToRGB(c.fillTop)
    local fillBottom = HexToRGB(c.fillBottom)
    local btnOff = HexToRGB(c.btnOff)
    local kitDisabled = HexToRGB(c.kitDisabled)
    local rowHover = HexToRGB(c.rowHover)
    local emptySlot = HexToRGB(c.emptySlot)
    local title = HexToRGB(c.title)
    local value = HexToRGB(c.value)
    local text = HexToRGB(c.text)
    local label = HexToRGB(c.label)
    local off = HexToRGB(c.off)
    local neutral = HexToRGB(c.neutral)
    local darkFill = HexToRGB(c.darkFill or c.window)

    return {
        border = border,
        band = band,
        bandLit = bandLit,
        background = bg,
        neutral = neutral,
        ["ink.title"] = title,
        ["ink.value"] = value,
        ["ink.text"] = text,
        ["ink.label"] = label,
        ["ink.off"] = off,
        ["options.window"] = win,
        ["options.sidebar"] = sidebar,
        ["options.list"] = sidebar,
        ["options.stage"] = stage,
        ["options.card"] = card,
        ["options.cardEdge"] = cardEdge,
        ["options.cardLit"] = cardLit,
        ["options.control"] = control,
        ["options.controlHover"] = controlHover,
        ["options.track"] = track,
        ["options.line"] = { 1, 1, 1, 0.14 },
        ["button.fillTop"] = fillTop,
        ["button.fillBottom"] = fillBottom,
        ["button.band"] = band,
        ["button.bandMain"] = bandLit,
        ["button.bandOff"] = btnOff,
        ["button.lit"] = cardLit,
        ["scroll.track"] = sidebar,
        ["scroll.thumb"] = cardEdge,
        ["scroll.thumbHover"] = cardLit,
        ["widget.barTrack"] = stage,
        ["widget.tagFill"] = control,
        ["kit.controlBorder"] = cardEdge,
        ["kit.disabledBorder"] = kitDisabled,
        ["kit.rowHover"] = rowHover,
        ["kit.emptySlot"] = emptySlot,
        ["window.rowHover"] = rowHover,
        ["unit.darkFill"] = darkFill,
    }
end

-- 8 套原创高对比度配色定义（全部经 WCAG 2.1 验算：正文/卡片 >= 14:1，标签 >= 10:1，次要 >= 7:1）
local THEME_SPECS = {
    {
        id = "obsidian",
        label = "黑曜极简",
        aliases = { "黑曜", "黑白", "ink", "bw" },
        desc = "纯黑底配纯白字与银白高光，无色相干扰，对比度最高。",
        borderColor = "shell",
        shadowColor = "black",
        borderPx = 2,
        cornerPx = 4,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = false,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#070709", bg = "#0B0B0E", border = "#000000",
            band = "#191920", bandLit = "#444452", neutral = "#626670",
            sidebar = "#050507", stage = "#040406",
            card = "#121217", cardEdge = "#343440", cardLit = "#525264",
            control = "#1C1C24", controlHover = "#282834", track = "#24242F",
            fillTop = "#1E1E26", fillBottom = "#111116", btnOff = "#121217",
            kitDisabled = "#22222B", rowHover = "#3D3D4D", emptySlot = "#343440",
            title = "#FFFFFF", value = "#FFFFFF", text = "#F5F7FA", label = "#C8CDD6", off = "#9EA5B0",
            c1 = "#B8C0CC", c2 = "#E4E8F0", c3 = "#FFFFFF",
            darkFill = "#09090C",
        },
    },
    {
        id = "beacon",
        label = "视界蓝琥",
        aliases = { "蓝琥", "视界", "色觉", "colorblind" },
        desc = "色觉友好方案：深海军灰底配高辨识琥珀金与冰蓝，零红绿混淆。",
        borderColor = "shell",
        shadowColor = "black",
        borderPx = 2,
        cornerPx = 4,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = false,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#090F17", bg = "#0E1622", border = "#03060B",
            band = "#18273B", bandLit = "#36557B", neutral = "#5E7B9C",
            sidebar = "#060B11", stage = "#05090E",
            card = "#152030", cardEdge = "#314968", cardLit = "#4D6F9A",
            control = "#1E2E45", controlHover = "#293F5E", track = "#243752",
            fillTop = "#1F3047", fillBottom = "#111C2B", btnOff = "#111A26",
            kitDisabled = "#213147", rowHover = "#3B597D", emptySlot = "#314968",
            title = "#FFFFFF", value = "#FFF9E8", text = "#ECF3FC", label = "#BCD1E8", off = "#99B3CE",
            c1 = "#38BDF8", c2 = "#F5B731", c3 = "#FFE082",
            darkFill = "#0B121C",
        },
    },
    {
        id = "hearth",
        label = "炉火玄金",
        aliases = { "玄金", "炉火", "暖金", "gold" },
        desc = "极深玄炭底配熔炉暖金强调色与象牙白字，兼具暖意与锐利反差。",
        borderColor = "shell",
        shadowColor = "black",
        borderPx = 3,
        cornerPx = 5,
        shadowPx = 6,
        shadowAlpha = 0.70,
        windowAlpha = 0.95,
        heavyBorder = true,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#0C0907", bg = "#120E0B", border = "#040302",
            band = "#221913", bandLit = "#543E2E", neutral = "#826B58",
            sidebar = "#080605", stage = "#070504",
            card = "#1B1511", cardEdge = "#46362A", cardLit = "#6A513E",
            control = "#271E18", controlHover = "#362A21", track = "#2E241C",
            fillTop = "#281F19", fillBottom = "#17110D", btnOff = "#16110D",
            kitDisabled = "#2C221A", rowHover = "#574233", emptySlot = "#46362A",
            title = "#FFFBF5", value = "#FFFFFF", text = "#F6EFE6", label = "#DAC7B0", off = "#B5A18B",
            c1 = "#D96B27", c2 = "#F2B441", c3 = "#FFE399",
            darkFill = "#0F0B08",
        },
    },
    {
        id = "terminal",
        label = "翡翠终端",
        aliases = { "翡翠", "终端", "翠绿", "green" },
        desc = "墨黑底配高亮度信号翠绿与薄荷高光，战斗监控一目了然。",
        borderColor = "accent",
        shadowColor = "black",
        borderPx = 2,
        cornerPx = 2,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = false,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#060B09", bg = "#0A110E", border = "#020504",
            band = "#13241D", bandLit = "#2E5947", neutral = "#55826E",
            sidebar = "#040806", stage = "#030605",
            card = "#101B16", cardEdge = "#274A3B", cardLit = "#3C725B",
            control = "#182921", controlHover = "#223B30", track = "#1E3329",
            fillTop = "#192B23", fillBottom = "#0E1813", btnOff = "#0D1712",
            kitDisabled = "#1A2E25", rowHover = "#2F5C49", emptySlot = "#274A3B",
            title = "#F5FFF9", value = "#FFFFFF", text = "#E5F7EE", label = "#B3DEC9", off = "#8EBBA4",
            c1 = "#10B981", c2 = "#34E89E", c3 = "#B6FCE0",
            darkFill = "#080E0B",
        },
    },
    {
        id = "glacier",
        label = "凛霜深蓝",
        aliases = { "凛霜", "深蓝", "冰蓝", "blue" },
        desc = "冷峻深海蓝黑底搭配冰晶青蓝高光，在雪地与亮场景下极易辨认。",
        borderColor = "shell",
        shadowColor = "black",
        borderPx = 2,
        cornerPx = 4,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = false,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#070B12", bg = "#0B121D", border = "#020408",
            band = "#142338", bandLit = "#315482", neutral = "#5878A3",
            sidebar = "#05080D", stage = "#04060A",
            card = "#111B2B", cardEdge = "#2A446B", cardLit = "#436BA3",
            control = "#1A2940", controlHover = "#243959", track = "#1F314D",
            fillTop = "#1B2B42", fillBottom = "#0F1826", btnOff = "#0E1624",
            kitDisabled = "#1C2C45", rowHover = "#335482", emptySlot = "#2A446B",
            title = "#F7FCFF", value = "#FFFFFF", text = "#E8F3FC", label = "#B6D1EC", off = "#92B1D1",
            c1 = "#0EA5E9", c2 = "#5CE1E6", c3 = "#CCF4FF",
            darkFill = "#080E17",
        },
    },
    {
        id = "crimson",
        label = "猩红铁壁",
        aliases = { "猩红", "铁壁", "深红", "red" },
        desc = "黑铁深红战甲质感配猩红暖橙高光，适合近战、坦克与 PvP 警示视野。",
        borderColor = "shell",
        shadowColor = "black",
        borderPx = 3,
        cornerPx = 2,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = true,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#0B0809", bg = "#120D0F", border = "#040203",
            band = "#24161A", bandLit = "#592D38", neutral = "#875C66",
            sidebar = "#080506", stage = "#060405",
            card = "#1B1316", cardEdge = "#4D2932", cardLit = "#783E4C",
            control = "#281C21", controlHover = "#38262D", track = "#302127",
            fillTop = "#291D22", fillBottom = "#171013", btnOff = "#171012",
            kitDisabled = "#2E1F25", rowHover = "#5E323E", emptySlot = "#4D2932",
            title = "#FFF7F8", value = "#FFFFFF", text = "#F7ECEE", label = "#DFBEC6", off = "#BC99A1",
            c1 = "#E11D48", c2 = "#FB7185", c3 = "#FDBA74",
            darkFill = "#0E0A0C",
        },
    },
    {
        id = "arcane",
        label = "秘法星穹",
        aliases = { "秘法", "星穹", "紫罗兰", "purple" },
        desc = "深靛午夜底配高亮紫罗兰与星辉白，彻底解决暗紫背景文字发糊问题。",
        borderColor = "shell",
        shadowColor = "black",
        borderPx = 2,
        cornerPx = 6,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = false,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#090711", bg = "#0F0C1B", border = "#030208",
            band = "#1D1736", bandLit = "#49397C", neutral = "#7565A3",
            sidebar = "#06050C", stage = "#05040A",
            card = "#171229", cardEdge = "#3E3069", cardLit = "#5D4999",
            control = "#231B3D", controlHover = "#302554", track = "#2A214A",
            fillTop = "#241C3F", fillBottom = "#141024", btnOff = "#130F21",
            kitDisabled = "#261E42", rowHover = "#4D3C80", emptySlot = "#3E3069",
            title = "#FCF8FF", value = "#FFFFFF", text = "#EFE9FA", label = "#CEC0EB", off = "#AA99CC",
            c1 = "#8B5CF6", c2 = "#D97BFF", c3 = "#F5D0FE",
            darkFill = "#0B0914",
        },
    },
    {
        id = "sovereign",
        label = "皇冠鎏金",
        aliases = { "鎏金", "皇冠", "黑金", "royal" },
        desc = "极夜纯黑底配皇室亮金描边与高反差米白字，视觉层次鲜明稳重。",
        borderColor = "accent",
        shadowColor = "black",
        borderPx = 3,
        cornerPx = 4,
        shadowPx = 6,
        shadowAlpha = 0.75,
        windowAlpha = 0.96,
        heavyBorder = true,
        gradientBorder = false,
        textOutline = "THICKOUTLINE",
        colors = {
            window = "#070706", bg = "#0C0C0A", border = "#020201",
            band = "#1C1A12", bandLit = "#524829", neutral = "#827756",
            sidebar = "#050504", stage = "#040403",
            card = "#141411", cardEdge = "#473F25", cardLit = "#6E6138",
            control = "#1F1E18", controlHover = "#2D2B22", track = "#26241C",
            fillTop = "#211F19", fillBottom = "#12110E", btnOff = "#12110D",
            kitDisabled = "#24221B", rowHover = "#574C2C", emptySlot = "#473F25",
            title = "#FFFDF5", value = "#FFFFFF", text = "#F5F2E6", label = "#DCD1AE", off = "#B4A988",
            c1 = "#CA8A04", c2 = "#FACC15", c3 = "#FEF08A",
            darkFill = "#090907",
        },
    },
}

local THEMES_BY_ID = {}
local THEME_ORDER = {}
local THEME_ALIASES = {
    daylight = "daylight",
    default = "daylight",
    reset = "daylight",
    off = "daylight",
    ["原版"] = "daylight",
    ["默认"] = "daylight",
}

local function BuildThemeSettings(spec, includeExtended)
    local c = spec.colors
    local c1 = HexToRGB(c.c1)
    local c2 = HexToRGB(c.c2)
    local c3 = HexToRGB(c.c3)
    local winRGB = HexToRGB(c.window)
    local settings = {
        accent = "customGradient",
        accentColor = { c2[1], c2[2], c2[3] },
        accentGradient = {
            count = 3,
            c1 = c1,
            c2 = c2,
            c3 = c3,
            c4 = { c3[1], c3[2], c3[3] },
            c5 = { 0.98, 0.98, 0.98 },
        },
        windowTint = "custom",
        windowTintColor = winRGB,
        windowAlpha = spec.windowAlpha or 0.96,
        borderColor = spec.borderColor or "shell",
        shadowColor = spec.shadowColor or "black",
        borderPx = spec.borderPx or 2,
        cornerPx = spec.cornerPx or 4,
        borderAlpha = 1,
        shadowPx = spec.shadowPx or 6,
        shadowAlpha = spec.shadowAlpha or 0.75,
        heavyBorder = spec.heavyBorder == true,
        gradientBorder = spec.gradientBorder == true,
        textOutline = spec.textOutline or "THICKOUTLINE",
        textShadow = true,
    }
    if includeExtended then
        settings.palette = BuildPaletteTable(c)
        settings.softness = 0
        settings.brightness = 1
    end
    return settings
end

local function NearRGB(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    local dr = (a[1] or 0) - (b[1] or 0)
    local dg = (a[2] or 0) - (b[2] or 0)
    local db = (a[3] or 0) - (b[3] or 0)
    if dr < 0 then dr = -dr end
    if dg < 0 then dg = -dg end
    if db < 0 then db = -db end
    return dr < 0.002 and dg < 0.002 and db < 0.002
end

local function DetectCurrentThemeId()
    local dui = F.DUI()
    if not (dui and type(dui.Get) == "function") then return nil end
    local okT, tint = pcall(dui.Get, dui, "general", "windowTint")
    local okC, tintCol = pcall(dui.Get, dui, "general", "windowTintColor")
    local okA, accCol = pcall(dui.Get, dui, "general", "accentColor")
    local okP, pal = pcall(dui.Get, dui, "general", "palette")
    if okT and tint == "custom" and okC and okA then
        for i = 1, #THEME_SPECS do
            local s = THEME_SPECS[i]
            if NearRGB(tintCol, s._winRGB) and NearRGB(accCol, s._c2RGB) then
                return s.id
            end
        end
    end
    if okT and tint == "daylight" and (not okP or type(pal) ~= "table" or next(pal) == nil) then
        return "daylight"
    end
    return nil
end

for i = 1, #THEME_SPECS do
    local spec = THEME_SPECS[i]
    spec._palette = BuildPaletteTable(spec.colors)
    spec._winRGB = HexToRGB(spec.colors.window)
    spec._c2RGB = HexToRGB(spec.colors.c2)
    THEMES_BY_ID[spec.id] = spec
    THEME_ORDER[#THEME_ORDER + 1] = spec.id
    THEME_ALIASES[spec.id] = spec.id
    THEME_ALIASES[spec.label] = spec.id
    if type(spec.aliases) == "table" then
        for j = 1, #spec.aliases do
            THEME_ALIASES[string_lower(spec.aliases[j])] = spec.id
        end
    end
end

local COMBAT_MODES = {
    blackback = {
        label = "纯黑高反差底（推荐）",
        desc = "血条空槽改为纯黑高不透明度、条亮度 100%、色柔 0%、文字粗描边、聊天开描边。",
    },
    darkhealth = {
        label = "暗色剩血 + 高亮掉血",
        desc = "血条切为暗色掉血着色模式，掉血区以职业/阵营色高亮弹出，极易盯血。",
    },
    vivid = {
        label = "鲜明纯色职业血条",
        desc = "关闭职业渐变改用鲜明职业纯色，配纯黑血条底槽与粗描边文字。",
    },
}

local themesRegistered = false
local themeEventHandle = nil
local applyingInternally = false

local mod = F.RegisterModule("highContrastThemes", {
    title = "高对比度配色主题",
    group = "qol",
    order = 12,
    desc = "向 /dui 常规 > 外观 > 外观主题 注入 8 套经 WCAG 校验的原创高对比度配色方案，并提供一键血条/姓名板/聊天对比度强化。",
    defaults = {
        enabled = true,
        activeTheme = "daylight",
        combatBoostMode = "off",
        combatBackup = nil,
    },
})

local function SupportsThemePalette()
    local api = F.API()
    if type(api) == "table" and type(api.ThemeSupports) == "function" then
        local ok, res = pcall(api.ThemeSupports, "palette")
        if ok and res == true then
            return true
        end
    end
    return false
end

local function ApplyExtendedPaletteFallback(themeId)
    local dui = F.DUI()
    if not (dui and type(dui.Set) == "function") then return end
    if themeId == "daylight" then
        pcall(dui.Set, dui, "general", "palette", {})
        pcall(dui.Set, dui, "general", "softness", 0.15)
        pcall(dui.Set, dui, "general", "brightness", 0.95)
        return
    end
    local spec = THEMES_BY_ID[themeId]
    if not spec then return end
    pcall(dui.Set, dui, "general", "palette", F.DeepCopy(spec._palette))
    pcall(dui.Set, dui, "general", "softness", 0)
    pcall(dui.Set, dui, "general", "brightness", 1)
end

function mod:RegisterAllThemes()
    if themesRegistered then return true end
    local me = F.me
    if not (me and type(me.AddTheme) == "function") then
        return false
    end
    local includeExt = SupportsThemePalette()
    local added = 0
    for i = 1, #THEME_SPECS do
        local spec = THEME_SPECS[i]
        local ok, res = pcall(me.AddTheme, spec.id, {
            label = spec.label,
            desc = spec.desc,
            settings = BuildThemeSettings(spec, includeExt),
        })
        if ok and res ~= false then
            added = added + 1
        end
    end
    if added > 0 then
        themesRegistered = true
    end
    if not themeEventHandle and type(me.On) == "function" then
        local okH, h = pcall(me.On, "StyleChanged", function()
            if applyingInternally then return end
            local detected = DetectCurrentThemeId()
            if not detected then return end
            local db = self:GetDB()
            local prev = db.activeTheme
            db.activeTheme = detected
            if not SupportsThemePalette() and prev ~= detected then
                applyingInternally = true
                ApplyExtendedPaletteFallback(detected)
                applyingInternally = false
            end
        end)
        if okH then themeEventHandle = h end
    end
    return themesRegistered
end

function mod:ResolveThemeId(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    local trimmed = raw:gsub("^%s+", ""):gsub("%s+$", "")
    local exact = THEME_ALIASES[trimmed] or THEME_ALIASES[string_lower(trimmed)]
    if exact then return exact end
    return nil
end

function mod:GetThemeOrder()
    return THEME_ORDER
end

function mod:GetThemeSpec(id)
    return THEMES_BY_ID[id]
end

function mod:GetDropdownChoices()
    local values = { daylight = "Daylight 原版默认" }
    local order = { "daylight" }
    for i = 1, #THEME_SPECS do
        local s = THEME_SPECS[i]
        values[s.id] = s.label .. " (" .. s.id .. ")"
        order[#order + 1] = s.id
    end
    return values, order
end

function mod:ApplyTheme(themeId, quiet)
    local resolved = self:ResolveThemeId(themeId)
    if not resolved then
        if not quiet then
            F.Print("未知配色方案：" .. tostring(themeId) .. "。输入 /kk theme 查看全部可用方案。")
        end
        return false
    end

    local function doApply()
        local dui = F.DUI()
        local api = F.API()
        if not dui then
            if not quiet then F.Print("未检测到 DaylightUI，无法应用配色方案。") end
            return
        end
        self:RegisterAllThemes()
        local db = self:GetDB()
        local targetKey = resolved == "daylight" and "daylight" or ("kkowoUI:" .. resolved)
        local appliedViaAPI = false
        applyingInternally = true
        if type(api) == "table" and type(api.ApplyTheme) == "function" then
            local ok, res = pcall(api.ApplyTheme, targetKey)
            if ok and res == true then
                appliedViaAPI = true
            end
        end
        if not appliedViaAPI then
            if resolved == "daylight" then
                pcall(dui.Set, dui, "general", "accent", "classGradient")
                pcall(dui.Set, dui, "general", "windowTint", "daylight")
                pcall(dui.Set, dui, "general", "windowAlpha", 0.85)
                pcall(dui.Set, dui, "general", "borderColor", "shell")
                pcall(dui.Set, dui, "general", "shadowColor", "black")
                pcall(dui.Set, dui, "general", "borderPx", 8)
                pcall(dui.Set, dui, "general", "cornerPx", 6)
                pcall(dui.Set, dui, "general", "shadowPx", 4)
                pcall(dui.Set, dui, "general", "shadowAlpha", 0.35)
                pcall(dui.Set, dui, "general", "heavyBorder", true)
                pcall(dui.Set, dui, "general", "gradientBorder", false)
                pcall(dui.Set, dui, "general", "textOutline", "OUTLINE")
                pcall(dui.Set, dui, "general", "textShadow", true)
                ApplyExtendedPaletteFallback("daylight")
            else
                local spec = THEMES_BY_ID[resolved]
                local full = BuildThemeSettings(spec, true)
                for k, v in pairs(full) do
                    pcall(dui.Set, dui, "general", k, F.DeepCopy(v))
                end
            end
        elseif not SupportsThemePalette() then
            ApplyExtendedPaletteFallback(resolved)
        end
        applyingInternally = false
        db.activeTheme = resolved
        if not quiet then
            if resolved == "daylight" then
                F.Print("已恢复 DaylightUI 原版配色。")
            else
                local spec = THEMES_BY_ID[resolved]
                F.Print(string_format("已切换高对比度配色：「%s」(%s) — %s", spec.label, spec.id, spec.desc))
            end
        end
    end

    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowo_theme_apply", doApply)
        if not quiet then
            F.Print("战斗中已排队切换配色，脱战后自动生效。")
        end
        return true
    end
    doApply()
    return true
end

local BACKUP_KEYS = {
    { "general", "softness" },
    { "general", "brightness" },
    { "general", "textOutline" },
    { "general", "textShadow" },
    { "general", "windowAlpha" },
    { "general", "gradients.palette" },
    { "UnitFrames", "colors.health" },
    { "UnitFrames", "colors.backMode" },
    { "UnitFrames", "colors.backColor" },
    { "UnitFrames", "colors.backAlpha" },
    { "UnitFrames", "colors.backBrightness" },
    { "Nameplates", "backAlpha" },
    { "Chat", "outline" },
}

local function CaptureCombatBackup(dui, db)
    if type(db.combatBackup) == "table" then return end
    if not (dui and type(dui.Get) == "function") then return end
    local snap = {}
    for i = 1, #BACKUP_KEYS do
        local scope, path = BACKUP_KEYS[i][1], BACKUP_KEYS[i][2]
        local ok, val = pcall(dui.Get, dui, scope, path)
        if ok and val ~= nil then
            snap[scope .. ":" .. path] = F.DeepCopy(val)
        end
    end
    db.combatBackup = snap
end

function mod:ApplyCombatContrast(mode, quiet)
    local key = string_lower(tostring(mode or "blackback"))
    if not COMBAT_MODES[key] then
        if not quiet then
            F.Print("未知强化模式：" .. tostring(mode) .. "（可选：blackback / darkhealth / vivid）。")
        end
        return false
    end

    local function doBoost()
        local dui = F.DUI()
        if not (dui and type(dui.Set) == "function") then return end
        local db = self:GetDB()
        CaptureCombatBackup(dui, db)

        pcall(dui.Set, dui, "general", "softness", 0)
        pcall(dui.Set, dui, "general", "brightness", 1)
        pcall(dui.Set, dui, "general", "textOutline", "THICKOUTLINE")
        pcall(dui.Set, dui, "general", "textShadow", true)
        pcall(dui.Set, dui, "general", "windowAlpha", 0.96)
        pcall(dui.Set, dui, "general", "gradients.palette", "classcolor")

        if key == "blackback" then
            pcall(dui.Set, dui, "UnitFrames", "colors.backMode", "custom")
            pcall(dui.Set, dui, "UnitFrames", "colors.backColor", { 0.035, 0.035, 0.045 })
            pcall(dui.Set, dui, "UnitFrames", "colors.backAlpha", 0.96)
            pcall(dui.Set, dui, "UnitFrames", "colors.backBrightness", 0.12)
        elseif key == "darkhealth" then
            pcall(dui.Set, dui, "UnitFrames", "colors.health", "dark")
            pcall(dui.Set, dui, "UnitFrames", "colors.backAlpha", 0.95)
        elseif key == "vivid" then
            pcall(dui.Set, dui, "UnitFrames", "colors.health", "class")
            pcall(dui.Set, dui, "UnitFrames", "colors.backMode", "custom")
            pcall(dui.Set, dui, "UnitFrames", "colors.backColor", { 0.035, 0.035, 0.045 })
            pcall(dui.Set, dui, "UnitFrames", "colors.backAlpha", 0.96)
        end
        pcall(dui.Set, dui, "Nameplates", "backAlpha", 0.96)
        pcall(dui.Set, dui, "Chat", "outline", true)

        db.combatBoostMode = key
        if not quiet then
            F.Print("已启用血条/姓名板/聊天对比度强化：「" .. COMBAT_MODES[key].label .. "」（可随时通过 /kk theme restore 还原）。")
        end
    end

    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowo_contrast_boost", doBoost)
        if not quiet then
            F.Print("战斗中已排队强化血条/聊天对比度，脱战后自动生效。")
        end
        return true
    end
    doBoost()
    return true
end

function mod:RestoreCombatContrast(quiet)
    local function doRestore()
        local dui = F.DUI()
        local db = self:GetDB()
        local snap = db.combatBackup
        if type(snap) ~= "table" then
            if not quiet then
                F.Print("当前没有可还原的血条/聊天强化备份。")
            end
            return
        end
        if dui and type(dui.Set) == "function" then
            for i = 1, #BACKUP_KEYS do
                local scope, path = BACKUP_KEYS[i][1], BACKUP_KEYS[i][2]
                local saved = snap[scope .. ":" .. path]
                if saved ~= nil then
                    pcall(dui.Set, dui, scope, path, F.DeepCopy(saved))
                end
            end
        end
        db.combatBackup = nil
        db.combatBoostMode = "off"
        if not quiet then
            F.Print("已还原血条/姓名板/聊天的强化前设置。")
        end
    end

    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowo_contrast_boost", doRestore)
        if not quiet then
            F.Print("战斗中已排队还原对比度设置，脱战后自动生效。")
        end
        return true
    end
    doRestore()
    return true
end

function mod:HandleSlash(rest)
    local raw = F.PlainString(rest, "") or ""
    raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
    local sub, arg = raw:match("^(%S+)%s*(.*)$")
    sub = string_lower(sub or "")
    if sub == "" or sub == "list" or sub == "help" then
        local db = self:GetDB()
        local names = {}
        for i = 1, #THEME_SPECS do
            local s = THEME_SPECS[i]
            names[#names + 1] = s.id .. "(" .. s.label .. ")"
        end
        F.Print("高对比度配色（当前：" .. tostring(db.activeTheme or "daylight") .. "）：" .. table_concat(names, " / "))
        _G.print("  /kk theme <名称>          - 切换配色（例如 /kk theme obsidian 或 /kk theme 视界蓝琥）")
        _G.print("  /kk theme daylight        - 恢复 DaylightUI 原版配色")
        _G.print("  /kk theme boost [模式]    - 强化血条/姓名板/聊天对比度（blackback / darkhealth / vivid）")
        _G.print("  /kk theme restore         - 还原强化前的血条/姓名板/聊天设置")
        return
    end
    if sub == "boost" then
        self:ApplyCombatContrast(arg ~= "" and arg or "blackback")
        return
    end
    if sub == "restore" then
        self:RestoreCombatContrast()
        return
    end
    self:ApplyTheme(raw)
end

function mod:OnEnable()
    self:RegisterAllThemes()
end

-- 加载期即尝试向 DaylightUI 注册外观主题卡片（确保打开 /dui > 常规 > 外观 时立即可见）
mod:RegisterAllThemes()

F.HighContrastThemes = mod
