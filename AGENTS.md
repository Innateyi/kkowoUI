# kkowoUI — Agent Engineering Guide (WoW: Forever / Interface 16001 + DaylightUI v2.6)

> 本文档为 `kkowoUI`（`DaylightUI Plugin` 套件）的最高工程约束。严禁修改兄弟目录 `D:\code\wow\DaylightUI\` 与 `D:\code\wow\DaylightUI-Plugins\` 下的任何上游源码文件。

## 1. DaylightUI 合规边界与铁律（开工前必读）

1. **源码可见、非开源合规（参见 `D:\code\wow\DaylightUI\LICENSE` 与 `AGENTS.md`）**：
   - **严禁复制** `DaylightUI` 或第三方 GPL 插件的任何代码、贴图、光效资源、布局定义、已有 `zhCN.lua` 译文或 `tests/stub.lua` 进入 `kkowoUI` Git 仓库。吸收功能须基于公开 API 净室重写。
   - **`.toc` 元数据规范**：本仓库每个子包的 `.toc` 必须满足：
     - `## Title:` 必须以 `(DaylightUI Plugin)` 结尾，且全套件永久免费。
     - `## Category: DaylightUI Plugins` 与 `## Group: <文件夹名>` 必须齐备。
     - 核心包 `kkowoUI.toc` 必须将 `Core\LocaleFix.lua` 列为**首个加载的 `.lua` 文件**。
   - **测试环境引用**：离线测试需要 `DaylightUI` 或第三方插件源码核验时，仅按本地路径只读引用（或复制到 `tempfile` 临时目录测试补丁），严禁复制到本仓库，严禁修改上游源目录。
   - **朋友整合包仓库隔离**：`kkowoUI` Git 仓库内严禁存放任何 `DaylightUI` 文件与打包产物（输出目录与 `.zip` 均在 `.gitignore` 中）；本地执行 `Tools/make_friend_pack.py` 时，直接从本地源目录（或游戏 `Interface\AddOns`）**原样抓取**完整 `DaylightUI` 目录（保留原版 `LICENSE`，不做任何修改），并随包脱敏 `DaylightUIDB`、排除 `DaylightUIAuctionDB`。
   - **原版与 PR 仓隔离及脚本路径联动**：`D:\code\wow\DaylightUI` 固定保持纯净原版上游（`dayightt/DaylightUI` `main`，只读不污染）；所有基于 `DaylightUI` 的上游 PR 改动统一落在私有仓 `D:\code\wow\DaylightUI-PR`（`Innateyi/DaylightUI-PR` `feat/kkowo-extensions`，含原版基线 + PR-1..6）。`Tools/deploy.ps1`、`Tools/make_friend_pack.py` 与 `Tools/tests/run_tests.py` 均默认读取 `D:\code\wow\DaylightUI-PR`，并支持通过环境变量 `DAYLIGHTUI_DIR` 覆写。
2. **仅使用公开 API（`D:\code\wow\DaylightUI\API.md`，API v1.22）**：
   - 只调用 `API.md` 承诺的 `DaylightUI:RegisterPlugin` / `RegisterModule` / `DaylightUI.API.*` / `me.*` / `DaylightUI.AuctionPrices` 与 `Core/LocaleFix.lua` 的 `DaylightUI.LOCALE` / `DaylightUI.L` 运行时词条补齐。
   - **严禁依赖内部字段**：禁止使用 `Style.ClipLike`、`f.cost`、`DaylightUI:GetModule("UnitFrames").ns`（及任何 `GetModule(...).ns` 内部访问）。确无公开接口的能力，记录到「建议向上游提 PR」清单，严禁硬编码内部字段。
   - **严禁残留退役集成与全局抢占**：
     - 严禁出现 `EllesmereUI`、`EllesmereUIDB`、`ElvUI`、`ElvDB` 残留；对 `Polestar` 仅允许白名单文件内的轻量只读互操作（`Core/Init.lua` 登录静音、`QoL/PolishAndAudio.lua` 扫描跳过前缀、`kkowoUI_Integrations/PatchAndGuard.lua` 只读补丁标记巡检，需带 `-- kk-allow-polestar-interop:`，以及 `Core/DB.lua` 迁移清理 `-- kk-allow-migration:`），严禁钩挂 Polestar 内部逻辑或复制其代码；已退役模块（`Polestar*`、`nodeReminder`、`hunterPetFeed`、`WaypointBridge`、`GroundPin`、`TransportGuide`、`MacroAndSocial.autoPickBestReward`、`ForeverFishing`/`OpenMap` 皮肤等）不再维护或恢复。
     - **严禁写入 `DAMAGE_TEXT_FONT`**：伤害数字字体由 DaylightUI 原生唯一主控，`kkowoUI_Media` 仅向 `LibSharedMedia-3.0` 注册战伤字体。
   - **不修改上游源码目录**：绝不修改 `D:\code\wow\DaylightUI\` 与 `D:\code\wow\DaylightUI-Plugins\`；外置补丁（`Patches/plugin_zhcn_patch.py`、`Patches/halo_auction_tooltip.py`、`Patches/openmap_perf_optimize.py`、`Patches/polestar_nav_optimize.py`）仅作用于游戏目录或打包副本并保留原版备份。
3. **HALO × PR-3 冷却预设操作备注**：
   - 不修改 `DaylightUI_HALO` 源码：`HALO`（`CooldownEditor.lua:836-838`）会在 `/cdm` 内嵌编辑页隐藏药丸工具栏按钮，导致 PR-3 的药丸按钮不可见；请始终通过 **`DUI 选项 › 动作条 › 冷却布局 › 预设`** 下拉菜单访问 PR-3 冷却预设。
4. **脚本永不删除文件 & 测试前全量备份**：
   - 所有部署、清理、迁移脚本**严禁删除任何文件**；旧插件目录、旧 `SavedVariables`（含 `.lua` 与 `.lua.bak`）、旧补丁一律**移入** `D:\code\wow\backups\<说明>_<时间戳>\`。
   - 每次进游戏测试前必须全量备份：`Tools/deploy.ps1` 会将整个 `_forever_\Interface\AddOns` 与整个 `_forever_\WTF` 完整复制到 `D:\code\wow\backups\测试前全量_<时间戳>\`，且**检测到魔兽世界进程（`Wow*`）运行时必须直接拒绝执行**，绝不绕过或强杀进程。

## 2. 目录结构（5 包架构 · DB Schema v5）

```text
Addon/
├── kkowoUI/                       # 核心插件：kkowoUI (DaylightUI Plugin)
│   ├── kkowoUI.toc                # 首位加载 Core\LocaleFix.lua；Deps: DaylightUI, kkowoUI_Media
│   ├── Core/
│   │   ├── LocaleFix.lua          # [首位] zhCN 运行时兜底与第三方插件词条注入（零覆写上游）
│   │   ├── Data/DaylightZh.lua    # DaylightUI 轻量兜底与旧版误翻守卫
│   │   ├── Data/PluginZh.lua      # 第三方插件运行时 zhCN 桥接（HALO / FieldKit / JunkDrop + 键位名）
│   │   ├── Init.lua               # 命名空间、12.x 保密值守卫、OOC/受限态队列、登录刷屏过滤（含 Polestar/KkowoGuides/MeiGuides）
│   │   ├── DB.lua                 # kkowoUIDB Schema v5（清理退役导航/插旗/航线/选赏键与 _navprobe）
│   │   ├── Plugin.lua             # RegisterPlugin / F.IsPluginActive(-kkowo 别名) / /dui 设置页 / /kk 路由与自检
│   │   ├── AnimKit.lua            # 纯 AnimationGroup + C_CurveUtil 动效原语（零常驻 OnUpdate）
│   │   └── LiveRecorder.lua       # 只读战斗/副本/污染遥测与书签
│   ├── QoL/
│   │   ├── ChannelBar.lua         # 精简版频道条（世/综/会/团/队/密/喊/说/骰 + 世界频道 + 停靠 chat）
│   │   ├── WorldNames.lua         # 无限服英文传送门/船只软交互名牌 zhCN
│   │   ├── InstanceTracker.lua    # 5/h & 30/24h 爆本统计 + 团本 CD + 升级还需击杀数估算 + DataText(instances/xprate)
│   │   ├── MarkBar.lua            # 目标头像 11 按钮两层安全圆环（默认 "ring" 隐藏横条）与经典横条（"bar"）双模式
│   │   ├── NameplateAndPerf.lua   # 友方/主城姓名板 CVar 策略 + 主城/团本/低帧自动画质
│   │   ├── MacroAndSocial.lua     # 宏窗扩展/法术升最高级 + 右键复制双段姓氏/邀会
│   │   └── PolishAndAudio.lua     # 8 种族近战受击呻吟&拉弓静音 + 野兽训练师过滤 + 飘字分级（让路 Essentials NameplateText）
│   ├── CombatFX/                  # 精简版战斗动效（全部服从 API.MotionOn()，零常驻 OnUpdate）
│   │   ├── HealthTrail.lua        # player/target/focus 掉血残影（API.Attach + 自建遮罩 + 按需启停）
│   │   ├── CastFinishFX.lua       # 施法完成闪光 + PR-4 打断抖动（API.Attach(castbar)）
│   │   ├── CastManaPredict.lua    # PR-4 施法法力消耗预测呼吸条
│   │   ├── LowHealthVignette.lua  # 12.x 曲线驱动低血量四边屏幕暗角
│   │   ├── GlowStyles.lua         # me.AddGlowStyle("kkowo_breath", ...)
│   │   └── ExecutePulse.lua       # [可选，默认关] 目标斩杀线脉冲（C_CurveUtil）
│   └── Modules/
│       └── TestHarness.lua        # 对接 me.RegisterTestPart 融入 /dui test
├── kkowoUI_ClassPack/             # 职业套件：kkowoUI ClassPack (DaylightUI Plugin)
│   ├── MountAndHunter.lua         # 上马换加速装 + 猎人弹药预警 + AddTooltipLines 野兽技能
│   ├── SpellSounds.lua            # 猎人弓/弩/枪 10 技能定制音效
│   ├── SoulstoneAlert.lua         # 术士 5 级灵魂石全团追踪 + 中文 TTS
│   ├── ClassEmote.lua             # 9 职业副本/队聊 RP 喊话与编辑器
│   ├── WeaponProcsContainer.lua   # 客户端光环容器战斗内无污染监测（受止损规则约束）
│   └── WeaponProcs.lua            # 武器/饰品触发逻辑（接入 PR-2 官方触发通道，战斗不双显）
├── kkowoUI_Integrations/          # 生态集成：kkowoUI Integrations (DaylightUI Plugin)
│   ├── PatchAndGuard.lua          # PatchGuard(OpenMap / plugin_zhcn_patch) + DaylightFishing 右键钓鱼让渡
│   ├── ScalesBridge.lua           # me.Paint("bagslot") 升级箭头 + Scales 皮肤
│   ├── ThirdPartySkins.lua        # DungeonsForever + BugSack（让路 DaylightAddonSkins）
│   ├── TooltipDataExt.lua         # me.AddTooltipLines（分解开 / 采集开且让路 DaylightRecipes / 法伤关）
│   ├── CooldownPresets.lua        # 9 职业 PR-3 冷却布局预设（HALO 下通过 DUI 选项 › 动作条 › 冷却布局 › 预设访问）
│   └── Data/                      # ThirdPartyZh / TooltipExt Data + PrettyTooltip_LICENSE.txt
├── kkowoUI_KeybindBoard/          # [LoD] kkowoUI KeybindBoard (DaylightUI Plugin)
└── kkowoUI_Media/                 # [资产包] kkowoUI Media (DaylightUI Plugin)

Patches/
├── openmap_restore_name.py        # OpenMap-kkowo 还原标准名 OpenMap（含 SV 表名迁移）
├── openmap_perf_optimize.py       # OpenMap 开图/缩放/关图性能优化补丁（v3，含全局签名）
├── polestar_nav_optimize.py       # Polestar 0.4.4.2 导航/怪区优化 + DaylightUI 拍卖行桥接补丁（v7，跳过官方已修复的 MobMarkers）
├── plugin_zhcn_patch.py           # FieldKit / JunkDrop / HALO 加载期与运行时简体中文补丁（层 2）
├── halo_auction_tooltip.py        # HALO 1.0.2 不再吞掉 DaylightUI 拍卖行物品价格行（只包 FillLines）
├── bigwigs_classic_forever_toc.py # BigWigs_Classic v12.1.3+ Forever 16001/camelot TOC 补丁
└── scales_kkowo_rename.py         # Scales 可选脱钩改名脚本
```

## 3. Lua 5.1、战斗安全与 WoW 12.x 保密值红线

- **Lua 5.1 严格兼容**：禁止 `//`、`goto`、`::label::`、`bit32`、`table.pack`/`table.unpack`；位运算使用 `bit.*`；文件内符号一律 `local`；多返回值区域/子框使用 `{ obj:GetRegions() }` / `{ obj:GetChildren() }`；`CreateTexture` / `SetDrawLayer` 的 sublevel 严格在 `-8..7`。
- **零污染与战斗保护（0 Taint）**：
  - 绝不对 DaylightUI 框体或暴雪受保护框体调用 `hooksecurefunc`，绝不在战斗中对受保护框体执行 `SetPoint` / `SetSize` / `SetScale` / `Show` / `Hide` / `EnableMouse` / `SetAttribute` / `SetCVar`；须在 `InCombatLockdown()` 时推迟至 `PLAYER_REGEN_ENABLED`（光环/受限态须等待限制解除）。
  - 所有视觉附加层统一绘于 `API.Attach(frame)` 普通子框；`MarkBar` 圆环采用两层安全架构（外层 `anchorFrame` 挂 `SecureHandlerStateTemplate` + `RegisterStateDriver` 显隐与目标丢失收起，内层 `ringFrame` 容纳 11 枚 `SecureActionButtonTemplate` 按钮 + `useOnKeyDown = false` + `SecureHandlerWrapScript` 点击后安全自动收起），严禁直接将 visibility StateDriver 挂在圆环本体或介入目标单位框体点击。
  - 全库严禁写入 `DAMAGE_TEXT_FONT`。
- **12.x 保密值守卫**：战斗/副本/Boss/PvP 中单位血量、能量、姓名、施法信息、团队标记与光环字段均可能为机密值。严禁在 `if`、`<`/`>`、`+`/`-` 中直接操作未知战斗值；统一先判断 `not F.IsSecret(v)`（或 `F.PlainNumber`/`F.PlainString`），阈值/进度动效走 `C_CurveUtil.CreateCurve()` 或 `StatusBar:SetValue` / `SetTimerDuration`。
- **禁止注册 `COMBAT_LOG_EVENT_UNFILTERED`**：16001 客户端直接触发 `ADDON_ACTION_FORBIDDEN`，核心注册器默认拦截。
- **性能与动效红线**：全部 CombatFX 必须服从 `DaylightUI.API.MotionOn()`；严禁新增常驻空转 `OnUpdate`（使用事件驱动、`AnimationGroup`、`C_CurveUtil` 或追平即置 `nil` 的按需 `OnUpdate`）；循环 `AnimationGroup` 须挂 `OnShow` 与 `LOADING_SCREEN_DISABLED` 重启保护。

## 4. 离线门禁、自动熔断与交付闭环

1. **三道离线门禁（每阶段完成后立刻执行，以真实终端输出为准）**：
   - `node Tools/check.js --selftest` & `node Tools/check.js` → **0 错误 0 警告**（自动校验 Lua 5.1 语法、全局污染、保密值顺序、DUI 内部字段禁用、零 EUI/ElvUI/Polestar 残留、禁写 `DAMAGE_TEXT_FONT`、`.toc` Title `(DaylightUI Plugin)` 后缀及目录合规）。
   - `python Tools/tests/run_tests.py` → **100% PASS**（含无 Polestar 加载、DB v4 迁移、MarkBar 安全圆环、WaypointBridge 坐标解析、InstanceTracker 击杀估算、4 处让路、双层简体中文 Lua 5.1 编译与占位符一致性）。
   - `python Tools/tests/test_audit_regression.py` → **100% PASS**。
2. **独立 Git Commit 节点**：按清晰功能边界做本地 `git commit`（Conventional Commit 格式，未经用户要求绝不 `git push`）。
3. **自动熔断机制**：若同一阶段连续修复 **3 次**仍无法通过离线检查或 mock 测试，立即停止执行并输出阻塞报告，绝不带病进入下一阶段。
4. **安全部署**：确认魔兽世界已完全退出后运行 `powershell -ExecutionPolicy Bypass -File Tools\deploy.ps1`（自动先做全量备份至 `backups\测试前全量_<时间戳>`，再部署插件与归档旧包）。
