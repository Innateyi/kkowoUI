----------------------------------------------------------------------
--  kkowoUI_Tooltip — Bridge/TooltipLocaleZh.lua
--  方案 A（已批准）：零修改 Vendor 上游代码，在 Bridge 层运行时本地化
--    • PrettyTooltip 编辑器与选项页中 20 条硬编码英文（Default / Outline / Flat 等）
--    • 补齐 formats.scarce（官方 zhCN.lua 留空项）；保留 descriptions.* = false 避免破坏中文解析
--    • 注册 /kk selftest 翻译抽查
----------------------------------------------------------------------
local _, ns = ...
if ns._yielded then return end
local _G = _G
local GetLocale = _G.GetLocale
if not (GetLocale and GetLocale() == "zhCN") then
    return
end

local L = ns.L
local Locale = ns.Locale
local pairs, ipairs, pcall, rawget, type = pairs, ipairs, pcall, rawget, type
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local F = _G.kkowoUI

-- 1) 补齐并修正 Vendor\Locale\zhCN.lua 中的本地化键（本文件紧跟 zhCN.lua 加载，保证下游样本/编辑器直接命中中文）
if type(Locale) == "table" then
    if type(Locale.formats) == "table" then
        if not Locale.formats.scarce then
            Locale.formats.scarce = "稀缺"
        end
    end
    if type(Locale.skills) == "table" then
        if not Locale.skills.Jewelcrafting then Locale.skills.Jewelcrafting = "珠宝加工" end
        if not Locale.skills.Inscription then Locale.skills.Inscription = "铭文" end
    end
end
if type(L) == "table" then
    -- 品牌与界面标题统一为地道简体中文
    L["PrettyTooltip"] = "提示框编辑器"
    L["PrettyTooltip Style Editor"] = "提示框样式编辑器"
    L["DialogueUI"] = "对话风"
    L["On: Draws the PrettyTooltip panel.\n\nOff: This kind keeps the game's own tooltip, with the details modifier's rows added to it."] =
        "开启：显示美化提示面板。\n\n关闭：此类提示保留游戏原有外观，并追加提示详情修饰键的内容。"
    L["Draw the PrettyTooltip panel for each kind that is restyled."] = "为每种开启重绘的类型绘制美化提示面板。"
    -- 斜杠命令已收进 /kk（/ptip 不再注册，见 Bridge/TooltipStyle.lua F._AdoptTooltipCommands）
    L["Every setting, with a live sample: which kinds of tooltip are restyled and follow the cursor, the modifier keys, and the look of each kind, down to the font and color of every part. Also /ptip."] =
        "所有设置，附实时预览：哪些提示类型会重绘并跟随鼠标、修饰键，以及每种类型的外观，细到每个部分的字体和颜色。也可用 /kk tip。"
    L["PrettyTooltip: hover something first; there is no tooltip to dump."] = "提示框：请先将鼠标移到目标上，目前没有可导出的提示。"
    L["PrettyTooltip: this tooltip cannot be read right now (%s)."] = "提示框：目前无法读取此提示（%s）。"
    L["PrettyTooltip: the options cannot open during combat. Try again once it ends."] =
        "提示框：战斗中无法打开设置。请在战斗结束后重试。"
    L["PrettyTooltip: Pretty panels use frame anchors. Select Blizzard layout in the options to use Blizzard tooltips."] =
        "提示框：美化面板使用框体锚点，如需使用暴雪原版提示请在设置中切换为暴雪布局。"

    -- 解决 Mail（锁甲 vs 邮件）语义冲突，并补齐邮件/编辑器/样本缺失与漂移文案
    L["Mailbox"] = "邮件"
    L["Restyle mailbox"] = "重绘邮件"
    L["Mail contents"] = "邮件附件"
    L["%d items"] = "%d 件物品"
    L["Mail Title"] = "邮件标题"
    L["Attachments and Prices"] = "附件与估价"
    L["Attachments"] = "附件"
    L["Cooked Crab Claw"] = "煮熟的蟹爪"
    L["Pyrite"] = "黄铁矿"
    L["Total: 14 items"] = "合计：14 件物品"

    L["Guild Realm"] = "公会服务器"
    L["A guild from another realm has its realm beside its name, as the game writes Guild-Realm, styled apart from the guild."] =
        "来自其他服务器的公会会在公会名旁显示服务器名（公会-服务器），并可单独设置样式。"
    L["Socket Hint"] = "插槽提示"
    L["On: The game's Shift Right Click to Socket line, under an item's sockets.\n\nOff: The panel leaves it out."] =
        "开启：在物品插槽下方显示“Shift+右键镶嵌”提示。\n\n关闭：隐藏该提示行。"
    L["Under the spell power breakdown (on retail, the description), the average a cast deals or heals per second and per mana. Per second, what lands at once counts over the cast time (instants as the global cooldown: 1.5 sec, or on retail after haste) and what comes over time over its duration. Crits do not count, nor on Forever do talents."] =
        "在法术强度分析下方显示每次施法的平均每秒及每点法力伤害或治疗量。直接效果按施法时间计算（瞬发按 1.5 秒公共冷却），持续效果按持续时间计算。不计入爆击与天赋。"
    L["Global Scale"] = "全局缩放"
    L["Examples:"] = "示例："
    L["Your class colors addon sets these; the colors chosen here apply without it."] =
        "当前由职业色插件控制；未启用该插件时使用此处配置。"
    L["Kel'Thuzad"] = "克尔苏加德"
    L["Ragnaros"] = "拉格纳罗斯"
    L["Azuregos"] = "艾索雷葛斯"
    L["Eagan Peltskinner"] = "伊根·派特斯金纳"
end

-- 2) Vendor\UI\Options.lua 与 Editor.lua 硬编码英文 -> 中文显示映射
local UI_ZH_MAP = {
    ["PrettyTooltip"]   = "提示框编辑器",
    ["Default"]         = (L and L["Default"]) or "默认",
    ["Blizzard Border"] = (L and L["Blizzard Border"]) or "暴雪边框",
    ["Flat"]            = (L and L["Flat"]) or "简约",
    ["DialogueUI"]      = "对话风",
    ["None"]            = (L and L["None"]) or "无",
    ["Outline"]         = (L and L["Outline"]) or "描边",
    ["Thick Outline"]   = (L and L["Thick Outline"]) or "粗描边",
    ["Off"]             = (L and L["Off"]) or "关",
    ["Left"]            = (L and L["Left"]) or "左侧",
    ["Right"]           = (L and L["Right"]) or "右侧",
    ["All Caps"]        = (L and L["All Caps"]) or "全部大写",
    ["Examples:"]       = "示例：",
}

local function LocalizeRegion(r)
    if not r then return end
    if r.IsForbidden then
        local okF, forb = pcall(r.IsForbidden, r)
        if not okF or forb then return end
    end
    if not r.GetObjectType then return end
    local okOT, ot = pcall(r.GetObjectType, r)
    if not okOT or ot ~= "FontString" then return end
    local okT, txt = pcall(r.GetText, r)
    local fw = F or _G.kkowoUI
    if okT and type(txt) == "string" and not (fw and fw.IsSecret and fw.IsSecret(txt)) then
        local zh = UI_ZH_MAP[txt]
        if zh and zh ~= txt then
            pcall(r.SetText, r, zh)
        end
    end
end

local function SweepFrameTree(root, depth)
    if not root or (depth or 0) > 6 then return end
    if root.IsForbidden then
        local okF, forb = pcall(root.IsForbidden, root)
        if not okF or forb then return end
    end
    if root.GetRegions then
        local regions = { root:GetRegions() }
        for _, r in ipairs(regions) do
            LocalizeRegion(r)
        end
    end
    if root.GetChildren then
        local children = { root:GetChildren() }
        for _, ch in ipairs(children) do
            SweepFrameTree(ch, (depth or 0) + 1)
        end
    end
end

local function SweepEditor()
    local ed = _G.PrettyTooltipEditor
    if ed and ed.IsShown and ed:IsShown() then
        SweepFrameTree(ed, 0)
    end
end

local hookedEditor = false
local function HookEditorOnce()
    if hookedEditor then return end
    local ed = _G.PrettyTooltipEditor
    if not (ed and ed.HookScript) then return end
    hookedEditor = true
    ed:HookScript("OnShow", function()
        SweepEditor()
        if C_Timer and C_Timer.After then
            C_Timer.After(0, SweepEditor)
        end
    end)
    -- 监听编辑器内部刷新 / 下拉展开
    if type(ns.refreshEditorStyle) == "function" then
        _G.hooksecurefunc(ns, "refreshEditorStyle", function()
            if C_Timer and C_Timer.After then C_Timer.After(0, SweepEditor) else SweepEditor() end
        end)
    end
    if type(ns.openEditor) == "function" then
        _G.hooksecurefunc(ns, "openEditor", function()
            if C_Timer and C_Timer.After then C_Timer.After(0, SweepEditor) else SweepEditor() end
        end)
    end
    -- 在编辑器打开时通过鼠标点击捕获动态生成的下拉菜单行（零常驻轮询）
    ed:HookScript("OnMouseUp", function()
        if C_Timer and C_Timer.After then C_Timer.After(0, SweepEditor) end
    end)
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    HookEditorOnce()
end)
HookEditorOnce()

-- 暴露给 /kk selftest 抽查
if F then
    F._TooltipLocaleZH = UI_ZH_MAP
    F._LocaleChecks = F._LocaleChecks or {}
    F._LocaleChecks.kkowoUI_Tooltip = function()
        local sample = { "Default", "Blizzard Border", "Flat", "DialogueUI", "None", "Outline", "Thick Outline", "Off", "Left", "Right" }
        local hit = 0
        for _, k in ipairs(sample) do
            if type(UI_ZH_MAP[k]) == "string" and UI_ZH_MAP[k] ~= k then hit = hit + 1 end
        end
        return hit == #sample, "TooltipUI " .. hit .. "/" .. #sample
    end
end
