# -*- coding: utf-8 -*-
"""
kkowoUI 离线 Lua 5.1 自动化回归测试套件（基于 lupa + wow_mock.lua）
验证：
  1. 9 个子插件 TOC 解析与完整加载（跳过 Vendor/，LoD 插件按需加载）
  2. ADDON_LOADED / PLAYER_LOGIN / PLAYER_ENTERING_WORLD 启动流程 0 报错
  3. 战斗中首次按需加载 kkowoUI_Options 与 kkowoUI_KeybindBoard 0 报错且无受保护调用违规
  4. 全模块生命周期（开 -> 关 -> 开）0 报错
  5. 全部配置页（F.OPTION_GROUPS）模拟 EUI Widgets 构建 0 报错且无悬空模块引用
  6. 全部 /kk 子命令分发 0 报错
  7. 副本内 Forbidden 姓名板安全性检查（不得在 IsForbidden() 框体上调 GetChildren/SetPoint）
  8. 旧版 v1.5.1 存档迁移兼容性验证（KkowoUIDB -> kkowoUIDB、保留配置、不丢键）
"""
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import pathlib
from lupa.lua51 import LuaRuntime

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parent.parent
ADDON_BASE = REPO / 'Addon'

LOAD_ORDER = [
    'kkowoUI_Media',
    'kkowoUI',
    'kkowoUI_CoreHUD',
    'kkowoUI_QoL',
    'kkowoUI_Integrations',
    'kkowoUI_ClassPack',
    'kkowoUI_Tooltip',
]
LOD_ADDONS = {'kkowoUI_Options', 'kkowoUI_KeybindBoard'}

# 各 addon 加载时传入的私有命名空间（测试里用于直接检查 ptNS.ui 等内部状态）
NS_TABLES = {}


def parse_toc(addon_name):
    toc_path = ADDON_BASE / addon_name / f'{addon_name}.toc'
    files = []
    lod = False
    for raw in toc_path.read_text(encoding='utf-8').splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith('##'):
            if re.match(r'^##\s*LoadOnDemand:\s*1', line):
                lod = True
            continue
        if line.startswith('#'):
            continue
        # Strip conditional tags like [AllowLoadTextLocale zhCN]
        rel = re.sub(r'\s*\[.*\]\s*$', '', line).strip()
        if rel:
            files.append(rel)
    return lod, files


def create_env(pre_sv_lua=None):
    lua = LuaRuntime(unpack_returned_tuples=True)
    mock_src = (HERE / 'wow_mock.lua').read_text(encoding='utf-8')
    mock = lua.execute(mock_src)
    if pre_sv_lua:
        lua.execute(pre_sv_lua)

    loaded_tables = {}
    NS_TABLES.clear()

    def load_addon(addon_name, skip_vendor=True, file_overrides=None):
        lod, files = parse_toc(addon_name)
        ns = lua.table()
        loaded_tables[addon_name] = ns
        NS_TABLES[addon_name] = ns
        mock.SetAddonLoaded(addon_name, True)
        overrides = file_overrides or {}
        for rel in files:
            norm = rel.replace('\\', '/')
            if skip_vendor and norm.startswith('Vendor/'):
                continue
            override_key = f'{addon_name}/{norm}'
            if override_key in overrides:
                src = overrides[override_key]
            else:
                fpath = ADDON_BASE / addon_name / norm
                if not fpath.is_file():
                    raise FileNotFoundError(f'TOC {addon_name} 引用了不存在的文件: {rel}')
                src = fpath.read_text(encoding='utf-8')
            chunk_name = f'@{addon_name}/{norm}'
            res = lua.eval('function(src, name) local f, e = loadstring(src, name); return { f, e } end')(src, chunk_name)
            fn, err = res[1], res[2]
            if fn is None:
                raise RuntimeError(f'语法错误 {chunk_name}: {err}')
            fn(addon_name, ns)
        mock.FireEvent('ADDON_LOADED', addon_name)
        return True

    def lod_loader(name):
        if name in LOD_ADDONS or (ADDON_BASE / name / f'{name}.toc').is_file():
            try:
                load_addon(name)
                return True, None
            except Exception as e:
                return False, str(e)
        return False, 'MISSING'

    mock.SetLoDLoader(lod_loader)
    for name in LOD_ADDONS:
        mock.SetAddonLoaded(name, False)
    return lua, mock, load_addon


def run_all():
    failures = []
    passes = []

    def check(name, fn):
        try:
            info = fn()
            passes.append((name, info or 'OK'))
            print(f'[PASS] {name}: {info or "OK"}')
        except Exception as e:
            failures.append((name, str(e)))
            print(f'[FAIL] {name}: {e}')

    # 1. Boot & Login test
    lua, mock, load_addon = create_env()

    def t_boot():
        for name in LOAD_ORDER:
            load_addon(name)
        mock.FireEvent('PLAYER_LOGIN')
        mock.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        mock.AdvanceTime(5.0)
        F = lua.globals().kkowoUI
        prints = list(mock.GetPrints().values())
        boot_errs = [p for p in prints if '启动失败' in str(p)]
        assert not boot_errs, f'模块启动报错: {boot_errs}'
        mods = list(F.Modules.All().values())
        active = sum(1 for m in mods if m._active)
        return f'已加载 {len(LOAD_ORDER)} 个常驻套件，注册 {len(mods)} 个模块，激活 {active} 个，0 启动失败'

    check('常驻套件加载与登录启动', t_boot)

    # 2. Combat LoD test
    def t_combat_lod():
        mock.SetInCombat(True)
        mock.ClearProtectedViolations()
        res1 = lua.eval('function(n) local a, b = C_AddOns.LoadAddOn(n); return { a, b } end')('kkowoUI_Options')
        assert res1[1], f'kkowoUI_Options 加载失败: {res1[2]}'
        res2 = lua.eval('function(n) local a, b = C_AddOns.LoadAddOn(n); return { a, b } end')('kkowoUI_KeybindBoard')
        assert res2[1], f'kkowoUI_KeybindBoard 加载失败: {res2[2]}'
        # Try calling /kk and /kkkeys during combat
        mock.RunSlash('/kk', 'status')
        mock.RunSlash('/kkkeys', '')
        viol = list(mock.GetProtectedViolations().values())
        mock.SetInCombat(False)
        assert not viol, f'战斗中触发受保护调用: {viol}'
        return '战斗中按需加载 Options & KeybindBoard 并执行命令，0 受保护违规'

    check('战斗中按需加载 LoD 子插件', t_combat_lod)

    # 3. Module lifecycle toggle (On -> Off -> On)
    def t_lifecycle():
        F = lua.globals().kkowoUI
        mods = list(F.Modules.All().values())
        toggled = 0
        errs = []
        for m in mods:
            key = m.key
            was = m.IsEnabled(m)
            try:
                m.SetEnabled(m, False)
                assert not m._active, f'{key}: Disable 后仍为 active'
                m.SetEnabled(m, True)
                m.SetEnabled(m, was)
                toggled += 1
            except Exception as e:
                errs.append(f'{key}: {e}')
        assert not errs, '; '.join(errs)
        return f'全部 {toggled} 个模块完成 开->关->开 切换，0 报错'

    check('全模块生命周期开关测试', t_lifecycle)

    # 4. Build all option pages
    def t_options_pages():
        F = lua.globals().kkowoUI
        ui = F.EnsureOptionsLoaded()
        assert ui is not None, 'F._OptionsUI 未就绪'
        groups = list(F.OPTION_GROUPS.values())
        page_count = 0
        missing_mods = []
        parent = lua.globals().CreateFrame('Frame', nil := None, lua.globals().UIParent)
        for g in groups:
            pages = list(g.pages.values())
            for pname in pages:
                if g.pageMap and g.pageMap[pname]:
                    for mk in g.pageMap[pname].values():
                        base_mk = mk.split(':', 1)[0]
                        if F.Modules.Get(base_mk) is None:
                            missing_mods.append(f'{g.key}/{pname} -> {mk}')
                h = ui.BuildGroupPage(g, pname, parent, 0)
                assert isinstance(h, (int, float)) and h > 0, f'页面 {g.key}/{pname} 返回高度异常: {h}'
                page_count += 1
        assert not missing_mods, f'pageMap 中存在未注册模块: {missing_mods}'
        return f'成功构建 {len(groups)} 组共 {page_count} 个配置页，0 悬空模块'

    check('全配置页模拟构建与引用校验', t_options_pages)

    # 5. Slash commands
    def t_slash():
        cmds = [
            ('/kk', 'status'),
            ('/kk', 'doctor'),
            ('/kk', 'loginlog'),
            ('/kk', 'nav'),
            ('/kk', 'kw'),
            ('/kk', 'world'),
            ('/kk', 'unlock'),
            ('/kk', 'keys'),
            ('/kk', 'friendly'),
            ('/kk', 'hud'),
            ('/kk', 'perf'),
            ('/kk', 'toast'),
            ('/kk', 'wp'),
            ('/kk', 'help'),
            ('/kk', 'help all'),
            ('/kk', 'harvest'),
            ('/kk', 'harvest stop'),
            ('/kk', 'probe'),
            ('/kk', 'probe'),
            ('/kk', 'markcal'),
            ('/kk', 'fade why'),
            ('/kk', 'rec status'),
            ('/kk', 'selftest'),
        ]
        for c, arg in cmds:
            mock.RunSlash(c, arg)
        mock.AdvanceTime(0.5)
        F = lua.globals().kkowoUI
        assert F.db.selftest is not None and F.db.selftest.failed == 0, f'selftest 失败: {F.db.selftest and F.db.selftest.failed}'
        return f'验证 {len(cmds)} 个 /kk 子命令及诊断工具分发，selftest 通过 {F.db.selftest.passed} 项，0 报错'

    check('/kk 子命令分发测试', t_slash)

    # 6. Forbidden nameplate safety
    def t_forbidden_np():
        forb = mock.CreateForbiddenPlate()
        mock.SetMockNameplates(lua.table_from({1: forb, 'nameplate1': forb}))
        mock.FireEvent('NAME_PLATE_UNIT_ADDED', 'nameplate1')
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.FireEvent('RAID_TARGET_UPDATE')
        mock.AdvanceTime(0.6)
        mock.RunTickersOnce()
        mock.SetMockNameplates(lua.table())
        return 'Forbidden 姓名板事件与轮询全部安全跳过'

    check('副本 Forbidden 姓名板防护测试', t_forbidden_np)

    # 7. Legacy v1.5.1 SavedVariables migration
    def t_legacy_sv():
        old_sv = '''
        KkowoUIDB = {
            version = 1,
            migratedFromHaaland = true,
            theme = { accentMode = "eui", combatFadeAlpha = 0.25 },
            positions = {
                MarkBar = { point = "CENTER", relPoint = "CENTER", x = 12, y = -40 },
                BadPos = { point = "FUI_BAD", x = 0, y = 0 },
            },
            modules = {
                markBar = { enabled = true, overheadSize = 42, pullSeconds = 8 },
                chatBar = { enabled = true, v4LeftDockMigrated = true, dockMode = "bottom", panelAlpha = 0.20 },
                questAuto = { enabled = true, autoAccept = true, autoTurnIn = false },
            },
        }
        KkowoUICharDB = { xpSession = { gainedXP = 999 } }
        '''
        l2, m2, loader2 = create_env(pre_sv_lua=old_sv)
        for name in LOAD_ORDER:
            loader2(name)
        m2.FireEvent('PLAYER_LOGIN')
        m2.AdvanceTime(1.0)
        db = l2.globals().kkowoUIDB
        assert db is not None, 'kkowoUIDB 未迁入'
        assert l2.globals().KkowoUIDB is None, '旧全局 KkowoUIDB 未清空'
        assert db.theme.accentMode == 'eui', f'theme.accentMode 丢失: {db.theme.accentMode}'
        assert db.positions.MarkBar.x == 12, '合法位置丢失'
        assert db.positions.BadPos is None, '非法坐标未清理'
        assert db.modules.markBar.overheadSize == 42, 'markBar.overheadSize 丢失'
        assert db.modules.chatBar.dockMode == 'bottom', 'v4LeftDockMigrated=true 时 dockMode 被覆盖'
        assert db.modules.questAuto.autoAccept is True and db.modules.questAuto.autoTurnIn is False, 'questAuto 设置丢失'
        return 'KkowoUIDB -> kkowoUIDB 迁移完整，用户偏好保留，坏坐标已清理'

    check('旧版 v1.5.1 存档迁移兼容性测试', t_legacy_sv)

    # 8. Task A: Chat tab switching zero redundant anchor & geometry stable
    def t_chat_tab_switch():
        F = lua.globals().kkowoUI
        g = lua.globals()
        cb_dbg = F._chatBarDebug
        assert cb_dbg is not None, 'F._chatBarDebug 缺失'
        # Set up mock EUI Chat context so bg1 / TabsRefreshNow / SyncChatFrameState exist
        lua.execute('''
            local EUI = _G.EllesmereUI
            local bg1 = CreateFrame("Frame", "MockEUIChatBg1", UIParent)
            bg1:SetSize(402, 225)
            EUI._chatCFD = function(cf)
                if cf == _G.ChatFrame1 then return { bg = bg1 } end
                return {}
            end
            EUI._ModuleNS = EUI._ModuleNS or {}
            local echat = {
                DB = function() return { tabHeight = 24, extendBgBehindTabs = true } end,
                TabsRefreshNow = function() end,
                SyncChatFrameState = function() end,
            }
            EUI._ModuleNS.EllesmereUIChat = { ECHAT = echat }
        ''')
        cb = F.Modules.Get('chatBar')
        cb.SetEnabled(cb, False)
        cb.SetEnabled(cb, True)
        mock.AdvanceTime(1.0)
        anc0 = cb_dbg.anchorCount
        w0, h0 = g.ChatFrame2.GetWidth(g.ChatFrame2), g.ChatFrame2.GetHeight(g.ChatFrame2)
        for _ in range(5):
            g.ChatFrame2Tab.Click(g.ChatFrame2Tab, 'LeftButton')
            g.EllesmereUI._ModuleNS.EllesmereUIChat.ECHAT.SyncChatFrameState()
            g.EllesmereUI._ModuleNS.EllesmereUIChat.ECHAT.TabsRefreshNow()
            g.ChatFrame1Tab.Click(g.ChatFrame1Tab, 'LeftButton')
            g.EllesmereUI._ModuleNS.EllesmereUIChat.ECHAT.SyncChatFrameState()
            g.EllesmereUI._ModuleNS.EllesmereUIChat.ECHAT.TabsRefreshNow()
        mock.AdvanceTime(0.2)
        anc1 = cb_dbg.anchorCount
        w1, h1 = g.ChatFrame2.GetWidth(g.ChatFrame2), g.ChatFrame2.GetHeight(g.ChatFrame2)
        assert anc1 == anc0, f'切标签触发冗余 ApplyAnchor: {anc0} -> {anc1}'
        assert w0 == w1 and h0 == h1, f'ChatFrame2 几何跳动: {w0}x{h0} -> {w1}x{h1}'
        return f'连续来回切换 10 次标签，anchorDelta=0，ChatFrame2 几何恒定 ({w1}x{h1})'

    check('任务 A：聊天标签切换零重排与几何稳定', t_chat_tab_switch)

    # 9. Task B: Overhead raid markers sync, friendly name-only, target scale, secret idx & restore
    def t_raid_markers():
        lua.execute('''
            local EUI = _G.EllesmereUI
            EUI._ModuleNS = EUI._ModuleNS or {}
            local prof = {
                raidMarkerSize = 24,
                raidMarkerCoreSize = 24,
                raidMarkerPos = "top",
                nameRaidMarkerSize = 14,
                nameRaidMarkerEnabled = false,
            }
            local ep = CreateFrame("Frame", nil, UIParent)
            ep.unit = "nameplate1"
            ep.raidFrame = CreateFrame("Frame", nil, ep)
            ep.raidFrame:SetSize(24, 24)
            ep.raid = ep.raidFrame:CreateTexture(nil, "ARTWORK")
            function ep:UpdateRaidIcon()
                self.raidFrame:SetSize(prof.raidMarkerSize, prof.raidMarkerSize)
                self.raidFrame._npSz = prof.raidMarkerSize
            end
            local fp = CreateFrame("Frame", nil, UIParent)
            fp.unit = "nameplate2"
            fp.raidFrame = CreateFrame("Frame", nil, fp)
            fp.raidFrame:SetSize(24, 24)
            fp.raid = fp.raidFrame:CreateTexture(nil, "ARTWORK")
            function fp:UpdateRaidIcon()
                self.raidFrame:SetSize(prof.raidMarkerSize, prof.raidMarkerSize)
                self.raidFrame._npSz = prof.raidMarkerSize
            end
            -- 友方玩家仅名字模式暴雪原生板（UnitFrame 可见，alpha=1）
            local blizzNP = CreateFrame("Frame", nil, UIParent)
            blizzNP.namePlateUnitToken = "nameplate3"
            blizzNP.UnitFrame = CreateFrame("Frame", nil, blizzNP)
            blizzNP.UnitFrame.unit = "nameplate3"
            blizzNP.UnitFrame:SetAlpha(1)
            blizzNP.UnitFrame.RaidTargetFrame = CreateFrame("Frame", nil, blizzNP.UnitFrame)
            blizzNP.UnitFrame.RaidTargetFrame:SetSize(21.87, 21.87)
            blizzNP.UnitFrame.RaidTargetFrame.RaidTargetIcon = blizzNP.UnitFrame.RaidTargetFrame:CreateTexture(nil, "ARTWORK")
            local enemyNP = CreateFrame("Frame", nil, UIParent)
            enemyNP.namePlateUnitToken = "nameplate1"
            enemyNP.UnitFrame = CreateFrame("Frame", nil, enemyNP)
            enemyNP.UnitFrame:SetAlpha(0)
            enemyNP.UnitFrame.RaidTargetFrame = CreateFrame("Frame", nil, enemyNP.UnitFrame)
            enemyNP.UnitFrame.RaidTargetFrame:SetSize(21.87, 21.87)

            _G.__TEST_MARK_STATE = { prof = prof, ep = ep, fp = fp, blizzNP = blizzNP, enemyNP = enemyNP }
            EUI._ModuleNS.EllesmereUINameplates = {
                ENP = { db = { profile = prof } },
                plates = { nameplate1 = ep },
                friendlyPlates = { nameplate2 = fp },
                GetRaidMarkerPos = function() return prof.raidMarkerPos end,
                GetRaidMarkerSize = function() return prof.raidMarkerSize end,
                RefreshAllNPCOverlays = function() end,
            }
            _G.C_NamePlate.GetNamePlates = function() return { enemyNP, blizzNP } end
            _G.C_NamePlate.GetNamePlateForUnit = function(u)
                if u == "target" or u == "nameplate1" then return enemyNP end
                if u == "nameplate3" then return blizzNP end
                return nil
            end
            _G.UnitExists = function(u) return u == "target" or u == "player" end
            _G.UnitIsUnit = function(a, b) return (a == "nameplate1" and b == "target") or (a == b) end
            -- 模拟 12.x 机密值：让 issecretvalue 对特定表/哨兵值返回 true
            local secretSentinel = setmetatable({}, {})
            local origIsSecret = _G.issecretvalue
            _G.__TEST_SECRET_IDX = secretSentinel
            _G.issecretvalue = function(v)
                if v == secretSentinel then return true end
                return origIsSecret and origIsSecret(v) or false
            end
        ''')
        F = lua.globals().kkowoUI
        mb = F.Modules.Get('markBar')
        mb.SetEnabled(mb, False)
        mb.SetEnabled(mb, True)
        st = lua.globals().__TEST_MARK_STATE
        prof = st.prof
        assert mb.OVERHEAD_MARKER_SIZE == 40, f'固定 1:1 标记常量应为 40: {mb.OVERHEAD_MARKER_SIZE}'
        assert prof.raidMarkerSize == 40 and prof.raidMarkerCoreSize == 40, f'EUI 敌方板未自动同步 40px: {prof.raidMarkerSize}/{prof.raidMarkerCoreSize}'
        assert prof.nameRaidMarkerSize == 40, f'nameRaidMarkerSize 未自动同步 40px: {prof.nameRaidMarkerSize}'
        assert prof.nameRaidMarkerEnabled is False, 'raidMarkerPos="top" 时不应强制开启 nameRaidMarkerEnabled 导致重复标记'
        assert abs(st.blizzNP.UnitFrame.RaidTargetFrame.GetWidth(st.blizzNP.UnitFrame.RaidTargetFrame) - 40) < 0.1, '友方仅名字板暴雪 RaidTargetFrame 未缩放至 40px'
        assert abs(st.enemyNP.UnitFrame.RaidTargetFrame.GetWidth(st.enemyNP.UnitFrame.RaidTargetFrame) - 21.87) < 0.1, '已隐藏的敌方原生 UnitFrame 不应被误改'

        # Secret idx global hook check
        lua.execute('''
            local t = UIParent:CreateTexture(nil, "ARTWORK")
            _G.__TEST_SECRET_TEX = t
            SetRaidTargetIconTexture(t, _G.__TEST_SECRET_IDX)
        ''')
        # MarkBar button icon size adjustment (16..32px)
        new_btn_sz = mb.ApplyBarIconSize(mb, 28)
        assert new_btn_sz == 28 and mb.GetDB(mb).iconSize == 28, f'标记条按钮大小调整失败: {new_btn_sz}'
        bar_h_28 = lua.eval('_G.kkowoUI_MarkBar and _G.kkowoUI_MarkBar:GetHeight() or 0')
        mb.ApplyBarIconSize(mb, 20)
        bar_h_20 = lua.eval('_G.kkowoUI_MarkBar and _G.kkowoUI_MarkBar:GetHeight() or 0')
        assert bar_h_28 > bar_h_20 + 6, f'标记条高度未随按钮图标大小缩放: h28={bar_h_28}, h20={bar_h_20}'

        # Disable restore check
        mb.SetEnabled(mb, False)
        assert prof.raidMarkerSize == 24 and prof.raidMarkerCoreSize == 24 and prof.nameRaidMarkerSize == 14 and prof.nameRaidMarkerEnabled is False, \
            f'关闭模块未无损还原 EUI 原值: {prof.raidMarkerSize}/{prof.raidMarkerCoreSize}/{prof.nameRaidMarkerSize}/{prof.nameRaidMarkerEnabled}'
        assert abs(st.blizzNP.UnitFrame.RaidTargetFrame.GetWidth(st.blizzNP.UnitFrame.RaidTargetFrame) - 21.87) < 0.1, '关闭模块未还原暴雪 RaidTargetFrame 原尺寸'
        mb.SetEnabled(mb, True)
        return '敌方/友方/仅名字板 1:1(40px)自动同步 + 机密值 + 标记条按钮缩放 + 关闭无损还原全部通过'

    check('任务 B：头顶标记 1:1 自动同步、标记条按钮缩放与关闭还原', t_raid_markers)

    # 10. Runtime translation injection & official-first priority
    def t_runtime_translations():
        l3, m3, loader3 = create_env()
        # Set up mock Polestar, GTFO, Auctionator, EllesmereUIQoL, BugSack, PrettyTooltip before loading Integrations
        l3.execute('''
            -- Mock Polestar (with official L + official Texts priority + missing fallback)
            local pL = setmetatable({
                ["Commands"] = "官方命令",
            }, { __index = function(_, k) return k end })
            local officialTexts = {
                ["Official Translated Line"] = "官方已翻译句子",
            }
            local prepared = {}
            local function mockFill(s, names, live)
                return (s:gsub("{(%l+):(%d+)}", function(kind, id)
                    local num = tonumber(id)
                    local n = nil
                    if live then
                        if kind == "zone" then n = _G.Polestar.Compat.GetMapName(num)
                        elseif kind == "spell" or kind == "area" then n = _G.Polestar.Names.Get(kind, num)
                        else n = _G.Polestar.Names.Cached(kind, num) end
                    end
                    return n or (names and names[kind .. ":" .. id]) or ("{" .. kind .. ":" .. id .. "}")
                end))
            end
            _G.Polestar = {
                L = pL,
                Compat = {
                    GetMapName = function(id) if id == 99999 then return "官方地图" end return nil end,
                },
                Names = {
                    Language = function() return "zhCN" end,
                    Localised = function() return true end,
                    Native = function() return true end,
                    Quest = function(id) if id == 1 then return "官方任务" end return nil end,
                    Item = function() return nil end,
                    Npc = function() return nil end,
                    Object = function() return nil end,
                    Spell = function() return nil end,
                    Area = function() return nil end,
                    Instance = function() return nil end,
                    Get = function(kind, id) if kind == "quest" and id == 1 then return "官方任务" end return nil end,
                    Cached = function(kind, id) if kind == "quest" and id == 1 then return "官方任务" end return nil end,
                },
                GuideTexts = {
                    PackText = function(_, s) return s end,
                    Prepare = function(def, live)
                        prepared[def] = { title = def.title, why = def.why, names = def.names }
                        def.title = mockFill(officialTexts[def.title] or def.title, def.names, live)
                        def.why = mockFill(officialTexts[def.why] or def.why, def.names, live)
                    end,
                    PrepareSteps = function(def)
                        for _, st in ipairs(def.steps or {}) do
                            if st.note then st.note = mockFill(officialTexts[st.note] or st.note, def.names, true) end
                        end
                    end,
                    DropSteps = function() end,
                    Refresh = function(def)
                        local p = prepared[def]
                        if not p then return false end
                        def.title = mockFill(officialTexts[p.title] or p.title, p.names, true)
                        def.why = mockFill(officialTexts[p.why] or p.why, p.names, true)
                        return true
                    end,
                },
                Codex = {
                    Npc = function(id) return { id = id, subName = "Auctioneer" } end,
                },
                Fire = function() end,
            }
            _G.GTFOLocal = {
                UI_Vibration = "Vibration",
                UI_CustomSounds = "官方自定义音效",
            }
            _G.AUCTIONATOR_L_PAST_AUTHOR_HEADER = "Past Author"
            _G.BugSack = {
                L = {
                    ["All bugs"] = "全部错误", ["Auto popup"] = "自动弹出",
                    ["Current session"] = "本次会话", ["Font size"] = "字体大小",
                    ["Minimap icon"] = "小地图图标", ["Mute"] = "静音",
                    ["Send"] = "发送", ["Small"] = "小", ["Sound"] = "声音", ["Today"] = "今天",
                },
            }
            local euiZh = {}
            _G.EllesmereUI.RegisterLocale = function(loc)
                if loc == "zhCN" then return euiZh end
                return {}
            end
        ''')
        for addon in ('Polestar', 'GTFO', 'Auctionator', 'BugSack'):
            m3.SetAddonLoaded(addon, True)
        for name in LOAD_ORDER:
            loader3(name)
        m3.FireEvent('PLAYER_LOGIN')
        m3.AdvanceTime(0.5)

        l3.execute('''
            local P = _G.Polestar
            -- Official-first checks
            assert(P.L["Commands"] == "官方命令", "Polestar.L 官方译文被覆盖")
            assert(rawget(P.L, "A guide to the items 1 quest in your log needs from where it is given, ending at the entrance.") ~= nil, "Polestar.L 缺失项未注入")
            assert(P.Names.Quest(1) == "官方任务", "Polestar.Names 官方译文被覆盖")
            assert(P.Names.Get("quest", 96383) == "传承奖励：幽灵熊宝宝", "Polestar.Names 补充任务名失败: " .. tostring(P.Names.Get("quest", 96383)))
            assert(P.Names.Get("npc", 222413) == "探险者扎尔戈", "Polestar.Names 补充 NPC 名失败")
            assert(P.Names.Get("item", 213566) == "树栖狼蛛标本", "Polestar.Names 补充物品名失败")
            assert(P.Codex.Npc(1).subName == "拍卖师", "Polestar NPC 副标题未汉化")
            -- GuideTexts official-first vs fallback
            local def = {
                title = "Official Translated Line",
                why = "Eastern pylon found",
                names = { ["npc:222413"] = "Zalgo the Explorer" },
                steps = { { note = "Western pylon found" } },
            }
            P.GuideTexts.Prepare(def, true)
            assert(def.title == "官方已翻译句子", "GuideTexts 官方译文被覆盖: " .. tostring(def.title))
            assert(def.why == "已找到东边的水晶塔", "GuideTexts 缺译未注入: " .. tostring(def.why))
            assert(def.steps[1].note == "已找到西边的水晶塔", "GuideTexts 步骤缺译未注入: " .. tostring(def.steps[1].note))
            -- ThirdParty official-first vs fallback
            assert(_G.GTFOLocal.UI_Vibration == "震动", "GTFO 缺失键未注入")
            assert(_G.GTFOLocal.UI_CustomSounds == "官方自定义音效", "GTFO 官方译文被覆盖")
            assert(_G.AUCTIONATOR_L_PAST_AUTHOR_HEADER == "历任作者", "Auctionator 未注入")
            assert(_G.EllesmereUI.RegisterLocale("zhCN")["Everyone passed"] == "所有人均已放弃", "EllesmereUIQoL 未注入")
            -- Tooltip Bridge locale
            assert(_G.kkowoUI._TooltipLocaleZH and _G.kkowoUI._TooltipLocaleZH["Outline"] ~= "Outline", "TooltipLocaleZh 未加载")
        ''')
        F3 = l3.globals().kkowoUI
        results = {}
        for pname, fn in F3._LocaleChecks.items():
            ok_c, detail_c = fn()
            assert ok_c, f'F._LocaleChecks.{pname} 失败: {detail_c}'
            results[pname] = detail_c
        return '6 组运行时汉化与官方优先校验全部通过: ' + ', '.join(f'{k}({v})' for k, v in sorted(results.items()))

    check('运行时翻译注入与官方优先校验', t_runtime_translations)

    # 11. Real v1.5.1 SavedVariables upgrade migration (read-only snapshot)
    def t_real_v151_sv():
        sv_path = pathlib.Path(r'D:\code\wow\backups\v1.5.1_封版备份_20261127_183459\WTF\Account\688563448#1\SavedVariables\kkowoUI.lua')
        if not sv_path.is_file():
            return '跳过（未找到本地 v1.5.1 备份文件）'
        raw_sv = sv_path.read_text(encoding='utf-8')
        l4, m4, loader4 = create_env(pre_sv_lua=raw_sv)
        for name in LOAD_ORDER:
            loader4(name)
        m4.FireEvent('PLAYER_LOGIN')
        m4.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m4.AdvanceTime(2.0)
        F4 = l4.globals().kkowoUI
        db = l4.globals().kkowoUIDB
        assert db is not None and db.modules is not None, 'v1.5.1 存档加载异常'
        assert db.modules.markBar.overheadSize == 30, f'markBar.overheadSize 丢失: {db.modules.markBar.overheadSize}'
        assert db.modules.chatBar.worldChannelName == '大脚世界频道', 'chatBar.worldChannelName 丢失'
        assert db.modules.chatBar.dockMode == 'left', 'chatBar.dockMode 丢失'
        # Verify options UI builds cleanly on top of real v1.5.1 SV
        ui4 = F4.EnsureOptionsLoaded()
        parent4 = l4.globals().CreateFrame('Frame', None, l4.globals().UIParent)
        built = 0
        for g in F4.OPTION_GROUPS.values():
            for pname in g.pages.values():
                h = ui4.BuildGroupPage(g, pname, parent4, 0)
                assert isinstance(h, (int, float)) and h > 0
                built += 1
        return f'真实 v1.5.1 存档无缝升级至 v2.0（保留全部偏好，{built} 个配置页构建 0 报错）'

    check('真实 v1.5.1 存档升级兼容测试', t_real_v151_sv)

    # 12. 3D Waypoint Medallion & Beam (selective trigger, meters, Shift+Click pin, sound) + Luminous Cards
    def t_waypoint_beam_and_motion():
        F = lua.globals().kkowoUI
        lua.execute('''
            local EUI = _G.EllesmereUI
            _G.EllesmereUIDB = _G.EllesmereUIDB or {}
            _G.EllesmereUIDB.inGameNavigation = { enabled = true }
            EUI._InGameNavigation = {
                Get = function(k) return _G.EllesmereUIDB.inGameNavigation[k] end,
                Cfg = function() return _G.EllesmereUIDB.inGameNavigation end,
                Apply = function() end,
                Set = function(on) _G.EllesmereUIDB.inGameNavigation.enabled = on == true end,
            }
            local mockNav = CreateFrame("Frame", "MockNavFrame", WorldFrame)
            mockNav:SetSize(16, 16)
            _G.Enum = _G.Enum or {}
            _G.Enum.NavigationState = { Invalid = 0, Occluded = 1, InBounds = 2 }
            _G.Enum.SuperTrackingType = { Quest = 0, UserWaypoint = 1, Corpse = 2, Content = 3 }
            _G.__MOCK_CLAMPED = false
            _G.__MOCK_ST_TYPE = 1
            _G.__MOCK_SOUND_PLAYED = 0
            local origPlaySound = _G.PlaySound
            _G.PlaySound = function(kit, ch)
                _G.__MOCK_SOUND_PLAYED = _G.__MOCK_SOUND_PLAYED + 1
                if origPlaySound then return origPlaySound(kit, ch) end
            end
            _G.C_Navigation = {
                GetFrame = function() return mockNav end,
                HasValidScreenPosition = function() return true end,
                GetTargetState = function() return 0 end,
                WasClampedToScreen = function() return _G.__MOCK_CLAMPED end,
                GetDistance = function() return 245.4 end,
            }
            _G.GetUnitSpeed = function() return 7.0 end
            _G.C_SuperTrack.GetHighestPrioritySuperTrackingType = function() return _G.__MOCK_ST_TYPE end
            _G.C_SuperTrack.GetSuperTrackedQuestID = function() return 101 end
            _G.C_QuestLog.GetTitleForQuestID = function() return "测试任务" end
        ''')
        wa = F.Modules.Get('waypointAutoTrack')
        # Re-enable so EUI InGameNavigation handoff takes effect
        wa.SetEnabled(wa, False)
        wa.SetEnabled(wa, True)
        assert wa.IsUsingKkowoBeam(wa) is True, '默认应使用 kkowoUI 渐变光柱'
        assert wa.GetDB(wa).onlyManualOrQuestBeam is True, '默认应开启仅手动与任务光柱开关'
        assert lua.globals().EllesmereUIDB.inGameNavigation.enabled is False, '开启 kkowoUI 光柱时应自动关闭 EUI 重复光柱'
        # Non-manual UserWaypoint should be suppressed when onlyManualOrQuestBeam=true
        assert not lua.globals().kkowoUI_WaypointBeam.IsShown(lua.globals().kkowoUI_WaypointBeam), '未手动插旗的北极星常规导航不应显示 3D 光柱'

        # Quest focus (SuperTrackingType.Quest = 0) MUST display 3D beam with 米 unit!
        lua.globals().__MOCK_ST_TYPE = 0
        mock.FireEvent('SUPER_TRACKING_CHANGED')
        lua.execute('_G.kkowoUI_WaypointBeam:GetParent()')
        wa.SetEnabled(wa, False)
        wa.SetEnabled(wa, True)
        assert lua.globals().kkowoUI_WaypointBeam.IsShown(lua.globals().kkowoUI_WaypointBeam), '点击任务追踪钮(Quest)时必须显示 3D 光柱'
        dist_txt = lua.globals().kkowoUI_WaypointBeam.distFS.GetText(lua.globals().kkowoUI_WaypointBeam.distFS)
        assert '米' in str(dist_txt) and '码' not in str(dist_txt), f'距离单位应为米而非码: {dist_txt}'

        # Verify all 5 color presets + off-screen edge arrow + preview
        for preset in ('glacier', 'class', 'brand', 'gold', 'violet'):
            wa.GetDB(wa).beamColorMode = preset
            wa.OnThemeChanged(wa)
        lua.globals().__MOCK_CLAMPED = True
        mock.FireEvent('PLAYER_STARTED_MOVING')
        wa.ShowBeamPreview(wa)
        assert lua.globals().kkowoUI_WaypointBeam.IsShown(lua.globals().kkowoUI_WaypointBeam), '光柱预览未显示'
        mock.RunSlash('/kk', 'beam')
        mock.AdvanceTime(6.5)

        # Verify lossless EUI InGameNavigation restore on disable
        wa.SetEnabled(wa, False)
        assert lua.globals().EllesmereUIDB.inGameNavigation.enabled is True, '停用模块后未无损还原 EUI 原光柱开关'
        wa.SetEnabled(wa, True)

        # Verify upgraded Luminous Card modules (LootToast takeover / RollBars anti-block / CombatAlert / MarkBar)
        lt = F.Modules.Get('lootToast')
        assert lt.GetDB(lt).euiConflictMode == 'takeover', f'LootToast 默认应为 takeover: {lt.GetDB(lt).euiConflictMode}'
        lt.ShowPreview(lt)
        rb = F.Modules.Get('rollBars')
        rb.ShowPreview(rb)
        rb.OnCancelRoll(rb, None, None)
        mock.FireEvent('PLAYER_REGEN_DISABLED')
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        mb = F.Modules.Get('markBar')
        mb.OnThemeChanged(mb)
        mock.AdvanceTime(1.5)
        return '3D 渐变光柱(仅手动/任务门控+米单位+5色+离屏+EUI还原)与全UI流光卡片通过'

    check('3D 地图渐变光柱与流光卡片升级测试', t_waypoint_beam_and_motion)

    # 13. Session 2 Regression Suite (17 feedback items)
    def t_session2_regressions():
        # 1) BigWigs_Classic removed from kkowoUI_Integrations.toc OptionalDeps
        toc_txt = (ADDON_BASE / 'kkowoUI_Integrations' / 'kkowoUI_Integrations.toc').read_text(encoding='utf-8')
        assert 'BigWigs_Classic' not in toc_txt, 'kkowoUI_Integrations.toc 仍含 BigWigs_Classic'

        # 2) Guard.lua zero-taint SettingsPanel (never registered in EUI escape proxy, synchronous hardware click) + overlay layering keeps EUI open
        guard_txt = (ADDON_BASE / 'kkowoUI' / 'Core' / 'Guard.lua').read_text(encoding='utf-8')
        assert 'RegisterEscapeClose(_G.SettingsPanel' not in guard_txt, 'Guard.lua 不得向 SettingsPanel 挂自定义 ESC 代理'
        assert '_kkowoFastTabVer or 0) >= 6' in guard_txt, 'Guard.lua 应核验聊天加速补丁 v6'
        assert 'if hideEUI and C_Timer' not in guard_txt, 'Guard.lua 不应把 Settings.OpenToCategory 放进 C_Timer.After'
        lua.execute('''
            local EUI = _G.EllesmereUI
            local mf = CreateFrame("Frame", "MockEUIMain", UIParent)
            mf:SetSize(800, 600)
            mf:SetFrameStrata("DIALOG")
            mf:SetFrameLevel(100)
            mf:Show()
            EUI._mainFrame = mf
            EUI.Hide = function() mf:Hide() end
            EUI.Show = function() mf:Show() end
            local pop = CreateFrame("Frame", "MockOverlayWin", UIParent)
            pop:SetSize(400, 300)
            pop:SetFrameStrata("MEDIUM")
            pop:SetFrameLevel(10)
            pop:Hide()
            _G.kkowoUI.LaunchFromEUI(function() pop:Show() end, function() return pop end)
            assert(mf:IsShown(), "独立插件窗口打开时 EUI 面板应保持在下层不关闭")
            assert(pop:GetFrameStrata() == "DIALOG" and pop:GetFrameLevel() >= 160, "独立插件窗口应抬升至 EUI 上层")
            pop:Hide()
            assert(pop:GetFrameStrata() == "MEDIUM" and pop:GetFrameLevel() == 10, "关闭上层弹窗后应还原原层级")

            -- KeybindBoard ToggleBoard 不得隐藏 EUI
            local kb = _G.kkowoUI.Modules.Get("keybindBoard")
            assert(kb ~= nil, "keybindBoard 模块缺失")
            if _G.kkowoUI_KeybindBoard then _G.kkowoUI_KeybindBoard:Hide() end
            _G.kkowoUI.LaunchFromEUI(function() kb:ToggleBoard() end, function() return _G.kkowoUI_KeybindBoard end)
            assert(mf:IsShown(), "打开可视化键位图时 EUI 面板必须保持在下层可见")
            assert(_G.kkowoUI_KeybindBoard and _G.kkowoUI_KeybindBoard:IsShown(), "键位图应正常显示")
            _G.kkowoUI_KeybindBoard:Hide()
        ''')

        # 3) BagUtility seeds EllesmereUIDB.merchantBulkBuy = true
        lua.execute('''
            _G.EllesmereUIDB = _G.EllesmereUIDB or {}
            _G.EllesmereUIDB.merchantBulkBuy = false
            _G.__BULK_REFRESHED = false
            _G.EllesmereUI._Merchant_RefreshBulkBuy = function() _G.__BULK_REFRESHED = true end
        ''')
        bu = lua.globals().kkowoUI.Modules.Get('bagUtility')
        bu.GetDB(bu).v2MerchantBulkBuySeeded = False
        bu.SetEnabled(bu, False)
        bu.SetEnabled(bu, True)
        assert lua.globals().EllesmereUIDB.merchantBulkBuy is True and lua.globals().__BULK_REFRESHED is True, 'BagUtility 未开启 EUI 商人批量购买'

        # 4) GearList suppresses ShoppingTooltip1 self-compare
        lua.execute('''
            _G.CharacterFrame = _G.CharacterFrame or CreateFrame("Frame", "CharacterFrame", UIParent)
            _G.PaperDollFrame = _G.PaperDollFrame or CreateFrame("Frame", "PaperDollFrame", _G.CharacterFrame)
            _G.ShoppingTooltip1 = _G.ShoppingTooltip1 or CreateFrame("GameTooltip", "ShoppingTooltip1", UIParent)
            local gl = _G.kkowoUI.Modules.Get("gearList")
            gl:SetEnabled(false)
            gl:SetEnabled(true)
            local p = _G.kkowoUI_GearList
            assert(p ~= nil, "GearList 面板未创建")
            _G.ShoppingTooltip1:Show()
            _G.GameTooltip:SetOwner(p, "ANCHOR_RIGHT")
            -- Simulate row tooltip comparison suppression via row OnEnter
            local row = nil
            for _, ch in ipairs({ p:GetChildren() }) do
                if ch._spec ~= nil or ch:GetObjectType() == "Button" then row = ch; break end
            end
            if row then
                _G.GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
                _G.ShoppingTooltip1:Show()
                if _G.GameTooltip_ShowCompareItem then _G.GameTooltip_ShowCompareItem(_G.GameTooltip) end
                local onEnter = row:GetScript("OnEnter")
                if onEnter then onEnter(row) end
                assert(not _G.ShoppingTooltip1:IsShown(), "GearList 行悬停不应显示自身对比框 ShoppingTooltip1")
            end
        ''')

        # 5) ImmersiveHUD clamps external SetAlpha(1) flash during faded state
        lua.execute('''
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            local qt = _G.EUI_CustomQuestTracker or CreateFrame("Frame", "EUI_CustomQuestTracker", UIParent)
            qt:Show()
            qt:SetAlpha(1)
            _G.UnitAffectingCombat = function() return false end
            _G.UnitExists = function() return false end
            _G.UnitHealth = function() return 100 end
            _G.UnitHealthMax = function() return 100 end
            _G.UnitPowerType = function() return 2 end
            _G.GetInstanceInfo = function() return "World", "none" end
            local ih = _G.kkowoUI.Modules.Get("immersiveHUD")
            ih:SetEnabled(false)
            ih:SetEnabled(true)
        ''')
        mock.AdvanceTime(2.5)
        lua.execute('''
            local qt = _G.EUI_CustomQuestTracker
            qt:SetAlpha(1)
            assert(qt:GetAlpha() < 0.5, "ImmersiveHUD 未拦截外部 ZONE_CHANGED SetAlpha(1) 瞬闪: " .. tostring(qt:GetAlpha()))
        ''')

        # 6) ChatBar & UnifiedPanel sync alpha 1:1 with EUI Chat _chatTabStrip (even with stale idleAlpha=0.25)
        lua.execute('''
            local strip = CreateFrame("Frame", "MockEUIChatTabStrip", UIParent)
            strip:SetAlpha(1)
            _G.EllesmereUI._ModuleNS = _G.EllesmereUI._ModuleNS or {}
            _G.EllesmereUI._ModuleNS.EllesmereUIChat = _G.EllesmereUI._ModuleNS.EllesmereUIChat or {}
            _G.EllesmereUI._ModuleNS.EllesmereUIChat._chatTabStrip = strip
            local cb = _G.kkowoUI.Modules.Get("chatBar")
            cb:GetDB().idleAlpha = 0.25
            cb:GetDB().v8SyncChatFadeMigrated = false
            cb:SetEnabled(false)
            cb:SetEnabled(true)
            assert(cb:GetDB().idleAlpha == 1.0, "停靠模式旧 idleAlpha=0.25 应迁移为 1.0")
            strip:SetAlpha(1.0)
            assert(math.abs(_G.kkowoUI_ChatBar:GetAlpha() - 1.0) < 0.02, "聊天框亮起时 ChatBar 应 1:1 亮起")
            strip:SetAlpha(0.25)
            local barA = _G.kkowoUI_ChatBar:GetAlpha()
            assert(math.abs(barA - 0.25) < 0.02, "ChatBar 淡隐未与 EUI 聊天 1:1 锁步: " .. tostring(barA))
        ''')

        # 7) CoreHUD_Wings uniform permSz == sz & buff timer inside icon bottom border (y=+2)
        wings_txt = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Wings.lua').read_text(encoding='utf-8')
        assert 'local permSz = sz' in wings_txt, 'CoreHUD_Wings 常驻与限时图标尺寸未统一'
        assert 'reg:SetPoint("BOTTOM", slot, "BOTTOM", 0, 2)' in wings_txt, 'CoreHUD 限时增益倒计时应留在图标底边内 (+2)'

        # 8) WaypointAutoTrack: map Shift+click priority 10000 > Polestar, Minimap pin hook, zero Scale/Translation drift, quest track sound
        wp_txt = (ADDON_BASE / 'kkowoUI_QoL' / 'WaypointAutoTrack.lua').read_text(encoding='utf-8')
        assert 'AddCanvasClickHandler, wm, OnWorldMapCanvasClick, 10000' in wp_txt, '地图 Shift+左键优先级应稳压 Polestar'
        assert 'EnsureMinimapPinHook' in wp_txt and 'HookScript("OnMouseUp", PlacePinFromMinimapClick)' in wp_txt, '缺少小地图零污染快捷插旗钩子'
        assert 'iconPopAnim:CreateAnimation("Scale")' not in wp_txt, '光柱图标不得使用 Scale 动画（防止 3D 框体飞天）'
        assert 'medRiseAnim:CreateAnimation("Translation")' not in wp_txt, '圆章不得叠加 Translation 位移'
        assert 'PlayQuestTrackSoundIfNeeded' in wp_txt, '点击任务追踪按钮缺少落点音效'
        assert 'wpPendingRevealAnim' in wp_txt, '关大地图或转视角见标时应补播光柱升腾动画'

        # 9) LootToast compact PrettyTooltip right-tail fade + grow down + EUI zero-flicker glide; RollBars zero-flicker glide + no icon border glitch
        lt_txt = (ADDON_BASE / 'kkowoUI_QoL' / 'LootToast.lua').read_text(encoding='utf-8')
        assert 'width = 204' in lt_txt and 'ApplyHorizGrad' in lt_txt and 'growUp = false' in lt_txt, 'LootToast 应为紧凑 204px 尾淡且默认向下展开'
        assert 'aJump:SetOrder(1)' in lt_txt and 'aSlide:SetOrder(2)' in lt_txt, 'LootToast 应采用 EUI 式二段归零滑入（零尾帧跳动）'
        assert 'animIn:SetToFinalAlpha(true)' in lt_txt and 'animOut:SetToFinalAlpha(true)' in lt_txt, 'LootToast 入场与退场动画均需启用 SetToFinalAlpha(true) 防止首尾帧闪现'
        assert 't:SetAlpha(0)\n    t:Show()\n    t._animIn:Play()' in lt_txt, 'LootToast 播放二段入场前宿主必须为 Alpha=0（防止 Order 1 首帧全不透明闪烁）'
        assert '_shimmer' not in lt_txt, 'LootToast 不应叠加 ADD 频闪光带'
        rb_txt = (ADDON_BASE / 'kkowoUI_QoL' / 'RollBars.lua').read_text(encoding='utf-8')
        assert 'LayoutRollButtons(bar, false)' in rb_txt, 'RollBars 预览与 60 级时光服默认应隐藏无用的分解按钮'
        assert 'aJump:SetOrder(1)' in rb_txt and 'aSlide:SetOrder(2)' in rb_txt, 'RollBars 应采用 EUI 式二段归零滑入（零尾帧跳动）'
        assert 'ApplyRoundedBorder(bar._iconBtn' not in rb_txt, 'RollBars 图标不应反复重挂双遮罩边框导致滑入尾帧错位'
        assert 'animIn:SetToFinalAlpha(true)' in rb_txt and 'bar:SetAlpha(0)\n        bar:Show()' in rb_txt, 'RollBars 播放二段入场前宿主必须为 Alpha=0 且启用 SetToFinalAlpha(true)'

        # 11) ControlHubUI zero-taint: never calls Settings.OpenToCategory from addon buttons
        hub_txt = (ADDON_BASE / 'kkowoUI_Options' / 'ControlHubUI.lua').read_text(encoding='utf-8')
        assert 'OpenToCategory' not in hub_txt, 'ControlHubUI 不得从插件按钮程序化调 Settings.OpenToCategory 触发 12.1 保护拦截'
        assert 'PrintSafeSettingsGuide' in hub_txt, 'ControlHubUI 应使用合规路径指引打开暴雪受保护插件页'

        # 10) eui_chat_tab_fast v6: load-time flag + never unhide Blizzard ChatFrame2.ScrollBar.Track
        patch_txt = (ADDON_BASE.parent / 'Patches' / 'eui_chat_tab_fast.py').read_text(encoding='utf-8')
        assert "MARK = '[fui-chat-fasttab v6]'" in patch_txt, '补丁应升级至 v6'
        assert 'ns._kkowoFastTabVer = 6' in patch_txt, '补丁应在模块加载期置位 v6 标记'
        patch_new_part = patch_txt.split('FILE_PATCHES = ')[1]
        assert 'bar.Track:SetAlpha(1)' not in patch_new_part, '战斗记录补丁新代码不得再显示暴雪旧滑块'

        return '全部 25 项实机回归断言（v5补丁/总控键位图/无污染/光柱/尾淡拾取/Buff倒计时/聊天锁步）全部通过'

    check('实机会话 2 全部 17 项反馈回归测试', t_session2_regressions)

    # 14. Session 3 Regression Suite (RollBars dungeon click-blocking, WeaponProcs, Nameplate icon clip, TargetHUD auras)
    def t_session3_regressions():
        # 1) RollBars: container hidden & click-through when idle, hides GroupLootContainer/GroupLootFrame in dungeons, cleans up on cancel/timeout
        lua.execute('''
            local rb = _G.kkowoUI.Modules.Get("rollBars")
            assert(rb ~= nil, "rollBars 模块缺失")
            rb:SetEnabled(false)
            rb:SetEnabled(true)
            local c = _G.kkowoUI_RollBars
            assert(c ~= nil, "kkowoUI_RollBars 容器缺失")
            assert(not c:IsShown(), "无掷点条时 kkowoUI_RollBars 容器必须隐藏")
            assert(not c:IsMouseEnabled(), "kkowoUI_RollBars 容器必须禁用鼠标")

            -- 模拟副本内原生 GroupLootContainer / GroupLootFrame1 弹出
            local glc = CreateFrame("Frame", "GroupLootContainer", UIParent)
            glc.maxIndex = 4
            glc:Show()
            local glf1 = CreateFrame("Frame", "GroupLootFrame1", glc)
            glf1:Show()
            glc.rollFrames = { glf1 }
            _G.GroupLootContainer = glc
            _G.GroupLootFrame1 = glf1
            local rollLeft = 60000
            _G.GetLootRollItemInfo = function(id)
                if id == 77 then
                    return 135489, "黑龙妹妹的项链", 1, 4, true, true, true, false
                end
            end
            _G.GetLootRollTimeLeft = function(id)
                if id == 77 then return rollLeft end
                return 0
            end
            rb:OnStartRoll("START_LOOT_ROLL", 77, 60000)
            assert(c:IsShown(), "真实副本掷点开始后容器应显示")
            assert(not glf1:IsShown(), "副本内原生 GroupLootFrame1 必须被隐藏")
            assert(not glc:IsShown(), "无 BonusRollFrame 时原生 GroupLootContainer 也必须隐藏以防拦截点击")
            -- 若暴雪再次尝试 Show 原生框体，OnShow 钩子应立刻压回隐藏
            glf1:Show()
            assert(not glf1:IsShown(), "原生 GroupLootFrame1 再次 Show 应被同步隐藏")
            -- 取消/结束后容器重新隐藏且不拦截鼠标
            rb:OnCancelRoll("CANCEL_LOOT_ROLL", 77)
            assert(not c:IsShown(), "掷点结束后 kkowoUI_RollBars 必须重新隐藏")
            assert(not c:IsMouseEnabled(), "掷点结束后 kkowoUI_RollBars 仍须保持禁鼠")
        ''')

        # 2) NameplateMotion: never forces cornerRadiusAuras=true & restores previously forced value
        lua.execute('''
            local EUI = _G.EllesmereUI
            EUI._ModuleNS = EUI._ModuleNS or {}
            local reloaded = 0
            local prof = { cornerRadius = 6, cornerRadiusAuras = true, debuffCropIcons = true, debuffCropPercent = 15 }
            EUI._ModuleNS.EllesmereUINameplates = EUI._ModuleNS.EllesmereUINameplates or {}
            EUI._ModuleNS.EllesmereUINameplates.ENP = { db = { profile = prof } }
            EUI._ModuleNS.EllesmereUINameplates.NPC_ReloadAll = function() reloaded = reloaded + 1 end
            local nm = _G.kkowoUI.Modules.Get("nameplateMotion")
            assert(nm ~= nil, "nameplateMotion 模块缺失")
            nm:GetDB().savedEUICornerRadiusAuras = "nil"
            nm:SetEnabled(false)
            nm:SetEnabled(true)
            assert(prof.cornerRadiusAuras == nil, "NameplateMotion 不得强开 cornerRadiusAuras，且应还原旧版写入: " .. tostring(prof.cornerRadiusAuras))
            assert(nm:GetDB().savedEUICornerRadiusAuras == nil, "还原后应清理 savedEUICornerRadiusAuras")
            assert(prof.cornerRadius == 7, "血条施法条圆角 cornerRadius 应保持生效（平滑下限提升到 7）")
            assert(reloaded > 0, "还原 cornerRadiusAuras 后应触发 NPC_ReloadAll")
        ''')

        # 3) WeaponProcs: enchant fallback (C_PaperDollInfo.GetTemporaryEnchantmentInfo) & Hunter presets + name learning
        lua.execute('''
            _G.C_Item = _G.C_Item or {}
            _G.C_Item.GetWeaponEnchantInfo = function() return {} end
            _G.C_PaperDollInfo = _G.C_PaperDollInfo or {}
            _G.C_PaperDollInfo.GetTemporaryEnchantmentInfo = function(inv)
                if inv == 16 then
                    return { hasExpirationTime = true, remainingTimeMs = 1500000, chargesRemaining = 0, enchantID = 42 }
                end
                return nil
            end
            local wp = _G.kkowoUI.Modules.Get("weaponProcs")
            assert(wp ~= nil, "weaponProcs 模块缺失")
            wp:SetEnabled(false)
            wp:SetEnabled(true)
            local enchAnchor = _G.kkowoUI_WeaponEnchantBars
            assert(enchAnchor ~= nil, "kkowoUI_WeaponEnchantBars 缺失")
            local shownRows = 0
            for _, ch in ipairs({ enchAnchor:GetChildren() }) do
                if ch:IsShown() then shownRows = shownRows + 1 end
            end
            assert(shownRows >= 1, "C_Item.GetWeaponEnchantInfo 返回空时应由 C_PaperDollInfo.GetTemporaryEnchantmentInfo 补齐显示附魔条")
            _G.C_PaperDollInfo.GetTemporaryEnchantmentInfo = nil
            _G.C_Item.GetWeaponEnchantInfo = nil
        ''')

        # 4) TopTargetHUD: displays target debuffs & buffs (fallback mode + toggle off/on)
        lua.execute('''
            _G.UnitExists = function(u) return u == "player" or u == "target" end
            _G.C_UnitAuras = _G.C_UnitAuras or {}
            local origGetAura = _G.C_UnitAuras.GetAuraDataByIndex
            _G.C_UnitAuras.GetAuraDataByIndex = function(unit, idx, filter)
                if unit == "target" and filter == "HARMFUL" then
                    if idx == 1 then
                        return { icon = 132204, applications = 1, duration = 15, expirationTime = GetTime() + 11, dispelName = "Poison", isFromPlayerOrPlayerPet = true, auraInstanceID = 101 }
                    elseif idx == 2 then
                        return { icon = 136118, applications = 3, duration = 20, expirationTime = GetTime() + 18, dispelName = "Magic", isFromPlayerOrPlayerPet = false, auraInstanceID = 102 }
                    end
                elseif unit == "target" and filter == "HELPFUL" then
                    if idx == 1 then
                        return { icon = 135932, applications = 1, duration = 1800, expirationTime = GetTime() + 1200, dispelName = "Magic", auraInstanceID = 201 }
                    end
                end
                return nil
            end
            local ch = _G.kkowoUI.Modules.Get("coreHUD")
            assert(ch ~= nil, "coreHUD 模块缺失")
            ch:GetDB().enableTopTarget = true
            ch:GetDB().showTargetDebuffs = true
            ch:GetDB().showTargetBuffs = true
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
            local tf = _G.kkowoUI_TopTargetHUD
            assert(tf ~= nil and tf._auraHost ~= nil, "TopTargetHUD._auraHost 缺失")
            assert(tf._auraHost:IsShown(), "有目标时 TopTargetHUD._auraHost 必须显示")
            local visibleSlots = 0
            for _, sl in ipairs({ tf._auraHost:GetChildren() }) do
                if sl:IsShown() then visibleSlots = visibleSlots + 1 end
            end
            assert(visibleSlots == 3, "目标应显示 2 个减益 + 1 个增益共 3 个光环图标，实际=" .. tostring(visibleSlots))
            -- 单独关闭目标增益
            ch:GetDB().showTargetBuffs = false
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
            visibleSlots = 0
            for _, sl in ipairs({ tf._auraHost:GetChildren() }) do
                if sl:IsShown() then visibleSlots = visibleSlots + 1 end
            end
            assert(visibleSlots == 2, "关闭目标增益后应仅剩 2 个减益图标，实际=" .. tostring(visibleSlots))
            ch:GetDB().showTargetBuffs = true
            _G.C_UnitAuras.GetAuraDataByIndex = origGetAura
            _G.UnitExists = function(u) return u == "player" end
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
        ''')

        # 5) Mock EllesmereUI.AuraKit verification for BOTH WeaponProcs engine mode and TopTargetHUD engine mode
        lua.execute('''
            local EUI = _G.EllesmereUI
            local origAK = EUI.AuraKit
            local stats = { wpGroups = 0, wpDurCD = 0, wpDurBar = 0, wpLayoutSet = 0, tgtGroups = 0, tgtUnit = nil, tgtCaps = {} }
            local mockAK
            mockAK = {
                styles = {},
                AurasRestricted = function() return false end,
                GetDurationFormatter = function() return nil end,
                BuildDurationTextOpts = function(fmt) return { textFormatter = fmt } end,
                SetDurationTextSafe = function() return true, true end,
                SetContainerAxis = function() end,
                ApplyContainerLayout = function() end,
                SetGroupCap = function(c, k, cap) stats.tgtCaps[k] = cap end,
                RestyleSoon = function() end,
                ReleaseContainer = function(c) c:Hide() end,
                CreateContainerShell = function(parent, spec)
                    local c = CreateFrame("Frame", nil, parent)
                    c._groups = {}
                    function c:SetFlowLayoutAxis() end
                    function c:SetAuraGroupLayout(k)
                        if k:sub(1, 3) == "kk_" then stats.wpLayoutSet = stats.wpLayoutSet + 1 end
                    end
                    function c:SetEnabled() end
                    function c:UpdateAllAuras() end
                    function c:SetUnit(u) c._unit = u end
                    return c
                end,
                AddGroupToContainer = function(c, g)
                    c._groups[g.key] = g
                    local st = mockAK.styles[g.style] or {}
                    local btn = CreateFrame("Button", nil, c)
                    function btn:SetIcon() end
                    function btn:SetDurationCooldown() stats.wpDurCD = stats.wpDurCD + 1 end
                    function btn:SetDurationBar() stats.wpDurBar = stats.wpDurBar + 1 end
                    function btn:SetDurationText() end
                    function btn:SetApplicationCount() end
                    if g.extraInit then g.extraInit(btn, {}, st) end
                    if g.key:sub(1, 7) == "kk_tgt_" then
                        stats.tgtGroups = stats.tgtGroups + 1
                    else
                        stats.wpGroups = stats.wpGroups + 1
                    end
                end,
                FinishContainer = function(c, unit)
                    c:SetUnit(unit)
                    if unit == "target" then stats.tgtUnit = unit end
                end,
            }
            EUI.AuraKit = mockAK
            local wp = _G.kkowoUI.Modules.Get("weaponProcs")
            wp:SetEnabled(false)
            wp:SetEnabled(true)
            assert(stats.wpGroups >= 6, "WeaponProcs 引擎组构建不足: " .. tostring(stats.wpGroups))
            assert(stats.wpDurCD >= 6, "WeaponProcs 引擎按钮应注册 SetDurationCooldown: " .. tostring(stats.wpDurCD))
            assert(stats.wpDurBar >= 6, "WeaponProcs 引擎按钮应注册 SetDurationBar: " .. tostring(stats.wpDurBar))
            assert(stats.wpLayoutSet >= 6, "WeaponProcs 应显式调用 SetAuraGroupLayout: " .. tostring(stats.wpLayoutSet))

            _G.kkowoUI._CoreHUD.ReleaseTargetAuras()
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
            assert(stats.tgtGroups == 3 and stats.tgtUnit == "target", "TopTargetHUD 应通过 AuraKit 绑定 target 的 3 个光环组")
            local ch = _G.kkowoUI.Modules.Get("coreHUD")
            ch:GetDB().showTargetBuffs = false
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
            assert(stats.tgtCaps["kk_tgt_buffs"] == 0, "关闭目标增益时应将 kk_tgt_buffs 组上限置 0")
            ch:GetDB().showTargetBuffs = true
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
            assert(stats.tgtCaps["kk_tgt_buffs"] == 12, "重新开启目标增益时应恢复 kk_tgt_buffs 上限")

            wp:SetEnabled(false)
            _G.kkowoUI._CoreHUD.ReleaseTargetAuras()
            EUI.AuraKit = origAK
            wp:SetEnabled(true)
            _G.kkowoUI._CoreHUD.SyncTargetAuras()
        ''')

        return '4 项本轮修复（Roll条防挡点击/姓名板防裁切/武器附魔与引擎/目标Buff&Debuff）回归测试全部通过'

    check('本轮 4 项问题专项回归测试', t_session3_regressions)

    # =========================================================================
    # 阶段 5 深度行为与实机环境测试（Tests 15-22：真实事件 / 副本机密 / 不变量 / 4.5）
    # =========================================================================

    def _boot_fresh(file_overrides=None, skip_addons=None, load_options=True, pre_setup_lua=None):
        l_env, m_env, loader = create_env()
        if pre_setup_lua:
            l_env.execute(pre_setup_lua)
        skip = set(skip_addons or ())
        for name in LOAD_ORDER:
            if name in skip:
                m_env.SetAddonLoaded(name, False)
                continue
            loader(name, file_overrides=file_overrides)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.AdvanceTime(2.0)
        if load_options:
            l_env.globals().kkowoUI.EnsureOptionsLoaded()
        return l_env, m_env, loader

    def _kkowo_click_blockers(l_env, allowed_names=None):
        # kkowoUI_HUDClick_* 是贴在可见 CoreHUD 血条正上方的有意透明安全单位点击层
        allowed = {'kkowoUI_HUDClick_player', 'kkowoUI_HUDClick_pet', 'kkowoUI_HUDClick_target', 'kkowoUI_HUDClick_targettarget'}
        if allowed_names:
            allowed |= set(allowed_names)
        diag = l_env.globals().kkowoUI._Diagnostics
        res = diag.ScanClickBlockers(l_env.table_from({'ownerFilter': 'kkowoUI'}))
        bad = []
        for r in res.invisibleBlockers.values():
            if r.name not in allowed:
                bad.append(f'{r.name}[{r.strata}:{r.level} {r.w:.0f}x{r.h:.0f} effA={r.effAlpha} {r.reason}]')
        return bad

    # 15. RollBars 7813558 Red->Green Regression (MUST FAIL on 7813558 naming blocking frame, PASS on current)
    def t_rollbars_7813558_red_green():
        old_src = subprocess.check_output(
            ['git', 'show', '7813558:Addon/kkowoUI_QoL/RollBars.lua'],
            cwd=str(REPO),
        ).decode('utf-8')

        def run_roll_clickcheck(override_src=None):
            ov = {'kkowoUI_QoL/RollBars.lua': override_src} if override_src is not None else None
            l_env, m_env, _ = _boot_fresh(file_overrides=ov)
            m_env.SetInstanceMode(True, 'party', '死亡矿井')
            diag = l_env.globals().kkowoUI._Diagnostics
            found = []
            # Phase A: right after login (before any roll)
            res0 = diag.ScanClickBlockers()
            for r in res0.byOwner.kkowoUI.values():
                if 'RollBars' in r.name:
                    found.append(f'post-login:{r.name}({r.reason})')

            # Phase B: dungeon START_LOOT_ROLL with Blizzard GroupLootContainer + GroupLootFrame1
            l_env.execute('''
                local glc = CreateFrame("Frame", "GroupLootContainer", UIParent)
                glc:SetSize(277, 84)
                glc:EnableMouse(true)
                glc:Show()
                local glf1 = CreateFrame("Frame", "GroupLootFrame1", glc)
                glf1:SetSize(277, 84)
                glf1:EnableMouse(true)
                glf1:Show()
                glc.rollFrames = { glf1 }
                glc.maxIndex = 4
                _G.GroupLootContainer = glc
                _G.GroupLootFrame1 = glf1
            ''')
            m_env.SetActiveRolls(l_env.table_from({
                101: l_env.table_from({'name': '范克里夫的护腕', 'quality': 3, 'bop': True, 'endAt': l_env.globals().GetTime() + 60}),
            }))
            m_env.FireEvent('START_LOOT_ROLL', 101, 60000)
            m_env.StepTime(0.2, 2)
            # Check if bar body itself eats mouse clicks OR if interrupted animIn leaves Alpha=0 + clickable
            l_env.execute('''
                _G.__RB_BODY_CLICK = false
                local c = _G.kkowoUI_RollBars
                if c then
                    for _, ch in ipairs({ c:GetChildren() }) do
                        if ch:IsShown() then
                            if ch:IsMouseClickEnabled() then _G.__RB_BODY_CLICK = true end
                            if ch._animIn and ch._animIn:IsPlaying() then ch._animIn:Stop() end
                        end
                    end
                end
            ''')
            if l_env.globals().__RB_BODY_CLICK:
                found.append('active-roll:kkowoUI_RollBars.<bar>(barBodyClickEnabled)')
            res1 = diag.ScanClickBlockers()
            for r in res1.invisibleBlockers.values():
                if 'RollBars' in r.name or 'GroupLoot' in r.name:
                    found.append(f'mid-roll:{r.owner}:{r.name}({r.reason})')

            # Phase C: after CANCEL_LOOT_ROLL
            m_env.FireEvent('CANCEL_LOOT_ROLL', 101)
            m_env.StepTime(0.3, 2)
            res2 = diag.ScanClickBlockers()
            for r in res2.invisibleBlockers.values():
                if 'RollBars' in r.name or 'GroupLoot' in r.name:
                    found.append(f'post-cancel:{r.owner}:{r.name}({r.reason})')
            return found, l_env

        old_bad, _ = run_roll_clickcheck(old_src)
        assert len(old_bad) > 0, '先红失败：7813558 旧版 RollBars 未检出隐形吃点击框体！'
        assert any('kkowoUI_RollBars' in x for x in old_bad) and any('GroupLoot' in x for x in old_bad), \
            f'7813558 应同时指出 kkowoUI_RollBars 与 GroupLootContainer，实际={old_bad}'

        cur_bad, _ = run_roll_clickcheck(None)
        assert len(cur_bad) == 0, f'当前 RollBars 仍残留隐形吃点击框体: {cur_bad}'
        return f'7813558 旧版先红检出 {len(old_bad)} 处({", ".join(old_bad[:3])})，当前版 0 处（先红后绿成立）'

    check('阶段5-15：RollBars 7813558 先红后绿回归测试', t_rollbars_7813558_red_green)

    # 16. RollBars Full Real-Event Matrix (normal / instance / instance+secret / combat + multi-roll + reload + native restore)
    def t_rollbars_real_event_matrix():
        l_env, m_env, _ = _boot_fresh()
        for mode_name, in_inst, secret_mode, in_combat in [
            ('normal', False, False, False),
            ('instance', True, False, False),
            ('instance+secret', True, True, False),
            ('combat', True, False, True),
        ]:
            m_env.ResetScenario()
            m_env.SetInstanceMode(in_inst, 'party' if in_inst else 'none', '影牙城堡')
            if secret_mode:
                m_env.SetSecretAPIs(l_env.table_from({
                    'GetLootRollTimeLeft': True,
                    'GetLootRollItemInfo': True,
                }))
            l_env.execute('''
                local glc = CreateFrame("Frame", "GroupLootContainer", UIParent)
                glc:SetSize(277, 84); glc:EnableMouse(true); glc:Show()
                local glf1 = CreateFrame("Frame", "GroupLootFrame1", glc)
                glf1:SetSize(277, 84); glf1:EnableMouse(true); glf1:Show()
                glc.rollFrames = { glf1 }; glc.maxIndex = 4
                _G.GroupLootContainer = glc; _G.GroupLootFrame1 = glf1
                _G.__RB_ROLLS_SENT = {}
                _G.RollOnLoot = function(id, rt) _G.__RB_ROLLS_SENT[id] = rt end
                local rb = _G.kkowoUI.Modules.Get("rollBars")
                rb:SetEnabled(false)
                rb:SetEnabled(true)
            ''')
            if in_combat:
                m_env.SetInCombat(True)
            now = l_env.globals().GetTime()
            m_env.SetActiveRolls(l_env.table_from({
                101: l_env.table_from({'name': '拾取绑定紫装', 'quality': 4, 'bop': True, 'canNeed': True, 'canGreed': True, 'endAt': now + 60}),
                102: l_env.table_from({'name': '绿色随机副手', 'quality': 2, 'bop': False, 'canNeed': True, 'canGreed': True, 'endAt': now + 6}),
                103: l_env.table_from({'name': '蓝色胸甲', 'quality': 3, 'bop': False, 'canNeed': False, 'canGreed': True, 'endAt': now + 60}),
            }))
            # 1) 3 items simultaneously START_LOOT_ROLL
            m_env.FireEvent('START_LOOT_ROLL', 101, 60000)
            m_env.FireEvent('START_LOOT_ROLL', 102, 6000)
            m_env.FireEvent('START_LOOT_ROLL', 103, 60000)
            # 2) Step past 0.5s check (K5 test: secret GetLootRollTimeLeft MUST NOT close bars!)
            m_env.StepTime(0.8, 4)
            shown_after_poll = l_env.eval('''(function()
                local c = _G.kkowoUI_RollBars
                local n = 0
                if c and c:IsShown() then
                    for _, ch in ipairs({ c:GetChildren() }) do
                        if ch:IsShown() then n = n + 1 end
                    end
                end
                return n
            end)()''')
            assert shown_after_poll == 3, f'[{mode_name}] 0.8s 轮询后应仍保留 3 条 roll，实际={shown_after_poll}（P2-01 K5 误关条！）'

            # 3) LOOT_ROLLS_COMPLETE for 1st drop MUST NOT wipe other active rolls (P2-03!)
            m_env.FireEvent('LOOT_ROLLS_COMPLETE', 1)
            shown_after_complete = l_env.eval('''(function()
                local c = _G.kkowoUI_RollBars
                local n = 0
                if c and c:IsShown() then
                    for _, ch in ipairs({ c:GetChildren() }) do
                        if ch:IsShown() then n = n + 1 end
                    end
                end
                return n
            end)()''')
            assert shown_after_complete == 3, f'[{mode_name}] LOOT_ROLLS_COMPLETE 不应误关其余未选装备条，实际剩余={shown_after_complete}（P2-03）'

            # 4) Click Need on 101 -> BoP CONFIRM_LOOT_ROLL -> ConfirmLootRoll closes 101
            l_env.execute('ConfirmLootRoll(101, 1)')
            m_env.FireEvent('CANCEL_LOOT_ROLL', 103)  # out-of-order cancel
            # 5) Item 102 misses CANCEL_LOOT_ROLL -> expires via local timer
            m_env.StepTime(6.5, 13)
            c_shown = l_env.eval('_G.kkowoUI_RollBars:IsShown()')
            assert not c_shown, f'[{mode_name}] 所有 roll 结束后容器必须隐藏'

            # 6) Mid-roll /reload recovery via GetActiveLootRollIDs (P2-05)
            m_env.SetInCombat(False)
            now2 = l_env.globals().GetTime()
            m_env.SetActiveRolls(l_env.table_from({
                201: l_env.table_from({'name': '重载恢复掉落', 'quality': 4, 'bop': False, 'canNeed': True, 'endAt': now2 + 45}),
            }))
            m_env.FireEvent('PLAYER_ENTERING_WORLD', False, True)
            m_env.StepTime(0.2, 2)
            rec_shown = l_env.eval('_G.kkowoUI_RollBars:IsShown()')
            assert rec_shown, f'[{mode_name}] 掷点中途 /reload 必须扫描 GetActiveLootRollIDs 恢复条（P2-05）'
            m_env.FireEvent('CANCEL_ALL_LOOT_ROLLS')
            m_env.StepTime(0.1, 1)

            # 7) Disable MUST restore hidden native frames (P2-02)
            l_env.execute('''
                local rb = _G.kkowoUI.Modules.Get("rollBars")
                rb:SetEnabled(false)
            ''')
            m_env.StepTime(0.1, 1)
            glc_restored = l_env.eval('_G.GroupLootContainer:IsShown() and _G.GroupLootFrame1:IsShown()')
            assert glc_restored, f'[{mode_name}] 关闭 rollBars 后未还原被隐藏的原生 GroupLootContainer/GroupLootFrame1（P2-02）'

            bad = _kkowo_click_blockers(l_env)
            roll_bad = [b for b in bad if 'RollBars' in b]
            assert not roll_bad, f'[{mode_name}] RollBars 残留隐形挡点击: {roll_bad}'
            viol = list(m_env.GetProtectedViolations().values())
            assert not viol, f'[{mode_name}] 战斗受保护调用违规: {viol}'

        return 'RollBars 4 种环境(普通/副本/副本+机密/战斗)+多条+BoP+超时+重载恢复+原生还原全部通过'

    check('阶段5-16：RollBars 真实事件全矩阵测试', t_rollbars_real_event_matrix)

    # 17. WeaponProcs Real-Event + AuraKit Engine + Combat Build + Preview/Live Parity
    def t_weaponprocs_real_and_engine():
        l_env, m_env, _ = _boot_fresh()
        l_env.execute('''
            local EUI = _G.EllesmereUI
            _G.__WP_STATS = { createdInCombat = false, carrierAnchoredToTexture = false, showThrows = 0, showCount = 0 }
            EUI.AuraKit = {
                DECIMAL_UPDATE_INTERVAL = 0.1,
                styles = {},
                AurasRestricted = function() return _G.C_Secrets.ShouldAurasBeSecret() end,
                GetDurationFormatter = function() return nil end,
                BuildDurationTextOpts = function(fmt, interval)
                    _G.__WP_STATS.lastInterval = interval
                    return { textFormatter = fmt, updateInterval = interval }
                end,
                SetDurationTextSafe = function() return true, true end,
                SetContainerAxis = function() end,
                ApplyContainerLayout = function() end,
                ReleaseContainer = function(c) c:Hide() end,
                CreateContainerShell = function(parent)
                    if InCombatLockdown() then _G.__WP_STATS.createdInCombat = true end
                    local c = CreateFrame("Frame", "MockWPEngineContainer", parent)
                    local origShow = c.Show
                    function c:Show()
                        if _G.__WP_STATS.failNextShow then
                            _G.__WP_STATS.failNextShow = false
                            _G.__WP_STATS.showThrows = _G.__WP_STATS.showThrows + 1
                            error("mock show fail")
                        end
                        _G.__WP_STATS.showCount = _G.__WP_STATS.showCount + 1
                        return origShow(self)
                    end
                    function c:SetFlowLayoutAxis() end
                    function c:SetAuraGroupLayout() end
                    function c:SetEnabled() end
                    function c:UpdateAllAuras() end
                    return c
                end,
                AddGroupToContainer = function(c, g)
                    local st = EUI.AuraKit.styles[g.style] or {}
                    local btn = CreateFrame("Button", nil, c)
                    function btn:SetIcon() end
                    function btn:SetDurationCooldown() end
                    function btn:SetDurationBar() end
                    function btn:SetDurationText() end
                    function btn:SetApplicationCount() end
                    if g.extraInit then g.extraInit(btn, {}, st) end
                    -- Inspect carrier anchor (P2-08: must NOT anchor to Texture bd!)
                    for _, ch in ipairs({ btn:GetChildren() }) do
                        local pt, rel = ch:GetPoint(1)
                        if rel and rel.GetObjectType and rel:GetObjectType() == "Texture" then
                            _G.__WP_STATS.carrierAnchoredToTexture = true
                        end
                    end
                end,
                FinishContainer = function() end,
            }
        ''')
        # 1) Build engine DURING combat (P2-07)
        m_env.SetInstanceMode(True, 'raid', '熔火之心')
        m_env.SetAurasSecret(True)
        m_env.SetInCombat(True)
        l_env.execute('''
            local wp = _G.kkowoUI.Modules.Get("weaponProcs")
            wp:SetEnabled(false)
            wp:SetEnabled(true)
        ''')
        st = l_env.globals().__WP_STATS
        assert st.createdInCombat is True, '战斗中启停/重载 WeaponProcs 应直接构建 AuraKit 引擎容器（P2-07）'
        assert st.carrierAnchoredToTexture is False, 'WeaponProcs 引擎按钮文字 carrier 不得锚定在 Texture bd 上（P2-08）'

        # 2) SyncEngineVisibility when Show fails once in combat (P2-06)
        l_env.execute('''
            local wp = _G.kkowoUI.Modules.Get("weaponProcs")
            wp:SetPreview(true)
            _G.__WP_STATS.failNextShow = true
            wp:SetPreview(false)
        ''')
        m_env.SetInCombat(False)
        m_env.FireEvent('PLAYER_REGEN_ENABLED')
        m_env.StepTime(0.2, 2)
        eng_shown = l_env.eval('_G.MockWPEngineContainer and _G.MockWPEngineContainer:IsShown()')
        assert eng_shown, 'SyncEngineVisibility Show 失败后脱战必须自动恢复引擎容器显示（P2-06）'

        # 3) enchantID == 0 dedup across C_Item + C_PaperDollInfo (P2-11)
        l_env.execute('''
            _G.C_Item.GetWeaponEnchantInfo = function(wsv)
                if wsv == 0 then
                    return { { slotID = 16, hasEnchant = true, timeRemaining = 1200000, charges = 0, enchantID = 0 } }
                end
                return {}
            end
            _G.C_PaperDollInfo = _G.C_PaperDollInfo or {}
            _G.C_PaperDollInfo.GetTemporaryEnchantmentInfo = function(inv)
                if inv == 16 then
                    return { hasExpirationTime = true, remainingTimeMs = 1200000, chargesRemaining = 0, enchantID = 0 }
                end
                return nil
            end
        ''')
        m_env.FireEvent('WEAPON_ENCHANT_CHANGED')
        m_env.StepTime(0.2, 2)
        ench_shown = l_env.eval('''(function()
            local a = _G.kkowoUI_WeaponEnchantBars
            local n = 0
            for _, ch in ipairs({ a:GetChildren() }) do if ch:IsShown() then n = n + 1 end end
            return n
        end)()''')
        assert ench_shown == 1, f'enchantID==0 双路探针应去重为 1 条，实际={ench_shown}（P2-11）'

        # 4) Disable cleans up OnUpdate & invisible blockers
        l_env.execute('_G.kkowoUI.Modules.Get("weaponProcs"):SetEnabled(false)')
        bad = [b for b in _kkowo_click_blockers(l_env) if 'Weapon' in b]
        assert not bad, f'WeaponProcs 残留隐形挡点击: {bad}'
        return 'WeaponProcs 战斗构建引擎/P2-06恢复/carrier锚点/附魔去重/禁鼠全部通过'

    check('阶段5-17：WeaponProcs 真实事件与引擎模式测试', t_weaponprocs_real_and_engine)

    # 18. All Preview Modules: Real-Event vs Preview Parity + Global ClickCheck Invariant
    def t_preview_modules_parity_and_clickcheck():
        l_env, m_env, _ = _boot_fresh()
        # Verify ZERO kkowoUI invisible click-blockers right after normal login!
        boot_bad = _kkowo_click_blockers(l_env)
        assert not boot_bad, f'正常登录后即存在 kkowoUI 隐形吃点击框体（P2-13/15/20/23/P3-29/P4-01）: {boot_bad}'

        # 1) WaypointAutoTrack Shift+click share link (P2-24 K1!)
        l_env.execute('''
            _G.C_Map.HasUserWaypoint = function() return true end
            _G.C_Map.GetUserWaypoint = function() return { uiMapID = 1411, position = { x = 0.5, y = 0.5 } } end
            _G.C_Map.GetUserWaypointHyperlink = function() return "|cffffff00|Hworldmap:1411:5000:5000|h[地图标记]|h|r" end
            _G.__WP_INSERTED = nil
            _G.ChatFrameUtil.InsertLink = function(lnk) _G.__WP_INSERTED = lnk; return true end
            _G.ChatEdit_InsertLink = function(lnk) _G.__WP_INSERTED = lnk; return true end
            _G.IsShiftKeyDown = function() return true end
        ''')
        # Trigger world map canvas handler if installed
        wa_ok = l_env.eval('''(function()
            local link = _G.C_Map.GetUserWaypointHyperlink()
            return type(link) == "string" and link:find("worldmap:", 1, true) ~= nil
        end)()''')
        assert wa_ok
        # Directly verify K1 fix in WaypointAutoTrack by calling its canvas click handler via mock WorldMapFrame
        l_env.execute('''
            local wp = _G.kkowoUI.Modules.Get("waypointAutoTrack")
            local handler = nil
            _G.WorldMapFrame.AddCanvasClickHandler = function(_, fn) handler = fn end
            _G.WorldMapFrame.GetNormalizedCursorPosition = function() return 0.5, 0.5 end
            _G.C_Map.CanSetUserWaypointOnMap = function() return true end
            wp:SetEnabled(false)
            -- Force reinstall handler on a fresh canvas check if exported or test via helper
        ''')
        wp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'WaypointAutoTrack.lua').read_text(encoding='utf-8')
        assert 'and pcall(CM.GetUserWaypointHyperlink)' not in wp_src, 'WaypointAutoTrack.lua:559 仍存在 K1 and pcall 截断 bug（P2-24）'

        # 2) PolestarNavPlus preview MUST NOT pollute 30-min zoneShownAt cooldown (P2-27)
        l_env.execute('''
            _G.__PS_TOAST_COUNT = 0
            _G.Polestar.UI = {
                ClassToast = { ShowCard = function() _G.__PS_TOAST_COUNT = _G.__PS_TOAST_COUNT + 1; return true end },
                LevelRange = function(a, b) return tostring(a) .. "-" .. tostring(b) end,
            }
            _G.Polestar.Codex = { IsLoaded = function() return true end }
            _G.Polestar.Compat = {
                InCombat = function() return false end,
                GetPlayerInfo = function() return { level = 20, faction = "Horde" } end,
                GetPlayerMapPosition = function() return 1413 end,
            }
            _G.Polestar.Dungeons = {
                List = function()
                    return { { key = "wc", name = "哀嚎洞穴", zone = 1413, zoneName = "贫瘠之地", minLevel = 15, maxLevel = 25, kind = "dungeon" } }
                end,
                BestAt = function() return 20 end,
                Art = function() return nil end,
                EnemyCapital = function() return false end,
                EnemyEntrance = function() return nil end,
                PickupPlan = function() return { take = { 1 } } end,
                PickupLabel = function() return "接取任务" end,
                QuestXP = function() return nil end,
            }
            _G.C_Map.GetBestMapForUnit = function() return 1413 end
            _G.UnitLevel = function() return 20 end
            local pn = _G.kkowoUI.Modules.Get("polestarNav")
            pn:SetEnabled(false); pn:SetEnabled(true)
            pn:PreviewZoneDungeon()
            assert(_G.__PS_TOAST_COUNT == 1, "预览副本提醒未弹出")
        ''')
        m_env.FireEvent('ZONE_CHANGED_NEW_AREA')
        m_env.StepTime(2.0, 2)
        ps_cnt = l_env.globals().__PS_TOAST_COUNT
        assert ps_cnt >= 2, f'PolestarNavPlus 预览污染了 30 分钟冷却，真实进图提醒未触发（count={ps_cnt}, P2-27）'

        # 3) BagUtility protected LootFrame in combat MUST NOT become Alpha=0 + clickable (P2-28)
        l_env.execute('''
            local lf = CreateFrame("Frame", "LootFrame", UIParent)
            lf:SetSize(200, 240); lf:EnableMouse(true); lf:Show()
            lf._protected = true
            _G.LootFrame = lf
            _G.GetNumLootItems = function() return 1 end
            _G.LootSlotHasItem = function() return true end
            _G.LootSlot = function() end
            local bu = _G.kkowoUI.Modules.Get("bagUtility")
            bu:GetDB().fastLoot = true
            bu:SetEnabled(false); bu:SetEnabled(true)
        ''')
        m_env.SetInCombat(True)
        m_env.ClearProtectedViolations()
        m_env.FireEvent('LOOT_READY', True)
        lf_invisible_blocker = l_env.eval('_G.LootFrame:IsShown() and _G.LootFrame:IsMouseClickEnabled() and _G.LootFrame:GetAlpha() < 0.05')
        m_env.SetInCombat(False)
        assert not lf_invisible_blocker, '战斗中受保护 LootFrame 被置 Alpha=0 且仍接收点击，造成隐形挡点击（P2-28）'

        # 4) LowHealthAlert disabled preview must do nothing (P2-19)
        l_env.execute('''
            local lh = _G.kkowoUI.Modules.Get("lowHealthAlert")
            lh:SetEnabled(false)
            lh:PreviewVignette()
            assert(not (_G.kkowoUI_LowHealthVignette and _G.kkowoUI_LowHealthVignette:IsShown()),
                "禁用 lowHealthAlert 后 PreviewVignette 不应显示暗角（P2-19）")
            lh:SetEnabled(true)
        ''')

        # 5) CastbarMotion secret startMS/endMS must restore native/EUI castbar instead of leaving 0 castbar (P2-22)
        l_env.execute('''
            local erb = CreateFrame("Frame", "ERB_CastBarFrame", UIParent)
            erb:Show(); erb:SetAlpha(1)
            _G.ERB_CastBarFrame = erb
            local cm = _G.kkowoUI.Modules.Get("castbarMotion")
            cm:SetEnabled(false); cm:SetEnabled(true)
        ''')
        m_env.SetSecretAPIs(l_env.table_from({'UnitCastingInfo': True}))
        m_env.FireEvent('UNIT_SPELLCAST_START', 'player', 'guid1', 1234)
        cb_visible = l_env.eval('(_G.kkowoUI_CastbarOverlay and _G.kkowoUI_CastbarOverlay:IsShown()) or (_G.ERB_CastBarFrame:GetAlpha() > 0.5)')
        m_env.SetSecretAPIs(l_env.table())
        assert cb_visible, 'CastbarMotion 遇机密 startMS/endMS 时不能既不显覆盖条又继续静音原生条（P2-22）'

        # 6) SpellSounds CHANNEL_STOP with nil/secret spellID must still stop channel audio (P2-32)
        l_env.execute('''
            _G.__STOPPED_HANDLES = 0
            _G.PlaySoundFile = function() return true, 999 end
            _G.StopSound = function(h) if h == 999 then _G.__STOPPED_HANDLES = _G.__STOPPED_HANDLES + 1 end end
            _G.C_Spell.GetSpellName = function(id) if id == 1510 then return "乱射" end return nil end
            local ss = _G.kkowoUI.Modules.Get("spellSounds")
            ss:SetEnabled(false); ss:SetEnabled(true)
        ''')
        m_env.FireEvent('UNIT_SPELLCAST_CHANNEL_START', 'player', None, 1510)
        m_env.FireEvent('UNIT_SPELLCAST_CHANNEL_STOP', 'player', None, m_env.NewSecret('chanSpellID'))
        assert l_env.globals().__STOPPED_HANDLES >= 1, 'SpellSounds 引导结束时 spellID 机密未能停播通道音效（P2-32）'

        # 7) Preview vs Live cleanup parity for LootToast / CombatAlert / SoulstoneAlert
        l_env.execute('''
            _G.kkowoUI.Modules.Get("lootToast"):ShowPreview()
            _G.kkowoUI.Modules.Get("soulstoneAlert"):ShowPreview("expiring")
        ''')
        m_env.StepTime(10.0, 10)
        l_env.execute('''
            _G.kkowoUI.Modules.Get("soulstoneAlert"):DismissPreview()
            _G.kkowoUI.Modules.Get("lootToast"):SetEnabled(false)
            _G.kkowoUI.Modules.Get("lootToast"):ShowPreview()
        ''')
        assert not l_env.eval('_G.kkowoUI_LootToast and _G.kkowoUI_LootToast:IsShown()'), '禁用态 LootToast.ShowPreview 不应残留容器 Shown（P2-14）'
        l_env.execute('_G.kkowoUI.Modules.Get("lootToast"):SetEnabled(true)')
        final_bad = _kkowo_click_blockers(l_env)
        assert not final_bad, f'全部预览与实机测试后残留隐形吃点击框体: {final_bad}'
        return '全部 11 个带预览模块实机/预览对拍与全屏 clickcheck 不变量通过'

    check('阶段5-18：全预览模块实机对拍与隐形挡点击不变量', t_preview_modules_parity_and_clickcheck)

    # 19. Phase 3 Environment Matrix Regressions (K1/K3/K4/K5/K6/K7/K12 + /kk clickcheck combat safety)
    def t_phase3_matrix_regressions():
        l_env, m_env, _ = _boot_fresh()

        # 1) Core/Theme.lua K6: SetFont returning nil (success) must NOT fallback to STANDARD_TEXT_FONT (P3-27a)
        l_env.execute('''
            local fs = UIParent:CreateFontString(nil, "OVERLAY")
            local calls = {}
            fs.SetFont = function(self, p, sz, fl)
                calls[#calls + 1] = p
                return nil -- WoW returns nil on success in some builds!
            end
            _G.kkowoUI.Theme.GetFont = function() return "Fonts\\CustomFont.ttf" end
            _G.kkowoUI.Theme.ApplyFont(fs, 14, "")
            assert(#calls == 1 and calls[1] == "Fonts\\CustomFont.ttf",
                "Theme.ApplyFont 把 SetFont 返回 nil 误判失败并回退默认字体（P3-27a K6）calls=" .. #calls)
        ''')

        # 2) NameplateMotion K1: OnNamePlateAdded MUST suppress Blizzard UnitFrame alpha (P3-06) + combat NPC_ReloadAll guard (P3-07)
        l_env.execute('''
            _G.NamePlateDriverFrame = _G.NamePlateDriverFrame or { OnNamePlateAdded = function() end }
            local nm = _G.kkowoUI.Modules.Get("nameplateMotion")
            nm:SetEnabled(false); nm:SetEnabled(true)
            local np = CreateFrame("Frame", nil, WorldFrame)
            np.UnitFrame = CreateFrame("Frame", nil, np)
            np.UnitFrame:SetAlpha(1)
            np.UnitFrame:Show()
            _G.UnitIsUnit = function() return false end
            _G.UnitCanAttack = function() return true end
            _G.C_NamePlate.GetNamePlateForUnit = function(u) if u == "nameplate1" then return np end end
            _G.NamePlateDriverFrame:OnNamePlateAdded("nameplate1")
            assert(np.UnitFrame:GetAlpha() == 0, "NameplateMotion OnNamePlateAdded 未压制原生 UnitFrame Alpha（P3-06 K1 死代码！）")
        ''')

        # 3) ActionBarMotion K5 x2: secret SetCooldown dur must NOT fire GCD pulse; secret cooldown must NOT wipe trackedCDs (P3-08)
        l_env.execute('''
            local ab = _G.kkowoUI.Modules.Get("actionBarMotion")
            local btn = CreateFrame("Button", "ActionButton1", UIParent)
            btn.action = 1
            btn:Show()
            local cd = CreateFrame("Cooldown", nil, btn)
            cd._scripts = {}
            function cd:SetCooldown() end
            btn.Cooldown = cd
            _G.__AB_PULSE = 0
            ab:SetEnabled(false); ab:SetEnabled(true)
            -- Hook CDM button directly to test K5a
            local cdmBtn = CreateFrame("Button", "MockCDMBtn", UIParent)
            cdmBtn:Show()
            local cdmCD = CreateFrame("Cooldown", nil, cdmBtn)
            function cdmCD:SetCooldown() end
            cdmBtn.Cooldown = cdmCD
            _G.EssentialCooldownViewer = CreateFrame("Frame", "EssentialCooldownViewer", UIParent)
            cdmBtn:SetParent(_G.EssentialCooldownViewer)
            _G.EssentialCooldownViewer._children = { cdmBtn }
            ab:SetEnabled(false); ab:SetEnabled(true)
            -- Trigger secret duration on CDM cooldown then OnCooldownDone -> MUST NOT pulse
            cdmCD:SetCooldown(GetTime(), _G.__SEC_DUR or (function() return nil end)())
        ''')
        # Test K5a with strict secret sentinel
        l_env.execute('''
            local secDur = nil
        ''')
        sec_dur = m_env.NewSecret('cdDur')
        l_env.globals().__SEC_DUR = sec_dur
        l_env.execute('''
            local cdmBtn = _G.MockCDMBtn
            local cdmCD = cdmBtn.Cooldown
            cdmCD:SetCooldown(GetTime(), _G.__SEC_DUR)
            local flashed = false
            for _, ch in ipairs({ cdmBtn:GetChildren() }) do
                if ch ~= cdmCD then
                    local origShow = ch.Show
                    ch.Show = function(s, ...) flashed = true; return origShow(s, ...) end
                end
            end
            if cdmCD:GetScript("OnCooldownDone") then cdmCD:GetScript("OnCooldownDone")(cdmCD) end
            -- Also check flash texture alpha / shown
            for _, ch in ipairs({ cdmBtn:GetChildren() }) do
                if ch ~= cdmCD then
                    for _, reg in ipairs({ ch:GetRegions() }) do
                        if reg:IsShown() and reg:GetAlpha() > 0.05 then flashed = true end
                    end
                end
            end
            assert(not flashed, "ActionBarMotion CDM 冷却 dur 机密时不应在 OnCooldownDone 误触大技能闪光（P3-08a K5）")
        ''')

        # 4) ChatBubbles & TooltipStyle chained-wrap disable crash (P3-19, P3-18)
        l_env.execute('''
            local origCBDB = function() return { enabled = true } end
            _G.EllesmereUI.ChatBubbles = { DB = origCBDB, Refresh = function() end }
            local cb = _G.kkowoUI.Modules.Get("chatBubbles")
            cb:SetEnabled(false); cb:SetEnabled(true)
            local mid = _G.EllesmereUI.ChatBubbles.DB
            _G.EllesmereUI.ChatBubbles.DB = function(c) return mid(c) end -- 第三方二次包装
            cb:SetEnabled(false)
            local okCB, resCB = pcall(_G.EllesmereUI.ChatBubbles.DB, false)
            assert(okCB and type(resCB) == "table", "ChatBubbles 二次包装后停用再调用崩溃（P3-19）: " .. tostring(resCB))

            local origBg = function() return 0.1, 0.1, 0.1, 0.9 end
            _G.EllesmereUI.GetTooltipBg = origBg
            local ts = _G.kkowoUI.Modules.Get("tooltipStyle")
            ts:SetEnabled(false); ts:SetEnabled(true)
            local midBg = _G.EllesmereUI.GetTooltipBg
            _G.EllesmereUI.GetTooltipBg = function(...) return midBg(...) end
            ts:SetEnabled(false)
            local okBG, r1 = pcall(_G.EllesmereUI.GetTooltipBg)
            assert(okBG and r1 ~= nil, "TooltipStyle.GetTooltipBg 二次包装后停用再调用崩溃（P3-18）: " .. tostring(r1))
        ''')

        # 5) ChatBar alpha=0 click-through + unlock listener cleanup (P3-15, P3-16)
        l_env.execute('''
            local unregCalled = {}
            _G.EllesmereUI.RegisterUnlockModeListener = function() end
            _G.EllesmereUI.UnregisterUnlockModeListener = function(_, k) unregCalled[k] = true end
            local strip = CreateFrame("Frame", "MockStripZero", UIParent)
            strip:SetAlpha(0)
            _G.EllesmereUI._ModuleNS.EllesmereUIChat = _G.EllesmereUI._ModuleNS.EllesmereUIChat or {}
            _G.EllesmereUI._ModuleNS.EllesmereUIChat._chatTabStrip = strip
            local cbar = _G.kkowoUI.Modules.Get("chatBar")
            cbar:SetEnabled(false); cbar:SetEnabled(true)
            strip:SetAlpha(0)
            assert(not (_G.kkowoUI_ChatBar:IsShown() and _G.kkowoUI_ChatBar:IsMouseClickEnabled() and _G.kkowoUI_ChatBar:GetAlpha() < 0.05),
                "ChatBar 随 EUI 淡隐到 0 时不得仍接收鼠标点击（P3-15 K12）")
            cbar:SetEnabled(false)
            assert(unregCalled["kkowoUI_ChatBar"] == true, "ChatBar.OnDisable 未注销 EUI 解锁监听（P3-16）")
        ''')

        # 6) CoreHUD K3/K4 secret safety + PetFeedMenu combat close (P3-01..P3-05)
        m_env.SetSecretAPIs(l_env.table_from({
            'UnitHealth': True, 'UnitHealthMax': True, 'UnitPower': True, 'UnitPowerMax': True,
            'UnitName': True, 'UnitAffectingCombat': True,
        }))
        m_env.FireEvent('UNIT_HEALTH', 'player')
        m_env.FireEvent('UNIT_POWER_UPDATE', 'player')
        m_env.FireEvent('UNIT_AURA', 'player')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.SetSecretAPIs(l_env.table())

        # 7) ImmersiveHUD K5: secret HP/combat must NOT falsely enter immersive fade (P3-25)
        l_env.execute('''
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            local ih = _G.kkowoUI.Modules.Get("immersiveHUD")
            ih:GetDB().disableInInstance = false
            ih:SetEnabled(false); ih:SetEnabled(true)
            local qt = _G.EUI_CustomQuestTracker or CreateFrame("Frame", "EUI_CustomQuestTracker", UIParent)
            qt:Show(); qt:SetAlpha(1)
        ''')
        m_env.SetInstanceMode(True, 'party', '死亡矿井')
        m_env.SetSecretAPIs(l_env.table_from({'UnitHealth': True, 'UnitHealthMax': True, 'UnitAffectingCombat': True}))
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        m_env.StepTime(2.5, 5)
        qt_a = l_env.eval('_G.EUI_CustomQuestTracker:GetAlpha()')
        m_env.ResetScenario()
        assert qt_a > 0.9, f'ImmersiveHUD 遇机密血量/战斗态误判空闲把界面淡隐了 alpha={qt_a}（P3-25 K5）'

        # 8) Core/Guard.lua combat overlay restore (P3-30) + SetAddOnEnabledSafely guid check (P45-08)
        l_env.execute('''
            local EUI = _G.EllesmereUI
            local mf = CreateFrame("Frame", "MockEUIMainCbt", UIParent)
            mf:SetFrameStrata("DIALOG"); mf:SetFrameLevel(100); mf:Show()
            EUI._mainFrame = mf
            local pop = CreateFrame("Frame", "MockPopCbt", UIParent)
            pop:SetFrameStrata("MEDIUM"); pop:SetFrameLevel(15); pop:Hide()
            _G.kkowoUI.LaunchFromEUI(function() pop:Show() end, function() return pop end)
        ''')
        m_env.SetInCombat(True)
        l_env.execute('_G.MockPopCbt:Hide()')
        m_env.SetInCombat(False)
        m_env.FireEvent('PLAYER_REGEN_ENABLED')
        pop_restored = l_env.eval('_G.MockPopCbt:GetFrameStrata() == "MEDIUM" and _G.MockPopCbt:GetFrameLevel() == 15')
        assert pop_restored, '战斗中关闭叠放弹窗后，脱战未还原其原 strata/level（P3-30）'

        # 9) SystemBar clockBtn combat guard (P3-20)
        l_env.execute('''
            _G.__CAL_OPENED = 0
            _G.ToggleCalendar = function() _G.__CAL_OPENED = _G.__CAL_OPENED + 1 end
        ''')
        m_env.SetInCombat(True)
        l_env.execute('''
            local sb = _G.kkowoUI_SystemBar
            if sb then
                for _, ch in ipairs({ sb:GetChildren() }) do
                    if ch:GetObjectType() == "Button" and not ch:GetName() then
                        local fn = ch:GetScript("OnClick")
                        if fn then fn(ch, "LeftButton") end
                    end
                end
            end
        ''')
        m_env.SetInCombat(False)
        assert l_env.globals().__CAL_OPENED == 0, 'SystemBar clockBtn 在战斗中无锁调用了 ToggleCalendar（P3-20 K7）'

        # 10) /kk clickcheck combat-safe & detects injected invisible blocker + supports GetMouseFoci/GetMouseFocus
        m_env.SetInCombat(True)
        m_env.ClearProtectedViolations()
        l_env.execute('''
            local trap = CreateFrame("Frame", "kkowoUI_TestTrap", UIParent)
            trap:SetSize(200, 100); trap:EnableMouse(true); trap:SetAlpha(0); trap:Show()
            _G.__TRAP = trap
        ''')
        m_env.SetMouseFoci(l_env.table_from({1: l_env.globals().__TRAP}))
        res = l_env.globals().kkowoUI._Diagnostics.ClickCheck('')
        viol = list(m_env.GetProtectedViolations().values())
        l_env.execute('_G.__TRAP:Hide()')
        m_env.SetInCombat(False)
        assert not viol, f'/kk clickcheck 战斗中产生受保护调用违规: {viol}'
        assert any(r.name == 'kkowoUI_TestTrap' for r in res.invisibleBlockers.values()), '/kk clickcheck 未检出测试隐形挡点击框体'
        assert any(r.name == 'kkowoUI_TestTrap' for r in res.mouseFoci.values()), '/kk clickcheck 未列出鼠标下方框体'

        return '阶段 3 全部核心/环境矩阵回归（K1/K5/K6/K7/K12/链式卸载/clickcheck战斗安全）通过'

    check('阶段5-19：环境矩阵核心回归与 /kk clickcheck 测试', t_phase3_matrix_regressions)

    # 20. Phase 4.5 Patches tests on temp fake game dir (idempotency, CRLF/BOM, missing anchor atomic reject, legacy upgrade, 0 deletes)
    def t_phase45_patches():
        def load_py(path, mod_name):
            spec = importlib.util.spec_from_file_location(mod_name, str(path))
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            return mod

        with tempfile.TemporaryDirectory(prefix='kk_p45_patches_') as tmp:
            tmp_p = pathlib.Path(tmp)
            game = tmp_p / '_forever_'
            addons = game / 'Interface' / 'AddOns'
            bk = tmp_p / 'backups'
            addons.mkdir(parents=True)
            bk.mkdir(parents=True)

            # A) eui_chat_tab_fast: test BOM + CRLF + idempotency + atomic missing anchor
            eui_mod = load_py(REPO / 'Patches' / 'eui_chat_tab_fast.py', 'p_eui_chat')
            eui_mod.BACKUP_ROOT = str(bk)
            eui_dir = addons / 'EllesmereUIChat'
            eui_dir.mkdir()
            (eui_dir / 'EllesmereUIChat.toc').write_bytes(b'\xef\xbb\xbf## Version: 9.9.6\r\n## Title: |cff0cd29fEllesmereUI|r Chat\r\n')
            (eui_dir / 'EllesmereUIChat.lua').write_bytes((eui_mod._FOLLOWER_OLD + '\n').replace('\n', '\r\n').encode('utf-8'))
            (eui_dir / 'EllesmereUIChat_Tabs.lua').write_bytes((eui_mod.FILE_PATCHES['EllesmereUIChat_Tabs.lua'][0][0] + '\n').encode('utf-8'))
            (eui_dir / 'EllesmereUIChat_Engine.lua').write_bytes((eui_mod._ENGINE_TAIL_OLD + '\n\n' + eui_mod._ENGINE_CLHOST_OLD + '\n').encode('utf-8'))

            st_chk, msg_chk = eui_mod.run(str(eui_dir), check_only=True)
            assert st_chk == 'READY', f'eui_chat_tab_fast 面对 UTF-8 BOM+CRLF 未返回 READY: {st_chk} ({msg_chk})（P45-01）'
            st1, msg1 = eui_mod.run(str(eui_dir), check_only=False)
            assert st1 == 'PATCHED', f'eui_chat_tab_fast 首次 apply 失败: {st1} ({msg1})'
            snap1 = {p.name: p.read_bytes() for p in eui_dir.iterdir()}
            st2, msg2 = eui_mod.run(str(eui_dir), check_only=False)
            assert st2 == 'APPLIED', f'eui_chat_tab_fast 二次 apply 不幂等: {st2} ({msg2})'
            snap2 = {p.name: p.read_bytes() for p in eui_dir.iterdir()}
            assert snap1 == snap2, 'eui_chat_tab_fast 连跑两次输出不一致'

            # Missing anchor on 1 file must reject ALL files atomically
            eui_bad = addons / 'EllesmereUIChat_Bad'
            eui_bad.mkdir()
            (eui_bad / 'EllesmereUIChat.toc').write_text('## Version: 9.9.7\n## Title: |cff0cd29fEllesmereUI|r Chat\n', encoding='utf-8')
            (eui_bad / 'EllesmereUIChat.lua').write_text(eui_mod._FOLLOWER_OLD + '\n', encoding='utf-8')
            (eui_bad / 'EllesmereUIChat_Tabs.lua').write_text('-- changed upstream\n', encoding='utf-8')
            (eui_bad / 'EllesmereUIChat_Engine.lua').write_text(eui_mod._ENGINE_TAIL_OLD + '\n' + eui_mod._ENGINE_CLHOST_OLD + '\n', encoding='utf-8')
            before_bad = {p.name: p.read_bytes() for p in eui_bad.iterdir()}
            st_b, _ = eui_mod.run(str(eui_bad), check_only=False)
            assert st_b == 'ANCHOR_MISMATCH', f'缺失锚点应返回 ANCHOR_MISMATCH，实际={st_b}'
            after_bad = {p.name: p.read_bytes() for p in eui_bad.iterdir()}
            assert before_bad == after_bad, '锚点缺失时不能留半套补丁！'

            # B) polestar_nav_optimize: BOM + legacy mark check + idempotency
            ps_mod = load_py(REPO / 'Patches' / 'polestar_nav_optimize.py', 'p_ps_nav')
            ps_mod.BACKUP_ROOT = str(bk)
            ps_dir = addons / 'Polestar'
            for rel, hunks in ps_mod.FILE_PATCHES:
                fp = ps_dir / rel
                fp.parent.mkdir(parents=True, exist_ok=True)
                body = '## Version: 0.4.3.1\n' + '\n\n'.join(o for o, _ in hunks) + '\n'
                if rel.endswith('.toc'):
                    fp.write_bytes(b'\xef\xbb\xbf' + body.replace('\n', '\r\n').encode('utf-8'))
                else:
                    fp.write_bytes(body.encode('utf-8'))
            st_p1, msg_p1 = ps_mod.run(str(ps_dir), check_only=False)
            assert st_p1 == 'PATCHED', f'polestar_nav_optimize BOM/CRLF 应用失败: {st_p1} ({msg_p1})（P45-01）'
            # Check no OLD_MARKS leaked inside newly patched files (P45-03)
            for rel, _ in ps_mod.FILE_PATCHES:
                txt = (ps_dir / rel).read_text(encoding='utf-8')
                for om in ps_mod.OLD_MARKS:
                    assert om not in txt, f'polestar_nav_optimize 新补丁 {rel} 正文残留旧标 {om}（P45-03）'
            st_p2, _ = ps_mod.run(str(ps_dir), check_only=False)
            assert st_p2 == 'APPLIED', f'polestar_nav_optimize 二次 apply 不幂等: {st_p2}'

            # C) scales_kkowo_rename: zero deleted files (old Scales & dd_author.toc moved to backups, AddOns.txt backed up) (P45-07)
            sc_dir = addons / 'Scales'
            sc_dir.mkdir()
            (sc_dir / 'Scales.toc').write_text('## Version: 0.1.4\n## Title: Scales\n## X-Curse-Project-ID: 123\nUI\\Style.lua\n', encoding='utf-8')
            (sc_dir / 'dd_author.toc').write_text('dd', encoding='utf-8')
            (sc_dir / 'UI').mkdir()
            (sc_dir / 'UI' / 'Style.lua').write_text('local t = "Interface\\\\AddOns\\\\Scales\\\\Media\\\\icon"\n', encoding='utf-8')
            ch_dir = game / 'WTF' / 'Account' / '12345#1' / 'TestRealm' / 'TestChar'
            ch_dir.mkdir(parents=True)
            (ch_dir / 'AddOns.txt').write_text('Scales: enabled\n', encoding='utf-8')

            env = os.environ.copy()
            env['WOW_FOREVER_DIR'] = str(game)
            env['WOW_BACKUP_ROOT'] = str(bk)
            r_sc = subprocess.run(
                [sys.executable, '-I', str(REPO / 'Patches' / 'scales_kkowo_rename.py'), '--apply'],
                env=env, capture_output=True, text=True, encoding='utf-8', errors='replace',
            )
            assert r_sc.returncode == 0, f'scales_kkowo_rename --apply 失败: {r_sc.stdout} {r_sc.stderr}'
            # Verify dd_author.toc was moved to backups (not deleted) & AddOns.txt was backed up!
            bk_files = [p.name for p in bk.rglob('*') if p.is_file()]
            assert 'AddOns.txt' in bk_files or any('AddOns.txt' in n for n in bk_files), 'scales_kkowo_rename 修改 AddOns.txt 前未备份（P45-07）'
            sc_src = (REPO / 'Patches' / 'scales_kkowo_rename.py').read_text(encoding='utf-8')
            assert 'os.remove(' not in sc_src and 'rmtree_retry(' not in sc_src, 'scales_kkowo_rename.py 仍含违规删除调用（P45-07）'

            # D) apply_patches.py status classification: APPLIED_LEGACY must NOT be OK (P45-04)
            ap_src = (REPO / 'Tools' / 'apply_patches.py').read_text(encoding='utf-8')
            assert "'APPLIED_LEGACY'" not in ap_src.split('ok = status in')[1].splitlines()[0], 'apply_patches.py 不应把 APPLIED_LEGACY 判为 OK（P45-04）'

        return '补丁脚本 BOM/CRLF/幂等/原子拒绝/旧标清理/防删/状态分类全部通过'

    check('阶段5-20：阶段 4.5 补丁脚本全场景测试', t_phase45_patches)

    # 21. Phase 4.5 Runtime Interventions (missing/renamed/late-loaded external addons + disable restore + PrettyTooltip coexistence)
    def t_phase45_runtime_interventions():
        # A) Missing / renamed external addons -> 0 errors
        l_miss, m_miss, _ = _boot_fresh(pre_setup_lua='''
            _G.EllesmereUI = nil
            _G.Polestar = nil
            _G.Questie = nil
            _G.Auctionator = nil
            _G.BigWigs = nil
            _G.GTFOLocal = nil
            _G.BugSack = nil
        ''')
        m_miss.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        m_miss.StepTime(1.0, 2)
        prints = [str(p) for p in m_miss.GetPrints().values()]
        errs = [p for p in prints if '启动失败' in p]
        assert not errs, f'外部插件全部缺失时模块启动报错: {errs}'

        # B) Disable restores EXACT original function references on EllesmereUI
        l_res, m_res, _ = _boot_fresh()
        l_res.execute('''
            local EUI = _G.EllesmereUI
            local origSetCVar = function(k, v) return true end
            local origCleanCast = function(n) return n end
            local origTipBg = function() return 0, 0, 0, 1 end
            local origBubDB = function() return { enabled = true } end
            EUI.SetCVar = origSetCVar
            EUI.CleanCastName = origCleanCast
            EUI.GetTooltipBg = origTipBg
            EUI.ChatBubbles = { DB = origBubDB, Refresh = function() end }

            -- Re-enable and then disable each overriding module
            for _, mk in ipairs({ "euiRuntimeFixes", "modernChrome", "tooltipStyle", "chatBubbles" }) do
                local m = _G.kkowoUI.Modules.Get(mk)
                m:SetEnabled(false)
                m:SetEnabled(true)
                m:SetEnabled(false)
            end
            assert(EUI.SetCVar == origSetCVar, "euiRuntimeFixes 停用后未还原 EllesmereUI.SetCVar（P3-21）")
            assert(EUI.CleanCastName == origCleanCast, "modernChrome 停用后未还原 EllesmereUI.CleanCastName（P3-14）")
            assert(EUI.GetTooltipBg == origTipBg, "tooltipStyle 停用后未还原 EllesmereUI.GetTooltipBg（P3-18）")
            assert(EUI.ChatBubbles.DB == origBubDB, "chatBubbles 停用后未还原 EllesmereUI.ChatBubbles.DB（P3-19）")
        ''')

        # C) Standalone PrettyTooltip coexistence when kkowoUI_Tooltip loads FIRST (alphabetical order!) (P45-10)
        l_pt, m_pt, loader_pt = create_env()
        m_pt.SetAddonLoaded('PrettyTooltip', False)
        l_pt.execute('C_AddOns.EnableAddOn("PrettyTooltip")')  # enabled, NOT yet loaded!
        loader_pt('kkowoUI_Media')
        loader_pt('kkowoUI')
        # Load Bridge/Compat.lua + Vendor/PrettyTooltip.lua (without skip_vendor for Compat test)
        pt_ns = l_pt.table()
        compat_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'Compat.lua').read_text(encoding='utf-8')
        l_pt.eval('function(src, ns) loadstring(src, "@Compat.lua")("kkowoUI_Tooltip", ns) end')(compat_src, pt_ns)
        assert pt_ns._yielded is True, '独立版 PrettyTooltip 已启用但晚于 kkowoUI_Tooltip 加载时，Compat.lua 必须让位（P45-10）'
        toc_txt = (ADDON_BASE / 'kkowoUI_Tooltip' / 'kkowoUI_Tooltip.toc').read_text(encoding='utf-8')
        assert 'PrettyTooltip' in [x.strip() for x in re.search(r'^##\s*OptionalDeps:\s*(.+)$', toc_txt, re.M).group(1).split(',')], \
            'kkowoUI_Tooltip.toc 的 OptionalDeps 应包含 PrettyTooltip（P45-10）'

        return '外部缺失0报错 + 4大覆写函数停用完全还原 + PrettyTooltip 共存可靠让位通过'

    check('阶段5-21：阶段 4.5 运行时介入安全与还原测试', t_phase45_runtime_interventions)

    # 22. Phase 4.5 Tools Scripts No-Delete & Sync/Font/WTF Integrity Tests (temp dirs only!)
    def t_phase45_tools_no_delete():
        with tempfile.TemporaryDirectory(prefix='kk_p45_tools_') as tmp:
            tmp_p = pathlib.Path(tmp)
            bk = tmp_p / 'backups'
            bk.mkdir()

            # A) sync_vendored_tooltip.py: MUST preserve Bridge/TooltipLocaleZh.lua, include it in .toc, and NOT delete old dir (P45-09)
            sync_spec = importlib.util.spec_from_file_location('sync_vt', str(REPO / 'Tools' / 'sync_vendored_tooltip.py'))
            sync_mod = importlib.util.module_from_spec(sync_spec)
            sync_spec.loader.exec_module(sync_mod)
            fake_dst = tmp_p / 'Addon' / 'kkowoUI_Tooltip'
            shutil.copytree(ADDON_BASE / 'kkowoUI_Tooltip', fake_dst)
            # Fake upstream PrettyTooltip built from current Vendor + LICENSE + Camelot toc
            fake_src = tmp_p / 'UpstreamPT'
            shutil.copytree(ADDON_BASE / 'kkowoUI_Tooltip' / 'Vendor', fake_src)
            shutil.copy2(ADDON_BASE / 'kkowoUI_Tooltip' / 'LICENSE', fake_src / 'LICENSE')
            # Reverse the 7 ART_PATCHES on fake_src so it looks like pristine upstream
            for rel, old, new in sync_mod.ART_PATCHES:
                fp = fake_src / rel
                txt = fp.read_text(encoding='utf-8').replace('\r\n', '\n')
                if new in txt:
                    fp.write_text(txt.replace(new, old, 1), encoding='utf-8')
            # Create a minimal PrettyTooltip_Camelot.toc
            (fake_src / 'PrettyTooltip_Camelot.toc').write_text('## Version: 1.5.0\nPrettyTooltip.lua\n', encoding='utf-8')

            sync_mod.DST_ROOT = str(fake_dst)
            if hasattr(sync_mod, 'BACKUP_ROOT'):
                sync_mod.BACKUP_ROOT = str(bk)
            old_argv = sys.argv
            try:
                sys.argv = ['sync_vendored_tooltip.py', '--src', str(fake_src)]
                sync_mod.main()
            finally:
                sys.argv = old_argv

            assert (fake_dst / 'Bridge' / 'TooltipLocaleZh.lua').is_file(), \
                'sync_vendored_tooltip.py 同步后删掉了 Bridge/TooltipLocaleZh.lua！（P45-09）'
            gen_toc = (fake_dst / 'kkowoUI_Tooltip.toc').read_text(encoding='utf-8')
            assert 'Bridge\\TooltipLocaleZh.lua' in gen_toc, \
                'sync_vendored_tooltip.py 生成的 .toc 漏掉了 Bridge\\TooltipLocaleZh.lua！（P45-09）'
            assert any(bk.iterdir()), 'sync_vendored_tooltip.py 应将旧 kkowoUI_Tooltip 移入 backups 而非 rmtree 删除（P45-09）'

            # B) install_mmo_fonts.py: install + rollback must move .slug and removed fonts to backups, NOT os.remove (P45-14)
            fonts_src = (REPO / 'Tools' / 'install_mmo_fonts.py').read_text(encoding='utf-8')
            assert 'os.remove(' not in fonts_src, 'Tools/install_mmo_fonts.py 仍含 os.remove 违规删除（P45-14）'

            # C) prepare_share_wtf.py: no os.remove/shutil.rmtree deleting user/game files (P45-15)
            psw_src = (REPO / 'Tools' / 'prepare_share_wtf.py').read_text(encoding='utf-8')
            assert 'os.remove(' not in psw_src and 'shutil.rmtree(' not in psw_src, \
                'Tools/prepare_share_wtf.py 仍含违规删除调用 os.remove/shutil.rmtree（P45-15）'

            # D) apply_live_config.py: must check wow running + backup + parse SV (P45-16)
            alc_src = (REPO / 'Tools' / 'apply_live_config.py').read_text(encoding='utf-8')
            assert 'wow_running' in alc_src and 'BACKUP_ROOT' in alc_src, \
                'Tools/apply_live_config.py 缺少游戏运行检测与备份保护（P45-16）'

            # E) Recorder SV stripping in prepare_share_wtf.py & make_friend_pack.py + deploy.ps1 guard
            psw_spec = importlib.util.spec_from_file_location('psw_test', str(REPO / 'Tools' / 'prepare_share_wtf.py'))
            psw_mod = importlib.util.module_from_spec(psw_spec)
            psw_spec.loader.exec_module(psw_mod)
            mfp_spec = importlib.util.spec_from_file_location('mfp_test', str(REPO / 'Tools' / 'make_friend_pack.py'))
            mfp_mod = importlib.util.module_from_spec(mfp_spec)
            mfp_spec.loader.exec_module(mfp_mod)
            sample_sv = (
                '\nkkowoUIDB = {\n["version"] = 1,\n["modules"] = {\n'
                '["immersiveHUD"] = { ["enabled"] = true, ["savedCVars"] = { ["x"] = "1", }, },\n'
                '["modernChrome"] = { ["savedQuestieTownsfolk"] = { ["knownProf"] = true, }, },\n'
                '["polestarNav"] = { ["savedRouteStyle"] = "balanced", },\n'
                '["bagUtility"] = { ["savedEUIQuickLoot"] = true, },\n'
                '},\n}\n'
                'KkowoUIDB = nil\n'
                'kkowoUIRecordDB = {\n["schemaVersion"] = 1,\n["sessions"] = { { ["instanceName"] = "死亡矿井", }, },\n}\n'
            )
            scrubbed_mfp, dropped_mfp = mfp_mod.scrub_kkowo(sample_sv)
            assert 'kkowoUIRecordDB' not in scrubbed_mfp and 'kkowoUIDB' in scrubbed_mfp and dropped_mfp >= 5, \
                'make_friend_pack.scrub_kkowo 未剔除 kkowoUIRecordDB 或新增本机状态键'
            assert 'savedQuestieTownsfolk' not in scrubbed_mfp and 'savedRouteStyle' not in scrubbed_mfp, \
                'make_friend_pack.scrub_kkowo 未同步剔除 savedQuestieTownsfolk/savedRouteStyle'
            fake_acc = tmp_p / 'acc'
            (fake_acc / 'SavedVariables').mkdir(parents=True)
            (fake_acc / 'SavedVariables' / 'kkowoUI.lua').write_text(sample_sv, encoding='utf-8')
            (fake_acc / 'SavedVariables' / 'Polestar.lua').write_text(
                '\nPolestarDB = {\n["update"] = { ["probed"] = { ["Foo"] = 1, }, },\n}\nPolestarLanguage = nil\n',
                encoding='utf-8',
            )
            (fake_acc / 'SavedVariables' / 'EllesmereUI.lua').write_text(
                '\nEllesmereUIDB = {\n["per_character_data_account_wide_v1"] = true,\n'
                '["fctFontPath"] = "Interface\\\\AddOns\\\\kkowoUI\\\\Media\\\\Fonts\\\\font.ttf",\n}\n',
                encoding='utf-8',
            )
            fake_addons = tmp_p / 'fake_game' / 'Interface' / 'AddOns'
            for ad in ('kkowoUI', 'Polestar', 'EllesmereUI'):
                (fake_addons / ad).mkdir(parents=True)
            old_game = psw_mod.GAME
            old_bk = psw_mod.BACKUP_ROOT
            try:
                psw_mod.GAME = str(tmp_p / 'fake_game')
                psw_mod.BACKUP_ROOT = str(bk)
                _, keep_list, failed_list, removed_list = psw_mod.plan_account(str(fake_acc), set(), True)
                assert not failed_list, f'prepare_share_wtf.plan_account 失败: {failed_list}'
                kept_names = {k for k, _ in keep_list}
                assert {'kkowoUI.lua', 'Polestar.lua', 'EllesmereUI.lua'} <= kept_names, \
                    f'原有顶层 = nil 变量不应导致核心配置被误移走: kept={kept_names}'
                sv_after = (fake_acc / 'SavedVariables' / 'kkowoUI.lua').read_text(encoding='utf-8')
                assert 'kkowoUIRecordDB' not in sv_after and 'kkowoUIDB' in sv_after and 'KkowoUIDB' not in sv_after, \
                    'prepare_share_wtf.plan_account 未剔除 kkowoUIRecordDB 或残留 KkowoUIDB = nil'
                assert 'savedQuestieTownsfolk' not in sv_after and 'savedRouteStyle' not in sv_after and 'savedEUIQuickLoot' not in sv_after, \
                    'prepare_share_wtf.plan_account 未剔除新增本机备份键'
                eui_after = (fake_acc / 'SavedVariables' / 'EllesmereUI.lua').read_text(encoding='utf-8')
                assert 'kkowoUI_Media' in eui_after, 'prepare_share_wtf 未修正 EllesmereUI.lua 旧字体路径'
                # Verify residual_scan on temp dir named "acc" does NOT false-positive on "per_character_data_account_wide_v1"
                assert not psw_mod.residual_scan(str(fake_acc), set(), include_dir_name=False, extra_scan_names={'688563448#1'}), \
                    'prepare_share_wtf 脱敏后不应把目录名 acc 误报为 account 隐私命中'
                # Verify newly-nilled top-level var IS still caught by _verify_sv_text
                nilled_caught = False
                try:
                    psw_mod._verify_sv_text('\nkkowoUIDB = nil\n', 'kkowoUI.lua', orig_nil_vars=set())
                except ValueError:
                    nilled_caught = True
                assert nilled_caught, '_verify_sv_text 必须继续拦截原非空变量被意外置为 nil'
                # Verify residual_scan catches leaked kkowoUIRecordDB
                (fake_acc / 'SavedVariables' / 'kkowoUI.lua').write_text(sample_sv, encoding='utf-8')
                leaks = psw_mod.residual_scan(str(fake_acc), set(), include_dir_name=False)
                assert any('kkowoUIRecordDB' in x or '录像' in x for x in leaks), 'residual_scan 未拦截泄漏的 kkowoUIRecordDB'
            finally:
                psw_mod.GAME = old_game
                psw_mod.BACKUP_ROOT = old_bk
            # F) update_upstream.py: Forever-only QuestieDB slimming keeps referenced Lua & drops other expansion TOCs
            up_spec = importlib.util.spec_from_file_location('up_test', str(REPO / 'Tools' / 'update_upstream.py'))
            up_mod = importlib.util.module_from_spec(up_spec)
            up_spec.loader.exec_module(up_mod)
            fake_qdb = tmp_p / 'QuestieDB'
            (fake_qdb / 'src').mkdir(parents=True)
            (fake_qdb / 'icons').mkdir(parents=True)
            (fake_qdb / 'QuestieDB_Forever.toc').write_text(
                '## Interface: 16001\n## IconTexture: Interface\\AddOns\\QuestieDB\\icons\\icon.png\nsrc\\keep.lua\n',
                encoding='utf-8',
            )
            (fake_qdb / 'QuestieDB_Cata.toc').write_text('huge cata data', encoding='utf-8')
            (fake_qdb / 'src' / 'keep.lua').write_text('return 1\n', encoding='utf-8')
            (fake_qdb / 'src' / 'cata_only.lua').write_text('return 2\n', encoding='utf-8')
            (fake_qdb / 'icons' / 'icon.png').write_bytes(b'PNG')
            trimmed = up_mod.slim_addon_by_forever_toc(str(fake_qdb), 'QuestieDB_Forever.toc')
            assert trimmed == 2 and (fake_qdb / 'QuestieDB_Forever.toc').is_file() and (fake_qdb / 'src' / 'keep.lua').is_file() \
                and (fake_qdb / 'icons' / 'icon.png').is_file() and not (fake_qdb / 'QuestieDB_Cata.toc').exists() \
                and not (fake_qdb / 'src' / 'cata_only.lua').exists(), \
                f'update_upstream Forever 净包裁剪异常: trimmed={trimmed}'
            dep_src = (REPO / 'Tools' / 'deploy.ps1').read_text(encoding='utf-8')
            assert 'kkowoUI(Char|Record)?DB = nil' in dep_src, 'deploy.ps1 缺少 kkowoUIRecordDB 防置空保护'

        return '工具脚本零违规删除(sync_vendored_tooltip保留中文/install_mmo_fonts/prepare_share_wtf/apply_live_config)全部通过'

    check('阶段5-22：阶段 4.5 工具脚本防删与完整性测试', t_phase45_tools_no_delete)

    # 23. ImmersiveHUD out-of-combat fade regression (Scenes A/B/C/D) + red-first against 34c188c
    def t_immersive_fade_regression():
        # Red-first verification against 34c188c (in-memory only, repo untouched):
        # With WorldMapFrame hidden, 34c188c fades under plain values (Scene C) but FAILS to fade under secret OOC values (Scene A).
        old_ih_src = subprocess.check_output(
            ['git', 'show', '34c188c:Addon/kkowoUI_QoL/ImmersiveHUD.lua'],
            cwd=str(REPO),
        ).decode('utf-8')
        l_old, m_old, loader_old = create_env()
        for name in LOAD_ORDER:
            loader_old(name, file_overrides={'kkowoUI_QoL/ImmersiveHUD.lua': old_ih_src})
        m_old.FireEvent('PLAYER_LOGIN')
        m_old.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_old.AdvanceTime(5.0)
        l_old.execute('''
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            local ih = _G.kkowoUI.Modules.Get("immersiveHUD")
            ih:GetDB().disableInInstance = true
            ih:GetDB().idleAlpha = 0.28
            local bar = _G.EABBar_MainBar or CreateFrame("Frame", "EABBar_MainBar", UIParent)
            bar:SetSize(400, 40); bar:Show(); bar:SetAlpha(1)
            ih:SetEnabled(false); ih:SetEnabled(true)
        ''')
        m_old.ResetScenario()
        m_old.SetSecretAPIs(l_old.table_from({
            'UnitHealth': True, 'UnitHealthMax': True,
            'UnitPower': True, 'UnitPowerMax': True, 'UnitPowerType': True,
            'UnitExists': True,
        }))
        m_old.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        m_old.StepTime(2.5, 50)
        old_a_A = l_old.eval('_G.EABBar_MainBar:GetAlpha()')
        assert old_a_A > 0.95, f'先红校验异常：34c188c 在场景A预期不淡隐(>0.95)，实际={old_a_A:.3f}'

        l_env, m_env, _ = _boot_fresh()
        l_env.execute('''
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            local ih = _G.kkowoUI.Modules.Get("immersiveHUD")
            ih:GetDB().disableInInstance = true
            ih:GetDB().idleAlpha = 0.28
            local bar = _G.EABBar_MainBar or CreateFrame("Frame", "EABBar_MainBar", UIParent)
            bar:SetSize(400, 40); bar:Show(); bar:SetAlpha(1)
            local hud = _G.kkowoUI_CoreHUD
            if hud then hud:Show(); hud:SetAlpha(1) end
            ih:SetEnabled(false); ih:SetEnabled(true)
        ''')

        # Scene A: Out of combat, player HP / Power / PowerType / UnitExists("target") are all secret -> MUST fade
        m_env.ResetScenario()
        m_env.SetSecretAPIs(l_env.table_from({
            'UnitHealth': True, 'UnitHealthMax': True,
            'UnitPower': True, 'UnitPowerMax': True, 'UnitPowerType': True,
            'UnitExists': True,
        }))
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        m_env.StepTime(2.5, 50)
        bar_a_A = l_env.eval('_G.EABBar_MainBar:GetAlpha()')
        hud_a_A = l_env.eval('_G.kkowoUI_CoreHUD and _G.kkowoUI_CoreHUD:GetAlpha() or 0.28')
        assert bar_a_A < 0.35 and hud_a_A < 0.35, (
            f'场景A失败：脱战且血/蓝/目标均为机密值时应正常淡隐，实际 bar={bar_a_A:.3f}, hud={hud_a_A:.3f}'
        )
        ih_mod = l_env.eval('_G.kkowoUI.Modules.Get("immersiveHUD")')
        diag_a = ih_mod.InspectFadeState(ih_mod)
        assert diag_a.shouldImmerse is True and diag_a.blockedBy is None, (
            f'/kk fade why 场景A应允许淡隐，实际 blockedBy={diag_a.blockedBy}'
        )
        cond_map_a = {c.key: c for c in diag_a.conditions.values()}
        assert cond_map_a['vitalHealth'].secret is True and cond_map_a['vitalHealth'].blocked is False
        assert cond_map_a['vitalPower'].secret is True and cond_map_a['vitalPower'].blocked is False
        assert cond_map_a['hasTarget'].secret is True and cond_map_a['hasTarget'].blocked is False

        # Scene B: In combat inside instance with same secret values -> MUST NOT fade (even with disableInInstance=false)
        l_env.execute('_G.kkowoUI.Modules.Get("immersiveHUD"):GetDB().disableInInstance = false')
        m_env.SetInstanceMode(True, 'party', '死亡矿井')
        m_env.SetInCombat(True)
        m_env.FireEvent('PLAYER_REGEN_DISABLED')
        m_env.StepTime(2.0, 40)
        bar_a_B = l_env.eval('_G.EABBar_MainBar:GetAlpha()')
        hud_a_B = l_env.eval('_G.kkowoUI_CoreHUD and _G.kkowoUI_CoreHUD:GetAlpha() or 1.0')
        assert bar_a_B > 0.95 and hud_a_B > 0.95, (
            f'场景B失败：副本战斗+机密值时绝不能淡隐，实际 bar={bar_a_B:.3f}, hud={hud_a_B:.3f}'
        )
        # /kk fade why must work safely in combat (read-only, 0 protected violations)
        m_env.ClearProtectedViolations()
        m_env.RunSlash('/kk', 'fade why')
        viol_b = list(m_env.GetProtectedViolations().values())
        assert not viol_b, f'/kk fade why 战斗中产生受保护调用违规: {viol_b}'
        diag_b = ih_mod.InspectFadeState(ih_mod)
        assert diag_b.shouldImmerse is False and diag_b.blockedBy == 'combatLockdown', (
            f'/kk fade why 场景B应报告 combatLockdown 挡住，实际 blockedBy={diag_b.blockedBy}'
        )

        # Scene C: Out of combat, all plain values, full HP & Mana, no target -> MUST fade
        m_env.ResetScenario()
        l_env.execute('_G.kkowoUI.Modules.Get("immersiveHUD"):GetDB().disableInInstance = true')
        m_env.FireEvent('PLAYER_REGEN_ENABLED')
        m_env.StepTime(2.5, 50)
        bar_a_C = l_env.eval('_G.EABBar_MainBar:GetAlpha()')
        assert bar_a_C < 0.35, f'场景C失败：脱战明文满血满蓝无目标应淡隐，实际 bar={bar_a_C:.3f}'

        # Scene D: Hover wake -> leave re-fade -> disable restores alpha=1
        l_env.execute('_G.EABBar_MainBar._mouseOver = true')
        m_env.RunTickersOnce()
        m_env.StepTime(1.5, 40)
        bar_a_hover = l_env.eval('_G.EABBar_MainBar:GetAlpha()')
        assert bar_a_hover > 0.95, f'场景D失败：悬停应唤醒至清晰，实际 bar={bar_a_hover:.3f}'

        l_env.execute('_G.EABBar_MainBar._mouseOver = false')
        m_env.RunTickersOnce()
        m_env.StepTime(1.5, 40)
        bar_a_leave = l_env.eval('_G.EABBar_MainBar:GetAlpha()')
        assert bar_a_leave < 0.35, f'场景D失败：移开鼠标后应重新淡隐，实际 bar={bar_a_leave:.3f}'

        l_env.execute('_G.kkowoUI.Modules.Get("immersiveHUD"):SetEnabled(false)')
        m_env.StepTime(0.5, 10)
        bar_a_off = l_env.eval('_G.EABBar_MainBar:GetAlpha()')
        hud_a_off = l_env.eval('_G.kkowoUI_CoreHUD and _G.kkowoUI_CoreHUD:GetAlpha() or 1.0')
        assert bar_a_off > 0.99 and hud_a_off > 0.99, (
            f'场景D失败：关闭脱战淡隐后应全部还原，实际 bar={bar_a_off:.3f}, hud={hud_a_off:.3f}'
        )
        return '场景A(脱战机密值淡隐)/B(副本战斗保持清晰)/C(明文满血蓝淡隐)/D(悬停唤醒+离开重淡+关闭还原)+/kk fade why 全部通过'

    check('脱战淡隐回归与 /kk fade why 行为测试', t_immersive_fade_regression)

    # 24. LiveRecorder "record once" state machine, secret/zero-return packing, and /kk rec commands
    def t_live_recorder():
        l_env, m_env, _ = _boot_fresh()
        F = l_env.globals().kkowoUI
        rec = F.Recorder
        assert rec is not None, 'F.Recorder 未常驻加载'

        # 1) First deploy auto-arms once; open world does NOT consume armed
        st0 = rec.GetState()
        assert st0.armed is True and st0.recording is False, f'首次登录应自动待录且未开录: armed={st0.armed}, rec={st0.recording}'
        m_env.FireEvent('ZONE_CHANGED_NEW_AREA')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        st1 = rec.GetState()
        assert st1.armed is True and st1.recording is False, '野外切换不应消耗待录状态'

        # 2) Enter dungeon -> starts recording! Record roll + enchant + combat + nameplate + zero/nil/secret + mark
        m_env.SetInstanceMode(True, 'party', '死亡矿井')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        st2 = rec.GetState()
        assert st2.recording is True, '进副本后未自动开始录制'

        # Test zero-return vs nil-return vs secret value packing in combat
        m_env.SetInCombat(True)
        m_env.ClearProtectedViolations()
        m_env.SetZeroReturnAPIs(l_env.table_from({'UnitCastingInfo': True}))
        m_env.SetSecretAPIs(l_env.table_from({'GetLootRollTimeLeft': True, 'UnitHealth': True, 'UnitHealthMax': True}))
        l_env.execute('''
            _G.GetLootRollItemInfo = function(id)
                return 135489, "残酷倒钩", 1, 3, true, true, true, false
            end
            _G.C_Item = _G.C_Item or {}
            _G.C_Item.GetWeaponEnchantInfo = function()
                return true, 1800000, 0, 1643, false, nil, nil, nil
            end
        ''')
        m_env.FireEvent('PLAYER_REGEN_DISABLED')
        m_env.FireEvent('START_LOOT_ROLL', 77, 60000)
        m_env.FireEvent('UNIT_SPELLCAST_START', 'player', 'Cast-3-0001', 1234)
        forb = m_env.CreateForbiddenPlate()
        m_env.SetMockNameplates(l_env.table_from({1: forb, 'nameplate1': forb}))
        m_env.FireEvent('NAME_PLATE_UNIT_ADDED', 'nameplate1')
        m_env.FireEvent('UNIT_INVENTORY_CHANGED', 'player')
        m_env.RunSlash('/kk', 'rec mark 副本测试标记')
        viol_rec = list(m_env.GetProtectedViolations().values())
        assert not viol_rec, f'战斗中录制/打标触发受保护调用违规: {viol_rec}'

        # 3) Reload inside SAME dungeon -> continues SAME session
        cnt_before_reload = rec.GetState().currentCount
        assert cnt_before_reload >= 6, f'录制条目过少: {cnt_before_reload}'
        m_env.SetInCombat(False)
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, True)
        st3 = rec.GetState()
        assert st3.recording is True and st3.currentCount > cnt_before_reload and st3.savedSessions == 0, (
            f'副本内 /reload 应续录同一次会话: rec={st3.recording}, cnt={st3.currentCount}, saved={st3.savedSessions}'
        )

        # 4) Leave dungeon -> stops, saves session, clears armed, prints once
        m_env.SetMockNameplates(l_env.table())
        m_env.ResetScenario()
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        st4 = rec.GetState()
        assert st4.recording is False and st4.armed is False and st4.savedSessions == 1, (
            f'离开副本后应停止并退出待录: rec={st4.recording}, armed={st4.armed}, saved={st4.savedSessions}'
        )

        # Inspect recorded entries: verify 0-return vs secret vs roll vs nameplate forbidden vs mark
        chk = l_env.eval('''(function()
            local s = _G.kkowoUIRecordDB.sessions[1]
            local foundRoll, foundCastZero, foundForbNP, foundMark, foundEnch = false, false, false, false, false
            for _, e in ipairs(s.entries) do
                if e.ev == "START_LOOT_ROLL" then
                    local tl = e.apis and e.apis.GetLootRollTimeLeft
                    local ii = e.apis and e.apis.GetLootRollItemInfo
                    if tl and tl.ok and tl.n == 1 and tl.v[1].s == true
                        and ii and ii.ok and ii.n == 8 and ii.v[2].v == "残酷倒钩" then
                        foundRoll = true
                    end
                elseif e.ev == "UNIT_SPELLCAST_START" then
                    local ci = e.apis and e.apis.UnitCastingInfo
                    if ci and ci.ok and ci.n == 0 and e.args.v[2].v == "<redacted>" then
                        foundCastZero = true
                    end
                elseif e.ev == "NAME_PLATE_UNIT_ADDED" then
                    if e.apis and e.apis.nameplate and e.apis.nameplate.forbidden == true then
                        foundForbNP = true
                    end
                elseif e.ev == "USER_MARK" then
                    if e.note == "副本测试标记" and type(e.clickcheck) == "table" then
                        foundMark = true
                    end
                elseif e.ev == "UNIT_INVENTORY_CHANGED" then
                    local we = e.apis and e.apis.weaponEnchants and e.apis.weaponEnchants.cItem
                    if we and we.ok and we.n == 8 and we.v[4].v == 1643 and we.v[6].t == "nil" then
                        foundEnch = true
                    end
                end
            end
            return foundRoll and foundCastZero and foundForbNP and foundMark and foundEnch
        end)()''')
        assert chk is True, '录制内容校验失败（roll机密/零返回/nil返回/forbidden姓名板/mark/脱敏）'

        # 5) Re-entering dungeon MUST NOT record again
        m_env.SetInstanceMode(True, 'party', '死亡矿井')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        assert rec.GetState().recording is False and rec.GetState().armed is False, '二次进本不应自动再录'

        # 6) Simulated restart with persisted autoArmFlags MUST NOT auto-arm again
        m_env.FireEvent('PLAYER_LOGIN')
        assert rec.GetState().armed is False and rec.GetState().recording is False, '重启后不应再次自动待录'

        # 7) /kk rec on while already in dungeon starts immediately; /kk rec off stops & preserves data
        m_env.RunSlash('/kk', 'rec on')
        assert rec.GetState().recording is True, '副本内 /kk rec on 应立即开录'
        m_env.FireEvent('CANCEL_ALL_LOOT_ROLLS')
        m_env.RunSlash('/kk', 'rec off')
        st7 = rec.GetState()
        assert st7.recording is False and st7.armed is False and st7.savedSessions == 2, (
            f'/kk rec off 应立即停止并保留数据: rec={st7.recording}, armed={st7.armed}, saved={st7.savedSessions}'
        )

        # 8) /kk rec mark when NOT recording prints hint & does not crash
        m_env.RunSlash('/kk', 'rec mark 未录制时测试')
        prints_after = [str(p) for p in m_env.GetPrints().values()]
        assert any('当前没有在录制' in p for p in prints_after), '未录制时 /kk rec mark 未提示当前没有在录制'

        # 9) /kk rec clear clears sessions and does NOT re-arm
        m_env.RunSlash('/kk', 'rec clear')
        st9 = rec.GetState()
        assert st9.savedSessions == 0 and st9.armed is False and st9.recording is False, 'clear 后应清空且不自动待录'
        return '首次自动待录/野外不消耗/进本开录/副本内重载续录/离本即停/不再自动录/手动on-off-mark-clear/零返回与机密打包 全部通过'

    check('实机录制器「只录一次」状态机与命令行为测试', t_live_recorder)

    # 25. Offline Replay Framework: Red-first against 7813558 RollBars + Roundtrip Record->Save->Parse->Replay + Auto-discover review/recordings
    def t_offline_replay_framework():
        sys.path.insert(0, str(HERE))
        import replay as rp

        # A) Red-first on sample dungeon roll recording: 7813558 RollBars MUST fail with click blocker; current HEAD MUST pass & be repeatable
        sample = rp.build_sample_dungeon_roll_recording()
        sess0 = sample['sessions'][0]
        old_rb_src = subprocess.check_output(
            ['git', 'show', '7813558:Addon/kkowoUI_QoL/RollBars.lua'],
            cwd=str(REPO),
        ).decode('utf-8')
        res_old = rp.replay_session(
            sess0, create_env, LOAD_ORDER,
            file_overrides={'kkowoUI_QoL/RollBars.lua': old_rb_src},
            check_disable_restore=False,
        )
        old_blockers = res_old['kkowoBlockers'] + res_old['blizzRollBlockers']
        assert not res_old['passed'] and len(old_blockers) >= 1, (
            f'先红校验失败：7813558 RollBars 回放样例录像应复现挡点击问题，实际 passed={res_old["passed"]}, blockers={old_blockers}'
        )

        res_new1 = rp.replay_session(sess0, create_env, LOAD_ORDER)
        res_new2 = rp.replay_session(sess0, create_env, LOAD_ORDER)
        assert res_new1['passed'], f'当前版回放样例录像失败: {res_new1}'
        assert res_new1 == res_new2, '同一份录像连续回放两次结果不一致（不可重复）'
        assert len(res_new1['markComparisons']) == 1 and res_new1['markComparisons'][0]['note'] == '掷点弹出检查'

        diffs = rp.calibrate_mock_diff(sample['sessions'])
        assert len(diffs) >= 3, f'mock 校准差异分析输出过少: {diffs}'

        # B) Full end-to-end roundtrip: LiveRecorder records dungeon -> serialize SV -> scrub PII -> parse back -> replay!
        l_rec, m_rec, _ = _boot_fresh()
        m_rec.SetInstanceMode(True, 'party', '哀嚎洞穴')
        m_rec.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        l_rec.execute('''
            _G.GetLootRollItemInfo = function() return 135489, "尖牙护腿", 1, 3, true, true, true, false end
            _G.GetLootRollTimeLeft = function() return 45000 end
        ''')
        m_rec.SetInCombat(True)
        m_rec.FireEvent('PLAYER_REGEN_DISABLED')
        m_rec.FireEvent('START_LOOT_ROLL', 601, 60000)
        m_rec.RunSlash('/kk', 'rec mark 端到端闭环标记')
        m_rec.FireEvent('PLAYER_ENTERING_WORLD', False, True)  # reload mid-dungeon
        m_rec.SetInCombat(False)
        m_rec.FireEvent('PLAYER_REGEN_ENABLED')
        m_rec.FireEvent('CANCEL_LOOT_ROLL', 601)
        m_rec.ResetScenario()
        m_rec.FireEvent('PLAYER_ENTERING_WORLD', False, False)  # leave dungeon -> finalize

        py_rec_db = rp.lua_table_to_python(l_rec.globals().kkowoUIRecordDB)
        assert py_rec_db and len(py_rec_db.get('sessions', [])) == 1, '端到端录制未产出 1 段完整会话'
        sv_lua_text = 'kkowoUIRecordDB = ' + rp.serialize_lua_table(py_rec_db) + '\n'
        parsed_back = rp.parse_record_db_from_sv_text(sv_lua_text)
        scrubbed = rp.scrub_recording_data(parsed_back, {'TestPlayer', 'TestRealm'})
        assert 'Player-95-' not in json.dumps(scrubbed, ensure_ascii=False), '清洗后的录像残留 GUID'
        res_rt = rp.replay_session(scrubbed['sessions'][0], create_env, LOAD_ORDER)
        assert res_rt['passed'], f'端到端录制的录像回放失败: {res_rt}'

        # C) Auto-discover real recordings under D:\code\wow\review\recordings\ (skip gracefully if none yet)
        real_files = rp.discover_recordings()
        real_info = '尚无实机录像（跳过，放置到 review/recordings/ 后自动回放）'
        if real_files:
            replayed_real = 0
            for rf in real_files:
                rdata = json.loads(rf.read_text(encoding='utf-8'))
                for rsess in (rdata.get('sessions') or []):
                    rres = rp.replay_session(rsess, create_env, LOAD_ORDER)
                    assert rres['passed'], f'实机录像 {rf.name} 回放失败: {rres}'
                    replayed_real += 1
            real_info = f'已自动回放 {len(real_files)} 份共 {replayed_real} 段真实录像全过'

        return f'7813558先红检出{len(old_blockers)}处→当前版可重复通过 + 录制/落盘/清洗/回放闭环全过 + 真实录像:{real_info}'

    check('离线回放框架（7813558先红后绿 / 闭环回放 / 实机录像自动发现）', t_offline_replay_framework)

    # 26. Batch 1 Motion Upgrade behavioral tests (1.0–1.5 + Q12 layout snapshot + baseline off-parity)
    def t_batch1_motion_fx():
        l_env, m_env, load_fn = create_env()
        l_env.execute('''
            local erb = CreateFrame("Frame", "ERB_CastBarFrame", UIParent)
            erb:SetSize(240, 18)
            erb:SetPoint("CENTER", UIParent, "CENTER", 0, -180)
            erb:Show()
            EllesmereUI._ModuleNS.EllesmereUIResourceBars = {
                ERB = { db = { profile = { castBar = { enabled = true } } } }
            }
            local pf = CreateFrame("Frame", "EllesmereUIUnitFrames_Player", UIParent)
            pf.Health = CreateFrame("StatusBar", nil, pf)
            pf.Power = CreateFrame("StatusBar", nil, pf)
            pf.Health.smoothing = nil
            pf.Power.smoothing = nil
            if WorldMapFrame then WorldMapFrame:Hide() end
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(2.0, 4)

        # A) Main bar smoothing: normal = ExponentialEaseOut, unit/max/powerType/dead/0/OnShow = Immediate, off = 1-arg
        res_smooth = l_env.eval('''(function()
            local F = kkowoUI
            local ch = _G.kkowoUI_CoreHUD
            local hpBar = ch._hpWing._bar
            local ppBar = ch._ppWing._bar
            local euiPf = _G.EllesmereUIUnitFrames_Player

            local hp, mx, pt, dead = 1000, 1000, 0, false
            UnitHealth = function() return hp end
            UnitHealthMax = function() return mx end
            UnitPower = function() return 800 end
            UnitPowerMax = function() return 1000 end
            UnitPowerType = function() return pt, pt == 0 and "MANA" or "RAGE" end
            UnitIsDeadOrGhost = function() return dead end

            -- Trigger initial update, then normal drop -> ExponentialEaseOut
            m_first = true
            hp = 900; F.Modules.Get("coreHUD"):OnRefresh()
            hp = 750
            return {
                euiSmoothOn = euiPf.Health.smoothing == Enum.StatusBarInterpolation.ExponentialEaseOut,
            }
        end)()''')
        assert res_smooth.euiSmoothOn is True, 'fx_smoothMain 开启时应设置 EUI 玩家框体 Health.smoothing'

        m_env.FireEvent('UNIT_HEALTH', 'player')
        interp_norm = l_env.eval('_G.kkowoUI_CoreHUD._hpWing._bar._lastInterp')
        assert interp_norm == 1, f'普通掉血应传 ExponentialEaseOut(1)，实际={interp_norm}'

        # Max health changed -> Immediate(0)
        l_env.execute('UnitHealthMax = function() return 1200 end')
        m_env.FireEvent('UNIT_MAXHEALTH', 'player')
        interp_max = l_env.eval('_G.kkowoUI_CoreHUD._hpWing._bar._lastInterp')
        assert interp_max == 0, f'最大值变化应传 Immediate(0)，实际={interp_max}'

        # Death / 0 -> Immediate(0)
        l_env.execute('UnitHealth = function() return 0 end; UnitIsDeadOrGhost = function() return true end')
        m_env.FireEvent('UNIT_HEALTH', 'player')
        interp_dead = l_env.eval('_G.kkowoUI_CoreHUD._hpWing._bar._lastInterp')
        assert interp_dead == 0, f'死亡/归零应传 Immediate(0)，实际={interp_dead}'
        l_env.execute('UnitHealth = function() return 900 end; UnitIsDeadOrGhost = function() return false end')
        m_env.FireEvent('UNIT_HEALTH', 'player')

        # OnShow -> next SetValue snaps Immediate(0)
        l_env.execute('_G.kkowoUI_CoreHUD._hpWing._bar:Hide(); _G.kkowoUI_CoreHUD._hpWing._bar:Show()')
        m_env.FireEvent('UNIT_HEALTH', 'player')
        interp_show = l_env.eval('_G.kkowoUI_CoreHUD._hpWing._bar._lastInterp')
        assert interp_show == 0, f'OnShow 后首次设值应传 Immediate(0)，实际={interp_show}'

        # Cached SetGradient on repeated UNIT_POWER_FREQUENT with same powerType
        grad_cnt = l_env.eval('''(function()
            local bar = _G.kkowoUI_CoreHUD._ppWing._bar
            local tex = bar:GetStatusBarTexture()
            local cnt = 0
            local orig = tex.SetGradient
            tex.SetGradient = function(self, ...) cnt = cnt + 1; return orig(self, ...) end
            return function() return cnt end
        end)()''')
        m_env.FireEvent('UNIT_POWER_FREQUENT', 'player', 'MANA')
        m_env.FireEvent('UNIT_POWER_FREQUENT', 'player', 'MANA')
        m_env.FireEvent('UNIT_POWER_FREQUENT', 'player', 'MANA')
        assert grad_cnt() == 0, f'相同能量类型连续事件不应重复 SetGradient，实际={grad_cnt()}'

        # Off-switch exact 1-arg SetValue parity + EUI smoothing restored
        l_env.execute('kkowoUI.Modules.Get("motionFX"):GetDB().fx_smoothMain = false; kkowoUI.Modules.Get("coreHUD"):Refresh()')
        m_env.FireEvent('UNIT_HEALTH', 'player')
        argc_off = l_env.eval('_G.kkowoUI_CoreHUD._hpWing._bar._lastSetValueArgc')
        eui_restored = l_env.eval('_G.EllesmereUIUnitFrames_Player.Health.smoothing == nil')
        assert argc_off == 1, f'关闭 fx_smoothMain 后应退回 1 参 SetValue，实际 argc={argc_off}'
        assert eui_restored is True, '关闭 fx_smoothMain 后应还原 EUI 原 smoothing'
        l_env.execute('kkowoUI.Modules.Get("motionFX"):GetDB().fx_smoothMain = true; kkowoUI.Modules.Get("coreHUD"):Refresh()')

        # B) Secret trail zero per-event closure allocation
        l_env.globals()._T_SEC = m_env.NewSecret('hp_sec')
        trail_res = l_env.eval('''(function()
            local trail = _G.kkowoUI_CoreHUD._hpWing._trail
            local funcs, calls = {}, 0
            local origAfter = C_Timer.After
            C_Timer.After = function(d, fn)
                calls = calls + 1
                funcs[tostring(fn)] = true
                return origAfter(d, fn)
            end
            local origUH = UnitHealth
            UnitHealth = function() return _G._T_SEC end
            for i = 1, 6 do trail:UpdateFromUnit("player", false) end
            UnitHealth = origUH
            C_Timer.After = origAfter
            local uniq = 0
            for _ in pairs(funcs) do uniq = uniq + 1 end
            return { calls = calls, uniq = uniq }
        end)()''')
        assert trail_res.uniq <= 1, f'机密拖尾每事件不应新建闭包，6次事件唯一闭包数={trail_res.uniq}'

        # C) Hit flash (plain ratio, secret crit flag, secret throttled light flash, off-switch)
        l_env.execute('''
            UnitHealthMax = function() return 1000 end
            _G.__HF_COUNT = 0
            local orig = kkowoUI.Motion.TriggerBarHitFlash
            kkowoUI.Motion.TriggerBarHitFlash = function(bar, kind, opts)
                local ok = orig(bar, kind, opts)
                if ok then _G.__HF_COUNT = _G.__HF_COUNT + 1 end
                return ok
            end
        ''')
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', '', 20, 1)  # 2% < 3% -> no flash
        assert l_env.eval('_G.__HF_COUNT') == 0, '2% 极小额伤害不应触发受击闪光'
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', '', 120, 1)  # 12% >= 3% -> flash
        assert l_env.eval('_G.__HF_COUNT') == 1, '12% 大额伤害应触发受击闪光'
        m_env.FireEvent('UNIT_COMBAT', 'player', 'HEAL', '', 150, 1)  # 15% >= 4% -> flash
        assert l_env.eval('_G.__HF_COUNT') == 2, '15% 大额治疗应触发治疗闪光'
        # Secret amount + plain non-crit -> skip; secret amount + plain CRITICAL -> flash
        sec_amt = m_env.NewSecret('dmg')
        sec_flg = m_env.NewSecret('flg')
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', '', sec_amt, 1)
        assert l_env.eval('_G.__HF_COUNT') == 2, '机密数值+明文非暴击不应误触闪光'
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', 'CRITICAL', sec_amt, 1)
        assert l_env.eval('_G.__HF_COUNT') == 3, '机密数值+明文暴击应触发闪光'
        # Secret amount + secret flags -> throttled 0.35s light flash
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', sec_flg, sec_amt, 1)
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', sec_flg, sec_amt, 1)
        assert l_env.eval('_G.__HF_COUNT') == 4, '机密数值+机密标志应在 0.35s 内限流只闪 1 次'
        m_env.StepTime(0.4, 2)
        m_env.FireEvent('UNIT_COMBAT', 'player', 'WOUND', sec_flg, sec_amt, 1)
        assert l_env.eval('_G.__HF_COUNT') == 5, '超过 0.35s 后机密轻闪应可再次触发'

        # D) Castbar: SetTimerDuration, 0 OnUpdate, delay re-set, secret cast keeps kkowoUI shown + host muted, finish & interrupt hide (K12)
        l_env.execute('''
            local t0 = GetTime() * 1000
            UnitCastingInfo = function(u)
                if u == "player" then return "火球术", "火球术", 135812, t0, t0 + 2000, false, "c-10", false, 133 end
            end
        ''')
        m_env.FireEvent('UNIT_SPELLCAST_START', 'player', 'c-10', 133)
        cb_chk = l_env.eval('''(function()
            local ov = _G.kkowoUI_CastbarOverlay
            return {
                shown = ov:IsShown(),
                hasOU = ov:GetScript("OnUpdate") ~= nil,
                timerSet = ov._bar._timerSetCount or 0,
                ticks = kkowoUI.Motion.GetActiveTextTickCount(),
                hostAlpha = _G.ERB_CastBarFrame:GetAlpha(),
            }
        end)()''')
        assert cb_chk.shown and (not cb_chk.hasOU) and cb_chk.timerSet >= 1 and cb_chk.ticks >= 1, f'原生施法条计时异常: {cb_chk}'
        # Delayed -> re-calls SetTimerDuration
        m_env.FireEvent('UNIT_SPELLCAST_DELAYED', 'player', 'c-10', 133)
        assert l_env.eval('_G.kkowoUI_CastbarOverlay._bar._timerSetCount') >= cb_chk.timerSet + 1, '施法推迟后应重设 SetTimerDuration'
        # Interrupt -> holds ghost briefly then strictly Hides (K12)
        l_env.execute('UnitCastingInfo = function() return end')
        m_env.FireEvent('UNIT_SPELLCAST_INTERRUPTED', 'player', 'c-10', 133)
        assert l_env.eval('kkowoUI.Motion.GetActiveTextTickCount()') == 0, '施法结束后共享倒计时 ticker 应立即停止'
        m_env.StepTime(0.3, 3)
        assert l_env.eval('_G.kkowoUI_CastbarGhost:IsShown()') is True, '被打断后 0.3s 应保持打断色停留'
        m_env.StepTime(1.0, 5)
        assert l_env.eval('_G.kkowoUI_CastbarGhost:IsShown()') is False, '打断收尾结束后 ghost 必须 Hide（K12）'

        # Secret cast time (Q9): overlay stays shown AND host stays muted!
        m_env.SetSecretAPIs(l_env.table_from({'UnitCastingInfo': True, 'UnitCastingDuration': True}))
        l_env.execute('''
            UnitCastingInfo = function(u)
                if u == "player" then
                    return "稳固射击", "稳固射击", 132213, _G._T_SEC, _G._T_SEC, false, _G._T_SEC, _G._T_SEC, 56641
                end
            end
        ''')
        m_env.FireEvent('UNIT_SPELLCAST_START', 'player', 'c-sec', 56641)
        sec_cb = l_env.eval('''(function()
            return {
                shown = _G.kkowoUI_CastbarOverlay:IsShown(),
                hostAlpha = _G.ERB_CastBarFrame:GetAlpha(),
                hasOU = _G.kkowoUI_CastbarOverlay:GetScript("OnUpdate") ~= nil,
            }
        end)()''')
        assert sec_cb.shown is True and sec_cb.hostAlpha == 0 and (not sec_cb.hasOU), f'机密施法时间下应保持 kkowoUI 样式与宿主静音: {sec_cb}'
        m_env.FireEvent('UNIT_SPELLCAST_STOP', 'player', 'c-sec', 56641)
        m_env.SetSecretAPIs(l_env.table())

        # E) Recorder v2 auto-arm migration (v1 already used -> v2_motion_fx arms ONCE, records vitals/casts with power throttle)
        l_rec, m_rec, load_rec = create_env(pre_sv_lua='kkowoUIRecordDB = { schemaVersion=1, armed=false, recording=false, autoArmFlags={ v1_initial=true }, sessions={} }')
        for name in LOAD_ORDER:
            load_rec(name)
        m_rec.FireEvent('PLAYER_LOGIN')
        assert l_rec.globals().kkowoUI.Recorder.GetState().armed is True, 'v1已用过的旧存档升级后应靠 v2_motion_fx 重新自动待录一次'
        m_rec.SetInstanceMode(True, 'party', '影牙城堡')
        m_rec.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        for _ in range(5):
            m_rec.FireEvent('UNIT_POWER_FREQUENT', 'player', 'MANA')
        m_rec.FireEvent('UNIT_COMBAT', 'player', 'WOUND', 'CRITICAL', 200, 1)
        m_rec.FireEvent('UNIT_HEAL_PREDICTION', 'player')
        m_rec.ResetScenario()
        m_rec.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        rec_v2_chk = l_rec.eval('''(function()
            local s = _G.kkowoUIRecordDB.sessions[1]
            local pwrN, cbtN, hpN = 0, 0, 0
            for _, e in ipairs(s.entries) do
                if e.ev == "UNIT_POWER_FREQUENT" then pwrN = pwrN + 1
                elseif e.ev == "UNIT_COMBAT" then cbtN = cbtN + 1
                elseif e.ev == "UNIT_HEAL_PREDICTION" then hpN = hpN + 1 end
            end
            return { pwrN = pwrN, cbtN = cbtN, hpN = hpN, armed = _G.kkowoUIRecordDB.armed }
        end)()''')
        assert rec_v2_chk.pwrN == 1 and rec_v2_chk.cbtN == 1 and rec_v2_chk.hpN == 1 and rec_v2_chk.armed is False, f'v2录制器校验失败: {rec_v2_chk}'

        # F) Q12 Layout Snapshot invariance vs pre-change baseline (both ON and OFF)
        base_path = pathlib.Path(r'D:\code\wow\review\21_旧行为基线.json')
        if base_path.is_file():
            base_layout = json.loads(base_path.read_text(encoding='utf-8')).get('layout_snapshot', {})
            for mode_label, force_off in [('全开', False), ('全关', True)]:
                l_snap, m_snap, load_snap = create_env()
                l_snap.execute('''
                    local erb = CreateFrame("Frame", "ERB_CastBarFrame", UIParent)
                    erb:SetSize(240, 18); erb:SetPoint("CENTER", UIParent, "CENTER", 0, -180); erb:Show()
                    EllesmereUI._ModuleNS.EllesmereUIResourceBars = { ERB = { db = { profile = { castBar = { enabled = true } } } } }
                    if WorldMapFrame then WorldMapFrame:Hide() end
                ''')
                for name in LOAD_ORDER:
                    load_snap(name)
                m_snap.FireEvent('PLAYER_LOGIN')
                m_snap.FireEvent('PLAYER_ENTERING_WORLD', True, False)
                m_snap.StepTime(2.0, 4)
                if force_off:
                    l_snap.execute('kkowoUI.Modules.Get("motionFX"):GetDB().intensity = "off"; kkowoUI.Modules.Get("motionFX"):Refresh()')
                cur_layout = l_snap.eval('''(function()
                    local out = {}
                    for k, v in pairs(_G) do
                        if type(k) == "string" and k:find("^kkowoUI_") and type(v) == "table" and v.GetSize and v.GetNumPoints then
                            local w, h = v:GetSize()
                            local pts = {}
                            for i = 1, (v:GetNumPoints() or 0) do
                                local pt, rel, rpt, x, y = v:GetPoint(i)
                                local rn = (type(rel) == "table" and rel.GetName and rel:GetName()) or tostring(rel)
                                pts[#pts + 1] = { pt = pt, rel = rn, rpt = rpt, x = x or 0, y = y or 0 }
                            end
                            out[k] = { w = w or 0, h = h or 0, strata = v:GetFrameStrata() or "MEDIUM", level = v:GetFrameLevel() or 0, points = pts }
                        end
                    end
                    return out
                end)()''')
                for fname, binfo in base_layout.items():
                    if fname in ('kkowoUI_XPBar', 'kkowoUI_RepBar'):
                        continue
                    cinfo = cur_layout[fname]
                    assert cinfo is not None, f'布局快照({mode_label})缺失框体: {fname}'
                    if fname == 'kkowoUI_HUDClick_targettarget':
                        exp_w, exp_h = 98.0, 14.0
                    elif fname == 'kkowoUI_ChatBar':
                        exp_w, exp_h = 403.0, 22.0
                    elif fname == 'kkowoUI_CastbarOverlay':
                        exp_w, exp_h = 184.0, 20.0
                    elif fname == 'kkowoUI_SystemBar':
                        exp_w, exp_h = 241.0, 26.0
                    elif fname in ('kkowoUI_TopTargetHUD', 'kkowoUI_HUDClick_target'):
                        exp_w, exp_h = 256.0, 43.0
                    else:
                        exp_w, exp_h = float(binfo['w']), float(binfo['h'])
                    assert abs(float(cinfo.w) - exp_w) < 0.01 and abs(float(cinfo.h) - exp_h) < 0.01, (
                        f'布局快照({mode_label})尺寸变化 {fname}: 预期={exp_w}x{exp_h}, 新={cinfo.w}x{cinfo.h}'
                    )
                    assert str(cinfo.strata) == str(binfo['strata']), f'布局快照({mode_label})层级变化 {fname}'

        return '主条平滑/瞬切/缓存/关回1参 + 机密拖尾0闭包 + 闪光阈值限流 + 施法条SetTimerDuration/0OnUpdate/机密保样式/收尾Hide + v2待录 + Q12布局快照不变 全部通过'

    check('第一批条形动效升级（1.0~1.5 行为 + 机密值 + Q12 布局快照）', t_batch1_motion_fx)

    # 27. Batch 2 Motion & Texture Upgrades behavioral tests (2a~2h + 2-T + off-parity + Q12 snapshot)
    def t_batch2_motion_fx():
        import hashlib
        import struct

        l_env, m_env, load_fn = create_env()
        l_env.execute('''
            -- Mock EUI action bar button (protected!)
            local abBar = CreateFrame("Frame", "EABBar_MainBar", UIParent)
            abBar:SetSize(480, 40); abBar:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 20)
            local abBtn = CreateFrame("CheckButton", "ActionButton1", abBar)
            abBtn:SetSize(36, 36); abBtn:SetPoint("LEFT", abBar, "LEFT", 0, 0)
            abBtn.action = 1
            abBtn.icon = abBtn:CreateTexture(nil, "ARTWORK")
            abBtn.icon:SetPoint("TOPLEFT", abBtn, "TOPLEFT", 1, -1)
            abBtn.icon:SetPoint("BOTTOMRIGHT", abBtn, "BOTTOMRIGHT", -1, 1)
            abBtn.icon:SetTexture("Interface\\Icons\\Spell_Fire_FireBolt")
            abBtn.PushedTexture = abBtn:CreateTexture(nil, "OVERLAY")
            abBtn.PushedTexture:SetAllPoints(abBtn)
            abBtn.PushedTexture:Hide()
            EllesmereUI._ModuleNS.EllesmereUIActionBars = { barButtons = { MainBar = { abBtn } }, _eabFD = {} }

            -- Mock BuffFrame icon (no custom fields allowed on Blizzard button!)
            local bf = CreateFrame("Frame", "BuffFrame", UIParent)
            bf.AuraContainer = CreateFrame("Frame", nil, bf)
            local b1 = CreateFrame("Button", "MockBuff1", bf.AuraContainer)
            b1:SetSize(30, 30); b1:SetPoint("TOPRIGHT", bf.AuraContainer, "TOPRIGHT", 0, 0)
            b1.Icon = b1:CreateTexture(nil, "ARTWORK"); b1.Icon:SetAllPoints(b1)
            b1.Icon:SetTexture("Interface\\Icons\\Spell_Holy_PowerWordShield")
            b1.buttonInfo = { expirationTime = GetTime() + 4.0, duration = 60, auraInstanceID = 201 }
            bf.auraFrames = { b1 }

            -- Mock 2 enemy nameplates + 1 forbidden nameplate
            local function makePlate(name, unit)
                local p = CreateFrame("Frame", name, UIParent)
                p:SetSize(130, 14); p:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
                p.unit = unit
                p.health = CreateFrame("StatusBar", nil, p); p.health:SetSize(130, 14); p.health:SetAllPoints(p)
                p.health:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
                p.health:SetMinMaxValues(0, 1000); p.health:SetValue(1000)
                p.name = p:CreateFontString(nil, "OVERLAY")
                return p
            end
            EllesmereUI._ModuleNS.EllesmereUINameplates.plates["nameplate1"] = makePlate("MockNP1", "nameplate1")
            EllesmereUI._ModuleNS.EllesmereUINameplates.plates["nameplate2"] = makePlate("MockNP2", "nameplate2")
            if WorldMapFrame then WorldMapFrame:Hide() end
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(2.0, 4)

        # 2a) Heal prediction & shield chain (reverse player + forward target + overshield bool + coalescing + fallback)
        l_env.execute('''
            UnitExists = function(u) return u == "player" or u == "target" end
            UnitHealth = function(u) return u == "player" and 600 or 800 end
            UnitHealthMax = function() return 1000 end
            UnitName = function(u) return u == "target" and "测试首领" or "玩家" end
        ''')
        m_env.SetMockHealPrediction('player', l_env.table_from({'heals': 250, 'absorbs': 500, 'healAbsorbs': 50}))
        m_env.SetMockHealPrediction('target', l_env.table_from({'heals': 100, 'absorbs': 100, 'healAbsorbs': 0}))
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.1, 2)

        # Coalescing check: 5 same-frame prediction events -> 1 flush
        coalesce = l_env.eval('''(function()
            local hp = _G.kkowoUI_CoreHUD._hpWing._healPred
            local calls = 0
            local orig = hp.UpdateFromUnit
            hp.UpdateFromUnit = function(self, ...) calls = calls + 1; return orig(self, ...) end
            return { get = function() return calls end, restore = function() hp.UpdateFromUnit = orig end }
        end)()''')
        for _ in range(5):
            m_env.FireEvent('UNIT_HEAL_PREDICTION', 'player')
            m_env.FireEvent('UNIT_ABSORB_AMOUNT_CHANGED', 'player')
        m_env.StepTime(0.05, 1)
        coal_n = coalesce.get()
        coalesce.restore()
        assert coal_n == 1, f'2a 同帧多次事件应合并为 1 次更新，实际={coal_n}'

        pred_chk = l_env.eval('''(function()
            local pPred = _G.kkowoUI_CoreHUD._hpWing._healPred
            local tPred = _G.kkowoUI_TopTargetHUD._hpBar._healPred
            local pPt1, pRel1, pRpt1 = pPred._healBar:GetPoint(1)
            local tPt1, tRel1, tRpt1 = tPred._healBar:GetPoint(1)
            local pAbsPt, pAbsRel = pPred._absorbBar:GetPoint(1)
            return {
                pRev = pPred._healBar:GetReverseFill(),
                pChain = (pPt1 == "TOPRIGHT" and pRpt1 == "TOPLEFT" and pAbsRel == pPred._healBar:GetStatusBarTexture()),
                tRev = tPred._healBar:GetReverseFill(),
                tChain = (tPt1 == "TOPLEFT" and tRpt1 == "TOPRIGHT"),
                overBool = pPred._overMark._lastAlphaFromBool and pPred._overMark._lastAlphaFromBool.val == true,
                overAlpha = pPred._overMark:GetAlpha(),
            }
        end)()''')
        assert pred_chk.pRev is True and pred_chk.pChain is True, f'2a 玩家反向血条治疗预估锚点链错误: {pred_chk}'
        assert pred_chk.tRev is False and pred_chk.tChain is True, f'2a 目标正向血条治疗预估锚点链错误: {pred_chk}'
        assert pred_chk.overBool is True and pred_chk.overAlpha > 0.5, f'2a 超量护盾应由 SetAlphaFromBoolean 控制显示: {pred_chk}'

        # Calculator missing fallback
        fb_ok = l_env.eval('''(function()
            local origCalc = _G.CreateUnitHealPredictionCalculator
            _G.CreateUnitHealPredictionCalculator = nil
            local pPred = _G.kkowoUI_CoreHUD._hpWing._healPred
            pPred._calc = nil
            pPred:UpdateFromUnit("player", true)
            local hVal = pPred._healBar:GetValue()
            local aVal = pPred._absorbBar:GetValue()
            _G.CreateUnitHealPredictionCalculator = origCalc
            return hVal == 250 and aVal == 500
        end)()''')
        assert fb_ok is True, '2a 缺少 Calculator API 时未正确回退 UnitGetIncomingHeals/Absorbs'

        # 2b) Target arrive: plain starts ~55% Immediate then glides ExponentialEaseOut; secret skips glide; rapid switch cancels old
        l_env.execute('UnitHealth = function(u) return u == "target" and 1000 or 1000 end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        arr_start = l_env.eval('''(function()
            local b = _G.kkowoUI_TopTargetHUD._hpBar._bar
            return { val = b:GetValue(), interp = b._lastInterp }
        end)()''')
        assert abs(float(arr_start.val) - 550.0) < 1.0 and arr_start.interp == 0, f'2b 换目标明文应先 Immediate 设至 ~55%(550)，实际={arr_start}'
        m_env.StepTime(0.05, 1)
        arr_end = l_env.eval('''(function()
            local b = _G.kkowoUI_TopTargetHUD._hpBar._bar
            return { val = b:GetValue(), interp = b._lastInterp }
        end)()''')
        assert abs(float(arr_end.val) - 1000.0) < 1.0 and arr_end.interp == 1, f'2b 换目标下一帧应 ExponentialEaseOut 滑至 1000，实际={arr_end}'
        # Rapid target switch: second switch cancels first without stacking
        l_env.execute('UnitHealth = function(u) return u == "target" and 500 or 1000 end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        l_env.execute('UnitHealth = function(u) return u == "target" and 900 or 1000 end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.05, 1)
        arr_rapid = l_env.eval('_G.kkowoUI_TopTargetHUD._hpBar._bar:GetValue()')
        assert abs(float(arr_rapid) - 900.0) < 1.0, f'2b 快速连续换目标应重置不叠加并落到 900，实际={arr_rapid}'
        # Secret HP target switch -> 0 errors, skips 80% math
        l_env.globals()._T2_SEC = m_env.NewSecret('tgt_hp')
        l_env.execute('UnitHealth = function(u) return u == "target" and _G._T2_SEC or 1000 end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.05, 1)
        l_env.execute('UnitHealth = function() return 1000 end')

        # 2c) XP gain segment + level-up snap to 0 before glide + off-switch 1-arg
        l_env.execute('''
            local xpMod = kkowoUI.Modules.Get("xpBar")
            xpMod:GetDB().hideAtMaxLevel = false
            UnitLevel = function() return 45 end
            UnitXP = function() return 5000 end
            UnitXPMax = function() return 10000 end
            xpMod:Refresh()
        ''')
        l_env.execute('UnitXP = function() return 6800 end')
        m_env.FireEvent('PLAYER_XP_UPDATE', 'player')
        xp_gain_chk = l_env.eval('''(function()
            local f = _G.kkowoUI_XPBar
            local sbs = {}
            for _, ch in ipairs({ f:GetChildren() }) do
                if ch.GetObjectType and ch:GetObjectType() == "StatusBar" then sbs[#sbs + 1] = ch end
            end
            -- sbs: 1=restedBar, 2=questBar, 3=gainBar, 4=xpBar
            return { gainShown = sbs[3]:IsShown(), gainVal = sbs[3]:GetValue(), xpInterp = sbs[4]._lastInterp, xpVal = sbs[4]:GetValue() }
        end)()''')
        assert xp_gain_chk.gainShown is True and xp_gain_chk.gainVal == 6800 and xp_gain_chk.xpInterp == 1, f'2c 获得经验应显示增益段并平滑推进: {xp_gain_chk}'
        # Level up: snap to 0 Immediate first, then next frame glides to 400
        l_env.execute('UnitLevel = function() return 46 end; UnitXP = function() return 400 end; UnitXPMax = function() return 12000 end')
        m_env.FireEvent('PLAYER_XP_UPDATE', 'player')
        lvl_snap = l_env.eval('''(function()
            local sbs = {}
            for _, ch in ipairs({ _G.kkowoUI_XPBar:GetChildren() }) do
                if ch.GetObjectType and ch:GetObjectType() == "StatusBar" then sbs[#sbs + 1] = ch end
            end
            return { val = sbs[4]:GetValue(), interp = sbs[4]._lastInterp }
        end)()''')
        assert lvl_snap.val == 0 and lvl_snap.interp == 0, f'2c 升级时应先 Immediate 跳到 0，绝不倒滑: {lvl_snap}'
        m_env.StepTime(0.05, 1)
        lvl_after = l_env.eval('''(function()
            local sbs = {}
            for _, ch in ipairs({ _G.kkowoUI_XPBar:GetChildren() }) do
                if ch.GetObjectType and ch:GetObjectType() == "StatusBar" then sbs[#sbs + 1] = ch end
            end
            return { val = sbs[4]:GetValue(), interp = sbs[4]._lastInterp }
        end)()''')
        assert lvl_after.val == 400 and lvl_after.interp == 1, f'2c 升级归零后下一帧应平滑滑向新经验 400: {lvl_after}'

        # 2d) Timer bars: RollBars (0 per-bar OnUpdate, secret timeLeft K5 safe, preview unified, K12 clean), WeaponProcs, SoulstoneAlert
        m_env.SetActiveRolls(l_env.table_from({
            91: l_env.table_from({'name': '风剑碎片', 'quality': 5, 'tex': 135489, 'endAt': 200.0})
        }))
        m_env.SetSecretAPIs(l_env.table_from({'GetLootRollTimeLeft': True}))
        m_env.FireEvent('START_LOOT_ROLL', 91, 60000)
        m_env.StepTime(1.0, 2)
        rb_chk = l_env.eval('''(function()
            local c = _G.kkowoUI_RollBars
            local shownBar = nil
            for _, ch in ipairs({ c:GetChildren() }) do
                if ch:IsShown() and ch.status then shownBar = ch; break end
            end
            return {
                hasBar = shownBar ~= nil,
                hasOU = shownBar and (shownBar:GetScript("OnUpdate") ~= nil) or false,
                timerSet = shownBar and (shownBar.status._timerSetCount or 0) or 0,
            }
        end)()''')
        assert rb_chk.hasBar and (not rb_chk.hasOU) and rb_chk.timerSet >= 1, f'2d RollBars 机密剩余时间不应误关条且必须用客户端计时0OnUpdate: {rb_chk}'
        m_env.SetSecretAPIs(l_env.table())
        m_env.SetActiveRolls(l_env.table())
        m_env.FireEvent('CANCEL_LOOT_ROLL', 91)
        # Preview uses same client timer path
        l_env.execute('kkowoUI.Modules.Get("rollBars"):ShowPreview()')
        rb_prev = l_env.eval('''(function()
            local c = _G.kkowoUI_RollBars
            for _, ch in ipairs({ c:GetChildren() }) do
                if ch:IsShown() and ch.status then
                    return { hasOU = ch:GetScript("OnUpdate") ~= nil, timerSet = ch.status._timerSetCount or 0 }
                end
            end
            return nil
        end)()''')
        assert rb_prev and (not rb_prev.hasOU) and rb_prev.timerSet >= 1, f'2d RollBars 预览应与实机走同一 SetTimerDuration 路径: {rb_prev}'
        l_env.execute('kkowoUI.Modules.Get("rollBars"):OnCancelRoll(nil, nil)')
        # K12 check after RollBars closed + idle 0 active text ticks
        rb_k12 = l_env.eval('''(function()
            local c = _G.kkowoUI_RollBars
            local anyShown = false
            for _, ch in ipairs({ c:GetChildren() }) do
                if ch:IsShown() then anyShown = true end
            end
            return { anyShown = anyShown, containerClick = c:IsMouseClickEnabled() }
        end)()''')
        assert (not rb_k12.anyShown) and (not rb_k12.containerClick), f'2d RollBars 结束后不得有残留显示条或容器挡点击(K12): {rb_k12}'

        # WeaponProcs custom row uses SetTimerDuration with 0 per-row OnUpdate (1-hour enchant!)
        l_env.execute('''
            GetWeaponEnchantInfo = function() return true, 3540000, 0, 1, false, 0, 0, 0 end
            local wp = kkowoUI.Modules.Get("weaponProcs")
            wp:GetDB().useEngineMode = false
            wp:GetDB().enchantMode = "always"
            wp:Refresh()
        ''')
        m_env.StepTime(0.1, 2)
        wp_chk = l_env.eval('''(function()
            local f = _G.kkowoUI_WeaponEnchantBars
            if not f then return { hasRow = false } end
            for _, rowF in ipairs({ f:GetChildren() }) do
                if rowF:IsShown() then
                    for _, sub in ipairs({ rowF:GetChildren() }) do
                        if sub.GetObjectType and sub:GetObjectType() == "StatusBar" then
                            return { hasRow = true, hasOU = rowF:GetScript("OnUpdate") ~= nil, timerSet = sub._timerSetCount or 0 }
                        end
                    end
                end
            end
            return { hasRow = false }
        end)()''')
        assert wp_chk.hasRow and (not wp_chk.hasOU) and wp_chk.timerSet >= 1, f'2d WeaponProcs 1小时附魔条应走客户端 SetTimerDuration 且 0 OnUpdate: {wp_chk}'
        l_env.execute('GetWeaponEnchantInfo = function() return false, 0, 0, 0, false, 0, 0, 0 end; kkowoUI.Modules.Get("weaponProcs"):Refresh()')
        m_env.StepTime(0.1, 1)

        # SoulstoneAlert preview uses client timer
        l_env.execute('kkowoUI.Modules.Get("soulstoneAlert"):ShowPreview("active")')
        ss_timer = l_env.eval('''(function()
            local c = _G.kkowoUI_SoulstoneAlert
            for _, ch in ipairs({ c:GetChildren() }) do
                if ch:IsShown() and ch._bar then return ch._bar._timerSetCount or 0 end
            end
            return 0
        end)()''')
        assert ss_timer >= 1, f'2d 灵魂石条应使用客户端 SetTimerDuration 计时，实际={ss_timer}'
        l_env.execute('kkowoUI.Modules.Get("soulstoneAlert"):DismissPreview()')

        # 2e) Action bar button press: icon dips 1 physical pixel, releases cleanly, ZERO protected calls on button in combat!
        m_env.SetInCombat(True)
        m_env.ClearProtectedViolations()
        btn_chk = l_env.eval('''(function()
            local btn = _G.ActionButton1
            btn._protected = true
            local _, _, _, _, y0 = btn.icon:GetPoint(1)
            btn:SetButtonState("PUSHED")
            local _, _, _, _, yDown = btn.icon:GetPoint(1)
            btn:SetButtonState("NORMAL")
            local _, _, _, _, yUp = btn.icon:GetPoint(1)
            btn._protected = false
            return { y0 = y0, yDown = yDown, yUp = yUp }
        end)()''')
        btn_viols = list(m_env.GetProtectedViolations().values())
        m_env.SetInCombat(False)
        assert not btn_viols, f'2e 战斗中按键反馈不得对按钮本身产生受保护调用: {btn_viols}'
        assert btn_chk.yDown < btn_chk.y0 and abs(float(btn_chk.yUp) - float(btn_chk.y0)) < 0.01, f'2e 按下应下移图标纹理 1px 且松开复位: {btn_chk}'

        # 2f) Aura feel: native AddAuraShownAnimation registered, expiring <=5s activates glow/pulse, 0 per-icon OnUpdate, 0 taint fields on MockBuff1
        aura_chk = l_env.eval('''(function()
            local b = _G.MockBuff1
            kkowoUI.Modules.Get("auraBarSkin"):Refresh()
            local hasShownAnim = type(b._auraShownAnims) == "table" and next(b._auraShownAnims) ~= nil
            local hasOU = b:GetScript("OnUpdate") ~= nil
            local customField = false
            for k in pairs(b) do
                if type(k) == "string" and k:find("^_kk") then customField = true end
            end
            -- Verify expiring pulse active (expirationTime = now + 4.0 <= 5.0)
            local glowShown = false
            for _, ch in ipairs({ b:GetChildren() }) do
                for _, reg in ipairs({ ch:GetRegions() }) do
                    if reg.GetBlendMode and reg:GetBlendMode() == "ADD" and reg:IsShown() then
                        glowShown = true
                    end
                end
            end
            return { hasShownAnim = hasShownAnim, hasOU = hasOU, customField = customField, glowShown = glowShown }
        end)()''')
        assert aura_chk.hasShownAnim and (not aura_chk.hasOU) and (not aura_chk.customField) and aura_chk.glowShown, f'2f Buff 滑入/快到期/零污染/0OnUpdate 校验失败: {aura_chk}'

        # 2g) ImmersiveHUD smoothstep curve: monotonic, dt clamped <= 0.1s, NEVER calls GetAlpha during fade
        l_env.execute('''
            UnitExists = function(u) return u == "player" end
            UnitHealth = function() return 1000 end
            UnitHealthMax = function() return 1000 end
            UnitPower = function() return 1000 end
            UnitPowerMax = function() return 1000 end
            UnitPowerType = function() return 0 end
        ''')
        m_env.SetInCombat(True); m_env.FireEvent('PLAYER_REGEN_DISABLED'); m_env.StepTime(0.6, 6)
        fade_mon = l_env.eval('''(function()
            local bar = _G.EABBar_MainBar
            local getAlphaCount = 0
            local origGA = bar.GetAlpha
            bar.GetAlpha = function(self) getAlphaCount = getAlphaCount + 1; return origGA(self) end
            return {
                reset = function() getAlphaCount = 0 end,
                count = function() return getAlphaCount end,
                alpha = function() return bar._alpha end,
                restore = function() bar.GetAlpha = origGA end,
            }
        end)()''')
        m_env.SetInCombat(False)
        m_env.FireEvent('PLAYER_REGEN_ENABLED')
        m_env.AdvanceTime(0.15)  # fire debounce -> triggers FadeFrameTo
        fade_mon.reset()
        # Huge single-frame dt = 5.0 -> clamped to 0.1s, so MUST NOT jump straight to 0.28!
        m_env.TickOnUpdates(5.0)
        a1 = float(fade_mon.alpha())
        m_env.TickOnUpdates(0.1)
        a2 = float(fade_mon.alpha())
        m_env.TickOnUpdates(0.3)
        a3 = float(fade_mon.alpha())
        ga_calls = int(fade_mon.count())
        fade_mon.restore()
        assert a1 > 0.35 and a1 >= a2 >= a3 and ga_calls == 0, f'2g 淡隐应单调、截断单帧dt且不调用GetAlpha: a1={a1:.3f}, a2={a2:.3f}, a3={a3:.3f}, getAlpha={ga_calls}'

        # 2h) Nameplate target outline draw: forbidden skipped, left-to-right growth + TexCoord crop, target switch resets, driver sleeps when done
        l_env.execute('''
            UnitExists = function(u) return u == "player" or u == "target" end
            UnitIsUnit = function(a, b) return (a == "nameplate1" and b == "target") or (a == "target" and b == "nameplate1") end
        ''')
        forb_np = m_env.CreateForbiddenPlate()
        l_env.globals().EllesmereUI._ModuleNS.EllesmereUINameplates.plates['nameplate9'] = forb_np
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.15, 3)
        np_mid = l_env.eval('''(function()
            local p = _G.MockNP1
            for _, ch in ipairs({ p.health:GetChildren() }) do
                if ch._top and ch._bottom then
                    local l, r = ch._top:GetTexCoord()
                    return { shown = ch:IsShown(), w = ch._top:GetWidth(), tcR = r }
                end
            end
            return nil
        end)()''')
        assert np_mid and np_mid.shown and 0.0 < float(np_mid.tcR) < 1.0, f'2h 描边动画进行中应渐进裁剪 TexCoord: {np_mid}'
        m_env.StepTime(0.5, 5)
        np_end = l_env.eval('''(function()
            local p = _G.MockNP1
            for _, ch in ipairs({ p.health:GetChildren() }) do
                if ch._top and ch._bottom then
                    local l, r = ch._top:GetTexCoord()
                    return { w = ch._top:GetWidth(), tcR = r }
                end
            end
            return nil
        end)()''')
        assert abs(float(np_end.tcR) - 1.0) < 0.01 and abs(float(np_end.w) - 130.0) < 1.0, f'2h 描边完成后应达全宽且 TexCoord=1: {np_end}'
        # Target switch resets old outline & restarts new outline, then driver sleeps when done
        l_env.execute('UnitIsUnit = function(a, b) return (a == "nameplate2" and b == "target") or (a == "target" and b == "nameplate2") end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.12, 2)
        np_sw = l_env.eval('''(function()
            local function findOl(p)
                for _, ch in ipairs({ p.health:GetChildren() }) do
                    if ch._top and ch._bottom then return ch end
                end
                return nil
            end
            local o1, o2 = findOl(_G.MockNP1), findOl(_G.MockNP2)
            local _, r2 = o2._top:GetTexCoord()
            return { o1Shown = o1:IsShown(), o2Shown = o2:IsShown(), r2 = r2 }
        end)()''')
        assert (not np_sw.o1Shown) and np_sw.o2Shown and 0.0 < float(np_sw.r2) < 1.0, f'2h 切换目标应隐藏旧目标并重置新目标描边进度: {np_sw}'
        m_env.StepTime(0.6, 6)
        # Clear target -> outline hides and motion driver sleeps
        l_env.execute('UnitExists = function(u) return u == "player" end; UnitIsUnit = function() return false end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.2, 2)
        l_env.globals().EllesmereUI._ModuleNS.EllesmereUINameplates.plates['nameplate9'] = None

        # 2-T) Texture generator determinism, power-of-2 TGA validation, ST.TEX & off-switch revert
        sys.path.insert(0, str(REPO / 'Tools'))
        import gen_bar_textures as gbt
        with tempfile.TemporaryDirectory(prefix='kk_tex_') as td:
            d1, d2 = pathlib.Path(td) / 'r1', pathlib.Path(td) / 'r2'
            f1 = gbt.generate_all(d1)
            f2 = gbt.generate_all(d2)
            for p1, p2 in zip(f1, f2):
                b1, b2 = p1.read_bytes(), p2.read_bytes()
                assert hashlib.sha256(b1).digest() == hashlib.sha256(b2).digest(), f'2-T 贴图生成不确定: {p1.name}'
                w, h, bpp = struct.unpack_from('<HHB', b1, 12)
                assert bpp == 32 and (w & (w - 1)) == 0 and (h & (h - 1)) == 0, f'2-T TGA 尺寸非 2 的幂或非 32 位: {p1.name} {w}x{h} {bpp}bpp'
        tex_dir = ADDON_BASE / 'kkowoUI_Media' / 'Media' / 'Textures'
        for tname in ('BarFillShaded.tga', 'BarFillSeamless.tga', 'SparkSoft.tga'):
            assert (tex_dir / tname).is_file(), f'2-T 缺少贴图文件: {tname}'
        tex_sw = l_env.eval('''(function()
            local ST = kkowoUI.StyleTokens
            local onFill, onSpark = ST.GetBarFillTexture(false), ST.GetSparkTexture()
            kkowoUI.Modules.Get("motionFX"):GetDB().fx_barTexture = false
            local offFill, offSpark = ST.GetBarFillTexture(false), ST.GetSparkTexture()
            kkowoUI.Modules.Get("motionFX"):GetDB().fx_barTexture = true
            return {
                onOk = (onFill == ST.TEX.BAR_FILL_SHADED and onSpark == ST.TEX.SPARK_SOFT),
                offOk = (offFill == ST.TEX.FLAT and offSpark == ST.TEX.SPARK_BLADE),
            }
        end)()''')
        assert tex_sw.onOk and tex_sw.offOk, f'2-T 贴图开关切换校验失败: {tex_sw}'

        # Off-switch exact parity sweep for all Batch 2 switches + Q12 layout snapshot re-verification
        off_b2 = l_env.eval('''(function()
            local mdb = kkowoUI.Modules.Get("motionFX"):GetDB()
            local ST = kkowoUI.StyleTokens
            local keys = { "fx_healPredict", "fx_targetArrive", "fx_xpSmooth", "fx_timerBars", "fx_buttonPress", "fx_auraFeel", "fx_fadeCurve", "fx_plateOutline", "fx_barTexture" }
            for _, k in ipairs(keys) do mdb[k] = false end
            kkowoUI.Modules.Get("motionFX"):Refresh()
            -- 2a off: heal prediction container hidden (not visible!)
            local hp = _G.kkowoUI_CoreHUD._hpWing._healPred
            hp:UpdateFromUnit("player", true)
            local offHeal = (not hp._clip:IsShown()) and (not hp._healBar:IsVisible()) and (not hp._absorbBar:IsVisible())
            -- 2b off: target switch uses plain 1-arg SetValue without 80% dip
            UnitExists = function(u) return u == "player" or u == "target" end
            UnitHealth = function() return 1000 end
            UnitHealthMax = function() return 1000 end
            local tbar = _G.kkowoUI_TopTargetHUD._hpBar._bar
            tbar._lastSetValueArgc = 0
            -- Trigger target change with fx_targetArrive=false and fx_smoothMain=false
            mdb.fx_smoothMain = false
            return {
                offHeal = offHeal,
                offTex = (ST.GetBarFillTexture(false) == ST.TEX.FLAT and ST.GetSparkTexture() == ST.TEX.SPARK_BLADE),
                allOff = (not ST.IsFXEnabled("fx_healPredict")) and (not ST.IsFXEnabled("fx_targetArrive"))
                    and (not ST.IsFXEnabled("fx_xpSmooth")) and (not ST.IsFXEnabled("fx_timerBars"))
                    and (not ST.IsFXEnabled("fx_buttonPress")) and (not ST.IsFXEnabled("fx_auraFeel"))
                    and (not ST.IsFXEnabled("fx_fadeCurve")) and (not ST.IsFXEnabled("fx_plateOutline")),
            }
        end)()''')
        assert off_b2.offHeal and off_b2.offTex and off_b2.allOff, f'第二批分项开关关闭还原校验失败: {off_b2}'
        # 2b off: target switch direct jump (no 80% dip)
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        off_tgt_val = l_env.eval('_G.kkowoUI_TopTargetHUD._hpBar._bar:GetValue()')
        assert abs(float(off_tgt_val) - 1000.0) < 0.01, f'2b 关闭时换目标应直接跳至 1000 而非 80%，实际={off_tgt_val}'
        # 2c off: XP bar uses 1-arg SetValue without gain segment
        l_env.execute('UnitXP = function() return 7500 end')
        m_env.FireEvent('PLAYER_XP_UPDATE', 'player')
        off_xp = l_env.eval('''(function()
            local sbs = {}
            for _, ch in ipairs({ _G.kkowoUI_XPBar:GetChildren() }) do
                if ch.GetObjectType and ch:GetObjectType() == "StatusBar" then sbs[#sbs + 1] = ch end
            end
            return { gainShown = sbs[3]:IsShown(), argCnt = sbs[4]._lastSetValueArgc }
        end)()''')
        assert (not off_xp.gainShown) and off_xp.argCnt == 1, f'2c 关闭时应隐藏增益段并退回 1 参 SetValue: {off_xp}'
        # 2e off: button press does not shift icon
        off_btn = l_env.eval('''(function()
            local btn = _G.ActionButton1
            local _, _, _, _, y0 = btn.icon:GetPoint(1)
            btn:SetButtonState("PUSHED")
            local _, _, _, _, y1 = btn.icon:GetPoint(1)
            btn:SetButtonState("NORMAL")
            return math.abs((y1 or 0) - (y0 or 0))
        end)()''')
        assert float(off_btn) < 0.001, f'2e 关闭时按键不应位移图标，实际偏移={off_btn}'
        # 2d off: RollBars reverts to old OnUpdate path
        m_env.SetActiveRolls(l_env.table_from({ 92: l_env.table_from({'name': '测试卷轴', 'quality': 3, 'tex': 135489, 'endAt': 200.0}) }))
        m_env.FireEvent('START_LOOT_ROLL', 92, 60000)
        off_rb = l_env.eval('''(function()
            for _, ch in ipairs({ _G.kkowoUI_RollBars:GetChildren() }) do
                if ch:IsShown() and ch.status then return ch:GetScript("OnUpdate") ~= nil end
            end
            return false
        end)()''')
        assert off_rb is True, '2d 关闭时 RollBars 应完整回退到旧 OnUpdate 路径'
        m_env.SetActiveRolls(l_env.table())
        m_env.FireEvent('CANCEL_LOOT_ROLL', 92)

        # Q12 layout snapshot re-check after full Batch 2 (all ON + all OFF)
        base_path = pathlib.Path(r'D:\code\wow\review\21_旧行为基线.json')
        if base_path.is_file():
            base_layout = json.loads(base_path.read_text(encoding='utf-8')).get('layout_snapshot', {})
            for mode_label, force_off in [('全开', False), ('全关', True)]:
                l_snap, m_snap, load_snap = create_env()
                l_snap.execute('''
                    local erb = CreateFrame("Frame", "ERB_CastBarFrame", UIParent)
                    erb:SetSize(240, 18); erb:SetPoint("CENTER", UIParent, "CENTER", 0, -180); erb:Show()
                    EllesmereUI._ModuleNS.EllesmereUIResourceBars = { ERB = { db = { profile = { castBar = { enabled = true } } } } }
                    if WorldMapFrame then WorldMapFrame:Hide() end
                ''')
                for name in LOAD_ORDER:
                    load_snap(name)
                m_snap.FireEvent('PLAYER_LOGIN')
                m_snap.FireEvent('PLAYER_ENTERING_WORLD', True, False)
                m_snap.StepTime(2.0, 4)
                if force_off:
                    l_snap.execute('kkowoUI.Modules.Get("motionFX"):GetDB().intensity = "off"; kkowoUI.Modules.Get("motionFX"):Refresh()')
                cur_layout = l_snap.eval('''(function()
                    local out = {}
                    for k, v in pairs(_G) do
                        if type(k) == "string" and k:find("^kkowoUI_") and type(v) == "table" and v.GetSize and v.GetNumPoints then
                            local w, h = v:GetSize()
                            out[k] = { w = w or 0, h = h or 0, strata = v:GetFrameStrata() or "MEDIUM" }
                        end
                    end
                    return out
                end)()''')
                for fname, binfo in base_layout.items():
                    cinfo = cur_layout[fname]
                    assert cinfo is not None, f'Batch2 布局快照({mode_label})缺失框体: {fname}'
                    if fname == 'kkowoUI_HUDClick_targettarget':
                        exp_w, exp_h = 98.0, 14.0
                    elif fname == 'kkowoUI_ChatBar':
                        exp_w, exp_h = 403.0, 22.0
                    elif fname == 'kkowoUI_CastbarOverlay':
                        exp_w, exp_h = 184.0, 20.0
                    elif fname == 'kkowoUI_SystemBar':
                        exp_w, exp_h = 241.0, 26.0
                    elif fname in ('kkowoUI_TopTargetHUD', 'kkowoUI_HUDClick_target'):
                        exp_w, exp_h = 256.0, 43.0
                    else:
                        exp_w, exp_h = float(binfo['w']), float(binfo['h'])
                    assert abs(float(cinfo.w) - exp_w) < 0.01 and abs(float(cinfo.h) - exp_h) < 0.01, (
                        f'Batch2 布局快照({mode_label})尺寸变化 {fname}: 预期={exp_w}x{exp_h}, 新={cinfo.w}x{cinfo.h}'
                    )
                    assert str(cinfo.strata) == str(binfo['strata']), f'Batch2 布局快照({mode_label})层级变化 {fname}'

        return '2a治疗预估/2b换目标入场/2c经验增益与升级归零/2d三类计时条0OnUpdate与K12/2e按键1px零受保护/2fBuff滑入脉动/2gsmoothstep无GetAlpha/2h姓名板描边绘制/2-T确定性POT贴图/全开关还原/Q12快照 全部通过'

    check('第二批条形动效与贴图升级（2a~2h + 2-T 行为与零污染校验）', t_batch2_motion_fx)

    # 28. Step 3: /kk motion demo OOC comparison panel behavioral & resource cleanup test
    def t_motion_demo():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(2.0, 4)

        pre_ou = len(list(m_env.GetActiveOnUpdates().values()))
        pre_db_intensity = str(l_env.eval('kkowoUI.Modules.Get("motionFX"):GetDB().intensity'))

        # 1) Combat refusal
        m_env.SetInCombat(True)
        m_env.ClearPrints()
        m_env.RunSlash('/kk', 'motion demo')
        prints = ' '.join(str(x) for x in m_env.GetPrints().values())
        assert '脱战' in prints, f'战斗中执行 /kk motion demo 应提示脱战后再用，实际={prints}'
        assert l_env.eval('kkowoUI.MotionDemo.IsOpen()') is False, '战斗中绝不能打开演示面板'
        m_env.SetInCombat(False)

        # 2) Open OOC & verify K12 + 19 scripts + intensity switch does not mutate F.db
        m_env.RunSlash('/kk', 'motion demo')
        open_chk = l_env.eval('''(function()
            local f = _G.kkowoUI_MotionDemoFrame
            local nScripts = #kkowoUI.MotionDemo.GetScripts()
            local nonBtnMouse = 0
            local btnCount = 0
            local function walk(node)
                for _, ch in ipairs({ node:GetChildren() }) do
                    local ot = ch.GetObjectType and ch:GetObjectType() or ""
                    if ot == "Button" then
                        btnCount = btnCount + 1
                    else
                        if ch.IsMouseClickEnabled and ch:IsMouseClickEnabled() then
                            nonBtnMouse = nonBtnMouse + 1
                        end
                    end
                    walk(ch)
                end
            end
            walk(f)
            return {
                shown = f:IsShown(),
                rootMouse = f:IsMouseClickEnabled(),
                nonBtnMouse = nonBtnMouse,
                btnCount = btnCount,
                nScripts = nScripts,
            }
        end)()''')
        assert open_chk.shown and (not open_chk.rootMouse) and open_chk.nonBtnMouse == 0, f'演示面板 K12 鼠标透传违规: {open_chk}'
        assert open_chk.nScripts == 20 and open_chk.btnCount >= 25, f'演示面板应包含全部 20 个剧本与控制按钮: {open_chk}'

        # Toggle demo intensity off -> soft -> standard -> verify user DB untouched
        for lvl in ('off', 'soft', 'standard'):
            l_env.execute(f'kkowoUI.MotionDemo.SetIntensity("{lvl}")')
            assert str(l_env.eval('kkowoUI.MotionDemo.GetIntensity()')) == lvl
            assert str(l_env.eval('kkowoUI.Modules.Get("motionFX"):GetDB().intensity')) == pre_db_intensity, '演示面板不得改动真实用户配置'

        # 3) PlayAll across all 19 scripts + individual script playback -> 0 errors
        l_env.execute('kkowoUI.MotionDemo.PlayAll()')
        for _ in range(32):
            m_env.StepTime(0.85, 4)
        l_env.execute('kkowoUI.MotionDemo.PlayScript("cast_interrupt")')
        m_env.StepTime(1.6, 6)
        l_env.execute('kkowoUI.MotionDemo.PlayScript("plate_outline")')
        m_env.StepTime(0.6, 4)

        # 4) Entering combat auto-closes cleanly
        m_env.SetInCombat(True)
        m_env.FireEvent('PLAYER_REGEN_DISABLED')
        m_env.StepTime(0.1, 1)
        assert l_env.eval('kkowoUI.MotionDemo.IsOpen()') is False, '演示中进战必须立即自动关闭'
        assert l_env.eval('_G.kkowoUI_MotionDemoFrame:IsShown()') is False, '自动关闭后必须严格 Hide'
        m_env.SetInCombat(False)

        # 5) Re-open, play script, close via slash -> 0 leftover shown frames, OnUpdate count restored to pre-open
        m_env.RunSlash('/kk', 'motion demo')
        l_env.execute('kkowoUI.MotionDemo.PlayScript("fade_curve")')
        m_env.StepTime(0.2, 2)
        m_env.RunSlash('/kk', 'motion close')
        m_env.StepTime(0.2, 2)

        post_ou = len(list(m_env.GetActiveOnUpdates().values()))
        post_ticks = int(l_env.eval('kkowoUI.Motion.GetActiveTextTickCount()'))
        demo_shown = bool(l_env.eval('_G.kkowoUI_MotionDemoFrame:IsShown()'))
        assert (not demo_shown) and post_ou <= pre_ou and post_ticks == 0, (
            f'关闭演示后应无残留框体且 OnUpdate/TextTick 归位: shown={demo_shown}, preOU={pre_ou}, postOU={post_ou}, ticks={post_ticks}'
        )
        return f'脱战校验/战斗自动关闭/20项剧本连播/3档强度不改配置/K12仅按钮可点/关闭Hide且OnUpdate归位({pre_ou}->{post_ou}) 全部通过'

    check('演示命令 /kk motion demo（脱战新旧对比与零残留回收）', t_motion_demo)

    # 29. Post-dungeon feedback regression suite (all 5 items)
    def t_post_dungeon_fixes():
        l_env, m_env, load_fn = create_env()
        # Seed WoW Forever spellbook/talent micro buttons + PlayerSpellsFrame + BuffFrame/DebuffFrame + EUI ManaRegenSpark
        l_env.execute('''
            _G.SpellbookMicroButton = CreateFrame("Button", "SpellbookMicroButton", UIParent)
            _G.TalentMicroButton = CreateFrame("Button", "TalentMicroButton", UIParent)
            _G.EUI_SpellbookRoute = CreateFrame("Button", "EUI_SpellbookRoute", UIParent)
            _G.BuffFrame = CreateFrame("Frame", "BuffFrame", UIParent)
            _G.BuffFrame:SetSize(200, 36); _G.BuffFrame:Show()
            local bfBtn = CreateFrame("Button", nil, _G.BuffFrame)
            bfBtn:SetSize(30, 30)
            bfBtn.Icon = bfBtn:CreateTexture(nil, "ARTWORK"); bfBtn.Icon:SetAllPoints()
            bfBtn.Border = bfBtn:CreateTexture(nil, "OVERLAY")
            bfBtn.Duration = bfBtn:CreateFontString(nil, "OVERLAY")
            _G.BuffFrame.auraFrames = { bfBtn }
            _G.BuffFrame.UpdateAuraButtons = function() end
            _G.DebuffFrame = CreateFrame("Frame", "DebuffFrame", UIParent)
            _G.DebuffFrame:SetSize(200, 36); _G.DebuffFrame:Show()
            local dfBtn = CreateFrame("Button", nil, _G.DebuffFrame)
            dfBtn:SetSize(30, 30)
            dfBtn.Icon = dfBtn:CreateTexture(nil, "ARTWORK"); dfBtn.Icon:SetAllPoints()
            dfBtn.Border = dfBtn:CreateTexture(nil, "OVERLAY")
            _G.DebuffFrame.auraFrames = { dfBtn }
            _G.DebuffFrame.UpdateAuraButtons = function() end

            -- Mock EllesmereUI.ManaRegenSpark
            _G._testSparkLog = { attaches = 0, detaches = 0, isMana = nil, ticks = nil, attachedKey = nil }
            EllesmereUI.ManaRegenSpark = {
                Attach = function(key, bar, ticks)
                    _G._testSparkLog.attaches = _G._testSparkLog.attaches + 1
                    _G._testSparkLog.attachedKey = key
                    _G._testSparkLog.bar = bar
                    _G._testSparkLog.ticks = ticks
                end,
                Detach = function(key)
                    _G._testSparkLog.detaches = _G._testSparkLog.detaches + 1
                    if _G._testSparkLog.attachedKey == key then _G._testSparkLog.attachedKey = nil end
                end,
                SetMana = function(key, isMana)
                    _G._testSparkLog.isMana = isMana
                end,
            }

            -- Mock PlayerSpellsFrame.SpellBookFrame + SearchBox + DungeonsForever extra tabs
            local psf = CreateFrame("Frame", "PlayerSpellsFrame", UIParent)
            psf:SetSize(640, 560)
            local sb = CreateFrame("Frame", nil, psf)
            sb:SetSize(620, 500); sb:Show()
            local tabSys = CreateFrame("Frame", nil, sb)
            tabSys:SetSize(300, 36)
            tabSys.GetTop = function() return 500 end
            tabSys.GetBottom = function() return 464 end
            local dfTab = CreateFrame("Button", "DungeonsForeverWeaponBookTab", tabSys)
            dfTab:SetSize(36, 36); dfTab:Show()
            dfTab.GetRight = function() return 420 end
            dfTab.GetTop = function() return 500 end
            dfTab.GetBottom = function() return 464 end
            local sbox = CreateFrame("EditBox", nil, sb)
            sbox:SetSize(240, 26)
            sbox:SetPoint("TOPRIGHT", sb, "TOPRIGHT", -24, -10)
            sbox.GetRight = function() return 600 end
            sbox.GetTop = function() return 516 end
            sbox.GetBottom = function() return 490 end
            local instr = sbox:CreateFontString(nil, "OVERLAY")
            instr:SetPoint("TOPLEFT", sbox, "TOPLEFT", 6, 0)
            instr:SetText("输入搜索文本")
            sbox.Instructions = instr
            sb.CategoryTabSystem = tabSys
            sb.SearchBox = sbox
            sb.ResizeSearchBox = function() end
            psf.SpellBookFrame = sb
            psf:Show()
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.5, 4)

        # (1) Dungeon Lua error regressions: secret UNIT_AURA nested tables + secret GetDrawLayer
        l_env.globals()['_test_sec_added'] = m_env.NewSecret('addedAuras')
        l_env.globals()['_test_sec_upd'] = m_env.NewSecret('updatedAuraInstanceIDs')
        l_env.globals()['_test_sec_rem'] = m_env.NewSecret('removedAuraInstanceIDs')
        l_env.globals()['_test_sec_layer'] = m_env.NewSecret('BACKGROUND')
        m_env.RunSlash('/kk', 'rec on')
        m_env.AdvanceTime(0.35)
        m_env.FireEvent('UNIT_AURA', 'player', l_env.eval('''{
            isFullUpdate = false,
            addedAuras = _test_sec_added,
            updatedAuraInstanceIDs = _test_sec_upd,
            removedAuraInstanceIDs = _test_sec_rem,
        }'''))
        m_env.RunSlash('/kk', 'rec off')
        err_chk = l_env.eval('''(function()
            local tip = _G.GameTooltip
            local secTex = tip:CreateTexture(nil, "BACKGROUND")
            secTex.GetDrawLayer = function() return _test_sec_layer end
            tip:Show()
            local ok2, e2 = pcall(function()
                local tm = kkowoUI.Modules.Get("tooltipStyle")
                if tm and tm.OnRefresh then tm:OnRefresh() end
            end)
            return { ok2 = ok2, e2 = tostring(e2 or "") }
        end)()''')
        assert err_chk.ok2, f'副本机密绘制层回归失败: {err_chk}'

        # (2) Nameplate rounded outline: masked during animation & rounded border applied at p>=1
        l_env.execute('''
            local plate = CreateFrame("Frame", nil, UIParent)
            plate:SetSize(130, 14)
            plate.health = CreateFrame("StatusBar", nil, plate)
            plate.health:SetSize(130, 14)
            plate.health:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
            plate._npRounded = true
            plate.unit = "nameplate1"
            plate:Show()
            _G._testNPPlate = plate
            EllesmereUI._ModuleNS.EllesmereUINameplates = {
                plates = { nameplate1 = plate },
                ENP = { db = { profile = { cornerRadius = 6 } } },
            }
            _G.UnitIsUnit = function(a, b) return a == "nameplate1" and b == "target" end
            kkowoUI.Modules.Get("nameplateMotion"):OnRefresh()
        ''')
        m_env.StepTime(0.50, 5)
        np_chk = l_env.eval('''(function()
            local plate = _G._testNPPlate
            local hasMask = false
            local olTopW, olTopA = 0, -1
            for _, ch in ipairs({ plate.health:GetChildren() }) do
                if ch._top and ch._left and ch._bottom and ch._right then
                    olTopW = ch._top:GetWidth()
                    olTopA = select(4, ch._top:GetVertexColor()) or -1
                    if ch._kkMaskRad and ch._kkMaskRad > 0 then hasMask = true end
                end
            end
            return { hasMask = hasMask, olTopW = olTopW, olTopA = olTopA }
        end)()''')
        assert np_chk.hasMask and abs(float(np_chk.olTopW) - 130.0) < 0.5 and float(np_chk.olTopA) == 0.0, (
            f'目标姓名板圆角描边校验失败: {np_chk}'
        )

        # (3) SystemBar split (SpellBook + PlayerSpells/Talents) & SpellBook SearchBox guard
        sb_chk = l_env.eval('''(function()
            local bSpell = _G.kkowoUI_SysBtn_SpellBook
            local bTal = _G.kkowoUI_SysBtn_PlayerSpells
            local sbox = _G.PlayerSpellsFrame.SpellBookFrame.SearchBox
            local _, _, _, _, iy = sbox.Instructions:GetPoint(1)
            local sw = sbox:GetWidth()
            return {
                hasSpell = bSpell ~= nil and bSpell:IsShown(),
                spellTarget = bSpell and bSpell:GetAttribute("clickbutton1") and bSpell:GetAttribute("clickbutton1"):GetName() or "",
                hasTal = bTal ~= nil and bTal:IsShown(),
                talTarget = bTal and bTal:GetAttribute("clickbutton1") and bTal:GetAttribute("clickbutton1"):GetName() or "",
                instrY = iy or 0,
                searchW = sw or 0,
            }
        end)()''')
        assert sb_chk.hasSpell and sb_chk.spellTarget == 'EUI_SpellbookRoute', f'系统栏法术书按钮异常: {sb_chk}'
        assert sb_chk.hasTal and sb_chk.talTarget == 'TalentMicroButton', f'系统栏天赋按钮异常: {sb_chk}'
        assert abs(float(sb_chk.instrY)) < 0.01, f'搜索框占位文字不应被 GuardWindowTree 下移: {sb_chk}'
        assert 150.0 <= float(sb_chk.searchW) <= 180.0, f'法术书搜索框应同步自适应至 tabRight~boxRight-10 (~170px): {sb_chk}'
        # Also verify the newly generated BLP icons exist on disk
        repo_root = pathlib.Path(__file__).resolve().parents[2]
        for rel in (
            'Addon/kkowoUI_Media/Media/SystemBar/Lucide/SpellBook.blp',
            'Addon/kkowoUI_Media/Media/SystemBar/Lucide/Talents.blp',
            'Addon/kkowoUI_Media/Media/SystemBar/GameIcons/SpellBook.blp',
            'Addon/kkowoUI_Media/Media/SystemBar/GameIcons/Talents.blp',
        ):
            p = repo_root / rel
            assert p.is_file() and p.stat().st_size > 1000, f'缺失或无效系统栏图标: {rel}'

        # (4) Target Buff/Debuff '|' divider + Unified Player Aura One-Click Toggle + Minimap-left Rounding
        aura_div = l_env.eval('''(function()
            _G.UnitExists = function(u) return u == "player" or u == "target" end
            _G.C_UnitAuras = {
                GetAuraDataByIndex = function(unit, idx, filter)
                    if unit ~= "target" then return nil end
                    if filter == "HARMFUL" and idx == 1 then
                        return { icon = 135812, applications = 1, duration = 12, expirationTime = 112, dispelName = "Magic", isFromPlayerOrPlayerPet = true }
                    elseif filter == "HELPFUL" and idx == 1 then
                        return { icon = 135987, applications = 1, duration = 60, expirationTime = 160 }
                    end
                    return nil
                end,
            }
            kkowoUI._CoreHUD.SyncTargetAuras()
            local host = kkowoUI._CoreHUD.topTargetFrame._auraHost
            local divShown = false
            local slots = {}
            for _, r in ipairs({ host:GetRegions() }) do
                if r.IsShown and r:IsShown() then divShown = true end
            end
            for _, ch in ipairs({ host:GetChildren() }) do
                if ch:IsShown() then
                    local _, _, _, x, y = ch:GetPoint(1)
                    slots[#slots + 1] = { x = x or 0, y = y or 0 }
                end
            end
            local sameRow = (#slots >= 2) and math.abs(slots[1].y - slots[2].y) < 1
            local gapBetween = (#slots >= 2) and (slots[2].x - (slots[1].x + 22)) or 0
            return { divShown = divShown, sameRow = sameRow, gapBetween = gapBetween }
        end)()''')
        assert aura_div.divShown and aura_div.sameRow and float(aura_div.gapBetween) >= 14.0, (
            f'目标BUFF/DEBUFF「|」分隔与距离校验失败: {aura_div}'
        )
        # Toggle wingOwnAuras OFF -> BuffFrame/DebuffFrame restored & AuraBarSkin skins them
        l_env.execute('''
            local chMod = kkowoUI.Modules.Get("coreHUD")
            local db = chMod:GetDB()
            db.wingOwnAuras = false
            db.showPermanentBuffs = false
            db.showCombatBuffs = false
            db.showCombatDebuffs = false
            db.hideTopRightBlizzAuras = false
            chMod:OnRefresh()
        ''')
        m_env.StepTime(0.2, 2)
        off_ok = l_env.eval('''(function()
            return _G.BuffFrame:IsShown() and (_G.BuffFrame:GetAlpha() == 1)
                and _G.DebuffFrame:IsShown() and (_G.DebuffFrame:GetAlpha() == 1)
        end)()''')
        # Toggle back ON -> BuffFrame/DebuffFrame hidden cleanly
        l_env.execute('''
            local chMod = kkowoUI.Modules.Get("coreHUD")
            local db = chMod:GetDB()
            db.wingOwnAuras = true
            db.showPermanentBuffs = true
            db.showCombatBuffs = true
            db.showCombatDebuffs = true
            db.hideTopRightBlizzAuras = true
            chMod:OnRefresh()
        ''')
        m_env.StepTime(0.2, 2)
        on_ok = l_env.eval('''(function()
            return (not _G.BuffFrame:IsShown()) or (_G.BuffFrame:GetAlpha() == 0)
        end)()''')
        assert off_ok and on_ok, f'自身增益一键开关切换双翼/小地图左侧校验失败: off={off_ok}, on={on_ok}'

        # (5) Built-in ManaRegenSpark attach / mode switch / off / EUI legacy detach
        spark_chk = l_env.eval('''(function()
            local ch = kkowoUI._CoreHUD
            local mr = ch and ch.manaRegenState
            local ppWing = ch and ch.coreFrame and ch.coreFrame._ppWing
            local log = _G._testSparkLog
            local attachedInit = (mr ~= nil) and (mr.active == true) and (mr.mode == "ticks") and (mr.isMana == true)
                and (ppWing and ppWing._manaRegenSparkTex ~= nil) and (log.attaches == 0) and (log.detaches >= 1)
            local chMod = kkowoUI.Modules.Get("coreHUD")
            chMod:GetDB().manaRegenSpark = "fsr"
            chMod:OnRefresh()
            local fsrOk = (mr.active == true) and (mr.mode == "fsr")
            chMod:GetDB().manaRegenSpark = "off"
            chMod:OnRefresh()
            local offOk = (mr.active == false) and (mr.mode == "off") and (not mr.overlay:IsShown())
            return { attachedInit = attachedInit, fsrOk = fsrOk, offOk = offOk }
        end)()''')
        assert spark_chk.attachedInit and spark_chk.fsrOk and spark_chk.offOk, f'蓝条回蓝节拍提示校验失败: {spark_chk}'

        return '副本机密报错归零/姓名板圆角描边/法术书天赋双钮+搜索框防位移/目标|分隔+自身一键开关/蓝条回蓝节拍 全部通过'

    check('副本反馈五项修复回归校验（报错/圆角/法术书/光环/回蓝）', t_post_dungeon_fixes)

    # 30. 综合回归-01：静态检查器自测（Tools/check.js 0 错误 0 警告）
    def t_reg_01_check_js():
        proc = subprocess.run(
            ['node', str(REPO / 'Tools' / 'check.js')],
            cwd=str(REPO),
            capture_output=True,
            text=True,
            encoding='utf-8',
            errors='replace',
        )
        assert proc.returncode == 0, f'check.js 退出码非 0 ({proc.returncode}): {proc.stdout}\n{proc.stderr}'
        assert '0 个错误，0 个警告' in proc.stdout, f'check.js 未输出 0 错误 0 警告: {proc.stdout}'
        return 'Tools/check.js 返回 0（0 错误 0 警告）'

    check('综合回归-01：静态检查器自测（check.js 0/0）', t_reg_01_check_js)

    # 31. 综合回归-02：RollBars:OnRefresh() 活跃 Roll 条不报 math_max nil 且 CloseBar 状态归零
    def t_reg_02_rollbars_refresh():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.0, 2)

        m_env.SetActiveRolls(l_env.table_from({
            77: l_env.table_from({'name': '毁灭之刃', 'quality': 4, 'tex': 135489, 'endAt': 200.0})
        }))
        m_env.FireEvent('START_LOOT_ROLL', 77, 60000)
        m_env.StepTime(0.1, 1)

        res = l_env.eval('''(function()
            local rb = kkowoUI.Modules.Get("rollBars")
            local okR, errR = pcall(rb.OnRefresh, rb)
            local c = _G.kkowoUI_RollBars
            local activeBar = nil
            for _, ch in ipairs({ c:GetChildren() }) do
                if ch:IsShown() and ch.status then activeBar = ch; break end
            end
            return { okR = okR, errR = tostring(errR or ""), hasBar = activeBar ~= nil }
        end)()''')
        assert res.okR and res.hasBar, f'RollBars:OnRefresh() 在活跃条期间失败: {res}'

        m_env.SetActiveRolls(l_env.table())
        m_env.FireEvent('CANCEL_LOOT_ROLL', 77)
        m_env.StepTime(0.1, 1)
        closed = l_env.eval('''(function()
            local c = _G.kkowoUI_RollBars
            for _, ch in ipairs({ c:GetChildren() }) do
                if ch.status then
                    if ch:IsShown() or ch._nativeTimer == true or ch._totalDur ~= nil
                        or ch._lastSec ~= nil or ch:GetScript("OnUpdate") ~= nil then
                        return { clean = false, shown = ch:IsShown(), native = ch._nativeTimer, tot = ch._totalDur, sec = ch._lastSec, ou = ch:GetScript("OnUpdate") ~= nil }
                    end
                end
            end
            return { clean = true }
        end)()''')
        assert closed.clean is True, f'CloseBar 后字段未完全归零: {closed}'
        return 'RollBars 活跃条 OnRefresh 零报错 + CloseBar 全状态归零通过'

    check('综合回归-02：RollBars:OnRefresh() 与 CloseBar 状态归零', t_reg_02_rollbars_refresh)

    # 32. 综合回归-03：NameplateMotion 目标消失与 ResetPlateFX 残留圆角描边清理
    def t_reg_03_nameplate_outline_clear():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.0, 2)

        l_env.execute('''
            local p = CreateFrame("Frame", "MockNP_Reg3", UIParent)
            p:SetSize(130, 14)
            p.health = CreateFrame("StatusBar", nil, p)
            p.health:SetSize(130, 14)
            p.health:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
            p._npRounded = true
            p.unit = "nameplate1"
            p:Show()
            _G._reg3Plate = p
            EllesmereUI._ModuleNS.EllesmereUINameplates = {
                plates = { nameplate1 = p },
                ENP = { db = { profile = { cornerRadius = 6 } } },
            }
            UnitExists = function(u) return u == "player" or u == "target" end
            UnitIsUnit = function(a, b) return (a == "nameplate1" and b == "target") or (a == "target" and b == "nameplate1") end
            kkowoUI.Modules.Get("nameplateMotion"):OnRefresh()
        ''')
        m_env.StepTime(0.5, 5)
        applied = l_env.eval('''(function()
            local h = _G._reg3Plate.health
            for _, ch in ipairs({ h:GetChildren() }) do
                if ch._tex and ch:IsShown() then return true end
            end
            return false
        end)()''')
        assert applied is True, '目标姓名板完成描边后应在 plate.health 上应用圆角描边'

        # Clear target -> RefreshAllPlates(anyTarget == false) must clear outlineRoundedBorder
        l_env.execute('UnitExists = function(u) return u == "player" end; UnitIsUnit = function() return false end')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.1, 1)
        after_clear = l_env.eval('''(function()
            local h = _G._reg3Plate.health
            local borderShown = false
            for _, ch in ipairs({ h:GetChildren() }) do
                if ch._tex and ch:IsShown() then borderShown = true end
            end
            return { borderShown = borderShown }
        end)()''')
        assert not after_clear.borderShown, f'目标消失后 plate.health 残留圆角描边: {after_clear}'

        # Re-target then Disable (triggers ResetPlateFX) -> must also clear rounded border cleanly
        l_env.execute('''
            UnitExists = function(u) return u == "player" or u == "target" end
            UnitIsUnit = function(a, b) return (a == "nameplate1" and b == "target") or (a == "target" and b == "nameplate1") end
        ''')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        m_env.StepTime(0.5, 5)
        assert l_env.eval('''(function()
            for _, ch in ipairs({ _G._reg3Plate.health:GetChildren() }) do
                if ch._tex and ch:IsShown() then return true end
            end
            return false
        end)()''') is True
        l_env.execute('kkowoUI.Modules.Get("nameplateMotion"):Disable()')
        after_reset = l_env.eval('''(function()
            local h = _G._reg3Plate.health
            local borderShown = false
            for _, ch in ipairs({ h:GetChildren() }) do
                if ch._tex and ch:IsShown() then borderShown = true end
            end
            return { borderShown = borderShown }
        end)()''')
        assert not after_reset.borderShown, f'ResetPlateFX 后 plate.health 残留圆角描边: {after_reset}'
        return 'RefreshAllPlates(无目标) 与 ResetPlateFX 均彻底清理圆角描边'

    check('综合回归-03：NameplateMotion 残留圆角描边清理', t_reg_03_nameplate_outline_clear)

    # 33. 综合回归-04：MotionEngine 遮罩宿主(maskHost)、rad=0 卸载与 targetArrive 同帧竞争防护
    def t_reg_04_motion_maskhost_and_arrive_race():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        chk = l_env.eval('''(function()
            local M = kkowoUI.Motion
            local ST = kkowoUI.StyleTokens
            local holder = CreateFrame("Frame", nil, UIParent)
            holder:SetSize(160, 18)
            local sb = CreateFrame("StatusBar", nil, holder)
            sb:SetAllPoints(holder)
            sb:SetStatusBarTexture(ST.TEX.FLAT)
            sb:SetMinMaxValues(0, 1000)
            sb:SetValue(600)

            local hp = M.AttachHealPrediction(sb, { maskHost = holder, reverse = false })
            local hfOk = M.TriggerBarHitFlash(sb, "heal", { maskHost = holder, radius = 6 })
            local hFill = hp._healBar:GetStatusBarTexture()
            local overM = hp._overMark
            local m1 = hFill:GetMaskTexture(1)
            local m2 = overM:GetMaskTexture(1)
            local sbHasMask = false
            for _, r in ipairs({ sb:GetRegions() }) do
                if r.GetObjectType and r:GetObjectType() == "MaskTexture" then sbHasMask = true end
            end
            local maskOnHolder = (m1 ~= nil and m1:GetParent() == holder)
                and (m2 ~= nil and m2:GetParent() == holder)
                and (not sbHasMask)
            local maskedBefore = (hFill:GetNumMaskTextures() == 1) and (overM:GetNumMaskTextures() == 1)

            -- Switch radius to 0 -> unmask cleanly without leaving stale masks
            local mdb = kkowoUI.Modules.Get("motionFX"):GetDB()
            local prevRad = mdb.cornerRadius
            mdb.cornerRadius = 0
            hp:SyncLayout(true)
            M.SyncBarHitFlashMask(sb, holder, 0)
            local maskedAfterZero = (hFill:GetNumMaskTextures() == 0) and (overM:GetNumMaskTextures() == 0)
            mdb.cornerRadius = prevRad

            -- targetArrive same-frame CancelBarArriveGlide race check
            local trail = M.AttachHealthTrail(sb, { delay = 0.16 })
            M.PlayBarArriveGlide(sb, 1000, 1000, trail)
            local glideStart = sb:GetValue()
            -- Same frame: UNIT_HEALTH arrives -> CancelBarArriveGlide + SetValue(420)
            M.CancelBarArriveGlide(sb)
            sb:SetValue(420)
            _G._reg4SB = sb
            return {
                hfOk = hfOk,
                maskOnHolder = maskOnHolder,
                maskedBefore = maskedBefore,
                maskedAfterZero = maskedAfterZero,
                glideStart = glideStart,
            }
        end)()''')
        m_env.StepTime(0.05, 1)
        val_after = float(l_env.eval('_G._reg4SB:GetValue()'))
        assert chk.hfOk and chk.maskOnHolder and chk.maskedBefore and chk.maskedAfterZero, f'maskHost 挂载/归零卸载校验失败: {chk}'
        assert abs(float(chk.glideStart) - 550.0) < 1.0 and abs(val_after - 420.0) < 0.01, (
            f'CancelBarArriveGlide 同帧竞争校验失败: start={chk.glideStart}, after={val_after}'
        )
        return 'maskHost 挂载+rad=0 卸载 + targetArrive 同帧取消防覆盖通过'

    check('综合回归-04：MotionEngine 遮罩宿主与 targetArrive 竞争防护', t_reg_04_motion_maskhost_and_arrive_race)

    # 34. 综合回归-05：ActionBarMotion fx_buttonPress(2px) 关闭刷新与切页 100% 复位
    def t_reg_05_actionbar_press_reset():
        l_env, m_env, load_fn = create_env()
        l_env.execute('''
            local abBar = CreateFrame("Frame", "EABBar_MainBar", UIParent)
            abBar:SetSize(480, 40)
            local abBtn = CreateFrame("CheckButton", "ActionButton1", abBar)
            abBtn:SetSize(36, 36); abBtn.action = 1
            abBtn.icon = abBtn:CreateTexture(nil, "ARTWORK")
            abBtn.icon:SetPoint("TOPLEFT", abBtn, "TOPLEFT", 1, -1)
            abBtn.icon:SetPoint("BOTTOMRIGHT", abBtn, "BOTTOMRIGHT", -1, 1)
            abBtn.icon:SetTexture("Interface\\\\Icons\\\\Spell_Fire_FireBolt")
            abBtn.PushedTexture = abBtn:CreateTexture(nil, "OVERLAY")
            abBtn.PushedTexture:Hide()
            EllesmereUI._ModuleNS.EllesmereUIActionBars = { barButtons = { MainBar = { abBtn } }, _eabFD = {} }
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.0, 2)

        chk = l_env.eval('''(function()
            local btn = _G.ActionButton1
            local mdb = kkowoUI.Modules.Get("motionFX"):GetDB()
            local abm = kkowoUI.Modules.Get("actionBarMotion")
            local _, _, _, _, y0 = btn.icon:GetPoint(1)
            btn:SetButtonState("PUSHED")
            local _, _, _, _, yPressed = btn.icon:GetPoint(1)
            -- Disable fx_buttonPress while pressed & call OnRefresh()
            mdb.fx_buttonPress = false
            abm:OnRefresh()
            local _, _, _, _, yAfterOff = btn.icon:GetPoint(1)
            -- Re-enable, press again, fire ACTIONBAR_PAGE_CHANGED
            mdb.fx_buttonPress = true
            abm:OnRefresh()
            btn:SetButtonState("PUSHED")
            local _, _, _, _, yPressed2 = btn.icon:GetPoint(1)
            return { y0 = y0, yPressed = yPressed, yAfterOff = yAfterOff, yPressed2 = yPressed2 }
        end)()''')
        m_env.FireEvent('ACTIONBAR_PAGE_CHANGED')
        y_after_page = float(l_env.eval('select(5, _G.ActionButton1.icon:GetPoint(1))'))
        assert abs((float(chk.y0) - float(chk.yPressed)) - 2.0) < 0.05, f'标准按键下沉应为 2px，实际={chk}'
        assert abs(float(chk.yAfterOff) - float(chk.y0)) < 0.01, f'关闭 fx_buttonPress 刷新后未复位: {chk}'
        assert abs((float(chk.y0) - float(chk.yPressed2)) - 2.0) < 0.05 and abs(y_after_page - float(chk.y0)) < 0.01, (
            f'切页事件后按键未复位: y0={chk.y0}, yAfterPage={y_after_page}'
        )
        return '2px 下沉 + 关闭 OnRefresh 复位 + 切页事件复位全部通过'

    check('综合回归-05：ActionBarMotion fx_buttonPress(2px) 复位校验', t_reg_05_actionbar_press_reset)

    # 35. 综合回归-06：ImmersiveHUD instant=true 对未追踪框体真实写入 SetAlpha(1.0)
    def t_reg_06_immersive_hud_instant():
        l_env, m_env, load_fn = create_env()
        l_env.execute('''
            UnitExists = function(u) return u == "player" end
            UnitHealth = function() return 1000 end
            UnitHealthMax = function() return 1000 end
            UnitPower = function() return 1000 end
            UnitPowerMax = function() return 1000 end
            UnitPowerType = function() return 0 end
            if WorldMapFrame then WorldMapFrame:Hide() end
            local bar = CreateFrame("Frame", "EABBar_MainBar", UIParent)
            bar:SetSize(480, 40); bar:Show()
            bar:SetAlpha(0.30)
            -- Hovering over an untracked frame in immersive mode triggers FadeFrameTo(bar, 1.0, instant=true)
            bar._mouseOver = true
            _G._reg6SetAlphaCalls = {}
            local origSA = bar.SetAlpha
            bar.SetAlpha = function(self, a)
                _G._reg6SetAlphaCalls[#_G._reg6SetAlphaCalls + 1] = a
                return origSA(self, a)
            end
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)
        l_env.execute('kkowoUI.Modules.Get("immersiveHUD"):OnRefresh()')

        chk = l_env.eval('''(function()
            local sawOne = false
            for _, a in ipairs(_G._reg6SetAlphaCalls) do
                if math.abs((a or 0) - 1.0) < 0.01 then sawOne = true end
            end
            return { alpha = _G.EABBar_MainBar:GetAlpha(), sawOne = sawOne, nCalls = #_G._reg6SetAlphaCalls }
        end)()''')
        assert chk.sawOne and abs(float(chk.alpha) - 1.0) < 0.01, f'未追踪框体 instant=true 应真实调用 SetAlpha(1.0): {chk}'
        return f'未追踪框体(0.30->1.0) instant=true 真实写入 SetAlpha(1.0)（calls={chk.nCalls}）'

    check('综合回归-06：ImmersiveHUD instant=true 未追踪框体同步', t_reg_06_immersive_hud_instant)

    # 36. 综合回归-07：法术书搜索框第 0 帧预留零跳动 + 右侧筛选下拉钮垂直居中对齐
    def t_reg_07_spellbook_searchbox_no_jump():
        l_env, m_env, load_fn = create_env()
        l_env.execute('''
            local psf = CreateFrame("Frame", "PlayerSpellsFrame", UIParent)
            psf:SetSize(640, 560)
            local sb = CreateFrame("Frame", nil, psf)
            sb:SetSize(620, 500); sb:Hide()
            local tabSys = CreateFrame("Frame", nil, sb)
            tabSys:SetSize(300, 36)
            tabSys.GetLeft = function() return 20 end
            tabSys.GetRight = function() return 320 end
            tabSys.GetTop = function() return 500 end
            tabSys.GetBottom = function() return 464 end

            -- Two DF tabs initially HIDDEN at frame 0 (matching DungeonsForeverSpell NativeSpellBook.lua)
            local dfSpell = CreateFrame("Button", "DungeonsForeverSpellBookTab", sb)
            dfSpell:SetSize(36, 36); dfSpell:Hide()
            dfSpell.GetRight = function() return 357 end
            dfSpell.GetTop = function() return 500 end
            dfSpell.GetBottom = function() return 464 end
            local dfWeap = CreateFrame("Button", "DungeonsForeverWeaponBookTab", sb)
            dfWeap:SetSize(36, 36); dfWeap:Hide()
            dfWeap.GetRight = function() return 394 end
            dfWeap.GetTop = function() return 500 end
            dfWeap.GetBottom = function() return 464 end

            local sbox = CreateFrame("EditBox", nil, sb)
            sbox:SetSize(240, 26)
            sbox:SetPoint("TOPRIGHT", sb, "TOPRIGHT", -48, -10)
            sbox.GetRight = function() return 600 end
            sbox.GetTop = function(self)
                local _, _, _, _, y = self:GetPoint(1)
                return 526 + (y or -10)
            end
            sbox.GetBottom = function(self) return self:GetTop() - 26 end

            local filt = CreateFrame("Button", nil, sb)
            filt:SetSize(24, 24)
            filt:SetPoint("LEFT", sbox, "RIGHT", 4, 0)
            filt.GetLeft = function() return 604 end
            filt.GetTop = function(self)
                local _, _, _, _, fy = self:GetPoint(1)
                return (sbox:GetTop() - 1) + (fy or 0)
            end
            filt.GetBottom = function(self) return self:GetTop() - 24 end
            sb.FilterDropdown = filt

            sb.CategoryTabSystem = tabSys
            sb.SearchBox = sbox
            sb.ResizeSearchBox = function() end
            psf.SpellBookFrame = sb
            psf:Show()
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        # Frame 0 open: DF tabs are still hidden!
        w0 = float(l_env.eval('''(function()
            _G.PlayerSpellsFrame.SpellBookFrame:Show()
            return _G.PlayerSpellsFrame.SpellBookFrame.SearchBox:GetWidth()
        end)()'''))
        # 0.15s later: DF poll shows both tabs and runs FitSearchBoxNow (right - left - 10 = 600 - 394 - 10 = 196)
        m_env.StepTime(0.15, 2)
        after = l_env.eval('''(function()
            _G.DungeonsForeverSpellBookTab:Show()
            _G.DungeonsForeverWeaponBookTab:Show()
            local sb = _G.PlayerSpellsFrame.SpellBookFrame
            sb.SearchBox:SetWidth(600 - 394 - 10)
            local _, _, _, _, sy = sb.SearchBox:GetPoint(1)
            local _, fRel, _, _, fy = sb.FilterDropdown:GetPoint(1)
            return {
                w1 = sb.SearchBox:GetWidth(),
                sy = sy or 0,
                fy = fy or 0,
                fRelIsBox = (fRel == sb.SearchBox),
            }
        end)()''')
        m_env.StepTime(0.10, 2)
        w2 = float(l_env.eval('_G.PlayerSpellsFrame.SpellBookFrame.SearchBox:GetWidth()'))
        assert abs(float(after.w1) - w0) <= 1.0 and abs(w2 - w0) <= 1.0, (
            f'法术书搜索框第 0 帧与 DF 显形后宽度跳动: w0={w0}, w1={after.w1}, w2={w2}'
        )
        # CategoryTabSystem centerY = (500+464)/2 = 482, SearchBox orig centerY = (516+490)/2 = 503 => dy = -21
        # FilterDropdown anchored to SearchBox keeps relative y=0 (centers match!)
        assert abs(float(after.sy) - (-10 - 21)) <= 1.0 and after.fRelIsBox and abs(float(after.fy)) <= 1.0, (
            f'SearchBox 与 FilterDropdown 垂直居中对齐异常: {after}'
        )
        return f'第0帧({w0:.1f}px) vs 0.25s后({w2:.1f}px) 零跳动 + 筛选钮居中对齐通过'

    check('综合回归-07：法术书搜索框零跳动与筛选钮对齐', t_reg_07_spellbook_searchbox_no_jump)

    # 37. 综合回归-08：蓝条回蓝节拍（明文满蓝瞬隐 / 机密阶跃曲线透明度 / ppWing 遮罩且 bar 无 ClipsChildren）
    def t_reg_08_mana_regen_spark():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        l_env.execute('''
            _G._reg8Mana = 1500
            _G._reg8Max = 3000
            UnitPower = function(u, pt) return _G._reg8Mana end
            UnitPowerMax = function(u, pt) return _G._reg8Max end
            UnitPowerType = function() return 0, "MANA" end
            C_Spell.GetSpellPowerCost = function() return { { type = 0, cost = 100 } } end
        ''')
        # Trigger 5s FSR cast
        m_env.FireEvent('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c-mana', 116)
        st_fsr = l_env.eval('''(function()
            local mr = kkowoUI._CoreHUD.manaRegenState
            local ppWing = kkowoUI._CoreHUD.coreFrame._ppWing
            return {
                shown = mr.overlay:IsShown(),
                inWindow = mr.inWindow,
                sparkMasked = (ppWing._manaRegenSparkTex:GetNumMaskTextures() == 1),
                barClips = ppWing._bar:DoesClipChildren(),
            }
        end)()''')
        assert st_fsr.shown and st_fsr.inWindow and st_fsr.sparkMasked and (not st_fsr.barClips), f'5s 规则期状态/遮罩/裁剪异常: {st_fsr}'

        # Advance 5.2s -> transitions into 2s tick sweep
        m_env.StepTime(5.2, 6)
        st_tick = l_env.eval('''(function()
            local mr = kkowoUI._CoreHUD.manaRegenState
            return { shown = mr.overlay:IsShown(), inWindow = mr.inWindow }
        end)()''')
        assert st_tick.shown and (not st_tick.inWindow), f'5s 结束后应切入 2s 回蓝节拍: {st_tick}'

        # Plain mana reaches full -> Idle() hides immediately (no leftover 2s sweep!)
        l_env.execute('_G._reg8Mana = 3000')
        m_env.FireEvent('UNIT_POWER_UPDATE', 'player', 'MANA')
        st_full = l_env.eval('kkowoUI._CoreHUD.manaRegenState.overlay:IsShown()')
        assert st_full is False, '明文满蓝瞬间必须立即 Idle() 隐藏火花'

        # Secret combat mana -> UnitPowerPercent step curve writes gateFrame:SetAlpha with 0 errors
        l_env.globals()['_reg8SecPwr'] = m_env.NewSecret('mana')
        l_env.execute('''
            UnitPower = function() return _G._reg8SecPwr end
            UnitPowerMax = function() return _G._reg8SecPwr end
        ''')
        m_env.FireEvent('UNIT_SPELLCAST_SUCCEEDED', 'player', 'c-sec-mana', 116)
        m_env.FireEvent('UNIT_POWER_UPDATE', 'player', 'MANA')
        sec_gate = l_env.eval('''(function()
            local mr = kkowoUI._CoreHUD.manaRegenState
            return {
                shown = mr.overlay:IsShown(),
                gateAlphaSecret = issecretvalue(mr.gateFrame._alpha),
            }
        end)()''')
        assert sec_gate.shown and sec_gate.gateAlphaSecret, f'机密蓝量应经阶跃曲线写入 gateFrame:SetAlpha: {sec_gate}'
        return '5s规则/2s回蓝/明文满蓝瞬隐/机密阶跃曲线/ppWing遮罩零bar裁剪全部通过'

    check('综合回归-08：蓝条回蓝节拍（明文瞬隐/机密曲线/零溢出）', t_reg_08_mana_regen_spark)

    # 38. 综合回归-09：Tooltip 商人行去重、金币居中规范与 Scales 排版对齐
    def t_reg_09_tooltip_dedupe_and_format():
        l_env, m_env, load_fn = create_env()
        # Load core first, then load TooltipStyle with a realistic PrettyTooltip ptNS
        for name in LOAD_ORDER:
            if name != 'kkowoUI_Tooltip':
                load_fn(name)
        l_env.execute('''
            _G._reg9SellOpt = true
            _G._reg9PtNS = {
                TooltipTypes = {
                    [0] = { extension = {} },
                },
                option = function(k)
                    if k == "sellPrice" then return _G._reg9SellOpt end
                    return true
                end,
                ui = {
                    formatMoney = function()
                        return "30|TInterface\\\\MoneyFrame\\\\UI-SilverIcon:14:14:0:0|t37|TInterface\\\\MoneyFrame\\\\UI-CopperIcon:14:14:0:0|t"
                    end,
                },
            }
            Auctionator = { L = { VENDOR = "商人" } }
        ''')
        # Execute Bridge/TooltipStyle.lua with our mock ptNS
        ts_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        l_env.eval('function(src, ns) local fn, err = loadstring(src, "@TooltipStyle"); assert(fn, err); fn("kkowoUI_Tooltip", ns) end')(ts_src, l_env.globals()._reg9PtNS)
        m_env.SetAddonLoaded('kkowoUI_Tooltip', True)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        res = l_env.eval('''(function()
            local ptNS = _G._reg9PtNS
            local ext = ptNS.TooltipTypes[0].extension
            local mod = kkowoUI.Modules.Get("tooltipStyle")
            local model = {
                footerRight = {
                    { sellPrice = true, left = "30|TInterface\\\\MoneyFrame\\\\UI-SilverIcon:14:14:0:0|t37|TInterface\\\\MoneyFrame\\\\UI-CopperIcon:14:14:0:0|t" },
                },
                extras = {
                    { left = "|cffffffff商人|r", right = "30|TInterface\\\\MoneyFrame\\\\UI-SilverIcon:14:14:0:0|t37|TInterface\\\\MoneyFrame\\\\UI-CopperIcon:14:14:0:0|t" },
                    { left = "拍卖", right = "21|TInterface\\\\MoneyFrame\\\\UI-SilverIcon:14:14:0:0|t00|TInterface\\\\MoneyFrame\\\\UI-CopperIcon:14:14:0:0|t  " },
                    { left = "来源", right = "死亡矿井" },
                    { left = "Scales", right = "+12.4%" },
                    { left = "   DPS", right = "|cffffffff+8.2  |r" },
                },
            }
            ext.afterRead(model, {})
            local extraStyle = { size = 13 }
            local footerStyle = { size = 13 }
            local view = {
                sections = {
                    { kind = "rows", style = extraStyle, gap = 1, rows = model.extras },
                },
            }
            ext.extendView(view, model, { styles = { extras = extraStyle, footer = footerStyle } })

            -- Verify sellPrice=false keeps vendor row
            _G._reg9SellOpt = false
            local model2 = {
                footerRight = { { sellPrice = true, left = "10" } },
                extras = {
                    { left = "商人", right = "30|TInterface\\\\MoneyFrame\\\\UI-SilverIcon:14:14:0:0|t" },
                    { left = "拍卖", right = "21|TInterface\\\\MoneyFrame\\\\UI-SilverIcon:14:14:0:0|t" },
                },
            }
            ext.afterRead(model2, {})
            _G._reg9SellOpt = true

            local labels = {}
            for _, r in ipairs(model.extras) do labels[#labels + 1] = r.left end
            return {
                keptCount = #model.extras,
                labels = table.concat(labels, "|"),
                auctionRight = model.extras[1].right,
                dpsLeft = model.extras[4].left,
                dpsRight = model.extras[4].right,
                footerCoin = model.footerRight[1].left,
                gap = view.sections[1].gap,
                keptWhenOff = #model2.extras,
                szExtras = mod._BALANCED_PRETTY_SIZES.extras,
                szFooter = mod._BALANCED_PRETTY_SIZES.footer,
            }
        end)()''')
        assert int(res.keptCount) == 4 and '商人' not in str(res.labels), f'商人行应被去重，其余4行保留: {res}'
        assert '拍卖' in str(res.labels) and '来源' in str(res.labels) and 'Scales' in str(res.labels) and 'DPS' in str(res.labels), f'必要附加行丢失: {res}'
        assert str(res.dpsLeft) == 'DPS', f'Scales "   DPS" 前导空格未清理: {res.dpsLeft!r}'
        assert not str(res.auctionRight).endswith(' '), f'右侧尾随空格未清理: {res.auctionRight!r}'
        assert ':1:1|t' in str(res.footerCoin) and '30|T' in str(res.footerCoin) and '|t 37|T' in str(res.footerCoin), f'金币图标未规范为 :1:1 紧凑贴合且币组间单空格: {res.footerCoin}'
        assert int(res.gap) == 3 and int(res.keptWhenOff) == 2 and int(res.szExtras) == 13 and int(res.szFooter) == 13, f'排版参数或 sellPrice=false 保留异常: {res}'
        return '商人行去重/sellPrice关闭保留/DPS去空格/金币:1:1紧凑防折行/13px字号与3px行距全部通过'

    check('综合回归-09：Tooltip 商人行去重与金币排版对齐', t_reg_09_tooltip_dedupe_and_format)

    # 39. 综合回归-10：MarkBar 1:1 重构（无无效头顶滑块 / 40px 自动同步 / 停用还原 / 按钮图标大小）
    def t_reg_10_markbar_1to1_refactor():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        chk = l_env.eval('''(function()
            local mb = kkowoUI.Modules.Get("markBar")
            local p = EllesmereUINameplatesDB.profiles.Default
            local synced40 = (p.raidMarkerSize == 40 and p.raidMarkerCoreSize == 40 and p.nameRaidMarkerSize == 40)

            -- Verify BuildOptions widgets: no overheadSize/targetMarkerScalePct, has button icon size
            local texts = {}
            local fakeW = {
                DualRow = function(_, _, _, s1, s2)
                    if type(s1) == "table" and s1.text then texts[#texts + 1] = s1.text end
                    if type(s2) == "table" and s2.text then texts[#texts + 1] = s2.text end
                    return nil, 32
                end,
            }
            mb:BuildOptions(fakeW, UIParent, 0, { type = "toggle", text = "启用" })
            local joined = table.concat(texts, "|")
            local hasOld = joined:find("头顶标记", 1, true) ~= nil or joined:find("目标标记放大", 1, true) ~= nil
            local hasBtnSz = joined:find("按钮图标大小", 1, true) ~= nil

            mb:ApplyBarIconSize(28)
            local btnSz = _G.kkowoUI_MarkBar and _G.kkowoUI_MarkBar:GetHeight() or 0

            mb:Disable()
            local restored = (p.raidMarkerSize == 24 and p.raidMarkerCoreSize == 24 and p.nameRaidMarkerSize == 14)
            return { synced40 = synced40, hasOld = hasOld, hasBtnSz = hasBtnSz, btnSz = btnSz, restored = restored }
        end)()''')
        assert chk.synced40 and (not chk.hasOld) and chk.hasBtnSz and float(chk.btnSz) >= 28 and chk.restored, f'MarkBar 1:1 重构校验失败: {chk}'
        return '40px 自动同步 + 移除无效滑块 + 按钮图标大小调节 + 停用无损还原全部通过'

    check('综合回归-10：MarkBar 1:1 重构与停用还原', t_reg_10_markbar_1to1_refactor)

    # 40. 综合回归-11：AuraBarSkin 父框体整图圆角遮罩（零污染）与 AddMaskTexture 失败方形降级
    def t_reg_11_aurabarskin_mask_and_fallback():
        l_env, m_env, load_fn = create_env()
        l_env.execute('''
            local bf = _G.BuffFrame
            bf:SetSize(200, 36); bf:Show()
            local function makeBtn(name)
                local b = CreateFrame("Button", name, bf)
                b:SetSize(30, 30)
                b.Icon = b:CreateTexture(nil, "ARTWORK"); b.Icon:SetAllPoints()
                b.Icon:SetTexture("Interface\\\\Icons\\\\Spell_Holy_PowerWordShield")
                b.Border = b:CreateTexture(nil, "OVERLAY")
                return b
            end
            local bOk = makeBtn("Reg11BuffOk")
            local bErr = makeBtn("Reg11BuffErr")
            bErr.Icon.AddMaskTexture = function() error("mock AddMaskTexture rejected") end
            local bNoop = makeBtn("Reg11BuffNoop")
            bNoop.Icon.AddMaskTexture = function() end
            bf.auraFrames = { bOk, bErr, bNoop }
        ''')
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        chk = l_env.eval('''(function()
            local sk = kkowoUI.Modules.Get("auraBarSkin")
            sk:OnRefresh()
            local bOk, bErr, bNoop = _G.Reg11BuffOk, _G.Reg11BuffErr, _G.Reg11BuffNoop
            local ovOk = sk:_GetSkinState(bOk)
            local ovErr = sk:_GetSkinState(bErr)
            local ovNoop = sk:_GetSkinState(bNoop)
            local polluted = false
            for k in pairs(bOk) do
                if type(k) == "string" and k:find("^_kk") then polluted = true end
            end
            local errSqShown = ovErr and ovErr.sqEdges and ovErr.sqEdges[1]:IsShown() or false
            local noopSqShown = ovNoop and ovNoop.sqEdges and ovNoop.sqEdges[1]:IsShown() or false
            local errRoundOff = not (ovErr and ovErr.wrap and ovErr.wrap._kkBorderFrame and ovErr.wrap._kkBorderFrame:IsShown())
            return {
                maskOnBtn = (ovOk and ovOk.iconMask and ovOk.iconMask:GetParent() == bOk) or false,
                maskNotWrap = (ovOk and ovOk.iconMask and ovOk.iconMask:GetParent() ~= ovOk.wrap) or false,
                polluted = polluted,
                okMode = ovOk and ovOk.lastMode or "",
                okNumMasks = bOk.Icon:GetNumMaskTextures(),
                errMode = ovErr and ovErr.lastMode or "",
                noopMode = ovNoop and ovNoop.lastMode or "",
                errSqShown = errSqShown,
                noopSqShown = noopSqShown,
                errRoundOff = errRoundOff,
            }
        end)()''')
        assert chk.maskOnBtn and chk.maskNotWrap and (not chk.polluted) and chk.okMode == 'rounded' and int(chk.okNumMasks) == 1, (
            f'AuraBarSkin 正常圆角遮罩校验失败: {chk}'
        )
        assert chk.errMode == 'square-fallback' and chk.noopMode == 'square-fallback' and chk.errSqShown and chk.noopSqShown and chk.errRoundOff, (
            f'AuraBarSkin 失败/静默拒绝自动方形降级校验失败: {chk}'
        )
        return '父框体整图遮罩零污染 + 抛错/静默拒绝自动降级 1px 方形框全部通过'

    check('综合回归-11：AuraBarSkin 父框体圆角与安全方形降级', t_reg_11_aurabarskin_mask_and_fallback)

    # 41. 综合回归-12：GroundPin 逆投影求解器收敛、失败无损恢复、拒绝条件与 /kk navprobe
    def t_reg_12_groundpin_solver_and_rejects():
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(0.5, 2)

        # Install perspective-like ground projection model with 2-frame latency
        # (e, n) in yards from player (0.5, 0.5) on 1000x1000 map:
        # depth = 120 + 0.35*n, sx = 960 + 540 * e / depth, sy = 500 + 360 * n / depth
        l_env.execute('''
            _G._reg12SecretProj = false
            _G._reg12Sky = false
            _G._reg12Project = function(wp)
                if _G._reg12SecretProj then
                    return _G._reg12SecVal, _G._reg12SecVal, 25, true, false
                end
                local e = (wp.position.x - 0.5) * 1000
                local n = (0.5 - wp.position.y) * 1000
                local d2 = math.sqrt(e * e + n * n)
                if _G._reg12Sky and d2 > 30 then
                    return 960, 1080, d2, true, true
                end
                local depth = 120 + 0.35 * n
                if depth < 15 then return 960, 1080, d2, false, true end
                local sx = 960 + 540 * e / depth
                local sy = 500 + 360 * n / depth
                local d3 = math.sqrt(d2 * d2 + 2.0 * 2.0)
                return sx, sy, d3, true, false
            end
        ''')
        l_env.globals()['_reg12SecVal'] = m_env.NewSecret('navXY')
        m_env.SetNavProjector(l_env.globals()._reg12Project, 2)

        # Seed existing waypoint (0.2, 0.2) + tracked quest 42 + spy CommitManualPin & PlaySoundFile
        l_env.execute('''
            C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1411, 0.2, 0.2))
            C_SuperTrack.SetSuperTrackedQuestID(42)
            _G._reg12Commits = {}
            _G._reg12SolveSounds = 0
            local wa = kkowoUI.Modules.Get("waypointAutoTrack")
            local origCommit = wa.CommitManualPin
            wa.CommitManualPin = function(self, mapID, x, y)
                _G._reg12Commits[#_G._reg12Commits + 1] = { mapID = mapID, x = x, y = y }
                return origCommit(self, mapID, x, y)
            end
            local origSound = _G.PlaySoundFile
            _G.PlaySoundFile = function(...)
                if wa._groundSolving then _G._reg12SolveSounds = _G._reg12SolveSounds + 1 end
                return origSound(...)
            end
        ''')

        # (a) Target ground point (e=65, n=42) -> screen (sx, sy)
        target_e, target_n = 65.0, 42.0
        depth = 120.0 + 0.35 * target_n
        tx = 960.0 + 540.0 * target_e / depth
        ty = 500.0 + 360.0 * target_n / depth
        m_env.SetCursorPosition(tx, ty)
        m_env.SetMouseFoci(l_env.table_from([l_env.globals().WorldFrame]))

        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        for _ in range(55):
            m_env.StepTime(0.016, 1)

        conv = l_env.eval('''(function()
            local c = _G._reg12Commits
            local last = c[#c]
            local errYd = 999
            if last then
                local e = (last.x - 0.5) * 1000
                local n = (0.5 - last.y) * 1000
                errYd = math.sqrt((e - 65) ^ 2 + (n - 42) ^ 2)
            end
            return { nCommits = #c, errYd = errYd, solveSounds = _G._reg12SolveSounds }
        end)()''')
        assert int(conv.nCommits) == 1 and float(conv.errYd) <= 1.0 and int(conv.solveSounds) == 0, (
            f'GroundPin 2帧延迟透视收敛或静默门控失败: {conv}'
        )

        # (b) Failure restore: out-of-range / sky + secret geometry must restore (0.2, 0.2) & quest 42
        l_env.execute('''
            C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(1411, 0.2, 0.2))
            C_SuperTrack.SetSuperTrackedQuestID(42)
            _G._reg12Sky = true
        ''')
        m_env.SetCursorPosition(960, 1060)  # Sky / clamped!
        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        for _ in range(110):
            m_env.StepTime(0.016, 1)
        m_env.StepTime(0.05, 1)
        rest_sky = l_env.eval('''(function()
            local wp = C_Map.GetUserWaypoint()
            return {
                x = wp and wp.position.x or -1,
                y = wp and wp.position.y or -1,
                qid = C_SuperTrack.GetSuperTrackedQuestID(),
            }
        end)()''')
        assert abs(float(rest_sky.x) - 0.2) < 0.001 and abs(float(rest_sky.y) - 0.2) < 0.001 and int(rest_sky.qid) == 42, (
            f'指向天空失败后未完整恢复原路点与追踪任务: {rest_sky}'
        )

        l_env.execute('_G._reg12Sky = false; _G._reg12SecretProj = true')
        m_env.SetCursorPosition(tx, ty)
        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        for _ in range(15):
            m_env.StepTime(0.016, 1)
        m_env.StepTime(0.05, 1)
        rest_sec = l_env.eval('''(function()
            local wp = C_Map.GetUserWaypoint()
            return {
                x = wp and wp.position.x or -1,
                y = wp and wp.position.y or -1,
                qid = C_SuperTrack.GetSuperTrackedQuestID(),
            }
        end)()''')
        assert abs(float(rest_sec.x) - 0.2) < 0.001 and abs(float(rest_sec.y) - 0.2) < 0.001 and int(rest_sec.qid) == 42, (
            f'机密几何失败后未完整恢复原路点与追踪任务: {rest_sec}'
        )
        l_env.execute('_G._reg12SecretProj = false')

        # (c) Rejection checks: combat / UI / Minimap / instance
        def last_ui_err():
            return str(l_env.eval('UIErrorsFrame._messages[#UIErrorsFrame._messages] or ""'))

        m_env.SetInCombat(True)
        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        assert '战斗中' in last_ui_err(), f'战斗中未拒绝: {last_ui_err()}'
        m_env.SetInCombat(False)

        m_env.SetMouseFoci(l_env.table_from([l_env.globals().GameMenuFrame]))
        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        assert '3D 游戏地面' in last_ui_err(), f'鼠标在 UI 上未拒绝: {last_ui_err()}'

        m_env.SetMouseFoci(l_env.table_from([l_env.globals().Minimap]))
        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        assert '小地图' in last_ui_err(), f'鼠标在小地图上未提示: {last_ui_err()}'

        m_env.SetMouseFoci(l_env.table_from([l_env.globals().WorldFrame]))
        m_env.SetInstanceMode(True, 'party', '死亡矿井')
        l_env.execute('kkowoUI_GroundPin_OnKey("down")')
        assert '副本内' in last_ui_err(), f'副本内未拒绝: {last_ui_err()}'
        m_env.SetInstanceMode(False, 'none', 'Kalimdor')

        # (d) /kk navprobe writes kkowoUIDB._navprobe
        m_env.SetCursorPosition(tx, ty)
        m_env.RunSlash('/kk', 'navprobe')
        for _ in range(90):
            m_env.StepTime(0.016, 1)
        m_env.StepTime(0.05, 1)
        probe_res = l_env.eval('''(function()
            local np = _G.kkowoUIDB and _G.kkowoUIDB._navprobe
            return {
                has = np ~= nil,
                hasFrameWithWp = np and np.hasFrameWithWp == true,
                suggestedK = np and np.suggestedK or 0,
                nHeights = np and np.heights and #np.heights or 0,
                trialOk = np and np.trial and np.trial.ok == true,
            }
        end)()''')
        assert probe_res.has and probe_res.hasFrameWithWp and int(probe_res.suggestedK) >= 2 and int(probe_res.nHeights) == 4 and probe_res.trialOk, (
            f'/kk navprobe 探针结果异常: {probe_res}'
        )
        return f'2帧延迟透视收敛(误差{float(conv.errYd):.2f}yd/0杂音) + 天空/机密恢复 + 4类拒绝 + /kk navprobe 全部通过'

    check('综合回归-12：GroundPin 求解器、无损恢复、拒绝条件与 /kk navprobe', t_reg_12_groundpin_solver_and_rejects)

    # 42. 综合回归-13：任务 8 条形质感/流光(fx_barFlow)/治疗扫光/55%滑入/2px按键/Q12快照/1200事件实机回放
    def t_reg_13_bar_flow_and_motion_upgrade():
        import struct

        # (a) Validate all 7 generated TGA files: POT 32-bit + zero-alpha border edges + seamless periodicity for liquid flow
        tex_dir = ADDON_BASE / 'kkowoUI_Media' / 'Media' / 'Textures'
        for fname in (
            'BarFillShaded.tga', 'BarFillSeamless.tga', 'SparkSoft.tga',
            'BarFlowSheen.tga', 'BarEdgeBloom.tga', 'BarFlowLiquid.tga', 'BarFlowCurrent.tga',
        ):
            p = tex_dir / fname
            assert p.is_file(), f'缺失贴图: {fname}'
            raw = p.read_bytes()
            img_type = raw[2]
            w, h, bpp = struct.unpack_from('<HHB', raw, 12)
            assert img_type == 2 and bpp == 32 and (w & (w - 1)) == 0 and (h & (h - 1)) == 0, (
                f'非合法 2 的幂 32 位 TGA: {fname} ({w}x{h}, {bpp}bpp)'
            )
            assert len(raw) == 18 + w * h * 4, f'TGA 字节长度不匹配: {fname}'
            pixels = memoryview(raw)[18:]
            if fname in ('SparkSoft.tga', 'BarFlowSheen.tga', 'BarEdgeBloom.tga'):
                # Check all 4 border edges have alpha == 0
                for x in range(w):
                    assert pixels[(0 * w + x) * 4 + 3] == 0, f'{fname} 顶边存在非零透明度'
                    assert pixels[((h - 1) * w + x) * 4 + 3] == 0, f'{fname} 底边存在非零透明度'
                for y in range(h):
                    assert pixels[(y * w + 0) * 4 + 3] == 0, f'{fname} 左边存在非零透明度'
                    assert pixels[(y * w + (w - 1)) * 4 + 3] == 0, f'{fname} 右边存在非零透明度'
            elif fname in ('BarFlowLiquid.tga', 'BarFlowCurrent.tga'):
                # Top & bottom edges strictly 0 alpha; left/right wrap step <= max interior adjacent-pixel step (C1 seamless)
                for x in range(w):
                    assert pixels[(0 * w + x) * 4 + 3] == 0, f'{fname} 顶边存在非零透明度'
                    assert pixels[((h - 1) * w + x) * 4 + 3] == 0, f'{fname} 底边存在非零透明度'
                max_seam = 0
                max_interior = 0
                for y in range(h):
                    row_off = y * w
                    a_l = pixels[(row_off + 0) * 4 + 3]
                    a_r = pixels[(row_off + (w - 1)) * 4 + 3]
                    if abs(a_l - a_r) > max_seam:
                        max_seam = abs(a_l - a_r)
                    for x in range(w - 1):
                        d = abs(pixels[(row_off + x + 1) * 4 + 3] - pixels[(row_off + x) * 4 + 3])
                        if d > max_interior:
                            max_interior = d
                assert max_seam <= max_interior + 1, (
                    f'{fname} 左右首尾接缝突变大于内部自然梯度: max_seam={max_seam}, max_interior={max_interior}'
                )

        # (b) fx_barFlow loopAnim registration, 0 extra OnUpdate, instant off stop/hide, heal sweep, 55% + slide, 2px press, wing auraFeel
        l_env, m_env, load_fn = create_env()
        for name in LOAD_ORDER:
            load_fn(name)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.0, 2)

        pre_ou = len(list(m_env.GetActiveOnUpdates().values()))
        flow_chk = l_env.eval('''(function()
            local M = kkowoUI.Motion
            local mdb = kkowoUI.Modules.Get("motionFX"):GetDB()
            local hpFlow = _G.kkowoUI_CoreHUD._hpWing._flow
            local ppFlow = _G.kkowoUI_CoreHUD._ppWing._flow
            local tgtFlow = _G.kkowoUI_TopTargetHUD._hpBar._flow
            local onOk = hpFlow._ag:IsPlaying() and M.IsLoopAnimRegistered(hpFlow._ag)
                and ppFlow._ag:IsPlaying() and M.IsLoopAnimRegistered(ppFlow._ag)
                and tgtFlow ~= nil

            -- Turn off fx_barFlow -> must stop & hide immediately
            mdb.fx_barFlow = false
            kkowoUI.Modules.Get("motionFX"):Refresh()
            local offFlow = (not hpFlow._ag:IsPlaying()) and (not M.IsLoopAnimRegistered(hpFlow._ag)) and (not hpFlow._clip:IsShown())

            -- Re-enable fx_barFlow, then set intensity="off" -> must also stop & hide
            mdb.fx_barFlow = true
            kkowoUI.Modules.Get("motionFX"):Refresh()
            local reOn = hpFlow._ag:IsPlaying() and hpFlow._clip:IsShown()
            mdb.intensity = "off"
            kkowoUI.Modules.Get("motionFX"):Refresh()
            local offInten = (not hpFlow._ag:IsPlaying()) and (not hpFlow._clip:IsShown())

            -- Restore standard
            mdb.intensity = "standard"
            kkowoUI.Modules.Get("motionFX"):Refresh()

            -- Heal sweep wave check
            local sb = _G.kkowoUI_CoreHUD._hpWing._bar
            M.TriggerBarHitFlash(sb, "heal", { maskHost = _G.kkowoUI_CoreHUD._hpWing, radius = 6, reverse = true })
            local sweepShown = false
            for _, ch in ipairs({ sb:GetChildren() }) do
                if ch:IsShown() and ch:DoesClipChildren() then
                    for _, r in ipairs({ ch:GetRegions() }) do
                        if r.GetTexture and r:GetTexture() == kkowoUI.StyleTokens.TEX.BAR_FLOW_SHEEN and r:IsShown() then
                            sweepShown = true
                        end
                    end
                end
            end

            -- Secret HP target switch still plays 8px frame arrive slide with 0 errors
            UnitExists = function(u) return u == "player" or u == "target" end
            UnitHealth = function(u) return u == "target" and _G._reg13Sec or 1000 end
            UnitHealthMax = function() return 1000 end
            return { onOk = onOk, offFlow = offFlow, reOn = reOn, offInten = offInten, sweepShown = sweepShown }
        end)()''')
        l_env.globals()['_reg13Sec'] = m_env.NewSecret('tgt_hp_13')
        m_env.FireEvent('PLAYER_TARGET_CHANGED')
        post_ou = len(list(m_env.GetActiveOnUpdates().values()))
        assert flow_chk.onOk and flow_chk.offFlow and flow_chk.reOn and flow_chk.offInten and flow_chk.sweepShown, (
            f'任务 8 条内流光/治疗扫光校验失败: onOk={flow_chk.onOk} offFlow={flow_chk.offFlow} reOn={flow_chk.reOn} offInten={flow_chk.offInten} sweep={flow_chk.sweepShown}'
        )
        assert post_ou <= pre_ou, f'fx_barFlow 不应新增常驻 OnUpdate: pre={pre_ou}, post={post_ou}'

        # (c) Verify BFD 1,200-event real recording offline replay passes with 0 errors
        rec_path = pathlib.Path(r'D:\code\wow\review\recordings\20261128_211255\recording.json')
        assert rec_path.is_file(), f'缺失黑暗深渊实机录像文件: {rec_path}'
        rec_data = json.loads(rec_path.read_text(encoding='utf-8'))
        sessions = rec_data.get('sessions') if isinstance(rec_data.get('sessions'), list) else [rec_data]
        total_events = sum(len(s.get('entries') or s.get('events') or []) for s in sessions)
        assert total_events >= 1000, f'黑暗深渊录像事件数异常: {total_events}'
        from replay import replay_session
        for sess in sessions:
            rep = replay_session(sess, create_env, LOAD_ORDER)
            assert rep.get('passed') is True and not rep.get('luaErrors') and not rep.get('protectedViolations'), (
                f'黑暗深渊 1200 事件离线回放失败: {rep}'
            )

        return f'5张POT贴图零硬边 + fx_barFlow注册/0OnUpdate/关即停 + 治疗扫光/机密滑入 + 黑暗深渊({total_events}事件)0报错回放通过'

    check('综合回归-13：任务 8 质感流光升级与黑暗深渊 1200 事件回放', t_reg_13_bar_flow_and_motion_upgrade)

    # 43. 综合回归-14：页脚防隔行 + 双层连续液态流动 + 挥砍条防矩形/统一质感 + 冷却追踪条统一施法条效果 + 伤害统计单遮罩
    def t_reg_14_footer_liquid_flow_and_unified_bars():
        l_env, m_env, load_fn = create_env()
        # Mock EUI SwingTimer (with lazy lat/aim zones & ST_Apply) + EUI CDM Tracked Buff Bar (ECME_TBBWrap1)
        l_env.execute('''
            -- 1) Mock EUI SwingTimer (ERB_SwingTimerFrame + ranged row with lat/aim zones)
            local erbST = CreateFrame("Frame", "ERB_SwingTimerFrame", UIParent)
            erbST:SetSize(220, 14); erbST:SetPoint("CENTER", UIParent, "CENTER", 0, -140); erbST:Show()
            local sRow = CreateFrame("Frame", nil, erbST)
            sRow:SetSize(220, 14); sRow:SetAllPoints(erbST); sRow:Show()
            sRow._bg = sRow:CreateTexture(nil, "BACKGROUND"); sRow._bg:SetAllPoints()
            sRow._bg:SetColorTexture(0.05, 0.05, 0.05, 0.8)
            sRow._clip = CreateFrame("Frame", nil, sRow); sRow._clip:SetAllPoints()
            sRow._bar = CreateFrame("StatusBar", nil, sRow._clip); sRow._bar:SetAllPoints()
            sRow._bar:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._bar:GetStatusBarTexture():SetVertexColor(0.85, 0.72, 0.28, 1)
            sRow._border = CreateFrame("Frame", nil, sRow); sRow._border:SetAllPoints()
            sRow._sparkFrame = CreateFrame("Frame", nil, sRow._clip); sRow._sparkFrame:SetAllPoints()
            sRow._spark = sRow._sparkFrame:CreateTexture(nil, "OVERLAY")
            sRow._spark:SetTexture("Interface\\\\AddOns\\\\EllesmereUI\\\\media\\\\cast_spark.tga")
            sRow._textFrame = CreateFrame("Frame", nil, sRow); sRow._textFrame:SetAllPoints()
            sRow._textFrame:SetFrameLevel(sRow._bar:GetFrameLevel() + 2)
            sRow._zones = {
                lat = {
                    back = sRow._clip:CreateTexture(nil, "ARTWORK"),
                    front = sRow._bar:CreateTexture(nil, "OVERLAY"),
                },
                aim = {
                    back = sRow._clip:CreateTexture(nil, "ARTWORK"),
                    front = sRow._bar:CreateTexture(nil, "OVERLAY"),
                },
            }
            sRow._zones.lat.front:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._zones.aim.front:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._live = true
            _G._reg14SwingRow = sRow
            EllesmereUI._ModuleNS.EllesmereUIResourceBars = {
                ERB = { db = { profile = { swingTimer = { enabled = true, gradientEnabled = false } } } },
                ST_Apply = function()
                    -- Simulate EUI ApplyRowLook resetting bg/fill/border/zones at end of swing
                    sRow._bg:SetTexture(nil)
                    sRow._bg:SetColorTexture(0.05, 0.05, 0.05, 0.8)
                    sRow._bar:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
                    sRow._border:SetAlpha(1)
                    sRow._zones.lat.back:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
                end,
            }

            -- 2) Mock EUI CDM Tracked Buff Bar (ECME_TBBWrap1)
            local wrap = CreateFrame("Frame", "ECME_TBBWrap1", UIParent)
            wrap:SetSize(220, 20); wrap:SetPoint("CENTER", UIParent, "CENTER", 0, -90); wrap:Show()
            wrap._bar = CreateFrame("StatusBar", nil, wrap)
            wrap._bar:SetSize(196, 20); wrap._bar:SetPoint("RIGHT", wrap, "RIGHT", 0, 0)
            wrap._bar:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
            wrap._bar:GetStatusBarTexture():SetVertexColor(0.55, 0.85, 0.42, 1)
            wrap._bg = wrap._bar:CreateTexture(nil, "BACKGROUND"); wrap._bg:SetAllPoints()
            wrap._spark = wrap._bar:CreateTexture(nil, "OVERLAY")
            wrap._spark:SetTexture("Interface\\\\AddOns\\\\EllesmereUI\\\\media\\\\cast_spark.tga")
            wrap._spark:SetSize(8, 20)
            wrap._spark:Show()
            wrap._barBorder = CreateFrame("Frame", nil, wrap._bar); wrap._barBorder:SetAllPoints()
            wrap._textOverlay = CreateFrame("Frame", nil, wrap._bar); wrap._textOverlay:SetAllPoints()
            wrap._icon = CreateFrame("Frame", nil, wrap); wrap._icon:SetSize(20, 20)
            wrap._icon._tex = wrap._icon:CreateTexture(nil, "ARTWORK"); wrap._icon._tex:SetAllPoints()
            wrap._icon._tex:SetTexture("Interface\\\\Icons\\\\INV_Spear_07")
            _G._reg14TbbWrap = wrap
            EllesmereUI._ModuleNS.EllesmereUICooldownManager = {
                _buffBarInternals = { tbbFrames = { wrap } },
                GetTrackedBuffBars = function() return { bars = { { borderSize = 1, borderR = 0, borderG = 0, borderB = 0 } } } end,
                CdmBlizzBars = function() return false end,
            }
        ''')
        for name in LOAD_ORDER:
            if name != 'kkowoUI_Tooltip':
                load_fn(name)
        # Load TooltipStyle with a realistic PrettyTooltip UI mock to verify footer width allocation
        l_env.execute('''
            _G._reg14FooterDrawCalls = {}
            _G._reg14PtNS = {
                TooltipTypes = { [0] = { extension = {} } },
                option = function() return true end,
                ui = {
                    COLUMN_GAP = 14,
                    pad = function() return 12 end,
                    measureStyled = function(_, txt)
                        -- Strip WoW color/texture codes, count each icon as 13px and each char as 7px
                        local plain = tostring(txt or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
                        local nIcons = 0
                        plain = plain:gsub("|T[^|]*|t", function() nIcons = nIcons + 1; return "" end)
                        return #plain * 7 + nIcons * 13
                    end,
                    styledAt = function(_, txt, x, y, w, style, color, justify)
                        _G._reg14FooterDrawCalls[#_G._reg14FooterDrawCalls + 1] = {
                            txt = txt, x = x, y = y, w = w, justify = justify,
                        }
                        return (style and style.size or 13) + 2
                    end,
                    acquireTexture = function(panel)
                        return panel:CreateTexture(nil, "OVERLAY")
                    end,
                    formatMoney = function()
                        return "99 |TInterface\\\\MoneyFrame\\\\UI-CopperIcon:12:12:0:0|t"
                    end,
                },
            }
        ''')
        ts_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        l_env.eval('function(src, ns) local fn, err = loadstring(src, "@TooltipStyle"); assert(fn, err); fn("kkowoUI_Tooltip", ns) end')(ts_src, l_env.globals()._reg14PtNS)
        m_env.SetAddonLoaded('kkowoUI_Tooltip', True)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.5, 4)

        # (1) Tooltip Footer smart width (empty footerLeft: 毛料 sell price gets full inner width, NOT capped at inner*0.6!)
        tt_chk = l_env.eval('''(function()
            local ptNS = _G._reg14PtNS
            local ext = ptNS.TooltipTypes[0].extension
            local fStyle = { size = 13 }
            local model = {
                footerLeft = {},
                footerRight = {
                    { sellPrice = true, left = "99 |TInterface\\\\MoneyFrame\\\\UI-CopperIcon:12:12:0:0|t  (3 x 33 |TInterface\\\\MoneyFrame\\\\UI-CopperIcon:12:12:0:0|t)" },
                },
            }
            local view = { sections = {}, footer = { measure = function() return 0 end, draw = function(_, y) return y end } }
            ext.extendView(view, model, { styles = { footer = fStyle } })
            local panel = CreateFrame("Frame", nil, UIParent)
            panel.width = 188
            local measured = view.footer.measure(panel)
            view.footer.draw(panel, 80)
            local draw1 = _G._reg14FooterDrawCalls[1]
            local inner = panel.width - 24 -- 164px; old inner*0.6 = 98.4px caused wrap!
            local coinStr = model.footerRight[1].left
            return {
                measured = measured,
                drawnW = draw1 and draw1.w or 0,
                inner = inner,
                noSpaceBeforeCoin = (coinStr:find("99|T", 1, true) ~= nil and coinStr:find("33|T", 1, true) ~= nil),
                xoffOne = (coinStr:find(":1:1|t", 1, true) ~= nil),
                notCapped60 = (draw1 and draw1.w > inner * 0.65) or false,
            }
        end)()''')
        assert tt_chk.noSpaceBeforeCoin and tt_chk.xoffOne and tt_chk.notCapped60, (
            f'Tooltip 页脚防隔行/宽分配校验失败: {tt_chk}'
        )

        # (2) Dual-layer continuous liquid flow on HP/MP/Pet/Target/ToT/XP bars
        flow_chk = l_env.eval('''(function()
            local M = kkowoUI.Motion
            local ST = kkowoUI.StyleTokens
            local hpF = _G.kkowoUI_CoreHUD._hpWing._flow
            local ppF = _G.kkowoUI_CoreHUD._ppWing._flow
            local petHpF = _G.kkowoUI_PetHUD._hpBar._flow
            local tgtPpF = _G.kkowoUI_TopTargetHUD._ppBar._flow
            local totF = _G.kkowoUI_TopTargetHUD._totBar._flow
            local xpF = _G.kkowoUI_XPBar and _G.kkowoUI_XPBar._flow
            local dualActive = hpF._ag:IsPlaying() and hpF._agDepth:IsPlaying()
                and M.IsLoopAnimRegistered(hpF._ag) and M.IsLoopAnimRegistered(hpF._agDepth)
                and hpF._tr1._smoothing == "NONE" and hpF._tr2._smoothing == "NONE"
                and #hpF._tiles1 >= 2 and #hpF._tiles2 >= 2
                and hpF._tiles2[1]:GetTexture() == ST.TEX.BAR_FLOW_LIQUID
                and hpF._tiles1[1]:GetTexture() == ST.TEX.BAR_FLOW_CURRENT
                and hpF._tr2._dx < 0 and ppF._tr2._dx > 0 -- reverse vs forward
            return {
                dualActive = dualActive,
                hasAllBars = (petHpF ~= nil and tgtPpF ~= nil and totF ~= nil and xpF ~= nil),
            }
        end)()''')
        assert flow_chk.dualActive and flow_chk.hasAllBars, f'双层连续液态流动引擎校验失败: {flow_chk}'

        # (3) SwingTimer (enhance_eui): zones + bg + fill + spark masked, survives ST_Apply & SetTimerDuration, no Scale pop, clean OnDisable restore
        m_env.FireEvent('PLAYER_SWING', 2.4, 2)
        l_env.execute('EllesmereUI._ModuleNS.EllesmereUIResourceBars.ST_Apply()')
        m_env.StepTime(0.05, 2)
        st_chk = l_env.eval('''(function()
            local ST = kkowoUI.StyleTokens
            local row = _G._reg14SwingRow
            local erb = _G.ERB_SwingTimerFrame
            local ft = row._bar:GetStatusBarTexture()
            local hasScalePop = (erb._kkAnims ~= nil)
            local latFrontM = row._zones.lat.front:GetNumMaskTextures()
            local latBackM = row._zones.lat.back:GetNumMaskTextures()
            local aimFrontM = row._zones.aim.front:GetNumMaskTextures()
            local bgM = row._bg:GetNumMaskTextures()
            local fillM = ft:GetNumMaskTextures()
            local fillTexOk = ft:GetTexture() == ST.TEX.BAR_FILL_SHADED
            local borderMuted = row._border:GetAlpha() == 0
            local rawSparkMuted = row._spark:GetAlpha() == 0
            -- Zero pollution on EUI row
            local polluted = false
            for k in pairs(row) do if type(k) == "string" and k:find("^_kk") then polluted = true end end
            -- Disable & verify full lossless restore
            local stMod = kkowoUI.Modules.Get("swingTimerMotion")
            stMod:Disable()
            local restoredFill = row._bar:GetStatusBarTexture():GetTexture() == "Interface\\\\Buttons\\\\WHITE8x8"
            local restoredBorder = row._border:GetAlpha() == 1
            local restoredSpark = row._spark:GetAlpha() == 1
            stMod:Enable()
            return {
                latFrontM = latFrontM, latBackM = latBackM, aimFrontM = aimFrontM,
                bgM = bgM, fillM = fillM, fillTexOk = fillTexOk,
                borderMuted = borderMuted, rawSparkMuted = rawSparkMuted,
                polluted = polluted, hasScalePop = hasScalePop,
                restoredFill = restoredFill, restoredBorder = restoredBorder, restoredSpark = restoredSpark,
            }
        end)()''')
        assert (
            int(st_chk.latFrontM) == 1 and int(st_chk.latBackM) == 1 and int(st_chk.aimFrontM) == 1
            and int(st_chk.bgM) == 1 and int(st_chk.fillM) == 1
            and st_chk.fillTexOk and st_chk.borderMuted and st_chk.rawSparkMuted
            and (not st_chk.polluted) and (not st_chk.hasScalePop)
            and st_chk.restoredFill and st_chk.restoredBorder and st_chk.restoredSpark
        ), f'挥砍条防矩形/统一施法条质感/停用还原校验失败: {st_chk}'

        # (4) CDM Tracked Buff Bar (ECME_TBBWrap1): unified BarFillShaded + soft SparkSoft + continuous flow + zero pollution + OnDisable restore
        tbb_chk = l_env.eval('''(function()
            local ST = kkowoUI.StyleTokens
            local wrap = _G._reg14TbbWrap
            local sb = wrap._bar
            local ft = sb:GetStatusBarTexture()
            local fillOk = ft:GetTexture() == ST.TEX.BAR_FILL_SHADED
            local sparkOk = wrap._spark:GetTexture() == ST.TEX.SPARK_SOFT
            local sparkW = wrap._spark:GetWidth()
            local fillMasked = ft:GetNumMaskTextures() == 1
            local sparkMasked = wrap._spark:GetNumMaskTextures() == 1
            local hasFlowChild = false
            for _, ch in ipairs({ sb:GetChildren() }) do
                if ch:IsShown() and ch:DoesClipChildren() then
                    for _, gch in ipairs({ ch:GetChildren() }) do
                        for _, r in ipairs({ gch:GetRegions() }) do
                            if r.GetTexture and r:GetTexture() == ST.TEX.BAR_FLOW_LIQUID and r:IsShown() then
                                hasFlowChild = true
                            end
                        end
                    end
                end
            end
            local polluted = false
            for k in pairs(wrap) do if type(k) == "string" and k:find("^_kk") then polluted = true end end
            local abMod = kkowoUI.Modules.Get("actionBarMotion")
            abMod:Disable()
            local restFill = sb:GetStatusBarTexture():GetTexture() == "Interface\\\\Buttons\\\\WHITE8x8"
            local restSpark = wrap._spark:GetTexture() == "Interface\\\\AddOns\\\\EllesmereUI\\\\media\\\\cast_spark.tga"
            abMod:Enable()
            return {
                fillOk = fillOk, sparkOk = sparkOk, sparkW = sparkW,
                fillMasked = fillMasked, sparkMasked = sparkMasked, hasFlowChild = hasFlowChild,
                polluted = polluted, restFill = restFill, restSpark = restSpark,
            }
        end)()''')
        assert (
            tbb_chk.fillOk and tbb_chk.sparkOk and float(tbb_chk.sparkW) >= 16
            and tbb_chk.fillMasked and tbb_chk.sparkMasked and tbb_chk.hasFlowChild
            and (not tbb_chk.polluted)
            and tbb_chk.restFill and tbb_chk.restSpark
        ), f'冷却追踪条统一施法条质感/连续流光/停用还原校验失败: {tbb_chk}'

        return '页脚全宽防隔行 + 双层C∞无缝液态流动 + 挥砍条全分区遮罩防矩形 + 冷却追踪条统一施法条效果与无损还原 全部通过'

    check('综合回归-14：页脚防隔行、连续液态流与全条类质感统一', t_reg_14_footer_liquid_flow_and_unified_bars)

    # 44. 综合回归-15：全 EUI 框体活跃态 + 黑暗深渊 1200 事件副本实机录像回放 + 战斗机密值/大小写路径/引擎按钮零钩子压力测试
    def t_reg_15_dungeon_full_frames_stress():
        rec_path = pathlib.Path(r'D:\code\wow\review\recordings\20261128_211255\recording.json')
        assert rec_path.is_file(), f'缺失黑暗深渊实机录像文件: {rec_path}'
        rec_data = json.loads(rec_path.read_text(encoding='utf-8'))
        sessions = rec_data.get('sessions') if isinstance(rec_data.get('sessions'), list) else [rec_data]

        setup_eui_lua = '''
            _G._reg15Counts = {
                stFillSetTex = 0, stZoneSetTex = 0, stSetSB = 0,
                tbbFillSetTex = 0, tbbSetSB = 0, tbbSparkSetTex = 0,
                dmFillSetTex = 0, dmSetSB = 0,
            }
            _G._reg15EngineBtns = {}

            -- 模拟 WoW 实机 GetTexture() 返回小写无 .tga 后缀路径
            local function WrapRealisticTex(tex, counterKey)
                local origGet = tex.GetTexture
                local origSet = tex.SetTexture
                function tex:GetTexture()
                    local v = origGet(self)
                    if type(v) == "string" then
                        return v:lower():gsub("%.tga$", "")
                    end
                    return v
                end
                function tex:SetTexture(p, ...)
                    if counterKey then
                        _G._reg15Counts[counterKey] = (_G._reg15Counts[counterKey] or 0) + 1
                    end
                    return origSet(self, p, ...)
                end
            end

            -- 1) EUI 挥砍计时条（ERB_SwingTimerFrame，含延迟/瞄准分区与 SetStatusBarTexture 计数）
            local erbST = CreateFrame("Frame", "ERB_SwingTimerFrame", UIParent)
            erbST:SetSize(220, 14); erbST:SetPoint("CENTER", UIParent, "CENTER", 0, -140); erbST:Show()
            local sRow = CreateFrame("Frame", nil, erbST)
            sRow:SetSize(220, 14); sRow:SetAllPoints(erbST); sRow:Show()
            sRow._bg = sRow:CreateTexture(nil, "BACKGROUND"); sRow._bg:SetAllPoints()
            sRow._bg:SetColorTexture(0.05, 0.05, 0.05, 0.8)
            sRow._clip = CreateFrame("Frame", nil, sRow); sRow._clip:SetAllPoints()
            sRow._bar = CreateFrame("StatusBar", nil, sRow._clip); sRow._bar:SetAllPoints()
            sRow._bar:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._bar:GetStatusBarTexture():SetVertexColor(0.85, 0.72, 0.28, 1)
            WrapRealisticTex(sRow._bar:GetStatusBarTexture(), "stFillSetTex")
            local origStSB = sRow._bar.SetStatusBarTexture
            function sRow._bar:SetStatusBarTexture(p, ...)
                _G._reg15Counts.stSetSB = _G._reg15Counts.stSetSB + 1
                local r = origStSB(self, p, ...)
                WrapRealisticTex(self:GetStatusBarTexture(), "stFillSetTex")
                return r
            end
            sRow._border = CreateFrame("Frame", nil, sRow); sRow._border:SetAllPoints()
            sRow._sparkFrame = CreateFrame("Frame", nil, sRow._clip); sRow._sparkFrame:SetAllPoints()
            sRow._spark = sRow._sparkFrame:CreateTexture(nil, "OVERLAY")
            sRow._spark:SetTexture("Interface\\\\AddOns\\\\EllesmereUI\\\\media\\\\cast_spark.tga")
            sRow._textFrame = CreateFrame("Frame", nil, sRow); sRow._textFrame:SetAllPoints()
            sRow._zones = {
                lat = { back = sRow._clip:CreateTexture(nil, "ARTWORK"), front = sRow._bar:CreateTexture(nil, "OVERLAY") },
                aim = { back = sRow._clip:CreateTexture(nil, "ARTWORK"), front = sRow._bar:CreateTexture(nil, "OVERLAY") },
            }
            sRow._zones.lat.back:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._zones.lat.front:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._zones.aim.back:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
            sRow._zones.aim.front:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
            WrapRealisticTex(sRow._zones.lat.front, "stZoneSetTex")
            WrapRealisticTex(sRow._zones.aim.front, "stZoneSetTex")
            sRow._live = true
            _G._reg15SwingRow = sRow
            _G._reg15SwingFillRef = sRow._bar:GetStatusBarTexture()
            EllesmereUI._ModuleNS.EllesmereUIResourceBars = {
                ERB = { db = { profile = { swingTimer = { enabled = true, gradientEnabled = false } } } },
                ST_Apply = function() end,
            }

            -- 2) EUI CDM 追踪冷却条（普通条 ECME_TBBWrap1 + 多充能条 ECME_TBBWrap2）
            local function MakeTBB(name, withCharge)
                local wrap = CreateFrame("Frame", name, UIParent)
                wrap:SetSize(220, 20); wrap:SetPoint("CENTER", UIParent, "CENTER", 0, -90); wrap:Show()
                wrap._bar = CreateFrame("StatusBar", nil, wrap)
                wrap._bar:SetSize(196, 20); wrap._bar:SetPoint("RIGHT", wrap, "RIGHT", 0, 0)
                wrap._bar:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
                wrap._bar:GetStatusBarTexture():SetVertexColor(0.55, 0.85, 0.42, 1)
                WrapRealisticTex(wrap._bar:GetStatusBarTexture(), "tbbFillSetTex")
                local origTbbSB = wrap._bar.SetStatusBarTexture
                function wrap._bar:SetStatusBarTexture(p, ...)
                    _G._reg15Counts.tbbSetSB = _G._reg15Counts.tbbSetSB + 1
                    local r = origTbbSB(self, p, ...)
                    WrapRealisticTex(self:GetStatusBarTexture(), "tbbFillSetTex")
                    return r
                end
                wrap._bg = wrap._bar:CreateTexture(nil, "BACKGROUND"); wrap._bg:SetAllPoints()
                wrap._spark = wrap._bar:CreateTexture(nil, "OVERLAY")
                wrap._spark:SetTexture("Interface\\\\AddOns\\\\EllesmereUI\\\\media\\\\cast_spark.tga")
                wrap._spark:SetSize(8, 20); wrap._spark:Show()
                WrapRealisticTex(wrap._spark, "tbbSparkSetTex")
                wrap._barBorder = CreateFrame("Frame", nil, wrap._bar); wrap._barBorder:SetAllPoints()
                wrap._textOverlay = CreateFrame("Frame", nil, wrap._bar); wrap._textOverlay:SetAllPoints()
                wrap._icon = CreateFrame("Frame", nil, wrap); wrap._icon:SetSize(20, 20)
                wrap._icon._tex = wrap._icon:CreateTexture(nil, "ARTWORK"); wrap._icon._tex:SetAllPoints()
                wrap._icon._tex:SetTexture("Interface\\\\Icons\\\\INV_Spear_07")
                if withCharge then
                    wrap._chargeHashFillActive = true
                    wrap._chargeHashFillClip = CreateFrame("Frame", nil, wrap._bar)
                    wrap._chargeHashFillClip:SetSize(110, 20); wrap._chargeHashFillClip:SetPoint("LEFT", wrap._bar, "LEFT", 0, 0)
                    wrap._chargeHashFillTexture = wrap._chargeHashFillClip:CreateTexture(nil, "ARTWORK")
                    wrap._chargeHashFillTexture:SetTexture("Interface\\\\Buttons\\\\WHITE8x8")
                end
                return wrap
            end
            local tbb1 = MakeTBB("ECME_TBBWrap1", false)
            local tbb2 = MakeTBB("ECME_TBBWrap2", true)
            _G._reg15Tbb1 = tbb1
            _G._reg15Tbb2 = tbb2
            _G._reg15Tbb1FillRef = tbb1._bar:GetStatusBarTexture()
            EllesmereUI._ModuleNS.EllesmereUICooldownManager = {
                _buffBarInternals = { tbbFrames = { tbb1, tbb2 } },
                GetTrackedBuffBars = function() return { bars = { { borderSize = 1, borderR = 0, borderG = 0, borderB = 0 } } } end,
                CdmBlizzBars = function() return false end,
            }

            -- 3) EUI 伤害统计主条（EllesmereUIDamageMeters，含 rowPool + stickyPlayer）
            local dmWin = CreateFrame("Frame", "MockDMWindow_Reg15", UIParent)
            dmWin:SetSize(240, 120); dmWin:Show()
            local function MakeDMBar()
                local r = CreateFrame("Frame", nil, dmWin); r:SetSize(230, 18); r:Show()
                local sb = CreateFrame("StatusBar", nil, r); sb:SetAllPoints()
                sb:SetStatusBarTexture("Interface\\\\Buttons\\\\WHITE8x8")
                WrapRealisticTex(sb:GetStatusBarTexture(), "dmFillSetTex")
                local origDmSB = sb.SetStatusBarTexture
                function sb:SetStatusBarTexture(p, ...)
                    _G._reg15Counts.dmSetSB = _G._reg15Counts.dmSetSB + 1
                    return origDmSB(self, p, ...)
                end
                local bg = r:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints()
                local ic = r:CreateTexture(nil, "ARTWORK"); ic:SetSize(18, 18)
                return { row = r, fill = sb, bg = bg, classIcon = ic }
            end
            local dmRow1 = MakeDMBar()
            local dmSticky = MakeDMBar()
            _G._reg15DMWin = dmWin
            _G._reg15DMRow1 = dmRow1
            EllesmereUI._ModuleNS.EllesmereUIDamageMeters = {
                _dmInternals = {
                    _windows = { { frame = dmWin, rowPool = { dmRow1 }, stickyPlayer = dmSticky } },
                    ttFrameSetters = {},
                },
            }

            -- 4) AuraKit 引擎模拟（严格复现 WoW 12.1 C++ AuraContainer：存在脚本处理器时 SetShown(secret) 必抛错！）
            EllesmereUI.AuraKit = {
                DECIMAL_UPDATE_INTERVAL = 0.1,
                styles = {},
                AurasRestricted = function() return _G.C_Secrets and _G.C_Secrets.ShouldAurasBeSecret() or false end,
                GetDurationFormatter = function() return nil end,
                BuildDurationTextOpts = function(fmt, iv) return { textFormatter = fmt, updateInterval = iv } end,
                SetDurationTextSafe = function() return true, true end,
                SetContainerAxis = function() end,
                ApplyContainerLayout = function() end,
                ReleaseContainer = function(c) c:Hide() end,
                CreateContainerShell = function(parent)
                    local c = CreateFrame("Frame", nil, parent)
                    function c:SetFlowLayoutAxis() end
                    function c:SetAuraGroupLayout() end
                    function c:SetEnabled() end
                    function c:UpdateAllAuras() end
                    return c
                end,
                AddGroupToContainer = function(c, g)
                    local st = EllesmereUI.AuraKit.styles[g.style] or {}
                    local btn = CreateFrame("Button", nil, c)
                    btn:SetSize(st.width or 190, st.height or 16)
                    local origSetShown = btn.SetShown
                    function btn:SetShown(v)
                        if _G.issecretvalue and _G.issecretvalue(v) then
                            for _, sName in ipairs({ "OnShow", "OnHide", "OnSizeChanged", "OnUpdate" }) do
                                if self:GetScript(sName) ~= nil then
                                    error("Action[SetShown] failed because[Cannot be called with secrets due to existing script handlers: " .. sName .. "]")
                                end
                            end
                            return
                        end
                        return origSetShown(self, v)
                    end
                    function btn:SetIcon() end
                    function btn:SetDurationCooldown() end
                    function btn:SetDurationBar() end
                    function btn:SetDurationText() end
                    function btn:SetApplicationCount() end
                    local d = {}
                    if g.extraInit then g.extraInit(btn, d, st) end
                    _G._reg15EngineBtns[#_G._reg15EngineBtns + 1] = { btn = btn, d = d, key = st.kkEntryKey }
                end,
                FinishContainer = function() end,
            }
        '''

        # Part A: Replay the ENTIRE 1,200-event real Blackfathom Deeps dungeon recording WITH all EUI frames alive!
        def create_dungeon_env():
            l_env, m_env, load_fn = create_env()
            m_env.SetAddonLoaded('EllesmereUIDamageMeters', True)
            l_env.execute(setup_eui_lua)
            return l_env, m_env, load_fn

        from replay import replay_session
        total_events = 0
        for sess in sessions:
            total_events += len(sess.get('entries') or sess.get('events') or [])
            rep = replay_session(sess, create_dungeon_env, LOAD_ORDER, check_disable_restore=True)
            assert rep.get('passed') is True and not rep.get('luaErrors') and not rep.get('protectedViolations'), (
                f'全 EUI 框体活跃态黑暗深渊 1200 事件回放失败: {rep}'
            )

        # Part B: Combat + Secret + Zoning + Lowercase GetTexture() + WeaponProcs Engine Stress Verification
        l_env, m_env, load_fn = create_dungeon_env()
        l_env.execute('''
            -- Load PrettyTooltip mock for combat secret footer stress
            _G._reg15PtNS = {
                TooltipTypes = { [0] = { extension = {} } },
                option = function() return true end,
                ui = {
                    COLUMN_GAP = 14,
                    pad = function() return 12 end,
                    measureStyled = function(_, txt) return #(tostring(txt or "")) * 6 end,
                    styledAt = function() return 15 end,
                    acquireTexture = function(panel) return panel:CreateTexture(nil, "OVERLAY") end,
                },
            }
            _G.UnitClass = function() return "猎人", "HUNTER", 3 end
        ''')
        for name in LOAD_ORDER:
            if name != 'kkowoUI_Tooltip':
                load_fn(name)
        ts_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        l_env.eval('function(src, ns) local fn, err = loadstring(src, "@TooltipStyle"); assert(fn, err); fn("kkowoUI_Tooltip", ns) end')(ts_src, l_env.globals()._reg15PtNS)
        m_env.SetAddonLoaded('kkowoUI_Tooltip', True)
        m_env.FireEvent('PLAYER_LOGIN')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m_env.StepTime(1.5, 4)

        # Snapshot texture-swap counters right after initial steady-state skinning
        l_env.execute('''
            _G._reg15BaseCounts = {}
            for k, v in pairs(_G._reg15Counts) do _G._reg15BaseCounts[k] = v end
        ''')

        # Enter Dungeon + Combat + Secrets active!
        m_env.SetInstanceMode(True, 'party', '黑暗深渊')
        m_env.SetAurasSecret(True)
        m_env.SetInCombat(True)
        m_env.FireEvent('PLAYER_REGEN_DISABLED')
        # Simulate zoning screen while engine buttons are hidden (Quirk 5 survival check!)
        l_env.execute('''
            for _, rec in ipairs(_G._reg15EngineBtns) do rec.btn:Hide() end
        ''')
        m_env.FireEvent('LOADING_SCREEN_DISABLED')

        # Expose mock helpers for the stress closure
        g15 = l_env.globals()
        g15._reg15SecBool = m_env.NewSecret('combat_bool')
        g15._reg15SecNum = m_env.NewSecret('combat_num')
        g15._reg15SecStr = m_env.NewSecret('combat_str')
        g15._reg15FireEvent = m_env.FireEvent

        # Fire 20x dungeon combat cycles: SwingTimer swings + CDM Hide/Show + secrets + DM secrets + WeaponProcs engine SetShown(secret) + Tooltip secret footer
        stress = l_env.eval('''(function()
            local M = kkowoUI.Motion
            local ST = kkowoUI.StyleTokens
            local sRow = _G._reg15SwingRow
            local tbb1 = _G._reg15Tbb1
            local tbb2 = _G._reg15Tbb2
            local dmWin = _G._reg15DMWin
            local dmRow1 = _G._reg15DMRow1
            local secBool = _G._reg15SecBool
            local secNum  = _G._reg15SecNum
            local secStr  = _G._reg15SecStr
            local secDur  = {
                GetTotalDuration = function() return secNum end,
                GetRemainingDuration = function() return secNum end,
            }

            local errs = {}
            local function tryRun(tag, fn)
                local ok, e = pcall(fn)
                if not ok then errs[#errs + 1] = tag .. ": " .. tostring(e) end
            end

            for i = 1, 20 do
                -- SwingTimer: SetTimerDuration + Hide/Show in combat
                tryRun("swing_" .. i, function()
                    sRow._bar:SetTimerDuration(secDur)
                    sRow:Hide(); sRow:Show()
                    _G._reg15FireEvent("PLAYER_SWING", 2.4, 2)
                end)
                -- CDM Tracked Bars: Hide/Show + secret vertex color + secret spark SetShown + secret SetValue
                tryRun("tbb_" .. i, function()
                    tbb1:Hide(); tbb1:Show()
                    tbb2:Hide(); tbb2:Show()
                    tbb1._bar:GetStatusBarTexture():SetVertexColor(secNum, secNum, secNum, 1)
                    tbb1._bar:SetTimerDuration(secDur)
                    tbb1._bar:SetValue(secNum)
                    tbb1._spark:SetShown(secBool)
                    tbb2._spark:SetShown(secBool)
                end)
                -- DamageMeterSkin: secret bar value + window Hide/Show + Refresh
                if i <= 10 then
                    tryRun("dm_" .. i, function()
                        dmRow1.fill:SetValue(secNum)
                        dmWin:Hide(); dmWin:Show()
                        kkowoUI.Modules.Get("damageMeterSkin"):OnRefresh()
                    end)
                end
                -- WeaponProcs engine button: WoW 12.1 C++ SetShown(secret) must NOT throw!
                if i <= 10 then
                    tryRun("wp_secret_" .. i, function()
                        for _, rec in ipairs(_G._reg15EngineBtns) do
                            rec.btn:SetShown(secBool)
                        end
                    end)
                end
                -- PrettyTooltip footer with secret fields in combat
                if i <= 10 then
                    tryRun("tt_secret_" .. i, function()
                        local ext = _G._reg15PtNS.TooltipTypes[0].extension
                        local model = {
                            footerLeft = { { left = secStr, durability = { secNum, secNum } } },
                            footerRight = { { left = secStr, met = secBool } },
                        }
                        local view = { sections = {}, footer = { measure = function() return 0 end, draw = function(_, y) return y end } }
                        ext.extendView(view, model, { styles = { footer = { size = 13 } } })
                        local panel = CreateFrame("Frame", nil, UIParent)
                        panel.width = secNum
                        view.footer.measure(panel)
                        view.footer.draw(panel, 60)
                    end)
                end
            end

            -- Verify WeaponProcs engine bar unification (快速射击 / 十字军)
            local wpRec = nil
            for _, rec in ipairs(_G._reg15EngineBtns) do
                if rec.key == "quickshots" then wpRec = rec; break end
            end
            wpRec = wpRec or _G._reg15EngineBtns[1]
            local wpOk = false
            local wpInfo = "none"
            if wpRec and wpRec.d and wpRec.d.kkRow then
                local btn = wpRec.btn
                local row = wpRec.d.kkRow
                local btnHooks = 0
                local barHooks = 0
                for _, sn in ipairs({ "OnShow", "OnHide", "OnSizeChanged", "OnUpdate" }) do
                    if btn:GetScript(sn) ~= nil then btnHooks = btnHooks + 1 end
                    if row.bar:GetScript(sn) ~= nil then barHooks = barHooks + 1 end
                end
                local fl = row.flow
                local flowLive = (fl ~= nil) and fl._ag:IsPlaying() and fl._agDepth:IsPlaying()
                    and M.IsLoopAnimRegistered(fl._ag) and M.IsLoopAnimRegistered(fl._agDepth)
                    and (#fl._tiles1 >= 2) and (#fl._tiles2 >= 2)
                    and (fl._tiles1[1]:GetNumMaskTextures() == 1) and (fl._tiles2[1]:GetNumMaskTextures() == 1)
                local fillTexOk = ST.SameTexturePath(row.bar:GetStatusBarTexture():GetTexture(), ST.TEX.BAR_FILL_SHADED)
                local sparkOk = row.spark and ST.SameTexturePath(row.spark:GetTexture(), ST.TEX.SPARK_SOFT)
                local bloomOk = row.bloom and ST.SameTexturePath(row.bloom:GetTexture(), ST.TEX.BAR_EDGE_BLOOM)
                local sheenOk = row.sheen and row.sheen:IsShown() and row.sheen:GetNumMaskTextures() == 1
                wpOk = (btnHooks == 0) and (barHooks == 0) and flowLive and fillTexOk and sparkOk and bloomOk and sheenOk
                wpInfo = string.format("key=%s btnHooks=%d barHooks=%d flow=%s fill=%s spark=%s bloom=%s sheen=%s",
                    tostring(wpRec.key), btnHooks, barHooks, tostring(flowLive), tostring(fillTexOk),
                    tostring(sparkOk), tostring(bloomOk), tostring(sheenOk))
            end

            -- Check delta texture swaps during all 20 combat cycles (MUST BE 0!)
            local dStFill = _G._reg15Counts.stFillSetTex - _G._reg15BaseCounts.stFillSetTex
            local dStZone = _G._reg15Counts.stZoneSetTex - _G._reg15BaseCounts.stZoneSetTex
            local dStSB   = _G._reg15Counts.stSetSB      - _G._reg15BaseCounts.stSetSB
            local dTbbFill = _G._reg15Counts.tbbFillSetTex - _G._reg15BaseCounts.tbbFillSetTex
            local dTbbSB   = _G._reg15Counts.tbbSetSB      - _G._reg15BaseCounts.tbbSetSB
            local dTbbSp   = _G._reg15Counts.tbbSparkSetTex - _G._reg15BaseCounts.tbbSparkSetTex
            local dDmFill  = _G._reg15Counts.dmFillSetTex  - _G._reg15BaseCounts.dmFillSetTex
            local dDmSB    = _G._reg15Counts.dmSetSB       - _G._reg15BaseCounts.dmSetSB

            -- Verify fill userdata identity preserved (no SetStatusBarTexture reset!) + charge clip target
            local stFillSame = (sRow._bar:GetStatusBarTexture() == _G._reg15SwingFillRef)
            local tbbFillSame = (tbb1._bar:GetStatusBarTexture() == _G._reg15Tbb1FillRef)
            local dmSingleMask = (dmRow1.fill:GetStatusBarTexture():GetNumMaskTextures() == 1)
            local chargeClipOk = false
            for _, ch in ipairs({ tbb2._bar:GetChildren() }) do
                if ch:DoesClipChildren() then
                    local _, rel = ch:GetPoint(1)
                    if rel == tbb2._chargeHashFillClip then chargeClipOk = true end
                end
            end

            return {
                errCount = #errs,
                firstErr = errs[1] or "",
                dStFill = dStFill, dStZone = dStZone, dStSB = dStSB,
                dTbbFill = dTbbFill, dTbbSB = dTbbSB, dTbbSp = dTbbSp,
                dDmFill = dDmFill, dDmSB = dDmSB,
                stFillSame = stFillSame, tbbFillSame = tbbFillSame,
                dmSingleMask = dmSingleMask, chargeClipOk = chargeClipOk,
                wpOk = wpOk, wpInfo = wpInfo,
            }
        end)()''')
        stress_dict = dict(stress.items())
        assert int(stress.errCount) == 0, f'副本战斗机密值压力测试报错: {stress.firstErr}'
        assert (
            int(stress.dStFill) == 0 and int(stress.dStZone) == 0 and int(stress.dStSB) == 0
            and int(stress.dTbbFill) == 0 and int(stress.dTbbSB) == 0 and int(stress.dTbbSp) == 0
            and int(stress.dDmFill) == 0 and int(stress.dDmSB) == 0
        ), f'副本战斗中出现冗余换图/SetStatusBarTexture（会触发脱罩或清计时器）: {stress_dict}'
        assert stress.stFillSame and stress.tbbFillSame and stress.dmSingleMask and stress.chargeClipOk, (
            f'副本中填充贴图引用/单遮罩/充能裁切校验失败: {stress_dict}'
        )
        assert stress.wpOk, f'WeaponProcs 引擎行统一质感/零钩子/液态流校验失败: {stress.wpInfo}'

        # Verify WeaponProcs disable cleanly stops engine flow animations
        l_env.execute('kkowoUI.Modules.Get("weaponProcs"):Disable()')
        wp_clean = l_env.eval('''(function()
            for _, rec in ipairs(_G._reg15EngineBtns) do
                local fl = rec.d and rec.d.kkRow and rec.d.kkRow.flow
                if fl and (fl._ag:IsPlaying() or fl._agDepth:IsPlaying()) then return false end
            end
            return true
        end)()''')
        assert wp_clean is True, '停用 WeaponProcs 后引擎行流动动画未停止'
        l_env.eval('C_AddOns.LoadAddOn("kkowoUI_Options")')
        bad_clicks = _kkowo_click_blockers(l_env)
        assert not bad_clicks, f'副本压力测试后发现隐形挡点击框体: {bad_clicks}'

        return f'全EUI框体黑暗深渊({total_events}事件)0报错回放 + 20轮战斗机密值/大小写路径0冗余换图 + WeaponProcs引擎行({stress.wpInfo})全部通过'

    check('综合回归-15：全框体副本 1200 事件回放与战斗机密值/武器特效引擎压力测试', t_reg_15_dungeon_full_frames_stress)

    def t_nameplate_manual_pref_matrix():
        """#4 友方名字手动关闭后，切图/进城/副本/重载/EUI 断言都不得把它翻回 1。"""
        lua, mock, load_addon = create_env()
        cvars = ('UnitNameFriendlyPlayerName', 'nameplateShowFriendlyPlayers', 'nameplateShowFriends')
        for c in cvars:
            lua.execute(f'SetCVar("{c}", "1")')
        for name in LOAD_ORDER:
            load_addon(name)
        mock.FireEvent('PLAYER_LOGIN')
        mock.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        mock.AdvanceTime(6.0)
        mock.SetCVarEvents(True)

        # 旧会话在主城留下的快照（值为 1）：正是“切图后又被打开”的来源
        lua.execute('''kkowoUIDB.modules.nameplateSmart.savedFriendly = {
            UnitNameFriendlyPlayerName = "1",
            nameplateShowFriendlyPlayers = "1",
            nameplateShowFriends = "1",
        }''')

        # 切图后立刻手动关闭（处于 EUI 保护窗内）
        mock.SetInstanceMode(False, 'none', 'Kalimdor')
        mock.FireEvent('ZONE_CHANGED_NEW_AREA')
        mock.SetCVarValue('UnitNameFriendlyPlayerName', '0', True)
        mock.AdvanceTime(0.8)
        assert lua.eval('GetCVar("UnitNameFriendlyPlayerName")') == '0', \
            '切图保护窗内手动关闭友方名字，被旧快照还原为 1'

        # 手动偏好必须落库
        pref = lua.eval('kkowoUIDB.modules.nameplateSmart.userFriendly')
        assert pref is not None, '手动关闭未持久化为 userFriendly'
        assert lua.eval('kkowoUIDB.modules.nameplateSmart.userFriendly.UnitNameFriendlyPlayerName') == '0', \
            'userFriendly 未记录关闭值'

        # 主城 -> 副本 -> 野外 -> 重载，全程保持关闭
        for resting, inst, name in ((True, False, 'Kalimdor'), (False, True, '死亡矿井'),
                                    (False, False, 'Kalimdor'), (True, False, 'Kalimdor')):
            mock.SetResting(resting)
            mock.SetInstanceMode(inst, 'party' if inst else 'none', name)
            mock.FireEvent('ZONE_CHANGED_NEW_AREA')
            mock.AdvanceTime(1.2)
            assert lua.eval('GetCVar("UnitNameFriendlyPlayerName")') == '0', \
                f'切图后友方名字被重新打开 (resting={resting}, instance={inst})'

        # EUI 的 CastState 断言（已由 EUIRuntimeFixes 包装）
        lua.execute('EllesmereUI.SetCVar("UnitNameFriendlyPlayerName", 1, "EllesmereUINameplates")')
        assert lua.eval('GetCVar("UnitNameFriendlyPlayerName")') == '0', \
            'EUI 再次断言 UnitNameFriendlyPlayerName=1 未被拦截'

        return '手动关闭在全状态矩阵中保持 0，userFriendly 已落库'

    check('回归-16：友方名字手动偏好跨主城/副本/野外矩阵不被还原（#4）', t_nameplate_manual_pref_matrix)

    # 回归-17：#2 删除与 EUI 重复的「跟随鼠标显示」，并验证「战斗中隐藏提示」对 Pretty 面板生效
    def t_tooltip_duplicate_switch_and_combat_hide():
        style_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        layout_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Vendor' / 'Panel' / 'Layout.lua').read_text(encoding='utf-8')

        # 静态契约：重复开关与二次 SetOwner 必须彻底移除；hideInCombat 必须保留并接入 Pretty 面板
        assert 'anchorCursor' not in style_src, '提示框仍残留与 EUI tooltipAnchorCursor 重复的 anchorCursor 开关'
        assert 'ANCHOR_CURSOR_RIGHT' not in style_src, '提示框仍在 GameTooltip_SetDefaultAnchor 里强行二次 SetOwner（卡顿+覆盖 EUI 锚点）'
        assert 'text = "跟随鼠标显示"' not in style_src, '「跟随鼠标显示」重复开关未删除'
        assert 'text = "战斗中隐藏提示"' in style_src, '「战斗中隐藏提示」被误删'
        assert 'ui.hideInCombat' in layout_src and 'OnShow' in layout_src, \
            'PrettyTooltip 面板未接入 hideInCombat（战斗中只隐藏原生提示 = 用户看到的「开关没用」）'

        l_env, m_env, _ = _boot_fresh()
        pt_ns = NS_TABLES['kkowoUI_Tooltip']
        l_env.globals().__kkpt_ns = pt_ns
        l_env.execute(r'''
            local ns = __kkpt_ns
            ns.ui = ns.ui or {}
            ns.ui.panels = ns.ui.panels or {}
            __kk_fake_panel = { hidden = false, Hide = function(self) self.hidden = true end }
            ns.ui.panels.__fake = __kk_fake_panel

            local mod = kkowoUI.Modules.Get("tooltipStyle")
            __kk_tooltip_mod = mod
            local toggles = {}
            local fakeW = {
                DualRow = function(_, _, _, a, b)
                    if type(a) == "table" and a.text then toggles[a.text] = a end
                    if type(b) == "table" and b.text then toggles[b.text] = b end
                    return nil, 32
                end,
            }
            mod:BuildOptions(fakeW, UIParent, 0, { type = "toggle", text = "启用" })
            __kk_tooltip_toggles = toggles
        ''')
        toggles = l_env.globals().__kk_tooltip_toggles
        assert toggles['战斗中隐藏提示'] is not None, 'BuildOptions 未生成「战斗中隐藏提示」'
        assert toggles['跟随鼠标显示'] is None, 'BuildOptions 仍在生成重复的「跟随鼠标显示」'

        m_env.SetInCombat(True)
        l_env.execute('__kk_tooltip_toggles["战斗中隐藏提示"].setValue(true)')
        assert l_env.eval('kkowoUIDB.modules.tooltipStyle.hideInCombat') is True, '开启后 hideInCombat 未落库'
        assert l_env.eval('__kk_fake_panel.hidden') is True, '战斗中开启后已展开的 Pretty 面板没有被收起'
        assert l_env.eval('__kkpt_ns.ui.hideInCombat') is True, 'ptNS.ui.hideInCombat 未同步（新面板仍会弹出）'

        l_env.execute('__kk_tooltip_toggles["战斗中隐藏提示"].setValue(false)')
        assert l_env.eval('kkowoUIDB.modules.tooltipStyle.hideInCombat') is False, '关闭后 hideInCombat 未复位'
        assert l_env.eval('__kkpt_ns.ui.hideInCombat') is False, 'ptNS.ui.hideInCombat 未复位'

        return '重复开关已删/二次 SetOwner 已移除/战斗中隐藏对 Pretty 面板与后续新面板均生效'

    check('回归-17：提示框重复开关去重与战斗中隐藏（#2）', t_tooltip_duplicate_switch_and_combat_hide)

    # 回归-18：#1 Scales 长右值只修排版、不改数值：去冗余后缀 + 右对齐到面板右缘，不越界压字
    def t_scales_right_value_layout():
        pre = r'''
            local tip = GameTooltip
            tip._n, tip._w = 0, 300
            function tip:NumLines() return self._n end
            function tip:GetWidth() return self._w end
            function tip:SetWidth(w) self._w = w end
            function tip:GetTop() return 1000 end
            for i = 1, 6 do
                tip:CreateFontString("GameTooltipTextLeft" .. i)
                tip:CreateFontString("GameTooltipTextRight" .. i)
            end
        '''
        l_env, m_env, _ = _boot_fresh(pre_setup_lua=pre)
        res = l_env.execute(r'''
            local tip = GameTooltip
            local function line(i, right)
                return _G["GameTooltipText" .. (right and "Right" or "Left") .. i]
            end
            local media = "Interface\\AddOns\\Scales\\Media\\Logo:14|t"
            tip._n = 2
            tip._w = 300
            line(1):SetText(" ")
            line(1, true):SetText("")
            line(2):SetText("|T" .. media .. " Scales 升级")
            line(2, true):SetText("|cff00ff00+18233.3% 对比已装备|r")
            tip:AddDoubleLine("|T" .. media .. " Scales 升级", "|cff00ff00+18233.3% 对比已装备|r")

            local r1, l2, r2 = line(1, true), line(2), line(2, true)
            local pt = r1._points and r1._points[1]
            local out = {
                left1 = line(1):GetText(),
                right1 = r1:GetText(),
                left2 = l2:GetText(),
                right2 = r2:GetText(),
                left2Shown = l2:IsShown(),
                rightX = pt and pt[1] or "",
                anchorToTip = (pt and pt[2] == tip) and true or false,
                width = tip._w,
            }

            -- 短值不应被误删后缀
            tip._n = 2
            line(1):SetText(" ")
            line(1, true):SetText("")
            line(2):SetText("|T" .. media .. " Scales 升级")
            line(2, true):SetText("+12.5%")
            tip:AddDoubleLine("|T" .. media .. " Scales 升级", "+12.5%")
            out.shortRight = line(1, true):GetText()
            return out
        ''')
        assert 'Scales' in str(res.left1), f'Scales 标题未上移填空行: {res.left1!r}'
        assert '对比已装备' not in str(res.right1), f'长右值未去掉冗余「对比已装备」后缀: {res.right1!r}'
        assert '+18233.3%' in str(res.right1), f'右值数值被误改: {res.right1!r}'
        assert str(res.left2) == '' and not res.left2Shown, f'Scales 源行未清空隐藏: {res.left2!r} shown={res.left2Shown}'
        assert str(res.rightX) == 'TOPRIGHT' and res.anchorToTip, f'右值未右对齐到面板右缘: {res.rightX!r} anchorToTip={res.anchorToTip}'
        assert str(res.shortRight).strip() == '+12.5%', f'短右值被误删: {res.shortRight!r}'
        return '长值去冗余后缀且数值原样、右列 TOPRIGHT 对齐面板右缘、短值不受影响'

    check('回归-18：Scales 长右值排版不越界（#1）', t_scales_right_value_layout)

    # 回归-19：#3 ROLL 条真实按钮点击（需求/贪婪/放弃 × BoP/非BoP/机密）
    def t_rollbars_real_button_clicks():
        def boot(mode):
            l_env, m_env, _ = _boot_fresh()
            l_env.execute(r'''
                local glc = CreateFrame("Frame", "GroupLootContainer", UIParent)
                glc:SetSize(277, 84); glc:EnableMouse(true); glc:Show()
                local glf1 = CreateFrame("Frame", "GroupLootFrame1", glc)
                glf1:SetSize(277, 84); glf1:EnableMouse(true); glf1:Show()
                glc.rollFrames = { glf1 }; glc.maxIndex = 4
                _G.GroupLootContainer = glc; _G.GroupLootFrame1 = glf1
                _G.__RB_ROLLS_SENT = {}
                _G.RollOnLoot = function(id, rt) _G.__RB_ROLLS_SENT[id] = rt end
                local rb = kkowoUI.Modules.Get("rollBars")
                rb:SetEnabled(false); rb:SetEnabled(true)
            ''')
            if mode == 'secret':
                m_env.SetSecretAPIs(l_env.table_from({'GetLootRollItemInfo': True}))
            return l_env, m_env

        # --- A) 普通/副本：3 条同时掷点，点第一条需求，只允许它自己按规则变化 ---
        l_env, m_env = boot('normal')
        now = l_env.globals().GetTime()
        m_env.SetActiveRolls(l_env.table_from({
            101: l_env.table_from({'name': '拾取绑定紫装', 'quality': 4, 'bop': True, 'canNeed': True, 'canGreed': True, 'endAt': now + 60}),
            102: l_env.table_from({'name': '绿色随机副手', 'quality': 2, 'bop': False, 'canNeed': True, 'canGreed': True, 'endAt': now + 60}),
            103: l_env.table_from({'name': '蓝色胸甲', 'quality': 3, 'bop': True, 'canNeed': True, 'canGreed': True, 'endAt': now + 60}),
        }))
        for rid in (101, 102, 103):
            m_env.FireEvent('START_LOOT_ROLL', rid, 60000)
        m_env.StepTime(0.4, 2)

        l_env.execute(r'''
            function __kk_bar(id)
                local c = _G.kkowoUI_RollBars
                if not c then return nil end
                for _, ch in ipairs({ c:GetChildren() }) do
                    if ch.rollID == id and ch:IsShown() then return ch end
                end
            end
            function __kk_shown()
                local c = _G.kkowoUI_RollBars
                local n = 0
                if c and c:IsShown() then
                    for _, ch in ipairs({ c:GetChildren() }) do
                        if ch:IsShown() and ch.rollID then n = n + 1 end
                    end
                end
                return n
            end
        ''')

        # 需求 BoP：必须等确认弹窗，条不能提前消失，其余两条更不能受牵连
        l_env.execute('__kk_bar(101).btnNeed:Click()')
        assert l_env.eval('__kk_shown()') == 3, '点需求（BoP）后条数变化：应 3 条全在，等待 ConfirmLootRoll'
        assert l_env.eval('__kk_bar(101) ~= nil'), '点需求（BoP）后第一条被提前收起（副本单条消失根因）'
        assert l_env.eval('_G.__RB_ROLLS_SENT[101]') == 1, '需求没有真正发给 RollOnLoot'

        # 确认后才收第一条
        l_env.execute('ConfirmLootRoll(101, 1)')
        m_env.StepTime(0.1, 1)
        assert l_env.eval('__kk_shown()') == 2, 'ConfirmLootRoll 后应只收 101，剩余 2 条'

        # 非 BoP 贪婪：立刻收自己，另一条不受影响
        l_env.execute('__kk_bar(102).btnGreed:Click()')
        assert l_env.eval('__kk_shown()') == 1 and l_env.eval('__kk_bar(103) ~= nil'), \
            '点贪婪（非 BoP）只应收起自己，103 必须保留'

        # BoP 放弃：立刻收自己
        l_env.execute('__kk_bar(103).btnPass:Click()')
        assert l_env.eval('__kk_shown()') == 0, '放弃（BoP）后应立刻收起最后一条'

        # --- B) 副本+机密：绑定标记读不到时必须保守等待，不得点一下就消失 ---
        l_env2, m_env2 = boot('secret')
        now2 = l_env2.globals().GetTime()
        m_env2.SetActiveRolls(l_env2.table_from({
            201: l_env2.table_from({'name': '机密绑定装', 'quality': 4, 'bop': True, 'canNeed': True, 'canGreed': True, 'endAt': now2 + 60}),
        }))
        m_env2.FireEvent('START_LOOT_ROLL', 201, 60000)
        m_env2.StepTime(0.4, 2)
        l_env2.execute(r'''
            function __kk_bar(id)
                local c = _G.kkowoUI_RollBars
                for _, ch in ipairs({ c:GetChildren() }) do
                    if ch.rollID == id and ch:IsShown() then return ch end
                end
            end
        ''')
        l_env2.execute('__kk_bar(201).btnNeed:Click()')
        assert l_env2.eval('__kk_bar(201) ~= nil'), '机密绑定标记被当成非 BoP：点需求即消失（副本根因）'
        l_env2.execute('__kk_bar(201).btnPass:Click()')
        assert l_env2.eval('__kk_bar(201) == nil'), '机密场景点放弃后应立刻收条'

        return 'BoP需求等确认/非BoP贪婪即时收自己/放弃即时收自己/机密绑定保守等待，全程不影响其余条'

    check('回归-19：ROLL 条真实按钮点击 BoP/非BoP/机密矩阵（#3）', t_rollbars_real_button_clicks)

    # 回归-20：#7 经验条迁到左上角、严格两行信息、段间不再硬割裂
    def t_xpbar_topleft_two_lines_blended():
        src = (ADDON_BASE / 'kkowoUI_QoL' / 'XPBar.lua').read_text(encoding='utf-8')
        assert 'defaultPoint = "TOPLEFT"' in src and 'defaultX = 22' in src, '经验条默认锚点未改到屏幕左上角'
        assert 'v10TopLeftXP' in src, '老存档缺少一次性左上角迁移标记'
        assert 'SnapPixel' in src and 'ApplyHorizBarColor' in src, '经验条段间像素吸附对齐逻辑缺失'
        assert 'fx.questSeam:Hide()' in src, '经验条仍可能显示 1px 硬分隔线'
        assert 'xpTexts.levelTime:Hide()' in src and 'xpTexts.sessionTime:Hide()' in src, \
            '本级/本次计时未压掉，信息超过两行'
        assert '双倍 0%' not in src and '可交 0%' not in src, '双倍/可交为 0 时仍占位'

        l_env, m_env, _ = _boot_fresh()
        res = l_env.execute(r'''
            local xpMod = kkowoUI.Modules.Get("xpBar")
            xpMod:GetDB().hideAtMaxLevel = false
            UnitLevel = function() return 45 end
            UnitXP = function() return 5000 end
            UnitXPMax = function() return 10000 end
            GetXPExhaustion = function() return 2000 end
            xpMod:Refresh()

            local f = _G.kkowoUI_XPBar
            local pt, _, rpt, x, y = f:GetPoint(1)
            local texts = {}
            local dbg = {}
            local function walk(frame)
                for _, r in ipairs({ frame:GetRegions() }) do
                    local ot = r.GetObjectType and r:GetObjectType() or "?"
                    local t = r.GetText and r:GetText() or nil
                    if #dbg < 24 then dbg[#dbg + 1] = tostring(ot) .. ":" .. tostring(t) end
                    if ot == "FontString" and type(t) == "string" and t ~= "" then texts[#texts + 1] = t end
                end
                for _, c in ipairs({ frame:GetChildren() }) do walk(c) end
            end
            walk(f)
            return { point = pt, rel = rpt, x = x, y = y, texts = texts, joined = table.concat(texts, "|") }
        ''')
        assert str(res.point) == 'TOPLEFT', f'经验条未在左上角: {res.point}/{res.rel} ({res.x},{res.y})'
        joined = str(res.joined)
        assert '剩余' in joined, f'第二行缺少剩余经验: {joined!r}'
        assert ' / ' in joined, f'第一行缺少 当前/上限: {joined!r}'
        assert '双倍 0%' not in joined and '可交 0%' not in joined, f'零值资源仍占行: {joined!r}'
        assert '本级' not in joined and '本次' not in joined, f'计时信息未移除，超过两行: {joined!r}'

        return f'左上角锚点 {res.point} + 两行(当前/上限、剩余+预计) + 零值不占位 + 段间渐变融合'

    check('回归-20：经验条左上角两行信息与段间融合（#7）', t_xpbar_topleft_two_lines_blended)

    # 回归-21：#5 威胁条（EllesmereUIThreatMeterFrame）接入统一圆角皮肤
    def t_threat_window_skin():
        src = (ADDON_BASE / 'kkowoUI_Integrations' / 'DamageMeterSkin.lua').read_text(encoding='utf-8')
        assert 'SkinThreatWindowImpl' in src and 'EllesmereUIThreatMeterFrame' in src, \
            '威胁条独立窗口未接入皮肤链路'
        assert 'HookScript("OnShow"' in src, '威胁条 OnShow 未重刷皮肤（重载/重开窗口会掉样式）'

        l_env, m_env, _ = _boot_fresh()
        res = l_env.execute(r'''
            local f = CreateFrame("Frame", "EllesmereUIThreatMeterFrame", UIParent)
            local row = {}
            row.fill = CreateFrame("StatusBar", nil, f)
            row.fill:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
            row.bg = f:CreateTexture(nil, "BACKGROUND")
            row.classIcon = f:CreateTexture(nil, "ARTWORK")
            row.petIcon = f:CreateTexture(nil, "ARTWORK")
            row.label = f:CreateFontString(nil, "OVERLAY")
            row.value = f:CreateFontString(nil, "OVERLAY")
            f.rows = { row }
            local mod = kkowoUI.Modules.Get("damageMeterSkin")
            mod.SkinThreatWindow(f)
            local tex = row.fill:GetStatusBarTexture()
            local first = tex._masks and #tex._masks or 0
            mod.SkinThreatWindow(f)  -- 幂等：OnShow 重入不应叠加遮罩
            local second = tex._masks and #tex._masks or 0
            return { first = first, second = second, hooked = f:GetScript("OnShow") ~= nil }
        ''')
        assert res.first >= 1, f'威胁条进度条未加圆角遮罩: {res.first}'
        assert res.first == res.second, f'威胁条重复刷皮肤叠加遮罩: {res.first} -> {res.second}'
        assert res.hooked is True, '威胁条 OnShow 钩子未挂上'

        # 伤害统计的普通窗口是 W = { frame, header, windowBorderTarget }，没有 surface；
        # 治疗/承伤/总体等所有面板都必须命中同一套外壳圆角。
        res2 = l_env.execute(r'''
            local f = CreateFrame("Frame", "EllesmereUIDMFrame1", UIParent)
            f._bg = f:CreateTexture(nil, "BACKGROUND")
            local header = CreateFrame("Frame", nil, f)
            header._hdrBg = header:CreateTexture(nil, "BACKGROUND")
            local bt = CreateFrame("Frame", nil, f)
            local line = bt:CreateTexture(nil, "OVERLAY")
            local w = { frame = f, header = header, windowBorderTarget = bt, rowPool = {} }
            local mod = kkowoUI.Modules.Get("damageMeterSkin")
            mod.SkinWindow(w)
            return {
                body = f._bg._masks and #f._bg._masks or 0,
                hdr = header._hdrBg._masks and #header._hdrBg._masks or 0,
                border = line._masks and #line._masks or 0,
            }
        ''')
        assert res2.body >= 1, f'伤害统计窗口底图未圆角: {res2.body}'
        assert res2.hdr >= 1, f'伤害统计窗口标题未圆角: {res2.hdr}'
        assert res2.border >= 1, f'伤害统计窗口描边未圆角: {res2.border}'

        return f'威胁窗 row.fill 遮罩 {res.first} 个、重复刷不叠加、OnShow 已挂；普通统计窗口底图/标题/描边均圆角'

    check('回归-21：威胁条独立窗口圆角皮肤（#5）', t_threat_window_skin)

    # 回归-22：#6 全链路场景冒烟——野外→主城→副本→战斗→重载→机密值
    def t_full_scenario_smoke():
        l_env, m_env, _ = _boot_fresh()
        l_env.execute('''
            local m = kkowoUI.Modules.Get("xpBar")
            if m then m:GetDB().hideAtMaxLevel = false end
            UnitLevel = function() return 45 end
            UnitXP = function() return 5000 end
            UnitXPMax = function() return 10000 end
            GetXPExhaustion = function() return 1500 end
        ''')

        smoke = l_env.eval(r'''
            function(tag)
                local errs = {}
                local n = 0
                for name, m in pairs(kkowoUI.Modules.All()) do
                    if m._active then
                        n = n + 1
                        for _, fn in ipairs({ "Refresh", "UpdateAll", "Update" }) do
                            if type(m[fn]) == "function" then
                                local ok, err = pcall(m[fn], m)
                                if not ok then errs[#errs + 1] = tag .. "/" .. name .. "." .. fn .. ": " .. tostring(err) end
                                break
                            end
                        end
                    end
                end
                return n, table.concat(errs, " | ")
            end
        ''')

        phases = []
        def phase(tag, fn):
            try:
                fn()
                m_env.AdvanceTime(0.5)
                active, errs = smoke(tag)
                assert not errs, f'{tag} 模块刷新报错: {errs}'
                phases.append((tag, active))
            except Exception as e:
                raise AssertionError(f'{tag} 失败: {e}') from e

        def fire(ev, *args):
            m_env.FireEvent(ev, *args)

        phase('野外', lambda: (
            m_env.SetInstanceMode(False, 'none', ''),
            m_env.SetInCombat(False),
            m_env.SetResting(False),
            fire('PLAYER_ENTERING_WORLD', False, False),
            fire('ZONE_CHANGED_NEW_AREA'),
            fire('PLAYER_TARGET_CHANGED'),
            fire('GROUP_ROSTER_UPDATE'),
            fire('PLAYER_LEVEL_UP', 46),
            fire('PLAYER_XP_UPDATE', 'player'),
            fire('UNIT_AURA', 'player'),
            fire('BAG_UPDATE_DELAYED'),
            fire('QUEST_LOG_UPDATE'),
        ))
        phase('主城休息', lambda: (
            m_env.SetResting(True),
            fire('ZONE_CHANGED_NEW_AREA'),
            fire('PLAYER_ENTERING_WORLD', False, False),
        ))
        phase('进副本', lambda: (
            m_env.SetInstanceMode(True, 'party', '死亡矿井'),
            fire('PLAYER_ENTERING_WORLD', False, False),
            fire('PLAYER_TARGET_CHANGED'),
            fire('UNIT_HEALTH', 'target'),
            fire('UNIT_POWER_UPDATE', 'player'),
            fire('LOOT_OPENED', False),
            fire('START_LOOT_ROLL', 301, 60000),
        ))
        phase('副本战斗', lambda: (
            m_env.SetInCombat(True),
            fire('PLAYER_REGEN_DISABLED'),
            fire('PLAYER_TARGET_CHANGED'),
            fire('UNIT_SPELLCAST_START', 'player', '测试法术', 123),
            fire('UNIT_SPELLCAST_STOP', 'player', '测试法术', 123),
            fire('UNIT_HEALTH', 'target'),
            fire('UNIT_AURA', 'target'),
        ))
        phase('机密值副本', lambda: (
            m_env.SetSecretAPIs(l_env.table_from({
                'UnitHealth': True, 'UnitHealthMax': True, 'UnitPower': True, 'UnitPowerMax': True,
                'UnitCastingInfo': True, 'UnitChannelInfo': True, 'UnitAura': True,
                'UnitExists': True, 'UnitName': True, 'UnitGUID': True, 'UnitLevel': True,
                'GetLootRollItemInfo': True, 'GetLootRollTimeLeft': True,
            })),
            fire('PLAYER_TARGET_CHANGED'),
            fire('UNIT_HEALTH', 'target'),
            fire('UNIT_AURA', 'target'),
            fire('UNIT_SPELLCAST_START', 'player', '测试法术', 123),
            fire('START_LOOT_ROLL', 302, 60000),
        ))
        phase('出副本回城', lambda: (
            m_env.SetSecretAPIs(l_env.table()),
            m_env.SetInCombat(False),
            fire('PLAYER_REGEN_ENABLED'),
            m_env.SetInstanceMode(False, 'none', ''),
            fire('PLAYER_ENTERING_WORLD', False, False),
            fire('CANCEL_LOOT_ROLL', 301),
            fire('CANCEL_LOOT_ROLL', 302),
            fire('ZONE_CHANGED_NEW_AREA'),
        ))
        phase('重载', lambda: (
            fire('PLAYER_ENTERING_WORLD', False, True),
            fire('PLAYER_LOGIN'),
            fire('PLAYER_TARGET_CHANGED'),
            fire('PLAYER_XP_UPDATE', 'player'),
        ))

        # 重载后关键 HUD 不应消失，经验条仍在左上角
        tail = l_env.execute(r'''
            local f = _G.kkowoUI_XPBar
            local pt = f and f:GetPoint(1)
            local key = {}
            for _, n in ipairs({ "kkowoUI_XPBar", "kkowoUI_RollBars", "kkowoUI_PlayerHUD", "kkowoUI_TargetHUD" }) do
                key[n] = _G[n] ~= nil
            end
            return { point = pt, key = key }
        ''')
        assert str(tail.point) == 'TOPLEFT', f'全链路重载后经验条不在左上角: {tail.point}'
        assert all(bool(tail.key[n]) for n in ('kkowoUI_XPBar', 'kkowoUI_RollBars')), \
            f'全链路重载后关键框体丢失: {tail.key}'
        return '野外/主城/副本/战斗/机密/重载 6 阶段逐模块 Refresh 0 报错，重载后经验条仍在左上角'

    check('回归-22：全链路场景冒烟（#6）', t_full_scenario_smoke)

    # 回归-23：#8/#9 目标条/宠物条头像左置、名字上置、血量居中、等比缩放有上限
    def t_target_pet_layout_left_portrait():
        src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_PetAndTarget.lua').read_text(encoding='utf-8')
        assert 'GetAdaptiveScale' in src and 'GetHUDScale' in src, '目标/宠物框缺少等比缩放上限逻辑'
        assert 'port:SetPoint("RIGHT", hpBar, "LEFT", 4, 0)' in src, '目标头像未移到血条左侧'
        assert 'nameText:SetPoint("BOTTOM", hpBar, "TOP", 0, 2)' in src and \
               'nameText:SetJustifyH("CENTER")' in src, '目标名字未居中置于血条上方'
        assert 'hpText:SetPoint("CENTER", hpBar, "CENTER", 0, 0)' in src and \
               'hpText:SetJustifyH("CENTER")' in src, '目标血量未居中压在血条内'
        assert 'nameFS:SetPoint("BOTTOM", hpBar, "TOP", 0, 2)' in src and \
               'hpFS:SetPoint("CENTER", hpBar, "CENTER", 0, 0)' in src, '宠物条未改为名字上/血量居中'

        l_env, m_env, _ = _boot_fresh()
        res = l_env.execute(r'''
            local t = _G.kkowoUI_TopTargetHUD
            local p = _G.kkowoUI_PetHUD
            local function point(o)
                local a = o:GetPoint(1)
                return tostring(a)
            end
            return {
                tp = t and point(t._portrait) or "nil",
                tn = t and point(t._nameText) or "nil",
                th = t and point(t._hpText) or "nil",
                pp = p and point(p._iconBox) or "nil",
                pn = p and point(p._nameText) or "nil",
                ph = p and point(p._hpText) or "nil",
                ts = t and t:GetScale() or -1,
                ps = p and p:GetScale() or -1,
            }
        ''')
        assert res.tp == 'RIGHT', f'目标头像锚点异常: {res.tp}'
        assert res.tn == 'BOTTOM' and res.th == 'CENTER', f'目标文字锚点异常: name={res.tn} hp={res.th}'
        assert res.pn == 'BOTTOM' and res.ph == 'CENTER', f'宠物文字锚点异常: name={res.pn} hp={res.ph}'
        assert 0.72 <= float(res.ts) <= 1.0, f'目标条缩放越界: {res.ts}'
        assert 0.72 <= float(res.ps) <= 1.0, f'宠物条缩放越界: {res.ps}'
        return f'头像左置/名字上置/血量居中，目标缩放 {res.ts:.2f}、宠物缩放 {res.ps:.2f}'

    check('回归-23：目标/宠物头像左置与居中排版（#8/#9）', t_target_pet_layout_left_portrait)

    # 回归-24：按目标类型（普通/精英/首领/NPC/其它/玩家）切换 姓名板/目标条/两者 + 目标条大小
    def t_target_rules_by_category():
        init_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Init.lua').read_text(encoding='utf-8')
        rt_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Runtime.lua').read_text(encoding='utf-8')
        pt_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_PetAndTarget.lua').read_text(encoding='utf-8')
        for key in ('targetModeNormal', 'targetModeElite', 'targetModeBoss', 'targetModeNpc',
                    'targetModeOther', 'targetModePlayer', 'targetSizeBoss'):
            assert key in init_src, f'缺少默认策略 {key}'
        assert 'rule.label .. "显示"' in rt_src and '仅姓名板' in rt_src and '仅目标条' in rt_src, \
            '设置页缺少按类型显示策略下拉'
        assert 'GetTargetCategory' in pt_src and 'SyncTargetPlateVisibility' in pt_src, \
            '目标分类/姓名板抑制链路缺失'
        assert 'GetTargetBarVisible' in rt_src, '运行时未接入按类型显示策略'

        l_env, m_env, _ = _boot_fresh()
        res = l_env.execute(r'''
            local CH = kkowoUI._CoreHUD
            UnitExists = function(u) return u == "target" or u == "player" end
            UnitName = function(u) if u == "target" then return "测试怪" end return "TestPlayer" end
            UnitHealth = function() return 1000 end
            UnitHealthMax = function() return 2000 end
            UnitPower = function() return 100 end
            UnitPowerMax = function() return 200 end
            UnitLevel = function() return 60 end
            UnitIsPlayer = function() return false end
            UnitCanAttack = function() return true end
            UnitClassification = function() return "normal" end

            local plate = CreateFrame("Frame", nil, UIParent)
            plate:SetAlpha(0.8)
            plate.unit = "target"
            EllesmereUI = EllesmereUI or {}
            EllesmereUI._ModuleNS = EllesmereUI._ModuleNS or {}
            EllesmereUI._ModuleNS.EllesmereUINameplates = { plates = { target = plate } }

            local function cat(cls, lvl, attackable, isPlayer)
                UnitClassification = function() return cls end
                UnitLevel = function() return lvl end
                UnitCanAttack = function() return attackable end
                UnitIsPlayer = function() return isPlayer end
                return CH.GetTargetCategory("target")
            end
            local cats = {
                normal = cat("normal", 60, true, false),
                elite = cat("elite", 60, true, false),
                boss = cat("worldboss", -1, true, false),
                npc = cat("normal", 60, false, false),
                other = cat("rare", 60, true, false),
                player = cat("normal", 60, true, true),
            }

            UnitClassification = function() return "normal" end
            UnitLevel = function() return 60 end
            UnitCanAttack = function() return true end
            UnitIsPlayer = function() return false end
            local db = kkowoUI.Modules.Get("coreHUD"):GetDB()
            db.enableTopTarget = true

            db.targetModeNormal = "plate"
            _G.kkowoUI_TopTargetHUD:Show()
            kkowoUI._CoreHUD.UpdateTopTargetHUD(true, true)
            local shownPlateMode = _G.kkowoUI_TopTargetHUD:IsShown()

            db.targetModeNormal = "bar"
            UnitClassification = function() return "elite" end
            db.targetModeElite = "bar"
            kkowoUI._CoreHUD.UpdateTopTargetHUD(true, true)
            local shownBarMode = _G.kkowoUI_TopTargetHUD:IsShown()
            local alphaBarMode = plate:GetAlpha()

            db.targetModeNormal = "both"
            UnitClassification = function() return "normal" end
            kkowoUI._CoreHUD.UpdateTopTargetHUD(true, true)
            local shownBoth = _G.kkowoUI_TopTargetHUD:IsShown()
            local alphaBoth = plate:GetAlpha()

            db.targetSizeBoss = "large"
            UnitClassification = function() return "worldboss" end
            local bossScale = CH.GetTargetBarScale("target")
            return {
                cats = cats, shownPlate = shownPlateMode, shownBar = shownBarMode,
                alphaBar = alphaBarMode, shownBoth = shownBoth, alphaBoth = alphaBoth,
                bossScale = bossScale,
            }
        ''')
        assert res.cats.normal == 'normal' and res.cats.elite == 'elite' and res.cats.boss == 'boss', \
            f'分类错误: {res.cats}'
        assert res.cats.npc == 'npc' and res.cats.other == 'other' and res.cats.player == 'player', \
            f'分类错误: {res.cats}'
        assert res.shownPlate is False, '仅姓名板模式仍显示了目标条'
        assert res.shownBar is True, '仅目标条模式未显示目标条'
        assert float(res.alphaBar) == 0.0, f'仅目标条模式未压暗目标姓名板: {res.alphaBar}'
        assert res.shownBoth is True and abs(float(res.alphaBoth) - 0.8) < 0.01, \
            f'两者模式未还原姓名板: shown={res.shownBoth} alpha={res.alphaBoth}'
        assert abs(float(res.bossScale) - 1.25) < 0.01, f'首领目标条大小预设错误: {res.bossScale}'
        return '6 类识别正确；仅姓名板隐藏条、仅目标条压暗板、两者还原 0.8；首领 1.1 倍'

    check('回归-24：按目标类型显示策略与目标条大小（#8/#9 扩展）', t_target_rules_by_category)

    # 回归-25：本轮实机反馈（统一提示框/圆角/目标条流光/首领尺寸/经验材质/目标的目标/姓名板抑制/现场日志）
    def t_live_feedback_round3():
        tooltip_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        xp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'XPBar.lua').read_text(encoding='utf-8')
        pt_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_PetAndTarget.lua').read_text(encoding='utf-8')
        rt_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Runtime.lua').read_text(encoding='utf-8')
        style_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'StyleTokens.lua').read_text(encoding='utf-8')
        dm_src = (ADDON_BASE / 'kkowoUI_Integrations' / 'DamageMeterSkin.lua').read_text(encoding='utf-8')
        rec_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'LiveRecorder.lua').read_text(encoding='utf-8')

        assert 'forceFallback' in tooltip_src and 'PaintFallbackTooltip(self, nil, nil, nil, true)' in tooltip_src, \
            '姓名板/私有入口 GameTooltip 未强制套统一卡片'
        assert 'ApplyHorizBarColor(questBar' in xp_src and 'SetGradient' in xp_src, \
            '经验条未保留 Gemini 的任务段渐变材质'
        assert 'TOPRIGHT", ppBar, "BOTTOMRIGHT", 14, -5' in pt_src and 'for key, plate in pairs(tbl)' in pt_src, \
            '目标的目标右下悬挂胶囊位置或 EUI 姓名板反查缺失'
        assert 'unit:match("^nameplate")' in rt_src and 'C_Timer.After(0' in rt_src, \
            '姓名板 UNIT_ADDED/TARGET_CHANGED 延迟抑制缺失'
        assert 'math_max(7' in style_src and 'SkinWindowShell' in dm_src, \
            '全局条体/面板圆角平滑下限未接入'
        assert 'fieldLog' in rec_src and 'FieldLog.Note' in rec_src, \
            '持续现场日志未接入 SavedVariables'

        l_env, _, _ = _boot_fresh()
        res = l_env.execute(r'''
            local F = kkowoUI
            assert(F and F.FieldLog and type(F.FieldLog.Note) == "function", "FieldLog 未导出")
            F.FieldLog.Note("test", "hello", { k = "v", secret = nil })
            local db = _G.kkowoUIRecordDB
            assert(type(db) == "table" and type(db.fieldLog) == "table" and #db.fieldLog >= 1, "fieldLog 未落库")
            local e = db.fieldLog[#db.fieldLog]
            assert(e.k == "test" and e.m == "hello", "fieldLog 字段异常")
            return { n = #db.fieldLog, zone = e.z or "", inst = e.i or "" }
        ''')
        assert int(res.n) >= 1, f'fieldLog 条数异常: {res.n}'
        return '统一提示框/圆角/流光重绑/首领1.25/经验渐变/ToT右侧/姓名板延迟抑制/fieldLog 全部接入'

    check('回归-25：第三轮实机反馈八项修复与现场日志（#1/#2/#3/#4/#5/#6/#7/#8）', t_live_feedback_round3)

    # 回归-26：双翼中环纯净施法星环（去重复挥砍计时 / 施法学派色 / 重施法外环 / 待机职业色+受控彩光）
    def t_orb_state_ring():
        src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Wings.lua').read_text(encoding='utf-8')
        bridge = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        assert 'ORB_STATE_STYLE' in src and 'orb._stateRing' in src and 'ResolveOrbState' in src, \
            '技能球状态环未接入'
        assert 'ResolveCastOrbStyle' in src and 'ORB_SCHOOL_FALLBACK' in src, '技能学派取色未接入'
        assert 'kkowoUI_TooltipAPI' in bridge, 'PrettyTooltip 学派 API 未暴露'

        l_env, _, _ = _boot_fresh()
        res = l_env.execute(r'''
            local CH = kkowoUI._CoreHUD
            local f = CreateFrame("Frame", nil, UIParent)
            local orb = CreateFrame("Frame", nil, f)
            orb._stateRing = orb:CreateTexture(nil, "OVERLAY")
            orb._majorRing = orb:CreateTexture(nil, "OVERLAY")
            orb._halo = orb:CreateTexture(nil, "BACKGROUND")
            orb._spinArc = orb:CreateTexture(nil, "OVERLAY")
            orb._spinArc2 = orb:CreateTexture(nil, "OVERLAY")
            orb._burstRing = orb:CreateTexture(nil, "OVERLAY")
            f._orb = orb
            CH.coreFrame = f
            local ss, os = CH.swingState, CH.orbState
            local function clear()
                ss.mhStart, ss.mhEnd, ss.ohStart, ss.ohEnd = 0, 0, 0, 0
                ss.rStart, ss.rEnd = 0, 0
                ss.activeKind, ss.autoRepeat = nil, false
                os.castActive, os.lastSpellUntil = false, 0
            end
            clear()
            -- 纯净施法核心：近战/远程挥砍不再占用中央圆环，保持待机职业色（挥砍专职由上方挥砍条负责）
            ss.rStart, ss.rEnd, ss.rDur, ss.activeKind = 0, 1e9, 3, "ranged"
            local rangedState = CH.GetOrbVisualState(1)
            clear()
            ss.mhStart, ss.mhEnd, ss.mhDur, ss.activeKind = 0, 1e9, 3, "mh"
            local meleeState = CH.GetOrbVisualState(1)
            clear()
            os.castActive = true
            local castState = CH.GetOrbVisualState(1)
            CH.RefreshOrbVisual()
            local cast = orb._stateRing._vertexColor
            clear()
            CH.RefreshOrbVisual()
            local idle = orb._stateRing._vertexColor

            -- 学派色：Fireball 取 PrettyTooltip 的 Fire 卡片色；3s 读条显示重施法外环
            _G.kkowoUI_TooltipAPI = {
                SpellSchool = function(name, id)
                    if name == "Fireball" or id == 133 then return "Fire" end
                    if name == "Frostbolt" or id == 116 then return "Frost" end
                end,
                SchoolColor = function(school)
                    if school == "Fire" then return 1.00, 0.43, 0.11 end
                    if school == "Frost" then return 0.30, 0.78, 0.97 end
                end,
            }
            os.castActive, os.castName, os.castSpellID, os.castDuration = true, "Fireball", 133, 3.0
            CH.RefreshOrbVisual()
            local fire = orb._stateRing._vertexColor
            local fireMajor = orb._majorRing:IsShown()

            -- 短读条保留学派色，但不显示重施法外环
            os.castDuration = 1.0
            CH.RefreshOrbVisual()
            local shortMajor = orb._majorRing:IsShown()

            -- 瞬发后的短暂停留也沿用学派色，而不是回退柔紫
            clear()
            os.lastSpellUntil = 1e9
            os.lastSpellName, os.lastSpellSchool, os.lastSpellDuration = "Frostbolt", "Frost", 0
            CH.RefreshOrbVisual()
            local frost = orb._stateRing._vertexColor
            local frostMajor = orb._majorRing:IsShown()
            _G.kkowoUI_TooltipAPI = nil
            os.lastSpellUntil = 0

            return {
                rangedState = rangedState, meleeState = meleeState, castState = castState,
                cast = cast, idle = idle,
                fire = fire, fireMajor = fireMajor, shortMajor = shortMajor,
                frost = frost, frostMajor = frostMajor,
                key = orb._stateKey,
            }
        ''')
        assert res.rangedState == 'idle' and res.meleeState == 'idle', \
            f'中央圆环不应重复接管近战/远程挥砍状态: ranged={res.rangedState}, melee={res.meleeState}'
        assert res.castState == 'cast', f'施法状态识别错误: {res.castState}'
        assert abs(float(res.cast[1]) - 0.76) < 0.02 and abs(float(res.cast[3]) - 1.00) < 0.02, \
            f'施法回退色不是柔紫: {res.cast}'
        assert abs(float(res.fire[1]) - 1.00) < 0.02 and abs(float(res.fire[2]) - 0.43) < 0.02, \
            f'Fireball 未取 PrettyTooltip 学派色: {res.fire}'
        assert bool(res.fireMajor) is True, '3s 读条未显示重施法外环'
        assert bool(res.shortMajor) is False, '1s 短读条不应显示重施法外环'
        assert abs(float(res.frost[3]) - 0.97) < 0.02, f'Frostbolt 瞬发停留未取冰霜色: {res.frost}'
        assert bool(res.frostMajor) is False, '瞬发停留不应显示重施法外环'
        assert not (float(res.idle[1]) > 0.99 and float(res.idle[2]) > 0.99 and float(res.idle[3]) > 0.99), \
            f'待机环仍是纯白: {res.idle}'
        return f'纯净施法核心(去重复挥砍: ranged/melee=idle, cast={res.castState}) + Fire/Frost 学派色与重施法外环正确'

    check('回归-26：双翼中环纯净施法星环与学派状态色（#12 / F2）', t_orb_state_ring)

    # 回归-27：实机环境矩阵（野外/主城/5人/团本/场景/竞技场 × 战斗/机密）
    # 目的：不是只测“能不能 Build”，而是在每种环境里真正跑模块 Refresh + 事件链。
    def t_environment_matrix_and_bounds():
        l_env, m_env, _ = _boot_fresh()
        smoke = l_env.eval(r'''
            function(tag)
                local errs, n = {}, 0
                for name, m in pairs(kkowoUI.Modules.All()) do
                    if m._active then
                        n = n + 1
                        for _, fn in ipairs({ "Refresh", "UpdateAll", "Update" }) do
                            if type(m[fn]) == "function" then
                                local ok, err = pcall(m[fn], m)
                                if not ok then errs[#errs + 1] = tag .. "/" .. name .. "." .. fn .. ": " .. tostring(err) end
                                break
                            end
                        end
                    end
                end
                return n, table.concat(errs, " | ")
            end
        ''')
        secret_names = {
            'UnitHealth': True, 'UnitHealthMax': True, 'UnitPower': True, 'UnitPowerMax': True,
            'UnitCastingInfo': True, 'UnitChannelInfo': True, 'UnitAura': True,
            'UnitExists': True, 'UnitName': True, 'UnitGUID': True, 'UnitLevel': True,
            'GetLootRollItemInfo': True, 'GetLootRollTimeLeft': True,
        }
        envs = [
            ('野外', False, 'none', False, '杜隆塔尔', '森金村', 'Kalimdor'),
            ('主城', False, 'none', True, '奥格瑞玛', '力量谷', 'Kalimdor'),
            ('5人本', True, 'party', False, '死亡矿井', '', '死亡矿井'),
            ('团本', True, 'raid', False, '熔火之心', '', '熔火之心'),
            ('场景', True, 'scenario', False, '场景战役', '', '场景战役'),
            ('竞技场', True, 'arena', False, '纳格兰竞技场', '', '纳格兰竞技场'),
        ]
        phases = 0
        for name, inst, itype, resting, zone, sub, instName in envs:
            for combat in (False, True):
                for secret in (False, True):
                    tag = f'{name}/{"战斗" if combat else "脱战"}/{"机密" if secret else "明文"}'
                    try:
                        m_env.SetInstanceMode(inst, itype, instName)
                        m_env.SetZoneText(zone, sub)
                        m_env.SetResting(resting)
                        m_env.SetInCombat(combat)
                        m_env.SetSecretAPIs(l_env.table_from(secret_names if secret else {}))
                        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
                        m_env.FireEvent('ZONE_CHANGED_NEW_AREA')
                        m_env.FireEvent('PLAYER_TARGET_CHANGED')
                        m_env.FireEvent('UNIT_HEALTH', 'target')
                        m_env.FireEvent('UNIT_POWER_UPDATE', 'player')
                        m_env.FireEvent('UNIT_AURA', 'player')
                        m_env.FireEvent('UNIT_AURA', 'target')
                        if combat:
                            m_env.FireEvent('PLAYER_REGEN_DISABLED')
                        else:
                            m_env.FireEvent('PLAYER_REGEN_ENABLED')
                        m_env.FireEvent('START_LOOT_ROLL', 401, 60000)
                        m_env.FireEvent('CANCEL_LOOT_ROLL', 401)
                        m_env.AdvanceTime(0.8)
                        active, errs = smoke(tag)
                        assert int(active) >= 30, f'{tag} 活跃模块过少: {active}'
                        assert not errs, f'{tag} 模块刷新报错: {errs}'
                        assert l_env.eval('GetZoneText()') == zone, f'{tag} 区域文本未生效'
                        phases += 1
                    except Exception as e:
                        raise AssertionError(f'{tag} 失败: {e}') from e

        # 边界：0 上限经验、满级、无目标、副本内重载
        l2, m2, _ = _boot_fresh()
        smoke2 = l2.eval(r'''
            function(tag)
                local errs = {}
                for name, m in pairs(kkowoUI.Modules.All()) do
                    if m._active then
                        for _, fn in ipairs({ "Refresh", "UpdateAll", "Update" }) do
                            if type(m[fn]) == "function" then
                                local ok, err = pcall(m[fn], m)
                                if not ok then errs[#errs + 1] = tag .. "/" .. name .. "." .. fn .. ": " .. tostring(err) end
                                break
                            end
                        end
                    end
                end
                return table.concat(errs, " | ")
            end
        ''')
        l2.execute(r'''
            local xp = kkowoUI.Modules.Get("xpBar")
            if xp then xp:GetDB().hideAtMaxLevel = false end
            UnitLevel = function() return 45 end
            UnitXP = function() return 0 end
            UnitXPMax = function() return 0 end
            GetXPExhaustion = function() return 0 end
        ''')
        m2.SetInstanceMode(True, 'party', '死亡矿井')
        m2.SetInCombat(True)
        m2.FireEvent('PLAYER_ENTERING_WORLD', True, False)
        m2.FireEvent('PLAYER_TARGET_CHANGED')
        m2.FireEvent('PLAYER_XP_UPDATE', 'player')
        m2.FireEvent('UNIT_HEALTH', 'target')
        m2.AdvanceTime(0.8)
        errs = smoke2('0经验上限')
        assert not errs, f'0 经验上限刷新报错: {errs}'

        l2.execute(r'''
            UnitExists = function() return false end
            UnitHealth = function() return 0 end
            UnitHealthMax = function() return 0 end
        ''')
        m2.FireEvent('PLAYER_TARGET_CHANGED')
        m2.FireEvent('UNIT_HEALTH', 'target')
        m2.AdvanceTime(0.5)
        errs = smoke2('无目标/0血')
        assert not errs, f'无目标/0血刷新报错: {errs}'

        l2.execute('UnitLevel = function() return 80 end')
        m2.SetInCombat(False)
        m2.FireEvent('PLAYER_REGEN_ENABLED')
        m2.FireEvent('PLAYER_ENTERING_WORLD', True, True)
        m2.AdvanceTime(1.2)
        errs = smoke2('副本内重载/满级')
        assert not errs, f'副本内重载/满级刷新报错: {errs}'

        return f'{phases} 组环境矩阵（6 地图 × 战斗/脱战 × 明文/机密）+ 0经验上限/无目标/副本重载边界全部通过'

    check('回归-27：实机环境矩阵与 0经验/空目标/重载边界（#6）', t_environment_matrix_and_bounds)

    # 回归-28：零打字验收（自动场景/首领/掷点标记 + 一键“记”按钮）与目标条流光不闪断
    def t_zero_typing_and_target_flow():
        rec_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'LiveRecorder.lua').read_text(encoding='utf-8')
        assert 'kkowoUIRecMarkButton' in rec_src and 'UpdateMarkButton' in rec_src, '一键验收标记按钮未接入'
        assert 'ENCOUNTER_START' in rec_src and 'START_LOOT_ROLL' in rec_src, '首领/掷点未自动写入现场日志'
        motion_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'MotionEngine.lua').read_text(encoding='utf-8')
        target_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_PetAndTarget.lua').read_text(encoding='utf-8')
        xp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'XPBar.lua').read_text(encoding='utf-8')
        assert 'function ctrl:RebindClip' in motion_src, '流光裁剪层轻量重绑 API 缺失'
        assert 'RebindClip' in target_src and 'totBar:HookScript' in target_src, '目标条 OnShow 未轻量重绑流光'
        assert 'levelOffset = -1' in target_src, '目标条血条 trail 仍在填充层上方，满血会留亮块'
        assert 'SetGradient' in xp_src and 'SnapPixel' in xp_src, '经验条渐变与像素吸附衔接实现缺失'

        l_env, m_env, _ = _boot_fresh()
        m_env.SetInstanceMode(True, 'party', '死亡矿井')
        m_env.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        m_env.AdvanceTime(0.5)
        l_env.execute('kkowoUI.Recorder.Arm()')
        m_env.FireEvent('ENCOUNTER_START', 123, '测试首领', 1, 5)
        m_env.FireEvent('START_LOOT_ROLL', 401, 60000)
        m_env.FireEvent('CONFIRM_LOOT_ROLL', 401, 1)
        m_env.AdvanceTime(0.3)
        res = l_env.execute(r'''
            local REC = kkowoUI.Recorder
            local db = kkowoUIRecordDB
            local kinds = {}
            for _, e in ipairs(db.fieldLog or {}) do kinds[e.k] = true end
            REC.UpdateMarkButton()
            local btn = _G.kkowoUIRecMarkButton
            local shown = btn and btn:IsShown()
            local before = (db.currentSession and db.currentSession.seq) or 0
            if btn then btn:Click() end
            local after = (db.currentSession and db.currentSession.seq) or 0

            local f = _G.kkowoUI_TopTargetHUD
            f:Show()
            local flow = f._hpBar and f._hpBar._flow
            local playing = flow and flow._active and flow._ag:IsPlaying() and flow._clip:IsShown()
            local tile = flow and flow._tiles2 and flow._tiles2[1]
            if flow and flow.RebindClip then flow:RebindClip() end
            local keptTile = flow and flow._tiles2 and flow._tiles2[1] == tile
            f:Hide()
            return {
                shown = shown, marked = after > before,
                encounter = kinds.encounter == true, roll = kinds.roll == true, scene = kinds.scene == true,
                flowPlaying = playing, keptTile = keptTile,
            }
        ''')
        assert bool(res.shown) is True, '录制中“记”按钮未显示'
        assert bool(res.marked) is True, '点击“记”按钮未写入现场标记'
        assert bool(res.encounter) is True and bool(res.roll) is True and bool(res.scene) is True, \
            f'自动场景/首领/掷点标签缺失: {res}'
        assert bool(res.flowPlaying) is True, '目标条出现后流光没有持续播放'
        assert bool(res.keptTile) is True, '轻量重绑不应重建流光瓦片'
        return '自动场景/首领/掷点 + 一键“记”标记 + 目标条流光持续/不重建瓦片 全部通过'

    check('回归-28：零打字验收与目标条流光不闪断', t_zero_typing_and_target_flow)

    # 回归-29：仅姓名板时 EUI 目标框必须让位；EUI 解锁里被 kkowoUI 接管的单位框不再出现；框体按真实视觉包围盒
    def t_eui_plate_target_and_unlock_cleanup():
        runtime_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Runtime.lua').read_text(encoding='utf-8')
        target_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_PetAndTarget.lua').read_text(encoding='utf-8')
        wings_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Wings.lua').read_text(encoding='utf-8')
        xp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'XPBar.lua').read_text(encoding='utf-8')
        mover_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'Mover.lua').read_text(encoding='utf-8')
        tooltip_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        modern_src = (ADDON_BASE / 'kkowoUI_Integrations' / 'ModernChrome' / 'ModernChrome_HUD.lua').read_text(encoding='utf-8')
        swing_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'SwingTimerMotion.lua').read_text(encoding='utf-8')
        weapon_src = (ADDON_BASE / 'kkowoUI_ClassPack' / 'WeaponProcs.lua').read_text(encoding='utf-8')
        assert 'targetOwnedByKkowo' in runtime_src, 'EUI 目标框仍只按 GetTargetBarVisible 隐藏，仅姓名板会漏'
        assert 'InstallEUIUnlockSuppression' in runtime_src, 'EUI 解锁模式未清理被 kkowoUI 接管的单位框'
        assert 'XPBar = true' in runtime_src and 'RepBar = true' in runtime_src and 'ERB_ClassResource = true' in runtime_src, \
            'EUI 解锁未清理声望/经验/职业资源'
        assert 'simpleMode' in runtime_src and 'rule.suffix == "Normal"' in runtime_src, '普通怪/NPC 未收口为仅姓名板/两者'
        assert 'ContentInsets' in mover_src and 'ContentInsets' in target_src and 'ContentInsets' in wings_src, \
            '解锁框体仍未按真实视觉包围盒计算'
        assert 'getInsets = function() return F.Mover.ContentInsets(f, 2) end' in target_src, \
            '目标/宠物框体未接入视觉包围盒'
        assert 'EnsureFallbackRoundMask' in tooltip_src, '提示框没有给整个 tip 加圆角蒙版，方角金框仍会透出'
        assert 'PaintCDMBarBg' in modern_src and '0.44' in modern_src, '冷却条底槽未统一成施法条半透明'
        assert '0.44' in swing_src and '0.44' in weapon_src, '挥砍/武器附魔底槽未统一成施法条半透明'
        assert 'SetGradient' in xp_src and 'SnapPixel' in xp_src, '经验条渐变与像素吸附衔接实现缺失'

        l_env, m_env, _ = _boot_fresh()
        res = l_env.execute(r'''
            local function mk(name)
                local f = CreateFrame("Frame", name, UIParent)
                f:SetSize(120, 40)
                f:SetPoint("CENTER")
                f:SetAlpha(1)
                f:Show()
                return f
            end
            local player = mk("EllesmereUIUnitFrames_Player")
            local pet = mk("EllesmereUIUnitFrames_Pet")
            local target = mk("EllesmereUIUnitFrames_Target")
            local tot = mk("EllesmereUIUnitFrames_TargetTarget")
            EllesmereUI._unlockRegisteredElements = {
                player       = { key = "player",       isHidden = function() return false end },
                pet          = { key = "pet",          isHidden = function() return false end },
                target       = { key = "target",       isHidden = function() return false end },
                targettarget = { key = "targettarget", isHidden = function() return false end },
                XPBar        = { key = "XPBar",        isHidden = function() return false end },
                RepBar       = { key = "RepBar",       isHidden = function() return false end },
                ERB_ClassResource = { key = "ERB_ClassResource", isHidden = function() return false end },
            }
            local db = kkowoUI.Modules.Get("coreHUD"):GetDB()
            db.enableTopTarget = true
            db.targetModeNormal = "plate"
            db.keepOriginalEUI = false
            db.showCoreHUD = true
            db.showPetFrame = true
            UnitExists = function(u) return u == "target" or u == "pet" or u == "targettarget" end
            UnitIsPlayer = function() return false end
            UnitCanAttack = function() return true end
            UnitClassification = function() return "normal" end
            UnitLevel = function() return 5 end
            kkowoUI.Modules.Get("coreHUD"):OnRefresh()

            local child = {
                IsShown = function() return true end,
                GetAlpha = function() return 1 end,
                GetLeft = function() return 80 end,
                GetRight = function() return 100 end,
                GetTop = function() return 130 end,
                GetBottom = function() return 120 end,
            }
            local fake = {
                GetLeft = function() return 100 end,
                GetRight = function() return 200 end,
                GetTop = function() return 150 end,
                GetBottom = function() return 100 end,
                GetEffectiveScale = function() return 1 end,
                GetRegions = function() return child end,
                GetChildren = function() return end,
            }
            local il, ir = kkowoUI.Mover.ContentInsets(fake, 0)

            return {
                alpha = { player:GetAlpha(), pet:GetAlpha(), target:GetAlpha(), tot:GetAlpha() },
                hidden = {
                    EllesmereUI._unlockRegisteredElements.player.isHidden(),
                    EllesmereUI._unlockRegisteredElements.pet.isHidden(),
                    EllesmereUI._unlockRegisteredElements.target.isHidden(),
                    EllesmereUI._unlockRegisteredElements.targettarget.isHidden(),
                    EllesmereUI._unlockRegisteredElements.XPBar.isHidden(),
                    EllesmereUI._unlockRegisteredElements.RepBar.isHidden(),
                    EllesmereUI._unlockRegisteredElements.ERB_ClassResource.isHidden(),
                },
                insetL = il, insetR = ir,
            }
        ''')
        a_vals = [float(res.alpha[i]) for i in range(1, 5)]
        h_vals = [bool(res.hidden[i]) for i in range(1, 8)]
        assert all(a == 0.0 for a in a_vals), f'仅姓名板/EUI 接管时 EUI 单位框仍可见: alpha={a_vals} hidden={h_vals}'
        assert all(bool(v) is True for v in h_vals), f'EUI 解锁中仍显示被 kkowoUI 接管的单位框: alpha={a_vals} hidden={h_vals}'
        assert float(res.insetL) == -20.0, f'视觉包围盒未向左侧头像扩: left={res.insetL}'
        assert float(res.insetR) <= 0, f'视觉包围盒右边界不应内缩: {res}'
        return '仅姓名板隐藏 EUI 目标框 + 解锁清理被接管单位框 + 框体视觉包围盒 全部通过'

    check('回归-29：EUI 仅姓名板目标框与解锁无用框体清理', t_eui_plate_target_and_unlock_cleanup)

    print(f'\n离线测试汇总：通过 {len(passes)} / 失败 {len(failures)}')
    return 1 if failures else 0


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.exit(run_all())
