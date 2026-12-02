----------------------------------------------------------------------
--  kkowoUI — Core/Data/DaylightZh.lua
--  轻量 zhCN 兜底词条表（配合 Core/LocaleFix.lua 仅补缺失，不覆写上游 zhCN.lua）：
--    • 完整 120+ 条译文、静态选项惰性化与 PR-1..4 新增词条已直接合入上游
--      DaylightUI/Locales/zhCN.lua（分支 feat/kkowo-extensions）
--    • 本表仅保留关键兜底词条与旧版 v2.5.6 四处 "show below" 反义修正守卫，
--      在已合入 PR-1 的 DaylightUI 上自动 0 覆盖跳过
----------------------------------------------------------------------
local _, F = ...
if not (F and F.LocaleFix) then return end

-- 若检测到未合入 PR-1 的旧版 DaylightUI 仍含"下方"误翻，触发定向兜底替换
F.LocaleFix.RegisterLegacyGuards({
    ["Scrolls and elixirs show below, in minutes"] = "下方",
    ["Sleeping bag show below, in minutes"]        = "下方",
    ["Weapons show below, in minutes"]             = "下方",
    ["Well Fed show below, in minutes"]            = "下方",
})

local FALLBACK_ENTRIES = {
    -- 旧版 v2.5.6 关键语义误翻兜底
    ["Scrolls and elixirs show below, in minutes"] = "卷轴/药剂低于此分钟提醒",
    ["Sleeping bag show below, in minutes"]        = "睡袋 Buff 低于此分钟提醒",
    ["Weapons show below, in minutes"]             = "武器附魔低于此分钟提醒",
    ["Well Fed show below, in minutes"]            = "进食 Buff 低于此分钟提醒",

    -- 2.5.x 核心设置页关键兜底
    ["Themes"]            = "外观主题",
    ["Shell style"]       = "外框风格",
    ["Window motion"]     = "窗口动效",
    ["Glide"]             = "滑行",
    ["built in"]          = "内置",
    ["Combo Points"]      = "连击点",
    ["Default (Ribbon)"]  = "默认（丝带）",
    ["Tracked Buffs"]     = "追踪 Buff",
    ["Tracked Bars"]      = "追踪计时条",
    ["Very simple"]       = "极简模式",
    ["Dungeons"]          = "地下城",
    ["Raids"]             = "团队副本",
    ["Weapons and enchants"] = "武器与附魔",
    ["Presets"]           = "预设",
    ["Alt"]               = "Alt",
    ["Ctrl"]              = "Ctrl",
    ["Shift"]             = "Shift",
    ["Minimap"]           = "小地图",
    ["Missing buffs"]     = "缺失 Buff 提醒",
    ["Missing Buffs"]     = "缺失 Buff 提醒",
}

F.LocaleFix.Apply(FALLBACK_ENTRIES)
