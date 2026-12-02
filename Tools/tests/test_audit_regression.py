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
        # Verify deploy.ps1 has full pre-test backup & WoW running guard
        dep = (REPO / 'Tools' / 'deploy.ps1').read_text(encoding='utf-8')
        assert '测试前全量_' in dep, 'deploy.ps1 缺少测试前全量备份'
        assert "Get-Process -Name 'Wow*'" in dep, 'deploy.ps1 缺少游戏运行拦截'
        assert 'Remove-Item' not in dep, 'deploy.ps1 严禁调用 Remove-Item 删除文件'
        return '5 包合规、仓库零拷贝隔离、deploy.ps1 全量备份与不删文件铁律全部通过'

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
            -- 1) MarkBar: all child buttons have useOnKeyDown == false, secret SetRaidTargetIconTexture safe
            local mb = _G.kkowoUI_MarkBar
            assert(mb ~= nil, "MarkBar missing")
            local kids = { mb:GetChildren() }
            assert(#kids == 11, "MarkBar should have 11 secure buttons, got " .. tostring(#kids))
            for i = 1, #kids do
                assert(kids[i]:GetAttribute("useOnKeyDown") == false, "button missing useOnKeyDown=false")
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

            -- 3) Quest multi-reward best vendor price picker: skips usable equip, picks highest non-usable item
            local picked = nil
            _G.GetNumQuestChoices = function() return 2 end
            _G.GetQuestItemLink = function(_, i) return "item:" .. tostring(i) end
            _G.GetQuestReward = function(i) picked = i end
            _G.IsUsableItem = function() return false end
            _G.C_Item = _G.C_Item or {}
            _G.C_Item.GetItemInfo = function(link)
                if link == "item:1" then return "ItemA", link, 2, 10, 1, "Armor", "Cloth", 1, "INVTYPE_HEAD", 1, 500 end
                if link == "item:2" then return "ItemB", link, 2, 10, 1, "Armor", "Plate", 1, "INVTYPE_CHEST", 1, 2500 end
            end
            ms:GetDB().autoPickBestReward = true
            local best = ms.PickBestVendorReward()
            assert(best == 2 and picked == 2, "Best vendor reward failed: " .. tostring(best))

            -- Now mark item 1 as usable -> must NOT auto-pick
            picked = nil
            _G.IsUsableItem = function(link) return link == "item:1" end
            assert(ms.PickBestVendorReward() == nil and picked == nil, "Must stop when usable equip present")
            return true
        end)()''')
        assert ok is True
        return 'MarkBar(useOnKeyDown=false+机密索引) / 宏升满级 / 任务选最贵卖店装(含可用装备保护)全通过'

    check('回归-05：Phase 2 安全按钮、宏升满级与任务多选奖励保护', test_05_phase2_regressions)

    # 6. Phase 3 regression: Hunter PetFeed secure menu (useOnKeyDown=false + combat lock), WeaponProcs no double-display & stop-loss
    def test_06_phase3_regressions():
        lua, mock, _ = boot_all()
        # Switch player class to HUNTER and enable hunterPetFeed
        ok = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            -- 1) Hunter PetFeed secure button verification
            _G.UnitClass = function() return "猎人", "HUNTER", 3 end
            _G.UnitExists = function(u) return u == "pet" or u == "player" or u == "target" end
            _G.C_PetInfo = {
                GetPetHappiness = function() return 2, 100, 1 end,
                GetPetFoodTypes = function() return "肉类", "鱼类" end,
                CanPetEatItem = function(id) return id == 117 or id == 4599 end,
            }
            _G.C_Container = _G.C_Container or {}
            _G.C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end
            _G.C_Container.GetContainerItemInfo = function(bag, slot)
                if bag == 0 and slot == 1 then return { itemID = 117, stackCount = 12, quality = 1, iconFileID = 133974 } end
                if bag == 0 and slot == 2 then return { itemID = 4599, stackCount = 5, quality = 1, iconFileID = 133975 } end
            end
            local feed = F.Modules.Get("hunterPetFeed")
            feed:Disable()
            feed:Enable()
            assert(feed:ToggleMenu() == true, "OOC ToggleMenu should open")
            local menu = feed:GetMenu()
            assert(menu ~= nil and menu:IsShown(), "PetFeed menu should be shown")
            local btns = feed:GetButtons()
            assert(#btns >= 2, "Should create 2 secure food buttons, got " .. tostring(#btns))
            for i = 1, 2 do
                assert(btns[i]:GetAttribute("useOnKeyDown") == false, "PetFeed button missing useOnKeyDown=false")
                assert(btns[i]:GetAttribute("type") == "spell", "PetFeed button type mismatch")
                assert(btns[i]:GetAttribute("spell") == 6991, "PetFeed spell must be 6991")
            end
            -- Close then enter combat: combat must refuse opening without taint
            feed:ToggleMenu()
            assert(not menu:IsShown(), "Menu should close")
            return true
        end)()''')
        assert ok is True
        mock.SetInCombat(True)
        mock.ClearProtectedViolations()
        opened_in_combat = lua.eval('kkowoUI.Modules.Get("hunterPetFeed"):ToggleMenu()')
        assert opened_in_combat is False, '战斗中不应打开安全喂食菜单'
        # 战斗中触发 StyleChanged 绝不可对带 RegisterStateDriver 的 petFeedMenu 直接调用 API.Skin
        lua.eval('DaylightUI._Mock.Fire("StyleChanged")')
        assert not list(mock.GetProtectedViolations().values()), f'猎人喂食菜单战斗守卫触发受保护调用: {list(mock.GetProtectedViolations().values())}'
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')

        # 2) WeaponProcs: PR-2 official buffIds mutual exclusion, built-in GEAR yield, combat safety, and legacy fallback stop-loss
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
        return '猎人安全喂食(6991+useOnKeyDown=false+进战拦护)、WeaponProcs PR-2 官方互斥/内置避让/兜底止损全通过'

    check('回归-06：Phase 3 猎人安全喂食与 WeaponProcs 官方通道/互斥/止损回归', test_06_phase3_regressions)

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

            -- 5) PolestarSkin API v2 registration
            local regScheme, regSkin = nil, nil
            _G.Polestar.Theme = {
                RegisterScheme = function(id, spec) regScheme = { id = id, spec = spec }; return true end,
                RegisterSkin = function(id, spec) regSkin = { id = id, spec = spec }; return true end,
                Apply = function() end,
            }
            local ps = F.Modules.Get("polestarSkin")
            assert(ps:RegisterNow() == true, "PolestarSkin RegisterNow failed")
            assert(regScheme and regScheme.id == "kkowo_daylight" and regScheme.spec.api == 2)
            assert(regSkin and regSkin.id == "kkowo_daylight" and regSkin.spec.scheme == "kkowo_daylight")

            -- 6) ThirdPartySkins skips protected ForeverFishing bars
            local tps = F.Modules.Get("thirdPartySkins")
            assert(tps:IsProtectedSkipName("ForeverFishingBar") == true)
            assert(tps:IsProtectedSkipName("ForeverFishingCastActionButton") == true)
            return true
        end)()''')
        assert ok is True
        return 'TooltipDataExt(分解/采集不重复技能/法伤默认关) / ScalesBridge / PolestarSkin v2 / 钓鱼条跳过全部通过'

    check('回归-07：Phase 4 TooltipDataExt、ScalesBridge 与 PolestarSkin v2 回归', test_07_phase4_regressions)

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

        # 2.5) GroundPin SetPropagateKeyboardInput combat lockdown regression (0 protected violations)
        mock.SetInCombat(False)
        mock.ClearProtectedViolations()
        ok_gp = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local gp = F.Modules.Get("groundPin")
            gp:GetDB().mode = "click"
            _G.C_Map = _G.C_Map or {}
            _G.C_Map.GetBestMapForUnit = function() return 1411 end
            _G.C_Map.GetPlayerMapPosition = function() return { x = 0.5, y = 0.5 } end
            _G.C_Map.CanSetUserWaypointOnMap = function() return true end
            _G.C_Map.GetMapWorldSize = function() return 1000, 1000 end
            _G.WorldFrame = _G.WorldFrame or CreateFrame("Frame", "WorldFrame", UIParent)
            gp:HandleKeyBinding("down")
            return _G.kkowoUI_GroundPinCatcher ~= nil and _G.kkowoUI_GroundPinCatcher:IsShown()
        end)()''')
        assert ok_gp is True, 'GroundPin click 模式未能进入瞄准态'
        mock.SetInCombat(True)
        lua.eval('''(function()
            local catcher = _G.kkowoUI_GroundPinCatcher
            local fn = catcher and catcher:GetScript("OnKeyDown")
            if fn then fn(catcher, "ESCAPE") end
            if fn then fn(catcher, "W") end
        end)()''')
        gp_viols = list(mock.GetProtectedViolations().values())
        assert not gp_viols, f'GroundPin 战斗按键回调触发受保护调用: {gp_viols}'
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')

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

    print(f'\n专项回归汇总：{len(passes)} 通过，{len(failures)} 失败')
    return 0 if not failures else 1


if __name__ == '__main__':
    sys.exit(run_all())
