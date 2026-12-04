# -*- coding: utf-8 -*-
"""
kkowoUI (DaylightUI Plugin) 离线 Lua 5.1 自动化回归测试套件（基于 lupa + wow_mock.lua）
注意：需要核验 DaylightUI 源文件（如 Locales/zhCN.lua 或 API.md）时，按本地路径引用
D:\\code\\wow\\DaylightUI-PR（可用 DAYLIGHTUI_DIR 覆写），严禁向 kkowoUI 仓库复制任何 DaylightUI 文件。
"""
import importlib.util
import os
import pathlib
import re
import shutil
import sys
import tempfile
from lupa.lua51 import LuaRuntime

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parent.parent
ADDON_BASE = REPO / 'Addon'
DAYLIGHT_DIR = pathlib.Path(os.environ.get('DAYLIGHTUI_DIR', str(REPO.parent / 'DaylightUI-PR')))
PLUGINS_DIR = pathlib.Path(os.environ.get('DAYLIGHTUI_PLUGINS_DIR', str(REPO.parent / 'DaylightUI-Plugins')))

LOAD_ORDER = [
    'kkowoUI_Media',
    'kkowoUI',
    'kkowoUI_ClassPack',
    'kkowoUI_Integrations',
]
LOD_ADDONS = {'kkowoUI_KeybindBoard'}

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
        rel = re.sub(r'\s*\[.*\]\s*$', '', line).strip()
        if rel and rel.lower().endswith('.lua'):
            files.append(rel)
    return lod, files


def create_env(pre_sv_lua=None):
    lua = LuaRuntime(unpack_returned_tuples=True)
    mock_src = (HERE / 'wow_mock.lua').read_text(encoding='utf-8')
    mock = lua.execute(mock_src)
    if pre_sv_lua:
        lua.execute(pre_sv_lua)

    NS_TABLES.clear()

    def load_addon(addon_name, file_overrides=None):
        lod, files = parse_toc(addon_name)
        ns = lua.table()
        NS_TABLES[addon_name] = ns
        mock.SetAddonLoaded(addon_name, True)
        overrides = file_overrides or {}
        for rel in files:
            norm = rel.replace('\\', '/')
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


def boot_all(pre_sv_lua=None):
    lua, mock, load_addon = create_env(pre_sv_lua=pre_sv_lua)
    for name in LOAD_ORDER:
        load_addon(name)
    mock.FireEvent('PLAYER_LOGIN')
    mock.FireEvent('PLAYER_ENTERING_WORLD', True, False)
    mock.AdvanceTime(1.5)
    return lua, mock, load_addon


def run_all():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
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

    # 1. Boot & DaylightUI Plugin Registration
    lua, mock, load_addon = boot_all()

    def t_boot():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI
        assert F is not None and F.VERSION == '3.0.0', 'kkowoUI 核心未初始化'
        assert lua.globals().Polestar is None, '测试环境应严格无 Polestar'
        assert lua.globals().DAMAGE_TEXT_FONT == 'Fonts\\ARKai_C.ttf', 'kkowoUI 严禁改写 DAMAGE_TEXT_FONT'
        assert F.ApplyDamageFont is None, 'F.ApplyDamageFont 应已下线'
        assert DUI._Mock.Plugins.kkowoUI is not None, '未调用 DaylightUI:RegisterPlugin("kkowoUI")'
        assert DUI._Mock.Modules.kkowoUI is not None, '未调用 DaylightUI:RegisterModule("kkowoUI")'
        prints = list(mock.GetPrints().values())
        errs = [p for p in prints if '启动失败' in str(p)]
        assert not errs, f'模块启动报错: {errs}'
        mods = list(F.Modules.All().values())
        mod_keys = {m.key for m in mods}
        for retired in ('polestarSkin', 'polestarNav', 'nodeReminder', 'hunterPetFeed', 'waypointBridge', 'groundPin', 'transportGuide'):
            assert retired not in mod_keys, f'已下线模块仍被注册: {retired}'
        active = sum(1 for m in mods if m._active)
        return f'无 Polestar 加载 {len(LOAD_ORDER)} 常驻包，注册 {len(mods)} 模块，激活 {active} 个，DAMAGE_TEXT_FONT 零写入'

    check('5 包架构启动与 DaylightUI Plugin 注册', t_boot)

    # 2. LocaleFix lightweight zhCN fallback & real DaylightUI PR-1 zhCN cross-check (by local path, no copy)
    def t_localefix():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI
        stats = F.LocaleFix.GetStats()
        assert stats.active is True and stats.appliedCount >= 10, f'LocaleFix 兜底词条数异常: {stats.appliedCount}'
        # 校验 4 处 show below 语义误翻在旧版兜底模式下修正
        for k in (
            'Scrolls and elixirs show below, in minutes',
            'Sleeping bag show below, in minutes',
            'Weapons show below, in minutes',
            'Well Fed show below, in minutes',
        ):
            v = str(DUI.L[k])
            assert '低于' in v and '下方' not in v, f'语义误翻未修正: {k} -> {v}'
        assert DUI.L['Combo Points'] == '连击点', f'Combo Points 失配: {DUI.L["Combo Points"]}'
        assert DUI.L['Alt'] == 'Alt' and DUI.L['Ctrl'] == 'Ctrl' and DUI.L['Shift'] == 'Shift'
        assert DUI.L['Minimap'] == '小地图'
        assert DUI.L['Themes'] == '外观主题' and DUI.L['Shell style'] == '外框风格' and DUI.L['Window motion'] == '窗口动效'
        # 非 zhCN 语言下绝不写入 DaylightUI.L
        l_en, m_en, loader_en = create_env()
        l_en.globals().DaylightUI.LOCALE = 'enUS'
        loader_en('kkowoUI_Media')
        loader_en('kkowoUI')
        assert l_en.globals().kkowoUI.LocaleFix.GetStats().active is False, '非 zhCN 下错误激活了 LocaleFix'
        assert l_en.globals().DaylightUI.L['Themes'] == 'Themes', 'enUS 下被误写覆盖'
        # 按本地路径直接加载上游 DaylightUI/Locales/zhCN.lua（零复制），验证 PR-1 合入后 LocaleFix 0 重复覆盖
        zh_note = ''
        dui_zh = DAYLIGHT_DIR / 'Locales' / 'zhCN.lua'
        if dui_zh.is_file():
            l_up, m_up, loader_up = create_env()
            zh_src = dui_zh.read_text(encoding='utf-8')
            l_up.execute(r'''
                DaylightUI.AddLanguage = function(loc, fn)
                    if loc == "zhCN" and type(fn) == "function" then
                        fn(DaylightUI.L)
                    end
                end
            ''')
            res_zh = l_up.eval('function(src, name) local f, e = loadstring(src, name); return { f, e } end')(zh_src, '@DaylightUI/Locales/zhCN.lua')
            assert res_zh[1] is not None, f'DaylightUI zhCN.lua 语法错: {res_zh[2]}'
            res_zh[1]('DaylightUI', l_up.globals().DaylightUI)
            loader_up('kkowoUI_Media')
            loader_up('kkowoUI')
            st_up = l_up.globals().kkowoUI.LocaleFix.GetStats()
            up_L = l_up.globals().DaylightUI.L
            assert st_up.appliedCount == 0, f'上游 zhCN.lua 已合入 PR-1，LocaleFix 不应重复覆盖（实际写入 {st_up.appliedCount}）'
            assert st_up.skippedUpstream == st_up.totalEntries, '上游跳过计数异常'
            assert up_L['Weapons and enchants'] == '武器与附魔', f'PR-2 词条缺失: {up_L["Weapons and enchants"]}'
            assert up_L['Presets'] == '预设', f'PR-3 词条缺失: {up_L["Presets"]}'
            zh_note = f'；上游 PR-1 zhCN.lua 直载核验 0 重复覆盖（跳过 {st_up.skippedUpstream}/{st_up.totalEntries}）'
        return f'zhCN 轻量兜底 {stats.appliedCount} 条，enUS 严格零写入{zh_note}'

    check('LocaleFix 轻量兜底与上游 PR-1 zhCN 零覆盖验证', t_localefix)

    # 3. DB Schema v5 migration from legacy v2, v3 & v4 SavedVariables
    def t_db_v5_migration():
        old_sv_v2 = r'''
        KkowoUIDB = {
            version = 2,
            migratedFromHaaland = true,
            theme = { accentMode = "class" },
            positions = {
                MarkBar = { point = "CENTER", relPoint = "CENTER", x = 10, y = -20 },
                BadPos = { point = "INVALID_PT", x = 0, y = 0 },
            },
            modules = {
                coreHUD = { enabled = true },
                systemBar = { enabled = true },
                tooltipStyle = { enabled = true },
                chatBar = { enabled = true, worldChannelName = "自定义世界", whisperSound = false, keywords = "团本" },
                questAuto = { enabled = true, pickBestReward = true },
                markBar = { enabled = true, iconSize = 26 },
            },
        }
        KkowoUICharDB = { xpSession = { gainedXP = 500 } }
        '''
        l2, m2, _ = boot_all(pre_sv_lua=old_sv_v2)
        db2 = l2.globals().kkowoUIDB
        assert db2 is not None and db2.version == 5, f'v2 DB 未升至 v5: {db2 and db2.version}'
        assert l2.globals().KkowoUIDB is None, '旧全局 KkowoUIDB 未清空'
        assert db2.theme is None, '废弃 theme 表未清理'
        assert db2.positions.MarkBar.x == 10 and db2.positions.BadPos is None, '坐标清洗异常'
        assert db2.modules.coreHUD is None and db2.modules.systemBar is None and db2.modules.tooltipStyle is None, '废弃模块键未清理'
        assert db2.modules.markBar.iconSize == 26 and db2.modules.markBar.mode == 'ring', 'markBar 偏好丢失或 mode 未初始化为 ring'
        assert db2.modules.channelBar.worldChannelName == '自定义世界', 'chatBar 偏好未迁至 channelBar'
        assert db2.modules.macroAndSocial.autoPickBestReward is None, 'v5 迁移未清理已移除的 autoPickBestReward'
        assert db2.modules.channelBar.whisperSound is None, '废弃 whisperSound 不应再从旧 chatBar 迁移'

        # v3 -> v5 专项迁移：nodeReminder CVar 恢复 + v4/v5 废弃键清理 + markBar.mode="ring"
        old_sv_v3 = r'''
        kkowoUIDB = {
            version = 3,
            _navprobe = { mapID = 1411 },
            positions = {
                HunterPetFeed = { point = "CENTER", relPoint = "CENTER", x = 0, y = 0 },
                TransportBanner = { point = "TOP", relPoint = "TOP", x = 0, y = -80 },
            },
            modules = {
                polestarSkin = { enabled = true },
                polestarNav = { enabled = true },
                hunterPetFeed = { enabled = true },
                nodeReminder = {
                    enabled = true,
                    savedCVars = { softTargetInteract = "1", SoftTargetInteractRange = "15" },
                    savedSparkleCVar = "0",
                },
                polishAndAudio = { enabled = true, damageFont = "youshe", damageFontCustom = "x", muteHitGroan = false },
                thirdPartySkins = { enabled = true, skinForeverFishing = true, skinOpenMap = true },
                waypointBridge = { enabled = true, syncPinToPolestar = true, syncPolestarBeam = false, dedupPolestarPin = true },
                groundPin = { enabled = true, mode = "click" },
                transportGuide = { enabled = true, showTransportBanner = true },
                macroAndSocial = { enabled = true, autoPickBestReward = true, contextMenu = true },
                markBar = { enabled = true, iconSize = 24 },
            },
        }
        '''
        l3, m3, _ = boot_all(pre_sv_lua=old_sv_v3)
        db3 = l3.globals().kkowoUIDB
        assert db3.version == 5, f'v3 DB 未升至 v5: {db3.version}'
        assert db3.modules.polestarSkin is None and db3.modules.polestarNav is None, 'Polestar 废弃模块键未清理'
        assert db3.modules.nodeReminder is None and db3.modules.hunterPetFeed is None, 'nodeReminder/hunterPetFeed 未清理'
        assert db3.modules.waypointBridge is None and db3.modules.groundPin is None and db3.modules.transportGuide is None, 'v5 退役导航/插旗/航线模块键未清理'
        assert db3.modules.macroAndSocial.autoPickBestReward is None and db3.modules.macroAndSocial.contextMenu is True, 'v5 macroAndSocial 清洗异常'
        assert db3._navprobe is None, 'v5 _navprobe 未清理'
        assert db3.positions.TransportBanner is None, 'v5 TransportBanner 坐标未清理'
        assert db3.modules.polishAndAudio.damageFont is None and db3.modules.polishAndAudio.damageFontCustom is None, 'damageFont* 未清理'
        assert db3.modules.polishAndAudio.muteHitGroan is False, '有效静音偏好不应丢失'
        assert db3.modules.thirdPartySkins.skinForeverFishing is None and db3.modules.thirdPartySkins.skinOpenMap is None, '废弃皮肤子键未清理'
        assert db3.modules.markBar.mode == 'ring' and db3.modules.markBar.iconSize == 24, 'v4/v5 迁移 markBar.mode 未初始化为 ring'
        assert db3.positions.HunterPetFeed is None, 'HunterPetFeed 坐标残留未清理'
        assert m3.GetCVarValue('softTargetInteract') == '1', f'softTargetInteract 未恢复: {m3.GetCVarValue("softTargetInteract")}'
        assert m3.GetCVarValue('SoftTargetInteractRange') == '15', 'SoftTargetInteractRange 未恢复'
        assert m3.GetCVarValue('outlineModeShowLootEffectWhenDisabled') == '0', 'savedSparkleCVar 未恢复'
        assert l3.globals().DAMAGE_TEXT_FONT == 'Fonts\\ARKai_C.ttf', '迁移过程不应触碰 DAMAGE_TEXT_FONT'
        return 'v2/v3/v4 存档无缝升至 Schema v5：退役导航/选赏键与 _navprobe 全清理、nodeReminder CVar 已恢复'

    check('Schema v5 存档迁移与废弃键清理', t_db_v5_migration)

    # 4. Combat LoD load of KeybindBoard + combat lock protection
    def t_keybind_board():
        mock.SetInCombat(True)
        mock.ClearProtectedViolations()
        res = lua.eval('function(n) local a, b = C_AddOns.LoadAddOn(n); return { a, b } end')('kkowoUI_KeybindBoard')
        assert res[1], f'KeybindBoard 加载失败: {res[2]}'
        mock.RunSlash('/kk', 'keys')  # 战斗中优雅拒绝打开
        viol = list(mock.GetProtectedViolations().values())
        assert not viol, f'战斗中触发受保护调用: {viol}'
        mock.SetInCombat(False)
        mock.RunSlash('/kk', 'keys')
        bf = lua.globals().kkowoUI_KeybindBoard
        assert bf is not None and bf.IsShown(bf), '脱战后 /kk keys 未打开面板'
        assert bf._duiSkinned is not None, 'KeybindBoard 未使用 DaylightUI API.Skin'
        # 战斗开始自动锁定提示条
        mock.SetInCombat(True)
        mock.FireEvent('PLAYER_REGEN_DISABLED')
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        bf.Hide(bf)
        return 'KeybindBoard LoD 加载、DaylightUI 外壳、脱战打开与进战自动锁定 0 报错'

    check('KeybindBoard 按需加载与战斗保护', t_keybind_board)

    # 5. Slash commands, SelfTest, CLEU block & TestHarness
    def t_slash_and_selftest():
        for cmd, arg in (
            ('/kk', 'status'),
            ('/kk', 'help'),
            ('/kk', 'selftest'),
            ('/kk', 'clickcheck'),
            ('/kk', 'loginlog'),
            ('/kk', 'rec status'),
            ('/kk', 'test ui'),
            ('/kk', 'test edge'),
            ('/kk', 'test reset'),
            ('/dui', 'kk status'),
        ):
            mock.RunSlash(cmd, arg)
        F = lua.globals().kkowoUI
        assert F.db.selftest is not None and F.db.selftest.failed == 0, f'selftest 失败: {F.db.selftest}'
        assert F.Modules.IsEventAllowed('COMBAT_LOG_EVENT_UNFILTERED') is False, 'CLEU 未拦截'
        rep = F.TestHarness.GetLastReport()
        assert rep is not None and rep.mode == 'edge' and rep.fail == 0, f'/kk test edge 存在失败项: {rep and rep.fail}'
        # 校验 /dui 设置页采用 get/set/default 直连 kkowoUIDB（单一数据源，无双存储漂移）
        ok_opts = lua.eval(r'''(function()
            local DUI = _G.DaylightUI
            local F = _G.kkowoUI
            local modSpec = DUI._Mock.Modules.kkowoUI
            local pages = modSpec and modSpec.options and modSpec.options.pages
            if not pages then return false end
            local found = 0
            for _, pg in ipairs(pages) do
                for _, grp in ipairs(pg.groups or {}) do
                    for _, item in ipairs(grp.items or {}) do
                        if item.type == "toggle" then
                            assert(item.key == nil, "toggle 不应再写入 DaylightUIDB 双存储 key")
                            assert(type(item.get) == "function" and type(item.set) == "function" and type(item.default) == "function",
                                "toggle 缺少 get/set/default 回调")
                            found = found + 1
                        end
                    end
                end
            end
            return found >= 17
        end)()''')
        assert ok_opts is True, '/dui 插件设置页未采用 get/set/default 单一数据源'
        return f'/kk 与 /dui 路由全通过，selftest {F.db.selftest.passed} 项全绿，test edge {rep["pass"]}/{rep["pass"]} 通过'

    check('/kk 与 /dui 命令分发与自检', t_slash_and_selftest)

    # 5.1 /kk mapperf 开图卡顿探针（只读 C_AddOnProfiler，关闭即零 OnUpdate）
    def t_mapperf():
        res = lua.eval(r'''function(Mock)
            local saved = { prof = _G.C_AddOnProfiler, enum = Enum.AddOnProfilerMetric,
                num = C_AddOns.GetNumAddOns, info = C_AddOns.GetAddOnInfo, loaded = C_AddOns.IsAddOnLoaded }
            local names = { "OpenMap", "Questie", "Tiny" }
            local frame = 0
            Enum.AddOnProfilerMetric = { LastTime = 6 }
            _G.C_AddOnProfiler = {
                IsEnabled = function() return true end,
                GetAddOnMetric = function(name, m)
                    if m ~= 6 then return 0 end
                    if name == "OpenMap" then return frame == 1 and 900 or 2 end
                    if name == "Questie" then return 30 end
                    if name == "Tiny" then return 0.1 end
                    return 0
                end,
                GetOverallMetric = function() return 40 end,
                GetApplicationMetric = function() return 200 end,
            }
            C_AddOns.GetNumAddOns = function() return #names end
            C_AddOns.GetAddOnInfo = function(i) return names[i] end
            C_AddOns.IsAddOnLoaded = function(n) return n == "OpenMap" or n == "Questie" or n == "Tiny" end

            local function step(n) for _ = 1, n do frame = frame + 1; Mock.StepTime(0.1, 1) end end
            local ok, err = pcall(function()
                kkowoUIRecordDB.mapPerf = nil
                WorldMapFrame:Hide()
                SlashCmdList["KKOWOUI"]("mapperf on")
                assert(kkowoUIRecordDB.mapPerf.armed == true, "开启后 armed 未持久化")
                step(3)
                assert(#kkowoUIRecordDB.mapPerf.runs == 0, "地图未打开不应产生记录")
                WorldMapFrame:Show(); frame = 0; step(25)
                local r1 = kkowoUIRecordDB.mapPerf.runs[1]
                assert(r1 and r1.first == true and r1.open == 1, "首次开图记录缺失")
                assert(r1.top[1].name == "OpenMap" and r1.top[2].name == "Questie", "插件耗时排序错误")
                assert(r1.top[1].peak == 900, "峰值未记录: " .. tostring(r1.top[1].peak))
                assert(r1.frameMaxMs == 100 and r1.hitches >= 20, "整帧时长/卡顿帧统计错误")
                assert(r1.maxAt == 1 and #r1.head == 6 and r1.head[1] == 100 and #r1.headAddon == 6,
                    "开图前几帧逐帧记录错误")
                assert(r1.warm == nil, "没有 OpenMap 时不应标保温状态")
                WorldMapFrame:Hide(); step(12)
                assert(r1.closeMaxMs == 100, "关图后最长帧未记录: " .. tostring(r1.closeMaxMs))
                _G.OpenMapDB = { worldmap = { keepWarm = false } }
                WorldMapFrame:Show(); frame = 0; step(25)
                local r2 = kkowoUIRecordDB.mapPerf.runs[2]
                assert(r2 and r2.first == false and r2.open == 2, "第二次开图记录缺失")
                assert(r2.warm == false, "OpenMap 保温关闭状态未记录")
                WorldMapFrame:Hide(); step(3); WorldMapFrame:Show(); frame = 0; step(5)
                WorldMapFrame:Hide(); step(20)
                local r3 = kkowoUIRecordDB.mapPerf.runs[3]
                assert(r2.closeMaxMs == 100, "关图统计跨到下一次开图时未落到上一次记录")
                assert(r3 and r3.closeMaxMs == 100, "开图窗口内关图，关图统计未落到该次记录")
                SlashCmdList["KKOWOUI"]("mapperf report")
                SlashCmdList["KKOWOUI"]("mapperf off")
                assert(kkowoUIRecordDB.mapPerf.armed == false, "关闭后 armed 未清除")
                WorldMapFrame:Hide(); step(2); WorldMapFrame:Show(); step(25)
                assert(#kkowoUIRecordDB.mapPerf.runs == 3, "关闭后仍在记录")
                WorldMapFrame:Hide()
            end)
            _G.OpenMapDB = nil
            _G.C_AddOnProfiler, Enum.AddOnProfilerMetric = saved.prof, saved.enum
            C_AddOns.GetNumAddOns, C_AddOns.GetAddOnInfo, C_AddOns.IsAddOnLoaded = saved.num, saved.info, saved.loaded
            if not ok then return tostring(err) end
            return true
        end''')(mock)
        assert res is True, f'/kk mapperf 探针异常: {res}'
        return '开图记录/排序/峰值/卡顿帧/关闭零记录全部通过'

    check('/kk mapperf 开图卡顿探针', t_mapperf)

    # 6. Module lifecycle toggle (On -> Off -> On)
    def t_lifecycle():
        F = lua.globals().kkowoUI
        mods = list(F.Modules.All().values())
        for m in mods:
            was = m.IsEnabled(m)
            m.SetEnabled(m, False)
            assert not m._active, f'{m.key}: Disable 后仍 active'
            m.SetEnabled(m, True)
            m.SetEnabled(m, was)
        return f'全部 {len(mods)} 个模块完成 开->关->开 切换，0 报错'

    check('全模块生命周期开关测试', t_lifecycle)

    # 7. Phase 2 QoL modules: ChannelBar, InstanceTracker DataTexts, TransportGuide, WorldNames, NodeReminder, MarkBar, MacroAndSocial, NameplateAndPerf
    def t_phase2_qol():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI
        # ChannelBar: 9 buttons + Mover + active channel detection
        cb_fr = lua.globals().kkowoUI_ChannelBar
        assert cb_fr is not None and cb_fr.IsShown(cb_fr), 'ChannelBar 未创建或未显示'
        assert DUI._Mock.Movers['plugin.kkowoUI.ChannelBar'] is not None, 'ChannelBar 未注册 DaylightUI Mover'
        cb_mod = F.Modules.Get('channelBar')
        assert cb_mod.SetWorldChannelName(cb_mod, '大脚世界频道') is True
        assert cb_mod.SetWorldChannelName(cb_mod, '12345') is False

        # InstanceTracker: instances & xprate DataTexts registered with REAL DaylightUI Broker contract
        ok_dt = lua.eval(r'''(function()
            local DUI = _G.DaylightUI
            local dts = DUI._Mock.DataTexts
            local inst = dts["kkowoUI:instances"]
            local xp = dts["kkowoUI:xprate"]
            assert(inst ~= nil and xp ~= nil, "未注册 instances / xprate DataText")
            assert(inst.poll == true and xp.poll == true, "DataText 必须使用 poll = true（而非非法 interval）")
            assert(type(inst.tooltip) == "function" and type(xp.tooltip) == "function", "DataText 必须使用 tooltip 回调（而非非法 tip）")
            local il, iv = inst.text()
            assert(il == "爆本" and type(iv) == "string" and iv:find("/", 1, true), "instances text() 应返回 (label, value, r, g, b)")
            local xl, xv = xp.text()
            assert(xl == "经验" and type(xv) == "string" and xv ~= "", "xprate text() 应返回 (label, value)")
            local tip1 = DUI._Mock.MakeBrokerTip()
            inst.tooltip(tip1)
            assert(#tip1.lines >= 2, "instances Broker.TIP tooltip 无输出行")
            local tip2 = DUI._Mock.MakeBrokerTip()
            xp.tooltip(tip2)
            assert(#tip2.lines >= 4, "xprate Broker.TIP tooltip 无输出行")
            return true
        end)()''')
        assert ok_dt is True, 'InstanceTracker DataText 未满足 DaylightUI Broker 真实契约'
        mock.RunSlash('/kk', 'inst')
        assert lua.globals().kkowoUI_InstanceTrackerFrame.IsShown(lua.globals().kkowoUI_InstanceTrackerFrame), '/kk inst 未打开面板'
        mock.RunSlash('/kk', 'inst')

        # Retired QoL modules must be absent (handed over to Polestar 0.4.4.2 + OpenMap)
        for retired_qol in ('transportGuide', 'waypointBridge', 'groundPin', 'nodeReminder'):
            assert F.Modules.Get(retired_qol) is None, f'{retired_qol} 应已退役移除'

        # WorldNames
        wn_mod = F.Modules.Get('worldNames')
        assert wn_mod.Translate("Portal to Grom'gol") == '传送门：格罗姆高', 'WorldNames 翻译失败'
        assert wn_mod.Translate('已汉化传送门') is None, 'WorldNames 不应改动中文名'

        # MarkBar: 默认 "ring" 模式两层安全圆环（11 枚 SecureActionButtonTemplate + 隐藏横条 + 保留全局图集钩子）
        ok_mb = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local mb = F.Modules.Get("markBar")
            assert(mb ~= nil and mb:GetDB().mode == "ring", "MarkBar 默认应为 ring 模式")
            local rf = mb:GetRingFrames()
            assert(rf.bar ~= nil and not rf.bar:IsShown(), "ring 模式下必须隐藏独立横条 barFrame")
            assert(DUI._Mock.Movers["plugin.kkowoUI.MarkBar"] ~= nil, "barFrame Mover 应保留")
            -- 两层安全架构校验
            assert(rf.anchor ~= nil and rf.anchor._template == "SecureHandlerStateTemplate", "外层 anchorFrame 必须为 SecureHandlerStateTemplate")
            assert(rf.anchor._stateDrivers and rf.anchor._stateDrivers.visibility == "[@target,exists] show; hide", "anchorFrame 缺少 visibility StateDriver")
            assert(rf.anchor._stateDrivers.targetexists == "[@target,exists] 1; 0", "anchorFrame 缺少 targetexists StateDriver")
            assert(rf.anchor:GetFrameRef("ringFrame") == rf.ring, "anchorFrame 未绑定 ringFrame FrameRef")
            assert(rf.ring ~= nil and rf.ring._template == "SecureHandlerBaseTemplate", "内层 ringFrame 必须为 SecureHandlerBaseTemplate")
            assert(not rf.ring:IsShown(), "ringFrame 默认必须隐藏")
            assert(rf.ring._stateDrivers == nil or rf.ring._stateDrivers.visibility == nil, "严禁直接把 visibility StateDriver 挂在 ringFrame 本体上")
            -- 边缘触发按钮校验（必须使用贴图图标而非易缺字 Unicode 字符）
            assert(rf.toggle ~= nil and rf.toggle._template == "SecureHandlerClickTemplate", "边缘触发按钮必须为 SecureHandlerClickTemplate")
            assert(rf.toggle:GetAttribute("useOnKeyDown") == false, "边缘按钮缺少 useOnKeyDown=false")
            assert(rf.toggle:GetFrameRef("ringFrame") == rf.ring, "边缘按钮未绑定 ringFrame")
            assert(type(rf.toggle:GetAttribute("_onclick")) == "string", "边缘按钮缺少 _onclick 安全片段")
            assert(rf.toggle._arrowTex ~= nil and rf.toggle._arrowText == nil, "边缘触发按钮必须使用 _arrowTex 贴图（严禁易缺字 ▸ 字符）")
            -- 11 枚环上安全按钮校验（8 标记 + 清除 + 就位 + 倒数）
            assert(#rf.buttons == 11, "圆环应包含 11 枚安全按钮，实际 " .. tostring(#rf.buttons))
            local macros = {}
            for i = 1, 11 do
                local b = rf.buttons[i]
                assert(b._template == "SecureActionButtonTemplate", "环上按钮必须为 SecureActionButtonTemplate")
                assert(b:GetAttribute("useOnKeyDown") == false, "环上按钮缺少 useOnKeyDown=false")
                assert(b:GetAttribute("type1") == "macro", "环上按钮 type1 应为 macro")
                macros[b:GetAttribute("macrotext")] = true
                local ws = b._wrappedScripts and b._wrappedScripts.OnClick
                assert(ws ~= nil and ws.header == rf.ring and ws.postBody == "owner:Hide()", "环上按钮缺少 SecureHandlerWrapScript owner:Hide()")
            end
            for idx = 1, 8 do assert(macros["/tm " .. idx], "缺少 /tm " .. idx) end
            assert(macros["/tm 0"] and macros["/readycheck"] and macros["/countdown 10"], "缺少清除/就位/倒数按钮")
            -- _onstate-targetexists 字符串 "1" / "0" 与数字 1 / 0 均必须正确区分（WoW StateDriver 传字符串）
            local onstate = rf.anchor:GetAttribute("_onstate-targetexists")
            assert(type(onstate) == "string" and onstate:find('newstate ~= "1"', 1, true), "_onstate-targetexists 未兼容字符串状态 '1'")
            local stateFn = assert(loadstring("return function(self, stateid, newstate) " .. onstate .. " end"))()
            rf.ring:Show()
            stateFn(rf.anchor, "targetexists", "1")
            assert(rf.ring:IsShown() == true, 'newstate == "1" 时绝不可收起 ringFrame')
            stateFn(rf.anchor, "targetexists", "0")
            assert(rf.ring:IsShown() == false, 'newstate == "0" 时必须收起 ringFrame')
            rf.ring:Show()
            stateFn(rf.anchor, "targetexists", 0)
            assert(rf.ring:IsShown() == false, 'newstate == 0 时必须收起 ringFrame')
            -- 锚定到目标头像 portrait；头像隐藏/切换时重排降级到 frame 侧边，恢复显示时重新锚回 portrait
            local target = DUI._Mock.UnitFrames.target
            local portrait = target._parts.portrait
            target:SetFrameStrata("MEDIUM")
            target:SetFrameLevel(3)
            portrait:SetFrameStrata("MEDIUM")
            portrait:SetFrameLevel(4)
            DUI._Mock.FireUnitPaint("target", target._parts)
            local pt1, rel1 = rf.anchor:GetPoint(1)
            assert(rel1 == portrait, "有头像时应锚定到 parts.portrait")
            assert(rf.anchor:GetFrameStrata() == "MEDIUM", "有头像时 anchorFrame 应跟随目标头像 MEDIUM 层级（绝不可 HIGH 盖住地图），实际: " .. tostring(rf.anchor:GetFrameStrata()))
            assert(rf.ring:GetFrameStrata() == "MEDIUM", "有头像时 ringFrame 应跟随目标头像 MEDIUM 层级（绝不可 DIALOG 盖住地图），实际: " .. tostring(rf.ring:GetFrameStrata()))
            assert(rf.anchor:GetFrameLevel() > portrait:GetFrameLevel() + 20 and rf.anchor:GetFrameLevel() < 200, "有头像时 anchorFrame 应高于头像点击层(+20)且低于地图画布")
            assert(rf.ring:GetFrameLevel() > rf.anchor:GetFrameLevel() and rf.ring:GetFrameLevel() < 200, "ringFrame 应略高于 anchorFrame 且低于地图画布")
            assert(rf.bar:GetFrameStrata() == "MEDIUM", "独立横条 barFrame 也应为 MEDIUM（避免盖住地图），实际: " .. tostring(rf.bar:GetFrameStrata()))
            portrait:Hide()
            DUI._Mock.FireUnitPaint("target", target._parts)
            local _, relHidP = rf.anchor:GetPoint(1)
            assert(relHidP == target, "同一 portrait 对象被隐藏后应重新降级锚定到目标 frame 侧边")
            assert(rf.anchor:GetFrameStrata() == "MEDIUM" and rf.anchor:GetFrameLevel() == target:GetFrameLevel() + 5, "无头像时 anchorFrame 应紧贴目标框体层级 (+5)")
            assert(rf.ring:GetFrameStrata() == "MEDIUM" and rf.ring:GetFrameLevel() > rf.anchor:GetFrameLevel(), "无头像时 ringFrame 应跟随目标框体 MEDIUM 层级")
            -- 目标框体切到 LOW 时，圆环与锚点必须同步跟随降至 LOW
            target:SetFrameStrata("LOW")
            DUI._Mock.FireUnitPaint("target", target._parts)
            assert(rf.anchor:GetFrameStrata() == "LOW" and rf.ring:GetFrameStrata() == "LOW", "目标框体切换为 LOW 层级时应同步跟随")
            target:SetFrameStrata("MEDIUM")
            portrait:Show()
            DUI._Mock.FireUnitPaint("target", target._parts)
            local _, relRestoredP = rf.anchor:GetPoint(1)
            assert(relRestoredP == portrait, "头像重新显示后应恢复锚定到 parts.portrait")
            assert(rf.anchor:GetFrameStrata() == "MEDIUM", "头像恢复后应同步回到 MEDIUM")
            DUI._Mock.FireUnitPaint("target", { health = target._parts.health })
            local _, relNoP = rf.anchor:GetPoint(1)
            assert(relNoP == target, "无头像时应降级锚定到目标 frame 侧边")
            DUI._Mock.FireUnitPaint("target", target._parts)
            -- 切回 "bar" 模式显示横条并解绑圆环驱动，再切回 "ring"
            mb:SetMode("bar")
            assert(rf.bar:IsShown() == true, "bar 模式应显示独立横条")
            assert(rf.anchor._stateDrivers.visibility == nil, "bar 模式应解绑圆环 StateDriver")
            mb:SetMode("ring")
            assert(rf.bar:IsShown() == false, "切回 ring 模式应隐藏独立横条")
            return true
        end)()''')
        assert ok_mb is True, 'MarkBar 两层安全圆环校验失败'

        # Combat lockdown safety on me.Paint("unit") for MarkBar
        mock.SetInCombat(True)
        mock.ClearProtectedViolations()
        lua.eval('DaylightUI._Mock.FireUnitPaint("target", { health = DaylightUI._Mock.UnitFrames.target._parts.health })')
        mb_viols = list(mock.GetProtectedViolations().values())
        assert not mb_viols, f'MarkBar 战斗中 Paint 回调触发受保护调用: {mb_viols}'
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')

        # InstanceTracker: 升级还需击杀数估算（正常击杀 + 跨级正向增量 + 交任务 2 秒窗口忽略 + 满级隐藏）
        ok_kills = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local curXP, curMax, curLv, maxLv = 1000, 2000, 20, 60
            _G.UnitXP = function() return curXP end
            _G.UnitXPMax = function() return curMax end
            _G.UnitLevel = function() return curLv end
            _G.GetMaxPlayerLevel = function() return maxLv end
            F.InstanceTracker.ResetXPSession(true)
            assert(F.InstanceTracker.GetKillsToLevelInfo() == nil, "初始无样本时应隐藏")
            return true
        end)()''')
        assert ok_kills is True
        # 1) 两次普通击杀：各 +200 XP -> 均值 200，剩余 600 -> 还需约 3 次击杀升级
        lua.execute('_G.UnitXP = function() return 1200 end')
        mock.FireEvent('PLAYER_XP_UPDATE')
        lua.execute('_G.UnitXP = function() return 1400 end')
        mock.FireEvent('PLAYER_XP_UPDATE')
        # 2) 交任务后 2 秒内大额经验跳变（+500）必须忽略
        mock.FireEvent('QUEST_TURNED_IN', 1234, 500, 0)
        mock.AdvanceTime(0.5)
        lua.execute('_G.UnitXP = function() return 1900 end')
        mock.FireEvent('PLAYER_XP_UPDATE')
        k_after_quest = lua.eval('kkowoUI.InstanceTracker.GetKillsToLevelInfo()')
        assert k_after_quest is not None and k_after_quest.samples == 2 and k_after_quest.avgXP == 200, f'交任务 2s 内跳变未忽略: samples={k_after_quest and k_after_quest.samples}, avg={k_after_quest and k_after_quest.avgXP}'
        # 3) 超过 2 秒后跨级击杀：1900/2000 -> 升至 21 级 100/2500，真实增量 = (2000-1900)+100 = +200（绝非负数！）
        mock.AdvanceTime(2.5)
        lua.execute('''
            _G.UnitLevel = function() return 21 end
            _G.UnitXP = function() return 100 end
            _G.UnitXPMax = function() return 2500 end
        ''')
        mock.FireEvent('PLAYER_XP_UPDATE')
        ok_lvlup = lua.eval(r'''(function()
            local info = _G.kkowoUI.InstanceTracker.GetKillsToLevelInfo()
            assert(info ~= nil and info.samples == 3 and info.avgXP == 200, "跨级正向增量计算异常: " .. tostring(info and info.avgXP))
            assert(info.kills == 12 and info.text == "还需约 12 次击杀升级", "击杀数估算异常: " .. tostring(info and info.text))
            local xpDT = _G.DaylightUI._Mock.DataTexts["kkowoUI:xprate"]
            local _, barVal = xpDT.text()
            assert(barVal:find("还需约 12 次击杀升级", 1, true), "信息栏未显示击杀估算: " .. tostring(barVal))
            local tip = _G.DaylightUI._Mock.MakeBrokerTip()
            xpDT.tooltip(tip)
            local foundTip = false
            for _, ln in ipairs(tip.lines) do
                if ln.label == "击杀估算" and tostring(ln.value):find("还需约 12 次击杀升级", 1, true) then foundTip = true end
            end
            assert(foundTip, "鼠标提示未显示击杀估算")
            -- 满级自动隐藏
            _G.UnitLevel = function() return 60 end
            assert(_G.kkowoUI.InstanceTracker.GetKillsToLevelInfo() == nil, "满级应自动隐藏击杀估算")
            local _, maxVal = xpDT.text()
            assert(maxVal == "满级", "满级信息栏应显示满级")
            _G.UnitLevel = function() return 21 end
            return true
        end)()''')
        assert ok_lvlup is True, 'InstanceTracker 跨级击杀数估算或满级隐藏异常'
        # 4) 双事件乱序跨级防双倍计入（事件1：等级未变但 XP 先回绕；事件2：等级+1且 XP 未变）
        mock.AdvanceTime(5.0)
        lua.execute('''
            _G.UnitLevel = function() return 21 end
            _G.UnitXP = function() return 2400 end
            _G.UnitXPMax = function() return 2500 end
            kkowoUI.InstanceTracker.ResetXPSession(true)
        ''')
        # 事件 1：回绕至 100（此时 UnitLevel 仍报 21），真实增量 = (2500-2400)+100 = +200
        lua.execute('_G.UnitXP = function() return 100 end')
        mock.FireEvent('PLAYER_XP_UPDATE')
        # 事件 2：1 帧后等级升至 22，XP 仍为 100，Max 变 3000 -> 绝不可二次计入 3000!
        lua.execute('''
            _G.UnitLevel = function() return 22 end
            _G.UnitXP = function() return 100 end
            _G.UnitXPMax = function() return 3000 end
        ''')
        mock.FireEvent('PLAYER_XP_UPDATE')
        k_2ev = lua.eval('kkowoUI.InstanceTracker.GetKillsToLevelInfo()')
        assert k_2ev is not None and k_2ev.samples == 1 and k_2ev.avgXP == 200, f'双事件跨级误双计: samples={k_2ev and k_2ev.samples}, avg={k_2ev and k_2ev.avgXP}'
        # 5) 逆序交任务：PLAYER_XP_UPDATE 先到 (+1800)，0.1 秒后 QUEST_TURNED_IN 到达 -> 自动回滚该条任务经验样本
        mock.AdvanceTime(3.0)
        lua.execute('_G.UnitXP = function() return 1900 end')
        mock.FireEvent('PLAYER_XP_UPDATE')
        mock.AdvanceTime(0.1)
        mock.FireEvent('QUEST_TURNED_IN', 5678, 1800, 0)
        k_rev = lua.eval('kkowoUI.InstanceTracker.GetKillsToLevelInfo()')
        assert k_rev is not None and k_rev.samples == 1 and k_rev.avgXP == 200, f'逆序交任务样本未回滚: samples={k_rev and k_rev.samples}, avg={k_rev and k_rev.avgXP}'

        # NameplateAndPerf slash commands
        mock.RunSlash('/kk', 'friendly keep')
        mock.RunSlash('/kk', 'friendly city')
        mock.RunSlash('/kk', 'perf')
        mock.RunSlash('/kk', 'perf')
        return 'ChannelBar / DataTexts(+击杀估算) / WorldNames / MarkBar(11键安全圆环) / NameplateAndPerf 全部通过（3 冗余导航模块已退役）'

    check('Phase 2 独占 QoL 与精简频道条功能验证', t_phase2_qol)

    # 8. Phase 3 ClassPack: Hunter suite (pet feed, beast tooltip, ammo, mount swap, bow/gun sounds), SoulstoneAlert, ClassEmote, WeaponProcs
    def t_phase3_classpack():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI

        # Beast tooltip via me.AddTooltipLines("unit")
        beast = F.Modules.Get('hunterBeastTooltip')
        assert beast is not None
        sk = beast.LookupBeastSkills(beast, 113)
        assert sk is not None and len(list(sk.values())) >= 1, '野兽可学技能查表失败'
        assert len(list(DUI._Mock.TooltipLines.unit.values())) >= 1, '野兽技能未接入 me.AddTooltipLines("unit")'

        # SpellSounds bow/gun auto-detect & test playback
        ssnd = F.Modules.Get('spellSounds')
        assert ssnd is not None and ssnd.TestSound(ssnd, 'aimed', 'bow') is True
        assert ssnd.TestSound(ssnd, 'aimed', 'gun') is True
        ssnd.StopAll(ssnd)

        # SoulstoneAlert preview + TTS + Mover
        ssa = F.Modules.Get('soulstoneAlert')
        assert ssa is not None and DUI._Mock.Movers['plugin.kkowoUI.SoulstoneAlert'] is not None
        ssa.ShowPreview(ssa, 'expiring')
        assert lua.globals().kkowoUI_SoulstoneAlert.IsShown(lua.globals().kkowoUI_SoulstoneAlert), '灵魂石预览卡未显示'
        ssa.TestVoice(ssa)
        ssa.DismissPreview(ssa)

        # ClassEmote 9-class presets + placeholder formatting + slash
        ce = F.Modules.Get('classEmote')
        assert ce is not None
        presets = ce.GetPresets(ce)
        for cls in ('HUNTER', 'PALADIN', 'WARRIOR', 'WARLOCK', 'PRIEST'):
            assert presets[cls] is not None, f'缺少 {cls} 喊话预设'
        formatted = ce.FormatTemplate(ce, '蓝{mana}拉{target}用{spell}', lua.table_from({'mana': 42, 'target': '小明', 'spell': '复活术'}))
        assert formatted == '蓝42%拉小明用复活术', f'占位符替换错误: {formatted}'
        mock.RunSlash('/kk', 'emote preview')

        # WeaponProcs: PR-2 official buffIds channel active, strictly mutually exclusive with WPC fallback
        wp = F.Modules.Get('weaponProcs')
        assert wp is not None
        st = wp.GetStatus(wp)
        assert st.entryCount >= 10, f'武器触发预设不足: {st.entryCount}'
        assert st.officialActive is True and st.mode == 'official', f'未接入 PR-2 官方光效通道: {st.mode}'
        assert st.officialCount >= 8, f'官方通道注册数不足: {st.officialCount}'
        assert st.containerActive is False, '官方通道激活时兜底容器必须严格停用，禁止双显'
        pa = DUI._Mock.ProcAlerts['kkowoUI:wp_crusader']
        assert pa is not None and pa.mode == 'aura' and pa.unit == 'player' and pa.buffIds[1] == 20007
        pa_nf = DUI._Mock.ProcAlerts['kkowoUI:wp_nightfall']
        assert pa_nf is not None and pa_nf.mode == 'aura' and pa_nf.unit == 'target' and pa_nf.filter == 'HARMFUL'
        mock.RunSlash('/kk', 'wp')
        return f'ClassPack 全通过（五职业预设完整、PR-2 官方光效通道 {st.officialCount} 项零双显、总条目 {st.entryCount}）'

    check('Phase 3 ClassPack 职业套件与 PR-2 官方武器触发通道', t_phase3_classpack)

    # 9. Phase 4 Integrations: PatchAndGuard, ScalesBridge, ThirdPartySkins, TooltipDataExt, CooldownPresets
    def t_phase4_integrations():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI

        # 1) ThirdPartySkins: ONLY BugSack & DungeonsForever (+ ScalesBridge); NO ForeverFishing/OpenMap/Auctionator skins
        skins = DUI._Mock.Skins
        assert skins['BugSack'] is not None, 'BugSack 皮肤未注册'
        assert skins['DungeonsForever'] is not None, 'DungeonsForever 皮肤未注册'
        assert skins['Scales-kkowo'] is not None, 'Scales 皮肤未注册'
        assert skins['ForeverFishing-kkowo'] is None and skins['ForeverFishing'] is None, 'ForeverFishing 皮肤应已移除'
        assert skins['OpenMap-kkowo'] is None and skins['OpenMap'] is None, 'OpenMap 皮肤应已交由 Addon Skins 接管'
        assert skins['Auctionator'] is None, '决策已明确停用 Auctionator 皮肤，严禁注册'

        # 2) TooltipDataExt: all 4 tooltip kinds registered + MIT license preserved
        lic_file = ADDON_BASE / 'kkowoUI_Integrations' / 'Data' / 'TooltipExt' / 'PrettyTooltip_LICENSE.txt'
        assert lic_file.is_file() and 'FallenShard' in lic_file.read_text(encoding='utf-8'), '缺少 PrettyTooltip MIT 署名与 LICENSE'
        tt_mod = F.Modules.Get('tooltipDataExt')
        assert tt_mod is not None
        assert tt_mod.GetDB(tt_mod).disenchant is True
        assert tt_mod.GetDB(tt_mod).gatheringDrops is True
        assert tt_mod.GetDB(tt_mod).spellCoefficients is False

        # 3) PatchAndGuard: DaylightFishing me.Override("QoL", "fishClick", false) + OpenMap + Polestar nav patch + plugin_zhcn_patch check
        ok_pg = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local origLoaded = F.IsAddOnLoaded
            F.IsAddOnLoaded = function(n)
                if n == "DaylightFishing" or n == "OpenMap" or n == "Polestar" or n == "DaylightFieldKit" or n == "DaylightJunkDrop" then return true end
                return origLoaded(n)
            end
            local pg = F.Modules.Get("patchAndGuard")
            local on = pg:SyncFishingOverride()
            local ov = DUI._Mock.Overrides["QoL.fishClick"]
            local patches = F.CheckPatches()
            local ids = {}
            for _, p in ipairs(patches) do ids[p.id] = p.ok end
            -- 正向：设置 _G.OPENMAP_KKOWO_PERF_VER = 3 与 _G.Polestar._kkowoNavOpt = true 后均返回 true
            _G.OPENMAP_KKOWO_PERF_VER = 3
            _G.Polestar = { _kkowoNavOpt = true }
            local idsPos = {}
            for _, p in ipairs(F.CheckPatches()) do idsPos[p.id] = p.ok end
            _G.OPENMAP_KKOWO_PERF_VER = nil
            _G.Polestar = nil
            F.IsAddOnLoaded = origLoaded
            pg:SyncFishingOverride()
            return on == true and ov == false
                and ids["openmap_perf"] == false
                and idsPos["openmap_perf"] == true
                and ids["polestar_nav_opt"] == false
                and idsPos["polestar_nav_opt"] == true
                and ids["plugin_zhcn_fieldkit"] == false
                and ids["plugin_zhcn_junkdrop"] == false
        end)()''')
        assert ok_pg is True, 'PatchAndGuard DaylightFishing Override 或 OpenMap/Polestar/plugin_zhcn_patch 巡检异常'

        # 4) F.IsPluginActive (-kkowo 别名回退) + Polestar 登录静音 + 3 处插件单行让路校验
        ok_yields = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local DUI = _G.DaylightUI
            local origLoaded = F.IsAddOnLoaded
            local fakeLoaded = {}
            F.IsAddOnLoaded = function(n)
                if fakeLoaded[n] ~= nil then return fakeLoaded[n] end
                return origLoaded(n)
            end

            -- 0) -kkowo 别名回退探测
            fakeLoaded["DemoAddon-kkowo"] = true
            assert(F.IsPluginActive("DemoAddon") == true, "-kkowo 后缀别名回退失败")
            fakeLoaded["DemoAddon-kkowo"] = false
            fakeLoaded["DemoAddon"] = true
            assert(F.IsPluginActive("DemoAddon-kkowo") == true, "去 -kkowo 别名回退失败")
            fakeLoaded["DemoAddon"] = false

            -- 1) Login quiet banner filter covers Polestar / KkowoGuides / MeiGuides
            assert(F.ShouldSuppressLoginChatLine("Polestar v0.4.4.2 ready") == true, "登录静音未覆盖 Polestar")
            assert(F.ShouldSuppressLoginChatLine("KkowoGuides: preset applied") == true, "登录静音未覆盖 KkowoGuides")
            assert(F.ShouldSuppressLoginChatLine("MeiGuides loaded") == true, "登录静音未覆盖 MeiGuides")
            local ms = F.Modules.Get("macroAndSocial")
            assert(ms.PickBestVendorReward == nil, "MacroAndSocial.PickBestVendorReward 应已退役移除")

            -- 2) PolishAndAudio 让路 DaylightEssentials NameplateText
            local pa = F.Modules.Get("polishAndAudio")
            local mockFS = { height = nil }
            function mockFS:SetTextHeight(h) self.height = h end
            _G.COMBAT_TEXT_TO_ANIMATE = { mockFS }
            fakeLoaded["DaylightEssentials"] = true
            DUI._Mock.SetSetting("DaylightEssentials", "plateText.enabled", true)
            pa.OnCombatTextAddMessage("+100 经验", nil, 0.1, 0.1, 0.95, "normal")
            assert(mockFS.height == nil, "Essentials NameplateText 开启时 PolishAndAudio 必须让路")
            DUI._Mock.SetSetting("DaylightEssentials", "plateText.enabled", false)
            pa.OnCombatTextAddMessage("+100 经验", nil, 0.1, 0.1, 0.95, "normal")
            assert(mockFS.height == 15, "Essentials NameplateText 关闭时 PolishAndAudio 应正常分级")
            fakeLoaded["DaylightEssentials"] = false
            _G.COMBAT_TEXT_TO_ANIMATE = nil

            -- 3) ThirdPartySkins BugSack 让路 DaylightAddonSkins
            local bsFrame = CreateFrame("Frame", "BugSackFrame", UIParent)
            local kitHit = 0
            local mockKit = { Window = function() kitHit = kitHit + 1 end, Auto = function() end }
            local bsSkinFn = DUI._Mock.Skins["BugSack"].fn
            fakeLoaded["DaylightAddonSkins"] = true
            assert(bsSkinFn(mockKit) == false and kitHit == 0, "DaylightAddonSkins 开启时 BugSack 皮肤必须让路")
            fakeLoaded["DaylightAddonSkins"] = false
            assert(bsSkinFn(mockKit) == true and kitHit == 1, "DaylightAddonSkins 未加载时 BugSack 皮肤应正常生效")

            -- 4) TooltipDataExt 采集行让路 DaylightRecipes（分解行不受影响）
            local tt = F.Modules.Get("tooltipDataExt")
            local function mkLines()
                local r = { rows = {} }
                r.Section = function() end
                r.Row = function(a, b) r.rows[#r.rows + 1] = { a, b } end
                return r
            end
            fakeLoaded["DaylightRecipes"] = true
            local lRec = mkLines()
            tt.AppendWorldNodeLines(lRec, { name = "富瑟银矿" })
            assert(#lRec.rows == 0, "DaylightRecipes 加载时 TooltipDataExt 采集行必须让路")
            fakeLoaded["DaylightRecipes"] = false
            local lNoRec = mkLines()
            tt.AppendWorldNodeLines(lNoRec, { name = "富瑟银矿" })
            assert(#lNoRec.rows >= 2, "DaylightRecipes 未加载时 TooltipDataExt 采集行应正常输出")

            F.IsAddOnLoaded = origLoaded
            return true
        end)()''')
        assert ok_yields is True, 'F.IsPluginActive 或 4 处轻量让路校验失败'

        # 5) CooldownPresets (PR-3): 9 class presets registered via me.AddCooldownPreset
        cdp = F.Modules.Get('cdPresets')
        assert cdp is not None and cdp._active is True, 'cdPresets 模块未激活'
        assert cdp.GetRegisteredCount(cdp) == 9, f'应注册 9 个职业 CDM 预设，实际 {cdp.GetRegisteredCount(cdp)}'
        for cls in ('HUNTER', 'WARRIOR', 'ROGUE', 'MAGE', 'PRIEST', 'PALADIN', 'SHAMAN', 'WARLOCK', 'DRUID'):
            pk = f'kkowoUI:cdm_{cls.lower()}'
            pr = DUI._Mock.CooldownPresets[pk]
            assert pr is not None and pr['class'] == cls and pr.data.shape == 'bar' and pr.data.onReady == 'hide', f'缺少职业 CDM 预设: {cls}'
        return 'Integrations 全通过（Skins 仅留 DF+BugSack / TooltipDataExt 3 开关+MIT / DaylightFishing Override+补丁巡检 / PR-3 9 职业 CDM 预设）'

    check('Phase 4 Integrations 生态联动、TooltipDataExt 与 PR-3 CDM 预设', t_phase4_integrations)

    # 10. Phase 5 Slim CombatFX + PR-4 unlocked features: HealthTrail, CastFinishFX (+InterruptShake), CastManaPredict, LowHealthVignette, GlowStyles, ExecutePulse
    def t_phase5_combatfx():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI

        # 1) GlowStyles registered in DaylightUI API.GlowStyles()
        styles = list(DUI.API.GlowStyles().values())
        keys = [s.key for s in styles]
        assert 'kkowoUI:kkowo_breath' in keys, f'未注册 kkowoUI:kkowo_breath: {keys}'

        # 2) ExecutePulse MUST be OFF by default (Decision Supplement §2.7)
        ep = F.Modules.Get('fxExecutePulse')
        assert ep is not None and ep.IsEnabled(ep) is False and ep._active is False, 'ExecutePulse 必须默认关闭'

        # 3) CastFinishFX plays on player UNIT_SPELLCAST_SUCCEEDED & PR-4 CastInterrupted shake
        cfx = F.Modules.Get('fxCastFinish')
        assert cfx is not None and cfx._active is True
        mock.FireEvent('UNIT_SPELLCAST_SUCCEEDED', 'player', 'cast-1', 116)
        pfx = cfx.GetPlayerFX(cfx)
        assert pfx is not None and pfx.playCount >= 1, 'CastFinishFX 未响应玩家施法完成事件'
        DUI._Mock.FireCastInterrupted('player')
        assert pfx.interruptCount >= 1 and pfx.shakeFrame.IsShown(pfx.shakeFrame), 'PR-4 CastInterrupted 未触发打断抖动'

        # 4) CastManaPredict reacts to PR-4 castbar info.manaCost & clears on cast stop / interrupt
        cmp_mod = F.Modules.Get('fxCastManaPredict')
        assert cmp_mod is not None and cmp_mod._active is True
        DUI._Mock.FireCastBarPaint('player', lua.table_from({'unit': 'player', 'spellID': 116, 'manaCost': 450}))
        st_mp = cmp_mod.GetState(cmp_mod)
        assert st_mp.shown is True and st_mp.activeManaCost == 450, 'PR-4 法力消耗预测呼吸未点亮'
        DUI._Mock.FireCastInterrupted('player')
        st_mp2 = cmp_mod.GetState(cmp_mod)
        assert st_mp2.shown is False and st_mp2.activeManaCost is None, 'CastInterrupted 后法力预测未收起'

        # 5) LowHealthVignette activates below threshold and hides above
        ok_lh = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local lh = F.Modules.Get("fxLowHealthVignette")
            _G.UnitHealth = function() return 20 end
            _G.UnitHealthMax = function() return 100 end
            local fr = lh:EvaluateNow()
            local lowShown = fr and fr:IsShown()
            _G.UnitHealth = function() return 95 end
            lh:EvaluateNow()
            local highHidden = fr and not fr:IsShown()
            return lowShown == true and highHidden == true
        end)()''')
        assert ok_lh is True, 'LowHealthVignette 低血量显隐逻辑异常'

        # 6) HealthTrail layers attached on player/target/focus
        ht = F.Modules.Get('fxHealthTrail')
        assert ht is not None and ht.GetLayerForUnit(ht, 'player') is not None
        assert ht.GetLayerForUnit(ht, 'target') is not None
        return 'CombatFX 6 模块全绿（kkowo_breath / ExecutePulse 默认关 / CastFinishFX+打断抖动 / PR-4 法力预测呼吸 / LowHealthVignette / HealthTrail）'

    check('Phase 5 战斗动效套件与 PR-4 施法法力预测/打断抖动', t_phase5_combatfx)

    # 11. Full Ecosystem zhCN: Layer 1 (PluginZh.lua) + Layer 2 (Patches/plugin_zhcn_patch.py) + Lua 5.1 & Placeholder Parity
    def t_plugin_zhcn():
        F = lua.globals().kkowoUI
        DUI = lua.globals().DaylightUI
        fmt_re = re.compile(r'%(?:\.\d+)?[sdfYmdHM%]|\{[a-zA-Z0-9_]+\}')

        # 1) Layer 1: PluginZh.lua in zhCN vs enUS + placeholder parity
        st = F.LocaleFix.GetStats()
        assert st.pluginTotalEntries >= 650, f'PluginZh 词条数不足: {st.pluginTotalEntries}'
        assert st.pluginAppliedCount >= 600, f'PluginZh zhCN 未生效: {st.pluginAppliedCount}'
        assert DUI.L['Field Kit'] == '野外套件', f'Field Kit 译文异常: {DUI.L["Field Kit"]}'
        assert DUI.L['Junk Drop'] == '一键删垃圾', f'Junk Drop 译文异常: {DUI.L["Junk Drop"]}'
        assert DUI.L['Tank Threat Lead'] == '坦克仇恨领先', f'HALO 词条异常: {DUI.L["Tank Threat Lead"]}'
        assert DUI.L['Raidbuffs'] == '团队 Buff', f'Raidbuffs 译文异常: {DUI.L["Raidbuffs"]}'
        assert DUI.L['%s from %s'] == '%s（来自 %s）', f'占位符顺序异常: {DUI.L["%s from %s"]}'
        assert lua.globals().BINDING_NAME_DAYLIGHTJUNKDROP_DROP == '丢弃最便宜的垃圾物品', 'JunkDrop 按键绑定未汉化'

        for k, v in F.LocaleFix.pluginEntries.items():
            assert isinstance(v, str) and v != '', f'PluginZh 空译文: {k}'
            assert fmt_re.findall(k) == fmt_re.findall(v), f'PluginZh 占位符失配: {k!r} -> {v!r}'

        l_en, _, loader_en = create_env()
        l_en.globals().DaylightUI.LOCALE = 'enUS'
        loader_en('kkowoUI_Media')
        loader_en('kkowoUI')
        st_en = l_en.globals().kkowoUI.LocaleFix.GetStats()
        assert st_en.pluginAppliedCount == 0, 'enUS 下 PluginZh 不应写入任何词条'
        assert l_en.globals().BINDING_NAME_DAYLIGHTJUNKDROP_DROP is None, 'enUS 下不应覆写 JunkDrop 键位名'

        # 2) Layer 2: Patches/plugin_zhcn_patch.py placeholder parity, idempotency, Lua 5.1 syntax & runtime check
        patch_path = REPO / 'Patches' / 'plugin_zhcn_patch.py'
        spec = importlib.util.spec_from_file_location('plugin_zhcn_patch', str(patch_path))
        pmod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(pmod)
        assert len(pmod.FIELDKIT_ZH) >= 455, f'FieldKit 词条数不足: {len(pmod.FIELDKIT_ZH)}'
        assert len(pmod.HALO_ZH) >= 600, f'HALO 词条数不足: {len(pmod.HALO_ZH)}'
        for dname, dmap in (('FIELDKIT_ZH', pmod.FIELDKIT_ZH), ('HALO_ZH', pmod.HALO_ZH)):
            for k, v in dmap.items():
                assert isinstance(v, str) and v != '', f'{dname} 空译文: {k}'
                assert fmt_re.findall(k) == fmt_re.findall(v), f'{dname} 占位符失配: {k!r} -> {v!r}'

        fk_active = REPO / 'Upstream' / 'downloads' / 'DaylightFieldKit-1.1.19' / 'DaylightFieldKit'
        fk_src = fk_active if fk_active.is_dir() else (PLUGINS_DIR / 'DaylightFieldKit-0.5.124' / 'DaylightFieldKit')
        src_map = {
            'DaylightFieldKit': fk_src,
            'DaylightJunkDrop': PLUGINS_DIR / 'DaylightJunkDrop-v1.3.0-forever' / 'DaylightJunkDrop',
            'DaylightUI_HALO': PLUGINS_DIR / 'HALO-1.0.2' / 'DaylightUI_HALO',
        }
        patch_note = ''
        if all(p.is_dir() for p in src_map.values()):
            with tempfile.TemporaryDirectory() as tmp:
                tmp_addons = pathlib.Path(tmp) / 'AddOns'
                tmp_bak = pathlib.Path(tmp) / 'backups'
                for name, src in src_map.items():
                    shutil.copytree(src, tmp_addons / name)

                s1, m1 = pmod.run(addons_dir=str(tmp_addons), check_only=True, backup_root=str(tmp_bak))
                assert s1 == 'READY', f'首次 --check 应为 READY，实际 {s1}: {m1}'
                s2, m2 = pmod.run(addons_dir=str(tmp_addons), check_only=False, backup_root=str(tmp_bak))
                assert s2 == 'PATCHED', f'--apply 应为 PATCHED，实际 {s2}: {m2}'
                s3, m3 = pmod.run(addons_dir=str(tmp_addons), check_only=True, backup_root=str(tmp_bak))
                assert s3 == 'APPLIED', f'二次 --check 应为 APPLIED，实际 {s3}: {m3}'
                s4, m4 = pmod.run(addons_dir=str(tmp_addons), check_only=False, backup_root=str(tmp_bak))
                assert s4 == 'APPLIED', f'二次 --apply 幂等性失败，实际 {s4}: {m4}'

                # Lua 5.1 syntax verification on ALL 8 patched files (zhCN + glyph tofu fixes)
                l_chk, _, _ = create_env()
                compile_fn = l_chk.eval('function(src, name) local f, e = loadstring(src, name); return { f, e } end')
                patched_files = [
                    tmp_addons / 'DaylightFieldKit' / 'Locale.lua',
                    tmp_addons / 'DaylightFieldKit' / 'UtilityBar.lua',
                    tmp_addons / 'DaylightJunkDrop' / 'JunkDrop.lua',
                    tmp_addons / 'DaylightUI_HALO' / 'Core.lua',
                    tmp_addons / 'DaylightUI_HALO' / 'OptionBadges.lua',
                    tmp_addons / 'DaylightUI_HALO' / 'CooldownEditor.lua',
                    tmp_addons / 'DaylightUI_HALO' / 'Rolls.lua',
                    tmp_addons / 'DaylightUI_HALO' / 'MessagesRuntime.lua',
                ]
                compiled = {}
                for pf in patched_files:
                    src_txt = pf.read_text(encoding='utf-8-sig')
                    res = compile_fn(src_txt, f'@{pf.parent.name}/{pf.name}')
                    assert res[1] is not None, f'Lua 5.1 编译失败 {pf.name}: {res[2]}'
                    compiled[f'{pf.parent.name}/{pf.name}'] = res[1]

                # Verify glyph tofu fixes in FieldKit & HALO
                fk_util_src = (tmp_addons / 'DaylightFieldKit' / 'UtilityBar.lua').read_text(encoding='utf-8-sig')
                assert '✓' not in fk_util_src and 'ReadyCheck-Ready' in fk_util_src, 'FieldKit UtilityBar.lua 未替换易缺字 ✓'
                halo_cdm_src = (tmp_addons / 'DaylightUI_HALO' / 'CooldownEditor.lua').read_text(encoding='utf-8-sig')
                assert '−  ' not in halo_cdm_src, 'HALO CooldownEditor.lua 未替换易缺字 −'
                halo_rolls_src = (tmp_addons / 'DaylightUI_HALO' / 'Rolls.lua').read_text(encoding='utf-8-sig')
                assert '"−"' not in halo_rolls_src, 'HALO Rolls.lua 未替换易缺字 −'
                halo_msg_src = (tmp_addons / 'DaylightUI_HALO' / 'MessagesRuntime.lua').read_text(encoding='utf-8-sig')
                assert '" → "' not in halo_msg_src, 'HALO MessagesRuntime.lua 未替换易缺字 →'

                # Runtime test: FieldKit Locale.lua under zhCN
                fk_ns = l_chk.table()
                compiled['DaylightFieldKit/Locale.lua']('DaylightFieldKit', fk_ns)
                assert l_chk.globals().DAYLIGHT_FIELDKIT_KKOWO_ZHCN == 1, 'FieldKit 补丁签名未置位'
                assert fk_ns.L['Pet Food Bar'] == '宠物喂食条', f'FieldKit 译文错: {fk_ns.L["Pet Food Bar"]}'
                assert fk_ns.L['Warlock Utility Bar'] == '术士实用条'
                assert fk_ns.L['%s in bags: %d'] == '背包中的%s：%d'
                assert fk_ns.PageOrder['Pet Food Bar'] is not None, 'FieldKit PageOrder 未构建'

                # Runtime test: HALO Core.lua + P.HALOLabel BEFORE kkowoUI loads (empty DaylightUI.L)
                l_halo, _, _ = create_env()
                l_halo.execute('DaylightUI.RegisterPlugin = function(self, id, spec) return { id = id, off = false, section = id } end')
                halo_ns = l_halo.table()
                halo_compile = l_halo.eval('function(src, name) local f, e = loadstring(src, name); return { f, e } end')
                f_core = halo_compile((tmp_addons / 'DaylightUI_HALO' / 'Core.lua').read_text(encoding='utf-8-sig'), '@HALO/Core.lua')[1]
                f_core('DaylightUI_HALO', halo_ns)
                assert l_halo.globals().DAYLIGHT_HALO_KKOWO_ZHCN == 1, 'HALO 补丁签名未置位'
                assert halo_ns.L('Raidbuffs') == '团队 Buff', f'HALO P.L 加载期未生效: {halo_ns.L("Raidbuffs")}'
                assert halo_ns.Words('Tank Threat Lead', 'DE') == '坦克仇恨领先'
                badge_src = (tmp_addons / 'DaylightUI_HALO' / 'OptionBadges.lua').read_text(encoding='utf-8-sig')
                assert 'return P.L(label) .. badgeSuffix' in badge_src, 'HALO OptionBadges.lua P.HALOLabel 未补丁'

                # Runtime test: JunkDrop JunkDrop.lua under zhCN
                l_jd, _, _ = create_env()
                l_jd.execute('StaticPopupDialogs = StaticPopupDialogs or {}; YES = "是"; NO = "否"; strtrim = function(s) return (s:gsub("^%s+",""):gsub("%s+$","")) end')
                jd_compile = l_jd.eval('function(src, name) local f, e = loadstring(src, name); return { f, e } end')
                f_jd = jd_compile((tmp_addons / 'DaylightJunkDrop' / 'JunkDrop.lua').read_text(encoding='utf-8-sig'), '@JunkDrop/JunkDrop.lua')[1]
                f_jd('DaylightJunkDrop', l_jd.table())
                assert l_jd.globals().DAYLIGHT_JUNKDROP_KKOWO_ZHCN == 1, 'JunkDrop 补丁签名未置位'
                assert l_jd.globals().BINDING_NAME_DAYLIGHTJUNKDROP_DROP == '丢弃最便宜的垃圾物品'
                assert l_jd.globals().StaticPopupDialogs['DAYLIGHTJUNKDROP_CONFIRM'].text == '确认删除 %s？'

                patch_note = f'；层 2 补丁 3 目标幂等 + 8 文件 Lua 5.1 编译与字形修复全绿'

        # 3) PatchAndGuard signature check positive path
        ok_pg_pos = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local origLoaded = F.IsAddOnLoaded
            F.IsAddOnLoaded = function(n)
                if n == "DaylightFieldKit" or n == "DaylightJunkDrop" or n == "DaylightUI_HALO" then return true end
                return origLoaded(n)
            end
            _G.DAYLIGHT_FIELDKIT_KKOWO_ZHCN = 1
            _G.DAYLIGHT_JUNKDROP_KKOWO_ZHCN = 1
            _G.DAYLIGHT_HALO_KKOWO_ZHCN = 1
            local ids = {}
            for _, p in ipairs(F.CheckPatches()) do ids[p.id] = p.ok end
            _G.DAYLIGHT_FIELDKIT_KKOWO_ZHCN = nil
            _G.DAYLIGHT_JUNKDROP_KKOWO_ZHCN = nil
            _G.DAYLIGHT_HALO_KKOWO_ZHCN = nil
            F.IsAddOnLoaded = origLoaded
            return ids["plugin_zhcn_fieldkit"] == true
                and ids["plugin_zhcn_junkdrop"] == true
                and ids["plugin_zhcn_halo"] == true
        end)()''')
        assert ok_pg_pos is True, 'PatchAndGuard 正向签名巡检失败'
        return f'层 1 PluginZh {st.pluginTotalEntries} 条（zhCN 注入 {st.pluginAppliedCount} / enUS 0）+ 占位符全匹配{patch_note}'

    check('全生态简体中文双层方案（PluginZh + plugin_zhcn_patch）', t_plugin_zhcn)

    def t_high_contrast_themes():
        lua, mock, _ = boot_all()

        # 1) All 8 themes registered via official me.AddTheme, and options page exists
        res = lua.eval(r'''(function()
            local F = _G.kkowoUI
            local themes = DaylightUI._Mock.Themes
            local order = DaylightUI._Mock.ThemeOrder
            local hasThemesPage = false
            local modSpec = DaylightUI._Mock.Modules["kkowoUI"]
            if modSpec and modSpec.options and modSpec.options.pages then
                for _, pg in ipairs(modSpec.options.pages) do
                    if pg.id == "themes" then hasThemesPage = true end
                end
            end
            return #order, hasThemesPage, themes["kkowoUI:obsidian"] ~= nil, themes["kkowoUI:beacon"] ~= nil
        end)()''')
        assert res[0] == 8, f'预期注册 8 套主题，实际 {res[0]}'
        assert res[1] is True, '缺少 /dui > 插件 > kkowoUI > 配色与对比度 页面'
        assert res[2] is True and res[3] is True, '缺少核心主题 obsidian/beacon'

        # 2) Verify WCAG 2.1 contrast ratios on all 8 themes' actual registered palette tables
        def rel_lum(c):
            def lin(x):
                return x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4
            return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3])

        def contrast(c1, c2):
            l1, l2 = rel_lum(c1), rel_lum(c2)
            hi, lo = max(l1, l2), min(l1, l2)
            return (hi + 0.05) / (lo + 0.05)

        themes_tbl = lua.globals().DaylightUI._Mock.Themes
        order_tbl = lua.globals().DaylightUI._Mock.ThemeOrder
        min_text_cr, min_label_cr, min_off_cr = 999.0, 999.0, 999.0
        for idx in range(1, len(order_tbl) + 1):
            tk = order_tbl[idx]
            pal = themes_tbl[tk].settings.palette
            assert pal is not None, f'主题 {tk} 缺少 palette'
            card = pal['options.card']
            ctrl = pal['options.control']
            t_cr = contrast(pal['ink.text'], card)
            l_cr = contrast(pal['ink.label'], card)
            o_cr = contrast(pal['ink.off'], ctrl)
            assert t_cr >= 13.0, f'{tk} text/card 对比度不足: {t_cr:.2f}'
            assert l_cr >= 9.0, f'{tk} label/card 对比度不足: {l_cr:.2f}'
            assert o_cr >= 5.5, f'{tk} off/control 对比度不足: {o_cr:.2f}'
            min_text_cr = min(min_text_cr, t_cr)
            min_label_cr = min(min_label_cr, l_cr)
            min_off_cr = min(min_off_cr, o_cr)

        # 3) Apply via /kk theme (English + Chinese alias), verify palette/softness/brightness & restore
        ok_apply = lua.eval(r'''(function()
            SlashCmdList["KKOWOUI"]("theme 视界蓝琥")
            local p = DaylightUI:Get("general", "palette")
            local soft = DaylightUI:Get("general", "softness")
            local bright = DaylightUI:Get("general", "brightness")
            local outl = DaylightUI:Get("general", "textOutline")
            local active1 = _G.kkowoUI.HighContrastThemes:GetDB().activeTheme

            SlashCmdList["KKOWOUI"]("theme daylight")
            local p2 = DaylightUI:Get("general", "palette")
            local soft2 = DaylightUI:Get("general", "softness")
            local bright2 = DaylightUI:Get("general", "brightness")
            local active2 = _G.kkowoUI.HighContrastThemes:GetDB().activeTheme
            return type(p) == "table" and p["ink.text"] ~= nil and soft == 0 and bright == 1
                and outl == "THICKOUTLINE" and active1 == "beacon"
                and type(p2) == "table" and next(p2) == nil and soft2 == 0.15 and bright2 == 0.95
                and active2 == "daylight"
        end)()''')
        assert ok_apply is True, '/kk theme 切换与恢复 daylight 校验失败'

        # 4) Combat-lockdown deferral + Combat contrast boost & restore snapshot
        ok_boost = lua.eval(r'''(function()
            local hc = _G.kkowoUI.HighContrastThemes
            DaylightUI:Set("UnitFrames", "colors.health", "classGradient")
            DaylightUI:Set("UnitFrames", "colors.backMode", "dim")
            DaylightUI:Set("UnitFrames", "colors.backBrightness", 0.4)
            DaylightUI:Set("Nameplates", "backAlpha", 0.8)
            DaylightUI:Set("Chat", "outline", false)

            hc:ApplyCombatContrast("blackback", true)
            local boosted = DaylightUI:Get("UnitFrames", "colors.backMode") == "custom"
                and DaylightUI:Get("UnitFrames", "colors.backBrightness") == 0.12
                and DaylightUI:Get("Nameplates", "backAlpha") == 0.96
                and DaylightUI:Get("Chat", "outline") == true
                and DaylightUI:Get("general", "softness") == 0

            hc:RestoreCombatContrast(true)
            local restored = DaylightUI:Get("UnitFrames", "colors.backMode") == "dim"
                and DaylightUI:Get("UnitFrames", "colors.backBrightness") == 0.4
                and DaylightUI:Get("Nameplates", "backAlpha") == 0.8
                and DaylightUI:Get("Chat", "outline") == false
                and hc:GetDB().combatBackup == nil
            return boosted and restored
        end)()''')
        assert ok_boost is True, '血条/姓名板/聊天对比度强化与快照还原失败'

        # 5) Combat queueing check
        mock.SetInCombat(True)
        lua.eval('SlashCmdList["KKOWOUI"]("theme obsidian")')
        assert lua.eval('_G.kkowoUI.HighContrastThemes:GetDB().activeTheme') == 'daylight', '战斗中不应立即改写主题'
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        assert lua.eval('_G.kkowoUI.HighContrastThemes:GetDB().activeTheme') == 'obsidian', '脱战后未自动执行排队主题'

        return f'8 套主题注册 + WCAG 校验全绿（正文最低 {min_text_cr:.1f}:1 / 标签 {min_label_cr:.1f}:1 / 次要 {min_off_cr:.1f}:1）+ 强化/还原 + 战斗排队'

    check('高对比度 8 套原创配色主题与血条对比度强化', t_high_contrast_themes)

    print(f'\n汇总：{len(passes)} 通过，{len(failures)} 失败')
    return 0 if not failures else 1


if __name__ == '__main__':
    sys.exit(run_all())
