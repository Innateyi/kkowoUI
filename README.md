# kkowoUI

![kkowoUI](KkowoUI_cover.png)

面向《魔兽世界：无限》（WoW Forever，Interface `16001`）的 **[DaylightUI](https://github.com/dayightt/DaylightUI) 扩展插件套件**（`DaylightUI Plugin`），全部扩展选项原生融入 `/dui` 设置面板，亦可输入 `/kk` 快捷操作。

当前版本：**v3.0.0**（DB Schema v4；旧版 `KkowoUI` / `kkowoUI v2/v3` 存档自动无损迁移并自动清理废弃键与历史 CVar）。

## 安装与补丁

1. 将仓库 `Addon/` 下的全部 5 个 `kkowoUI*` 目录复制到 `_forever_\Interface\AddOns\`，并确保已安装 `DaylightUI`（推荐 v2.6+）。
2. 如同时使用 `OpenMap`、`BigWigs_Classic`、`DaylightFieldKit`、`DaylightJunkDrop`、`DaylightUI_HALO` 或 `Scales`，请在**完全退出魔兽世界后**运行：

```bash
python Tools/apply_patches.py --check   # 只读检查补丁状态（游戏运行时安全）
python Tools/apply_patches.py --apply   # 退出游戏后一键应用（自动备份至 backups\）
```

外置补丁清单（均幂等、带版本标记与原版备份，绝不修改上游源码池）：
- `Patches/openmap_perf_optimize.py`：`OpenMap` 开图/缩放/关图卡顿优化（v4，含 `OPENMAP_KKOWO_PERF_VER` 巡检签名）；
- `Patches/plugin_zhcn_patch.py`：`DaylightFieldKit`、`DaylightJunkDrop` 与 `DaylightUI_HALO` 加载期及运行时简体中文补齐；
- `Patches/halo_auction_tooltip.py`：`DaylightUI_HALO` 1.0.2 不再吞掉 DaylightUI 拍卖行物品提示里的价格行（HALO 自身不画该行）；
- `Patches/bigwigs_classic_forever_toc.py`：`BigWigs_Classic` v12.1.3+ WoW Forever（`16001` / `camelot`）TOC 兼容补丁；
- `Patches/scales_kkowo_rename.py`：`Scales` 可选脱钩改名（`Scales-kkowo`）。

## 5 包架构

| 子插件 | 加载方式 | 说明 |
| --- | --- | --- |
| `kkowoUI` | 常驻 | 首位加载 `LocaleFix` + `DaylightZh` / `PluginZh` 简体中文桥接；DB v4 迁移；独占 QoL（精简频道条、目标头像 11 按钮安全圆环、大地图坐标框、3D 点地标点、升级击杀数估算、航线指引、无限服软交互汉化等）与精简 CombatFX |
| `kkowoUI_Media` | 常驻 | 字体（注册至 `LibSharedMedia-3.0`，供 DaylightUI 原生伤害字体与全局字体选用）、POT 材质、1024×1024 SDF 高清团队标记图集与猎人技能音效 |
| `kkowoUI_ClassPack` | 常驻 | 上马自动换加速装、猎人弹药预警与野兽技能提示、猎人 10 技能定制音效、术士 5 级灵魂石全团追踪 + 中文 TTS、9 职业副本喊话与武器/饰品触发监控（接入 PR-2 官方触发通道） |
| `kkowoUI_Integrations` | 常驻 | `PatchAndGuard`（`DaylightFishing` 右键钓鱼防冲突 + `OpenMap` / `plugin_zhcn_patch` 补丁巡检）、`ScalesBridge` 背包升级箭头、`ThirdPartySkins`（`DungeonsForever` + 轻量让路 `BugSack`）、`TooltipDataExt`（分解/采集/法伤提示）与 9 职业 PR-3 冷却布局预设 |
| `kkowoUI_KeybindBoard` | 按需加载 | `/kk keys` 可视化键盘键位图，支持拖拽绑键与战斗自动锁定 |

## 主要功能

- **目标头像 11 按钮安全圆环（`QoL/MarkBar.lua`）**：支持 `"ring"`（默认）与 `"bar"` 双模式；`"ring"` 模式下自动隐藏独立横条并保留全局高清团队标记图集替换。采用两层战斗安全架构（外层 `anchorFrame` 经 `me.Paint("unit")` 锚定目标头像外沿并由 `SecureHandlerStateTemplate` + `RegisterStateDriver` 托管显隐；内层 `ringFrame` 容纳 8 枚标记 + 清除 + 就位 + 倒数共 11 枚 `SecureActionButtonTemplate` 按钮），支持战斗中展开、点击打标后自动收起且零 taint。
- **大地图坐标输入框与 3D 点地插旗（`QoL/WaypointBridge.lua`、`QoL/GroundPin.lua`）**：在 `WorldMapFrame` 嵌入紧凑的 DUI 风格 `X, Y` 坐标输入框（兼容 `42.5, 68.1` / `42 68` 与越界保护）+ 一键发送当前坐标聊天链接，直连 `DaylightUI` 导航 / `C_Map.SetUserWaypoint` + `C_SuperTrack`；搭配 `GroundPin` 快捷键 3D 地面标点。
- **副本进度与升级击杀数估算（`QoL/InstanceTracker.lua`）**：统计 5/h 与 30/24h 爆本进度、团本 CD 与经验速率，并通过 `PLAYER_XP_UPDATE` + `QUEST_TURNED_IN`（零 `OnUpdate`）维护最近 10 次有效击杀 XP 滑动均值（自动处理跨级正向增量并过滤交任务后 2 秒内跳变），在信息栏与提示中显示 `还需约 N 次击杀升级`（满级自动隐藏）。
- **生态协作与自动让路**：内置 `F.IsPluginActive`（支持 `-kkowo` 别名回退），在 4 处入口自动避让对应生态插件：`MacroAndSocial` 让路 `RXPGuides` 奖励推荐、`PolishAndAudio` 让路 `DaylightEssentials` `NameplateText`、`ThirdPartySkins` 让路 `DaylightAddonSkins`（`BugSack` 皮肤）、`TooltipDataExt` 让路 `DaylightRecipes` 采集提示；`PatchAndGuard` 检测到 `DaylightFishing` 时通过 `me.Override("QoL", "fishClick", false)` 无损让渡右键钓鱼。
- **全生态双层简体中文**：层 1 `Core/Data/PluginZh.lua` 仅在 `zhCN` 且上游 `DUI.L` 缺失时补入（绝不覆盖上游译文）；层 2 `Patches/plugin_zhcn_patch.py` 补齐早于 `kkowoUI` 加载的 `DaylightFieldKit`、`DaylightJunkDrop` 与 `DaylightUI_HALO` 加载期/运行时文案，实现零半英文残留。
- **精简战斗动效与 12.x 机密值安全**：全部 CombatFX（`HealthTrail`、`CastFinishFX` + 打断抖动、`CastManaPredict`、`LowHealthVignette`、`GlowStyles`、`ExecutePulse`）服从 `DaylightUI.API.MotionOn()`，零 CLEU、零常驻 `OnUpdate`，严格兼容 Interface `16001` 机密值与 `DAMAGE_TEXT_FONT` 单主控（由 DaylightUI 原生负责，kkowoUI 仅通过 LSM 提供战伤字体）。

> **HALO 与 PR-3 冷却预设操作提示**：若同时启用 `DaylightUI_HALO`，`HALO` 会在 `/cdm` 内嵌编辑页隐藏药丸工具栏按钮，导致 PR-3 的药丸按钮不可见；此时请直接通过 **`DUI 选项 › 动作条 › 冷却布局 › 预设`** 下拉菜单访问与切换 `kkowoUI` 提供的 9 职业冷却预设。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `/kk` 或 `/dui kk` | 打开 `/dui` 中的 `kkowoUI` 选项页 |
| `/kk keys` | 打开可视化键位图（按需加载 `kkowoUI_KeybindBoard`） |
| `/kk status` | 查看版本、模块运行状态与让路概况 |
| `/kk selftest` | 运行核心模块与存档 Schema v4 自动化自检 |
| `/kk clickcheck` | 隐形挡点击全屏排查（战斗安全只读） |
| `/kk test ui` / `edge` / `reset` | 触发 `/dui test` 联动预览与边界校验 |
| `/kk rec` | 只读战斗/副本遥测录制器（`status` / `on` / `off` / `mark` / `clear`） |
| `/kk loginlog` | 查看被折叠的登录刷屏汇总 |

## 离线质量门禁

```bash
node Tools/check.js --selftest          # 静态检查器自检
node Tools/check.js                     # Lua 5.1 / 机密值 / 零 Polestar / 禁写 DAMAGE_TEXT_FONT 门禁
python Tools/tests/run_tests.py         # Lua 5.1 (lupa) 自动化回归与双层汉化测试
python Tools/tests/test_audit_regression.py  # 打包与脱敏审计回归
```

## 许可

kkowoUI 原创代码、贴图与脚本采用 **CC BY-NC-SA 4.0**（署名-非商业性使用-相同方式共享 4.0）许可发布（见 [LICENSE](LICENSE)）：

- 欢迎个人免费游玩、学习及非商业分享（须保留 `Innateyi / kkowoUI` 署名与仓库链接，修改后公开分发须采用相同协议）。
- **禁止一切商业用途**（含平台售卖、付费群/付费链接分发、商业打包搭售等）。
- `Addon/kkowoUI_Integrations/Data/TooltipExt/PrettyTooltip_LICENSE.txt` 保留上游 PrettyTooltip 原 MIT 许可；`DaylightUI` 及各第三方插件版权归各自作者所有。
