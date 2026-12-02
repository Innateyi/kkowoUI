----------------------------------------------------------------------
--  kkowoUI — Core/Data/DaylightZh.lua
--  原创 zhCN 运行时补齐与术语修正表（严禁复制 DaylightUI zhCN.lua 已有译文）
--  覆盖：
--    1) DaylightUI v2.5.6 缺失的 84 条词条（Core/Options/Nameplates/Craft/QoL/Tooltip/UnitFrames/ActionBars/Bags/Buffs/InfoPanel/Mail）
--    2) 4 处 "show below, in minutes" 语义反义修正
--    3) "Combo Points" 大小写失配修正 & Alt/Ctrl/Shift 修饰键大小写修正
--    4) 高频术语统一（Buff/Debuff/CD/GCD/DoT/BoE/BoU/小地图/锚点/精简长标签）
----------------------------------------------------------------------
local _, F = ...
if not (F and F.LocaleFix) then return end

local ENTRIES = {
    ------------------------------------------------------------------
    -- 1. Core / Watchdog / API / Style / Motion / GameMovers / Plugins
    ------------------------------------------------------------------
    ["%s is getting in the way of Daylight UI's %s. Turning one of them off and typing /reload fixes it."] =
        "%s 与 Daylight UI 的 %s 产生冲突。关闭其中之一并输入 /reload 即可恢复。",
    ["Another addon is getting in the way of Daylight UI's %s. /dui bug lists your addons for a bug report."] =
        "有其他插件正在干扰 Daylight UI 的 %s。输入 /dui bug 可列出已启用的插件以便排查。",
    ["Glide"] = "滑行",
    ["no such font"] = "未找到该字体",
    ["not the right kind of value"] = "参数类型不正确",
    ["Its windows in Daylight UI style, dressed by %s."] = "采用 Daylight UI 风格外观，由 %s 提供皮肤适配。",
    ["%s: a mover's settings need a page id, and a setting's key if any."] =
        "%s：锚点快捷设置需要有效的页面 ID 及可选配置键。",
    ["%s: a quest slot needs a key, a width from 0 to 64 and a draw function."] =
        "%s：任务标题槽位需要键名、0 到 64 的宽度以及绘制函数。",
    ["%s: a shell style can hide border, band, shadow, background or bevel, not %s."] =
        "%s：外框风格仅支持隐藏 border、band、shadow、background 或 bevel，不支持 %s。",
    ["%s: a shell style needs a key, a label and a layout function."] =
        "%s：外框风格需要键名、显示名称和布局函数。",
    ["%s: a sound set has no sound called %s."] =
        "%s：音效包中不存在名为 %s 的音效键。",
    ["%s: a sound set needs a key, a label and its sounds."] =
        "%s：音效包需要键名、显示名称和音效表。",
    ["%s: a theme can only set look settings, not %s."] =
        "%s：主题只能修改外观设置，不能修改 %s。",
    ["%s: a theme needs a key, a label and its settings."] =
        "%s：主题需要键名、显示名称和外观设置表。",
    ["%s: a window motion needs a key, a label and an open or close function."] =
        "%s：窗口动效需要键名、显示名称以及打开或关闭动画函数。",
    ["%s: an accent needs a key, a label and 1 to 5 colors, each { r, g, b }."] =
        "%s：主题色需要键名、显示名称以及 1 至 5 组 { r, g, b } 颜色。",
    ["%s: its shell style stopped working, so Daylight UI's own is drawn."] =
        "%s：自定义外框风格出现异常，已回退为 Daylight UI 默认外框。",
    ["%s: its window motion stopped working, so windows glide again."] =
        "%s：自定义窗口动效出现异常，已回退为默认滑行动效。",
    ["%s: the theme's %s was left out: %s."] =
        "%s：主题中的 %s 项已被跳过：%s。",
    ["Capture Bars"] = "占领进度条",
    ["Adds %d quest menu row."] = "新增 %d 个任务菜单项。",
    ["Adds %d quest menu rows."] = "新增 %d 个任务菜单项。",
    ["Adds %d mark to quest titles."] = "新增 %d 个任务标题标记。",
    ["Adds %d marks to quest titles."] = "新增 %d 个任务标题标记。",
    ["Adds %d missing buff."] = "新增 %d 项缺失 Buff 提醒。",
    ["Adds %d missing buffs."] = "新增 %d 项缺失 Buff 提醒。",

    -- Welcome 2.5 幻灯片与条动效简介
    ["New bar animations"] = "全新状态条动效",
    ["Bar animations"] = "状态条动效",
    ["Here is each one, in your accent color. Pick one for any bar on a unit frame's page, Bars tab, under Bar animation."] =
        "以下为采用当前主题色的全部动效预览。可在任意单位框体设置页的「条样式 > 状态条动效」中选用。",
    ["Find them in /dui > Unit Frames > any frame > Bars tab"] =
        "位置：/dui > 单位框体 > 任意框体 > 条样式页签",
    ["When you gain XP, a ring of orbs bursts out and streams into your experience bar, filling it as they land."] =
        "获得经验值时，经验光球将迸发并汇入经验条，逐颗落入增长进度。",
    ["Size, speed and color: Info Panel > Experience bar."] =
        "大小、速度与配色：信息面板 > 经验条。",
    ["In a group, a row of icons above you shows the buffs you're missing: raid buffs (click yours to cast it), your class's own buff, oils and poisons."] =
        "组队时在角色上方展示缺失的 Buff 图标：团队 Buff（点击即可施放本职业技能）、自身常驻 Buff、武器油与毒药。",
    ["Food, scrolls and camp too: Buffs > Missing buffs."] =
        "食物、卷轴与营火提醒：Buff > 缺失 Buff 提醒。",
    ["A soft crescent of light rides the end of the bar."] = "柔和月牙光影沿条尾轻盈推进。",
    ["Pixel-art sparks fly off the end of the bar."] = "像素风火星从进度条末端迸射飞散。",
    ["Pixel-art flames burn at the end of the bar."] = "像素风烈焰在进度条末端跃动燃烧。",
    ["A crackling arc of pixel light at the end of the bar."] = "像素风电弧在进度条末端闪烁跳动。",
    ["Water sloshes inside the bar."] = "清澈液面在进度条内部荡漾涌动。",
    ["Soft lava glows inside the bar."] = "炽热熔岩在进度条内部缓缓翻涌。",
    ["Soft embers drift inside the bar."] = "微亮余烬在进度条内部轻缓飘散。",

    -- InstallerLooks
    ["Icons only"] = "仅显示图标",
    ["The cost in each corner."] = "在角落显示技能消耗。",
    ["Just the icon and its key."] = "只保留图标与快捷键。",
    ["No reminders."] = "不显示缺失提醒。",

    ------------------------------------------------------------------
    -- 2. Options / Registry
    ------------------------------------------------------------------
    ["Themes"] = "外观主题",
    ["Shell style"] = "外框风格",
    ["Window motion"] = "窗口动效",
    ["built in"] = "内置",
    ["Use the %s look? It changes your accent, fonts, bar textures, borders, shadows and sounds. You can change any of them after."] =
        "确定切换为「%s」外观吗？这将一次性应用其主题色、字体、条材质、边框、阴影与音效，之后仍可逐项微调。",
    ["Put Daylight UI's own look back? Your accent, fonts, bar textures, borders, shadows and sounds go back to how they came."] =
        "恢复 Daylight UI 原版外观吗？主题色、字体、条材质、边框、阴影与音效将还原为默认值。",
    ["How the border, corners and shadow of every Daylight UI frame and window are drawn. Styles other than Daylight come from addons you have installed."] =
        "决定所有 Daylight UI 框体与窗口的边框、圆角和阴影绘制风格。除默认风格外，其余来自已安装的扩展插件。",
    ["How Daylight UI's windows move as they open and close. Motions other than Glide come from addons you have installed. Needs Motion effects (General > Appearance)."] =
        "决定 Daylight UI 窗口开关时的动画效果。除默认滑行外，其余来自已安装的扩展插件。需开启「常规 > 外观 > 动画效果」。",

    ------------------------------------------------------------------
    -- 3. Nameplates / Craft / QoL / Tooltip / UnitFrames / ActionBars / Bags / Buffs / InfoPanel / Mail
    ------------------------------------------------------------------
    ["Enemy players in Blizzard red"] = "敌对玩家使用暴雪红名",
    ["Use Blizzard's unsoftened red for players you can attack in PvP, overriding Name color. Friendly and unflagged players keep their chosen name colors."] =
        "对可攻击的敌对 PvP 玩家使用暴雪原生鲜红姓名，覆盖常规姓名颜色；友方与未开战玩家保持原色。",
    ["Reverse health fill"] = "血条反向填充",
    ["Fill nameplate health bars from right to left, so health drains toward the right. Heals, shields, DoT shading and the execute range follow the same direction."] =
        "姓名板血条改为自右向左填充（扣血向右收缩），预治疗、护盾、DoT 遮罩与斩杀线同步镜像。",
    ["Only my group's players"] = "仅显示本队/本团玩家",
    ["Friendly players get a plate only when they're in your party or raid. Everyone else shows none, so busy towns stay clear. Friendly NPCs keep theirs."] =
        "仅对小队或团队成员显示友方玩家姓名板，隐藏路人以保持主城清爽，友方 NPC 不受影响。",

    ["Seen today"] = "今日有价",
    ["Profit prices from"] = "利润价格来源",
    ["Daylight UI Auction House"] = "Daylight UI 拍卖行",
    ["Auctionator"] = "Auctionator",
    ["Where profit prices come from. Auctionator uses its latest scan: scan in Auctionator before crafting."] =
        "选择专业制造利润所参考的拍卖行数据源。",

    ["Flight welcome"] = "飞行欢迎横幅",
    ["Large Spider Fang"] = "大型蜘蛛毒牙",
    ["Tough Spider Silk"] = "坚韧蛛丝",
    ["Band of the Webweaver"] = "织网者之戒",
    ["Venomspitter"] = "吐毒者",

    ["Very simple"] = "极简模式",
    ["Rich: Daylight UI's own cards, with a colored light along the top and everything laid out as rows. Simple: the game's tooltips in the Daylight UI look. Very simple: like Simple with a thin plain border, the class, reaction or quality color only as a line along the top. In a fight Rich keeps its frame around the game's own lines."] =
        "Rich：Daylight UI 现代信息卡片（顶部彩色光带+分栏排版）。Simple：套用 Daylight 壳层的原生提示。极简：细素边框配顶部单线染色。战斗中 Rich 模式自动保留外框并直显原生行。",
    ["The border in a player's class color, other units in their reaction color. Very simple colors the line along the top instead."] =
        "玩家按职业色、其他单位按声望关系色渲染边框；极简模式改为染色顶部细线。",
    ["Items that are uncommon or better get a border in their quality color. Very simple colors the line along the top instead."] =
        "优秀及以上品质物品按品质色渲染边框；极简模式改为染色顶部细线。",
    [" · "] = " · ",

    ["Combo Points"] = "连击点",
    ["Default (Ribbon)"] = "默认（丝带）",
    ["The border runs around both."] = "边框同时包裹头像与条体。",
    ["2.0"] = "2.0",

    ["Tracked Buffs"] = "追踪 Buff",
    ["Tracked Bars"] = "追踪计时条",

    ["Mark quest items no quest needs"] = "标记多余任务物品",
    ["A quest item no quest in your log asks for, or the starter of a quest you've done, fades with a small check. Search done to find them."] =
        "当前任务日志已不再需要的任务物品，或已完成任务的起始物品，将以半透明勾选标记；搜索 done 可快速筛出。",

    ["Dungeons"] = "地下城",
    ["Raids"] = "团队副本",

    ["No soul bag equipped."] = "未装备灵魂袋。",
    ["Wait: the mailbox is still busy."] = "请稍候：邮箱仍在处理中。",

    ------------------------------------------------------------------
    -- 4. 关键语义误翻修正（show below, in minutes = 剩余低于 N 分钟提醒）
    ------------------------------------------------------------------
    ["Scrolls and elixirs show below, in minutes"] = "卷轴/药剂低于此分钟提醒",
    ["Sleeping bag show below, in minutes"] = "睡袋 Buff 低于此分钟提醒",
    ["Weapons show below, in minutes"] = "武器附魔低于此分钟提醒",
    ["Well Fed show below, in minutes"] = "进食 Buff 低于此分钟提醒",

    ------------------------------------------------------------------
    -- 5. 修饰键大小写修正 & 用户高频术语收敛
    ------------------------------------------------------------------
    ["Alt"] = "Alt",
    ["Ctrl"] = "Ctrl",
    ["Shift"] = "Shift",
    ["Minimap"] = "小地图",
    ["minimap"] = "小地图",
    ["Minimap size"] = "小地图尺寸",
    ["Minimap shape"] = "小地图形状",
    ["Minimap box"] = "小地图区域",
    ["Minimap icon size"] = "小地图图标大小",
    ["Show the minimap"] = "显示小地图",
    ["Match the minimap's width"] = "与小地图等宽",
    ["minimap buttons"] = "小地图按钮",
    ["Missing buffs"] = "缺失 Buff 提醒",
    ["Missing Buffs"] = "缺失 Buff 提醒",
    ["Show missing buffs"] = "显示缺失 Buff 提醒",
    ["Buff tooltip on hover"] = "悬停显示 Buff 提示",
    ["Debuff tooltip on hover"] = "悬停显示 Debuff 提示",
    ["Show BoE / BoU"] = "显示 BoE / BoU",
    ["Show BoE / BoU in the bank"] = "银行显示 BoE / BoU",
    ["Show BoE / BoU in Bank and alts"] = "银行与小号显示 BoE / BoU",
    ["Hide global cooldown swipe"] = "隐藏 GCD 转圈",
    ["Hide on global cooldown"] = "GCD 时隐藏",
    ["Flash when the global cooldown ends"] = "GCD 结束时闪光",
    ["Cursor ring global cooldown"] = "鼠标环显示 GCD",
    ["Skull when your DoTs will kill it"] = "DoT 可斩杀时显示骷髅",
    ["Druid form bars height"] = "德鲁伊形态条高度",
    ["Time played"] = "游戏时间",
    ["Saved raids"] = "团本进度",
    ["Ask above"] = "高于此值询问",
    ["Never sell what ItemTree keeps"] = "不卖 ItemTree 保留物品",
}

F.LocaleFix.Apply(ENTRIES)
