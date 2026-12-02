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
    def test_01_secret_and_animkit():
        lua, mock, _ = boot_all()
        res = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local s = _G.__MOCK_SECRET
            if not F.IsSecret(s) then return { ok = false, err = "IsSecret missed" } end
            if F.PlainNumber(s, -1) ~= -1 then return { ok = false, err = "PlainNumber leaked secret" } end
            if F.PlainString(s, "fb") ~= "fb" then return { ok = false, err = "PlainString leaked secret" } end
            -- AnimKit on-demand stepper must clear OnUpdate once done
            local fr = CreateFrame("Frame", nil, UIParent)
            local steps = 0
            F.AnimKit.StartOnDemand(fr, function()
                steps = steps + 1
                return steps >= 2
            end)
            return { ok = true, fr = fr }
        end)()''')
        # Wait: set __MOCK_SECRET first properly
        return None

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

    print(f'\n专项回归汇总：{len(passes)} 通过，{len(failures)} 失败')
    return 0 if not failures else 1


if __name__ == '__main__':
    sys.exit(run_all())
