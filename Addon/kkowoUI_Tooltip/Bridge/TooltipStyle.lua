----------------------------------------------------------------------
--  kkowoUI — Modules/TooltipStyle.lua
--  PrettyTooltip 联动 + 全界面悬浮卡片统一 + 可调字号缩放：
--    • 当 PrettyTooltip 已加载时：完全尊重其主提示渲染（零卡顿、零跳动、保留职业/品质色），
--      并在 /kk 提供一站式「字号倍率 / 卡片缩放」滑块，实时同步 PrettyTooltipDB 与原生提示字体
--    • 自动统一所有 EllesmereUI 私有悬浮卡片为 PrettyTooltip 黑曜石柔光质感（含外发光、顶光带、深邃渐变）：
--      - 小地图「公会 / 好友在线列表」（_friendsTT）及右键快捷菜单（_fttMenu）
--      - 小地图「日历副本进度」（_calendarTT）与「宏伟宝库」（_vaultTT）
--      - 全界面 EUI 私有提示（ShowWidgetTooltip：宠物快乐度、小地图图标、聊天侧边栏、设置说明等）
--      - 同步 EUI 小地图 customTooltipScale 与全局字号倍率，彻底告别 10px 过小模糊字
--    • 若玩家手动关闭 PrettyTooltip，自动启用轻量零跳动黑曜石回退皮肤（含职业色目标的目标）
----------------------------------------------------------------------
local _, ptNS = ...
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, math_floor, math_max, math_min, pairs, pcall, setmetatable, type =
    ipairs, math.floor, math.max, math.min, pairs, pcall, setmetatable, type
local string_format, string_lower = string.format, string.lower
if type(ptNS) == "table" and ptNS._yielded then
    ptNS = nil
end

-- 斜杠命令收口：内置 PrettyTooltip 不再注册 /prettytooltip、/ptip，改由 /kk tip 调用同一处理函数。
-- 不改 Vendor 源码（会被 Tools/sync_vendored_tooltip.py 同步覆盖），这里在它注册后取走处理函数并撤销全局注册。
-- 让位给独立安装的 PrettyTooltip 时 ptNS 为 nil，对方的 /ptip 原样保留。
function F._AdoptTooltipCommands(ns)
    if not (type(ns) == "table" and type(ns.Commands) == "table" and type(ns.Commands.register) == "function") then
        return false
    end
    if ns.Commands._kkAdopted then return true end
    local origRegister = ns.Commands.register
    ns.Commands.register = function(...)
        origRegister(...)
        local list = _G.SlashCmdList
        local handler = type(list) == "table" and list.PRETTYTOOLTIP or nil
        if type(handler) == "function" then
            F.TooltipSlash = handler
            list.PRETTYTOOLTIP = nil
        end
        _G.SLASH_PRETTYTOOLTIP1 = nil
        _G.SLASH_PRETTYTOOLTIP2 = nil
        if type(_G.hash_SlashCmdList) == "table" then
            _G.hash_SlashCmdList["/PRETTYTOOLTIP"] = nil
            _G.hash_SlashCmdList["/PTIP"] = nil
        end
    end
    ns.Commands._kkAdopted = true
    return true
end
F._AdoptTooltipCommands(ptNS)

-- 把 PrettyTooltip 的技能学派识别/学派色暴露给核心 HUD（技能球中环）。
-- 仅做只读查询，不改变提示框渲染；未加载 PrettyTooltip 时 HUD 自动回退。
do
    local api = _G.kkowoUI_TooltipAPI
    if type(api) ~= "table" then
        api = {}
        _G.kkowoUI_TooltipAPI = api
    end
    if type(ptNS) == "table" then
        api.SpellSchool = function(name, spellID)
            if type(ptNS.spellSchool) ~= "function" then return nil end
            local ok, school = pcall(ptNS.spellSchool, name, spellID)
            if ok and type(school) == "string" then return school end
            return nil
        end
        api.SchoolColor = function(school)
            local palette = ptNS.Palette
            if not (palette and type(palette.school) == "function") then return nil end
            local ok, c = pcall(palette.school, school)
            if ok and type(c) == "table" then return c[1], c[2], c[3] end
            return nil
        end
    end
end
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GameTooltip = _G.GameTooltip
local InCombatLockdown = InCombatLockdown

local mod = F.RegisterModule("tooltipStyle", {
    title = "提示框样式",
    desc = "统一全界面提示框风格、圆角、字号倍率与紧凑度。",
    group = "theme",
    order = 30,
    defaults = {
        enabled = true,
        fontScale = 1.00,         -- 全局悬浮提示文字倍率（精致清晰，配合均衡正文尺寸）
        tooltipScale = 0.94,      -- 全局悬浮卡片整体缩放（紧凑耐看）
        prettyPadding = 12,       -- PrettyTooltip 内边距（原版 19 留白过大，12 紧凑清爽）
        prettyMinWidth = 188,     -- PrettyTooltip 最小宽度（原版 260 过宽，188 贴合单行 NPC/技能）
        balancePrettyBody = true, -- 均衡 PrettyTooltip 标题与信息正文比例（放大 11-12px 偏小的正文行、微收过大标题）
        prettyOriginalKey = "NONE", -- 默认关闭按 Alt 切回原版面板，防止按 Alt 组合键时误切（可选 NONE / ALT / CTRL）
        prettyDetailsKey = "SHIFT", -- NPC ID / 分解等扩展信息默认按住 Shift 展示，平时卡片更紧凑（可选 SHIFT / ALWAYS）
        unifyEUICards = true,     -- 默认开启：100% 复刻 PrettyTooltip 样式统一全界面所有悬浮提示与小地图卡片
        roundedPrettyTips = true, -- 默认开启：PrettyTooltip 与全部 100% 复刻卡片统一 GPU 抗锯齿圆角
        roundedRadius = 8,        -- 圆角半径（4~12px，默认 8px）
        frostedGlass = true,      -- 仅在关闭 PrettyTooltip 全面统一时作为磨砂玻璃备用风格
        glassOpacity = 0.80,      -- 全界面提示框统一半透明浓度（0.50~0.92，默认 0.80，杜绝黑底）
        plainWorldTipsFrosted = false, -- 默认关闭：场景牌子/草药/矿点/小地图/鸟点全部交回 PrettyTooltip 统一绘制
        v2Migrated = false,
        v3PrettyUnified = false,
        v4FontTuned = false,
        v5LayeredGlass = false,
        v6CompactPretty = false,
        v7BalancedPrettyBody = false,
        v8UnifiedGlass = false,
        v9AllPrettyTooltips = false,
        scale = 1.0,
        titleFontSize = 15,
        bodyFontSize = 13,
        showItemIcon = true,
        showDividers = true,
        showTargetOfTarget = true,
        slimHealthBar = true,
        hideHealthBar = false,
        showItemLevel = true,
        hideInCombat = false,
    },
})

local fallbackHooked = false
local euiWidgetHooked = false
local euiMinimapHooksDone = false
local savedEUICustomTooltips = nil

local tipSkins = setmetatable({}, { __mode = "k" })
local euiCardHooked = setmetatable({}, { __mode = "k" })
local euiCardOrigBg = setmetatable({}, { __mode = "k" })
local euiCardOrigBorder = setmetatable({}, { __mode = "k" })
local euiBtnHooked = setmetatable({}, { __mode = "k" })
local cachedWidgetTT = nil
local cachedCalendarTT = nil
local cachedVaultTT = nil

local TARGET_TIPS = {
    "GameTooltip",
    "ItemRefTooltip",
    "ItemRefShoppingTooltip1",
    "ItemRefShoppingTooltip2",
    "ShoppingTooltip1",
    "ShoppingTooltip2",
    "EmbeddedItemTooltip",
}

local ALLOWED_TIPS = {}
for _, tipName in ipairs(TARGET_TIPS) do
    ALLOWED_TIPS[tipName] = true
end

local function HasPrettyTooltip()
    return F.IsAddOnLoaded("kkowoUI_Tooltip") or F.IsAddOnLoaded("PrettyTooltip")
end

local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function GetFontScale()
    local db = mod:GetDB()
    return Clamp(F.PlainNumber(db.fontScale, 1.00), 0.80, 1.40)
end

local function GetCardScale()
    local db = mod:GetDB()
    return Clamp(F.PlainNumber(db.tooltipScale, 0.94), 0.70, 1.30)
end

local function GetPrettyPadding()
    local db = mod:GetDB()
    return math_floor(Clamp(F.PlainNumber(db.prettyPadding, 12), 8, 22) + 0.5)
end

local function GetPrettyMinWidth()
    local db = mod:GetDB()
    return math_floor(Clamp(F.PlainNumber(db.prettyMinWidth, 188), 150, 280) + 0.5)
end

-- EUI 私有卡片（公会/好友/日历/宠物快乐度等）原本硬编码 10px 极小字体，
-- 保持足够可读下限（不因收紧 PrettyTooltip 大卡片而把小地图公会/好友卡片压回过小模糊字）
local function GetEUICardCombinedScale()
    local base = math_max(1.18, GetFontScale() * 1.18)
    return Clamp(math_floor(base * 100 + 0.5) / 100, 1.00, 1.45)
end

----------------------------------------------------------------------
--  1) 同步 PrettyTooltipDB、原生 GameTooltip 字体对象与 EUI 小地图缩放
----------------------------------------------------------------------
local BALANCED_PRETTY_SIZES = {
    -- 标题微收 1–2px 避免头重脚轻
    unitName = 15, title = 17, spellTitle = 16, objectTitle = 16, questTitle = 15,
    -- 单位/宠物/NPC 信息正文由原版 11–12px 提升至 13–14px，清晰易读
    unitGuild = 13, unitRealm = 13, unitInfo = 14, unitBadges = 14,
    unitDetails = 14, unitSkinning = 13, unitQuests = 14,
    -- 装备/技能/物件/光环/任务信息正文同步均衡放大
    subtitle = 14, header = 13, damage = 13, stats = 14,
    equipEffects = 14, enchants = 14, effects = 14, flavor = 13,
    setItems = 13, setBonuses = 13, footer = 13, extras = 13, disenchant = 12,
    spellBadges = 13, spellText = 14, spellDetails = 13,
    objectKind = 13, objectDetails = 14, objectQuests = 14, objectLoot = 13, objectPrices = 13,
    auraBadges = 13, auraText = 14, auraTime = 13,
    questInfo = 13, questBadges = 13, questText = 14, questObjectives = 14,
}

----------------------------------------------------------------------
--  1b) PrettyTooltip 物品扩展钩子（零侵入 Vendor/ 与第三方插件）：
--      • 去重 Auctionator「商人」行（仅在页脚已显示 sellPrice 时过滤，保留拍卖/来源/Scales）
--      • 统一行内金币与插件图标尺寸、基线偏移（:0:1）与数字间距
--      • 清理 Scales "   DPS" 错位前导空格与右侧尾随空格，放大附加区行距
----------------------------------------------------------------------
local itemExtInstalled = false
local origPTFormatMoney = nil

local function StripColorTags(s)
    if F.IsSecret(s) or type(s) ~= "string" then return "" end
    local clean = s:gsub("|c%x%x%x%x%x%x%x%x", "")
    clean = clean:gsub("|cn[^:]+:", "")
    clean = clean:gsub("|r", "")
    clean = clean:gsub("|T[^|]*|t", "")
    clean = clean:gsub("|A[^|]*|a", "")
    return clean:match("^%s*(.-)%s*$") or ""
end

local function NormalizeInlineIcons(text, fontSize, isMoney)
    if F.IsSecret(text) or type(text) ~= "string" or text == "" then
        return text
    end
    local fsz = (type(fontSize) == "number" and fontSize > 0) and fontSize or 13
    local coinSz = math_max(11, math_floor(fsz * 0.92 + 0.5))
    local iconSz = math_max(11, math_floor(fsz + 0.5))
    local arrowSz = math_max(10, iconSz - 1)

    local s = text
    -- 1) 规范化 |Tpath:...|t 贴图尺寸与基线：
    --    硬币采用 xoff=1, yoff=1（与数字紧密贴合且不触发词间换行，消除 "33 / [铜币])" 孤儿隔行）
    s = s:gsub("|T([^:|]+)[^|]*|t", function(path)
        local low = string_lower(path)
        if low:find("moneyframe", 1, true)
            and (low:find("goldicon", 1, true) or low:find("silvericon", 1, true) or low:find("coppericon", 1, true)) then
            return string_format("|T%s:%d:%d:1:1|t", path, coinSz, coinSz)
        end
        if low:find("arrow", 1, true) then
            return string_format("|T%s:%d:%d:0:1|t", path, arrowSz, arrowSz)
        end
        return string_format("|T%s:%d:%d:0:1|t", path, iconSz, iconSz)
    end)

    -- 2) 规范化 |A:atlas:...|a 图集尺寸与基线（硬币 / 箭头 / 插件图标）
    s = s:gsub("|A:([^:|]+)[^|]*|a", function(atlas)
        local low = string_lower(atlas)
        if low:find("^coin%-") then
            return string_format("|A:%s:%d:%d:1:1|a", atlas, coinSz, coinSz)
        end
        if low:find("arrow", 1, true) then
            return string_format("|A:%s:%d:%d:0:1|a", atlas, arrowSz, arrowSz)
        end
        return string_format("|A:%s:%d:%d:0:1|a", atlas, iconSz, iconSz)
    end)

    -- 3) 去掉数字与紧随硬币图标之间的换行断点空格（靠 xoff=1 留出精致 1px 呼吸感），
    --    并在硬币图标与下一组金额数字之间保持单个半角空格，杜绝多币值粘连与孤儿换行
    if isMoney or s:find("MoneyFrame", 1, true) or s:find("|A:coin%-", 1, false) then
        s = s:gsub("(%d)%s+(|TInterface[\\/]MoneyFrame[\\/]UI%-)", "%1%2")
        s = s:gsub("(%d|r)%s+(|TInterface[\\/]MoneyFrame[\\/]UI%-)", "%1%2")
        s = s:gsub("(%d)%s+(|A:coin%-)", "%1%2")
        s = s:gsub("(%d|r)%s+(|A:coin%-)", "%1%2")
        s = s:gsub("(|t)(%d)", "%1 %2")
        s = s:gsub("(|a)(%d)", "%1 %2")
        s = s:gsub("(|t)(|c%x%x%x%x%x%x%x%x%d)", "%1 %2")
        s = s:gsub("(|a)(|c%x%x%x%x%x%x%x%x%d)", "%1 %2")
        s = s:gsub("(|t)  +(%d)", "%1 %2")
        s = s:gsub("(|a)  +(%d)", "%1 %2")
    end

    -- 清理行尾多余空白（含 |cffffffff未知  |r 这类包裹在颜色码内的尾部空格）
    s = s:gsub("%s+(|r)$", "%1")
    s = s:gsub("%s+$", "")
    return s
end

local function TrimLeadingSpacesPreserveColor(text)
    if F.IsSecret(text) or type(text) ~= "string" or text == "" then
        return text
    end
    local s = text:gsub("^%s+", "")
    s = s:gsub("^(|c%x%x%x%x%x%x%x%x)%s+", "%1")
    return s
end

local function MatchesVendorPrefix(plainLeft, label)
    if type(label) ~= "string" or label == "" then return false end
    local lLen = #label
    if plainLeft:sub(1, lLen) ~= label then return false end
    local rest = plainLeft:sub(lLen + 1)
    if rest == "" then return true end
    -- 允许后缀：空格 / (x5) / ×5 / x5 / 数字 / 冒号
    local c1 = rest:sub(1, 1)
    if c1 == " " or c1 == "(" or c1 == ":" or c1 == "x" or c1 == "X" or (c1 >= "0" and c1 <= "9") then
        return true
    end
    -- 全角括号/冒号/乘号 UTF-8 前缀（不用字符类避免切坏多字节汉字）
    if rest:sub(1, 3) == "\239\188\136" or rest:sub(1, 3) == "\239\188\154" or rest:sub(1, 2) == "\195\151" then
        return true
    end
    return false
end

local function IsAuctionatorVendorRow(row)
    if type(row) ~= "table" or row.blank then return false end
    local left = row.left
    local right = row.right
    if F.IsSecret(left) or F.IsSecret(right) then return false end
    if type(left) ~= "string" or type(right) ~= "string" or right == "" then
        return false
    end
    local plainLeft = StripColorTags(left)
    if plainLeft == "" then return false end

    local isVendorLabel = false
    local aucL = _G.Auctionator and _G.Auctionator.L
    local aucVendor = type(aucL) == "table" and F.PlainString(aucL.VENDOR, nil) or nil
    if aucVendor and MatchesVendorPrefix(plainLeft, aucVendor) then
        isVendorLabel = true
    elseif MatchesVendorPrefix(plainLeft, "商人") then
        isVendorLabel = true
    elseif MatchesVendorPrefix(string_lower(plainLeft), "vendor") then
        isVendorLabel = true
    end
    if not isVendorLabel then return false end

    -- 右列须包含货币图标或有效价格文本，避免误伤非价格信息行
    local lowRight = string_lower(right)
    if lowRight:find("ui%-goldicon", 1, false)
        or lowRight:find("ui%-silvericon", 1, false)
        or lowRight:find("ui%-coppericon", 1, false)
        or lowRight:find("coin%-", 1, false) then
        return true
    end
    local plainRight = StripColorTags(right)
    return plainRight:find("%d") ~= nil
end

local function ModelHasFooterSellPrice(model)
    if type(model) ~= "table" or type(model.footerRight) ~= "table" then return false end
    for _, r in ipairs(model.footerRight) do
        if type(r) == "table" and r.sellPrice == true then
            return true
        end
    end
    return false
end

local function DedupeVendorExtraRows(model)
    if type(model) ~= "table" or type(model.extras) ~= "table" or #model.extras == 0 then
        return
    end
    local sellPriceOpt = true
    if ptNS and type(ptNS.option) == "function" then
        local okO, optVal = pcall(ptNS.option, "sellPrice")
        if okO and optVal == false then sellPriceOpt = false end
    end
    if not (sellPriceOpt and ModelHasFooterSellPrice(model)) then
        return
    end

    local kept = {}
    local removedAny = false
    for _, row in ipairs(model.extras) do
        if IsAuctionatorVendorRow(row) then
            removedAny = true
        else
            kept[#kept + 1] = row
        end
    end
    if not removedAny then return end

    -- 剔除过滤后残留的首尾孤立空行
    while #kept > 0 and kept[1] and kept[1].blank == true do
        table.remove(kept, 1)
    end
    while #kept > 0 and kept[#kept] and kept[#kept].blank == true do
        kept[#kept] = nil
    end
    model.extras = kept
end

local FOOTER_DURABILITY_BAR = 54

local function FooterRowText(row)
    if type(row) ~= "table" then return "" end
    local l = (type(row.left) == "string" and not F.IsSecret(row.left)) and row.left or ""
    local r = (type(row.right) == "string" and not F.IsSecret(row.right)) and row.right or ""
    if r ~= "" then return l .. " " .. r end
    return l
end

local function FooterDurabilityColor(current, maximum)
    local ratio = (maximum and maximum > 0) and (current / maximum) or 0
    if current == 0 then return { 1, .34, .28 } end
    if ratio < .25 then return { 1, .52, .25 } end
    if ratio < .5 then return { .95, .76, .30 } end
    return { .45, .80, .40 }
end

local function InstallSmartItemFooter(view, model, ctx)
    if type(view.footer) ~= "table" then return end
    local ui = (ctx and ctx.ui) or (ptNS and ptNS.ui)
    local fStyle = ctx and ctx.styles and ctx.styles.footer
    if not (type(ui) == "table" and type(ui.measureStyled) == "function"
        and type(ui.styledAt) == "function" and type(ui.pad) == "function" and type(fStyle) == "table") then
        return
    end

    local showSell = true
    if ptNS and type(ptNS.option) == "function" then
        local okS, val = pcall(ptNS.option, "sellPrice")
        if okS and val == false then showSell = false end
    end
    local footerLeft = type(model.footerLeft) == "table" and model.footerLeft or {}
    local footerRight = {}
    if type(model.footerRight) == "table" then
        for _, row in ipairs(model.footerRight) do
            if showSell or not (type(row) == "table" and row.sellPrice == true) then
                footerRight[#footerRight + 1] = row
            end
        end
    end
    if #footerLeft == 0 and #footerRight == 0 then return end

    local colGap = F.PlainNumber(ui.COLUMN_GAP, 14) or 14
    local padFn = ui.pad
    local measureStyled = ui.measureStyled
    local styledAt = ui.styledAt
    local acquireTexture = ui.acquireTexture

    -- 智能分配页脚左右列宽（零侵入 Vendor/）：
    -- • 左侧为空时（如毛料等材料仅右列卖店价），右列可用至 100% 内宽，不再被原版 inner*0.6 强行截断隔行；
    -- • 左右均有内容且总宽不超内宽时，两侧均拿足实际宽度单行展示；仅当确实超宽时按剩余空间弹性缩放。
    view.footer.measure = function(panel)
        local need = 0
        local rowsN = math_max(#footerLeft, #footerRight)
        for index = 1, rowsN do
            local left = footerLeft[index]
            local right = footerRight[index]
            local leftW = 0
            if type(left) == "table" and type(left.durability) == "table" then
                local cur = F.PlainNumber(left.durability[1], 0) or 0
                local mx = F.PlainNumber(left.durability[2], 0) or 0
                leftW = FOOTER_DURABILITY_BAR + 7 + measureStyled(panel, cur .. " / " .. mx, fStyle)
            elseif type(left) == "table" and type(left.left) == "string" and not F.IsSecret(left.left) then
                leftW = measureStyled(panel, left.left, fStyle)
            end
            local rightW = right and (measureStyled(panel, FooterRowText(right), fStyle) + 6) or 0
            local gap = (left and right) and colGap or 0
            need = math_max(need, leftW + gap + rightW)
        end
        return need
    end

    view.footer.draw = function(panel, y)
        local p = F.PlainNumber(padFn(panel), 12) or 12
        local pw = F.PlainNumber(panel.width, 188) or 188
        local inner = math_max(60, pw - 2 * p)
        local fSize = F.PlainNumber(fStyle.size, 13) or 13
        local rowsN = math_max(#footerLeft, #footerRight)
        for index = 1, rowsN do
            local left = footerLeft[index]
            local right = footerRight[index]
            local h1, h2 = 0, 0
            local leftNeed = 0
            local hasLeftDur = type(left) == "table" and type(left.durability) == "table"
            local hasLeftText = (not hasLeftDur) and type(left) == "table" and type(left.left) == "string" and not F.IsSecret(left.left)
            if hasLeftDur then
                local cur = F.PlainNumber(left.durability[1], 0) or 0
                local mx = F.PlainNumber(left.durability[2], 0) or 0
                leftNeed = FOOTER_DURABILITY_BAR + 7 + measureStyled(panel, cur .. " / " .. mx, fStyle) + 2
            elseif hasLeftText then
                leftNeed = measureStyled(panel, left.left, fStyle) + 2
            end

            local rightWidth = 0
            if right then
                local content = FooterRowText(right)
                local color = { .88, .78, .60 }
                if type(right) == "table" and right.requirement then
                    local met = (not F.IsSecret(right.met)) and right.met == true
                    color = met and { 1, 1, 1 } or { 1, .34, .28 }
                end
                local rightNeed = measureStyled(panel, content, fStyle) + 6
                if not (hasLeftDur or hasLeftText) then
                    rightWidth = math_min(rightNeed, inner)
                elseif leftNeed + colGap + rightNeed <= inner then
                    rightWidth = rightNeed
                else
                    local maxForRight = math_max(36, inner - 36 - colGap)
                    rightWidth = math_min(rightNeed, math_min(maxForRight, math_max(inner * 0.60, inner - leftNeed - colGap)))
                end
                h2 = styledAt(panel, content, pw - p - rightWidth, y, rightWidth, fStyle, color, "RIGHT")
            end

            if hasLeftDur then
                local cur = F.PlainNumber(left.durability[1], 0) or 0
                local mx = F.PlainNumber(left.durability[2], 0) or 0
                local color = FooterDurabilityColor(cur, mx)
                if type(acquireTexture) == "function" then
                    local track = acquireTexture(panel, nil, 0)
                    track:SetPoint("TOPLEFT", panel, "TOPLEFT", p, -(y + math_floor(fSize * 0.5)))
                    track:SetSize(FOOTER_DURABILITY_BAR, 4)
                    track:SetVertexColor(.16, .14, .13, 1)
                    local fill = acquireTexture(panel, nil, 1)
                    local wFill = mx > 0 and (FOOTER_DURABILITY_BAR * cur / mx) or 0
                    fill:SetPoint("TOPLEFT", track, "TOPLEFT")
                    fill:SetSize(math_max(wFill, 1), 4)
                    fill:SetVertexColor(color[1], color[2], color[3], 1)
                    if wFill < 1 then fill:Hide() end
                end
                local healthy = mx > 0 and (cur / mx) >= .5
                local durTextW = right and math_max(40, inner - rightWidth - colGap - FOOTER_DURABILITY_BAR - 7)
                    or math_max(90, fSize * 8)
                h1 = styledAt(panel, cur .. " / " .. mx, p + FOOTER_DURABILITY_BAR + 7, y,
                    durTextW, fStyle, healthy and { .82, .78, .71 } or color)
            elseif hasLeftText then
                local availLeft = right and math_max(32, inner - rightWidth - colGap) or inner
                h1 = styledAt(panel, left.left, p, y, availLeft, fStyle, left.color or { .82, .78, .71 })
            end
            y = y + math_max(h1, h2, fSize + 2) + 4
        end
        return y
    end
end

local function FormatItemViewLayout(view, model, ctx)
    if type(view) ~= "table" or type(model) ~= "table" then return end
    local styles = ctx and ctx.styles
    local footerSize = (styles and styles.footer and F.PlainNumber(styles.footer.size, 13)) or 13
    local extraStyle = styles and styles.extras
    local disStyle = styles and styles.disenchant

    -- 1) 规范化页脚卖店价金币尺寸、间距与基线（在 footerWidth / drawFooter 之前完成，测宽与绘制 100% 一致）
    if type(model.footerRight) == "table" then
        for _, row in ipairs(model.footerRight) do
            if type(row) == "table" and row.sellPrice == true then
                if type(row.left) == "string" and not F.IsSecret(row.left) then
                    row.left = NormalizeInlineIcons(row.left, footerSize, true)
                end
                if type(row.right) == "string" and not F.IsSecret(row.right) then
                    row.right = NormalizeInlineIcons(row.right, footerSize, true)
                end
            end
        end
    end

    -- 1b) 替换页脚宽分配器：消除左空右满仍被 inner*0.6 强行折行的问题
    InstallSmartItemFooter(view, model, ctx)

    -- 2) 规范化附加区（Auctionator / Scales / 来源等）与分解价值区排版
    if type(view.sections) == "table" then
        for _, sec in ipairs(view.sections) do
            if type(sec) == "table" and sec.kind == "rows" and type(sec.rows) == "table" then
                if extraStyle and sec.style == extraStyle then
                    sec.gap = 3
                    local fsz = F.PlainNumber(sec.style.size, 13) or 13
                    for _, row in ipairs(sec.rows) do
                        if type(row) == "table" and not row.blank then
                            if type(row.left) == "string" and not F.IsSecret(row.left) then
                                row.left = NormalizeInlineIcons(TrimLeadingSpacesPreserveColor(row.left), fsz, false)
                            end
                            if type(row.right) == "string" and not F.IsSecret(row.right) then
                                row.right = NormalizeInlineIcons(row.right, fsz, true)
                            end
                        end
                    end
                elseif disStyle and sec.style == disStyle then
                    local fsz = F.PlainNumber(sec.style.size, 12) or 12
                    for _, row in ipairs(sec.rows) do
                        if type(row) == "table" and not row.blank then
                            if type(row.left) == "string" and not F.IsSecret(row.left) then
                                row.left = NormalizeInlineIcons(row.left, fsz, false)
                            end
                            if type(row.right) == "string" and not F.IsSecret(row.right) then
                                row.right = NormalizeInlineIcons(row.right, fsz, true)
                            end
                        end
                    end
                end
            end
        end
    end
end

local function SetPrettyMoneyWrapper(on)
    if not (ptNS and type(ptNS.ui) == "table") then return end
    if on then
        if not origPTFormatMoney and type(ptNS.ui.formatMoney) == "function" then
            origPTFormatMoney = ptNS.ui.formatMoney
            ptNS.ui.formatMoney = function(copper)
                local raw = origPTFormatMoney(copper)
                if not mod._active then return raw end
                return NormalizeInlineIcons(raw, 13, true)
            end
        end
    elseif origPTFormatMoney then
        ptNS.ui.formatMoney = origPTFormatMoney
        origPTFormatMoney = nil
    end
end

local function InstallPrettyItemExtension()
    if itemExtInstalled or not (ptNS and type(ptNS.TooltipTypes) == "table") then return end
    local itemTypeKey = (_G.Enum and _G.Enum.TooltipDataType and _G.Enum.TooltipDataType.Item) or 0
    local desc = ptNS.TooltipTypes[itemTypeKey]
    if type(desc) ~= "table" then return end
    itemExtInstalled = true

    local prevExt = type(desc.extension) == "table" and desc.extension or {}
    local prevAfterRead = prevExt.afterRead
    local prevExtendView = prevExt.extendView

    local ext = {}
    for k, v in pairs(prevExt) do ext[k] = v end
    ext.afterRead = function(model, context)
        if type(prevAfterRead) == "function" then
            prevAfterRead(model, context)
        end
        if mod._active then
            DedupeVendorExtraRows(model)
        end
    end
    ext.extendView = function(view, model, ctx)
        if type(prevExtendView) == "function" then
            prevExtendView(view, model, ctx)
        end
        if mod._active then
            FormatItemViewLayout(view, model, ctx)
        end
    end
    desc.extension = ext
end

-- 暴露只读工具供回归测试直接验证（不向 _G 写任何全局）
mod._NormalizeInlineIcons = NormalizeInlineIcons
mod._DedupeVendorExtraRows = DedupeVendorExtraRows
mod._FormatItemViewLayout = FormatItemViewLayout
mod._BALANCED_PRETTY_SIZES = BALANCED_PRETTY_SIZES

local function SyncPrettyTooltipSettings()
    if not mod._active then return end
    local db = mod:GetDB()
    local fs = GetFontScale()
    local ts = GetCardScale()

    if HasPrettyTooltip() and type(_G.PrettyTooltipDB) == "table" then
        local unifiedAlpha = math_max(0.50, math_min(0.92, F.PlainNumber(db.glassOpacity, 0.80) or 0.80))
        _G.PrettyTooltipDB.backdropAlpha = unifiedAlpha
        _G.PrettyTooltipDB.fontScale = fs
        _G.PrettyTooltipDB.tooltipScale = ts
        _G.PrettyTooltipDB.padding = GetPrettyPadding()
        _G.PrettyTooltipDB.minWidth = GetPrettyMinWidth()
        local origKey = db.prettyOriginalKey
        if origKey == "NONE" or origKey == "ALT" or origKey == "CTRL" then
            _G.PrettyTooltipDB.originalKey = origKey
        end
        local detKey = db.prettyDetailsKey
        if detKey == "SHIFT" or detKey == "ALWAYS" then
            _G.PrettyTooltipDB.detailsKey = detKey
        end
        -- 只在 kkowoUI 这边的开关变化时写一次：之后你在 /ptip 里单独改这三项会被保留
        local usePrettyWorld = (db.plainWorldTipsFrosted ~= true)
        if db.ptipPanelsSynced ~= usePrettyWorld then
            db.ptipPanelsSynced = usePrettyWorld
            _G.PrettyTooltipDB.objectPanels = usePrettyWorld
            _G.PrettyTooltipDB.minimapPanels = usePrettyWorld
            _G.PrettyTooltipDB.taxiPanels = usePrettyWorld
        end
        if db.balancePrettyBody ~= false then
            if type(_G.PrettyTooltipDB.styles) ~= "table" then
                _G.PrettyTooltipDB.styles = {}
            end
            local styles = _G.PrettyTooltipDB.styles
            for k, sz in _G.pairs(BALANCED_PRETTY_SIZES) do
                if type(styles[k]) ~= "table" then styles[k] = {} end
                styles[k].size = sz
            end
            db.balancedSizesApplied = true
        elseif db.balancedSizesApplied and type(_G.PrettyTooltipDB.styles) == "table" then
            local styles = _G.PrettyTooltipDB.styles
            for k, sz in _G.pairs(BALANCED_PRETTY_SIZES) do
                if type(styles[k]) == "table" and styles[k].size == sz then
                    styles[k].size = nil
                end
            end
            db.balancedSizesApplied = false
        end
        if type(ptNS) == "table" then
            ptNS.settingsVersion = (ptNS.settingsVersion or 0) + 1
        end
        if type(_G.EllesmereUIDB) == "table" and _G.EllesmereUIDB.customTooltips == false then
            _G.EllesmereUIDB.customTooltips = true
        end
    end

    -- 同步 EllesmereUIMinimap 的自定义悬浮卡缩放（控制公会/好友/日历/小地图图标提示）
    local mmNS = F.EUI and F.EUI.GetModuleNS("EllesmereUIMinimap")
    local mmEBS = mmNS and mmNS._internals and mmNS._internals.EBS
    local mp = mmEBS and mmEBS.db and mmEBS.db.profile and mmEBS.db.profile.minimap
    if type(mp) == "table" then
        mp.customTooltipScale = GetEUICardCombinedScale()
    end
end

-- 改写全局提示字体对象前先记下原始字体/阴影，停用模块时原样还原
local TOOLTIP_FONT_OBJ_NAMES = { "GameTooltipHeaderText", "GameTooltipText", "GameTooltipTextSmall", "Tooltip_Med", "Tooltip_Small" }
local fontObjBackup = nil

local function BackupTooltipFontObjects()
    if fontObjBackup then return end
    fontObjBackup = {}
    for _, name in ipairs(TOOLTIP_FONT_OBJ_NAMES) do
        local obj = _G[name]
        if obj and obj.GetFont then
            local okF, face, size, flags = pcall(obj.GetFont, obj)
            if okF and F.PlainString(face, nil) and F.PlainNumber(size, nil) then
                local entry = { face = face, size = size, flags = F.PlainString(flags, "") }
                if obj.GetShadowColor then
                    local okC, r, g, b, a = pcall(obj.GetShadowColor, obj)
                    if okC then entry.sc = { F.PlainNumber(r, 0), F.PlainNumber(g, 0), F.PlainNumber(b, 0), F.PlainNumber(a, 1) } end
                end
                if obj.GetShadowOffset then
                    local okO, x, y = pcall(obj.GetShadowOffset, obj)
                    if okO then entry.so = { F.PlainNumber(x, 0), F.PlainNumber(y, 0) } end
                end
                fontObjBackup[name] = entry
            end
        end
    end
end

local function RestoreTooltipFontObjects()
    if not fontObjBackup then return end
    for name, e in pairs(fontObjBackup) do
        local obj = _G[name]
        if obj and obj.SetFont then
            pcall(obj.SetFont, obj, e.face, e.size, e.flags)
            if e.sc and obj.SetShadowColor then pcall(obj.SetShadowColor, obj, e.sc[1], e.sc[2], e.sc[3], e.sc[4]) end
            if e.so and obj.SetShadowOffset then pcall(obj.SetShadowOffset, obj, e.so[1], e.so[2]) end
        end
    end
    fontObjBackup = nil
end

local function SyncBlizzTooltipFontObjects()
    if not mod._active then return end
    BackupTooltipFontObjects()
    local fs = GetFontScale()
    local face = F.Theme.GetFont()
    local titleSz = math_max(12, math_min(24, math_floor(14 * fs + 0.5)))
    local bodySz = math_max(11, math_min(22, math_floor(12 * fs + 0.5)))
    local smallSz = math_max(10, math_min(20, math_floor(11 * fs + 0.5)))

    local function applyObj(obj, sz)
        if obj and obj.SetFont then
            pcall(obj.SetFont, obj, face, sz, "")
            if obj.SetShadowColor then pcall(obj.SetShadowColor, obj, 0, 0, 0, 0.90) end
            if obj.SetShadowOffset then pcall(obj.SetShadowOffset, obj, 1, -1) end
        end
    end
    applyObj(_G.GameTooltipHeaderText, titleSz)
    applyObj(_G.GameTooltipText, bodySz)
    applyObj(_G.GameTooltipTextSmall, smallSz)
    applyObj(_G.Tooltip_Med, bodySz)
    applyObj(_G.Tooltip_Small, smallSz)
end

----------------------------------------------------------------------
--  2) 统一 EllesmereUI 私有悬浮卡片（公会/好友/日历/宝库/宠物快乐度等）
--     使用与 PrettyTooltip 同源的黑曜石渐变 + 外发光柔晕 + 顶光带
----------------------------------------------------------------------
local function IsSafeFrame(f)
    if not f then return false end
    if f.IsForbidden then
        local ok, forb = pcall(f.IsForbidden, f)
        if not ok or forb then return false end
    end
    return true
end

local function SafeObjType(obj)
    if not (obj and obj.GetObjectType) then return nil end
    local ok, ot = pcall(obj.GetObjectType, obj)
    return ok and F.PlainString(ot, nil) or nil
end

local function SafeDrawLayer(reg)
    if not (reg and reg.GetDrawLayer) then return nil end
    local ok, layer = pcall(reg.GetDrawLayer, reg)
    return ok and F.PlainString(layer, nil) or nil
end

local function PolishCardFontStrings(frame, depth)
    if not IsSafeFrame(frame) or (depth or 0) > 2 then return end
    if frame.GetRegions then
        local ok, regs = pcall(function() return { frame:GetRegions() } end)
        if ok and type(regs) == "table" then
            for _, reg in ipairs(regs) do
                if SafeObjType(reg) == "FontString" then
                    if reg.SetShadowColor then pcall(reg.SetShadowColor, reg, 0, 0, 0, 0.92) end
                    if reg.SetShadowOffset then pcall(reg.SetShadowOffset, reg, 1, -1) end
                end
            end
        end
    end
    if frame.GetChildren then
        local ok, kids = pcall(function() return { frame:GetChildren() } end)
        if ok and type(kids) == "table" then
            for _, ch in ipairs(kids) do
                if SafeObjType(ch) == "Button" then
                    PolishCardFontStrings(ch, (depth or 0) + 1)
                end
            end
        end
    end
end

local function GetGlassAlpha()
    return Clamp(F.PlainNumber(mod:GetDB().glassOpacity, 0.80), 0.50, 0.92)
end

local function UseFrostedGlass()
    return mod._active and mod:GetDB().frostedGlass ~= false
end

local function MuteEUICardFlatChrome(tt, mode, ov)
    if not IsSafeFrame(tt) then return end
    local isPretty = (mode == "pretty")
    local isGlass = (mode == "glass")
    -- 磨砂模式：让所有 EUI 私有提示与小地图卡片复用与 GameTooltip 完全一致的底色、EUI 配置边框与磨砂光泽
    local isFrost = isGlass and UseFrostedGlass()
    local fr, fg, fb = F.Theme.FROST_RGB[1], F.Theme.FROST_RGB[2], F.Theme.FROST_RGB[3]
    local fa = GetGlassAlpha()
    local EUI = _G.EllesmereUI
    local applyCfgBrd = EUI and EUI._applyBlizzardConfiguredBorder
    local hideCfgBrd = EUI and EUI._hideBlizzardConfiguredBorder
    local useUnifiedBorder = isFrost and type(applyCfgBrd) == "function"

    -- 1) BackdropTemplate 卡片（如 _vaultTT）
    if tt.SetBackdropColor and tt.SetBackdropBorderColor then
        if isPretty then
            pcall(tt.SetBackdropColor, tt, 0, 0, 0, 0)
            pcall(tt.SetBackdropBorderColor, tt, 0, 0, 0, 0)
        elseif useUnifiedBorder then
            pcall(tt.SetBackdropColor, tt, fr, fg, fb, fa)
            pcall(tt.SetBackdropBorderColor, tt, 0, 0, 0, 0)
        elseif isFrost then
            pcall(tt.SetBackdropColor, tt, fr, fg, fb, fa)
            pcall(tt.SetBackdropBorderColor, tt, 1, 1, 1, 0.16)
        elseif isGlass then
            pcall(tt.SetBackdropColor, tt, 0.040, 0.045, 0.060, 0.84)
            pcall(tt.SetBackdropBorderColor, tt, 1, 1, 1, 0.14)
        else
            pcall(tt.SetBackdropColor, tt, 0.06, 0.06, 0.06, 0.90)
            pcall(tt.SetBackdropBorderColor, tt, 0.25, 0.25, 0.25, 1)
        end
    end

    -- 2) 直接挂在卡片上的平铺底板 Texture（ShowWidgetTooltip.bg）与圆角边框（_brd）
    -- 磨砂模式下关闭 _brd（会同步卸载 tt.bg 上的 bodyMask），改为调用与 GameTooltip 同源的 _applyBlizzardConfiguredBorder，
    -- 彻底消除圆角遮罩与缩放/底板重绘冲突（焦点提示变绿根因）并保证外观与 GameTooltip 完全一致。
    if tt._brd then
        if useUnifiedBorder or isPretty then
            if tt._brd.SetShown then pcall(tt._brd.SetShown, tt._brd, false) end
        else
            if tt._brd.SetShown then pcall(tt._brd.SetShown, tt._brd, true) end
            if tt._brd.SetColor then
                if isPretty then
                    pcall(tt._brd.SetColor, tt._brd, 0, 0, 0, 0)
                elseif isFrost then
                    pcall(tt._brd.SetColor, tt._brd, 1, 1, 1, 0.16)
                elseif isGlass then
                    pcall(tt._brd.SetColor, tt._brd, 1, 1, 1, 0.10)
                else
                    pcall(tt._brd.SetColor, tt._brd, 1, 1, 1, 0.15)
                end
            end
            if tt._brd.Fit then pcall(tt._brd.Fit, tt._brd) end
        end
    end
    if tt.bg then
        if isPretty then
            if tt.bg.SetAlpha then pcall(tt.bg.SetAlpha, tt.bg, 0) end
        elseif isFrost then
            if tt.bg.SetAlpha then pcall(tt.bg.SetAlpha, tt.bg, 1) end
            if tt.bg.SetColorTexture then pcall(tt.bg.SetColorTexture, tt.bg, fr, fg, fb, fa) end
        elseif isGlass then
            if tt.bg.SetAlpha then pcall(tt.bg.SetAlpha, tt.bg, 1) end
            if tt.bg.SetColorTexture then pcall(tt.bg.SetColorTexture, tt.bg, 0.040, 0.045, 0.060, 0.84) end
        else
            if tt.bg.SetAlpha then pcall(tt.bg.SetAlpha, tt.bg, 1) end
        end
    end

    -- 仅对没有 tt.bg / SetBackdropColor 的私有卡片（如小地图 _friendsTT / _calendarTT）扫描匿名 BACKGROUND 底板，
    -- 绝不扫描 tooltipFrame，避免误触 MaskTexture 或辅助贴图
    local origBg = euiCardOrigBg[tt]
    if not origBg and not tt.bg and not tt.SetBackdropColor and tt.GetRegions then
        local ok, regs = pcall(function() return { tt:GetRegions() } end)
        if ok and type(regs) == "table" then
            for _, reg in ipairs(regs) do
                if reg and not F.Theme.IsFrostRegion(tt, reg)
                    and SafeObjType(reg) == "Texture"
                    and not (reg.IsObjectType and reg:IsObjectType("MaskTexture")) then
                    if SafeDrawLayer(reg) == "BACKGROUND" then
                        origBg = reg
                        euiCardOrigBg[tt] = reg
                        break
                    end
                end
            end
        end
    end
    if origBg then
        if isPretty then
            if origBg.SetAlpha then pcall(origBg.SetAlpha, origBg, 0) end
        elseif isFrost then
            if origBg.SetAlpha then pcall(origBg.SetAlpha, origBg, 1) end
            if origBg.SetColorTexture then pcall(origBg.SetColorTexture, origBg, fr, fg, fb, fa) end
        elseif isGlass then
            -- 统一小地图「公会/好友」与「日历」卡片为轻盈半透明烟熏玻璃（替代 EUI 硬编码的 0.92 实心灰块）
            if origBg.SetAlpha then pcall(origBg.SetAlpha, origBg, 1) end
            if origBg.SetColorTexture then pcall(origBg.SetColorTexture, origBg, 0.045, 0.050, 0.068, 0.66) end
        else
            if origBg.SetAlpha then pcall(origBg.SetAlpha, origBg, 1) end
            if origBg.SetColorTexture then pcall(origBg.SetColorTexture, origBg, 0.067, 0.067, 0.067, 0.92) end
        end
    end

    -- 3) EllesmereUI.MakeBorder 生成的 1px 边框子框体（无鼠标、仅含 4 条 BORDER 纹理）
    local origBrd = euiCardOrigBorder[tt]
    if not origBrd and not tt._brd and tt.GetChildren then
        local ok, kids = pcall(function() return { tt:GetChildren() } end)
        if ok and type(kids) == "table" then
            for _, ch in ipairs(kids) do
                if ch and ch ~= ov and IsSafeFrame(ch)
                    and SafeObjType(ch) == "Frame"
                    and not (ch.IsMouseEnabled and ch:IsMouseEnabled())
                    and ch.GetRegions then
                    local okR, regs = pcall(function() return { ch:GetRegions() } end)
                    if okR and type(regs) == "table" and #regs == 4 then
                        local allBorderTex = true
                        for _, r in ipairs(regs) do
                            if SafeObjType(r) ~= "Texture" then
                                allBorderTex = false
                                break
                            end
                        end
                        if allBorderTex then
                            origBrd = ch
                            euiCardOrigBorder[tt] = ch
                            break
                        end
                    end
                end
            end
        end
    end
    if origBrd then
        local hideOrigBrd = isPretty or useUnifiedBorder
        if origBrd.SetAlpha then
            pcall(origBrd.SetAlpha, origBrd, hideOrigBrd and 0 or 1)
        end
        if not hideOrigBrd and origBrd.GetRegions then
            local okR, regs = pcall(function() return { origBrd:GetRegions() } end)
            if okR and type(regs) == "table" then
                local ba = isFrost and 0.16 or (isGlass and 0.10 or 0.15)
                for _, ln in ipairs(regs) do
                    if ln and ln.SetColorTexture then
                        pcall(ln.SetColorTexture, ln, 1, 1, 1, ba)
                    end
                end
            end
        end
    end

    -- 4) 统一套用与 GameTooltip 完全一致的 EUI 配置边框 + 磨砂光泽与 1px 顶部高光线
    if useUnifiedBorder then
        local bsNS = EUI and EUI._ModuleNS and EUI._ModuleNS.EllesmereUIBlizzardSkin
        local bsFFD = bsNS and bsNS._internals and bsNS._internals.FFD
        local cb = type(bsFFD) == "table" and bsFFD[tt] and bsFFD[tt].configBorder
        if cb and cb.Show then pcall(cb.Show, cb) end
        pcall(applyCfgBrd, tt, "tooltip", 1)
    elseif type(hideCfgBrd) == "function" then
        pcall(hideCfgBrd, tt)
    end
    if isFrost then
        F.Theme.ApplyFrostedGlass(tt, { noTint = true })
    else
        F.Theme.SetFrostedGlassShown(tt, false)
    end
end

-- 暴雪原生提示与 EUI 小部件提示的底色都来自 EllesmereUI.GetTooltipBg()（EUI 每次显示时现取）。
-- 磨砂开启时让它返回加深的冷灰蓝底：不低于「磨砂玻璃底色浓度」，你在 EUI 里调得更深则沿用你的。
-- 只改这一个取色函数，不改 EUI 存档；停用模块或关掉磨砂即交还原函数。
local origGetTooltipBg = nil

local function FrostedTooltipBg()
    if type(origGetTooltipBg) ~= "function" then
        local c = F.Theme.FROST_RGB
        return c[1], c[2], c[3], GetGlassAlpha()
    end
    local r, g, b, a = origGetTooltipBg()
    if not UseFrostedGlass() then return r, g, b, a end
    local want = GetGlassAlpha()
    a = F.PlainNumber(a, want)
    if a < want then a = want end
    local c = F.Theme.FROST_RGB
    return c[1], c[2], c[3], a
end

local function SetTooltipBgOverride(on)
    local E = _G.EllesmereUI
    if type(E) ~= "table" then return end
    if on then
        if not origGetTooltipBg and type(E.GetTooltipBg) == "function" and E.GetTooltipBg ~= FrostedTooltipBg then
            origGetTooltipBg = E.GetTooltipBg
            -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
            E.GetTooltipBg = FrostedTooltipBg
        end
    elseif origGetTooltipBg then
        if E.GetTooltipBg == FrostedTooltipBg then
            -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
            E.GetTooltipBg = origGetTooltipBg
            origGetTooltipBg = nil
        end
        -- 若已有其他插件在 FrostedTooltipBg 外层再次包装，保留 origGetTooltipBg 让停用态安全直通不崩溃
    end
end

-- 暴雪原生文字提示（系统栏、小地图插件按钮 LibDBIconTooltip、设置说明、好友提示等）：
-- 覆盖全部命名辅助提示并挂钩 SharedTooltip_SetBackdropStyle 捕获懒加载提示；
-- EUI 的 _ttInitVisual 因 ipairs 遇到无限服缺失的 WarCampaignTooltip(nil) 会提前中止、漏掉 LibDBIconTooltip 等，
-- 这里在辅助提示显示时主动补调一次 EUI._skinBlizzardTooltipFrame 刷新磨砂底色与边框，彻底统一为图 10 样式。
local FROST_TIPS = {
    "GameTooltip",
    "ItemRefTooltip",
    "ItemRefShoppingTooltip1",
    "ItemRefShoppingTooltip2",
    "ShoppingTooltip1",
    "ShoppingTooltip2",
    "LibDBIconTooltip",
    "SettingsTooltip",
    "FriendsTooltip",
    "GameSmallHeaderTooltip",
    "QuickKeybindTooltip",
    "BattlePetTooltip",
    "FloatingBattlePetTooltip",
    "ReputationParagonTooltip",
    "WarCampaignTooltip",
    "EllesmereUIGroupFinderRioTip",
    "EllesmereUILootRollsTip",
    "DungeonsForeverSpellCompareTip",
}
local frostTipHookedMap = setmetatable({}, { __mode = "k" })
local sharedBackdropHooked = false

local function UseAllPrettyMode()
    return mod._active and mod:GetDB().unifyEUICards ~= false
end

local function ResolveNativeTipAccent(tip)
    local name = tip and tip.GetName and F.PlainString(tip:GetName(), nil)
    local fs = (name and _G[name .. "TextLeft1"]) or (tip and tip.GetLeftLine and tip:GetLeftLine(1))
    if fs and fs.GetTextColor then
        local okC, r, g, b = pcall(fs.GetTextColor, fs)
        r = okC and F.PlainNumber(r, nil) or nil
        g = okC and F.PlainNumber(g, nil) or nil
        b = okC and F.PlainNumber(b, nil) or nil
        if r and g and b then
            -- 若标题行自带鲜明颜色（如绿色/蓝色/紫色/红警/任务金），同步该色给顶边与光晕；纯白/纯灰则用 PrettyTooltip 暖金中性色
            local hi = math_max(r, g, b)
            local lo = math_min(r, g, b)
            if hi - lo > 0.16 and not (r > 0.95 and g > 0.78 and g < 0.86 and b < 0.08) then
                return r, g, b
            end
        end
    end
    return 0.78, 0.66, 0.46
end

local mutedNativeRegs = setmetatable({}, { __mode = "k" })

local function HideNativeTipChrome(tip, hide)
    if not IsSafeFrame(tip) then return end
    if tip.NineSlice and tip.NineSlice.SetAlpha then
        pcall(tip.NineSlice.SetAlpha, tip.NineSlice, hide and 0 or 1)
    end
    local E = _G.EllesmereUI
    local hideCfg = E and E._hideBlizzardConfiguredBorder
    local bsNS = E and E._ModuleNS and E._ModuleNS.EllesmereUIBlizzardSkin
    local bsFFD = bsNS and bsNS._internals and bsNS._internals.FFD
    local bsData = bsFFD and bsFFD[tip]
    if hide then
        if type(hideCfg) == "function" then pcall(hideCfg, tip) end
        if bsData and bsData.round and bsData.round.SetShown then
            pcall(bsData.round.SetShown, bsData.round, false)
        end
        -- 隐藏 EUI 给原生提示挂载的平铺底色层（保留文字），由 PrettyCardOverlay 接管全部底板与边框
        if tip.GetRegions then
            local okR, regs = pcall(function() return { tip:GetRegions() } end)
            if okR and type(regs) == "table" then
                local list = mutedNativeRegs[tip]
                if not list then list = {}; mutedNativeRegs[tip] = list end
                for _, reg in ipairs(regs) do
                    if reg and SafeObjType(reg) == "Texture"
                        and not F.Theme.IsFrostRegion(tip, reg) then
                        local pLayer = SafeDrawLayer(reg)
                        if pLayer == "BACKGROUND" or pLayer == "BORDER" then
                            if list[reg] == nil and reg.GetAlpha then
                                local okA, a = pcall(reg.GetAlpha, reg)
                                list[reg] = okA and F.PlainNumber(a, 1) or 1
                            end
                            pcall(reg.SetAlpha, reg, 0)
                        end
                    end
                end
            end
        end
    else
        local list = mutedNativeRegs[tip]
        if list then
            for reg, origA in _G.pairs(list) do
                if reg and reg.SetAlpha then pcall(reg.SetAlpha, reg, origA) end
            end
            mutedNativeRegs[tip] = nil
        end
        if tip ~= GameTooltip and E and type(E._skinBlizzardTooltipFrame) == "function" then
            pcall(E._skinBlizzardTooltipFrame, tip)
        end
    end
end

local function FrostNativeTip(tip)
    if not IsSafeFrame(tip) or tip.IsEmbedded == true then return end
    if tip == GameTooltip then
        local a = tip.GetAlpha and F.PlainNumber(tip:GetAlpha(), 1) or 1
        if a <= 0.05 then return end
        if type(ptNS) == "table" and type(ptNS.ui) == "table" and type(ptNS.ui.shownPanel) == "function" then
            local okP, shownP = pcall(ptNS.ui.shownPanel, tip)
            if okP and shownP then return end
        end
    end
    local E = _G.EllesmereUI
    if UseAllPrettyMode() then
        F.Theme.SetFrostedGlassShown(tip, false)
        HideNativeTipChrome(tip, true)
        local r, g, b = ResolveNativeTipAccent(tip)
        F.Theme.PaintPrettyCardOverlay(tip, r, g, b, 28)
        PolishCardFontStrings(tip, 0)
    elseif UseFrostedGlass() then
        F.Theme.HidePrettyCardOverlay(tip)
        HideNativeTipChrome(tip, false)
        if tip ~= GameTooltip and E and type(E._skinBlizzardTooltipFrame) == "function" then
            pcall(E._skinBlizzardTooltipFrame, tip)
        end
        F.Theme.ApplyFrostedGlass(tip, { noTint = true })
    else
        F.Theme.HidePrettyCardOverlay(tip)
        HideNativeTipChrome(tip, false)
        F.Theme.SetFrostedGlassShown(tip, false)
        if tip ~= GameTooltip and E and type(E._skinBlizzardTooltipFrame) == "function" then
            pcall(E._skinBlizzardTooltipFrame, tip)
        end
    end
end

local function EnsureFrostTipHook(tip)
    if not IsSafeFrame(tip) or tip.IsEmbedded == true or frostTipHookedMap[tip] then return end
    if not tip.HookScript then return end
    frostTipHookedMap[tip] = true
    tip:HookScript("OnShow", FrostNativeTip)
    tip:HookScript("OnSizeChanged", function(self)
        if UseAllPrettyMode() and self:IsShown() then
            FrostNativeTip(self)
        end
    end)
    if tip.IsShown and tip:IsShown() then
        FrostNativeTip(tip)
    end
end

local function HookNativeTipFrost()
    for _, name in ipairs(FROST_TIPS) do
        local tip = _G[name]
        if tip then EnsureFrostTipHook(tip) end
    end
    local qsf = _G.QuestScrollFrame
    if qsf then
        if qsf.StoryTooltip then EnsureFrostTipHook(qsf.StoryTooltip) end
        if qsf.CampaignTooltip then EnsureFrostTipHook(qsf.CampaignTooltip) end
    end
    if not sharedBackdropHooked and type(_G.SharedTooltip_SetBackdropStyle) == "function" then
        sharedBackdropHooked = true
        _G.hooksecurefunc("SharedTooltip_SetBackdropStyle", function(tip)
            if not mod._active or not IsSafeFrame(tip) or tip.IsEmbedded == true then return end
            EnsureFrostTipHook(tip)
            if tip.IsShown and tip:IsShown() then
                C_Timer.After(0, function()
                    if mod._active and IsSafeFrame(tip) and tip:IsShown() then
                        FrostNativeTip(tip)
                    end
                end)
            end
        end)
    end
end

local function RefreshNativeTipFrost()
    SetTooltipBgOverride(mod._active and (not UseAllPrettyMode()) and UseFrostedGlass())
    HookNativeTipFrost()
    for tip in _G.pairs(frostTipHookedMap) do
        FrostNativeTip(tip)
    end
end

local function ApplyPrettyStyleToEUICard(tt, r, g, b, headerMaxH)
    if not IsSafeFrame(tt) then return end
    if not mod._active then
        F.Theme.HidePrettyCardOverlay(tt)
        MuteEUICardFlatChrome(tt, "restore", nil)
        return
    end
    if mod:GetDB().unifyEUICards == false then
        F.Theme.HidePrettyCardOverlay(tt)
        MuteEUICardFlatChrome(tt, "glass", nil)
        PolishCardFontStrings(tt, 0)
        return
    end
    local ov = F.Theme.PaintPrettyCardOverlay(tt, r, g, b, headerMaxH or 28)
    MuteEUICardFlatChrome(tt, "pretty", ov)
    PolishCardFontStrings(tt, 0)
end

local function AttachEUICardHook(tt, headerMaxH)
    if not IsSafeFrame(tt) then return end
    if not euiCardHooked[tt] then
        euiCardHooked[tt] = true
        tt:HookScript("OnShow", function(self)
            local ar, ag, ab = F.Theme.GetAccent()
            ApplyPrettyStyleToEUICard(self, ar, ag, ab, headerMaxH)
        end)
    end
    if tt:IsShown() then
        local ar, ag, ab = F.Theme.GetAccent()
        ApplyPrettyStyleToEUICard(tt, ar, ag, ab, headerMaxH)
    end
end

local function FindEUIWidgetTooltip()
    if cachedWidgetTT and IsSafeFrame(cachedWidgetTT) then
        return cachedWidgetTT
    end
    local ui = _G.UIParent
    if not (ui and ui.GetChildren) then return nil end
    local okC, children = pcall(function() return { ui:GetChildren() } end)
    if not (okC and type(children) == "table") then return nil end
    for _, f in ipairs(children) do
        if IsSafeFrame(f) and f.bg and f.text and f._brd then
            local okS, strata = pcall(f.GetFrameStrata, f)
            local okSh, shown = pcall(f.IsShown, f)
            if okS and strata == "TOOLTIP" and okSh and shown then
                cachedWidgetTT = f
                return f
            end
        end
    end
    return nil
end

local function IsPanelFamilyAnchor(region)
    local EUI = _G.EllesmereUI
    if not (EUI and region) then return false end
    local mf = EUI._mainFrame
    local pops = EUI._popupFrames
    local node = region
    local guard = 0
    while node and guard < 16 do
        guard = guard + 1
        if not IsSafeFrame(node) then return false end
        if node == mf then return true end
        if type(pops) == "table" then
            for i = 1, #pops do
                if pops[i] and pops[i].popup == node then return true end
            end
        end
        node = node.GetParent and node:GetParent() or nil
    end
    return false
end

local function ResolveWidgetAccent(label, text)
    local ufNS = F.EUI and F.EUI.GetModuleNS("EllesmereUIUnitFrames")
    local pf = ufNS and ufNS._internals and ufNS._internals.frames and ufNS._internals.frames.pet
    local isPetHappy = (pf and pf._petHappy and label == pf._petHappy)
    local plain = F.PlainString(text, nil)
    if isPetHappy or (plain and (plain:find("忠诚度", 1, true) or plain:find("喂养你的宠物", 1, true))) then
        local lv = _G.C_PetInfo and _G.C_PetInfo.GetPetHappiness
            and F.PlainNumber(_G.C_PetInfo.GetPetHappiness(), nil)
        if lv == 3 or (plain and plain:find("^快乐")) then
            return 0.36, 0.86, 0.56
        elseif lv == 2 or (plain and plain:find("^满足")) then
            return 0.95, 0.78, 0.32
        elseif lv == 1 or (plain and plain:find("^不高兴")) then
            return 0.92, 0.34, 0.38
        end
    end
    return F.Theme.GetAccent()
end

local function RefitWidgetTooltipSize(tt, opts)
    if not (tt and tt.text and tt.SetWidth and tt.SetHeight) then return end
    local maxW = 250
    if not (opts and opts.width) then
        -- 缩放后中文字符像素进位可能多出 1~2px，先放宽测出新缩放下的真实单行宽，再加足量留白，杜绝「焦点」被折成两行溢出
        pcall(tt.SetWidth, tt, maxW)
        local okW, rawW = pcall(tt.text.GetStringWidth, tt.text)
        local sw = okW and F.PlainNumber(rawW, nil) or nil
        if sw and sw > 0 then
            pcall(tt.SetWidth, tt, math_min(math_max(math_floor(sw + 22.5), 40), maxW))
        end
    end
    local okH, rawH = pcall(tt.text.GetStringHeight, tt.text)
    local sh = okH and F.PlainNumber(rawH, nil) or nil
    if sh and sh > 0 then
        pcall(tt.SetHeight, tt, math_max(24, math_floor(sh + 16.5)))
    end
end

local function OnEUIWidgetTooltipShown(label, text, opts)
    local tt = FindEUIWidgetTooltip()
    if not tt then return end

    -- 未显式传入 scale（例如「焦点」、宠物快乐度、小地图图标、侧边栏）时同步全局字号缩放，并在缩放后重算宽高防中文折行
    if mod._active and not (opts and opts.scale) then
        local wantScale = GetEUICardCombinedScale()
        if label and IsPanelFamilyAnchor(label) then
            local ps = _G.EllesmereUIDB and F.PlainNumber(_G.EllesmereUIDB.panelScale, 1) or 1
            wantScale = Clamp(wantScale * ps, 0.85, 1.55)
        end
        pcall(tt.SetScale, tt, wantScale)
        RefitWidgetTooltipSize(tt, opts)
        if opts and opts.anchor == "cursor" and _G.GetCursorPosition then
            local eff = F.PlainNumber(tt.GetEffectiveScale and tt:GetEffectiveScale(), 0)
            local cx, cy = _G.GetCursorPosition()
            cx = F.PlainNumber(cx, nil)
            cy = F.PlainNumber(cy, nil)
            if eff > 0 and cx and cy then
                pcall(tt.ClearAllPoints, tt)
                pcall(tt.SetPoint, tt, "BOTTOM", _G.UIParent, "BOTTOMLEFT", cx / eff, cy / eff + 4)
            end
        end
    elseif mod._active then
        RefitWidgetTooltipSize(tt, opts)
    end
    -- 停用后不再改动 EUI 小部件提示的尺寸，只走下方的还原分支

    local r, g, b = ResolveWidgetAccent(label, text)
    ApplyPrettyStyleToEUICard(tt, r, g, b, 26)
end

local function HookEUIWidgetTooltip()
    if euiWidgetHooked then return end
    local EUI = _G.EllesmereUI
    if type(EUI) == "table" and type(EUI.ShowWidgetTooltip) == "function" then
        euiWidgetHooked = true
        _G.hooksecurefunc(EUI, "ShowWidgetTooltip", function(label, text, opts)
            pcall(OnEUIWidgetTooltipShown, label, text, opts)
        end)
    end
end

-- 捕获 EllesmereUIMinimap 私有卡片（公会/好友 _friendsTT、右键菜单 _fttMenu、日历 _calendarTT、宝库 _vaultTT）
local function DiscoverShownMinimapCard(excludeFriends, wantVault)
    local ui = _G.UIParent
    if not (ui and ui.GetChildren) then return nil end
    local okC, children = pcall(function() return { ui:GetChildren() } end)
    if not (okC and type(children) == "table") then return nil end
    for _, f in ipairs(children) do
        if IsSafeFrame(f) and f ~= excludeFriends and f ~= cachedWidgetTT
            and f ~= GameTooltip and f ~= _G.ItemRefTooltip then
            local okS, strata = pcall(f.GetFrameStrata, f)
            local okSh, shown = pcall(f.IsShown, f)
            if okS and strata == "TOOLTIP" and okSh and shown then
                local name = f.GetName and f:GetName()
                if not name then
                    if wantVault then
                        if f._title and f._fadeInAG then return f end
                    else
                        local lvl = F.PlainNumber(f.GetFrameLevel and f:GetFrameLevel(), 0)
                        if lvl == 200 and not f.bg and not f._brd then
                            return f
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function DiscoverShownFTTMenu()
    local ui = _G.UIParent
    if not (ui and ui.GetChildren) then return nil end
    local okC, children = pcall(function() return { ui:GetChildren() } end)
    if not (okC and type(children) == "table") then return nil end
    for _, f in ipairs(children) do
        if IsSafeFrame(f) and f._target ~= nil then
            local okS, strata = pcall(f.GetFrameStrata, f)
            local lvl = F.PlainNumber(f.GetFrameLevel and f:GetFrameLevel(), 0)
            if okS and strata == "TOOLTIP" and lvl == 500 then
                return f
            end
        end
    end
    return nil
end

local function SkinFriendsTTNow(mmEBS)
    local ftt = mmEBS and mmEBS._friendsTT
    if not ftt then return end
    AttachEUICardHook(ftt, 30)

    -- 顺手美化公会/好友行右键弹出的「密语 / 邀请」小菜单（_fttMenu）
    if ftt.GetChildren then
        local okK, kids = pcall(function() return { ftt:GetChildren() } end)
        if okK and type(kids) == "table" then
            for _, rowBtn in ipairs(kids) do
                if rowBtn and SafeObjType(rowBtn) == "Button" and not euiBtnHooked[rowBtn] then
                    euiBtnHooked[rowBtn] = true
                    rowBtn:HookScript("OnClick", function(_, mouseBtn)
                        if mouseBtn == "RightButton" then
                            local menu = DiscoverShownFTTMenu()
                            if menu then AttachEUICardHook(menu, 18) end
                        end
                    end)
                end
            end
        end
    end
end

local function HookEUIMinimapCards()
    local mmNS = F.EUI and F.EUI.GetModuleNS("EllesmereUIMinimap")
    local mmI = mmNS and mmNS._internals
    if not mmI then return end

    local mmEBS = mmI.EBS
    if mmEBS and mmEBS._friendsTT then
        SkinFriendsTTNow(mmEBS)
    end

    local ci = mmI._customIndicators
    if type(ci) == "table" then
        if ci.friends and not euiBtnHooked[ci.friends] then
            euiBtnHooked[ci.friends] = true
            ci.friends:HookScript("OnEnter", function()
                if mmEBS and mmEBS._friendsTT then
                    SkinFriendsTTNow(mmEBS)
                end
            end)
        end
        if ci.calendar and not euiBtnHooked[ci.calendar] then
            euiBtnHooked[ci.calendar] = true
            ci.calendar:HookScript("OnEnter", function()
                if not cachedCalendarTT then
                    cachedCalendarTT = DiscoverShownMinimapCard(mmEBS and mmEBS._friendsTT, false)
                end
                if cachedCalendarTT then
                    AttachEUICardHook(cachedCalendarTT, 28)
                end
            end)
        end
    end

    if not euiMinimapHooksDone then
        euiMinimapHooksDone = true
        if type(mmI.ShowFriendsTooltip) == "function" then
            _G.hooksecurefunc(mmI, "ShowFriendsTooltip", function()
                if mmEBS and mmEBS._friendsTT then
                    SkinFriendsTTNow(mmEBS)
                end
            end)
        end
        if type(mmI.ShowCalendarTooltip) == "function" then
            _G.hooksecurefunc(mmI, "ShowCalendarTooltip", function()
                if not cachedCalendarTT then
                    cachedCalendarTT = DiscoverShownMinimapCard(mmEBS and mmEBS._friendsTT, false)
                end
                if cachedCalendarTT then
                    AttachEUICardHook(cachedCalendarTT, 28)
                end
            end)
        end
        if type(mmI.ShowVaultTooltip) == "function" then
            _G.hooksecurefunc(mmI, "ShowVaultTooltip", function()
                if not cachedVaultTT then
                    cachedVaultTT = DiscoverShownMinimapCard(mmEBS and mmEBS._friendsTT, true)
                end
                if cachedVaultTT then
                    AttachEUICardHook(cachedVaultTT, 24)
                end
            end)
        end
    end
end

----------------------------------------------------------------------
--  2b) 为原版 PrettyTooltip 面板非侵入注入 GPU 9 宫格圆角与同步彩色圆角边框
--      • 绝不改动 PrettyTooltip 文件、文本排版、行宽或金币/图标对齐
--      • 停用开关或关闭模块时彻底卸载遮罩并还原原生 4 条直边
----------------------------------------------------------------------
local roundedPrettyPanels = setmetatable({}, { __mode = "k" })
local prettyPanelList = {}
local prettyRoundHooksInstalled = false
local EUI_ROUND_DIR_TT = (F.StyleTokens and F.StyleTokens.EUI_ROUND_DIR) or "Interface\\AddOns\\EllesmereUI\\media\\rounded\\"
local EUI_AURA_MASK_DIR_TT = (F.StyleTokens and F.StyleTokens.EUI_AURA_MASK_DIR) or (EUI_ROUND_DIR_TT .. "aura-masks\\")

local function SetWholeIconMask(obj, path)
    local ST = F.StyleTokens
    if ST and ST.SetWholeMask then
        ST.SetWholeMask(obj, path)
    elseif obj then
        pcall(obj.SetTexture, obj, path, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    end
end

-- 统一复用 StyleTokens 的安全遮罩队列（含已加载保持、未加载退避等待与 OnShow 唤醒）
local function SyncPrettyIconMask(panel, st, fromSwap)
    if not (panel and st) then return end
    local ST = F.StyleTokens
    if not st.active then
        if panel.icon and st.iconMask then
            if ST and ST.DetachCustomMask then
                ST.DetachCustomMask(panel.icon, st.iconMask)
            elseif panel.icon.RemoveMaskTexture then
                pcall(panel.icon.RemoveMaskTexture, panel.icon, st.iconMask)
            end
            st.iconOnTex = false
        end
        if panel.iconBorder and st.iconBorderMask then
            if ST and ST.DetachCustomMask then
                ST.DetachCustomMask(panel.iconBorder, st.iconBorderMask)
            elseif panel.iconBorder.RemoveMaskTexture then
                pcall(panel.iconBorder.RemoveMaskTexture, panel.iconBorder, st.iconBorderMask)
            end
            st.iconOnBorder = false
        end
        return
    end
    if panel.iconBorder and st.iconBorderMask then
        if ST and ST.AttachCustomMask then
            ST.AttachCustomMask(panel, panel.iconBorder, st.iconBorderMask)
            st.iconOnBorder = true
        elseif panel.iconBorder.AddMaskTexture then
            if pcall(panel.iconBorder.AddMaskTexture, panel.iconBorder, st.iconBorderMask) then
                st.iconOnBorder = true
            end
        end
    end
    if panel.icon and st.iconMask then
        if ST and ST.AttachCustomMask then
            ST.AttachCustomMask(panel, panel.icon, st.iconMask, {
                isIcon = true,
                fromSwap = fromSwap == true,
                keepIfLoaded = true,
            })
            st.iconOnTex = true
        elseif panel.icon.AddMaskTexture then
            if pcall(panel.icon.AddMaskTexture, panel.icon, st.iconMask) then
                st.iconOnTex = true
            end
        end
    end
end

local function WantRoundedPrettyTips()
    if not mod._active then return false end
    local db = mod:GetDB()
    return db.roundedPrettyTips ~= false and (F.PlainNumber(db.roundedRadius, 8) or 8) >= 2
end

local function GetPrettyRoundRadius()
    local db = mod:GetDB()
    return math_floor(Clamp(F.PlainNumber(db.roundedRadius, 8) or 8, 3, 12) + 0.5)
end

local function SetSliceMask(obj, path, r, wrap)
    local ST = F.StyleTokens
    if ST and ST.SetNineSlice then
        ST.SetNineSlice(obj, path, r, wrap)
    end
end

local function MirrorPrettyEdgeColor(panel, st)
    if not (panel and st and st.borderTex and st.topTex) then return end
    local e1 = panel.edges and panel.edges[1]
    local e2 = panel.edges and panel.edges[2]
    local r1, g1, b1 = 0.78, 0.66, 0.46
    local r2, g2, b2 = 0.38, 0.32, 0.24
    if e1 and e1.GetVertexColor then
        local ok, r, g, b = pcall(e1.GetVertexColor, e1)
        if ok and F.PlainNumber(r, nil) then r1, g1, b1 = r, g, b end
    end
    if e2 and e2.GetVertexColor then
        local ok, r, g, b = pcall(e2.GetVertexColor, e2)
        if ok and F.PlainNumber(r, nil) then r2, g2, b2 = r, g, b end
    end
    if not st.borderHasGrad then
        st.borderTex:SetVertexColor(r2 * 0.95 + 0.05, g2 * 0.95 + 0.05, b2 * 0.95 + 0.05, 0.90)
    end
    if not st.topHasGrad then
        st.topTex:SetVertexColor(r1, g1, b1, 0.80)
    end
end

local function AttachPrettyBodyMask(panel, st, tex)
    if not (st and tex and tex.AddMaskTexture) or st.bodyUsers[tex] then return end
    local ST = F.StyleTokens
    if ST and ST.AttachCustomMask then
        ST.AttachCustomMask(panel, tex, st.bodyMask)
        st.bodyUsers[tex] = true
    elseif pcall(tex.AddMaskTexture, tex, st.bodyMask) then
        st.bodyUsers[tex] = true
    end
end

local function DetachPrettyBodyMask(st)
    if not (st and st.bodyMask and st.bodyUsers) then return end
    local ST = F.StyleTokens
    local list = {}
    for tex in _G.pairs(st.bodyUsers) do list[#list + 1] = tex end
    for _, tex in ipairs(list) do
        if ST and ST.DetachCustomMask then
            ST.DetachCustomMask(tex, st.bodyMask)
        elseif tex.RemoveMaskTexture then
            pcall(tex.RemoveMaskTexture, tex, st.bodyMask)
        end
        st.bodyUsers[tex] = nil
    end
end

local function ApplyRoundToPrettyPanel(panel)
    if not (IsSafeFrame(panel) and panel.CreateMaskTexture and panel.background and type(panel.edges) == "table") then
        return
    end
    local ST = F.StyleTokens
    local st = roundedPrettyPanels[panel]
    local want = WantRoundedPrettyTips() and (panel.backdropMode == nil or panel.backdropMode == "flat")
    local hasEUI = (ST and ST.HasEUIRounded and ST.HasEUIRounded()) or (_G.EllesmereUI ~= nil or F.IsAddOnLoaded("EllesmereUI"))

    if not want or not hasEUI then
        if st then
            if ST and ST.CancelBorderHole then ST.CancelBorderHole(panel) end
            DetachPrettyBodyMask(st)
            if st.borderTex then
                if st.bodyMask and st.borderTex.RemoveMaskTexture then
                    pcall(st.borderTex.RemoveMaskTexture, st.borderTex, st.bodyMask)
                end
                if st.holeMask and st.borderTex.RemoveMaskTexture then
                    pcall(st.borderTex.RemoveMaskTexture, st.borderTex, st.holeMask)
                end
                st.holeOnBorder = false
                st.borderTex:Hide()
            end
            st.active = false
            st.radius = 0
            SyncPrettyIconMask(panel, st)
            if st.topTex then st.topTex:Hide() end
            for _, edge in ipairs(panel.edges) do
                if edge and edge.SetAlpha then pcall(edge.SetAlpha, edge, 1) end
            end
        end
        return
    end

    local r = GetPrettyRoundRadius()
    if not st then
        st = {
            bodyMask = panel:CreateMaskTexture(),
            holeMask = panel:CreateMaskTexture(),
            iconMask = panel:CreateMaskTexture(),
            iconBorderMask = panel:CreateMaskTexture(),
            borderTex = panel:CreateTexture(nil, "OVERLAY", nil, 4),
            topTex = panel:CreateTexture(nil, "OVERLAY", nil, 5),
            radius = 0,
            active = false,
            hooked = false,
            bodyUsers = setmetatable({}, { __mode = "k" }), -- 已绑定 bodyMask 的贴图
            holeOnBorder = false,
            iconOnTex = false,
            iconOnBorder = false,
        }
        st.bodyMask:SetAllPoints(panel)
        st.borderTex:SetAllPoints(panel)
        st.borderTex:SetTexture(F.Theme.FLAT_TEX)

        st.topTex:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
        st.topTex:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, 0)
        st.topTex:SetHeight(2)
        st.topTex:SetTexture(F.Theme.FLAT_TEX)

        -- 图标与 1px 品质外框分别使用独立的 64x64 整图圆角遮罩（避免 43px 图标遮罩把 45px 品质边框裁没）
        if panel.icon then
            st.iconMask:SetAllPoints(panel.icon)
            SetWholeIconMask(st.iconMask, EUI_AURA_MASK_DIR_TT .. "round-4.tga")
        end
        if panel.iconBorder then
            st.iconBorderMask:SetAllPoints(panel.iconBorder)
            SetWholeIconMask(st.iconBorderMask, EUI_AURA_MASK_DIR_TT .. "round-4.tga")
        end

        roundedPrettyPanels[panel] = st
        prettyPanelList[#prettyPanelList + 1] = panel
    end

    if st.radius ~= r or not st.active then
        -- 引擎要求：先把遮罩从全部贴图上分离 -> 再改遮罩贴图 -> 最后通过安全队列重新绑定（防止首帧遮罩未加载时变空白或边框变实心色块）
        if ST and ST.CancelBorderHole then ST.CancelBorderHole(panel) end
        DetachPrettyBodyMask(st)
        if st.borderTex.RemoveMaskTexture then
            pcall(st.borderTex.RemoveMaskTexture, st.borderTex, st.bodyMask)
            pcall(st.borderTex.RemoveMaskTexture, st.borderTex, st.holeMask)
        end
        st.holeOnBorder = false
        st.radius = r
        st.active = true
        local maskPath = EUI_ROUND_DIR_TT .. "rounded-" .. r .. ".tga"
        local holePath = EUI_ROUND_DIR_TT .. "rounded-inv-" .. math_max(1, r - 1) .. ".tga"
        SetSliceMask(st.bodyMask, maskPath, r, "CLAMPTOBLACKADDITIVE")
        SetSliceMask(st.holeMask, holePath, math_max(1, r - 1), "CLAMPTOWHITE")
        st.holeMask:ClearAllPoints()
        st.holeMask:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, -1)
        st.holeMask:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -1, 1)
        if ST and ST.AttachBorderHole then
            ST.AttachBorderHole(panel, st.borderTex, st.holeMask, st.bodyMask, panel, function()
                st.holeOnBorder = true
            end)
        else
            pcall(st.borderTex.AddMaskTexture, st.borderTex, st.bodyMask)
            if pcall(st.borderTex.AddMaskTexture, st.borderTex, st.holeMask) then
                st.holeOnBorder = true
                st.borderTex:Show()
            end
        end
    end
    SyncPrettyIconMask(panel, st, false)
    -- 每次都补绑：PrettyTooltip 之后才懒创建的分段底色（shades）也要圆角，已绑定的会跳过
    AttachPrettyBodyMask(panel, st, st.topTex)
    AttachPrettyBodyMask(panel, st, panel.background)
    AttachPrettyBodyMask(panel, st, panel.header)
    for _, sh in ipairs(panel.shades or {}) do
        AttachPrettyBodyMask(panel, st, sh)
    end

    for _, edge in ipairs(panel.edges) do
        if edge and edge.SetAlpha then pcall(edge.SetAlpha, edge, 0) end
    end
    if st.holeOnBorder then st.borderTex:Show() end
    st.topTex:Show()
    MirrorPrettyEdgeColor(panel, st)

    if not st.hooked then
        st.hooked = true
        if panel.HookScript then
            panel:HookScript("OnShow", function(self)
                ApplyRoundToPrettyPanel(self)
            end)
        end
        for idx, edge in ipairs(panel.edges) do
            if edge then
                local eIdx = idx
                if edge.SetVertexColor then
                    _G.hooksecurefunc(edge, "SetVertexColor", function(self)
                        if st.active then
                            if self.SetAlpha then pcall(self.SetAlpha, self, 0) end
                            if eIdx == 1 or eIdx == 2 then
                                if eIdx == 1 then st.topHasGrad = false end
                                if eIdx == 2 then st.borderHasGrad = false end
                                MirrorPrettyEdgeColor(panel, st)
                            end
                        end
                    end)
                end
                if edge.SetGradient then
                    _G.hooksecurefunc(edge, "SetGradient", function(self, orient, minC, maxC)
                        if st.active then
                            if self.SetAlpha then pcall(self.SetAlpha, self, 0) end
                            if eIdx == 1 and st.topTex and st.topTex.SetGradient and minC and maxC then
                                st.topHasGrad = true
                                pcall(st.topTex.SetGradient, st.topTex, orient or "HORIZONTAL", minC, maxC)
                            elseif eIdx == 2 and st.borderTex and st.borderTex.SetGradient and minC and maxC then
                                st.borderHasGrad = true
                                pcall(st.borderTex.SetGradient, st.borderTex, orient or "HORIZONTAL", minC, maxC)
                            end
                        end
                    end)
                end
                if edge.SetShown then
                    _G.hooksecurefunc(edge, "SetShown", function(self, shown)
                        if st.active and shown and self.SetAlpha then
                            pcall(self.SetAlpha, self, 0)
                        end
                    end)
                end
            end
        end
    end
end

local function GetFrameChildrenRaw(frame)
    return { frame:GetChildren() }
end

local lastPrettyScanChildCount = -1
local prettyPanelsDirectMode = false

local function ScanAndRoundPrettyPanels(forceScan)
    if not HasPrettyTooltip() then return end
    -- 优先直读内嵌 PrettyTooltip 的面板弱表（O(面板数)，零 UIParent:GetChildren() 扫描与闭包分配）
    local panels = type(ptNS) == "table" and type(ptNS.ui) == "table" and ptNS.ui.panels
    if type(panels) == "table" then
        prettyPanelsDirectMode = true
        for _, p in pairs(panels) do
            if IsSafeFrame(p) and p.halo and p.background and p.header
                and type(p.edges) == "table" and #p.edges == 4
                and type(p.shades) == "table" and type(p.pool) == "table" then
                if forceScan or not roundedPrettyPanels[p] then
                    ApplyRoundToPrettyPanel(p)
                end
            end
        end
        return
    end
    -- 兼容独立版 PrettyTooltip：仅当 UIParent 子框体数变化或强制刷新时扫描，绝不在每次划过地图图钉时全树遍历
    local ui = _G.UIParent
    if not (ui and ui.GetChildren) then return end
    local numChildren = ui.GetNumChildren and F.PlainNumber(ui:GetNumChildren(), -1) or -1
    if not forceScan and numChildren >= 0 and numChildren == lastPrettyScanChildCount and #prettyPanelList > 0 then
        return
    end
    lastPrettyScanChildCount = numChildren
    local okC, hosts = pcall(GetFrameChildrenRaw, ui)
    if not (okC and type(hosts) == "table") then return end
    for i = 1, #hosts do
        local host = hosts[i]
        if IsSafeFrame(host) and not (host.GetName and host:GetName()) and host.GetChildren then
            local okK, kids = pcall(GetFrameChildrenRaw, host)
            if okK and type(kids) == "table" then
                for j = 1, #kids do
                    local p = kids[j]
                    if IsSafeFrame(p) and p.halo and p.background and p.header
                        and type(p.edges) == "table" and #p.edges == 4
                        and type(p.shades) == "table" and type(p.pool) == "table" then
                        ApplyRoundToPrettyPanel(p)
                    end
                end
            end
        end
    end
end

local function RefreshAllPrettyPanels()
    ScanAndRoundPrettyPanels(true)
    for _, p in ipairs(prettyPanelList) do
        ApplyRoundToPrettyPanel(p)
    end
end

local function HookPrettyPanelRounder()
    if prettyRoundHooksInstalled or not HasPrettyTooltip() then return end
    prettyRoundHooksInstalled = true
    local triggerScan = F.Debounce(0.02, function() ScanAndRoundPrettyPanels(false) end)
    for _, name in ipairs(TARGET_TIPS) do
        local tip = _G[name]
        if IsSafeFrame(tip) and tip.HookScript then
            tip:HookScript("OnShow", function()
                if not mod._active then return end
                if prettyPanelsDirectMode then
                    ScanAndRoundPrettyPanels(false)
                else
                    triggerScan()
                end
            end)
        end
    end
end

local function RefreshAllEUICards()
    SyncPrettyTooltipSettings()
    SyncBlizzTooltipFontObjects()
    local EUI = _G.EllesmereUI
    local mmNS = EUI and EUI._ModuleNS and EUI._ModuleNS.EllesmereUIMinimap
    local mmEBS = mmNS and mmNS._internals and mmNS._internals.EBS
    local ar, ag, ab = F.Theme.GetAccent()
    if mmEBS and mmEBS._friendsTT then
        ApplyPrettyStyleToEUICard(mmEBS._friendsTT, ar, ag, ab, 30)
    end
    if cachedCalendarTT then
        ApplyPrettyStyleToEUICard(cachedCalendarTT, ar, ag, ab, 28)
    end
    if cachedVaultTT then
        ApplyPrettyStyleToEUICard(cachedVaultTT, ar, ag, ab, 24)
    end
    if cachedWidgetTT and cachedWidgetTT:IsShown() then
        ApplyPrettyStyleToEUICard(cachedWidgetTT, ar, ag, ab, 26)
    end
end

----------------------------------------------------------------------
--  3) 回退皮肤（仅当未启用 PrettyTooltip 时生效，绝不与 PrettyTooltip 冲突）
----------------------------------------------------------------------
local function IsSafeTooltip(tip)
    if not IsSafeFrame(tip) then return false end
    local okName, name = pcall(tip.GetName, tip)
    if not okName or type(name) ~= "string" or not ALLOWED_TIPS[name] then
        return false
    end
    local okW, w = pcall(tip.GetWidth, tip)
    if not okW or F.IsSecret(w) then return false end
    local okL = pcall(tip.GetFrameLevel, tip)
    if not okL then return false end
    return true
end

local function SuppressEUITooltipConflict(suppress)
    if HasPrettyTooltip() then return end
    local euiDB = _G.EllesmereUIDB
    if type(euiDB) ~= "table" then return end
    if suppress then
        if euiDB.customTooltips ~= false then
            savedEUICustomTooltips = (euiDB.customTooltips == nil) and "nil" or euiDB.customTooltips
            euiDB.customTooltips = false
        end
    elseif savedEUICustomTooltips ~= nil then
        if savedEUICustomTooltips == "nil" then
            euiDB.customTooltips = nil
        else
            euiDB.customTooltips = savedEUICustomTooltips
        end
        savedEUICustomTooltips = nil
    end
end

local function GetUnitColor(unit)
    if not unit then
        return F.Theme.GetAccent()
    end
    local okP, isPlayer = pcall(_G.UnitIsPlayer, unit)
    if okP and not F.IsSecret(isPlayer) and isPlayer then
        local okC, _, classToken = pcall(_G.UnitClass, unit)
        if okC and not F.IsSecret(classToken) and classToken then
            local c = _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[classToken]
            if c then return c.r, c.g, c.b end
        end
    end
    if _G.UnitReaction then
        local okR, reaction = pcall(_G.UnitReaction, unit, "player")
        reaction = okR and F.PlainNumber(reaction, nil) or nil
        if reaction then
            if reaction <= 3 then
                return 0.92, 0.34, 0.38
            elseif reaction == 4 then
                return 0.94, 0.78, 0.32
            else
                return 0.38, 0.85, 0.56
            end
        end
    end
    return F.Theme.GetAccent()
end

local function ResolveTooltipInfo(tip)
    if tip.GetUnit then
        local okU, _, unit = pcall(tip.GetUnit, tip)
        if okU and not F.IsSecret(unit) and unit then
            local r, g, b = GetUnitColor(unit)
            return r, g, b, nil
        end
    end
    if tip.GetItem then
        local okI, _, link = pcall(tip.GetItem, tip)
        if okI and type(link) == "string" and not F.IsSecret(link) then
            local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
            local quality, icon
            if getInfo then
                local okQ, _, _, q, _, _, _, _, _, _, ic = pcall(getInfo, link)
                if okQ then
                    quality = F.PlainNumber(q, nil)
                    icon = ic
                end
            end
            if not icon then
                local getIcon = (_G.C_Item and _G.C_Item.GetItemIconByID) or _G.GetItemIcon
                if getIcon then
                    local okIc, ic = pcall(getIcon, link)
                    if okIc then icon = ic end
                end
            end
            local getQualColor = (_G.C_Item and _G.C_Item.GetItemQualityColor) or _G.GetItemQualityColor
            if quality and getQualColor then
                local qr, qg, qb = getQualColor(quality)
                if qr and qg and qb then
                    return qr, qg, qb, icon
                end
            end
            local ar, ag, ab = F.Theme.GetAccent()
            return ar, ag, ab, icon
        end
    end
    local ar, ag, ab = F.Theme.GetAccent()
    return ar, ag, ab, nil
end

local function EnsureFallbackIconPlate(tip)
    local holder = tipSkins[tip]
    if holder then return holder end
    holder = CreateFrame("Frame", nil, tip)
    holder:SetPoint("TOPLEFT", tip, "TOPLEFT", 1, -1)
    holder:SetPoint("BOTTOMRIGHT", tip, "BOTTOMRIGHT", -1, 1)
    holder:EnableMouse(false)

    local iconPlate = CreateFrame("Frame", nil, holder)
    iconPlate:SetSize(36, 36)
    iconPlate:SetPoint("TOPRIGHT", holder, "TOPLEFT", -4, 1)
    iconPlate:EnableMouse(false)
    F.Theme.StylePanel(iconPlate, 0.96, 0.90)
    local ic = iconPlate:CreateTexture(nil, "ARTWORK")
    ic:SetPoint("TOPLEFT", iconPlate, "TOPLEFT", 2, -2)
    ic:SetPoint("BOTTOMRIGHT", iconPlate, "BOTTOMRIGHT", -2, 2)
    ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    iconPlate._icon = ic
    iconPlate:Hide()
    holder._iconPlate = iconPlate

    tipSkins[tip] = holder
    return holder
end

local function StyleHealthBar(r, g, b)
    local sb = _G.GameTooltipStatusBar
    if not sb or not IsSafeFrame(sb) then return end
    local db = mod:GetDB()
    if db.hideHealthBar then
        sb:Hide()
        return
    end
    if db.slimHealthBar ~= false then
        sb:SetHeight(3)
        sb:ClearAllPoints()
        sb:SetPoint("TOPLEFT", GameTooltip, "BOTTOMLEFT", 2, -3)
        sb:SetPoint("TOPRIGHT", GameTooltip, "BOTTOMRIGHT", -2, -3)
        sb:SetStatusBarTexture(F.Theme.GetBarTexture())
        sb:SetStatusBarColor(r, g, b, 0.95)
    end
end

local fallbackMaskCache = setmetatable({}, { __mode = "k" })
local FALLBACK_CARD_OPTS = { alpha = 0.80 }

local function EnsureFallbackRoundMask(tip)
    if not (tip and tip.GetRegions) then return end
    local ST = F.StyleTokens
    if not (ST and ST.MaskTexture) then return end
    local want = WantRoundedPrettyTips()
    if not want then
        fallbackMaskCache[tip] = nil
        ST.ClearRoundedMask(tip)
        return
    end
    local radius = GetPrettyRoundRadius()
    local numRegs = tip.GetNumRegions and F.PlainNumber(tip:GetNumRegions(), -1) or -1
    local cached = fallbackMaskCache[tip]
    if cached and cached.radius == radius and numRegs >= 0 and cached.numRegs == numRegs then
        return
    end
    for _, reg in ipairs({ tip:GetRegions() }) do
        if reg and not F.IsForbiddenFrame(reg) and reg.GetObjectType then
            local okOT, ot = pcall(reg.GetObjectType, reg)
            if okOT and (not F.IsSecret(ot)) and ot == "Texture" then
                local okL, rawL = false, nil
                if reg.GetDrawLayer then
                    okL, rawL = pcall(reg.GetDrawLayer, reg)
                end
                local layer = okL and F.PlainString(rawL, nil) or nil
                if layer == "BACKGROUND" or layer == "BORDER" then
                    ST.MaskTexture(tip, reg, radius)
                end
            end
        end
    end
    if not cached then
        cached = {}
        fallbackMaskCache[tip] = cached
    end
    cached.radius = radius
    cached.numRegs = numRegs
end

local function PaintFallbackTooltip(tip, forceR, forceG, forceB, forceFallback)
    if HasPrettyTooltip() and not forceFallback then return end
    if not (mod._active and IsSafeTooltip(tip)) then return end
    local db = mod:GetDB()

    if tip.NineSlice and tip.NineSlice.SetAlpha then
        pcall(tip.NineSlice.SetAlpha, tip.NineSlice, 0)
    end
    -- 隐藏原生/EUI 实体纯黑底图并裁切圆角背景纹理，确保回退提示框同样保持半透明暗玻璃质感
    EnsureFallbackRoundMask(tip)
    if tip == GameTooltip and tip.SetScale then
        pcall(tip.SetScale, tip, GetCardScale())
    end

    local r, g, b, itemIcon = ResolveTooltipInfo(tip)
    if forceR and forceG and forceB then
        r, g, b = forceR, forceG, forceB
    end
    FALLBACK_CARD_OPTS.alpha = math_max(0.50, math_min(0.92, F.PlainNumber(db.glassOpacity, 0.80) or 0.80))
    F.Theme.PaintPrettyCardOverlay(tip, r, g, b, 34, FALLBACK_CARD_OPTS)

    local holder = EnsureFallbackIconPlate(tip)
    local plate = holder._iconPlate
    if plate then
        if db.showItemIcon ~= false and itemIcon and tip ~= _G.EmbeddedItemTooltip then
            plate._icon:SetTexture(itemIcon)
            if plate._fuiBorders then
                for _, ln in ipairs(plate._fuiBorders) do
                    ln:SetColorTexture(r * 0.65 + 0.14, g * 0.65 + 0.14, b * 0.65 + 0.16, 0.92)
                end
            end
            plate:Show()
        else
            plate:Hide()
        end
    end
    holder:Show()

    if tip == GameTooltip and not HasPrettyTooltip() then
        StyleHealthBar(r, g, b)
    end
end

local function EnhanceFallbackUnitTooltip(tip)
    if HasPrettyTooltip() then return end
    if not (mod._active and tip == GameTooltip and IsSafeTooltip(tip)) then return end
    local okU, _, unit = pcall(tip.GetUnit, tip)
    if not (okU and not F.IsSecret(unit) and unit) then return end

    local r, g, b = GetUnitColor(unit)
    local titleFS = _G.GameTooltipTextLeft1
    if titleFS and titleFS.SetTextColor then
        pcall(titleFS.SetTextColor, titleFS, r, g, b)
    end

    if mod:GetDB().showTargetOfTarget ~= false then
        local targetUnit = unit .. "target"
        local okE, exists = pcall(_G.UnitExists, targetUnit)
        if okE and not F.IsSecret(exists) and exists then
            local okS, isSelf = pcall(_G.UnitIsUnit, targetUnit, "player")
            if okS and not F.IsSecret(isSelf) and isSelf then
                tip:AddDoubleLine("目标", ">> 你 <<", 0.62, 0.65, 0.70, 0.95, 0.34, 0.38)
            else
                local tName = F.PlainString(_G.UnitName and _G.UnitName(targetUnit), nil)
                if tName and tName ~= "" then
                    local tr, tg, tb = GetUnitColor(targetUnit)
                    tip:AddDoubleLine("目标", tName, 0.62, 0.65, 0.70, tr, tg, tb)
                end
            end
        end
    end
    PaintFallbackTooltip(tip, r, g, b)
end

local function EnhanceFallbackItemTooltip(tip)
    if HasPrettyTooltip() then return end
    if not (mod._active and IsSafeTooltip(tip)) then return end
    if mod:GetDB().showItemLevel ~= false and tip.GetItem then
        local okI, _, link = pcall(tip.GetItem, tip)
        if okI and type(link) == "string" and not F.IsSecret(link) then
            local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
            local getILvl = (_G.C_Item and _G.C_Item.GetDetailedItemLevelInfo) or _G.GetDetailedItemLevelInfo
            if getInfo then
                local okE, _, _, _, baseILvl, _, _, _, _, equipLoc = pcall(getInfo, link)
                if okE and equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" then
                    local ilvl = F.PlainNumber(baseILvl, nil)
                    if getILvl then
                        local okLvl, detLvl = pcall(getILvl, link)
                        if okLvl then ilvl = F.PlainNumber(detLvl, ilvl) end
                    end
                    if ilvl and ilvl > 0 then
                        local prefix = tip.GetName and tip:GetName()
                        local exists = false
                        if prefix then
                            local nLines = F.PlainNumber(tip:NumLines(), 0)
                            for i = 2, math_min(nLines, 30) do
                                local fs = _G[prefix .. "TextLeft" .. i]
                                local t = fs and F.PlainString(fs:GetText(), nil)
                                if t and (t:find("物品等级", 1, true) or t:find("Item Level", 1, true)) then
                                    exists = true
                                    break
                                end
                            end
                        end
                        if not exists then
                            local ar, ag, ab = F.Theme.GetAccent()
                            tip:AddDoubleLine("物品等级", string_format("%d", ilvl), 0.62, 0.65, 0.70, ar, ag, ab)
                        end
                    end
                end
            end
        end
    end
    PaintFallbackTooltip(tip)
end

local function SetupTooltipHooks()
    if fallbackHooked then return end
    fallbackHooked = true

    -- 锚点交还 EUI：跟随鼠标由 EllesmereUI 的 tooltipAnchorCursor 统一控制，kkowoUI 不再二次 SetOwner
    -- （旧实现每次悬浮在 EUI 之后重复 SetOwner，既多余又把 EUI 的固定锚点强行改成跟随光标）。

    if HasPrettyTooltip() then
        -- PrettyTooltip 接管主提示，仅保留可选的战斗中隐藏钩子，绝不干扰其面板绘制与锚点
        if GameTooltip and GameTooltip.HookScript then
            GameTooltip:HookScript("OnShow", function(self)
                if not mod._active then return end
                if mod:GetDB().hideInCombat and InCombatLockdown and InCombatLockdown() then
                    self:Hide()
                    return
                end
                -- PrettyTooltip 已把原生 GameTooltip 隐藏（alpha == 0）或已接管显示独立面板时跳过回退重绘，
                -- 仅对未被 PrettyTooltip 接管的原生入口（如 EUI 姓名板光环私有提示）套黑曜石卡片。
                local a = self.GetAlpha and F.PlainNumber(self:GetAlpha(), 1) or 1
                if a <= 0.05 then return end
                if type(ptNS) == "table" and type(ptNS.ui) == "table" and type(ptNS.ui.shownPanel) == "function" then
                    local okP, shownP = pcall(ptNS.ui.shownPanel, self)
                    if okP and shownP then return end
                end
                PaintFallbackTooltip(self, nil, nil, nil, true)
            end)
        end
        return
    end

    for _, name in ipairs(TARGET_TIPS) do
        local tip = _G[name]
        if tip and tip.HookScript then
            tip:HookScript("OnShow", function(self)
                if not mod._active or HasPrettyTooltip() then return end
                if self == GameTooltip and mod:GetDB().hideInCombat and _G.InCombatLockdown and _G.InCombatLockdown() then
                    self:Hide()
                    return
                end
                PaintFallbackTooltip(self)
            end)
            tip:HookScript("OnTooltipCleared", function(self)
                local holder = tipSkins[self]
                if holder and holder._iconPlate then
                    holder._iconPlate:Hide()
                end
            end)
        end
    end

    if _G.GameTooltipStatusBar and _G.GameTooltipStatusBar.HookScript then
        _G.GameTooltipStatusBar:HookScript("OnShow", function(self)
            if mod._active and not HasPrettyTooltip() and mod:GetDB().hideHealthBar then
                self:Hide()
            end
        end)
    end

    if _G.TooltipDataProcessor and _G.TooltipDataProcessor.AddTooltipPostCall and _G.Enum and _G.Enum.TooltipDataType then
        local DT = _G.Enum.TooltipDataType
        if DT.Unit then
            pcall(_G.TooltipDataProcessor.AddTooltipPostCall, DT.Unit, EnhanceFallbackUnitTooltip)
        end
        if DT.Item then
            pcall(_G.TooltipDataProcessor.AddTooltipPostCall, DT.Item, EnhanceFallbackItemTooltip)
        end
    end
end

----------------------------------------------------------------------
--  模块生命周期与设置面板
----------------------------------------------------------------------
local HookScalesTooltipPolish
do
    local hookedScalesTips = setmetatable({}, { __mode = "k" })
    local scalesGapIdx = setmetatable({}, { __mode = "k" })

    local function GetTipLineFS(tip, idx, isRight)
        if isRight then
            if tip.GetRightLine then
                local ok, fs = pcall(tip.GetRightLine, tip, idx)
                if ok and fs then return fs end
            end
            local nm = tip.GetName and F.PlainString(tip:GetName(), nil)
            return nm and _G[nm .. "TextRight" .. idx] or nil
        else
            if tip.GetLeftLine then
                local ok, fs = pcall(tip.GetLeftLine, tip, idx)
                if ok and fs then return fs end
            end
            local nm = tip.GetName and F.PlainString(tip:GetName(), nil)
            return nm and _G[nm .. "TextLeft" .. idx] or nil
        end
    end

    local function CleanScalesText(s)
        if type(s) ~= "string" then return s end
        -- Logo 保持 11px（不撑高行升部，左右文字严格齐平），yOffset=0 与 Scales/↓/降级垂直居中；箭头保持 10:10:0:-1
        local out = s:gsub("|TInterface\\AddOns\\(Scales[^\\]*)\\Media\\Logo:%d+|t",
            "|TInterface\\AddOns\\%1\\Media\\Logo:11:11:0:0|t")
        out = out:gsub("|TInterface\\AddOns\\(Scales[^\\]*)\\Media\\(Arrow%a+):%d+|t",
            "|TInterface\\AddOns\\%1\\Media\\%2:10:10:0:-1|t")
        out = out:gsub("|T([^|:]+):14|t", "|T%1:11:11:0:0|t")
        out = out:gsub("Scales|r  +", "Scales|r ")
        if out:sub(1, 3) == "   " then
            out = "  " .. out:sub(4)
        end
        return out
    end

    local function IsBlankLine(tip, idx)
        if idx < 1 then return false end
        local lfs = GetTipLineFS(tip, idx, false)
        local rfs = GetTipLineFS(tip, idx, true)
        local lt = lfs and lfs.GetText and F.PlainString(lfs:GetText(), "") or ""
        local rt = rfs and rfs.GetText and F.PlainString(rfs:GetText(), "") or ""
        return (lt:match("^%s*$") ~= nil) and (rt:match("^%s*$") ~= nil)
    end

    local function CopyLine(tip, srcIdx, dstIdx, newLeft, newRight)
        local sL, dL = GetTipLineFS(tip, srcIdx, false), GetTipLineFS(tip, dstIdx, false)
        local sR, dR = GetTipLineFS(tip, srcIdx, true), GetTipLineFS(tip, dstIdx, true)
        if dL and dL.SetText then
            pcall(dL.SetText, dL, newLeft or "")
            if sL and sL.GetTextColor and dL.SetTextColor then
                local okC, r, g, b, a = pcall(sL.GetTextColor, sL)
                if okC and r then pcall(dL.SetTextColor, dL, r, g, b, a or 1) end
            end
        end
        if dR and dR.SetText then
            pcall(dR.SetText, dR, newRight or "")
            if sR and sR.GetTextColor and dR.SetTextColor then
                local okC, r, g, b, a = pcall(sR.GetTextColor, sR)
                if okC and r then pcall(dR.SetTextColor, dR, r, g, b, a or 1) end
            end
            if newRight and newRight ~= "" and dR.Show then pcall(dR.Show, dR) end
        end
        -- 腾空的那一行清字并隐藏：只清字的话空行只是被挪到了 Scales 最后一行之后，仍然隔一行
        -- （ClearLines 时暴雪会统一重置各行，下一次提示照常使用）
        if sL and sL.SetText then pcall(sL.SetText, sL, "") end
        if sR and sR.SetText then pcall(sR.SetText, sR, "") end
        if sL and sL.Hide then pcall(sL.Hide, sL) end
        if sR and sR.Hide then pcall(sR.Hide, sR) end
    end

    -- Scales 的右值（如「+18233.3% 对比已装备」）比普通数值长得多，AddDoubleLine 之后
    -- 再改写文字不会触发 Blizzard/EUI 重新测量行宽，右列会越过面板右缘压到旁边对比框。
    -- 这里只修排版：先去掉 Scales 自带的冗余「对比已装备」后缀（数值原样保留），
    -- 再把右值重新右对齐到面板右缘；极端长值才适度加宽面板，绝不改数值。
    local function FitScalesValue(tip, idx)
        local lfs = GetTipLineFS(tip, idx, false)
        local rfs = GetTipLineFS(tip, idx, true)
        if not (rfs and rfs.GetStringWidth and rfs.GetText) then return end
        local okTW, tw = pcall(tip.GetWidth, tip)
        tw = okTW and F.PlainNumber(tw, 0) or 0
        local okRW, rw = pcall(rfs.GetStringWidth, rfs)
        rw = okRW and F.PlainNumber(rw, 0) or 0
        if rw <= 0 then return end
        local lw = 0
        if lfs and lfs.GetStringWidth then
            local okLW, n = pcall(lfs.GetStringWidth, lfs)
            lw = okLW and F.PlainNumber(n, 0) or 0
        end
        local pad = 14
        if tw > 0 and lw + rw + pad * 2 > tw then
            local okT, txt = pcall(rfs.GetText, rfs)
            if okT and type(txt) == "string" then
                local shorter = txt:gsub("对比已装备", ""):gsub("%s*[Vv][Ss]%.?%s*[Ee]quipped%s*", "")
                if shorter ~= txt then
                    pcall(rfs.SetText, rfs, shorter)
                    local okRW2, rw2 = pcall(rfs.GetStringWidth, rfs)
                    rw = okRW2 and F.PlainNumber(rw2, rw) or rw
                end
            end
        end
        if lfs and lfs.GetTop and rfs.ClearAllPoints and rfs.SetPoint then
            -- 12.1：GetTop 在受污染提示里会返回机密数值，直接相减会抛
            -- 「attempt to perform arithmetic on a secret number」并被 BugSack 记为插件报错。
            -- 机密时退回「相对左列同行 + 面板宽度」的纯相对锚定，绝不参与机密数值运算。
            local okTop, top = pcall(lfs.GetTop, lfs)
            local okTT, ttop = pcall(tip.GetTop, tip)
            top = okTop and F.PlainNumber(top, nil) or nil
            ttop = okTT and F.PlainNumber(ttop, nil) or nil
            if top and ttop then
                pcall(rfs.ClearAllPoints, rfs)
                pcall(rfs.SetPoint, rfs, "TOPRIGHT", tip, "TOPRIGHT", -pad, top - ttop)
                if rfs.SetJustifyH then pcall(rfs.SetJustifyH, rfs, "RIGHT") end
            elseif tw > 0 then
                pcall(rfs.ClearAllPoints, rfs)
                pcall(rfs.SetPoint, rfs, "TOPRIGHT", lfs, "TOPRIGHT", tw - pad * 2 - lw, 0)
                if rfs.SetJustifyH then pcall(rfs.SetJustifyH, rfs, "RIGHT") end
            end
        end
        if tw > 0 and lw + rw + pad * 2 + 8 > tw and tip.SetWidth then
            pcall(tip.SetWidth, tip, math_min(lw + rw + pad * 2 + 8, 640))
        end
    end

    local function HandleScalesRow(tip, leftArg, rightArg)        if not mod._active or not IsSafeFrame(tip) then return end
        local left = F.PlainString(leftArg, nil)
        if not left then return end
        local isScalesHeader = (left:find("Interface\\AddOns\\Scales\\Media\\", 1, true) ~= nil)
            or (left:find("Interface\\AddOns\\Scales-kkowo\\Media\\", 1, true) ~= nil)
            or (left:find("Interface\\AddOns\\Scales_kkowo\\Media\\", 1, true) ~= nil)
        local gap = scalesGapIdx[tip]
        local n = tip.NumLines and F.PlainNumber(tip:NumLines(), 0) or 0
        if n <= 0 then return end

        local isScalesFollow = (gap ~= nil) and (n == gap + 1) and (left:sub(1, 3) == "   " or isScalesHeader)
        if not (isScalesHeader or isScalesFollow) then
            if gap ~= nil then scalesGapIdx[tip] = nil end
            return
        end

        local lfs = GetTipLineFS(tip, n, false)
        local rfs = GetTipLineFS(tip, n, true)
        local curL = (lfs and lfs.GetText and F.PlainString(lfs:GetText(), left)) or left
        local curR = (rfs and rfs.GetText and F.PlainString(rfs:GetText(), "")) or F.PlainString(rightArg, "")
        local fixedL = CleanScalesText(curL)
        local fixedR = CleanScalesText(curR)

        if isScalesHeader and n >= 2 and IsBlankLine(tip, n - 1) then
            -- 吞掉 Scales 自己插在前面的空行（AddLine(" ")），消除「隔行」空洞
            CopyLine(tip, n, n - 1, fixedL, fixedR)
            scalesGapIdx[tip] = n
            FitScalesValue(tip, n - 1)
        elseif isScalesFollow and gap then
            CopyLine(tip, n, gap, fixedL, fixedR)
            scalesGapIdx[tip] = n
            FitScalesValue(tip, gap)
        else
            if lfs and lfs.SetText and fixedL ~= curL then pcall(lfs.SetText, lfs, fixedL) end
            if rfs and rfs.SetText and fixedR ~= curR then pcall(rfs.SetText, rfs, fixedR) end
            FitScalesValue(tip, n)
        end
    end

    HookScalesTooltipPolish = function()
        for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
            local tip = _G[name]
            if IsSafeFrame(tip) and not hookedScalesTips[tip] then
                hookedScalesTips[tip] = true
                if type(tip.AddDoubleLine) == "function" then
                    _G.hooksecurefunc(tip, "AddDoubleLine", function(self, l, r)
                        HandleScalesRow(self, l, r)
                    end)
                end
                if type(tip.AddLine) == "function" then
                    _G.hooksecurefunc(tip, "AddLine", function(self, l)
                        HandleScalesRow(self, l, nil)
                    end)
                end
                if tip.HookScript then
                    if tip.HasScript and tip:HasScript("OnTooltipCleared") then
                        tip:HookScript("OnTooltipCleared", function(self) scalesGapIdx[self] = nil end)
                    end
                    tip:HookScript("OnHide", function(self) scalesGapIdx[self] = nil end)
                end
            end
        end
    end
end

local function ApplyHideInCombatPreference()
    local db = mod:GetDB()
    local on = db.hideInCombat == true
    if type(ptNS) == "table" and type(ptNS.ui) == "table" then
        ptNS.ui.hideInCombat = on
        if on and _G.InCombatLockdown and _G.InCombatLockdown() then
            for _, panel in pairs(ptNS.ui.panels or {}) do
                if panel and panel.Hide then pcall(panel.Hide, panel) end
            end
        end
    end
    if on and _G.InCombatLockdown and _G.InCombatLockdown() and GameTooltip then
        if type(ptNS) == "table" and type(ptNS.Native) == "table" and type(ptNS.Native.restoreNative) == "function" then
            pcall(ptNS.Native.restoreNative, GameTooltip)
        end
        if GameTooltip.Hide then pcall(GameTooltip.Hide, GameTooltip) end
    end
end

function mod:OnEnable()
    local db = self:GetDB()
    if type(ptNS) == "table" and type(ptNS.ui) == "table" then
        ptNS.ui.hideInCombat = db.hideInCombat == true
    end
    -- 战斗中隐藏提示：进入战斗的瞬间收起已展开的 PrettyTooltip 卡片，而不是只等下一次 OnShow
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        if not mod._active then return end
        ApplyHideInCombatPreference()
    end)
    if not db.v2Migrated then
        db.v2Migrated = true
        if db.scale == 0.90 then db.scale = 1.0 end
    end
    if not db.v3PrettyUnified then
        db.v3PrettyUnified = true
        -- 一次性修复过小偏模糊的默认缩放（0.85 → 1.00）并适度增大字号（1.10x）
        db.fontScale = 1.10
        db.tooltipScale = 1.00
        db.unifyEUICards = true
    end
    if not db.v4FontTuned then
        db.v4FontTuned = true
        -- 将上一版 1.18x 默认字号精准回调约 1px 至 1.10x（正文约 14.3px，较原版 0.85x 清晰 3px+ 且更精致）
        if db.fontScale == 1.18 then
            db.fontScale = 1.10
        end
    end
    if not db.v5LayeredGlass then
        db.v5LayeredGlass = true
        -- 一次性切至分层统一方案：装备/技能/NPC 走 PrettyTooltip，其余按钮与小地图卡片保持与 GameTooltip 一致的半透明烟熏玻璃
        db.unifyEUICards = false
    end
    if not db.v6CompactPretty then
        db.v6CompactPretty = true
        -- 一次性收紧 PrettyTooltip 过大的默认卡片尺寸与留白，并关闭按 Alt 误切原版提示
        db.fontScale = 1.00
        db.tooltipScale = 0.94
        db.prettyPadding = 12
        db.prettyMinWidth = 188
        db.prettyOriginalKey = "NONE"
        db.prettyDetailsKey = "SHIFT"
    end
    if not db.v7BalancedPrettyBody then
        db.v7BalancedPrettyBody = true
        -- 一次性均衡 PrettyTooltip 标题与下方信息正文比例（解决标题大、正文行过小）
        db.balancePrettyBody = true
        db.fontScale = 1.00
        db.tooltipScale = 0.94
    end
    if not db.v8UnifiedGlass then
        db.v8UnifiedGlass = true
        db.plainWorldTipsFrosted = true
    end
    if not db.v9AllPrettyTooltips then
        db.v9AllPrettyTooltips = true
        -- 一次性全面统一：全部原生提示、EUI 私有卡片、小地图/场景物件/鸟点 100% 复刻/交由 PrettyTooltip 统一呈现
        db.unifyEUICards = true
        db.plainWorldTipsFrosted = false
    end

    SuppressEUITooltipConflict(true)
    InstallPrettyItemExtension()
    SetPrettyMoneyWrapper(true)
    SyncPrettyTooltipSettings()
    SyncBlizzTooltipFontObjects()
    SetupTooltipHooks()
    SetTooltipBgOverride((not UseAllPrettyMode()) and UseFrostedGlass())
    HookNativeTipFrost()
    HookScalesTooltipPolish()
    HookEUIWidgetTooltip()
    HookEUIMinimapCards()
    HookPrettyPanelRounder()
    RefreshAllPrettyPanels()

    if not HasPrettyTooltip() then
        PaintFallbackTooltip(GameTooltip)
    end

    C_Timer.After(1.0, function()
        if not mod._active then return end
        SyncPrettyTooltipSettings()
        SyncBlizzTooltipFontObjects()
        HookNativeTipFrost()
        HookEUIWidgetTooltip()
        HookEUIMinimapCards()
        HookPrettyPanelRounder()
        RefreshAllPrettyPanels()
    end)

    -- 过图/读条不再重写 PrettyTooltipDB（登录/重载时 OnEnable 已同步一次；每次过图都覆盖会抹掉玩家在 /ptip 里的改动）
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        SuppressEUITooltipConflict(true)
        SyncBlizzTooltipFontObjects()
        SetupTooltipHooks()
        HookNativeTipFrost()
        HookEUIWidgetTooltip()
        HookEUIMinimapCards()
        if not HasPrettyTooltip() then
            PaintFallbackTooltip(GameTooltip)
        end
    end)
end

function mod:OnDisable()
    if type(ptNS) == "table" and type(ptNS.ui) == "table" then
        ptNS.ui.hideInCombat = false
    end
    SuppressEUITooltipConflict(false)
    SetPrettyMoneyWrapper(false)
    RestoreTooltipFontObjects()
    RefreshAllEUICards()
    RefreshAllPrettyPanels()
    SetTooltipBgOverride(false)
    local E = _G.EllesmereUI
    for tip in _G.pairs(frostTipHookedMap) do
        F.Theme.HidePrettyCardOverlay(tip)
        HideNativeTipChrome(tip, false)
        F.Theme.SetFrostedGlassShown(tip, false)
        if tip ~= GameTooltip and IsSafeFrame(tip) and E and type(E._skinBlizzardTooltipFrame) == "function" then
            pcall(E._skinBlizzardTooltipFrame, tip)
        end
    end
    for _, name in ipairs(FROST_TIPS) do
        if _G[name] then F.Theme.SetFrostedGlassShown(_G[name], false) end
    end
    for _, name in ipairs(TARGET_TIPS) do
        local tip = _G[name]
        local holder = tip and tipSkins[tip]
        if holder then holder:Hide() end
        if tip then F.Theme.HidePrettyCardOverlay(tip) end
        if tip and IsSafeFrame(tip) and tip.NineSlice and tip.NineSlice.SetAlpha then
            pcall(tip.NineSlice.SetAlpha, tip.NineSlice, 1)
        end
    end
    if not HasPrettyTooltip() and GameTooltip and GameTooltip.SetScale then
        pcall(GameTooltip.SetScale, GameTooltip, 1.0)
    end
end

function mod:OnThemeChanged()
    RefreshAllEUICards()
    RefreshNativeTipFrost()
    RefreshAllPrettyPanels()
    if not HasPrettyTooltip() then
        PaintFallbackTooltip(GameTooltip)
    end
end

function mod:OnRefresh()
    RefreshAllEUICards()
    RefreshNativeTipFrost()
    RefreshAllPrettyPanels()
    if not HasPrettyTooltip() then
        PaintFallbackTooltip(GameTooltip)
    end
end

local function OpenPrettyTooltipPanel()
    local handler = (_G.hash_SlashCmdList and _G.hash_SlashCmdList["/PTIP"])
        or (_G.SlashCmdList and _G.SlashCmdList.PRETTYTOOLTIP)
    if type(handler) == "function" then
        if type(F.LaunchFromEUI) == "function" then
            F.LaunchFromEUI(function() pcall(handler, "") end)
        else
            pcall(handler, "")
        end
    else
        F.Print("未启用提示框编辑器，请在插件列表启用 kkowoUI_Tooltip。")
    end
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h

    local function GetBackdropStyle()
        if db.unifyEUICards ~= false then return "pretty" end
        return (db.frostedGlass ~= false) and "frosted" or "native"
    end

    local function SetBackdropStyle(v)
        if v == "pretty" then
            db.unifyEUICards = true
        elseif v == "frosted" then
            db.unifyEUICards = false
            db.frostedGlass = true
        else
            db.unifyEUICards = false
            db.frostedGlass = false
        end
        RefreshAllEUICards()
        RefreshNativeTipFrost()
    end

    local function GetHealthBarMode()
        if db.hideHealthBar == true then return "hide" end
        return (db.slimHealthBar ~= false) and "slim" or "default"
    end

    local function SetHealthBarMode(v)
        if v == "hide" then
            db.hideHealthBar = true
        elseif v == "slim" then
            db.hideHealthBar = false
            db.slimHealthBar = true
        else
            db.hideHealthBar = false
            db.slimHealthBar = false
        end
        PaintFallbackTooltip(GameTooltip)
    end

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "dropdown",
        text = "底板风格",
        tooltip = "统一按钮说明、好友卡片、系统栏与第三方图标提示的样式。",
        values = {
            pretty  = "统一卡片样式（推荐）",
            frosted = "磨砂玻璃",
            native  = "原版样式",
        },
        order = { "pretty", "frosted", "native" },
        getValue = GetBackdropStyle,
        setValue = SetBackdropStyle,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "提示框圆角",
        tooltip = "为所有提示框与同类悬浮卡片施加柔和圆角，不改排版对齐。",
        getValue = function() return db.roundedPrettyTips ~= false end,
        setValue = function(v)
            db.roundedPrettyTips = v == true
            RefreshAllPrettyPanels()
            RefreshAllEUICards()
            RefreshNativeTipFrost()
            if not HasPrettyTooltip() then PaintFallbackTooltip(GameTooltip) end
            if F.NotifyModulesTheme then F.NotifyModulesTheme() end
        end,
    }, {
        type = "slider",
        text = "圆角半径",
        tooltip = "调节提示框与悬浮卡片的圆角弧度，推荐 6~8。",
        min = 3, max = 12, step = 1,
        disabled = function() return db.roundedPrettyTips == false end,
        getValue = function() return GetPrettyRoundRadius() end,
        setValue = function(v)
            db.roundedRadius = math_floor(v + 0.5)
            RefreshAllPrettyPanels()
            RefreshAllEUICards()
            RefreshNativeTipFrost()
            if not HasPrettyTooltip() then PaintFallbackTooltip(GameTooltip) end
            if F.NotifyModulesTheme then F.NotifyModulesTheme() end
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "字号倍率",
        tooltip = "同步调节提示框文字大小（默认 1.00），重新悬停生效。",
        min = 0.80, max = 1.40, step = 0.02,
        getValue = function() return GetFontScale() end,
        setValue = function(v)
            db.fontScale = v
            RefreshAllEUICards()
            if not HasPrettyTooltip() then PaintFallbackTooltip(GameTooltip) end
        end,
    }, {
        type = "slider",
        text = "整体缩放",
        tooltip = "调节提示框整体大小（默认 0.94，1.00 为原尺寸）。",
        min = 0.70, max = 1.30, step = 0.02,
        getValue = function() return GetCardScale() end,
        setValue = function(v)
            db.tooltipScale = v
            RefreshAllEUICards()
            if not HasPrettyTooltip() then PaintFallbackTooltip(GameTooltip) end
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "战斗中隐藏提示",
        tooltip = "进入战斗后自动隐藏提示框，脱战后自动恢复。",
        getValue = function() return db.hideInCombat == true end,
        setValue = function(v)
            db.hideInCombat = v == true
            ApplyHideInCombatPreference()
        end,
    }, {
        type = "slider",
        text = "背景不透明度",
        tooltip = "统一调节全界面提示框背景浓度（默认 0.80）。",
        min = 0.50, max = 0.92, step = 0.02,
        getValue = function() return math_max(0.50, math_min(0.92, F.PlainNumber(db.glassOpacity, 0.80) or 0.80)) end,
        setValue = function(v)
            db.glassOpacity = math_max(0.50, math_min(0.92, v))
            if type(_G.PrettyTooltipDB) == "table" then
                _G.PrettyTooltipDB.backdropAlpha = db.glassOpacity
            end
            if type(ptNS) == "table" then
                ptNS.settingsVersion = (ptNS.settingsVersion or 0) + 1
            end
            RefreshAllEUICards()
            RefreshNativeTipFrost()
            if not HasPrettyTooltip() then PaintFallbackTooltip(GameTooltip) end
            local dm = F.Modules and F.Modules.Get and F.Modules.Get("damageMeterSkin")
            if dm and dm._active and dm.OnThemeChanged then pcall(dm.OnThemeChanged, dm) end
        end,
    })
    y = y - h

    if HasPrettyTooltip() then
        _, h = W:DualRow(parent, y, {
            type = "toggle",
            text = "均衡字号",
            tooltip = "适当放大信息正文、微收大标题，让卡片更易阅读。",
            getValue = function() return db.balancePrettyBody ~= false end,
            setValue = function(v)
                db.balancePrettyBody = v == true
                RefreshAllEUICards()
            end,
        }, {
            type = "labeledButton",
            text = "样式编辑器",
            buttonText = "打开",
            width = 110,
            tooltip = "打开提示框编辑器，按装备、单位、技能单独微调外观。",
            onClick = OpenPrettyTooltipPanel,
        })
        y = y - h
    else
        _, h = W:DualRow(parent, y, {
            type = "toggle",
            text = "物品图标徽章",
            getValue = function() return db.showItemIcon ~= false end,
            setValue = function(v) db.showItemIcon = v == true; PaintFallbackTooltip(GameTooltip) end,
        }, {
            type = "toggle",
            text = "目标的目标",
            getValue = function() return db.showTargetOfTarget ~= false end,
            setValue = function(v) db.showTargetOfTarget = v == true end,
        })
        y = y - h

        _, h = W:DualRow(parent, y, {
            type = "dropdown",
            text = "单位血条样式",
            tooltip = "设置回退提示框底部单位血条样式或直接隐藏。",
            values = {
                slim    = "细条 (3px)",
                default = "原版血条",
                hide    = "隐藏血条",
            },
            order = { "slim", "default", "hide" },
            getValue = GetHealthBarMode,
            setValue = SetHealthBarMode,
        }, blank)
        y = y - h
    end

    local function buildAdv(w, p, curY, blk)
        local _, rh
        if HasPrettyTooltip() then
            _, rh = w:DualRow(p, curY, {
                type = "slider",
                text = "内边距",
                tooltip = "调节卡片四周留白宽度，推荐 10~13 更紧凑。",
                min = 8, max = 22, step = 1,
                getValue = function() return GetPrettyPadding() end,
                setValue = function(v)
                    db.prettyPadding = math_floor(v + 0.5)
                    RefreshAllEUICards()
                end,
            }, {
                type = "slider",
                text = "最小宽度",
                tooltip = "调节短内容提示框的最小宽度，默认 188。",
                min = 150, max = 280, step = 4,
                getValue = function() return GetPrettyMinWidth() end,
                setValue = function(v)
                    db.prettyMinWidth = math_floor(v + 0.5)
                    RefreshAllEUICards()
                end,
            })
            curY = curY - rh

            _, rh = w:DualRow(p, curY, {
                type = "dropdown",
                text = "切原版按键",
                tooltip = "按住指定键临时切回原版提示，关闭防按 Alt 误切。",
                values = {
                    NONE = "关闭（推荐）",
                    ALT  = "按住 Alt 切回",
                    CTRL = "按住 Ctrl 切回",
                },
                order = { "NONE", "ALT", "CTRL" },
                getValue = function() return db.prettyOriginalKey or "NONE" end,
                setValue = function(v)
                    db.prettyOriginalKey = v
                    RefreshAllEUICards()
                end,
            }, {
                type = "dropdown",
                text = "扩展信息",
                tooltip = "设为按住 Shift 展开，平时卡片更短，查编号时按住即可。",
                values = {
                    SHIFT  = "按住 Shift 展开（推荐）",
                    ALWAYS = "始终展开",
                },
                order = { "SHIFT", "ALWAYS" },
                getValue = function() return db.prettyDetailsKey or "SHIFT" end,
                setValue = function(v)
                    db.prettyDetailsKey = v
                    RefreshAllEUICards()
                end,
            })
            curY = curY - rh

            _, rh = w:DualRow(p, curY, {
                type = "toggle",
                text = "世界提示框",
                tooltip = "开启后将路牌、采集点、小地图图钉与鸟点改为纯文字磨砂框。",
                getValue = function() return db.plainWorldTipsFrosted == true end,
                setValue = function(v)
                    db.plainWorldTipsFrosted = v == true
                    if type(_G.PrettyTooltipDB) == "table" then
                        local usePretty = not db.plainWorldTipsFrosted
                        db.ptipPanelsSynced = usePretty
                        _G.PrettyTooltipDB.objectPanels = usePretty
                        _G.PrettyTooltipDB.minimapPanels = usePretty
                        _G.PrettyTooltipDB.taxiPanels = usePretty
                    end
                    RefreshAllEUICards()
                    RefreshNativeTipFrost()
                end,
            }, blk)
            curY = curY - rh
        end
        return curY
    end

    if type(F.BuildAdvancedSection) == "function" then
        y = F.BuildAdvancedSection("tooltipStyle", W, parent, y, buildAdv, blank)
    else
        y = buildAdv(W, parent, y, blank)
    end
    return y
end
