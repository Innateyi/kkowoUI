# -*- coding: utf-8 -*-
"""
kkowoUI (DaylightUI Plugin) 边界条件、合规与保密值专项回归测试套件
"""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from run_tests import ADDON_BASE, DAYLIGHT_DIR, REPO, boot_all, create_env


def run_all():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    passes, failures = [], []

    def check(name, fn):
        try:
            detail = fn()
            passes.append((name, detail))
            print(f'[PASS] {name}: {detail}')
        except Exception as e:
            failures.append((name, str(e)))
            print(f'[FAIL] {name}: {e}')

    # 1. Secret value safety & AnimKit zero-idle OnUpdate
    def test_01_secret_and_animkit_real():
        lua, mock, _ = boot_all()
        s = mock.NewSecret('unitHealth')
        lua.globals().__TEST_S = s
        ok = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local s = _G.__TEST_S
            assert(F.IsSecret(s) == true, "IsSecret failed")
            assert(F.PlainNumber(s, -1) == -1, "PlainNumber failed")
            assert(F.PlainString(s, "fb") == "fb", "PlainString failed")
            -- OnDemand OnUpdate clears itself automatically
            local fr = CreateFrame("Frame", "TestAnimOnDemand", UIParent)
            local n = 0
            F.AnimKit.StartOnDemand(fr, function()
                n = n + 1
                return n >= 2
            end)
            _G.__TEST_OD_FR = fr
            return true
        end)()''')
        assert ok is True
        assert mock.WasSecretChecked(s) >= 1, '未真正调用 issecretvalue'
        mock.TickOnUpdates(0.05)
        mock.TickOnUpdates(0.05)
        has_script = lua.eval('_G.__TEST_OD_FR:GetScript("OnUpdate") ~= nil')
        assert has_script is False, '按需 OnUpdate 完成后未自动置 nil'
        return '12.x 机密值守卫与按需 OnUpdate 自动撤除通过'

    check('回归-01：12.x 保密值守卫与 AnimKit 零常驻轮询', test_01_secret_and_animkit_real)

    # 2. Compliance & isolation check (no DaylightUI files copied into kkowoUI git repo)
    def test_02_compliance_and_isolation():
        assert not (REPO / 'Tools' / 'tests' / 'stub.lua').exists(), '禁止将 DaylightUI stub.lua 复制进仓库'
        for p in ADDON_BASE.iterdir():
            assert not p.name.lower().startswith('daylightui'), f'Addon 下禁止混入 DaylightUI 目录: {p.name}'
        assert not (REPO / 'Patches' / 'daylightui_zhcn_patch.py').exists(), '禁止保留修改 DaylightUI 源文件的补丁脚本'
        assert not (REPO / 'Patches' / 'eui_chat_tab_fast.py').exists(), '旧 EUI 补丁未移除'
        # Verify all 5 .toc files end with (DaylightUI Plugin)
        tocs = sorted(ADDON_BASE.glob('kkowoUI*/*.toc'))
        assert len(tocs) == 5, f'应为 5 个子包，当前 {len(tocs)} 个'
        for tp in tocs:
            txt = tp.read_text(encoding='utf-8')
            assert '(DaylightUI Plugin)' in txt, f'{tp.name} Title 缺少 (DaylightUI Plugin)'
            assert 'Category: DaylightUI Plugins' in txt, f'{tp.name} 缺少 Category'
        # Verify deploy.ps1 has full pre-deploy backup, retire archive, DryRun, & WoW running guard
        dep = (REPO / 'Tools' / 'deploy.ps1').read_text(encoding='utf-8')
        assert 'deploy_$stamp' in dep, 'deploy.ps1 缺少 deploy_<时间戳> 全量备份'
        assert 'retire_$stamp' in dep, 'deploy.ps1 缺少 retire_<时间戳> 退役归档目录'
        assert "Get-Process -Name 'Wow*'" in dep, 'deploy.ps1 缺少游戏运行拦截'
        assert '[switch]$DryRun' in dep, 'deploy.ps1 缺少 -DryRun 模拟模式'
        assert 'third_party.json' in dep, 'deploy.ps1 未读取 Profiles/third_party.json'
        assert 'Remove-Item' not in dep, 'deploy.ps1 严禁调用 Remove-Item 删除文件'
        # Verify retired navigation/pin/transport QoL modules & Bindings.xml are removed from kkowoUI repo
        for retired_file in (
            'kkowoUI/QoL/WaypointBridge.lua',
            'kkowoUI/QoL/GroundPin.lua',
            'kkowoUI/QoL/TransportGuide.lua',
            'kkowoUI/Bindings.xml',
        ):
            assert not (ADDON_BASE / retired_file).exists(), f'退役文件应已归档移除: {retired_file}'
        return '5 包合规、仓库零拷贝隔离、退役导航模块归档移除与 deploy.ps1 安全铁律全部通过'

    check('回归-02：DaylightUI 合规边界、5 包结构与部署安全铁律', test_02_compliance_and_isolation)

    # 3. DaylightUI AuctionPrices public API bridge (1.15)
    def test_03_auction_prices_api():
        lua, mock, _ = boot_all()
        p = lua.eval('kkowoUI.GetAuctionPrice(6303)')
        assert p == 2500, f'DaylightUI.AuctionPrices.Item 未正确桥接: {p}'
        p_link = lua.eval('kkowoUI.GetAuctionPrice("|cff9d9d9d|Hitem:6303::::::::1:::::::|h[Fish]|h|r")')
        assert p_link == 2500, f'itemLink 解析价格失败: {p_link}'
        return 'F.GetAuctionPrice 已无缝切换至 DaylightUI.AuctionPrices.Item 公开 API'

    check('回归-03：DaylightUI.AuctionPrices 公开 API 桥接', test_03_auction_prices_api)

    # 4. Out-of-combat queue ordering & combat defer safety
    def test_04_ooc_queue():
        lua, mock, _ = boot_all()
        mock.SetInCombat(True)
        lua.execute(r'''
            _G.__OOC_ORDER = {}
            kkowoUI.RunOutOfCombat("k1", function() table.insert(_G.__OOC_ORDER, "first_old") end)
            kkowoUI.RunOutOfCombat("k2", function() table.insert(_G.__OOC_ORDER, "second") end)
            kkowoUI.RunOutOfCombat("k1", function() table.insert(_G.__OOC_ORDER, "first_new") end)
        ''')
        assert len(list(lua.globals().__OOC_ORDER.values())) == 0, '战斗中不应提前执行 OOC 队列'
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        order = list(lua.globals().__OOC_ORDER.values())
        assert order == ['first_new', 'second'], f'OOC 队列顺序或去重异常: {order}'
        return '脱战队列保序与同 key 替换通过'

    check('回归-04：脱战队列保序与去重安全', test_04_ooc_queue)

    # 5. Phase 2 regression: MarkBar useOnKeyDown=false + secret raid idx, Macro low-rank upgrade, Quest best vendor reward safety
    def test_05_phase2_regressions():
        lua, mock, _ = boot_all()
        s = mock.NewSecret('raidIdx')
        lua.globals().__TEST_RAID_S = s
        ok = lua.eval(r'''(function()
            local F = _G.kkowoUI
            -- 1) MarkBar: default ring mode hides barFrame, both bar & ring buttons have useOnKeyDown == false, secret SetRaidTargetIconTexture safe
            local mb = _G.kkowoUI_MarkBar
            local ring = _G.kkowoUI_MarkRing
            assert(mb ~= nil and not mb:IsShown(), "MarkBar barFrame should exist and stay hidden in default ring mode")
            assert(ring ~= nil and not ring:IsShown(), "MarkRing should exist and start hidden")
            local kids = { mb:GetChildren() }
            assert(#kids == 11, "MarkBar should have 11 secure buttons, got " .. tostring(#kids))
            for i = 1, #kids do
                assert(kids[i]:GetAttribute("useOnKeyDown") == false, "bar button missing useOnKeyDown=false")
            end
            local rkids = { ring:GetChildren() }
            assert(#rkids == 11, "MarkRing should have 11 secure buttons, got " .. tostring(#rkids))
            for i = 1, #rkids do
                assert(rkids[i]:GetAttribute("useOnKeyDown") == false, "ring button missing useOnKeyDown=false")
            end
            local tex = mb:CreateTexture(nil, "ARTWORK")
            SetRaidTargetIconTexture(tex, _G.__TEST_RAID_S)

            -- 2) MacroAndSocial: low-rank spell scanner & upgrader
            local ms = F.Modules.Get("macroAndSocial")
            _G.GetNumMacros = function() return 1, 0 end
            _G.GetMacroInfo = function(idx)
                if idx == 1 then return "Arcane", 1, "/cast 奥术射击(等级 1)" end
            end
            local editedBody = nil
            _G.EditMacro = function(idx, _, _, body) editedBody = body end
            local up = ms.UpgradeLowRankMacros({ ["奥术射击"] = { rank = 5 } })
            assert(up == 1 and editedBody == "/cast 奥术射击(等级 5)", "Macro upgrade failed: " .. tostring(editedBody))
            assert(ms.PickBestVendorReward == nil, "PickBestVendorReward should be retired in Schema v5")
            return true
        end)()''')
        assert ok is True
        return 'MarkBar(useOnKeyDown=false+机密索引) / 宏升满级 / 退役任务自动选赏全通过'

    check('回归-05：Phase 2 安全按钮与宏升满级回归', test_05_phase2_regressions)

    # 6. Phase 3 regression: WeaponProcs no double-display & stop-loss (hunterPetFeed retired to DaylightFieldKit)
    def test_06_phase3_regressions():
        lua, mock, _ = boot_all()
        assert lua.eval('kkowoUI.Modules.Get("hunterPetFeed") == nil') is True, 'hunterPetFeed 应已下线'

        # WeaponProcs: PR-2 official buffIds mutual exclusion, built-in GEAR yield, combat safety, and legacy fallback stop-loss
        ok2 = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local wp = F.Modules.Get("weaponProcs")
            local WPC = F.ClassPack.WeaponProcsContainer

            -- A) Official PR-2 mode: WPC must stay inactive, manual ActiveProcs must stay empty (0 double-display)
            local st0 = wp:GetStatus()
            assert(st0.officialActive == true and st0.containerActive == false, "Official mode must suppress WPC")
            assert(WPC.IsActive() == false, "WPC must not run when official buffIds channel active")
            _G.C_UnitAuras = _G.C_UnitAuras or {}
            _G.C_UnitAuras.GetAuraDataByIndex = function(unit, idx, filter)
                if unit == "player" and filter == "HELPFUL" and idx == 1 then
                    return { spellId = 20007, name = "神圣力量", duration = 15, expirationTime = GetTime() + 12, applications = 1 }
                end
                return nil
            end
            wp:ScanNow()
            assert(next(DUI._Mock.ActiveProcs) == nil, "Official mode must never double-fire manual ShowProcAlert")

            -- Entering combat must NOT turn off official buffIds AuraContainer slots
            local paCru = DUI._Mock.ProcAlerts["kkowoUI:wp_crusader"]
            assert(paCru ~= nil and paCru.off == false, "Official crusader proc should stay enabled")
            -- Built-in GEAR yield: if player enables DaylightUI built-in crusader, kkowoUI yields automatically
            DUI._Mock.SetSetting("Procs", "alerts", { crusader = { enabled = true } })
            DUI._Mock.Fire("SettingChanged", "Procs")
            assert(paCru.off == true, "kkowoUI must yield wp_crusader when built-in GEAR crusader is enabled")
            DUI._Mock.SetSetting("Procs", "alerts", {})
            DUI._Mock.Fire("SettingChanged", "Procs")
            assert(paCru.off == false, "kkowoUI should restore wp_crusader when built-in GEAR crusader is off")

            -- B) Legacy fallback mode (useOfficialProcs = false): WPC activates cleanly and blocks manual double-display
            wp:GetDB().useOfficialProcs = false
            wp:RebuildContainer()
            wp:GetDB().useDaylightFlareOOC = true
            wp:ScanNow()
            assert(WPC.IsActive() == true, "Fallback WPC must activate when official channel disabled")
            assert(WPC.HasEntry("crusader") == true, "Fallback WPC must own crusader")
            assert(next(DUI._Mock.ActiveProcs) == nil, "Double-display violation: ActiveProcs should be empty when WPC active")

            -- C) Legacy client without AuraContainer -> clean stop-loss + OOC fallback to manual ShowProcAlert
            local origCF = _G.CreateFrame
            _G.CreateFrame = function(ft, ...)
                if ft == "AuraContainer" then error("unsupported frame type") end
                return origCF(ft, ...)
            end
            WPC.ResetForTest()
            wp:RebuildContainer()
            _G.CreateFrame = origCF
            local st = wp:GetStatus()
            assert(st.supported == false and st.stopLossReason ~= nil, "Stop-loss must trigger cleanly")
            -- Clear official aura stub so manual fallback registers fresh without buffIds
            DUI._Mock.ProcAlerts["kkowoUI:wp_crusader"] = nil
            wp:ScanNow()
            assert(DUI._Mock.ActiveProcs["kkowoUI:wp_crusader"] ~= nil, "Fallback OOC ShowProcAlert should activate when WPC unsupported")
            return true
        end)()''')
        assert ok2 is True
        return 'hunterPetFeed 已下线；WeaponProcs PR-2 官方互斥/内置避让/兜底止损全通过'

    check('回归-06：Phase 3 WeaponProcs 官方通道/互斥/止损回归', test_06_phase3_regressions)

    # 7. Phase 4 regression: TooltipDataExt (Disenchant + World node drops w/o duplicate skill + Spell coeff toggle), ScalesBridge bagslot, PolestarSkin API v2
    def test_07_phase4_regressions():
        lua, mock, _ = boot_all()
        ok = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local tt = F.Modules.Get("tooltipDataExt")

            -- Helper collector mimicking DaylightUI Rich/Simple lines API
            local function makeLines()
                local rec = { sections = {}, rows = {} }
                rec.Section = function(t) rec.sections[#rec.sections + 1] = t end
                rec.Row = function(l, r) rec.rows[#rec.rows + 1] = { l, r } end
                rec.Line = rec.Row
                return rec
            end

            -- 1) Disenchant (default ON) on green lvl 58 armor
            _G.C_Item = _G.C_Item or {}
            _G.C_Item.GetItemInfo = function()
                return "绿装胸甲", "item:12345", 2, 58, 53, "Armor", "Mail", 1, "INVTYPE_CHEST", 1, 1000, 4
            end
            _G.C_Item.GetItemNameByID = function(id)
                if id == 16204 then return "幻影之尘" end
                if id == 16203 then return "强效不灭精华" end
                if id == 14344 then return "大块魔光碎片" end
                return nil
            end
            local l1 = makeLines()
            tt.AppendDisenchantLines(l1, { itemID = 12345, link = "item:12345" })
            assert(#l1.rows >= 2, "Disenchant rows missing: " .. tostring(#l1.rows))

            -- 2) Gathering drops (default ON) on Chinese herb/ore name -> drops shown, NO duplicate skill line
            local l2 = makeLines()
            tt.AppendWorldNodeLines(l2, { name = "富瑟银矿" })
            assert(#l2.rows >= 2, "World node drops missing for 富瑟银矿")
            for _, rw in ipairs(l2.rows) do
                assert(not tostring(rw[1]):find("需要采矿", 1, true), "Must not duplicate gathering skill requirement")
            end

            -- 3) Spell coefficients (default OFF -> silent; when ON -> outputs Shadow Bolt/Arcane Blast coeff)
            local l3_off = makeLines()
            tt.AppendSpellCoefficientLines(l3_off, { spellID = 400574 })
            assert(#l3_off.rows == 0, "Spell coefficients must stay OFF by default")
            tt:GetDB().spellCoefficients = true
            _G.GetSpellBonusDamage = function() return 400 end
            local l3_on = makeLines()
            tt.AppendSpellCoefficientLines(l3_on, { spellID = 400574 })
            assert(#l3_on.rows >= 1, "Spell coefficients should output rows when enabled")
            tt:GetDB().spellCoefficients = false

            -- 4) ScalesBridge bagslot painter + PR-5 _G.ScalesAPI.ArrowFor & Refresh hook
            local sb = F.Modules.Get("scalesBridge")
            local slot = CreateFrame("Button", "MockBagSlot1", UIParent)
            _G.ScalesAPI._SetVerdict("item:999", "up")
            local tex = sb:PaintSlot(slot, { link = "item:999" })
            assert(tex ~= nil and tex:IsShown(), "ScalesBridge upgrade arrow not shown via ScalesAPI.ArrowFor")
            -- Update verdict in ScalesAPI and fire ScalesAPI.Refresh -> OnRefresh repaint must hide arrow
            _G.ScalesAPI._SetVerdict("item:999", nil)
            _G.ScalesAPI.Refresh()
            assert(not tex:IsShown(), "ScalesBridge arrow should hide after ScalesAPI.Refresh repaint")
            -- Simulate Scales-kkowo internal Resim/QueueFullRefresh (bypassing ScalesAPI.Refresh) -> OnRefresh still repaints!
            _G.ScalesAPI._SetVerdict("item:999", "other")
            _G.ScalesAPI._NotifyInternalFullRefresh()
            assert(tex:IsShown(), "ScalesBridge arrow should reappear on internal Scales-kkowo full refresh via OnRefresh")
            -- When DaylightUI_Bags Baganator.API shim already activates Scales' native "scales_arrow" widget,
            -- ScalesBridge must yield and hide its own arrow instead of double-drawing a ghosted arrow.
            local prevBaganator = _G.Baganator
            _G.Baganator = {
                DaylightUI = true,
                API = {
                    IsCornerWidgetActive = function(id) return id == "scales_arrow" end,
                },
            }
            assert(sb:IsYieldingToNativeCornerWidget() == true, "ScalesBridge must detect native scales_arrow corner widget")
            sb:RefreshNow()
            assert(not tex:IsShown(), "ScalesBridge arrow must hide on RefreshNow when native scales_arrow is active")
            sb:PaintSlot(slot, { link = "item:999" })
            assert(not tex:IsShown(), "ScalesBridge must not paint duplicate arrow when native scales_arrow is active")
            local slot2 = CreateFrame("Button", "MockBagSlot2", UIParent)
            local tex2 = sb:PaintSlot(slot2, { link = "item:999" })
            assert(tex2 == nil, "ScalesBridge must not create duplicate texture on fresh slot when yielding")
            _G.Baganator = prevBaganator
            assert(sb:IsYieldingToNativeCornerWidget() == false, "ScalesBridge should resume fallback when native widget is absent")
            sb:PaintSlot(slot, { link = "item:999" })
            assert(tex:IsShown(), "ScalesBridge fallback arrow should paint again after Baganator shim removed")

            -- 5) ThirdPartySkins skips WorldMapFrame
            local tps = F.Modules.Get("thirdPartySkins")
            assert(tps:IsProtectedSkipName("WorldMapFrame") == true)
            return true
        end)()''')
        assert ok is True
        return 'TooltipDataExt(分解/采集不重复技能/法伤默认关) / ScalesBridge / WorldMapFrame 跳过全部通过'

    check('回归-07：Phase 4 TooltipDataExt 与 ScalesBridge 回归', test_07_phase4_regressions)

    # 8. Phase 5 regression: Secret-safe HealthTrail / LowHealthVignette / ExecutePulse + zero idle OnUpdate + MotionOn(false) silence
    def test_08_phase5_combatfx_regressions():
        lua, mock, _ = boot_all()
        s_hp = mock.NewSecret('secretHP')
        s_mx = mock.NewSecret('secretMaxHP')
        lua.globals().__TEST_S_HP = s_hp
        lua.globals().__TEST_S_MX = s_mx

        # 1) Readable health drop -> OnUpdate runs and clears itself to nil after catch-up
        ok_ht = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local ht = F.Modules.Get("fxHealthTrail")
            local curHP = 100
            _G.UnitExists = function() return true end
            _G.UnitHealth = function() return curHP end
            _G.UnitHealthMax = function() return 100 end
            -- Snap to 100
            _G.UnitHealth = function() return 100 end
            ht:Disable(); ht:Enable()
            -- Drop to 40
            curHP = 40
            _G.UnitHealth = function() return curHP end
            return true
        end)()''')
        assert ok_ht is True
        mock.FireEvent('UNIT_HEALTH', 'player')
        has_running = lua.eval('kkowoUI.Modules.Get("fxHealthTrail"):GetLayerForUnit("player").ghost:GetScript("OnUpdate") ~= nil')
        assert has_running is True, 'HealthTrail 掉血后未启动按需缓降'
        for _ in range(40):
            mock.TickOnUpdates(0.1)
        still_running = lua.eval('kkowoUI.Modules.Get("fxHealthTrail"):GetLayerForUnit("player").ghost:GetScript("OnUpdate") ~= nil')
        assert still_running is False, 'HealthTrail 追平后未撤除 OnUpdate（违反零常驻轮询铁律）'

        # 2) Secret health values -> zero error on HealthTrail, LowHealthVignette (incl. post-combat exit cleanup), ExecutePulse (gateHost alpha 0 at full HP!)
        ok_sec = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            _G.UnitHealth = function() return _G.__TEST_S_HP end
            _G.UnitHealthMax = function() return _G.__TEST_S_MX end
            _G.UnitCanAttack = function() return true end
            -- A) Full-HP target in secret mode (curve returns 0): gateHost alpha MUST stay 0 and pulseAG MUST NOT animate gateHost!
            _G.UnitHealthPercent = function(_, _, curve)
                if curve and curve._isColorCurve then return CreateColor(0.86, 0.12, 0.16, 1) end
                return 0
            end
            local lh = F.Modules.Get("fxLowHealthVignette")
            lh:EvaluateNow()
            assert(_G.kkowoUI_LowHealthVignette:IsShown() == true, "LowHealthVignette should enter secret mode")
            local ep = F.Modules.Get("fxExecutePulse")
            ep:SetEnabled(true)
            ep:EvaluateNow()
            local gate, inner, epAG = ep:GetLayers()
            assert(gate ~= nil and inner ~= nil and gate ~= inner, "ExecutePulse must separate gateHost and pulseHost")
            assert(gate:GetAlpha() == 0, "Full-HP secret target gateHost alpha must be 0")
            assert(epAG:GetParent() == inner, "pulseAG must animate inner pulseHost, never outer gateHost")
            assert(inner:GetEffectiveAlpha() == 0, "Effective alpha at full HP in secret mode must be 0")

            -- B) Below execute threshold in secret mode (curve returns 1): gateHost alpha becomes 1
            _G.UnitHealthPercent = function(_, _, curve)
                if curve and curve._isColorCurve then return CreateColor(0.86, 0.12, 0.16, 1) end
                return 1
            end
            ep:EvaluateNow()
            assert(gate:GetAlpha() == 1 and inner:IsShown() == true, "Execute-range secret target should light up")

            -- C) Exiting secret mode to readable healthy HP (90%) MUST hide LowHealthVignette & stop loop!
            _G.UnitHealth = function() return 90 end
            _G.UnitHealthMax = function() return 100 end
            lh:EvaluateNow()
            assert(_G.kkowoUI_LowHealthVignette:IsShown() == false, "LowHealthVignette stuck shown after leaving secret mode!")

            -- D) Re-enter secret mode then verify MotionOn(false) silences both
            _G.UnitHealth = function() return _G.__TEST_S_HP end
            _G.UnitHealthMax = function() return _G.__TEST_S_MX end
            lh:EvaluateNow()
            ep:EvaluateNow()
            DUI._Mock.SetMotionOn(false)
            DUI._Mock.Fire("StyleChanged")
            local lhShown = _G.kkowoUI_LowHealthVignette:IsShown()
            local epShown = ep:EvaluateNow():IsShown()
            DUI._Mock.SetMotionOn(true)
            ep:SetEnabled(false)
            return lhShown == false and epShown == false
        end)()''')
        assert ok_sec is True, '机密血量通路、脱战暗角清理、斩杀父子门控或 MotionOn(false) 全局静默失败'

        # 3) PR-4 CastManaPredict secret safety & /dui unlock silence for CastManaPredict + CastFinishFX interrupt shake
        s_mp = mock.NewSecret('secretMana')
        s_mc = mock.NewSecret('secretManaCost')
        lua.globals().__TEST_S_MP = s_mp
        lua.globals().__TEST_S_MC = s_mc
        ok_pr4 = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local mp = F.Modules.Get("fxCastManaPredict")
            local cfx = F.Modules.Get("fxCastFinish")
            -- Secret manaCost -> must hide safely with zero error
            DUI._Mock.FireCastBarPaint("player", { unit = "player", spellID = 116, manaCost = _G.__TEST_S_MC })
            assert(mp:GetState().shown == false, "Secret manaCost must hide band")
            -- Plain manaCost + secret UnitPower -> must hide safely with zero error
            local origUP = _G.UnitPower
            _G.UnitPower = function() return _G.__TEST_S_MP end
            DUI._Mock.FireCastBarPaint("player", { unit = "player", spellID = 116, manaCost = 400 })
            assert(mp:GetState().shown == false, "Secret UnitPower must hide band")
            _G.UnitPower = origUP
            -- Plain manaCost + plain UnitPower -> shows cleanly
            DUI._Mock.FireCastBarPaint("player", { unit = "player", spellID = 116, manaCost = 400 })
            assert(mp:GetState().shown == true, "Plain manaCost should show breathing band")
            -- /dui unlock -> must silence both mana prediction and interrupt shake
            DUI._Mock.SetUnlocked(true)
            assert(mp:GetState().shown == false, "/dui unlock must silence CastManaPredict")
            local prevInt = cfx:GetPlayerFX() and cfx:GetPlayerFX().interruptCount or 0
            DUI._Mock.FireCastInterrupted("player")
            local afterInt = cfx:GetPlayerFX() and cfx:GetPlayerFX().interruptCount or 0
            assert(afterInt == prevInt, "/dui unlock must block interrupt shake")
            DUI._Mock.SetUnlocked(false)
            -- After unlock ends, interrupt shake works again and never translates bar itself
            local bar = DUI._Mock.CastBars.player
            local ptsBefore = bar:GetNumPoints()
            DUI._Mock.FireCastInterrupted("player")
            assert(cfx:GetPlayerFX().interruptCount == prevInt + 1, "Interrupt shake should resume after unlock")
            assert(bar:GetNumPoints() == ptsBefore, "Interrupt shake must never move castbar itself")
            return true
        end)()''')
        assert ok_pr4 is True, 'PR-4 法力预测保密值安全或 /dui unlock 静默失败'
        return 'HealthTrail 追平零 OnUpdate / 三模块机密血量 / PR-4 法力预测机密安全+打断抖动+解锁静默全部通过'

    check('回归-08：Phase 5 战斗动效机密值安全、零常驻轮询、PR-4 与解锁静默', test_08_phase5_combatfx_regressions)

    # 9. Packaging & privacy sanitizer regression (DaylightUIDB characters/accountBank/whisperNotes + kkowoUIDB _navprobe/lastByChar)
    def test_09_privacy_scrubber_and_scales_api():
        import importlib.util
        checked = []
        psw_path = REPO / 'Tools' / 'prepare_share_wtf.py'
        if psw_path.is_file():
            spec = importlib.util.spec_from_file_location('psw_test', psw_path)
            psw = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(psw)
            sample = '''
DaylightUIDB = {
    ["characters"] = {
        ["Mei Secret-Forever"] = { ["money"] = 999999, ["ledger"] = { "Bob" } },
    },
    ["accountBank"] = { ["money"] = 500000, ["tabs"] = { [1] = "SecretItem" } },
    ["whisperNotes"] = { ["FriendOne"] = "my private note" },
    ["guideDebug"] = { ["step"] = 1 },
    ["cdmWhy"] = { "debug line" },
    ["profileData"] = { ["Default"] = { ["general"] = { ["scale"] = 1 } } },
}
DaylightUIAuctionDB = { ["prices"] = { [6303] = 2500 } }
kkowoUIDB = {
    ["_navprobe"] = { ["mapID"] = 1411 },
    ["modules"] = {
        ["instanceTracker"] = {
            ["lastByChar"] = { ["Mei Secret-Forever"] = { ["id"] = 1 } },
            ["hourCap"] = 5,
        },
    },
}
'''
            tops = psw.parse_sv(sample)
            sc = psw.Scrubber({'Mei Secret'})
            kept = []
            for nm, tbl in tops:
                if nm in psw.DROP_TOP_VARS:
                    continue
                sc.scrub(tbl, nm)
                kept.append((nm, tbl))
            out = psw.write_sv(kept)
            assert 'DaylightUIAuctionDB' not in out, '未排除 DaylightUIAuctionDB'
            assert 'Mei Secret' not in out, 'DaylightUIDB.characters 或 lastByChar 角色名泄露'
            assert 'SecretItem' not in out, 'DaylightUIDB.accountBank 泄露'
            assert 'my private note' not in out, 'DaylightUIDB.whisperNotes 泄露'
            assert 'guideDebug' not in out and 'cdmWhy' not in out, 'DaylightUIDB 调试键未清理'
            assert '_navprobe' not in out and 'lastByChar' not in out, 'kkowoUIDB 诊断/角色键未清理'
            assert 'profileData' in out and 'hourCap' in out, '有效配置被误删'
            checked.append('prepare_share_wtf.py 脱敏验证')
        mfp_path = REPO / 'Tools' / 'make_friend_pack.py'
        if mfp_path.is_file():
            spec2 = importlib.util.spec_from_file_location('mfp_test', mfp_path)
            mfp = importlib.util.module_from_spec(spec2)
            spec2.loader.exec_module(mfp)
            dui_out, n_drop = mfp.scrub_daylight('''
DaylightUIDB = {
    ["characters"] = { ["Alt-Realm"] = { ["money"] = 1 } },
    ["accountBank"] = { ["money"] = 2 },
    ["whisperNotes"] = { ["Pal"] = "secret whisper note" },
    ["guideDebug"] = { 1 },
    ["profileData"] = { ["Default"] = {} },
}
DaylightUIAuctionDB = { [1] = 2 }
''')
            assert 'DaylightUIAuctionDB' not in dui_out, 'make_friend_pack 未排除 DaylightUIAuctionDB'
            assert 'Alt-Realm' not in dui_out, 'make_friend_pack 未清空 characters'
            assert 'secret whisper note' not in dui_out, 'make_friend_pack 未清空 whisperNotes'
            assert 'guideDebug' not in dui_out, 'make_friend_pack 未删除 guideDebug'
            assert 'profileData' in dui_out and n_drop >= 4, f'make_friend_pack 脱敏计数异常: {n_drop}'
            checked.append('make_friend_pack.py 脱敏验证')
        # Also verify real Scales-kkowo BagOverlay.lua compiles under Lua 5.1 (if sibling repo exists)
        scales_bag = REPO.parent / 'Scales-kkowo' / 'UI' / 'BagOverlay.lua'
        if scales_bag.is_file():
            from lupa.lua51 import LuaRuntime
            lr = LuaRuntime(unpack_returned_tuples=True)
            src = scales_bag.read_text(encoding='utf-8')
            fn, err = lr.eval('function(s, n) local f, e = loadstring(s, n); return f, e end')(src, '@Scales-kkowo/UI/BagOverlay.lua')
            assert fn is not None, f'Scales-kkowo BagOverlay.lua 语法错误: {err}'
            checked.append('Scales-kkowo BagOverlay.lua 语法验证')
        return ' / '.join(checked) or 'OK'

    check('回归-09：分享包 DaylightUIDB/kkowoUIDB 隐私脱敏与 Scales-kkowo 语法核验', test_09_privacy_scrubber_and_scales_api)

    # 10. Stage 5: Single source of truth (Profiles/third_party.json) & friend pack allowlist / exclusion guard
    def test_10_third_party_manifest_and_pack_allowlist():
        import importlib.util
        import json

        cfg_path = REPO / 'Profiles' / 'third_party.json'
        mfp_path = REPO / 'Tools' / 'make_friend_pack.py'
        if not cfg_path.is_file() or not mfp_path.is_file():
            return '公开仓不含本地 Profiles/third_party.json 或 make_friend_pack.py（跳过本机打包清单校验）'
        manifest = json.loads(cfg_path.read_text(encoding='utf-8'))

        new_tp = [a for a in manifest['addons'] if a.get('category') == 'new_third_party' and a.get('enabled')]
        cache_tp = [a for a in manifest['addons'] if a.get('category') == 'upstream_cache' and a.get('enabled')]
        self_only_tp = [a for a in manifest['addons'] if a.get('category') == 'self_only' and a.get('enabled')]
        assert len(new_tp) == 9, f'应配置 9 组新第三方启用项，实际 {len(new_tp)}'
        assert len(cache_tp) == 4, f'应配置 4 项缓存升级/补装项（含 Polestar），实际 {len(cache_tp)}'
        assert {a['id'] for a in self_only_tp} >= {'BugTools', 'MeiGuides'}, 'self_only 必须包含 BugTools 与 MeiGuides'

        recipes = next(a for a in new_tp if a['id'] == 'DaylightRecipes')
        assert recipes['layout'] == 'expand' and len(recipes['targets']) == 3, 'DaylightRecipes 必须展开 3 目录'
        kkg = next(a for a in new_tp if a['id'] == 'KkowoGuides')
        assert kkg['layout'] == 'flat' and kkg.get('includeInFriendPack') is True, 'KkowoGuides 必须为 flat 且打入朋友包'
        mei = next(a for a in self_only_tp if a['id'] == 'MeiGuides')
        assert mei.get('includeInFriendPack') is False, 'MeiGuides 绝不可打入朋友包'
        ps = next(a for a in cache_tp if a['id'] == 'Polestar')
        assert ps['layout'] == 'zip' and len(ps['targets']) == 14, f'Polestar 净包必须精确 14 目录，实际 {len(ps["targets"])}'
        assert 'polestar_nav_optimize' in ps.get('postPatch', []), 'Polestar 缺少 polestar_nav_optimize 标记'
        for zh_id in ('DaylightFieldKit', 'DaylightJunkDrop', 'DaylightUI_HALO'):
            ent = next(a for a in new_tp if a['id'] == zh_id)
            assert 'plugin_zhcn_patch' in ent.get('postPatch', []), f'{zh_id} 缺少 plugin_zhcn_patch 标记'
        halo = next(a for a in new_tp if a['id'] == 'DaylightUI_HALO')
        assert 'halo_auction_tooltip' in halo.get('postPatch', []), 'DaylightUI_HALO 缺少 halo_auction_tooltip 标记'
        bwc = next(a for a in cache_tp if a['id'] == 'BigWigs_Classic')
        assert 'bigwigs_classic_forever_toc' in bwc.get('postPatch', []), 'BigWigs_Classic 缺少 bigwigs_classic_forever_toc 标记'

        deprecated_d = [d for d in manifest.get('deprecatedPool', []) if d.get('disposition') == 'D']
        assert len(deprecated_d) == 15, f'应明确记录 15 项 D 类弃用插件，实际 {len(deprecated_d)}'
        retire_dirs = manifest['retire']['addonDirs']
        assert len(retire_dirs) == 18, f'应明确记录 18 个退役目录，实际 {len(retire_dirs)}'

        spec = importlib.util.spec_from_file_location('mfp_s3', REPO / 'Tools' / 'make_friend_pack.py')
        mfp = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mfp)

        assert not mfp.SKIP_ACC_SV.match('Polestar.lua'), 'SKIP_ACC_SV 不得排除 Polestar.lua'
        assert not mfp.SKIP_ACC_SV.match('KkowoGuides.lua'), 'SKIP_ACC_SV 不得排除 KkowoGuides.lua'
        for must_skip_sv in (
            'RXPGuides.lua', 'RXPGuides_HunterForever.lua', 'RXPGuides_HunterForever_Mei39.lua',
            'MeiGuides.lua', 'Polestar_Arcade.lua',
            'Polestar_Extras-kkowo.lua', 'Polestar_Extras_Mei.lua',
            'DungeonsForeverProf.lua', 'DungeonsForeverQuest.lua',
            'ForeverFishing.lua', 'ForeverFishing-kkowo.lua',
            '163UI_Info.lua', '!BugGrabber.lua', 'BugSack.lua',
            'OpenMap-kkowo.lua', 'Scales.lua', 'Scales_kkowo.lua',
        ):
            assert mfp.SKIP_ACC_SV.match(must_skip_sv), f'SKIP_ACC_SV 漏排除退役/自用存档: {must_skip_sv}'

        plan = mfp.resolve_pack_plan(config_path=str(cfg_path))
        pack_addons = plan['pack_addons']

        # 15 D-class deprecated + C-class absorbed must NEVER enter friend pack
        for dep in manifest['deprecatedPool']:
            for bad in list(dep.get('targets', [])) + [dep.get('source', '')]:
                assert bad not in pack_addons, f'弃用插件 {bad} 绝不可进入朋友包'
        # All retired dirs (incl. RXPGuides*, Polestar_Arcade, 8 non-zhCN, Polestar_Extras*) must NEVER enter friend pack
        for rd in retire_dirs:
            assert rd not in pack_addons, f'退役目录 {rd} 绝不可进入朋友包'
        # Self-only debug tools & MeiGuides & old OpenMap-kkowo must NEVER enter friend pack
        for self_only in ('!BugGrabber', 'BugSack', 'MeiGuides', 'OpenMap-kkowo', 'Scales', 'Scales_kkowo'):
            assert self_only not in pack_addons, f'{self_only} 绝不可进入朋友包'
        # Required active addons MUST be in friend pack
        for must_have in (
            'DaylightUI', 'kkowoUI', 'OpenMap', 'KkowoGuides',
            'Polestar', 'Polestar_Codex', 'Polestar_FreeMode', 'Polestar_Guides',
            'Polestar_Guides_Alliance', 'Polestar_Guides_Horde', 'Polestar_ItemDB',
            'Polestar_Nav', 'Polestar_Nav_EK', 'Polestar_Nav_Kalimdor',
            'Polestar_Options', 'Polestar_QuestDB', 'Polestar_Skins', 'Polestar_zhCN',
            'DaylightRecipes', 'DaylightRecipes_Data', 'DaylightRecipes_GatherData',
            'DaylightFieldKit', 'DaylightJunkDrop', 'DaylightUI_HALO',
            'DaylightAddonSkins', 'DaylightEssentials', 'DaylightFishing', 'LFGFilters_DUI',
            'BigWigs_Classic', 'LittleWigs', 'LittleWigs_Forever', 'GTFO',
            'Scales-kkowo', 'Questie', 'QuestieDB', 'DungeonsForever', 'BigWigs',
        ):
            assert must_have in pack_addons, f'朋友包缺少必需启用项: {must_have}'

        return f'Polestar 0.4.4.2 净包 14 目录 + KkowoGuides + 0 MeiGuides/RXP/Arcade/外语包 全拦截（朋友包共 {len(pack_addons)} 目录）'

    check('回归-10：单一数据源 Profiles/third_party.json 与朋友包白名单/黑名单防线', test_10_third_party_manifest_and_pack_allowlist)

    # 11. Staged patch verification (Polestar v6 nav patch, KkowoGuides, OpenMap restore + perf + SV table rename, zhCN patches) & zero upstream mutation
    def test_11_staged_patches_and_openmap_restore():
        import importlib.util
        import tempfile

        mfp_path = REPO / 'Tools' / 'make_friend_pack.py'
        cfg_path = REPO / 'Profiles' / 'third_party.json'
        checked = []
        if mfp_path.is_file() and cfg_path.is_file():
            spec = importlib.util.spec_from_file_location('mfp_s3_stage', mfp_path)
            mfp = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mfp)

            plan = mfp.resolve_pack_plan()
            with tempfile.TemporaryDirectory(prefix='kk_s3_stage_') as tmp:
                overlays = mfp.stage_patched_overlays(plan, tmp)

                # 1) Polestar v7 nav + DUI AH search patch verified on staged copy + MobMarkers.lua untouched + original zip untouched
                ps_dir = pathlib.Path(overlays['Polestar']['dir'])
                ps_toc = (ps_dir / 'Polestar.toc').read_text(encoding='utf-8')
                ps_walk = (ps_dir / 'Nav' / 'Walk.lua').read_text(encoding='utf-8')
                ps_follow = (ps_dir / 'Nav' / 'Follow.lua').read_text(encoding='utf-8')
                ps_engine = (ps_dir / 'Core' / 'Engine.lua').read_text(encoding='utf-8')
                ps_materials = (ps_dir / 'Core' / 'Materials.lua').read_text(encoding='utf-8')
                assert '[kkowo-polestar-nav v7]' in ps_toc, 'Polestar.toc 暂存副本缺少 v7 补丁标记'
                assert '[kkowo-polestar-nav v7]' in ps_walk, 'Polestar Nav/Walk.lua 缺少 v7 补丁标记'
                assert 'ns._kkowoNavOpt = true' in ps_engine, 'Polestar Core/Engine.lua 缺少 _kkowoNavOpt 签名'
                assert 'kkowoUI_PolestarHasNearbyQuestMob' not in ps_engine and 'kkowoUI_PolestarHasNearbyQuestMob' not in ps_walk, 'Polestar v7 不应再残留旧版 kkowoUI_PolestarHasNearbyQuestMob'
                assert '[kkowo-polestar-nav v7]' in ps_follow and '[kkowo-polestar-nav v7]' in ps_engine
                assert '[kkowo-polestar-nav v7]' in ps_materials and 'D.AuctionHouseSearch' in ps_materials, 'Polestar Core/Materials.lua 缺少 DaylightUI 拍卖行桥接补丁'
                import zipfile as _zf
                with _zf.ZipFile(plan['third_party_specs']['Polestar']['src'], 'r') as _pz:
                    orig_ps_toc = _pz.read('Polestar/Polestar.toc').decode('utf-8', 'replace')
                    orig_mob = _pz.read('Polestar/Maps/MobMarkers.lua')
                assert '[kkowo-polestar-nav v7]' not in orig_ps_toc, '严禁修改 Upstream/downloads 中的原始 Polestar zip'
                assert (ps_dir / 'Maps' / 'MobMarkers.lua').read_bytes() == orig_mob, 'v7 补丁不应修改已由 0.4.4.2 原生修复的 Maps/MobMarkers.lua'

                # 1.2) Lua 5.1 functional regression: Polestar Materials.Search bridges into DaylightUI AH and falls back to native AH when swapped
                from lupa.lua51 import LuaRuntime
                _plua = LuaRuntime(unpack_returned_tuples=True)
                _plua.globals()._MAT_SRC = ps_materials
                _plua.execute(r'''
                    local events = {}
                    local cached = { [2589] = "Linen Cloth" }
                    local requested = {}
                    local ns = {
                        Compat = {
                            Now = function() return 1000 end,
                            Readable = function(v) return v end,
                            GetItemName = function(id) return cached[id] end,
                        },
                        RegisterDefaults = function() end,
                        RegisterMigration = function() end,
                        RegisterEvent = function(ev, fn) events[ev] = fn end,
                        On = function() end,
                        OnLogin = function() end,
                        After = function(_, fn) fn() end,
                        Fire = function() end,
                        GamepadUI = function() return false end,
                    }
                    local duiOpen = true
                    local blizzCalls, duiCalls = {}, {}
                    AuctionHouseFrame = {
                        name = "AuctionHouseFrame",
                        IsShown = function() return true end,
                        CommoditiesBuyFrame = { IsShown = function() return false end },
                        ItemBuyFrame = { IsShown = function() return false end },
                        SelectBrowseResult = function(_, res) blizzCalls[#blizzCalls + 1] = res end,
                    }
                    DaylightUIAuctionHouse = {
                        name = "DaylightUIAuctionHouse",
                        IsShown = function() return duiOpen end,
                    }
                    DaylightUI = {
                        AuctionHouseShown = function() return duiOpen end,
                        AuctionHouseSearch = function(text, itemID, count)
                            duiCalls[#duiCalls + 1] = { text = text, itemID = itemID, count = count }
                            return true
                        end,
                    }
                    C_Item = {
                        RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end,
                    }
                    C_AuctionHouse = {
                        MakeItemKey = function(id) return { itemID = id } end,
                        GetItemKeyInfo = function(key)
                            local n = cached[key.itemID]
                            return n and { itemName = n, isCommodity = true } or nil
                        end,
                        IsThrottledMessageSystemReady = function() return true end,
                    }
                    local chunk, err = loadstring(_MAT_SRC, "@Polestar/Core/Materials.lua")
                    assert(chunk, err)
                    chunk("Polestar", ns)
                    local M = ns.Materials
                    assert(M.AuctionFrame() == DaylightUIAuctionHouse, "DUI AH open -> anchor to DaylightUIAuctionHouse")
                    assert(M.CanSearch() == true, "DUI AH searchable")
                    assert(M.SearchWait() == false, "DUI AH does not stall Search button")
                    assert(M.Search(2589, 15) == true, "DUI AH search succeeded")
                    assert(#duiCalls == 1 and duiCalls[1].text == "Linen Cloth" and duiCalls[1].itemID == 2589 and duiCalls[1].count == 15)
                    assert(#blizzCalls == 0, "must not poke parked Blizzard AuctionHouseFrame while DUI AH is active")
                    -- Uncached item waits for ITEM_DATA_LOAD_RESULT then triggers DaylightUI search once
                    assert(M.Search(4306, 20) == true)
                    assert(#requested == 1 and requested[1] == 4306)
                    assert(#duiCalls == 1)
                    cached[4306] = "Silk Cloth"
                    events.ITEM_DATA_LOAD_RESULT("ITEM_DATA_LOAD_RESULT", 4306, true)
                    assert(#duiCalls == 2 and duiCalls[2].text == "Silk Cloth" and duiCalls[2].itemID == 4306 and duiCalls[2].count == 20)
                    -- Swap to Blizzard AH -> falls back cleanly to native SelectBrowseResult
                    duiOpen = false
                    assert(M.AuctionFrame() == AuctionHouseFrame, "native AH open -> anchor to AuctionHouseFrame")
                    assert(M.Search(2589, 5) == true)
                    assert(#blizzCalls == 1 and blizzCalls[1].itemKey.itemID == 2589)
                    assert(#duiCalls == 2)
                ''')

                # 1.5) KkowoGuides non-LoD Format 12 pack & Defaults.lua verified
                kkg_src = pathlib.Path(plan['third_party_specs']['KkowoGuides']['src'])
                kkg_toc = (kkg_src / 'KkowoGuides.toc').read_text(encoding='utf-8')
                assert '## Dependencies: Polestar' in kkg_toc and 'LoadOnDemand' not in kkg_toc, 'KkowoGuides.toc 依赖或 LoD 声明异常'
                assert (kkg_src / 'Defaults.lua').is_file(), 'KkowoGuides/Defaults.lua 缺失'

                # 2) OpenMap restored (non -kkowo) + perf patch verified
                om_dir = pathlib.Path(overlays['OpenMap']['dir'])
                assert (om_dir / 'OpenMap.toc').is_file(), '暂存副本缺少 OpenMap.toc'
                assert not (om_dir / 'OpenMap-kkowo.toc').exists(), '暂存副本残留 OpenMap-kkowo.toc'
                om_toc = (om_dir / 'OpenMap.toc').read_text(encoding='utf-8')
                assert 'X-KkowoUI-RenamedFrom' not in om_toc, 'OpenMap.toc 未移除 X-KkowoUI-RenamedFrom'
                assert '# Upstream-Curse-Project-ID:' in om_toc, 'OpenMap.toc 未保留 X-Curse-Project-ID 注释'
                assert 'OpenMap-kkowo' not in om_toc, 'OpenMap.toc 仍含 OpenMap-kkowo 路径'
                assert 'SavedVariables: OpenMapDB' in om_toc, 'OpenMap.toc SavedVariables 异常'
                stitch_lua = (om_dir / 'Map' / 'Stitch.lua').read_text(encoding='utf-8')
                assert '[kkowo-openmap-perf v4]' in stitch_lua, 'OpenMap 暂存副本未应用 v4 性能补丁'
                assert '_G.OPENMAP_KKOWO_PERF_VER = 4' in stitch_lua, 'OpenMap 暂存副本缺少 PatchGuard 全局签名'
                # v4：贴图保温回到原版（上限 1200、关图当帧同步保温），v3 的 320/0.06s 会让每次开图整批重读贴图
                extras_lua = (om_dir / 'Map' / 'Extras.lua').read_text(encoding='utf-8')
                assert 'local WARM_MOST = 1200' in extras_lua, 'OpenMap 暂存副本贴图保温上限未回到 1200'
                assert 'C_Timer.After(0.06' not in extras_lua, 'OpenMap 暂存副本仍延后关图保温'
                assert 'mod.TimeClose("warm art held", WarmHold)' in extras_lua, 'OpenMap 暂存副本关图保温不是同步执行'
                assert '[kkowo-openmap-perf v3]' not in extras_lua, 'OpenMap 暂存副本残留 v3 标记'

                # 2.5) BigWigs_Classic Forever 16001 / camelot TOC patch verified on staged copy + original zip untouched
                bwc_dir = pathlib.Path(overlays['BigWigs_Classic']['dir'])
                bwc_toc = (bwc_dir / 'BigWigs_Classic.toc').read_text(encoding='utf-8')
                assert '16001' in bwc_toc and 'camelot' in bwc_toc and '[kkowo-bigwigs-classic-forever v1]' in bwc_toc, 'BigWigs_Classic 暂存副本未补回 16001 / camelot'
                with _zf.ZipFile(plan['third_party_specs']['BigWigs_Classic']['src'], 'r') as _z:
                    orig_bwc_toc = _z.read('BigWigs_Classic/BigWigs_Classic.toc').decode('utf-8', 'replace')
                assert '[kkowo-bigwigs-classic-forever v1]' not in orig_bwc_toc, '严禁修改 Upstream/downloads 中的原始 BigWigs_Classic zip'

                # 3) FieldKit / JunkDrop / HALO zhCN + glyph patch markers verified on staged copies
                fk_loc = (pathlib.Path(overlays['DaylightFieldKit']['dir']) / 'Locale.lua').read_text(encoding='utf-8')
                fk_util = (pathlib.Path(overlays['DaylightFieldKit']['dir']) / 'UtilityBar.lua').read_text(encoding='utf-8')
                jd_lua = (pathlib.Path(overlays['DaylightJunkDrop']['dir']) / 'JunkDrop.lua').read_text(encoding='utf-8')
                halo_lua = (pathlib.Path(overlays['DaylightUI_HALO']['dir']) / 'Core.lua').read_text(encoding='utf-8')
                for lbl, body in (('FieldKit', fk_loc), ('FieldKit/UtilityBar', fk_util), ('JunkDrop', jd_lua), ('HALO', halo_lua)):
                    assert '[kkowo-plugin-zhcn v2]' in body, f'{lbl} 暂存副本缺少中文/字形补丁标记'
                assert '✓' not in fk_util and 'ReadyCheck-Ready' in fk_util, 'FieldKit UtilityBar 暂存副本仍含易缺字 ✓'
                # 3.1) HALO 不再吞掉 DaylightUI 拍卖行物品价格行：只包 FillLines，不再包 Lines
                halo_src = (pathlib.Path(overlays['DaylightUI_HALO']['dir']) / 'DataTooltipSources.lua').read_text(encoding='utf-8')
                assert '[kkowo-halo-ah-tooltip v1]' in halo_src, 'HALO DataTooltipSources.lua 暂存副本缺少拍卖价格行补丁标记'
                assert 'ipairs({"FillLines"})' in halo_src and '{"Lines", "FillLines"}' not in halo_src, 'HALO 仍在包裹 DaylightUI 拍卖行 Tooltip.Lines'

                # 4) Source DaylightUI-Plugins MUST remain 100% untouched (no patch markers in pool)
                pool_root = pathlib.Path(plan['sources']['pluginsPool'])
                orig_fk = (pool_root / 'DaylightFieldKit-0.5.124' / 'DaylightFieldKit' / 'Locale.lua').read_text(encoding='utf-8')
                orig_jd = (pool_root / 'DaylightJunkDrop-v1.3.0-forever' / 'DaylightJunkDrop' / 'JunkDrop.lua').read_text(encoding='utf-8')
                assert 'kkowo-plugin-zhcn' not in orig_fk, '严禁修改 DaylightUI-Plugins 中的 FieldKit 源码'
                assert 'kkowo-plugin-zhcn' not in orig_jd, '严禁修改 DaylightUI-Plugins 中的 JunkDrop 源码'
                orig_halo = (pool_root / 'HALO-1.0.2' / 'DaylightUI_HALO' / 'DataTooltipSources.lua').read_text(encoding='utf-8')
                assert 'kkowo-halo-ah-tooltip' not in orig_halo, '严禁修改 DaylightUI-Plugins 中的 HALO 源码'
                checked.append('Polestar v7 补丁 + KkowoGuides + FieldKit/JunkDrop/HALO 中文补丁 + 上游零改动')

        # 5) Sandbox test of Patches/openmap_restore_name.py including SV table rename restoration + old OpenMap.lua archiving
        om_spec = importlib.util.spec_from_file_location('om_restore_test', REPO / 'Patches' / 'openmap_restore_name.py')
        om_mod = importlib.util.module_from_spec(om_spec)
        om_spec.loader.exec_module(om_mod)

        with tempfile.TemporaryDirectory(prefix='kk_om_restore_') as sb:
            sb_root = pathlib.Path(sb) / 'wow'
            sb_bk = pathlib.Path(sb) / 'bk'
            om_kk = sb_root / 'Interface' / 'AddOns' / 'OpenMap-kkowo'
            om_kk.mkdir(parents=True)
            (om_kk / 'OpenMap-kkowo.toc').write_text(
                '## Interface: 16001\n'
                '## Title: |cffe6b85cOpen|rMap by kkowo\n'
                '## Title-zhCN: |cffe6b85c大地图无缝拼接|r（kkowoUI 版）\n'
                '## Version: 0.8.15-kkowo\n'
                '## X-KkowoUI-RenamedFrom: OpenMap\n'
                '# Upstream-Curse-Project-ID: 1735937\n'
                '## IconTexture: Interface\\AddOns\\OpenMap-kkowo\\Media\\Textures\\OpenMapIcon\n'
                '## SavedVariables: OpenMap_kkowoDB\n'
                '## SavedVariablesPerCharacter: OpenMap_kkowoCharDB\n'
                'Core.lua\n',
                encoding='utf-8',
            )
            (om_kk / 'Core.lua').write_text(
                'local tex = "Interface\\\\AddOns\\\\OpenMap-kkowo\\\\Media\\\\Tex"\n'
                'OpenMap_kkowoDB = OpenMap_kkowoDB or {}\n',
                encoding='utf-8',
            )
            acc_sv = sb_root / 'WTF' / 'Account' / '12345#1' / 'SavedVariables'
            acc_sv.mkdir(parents=True)
            (acc_sv / 'OpenMap.lua').write_text('\nOpenMapDB = { ["old"] = true }\n', encoding='utf-8')
            (acc_sv / 'OpenMap-kkowo.lua').write_text('\nOpenMap_kkowoDB = { ["windowScale"] = 1.15 }\n', encoding='utf-8')
            ch_dir = sb_root / 'WTF' / 'Account' / '12345#1' / '95' / 'Tester'
            ch_dir.mkdir(parents=True)
            (ch_dir / 'AddOns.txt').write_text('OpenMap: disabled\r\nOpenMap-kkowo: enabled\r\n', encoding='utf-8')

            st, msg = om_mod.run(check_only=False, wow_root=str(sb_root), backup_dir=str(sb_bk), skip_wow_check=True)
            assert st == 'PATCHED', f'OpenMap 还原状态异常: {st}: {msg}'
            om_new = sb_root / 'Interface' / 'AddOns' / 'OpenMap'
            assert om_new.is_dir() and not om_kk.exists(), 'OpenMap-kkowo 目录未还原为 OpenMap'
            new_toc = (om_new / 'OpenMap.toc').read_text(encoding='utf-8')
            assert 'X-KkowoUI-RenamedFrom' not in new_toc and '# Upstream-Curse-Project-ID: 1735937' in new_toc
            assert '## Version: 0.8.15\n' in new_toc and '## SavedVariables: OpenMapDB' in new_toc
            assert 'OpenMap-kkowo' not in new_toc
            new_core = (om_new / 'Core.lua').read_text(encoding='utf-8')
            assert 'OpenMap-kkowo' not in new_core and 'OpenMapDB' in new_core and 'OpenMap_kkowoDB' not in new_core
            # Old OpenMap.lua archived, migrated SV has restored table name OpenMapDB with windowScale=1.15
            assert (sb_bk / 'WTF_old_OpenMap' / '12345#1' / 'SavedVariables' / 'OpenMap.lua').is_file(), '旧 OpenMap.lua 未先归档'
            migrated_sv = (acc_sv / 'OpenMap.lua').read_text(encoding='utf-8')
            assert 'OpenMapDB =' in migrated_sv and '1.15' in migrated_sv and 'OpenMap_kkowoDB' not in migrated_sv
            assert not (acc_sv / 'OpenMap-kkowo.lua').exists()
            at = (ch_dir / 'AddOns.txt').read_text(encoding='utf-8')
            assert 'OpenMap: enabled' in at and 'OpenMap-kkowo' not in at

        return 'Polestar v7 补丁(含DUI拍卖行桥接)+原 zip 零改动 / KkowoGuides / OpenMap 还原+表名回写+性能补丁 / FieldKit+JunkDrop+HALO 中文补丁全通过'

    check('回归-11：暂存补丁校验、OpenMap 还原（含 SV 表名回写）与上游源码零改动', test_11_staged_patches_and_openmap_restore)

    # 12. Polestar dual-profile Default/Mei39 isolation + AceDB profile baseline sync + conflict popup flag preservation + third-party SV privacy zero-residual scan
    def test_12_acedb_sync_conflict_flags_and_7_sv_privacy():
        import importlib.util
        import tempfile

        psw_path = REPO / 'Tools' / 'prepare_share_wtf.py'
        if not psw_path.is_file():
            return '公开仓不含本地 prepare_share_wtf.py（跳过本机脱敏校验）'
        spec = importlib.util.spec_from_file_location('psw_s3', psw_path)
        psw = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(psw)

        personal_names = {'AuthorMain', 'AltTwo', 'CN5 Realm 1 PvP', 'EnemyRogue', 'BuddyTeammate'}
        pref_chars = ['AuthorMain']

        sv_samples = {
            'Polestar.lua': '''
PolestarDB = {
    ["profile"] = "Default",
    ["profileActive"] = "Mei39",
    ["welcomeSeen"] = 1,
    ["whatsNewSeen"] = "0.4.4",
    ["update"] = {
        ["peer"] = "0.4.4.2",
        ["probed"] = {
            ["BuddyTeammate"] = 1796229014,
            ["RandomStranger"] = 1796229015,
        },
    },
    ["alts"] = {
        ["chars"] = {
            ["AuthorMain-CN5 Realm 1 PvP"] = { ["level"] = 39, ["gold"] = 992000 },
        },
    },
    ["instances"] = {
        ["entries"] = { { ["char"] = "AuthorMain", ["zone"] = "SM" } },
    },
    ["rares"] = {
        ["history"] = { { ["name"] = "RareMob", ["char"] = "AuthorMain" } },
    },
    ["names"] = { ["zhCN"] = { [1] = "CacheName" } },
    ["materials"] = { ["prices"] = { [1] = 100 } },
    ["lookSnapshots"] = { { ["name"] = "snap1" } },
    ["classProfiles"] = { ["HUNTER"] = "Mei39" },
    ["profileKeys"] = { ["AuthorMain - CN5 Realm 1 PvP"] = "Mei39" },
    ["settings"] = {
        ["behavior"] = { ["suggestFrom"] = "mei-39-60" },
        ["qol"] = { ["autoAccept"] = false, ["autoSellJunk"] = false },
        ["gear"] = { ["enabled"] = false },
        ["ui"] = { ["skin"] = "polestar", ["width"] = 310 },
    },
    ["profiles"] = {
        ["Default"] = {
            ["behavior"] = { ["suggestFrom"] = "kkowo-horde" },
            ["qol"] = { ["autoAccept"] = false, ["autoSellJunk"] = false },
            ["gear"] = { ["enabled"] = false },
            ["ui"] = { ["skin"] = "polestar", ["width"] = 290 },
        },
    },
}
PolestarLanguage = nil
PolestarFlightsDB = {
    ["Player-7125-1DBAC3F1"] = { ["known"] = { [1] = true } },
}
''',
            'KkowoGuides.lua': '''
KkowoGuidesDB = {
    ["appliedProfiles"] = {
        ["Default"] = 1,
        ["Mei39"] = 1,
    },
}
''',
            'DaylightEssentials.lua': '''
DaylightEssentialsDB = {
    ["kos"] = {
        ["enemyrogue"] = { ["name"] = "EnemyRogue", ["note"] = "ganked in STV" },
    },
    ["halo"] = {
        ["AuthorMain-CN5 Realm 1 PvP"] = { ["seen"] = 12 },
    },
    ["haloOwners"] = {
        ["Player-7125-1DBAC3F1"] = "AuthorMain-CN5 Realm 1 PvP",
    },
    ["xpBar"] = {
        ["Player-7125-1DBAC3F1"] = { ["gains"] = { 500, 600 } },
    },
    ["clash"] = {
        ["seen"] = { ["quickLoot"] = true },
        ["picks"] = { ["quickLoot"] = "theirs" },
    },
    ["handover"] = {
        ["asked"] = { ["selfBy"] = true },
    },
    ["guide"] = {
        ["welcomed"] = true,
    },
    ["profileKeys"] = {
        ["AuthorMain - CN5 Realm 1 PvP"] = "AuthorMain",
    },
    ["profiles"] = {
        ["AuthorMain"] = { ["quickLoot"] = false, ["lootSparkles"] = true },
        ["Default"] = { ["quickLoot"] = true },
    },
}
''',
            'DaylightUI_HALO.lua': '''
HALODB = {
    ["dataTooltipCatalog"] = {
        ["chars"] = {
            ["AuthorMain-CN5 Realm 1 PvP"] = { ["money"] = 999999, ["bags"] = { [6948] = 1 } },
            ["AltTwo-CN5 Realm 1 PvP"] = { ["money"] = 888888, ["bank"] = { [2589] = 40 } },
        },
    },
    ["gold"] = { ["AuthorMain"] = 999999 },
    ["inventory"] = { ["AltTwo"] = { [1234] = 5 } },
    ["cooldownPicker"] = { ["x"] = 10, ["y"] = 20 },
    ["profileKeys"] = {
        ["AuthorMain - CN5 Realm 1 PvP"] = "AuthorMain",
    },
    ["profiles"] = {
        ["AuthorMain"] = { ["damageFontStartup"] = false, ["buffReturn"] = false, ["campAnnouncement"] = false },
        ["Default"] = { ["damageFontStartup"] = true },
    },
}
''',
            'DaylightRecipes.lua': '''
DaylightRecipesDB = {
    ["chars"] = {
        ["Player-7125-1DBAC3F1"] = { ["name"] = "AuthorMain", ["profs"] = { "Alchemy" } },
    },
    ["charOwners"] = {
        ["Player-7125-1DBAC3F1"] = "AuthorMain-CN5 Realm 1 PvP",
    },
    ["account"] = {
        ["bank"] = { [13468] = 42 },
        ["cooldownRecipes"] = { ["AuthorMain"] = { [18560] = 1796000000 } },
    },
    ["shop"] = {
        ["tag"] = "alchemy",
        ["byChar"] = { ["AuthorMain"] = { [3371] = 20 } },
        ["pick"] = { ["owner"] = "AuthorMain" },
    },
    ["duiProfitAsked"] = true,
    ["priceAsk"] = { ["DaylightUI"] = true },
    ["proflost"] = { ["asked"] = true },
    ["autoReplace"] = true,
}
''',
            'DaylightFishing.lua': '''
DaylightFishingDB = {
    ["chars"] = {
        ["AuthorMain-CN5 Realm 1 PvP"] = {
            ["session"] = { ["caught"] = 88, ["items"] = { [6303] = 40 } },
        },
    },
    ["charOwners"] = {
        ["Player-7125-1DBAC3F1"] = "AuthorMain-CN5 Realm 1 PvP",
    },
    ["catches"] = { ["total"] = 500 },
    ["sessionHistory"] = { { ["fish"] = "Oily Blackmouth", ["char"] = "AuthorMain" } },
    ["clash"] = { ["seen"] = { ["fishing"] = true } },
    ["guide"] = { ["welcomed"] = true },
}
''',
            'DaylightJunkDrop.lua': '''
DaylightJunkDropDB = {
    ["items"] = { [1111] = true },
    ["ignored"] = { [6948] = true },
    ["chars"] = { ["AuthorMain"] = { ["deleted"] = 12 } },
    ["history"] = { { ["char"] = "AuthorMain", ["item"] = 1111 } },
}
''',
            'DungeonsForever.lua': '''
DungeonsForeverDB = {
    ["dfRevealLog"] = "12/12 45ms",
    ["dungeon"] = {
        ["charQuestDone"] = { ["AuthorMain"] = { [1234] = true } },
        ["bossKill"] = { ["Ragnaros"] = 5 },
        ["instanceTrack"] = { ["log"] = { { ["char"] = "AuthorMain" } } },
        ["dungeonView"] = "list",
    },
    ["real"] = {
        ["Player-7125-1DBAC3F1"] = { ["zone"] = "MC" },
    },
    ["ui"] = {
        ["zoneHint"] = { ["on"] = false },
        ["bagCleanup"] = { ["on"] = false },
        ["lootFilter"] = {
            ["ver"] = 3,
            ["CN5 Realm 1 PvP"] = { ["AuthorMain"] = { ["on"] = false } },
        },
    },
}
''',
            'DungeonsForeverExplore.lua': '''
DungeonsForeverExploreDB = {
    ["explore"] = {
        ["charFound"] = { ["AuthorMain"] = { [10] = true } },
        ["subPage"] = "routes",
    },
}
''',
            'DaylightUI.lua': '''
DaylightUIDB = {
    ["welcome"] = 5,
    ["questieAsked"] = true,
    ["cdmGuideSeen"] = true,
    ["characters"] = {
        ["AuthorMain-CN5 Realm 1 PvP"] = { ["profile"] = "AuthorMain", ["guid"] = "Player-7125-1DBAC3F1" },
    },
    ["profileData"] = {
        ["AuthorMain"] = {
            ["modules"] = {
                ["Quests"] = { ["questAccept"] = false },
                ["DaylightFieldKitPetFood"] = { ["enabled"] = true },
            },
        },
        ["DPS/Tank"] = {
            ["modules"] = {
                ["Quests"] = { ["questAccept"] = true },
            },
        },
    },
}
DaylightUIAuctionDB = { ["prices"] = { [6303] = 2500 } }
''',
            'DaylightAddonSkins.lua': '''
DaylightAddonSkinsDB = {
    ["asked"] = { ["Polestar"] = true },
    ["handed"] = { ["Polestar/dock"] = true },
    ["profTrace"] = { "trace line" },
    ["details"] = {
        ["profiles"] = { ["AuthorMain"] = { ["bar"] = 1 } },
    },
}
''',
        }

        with tempfile.TemporaryDirectory(prefix='kk_s3_priv_') as tmp:
            sv_dir = pathlib.Path(tmp) / 'SavedVariables'
            sv_dir.mkdir(parents=True)
            for fn, content in sv_samples.items():
                (sv_dir / fn).write_text(content, encoding='utf-8')

            allowed = {fn[:-4] for fn in sv_samples}
            drop, keep, failed, _ = psw.plan_account(
                tmp, personal_names, True, allowed_addons=allowed,
                trash_root=str(pathlib.Path(tmp) / '_trash'), preferred_chars=pref_chars
            )
            assert not drop and not failed, f'有效 SV 被异常丢弃或解析失败: drop={drop}, failed={failed}'
            assert len(keep) == len(sv_samples)

            # 1) Zero-residual scan across ALL 10 scrubbed SVs
            hits = psw.residual_scan(tmp, personal_names, include_dir_name=False)
            assert not hits, f'第三方 SV 脱敏后仍有隐私残留: {hits}'

            # 2) Verify Polestar dual-profile isolation (Mei39 -> Default swap, GUID/probed/alts stripped, KkowoGuidesDB cleaned)
            ps_txt = (sv_dir / 'Polestar.lua').read_text(encoding='utf-8')
            assert 'Mei39' not in ps_txt and 'mei-39-60' not in ps_txt, 'Polestar.lua 残留 Mei39 或 mei-39-60'
            assert 'RandomStranger' not in ps_txt and 'Player-7125-1DBAC3F1' not in ps_txt, 'Polestar.lua 残留探测玩家或 GUID'
            ps_tops = dict(psw.parse_sv(ps_txt))
            ps_db = ps_tops['PolestarDB']
            assert psw.table_get(ps_db, 'profileActive').text() == 'Default', 'PolestarDB.profileActive 未切回 Default'
            assert psw.table_get(ps_db, 'profile').text() == 'Default', 'PolestarDB.profile 未锁定 Default'
            assert len(psw.table_get(ps_db, 'profiles').entries) == 0, 'PolestarDB.profiles 未清空非默认配置'
            assert psw.table_get(ps_db, 'welcomeSeen').raw == '1', 'PolestarDB.welcomeSeen 弹窗标记丢失'
            assert len(psw.table_get(ps_db, 'update').entries) == 0, 'PolestarDB.update 未清空'
            assert len(psw.table_get(ps_db, 'alts').entries) == 0, 'PolestarDB.alts 未清空'
            assert len(psw.table_get(ps_db, 'instances').entries) == 0, 'PolestarDB.instances 未清空'
            assert len(psw.table_get(ps_db, 'rares').entries) == 0, 'PolestarDB.rares 未清空'
            ps_set = psw.table_get(ps_db, 'settings')
            assert psw.table_get(psw.table_get(ps_set, 'behavior'), 'suggestFrom').text() == 'kkowo-horde', 'Polestar Default suggestFrom 未锁定 kkowo-horde'
            assert psw.table_get(psw.table_get(ps_set, 'ui'), 'width').raw == '290', 'Polestar Default settings 未从 profiles["Default"] 换回'
            assert psw.table_get(psw.table_get(ps_set, 'qol'), 'autoAccept').raw == 'false', 'Polestar qol.autoAccept=false 丢失'
            assert psw.table_get(psw.table_get(ps_set, 'gear'), 'enabled').raw == 'false', 'Polestar gear.enabled=false 丢失'
            assert len(ps_tops['PolestarFlightsDB'].entries) == 0, 'PolestarFlightsDB 未清空 GUID 航班记录'
            kkg_txt = (sv_dir / 'KkowoGuides.lua').read_text(encoding='utf-8')
            assert 'Mei39' not in kkg_txt, 'KkowoGuides.lua 残留 Mei39'
            kkg_db = dict(psw.parse_sv(kkg_txt))['KkowoGuidesDB']
            assert len(psw.table_get(kkg_db, 'appliedProfiles').entries) == 0, 'KkowoGuidesDB.appliedProfiles 应清空以供好友首次自动应用默认预设'

            # 2.5) Verify make_friend_pack.assert_friend_pack_clean hard gate
            mfp_path = REPO / 'Tools' / 'make_friend_pack.py'
            if mfp_path.is_file():
                mspec = importlib.util.spec_from_file_location('mfp_hard_gate', mfp_path)
                mfp_mod = importlib.util.module_from_spec(mspec)
                mspec.loader.exec_module(mfp_mod)
                mfp_mod.assert_friend_pack_clean(['Polestar', 'KkowoGuides', 'kkowoUI'], tmp)
                for bad_list in (['MeiGuides'], ['RXPGuides'], ['Polestar_Arcade'], ['Polestar_deDE']):
                    threw = False
                    try:
                        mfp_mod.assert_friend_pack_clean(bad_list, tmp)
                    except RuntimeError:
                        threw = True
                    assert threw, f'assert_friend_pack_clean 未拦截禁止目录: {bad_list}'

            # 3) DaylightEssentials: KOS/halo/xpBar cleared, AceDB synced, clash/handover/guide preserved
            ess_db = dict(psw.parse_sv((sv_dir / 'DaylightEssentials.lua').read_text(encoding='utf-8')))['DaylightEssentialsDB']
            assert len(psw.table_get(ess_db, 'kos').entries) == 0, 'DaylightEssentialsDB.kos 仇杀名单未清空'
            assert len(psw.table_get(ess_db, 'halo').entries) == 0 and len(psw.table_get(ess_db, 'xpBar').entries) == 0
            assert psw.table_get(psw.table_get(ess_db, 'clash'), 'seen') is not None, 'DaylightEssentialsDB.clash 冲突弹窗标记丢失'
            assert psw.table_get(psw.table_get(ess_db, 'handover'), 'asked') is not None, 'DaylightEssentialsDB.handover 冲突标记丢失'
            assert psw.table_get(psw.table_get(ess_db, 'guide'), 'welcomed').raw == 'true', 'DaylightEssentialsDB.guide.welcomed 丢失'
            assert len(psw.table_get(ess_db, 'profileKeys').entries) == 0
            ess_def = psw.table_get(psw.table_get(ess_db, 'profiles'), 'Default')
            assert psw.table_get(ess_def, 'quickLoot').raw == 'false', 'Essentials Default 未同步 quickLoot=false'

            # 4) HALO: cross-char inventory & gold cleared, AceDB Default synced
            halo_db = dict(psw.parse_sv((sv_dir / 'DaylightUI_HALO.lua').read_text(encoding='utf-8')))['HALODB']
            assert len(psw.table_get(psw.table_get(halo_db, 'dataTooltipCatalog'), 'chars').entries) == 0, 'HALO 跨角色库存未清空'
            assert len(psw.table_get(halo_db, 'gold').entries) == 0 and len(psw.table_get(halo_db, 'inventory').entries) == 0
            halo_def = psw.table_get(psw.table_get(halo_db, 'profiles'), 'Default')
            assert psw.table_get(halo_def, 'damageFontStartup').raw == 'false', 'HALO Default 未同步 damageFontStartup=false'

            # 5) Recipes / Fishing / JunkDrop / DungeonsForever / DaylightUI / AddonSkins checks
            rec_db = dict(psw.parse_sv((sv_dir / 'DaylightRecipes.lua').read_text(encoding='utf-8')))['DaylightRecipesDB']
            assert len(psw.table_get(rec_db, 'chars').entries) == 0 and len(psw.table_get(rec_db, 'account').entries) == 0 and len(psw.table_get(psw.table_get(rec_db, 'shop'), 'byChar').entries) == 0
            assert psw.table_get(rec_db, 'duiProfitAsked').raw == 'true' and psw.table_get(rec_db, 'autoReplace').raw == 'true'

            fish_db = dict(psw.parse_sv((sv_dir / 'DaylightFishing.lua').read_text(encoding='utf-8')))['DaylightFishingDB']
            assert len(psw.table_get(fish_db, 'chars').entries) == 0 and len(psw.table_get(fish_db, 'catches').entries) == 0
            assert len(psw.table_get(fish_db, 'sessionHistory').entries) == 0
            assert psw.table_get(psw.table_get(fish_db, 'guide'), 'welcomed').raw == 'true'

            jd_db = dict(psw.parse_sv((sv_dir / 'DaylightJunkDrop.lua').read_text(encoding='utf-8')))['DaylightJunkDropDB']
            assert len(psw.table_get(jd_db, 'chars').entries) == 0 and len(psw.table_get(jd_db, 'history').entries) == 0
            assert len(psw.table_get(jd_db, 'ignored').entries) == 1, 'JunkDrop 白名单被误清空'

            df_db = dict(psw.parse_sv((sv_dir / 'DungeonsForever.lua').read_text(encoding='utf-8')))['DungeonsForeverDB']
            assert psw.table_get(df_db, 'dfRevealLog') is None, 'DungeonsForeverDB.dfRevealLog 诊断日志未清理'
            df_dng = psw.table_get(df_db, 'dungeon')
            assert len(psw.table_get(df_dng, 'charQuestDone').entries) == 0
            assert len(psw.table_get(df_dng, 'bossKill').entries) == 0
            assert len(psw.table_get(df_dng, 'instanceTrack').entries) == 0
            assert len(psw.table_get(df_db, 'real').entries) == 0
            df_lf = psw.table_get(psw.table_get(df_db, 'ui'), 'lootFilter')
            assert [k[1] for k, _ in df_lf.entries] == ['ver'], 'DungeonsForever lootFilter 服务器子表未剥离'
            assert psw.table_get(psw.table_get(psw.table_get(df_db, 'ui'), 'zoneHint'), 'on').raw == 'false'

            dui_db = dict(psw.parse_sv((sv_dir / 'DaylightUI.lua').read_text(encoding='utf-8')))['DaylightUIDB']
            assert len(psw.table_get(dui_db, 'characters').entries) == 0
            dps_mods = psw.table_get(psw.table_get(psw.table_get(dui_db, 'profileData'), 'DPS/Tank'), 'modules')
            assert psw.table_get(psw.table_get(dps_mods, 'Quests'), 'questAccept').raw == 'false', 'DaylightUIDB DPS/Tank 未同步作者活跃配置'
            assert psw.table_get(psw.table_get(dps_mods, 'DaylightFieldKitPetFood'), 'enabled').raw == 'true', 'DaylightFieldKit 基线设置丢失'

            skins_db = dict(psw.parse_sv((sv_dir / 'DaylightAddonSkins.lua').read_text(encoding='utf-8')))['DaylightAddonSkinsDB']
            assert psw.table_get(skins_db, 'asked') is not None and psw.table_get(skins_db, 'profTrace') is None
            assert len(psw.table_get(psw.table_get(skins_db, 'details'), 'profiles').entries) == 0

            # 6) Verify collect_profile_names extracts both first & last tokens of two-word Forever names
            with tempfile.TemporaryDirectory(prefix='kk_s3_names_') as ntmp:
                nsv = pathlib.Path(ntmp) / 'SavedVariables'
                nsv.mkdir(parents=True)
                (nsv / 'DaylightUI.lua').write_text(
                    'DaylightUIDB = { ["characters"] = { ["Alice Silverwind-CN5 Realm 1 PvP"] = {} } }\n',
                    encoding='utf-8',
                )
                got_names = psw.collect_profile_names(str(nsv))
                assert 'Alice Silverwind' in got_names and 'Alice' in got_names and 'Silverwind' in got_names, f'双段角色名拆词不全: {got_names}'

        return 'Polestar Default/Mei39 隔离与硬门禁 / AceDB 活跃->Default 同步 / 账号级冲突标记保留 / 第三方 SV 隐私 0 残留全通过'

    check('回归-12：Polestar 双配置隔离、AceDB 基线同步与第三方 SV 零泄露脱敏', test_12_acedb_sync_conflict_flags_and_7_sv_privacy)

    # 13. Anti-tofu / missing-glyph / CJK font / UTF-8 truncation / API.Input regression
    def test_13_anti_tofu_glyph_font_utf8_and_api_input():
        lua, _, _ = boot_all()

        ok_lua = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            -- 1) MarkBar 边缘触发按钮使用贴图 ArrowRight.tga，不含 ▸ 文本
            local mb = F.Modules.Get("markBar")
            local rf = mb:GetRingFrames()
            assert(rf.toggle ~= nil and rf.toggle._arrowTex ~= nil, "MarkBar toggle 必须具备 _arrowTex")
            assert(rf.toggle._arrowText == nil, "MarkBar toggle 不应残留 _arrowText")
            local texPath = rf.toggle._arrowTex._texture or ""
            assert(texPath:find("ArrowRight.tga", 1, true), "MarkBar toggle 应使用 ArrowRight.tga，实际: " .. tostring(texPath))

            -- 2) F.GetSafeFont / F.ApplyInputFont 在 zhCN + DaylightUI 西文字体下必须回退 ARKai_T.ttf
            local origFont = DUI.API.Font
            DUI.API.Font = function() return "Interface\\AddOns\\DaylightUI\\Media\\fonts\\ExpresswayFree.ttf" end
            local safe = F.GetSafeFont()
            assert(safe == "Fonts\\ARKai_T.ttf", "zhCN 下西文字体应回退 ARKai_T.ttf，实际: " .. tostring(safe))
            local appliedPath = nil
            local fakeEB = { SetFont = function(_, p) appliedPath = p end }
            assert(F.ApplyInputFont(fakeEB, 12, "") == true and appliedPath == "Fonts\\ARKai_T.ttf", "ApplyInputFont 未生效")
            DUI.API.Font = origFont

            -- 3) F.TruncateUTF8 任意字节上限绝不截断多字节中文 UTF-8 字符
            local zhSample = "石窟断骨者：测试中文日志截断ABC123边界"
            for lim = 1, #zhSample do
                local cut = F.TruncateUTF8(zhSample, lim)
                assert(#cut <= lim, "TruncateUTF8 超长: " .. tostring(#cut) .. " > " .. tostring(lim))
                -- 若下一字节在原串中存在，不得是 UTF-8 续字节 (0x80..0xBF)
                if #cut < #zhSample then
                    local nextByte = string.byte(zhSample, #cut + 1)
                    assert(nextByte < 0x80 or nextByte >= 0xC0, "TruncateUTF8 在 lim=" .. lim .. " 处劈断了多字节 UTF-8 字符")
                end
            end

            -- 4) MacroAndSocial ShowCopyDialog 必须按表参数调用 API.Input(parent, opts) 且不报错
            local origInput = DUI.API.Input
            local gotOptsType = nil
            DUI.API.Input = function(parent, opts)
                assert(type(opts) == "table", "API.Input 第二个参数必须为 opts 表，实际为 " .. type(opts))
                gotOptsType = type(opts)
                return CreateFrame("EditBox", nil, parent)
            end
            local ms = F.Modules.Get("macroAndSocial")
            ms.ShowCopyDialog("石窟断骨者 测试姓氏")
            DUI.API.Input = origInput
            assert(gotOptsType == "table", "ShowCopyDialog 未通过表参数调用 API.Input")
            assert(_G.kkowoUI_CopyBox ~= nil and _G.kkowoUI_CopyBox.editBox ~= nil, "CopyBox 未创建 editBox")
            assert(_G.kkowoUI_CopyBox.editBox:GetText() == "石窟断骨者 测试姓氏", "CopyBox 文本未写入")

            -- 5) PluginZh 译文值不含 ‹ / › / ▸ / ✓ / → / •
            for k, v in pairs(F.LocaleFix.pluginEntries) do
                assert(not v:find("›", 1, true) and not v:find("‹", 1, true), "PluginZh 译文含易缺字尖引号: " .. k)
                assert(not v:find("▸", 1, true) and not v:find("✓", 1, true), "PluginZh 译文含易缺字图标符: " .. k)
            end
            return true
        end)()''')
        assert ok_lua is True, '防方块乱码与安全字体/UTF-8截断/API.Input 回归失败'

        # 6) Verify zero truncated UTF-8 bytes from F.TruncateUTF8 via Python strict UTF-8 decoder
        for lim in range(1, 50):
            s = lua.eval(f'kkowoUI.TruncateUTF8("石窟断骨者：战斗日志测试😀结束", {lim})')
            s.encode('utf-8').decode('utf-8')  # must not raise

        return 'MarkBar贴图箭头 / GetSafeFont中文回退 / TruncateUTF8零截断 / API.Input表参防崩 / PluginZh零缺字全通过'

    check('回归-13：防方块乱码与安全字体/UTF-8截断/API.Input 回归', test_13_anti_tofu_glyph_font_utf8_and_api_input)

    # 14. Slanted unit-frame visual clip regression: HealthTrail & CastManaPredict slant masks, missing-health clip anchoring, reverseFill mirroring, secret full-HP alpha gate, and preview-frame isolation
    def test_14_slanted_unitframe_clip_and_masks():
        lua, mock, _ = boot_all()
        s_hp = mock.NewSecret('secretHP_full')
        s_mx = mock.NewSecret('secretMaxHP_full')
        lua.globals().__TEST_S_HP14 = s_hp
        lua.globals().__TEST_S_MX14 = s_mx

        ok = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local ht = F.Modules.Get("fxHealthTrail")
            local mp = F.Modules.Get("fxCastManaPredict")

            local function hasMask(tex, targetMask)
                if not (tex and tex.GetNumMaskTextures and tex.GetMaskTexture) then return false end
                for i = 1, tex:GetNumMaskTextures() do
                    if tex:GetMaskTexture(i) == targetMask then return true end
                end
                return false
            end

            local function findPoint(frame, ptName)
                for i = 1, frame:GetNumPoints() do
                    local pt, rel, rpt, x, y = frame:GetPoint(i)
                    if pt == ptName then return rel, rpt, x, y end
                end
                return nil
            end

            -- 1) Player (normal left-to-right, right slanted) & Target (reverseFill right-to-left, left slanted)
            local pf = DUI._Mock.UnitFrames.player
            local tf = DUI._Mock.UnitFrames.target
            local stP = ht:GetLayerForUnit("player")
            local stT = ht:GetLayerForUnit("target")
            assert(stP ~= nil and stT ~= nil, "player/target HealthTrail 层缺失")

            -- 1a) ghost 必须同步宿主血条的 GetReverseFill / GetOrientation，且本体 SetAllPoints(parts.health)
            assert(stP.ghost:GetReverseFill() == false, "player ghost 应为正向填充")
            assert(stT.ghost:GetReverseFill() == true, "target ghost 必须镜像 target 反向填充 (SetReverseFill=true)")
            local gpRel = findPoint(stP.ghost, "TOPLEFT")
            assert(gpRel == pf._parts.health, "player ghost 必须锚定到完整 parts.health（而非缩窄后的 clip）")
            local gtRel = findPoint(stT.ghost, "TOPLEFT")
            assert(gtRel == tf._parts.health, "target ghost 必须锚定到完整 parts.health")

            -- 1b) clip 必须仅裁切缺失血量区域（绝不覆盖 healthFill 存活血条！）
            local pLeftRel, pLeftRpt = findPoint(stP.clip, "LEFT")
            local pRightRel, pRightRpt = findPoint(stP.clip, "RIGHT")
            assert(pLeftRel == pf._parts.healthFill and pLeftRpt == "RIGHT",
                "player clip LEFT 必须紧贴 healthFill RIGHT（仅露掉血空缺段，绝不压盖绿血条）")
            assert(pRightRel == pf._parts.health and pRightRpt == "RIGHT",
                "player clip RIGHT 必须对齐 health RIGHT")

            local tLeftRel, tLeftRpt = findPoint(stT.clip, "LEFT")
            local tRightRel, tRightRpt = findPoint(stT.clip, "RIGHT")
            assert(tLeftRel == tf._parts.health and tLeftRpt == "LEFT",
                "target clip LEFT 必须对齐 health LEFT")
            assert(tRightRel == tf._parts.healthFill and tRightRpt == "LEFT",
                "target clip RIGHT 必须紧贴 healthFill LEFT（镜像反向填充）")

            -- 1c) ghost 贴图必须复制 healthBack 的静态斜切遮罩，但绝不复制 healthFill 的动态边缘遮罩
            local pGhostTex = stP.ghost:GetStatusBarTexture()
            local tGhostTex = stT.ghost:GetStatusBarTexture()
            assert(hasMask(pGhostTex, pf._slantMask), "player ghost 缺少 healthBack 斜切遮罩（斜边外会露出红三角）")
            assert(not hasMask(pGhostTex, pf._movingEdgeMask), "player ghost 不得复制 healthFill 动态边遮罩")
            assert(hasMask(tGhostTex, tf._slantMask), "target ghost 缺少 healthBack 斜切遮罩（斜边外会露出红三角）")
            assert(not hasMask(tGhostTex, tf._movingEdgeMask), "target ghost 不得复制 healthFill 动态边遮罩")

            -- 2) FrameStyled / 斜切遮罩变更时必须摘除旧遮罩并同步新遮罩
            local newMask = pf._parts.health:CreateMaskTexture()
            newMask:SetTexture("mask-slant-l.png")
            pf._parts.healthBack:RemoveMaskTexture(pf._slantMask)
            pf._parts.healthBack:AddMaskTexture(newMask)
            DUI._Mock.FireFrameStyled("unit", pf, "player", false)
            assert(not hasMask(pGhostTex, pf._slantMask), "旧斜切遮罩未移除")
            assert(hasMask(pGhostTex, newMask), "FrameStyled 后新斜切遮罩未同步")
            -- 还原
            pf._parts.healthBack:RemoveMaskTexture(newMask)
            pf._parts.healthBack:AddMaskTexture(pf._slantMask)
            DUI._Mock.FireFrameStyled("unit", pf, "player", false)
            assert(hasMask(pGhostTex, pf._slantMask), "还原斜切遮罩失败")

            -- 3) WoW 12.x 机密血量满血双保险：满血时 clip alpha=0，掉血时 alpha=1，退出机密态恢复 alpha=1
            local origHP, origMX, origPct = _G.UnitHealth, _G.UnitHealthMax, _G.UnitHealthPercent
            _G.UnitHealth = function() return _G.__TEST_S_HP14 end
            _G.UnitHealthMax = function() return _G.__TEST_S_MX14 end
            _G.UnitHealthPercent = function(_, _, curve)
                if curve and curve.Evaluate then return curve:Evaluate(1.0) end
                return 0
            end
            DUI._Mock.FireUnitPaint("player")
            assert(stP.clip:GetAlpha() == 0, "12.x 机密满血时 HealthTrail clip alpha 必须为 0，实际: " .. tostring(stP.clip:GetAlpha()))

            -- 掉血到 65%：曲线在 0.65 返回 1
            _G.UnitHealthPercent = function(_, _, curve)
                if curve and curve.Evaluate then return curve:Evaluate(0.65) end
                return 1
            end
            DUI._Mock.FireUnitPaint("player")
            assert(stP.clip:GetAlpha() == 1, "12.x 机密掉血时 HealthTrail clip alpha 必须恢复为 1")

            -- 退出机密态回可读血量 -> alpha 保持 1
            _G.UnitHealth, _G.UnitHealthMax, _G.UnitHealthPercent = origHP, origMX, origPct
            DUI._Mock.FireUnitPaint("player")
            assert(stP.clip:GetAlpha() == 1, "退出机密态后 HealthTrail clip alpha 必须重置为 1")

            -- 4) 选项预览框体 (isPreview) 绝不得劫持 live frameByUnit["player"]
            local previewPlayer = DUI._Mock.MakePreviewUnitFrame("player")
            DUI._Mock.FirePreviewUnitPaint("player", previewPlayer)
            assert(ht:GetLayerForUnit("player").frame == pf, "选项预览框体不应覆盖真实 player HealthTrail 映射")

            -- 5) CastManaPredict 同步能量条斜切遮罩 + 反向填充镜像
            DUI._Mock.FireCastBarPaint("player", { unit = "player", spellID = 116, manaCost = 400 })
            local mpSt = mp:GetState()
            assert(mpSt.shown == true and mpSt.band ~= nil, "CastManaPredict 应点亮")
            assert(hasMask(mpSt.band, pf._pwSlantMask), "CastManaPredict band 缺少能量条斜切遮罩")
            -- 切换玩家能量条为反向填充后应锚定 TOPRIGHT/BOTTOMRIGHT
            pf._parts.power:SetReverseFill(true)
            DUI._Mock.FireUnitPaint("player")
            local bPt = findPoint(mpSt.band, "TOPRIGHT")
            assert(bPt == mpSt.clip, "反向填充时 CastManaPredict band 应锚定 TOPRIGHT")
            pf._parts.power:SetReverseFill(false)
            DUI._Mock.FireUnitPaint("player")
            DUI._Mock.FireCastInterrupted("player")
            return true
        end)()''')
        assert ok is True, '斜切框体 HealthTrail / CastManaPredict 裁切与遮罩回归失败'
        return 'HealthTrail 缺失血段裁切 / 斜切遮罩同步 / 反向填充镜像 / 12.x 满血透明门控 / 预览框隔离 / CastManaPredict 斜切全绿'

    check('回归-14：斜切单位框体 HealthTrail 与 CastManaPredict 遮罩/裁切/反向填充回归', test_14_slanted_unitframe_clip_and_masks)

    print(f'\n专项回归汇总：{len(passes)} 通过，{len(failures)} 失败')
    return 0 if not failures else 1


if __name__ == '__main__':
    sys.exit(run_all())
