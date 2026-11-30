# kkowoUI — Agent Engineering Guide (WoW 12.1 / Interface 16001 + EllesmereUI)

## 1. 运行环境与代码红线
- **Lua 5.1 严格兼容**：只用 Lua 5.1 语法（位运算用 `bit` 库；避免 `//`、`& | ~`、`goto`、`::label::`、`bit32`、`table.pack/unpack`）。
- **零全局污染与命名空间**：文件内变量/函数一律 `local`。核心包（`Addon/kkowoUI/`）使用 `local _, F = ...`；其余 8 个子包使用 `local F = _G.kkowoUI`。新增/删除文件必须同步更新对应 `.toc`，且保证零循环依赖与零调试 `print()`。
- **真实 API 与模块约定**：调用 WoW API 或 **EllesmereUI（EUI）** 内部方法前先在代码库检索确认签名（本项目集成的是 EllesmereUI，不是 ElvUI）。注册模块让位第三方插件使用 `yieldIfLoaded = { "..." }`（不是 `yieldTo`）；`W:DualRow` 单控件行第四参传 `blank`；收集多返回值区域/子框使用 `{ obj:GetRegions() }` / `{ obj:GetChildren() }`；`CreateTexture` sublevel 保持在 `-8..7`。

## 2. 战斗安全与 WoW 12.1 机密守卫
- **战斗保护（0 Taint）**：对受保护框体（`SecureUnitButtonTemplate`、`SecureActionButtonTemplate`、UnitFrames、ActionBars、Castbars、MirrorTimers 等）的 `SetPoint`/`SetSize`/`SetScale`/`Show`/`Hide`/`EnableMouse`/`SetAttribute` 及 `SetCVar`，必须在 `InCombatLockdown()` 时通过 `F.RunOutOfCombat(key, fn)` 或 `F.CombatDefer(key, fn)` 延后至 `PLAYER_REGEN_ENABLED` 执行；战斗中禁止动态创建或销毁受保护子框体。
- **12.1 机密值与禁读框体**：任何 `IsForbidden()`、`IsShown()`、`DoesClipChildren()`、`IsObjectType()`、`IsDesaturated()`、`IsResting()`、`GetInstanceInfo()` 或 `Unit*()` 返回值均可能为机密值。统一使用 `F.IsForbiddenFrame(obj)`、`F.SafeIsShown(obj)`、`F.IsSecret(v)`、`F.PlainNumber(v, fb)`、`F.PlainString(v, fb)`，且在任何布尔判断或比较前先 `pcall` + 校验 `not F.IsSecret(v)`。
- **禁止注册 `COMBAT_LOG_EVENT_UNFILTERED`**：12.x（含无限服 16001）客户端会直接抛 `ADDON_ACTION_FORBIDDEN`（BugSack 记为「尝试调用保护功能 'UNKNOWN()'」），该事件本身也不给数据。`Core/Modules.lua` 的 `BLOCKED_EVENTS` 已把它列为红线，`ModuleProto:RegisterEvent` 会拒绝；离线回放/单测走 `WeaponProcs:FeedCLEU()` 注入，不要绕过。

## 3. 视觉、动效与 EUI 解锁协议
- **视觉与动效收口**：材质、字体、配色、圆角与 1px 像素对齐统一走 `Core/Theme.lua`、`Core/StyleTokens.lua`、`Core/MotionEngine.lua`；重锚定框体调用 `SetPoint` 前先 `ClearAllPoints()`。
- **统一解锁静默**：所有解锁状态检查与监听统一走 `F.Mover.IsUnlocked()` 与 `F.Mover.RegisterUnlockCallback(key, fn)`（`OnDisable` 时传 `nil` 注销），避免绕开 `F.Mover` 直接挂 EUI 无序 `pairs()` 监听。解锁期必须冻结所有演示/循环动画并停止（`Hide()` 或清空 `OnUpdate`）非必要轮询帧；Shift 拖拽入口需加 `not F.Mover.IsUnlocked()`；装饰性或 `SetIgnoreParentScale(true)` 覆盖层标记 `_kkMoverIgnore = true`。

## 4. 交付闭环（门禁 → 测试 → 提交 → 部署）
每次代码修改完成前，必须按序满足以下**可检查的完成判据**：

1. **跑通全部三道门禁（必须以真实终端输出为准）**：
   - `node Tools/check.js` → **0 错误 0 警告**
   - `python Tools/tests/test_audit_regression.py` → **100% PASS**
   - `python Tools/tests/run_tests.py` → **100% PASS**
2. **拒绝假测试**：修复实机 Bug 或新增特性时，同步在 `Tools/tests/test_audit_regression.py`（及必要时 `Addon/kkowoUI/Modules/TestHarness.lua` `/kktest`）补写可复现该 Bug 的真实回归用例。机密值测试必须使用 `Tools/tests/wow_mock.lua` 的 `NewSecret` + `WasSecretChecked`；解锁测试必须走 `EllesmereUI:EnterUnlockMode` / `DragUnlockElement` / `ExitUnlockMode`。
3. **每次修改后必须本地 `git commit`**：三道门禁全绿后，只暂存本次改动相关文件并提交清晰的 Conventional Commit（如 `fix(mover): ...`），**默认只本地 `commit`，未经用户明确要求不执行 `git push`**。
4. **安全部署与验收**：需要同步到游戏目录时运行 `powershell -ExecutionPolicy Bypass -File Tools\deploy.ps1`（若检测到魔兽世界运行被脚本拦截，停止并提示用户退出游戏，绝不绕过或强杀进程）；汇报结果时附最小化的游戏内 `/kktest` 验收指令。
5. **疑难定位**：缺少实机框体名、堆栈或事件流时，主动向用户索取 `/fstack`、`/etrace`、`/kk clickcheck`、`/kk fade why` 或 BugSack 报错；遇到需求歧义或破坏性重构先与用户确认，用户已明确要求直接修复时则按根因一次改透。
