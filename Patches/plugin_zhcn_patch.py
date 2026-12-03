# -*- coding: utf-8 -*-
r"""
补丁：DaylightUI 第三方生态插件简体中文补齐（层 2，可逆、幂等、绝不修改 DaylightUI-Plugins 源码池）

加载序审计说明（D* 早于 k*）：
  1. DaylightFieldKit\Locale.lua：独立使用 ns.L 词典（不读 DUI.L），补丁在 ns.L 构建与
     ns.PageOrder 排序前幂等注入完整 478 条 zhCN 译文，并置位 _G.DAYLIGHT_FIELDKIT_KKOWO_ZHCN = 1。
  2. DaylightJunkDrop\JunkDrop.lua：设置页由层 1 PluginZh.lua 懒求值汉化，但聊天反馈、
     确认弹窗与自定义清单编辑器均为硬编码英文；补丁按 GetLocale() == "zhCN" 精准本地化全部运行时文案，
     并置位 _G.DAYLIGHT_JUNKDROP_KKOWO_ZHCN = 1。
  3. DaylightUI_HALO\Core.lua & OptionBadges.lua：HALO 在顶层加载期（早于 kkowoUI）调用了 363 处
     P.Words/P.L 并缓存结果，且 P.HALOLabel 会提前拼接图集后缀；补丁在 P.L 中注入 634 条 zhCN
     兜底并在 P.HALOLabel 中先查 P.L 再拼接徽章后缀，置位 _G.DAYLIGHT_HALO_KKOWO_ZHCN = 1，彻底消除半英文残留。

用法：
  python Patches/plugin_zhcn_patch.py --check                    # 只读检查（游戏运行时安全）
  python Patches/plugin_zhcn_patch.py --apply                    # 退出游戏后写入（自动备份至 backups\）
  python Patches/plugin_zhcn_patch.py --apply --addons-dir <目录> # 针对指定 AddOns 副本目录打补丁（不校验 Wow.exe）
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
MARK = '[kkowo-plugin-zhcn v2]'
OLD_MARKS = ('[kkowo-plugin-zhcn v1]',)


FIELDKIT_ZH = {
    ' Cheapest suggestions: ': ' 最便宜的丢弃建议：',
    '%d free general bag slot (target %d).': '常规背包剩余 %d 个空位（目标 %d 格）。',
    '%d free general bag slots (target %d)': '常规背包剩余 %d 格（目标 %d 格）',
    '%d free general bag slots (target %d).': '常规背包剩余 %d 个空位（目标 %d 格）。',
    '%d of %d': '%d / %d',
    '%dm': '%d分',
    '%ds': '%d秒',
    '%s + Right-click to exclude': '按住 %s + 右键排除',
    '%s + Right-click to remove from utility items': '按住 %s + 右键移出实用物品',
    '%s cannot be used in the Utility slot.': '%s 无法放入实用槽位。',
    '%s enabled': '已启用 %s',
    '%s in bags: %d': '背包中的%s：%d',
    'Action bar': '动作条风格',
    'Active aura': '当前光环',
    'Active demon': '当前恶魔',
    'Active form': '当前形态',
    'Active stance': '当前姿态',
    'Add': '添加',
    'Add the name of the player who buffed you to the thank-you message. Their name still appears in the prompt.': '在感谢消息中附上施法者名字（提示条上仍会显示对方名字）。',
    'Added %s to Consumable Bar utility items.': '已将 %s 加入消耗品条实用物品。',
    'Added %s to Utility priorities.': '已将 %s 加入实用优先级列表。',
    'Adds target range, buff reminders, party and raid buff tracking, a consumable bar with Quick Heal, and a loot helper.': '提供目标距离显示、个人 Buff 提醒、小队/团队 Buff 监控、含应急治疗的消耗品条及拾取助手。',
    'Air totem': '空气图腾',
    'All detected buffs': '全部检测到的 Buff',
    'All selected checks passed.': '所选检查项全部通过。',
    'Already tracked. Delete that entry before regrouping.': '已在监控列表中，重新分组前请先删除该条目。',
    'Also use Consumable Bar exclusions': '同时沿用消耗品条排除列表',
    'Always': '始终',
    'Always show the quick-delete button': '始终显示快速删除按钮',
    'Always thank': '始终感谢',
    'An item could not fit. ': '有物品无法装入背包。',
    'Angle this outside edge. In a vertical layout the settings apply to the top and bottom.': '设置该外侧边缘的斜切角度；垂直布局下作用于顶部与底部。',
    'Appearance': '外观',
    'Applied poison information unavailable.': '无法获取当前涂抹的毒药信息。',
    'Applied poison: %s': '已涂抹毒药：%s',
    'Apply one visibility setting to every reminder. Per reminder uses your saved choices.': '对全部提醒统一套用同一显示规则；选“按各提醒单独设置”则使用各自配置。',
    'Appreciated': '非常感谢',
    'Appreciated Elara!\nThanks!! Elara!\nThank you for the buff Elara!\nCustom uses your own text. Turn off Include caster name in chat to send just the message.': '非常感谢 Elara！\n多谢！！Elara！\n感谢 Buff，Elara！\n选择“自定义”可使用自己的话术；关闭“在聊天中包含施法者名字”则仅发送正文。',
    'Armor proficiency unavailable': '无法装备该护甲类型',
    'Arrows': '箭矢',
    'Atrophic Poison': '萎缩药膏',
    'Auction price': '拍卖行价',
    'Auction price source': '拍卖行价格来源',
    'Aura Switcher visibility': '光环切换器显示时机',
    'Automatic': '自动',
    'Automatically display food, drinks, potions, and other consumables from your bags.': '自动列出背包中的食物、饮水、药水及其他消耗品。',
    'Available out of combat.': '仅脱战后可用。',
    'Available: %s / %s': '当前可用：%s / %s',
    'Bag': '背包',
    'Bag space': '背包空间',
    'Bag space unavailable': '无法获取背包空间',
    'Bandage': '绷带',
    'Bandages': '绷带',
    'Bandages are channeled.': '绷带需要引导施法。',
    'Bar': '动作条',
    'Bar display mode': '动作条显示模式',
    'Bind each buff icon separately. Use the preview to bind icons while solo.': '每个 Buff 图标可单独绑定按键；单人时可借助预览进行绑定。',
    'Bind keys': '绑定按键',
    'Both addons can delete low-value junk. To keep Field Kit, remove any Junk Drop keybind or macro you use. This leaves Loot Helper on.': '两款插件均可删除低价值垃圾。若保留 Field Kit，请移除 Junk Drop 的快捷键或宏（此操作会保持拾取助手开启）。',
    'Both addons can show personal buff reminders. To keep Field Kit, turn off the duplicate reminders in Buff Reminder Forever.': '两款插件均可显示个人 Buff 提醒。若保留 Field Kit，请在 Buff Reminder Forever 中关闭重复提醒。',
    'Both addons can show your target’s distance. To keep Field Kit, turn off the Target display in RangeDisplay.': '两款插件均可显示目标距离。若保留 Field Kit，请在 RangeDisplay 中关闭目标距离显示。',
    'Both addons can show your target’s range by the cursor. To keep Field Kit, turn off CursorRange in its settings.': '两款插件均可于鼠标处显示目标距离。若保留 Field Kit，请在 CursorRange 设置中将其关闭。',
    "Both can show consumable items from your bags. To keep Field Kit, remove duplicate tags or hide overlapping bars in Laehrun's Utility Bars.": "两款插件均可显示背包消耗品。若保留 Field Kit，请在 Laehrun's Utility Bars 中移除重复标签或隐藏重叠动作条。",
    'Both can show who is missing a buff you can give. DaylightUI can still remind you about your own missing buffs.': '两者均可显示队友缺失的 Buff；关闭后 DaylightUI 仍会继续提醒你自己缺失的 Buff。',
    'Both can show your forms, stances, or auras. Showing the DaylightUI stance bar here sets it to always show when you have forms.': '两者均可显示形态、姿态或光环；在此显示 DaylightUI 姿态条会将其设为“拥有形态时始终显示”。',
    'Both disabled': '两者均已关闭',
    'Both enabled': '两者同时启用',
    'Buff': 'Buff',
    'Buff Back: %s': '回敬 Buff：%s',
    'Buff Reminders': 'Buff 提醒',
    'Buff Thanks': 'Buff 感谢',
    'Buff recipients': 'Buff 目标职业',
    'Buffs lasting 10 minutes or longer': '持续 10 分钟及以上的 Buff',
    'Buffs to thank for': '触发感谢的 Buff',
    'Bullets': '子弹',
    'Cancel': '取消',
    'Cancel bag selection': '取消背包选取',
    'Caster form': '施法形态',
    'Changes the DaylightUI Stance Bar for every character using this UI profile.': '会修改当前 DaylightUI 配置下所有角色的姿态条显示设置。',
    'Charges left: %d': '剩余次数：%d',
    'Cheapest junk: %s%s (%s)': '最便宜的垃圾：%s%s（%s）',
    'Check again': '重新检测',
    'Check bag space': '检查背包空间',
    'Check feature overlaps': '检测功能重叠',
    'Check readiness now': '立即检查就绪状态',
    'Check supplies, durability, and bag space before a group run.': '在进本前检查补给、耐久度与背包空间。',
    'Checklist window': '清单窗口',
    'Choose Pick from bags, then left-click a potion or elixir in your bag. Pick it again to remove it. New items go last in priority.': '点击“从背包选取”后左键点击背包中的药水或药剂即可添加，再次点击则移除。新增物品排在优先级末尾。',
    'Choose Shift, Ctrl, or Alt. Hold it and right-click an item on the bar to exclude it.': '选择 Shift、Ctrl 或 Alt；按住该键并右键点击条上的物品可将其排除。',
    'Choose Utility items out of combat.': '请在脱战状态下选择实用物品。',
    'Choose a buff, then select which classes count toward it.': '先选择一个 Buff，再勾选需要覆盖的职业。',
    'Choose a reminder type before entering IDs. The type tells Field Kit what to check and whether the first ID is a spell or an item.': '输入 ID 前请先选择提醒类型，以便 Field Kit 识别首个 ID 是法术还是物品以及检测方式。',
    'Choose an item from your bags.': '请从背包中选择一件物品。',
    'Choose categories to collapse. Clicking a flyout item makes it the preferred main icon.': '选择要折叠为分组的分类；点击弹出项可将其设为默认主图标。',
    'Choose one blessing per recipient class.': '为每个职业指定一项祝福。',
    'Choose when each reminder appears. Alternatives share one setting.': '设置每项提醒的出现时机，同组可替代技能共享同一设置。',
    'Choose which addon handles each feature. Your choice updates this DaylightUI profile.': '选择每项功能由哪款插件负责，更改会同步更新当前 DaylightUI 配置。',
    'Choose which addon thanks buff casters. Manners keeps its other features.': '选择由哪款插件向 Buff 施法者致谢（Manners 的其他功能会保留）。',
    'Choose which shield to show when none is active. If you have not learned your preferred shield, the first learned shield is used.': '选择未激活护盾时优先提醒的护盾；若尚未学会首选护盾，则使用首个已学会的护盾。',
    'Choose, track, and apply weapon poisons for each hand.': '为主副手选择、监控并一键涂抹武器毒药。',
    'Choosing Field Kit turns off Glowey’s thank-yous. Its other Buff Manners prompts can still appear.': '选择 Field Kit 会关闭 Glowey 的感谢提示，但其余 Buff Manners 提示仍可正常显示。',
    'Class attack range': '按职业攻击射程',
    'Class restricted': '职业不符',
    'Class supplies': '职业补给',
    'Class tools': '职业工具',
    'Cleanses': '驱散技能',
    'Click a destination in a flyout to make it the group’s main button.': '点击弹出菜单中的目的地可将其设为该分组的主按钮。',
    'Click a sample Health or Mana icon to try its alert.': '点击示例生命或法力图标以试用低血/低蓝警报。',
    'Click an action in a flyout to make it the group’s main button.': '点击弹出菜单中的技能可将其设为该分组的主按钮。',
    'Click or press the keybind to apply the selected poison.': '点击或按下快捷键涂抹所选毒药。',
    'Click sample buttons to open flyouts or jump to their settings.': '点击示例按钮可展开弹出菜单或跳转到对应设置。',
    'Click sample buttons to try them or jump to their settings.': '点击示例按钮可试用效果或跳转到对应设置。',
    'Click the buff icon or text outside instances. Field Kit can thank automatically in instances where WoW allows it.': '在副本外点击 Buff 图标或文字发送感谢；在魔兽世界允许的副本环境中，Field Kit 可自动发送感谢。',
    'Click the extra spell icon to buff the caster out of combat. With Buff Back enabled, thank-yous wait for a click in instances too.': '脱战时点击附带的法术图标可为施法者回敬 Buff；开启“回敬 Buff”后，副本内也会等待点击再发送感谢。',
    'Click the sample launcher to open the flyout, then click a form to preview it.': '点击示例启动按钮展开弹出菜单，再点击形态进行预览。',
    'Click the sample launcher to open the flyout, then click a stance to preview it.': '点击示例启动按钮展开弹出菜单，再点击姿态进行预览。',
    'Click to buff yourself': '点击为自己施放 Buff',
    'Click to cast the main-hand imbue.': '点击施放主手武器附魔。',
    'Click to enable this gathering tracking mode.': '点击开启此采集追踪模式。',
    'Click to feed your pet.': '点击喂食宠物。',
    'Click to open or close the aura list.': '点击展开或收起光环列表。',
    'Click to open or close the form choices.': '点击展开或收起形态列表。',
    'Click to open or close the shield list.': '点击展开或收起护盾列表。',
    'Click to open or close the stance choices.': '点击展开或收起姿态列表。',
    'Click to show or hide class supplies.': '点击展开或隐藏职业补给。',
    'Click to use this item': '点击使用此物品',
    'Close': '关闭',
    'Closed': '已关闭',
    'Coin icons': '货币图标',
    'Collapse grouped bar to one icon': '将分组条折叠为单个图标',
    'Collapsed bar': '折叠单图标',
    'Collapsed mode uses flyout direction out of combat and bar orientation in combat.': '折叠模式脱战时按弹出方向展开，战斗中按条排列方向展开。',
    'Collapsed trigger icon': '折叠触发图标',
    'Colored text': '彩色文字',
    'Common (white)': '普通（白色）',
    'Configure': '设置',
    'Consumable Bar': '消耗品条',
    'Consumable buff': '消耗品 Buff',
    "Consumable buff — Enter the item ID (2459 for Swiftness Potion), or enter the item ID and buff spell ID separated by a comma (2459,2379 to specify its Speed buff). Use the second number when the buff you want differs from the item's use spell.": '消耗品 Buff — 输入物品 ID（如迅捷药水 2459），或用逗号分隔物品 ID 与 Buff 法术 ID（如 2459,2379 指定加速 Buff）。当目标 Buff 与物品使用法术不同时，请填写第二个数字。',
    'Consumable keybinds follow bar slots as your bag contents change.': '消耗品条的快捷键绑定在槽位上，随背包物品变化自动更新。',
    'Content': '满足',
    'Controls the click-to-send prompt. Automatic messages in instances use the feature’s main switch.': '控制点击发送提示条的显示时机；副本内自动感谢仍受本功能主开关控制。',
    'Counter': '计数器',
    'Counter font': '计数器字体',
    'Counter horizontal offset': '计数器水平偏移',
    'Counter text color': '计数器文字颜色',
    'Counter text size': '计数器字号',
    'Counter vertical offset': '计数器垂直偏移',
    'Counts usable arrows or bullets for your equipped ranged weapon.': '统计当前已装备远程武器可用的箭矢或子弹数量。',
    'Crippling Poison': '减速药膏',
    'Ctrl': 'Ctrl',
    'Cursor horizontal offset': '鼠标水平偏移',
    'Cursor text size': '鼠标文字大小',
    'Cursor vertical offset': '鼠标垂直偏移',
    'Custom message': '自定义消息',
    'Custom reminders': '自定义提醒',
    'DaylightUI': 'DaylightUI',
    'DaylightUI Stance Bar visibility': 'DaylightUI 姿态条显示时机',
    'DaylightUI-locked items and items in equipment sets are protected from deletion.': 'DaylightUI 背包中锁定的物品与装备方案内的物品均受保护，不会被删除。',
    'Deadly Poison': '致命药膏',
    'Default': '默认',
    'Delete': '删除',
    'Delete selected': '删除所选项',
    'Delete…': '删除…',
    'Demon summons': '恶魔召唤',
    'Dim this display out of combat. Hover over it for full opacity.': '脱战时降低不透明度，鼠标悬停时恢复完全不透明。',
    'Discard rules': '丢弃规则',
    'Dispel allies, shackle your focus, and keep track of Sacred Candles.': '驱散盟友、束缚焦点目标，并监控神圣蜡烛余量。',
    'Display': '显示',
    'Display style': '显示样式',
    'Distance bands': '按距离分段',
    'Distance units': '距离单位',
    'Down': '下',
    'Drag': '拖动',
    'Drag Buff Reminders': '拖动 Buff 提醒',
    'Drag a potion or elixir from your bags here to add it to Utility priorities.': '将背包中的药水或药剂拖至此处，即可加入实用优先级列表。',
    'Drag an item from your bags onto the bar or use Pick from bags. Utility items appear after automatic items in the order you add them. Pick a utility item again to remove it.': '将背包中的物品拖到条上或点击“从背包选取”。实用物品会按添加顺序排在自动物品之后，再次选取即可移除。',
    'Drag the launcher or checklist window with either mouse button to save its position.': '用左键或右键拖动启动图标或清单窗口即可保存位置。',
    'Drag the preview with either mouse button.': '用鼠标左键或右键拖动预览。',
    'Drag the sample bar with either mouse button to save its position.': '用鼠标左键或右键拖动示例条即可保存位置。',
    'Drag the unlocked button with the left or right mouse button.': '解锁状态下可用左键或右键拖动按钮。',
    'Drag the unlocked prompt with either mouse button.': '解锁后可用左键或右键拖动提示条。',
    'Drag with either mouse button. Lock the bar to feed your pet.': '用鼠标左键或右键拖动；锁定后方可点击喂食宠物。',
    'Drag with either mouse button. Lock the button to use items.': '用鼠标左键或右键拖动；锁定后方可点击使用物品。',
    'Drag with either mouse button. Lock the icons to cast buffs.': '用鼠标左键或右键拖动；锁定后方可点击施放 Buff。',
    'Drink': '饮水',
    'Drop item here': '将物品拖至此处',
    'Druid Form Switcher': '德鲁伊形态切换器',
    'Druid Form Switcher is available only to Druids.': '德鲁伊形态切换器仅德鲁伊可用。',
    'Dungeon Prep': '副本整备检查',
    'Dungeon Prep checklist': '副本整备清单',
    'Durability: %s / %s': '耐久度：%s / %s',
    'Each button applies the selected poison to its own weapon.': '每个按钮分别将所选毒药涂抹到对应武器上。',
    'Each form and the travel shortcut can have their own keybind.': '每个形态与旅行快捷键均可单独绑定按键。',
    'Each hand keeps its own keybind when you change poisons.': '切换毒药种类时，主副手快捷键会保持不变。',
    'Each hand uses the highest rank of its selected poison in your bags. Assignments update after combat.': '主副手自动使用背包中最高等级的对应毒药，更改将在脱战后生效。',
    'Each stance can have its own keybind.': '每个姿态均可单独绑定按键。',
    'Earth Shield': '大地之盾',
    'Earth totem': '大地图腾',
    'Embedded horizontal offset': '嵌入水平偏移',
    'Embedded vertical offset': '嵌入垂直偏移',
    'Enable Dungeon Prep': '启用副本整备检查',
    'Enable Loot Helper': '启用拾取助手',
    'Enable the Utility slot and drag a potion or elixir from your bags onto Quick Heal, or use Pick from bags. If the bar is empty, unlock its position to show the slots. New items go last in priority. Pick an item again to remove it.': '启用实用槽位后，可将背包中的药水/药剂拖到应急治疗上，或点击“从背包选取”。若当前为空，请先解锁位置以显示槽位。新增物品排在优先级末尾，再次选取即可移除。',
    'Enter item ID, enchant ID.': '请输入 物品ID, 附魔ID。',
    'Enter item ID, optional aura spell ID.': '请输入 物品ID, 可选光环法术ID。',
    'Enter one buff name or spell ID.': '请输入一个 Buff 名称或法术 ID。',
    'Enter valid spell IDs.': '请输入有效的法术 ID。',
    'Epic (purple)': '史诗（紫色）',
    'Exclude with right-click': '右键排除修饰键',
    'Excluded destinations': '已排除的目的地',
    'Excluded items': '已排除物品',
    'Exit binding mode': '退出绑定模式',
    'Expiry warnings': '过期提醒',
    'Fade out of combat': '脱战时淡出',
    'Faded opacity (%)': '淡出透明度（%）',
    'Faded opacity is 0%.': '淡出透明度为 0%。',
    'Feature overlaps': '功能重叠检测',
    'Features': '功能总览',
    'Field Kit Buff Reminders': 'Field Kit Buff 提醒',
    'Field Kit Consumable Bar': 'Field Kit 消耗品条',
    'Field Kit Loot Helper': 'Field Kit 拾取助手',
    'Field Kit Target Range': 'Field Kit 目标距离',
    'Field Kit enabled': '已启用 Field Kit',
    'Field Kit: Hover over a Field Kit button and press a key. Press Escape to finish.': 'Field Kit：将鼠标移至 Field Kit 按钮并按下按键即可绑定，按 Esc 完成。',
    'Field Kit: Keybinding mode ended.': 'Field Kit：按键绑定模式已结束。',
    'Find low-value items and protect what you want to keep.': '查找背包中的低价值物品，并保护你想保留的物品。',
    'Finish moving': '完成移动',
    'Fire totem': '火焰图腾',
    'Flash missing buff icons': '缺失 Buff 图标闪烁',
    'Floating text': '独立浮动文字',
    'Flyout close delay (seconds)': '弹出关闭延迟（秒）',
    'Flyout direction': '弹出方向',
    'Flyouts': '弹出菜单',
    'Flyouts expand into a flat bar during combat.': '战斗中弹出菜单会自动展开为平铺动作条。',
    'Focus crowd control': '焦点控场',
    'Font': '字体',
    'Font for floating, embedded, and cursor range. General follows DaylightUI’s selected font.': '用于浮动、嵌入和鼠标距离文字的字体。“常规”将跟随 DaylightUI 的全局字体。',
    'Food': '食物',
    'Food close to your pet’s level gives more happiness.': '等级越接近宠物的食物回复的快乐度越多。',
    'Food icons and the happiness meter are hidden.': '食物图标与快乐度条均已隐藏。',
    'For hostile units, green means in range. Hunters show orange in melee and red where neither attack reaches.': '对敌对目标，绿色表示在射程内；猎人处于近战范围显示橙色，远近皆不可及显示红色。',
    'Forms': '形态',
    'Free bag slots': '背包剩余空位',
    'Free slots to keep': '预留空位数',
    'Free slots: ': '剩余空位：',
    'Gathering reminders only appear for learned tracking spells. If both are enabled, either active mode satisfies the reminder.': '采集追踪提醒仅对已学会的追踪技能生效；两者同时开启时，激活任一追踪即视为满足。',
    'General follows your DaylightUI font.': '“常规”跟随 DaylightUI 全局字体。',
    'General tools': '通用工具',
    'Gray and soulbound items use vendor value.': '灰色与灵魂绑定物品使用商店售价。',
    'Group %d: ': '分组 %d：',
    'Group aspect': '猎人守护',
    'Group buff preview': '团队 Buff 预览',
    'Grouped bar': '分组弹出条',
    'Grouped categories': '分组折叠分类',
    'Groups only': '仅分组',
    'Grow toward': '延伸方向',
    'Happiness unavailable': '无法获取快乐度',
    'Happy': '快乐',
    'Healing potions': '治疗药水',
    'Health threshold': '生命值阈值',
    'Healthstones': '治疗石',
    'Healthstones and mana gems': '治疗石与法力宝石',
    'Hearthstone': '炉石',
    'Hidden': '隐藏',
    'Hidden in combat': '战斗中隐藏',
    'Hidden out of combat': '脱战时隐藏',
    'Hide bar during combat': '战斗中隐藏',
    'Hide collapsed icon when empty': '为空时隐藏折叠图标',
    'Hide preview': '隐藏预览',
    'Hide soulbound items': '隐藏灵魂绑定物品',
    'Hide the Battle Shout or Commanding Shout reminder when you lack rage. The reminder still follows your combat visibility setting.': '怒气不足时隐藏战斗怒吼或命令怒吼提醒（仍遵循战斗显示时机设置）。',
    'Hide when everyone is buffed': '全员已加满时隐藏',
    'Higher of vendor and auction': '商店价与拍卖价取高',
    'Highest available': '取全部可用来源最高价',
    'Highlight Quick Heal at low health': '低血量时高亮应急治疗',
    'Highlight Quick Heal at low mana': '低法力时高亮应急治疗',
    'Hold the selected key and right-click an item on the bar to exclude it. If you do this in combat, the button is removed after combat. To allow an item back, check its row and click Delete selected. It will appear again when you carry it and its category is enabled.': '按住所选修饰键并右键点击条上的物品即可将其排除（战斗中操作将在脱战后移除）。勾选下方对应条目并点击“删除所选项”即可重新显示。',
    'Hold the selected modifier and right-click a spell to exclude it. Check its row below and select Restore selected to bring it back.': '按住所选修饰键并右键点击法术可将其排除。勾选下方对应条目并点击“恢复所选项”即可恢复。',
    'Horizontal': '水平',
    'Hover or click to open the form choices.': '悬停或点击展开形态列表。',
    'Hover or click to open the stance choices.': '悬停或点击展开姿态列表。',
    'Hover or click to open the travel groups.': '悬停或点击展开传送分组。',
    'Hover or click to open the utility groups.': '悬停或点击展开实用分组。',
    'Hover over a button and press a key, or press Escape to exit.': '将鼠标移到按钮上并按下按键即可绑定，按 Esc 退出。',
    'Hover to choose a shield.': '悬停选择护盾。',
    'Hover to choose another aura.': '悬停选择其他光环。',
    'Hover to open the form choices.': '悬停展开形态列表。',
    'Hover to open the stance choices.': '悬停展开姿态列表。',
    'Hover to open the travel groups.': '悬停展开传送分组。',
    'Hover to open the utility groups.': '悬停展开实用分组。',
    'How to thank': '感谢方式',
    'Icon bar': '图标条',
    'Icon size': '图标大小',
    'Icon spacing': '图标间距',
    'Icon theme': '图标主题',
    'Icons before wrapping': '每行图标上限',
    'If the selected addon is missing or has no price, uses vendor value. Highest available checks all three addons.': '若所选插件未安装或无报价，则回退至商店售价；“取全部可用来源最高价”会综合查询三款拍卖插件。',
    'In Collapsed mode, this controls where the items appear.': '在折叠模式下，此项控制展开物品的方向。',
    'In combat': '战斗中',
    'Include caster name in chat': '在聊天中包含施法者名字',
    'Include class-restricted gear': '包含本职业不可用装备',
    'Include food, potions, and bandages': '包含食物、药水与绷带',
    'Include items with no vendor value': '包含无售卖价值的物品',
    'Includes these consumables in discard suggestions, subject to the quality limit.': '在品质上限内将此类消耗品纳入丢弃建议。',
    'Inside target frame': '嵌入目标框体',
    'Installed addons checked: %d.': '已检测的已安装插件数：%d。',
    'Instant Poison': '速效药膏',
    'Item %d': '物品 %d',
    'Item categories': '物品分类',
    'Item name unavailable': '无法获取物品名称',
    'Junk': '垃圾',
    'Keep the button visible out of combat even when you have more free slots than your target.': '即使剩余空位高于目标值，脱战时也保持显示该按钮。',
    'Keybind: %s': '快捷键：%s',
    'Keybinding mode active': '按键绑定模式已开启',
    'Keybindings': '快捷键',
    'Keybinds stay with their actions when the layout or spell rank changes.': '布局或法术等级变化时，快捷键仍会绑定到对应技能。',
    'Launcher icon': '启动图标',
    'Layout': '布局',
    'Learn a Teleport or Portal spell to fill the bar.': '学会传送或传送门法术后会自动填充此条。',
    'Learn a form to fill the switcher.': '学会形态后会自动填充此切换器。',
    'Learn a stance to fill the switcher.': '学会姿态后会自动填充此切换器。',
    'Leave buffs on Default to follow the duration setting automatically. With the 10-minute filter, all detected buffs lasting at least 10 minutes qualify. Use Always thank or Never thank for exceptions. Ranks and group versions share a rule.': '保持“默认”将自动遵循持续时间过滤规则（10 分钟过滤对所有持续至少 10 分钟的 Buff 生效）；可通过“始终感谢”或“从不感谢”设置例外。同技能的不同等级与群体版本共用同一规则。',
    'Left': '左',
    'Left or top end': '左端或顶端样式',
    'Left-click again to delete this stack.': '再次左键点击删除此组物品。',
    'Left-click or right-click and drag to move.': '左键或右键拖动即可移动。',
    'Left-click the buff icon or text to thank the caster. Right-click to dismiss.': '左键点击 Buff 图标或文字感谢施法者，右键忽略。',
    'Left-click to apply to the selected weapon slot.': '左键点击涂抹到所选武器槽位。',
    'Left-click to cast.': '左键点击施放。',
    'Left-click to check readiness. Right-click to close results.': '左键检查整备状态，右键关闭结果。',
    'Left-click to open or close the bar': '左键点击展开或收起消耗品条',
    'Left-click to use on yourself.': '左键点击对自己使用。',
    'Left-click twice to delete this stack.': '连续左键点击两次删除此组物品。',
    'Lightning Shield': '闪电之盾',
    'Loaded with no known overlap: %s.': '已加载且无已知冲突：%s。',
    'Lock Dungeon Prep positions': '锁定副本整备位置',
    'Lock Loot Helper position': '锁定拾取助手位置',
    'Lock Quick Heal position': '锁定应急治疗位置',
    'Lock bar position': '锁定条位置',
    'Lock floating text position': '锁定浮动文字位置',
    'Lock group buff icon position': '锁定团队 Buff 图标位置',
    'Lock prompt position': '锁定提示条位置',
    'Lock quick-delete position': '锁定快速删除按钮位置',
    'Lock reminder position': '锁定提醒位置',
    'Loot Helper': '拾取助手',
    'Loot window': '拾取窗口',
    'Loot worth less': '待拾取物品价值更低',
    'Looting %s  ·  %s': '正在拾取 %s  ·  %s',
    'Low candle warning threshold': '蜡烛不足警告阈值',
    'Low mana alert': '低法力警报',
    'Low shard warning threshold': '碎片不足警告阈值',
    'Low-quality item': '低品质物品',
    'Lowest equipped durability': '最低装备耐久度',
    'MH': '主手',
    'Mage Travel Bar': '法师传送条',
    'Mage Travel is available only to Mages.': '法师传送条仅法师可用。',
    'Mage Travel keybinds stay with their spells when the layout changes.': '布局变化时，法师传送快捷键仍会跟随对应法术。',
    'Magic modifier': '魔法增效',
    'Main hand': '主手',
    'Mana potions': '法力药水',
    'Mana threshold': '法力值阈值',
    'Match the food icons and meter to DaylightUI’s action bars. Custom happiness colors take priority for the fill.': '使食物图标与快乐度条风格匹配 DaylightUI 动作条；自定义快乐度颜色将优先生效。',
    'Maximum suggestion quality': '建议最高品质',
    'Melee range': '按近战范围',
    'Meters': '米',
    'Middle-click to open or close Loot Helper.': '中键点击打开或关闭拾取助手。',
    'Mind-numbing Poison': '麻痹药膏',
    'Minimum Hunter ammunition': '猎人弹药最低阈值',
    'Minimum equipped durability': '装备耐久度最低阈值',
    'Minimum free bag slots': '背包空位最低阈值',
    'Minimum of each class reagent': '职业施法材料最低阈值',
    'Missing': '缺失',
    'Mouse cursor': '鼠标指针',
    'Move on screen': '在屏幕上移动',
    'Never': '从不',
    'Never thank': '从不感谢',
    'Next': '下一页',
    'Next cast: %s': '下一个目标：%s',
    'No active aura': '当前无激活光环',
    'No active shield': '当前无激活护盾',
    'No aura description available.': '暂无光环说明。',
    'No custom reminders yet.': '暂无自定义提醒。',
    'No eligible gray junk with a vendor value.': '没有符合条件且具售卖价值的灰色垃圾。',
    'No excluded destinations.': '暂无已排除的目的地。',
    'No excluded items.': '暂无已排除物品。',
    'No item categories selected.': '未勾选任何物品分类。',
    'No known feature overlaps found.': '未检测到已知的功能重叠。',
    'No maintainable group buffs are available for this class.': '当前职业没有可维护的团队 Buff。',
    'No poison applied.': '未涂抹毒药。',
    'No protected items': '暂无受保护物品',
    'No stance active.': '当前未激活姿态。',
    'No suggestions': '暂无建议',
    'No usable item matches your Quick Heal priorities.': '背包中没有符合应急治疗优先级的可用物品。',
    'No usable slots selected.': '未启用任何可用槽位。',
    'No utility items selected.': '尚未选择任何实用物品。',
    'No vendor value': '无售卖价值',
    'No weapon equipped.': '未装备武器。',
    'None': '无',
    'Numbing Poison': '迟钝药膏',
    'OH': '副手',
    'Occult Poison': '秘法药膏',
    'Off': '关闭',
    'Off hand': '副手',
    'Offer Buff Back': '提供回敬 Buff 按钮',
    'Only checks supported reagents for spells you know.': '仅检查已学会法术所需的受支持施法材料。',
    'Only show in raids or dungeons': '仅在团队或地下城中显示',
    'Only show shouts when you have enough rage': '仅在怒气足够时提醒怒吼',
    'Only show the launcher automatically when a check needs attention while you are grouped and outside an instance. Turn this off to keep the launcher available according to When to show.': '仅在组队且处于副本外并有检查项需处理时自动显示启动图标；关闭后将始终按“显示时机”规则显示。',
    'Open a bar of learned teleports and portals with rune counts.': '展开已学会的传送与传送门快捷条，并显示符文余量。',
    'Open class supplies on mouseover': '鼠标悬停展开职业补给',
    'Open panel when bags are full': '背包满时自动打开面板',
    'Optional buffs': '可选 Buff',
    'Orientation': '排列方向',
    'Other potions, elixirs and flasks': '其他药水、药剂与合剂',
    'Out of combat': '脱战时',
    'Page %d of %d': '第 %d / %d 页',
    'Paladin Aura Switcher': '圣骑士光环切换器',
    'Paladin aura': '圣骑士光环',
    'Parchment note': '羊皮纸便签',
    'Party & Raid Buffs': '小队与团队 Buff',
    'Per reminder': '按各提醒单独设置',
    'Permanently delete %s (quantity %s)?': '确认永久删除 %s（数量 %s）？',
    'Pet Food Bar': '宠物喂食条',
    'Pet Food is available only to Hunters.': '宠物喂食条仅猎人可用。',
    'Pet Food keybinds follow bar slots as your bag contents change.': '宠物喂食条的快捷键绑定在槽位上，随背包食物变化自动更新。',
    'Pet happiness colors': '宠物快乐度配色',
    'Pet level %d · Food item level %d': '宠物等级 %d · 食物物品等级 %d',
    'Pick from bags': '从背包选取',
    'Poisons': '毒药',
    'Poor (gray)': '粗糙（灰色）',
    'Portals': '传送门',
    'Potion': '药水',
    'Power Word: Fortitude': '真言术：韧',
    'Preferred Shaman Shield': '首选萨满护盾',
    'Press a key to bind this button. Backspace clears the binding.': '按下按键以绑定此按钮，按退格键（Backspace）清除绑定。',
    'Preview faded opacity': '预览淡出透明度',
    'Preview flyout': '预览弹出菜单',
    'Preview in combat': '预览战斗中状态',
    'Preview pet happiness': '预览宠物快乐度',
    'Previous': '上一页',
    'Pricing': '估价设置',
    'Priest Utility Bar': '牧师实用条',
    'Priest Utility is available only to Priests.': '牧师实用条仅牧师可用。',
    'Priority %d': '优先级 %d',
    'Protect': '保护',
    'Protected items': '受保护物品',
    'Pulse the icon and flash its border when your health falls below the threshold.': '生命值低于阈值时使图标脉冲并闪烁边框。',
    'Put down the item on your cursor before choosing a Utility item.': '请先放下鼠标上拿取的物品，再选择实用物品。',
    'Put health, mana, and utility items on a compact bar with their own keybinds.': '将生命、法力与实用消耗品集中在紧凑快捷条上，支持独立快捷键。',
    'Quick Delete': '快速删除',
    'Quick Heal': '应急治疗',
    'Quick Heal alert': '应急治疗警报',
    'Quick Heal also skips items excluded from the Consumable Bar. Manage those items on the Consumable Bar page.': '应急治疗也会跳过消耗品条中排除的物品，可在“消耗品条”页统一管理。',
    'Quick Heal and the Consumable Bar share the same modifier key. Hold it and right-click a Quick Heal item to exclude it. Changes made in combat apply after combat. Check an item below and choose Restore selected to allow it again.': '应急治疗与消耗品条共用同一修饰键：按住该键并右键点击应急治疗物品即可将其排除（战斗中操作将在脱战后生效）。勾选下方条目并点击“恢复所选项”即可重新启用。',
    'Quick Heal has its own switch and can stay on when the Consumable Bar is off.': '应急治疗有独立开关，即使关闭消耗品条也可单独保持开启。',
    'Quick Heal keeps the same item assigned during combat.': '战斗中应急治疗按钮会保持当前绑定的物品不变。',
    'Quick Heal priorities': '应急治疗优先级',
    'Quick Heal shares its icon theme with the Consumable Bar.': '应急治疗与消耗品条共用同一套图标主题。',
    'Quick Heal slots': '应急治疗槽位',
    'Range colors': '距离配色',
    'Range text': '距离文字',
    'Range unavailable': '无法获取距离',
    'Ranged': '远程',
    'Rank by stack value': '按整组价值排序',
    'Rare (blue)': '精良（蓝色）',
    'Readiness checks': '整备检查项',
    'Recipes and food or drink with no vendor value are kept out of suggestions.': '无售卖价值的配方以及食物/饮水不会出现在建议中。',
    'Reminder type': '提醒类型',
    'Reminders': '提醒设置',
    'Removed %s from Consumable Bar utility items.': '已将 %s 移出消耗品条实用物品。',
    'Removed %s from Utility priorities.': '已将 %s 移出实用优先级列表。',
    'Replace the class preset shield reminder with a flyout for your learned shields.': '用已学会护盾的弹出切换按钮替换职业预设的护盾提醒。',
    'Requires Druid.': '需要德鲁伊职业。',
    'Requires Hunter.': '需要猎人职业。',
    'Requires Mage.': '需要法师职业。',
    'Requires Paladin.': '需要圣骑士职业。',
    'Requires Priest.': '需要牧师职业。',
    'Requires Rogue.': '需要潜行者职业。',
    'Requires Shaman.': '需要萨满祭司职业。',
    'Requires Warlock.': '需要术士职业。',
    'Requires Warrior.': '需要战士职业。',
    'Restore selected': '恢复所选项',
    'Results display': '结果显示样式',
    'Retry loot after making room': '腾出空间后重试拾取',
    'Right': '右',
    'Right or bottom end': '右端或底端样式',
    'Right-click to use the coating, then click your weapon.': '右键点击使用涂油，再点击对应武器。',
    'Rogue Poison Bar': '潜行者毒药条',
    'Rogue Poison Bar is available only to Rogues.': '潜行者毒药条仅潜行者可用。',
    'Rotate custom messages': '轮换自定义消息',
    'Rune of Portals': '传送门符文',
    'Rune of Teleportation': '传送符文',
    'Sacred Candle reserve: %d': '神圣蜡烛余量：%d',
    'Sacred Candles': '神圣蜡烛',
    'Sample caster': '示例施法者',
    'Save message': '保存消息',
    'Say': '说（普通频道）',
    'Scrolls': '卷轴',
    'Sebacious Poison': '油脂药膏',
    'See which food your pet can eat and optionally show its happiness.': '显示宠物可食用的背包食物，并可选显示宠物快乐度。',
    'See which personal buffs, consumables, or weapon coatings are missing or expiring.': '查看哪些个人 Buff、消耗品或武器涂油缺失或即将过期。',
    'See who’s missing your buffs and cast on the next eligible player out of combat.': '查看哪些队友缺少你的 Buff，并在脱战时一键为下一位队友补 Buff。',
    'See your current stance and switch between learned stances.': '查看当前姿态并在已学会的姿态之间快速切换。',
    'See your target’s estimated distance on the target frame, by the cursor, or in a floating display.': '在目标框体、鼠标旁或独立浮动区显示目标的估算距离。',
    'Separate messages with a semicolon.': '多条消息请用英文分号 ; 分隔。',
    'Set an undead enemy as your focus to cast Shackle Undead without changing targets.': '将亡灵敌人设为焦点，即可在不切换目标的情况下施放束缚亡灵。',
    'Set how many general bag slots you want to keep free. Loot Helper warns when space runs low. Its panel hides during combat and closes when you close your bags. Protect items to keep them out of suggestions. Delete asks for confirmation. No vendor value means a vendor pays zero copper.': '设置希望预留的常规背包空位数。空间不足时拾取助手会发出提醒；面板在战斗中自动隐藏，关闭背包时同步关闭。标记“保护”的物品不会出现在建议中，删除前会弹出确认，无售卖价值即商人收购价为 0 铜。',
    'Set this to zero to skip the check.': '设为 0 表示跳过此项检查。',
    'Settings preview': '设置预览',
    'Shaman Shield Switcher': '萨满护盾切换器',
    'Shield Switcher visibility': '护盾切换器显示时机',
    'Shift': 'Shift',
    'Show Druid Form Switcher': '显示德鲁伊形态切换器',
    'Show Health slot': '显示生命槽位',
    'Show Mage Travel Bar': '显示法师传送条',
    'Show Mana slot': '显示法力槽位',
    'Show Paladin Aura Switcher': '显示圣骑士光环切换器',
    'Show Pet Food bar': '显示宠物喂食条',
    'Show Priest Utility Bar': '显示牧师实用条',
    'Show Quick Heal': '显示应急治疗',
    'Show Quick Heal only in combat': '仅在战斗中显示应急治疗',
    'Show Rogue Poison Bar': '显示潜行者毒药条',
    'Show Shaman Shield Switcher': '显示萨满护盾切换器',
    'Show Utility slot': '显示实用槽位',
    'Show Warlock Utility Bar': '显示术士实用条',
    'Show Warrior Stance Switcher': '显示战士姿态切换器',
    'Show a shared flyout for switching between your learned auras.': '显示一个共用的弹出菜单，用于快速切换已学会的光环。',
    'Show before group runs': '进本前自动提醒',
    'Show buff reminders': '显示 Buff 提醒',
    'Show candle count': '显示蜡烛数量',
    'Show consumable bar': '显示消耗品条',
    'Show discard suggestions': '显示丢弃建议',
    'Show expiry countdown': '显示过期倒计时',
    'Show food icons': '显示食物图标',
    'Show how many Sacred Candles are in your bags. The tooltip always shows the count.': '在图标上显示背包中的神圣蜡烛数量，鼠标提示始终显示。',
    'Show how many Soul Shards and stones you carry. Tooltips show the counts even when the numbers are hidden.': '显示随身携带的灵魂碎片和石头数量，即使隐藏数字，鼠标提示中仍会显示。',
    'Show how many runes you carry on each icon. The spell tooltip always shows the count.': '在图标上显示随身携带的符文数量，法术鼠标提示始终显示。',
    'Show keybinds': '显示快捷键文字',
    'Show pet happiness': '显示宠物快乐度',
    'Show poison stock': '显示毒药库存',
    'Show preview': '显示预览',
    'Show quick-delete button': '显示快速删除按钮',
    'Show range at the cursor': '在鼠标处显示距离',
    'Show rune counts': '显示符文数量',
    'Show shard and stone counts': '显示碎片与石头数量',
    'Show shortage counts': '显示缺少数量',
    'Show spell names': '显示法术名称',
    'Show target range': '显示目标距离',
    'Show the bag count for the assigned poison rank.': '在图标上显示对应等级毒药的背包库存数量。',
    'Show the distance to the unit under your mouse, even without a selected target.': '即使未选中目标，也显示鼠标悬停单位的距离。',
    'Show the time remaining on icons during the expiry warning.': '在过期提醒期间于图标上显示剩余时间。',
    'Show travel shortcut': '显示旅行快捷按钮',
    'Shows at or below your free-slot target. Click twice to delete the cheapest unprotected gray stack with a positive vendor value.': '空位达到或低于目标值时显示；连续点击两次可删除最便宜且有商店售价的未保护灰色堆叠。',
    'Skip druids in Bear Form': '跳过熊形态德鲁伊',
    'Slanted DaylightUI': '斜切 DaylightUI',
    'Slanted action bar': '斜切动作条风格',
    'Slanted themes angle the border and artwork together.': '斜切主题会同步倾斜边框与图标材质。',
    'Some checks are temporarily unavailable.': '部分检查项暂时不可用。',
    'Soul Shard reserve: %d': '灵魂碎片余量：%d',
    'Soul Shards': '灵魂碎片',
    'Spell %d': '法术 %d',
    'Spell IDs separated by | are alternatives: any active alternative satisfies the group. Separate independent reminders with ;. To remove an individual spell or item, check its row and choose Delete selected. Other alternatives stay in place.': '用 | 分隔的法术 ID 互为替代：任一激活即满足该组条件；用 ; 分隔独立提醒。如需删除单项，勾选其行并点击“删除所选项”，其他替代项不受影响。',
    'Spell buff': '法术 Buff',
    'Spell buff — Tracks a buff from a spell you cast. Enter the spell ID, such as 1459 for Arcane Intellect.': '法术 Buff — 监控自己施放法术产生的 Buff。输入法术 ID，例如奥术智慧为 1459。',
    'Spell name font': '法术名称字体',
    'Spell name size': '法术名称字号',
    'Stances': '姿态',
    'Standard bar': '标准平铺条',
    'Stones in bags: %d': '背包中的石头：%d',
    'Straight': '直角',
    'Suggestions': '建议丢弃',
    'Suggests gear with an incompatible class requirement or armor, shield, or weapon proficiency. Trainable proficiencies and higher level requirements do not count as restrictions.': '建议丢弃职业不符或无法习得对应护甲/盾牌/武器熟练度的装备（可学习的熟练度与等级不足不计入限制）。',
    'Summoning ritual': '召唤仪式',
    'Supply Crate': '补给箱',
    'Switch between learned Paladin auras from one flyout.': '通过单个弹出菜单快速切换已学会的圣骑士光环。',
    'Switch between learned elemental shields from one flyout.': '通过单个弹出菜单快速切换已学会的元素护盾。',
    'Switch between learned forms and use one shortcut for travel forms.': '在已学会的形态之间快速切换，并提供一键智能旅行形态按钮。',
    'Target Range': '目标距离',
    'Teleports': '传送',
    'Text size': '文字大小',
    'Thank other players in Say when they buff you.': '当其他玩家为你施放 Buff 时，在“说”频道向其致谢。',
    'Thank players for buffs': '感谢队友加 Buff',
    'Thank you for the buff': '谢谢 Buff',
    'Thank-you prompt': '感谢提示条',
    'Thanks!!': '多谢！！',
    'That key is already bound. Clear it in WoW’s keybindings first.': '该按键已被占用，请先在魔兽世界按键设置中解除绑定。',
    'The bar automatically adds one button per matching item in your bags. Left-click or right-click to use an item. Its icon shows the quantity and cooldown. Use Item categories to choose what appears. New buttons are added after combat.': '此条会自动为背包中每个符合条件的物品生成一个按钮。左键或右键均可使用，图标显示数量与 CD。可在“物品分类”中选择显示类型，新增按钮将在脱战后刷新。',
    'The candle count turns red below this number. Set it to 0 to turn off the warning.': '数量低于此值时数字变为红色，设为 0 则关闭警告。',
    'The collapsed button shows your current form. Select a learned form to switch.': '折叠按钮显示当前形态，点击选择已学会形态即可切换。',
    'The collapsed button shows your current stance. Select a learned stance to switch.': '折叠按钮显示当前姿态，点击选择已学会姿态即可切换。',
    'The collapsed switcher opens on click in combat. The grouped layout becomes a flat bar.': '战斗中折叠切换器需点击展开，分组布局则自动转为平铺条。',
    'The shard count turns red below this number. Set it to 0 to turn off the warning.': '数量低于此值时数字变为红色，设为 0 则关闭警告。',
    'This class has no group-targeted buffs with recipient filters. Paladin blessings use their own assignments.': '当前职业没有可按职业筛选的团队 Buff（圣骑士祝福使用独立分配表）。',
    'This icon tracks the buff only. Its binding does not cast.': '此图标仅监控 Buff，按键绑定不会触发施法。',
    'This setting applies out of combat. In combat, click to open the flyout.': '此设置仅在脱战时生效，战斗中需点击展开弹出菜单。',
    'Time left: %d:%02d': '剩余时间：%d:%02d',
    'Toggle prompt preview': '开关提示条预览',
    'Track Find Herbs': '监控“寻找草药”',
    'Track Find Minerals': '监控“寻找矿物”',
    'Track Soul Shards and open shortcuts for stones, demons, and Ritual of Summoning.': '监控灵魂碎片数量，并提供石头、恶魔召唤与召唤仪式快捷入口。',
    'Track Well Fed': '监控“进食充分”',
    'Track Well-Rested (Cozy Sleeping Bag)': '监控“充分休息”（舒适睡袋）',
    'Track group buffs': '监控团队 Buff',
    'Track only': '仅监控',
    'Track only — Enter a buff name as shown in your client or a spell ID. This reminder has no click action.': '仅监控 — 输入客户端中显示的 Buff 名称或法术 ID，此提醒不可点击施放。',
    'Tracked group buffs': '监控的团队 Buff',
    'Tracks %s.': '监控 %s。',
    'Tracks this buff by spell name.': '按法术名称监控此 Buff。',
    'Tracks this buff without casting.': '仅监控该 Buff，不提供点击施放。',
    'Tracks your deployed totem.': '监控已插下的图腾。',
    'Travel shortcut': '旅行快捷按钮',
    'Turn automatic loot alerts and Quick Delete on or off. Check bag space is always available.': '开关自动拾取提醒与快速删除功能；“检查背包空间”始终可用。',
    'Turn off Field Kit Consumable Bar': '关闭 Field Kit 消耗品条',
    'Turn off Field Kit Quick Delete': '关闭 Field Kit 快速删除',
    'Turn off Field Kit display': '关闭 Field Kit 对应显示',
    'Turn off Field Kit reminders': '关闭 Field Kit 对应提醒',
    'Turn off to drag the floating range with the left mouse button. Turn on to make it click-through.': '关闭后可用左键拖动浮动距离文字；开启后允许鼠标穿透。',
    'Turn off to drag the reminder row. Turn back on to use the buff buttons.': '关闭后可拖动提醒条；重新开启后方可点击补 Buff。',
    'Turning this off stops live tracking. Show preview still lets you position icons and assign keys without casting.': '关闭后停止实时监控，但仍可通过“显示预览”调整图标位置和绑定按键。',
    'Unavailable': '不可用',
    'Uncommon (green)': '优秀（绿色）',
    'Unhappy': '不高兴',
    'Unknown member': '未知成员',
    'Unknown spell': '未知法术',
    'Unlock Quick Heal to move it or assign a key while out of combat.': '脱战时可解锁应急治疗以拖动位置或绑定按键。',
    'Unlock the window to drag it. Field Kit saves its position when you release it.': '解锁后可拖动窗口，松手时 Field Kit 会自动保存位置。',
    'Unlock to move the bar. Grouped and collapsed bars show only the drag handle until you lock them again.': '解锁后可拖动位置；分组条和折叠条解锁期间仅显示拖动手柄，重新锁定后恢复。',
    'Unprotect': '取消保护',
    'Up': '上',
    'Use %s': '改用 %s',
    'Use Aquatic Form while swimming, Travel Form outdoors, or Cat Form otherwise, when learned.': '已学会时：游泳切换水栖形态、室外切换旅行形态、其余情况切换猎豹形态。',
    'Use DaylightUI’s shared action bar look for the quick-delete button.': '为快速删除按钮套用 DaylightUI 动作条外观。',
    'Use DaylightUI’s shared action bar look for these icons.': '为这些图标套用 DaylightUI 动作条外观。',
    'Use Field Kit': '改用 Field Kit',
    'Use action bar theme': '使用动作条主题',
    'Use class presets': '使用职业预设',
    'Use custom happiness colors': '使用自定义快乐度颜色',
    'Use its keybind over a living ally or their unit frame. Otherwise it uses your living friendly target.': '将鼠标悬停在存活盟友或其单位框体上按快捷键即可施放；否则对当前存活友方目标施放。',
    'Use your action bar to apply buffs during combat.': '战斗中请使用动作条补 Buff。',
    'Utility item selection ended.': '已结束实用物品选择。',
    'Utility item selection started. Left-click a potion or elixir in your bags.': '已开始选择实用物品，请左键点击背包中的药水或药剂。',
    'Utility item selection started. Left-click an item in your bags.': '已开始选择实用物品，请左键点击背包中的物品。',
    'Utility items': '实用物品',
    'Utility priority': '实用物品优先级',
    'Value display': '价值显示格式',
    'Vendor': '商店价',
    'Vertical': '垂直',
    'Visibility override': '显示时机覆盖',
    'Warlock Utility Bar': '术士实用条',
    'Warlock Utility is available only to Warlocks.': '术士实用条仅术士可用。',
    'Warlock stones': '术士法术石/治疗石',
    'Warn before expiry (seconds)': '过期前提醒（秒）',
    'Warrior Stance Switcher': '战士姿态切换器',
    'Warrior Stance Switcher is available only to Warriors.': '战士姿态切换器仅战士可用。',
    'Water Shield': '水之护盾',
    'Water totem': '水之图腾',
    'Weapon coating (%s). ': '武器涂油（%s）。',
    'Weapon coating or imbue': '武器涂油/附魔',
    'Weapon coating or imbue — Enter the item ID and temporary enchant ID separated by a comma, then choose the weapon slot. Heavy Weightstone: 3241,21. Dense Weightstone: 12643,1703.': '武器涂油/附魔 — 用逗号分隔物品 ID 与临时附魔 ID，再选择武器槽位。例：重平衡石 3241,21；致密平衡石 12643,1703。',
    'Weapon proficiency unavailable': '无法装备该武器类型',
    'Weapon slot': '武器槽位',
    'Weightstones and sharpening stones': '平衡石与磨刀石',
    'What to say': '感谢话术',
    'When enabled, mana potions use the Mana slot instead of the Health priority list.': '开启后，法力药水会放入法力槽位，不再占用生命优先级列表。',
    'When off, the grouped or collapsed bar expands into a flat row during combat.': '关闭此项时，分组条或折叠条在战斗中会自动展开为平铺单行。',
    'When to show': '显示时机',
    'When to show Druid Form Switcher': '德鲁伊形态切换器显示时机',
    'When to show Mage Travel': '法师传送条显示时机',
    'When to show Priest Utility': '牧师实用条显示时机',
    'When to show Rogue Poison Bar': '潜行者毒药条显示时机',
    'When to show Warlock Utility': '术士实用条显示时机',
    'When to show Warrior Stance Switcher': '战士姿态切换器显示时机',
    'When to show reminders': '提醒显示时机',
    'When to show the prompt': '提示条显示时机',
    'When you have forms': '拥有形态时显示',
    'Which buffs to thank for': '感谢哪些 Buff',
    'While the loot stays open, Field Kit tries one item after a general bag slot is freed. Quest items come first, followed by the most valuable stack.': '拾取窗口保持打开时，每腾出一个常规背包格会自动尝试拾取一件物品，优先任务物品，其次按整组最高价值排序。',
    'Wound Poison': '致伤药膏',
    'Yards': '码',
}


HALO_ZH = {
    ' (locked)': '（已锁定）',
    ' + mouse wheel': ' + 鼠标滚轮',
    ' x for ': ' 份用于 ',
    '%Y-%m-%d %H:%M': '%Y-%m-%d %H:%M',
    '%d discarded': '已丢弃 %d 次',
    '%d unpriced': '%d 项无报价',
    '%d–%d of %d': '第 %d–%d 项（共 %d）',
    '%s added.': '已添加 %s。',
    '%s ended': '%s 已结束',
    '%s from %s': '%s（来自 %s）',
    '%s gained': '获得 %s',
    '%s is already on your list.': '%s 已在列表中。',
    '%s is assigned your %s (%s).': '%s 已分配你的 %s（%s）。',
    '%s is enabled again.': '%s 已重新启用。',
    '%s is targeting you': '%s 正在以你为目标',
    '%s on you': '你身上有 %s',
    '%s used': '已使用 %s',
    '%s used a Healthstone': '%s 使用了治疗石',
    '+%.0f %% Movement': '+%.0f %% 移动速度',
    '+%d %% Movement': '+%d %% 移动速度',
    '+2% Attack & Spell Crit': '+2% 物理与法术爆击',
    '+8% All Stats': '+8% 全属性',
    "-1 uses the target frame's border. 0 hides the border.": '-1 沿用目标框体边框，0 隐藏边框。',
    "0 uses the target frame's size. Limited by row height.": '0 沿用目标框体尺寸，受行高限制。',
    '1 x Gray Dye': '1 份 灰色染料',
    '10 x Dark Leather Belt': '10 份 黑皮腰带',
    '2 x Fine Thread': '2 份 细线',
    '20 x Medium Leather': '20 份 中皮',
    '4 x for Dark Leather Boots': '4 份用于 黑皮战靴',
    "4 x for Hillman's Shoulders": '4 份用于 山地护肩',
    '6 x Medium Leather': '6 份 中皮',
    '6 x for Dark Leather Belt': '6 份用于 黑皮腰带',
    'A wide player card attached to group and raid invitations, requests to join your group, guild invitations and invitations to join a quest started by another player. Shows name, level, class, guild and location with the surrounding zone when available.': '在小队/团队邀请、入队申请、公会邀请及共享任务邀请弹窗旁附带一张宽幅玩家名片，显示姓名、等级、职业、公会及所在位置与周边区域。',
    'Account-wide': '账号通用',
    'Active buffs': '当前 Buff',
    'Active only': '仅激活项',
    'Add ID': '添加 ID',
    'Add a buff by spell ID': '按法术 ID 添加 Buff',
    "Add a light that moves around the item. Motion effects must be enabled in Daylight's appearance settings.": '在物品边缘添加流动光效（需在 Daylight 外观设置中开启动效）。',
    'Add a spell to track it in your group. DaylightUI detects missing buffs automatically.': '添加要在队伍中监控的法术，DaylightUI 会自动检测缺失的 Buff。',
    'Add buff by ID': '按 ID 添加 Buff',
    'Add current buff': '添加当前 Buff',
    'Add notification': '添加提醒',
    'Add spell': '添加法术',
    "Additional arrows mark your selected enemy when at least two rows are visible. Uses DUI's nameplate arrow art.": '当至少显示两行敌人时，使用额外箭头标记当前选中敌人（采用 DUI 姓名板箭头样式）。',
    'Aegis Matrix': 'Aegis 护盾矩阵',
    'After you rest at a campfire, a banner shows which buffs you received.': '在营火旁休息后，通过横幅提示你获得的营火增益。',
    'All Resistances': '全抗性',
    'All Stats': '全属性',
    'All categories': '全部分类',
    'All classes': '全部职业',
    'All on cooldown': '全部冷却中',
    'All ready': '全部就绪',
    'All stock': '全部库存',
    'Allow this item in suggestions again.': '允许此物品重新出现在丢弃建议中。',
    'Also show your active debuffs that are not on this list.': '同时显示不在此列表中的当前 Debuff。',
    'Always protected': '始终受保护',
    'Always show': '始终显示',
    'Angled bar end': '斜角血条末端',
    'Animated Glow': '动态发光',
    'Announce Camp Benefits': '播报营火增益',
    'Announce camp benefits': '播报营火增益',
    "Applies only to this entry. Inherit group uses the group's combat rule; Always permits both combat states. Other visibility rules, including forms and buff state, still apply.": '仅对此条目生效。“沿用分组”使用所在分组的战斗规则；“始终”在战斗内外都允许显示。其他显示规则（如形态、Buff 状态）仍生效。',
    'Apply rule when': '规则生效条件',
    'Arcane Brilliance': '奥术光辉',
    'Armor, stats and resistances': '护甲、属性与抗性',
    'Assumed ready': '视为就绪',
    'At 0% recommendations use stack value only. The cheapest known stack is always among the suggestions.': '设为 0% 时仅按整组价值推荐，已知最便宜的堆叠始终会出现在建议中。',
    'At 0%, no speed lines appear.': '设为 0% 时不显示速度线。',
    "At and above the sound threshold, the pulse and speed lines stay active while measured speed matches the current stacks. They stop below the threshold, when speed drops or on entering combat. Respects Daylight UI's animation setting.": '达到或超过音效触发层数且实测移速与当前层数匹配时，脉冲与速度线持续生效；低于阈值、移速下降或进入战斗时停止。遵循 DaylightUI 动画设置。',
    'At least (>=)': '不少于 (>=)',
    'At most (<=)': '不超过 (<=)',
    'At the character bank, a category right-click requests all eligible deposits or withdrawals at once. For account bank transfers, guild bank deposits, trade offers, mail attachments and vendor sales, each stack follows as soon as the game allows.': '在个人银行中，右键分类会一次性存取全部符合条件的物品；对于账号银行、公会银行、交易、邮件附件与商人售卖，将在游戏允许时逐组依次处理。',
    'Auction price source': '拍卖行价格来源',
    'Automatic compares all sources and uses the newest dated price. Undated prices are fallbacks; Auctionator dates have day precision. A selected source is used exclusively. HALO controls auction and turn-in tooltip lines, including when the price source is None.': '“自动”会比较所有来源并取最新日期的报价（无日期报价作为兜底，Auctionator 精确到天）；指定单一来源则仅用该来源。即使价格来源选“无”，拍卖与上交提示行仍由 HALO 控制。',
    'Automatic offer disabled': '已关闭自动放石',
    'Automatic targeting is unavailable on this client. Cast from your action bar.': '当前客户端无法自动选中目标，请从动作条手动施放。',
    'Automatic targeting unavailable': '无法自动选中目标',
    'Automatically offer your strongest available Healthstone when trading outside combat.': '脱战交易时自动将背包中最强的一颗治疗石放入交易栏。',
    'Away from me': '背向我',
    'Bag highlight preview': '背包高亮预览',
    'Bag highlights': '背包高亮',
    'Bags 20': '背包 20',
    'Bags 24, Bank 40': '背包 24，银行 40',
    'Bags, bank and mail': '背包、银行与邮箱',
    'Bar displays': '血条显示',
    'Blessing of Freedom': '自由祝福',
    'Blessing of Kings': '王者祝福',
    'Blessing of Light': '光明祝福',
    'Blessing of Might': '力量祝福',
    'Blessing of Protection': '保护祝福',
    'Blessing of Salvation': '拯救祝福',
    'Blessing of Sanctuary': '庇护祝福',
    'Blessing of Wisdom': '智慧祝福',
    'Boss defeated: %s': '首领已击败：%s',
    'Buff collection': 'Buff 集合',
    'Buff collections': 'Buff 集合',
    'Buff for Buff': '互加回 Buff',
    'Buff on me': '自身获得 Buff',
    'Buff spell ID': 'Buff 法术 ID',
    'Buffs appear when you need one or can give one to someone in your group. Click to cast or choose a player to whisper. Outside combat, drag a section heading to move the list. Click × to turn the list off and use Show raid buffs to turn it back on. Selected cooldowns show their readiness. Each spell defaults to Both. Choose Party or Raid to show it only in that group type. By default, the list is hidden while you rest in a capital city or inn, ride a mount, or fly. Try Solo and Group in the preview, or open Status colors to see what each color means.': '当你需要 Buff 或可为队友补 Buff 时会自动显示。点击即可施放或选择玩家密语请求。脱战时可拖动分组标题移动列表；点击 × 可关闭，并通过“显示团队 Buff”重新开启。已选冷却技能会显示就绪状态。每项法术默认同时适用于小队和团队，也可单独限定。默认在主城/旅店休息、骑乘或飞行时隐藏。可在预览中切换单人/队伍查看效果，或打开状态配色了解各颜色含义。',
    'By remaining health': '按剩余生命值',
    'By role': '按职责',
    'CLASS UNKNOWN': '职业未知',
    'Camp Benefits gained': '获得营火增益',
    'Camp Buffs after 1 min': '休息 1 分钟后可获营火 Buff',
    'Campfire Benefits Tooltip': '营火增益提示',
    'Campfire banner': '营火增益横幅',
    'Campfire benefits tooltip': '营火增益鼠标提示',
    'Campfire tooltip': '营火提示',
    'Cast from your action bar': '请从动作条施放',
    'Catalog': '目录',
    'Category right-click': '分类右键批量操作',
    'Center each row': '每行居中对齐',
    'Channel estimate active': '引导伤害估算已启用',
    'Channel forecast disabled': '引导伤害预测已关闭',
    'Channel style': '引导样式',
    'Choose a bag stack to discard when an item cannot be looted. The preview uses sample items.': '当背包满导致物品无法拾取时，挑选一组背包物品丢弃（预览使用示例物品）。',
    'Choose a blessing for %s': '为 %s 选择祝福',
    'Choose buffs': '选择 Buff',
    'Choose frames': '选择框体',
    'Choose frames for this profile. Switch a frame off to restore its original layout.': '为此配置选择需要镜像的框体，关闭开关可恢复原始布局。',
    'Choose groups': '选择分组',
    'Choose notifications': '选择提醒项',
    'Choose one or more classes on the right side of Find a group. Class and role filters work together.': '在“查找队伍”右侧勾选一个或多个职业，职业筛选与职责筛选可同时生效。',
    'Choose profile': '选择配置方案',
    'Choose where HALO looks up recipes and materials.': '选择 HALO 查询配方与材料的数据来源。',
    'Choose which cooldown icons appear in or out of combat.': '选择哪些冷却图标在战斗中或脱战时显示。',
    'Choose which hidden items, learned preferences and drop history this character uses. Each memory keeps its own records.': '选择当前角色使用哪一份隐藏物品、学习偏好与丢弃历史记录，每份记忆独立保存。',
    'Class for spell #%d': '法术 #%d 所属职业',
    'Class spells': '职业法术',
    'Classic ring': '经典圆环',
    'Clear Recent when closing the bag': '关闭背包时清空“最近拾取”',
    "Clear this item's learned rating for the selected memory.": '清除所选记忆中该物品的学习评分。',
    'Click Thanks for Buff to whisper the giver.': '点击“感谢 Buff”向施法者发送密语。',
    'Click a placed icon and use a + to link another. Right-click and drag to move a single icon.': '点击已放置的图标并按 + 可串联另一个图标；右键拖动可移动单个图标。',
    'Click a spell to simulate returning the buff.': '点击法术以模拟回礼施放 Buff。',
    'Click the spell to open the player list.': '点击法术展开玩家列表。',
    'Click to select or deselect. You can select multiple classes.': '点击选中或取消，支持多选职业。',
    'Click to target %s and return the buff.': '点击选中 %s 并回礼补 Buff。',
    'Click to target the giver and cast the buff. Hover a gray button to see why it is blocked. Paladins choose a learned blessing. Move the card with /dui unlock.': '点击选中施法者并回礼补 Buff，悬停灰色按钮可查看无法施放原因；圣骑士可自选已学会的祝福。输入 /dui unlock 移动卡片。',
    'Close recent group after close bag': '关包后收起最近拾取分组',
    'Collections': '集合',
    "Colors the pattern's lines, dots and soft halo, plus the translucent body in missing health. With Solid selected, colors the entire indicator.": '设置纹理线条、圆点、柔光及缺血区半透明主体的颜色；选“纯色”时将填充整个指示器。',
    'Combat status': '战斗状态',
    'Combat visibility': '战斗显示规则',
    'Combo %d/5': '连击点 %d/5',
    'Configure HALO target list': '设置 HALO 目标列表',
    'Configure HoT prediction': '设置 HoT 治疗预测',
    'Configure and preview Epic Plainsrunning': '设置并预览史诗平原奔行',
    'Configure and preview Healthstone trade': '设置并预览治疗石交易',
    'Configure and preview raid buffs': '设置并预览团队 Buff',
    'Configure and preview return buffs': '设置并预览互加回 Buff',
    'Configure damage font startup': '设置启动伤害字体',
    'Configure invitation information': '设置邀请扩展名片',
    'Configure item tooltips': '设置物品数据提示',
    'Configure missing buffs': '设置缺失 Buff',
    'Configure nameplate threat lead': '设置姓名板仇恨领先',
    'Configure target list': '设置目标列表',
    'Configure target list threat lead': '设置目标列表仇恨领先',
    'Configure target threat lead': '设置目标仇恨领先',
    'Confirmed discards, newest first. Values are estimates for the whole stack at the time of the discard.': '已确认丢弃记录（按最新排序），价值为丢弃当时的整组估算价。',
    'Consumable used': '已使用消耗品',
    'Could not save the spell selection.': '无法保存法术选择。',
    'Count comparison': '数量比较',
    'Craft cost': '制作成本',
    'Craft profit (%d%% AH fee)': '制作利润（含 %d%% 拍卖行税）',
    'Craft profit (5% AH fee)': '制作利润（含 5% 拍卖行税）',
    'Crafting information': '专业制作信息',
    "Craftsman's Writ": '工匠文书',
    "Craftsman's Writs": '工匠文书',
    'Crate': '补给箱',
    'Crate + ': '补给箱 + ',
    'Crate + Medium Leather': '补给箱 + 中皮',
    'Crate fillings': '补给箱填充物',
    'Critical Strike Chance': '爆击几率',
    'Crosshatch': '交叉网纹',
    'Current target': '当前目标',
    'DUI accent': 'DUI 强调色',
    'Damage font at startup': '启动时预设伤害字体',
    'Dark Leather Belt': '黑皮腰带',
    'Darkens the edge where the segment ends. At 0% the line is hidden.': '加深分段末端的边界阴影，设为 0% 时隐藏边界线。',
    'Data Tooltip': '数据鼠标提示',
    'Date': '日期',
    'Daylight target list': 'Daylight 目标列表',
    'Daylight · name tab': 'Daylight · 名称标签',
    'Debuff on me': '自身受到 Debuff',
    'Descending order': '降序排列',
    'Details': '详情',
    'Diagonal lines': '斜纹',
    'Discarded': '已丢弃',
    'Discarding a stack favors suggesting that item again. Other visible candidates are counted as kept.': '丢弃某组物品会提高该物品下次被优先建议的权重，其余同时显示的候选项则记为保留。',
    'DoT style': 'DoT 样式',
    'Dots': '圆点',
    'Drag the six dots to change priority. Spells at the top take precedence when slots are full. Use each spell’s menu to include other players’ casts or show a dim icon while the effect is missing.': '拖动六点手柄可调整优先级，槽位已满时靠上的法术优先显示。可通过法术菜单包含他人施放的效果，或在效果缺失时显示暗淡图标。',
    'Drag this icon into the layout.': '将此图标拖入布局。',
    'Drag to change spell priority': '拖动以调整法术优先级',
    'Drag to move this icon.': '拖动以移动此图标。',
    'Drop': '丢弃',
    'Druid level 10 required.': '需要 10 级以上德鲁伊。',
    'During combat, cast the return buff from your action bar.': '战斗中请通过动作条手动回礼补 Buff。',
    "Each row closes its gaps independently and centers the visible icons on the group's middle. Row heights and left-to-right order stay fixed. Uses the group's spacing. The editor shows all saved slots; the live layout closes hidden icons.": '每行独立收拢空隙，并将可见图标沿分组中轴居中；行高与左右顺序保持不变，沿用分组间距。编辑器显示全部已保存槽位，实战布局会自动收拢隐藏图标。',
    'Edge shadow': '边缘阴影',
    'Enable Loot Triage': '启用拾取分流',
    'Enable the message, combat text and Top stream for a preview.': '开启提醒条目、战斗文字与顶部信息流即可预览效果。',
    'Ended': '已结束',
    'Enemy': '敌对',
    'Enter a positive numeric ID.': '请输入正整数 ID。',
    'Enter a valid spell ID.': '请输入有效的法术 ID。',
    'Enter spell ID': '输入法术 ID',
    'Enter the spell ID to add.': '输入要添加的法术 ID。',
    'Epic Plainsrunning': '史诗平原奔行',
    'Epic Plainsrunning is available on Tauren characters on Forever.': '史诗平原奔行仅适用于 Forever 服务器上的牛头人角色。',
    'Exact name unavailable': '无法获取精确姓名',
    'Exactly (=)': '等于 (=)',
    'Example item - sample quantities and prices': '示例物品 - 示例数量与价格',
    'Example: slot 1 is occupied. One Healthstone goes into slot 2. You confirm the trade yourself.': '示例：1 号槽已占用，一颗治疗石会自动放入 2 号槽，由你亲自确认交易。',
    'Excluded from suggestions': '已从建议中排除',
    'Extend the current health fill by the healing left from Renew, Rejuvenation and Regrowth, including estimates shared by compatible group members. Only when the healing would overflow, the full indicator slides back into the bar. Example: 50% health plus 20% healing spans 50–70%; 90% plus 20% spans 80–100%. Clear lines mark the start and end of the complete HoT area, even when it overlaps health. Color, opacity and pattern apply to all supported health bars.': '在当前血量后延伸显示恢复、回春术与愈合的剩余治疗量（包含兼容队友共享的估算）。仅在治疗溢出时整体向左回缩进血条内：例如 50% 血 + 20% 治疗显示在 50–70%，90% 血 + 20% 治疗显示在 80–100%。起止细线可清晰标出完整 HoT 区间（即使与血条重叠）。颜色、透明度与纹理应用于所有支持的血条。',
    'Favor returned': '已回礼补 Buff',
    'Find item by name or ID': '按物品名或 ID 查找',
    'Fiordy invites you to a group.': 'Fiordy 邀请你加入队伍。',
    'Follow the Daylight accent or choose a color for suggested stacks.': '跟随 Daylight 强调色，或为建议丢弃的堆叠指定自定义颜色。',
    "For Tauren on Forever. Each stack adds 2% movement speed, up to 30 stacks. Appears only when Plainsrunning beats your other movement bonuses and the measured movement speed reaches the full stack bonus: 30 stacks require 160% speed. Slower movement in stealth or water and standing still hide the display. The column mirrors Aegis's position and size; with Aegis off it appears on the right. Combat, mounts and death hide the display.": '适用于 Forever 牛头人。每层提升 2% 移动速度，最高 30 层。仅当平原奔行高于其他加速效果且实测移速达到对应层数加成（30 层需 160% 移速）时显示；潜行、游泳减速、静止、战斗、骑乘或死亡时自动隐藏。光柱镜像 Aegis 的位置与尺寸，关闭 Aegis 时显示在右侧。',
    'For warlocks. Offers one carried Healthstone when trading with another player outside combat.': '术士专用：脱战与其他玩家交易时，自动放上一颗背包中的治疗石。',
    'Full energy': '能量已满',
    'Full rage': '怒气已满',
    'Gained': '获得',
    'Get suggestions for what to discard when your bags are full.': '背包已满时提供可丢弃物品建议。',
    'Gift of the Wild': '野性赐福',
    "Giver's exact name unavailable": '无法获取施法者精确姓名',
    'Glow styles': '发光样式',
    'Greater Blessing of Kings': '强效王者祝福',
    'Greater Blessing of Light': '强效光明祝福',
    'Greater Blessing of Might': '强效力量祝福',
    'Greater Blessing of Salvation': '强效拯救祝福',
    'Greater Blessing of Sanctuary': '强效庇护祝福',
    'Greater Blessing of Wisdom': '强效智慧祝福',
    'Group > Icon arrangement': '分组 > 图标排列',
    'Group Finder class filter': '组队查找器职业过滤',
    'Group Finder window options': '组队查找器窗口选项',
    'Group Invite Extended Information': '组队邀请扩展信息',
    'Group loot rolls': '分组战利品 Roll 窗',
    'Groups with horizontal and vertical links keep their slots when entries hide.': '带横向/纵向链接的分组在条目隐藏时会保留原有槽位。',
    'Guild unknown': '公会未知',
    'HALO': 'HALO',
    'HALO Data Tooltip': 'HALO 数据提示',
    'HALO Messages': 'HALO 提醒消息',
    'HALO settings': 'HALO 设置',
    'HP %': '生命 %',
    'Health bar · threat above': '血条 · 仇恨置顶',
    'Healthstone availability': '治疗石可用状态',
    'Healthstone missing': '缺少治疗石',
    'Healthstone present': '已持有治疗石',
    'Healthstone trade': '治疗石自动交易',
    'Hearthstones, keys, class tools and reusable travel items.': '炉石、钥匙、职业工具与可重复使用的传送物品。',
    'Hi {player}, could you use {spell} for me, please? Thanks!': '你好 {player}，方便帮我加一下 {spell} 吗？谢谢！',
    'Hide all': '全部隐藏',
    'Hide bag categories': '隐藏背包分类',
    'Hide in rest areas, while mounted or flying': '休息区、骑乘或飞行时隐藏',
    'Hide selected bag categories and bring them back by right-clicking the bag icon.': '隐藏所选背包分类，右键点击背包图标可随时切回显示。',
    'Hide the entire Raidbuffs list while resting in a capital city or inn, riding a mount, or flying, including on flight paths.': '在主城或旅店休息、骑乘坐骑或飞行（含飞行路线）时隐藏整个团队 Buff 列表。',
    'Higher priority': '提高优先级',
    'Highlight important cooldowns and auras with a strong glow or animated sparks.': '用强力发光或动态火花高亮重要 CD 与光环。',
    'Highlight style': '高亮样式',
    'Highlight suggested items in bags': '在背包中高亮建议丢弃的物品',
    'HoT color': 'HoT 颜色',
    'HoT opacity': 'HoT 不透明度',
    'HoT pattern': 'HoT 纹理',
    'HoT prediction': 'HoT 治疗预测',
    'Hover over a campfire station to see the buffs it grants at your level.': '鼠标悬停在营火上可查看当前等级可获得的增益效果。',
    'Hover over a campfire station to see which buffs it grants at your level.': '鼠标悬停在营火上可查看当前等级能提供的增益效果。',
    'Icon arrangement': '图标排列',
    'Improved Disenchanting': '强化分解',
    'In combat: return the buff from your action bar.': '战斗中：请从动作条手动回礼补 Buff。',
    'Include bank': '包含银行',
    'Include enemies from nameplates': '包含姓名板上的敌人',
    'Include hostile players': '包含敌对玩家',
    'Include my channel damage': '包含自身引导伤害',
    'Include nearby enemies fighting you, your pet or your group.': '包含附近正在与你、你的宠物或队伍交战的敌人。',
    'Include other players’ casts': '包含其他玩家施放的效果',
    'Include remaining damage from your single-target channels, such as Drain Life, Drain Soul, Mind Flay and Arcane Missiles. Uses the spell description and a timing estimate when channel times are hidden.': '计入你单体引导法术（如吸取生命、吸取灵魂、精神鞭笞与奥术飞弹）的剩余伤害；引导时间隐藏时将结合法术说明估算。',
    'Individual frames': '单独框体',
    'Information': '信息',
    'Inherit group': '沿用分组',
    'Integrated': '内嵌式',
    'Inventory': '跨角色库存',
    'Invitation preview': '邀请名片预览',
    'Item #': '物品 #',
    'Item counts and availability': '物品数量与持有状态',
    'Item group': '物品分组',
    'Item knowledge source': '物品数据来源',
    'Items hidden from bag-space suggestions. Show an item again to include it.': '已从背包清理建议中隐藏的物品，点击“重新显示”可恢复纳入。',
    'Keep several loot rolls in one window. Outside combat, drag its heading to move it. Click + on an item to see who rolled.': '将多件战利品 Roll 点汇总在单个窗口中。脱战时拖动标题栏可移动，点击物品上的 + 查看 Roll 点明细。',
    'Keep visible icons centered as hidden icons drop out of the row.': '当隐藏图标移出行内时，保持可见图标自动居中。',
    'Learned': '已学会',
    'Learned in game': '游戏内已习得',
    'Learning strength': '偏好学习权重',
    'Leatherworking': '制皮',
    'Leave combat to start the preview.': '请脱战后再开启预览。',
    'Legendaries, artifacts, heirlooms and items in saved equipment sets.': '传说、神器、传家宝以及已保存装备方案中的物品。',
    'Less than (<)': '少于 (<)',
    'Lethal periodic damage': '斩杀期持续伤害',
    'Level and raid marker': '等级与团队标记',
    'Lines and dots have a soft colored halo. In missing health, a translucent HoT-colored body and a gentle gloss make the extension visible. Over filled health, the backing only dims the bar slightly so its color remains visible.': '线条与圆点带有柔和彩晕；缺血区域以半透明主体与微光突出预测治疗，覆盖已有血量时仅轻微压暗以保留血条原色。',
    'Loading client data…': '正在加载客户端数据…',
    'Loading spell data…': '正在加载法术数据…',
    'Loading…': '加载中…',
    'Location unknown': '位置未知',
    'Loot Triage': '拾取分流',
    'Loot Triage memory': '拾取分流记忆',
    'Loot memory': '拾取记忆',
    'Loot received': '收到战利品',
    'Loot roll window': '战利品 Roll 窗',
    'Low ammo (%d)': '弹药不足（%d）',
    'Lower priority': '降低优先级',
    'Manage memory': '管理记忆',
    'Mark current target': '标记当前目标',
    'Mark the stacks currently suggested in the Loot Triage window.': '在背包中标出拾取分流窗口当前建议丢弃的堆叠。',
    'Marks each enemy when your remaining DoT damage and enabled channel damage reach its current health. Works with either primary bar.': '当你的剩余 DoT 伤害及已启用的引导伤害足以击杀敌人当前生命值时进行标记（兼容任意主条模式）。',
    'Material': '材料',
    'Maximum icons per target': '每目标最大图标数',
    'Maximum rows': '最大行数',
    'Medium Leather': '中皮',
    'Melee Attack Power': '近战攻击强度',
    'Memory': '记忆数据',
    'Message': '消息',
    'Minimum stacks': '最低层数',
    'Mirror': '镜像',
    'Mirror Frame': '镜像框体',
    'Mirror the portrait, text, angled edge and bar direction for each unit frame.': '为各单位框体镜像翻转头像、文字、斜角边缘与血条填充方向。',
    'Mirror unit frames': '镜像单位框体',
    'Mirrored': '已镜像',
    'Mirroring swaps the sides of the portrait, name, numbers and angled edge. Horizontal bars fill in the opposite direction.': '开启镜像会互换头像、姓名、数值与斜角边的左右位置，并将横向条改为反向填充。',
    'More than (>)': '多于 (>)',
    'Most recent target': '最近目标',
    'Mounts, companion pets, toys, currencies and unopened loot containers.': '坐骑、小伙伴、玩具、货币与未开启的战利品容器。',
    'Move cooldown icons': '移动冷却图标',
    'Move or sell eligible stacks from an entire bag category with one right-click.': '右键点击整个背包分类即可一键批量移动或售卖符合条件的堆叠。',
    'My HALO messages': '我的 HALO 提醒',
    'My class': '本职业',
    'My messages': '我的提醒',
    'My spellcast': '自身施法',
    'NPC buy': 'NPC 购买',
    'Nameplate preview': '姓名板预览',
    'Night Watch': '守夜人',
    'No additional readable buffs are active.': '当前没有其他可读取的激活 Buff。',
    'No ammo': '弹药已耗尽',
    'No bonus details available.': '暂无加成详情。',
    'No caster available': '暂无可用施法者',
    'No channel estimate': '无引导伤害估算',
    'No detectable item use for this ID.': '未能检测到该 ID 的物品使用效果。',
    'No discards yet.': '暂无丢弃记录。',
    'No guild': '无公会',
    'No hidden items.': '暂无隐藏物品。',
    'No matches.': '无匹配项。',
    'No matching entries.': '无匹配条目。',
    'No matching items.': '无匹配物品。',
    'No matching readable buffs.': '无匹配的可读取 Buff。',
    'No matching settings': '无匹配设置',
    'No matching spells.': '无匹配法术。',
    'No messages selected yet.': '尚未选择任何提醒消息。',
    'No more catalog spells': '目录中已无更多法术',
    'No player cast event received': '尚未收到玩家施法事件',
    'No price': '无报价',
    'No ratings yet.': '暂无评分记录。',
    'No sound': '无音效',
    'Not available to this class.': '当前职业不可用。',
    'Not enough mana': '法力值不足',
    'Not enough mana for %s': '法力值不足，无法施放 %s',
    'Not enough mana for this buff.': '法力值不足，无法施放此 Buff。',
    'OK?': '确定？',
    'Offer Healthstone automatically': '自动放入治疗石',
    'Only out of combat': '仅脱战时',
    'Onto me': '指向我',
    'Open /dui and search for Loot Triage to enable it.': '输入 /dui 并搜索“拾取分流”以启用此功能。',
    'Open Aegis settings and preview': '打开 Aegis 护盾设置与预览',
    'Open Layout in the sidebar to choose a profile. Under Profile actions you can import, export or reset a layout.': '在左侧栏打开“布局”选择配置方案，在“配置操作”下可导入、导出或重置布局。',
    'Open Periodic Damage': '打开持续伤害设置',
    'Open when a loot pickup fails because the bags are full. Each successful drop makes room for one waiting item.': '因背包满导致拾取失败时自动打开；每成功丢弃一组即腾出一个空位给待拾取物品。',
    'Optional reminders': '可选提醒',
    'Original': '默认',
    'Other buffs': '其他 Buff',
    'Other characters': '其他角色',
    'Other recipes': '其他配方',
    'Other stack': '其他堆叠',
    'Otherwise': '其他情况',
    'Over the portrait': '头像上方',
    'Overview': '总览',
    'Own buffs': '自身 Buff',
    'Partly ready': '部分就绪',
    'Party, raid and PvP': '小队、团队与 PvP',
    'Pattern': '纹理',
    'Pattern: Dark Leather Belt': '图样：黑皮腰带',
    'Periodic Damage': '持续伤害',
    'Personal buffs': '个人 Buff',
    'Pick a category on the left. Click or drag an icon to place a spell, buff or item.': '在左侧选择分类，点击或拖动图标即可放置法术、Buff 或物品。',
    'Pick an icon to link to %s': '选择一个图标链接到 %s',
    'Pick the spell alerts you want in Daylight’s top stream and set their text, color and sound.': '选择要在 Daylight 顶部信息流中显示的法术提醒，并设置文字、颜色与音效。',
    'Placeholders': '可用占位符',
    'Plainsrunning': '平原奔行',
    'Plainsrunning preview': '平原奔行预览',
    'Play a sound for a new offer': '收到新回礼提示时播放音效',
    'Portrait and markers': '头像与标记',
    'Portrait frame': '头像框',
    'Portrait shape': '头像形状',
    'Prayer of Fortitude': '坚韧祷言',
    'Prefer to keep': '倾向保留',
    'Prepare damage font at startup': '启动时预处理伤害字体',
    'Preview class': '预览职业',
    'Preview return buff': '预览互加回 Buff',
    'Preview situation': '预览场景',
    'Preview · ': '预览 · ',
    'Primary bar': '主条显示',
    'Profession tools and recipes, including fishing poles and enchanting rods.': '专业工具与配方（含鱼竿和附魔棒）。',
    'Profile actions': '配置操作',
    'PvP debuffs': 'PvP 减益',
    'Quest items, quest starters, library turn-ins and materials required by quests in your log.': '任务物品、触发任务物品、图书馆上交物及当前任务日志所需材料。',
    'Raidbuffs': '团队 Buff',
    'Raidbuffs are hidden while you are flying.': '飞行时已隐藏团队 Buff 列表。',
    'Raidbuffs are hidden while you are mounted.': '骑乘时已隐藏团队 Buff 列表。',
    'Raidbuffs are hidden while you are resting.': '休息区中已隐藏团队 Buff 列表。',
    'Ratings': '偏好评分',
    'Readiness unknown': '就绪状态未知',
    'Ready to cast': '可施放',
    'Recent loot': '最近拾取',
    'Recent shows new loot, including additions to existing stacks. Closing the bag immediately returns the items you saw to their usual groups.': '“最近拾取”会集中显示新获得的物品（含并入已有堆叠的数量）；关闭背包后立即归入各自常规分组。',
    'Recipe': '配方',
    'Recipes %d-%d of %d': '配方 %d-%d（共 %d）',
    'Recommendation': '推荐建议',
    'Red skull for lethal periodic damage': '斩杀期持续伤害显示红骷髅',
    'Remind me when Thorns is missing on me in this talent loadout.': '在当前天赋配置下，自身缺少荆棘术时发出提醒。',
    'Remove custom spell': '移除自定义法术',
    'Replace Missing Buffs with Raidbuffs': '用团队 Buff 替换缺失 Buff',
    'Request %s': '请求 %s',
    'Required for': '需求用途',
    'Required for Writ': '工匠文书所需',
    'Required for crate': '补给箱所需',
    'Restart WoW for the damage font startup change to take effect.': '请重启魔兽世界以使启动伤害字体更改生效。',
    'Restart WoW once to load the new HALO target list files.': '请重启魔兽世界以加载新的 HALO 目标列表文件。',
    'Restart WoW to load the new HALO Messages spell ranks.': '请重启魔兽世界以加载新的 HALO 提醒法术等级。',
    'Rested XP (up to 5% of a level)': '双倍经验（最高当前等级的 5%）',
    'Rested XP up to 5%': '双倍经验最高 5%',
    'Restore default selection': '恢复默认选择',
    'Return a buff or click to say thanks. Move the card with /dui unlock.': '点击回礼补 Buff 或发送感谢密语，输入 /dui unlock 移动卡片。',
    'Return a buff with a click outside combat or send a thank-you whisper.': '脱战时一键回礼补 Buff，或发送感谢密语。',
    'Return the favor': '回礼补 Buff',
    'Return the loot you saw in Recent to its usual categories as soon as you close the bag.': '关闭背包后立即将“最近拾取”中查看过的物品归回常规分类。',
    'Review hidden items, learned ratings and discard history for your account or character.': '查看账号或角色的隐藏物品、学习评分与丢弃历史。',
    'Ribbon · open name row': '丝带 · 开放名称行',
    'Right click on Category affect all items': '右键分类作用于全部物品',
    'Right-click a bag category': '右键点击背包分类',
    'Right-click and drag any icon in the catalog or layout. Placed icons are ready to move as soon as you press.': '右键拖动目录或布局中的任意图标；已放置的图标按下即可直接拖动。',
    'Right-click and drag to move any icon.': '右键拖动即可移动任意图标。',
    'Sample data. Details simulates modifier keys.': '示例数据。“详情”将模拟按住修饰键时的展开效果。',
    'Saved for your current talent loadout.': '已按当前天赋配置保存。',
    'Saved layout': '已保存布局',
    'Scales the Loot Triage window. During looting it docks beside the loot window.': '缩放拾取分流窗口；拾取时自动停靠在拾取窗口旁。',
    'Scarlet Defender': '血色防御者',
    'Scarlet Sentry': '血色哨兵',
    'Scarlet Soldier': '血色士兵',
    'Search HALO settings': '搜索 HALO 设置',
    'Search all categories': '搜索全部分类',
    'Search by name or ID': '按名称或 ID 搜索',
    'Search by spell name or enter an ID': '按法术名搜索或输入 ID',
    'See auction prices, stored stock, recipes and turn-in requirements directly in item tooltips.': '直接在物品鼠标提示中查看拍卖价、跨角色库存、专业配方与上交需求。',
    'See how much damage your priest shield or Voidwalker’s Sacrifice can still absorb. The lowest segment stays visible down to the last absorb point. A dimmed column shows an estimated fill. If no estimate is possible, one dimmed segment indicates an active shield.': '显示牧师真言术：盾或虚空行者牺牲的剩余吸收量，最底段会一直保留到最后 1 点吸收值。暗色光柱代表估算值；无法估算时以单段暗格标示护盾激活。',
    'See how much threat you have compared with the strongest rival on each enemy nameplate while holding aggro.': '持有仇恨时，在每个敌方姓名板上显示你领先最强竞争者的仇恨比例。',
    'See the remaining damage from your DoTs and supported channels on enemy health bars.': '在敌方血条上显示你的 DoT 与受支持引导法术的剩余伤害。',
    'See the remaining healing from Renew, Rejuvenation and Regrowth on friendly health bars.': '在友方血条上显示恢复、回春术与愈合的剩余治疗量。',
    'See who’s behind a group, raid, guild or quest invitation or a join request before replying. The player card adds the surrounding zone when it can identify it.': '在回复小队、团队、公会、共享任务邀请或入队申请前查看对方详情，可识别时同时显示周边区域。',
    'See your Tauren’s Plainsrunning stacks and set when the original Deja Vu sound and speed lines kick in.': '查看牛头人平原奔行层数，并设置经典 Deja Vu 音效与速度线的触发时机。',
    'Select groups in the Hide column below to hide them in Shelf and List views. Switch this off to show them again. Right-clicking the bag icon offers the same switch.': '在下方“隐藏”列勾选分组即可在货架与列表视图中隐藏它们，关闭开关即可重新显示（右键背包图标亦可快速切换）。',
    'Select which buffs count as Well Fed. Your current buffs are listed first.': '选择哪些 Buff 计作“进食充分”，你当前拥有的 Buff 会排在最前。',
    'Selected': '已选中',
    'Selected source unavailable': '所选来源不可用',
    'Shade the health your own DoTs will take on the target frame and each enemy’s bar in the HALO target list.': '在目标框体及 HALO 目标列表的各敌人血条上以阴影标出你自身 DoT 将造成的伤害。',
    'Shares its color with Daylight’s Unit Frames module.': '与 Daylight 单位框体模块共享配色。',
    'Shield colors': '护盾颜色',
    'Shield size': '护盾尺寸',
    'Shorten the whisper in chat and press Enter to send.': '请在聊天栏精简密语内容后按回车发送。',
    'Show Aegis Matrix': '显示 Aegis 护盾矩阵',
    "Show DaylightUI's reminders even when solo. Choose which buffs to give or request. Well Fed appears when you have buff food in your bags and the buff is missing, including in dungeons where the game reports its state. The food list shows bonuses such as Fishing. As you eat, the bar fills and shows the seconds until you gain the buff. Thorns on myself reminds you when you need to refresh your own buff. Optional reminders are saved per talent loadout and use the Show missing buffs switch.": '单人时也显示 DaylightUI 的提醒，并自选要补或要请求的 Buff。背包有增益食物且缺少对应 Buff 时显示“进食充分”（含地下城内状态同步），进食时进度条实时显示获得 Buff 倒计时；“自身荆棘术”会在需要补荆棘时提醒。可选提醒按天赋配置分别保存，并受“显示缺失 Buff”开关控制。',
    "Show DaylightUI's reminders in the Raidbuffs list.": '在团队 Buff 列表中显示 DaylightUI 的缺失提醒。',
    'Show Epic Plainsrunning': '显示史诗平原奔行',
    'Show Missing Buffs when solo': '单人时显示缺失 Buff',
    'Show a reminder in combat': '战斗中显示提醒',
    'Show a skull on the target frame when the damage reaches the target’s remaining health. The channel counts when enabled below.': '当剩余持续伤害达到目标当前血量时，在目标框体显示红骷髅（若下方开启引导伤害则一并计入）。',
    'Show again': '重新显示',
    'Show buff offers': '显示回礼 Buff 提示',
    'Show buffs you can give yourself while playing alone.': '单人游玩时显示你可以给自己施放的 Buff。',
    'Show crafting information': '显示制作信息',
    'Show crate information': '显示补给箱信息',
    'Show even when inactive': '未激活时也显示',
    'Show for 6 seconds': '显示 6 秒',
    'Show ingredients and recipes that use this item.': '显示所需材料以及使用该物品的配方。',
    'Show item count': '显示物品数量',
    'Show other personal effects': '显示其他个人效果',
    'Show player information on invitations': '邀请弹窗显示玩家名片',
    'Show preview': '显示预览',
    'Show raid buffs': '显示团队 Buff',
    'Show rolls for multiple drops in one window. Outside combat, drag the heading to move it. Use + to open the roll history for each item.': '在单个窗口中集中展示多件掉落的 Roll 点。脱战时可拖动标题移动，点 + 展开每件物品的 Roll 点记录。',
    'Show spell icons': '显示法术图标',
    "Show stock when any of this item is outside the current character's bags.": '当该物品存在当前角色背包之外的库存时显示库存明细。',
    'Show target outside combat': '脱战时显示目标',
    'Show the Raidbuffs list. Click × in the list to turn this setting off. Outside combat, drag a section heading to move the list.': '显示团队 Buff 列表。点击列表中的 × 可关闭此项；脱战时拖动分组标题可移动位置。',
    'Show the buffs you receive after resting at a campfire in a banner.': '在营火旁休息后以横幅展示所获得的增益。',
    'Show the target list': '显示目标列表',
    'Show this effect on enemies': '在敌人身上显示此效果',
    'Show writ information': '显示工匠文书信息',
    'Show your remaining absorption as a curved column of 20 segments. While HALO is active, this switch also controls the live HUD when Vitality Forecast is loaded.': '以 20 段弧形光柱显示你的剩余吸收量。HALO 启用期间，此开关同时控制 Vitality Forecast 的实时 HUD。',
    'Show your threat lead in the HALO target list while holding aggro. Your group rank also appears when available.': '持有仇恨时在 HALO 目标列表中显示仇恨领先值，可用时同时显示小队/团队仇恨排名。',
    'Show your threat lead on the target frame while holding aggro. 125% means 25% more threat than your strongest rival.': '持有仇恨时在目标框体上显示仇恨领先比例（125% 表示领先最强竞争者 25% 仇恨）。',
    'Shows 30 sample stacks with the selected sound and speed lines at the HUD position. The sound shares the 30-second cooldown with live triggers.': '在 HUD 位置预览 30 层状态及所选音效和速度线（音效与实战共享 30 秒 CD）。',
    'Shows an example without sending or answering an invitation.': '仅展示名片样式，不会实际发送或回应任何邀请。',
    'Shows your threat and group rank during combat. A * marks Blizzard’s fallback percentage. A ~ marks the last known value.': '战斗中显示你的仇恨与团队排名；* 表示暴雪回退百分比，~ 表示最后一次已知值。',
    'Side': '侧边',
    'Silverpine Forest': '银松森林',
    'Simulated thank-you whisper': '模拟感谢密语',
    'Slot 2: Healthstone': '2 号槽：治疗石',
    'Smooth bar changes': '平滑血条过渡',
    'Soft glow': '柔和发光',
    'Solo': '单人',
    'Sound channel': '音效声道',
    'Sound trigger stacks': '音效触发层数',
    'Sound unavailable': '音效不可用',
    'Sound, color pulse and speed lines require both this stack threshold and the measured speed for the current stacks. At 30 stacks, 160% movement speed is required. Effects also start if speed catches up after the stacks. Sound can play at most once every 30 seconds, including previews.': '音效、脉冲与速度线需同时满足层数阈值及对应实测移速（30 层需 160% 移速）；若先叠满层数后移速跟上也会触发。包含预览在内，音效每 30 秒最多播放一次。',
    "Soundbook selections use Soundbook's own playback settings.": 'Soundbook 音效将遵循 Soundbook 自身的播放设置。',
    'Speed line density (%)': '速度线密度（%）',
    'Speed lines animation': '速度线动画',
    'Spell Damage': '法术伤害',
    'Spell damage and healing': '法术伤害与治疗',
    'Spell data unavailable. Try again.': '无法获取法术数据，请重试。',
    'Spell icons': '法术图标',
    'Spell or item ID': '法术或物品 ID',
    'Spell rank unavailable': '无法获取法术等级',
    'Spell selection': '法术选择',
    'Spot the stacks Loot Triage suggests directly in your bags.': '直接在背包中高亮标出拾取分流建议丢弃的堆叠。',
    'Stack loss': '堆叠损失',
    'Stack value': '整组价值',
    'Stacks discarded': '已丢弃堆叠',
    'Stamina Food': '耐力食物',
    'Status colors': '状态配色',
    'Strong Glow': '强力发光',
    'Strong glow': '强力发光',
    'Suggest more often': '更频繁建议',
    'Suggested stack': '建议丢弃堆叠',
    'Suggestions': '丢弃建议',
    'Supply Crate': '补给箱',
    'Supply crates': '补给箱',
    'Tank Threat Lead': '坦克仇恨领先',
    'Target and buff %s': '选中并给 %s 加 Buff',
    'Target frame and HALO target list': '目标框体与 HALO 目标列表',
    'Target list': '目标列表',
    'Target off you: %s': '目标已转火：%s',
    'Target on you: %s': '目标盯上了你：%s',
    'Thank someone for a buff with a ready-made message you can edit.': '使用可编辑的预设语句感谢为你加 Buff 的玩家。',
    'Thank-you whisper': '感谢密语',
    'Thanks for Buff': '感谢 Buff',
    'Thanks for {received}! Here is {returned} in return.': '谢谢你的 {received}！回赠你一个 {returned}。',
    'Thanks sent': '感谢已发送',
    'That player is no longer available for this request.': '该玩家当前无法接收此请求。',
    'The Shining Strand': '闪光海滩',
    'The client cannot read this effect.': '客户端无法读取此效果。',
    'The client has no data for this ID.': '客户端没有此 ID 的数据。',
    "The giver's exact name is unavailable. Buff %s from your action bar.": '无法获取施法者精确姓名，请从动作条手动给 %s 补 Buff。',
    'The preview could not be displayed.': '无法显示预览。',
    'The preview shows a shield taking damage. For Power Word: Shield and Voidwalker Sacrifice, all 20 segments represent the starting absorption. A newly applied Weakened Soul also identifies a priest shield when its shield aura is hidden. If the starting amount is unavailable, Aegis estimates the fill from the highest readable amount and dims the column. Without a readable reference, one dimmed segment indicates an active shield. Move the display with /dui unlock.': '预览模拟护盾吸收伤害过程。对于真言术：盾与虚空行者牺牲，全部 20 段代表初始吸收总量；当护盾光环隐藏时，新施加的虚弱灵魂也可用于识别牧师盾。若无法读取初始吸收量，Aegis 会按最高可读值估算并压暗光柱；无参考值时以单段暗格指示护盾激活。输入 /dui unlock 可移动位置。',
    'The request is too long for a whisper.': '请求内容过长，无法作为密语发送。',
    'The second color indicates Weakened Soul when the client identifies it.': '当客户端识别到虚弱灵魂时，使用第二种颜色显示。',
    'The secondary value sits at the top right. Damage forecasts appear on the health bar.': '副数值位于右上角，伤害预测直接显示在血条上。',
    'The spell name or rank is unavailable. Cast this buff from your action bar.': '无法获取法术名称或等级，请从动作条手动施放此 Buff。',
    'The stack minimum also has to beat your other speed bonuses, and measured movement must reach 100% plus 2% per current stack. A tie with another bonus does not show the display.': '最低层数加成还须高于你的其他移速加成，且实测移速须达到 100% + 每层 2%；与其他加成打平时不会显示。',
    'This buff applies only to its own class.': '此 Buff 仅适用于自身职业。',
    'This client cannot detect this event.': '当前客户端无法检测此事件。',
    'This old class effect must be observed on your character first.': '需先在你的角色身上触发并观测过此经典职业效果。',
    'This spell does not apply an aura to the player.': '此法术不会在玩家身上施加光环。',
    'This spell is already selected.': '此法术已在选择列表中。',
    'This spell is unavailable in your game version.': '此法术在当前游戏版本中不可用。',
    'This spell was removed in WoW Forever.': '此法术已在 WoW Forever 中移除。',
    'Thorns on myself': '自身荆棘术',
    'Threat and rank': '仇恨与排名',
    'Threat bar': '仇恨条',
    'Threat bar · HP % above': '仇恨条 · 血量%置顶',
    'Threshold': '阈值',
    'Times kept': '保留次数',
    'Track as': '监控方式',
    'Track multiple buffs in a single icon.': '在单个图标中同时监控多个 Buff。',
    'Track several enemies at once with health, threat and auras in one list.': '在单个列表中同时监控多名敌人的血量、仇恨与光环。',
    'Track shared item cooldowns and set when icons appear or glow based on your stock.': '监控共享物品 CD，并根据库存数量设置图标显示或发光条件。',
    'Trade preview': '交易预览',
    'TradeSkillMaster': 'TradeSkillMaster',
    'Tradeskill Ninja': 'Tradeskill Ninja',
    'Try Drop or Hide on a sample item to see its replacement.': '对示例物品点击“丢弃”或“隐藏”，即可查看替补推荐。',
    'Try the card at its HUD position. Clicks and whispers are simulated.': '在 HUD 位置试用卡片，点击与密语均为模拟效果。',
    'Turn in at ': '上交地点：',
    "Turn in at Light's Hope Chapel": '上交地点：圣光之愿礼拜堂',
    'Unavailable': '不可用',
    'Unhide all': '全部恢复显示',
    'Unit color': '单位颜色',
    'Unit color gradient': '单位渐变色',
    'Unit price': '单价',
    'Unknown spell ID. Check the number and try again.': '未知法术 ID，请检查数字后重试。',
    'Unlearned': '未学会',
    'Use DUI motion settings': '遵循 DUI 动效设置',
    'Use memory for': '记忆作用域',
    'Use target frame': '跟随目标框体',
    'Use your chosen damage-number font from the moment WoW starts.': '从启动魔兽世界起即应用所选伤害数字字体。',
    'Uses %d-%d of %d': '用途 %d-%d（共 %d）',
    "Uses the font selected on this page when WoW starts. Automatic follows Appearance; Game font keeps the game's own choice.": '在魔兽世界启动时应用本页所选字体；“自动”跟随外观设置，“游戏默认字体”保持游戏原版选择。',
    'Uses the strongest unlocked Healthstone in your bags, including improved variants. Leaves existing Healthstones and occupied trade slots alone. You accept the trade yourself.': '自动选用背包中未锁定且最强的治疗石（含强化版），不会覆盖已有治疗石或已占用的交易槽，由你亲自点击确认交易。',
    'Waiting for buff confirmation. If the cast failed, you can retry shortly.': '正在等待 Buff 生效确认，若施放失败可稍后重试。',
    'Waiting for recipient': '等待目标响应',
    'Waiting for spell damage': '等待法术伤害',
    'Waiting for the buff…': '等待 Buff 生效…',
    'When matched': '满足条件时',
    "While you hold aggro, show your threat relative to your strongest rival. 125% means you have 25% more threat. An asterisk marks WoW's fallback percentage.": '持有仇恨时显示你相对于最强竞争者的仇恨比例（125% 表示领先 25%），星号表示暴雪回退百分比。',
    'Whisper after returning a buff': '回礼补 Buff 后发送密语',
    'Whisper prepared. Press Enter to send.': '密语已填入聊天栏，按回车发送。',
    'White / orange': '白 / 橙',
    'White / yellow': '白 / 黄',
    'Who is this?': '这是谁？',
    'Who is this? opens the player card and retrieves information without answering the invitation. The button disappears after clicking. Level uses difficulty colors relative to you: gray, green, yellow, orange or red. No race or extra status line.': '点击“这是谁？”可展开玩家名片并查询信息，不会提前接受或拒绝邀请；点击后按钮消失。等级按相对难度着色（灰/绿/黄/橙/红），不显示种族或多余状态行。',
    'Window scale': '窗口缩放',
    'WoW blocked the whisper request.': '魔兽世界阻止了此次密语请求。',
    'Writ': '工匠文书',
    'Writ + items': '工匠文书 + 物品',
    'Yellow / orange': '黄 / 橙',
    'You can place a Healthstone in the trade window yourself.': '你也可以手动将治疗石拖入交易窗口。',
    'Your target and enemies in combat. Move the frames with /dui unlock.': '显示你的当前目标及交战中的敌人，输入 /dui unlock 可移动框体。',
    'ago': '前',
    'class assignment': '按职业分配',
    'personal assignment': '按个人分配',
    '‹ All classes': '< 全部职业',
}


def lua_str(s):
    out = (
        s.replace('\\', '\\\\')
        .replace('"', '\\"')
        .replace('\n', '\\n')
        .replace('\r', '\\r')
        .replace('\t', '\\t')
    )
    return f'"{out}"'


def build_lua_table(mapping, indent='    '):
    rows = []
    for k in sorted(mapping):
        rows.append(f'{indent}[{lua_str(k)}] = {lua_str(mapping[k])},')
    return '\n'.join(rows)


def build_fieldkit_hunks():
    old = (
        'ns.L = setmetatable({}, {__index = function(_, key)\n'
        '    local entry = translations[key]\n'
        '    return entry and entry[language] or key\n'
        'end})'
    )
    table_body = build_lua_table(FIELDKIT_ZH, indent='        ')
    new = (
        f'-- {MARK} DaylightFieldKit full zhCN locale table\n'
        'local zhCN_kkowo\n'
        'if locale == "zhCN" then\n'
        '    _G.DAYLIGHT_FIELDKIT_KKOWO_ZHCN = 1\n'
        '    zhCN_kkowo = {\n'
        f'{table_body}\n'
        '    }\n'
        'end\n\n'
        'ns.L = setmetatable({}, {__index = function(_, key)\n'
        '    if zhCN_kkowo then\n'
        '        local zh = zhCN_kkowo[key]\n'
        '        if zh ~= nil then return zh end\n'
        '    end\n'
        '    local entry = translations[key]\n'
        '    return entry and entry[language] or key\n'
        'end})'
    )
    util_check_tex = r'|TInterface\\RaidFrame\\ReadyCheck-Ready:11:11|t'
    util_hunks_v1 = [
        (
            'button.status:SetText(button.currentPet and "✓" or "")',
            f'button.status:SetText(button.currentPet and "{util_check_tex}" or "") -- {MARK}',
        ),
        (
            'button.status:SetText(spell and button.spell == spell and "✓" or "")',
            f'button.status:SetText(spell and button.spell == spell and "{util_check_tex}" or "") -- {MARK}',
        ),
        (
            'status:SetText(example.currentPet and "✓" or "")',
            f'status:SetText(example.currentPet and "{util_check_tex}" or "") -- {MARK}',
        ),
        (
            'if button.formMark then button.formMark:SetText(sampleForm == example.spell and "✓" or "") end',
            f'if button.formMark then button.formMark:SetText(sampleForm == example.spell and "{util_check_tex}" or "") end -- {MARK}',
        ),
    ]
    util_hunks_legacy = [
        (
            'button.status:SetText(button.currentPet and "✓" or "")',
            f'button.status:SetText(button.currentPet and "{util_check_tex}" or "") -- {MARK}',
        ),
        (
            'status:SetText("✓")',
            f'status:SetText("{util_check_tex}") -- {MARK}',
        ),
    ]

    def resolve_util_hunks(text):
        if 'example.currentPet' in text or 'button.formMark' in text:
            return util_hunks_v1
        return util_hunks_legacy

    return [
        ('Locale.lua', [(old, new)]),
        ('UtilityBar.lua', resolve_util_hunks),
    ]


def build_halo_hunks():
    core_old = (
        'function P.L(words)\n'
        '    return ui.L[words]\n'
        'end'
    )
    table_body = build_lua_table(HALO_ZH, indent='        ')
    core_new = (
        f'-- {MARK} DaylightUI_HALO loads before kkowoUI; inject zhCN fallback for load-time P.Words/P.L calls\n'
        'local kkHaloZh\n'
        'if ui and ui.LOCALE == "zhCN" then\n'
        '    _G.DAYLIGHT_HALO_KKOWO_ZHCN = 1\n'
        '    kkHaloZh = {\n'
        f'{table_body}\n'
        '    }\n'
        'end\n\n'
        'function P.L(words)\n'
        '    local hit = rawget(ui.L, words)\n'
        '    if hit ~= nil then return hit end\n'
        '    if kkHaloZh then\n'
        '        local zh = kkHaloZh[words]\n'
        '        if zh ~= nil then return zh end\n'
        '    end\n'
        '    return ui.L[words]\n'
        'end'
    )
    badge_old = (
        'function P.HALOLabel(label)\n'
        '    if label:sub(-#badgeSuffix) == badgeSuffix then return label end\n'
        '    return label .. badgeSuffix\n'
        'end'
    )
    badge_new = (
        f'-- {MARK} Translate label via P.L before appending inline HALO badge suffix\n'
        'function P.HALOLabel(label)\n'
        '    if type(label) ~= "string" then return label end\n'
        '    if label:sub(-#badgeSuffix) == badgeSuffix then return label end\n'
        '    return P.L(label) .. badgeSuffix\n'
        'end'
    )
    cdm_editor_hunks = [
        (
            'toggle.text:SetText((layout and "−  " or "+  ") .. DUI.L["Layout"])',
            f'toggle.text:SetText((layout and "-  " or "+  ") .. DUI.L["Layout"]) -- {MARK}',
        ),
        (
            'profileActions.text:SetText((actions and "−  " or "+  ") .. words("Profile actions", "Profilaktionen"))',
            f'profileActions.text:SetText((actions and "-  " or "+  ") .. words("Profile actions", "Profilaktionen")) -- {MARK}',
        ),
    ]
    rolls_hunks = [
        (
            'b.text:SetText(cards.ListOpen(card.look, drop) and "−" or "+")',
            f'b.text:SetText(cards.ListOpen(card.look, drop) and "-" or "+") -- {MARK}',
        ),
    ]
    msg_hunks = [
        (
            'else off[#off+1] = mob.name .. (mob.to and " → " .. mob.to or "") end',
            f'else off[#off+1] = mob.name .. (mob.to and " -> " .. mob.to or "") end -- {MARK}',
        ),
    ]
    return [
        ('Core.lua', [(core_old, core_new)]),
        ('OptionBadges.lua', [(badge_old, badge_new)]),
        ('CooldownEditor.lua', cdm_editor_hunks),
        ('Rolls.lua', rolls_hunks),
        ('MessagesRuntime.lua', msg_hunks),
    ]


def build_junkdrop_hunks():
    return [
        (
            'JunkDrop.lua',
            [
                (
                    '''_G.BINDING_NAME_DAYLIGHTJUNKDROP_DROP = "Drop cheapest junk"

local API = DaylightUI and DaylightUI.API
local me

local function say(msg)
    print("|cffa335eeJunk Drop|r: " .. msg)
end''',
                    f'''-- {MARK} DaylightJunkDrop runtime zhCN localization
local kkIsZh = (GetLocale and GetLocale() == "zhCN")
if kkIsZh then _G.DAYLIGHT_JUNKDROP_KKOWO_ZHCN = 1 end
_G.BINDING_NAME_DAYLIGHTJUNKDROP_DROP = kkIsZh and "丢弃最便宜的垃圾物品" or "Drop cheapest junk"

local API = DaylightUI and DaylightUI.API
local me

local function say(msg)
    print((kkIsZh and "|cffa335ee一键删垃圾|r：" or "|cffa335eeJunk Drop|r: ") .. msg)
end''',
                ),
                (
                    '''local function describe(item)
    local text = item.link or ("item " .. item.itemID)
    if item.count > 1 then text = text .. "x" .. item.count end
    return text .. " (" .. (item.value > 0 and coins(item.value) or "no value") .. ")"
end

-- Deletes the item, checking right before that the slot still holds it and the
-- cursor really picked it up. Never deletes anything else.
local function destroy(item)
    if InCombatLockdown() or GetCursorInfo() then return end
    local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
    if type(info) ~= "table" or info.itemID ~= item.itemID or info.isLocked then
        say("that item moved; press again.")
        return
    end
    C_Container.PickupContainerItem(item.bag, item.slot)
    local kind, id = GetCursorInfo()
    if kind ~= "item" or id ~= item.itemID then
        ClearCursor()
        return
    end
    DeleteCursorItem()
    say("deleted " .. describe(item) .. ".")
end

StaticPopupDialogs["DAYLIGHTJUNKDROP_CONFIRM"] = {
    text = "Delete %s?",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, item) destroy(item) end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    showAlert = true,
}

function DaylightJunkDrop_Drop()
    if InCombatLockdown() then
        say("not during a fight.")
        return
    end
    if GetCursorInfo() then
        say("your cursor is holding something.")
        return
    end
    local item = findCheapest()
    if not item then
        local cap = tonumber(setting("maxSilver")) or 0
        say(cap > 0 and ("no junk worth " .. coins(cap * 100) .. " or less.") or "no junk to delete.")
        return
    end
    if setting("confirm") then
        StaticPopup_Show("DAYLIGHTJUNKDROP_CONFIRM", describe(item), nil, item)
    else
        destroy(item)
    end
end''',
                    '''local function describe(item)
    local text = item.link or ((kkIsZh and "物品 " or "item ") .. item.itemID)
    if item.count > 1 then text = text .. "x" .. item.count end
    return text .. " (" .. (item.value > 0 and coins(item.value) or (kkIsZh and "无售卖价值" or "no value")) .. ")"
end

-- Deletes the item, checking right before that the slot still holds it and the
-- cursor really picked it up. Never deletes anything else.
local function destroy(item)
    if InCombatLockdown() or GetCursorInfo() then return end
    local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
    if type(info) ~= "table" or info.itemID ~= item.itemID or info.isLocked then
        say(kkIsZh and "该物品已移动位置，请再按一次。" or "that item moved; press again.")
        return
    end
    C_Container.PickupContainerItem(item.bag, item.slot)
    local kind, id = GetCursorInfo()
    if kind ~= "item" or id ~= item.itemID then
        ClearCursor()
        return
    end
    DeleteCursorItem()
    say(kkIsZh and ("已删除 " .. describe(item) .. "。") or ("deleted " .. describe(item) .. "."))
end

StaticPopupDialogs["DAYLIGHTJUNKDROP_CONFIRM"] = {
    text = kkIsZh and "确认删除 %s？" or "Delete %s?",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, item) destroy(item) end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    showAlert = true,
}

function DaylightJunkDrop_Drop()
    if InCombatLockdown() then
        say(kkIsZh and "战斗中无法执行此操作。" or "not during a fight.")
        return
    end
    if GetCursorInfo() then
        say(kkIsZh and "鼠标指针正拿着物品，请先放下。" or "your cursor is holding something.")
        return
    end
    local item = findCheapest()
    if not item then
        local cap = tonumber(setting("maxSilver")) or 0
        if kkIsZh then
            say(cap > 0 and ("没有价值不超过 " .. coins(cap * 100) .. " 的可删除垃圾。") or "背包中没有可删除的垃圾物品。")
        else
            say(cap > 0 and ("no junk worth " .. coins(cap * 100) .. " or less.") or "no junk to delete.")
        end
        return
    end
    if setting("confirm") then
        StaticPopup_Show("DAYLIGHTJUNKDROP_CONFIRM", describe(item), nil, item)
    else
        destroy(item)
    end
end''',
                ),
                (
                    '''function DaylightJunkDrop_MakeMacro()
    if InCombatLockdown() then
        say("not during a fight.")
        return
    end
    if type(CreateMacro) ~= "function" then return end

    local index = GetMacroIndexByName(MACRO_NAME)
    if index and index > 0 then
        local body = GetMacroBody(index)
        if type(body) == "string" and strtrim(body) ~= MACRO_BODY then
            say("you already have a different macro named " .. MACRO_NAME .. ". Rename it in /macro first.")
            return
        end
    else
        local account, perChar = GetNumMacros()
        local maxAccount = MAX_ACCOUNT_MACROS or 120
        local maxChar = MAX_CHARACTER_MACROS or 18
        local forChar
        if (account or 0) < maxAccount then
            forChar = nil
        elseif (perChar or 0) < maxChar then
            forChar = 1
        else
            say("your macro list is full. Delete one in /macro and try again.")
            return
        end
        local ok, made = pcall(CreateMacro, MACRO_NAME, MACRO_ICON, MACRO_BODY, forChar)
        if not ok or not made or made == 0 then
            say("couldn't make the macro.")
            return
        end
        index = made
        say("made the |cffffd200" .. MACRO_NAME .. "|r macro" .. (forChar and " (this character only)" or "") .. ".")
    end

    if GetCursorInfo() then ClearCursor() end
    pcall(PickupMacro, index)
    say("click an action bar slot to put it there. It's also in /macro.")
end''',
                    '''function DaylightJunkDrop_MakeMacro()
    if InCombatLockdown() then
        say(kkIsZh and "战斗中无法执行此操作。" or "not during a fight.")
        return
    end
    if type(CreateMacro) ~= "function" then return end

    local index = GetMacroIndexByName(MACRO_NAME)
    if index and index > 0 then
        local body = GetMacroBody(index)
        if type(body) == "string" and strtrim(body) ~= MACRO_BODY then
            say(kkIsZh and ("已存在同名的其他宏“" .. MACRO_NAME .. "”，请先在 /macro 中重命名。") or ("you already have a different macro named " .. MACRO_NAME .. ". Rename it in /macro first."))
            return
        end
    else
        local account, perChar = GetNumMacros()
        local maxAccount = MAX_ACCOUNT_MACROS or 120
        local maxChar = MAX_CHARACTER_MACROS or 18
        local forChar
        if (account or 0) < maxAccount then
            forChar = nil
        elseif (perChar or 0) < maxChar then
            forChar = 1
        else
            say(kkIsZh and "宏槽位已满，请先在 /macro 中删除一个后再试。" or "your macro list is full. Delete one in /macro and try again.")
            return
        end
        local ok, made = pcall(CreateMacro, MACRO_NAME, MACRO_ICON, MACRO_BODY, forChar)
        if not ok or not made or made == 0 then
            say(kkIsZh and "创建宏失败。" or "couldn't make the macro.")
            return
        end
        index = made
        if kkIsZh then
            say("已创建 |cffffd200" .. MACRO_NAME .. "|r 宏" .. (forChar and "（仅当前角色）" or "") .. "。")
        else
            say("made the |cffffd200" .. MACRO_NAME .. "|r macro" .. (forChar and " (this character only)" or "") .. ".")
        end
    end

    if GetCursorInfo() then ClearCursor() end
    pcall(PickupMacro, index)
    say(kkIsZh and "请点击动作条空位放置宏（也可在 /macro 中找到）。" or "click an action bar slot to put it there. It's also in /macro.")
end''',
                ),
                (
                    '''local LIST_NAME = { char = "this character's junk list", all = "the junk list for all characters",
    ignore = "your ignored items" }''',
                    '''local LIST_NAME = kkIsZh and { char = "当前角色垃圾清单", all = "全角色共用垃圾清单",
    ignore = "忽略保护清单" } or { char = "this character's junk list", all = "the junk list for all characters",
    ignore = "your ignored items" }''',
                ),
                (
                    '''local function itemLabel(itemID)
    local _, link = itemInfo(itemID)
    return link or ("item " .. itemID)
end''',
                    '''local function itemLabel(itemID)
    local _, link = itemInfo(itemID)
    return link or ((kkIsZh and "物品 " or "item ") .. itemID)
end''',
                ),
                (
                    '''local function listAdd(scope, id)
    if lists[scope][id] then
        return false, itemLabel(id) .. " is already on " .. LIST_NAME[scope] .. "."
    end
    if scope == "char" and lists.all[id] then
        return false, itemLabel(id) .. " is already on the list for all characters, which covers this one."
    end
    local was = lists.ignore[id] and " (no longer ignored)" or ""
    lists.ignore[id] = nil
    lists[OTHER[scope]][id] = nil
    lists[scope][id] = true
    refreshPanel()
    return true, "added " .. itemLabel(id) .. " to " .. LIST_NAME[scope] .. was .. "."
end

-- Ignored: off both junk lists, out of the bag picker, never deleted.
local function listIgnore(id)
    if lists.ignore[id] then return false, itemLabel(id) .. " is already ignored." end
    lists.char[id], lists.all[id] = nil, nil
    lists.ignore[id] = true
    refreshPanel()
    return true, "ignoring " .. itemLabel(id) .. ": Junk Drop won't suggest or delete it."
end

local function listMove(id, to)
    lists[OTHER[to]][id] = nil
    lists[to][id] = true
    refreshPanel()
end

local function listRemove(id)
    local from = {}
    if lists.char[id] then lists.char[id] = nil; from[#from + 1] = LIST_NAME.char end
    if lists.all[id] then lists.all[id] = nil; from[#from + 1] = LIST_NAME.all end
    if lists.ignore[id] then lists.ignore[id] = nil; from[#from + 1] = LIST_NAME.ignore end
    if #from == 0 then return false, itemLabel(id) .. " isn't on your lists." end
    refreshPanel()
    return true, "removed " .. itemLabel(id) .. " from " .. table.concat(from, " and ") .. "."
end''',
                    '''local function listAdd(scope, id)
    if lists[scope][id] then
        return false, kkIsZh and (itemLabel(id) .. " 已在" .. LIST_NAME[scope] .. "中。") or (itemLabel(id) .. " is already on " .. LIST_NAME[scope] .. ".")
    end
    if scope == "char" and lists.all[id] then
        return false, kkIsZh and (itemLabel(id) .. " 已在全角色共用清单中，无需重复添加。") or (itemLabel(id) .. " is already on the list for all characters, which covers this one.")
    end
    local was = lists.ignore[id] and (kkIsZh and "（已取消忽略）" or " (no longer ignored)") or ""
    lists.ignore[id] = nil
    lists[OTHER[scope]][id] = nil
    lists[scope][id] = true
    refreshPanel()
    if kkIsZh then
        return true, "已将 " .. itemLabel(id) .. " 加入" .. LIST_NAME[scope] .. was .. "。"
    end
    return true, "added " .. itemLabel(id) .. " to " .. LIST_NAME[scope] .. was .. "."
end

-- Ignored: off both junk lists, out of the bag picker, never deleted.
local function listIgnore(id)
    if lists.ignore[id] then
        return false, kkIsZh and (itemLabel(id) .. " 已处于忽略保护中。") or (itemLabel(id) .. " is already ignored.")
    end
    lists.char[id], lists.all[id] = nil, nil
    lists.ignore[id] = true
    refreshPanel()
    if kkIsZh then
        return true, "已忽略 " .. itemLabel(id) .. "：一键删垃圾不会建议或删除该物品。"
    end
    return true, "ignoring " .. itemLabel(id) .. ": Junk Drop won't suggest or delete it."
end

local function listMove(id, to)
    lists[OTHER[to]][id] = nil
    lists[to][id] = true
    refreshPanel()
end

local function listRemove(id)
    local from = {}
    if lists.char[id] then lists.char[id] = nil; from[#from + 1] = LIST_NAME.char end
    if lists.all[id] then lists.all[id] = nil; from[#from + 1] = LIST_NAME.all end
    if lists.ignore[id] then lists.ignore[id] = nil; from[#from + 1] = LIST_NAME.ignore end
    if #from == 0 then
        return false, kkIsZh and (itemLabel(id) .. " 不在任何清单中。") or (itemLabel(id) .. " isn't on your lists.")
    end
    refreshPanel()
    if kkIsZh then
        return true, "已将 " .. itemLabel(id) .. " 从" .. table.concat(from, "与") .. "移除。"
    end
    return true, "removed " .. itemLabel(id) .. " from " .. table.concat(from, " and ") .. "."
end''',
                ),
                (
                    '''        return nil, "pick an item up, shift-click one into the chat line, or type its name."
    end
    local id = tonumber(text:match("|Hitem:(%d+)") or text:match("^item:(%d+)") or text:match("^(%d+)$"))
    if id then return id end

    local want = text:lower()
    for bag = 0, lastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local name = type(info) == "table" and type(info.hyperlink) == "string" and info.hyperlink:match("%[(.-)%]")
            if name and name:lower() == want then return info.itemID end
        end
    end
    return nil, "no item called \\"" .. text .. "\\" in your bags. Drop it in or shift-click it instead."''',
                    '''        return nil, kkIsZh and "请先拿起一件物品、Shift-点击物品插入聊天栏，或直接输入物品名称。" or "pick an item up, shift-click one into the chat line, or type its name."
    end
    local id = tonumber(text:match("|Hitem:(%d+)") or text:match("^item:(%d+)") or text:match("^(%d+)$"))
    if id then return id end

    local want = text:lower()
    for bag = 0, lastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local name = type(info) == "table" and type(info.hyperlink) == "string" and info.hyperlink:match("%[(.-)%]")
            if name and name:lower() == want then return info.itemID end
        end
    end
    return nil, kkIsZh and ("背包中未找到名为“" .. text .. "”的物品，请直接拖入或 Shift-点击物品链接。") or ("no item called \\"" .. text .. "\\" in your bags. Drop it in or shift-click it instead.")''',
                ),
                (
                    '''local function showList(scope, title)
    local ids = sortedIds(scope)
    if #ids == 0 then
        say(title .. ": empty.")
        return
    end
    say(title .. " (" .. #ids .. "):")
    for _, id in ipairs(ids) do print("   " .. itemLabel(id)) end
end

function DaylightJunkDrop_ListShow()
    showList("char", "This character")
    showList("all", "All characters")
    showList("ignore", "Ignored")
end

function DaylightJunkDrop_ListClear(scope)
    local n = 0
    for _ in pairs(lists[scope]) do n = n + 1 end
    wipe(lists[scope])
    refreshPanel()
    say("cleared " .. LIST_NAME[scope] .. " (" .. n .. " item" .. (n == 1 and "" or "s") .. ").")
end''',
                    '''local function showList(scope, title)
    local ids = sortedIds(scope)
    if #ids == 0 then
        say(title .. (kkIsZh and "：空。" or ": empty."))
        return
    end
    say(title .. " (" .. #ids .. "):")
    for _, id in ipairs(ids) do print("   " .. itemLabel(id)) end
end

function DaylightJunkDrop_ListShow()
    showList("char", kkIsZh and "当前角色" or "This character")
    showList("all", kkIsZh and "全角色共用" or "All characters")
    showList("ignore", kkIsZh and "忽略保护" or "Ignored")
end

function DaylightJunkDrop_ListClear(scope)
    local n = 0
    for _ in pairs(lists[scope]) do n = n + 1 end
    wipe(lists[scope])
    refreshPanel()
    if kkIsZh then
        say("已清空" .. LIST_NAME[scope] .. "（共 " .. n .. " 件物品）。")
    else
        say("cleared " .. LIST_NAME[scope] .. " (" .. n .. " item" .. (n == 1 and "" or "s") .. ").")
    end
end''',
                ),
                (
                    '''local ACTIONS = {
    bag = {
        { "ignore", "Ignore", "Stop suggesting it. Junk Drop never deletes ignored items.",
          function(id, row) addFromEditor(row, "ignore", id) end },
        { "forAll", "For all", "Add it to the junk list all your characters read.",
          function(id, row) addFromEditor(row, "all", id) end },
        { "add", "Add", "Add it to this character's junk list.",
          function(id, row) addFromEditor(row, "char", id) end },
    },
    char = {
        { "remove", "Remove", "Take it off the list.", function(id) listRemove(id) end },
        { "move", "Share", "Move it to the list for all characters.", function(id) listMove(id, "all") end },
    },
    all = {
        { "remove", "Remove", "Take it off the list.", function(id) listRemove(id) end },
        { "move", "Only here", "Move it to this character's list, so your other characters keep it.",
          function(id) listMove(id, "char") end },
    },
    ignore = {
        { "remove", "Unignore", "Stop ignoring it: it can be suggested and deleted again.",
          function(id) listRemove(id) end },
    },
}

local SECTIONS = {
    char = { title = "This character", empty = "Nothing yet. Add an item above." },
    all = { title = "All characters", empty = "Nothing yet. Items here are junk on every character." },
    ignore = { title = "Ignored", empty = "Nothing ignored.", noPrice = true },
}''',
                    '''local ACTIONS = kkIsZh and {
    bag = {
        { "ignore", "忽略", "不再建议此物品，且永远不会被删除。",
          function(id, row) addFromEditor(row, "ignore", id) end },
        { "forAll", "全角色", "加入所有角色共用的垃圾清单。",
          function(id, row) addFromEditor(row, "all", id) end },
        { "add", "添加", "加入当前角色的垃圾清单。",
          function(id, row) addFromEditor(row, "char", id) end },
    },
    char = {
        { "remove", "移除", "从清单中移出。", function(id) listRemove(id) end },
        { "move", "改为共用", "移至全角色共用清单。", function(id) listMove(id, "all") end },
    },
    all = {
        { "remove", "移除", "从清单中移出。", function(id) listRemove(id) end },
        { "move", "仅限本号", "移至当前角色清单，其他角色将保留该物品。",
          function(id) listMove(id, "char") end },
    },
    ignore = {
        { "remove", "取消忽略", "解除忽略保护，恢复可建议与可删除状态。",
          function(id) listRemove(id) end },
    },
} or {
    bag = {
        { "ignore", "Ignore", "Stop suggesting it. Junk Drop never deletes ignored items.",
          function(id, row) addFromEditor(row, "ignore", id) end },
        { "forAll", "For all", "Add it to the junk list all your characters read.",
          function(id, row) addFromEditor(row, "all", id) end },
        { "add", "Add", "Add it to this character's junk list.",
          function(id, row) addFromEditor(row, "char", id) end },
    },
    char = {
        { "remove", "Remove", "Take it off the list.", function(id) listRemove(id) end },
        { "move", "Share", "Move it to the list for all characters.", function(id) listMove(id, "all") end },
    },
    all = {
        { "remove", "Remove", "Take it off the list.", function(id) listRemove(id) end },
        { "move", "Only here", "Move it to this character's list, so your other characters keep it.",
          function(id) listMove(id, "char") end },
    },
    ignore = {
        { "remove", "Unignore", "Stop ignoring it: it can be suggested and deleted again.",
          function(id) listRemove(id) end },
    },
}

local SECTIONS = kkIsZh and {
    char = { title = "当前角色", empty = "暂无物品，可在上方添加。" },
    all = { title = "全角色共用", empty = "暂无物品，此清单对所有角色生效。" },
    ignore = { title = "忽略保护", empty = "暂无忽略物品。", noPrice = true },
} or {
    char = { title = "This character", empty = "Nothing yet. Add an item above." },
    all = { title = "All characters", empty = "Nothing yet. Items here are junk on every character." },
    ignore = { title = "Ignored", empty = "Nothing ignored.", noPrice = true },
}''',
                ),
                (
                    '''        text = "|cff888888Loading item " .. id .. "...|r"''',
                    '''        text = "|cff888888" .. (kkIsZh and "正在加载物品 " or "Loading item ") .. id .. "...|r"''',
                ),
                (
                    '''        row.secs = {
            bag = newSection(row, "No sellable white items in your bags that aren't on a list."),
            char = newSection(row, SECTIONS.char.empty),
            all = newSection(row, SECTIONS.all.empty),
            ignore = newSection(row, SECTIONS.ignore.empty),
        }
        -- Lay out again when the options window is resized (one column or two).
        row:HookScript("OnSizeChanged", function(_, w)
            if type(w) == "number" and math.abs(w - (row.laidW or 0)) > 1 then refreshSoon() end
        end)

        row.input = API.Input(row, { hint = "Drop an item here, or type its name or item ID", maxLetters = 200 })
        row.ignore = API.Button(row, "Ignore", INPUT_H)
        row.ignore:SetWidth(IGN_W)
        hoverTip(row.ignore, "Junk Drop never deletes it (even if it's gray) and stops suggesting it.")
        row.addAll = API.Button(row, "For all", INPUT_H)
        row.addAll:SetWidth(ALL_W)
        row.addAll:SetPoint("RIGHT", row.ignore, "LEFT", -6, 0)
        hoverTip(row.addAll, "Add it to the junk list all your characters read.")
        row.add = API.Button(row, "Add", INPUT_H)
        row.add:SetWidth(ADD_W)
        row.add:SetPoint("RIGHT", row.addAll, "LEFT", -6, 0)
        hoverTip(row.add, "Add it to this character's junk list. Enter does the same.")''',
                    '''        row.secs = {
            bag = newSection(row, kkIsZh and "背包中没有未列入清单的可售卖白色物品。" or "No sellable white items in your bags that aren't on a list."),
            char = newSection(row, SECTIONS.char.empty),
            all = newSection(row, SECTIONS.all.empty),
            ignore = newSection(row, SECTIONS.ignore.empty),
        }
        -- Lay out again when the options window is resized (one column or two).
        row:HookScript("OnSizeChanged", function(_, w)
            if type(w) == "number" and math.abs(w - (row.laidW or 0)) > 1 then refreshSoon() end
        end)

        row.input = API.Input(row, { hint = kkIsZh and "将物品拖入此处，或输入物品名称 / 物品 ID" or "Drop an item here, or type its name or item ID", maxLetters = 200 })
        row.ignore = API.Button(row, kkIsZh and "忽略" or "Ignore", INPUT_H)
        row.ignore:SetWidth(IGN_W)
        hoverTip(row.ignore, kkIsZh and "永久保护该物品（即使是灰色物品也不删除），且不再建议。" or "Junk Drop never deletes it (even if it's gray) and stops suggesting it.")
        row.addAll = API.Button(row, kkIsZh and "全角色" or "For all", INPUT_H)
        row.addAll:SetWidth(ALL_W)
        row.addAll:SetPoint("RIGHT", row.ignore, "LEFT", -6, 0)
        hoverTip(row.addAll, kkIsZh and "加入所有角色共用的垃圾清单。" or "Add it to the junk list all your characters read.")
        row.add = API.Button(row, kkIsZh and "添加" or "Add", INPUT_H)
        row.add:SetWidth(ADD_W)
        row.add:SetPoint("RIGHT", row.addAll, "LEFT", -6, 0)
        hoverTip(row.add, kkIsZh and "加入当前角色的垃圾清单（按回车效果相同）。" or "Add it to this character's junk list. Enter does the same.")''',
                ),
                (
                    '''        row.bagMore = API.Button(row, "Show all", BTN_H)''',
                    '''        row.bagMore = API.Button(row, kkIsZh and "显示全部" or "Show all", BTN_H)''',
                ),
                (
                    '''        y = placeHead(row, secs.bag, 0, y, mainW, "WHITE ITEMS IN YOUR BAGS, CHEAPEST FIRST  |cffffffff" .. #bagItems .. "|r")''',
                    '''        y = placeHead(row, secs.bag, 0, y, mainW, (kkIsZh and "背包中的白色物品（按低价排序）  |cffffffff" or "WHITE ITEMS IN YOUR BAGS, CHEAPEST FIRST  |cffffffff") .. #bagItems .. "|r")''',
                ),
                (
                    '''            if row.bagMore.text then
                row.bagMore.text:SetText(row.bagAll and "Show fewer" or ("Show all " .. #bagItems))
            end''',
                    '''            if row.bagMore.text then
                if kkIsZh then
                    row.bagMore.text:SetText(row.bagAll and "收起列表" or ("显示全部 " .. #bagItems))
                else
                    row.bagMore.text:SetText(row.bagAll and "Show fewer" or ("Show all " .. #bagItems))
                end
            end''',
                ),
                (
                    '''        if beside then
            local x = mainW + GAP
            local iy = placeHead(row, secs.ignore, x, top, sideW, "IGNORED  |cffffffff" .. #ignored .. "|r")
            iy = placeLines(row, secs.ignore, "ignore", ignored, x, iy, sideW)
            y = math.max(y, iy)
        else
            y = placeHead(row, secs.ignore, 0, y + 6, mainW, "IGNORED  |cffffffff" .. #ignored .. "|r")
            y = placeLines(row, secs.ignore, "ignore", ignored, 0, y, mainW)
        end''',
                    '''        local kkIgnHead = (kkIsZh and "忽略保护  |cffffffff" or "IGNORED  |cffffffff") .. #ignored .. "|r"
        if beside then
            local x = mainW + GAP
            local iy = placeHead(row, secs.ignore, x, top, sideW, kkIgnHead)
            iy = placeLines(row, secs.ignore, "ignore", ignored, x, iy, sideW)
            y = math.max(y, iy)
        else
            y = placeHead(row, secs.ignore, 0, y + 6, mainW, kkIgnHead)
            y = placeLines(row, secs.ignore, "ignore", ignored, 0, y, mainW)
        end''',
                ),
                (
                    '''local HELP = {
    "/dropjunk - delete the cheapest junk stack.",
    "/dropjunk macro - make an action bar macro.",
    "/dropjunk add <item> - put an item on this character's junk list.",
    "/dropjunk addall <item> - put an item on the junk list for all characters.",
    "/dropjunk ignore <item> - never delete or suggest an item, even a gray one.",
    "/dropjunk remove <item> - take an item off every list (also stops ignoring it).",
    "/dropjunk list - show your lists.",
    "/dropjunk clear - empty this character's list. clearall empties the shared one, clearignored the ignored one.",
    "<item> = shift-click it into the chat line, its name, its item ID, or leave it out to use the item on your cursor.",
}''',
                    '''local HELP = kkIsZh and {
    "/dropjunk - 删除背包中最便宜的一组垃圾物品。",
    "/dropjunk macro - 创建一个动作条快捷宏。",
    "/dropjunk add <物品> - 将物品加入当前角色垃圾清单。",
    "/dropjunk addall <物品> - 将物品加入全角色共用垃圾清单。",
    "/dropjunk ignore <物品> - 永久忽略保护该物品（灰色也不删除）。",
    "/dropjunk remove <物品> - 将物品从全部清单移除（含取消忽略）。",
    "/dropjunk list - 查看当前所有清单。",
    "/dropjunk clear - 清空当前角色清单；clearall 清空共用清单，clearignored 清空忽略清单。",
    "<物品> = Shift-点击物品链接、物品名称、物品 ID，或留空以使用鼠标指针上的物品。",
} or {
    "/dropjunk - delete the cheapest junk stack.",
    "/dropjunk macro - make an action bar macro.",
    "/dropjunk add <item> - put an item on this character's junk list.",
    "/dropjunk addall <item> - put an item on the junk list for all characters.",
    "/dropjunk ignore <item> - never delete or suggest an item, even a gray one.",
    "/dropjunk remove <item> - take an item off every list (also stops ignoring it).",
    "/dropjunk list - show your lists.",
    "/dropjunk clear - empty this character's list. clearall empties the shared one, clearignored the ignored one.",
    "<item> = shift-click it into the chat line, its name, its item ID, or leave it out to use the item on your cursor.",
}''',
                ),
                (
                    '''        say("unknown command. /dropjunk help lists them.")''',
                    '''        say(kkIsZh and "未知命令，输入 /dropjunk help 查看命令列表。" or "unknown command. /dropjunk help lists them.")''',
                ),
            ],
        )
    ]


def wow_running():
    try:
        r = subprocess.run(
            ['tasklist', '/FO', 'CSV', '/NH'],
            capture_output=True, text=True, encoding='mbcs', errors='replace', timeout=10,
        )
        if r.returncode != 0:
            return True
        return any(line.lower().startswith('"wow') for line in r.stdout.splitlines())
    except Exception:
        return True


def read_text(path):
    raw_bytes = open(path, 'rb').read()
    has_bom = raw_bytes.startswith(b'\xef\xbb\xbf')
    raw = raw_bytes.decode('utf-8-sig')
    return raw.replace('\r\n', '\n'), '\r\n' in raw, has_bom


def write_text(path, text, crlf, has_bom):
    out = text.replace('\n', '\r\n') if crlf else text
    data = out.encode('utf-8')
    if has_bom:
        data = b'\xef\xbb\xbf' + data
    open(path, 'wb').write(data)


def get_version(addon_dir, toc_name):
    p = os.path.join(addon_dir, toc_name)
    if os.path.isfile(p):
        m = re.search(
            r'^## Version:\s*(\S+)',
            open(p, encoding='utf-8-sig', errors='replace').read(),
            re.M,
        )
        if m:
            return m.group(1)
    return 'unknown'


def get_targets():
    return [
        ('DaylightFieldKit', 'DaylightFieldKit.toc', build_fieldkit_hunks()),
        ('DaylightJunkDrop', 'DaylightJunkDrop.toc', build_junkdrop_hunks()),
        ('DaylightUI_HALO', 'DaylightUI_HALO.toc', build_halo_hunks()),
    ]


def run(addons_dir=None, check_only=False, wow_root=None, backup_root=None):
    if addons_dir is None:
        base = wow_root or os.environ.get('WOW_FOREVER_DIR', WOW_ROOT)
        addons_dir = os.path.join(base, 'Interface', 'AddOns')
    broot = backup_root or BACKUP_ROOT

    found_any = False
    pending_writes = []
    already_targets = []
    ready_targets = []

    for addon_name, toc_name, file_patches in get_targets():
        addon_dir = os.path.join(addons_dir, addon_name)
        if not os.path.isdir(addon_dir):
            continue
        found_any = True
        ver = get_version(addon_dir, toc_name).lstrip('v')
        safe_ver = re.sub(r'[<>:"/\\|?*]', '_', ver)
        bdir = os.path.join(broot, f'{addon_name}_{safe_ver}_原版')

        addon_pending = []
        addon_already = 0
        for rel, hunks in file_patches:
            path = os.path.join(addon_dir, *rel.split('/'))
            if not os.path.exists(path):
                return ('MISSING', f'{addon_name} 缺少文件: {rel} (v{ver})')
            text, crlf, has_bom = read_text(path)
            resolved_hunks = hunks(text) if callable(hunks) else hunks
            if all(new in text for _, new in resolved_hunks) and not any(m in text for m in OLD_MARKS):
                addon_already += 1
                continue
            if MARK in text or any(m in text for m in OLD_MARKS):
                src = os.path.join(bdir, *rel.split('/'))
                if os.path.exists(src):
                    cand_txt, cand_crlf, cand_bom = read_text(src)
                    if MARK not in cand_txt and not any(m in cand_txt for m in OLD_MARKS):
                        text, crlf, has_bom = cand_txt, cand_crlf, cand_bom
                    else:
                        return ('APPLIED_LEGACY', f'{addon_name}/{rel} 已含旧版补丁且备份非原版')
                else:
                    return ('APPLIED_LEGACY', f'{addon_name}/{rel} 已含旧版补丁；找不到原版备份回溯源')
            resolved_hunks = hunks(text) if callable(hunks) else hunks
            for idx, (old, new) in enumerate(resolved_hunks, 1):
                cnt = text.count(old)
                if cnt != 1:
                    return ('ANCHOR_MISMATCH', f'{addon_name}/{rel} 第 {idx} 段锚点匹配数={cnt}（插件可能已更新）')
                text = text.replace(old, new)
            addon_pending.append((addon_name, safe_ver, bdir, rel, path, text, crlf, has_bom))

        if not addon_pending and addon_already == len(file_patches):
            already_targets.append(f'{addon_name}(v{ver})')
        else:
            ready_targets.append(f'{addon_name}(v{ver})')
            pending_writes.extend(addon_pending)

    if not found_any:
        return ('SKIPPED', f'未安装 DaylightFieldKit / DaylightJunkDrop / DaylightUI_HALO（跳过）: {addons_dir}')
    if not pending_writes:
        return ('APPLIED', f'已应用 {MARK}: ' + ', '.join(already_targets))
    if check_only:
        summary = ', '.join(ready_targets)
        if already_targets:
            summary += '（已应用: ' + ', '.join(already_targets) + '）'
        return ('READY', f'可安全应用 {MARK} ({len(pending_writes)} 个文件待打): {summary}')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    for addon_name, safe_ver, bdir, rel, path, text, crlf, has_bom in pending_writes:
        dst = os.path.join(bdir, *rel.split('/'))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        cur, _, _ = read_text(path)
        if not os.path.exists(dst) and MARK not in cur and not any(m in cur for m in OLD_MARKS):
            shutil.copy2(path, dst)
        else:
            snap_dir = os.path.join(broot, f'{addon_name}_{safe_ver}_补丁前_{stamp}')
            s_dst = os.path.join(snap_dir, *rel.split('/'))
            os.makedirs(os.path.dirname(s_dst), exist_ok=True)
            shutil.copy2(path, s_dst)
        write_text(path, text, crlf, has_bom)

    return ('PATCHED', f'已成功打补丁 {MARK} ({len(pending_writes)} 个文件): ' + ', '.join(ready_targets))


def main(argv=None):
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    argv = list(sys.argv[1:] if argv is None else argv)
    apply_mode = '--apply' in argv
    check_only = not apply_mode
    addons_dir = None
    i = 0
    while i < len(argv):
        if argv[i] == '--addons-dir' and i + 1 < len(argv):
            addons_dir = argv[i + 1]
            i += 2
        else:
            i += 1
    if apply_mode and addons_dir is None and wow_running():
        print('[plugin_zhcn_patch] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁。')
        return 2
    status, msg = run(addons_dir=addons_dir, check_only=check_only)
    print(f'[plugin_zhcn_patch] {status}: {msg}')
    return 0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1


if __name__ == '__main__':
    sys.exit(main())
