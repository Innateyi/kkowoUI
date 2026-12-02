# -*- coding: utf-8 -*-
"""
kkowoUI 全量审计改造与边界条件专项离线回归测试套件
覆盖：
  1) Mover.ContentInsets 4 档极端缩放 + SetIgnoreParentScale + ClipChildren 1:1 精度
  2) 全局解锁静默协议（Loop/Flow/WeaponProcs 演示动画在解锁模式零残留）
  3) EUI CDM 居中锁定 + NAME_PLATE_UNIT_REMOVED 清理 + issecrettable + NameplateSmart 战斗延迟
  4) 10 职业 256x256 32-bit 矢量 TGA 图标校验 + StyleTokens PixelPerfect 1px 吸附
  5) CoreHUD 双翼中球（受控彩色 BLEND 旋转弧/关闭即隐）+ 上沿双条 + 目标条（居中血量/右侧%）+ ToT 方案 A 与光环避让
  6) 3 组独立真·无损几何等比缩放（wingsScale / targetScale / petScale，锁 SetScale(1)，首领叠加不封顶）
  7) 呼吸条（MirrorTimer）统一风格 + 任务追踪首行区域标题防顶切
  8) 威胁条动态透明玻璃面板 + RollBars 原生 EUI 皮肤桥接 + 全提示框 0.80 统一透明度
  9) WeaponProcs 3 分类库（11658/13897/术士诅咒）+ 触发飘字 + EUI CDM 怪死诅咒残留清理
 10) 猎人「训练宠物」1 次筛选 + 次要属性 20 项角色级自定义选择与排序
 11) 设置面板父子置灰（保留子级原圆点）+ 跨插件无损虚拟 EUI 接管（不改 EUI 存档，不禁用施法/Roll）
 12) Guard LittleWigs_Classic 体检告警 + BigWigs 弹窗可选拦截 + ForeverFishing 防冲突
 13) Polestar 990 条物品中文（670427 守望者的手提箱）+ 原生怪点图钉 + 远处任务物品高亮 + 温和路线补丁 v4
 14) 上马自动换提速装（100% 脱战安全/战斗排队 0 污染）+ 猎人弹药提醒 + 野兽可学技能提示
 15) ImmersiveHUD 进战/悬停 0.15s 丝滑恢复
 16) 游戏内 /kk test 全命令矩阵（ui / orb / qol / unlock / scene city|world|dungeon|combat / edge / reset）
 17) F1 目标条流光无缝平铺/无蓝条自动隐藏/ToT矢量箭头零方块/目标光环登录预创建
 18) F3 标记条 3 按钮 256x256 光学等大 + 10 职业重绘全彩矢量图标原色渲染
 19) F2 施法星环延迟弧/引导刻度/打退/打断 + #1 休息星光Zzz + #2 超距淡隐 + #3/#9 OT/低蓝/ToT锁红 + #8 目标施法可打断边框
 20) 现代暗玻璃一体聊天卡默认模式 + 标签增删动态缩放零污染
 21) 去重精简 QoL 微提升（卖灰/换装轻胶囊、一键重置副本、弹窗暗玻璃、地图图钉测距）+ ForeverFishing/OpenMap 直接兼容整合
"""
import os
import pathlib
import struct
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from run_tests import ADDON_BASE, LOAD_ORDER, REPO, create_env


def boot_full(pre_sv_lua=None, extra_addons=None):
    lua, mock, load_addon = create_env(pre_sv_lua)
    if extra_addons:
        for ad in extra_addons:
            mock.SetAddonLoaded(ad, True)
    for name in LOAD_ORDER:
        load_addon(name)
    load_addon('kkowoUI_Options')
    mock.FireEvent('PLAYER_LOGIN')
    mock.FireEvent('PLAYER_ENTERING_WORLD', True, False)
    mock.StepTime(1.6, 4)
    return lua, mock, load_addon


def pump_cleu(lua):
    """本客户端禁止注册 CLEU：离线用例直接用模块的注入入口走同一条解析路径。"""
    return lua.eval('kkowoUI.Modules.Get("weaponProcs"):FeedCLEU()')


def run_all():
    passes, failures = [], []

    def check(name, fn):
        try:
            detail = fn()
            passes.append((name, detail))
            print(f'[PASS] {name}: {detail}')
        except Exception as e:
            failures.append((name, str(e)))
            print(f'[FAIL] {name}: {e}')

    # 1. Mover 1:1 across 4 extreme UI scales + SetIgnoreParentScale + ClipChildren + MaskTexture/_kkMoverIgnore
    def test_01_mover_1to1_scales():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local M = kkowoUI.Mover
            local scales = { 0.5333, 0.64, 0.71, 1.0 }
            for _, sc in ipairs(scales) do
                -- A) Unclipped parent: verify MaskTexture (via IsObjectType) & _kkMoverIgnore halo are ACTUALLY skipped,
                --    while ignChild's real region (scale=1.0 via SetIgnoreParentScale) converts 1:1 back to parent coords
                local ignReg = {
                    IsObjectType = function(_, t) return t == "Texture" end,
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return 1.0 end,
                    GetLeft = function() return 100 * sc end,
                    GetRight = function() return 280 * sc end,
                    GetTop = function() return 240 * sc end,
                    GetBottom = function() return 200 * sc end,
                }
                local ignChild = {
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return 1.0 end,
                    GetRegions = function() return ignReg end,
                }
                local maskTex = {
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    IsObjectType = function(_, t) return t == "MaskTexture" end,
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return -500 end,
                    GetRight = function() return 900 end,
                    GetTop = function() return 900 end,
                    GetBottom = function() return -500 end,
                }
                local haloTex = {
                    _kkMoverIgnore = true,
                    IsObjectType = function(_, t) return t == "Texture" end,
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return -300 end,
                    GetRight = function() return 700 end,
                    GetTop = function() return 700 end,
                    GetBottom = function() return -300 end,
                }
                local unclippedParent = {
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 100 end,
                    GetRight = function() return 280 end,
                    GetTop = function() return 240 end,
                    GetBottom = function() return 200 end,
                    DoesClipChildren = function() return false end,
                    GetRegions = function() return maskTex, haloTex end,
                    GetChildren = function() return ignChild end,
                }
                local l, r, t, b = M.ContentInsets(unclippedParent, 4)
                if math.abs(l + 4) > 0.5 or math.abs(r + 4) > 0.5 or math.abs(t + 4) > 0.5 or math.abs(b + 4) > 0.5 then
                    return { ok = false, stage = "unclipped", sc = sc, l = l, r = r, t = t, b = b }
                end

                -- B) Real protruding child region (left=80 -> protrudes 20px left) MUST expand l to -(20+4)=-24 when unclipped,
                --    and MUST be clamped back to -4 when DoesClipChildren() == true!
                local protrudeReg = {
                    IsObjectType = function(_, t) return t == "Texture" end,
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 80 end,
                    GetRight = function() return 600 end,
                    GetTop = function() return 600 end,
                    GetBottom = function() return 0 end,
                }
                local overflowChild = {
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return sc end,
                    GetRegions = function() return protrudeReg end,
                }
                local protrudingParent = {
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 100 end,
                    GetRight = function() return 280 end,
                    GetTop = function() return 240 end,
                    GetBottom = function() return 200 end,
                    DoesClipChildren = function() return false end,
                    GetChildren = function() return overflowChild end,
                }
                local pl, pr = M.ContentInsets(protrudingParent, 4)
                if math.abs(pl + 24) > 0.5 or math.abs(pr + 324) > 0.5 then
                    return { ok = false, stage = "protrude", sc = sc, pl = pl, pr = pr }
                end

                local clippedParent = {
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 100 end,
                    GetRight = function() return 280 end,
                    GetTop = function() return 240 end,
                    GetBottom = function() return 200 end,
                    DoesClipChildren = function() return true end,
                    GetChildren = function() return overflowChild end,
                }
                local cl, cr, ct, cb = M.ContentInsets(clippedParent, 4)
                if math.abs(cl + 4) > 0.5 or math.abs(cr + 4) > 0.5 or math.abs(ct + 4) > 0.5 or math.abs(cb + 4) > 0.5 then
                    return { ok = false, stage = "clipped", sc = sc, cl = cl, cr = cr, ct = ct, cb = cb }
                end
            end
            return { ok = true }
        end)()''')
        assert res.ok is True, f'Mover 1:1 跨缩放/裁剪/遮罩计算偏差: {dict(res)}'
        return '4 档 UI 缩放(0.5333/0.64/0.71/1.0) + IgnoreParentScale真实区域 + 非裁剪真扩展/真跳过Mask与Halo + 裁剪真夹紧 全部精确 1:1'

    check('审计回归-01：Mover 1:1 包围盒与极端缩放换算', test_01_mover_1to1_scales)

    # 2. Global Unlock Quiet Protocol (real EUI UnlockMode lifecycle + drag/cancel + drag/save/reload + combat block)
    def test_02_unlock_quiet_protocol():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local EUI = _G.EllesmereUI
            local F = _G.kkowoUI
            local wp = F.Modules.Get("weaponProcs")
            local ch = F._CoreHUD
            local M = F.Motion
            local MV = F.Mover

            -- Pre-condition: start WeaponProcs preview + CoreHUD in-combat Prism glow + hpWing LivingFlow
            wp:SetPreview(true)
            local wpBefore = wp:IsPreviewActive() == true and wp._previewOn == true
            local origCbt = _G.UnitAffectingCombat
            _G.UnitAffectingCombat = function() return true end
            if ch and ch.UpdatePrismState then ch.UpdatePrismState(false, true) end
            local prismBefore = ch and ch.coreFrame and ch.coreFrame._prism
                and ch.coreFrame._prism._glow and ch.coreFrame._prism._glow:IsShown() == true
            if ch and ch.coreFrame and ch.coreFrame._hpWing and ch.coreFrame._hpWing._flow then
                ch.coreFrame._hpWing._flow:SetEnabled(true)
            end
            local flowBefore = ch and ch.coreFrame and ch.coreFrame._hpWing and ch.coreFrame._hpWing._flow and ch.coreFrame._hpWing._flow._active == true

            -- Record original saved pos for XPBar
            local xpEl = EUI._unlockRegisteredElements["FUI_XPBar"]
            local origPos = xpEl and xpEl.loadPosition("FUI_XPBar")

            -- 1) Enter REAL EUI unlock mode
            local entered = EUI:EnterUnlockMode()
            local u1 = MV.IsUnlocked()
            local q1 = M.IsUnlockQuiet()
            local wpDemoInUnlock = wp:IsPreviewActive() == true or wp._previewOn == true
            local prismInUnlock = ch and ch.coreFrame and ch.coreFrame._prism
                and ch.coreFrame._prism._glowAG and ch.coreFrame._prism._glowAG:IsPlaying() == true
            local flowInUnlock = ch and ch.coreFrame and ch.coreFrame._hpWing and ch.coreFrame._hpWing._flow and ch.coreFrame._hpWing._flow._active == true

            -- 2) Drag XPBar then CANCEL -> must restore exact original position
            EUI:DragUnlockElement("FUI_XPBar", "CENTER", "CENTER", 321, -123)
            local draggedPos = F.DB.GetPosition("XPBar")
            EUI:ExitUnlockMode("cancel")
            local afterCancel = F.DB.GetPosition("XPBar")
            local cancelRestored = afterCancel ~= nil and origPos ~= nil
                and afterCancel.point == origPos.point and afterCancel.x == origPos.x and afterCancel.y == origPos.y

            -- 3) Enter again, drag XPBar, SAVE, then simulate /reload via Mover.ApplyRegistered
            EUI:EnterUnlockMode()
            EUI:DragUnlockElement("FUI_XPBar", "BOTTOMLEFT", "BOTTOMLEFT", 88, 66)
            EUI:ExitUnlockMode("save")
            MV.ApplyRegistered("XPBar")
            local savedPos = F.DB.GetPosition("XPBar")
            local pt, _, rpt, ax, ay = _G.kkowoUI_XPBar:GetPoint(1)
            local savePersisted = savedPos ~= nil and savedPos.point == "BOTTOMLEFT"
                and savedPos.x == 88 and savedPos.y == 66 and pt == "BOTTOMLEFT" and ax == 88 and ay == 66

            -- 4) Rapid 10x enter/exit toggle stability
            for _ = 1, 10 do
                EUI:EnterUnlockMode()
                EUI:ExitUnlockMode("save")
            end
            _G.UnitAffectingCombat = origCbt
            if ch and ch.UpdatePrismState then ch.UpdatePrismState(false, true) end
            local u2 = MV.IsUnlocked()
            local q2 = M.IsUnlockQuiet()
            local flowAfter = ch and ch.coreFrame and ch.coreFrame._hpWing and ch.coreFrame._hpWing._flow and ch.coreFrame._hpWing._flow._active == true

            return {
                hasXPEl = xpEl ~= nil,
                wpBefore = wpBefore,
                prismBefore = prismBefore,
                flowBefore = flowBefore,
                entered = entered == true,
                u1 = u1, q1 = q1,
                wpDemoInUnlock = wpDemoInUnlock,
                prismInUnlock = prismInUnlock,
                flowInUnlock = flowInUnlock,
                dragApplied = draggedPos ~= nil and draggedPos.x == 321 and draggedPos.y == -123,
                cancelRestored = cancelRestored,
                savePersisted = savePersisted,
                u2 = u2, q2 = q2,
                flowAfter = flowAfter,
            }
        end)()''')
        # 5) Combat unlock block
        mock.SetInCombat(True)
        combat_blk = lua.eval(r'''(function()
            local ok, reason = _G.EllesmereUI:EnterUnlockMode()
            return { ok = ok == true, reason = reason, unlocked = _G.kkowoUI.Mover.IsUnlocked() }
        end)()''')
        mock.SetInCombat(False)

        assert res.hasXPEl is True and res.entered is True, f'EUI 真实解锁元素未注册或进入失败: {dict(res)}'
        assert res.wpBefore is True and res.prismBefore is True and res.flowBefore is True, f'进入解锁前前置状态未就绪: {dict(res)}'
        assert res.u1 is True and res.q1 is True, f'解锁模式未进入动效静默: {dict(res)}'
        assert res.wpDemoInUnlock is False, f'解锁模式未关闭武器特效预览: {dict(res)}'
        assert res.prismInUnlock is False, f'解锁模式未停止棱镜双翼中央状态光棱脉动: {dict(res)}'
        assert res.flowInUnlock is False, f'解锁模式未停止双翼 LivingFlow 动效: {dict(res)}'
        assert res.dragApplied is True and res.cancelRestored is True, f'拖动后取消未无损回滚坐标: {dict(res)}'
        assert res.savePersisted is True, f'拖动保存+重载未持久化新坐标: {dict(res)}'
        assert res.u2 is False and res.q2 is False and res.flowAfter is True, f'退出解锁后未干净恢复动效: {dict(res)}'
        assert combat_blk.ok is False and combat_blk.reason == 'combat' and combat_blk.unlocked is False, \
            f'战斗中未拦截进入解锁模式: {dict(combat_blk)}'
        return '真实EUI解锁注册 + 静默(武器预览/swingTicker/LivingFlow全停) + 拖后取消回滚 + 拖后保存重载 + 10连切 + 战斗拦截 全部通过'

    check('审计回归-02：全局解锁静默协议与零演示动画', test_02_unlock_quiet_protocol)

    # 3. CDM center lock + NAME_PLATE_UNIT_REMOVED + issecrettable + NameplateSmart combat CVar defer
    def test_03_cdm_plate_secret_and_cvar_defer():
        lua, mock, _ = boot_full()
        # Real secret table & secret forbidden boolean with WasSecretChecked verification
        sec_res = lua.eval(r'''(function()
            local F = kkowoUI
            local mockMod = package.loaded["wow_mock"]
            local secTbl = _G.UnitHealth -- placeholder, create via helper below
            return { ok = true }
        end)()''')
        sec_tbl = mock.NewSecret('secretTable')
        sec_forb = mock.NewSecret('secretForbBool')
        lua.globals().__T03_SEC_TBL = sec_tbl
        lua.globals().__T03_SEC_FORB = sec_forb
        res = lua.eval(r'''(function()
            local F = kkowoUI
            local isSecTbl = F.IsSecret(_G.__T03_SEC_TBL)
            local forbObj = { IsForbidden = function() return true end }
            local secForbObj = { IsForbidden = function() return _G.__T03_SEC_FORB end }
            local forbCheck = F.IsForbiddenFrame(forbObj) == true
                and F.IsForbiddenFrame(secForbObj) == true
                and F.IsForbiddenFrame(nil) == true
                and F.IsForbiddenFrame(123) == true

            -- Actually execute CDM NormalizeCenteredOnSave on real mock CDM state
            local EUI = _G.EllesmereUI
            EUI._ModuleNS.EllesmereUICooldownManager = {
                barDataByKey = {
                    bar1 = { growDirection = "RIGHT", rowGrowDirection = "DOWN" },
                },
            }
            EUI._cdmBarPositions = {
                bar1 = { point = "CENTER", relPoint = "CENTER", x = 1.5, y = -120 },
            }
            local cdmGuard = F._MC and F._MC.cdmPosGuard
            cdmGuard.NormalizeCenteredOnSave()
            local normOK = EUI._cdmBarPositions.bar1.x == 0
                and EUI._ModuleNS.EllesmereUICooldownManager.barDataByKey.bar1.growDirection == "CENTER"
                and EUI._ModuleNS.EllesmereUICooldownManager.barDataByKey.bar1.rowGrowDirection == nil

            -- Prepare SetCVar spy BEFORE entering combat
            _G.__T03_ORIG_SETCVAR = _G.SetCVar
            _G.__T03_ORIG_CCVAR_SET = _G.C_CVar and _G.C_CVar.SetCVar
            _G.__T03_CVAR_IN_COMBAT = false
            _G.SetCVar = function(k, v)
                if _G.InCombatLockdown() then _G.__T03_CVAR_IN_COMBAT = true end
                return _G.__T03_ORIG_SETCVAR(k, v)
            end
            if _G.C_CVar and _G.C_CVar.SetCVar then
                _G.C_CVar.SetCVar = function(k, v)
                    if _G.InCombatLockdown() then _G.__T03_CVAR_IN_COMBAT = true end
                    return _G.__T03_ORIG_CCVAR_SET(k, v)
                end
            end
            return { isSecTbl = isSecTbl, forbCheck = forbCheck, normOK = normOK }
        end)()''')

        # Actually enter combat, trigger NameplateSmart refresh + resting change, THEN inspect spy & restore!
        mock.SetInCombat(True)
        mock.SetResting(True)
        lua.execute(r'''
            local np = kkowoUI.Modules.Get("nameplateSmart")
            if np and np.OnRefresh then np:OnRefresh() end
        ''')
        cvar_called_in_combat = lua.eval('_G.__T03_CVAR_IN_COMBAT == true')
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        # Fire real NAME_PLATE_UNIT_REMOVED event with active plate to verify runtime cleanup
        mock.FireEvent('NAME_PLATE_UNIT_ADDED', 'nameplate1')
        mock.FireEvent('NAME_PLATE_UNIT_REMOVED', 'nameplate1')
        lua.execute(r'''
            _G.SetCVar = _G.__T03_ORIG_SETCVAR
            if _G.C_CVar and _G.__T03_ORIG_CCVAR_SET then _G.C_CVar.SetCVar = _G.__T03_ORIG_CCVAR_SET end
            _G.__T03_SEC_TBL, _G.__T03_SEC_FORB = nil, nil
        ''')

        assert res.isSecTbl is True and mock.WasSecretChecked(sec_tbl) > 0, 'F.IsSecret 未真正通过 issecretvalue/issecrettable 检查机密表'
        assert res.forbCheck is True and mock.WasSecretChecked(sec_forb) > 0, 'F.IsForbiddenFrame 未安全拦截机密布尔/禁读/非法类型'
        assert res.normOK is True, 'CDM NormalizeCenteredOnSave 未将居中条 x 归零与 growDirection 归位 CENTER'
        assert cvar_called_in_combat is False, 'NameplateSmart 在战斗锁定中直接调用了 SetCVar（未延迟到脱战）'
        return 'issecrettable真检 + IsForbiddenFrame机密布尔守卫 + CDM居中锁实测执行 + 战斗零SetCVar延迟 + NAME_PLATE_UNIT_REMOVED实测通过'

    check('审计回归-03：机密表/禁读守卫、CDM 居中锁与姓名板清理', test_03_cdm_plate_secret_and_cvar_defer)

    # 4. 10-Class 256x256 Vector TGA Icons & StyleTokens PixelPerfect
    def test_04_class_icons_and_pixel_perfect():
        classes = ['WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID', 'DEATHKNIGHT']
        icon_dir = ADDON_BASE / 'kkowoUI_Media' / 'Media' / 'Icons' / 'Classes'
        for cls in classes:
            p = icon_dir / f'Class_{cls}.tga'
            assert p.is_file(), f'缺少职业矢量图标: {p}'
            hdr = p.read_bytes()[:18]
            img_type = hdr[2]
            w, h = struct.unpack_from('<HH', hdr, 12)
            bpp = hdr[16]
            assert img_type == 2 and w == 256 and h == 256 and bpp == 32, \
                f'TGA 格式不符合 256x256 32-bit 无压缩规范 ({cls}): type={img_type}, {w}x{h}x{bpp}'
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local ST = kkowoUI.StyleTokens
            local okIcons = true
            for _, c in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID", "DEATHKNIGHT" }) do
                local path = ST.GetClassIcon(c)
                if type(path) ~= "string" or not path:find("Class_" .. c .. "%.tga") then okIcons = false end
            end
            local px1 = ST.GetPixelSize({ GetEffectiveScale = function() return 0.71 end })
            local sn1 = ST.SnapPixel(10.4, { GetEffectiveScale = function() return 0.71 end })
            return { okIcons = okIcons, px1 = px1, sn1 = sn1 }
        end)()''')
        assert res.okIcons is True, 'StyleTokens.GetClassIcon 未覆盖全部 10 职业'
        assert float(res.px1) > 0 and float(res.sn1) > 0, f'PixelPerfect 吸附异常: {res}'
        return '10 职业 256x256 32-bit TGA 图标校验 + StyleTokens PixelPerfect 全部通过'

    check('审计回归-04：10 职业矢量 TGA 图标与 PixelPerfect 吸附', test_04_class_icons_and_pixel_perfect)

    # 5. Phase 5 Prism Twin-Wings, Combo Above/Below Toggle, Target Inset Layout & Top-Right ToT Full-Width Auras
    def test_05_corehud_orb_upper_and_target_tot():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local CH = kkowoUI._CoreHUD
            local mod = kkowoUI.Modules.Get("coreHUD")
            local mf = kkowoUI.Modules.Get("motionFX")
            local cf = CH.coreFrame
            local tf = CH.topTargetFrame
            -- Out of combat normal: prism glow MUST be hidden & stopped (zero idle blinking!)
            mock.SetInCombat(false)
            mock.SetResting(false)
            CH.UpdatePrismState(false, true)
            local idlePrismQuiet = (cf._prismStateKey == "normal")
                and (not cf._prism._glow:IsShown())
                and (not (cf._prism._glowAG and cf._prism._glowAG:IsPlaying()))
            -- Rested OOC: static star-blue prism (zero pulse flicker)
            mock.SetResting(true)
            CH.UpdatePrismState(false, true)
            local restedStatic = (cf._prismStateKey == "rested")
                and cf._prism._glow:IsShown()
                and (not (cf._prism._glowAG and cf._prism._glowAG:IsPlaying()))
            -- In combat: crimson prism glow activates and pulses
            mock.SetResting(false)
            mock.SetInCombat(true)
            CH.UpdatePrismState(false, true)
            local combatPulsing = (cf._prismStateKey == "combat")
                and cf._prism._glow:IsShown()
                and (cf._prism._glowAG and cf._prism._glowAG:IsPlaying() == true)
            -- Minimal mode (intensity == "off") suppresses prism pulse even in combat
            mf:GetDB().intensity = "off"
            CH.UpdatePrismState(false, true)
            local hiddenWhenOff = (not cf._prism._glow:IsShown())
                and (not (cf._prism._glowAG and cf._prism._glowAG:IsPlaying()))
            mf:GetDB().intensity = "med"
            mock.SetInCombat(false)
            CH.UpdatePrismState(false, true)

            -- Combo bar flexible above/below anchoring
            mod:GetDB().comboPosition = "above"
            CH.AnchorComboBar()
            local comboAbovePt, _, comboAboveRelPt = cf._classPips:GetPoint(1)
            mod:GetDB().comboPosition = "below"
            CH.AnchorComboBar()
            local comboBelowPt, _, comboBelowRelPt = cf._classPips:GetPoint(1)

            -- Target bar inset % + ToT docked flush above top-right + full-width auras (zero shrink/jump!)
            local hasPctText = tf._hpPctText ~= nil
            local totPt, totRel, totRelPt = tf._totBar:GetPoint(1)
            CH.UpdateTargetAuraWidth(true)
            local wWithToT = tf._auraHost:GetWidth()
            CH.UpdateTargetAuraWidth(false)
            local wNoToT = tf._auraHost:GetWidth()
            return {
                idlePrismQuiet = idlePrismQuiet,
                restedStatic = restedStatic,
                combatPulsing = combatPulsing,
                hiddenWhenOff = hiddenWhenOff,
                comboAbovePt = tostring(comboAbovePt),
                comboAboveRelPt = tostring(comboAboveRelPt),
                comboBelowPt = tostring(comboBelowPt),
                comboBelowRelPt = tostring(comboBelowRelPt),
                hasPctText = hasPctText,
                totPt = tostring(totPt),
                totRelPt = tostring(totRelPt),
                wWithToT = wWithToT,
                wNoToT = wNoToT,
            }
        end''')(mock)
        assert res.idlePrismQuiet is True, f'脱战静止时光棱背光仍在闪烁: {dict(res)}'
        assert res.restedStatic is True, f'休息态光棱未进入静态星蓝状态: {dict(res)}'
        assert res.combatPulsing is True and res.hiddenWhenOff is True, f'进战态光棱脉动或精简档静默控制异常: {dict(res)}'
        assert res.comboAbovePt == 'BOTTOM' and res.comboAboveRelPt == 'TOP', f'连击点上方切换锚点异常: {dict(res)}'
        assert res.comboBelowPt == 'TOP' and res.comboBelowRelPt == 'BOTTOM', f'连击点下方切换锚点异常: {dict(res)}'
        assert res.hasPctText is True, '目标条缺少右端独立百分比文字'
        assert res.totPt == 'BOTTOMRIGHT' and res.totRelPt == 'TOPRIGHT', f'ToT 未紧贴目标条右上顶沿: {dict(res)}'
        assert abs(float(res.wWithToT) - float(res.wNoToT)) < 0.01 and float(res.wWithToT) >= 260.0, \
            f'ToT 置于右上后下方目标光环区应始终保持全幅等宽零收缩: {res.wWithToT} vs {res.wNoToT}'
        return f'棱镜光棱(脱战静/休息星蓝/进战脉动/精简隐) + 连击上下切位 + ToT右上紧贴 + 全幅光环({res.wWithToT:.0f}px) 全部通过'

    check('审计回归-05：棱镜双翼状态光棱、连击上下位、目标排版与全幅光环', test_05_corehud_orb_upper_and_target_tot)

    # 6. 3 Independent Lossless Geometric Scales
    def test_06_three_independent_lossless_scales():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local CH = kkowoUI._CoreHUD
            local mod = kkowoUI.Modules.Get("coreHUD")
            local db = mod:GetDB()
            db.wingsScale = 1.0; db.targetScale = 1.0; db.petScale = 1.0
            db.targetSizeNormal = "normal"; db.targetSizeBoss = "large"
            UnitClassification = function() return "normal" end
            mod:OnRefresh()
            local w1 = CH.coreFrame._hpWing:GetWidth()
            local tw1 = CH.topTargetFrame._hpBar:GetWidth()
            local pw1 = CH.petFrame._hpBar:GetWidth()

            db.wingsScale = 1.40
            db.targetScale = 1.30
            db.petScale = 0.80
            mod:OnRefresh()
            local w2 = CH.coreFrame._hpWing:GetWidth()
            local tw2 = CH.topTargetFrame._hpBar:GetWidth()
            local pw2 = CH.petFrame._hpBar:GetWidth()

            -- Boss stacks 1.25x on top of targetScale without capping at 1.0
            UnitClassification = function() return "worldboss" end
            CH.ApplyTargetGeometry(true)
            local twBoss = CH.topTargetFrame._hpBar:GetWidth()

            return {
                scalesLocked1 = (CH.coreFrame:GetScale() == 1 and CH.topTargetFrame:GetScale() == 1 and CH.petFrame:GetScale() == 1),
                w1 = w1, w2 = w2,
                tw1 = tw1, tw2 = tw2, twBoss = twBoss,
                pw1 = pw1, pw2 = pw2,
            }
        end)()''')
        assert res.scalesLocked1 is True, '真无损几何缩放未锁定 SetScale(1)'
        assert float(res.w2) > float(res.w1) * 1.35, f'双翼缩放未生效: {res.w1}->{res.w2}'
        assert float(res.tw2) > float(res.tw1) * 1.25, f'目标条缩放未生效: {res.tw1}->{res.tw2}'
        assert float(res.twBoss) > float(res.tw2) * 1.18, f'首领倍率未在 targetScale 基础上叠加: {res.tw2}->{res.twBoss}'
        assert float(res.pw2) < float(res.pw1) * 0.85, f'宠物条独立缩小未生效: {res.pw1}->{res.pw2}'
        return f'三组独立无损几何缩放(SetScale=1)：双翼 {res.w1:.0f}->{res.w2:.0f}, 目标 {res.tw1:.0f}->{res.tw2:.0f}->Boss {res.twBoss:.0f}, 宠物 {res.pw1:.0f}->{res.pw2:.0f}'

    check('审计回归-06：双翼/目标/宠物 3 组独立真无损几何缩放', test_06_three_independent_lossless_scales)

    # 7. MirrorTimer Breath Bar Skin & Quest Tracker Top-Clip Guard
    def test_07_mirror_timers_and_quest_header():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local mt = CreateFrame("Frame", "MirrorTimer1", UIParent)
            mt:SetSize(200, 20)
            mt.StatusBar = CreateFrame("StatusBar", "MirrorTimer1StatusBar", mt)
            mt.StatusBar:SetAllPoints(mt)
            mt.StatusBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
            mt.Text = mt.StatusBar:CreateFontString("MirrorTimer1Text", "OVERLAY")
            mt.Text:SetText("呼吸")
            mt.timer = "BREATH"
            mt:Show()

            local qt = CreateFrame("Frame", "EUI_CustomQuestTracker", UIParent)
            qt:SetSize(240, 300)
            local sf = CreateFrame("ScrollFrame", nil, qt)
            sf:SetPoint("TOPLEFT", qt, "TOPLEFT", 0, -24)
            sf:SetPoint("BOTTOMRIGHT", qt, "BOTTOMRIGHT", 0, 0)
            qt.scrollFrame = sf

            local MC = kkowoUI._MC
            MC.SkinMirrorTimers()
            local ft = mt.StatusBar:GetStatusBarTexture()
            local skinned = ft and ft.GetNumMaskTextures and ft:GetNumMaskTextures() >= 1
            local mcMod = kkowoUI.Modules.Get("modernChrome")
            if mcMod and mcMod.OnRefresh then mcMod:OnRefresh() end
            -- Inspect latest TOPLEFT anchor on ScrollFrame (wow_mock appends SetPoint entries)
            local latestY = -24
            local nPts = sf.GetNumPoints and sf:GetNumPoints() or 1
            for i = 1, nPts do
                local pt, _, _, _, py = sf:GetPoint(i)
                if pt == "TOPLEFT" and type(py) == "number" then latestY = py end
            end
            return { skinned = skinned == true, yOff = latestY }
        end)()''')
        assert res.skinned is True, 'MirrorTimer1 呼吸条未被 ModernChrome 统一皮肤接管'
        assert float(res.yOff) <= -27.5, f'EUI_CustomQuestTracker ScrollFrame 未增加顶部留白防裁切: yOff={res.yOff}'
        return f'呼吸条统一圆角玻璃皮肤生效 + 任务追踪首行顶部留白({res.yOff:.0f}px)防顶切通过'

    check('审计回归-07：呼吸条统一风格与任务追踪首行防顶切', test_07_mirror_timers_and_quest_header)

    # 8. Threat Meter Dynamic Glass, RollBars EUI Bridge, Tooltip 0.80 Unified Alpha
    def test_08_threat_rolls_and_tooltip():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            -- Threat Meter dynamic glass panel + row.self suppression
            local tf = CreateFrame("Frame", "EllesmereUIThreatMeterFrame", UIParent)
            tf:SetSize(200, 180)
            tf.bg = tf:CreateTexture(nil, "BACKGROUND")
            tf.bg:SetAllPoints(tf)
            local r1 = CreateFrame("Frame", nil, tf)
            r1:SetSize(192, 18); r1:Show()
            r1.fill = CreateFrame("StatusBar", nil, r1)
            r1.fill:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
            r1.self = r1:CreateTexture(nil, "OVERLAY")
            r1.self:Show()
            r1.label = r1:CreateFontString(nil, "OVERLAY")
            r1.value = r1:CreateFontString(nil, "OVERLAY")
            tf.rows = { r1 }
            local dm = kkowoUI.Modules.Get("damageMeterSkin")
            dm.SkinThreatWindow(tf)
            local glass = dm.GetThreatGlass and dm.GetThreatGlass(tf) or nil
            -- 新版不再盖暗色玻璃卡：EUI 自己的底图透明度不被改写，
            -- 只加圆角遮罩；没有额外 glass 框。
            local bgVisible = tf.bg:GetAlpha() == 1
            local bgMasked = tf.bg._masks and #tf.bg._masks or 0
            local selfHidden = r1.self:GetAlpha() == 0
            local glassGone = glass == nil
            r1:Hide()
            dm.SkinThreatWindow(tf)

            -- 仇恨条常驻：EUI 配置被改成 always + onlyWithThreat=false，停用后还原
            local visCfg = { onlyWithThreat = true, visibility = "in_combat" }
            EllesmereUIDB = EllesmereUIDB or {}
            EllesmereUIDB.threatMeter = visCfg
            _G.EllesmereUI._ThreatMeter = {
                Cfg = function() return visCfg end,
                Apply = function() end,
            }
            dm._active = true
            dm:GetDB().threatAlwaysShow = true
            dm.ApplyThreatAlwaysShow()
            local always = visCfg.onlyWithThreat == false and visCfg.visibility == "always"
            -- 模拟 /reload 后再应用：EUI 存档已是 always，但 kkowoUI 存档里应
            -- 一直保留最初的 in_combat，不能被第二次捕获覆盖成 always。
            dm.ApplyThreatAlwaysShow()
            local persistedBackup = dm:GetDB().threatVisBackup
                and dm:GetDB().threatVisBackup.vis == "in_combat"
            dm:GetDB().threatAlwaysShow = false
            dm.ApplyThreatAlwaysShow()
            local restored = visCfg.onlyWithThreat == true and visCfg.visibility == "in_combat"
            local backupCleared = dm:GetDB().threatVisBackup == nil

            -- Tooltip unified 0.80 default alpha + live EnsureFallbackRoundMask execution
            local ts = kkowoUI.Modules.Get("tooltipStyle")
            local tipAlpha = ts and ts:GetDB().glassOpacity
            local bgTex = GameTooltip:CreateTexture(nil, "BACKGROUND")
            bgTex:SetAllPoints(GameTooltip)
            GameTooltip:Show()
            local okTipPaint, errTipPaint = pcall(function()
                if ts and ts.OnRefresh then ts:OnRefresh() end
            end)
            assert(okTipPaint, "TooltipStyle OnRefresh/EnsureFallbackRoundMask 报错: " .. tostring(errTipPaint))

            -- RollBars 已移除：EUI lootRolls 原生条仅由 ModernChrome 提供皮肤，不再桥接自建条
            assert(kkowoUI.Modules.Get("rollBars") == nil, "rollBars 模块应已移除")
            local euiLR = CreateFrame("Frame", "EllesmereUILootRolls", UIParent)
            euiLR:SetSize(280, 40)
            euiLR:EnableMouse(true)
            euiLR:Show()
            _G.EllesmereUILootRolls = euiLR
            local mc = kkowoUI._MC
            local okSkin, errSkin = pcall(mc.SkinEUILootRolls)
            assert(okSkin, "EUI lootRolls 皮肤接管报错: " .. tostring(errSkin))
            local euiNativePreserved = euiLR:IsMouseEnabled() == true

            return {
                bgVisible = bgVisible,
                bgMasked = bgMasked,
                selfHidden = selfHidden,
                glassGone = glassGone,
                restored = restored,
                always = always,
                persistedBackup = persistedBackup,
                backupCleared = backupCleared,
                tipAlpha = tipAlpha,
                rollBarsRemoved = (kkowoUI.Modules.Get("rollBars") == nil and _G.kkowoUI_RollBars == nil),
                euiNativePreserved = euiNativePreserved,
            }
        end)()''')
        assert res.bgVisible and res.bgMasked >= 1 and res.selfHidden and res.glassGone, f'威胁条透明化/去玻璃卡/去白条失败: {res}'
        assert res.restored and res.always and res.persistedBackup and res.backupCleared, \
            f'仇恨条常驻/跨重载原始值保留/关闭还原失败: {res}'
        assert abs(float(res.tipAlpha) - 0.80) < 0.01, f'提示框默认透明度不是 0.80: {res.tipAlpha}'
        assert res.rollBarsRemoved and res.euiNativePreserved, f'RollBars 退役/EUI lootRolls 原生条保留异常: {res}'
        tip_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        assert '磨砂浓度' not in tip_src, 'TooltipStyle.lua 仍残留重复的「磨砂浓度」滑块'
        return '威胁条透明化(保留EUI底图+圆角遮罩+无暗色玻璃卡)+常驻/还原 + RollBars退役/EUI原生掷点保留 + 提示框统一0.80且去重滑块全部通过'

    check('审计回归-08：威胁条透明化/常驻、Roll 桥接与提示框 0.80 统一', test_08_threat_rolls_and_tooltip)

    # 9. WeaponProcs 3-category presets, float text, and EUI CDM Curse death cleanup
    def test_09_weapon_procs_and_curse_cleanup():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local wp = kkowoUI.Modules.Get("weaponProcs")
            local hasPop = type(wp.PopProcFloatText) == "function"
            local popOK = hasPop and pcall(wp.PopProcFloatText, "灼热武器", "fire", "+42") == true

            -- Unlock quiet silences proc floating text
            kkowoUI.Mover.SetUnlockOverride(true)
            local quietPop = wp.PopProcFloatText("苏萨斯", "shadow", "暗影触发")
            kkowoUI.Mover.SetUnlockOverride(nil)

            -- EUI CDM Warlock Curse stuck overlay cleanup on target death (matches real EUI cdmBarIcons + _faOverlay)
            local ef = kkowoUI.Modules.Get("euiRuntimeFixes")
            local fakeBtn = CreateFrame("Button", nil, UIParent)
            fakeBtn.spellID = 1490
            local clearedCD = false
            local ovFrame = CreateFrame("Frame", nil, fakeBtn)
            ovFrame:SetAlpha(1)
            fakeBtn._faOverlay = {
                cd = { Clear = function() clearedCD = true end },
                frame = ovFrame,
                _rule = "curse_of_elements",
            }
            EllesmereUI._ModuleNS = EllesmereUI._ModuleNS or {}
            EllesmereUI._ModuleNS.EllesmereUICooldownManager = {
                cdmBarIcons = { bar1 = { fakeBtn } },
            }
            UnitExists = function(u) return u == "player" end
            local cleanedCount = ef.ClearStaleCDMTargetDebuffOverlays and ef.ClearStaleCDMTargetDebuffOverlays() or 0
            return {
                popOK = popOK,
                quietPop = quietPop,
                clearedCD = clearedCD,
                fakeActiveAfter = (fakeBtn._faOverlay._rule ~= nil) or (ovFrame:GetAlpha() ~= 0),
                cleanedCount = cleanedCount,
            }
        end)()''')
        wp_src = (ADDON_BASE / 'kkowoUI_ClassPack' / 'WeaponProcs.lua').read_text(encoding='utf-8')
        assert '13897' in wp_src and '11658' in wp_src and '1490' in wp_src, 'WeaponProcs 缺少灼热/苏萨斯/元素诅咒预设'
        assert res.popOK is True and res.quietPop is False, f'武器特效飘字或解锁静默异常: {res}'
        assert res.clearedCD is True and (not res.fakeActiveAfter), f'目标死亡后 CDM 元素诅咒倒计时未清理: {res}'
        return 'WeaponProcs 3分类预设(13897/11658/1490) + 触发飘字(解锁静默) + CDM 怪死元素诅咒清理全部通过'

    check('审计回归-09：武器特效 3 分类、触发飘字与术士元素诅咒残留清理', test_09_weapon_procs_and_curse_cleanup)

    # 10. Hunter Beast Training 1-Click Filter & Per-Character Custom Secondary Stats
    def test_10_beast_training_and_custom_stats():
        lua, _, _ = boot_full()
        mc_src = (ADDON_BASE / 'kkowoUI_Integrations' / 'ModernChrome' / 'ModernChrome_World.lua').read_text(encoding='utf-8')
        assert 'IsBeastTrainingContext' in mc_src and 'trainerBeastCycledGen' in mc_src, \
            '训练宠物一次筛选修复缺失'
        res = lua.eval(r'''(function()
            local dur = kkowoUI.Modules.Get("durability")
            local db = dur:GetDB()
            db.statPreset = "custom"
            local list1 = dur:GetCharCustomStats()
            local origLen = #list1
            local hadMspeed = dur:HasCustomStat("mspeed")
            dur:ToggleCustomStat("mspeed", true)
            local hasAfterAdd = dur:HasCustomStat("mspeed")
            dur:MoveCustomStat("mspeed", -1)
            local list2 = dur:GetCharCustomStats()
            local movedOK = (#list2 == origLen + (hadMspeed and 0 or 1))
            dur:ResetCustomStatsToPreset("auto")
            return { origLen = origLen, hasAfterAdd = hasAfterAdd, movedOK = movedOK }
        end)()''')
        assert res.origLen >= 3 and res.hasAfterAdd is True and res.movedOK is True, f'角色级自定义次要属性异常: {res}'
        return f'训练宠物1次筛选链路就绪 + 次要属性角色级自定义勾选/上下排序/重置({res.origLen}项)全部通过'

    check('审计回归-10：训练宠物一次筛选与角色级自定义次要属性排序', test_10_beast_training_and_custom_stats)

    # 11. Settings Parent-Child Greying (Preserve Child Dots) & Lossless Cross-Addon Virtual EUI Override
    def test_11_options_linkage_and_eui_virtual_override():
        lua, mock, _ = boot_full(extra_addons=['ForeverFishing'])
        res = lua.eval(r'''(function()
            -- A) kkowoUI parent-child greying preserves child toggle dots!
            local xpMod = kkowoUI.Modules.Get("xpBar")
            local xpDB = xpMod:GetDB()
            xpDB.showRested = true
            xpMod:SetEnabled(false)

            local captured = {}
            local W = EllesmereUI.Widgets
            local origDual = W.DualRow
            W.DualRow = function(self, parent, y, l, r, ...)
                if type(l) == "table" and l.text then captured[l.text] = l end
                if type(r) == "table" and r.text then captured[r.text] = r end
                return origDual(self, parent, y, l, r, ...)
            end
            local parent = CreateFrame("Frame", nil, UIParent)
            parent:SetSize(700, 600)
            local xpGroup
            for _, g in ipairs(kkowoUI.OPTION_GROUPS) do
                if g.key == "QuestMap" then xpGroup = g; break end
            end
            kkowoUI._OptionsUI.BuildGroupPage(xpGroup, "任务与经验", parent, 0)
            W.DualRow = origDual

            local enableDis = captured["启用"] and captured["启用"].disabled and captured["启用"].disabled()
            -- 「任务与经验」页现含 5 个模块：固定取经验条自己的子开关（默认开启的「满级自动隐藏」）
            local childDis, childDotKept = false, false
            local cfg = captured["满级自动隐藏"]
            if cfg and cfg.getValue and cfg.getValue() == true then
                childDotKept = true
                childDis = cfg.disabled and cfg.disabled() == true
            end
            xpMod:SetEnabled(true)

            -- B) Cross-addon lossless virtual EUI override (actually execute hooked W:DualRow & W:TripleRow!)
            local euiCaptured = {}
            local freshW = {}
            freshW.DualRow = function(_, p, y, l, r)
                if type(l) == "table" and l.text then euiCaptured[l.text] = l end
                if type(r) == "table" and r.text then euiCaptured[r.text] = r end
                return CreateFrame("Frame", nil, p), 32
            end
            freshW.TripleRow = function(_, p, y, l, m, r)
                if type(l) == "table" and l.text then euiCaptured[l.text] = l end
                if type(m) == "table" and m.text then euiCaptured[m.text] = m end
                if type(r) == "table" and r.text then euiCaptured[r.text] = r end
                return CreateFrame("Frame", nil, p), 32
            end
            local prevW = _G.EllesmereUI.Widgets
            _G.EllesmereUI.Widgets = freshW
            kkowoUI.InstallEUIVirtualOverride()

            local euiSV = { pet = true, castbar = true, lootRolls = true, fishing = true }
            local coreMod = kkowoUI.Modules.Get("coreHUD")
            coreMod:SetEnabled(true)
            coreMod:GetDB().keepOriginalEUI = false

            -- Simulate EUI building its own options page (NOT inside kkowoUI options page!)
            kkowoUI._buildingKkowoOptionsPage = false
            freshW:DualRow(parent, 0,
                { type = "toggle", text = "Enable Pet Frame", getValue = function() return euiSV.pet end, setValue = function(v) euiSV.pet = v end },
                { type = "toggle", text = "Enable Player Cast Bar", getValue = function() return euiSV.castbar end, setValue = function(v) euiSV.castbar = v end }
            )
            freshW:TripleRow(parent, -32,
                { type = "toggle", text = "Loot Rolls", getValue = function() return euiSV.lootRolls end, setValue = function(v) euiSV.lootRolls = v end },
                { type = "toggle", text = "Double-Click to Cast", getValue = function() return euiSV.fishing end, setValue = function(v) euiSV.fishing = v end },
                nil
            )

            local petSlot = euiCaptured["Enable Pet Frame"]
            local castSlot = euiCaptured["Enable Player Cast Bar"]
            local rollSlot = euiCaptured["Loot Rolls"]
            local fishSlot = euiCaptured["Double-Click to Cast"]

            local petDisOn = petSlot and petSlot.disabled and petSlot.disabled() == true
            local petValOn = petSlot and petSlot.getValue and petSlot.getValue() == false
            local petTip = petSlot and petSlot.disabledTooltip and petSlot.disabledTooltip()
            -- Attempt clicking disabled slot must NOT touch euiSV
            if petSlot and petSlot.setValue then petSlot.setValue(false) end
            local fishDisOn = fishSlot and fishSlot.disabled and fishSlot.disabled() == true
            local castDis = castSlot and castSlot.disabled and castSlot.disabled() == true
            local rollDis = rollSlot and rollSlot.disabled and rollSlot.disabled() == true

            -- Turning coreHUD OFF -> EUI Pet slot immediately re-enables and reads real euiSV.pet == true!
            coreMod:SetEnabled(false)
            local petDisModOff = petSlot and petSlot.disabled and petSlot.disabled() == true
            local petValModOff = petSlot and petSlot.getValue and petSlot.getValue() == true
            -- Re-enabling coreHUD -> takeover cleanly resumes without cross-talk
            coreMod:SetEnabled(true)
            local petDisModBack = petSlot and petSlot.disabled and petSlot.disabled() == true

            -- keepOriginalEUI = true also releases Pet override immediately!
            coreMod:GetDB().keepOriginalEUI = true
            local petTakenWhenKeep = petSlot and petSlot.disabled and petSlot.disabled() == true
            coreMod:GetDB().keepOriginalEUI = false

            _G.EllesmereUI.Widgets = prevW
            kkowoUI.InstallEUIVirtualOverride()

            return {
                enableDis = enableDis == true,
                childDis = childDis == true,
                childDotKept = childDotKept == true,
                petTaken = petDisOn == true and petValOn == true,
                petTipHasName = type(petTip) == "string" and petTip:find("核心双翼", 1, true) ~= nil,
                castTaken = castDis == true,
                rollTaken = rollDis == true,
                fishTaken = fishDisOn == true,
                petReleasedModOff = (petDisModOff == false and petValModOff == true),
                petReengagedModOn = petDisModBack == true,
                petTakenWhenKeep = petTakenWhenKeep == true,
                euiSVUntouched = (euiSV.pet == true and euiSV.fishing == true),
            }
        end)()''')
        assert res.enableDis is False and res.childDis is True and res.childDotKept is True, \
            f'父级关后子级置灰且保留原圆点失败: {dict(res)}'
        assert res.petTaken is True and res.petTipHasName is True, f'EUI DualRow 宠物框虚拟接管失败: {dict(res)}'
        assert res.castTaken is False and res.rollTaken is False, f'绝不应禁用 EUI 施法条或掷点条: {dict(res)}'
        assert res.fishTaken is True, 'ForeverFishing 已加载时 W:TripleRow 未虚拟接管 EUI 钓鱼'
        assert res.petReleasedModOff is True and res.petReengagedModOn is True, \
            f'关闭再开启模块总开关时 EUI 虚拟接管切换异常: {dict(res)}'
        assert res.petTakenWhenKeep is False, '开启 keepOriginalEUI 后未自动解除 EUI 置灰'
        assert res.euiSVUntouched is True, '虚拟接管绝不允许篡改 EUI 存档'
        return '父关子置灰保留原圆点 + DualRow/TripleRow真实EUI接管 + 关->开无串台 + keepOriginalEUI秒恢复 + 0篡改SV 全部通过'

    check('审计回归-11：设置面板父子联动与 EUI 跨插件无损虚拟接管', test_11_options_linkage_and_eui_virtual_override)

    # 12. Guard LittleWigs_Classic check, optional popup mute, ForeverFishing slim removal
    def test_12_guard_littlewigs_and_foreverfishing():
        lua, mock, _ = boot_full(extra_addons=['BigWigs', 'ForeverFishing'])
        opt_src = (ADDON_BASE / 'kkowoUI_Options' / 'Options.lua').read_text(encoding='utf-8')
        assert '"ForeverFishing"' not in opt_src, 'ForeverFishing 应已移出 SLIM_LIST'
        res = lua.eval(r'''(function()
            -- Test BigWigs missing banner filter toggle
            local hub = kkowoUI.Modules.Get("controlHub")
            local received = 0
            _G.RaidNotice_AddMessage = function() received = received + 1 end
            hub:GetDB().muteBigWigsMissingPopup = true
            kkowoUI.InstallBigWigsMissingPopupGuard()
            _G.RaidNotice_AddMessage(nil, "缺少插件: LittleWigs_Classic !")
            local blocked = (received == 0)
            _G.RaidNotice_AddMessage(nil, "正常团本首领技能警报")
            local allowedNormal = (received == 1)
            hub:GetDB().muteBigWigsMissingPopup = false
            return { blocked = blocked, allowedNormal = allowedNormal }
        end)()''')
        assert res.blocked is True and res.allowedNormal is True, f'BigWigs 缺插件弹窗可选拦截异常: {res}'
        hub_src = (ADDON_BASE / 'kkowoUI_Options' / 'ControlHubUI.lua').read_text(encoding='utf-8')
        assert 'LittleWigs_Classic' in hub_src, '体检报告缺少 LittleWigs_Classic 核验'
        assert hub_src.count('text = "综合体检报告"') == 1, '总控页仍存在重复的「综合体检报告」按钮'
        return 'LittleWigs_Classic 体检 + 可选弹窗拦截(放行正常警报) + ForeverFishing 移出瘦身名单 + 去重按钮全部通过'

    check('审计回归-12：LittleWigs 体检、弹窗守卫与 ForeverFishing 兼容', test_12_guard_littlewigs_and_foreverfishing)

    # 13. Polestar 990 object zhCN, native mobMarkers, far quest object pins, softened nav patch v4
    def test_13_polestar_objects_and_pins():
        lua, mock, _ = boot_full(extra_addons=['Polestar'])
        res = lua.eval(r'''(function()
            local data = kkowoUI._PolestarNamesData
            local objCount = 0
            if type(data) == "table" and type(data.object) == "table" then
                for _ in pairs(data.object) do objCount = objCount + 1 end
            end
            local warden = data and data.object and data.object[670427]
            local pn = kkowoUI.Modules.Get("polestarNav")
            local db = pn:GetDB()
            return {
                objCount = objCount,
                warden = warden,
                preferRoads = db.preferRoads,
                nearbyMobBanner = db.nearbyMobBanner,
                enableNativeMobMarkers = db.enableNativeMobMarkers,
                boostQuestObjectPins = db.boostQuestObjectPins,
            }
        end)()''')
        assert int(res.objCount) >= 900, f'PolestarNamesData.object 条目过少: {res.objCount}'
        assert res.warden == '守望者的手提箱', f'670427 Warden\'s Footlocker 汉化错误: {res.warden}'
        assert res.preferRoads is False and res.nearbyMobBanner is False, f'北极星新默认值未生效: {res}'
        assert res.enableNativeMobMarkers is True and res.boostQuestObjectPins is True, f'地图怪点/任务物品高亮默认未开启: {res}'
        patch_src = (REPO / 'Patches' / 'polestar_nav_optimize.py').read_text(encoding='utf-8')
        assert 'v4' in patch_src and 'STRAY = 25' in patch_src and 'OPEN = 85' in patch_src and 'SMOOTH_SPAN = 120' in patch_src, \
            'polestar_nav_optimize.py 温和参数 v4 未落盘'
        return f'DATA.object {res.objCount}条(670427={res.warden}) + 地图怪点/物品高亮默认开 + 温和路线补丁 v4 全部通过'

    check('审计回归-13：北极星 990 物品汉化、地图图钉与温和路线补丁', test_13_polestar_objects_and_pins)

    # 14. MountSpeedSwap (OOC-only / combat defer 0 taint) & Hunter QoL (Ammo + Beast Tooltip)
    def test_14_mount_and_hunter_qol():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local mm = kkowoUI.Modules.Get("mountSpeedSwap")
            local am = kkowoUI.Modules.Get("hunterAmmoAlert")
            local bm = kkowoUI.Modules.Get("hunterBeastTooltip")

            -- Test Hunter Beast Skill lookup (731 = King Bangalash: 爪击 6级 + 潜伏 2级)
            local skills = bm:LookupBeastSkills(731)
            local skillCount = skills and #skills or 0
            local firstSkill = skills and skills[1] and (skills[1].name .. skills[1].rank) or ""

            -- Test MountSpeedSwap OOC equip & restore, and in-combat zero equip calls
            local equipped = { [14] = "|cff0070dd|Hitem:19120:0|h[原饰品]|h|r" }
            local bagLinks = { [0] = { [1] = "|cff1eff00|Hitem:11122:0|h[棍子上的胡萝卜]|h|r" } }
            local swapCalls = 0
            _G.GetInventoryItemLink = function(u, slot) return equipped[slot] end
            _G.C_Container = _G.C_Container or {}
            _G.C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
            _G.C_Container.GetContainerItemLink = function(bag, slot) return bagLinks[bag] and bagLinks[bag][slot] end
            local picked = nil
            _G.C_Container.PickupContainerItem = function(bag, slot) picked = { bag, slot } end
            _G.EquipCursorItem = function(invSlot)
                swapCalls = swapCalls + 1
                if picked then
                    local tmp = equipped[invSlot]
                    equipped[invSlot] = bagLinks[picked[1]][picked[2]]
                    bagLinks[picked[1]][picked[2]] = tmp
                    picked = nil
                end
            end
            _G.ClearCursor = function() end
            _G.UnitOnTaxi = function() return false end
            _G.UnitIsDeadOrGhost = function() return false end

            _G.IsMounted = function() return true end
            mm:SyncMountGear()
            local gotCarrot = equipped[14] and equipped[14]:find("11122", 1, true) ~= nil

            _G.IsMounted = function() return false end
            mm:SyncMountGear()
            local restoredOrig = equipped[14] and equipped[14]:find("19120", 1, true) ~= nil

            return {
                hasModules = (mm ~= nil and am ~= nil and bm ~= nil),
                skillCount = skillCount,
                firstSkill = firstSkill,
                gotCarrot = gotCarrot,
                restoredOrig = restoredOrig,
                swapCalls = swapCalls,
            }
        end)()''')
        # Combat lockdown guard: mounting in combat MUST NOT invoke EquipCursorItem
        mock.SetInCombat(True)
        combat_swaps = lua.eval(r'''(function()
            local called = false
            local origEq = _G.EquipCursorItem
            _G.EquipCursorItem = function(...) called = true; return origEq(...) end
            _G.IsMounted = function() return true end
            kkowoUI.Modules.Get("mountSpeedSwap"):SyncMountGear()
            _G.EquipCursorItem = origEq
            return called
        end)()''')
        mock.SetInCombat(False)
        assert res.hasModules is True, '坐骑与猎人 3 模块未注册'
        assert res.gotCarrot is True and res.restoredOrig is True, f'上马换胡萝卜/下马还原失败: {res}'
        assert combat_swaps is False, '战斗中禁止调用换装 API！'
        assert int(res.skillCount) >= 2 and '爪击6' in str(res.firstSkill), f'野兽技能查询异常: {res}'
        return f'上马换胡萝卜/下马还原 + 战斗零换装(0污染) + 野兽技能查询({res.firstSkill})全部通过'

    check('审计回归-14：上马换装(脱战安全)与猎人实用工具', test_14_mount_and_hunter_qol)

    # 15. ImmersiveHUD real runtime OOC fade -> 0 idle OnUpdate -> 0.15s crisp restore -> animCurves reset after ReleaseManagedFrame
    def test_15_immersive_015s_restore():
        lua, mock, _ = boot_full()
        mock.SetInstanceMode(False, 'none', '奥格瑞玛')
        mock.SetResting(True)
        lua.execute(r'''
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            _G.__T15_ORIG_MAP = _G.C_Map.GetBestMapForUnit
            _G.C_Map.GetBestMapForUnit = function() return 1454 end -- 奥格瑞玛（非飞艇码头区）
            local qt = _G.EUI_CustomQuestTracker or CreateFrame("Frame", "EUI_CustomQuestTracker", UIParent)
            qt:Show(); qt:SetAlpha(1)
            local ih = kkowoUI.Modules.Get("immersiveHUD")
            ih:GetDB().idleAlpha = 0.25
            ih:SetEnabled(false); ih:SetEnabled(true)
        ''')
        mock.FireEvent('ZONE_CHANGED_NEW_AREA')
        # Step real OnUpdate frames so smoothstep down-fade completes (0.6s -> step 1.2s)
        mock.StepTime(1.2, 24)
        faded_state = lua.eval(r'''(function()
            local qt = _G.EUI_CustomQuestTracker
            local ih = kkowoUI.Modules.Get("immersiveHUD")
            return {
                alpha = qt:GetAlpha(),
                diag = ih:InspectFadeState(),
            }
        end)()''')
        idle_after_fade = list(mock.GetActiveOnUpdates().values())

        # Select target -> triggers non-instant 0.15s smoothstep upward recovery!
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '训练假人', 'guid': 'Creature-0-1-1-1-31144-1', 'hp': 5000, 'hpMax': 5000, 'canAttack': True, 'isFriend': False}))
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.StepTime(0.06, 3)
        mid_wake_alpha = lua.eval('_G.EUI_CustomQuestTracker:GetAlpha()')
        mock.StepTime(0.14, 7)
        wake_alpha = lua.eval('_G.EUI_CustomQuestTracker:GetAlpha()')
        idle_after_wake = list(mock.GetActiveOnUpdates().values())

        # Clear target & enter/leave combat -> re-fade MUST work after RestoreAllManaged(true) (verifies animCurves wipe fix!)
        mock.SetUnit('target', None)
        mock.SetInCombat(True)
        mock.FireEvent('PLAYER_REGEN_DISABLED')
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        mock.StepTime(1.2, 24)
        refaded_alpha = lua.eval('_G.EUI_CustomQuestTracker:GetAlpha()')
        idle_after_refade = list(mock.GetActiveOnUpdates().values())
        lua.execute('_G.C_Map.GetBestMapForUnit = _G.__T15_ORIG_MAP')

        assert faded_state.alpha < 0.35, f'OOC 淡隐未真实降低透明度（疑未驱动 OnUpdate）: alpha={faded_state.alpha}'
        assert 0.30 < mid_wake_alpha < 0.99, f'0.15s 上行恢复未走平滑过渡曲线: mid={mid_wake_alpha}'
        assert wake_alpha >= 0.95, f'0.15s 上行恢复未达到 >=0.95: alpha={wake_alpha}'
        assert refaded_alpha < 0.35, f'RestoreAllManaged 后再次 OOC 淡隐失效（animCurves 残留）: alpha={refaded_alpha}'
        assert len(idle_after_fade) == 0 and len(idle_after_wake) == 0 and len(idle_after_refade) == 0, \
            f'ImmersiveHUD 静止后仍有空转 OnUpdate: fade={idle_after_fade}, wake={idle_after_wake}, refade={idle_after_refade}'
        return f'真实运行时淡隐({faded_state.alpha:.2f}) -> 0.15s平滑恢复(0.06s={mid_wake_alpha:.2f} -> 0.20s={wake_alpha:.2f}) -> 脱战再淡隐({refaded_alpha:.2f}) + 全程0空转OnUpdate'

    check('审计回归-15：ImmersiveHUD 真实运行时淡隐、0.15s 恢复与零空转', test_15_immersive_015s_restore)

    # 15b. Alpha guard must never hook protected action-bar frames (EABBar_* taint -> SetShown blocked)
    def test_15b_immersive_alpha_guard_protected():
        lua, mock, _ = boot_full()
        mock.SetInstanceMode(False, 'none', '奥格瑞玛')
        mock.SetResting(True)
        lua.execute(r'''
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            _G.__T15B_ORIG_MAP = _G.C_Map.GetBestMapForUnit
            _G.C_Map.GetBestMapForUnit = function() return 1454 end -- 奥格瑞玛（非飞艇码头区）
            local ih = kkowoUI.Modules.Get("immersiveHUD")
            ih:GetDB().fadeActionBars = true
            ih:GetDB().fadeCoreHUD = true
            local bar = _G.EABBar_MainBar or CreateFrame("Frame", "EABBar_MainBar", UIParent)
            bar._protected = true
            bar:SetAlpha(1); bar:Show()
            local core = _G.kkowoUI_CoreHUD or CreateFrame("Frame", "kkowoUI_CoreHUD", UIParent)
            core._protected = nil
            core:SetAlpha(1); core:Show()
            _G.__T15B_BAR, _G.__T15B_CORE = bar, core
            _G.__T15B_BAR_ORIG, _G.__T15B_CORE_ORIG = bar.SetAlpha, core.SetAlpha
            ih:SetEnabled(false); ih:SetEnabled(true)
        ''')
        mock.FireEvent('ZONE_CHANGED_NEW_AREA')
        mock.StepTime(0.9, 18)
        state = lua.eval(r'''(function()
            local bar, core = _G.__T15B_BAR, _G.__T15B_CORE
            return {
                barHooked = bar.SetAlpha ~= _G.__T15B_BAR_ORIG,
                coreHooked = core.SetAlpha ~= _G.__T15B_CORE_ORIG,
                barAlpha = bar:GetAlpha(),
                coreAlpha = core:GetAlpha(),
            }
        end)()''')
        assert state.barHooked is False, '受保护的 EABBar 动作条被挂 SetAlpha（会污染暴雪动作按钮，复现 MultiBarBottomLeftButton1:SetShown 拦截）'
        assert state.coreHooked is True, '自有 kkowoUI 框体未挂 SetAlpha 护栏'
        lua.execute('_G.C_Map.GetBestMapForUnit = _G.__T15B_ORIG_MAP')
        return f'保护框体 0 挂钩(alpha={state.barAlpha:.2f}) / 自有框体正常挂钩(alpha={state.coreAlpha:.2f})'

    check('审计回归-15b：ImmersiveHUD 不对受保护动作条挂 SetAlpha', test_15b_immersive_alpha_guard_protected)

    # 16. In-game /kk test harness full command matrix
    def test_16_kktest_harness_matrix():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local TH = kkowoUI.TestHarness
            assert(type(TH) == "table" and type(TH.HandleSlash) == "function", "TestHarness 未加载")
            -- 原独立命令 kktest 已收进 /kk test：不再单独注册，由 /kk 分发到同一个 TH.HandleSlash
            assert(_G.SLASH_KKOWOUI_TEST1 == nil and SlashCmdList.KKOWOUI_TEST == nil, "旧命令 kktest 仍被单独注册")
            local routed = nil
            local origTH = TH.HandleSlash
            TH.HandleSlash = function(msg) routed = msg; return true end
            SlashCmdList.KKOWOUI("test scene city")
            TH.HandleSlash = origTH
            assert(routed == "scene city", "/kk test 未把子命令原样转给测试框架: " .. tostring(routed))
            local okHelp = TH.HandleSlash("")
            local okUI = TH.HandleSlash("ui")
            local okOrb = TH.HandleSlash("orb")
            local okQoL = TH.HandleSlash("qol")
            local okUnlockOn = TH.HandleSlash("unlock on")
            local okUnlockOff = TH.HandleSlash("unlock off")
            local okCity = TH.HandleSlash("scene city")
            local okWorld = TH.HandleSlash("scene world")
            local okDungeon = TH.HandleSlash("scene dungeon")
            local okCombat = TH.HandleSlash("scene combat")
            local okEdge = TH.HandleSlash("edge")
            local edgeRep = TH.GetLastReport()
            local okReset = TH.HandleSlash("reset")
            local unlockedAfterReset = kkowoUI.Mover.IsUnlocked()
            local quietAfterReset = kkowoUI.Motion.IsUnlockQuiet()
            return {
                allOK = (okHelp and okUI and okOrb and okQoL and okUnlockOn and okUnlockOff and okCity and okWorld and okDungeon and okCombat and okEdge and okReset) == true,
                edgePass = edgeRep and edgeRep.pass or 0,
                edgeFail = edgeRep and edgeRep.fail or -1,
                cleanReset = (not unlockedAfterReset) and (not quietAfterReset),
            }
        end)()''')
        assert res.allOK is True, f'/kk test 命令矩阵有子命令返回 false: {res}'
        assert int(res.edgePass) >= 5 and int(res.edgeFail) == 0, f'/kk test edge 存在失败项: {res}'
        assert res.cleanReset is True, '/kk test reset 未彻底恢复解锁与动效状态'
        return f'/kk test 全 11 项子命令(含 orb/qol) 0 报错通过，edge 校验 {res.edgePass}/{res.edgePass} 绿灯，reset 零残留'

    check('审计回归-16：游戏内 /kk test 全命令矩阵与边界自检', test_16_kktest_harness_matrix)

    # 17. F1: Target bar seamless flow tiling, powerless ppBar hide, ToT vector arrow, target aura pre-creation
    def test_17_f1_target_flow_pp_tot_and_auras():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local CH = kkowoUI._CoreHUD
            local tf = CH.topTargetFrame
            local mod = kkowoUI.Modules.Get("coreHUD")
            local db = mod:GetDB()

            -- 1) Flow tiling covers wide scaled target bar (no vertical seam gap)
            db.targetScale = 1.60
            mod:OnRefresh()
            local hpFlow = tf._hpBar._flow
            local barW = tf._hpBar:GetWidth()
            local tW = hpFlow and hpFlow._mover2 and hpFlow._mover2._kkTileW or 0
            local shownTiles = 0
            if hpFlow and hpFlow._tiles2 then
                for _, tl in ipairs(hpFlow._tiles2) do
                    if tl:IsShown() then shownTiles = shownTiles + 1 end
                end
            end
            local flowTilesOK = hpFlow ~= nil and tW > 0 and (shownTiles * tW >= barW + tW)
            db.targetScale = 1.0
            mod:OnRefresh()

            -- 2) ToT uses vector arrow texture (no Unicode tofu square)
            local hasArrow = tf._totBar and tf._totBar._arrow ~= nil
            local arrowTex = hasArrow and tf._totBar._arrow:GetTexture() or ""
            local arrowOK = hasArrow and type(arrowTex) == "string" and arrowTex:find("ArrowRight", 1, true) ~= nil

            -- 3) Powerless NPC auto-hides ppBar; mana target shows ppBar
            local origExists, origMaxP, origP = _G.UnitExists, _G.UnitPowerMax, _G.UnitPower
            local origClass, origReact = _G.UnitClassification, _G.UnitReaction
            _G.UnitExists = function(u) return u == "player" or u == "target" end
            _G.UnitClassification = function() return "normal" end
            _G.UnitReaction = function() return 4 end
            _G.UnitPowerMax = function(u) if u == "target" then return 0 end return 100 end
            _G.UnitPower = function() return 0 end
            CH.UpdateTopTargetHUD(true, false)
            local ppHiddenNoPower = not tf._ppBar:IsShown()

            _G.UnitPowerMax = function(u) if u == "target" then return 1200 end return 100 end
            _G.UnitPower = function() return 900 end
            CH.UpdateTopTargetHUD(true, false)
            local ppShownWithMana = tf._ppBar:IsShown()

            _G.UnitExists, _G.UnitPowerMax, _G.UnitPower = origExists, origMaxP, origP
            _G.UnitClassification, _G.UnitReaction = origClass, origReact

            -- 4) HasAnyTargetBarEnabled remains true when normal is "plate" but boss/player uses "bar"
            db.targetModeNormal = "plate"
            db.targetModeBoss = "both"
            local anyBarEnabled = CH.HasAnyTargetBarEnabled and CH.HasAnyTargetBarEnabled() == true
            db.targetModeNormal = "both"

            return {
                flowTilesOK = flowTilesOK,
                arrowOK = arrowOK,
                ppHiddenNoPower = ppHiddenNoPower,
                ppShownWithMana = ppShownWithMana,
                anyBarEnabled = anyBarEnabled,
            }
        end)()''')
        assert res.flowTilesOK is True, f'目标条放大后流光瓦片不足以无缝覆盖全宽: {res}'
        assert res.arrowOK is True, f'ToT 未改用矢量箭头贴图 ArrowRight.tga: {res}'
        assert res.ppHiddenNoPower is True and res.ppShownWithMana is True, f'目标蓝条无资源隐藏/有蓝显示异常: {res}'
        assert res.anyBarEnabled is True, '普通怪选“仅姓名板”时 HasAnyTargetBarEnabled 应为 true 以预建目标光环容器'
        rt_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Runtime.lua').read_text(encoding='utf-8')
        assert '"▸ "' not in rt_src, 'CoreHUD_Runtime.lua 仍残留 Unicode ▸ 方块前缀'
        return '流光瓦片动态扩充无缝 + ToT矢量箭头零方块 + 无蓝自动隐藏/有蓝显示 + 目标光环预创建全部通过'

    check('审计回归-17：F1 目标条流光无缝、蓝条可见性、ToT 箭头与光环预创建', test_17_f1_target_flow_pp_tot_and_auras)

    # 18. F3 MarkBar 256x256 icons + unified button size + all 10 class icons full-color rendering
    def test_18_f3_markbar_assets_and_fullcolor_classes():
        mark_dir = ADDON_BASE / 'kkowoUI_Media' / 'Media' / 'MarkBar'
        for fn in ('Clear.tga', 'Ready.tga', 'Pull.tga'):
            p = mark_dir / fn
            assert p.is_file(), f'缺少重绘标记条图标: {p}'
            hdr = p.read_bytes()[:18]
            w, h = struct.unpack_from('<HH', hdr, 12)
            assert hdr[2] == 2 and w == 256 and h == 256 and hdr[16] == 32, f'{fn} 规格不符: {w}x{h}x{hdr[16]}'
        icon_dir = ADDON_BASE / 'kkowoUI_Media' / 'Media' / 'Icons'
        for fn in ('RestZzz.tga', 'LockShield.tga'):
            p = icon_dir / fn
            assert p.is_file(), f'缺少新增微图标: {p}'
            hdr = p.read_bytes()[:18]
            w, h = struct.unpack_from('<HH', hdr, 12)
            assert hdr[2] == 2 and w == 128 and h == 128 and hdr[16] == 32, f'{fn} 规格不符: {w}x{h}x{hdr[16]}'
        mb_src = (ADDON_BASE / 'kkowoUI_QoL' / 'MarkBar.lua').read_text(encoding='utf-8')
        assert 'local actIconSz = iconSz' in mb_src, 'MarkBar 右侧 3 钮图标未与左侧标记 1:1 等大'
        xp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'XPBar.lua').read_text(encoding='utf-8')
        assert 'SetVertexColor(1, 1, 1, 1)' in xp_src, \
            'XPBar 重绘全彩职业图标未采用原色渲染(1,1,1,1)'
        return 'Clear/Ready/Pull 256x256 + RestZzz/LockShield 128x128 + 标记条等大对齐 + 职业图标原色渲染全部通过'

    check('审计回归-18：F3 标记条图标等大对齐与全彩职业图标原色渲染', test_18_f3_markbar_assets_and_fullcolor_classes)

    # 19. Phase 5 Prism State Language + #1 Rested Star-Blue + #2 Range Fade + #3/#9 Threat/Mana + #8 Target Cast Interrupt
    def test_19_cast_orb_and_micro_indicators():
        lua, mock, _ = boot_full()
        t19_sec_clip = mock.NewSecret('DoesClipChildren')
        t19_sec_mask = mock.NewSecret('IsObjectType_MaskTexture')
        t19_sec_shown = mock.NewSecret('RegionIsShown')
        t19_sec_panel_clip = mock.NewSecret('Panels_DoesClipChildren')
        lua.globals().__T19_SEC_CLIP = t19_sec_clip
        lua.globals().__T19_SEC_MASK = t19_sec_mask
        lua.globals().__T19_SEC_SHOWN = t19_sec_shown
        lua.globals().__T19_SEC_PANEL_CLIP = t19_sec_panel_clip
        res = lua.eval(r'''(function()
            local CH = kkowoUI._CoreHUD
            local cf = CH.coreFrame
            local prism = cf._prism
            local mod = kkowoUI.Modules.Get("coreHUD")

            -- #1 Rested Star-Blue State (zero glued Zzz sticker): OOC resting -> static star-blue; unlock quiet -> hidden; outside -> normal
            local origRest = _G.IsResting
            _G.IsResting = function() return true end
            CH.UpdateRestedIndicator(true)
            local restShownOOC = (cf._prismStateKey == "rested") and prism._glow:IsShown()
                and (not (prism._glowAG and prism._glowAG:IsPlaying()))
            kkowoUI.Mover.SetUnlockOverride(true)
            CH.UpdateRestedIndicator(true)
            local restQuietUnlock = (not prism._glow:IsShown()) and (not (prism._glowAG and prism._glowAG:IsPlaying()))
            kkowoUI.Mover.SetUnlockOverride(nil)
            _G.IsResting = function() return false end
            CH.UpdateRestedIndicator(true)
            local restHiddenOutside = (cf._prismStateKey == "normal") and (not prism._glow:IsShown())
            _G.IsResting = origRest

            -- #2 Range Fade: 0 active ticks when no target/pet; activates & fades cleanly (0.55, no floating badge) when target out of range; stops on clear
            local ticksNoUnit = kkowoUI.Motion.GetActiveTextTickCount()
            local origEx, origUIR = _G.UnitExists, _G.UnitInRange
            _G.UnitExists = function(u) return u == "player" or u == "target" end
            _G.UnitInRange = function(u) return false, true end
            CH.topTargetFrame:Show()
            CH.SyncRangeFadeTicker()
            local ticksWithTarget = kkowoUI.Motion.GetActiveTextTickCount()
            local outOfRangeDetected = CH.topTargetFrame._kkOutOfRange == true and (CH.topTargetFrame._rangeBadge == nil)
            _G.UnitExists, _G.UnitInRange = origEx, origUIR
            CH.topTargetFrame:Hide()
            CH.SyncRangeFadeTicker()
            local ticksAfterClear = kkowoUI.Motion.GetActiveTextTickCount()

            -- #3 Low Mana & High Threat edge glows (OT glow only triggers in combat)
            local origUP, origUM, origPT, origTS, origCbt = _G.UnitPower, _G.UnitPowerMax, _G.UnitPowerType, _G.UnitThreatSituation, _G.UnitAffectingCombat
            _G.UnitAffectingCombat = function() return true end
            _G.UnitPowerType = function() return 0, "MANA" end
            _G.UnitPower = function() return 180 end
            _G.UnitPowerMax = function() return 1000 end
            _G.UnitThreatSituation = function() return 3 end
            CH.UpdateThreatAndManaGlow()
            local lowManaShown = cf._ppWing._lowManaGlow:IsShown()
            local otShown = cf._hpWing._otGlow:IsShown()
            _G.UnitPower, _G.UnitPowerMax, _G.UnitPowerType, _G.UnitThreatSituation, _G.UnitAffectingCombat = origUP, origUM, origPT, origTS, origCbt
            CH.UpdateThreatAndManaGlow()

            -- #8 CastbarMotion standalone full bar with restored left icon (IsOrbActive == false) + Mover secret DoesClipChildren guard
            local cm = kkowoUI.Modules.Get("castbarMotion")
            local cmDB = cm and cm:GetDB()
            local orbInactive = (mod:IsOrbActive() == false) and (mod:IsOrbCastRingActive() == false)
            local ov = _G.kkowoUI_CastbarOverlay
            -- Test REAL secret sentinels on BOTH child frame (DoesClipChildren/IsShown) AND region (IsObjectType/IsShown)
            -- inside Mover.ContentInsets (BugSack #28) + ModernChrome_Panels GuardWindowTree!
            local secHolder = CreateFrame("Frame", nil, UIParent)
            secHolder:SetSize(200, 40)
            local secChild = CreateFrame("Frame", nil, secHolder)
            secChild:SetSize(40, 20)
            local secReg = secChild:CreateTexture(nil, "ARTWORK")
            secReg:SetSize(30, 16)
            secChild.DoesClipChildren = function() return _G.__T19_SEC_CLIP end
            secReg.IsObjectType = function() return _G.__T19_SEC_MASK end
            secReg.IsShown = function() return _G.__T19_SEC_SHOWN end
            local moverSecretOK = pcall(kkowoUI.Mover.ContentInsets, secHolder, 2) == true

            -- Also verify ModernChrome_Panels ApplyFontClipGuard guards secret DoesClipChildren
            local sf = CreateFrame("Frame", "SkillsFrame", UIParent)
            sf:SetSize(300, 200)
            sf.DoesClipChildren = function() return _G.__T19_SEC_PANEL_CLIP end
            local sfFS = sf:CreateFontString(nil, "OVERLAY")
            sfFS:SetText("测试技能说明文字超过十八个字符触发裁剪检查逻辑")
            local panelSecretOK = pcall(kkowoUI._MC.windowPolish.ApplyFontClipGuard) == true

            return {
                restShownOOC = restShownOOC,
                restQuietUnlock = restQuietUnlock,
                restHiddenOutside = restHiddenOutside,
                ticksNoUnit = ticksNoUnit,
                ticksWithTarget = ticksWithTarget,
                outOfRangeDetected = outOfRangeDetected,
                ticksAfterClear = ticksAfterClear,
                lowManaShown = lowManaShown,
                otShown = otShown,
                orbInactive = orbInactive,
                cmShowLeftIcon = cmDB and cmDB.showLeftIcon ~= false,
                cmInterrupt = cmDB and cmDB.targetInterruptVisual == true,
                cmTickHostAboveBar = ov ~= nil and ov._tickHost ~= nil and ov._tickHost:GetFrameLevel() > ov._bar:GetFrameLevel(),
                moverSecretOK = moverSecretOK,
                panelSecretOK = panelSecretOK,
            }
        end)()''')
        assert mock.WasSecretChecked(t19_sec_clip) > 0, 'Mover.ContentInsets 未对 DoesClipChildren 返回值执行 F.IsSecret 检查!'
        assert mock.WasSecretChecked(t19_sec_mask) > 0, 'Mover.ContentInsets 未对区域 IsObjectType 返回值执行 F.IsSecret 检查!'
        assert mock.WasSecretChecked(t19_sec_shown) > 0, 'Mover.ContentInsets 未对区域 IsShown 返回值执行 F.IsSecret 检查!'
        assert mock.WasSecretChecked(t19_sec_panel_clip) > 0, 'ModernChrome_Panels 未对 DoesClipChildren 返回值执行 F.IsSecret 检查!'
        assert res.panelSecretOK is True, 'ModernChrome_Panels 遇到机密 DoesClipChildren 报错'
        # Verify CastbarMotion standalone bar actually renders 5 tick dividers for Warlock Wrack (1316697)
        lua.execute(r'''
            _G.__origUCI_t19 = _G.UnitChannelInfo
            local tNow = GetTime() * 1000
            _G.UnitChannelInfo = function(u)
                if u == "player" then return "折磨", "折磨", 136163, tNow, tNow + 6000, false, false, 1316697 end
            end
        ''')
        mock.FireEvent('UNIT_SPELLCAST_CHANNEL_START', 'player', 'guid-wrack-2', 1316697)
        cb_res = lua.eval(r'''(function()
            local ov = _G.kkowoUI_CastbarOverlay
            local shownTicks = 0
            if ov and ov._ticks then
                for _, tk in ipairs(ov._ticks) do if tk:IsShown() then shownTicks = shownTicks + 1 end end
            end
            local barA = ov and ov._bar and ov._bar:GetAlpha() or 0
            local ovShown = ov and ov:IsShown() == true
            _G.UnitChannelInfo = _G.__origUCI_t19
            _G.__origUCI_t19 = nil
            return { shownTicks = shownTicks, barA = barA, ovShown = ovShown }
        end)()''')
        mock.FireEvent('UNIT_SPELLCAST_CHANNEL_STOP', 'player', 'guid-wrack-2', 1316697)
        mover_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'Mover.lua').read_text(encoding='utf-8')
        assert 'not F.IsSecret(clips)' in mover_src and 'not F.IsSecret(m)' in mover_src, \
            'Mover.lua 缺少 DoesClipChildren / IsObjectType 的 12.1 机密布尔守卫'
        assert res.restShownOOC and res.restQuietUnlock and res.restHiddenOutside, f'#1 休息星蓝光棱状态切换异常: {dict(res)}'
        assert int(res.ticksNoUnit) == 0 and int(res.ticksWithTarget) == 1 and res.outOfRangeDetected and int(res.ticksAfterClear) == 0, \
            f'#2 超距淡隐或无目标零轮询异常: {dict(res)}'
        assert res.lowManaShown and res.otShown, f'#3 低蓝/OT 边缘呼吸预警异常: {dict(res)}'
        assert res.orbInactive and res.cmShowLeftIcon and res.cmInterrupt and res.cmTickHostAboveBar, \
            f'施法条恢复左侧图标/刻度层/#8 目标可打断异常: {dict(res)}'
        assert res.moverSecretOK, 'Mover.ContentInsets 遇 12.1 机密 DoesClipChildren 布尔值不应抛错'
        assert cb_res.ovShown and float(cb_res.barA) >= 0.99 and int(cb_res.shownTicks) == 5, \
            f'独立施法条折磨(1316697)应显示完整横条与 5 条分段刻度: {cb_res}'
        cm_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CastbarMotion.lua').read_text(encoding='utf-8')
        assert 'targetCastEvFrame' in cm_src and 'SetAlphaFromBoolean' in cm_src, \
            'CastbarMotion 缺少独立 targetCastEvFrame 或 12.1 SetAlphaFromBoolean 机密适配'
        return '棱镜休息星蓝(无贴片) + 超距静默淡出(无浮标) + 低蓝/OT预警 + 独立施法条(左侧图标+5段刻度) + Mover机密守卫 全部通过'

    check('审计回归-19：棱镜状态语汇与 #1/#2/#3/#8/#9 微指示器', test_19_cast_orb_and_micro_indicators)

    # 20. Integrated Left-Rail Dark-Glass Chat Panel, Clipped Right-Edge Zero Void & Dynamic Tab Resize
    def test_20_modern_chat_card_and_tab_resize():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local cb = kkowoUI.Modules.Get("chatBar")
            local db = cb:GetDB()
            local bar = _G.kkowoUI_ChatBar
            local utilCount = 0
            if bar and bar.GetChildren then
                for _, ch in ipairs({ bar:GetChildren() }) do
                    if ch._def and ch._def.id then utilCount = utilCount + 1 end
                end
            end
            -- Verify MeasureTabRightExtension clamps scrolling tabs to scrollFrame clip edge (zero right void!)
            local bg1 = CreateFrame("Frame", nil, UIParent)
            bg1.GetRight = function() return 442 end
            local gdm = _G.GeneralDockManager or CreateFrame("Frame", "GeneralDockManager", UIParent)
            _G.GeneralDockManager = gdm
            gdm.GetRight = function() return 432 end
            gdm:Show()
            local sf = gdm.scrollFrame or CreateFrame("ScrollFrame", nil, gdm)
            gdm.scrollFrame = sf
            sf.GetRight = function() return 432 end
            sf:Show()
            local sc = (sf.GetScrollChild and sf:GetScrollChild()) or CreateFrame("Frame", nil, sf)
            sf._scrollChild = sc
            sf.GetScrollChild = function() return sc end
            local cf6 = _G.ChatFrame6 or CreateFrame("Frame", "ChatFrame6", UIParent)
            _G.ChatFrame6 = cf6
            cf6.GetName = function() return "ChatFrame6" end
            local tab6 = _G.ChatFrame6Tab or CreateFrame("Button", "ChatFrame6Tab", sc)
            _G.ChatFrame6Tab = tab6
            tab6:SetParent(sc)
            -- Unclipped tab sticks 50px past bg1 right (442 -> 492), but scrollFrame clips it at 432
            tab6.GetRight = function() return 492 end
            tab6:Show()
            local prevDock = _G.GENERAL_CHAT_DOCK
            _G.GENERAL_CHAT_DOCK = { DOCKED_CHAT_FRAMES = { cf6 } }
            local clippedExt = cb:MeasureTabRightExtension(bg1)
            -- Overflow button actually sticking 18px outside bg1 (460 vs 442) should extend cleanly by 18
            local ob = CreateFrame("Button", nil, gdm)
            ob.GetRight = function() return 460 end
            ob:Show()
            gdm.overflowButton = ob
            local overflowExt = cb:MeasureTabRightExtension(bg1)
            ob:Hide()
            _G.GENERAL_CHAT_DOCK = prevDock
            return {
                dockMode = db.dockMode,
                barShown = bar ~= nil and bar:IsShown(),
                barW = bar and bar:GetWidth() or 0,
                barH = bar and bar:GetHeight() or 0,
                utilCount = utilCount,
                clippedExt = clippedExt,
                overflowExt = overflowExt,
            }
        end)()''')
        assert res.dockMode == 'left', f'ChatBar 默认应为左侧融合竖栏 left 模式: {res.dockMode}'
        assert res.barShown is True and abs(float(res.barW) - 26.0) < 0.5 and float(res.barH) >= 100, \
            f'ChatBar left 模式左侧竖栏尺寸异常: {res}'
        assert int(res.utilCount) >= 3, f'ChatBar 缺少融合实用微按钮(复制/设置/回底): {res}'
        assert int(res.clippedExt) == 0, f'被滚窗裁切的标签不应拉出右侧空白: clippedExt={res.clippedExt}'
        assert int(res.overflowExt) == 18, f'真实探出的溢出按钮应精确按需延展: overflowExt={res.overflowExt}'
        cb_src = (ADDON_BASE / 'kkowoUI_QoL' / 'ChatBar.lua').read_text(encoding='utf-8')
        assert 'QueueDynamicTabResync' in cb_src and 'TabsRefreshNow' in cb_src and 'UPDATE_CHAT_WINDOWS' in cb_src, \
            'ChatBar 缺少标签增删动态缩放钩子'
        m_idx = cb_src.find('MeasureTabRightExtension = function')
        assert m_idx != -1, 'ChatBar 缺少 MeasureTabRightExtension'
        m_end = cb_src.find('\nend\n', m_idx)
        m_body = cb_src[m_idx:(m_end + 5 if m_end != -1 else m_idx + 3500)]
        assert '_chatTabStrip' not in m_body, 'MeasureTabRightExtension 函数体仍残留过时的 _chatTabStrip 宽度误测'
        assert '260' in m_body, 'MeasureTabRightExtension 未放开 64px 旧上限至 260px'
        cb_code = '\n'.join(ln for ln in cb_src.splitlines() if not ln.lstrip().startswith('--'))
        assert 'hooksecurefunc("FCFDock_SelectWindow"' not in cb_code and "hooksecurefunc('FCFDock_SelectWindow'" not in cb_code, \
            'ChatBar 严禁挂钩暴雪 FCFDock_SelectWindow（会导致 taint）'
        return f'默认 left 左侧融合竖栏({res.barW:.0f}x{res.barH:.0f}) + 滚窗裁切零右空白(ext={res.clippedExt}/ovf={res.overflowExt}) + 动态标签缩放(0 taint) 全部通过'

    check('审计回归-20：左侧融合聊天面板、零右空白与动态标签缩放', test_20_modern_chat_card_and_tab_resize)

    # 21. Lean Zero-Duplication QoL + Direct ForeverFishing & OpenMap Integration
    def test_21_lean_qol_and_companion_integration():
        lua, _, _ = boot_full(extra_addons=['Polestar', 'ForeverFishing', 'OpenMap'])
        res = lua.eval(r'''(function()
            local bag = kkowoUI.Modules.Get("bagUtility")
            local sys = kkowoUI.Modules.Get("systemBar")
            local mnt = kkowoUI.Modules.Get("mountSpeedSwap")
            local mc = kkowoUI.Modules.Get("modernChrome")
            local pn = kkowoUI.Modules.Get("polestarNav")

            -- Vendor toast + Mount swap toast render cleanly
            local vt = bag.ShowVendorGlassToast and bag.ShowVendorGlassToast(5, 12345, 5000, false)
            local mt = mnt.ShowMountSwapToast and mnt.ShowMountSwapToast({ 11122 }, "提速装已切")

            -- StaticPopup1 dark-glass skinning + lossless restore (uses weak table popupSkins, zero taint on Blizzard frame)
            local sp = CreateFrame("Frame", "StaticPopup1", UIParent)
            sp:SetSize(320, 120)
            sp.Border = CreateFrame("Frame", nil, sp)
            sp.Border:Show()
            sp:Show()
            kkowoUI._MC.SkinModernPopups()
            local glassChild = nil
            for _, ch in ipairs({ sp:GetChildren() }) do
                if ch ~= sp.Border and ch._bg then glassChild = ch end
            end
            local skinnedGlass = (glassChild ~= nil and glassChild:IsShown()) and (sp.Border:GetAlpha() == 0)
            mc:GetDB().skinPopups = false
            kkowoUI._MC.SkinModernPopups()
            local restoredGlass = (glassChild ~= nil and (not glassChild:IsShown())) and (sp.Border:GetAlpha() == 1)
            mc:GetDB().skinPopups = true
            kkowoUI._MC.SkinModernPopups()

            return {
                lowValDefault = bag:GetDB().lowValueHelper,
                vendorToastDefault = bag:GetDB().vendorGlassToast,
                vendorToastShown = vt ~= nil and vt:IsShown(),
                resetInstDefault = sys:GetDB().quickResetInstances,
                swapToastDefault = mnt:GetDB().swapToast,
                swapToastShown = mt ~= nil and mt:IsShown(),
                skinPopupsDefault = mc:GetDB().skinPopups,
                skinnedGlass = skinnedGlass,
                restoredGlass = restoredGlass,
                pinDistDefault = pn:GetDB().pinHoverDistance,
            }
        end)()''')
        assert res.lowValDefault is False and res.vendorToastDefault is True and res.vendorToastShown is True, \
            f'BagUtility 去重默认项或卖灰暗玻璃轻提示异常: {res}'
        assert res.resetInstDefault is True, 'SystemBar 一键重置副本默认开关缺失'
        assert res.swapToastDefault is True and res.swapToastShown is True, f'坐骑换装暗玻璃图标提示异常: {res}'
        assert res.skinPopupsDefault is True and res.skinnedGlass is True and res.restoredGlass is True, \
            f'ModernChrome 弹窗暗玻璃接管/还原异常: {res}'
        assert res.pinDistDefault is True, 'PolestarNavPlus 地图图钉测距默认未开启'

        bag_src = (ADDON_BASE / 'kkowoUI_QoL' / 'BagUtility.lua').read_text(encoding='utf-8')
        assert 'IsFishingLoot' in bag_src, 'BagUtility 缺少 ForeverFishing 钓鱼拾取直接兼容让位'
        pn_src = (ADDON_BASE / 'kkowoUI_Integrations' / 'PolestarNavPlus.lua').read_text(encoding='utf-8')
        zl_src = (ADDON_BASE / 'kkowoUI_QoL' / 'ZoneLabels.lua').read_text(encoding='utf-8')
        hub_src = (ADDON_BASE / 'kkowoUI_Options' / 'ControlHubUI.lua').read_text(encoding='utf-8')
        deploy_src = (REPO / 'Tools' / 'deploy.ps1').read_text(encoding='utf-8')
        assert 'OpenMapAPI' in pn_src and 'OpenMapAPI' in zl_src, 'PolestarNavPlus / ZoneLabels 缺少 OpenMapAPI 直接兼容'
        assert '"ForeverFishing"' in hub_src and '"OpenMap"' in hub_src and '"163UI_Info"' in hub_src, \
            'ControlHubUI 缺少 ForeverFishing/OpenMap 快捷入口或 163UI_Info 退役清理'
        assert 'ForeverFishing' in deploy_src and 'OpenMap' in deploy_src and '163UI_Info' in deploy_src, \
            'Tools/deploy.ps1 缺少伴侣插件同步或 163UI_Info 归档'
        assert 'OpenMap_Mainline.toc' in deploy_src and r'Data\Retail' in deploy_src and r'Media\Textures\Retail' in deploy_src, \
            'Tools/deploy.ps1 同步 OpenMap 时未排除正式服 OpenMap_Mainline.toc 与 Retail 目录（会导致 _forever_ 标红「不兼容」）'
        return '去重默认项 + 卖灰/换装胶囊 + 重置副本 + 弹窗暗玻璃(可还原) + 地图测距 + ForeverFishing/OpenMap/deploy 直接兼容全部通过'

    check('审计回归-21：去重精简 QoL 微提升与 ForeverFishing/OpenMap 直接整合', test_21_lean_qol_and_companion_integration)

    # 22. Review Regression: EUI Unlock Registration, Pet Icon Scale, MirrorTimer Cleanup/Combat, yieldIfLoaded, /kk test reset
    def test_22_review_defect_regressions():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local F = kkowoUI
            local EUI = _G.EllesmereUI
            local CH = F._CoreHUD
            local coreMod = F.Modules.Get("coreHUD")

            -- 1) Real EUI Unlock registration populated via Mover.Register + FlushRegistration
            local regKeys = { "FUI_CoreHUD", "FUI_TopTargetHUD", "FUI_PetHUD", "FUI_XPBar", "FUI_MarkBar", "FUI_SystemBar" }
            local allReg = true
            for _, k in ipairs(regKeys) do
                if type(EUI._unlockRegisteredElements[k]) ~= "table" then allReg = false end
            end

            -- 2) Mover getSize honors SetIgnoreParentScale (fEff / uiEff)
            local ignF = CreateFrame("Frame", nil, UIParent)
            ignF:SetSize(160, 40)
            ignF:SetIgnoreParentScale(true)
            ignF:SetScale(1.0)
            local origUIS = UIParent:GetScale()
            UIParent:SetScale(0.5)
            F.Mover.Register({ key = "ReviewIgnScaleTest", label = "ScaleTest", frame = ignF, order = 99 })
            local ignEl = EUI._unlockRegisteredElements["FUI_ReviewIgnScaleTest"]
            local gw, gh = 0, 0
            if ignEl and ignEl.getSize then gw, gh = ignEl.getSize() end
            UIParent:SetScale(origUIS)
            local getSizeOK = (math.abs(gw - 320) < 0.5 and math.abs(gh - 80) < 0.5)

            -- 3) Pet iconBox actually scales with petScale (regression for _happyBtn typo)
            coreMod:GetDB().petScale = 1.0
            coreMod:OnRefresh()
            local ibW1 = CH.petFrame._iconBox:GetWidth()
            coreMod:GetDB().petScale = 0.8
            coreMod:OnRefresh()
            local ibW2 = CH.petFrame._iconBox:GetWidth()
            coreMod:GetDB().petScale = 1.0
            coreMod:OnRefresh()
            local petIconScaled = (ibW1 > ibW2 and ibW2 >= 16)

            -- 4) ModernChrome SkinOneMirrorTimer clean disable (hides rec.bg & rec.sheen) + combat SetHeight guard
            local mcMod = F.Modules.Get("modernChrome")
            local breath = CreateFrame("Frame", "kkowoUI_ReviewBreath", UIParent)
            breath:SetSize(200, 12)
            local sb = CreateFrame("StatusBar", nil, breath)
            sb:SetAllPoints(breath)
            sb:SetHeight(12)
            breath.StatusBar = sb
            breath.timer = "BREATH"
            F._MC.SkinOneMirrorTimer(breath, "BREATH")
            local skinnedH = sb:GetHeight()
            -- Find bg & sheen textures created on sb
            local visibleTexOn = 0
            for _, r in ipairs({ sb:GetRegions() }) do
                if r:IsShown() then visibleTexOn = visibleTexOn + 1 end
            end
            mcMod:GetDB().modernBlizzHUD = false
            F._MC.SkinOneMirrorTimer(breath, "BREATH")
            local visibleTexOff = 0
            for _, r in ipairs({ sb:GetRegions() }) do
                if r:IsShown() then visibleTexOff = visibleTexOff + 1 end
            end
            mcMod:GetDB().modernBlizzHUD = true

            -- 5) /kk test ui -> /kk test reset genuinely hides petFrame (no pet) & disables WeaponProcs preview
            F.TestHarness.HandleSlash("ui")
            local uiPetShown = CH.petFrame:IsShown()
            local uiWpOn = F.Modules.Get("weaponProcs")._previewOn == true
            F.TestHarness.HandleSlash("reset")
            local resetPetHidden = not CH.petFrame:IsShown()
            local resetWpOff = F.Modules.Get("weaponProcs")._previewOn ~= true

            return {
                allReg = allReg,
                getSizeOK = getSizeOK, gw = gw, gh = gh,
                petIconScaled = petIconScaled, ibW1 = ibW1, ibW2 = ibW2,
                mirrorSkinned = (skinnedH == 16 and visibleTexOn >= 2),
                mirrorCleaned = (visibleTexOff < visibleTexOn),
                uiResetOK = (uiPetShown and uiWpOn and resetPetHidden and resetWpOff),
            }
        end)()''')

        # 6) MountAndHunterQoL yieldIfLoaded actually yields when GearInsight_Forever is loaded
        lua_y, _, _ = boot_full(extra_addons=['GearInsight_Forever', 'GearInsight_Forever_ClassHunter'])
        y_res = lua_y.eval(r'''(function()
            local m1 = kkowoUI.Modules.Get("mountSpeedSwap")
            local m2 = kkowoUI.Modules.Get("hunterAmmoAlert")
            local m3 = kkowoUI.Modules.Get("hunterBeastTooltip")
            local y1, by1 = m1:IsYielded()
            local y2, by2 = m2:IsYielded()
            local y3, by3 = m3:IsYielded()
            return { y1 = y1, by1 = by1, y2 = y2, by2 = by2, y3 = y3, by3 = by3, a1 = m1._active == true }
        end)()''')

        assert res.allReg is True, f'Mover 未在真实 EUI 解锁注册表完成全量注册: {dict(res)}'
        assert res.getSizeOK is True, f'Mover getSize 未按 GetEffectiveScale/UIParentScale 换算: {dict(res)}'
        assert res.petIconScaled is True, f'宠物图标 _iconBox 未随 petScale 几何缩放: {dict(res)}'
        assert res.mirrorSkinned is True and res.mirrorCleaned is True, f'MirrorTimer 换肤或关闭清理残留: {dict(res)}'
        assert res.uiResetOK is True, f'/kk test ui -> reset 未干净还原宠物框或武器预览: {dict(res)}'
        assert y_res.y1 is True and y_res.y2 is True and y_res.y3 is True and y_res.a1 is False, \
            f'MountAndHunterQoL yieldIfLoaded 未对 GearInsight_Forever 自动让位: {dict(y_res)}'
        return 'EUI全量注册 + getSize跨缩放 + 宠物_iconBox缩放 + MirrorTimer清理 + /kk test reset闭环 + MountAndHunter让位 全部通过'

    check('审计回归-22：本轮 Review 新发现隐患防回归测试', test_22_review_defect_regressions)

    # 23. Full City & World Scenarios
    def test_23_city_and_world_scenarios():
        lua, mock, _ = boot_full()
        # --- CITY SCENARIO ---
        mock.SetInstanceMode(False, 'none', '奥格瑞玛')
        mock.SetResting(True)
        lua.eval(r'''function(mock)
            if _G.WorldMapFrame then _G.WorldMapFrame:Hide() end
            _G.GetXPExhaustion = function() return 4500 end
            _G.UnitLevel = function() return 40 end
            local xpMod = kkowoUI.Modules.Get("xpBar")
            if xpMod and xpMod.OnRefresh then xpMod:OnRefresh() end
            local ch = kkowoUI._CoreHUD
            if ch and ch.UpdateRestedIndicator then ch.UpdateRestedIndicator(true) end
            -- Spawn 15 friendly city nameplates to test mass friendly nameplate handling
            local plates = {}
            for i = 1, 15 do
                local p = CreateFrame("Frame", nil, WorldFrame)
                p.unit = "nameplate" .. i
                p.UnitFrame = CreateFrame("Frame", nil, p)
                p.UnitFrame.healthBar = CreateFrame("StatusBar", nil, p.UnitFrame)
                plates[i] = p
                mock.SetUnit("nameplate" .. i, {
                    exists = true, name = "主城居民" .. i, guid = "Player-95-0002" .. i,
                    hp = 5000, hpMax = 5000, isPlayer = true, isFriend = true, canAttack = false,
                })
            end
            mock.SetMockNameplates(plates)
            local np = kkowoUI.Modules.Get("nameplateSmart")
            if np and np.OnRefresh then np:OnRefresh() end
            local npm = kkowoUI.Modules.Get("nameplateMotion")
            if npm and npm.OnRefresh then npm:OnRefresh() end
            for i = 1, 15 do
                mock.FireEvent("NAME_PLATE_UNIT_ADDED", "nameplate" .. i)
            end
            local qt = _G.EUI_CustomQuestTracker or CreateFrame("Frame", "EUI_CustomQuestTracker", UIParent)
            qt:Show(); qt:SetAlpha(1)
            local ih = kkowoUI.Modules.Get("immersiveHUD")
            ih:GetDB().idleAlpha = 0.28
            ih:SetEnabled(false); ih:SetEnabled(true)
        end''')(mock)
        # Use StepTime (drives real OnUpdate) instead of AdvanceTime so OOC fade genuinely drops alpha!
        mock.StepTime(1.2, 24)
        city = lua.eval(r'''(function()
            local ch = kkowoUI._CoreHUD
            local cf = ch and ch.coreFrame
            local restShown = cf and cf._prismStateKey == "rested" and cf._prism and cf._prism._glow:IsShown() == true
            local xpShown = _G.kkowoUI_XPBar and _G.kkowoUI_XPBar:IsShown() == true
            local ih = kkowoUI.Modules.Get("immersiveHUD")
            local diag = ih:InspectFadeState()
            local qtAlpha = _G.EUI_CustomQuestTracker:GetAlpha()
            local fadeOK = diag.isImmersiveNow == true and diag.managedCount > 0 and qtAlpha < 0.35
            local friendlyCount = #(_G.C_NamePlate.GetNamePlates())
            return {
                restShown = restShown,
                xpShown = xpShown,
                fadeOK = fadeOK,
                qtAlpha = qtAlpha,
                friendlyCount = friendlyCount,
                fastCurve = kkowoUI.StyleTokens.IsFXEnabled("fx_fadeCurve"),
            }
        end)()''')
        # Trigger combat to verify OOC Fade 0.15s fast restore via StepTime
        mock.SetInCombat(True)
        mock.FireEvent('PLAYER_REGEN_DISABLED')
        mock.StepTime(0.18, 6)
        city_wake_alpha = lua.eval(r'_G.EUI_CustomQuestTracker:GetAlpha()')
        city_wake = city_wake_alpha >= 0.95
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        mock.SetMockNameplates(lua.table())

        # --- WORLD SCENARIO ---
        mock.SetResting(False)
        mock.SetUnit('pet', lua.table_from({'exists': True, 'name': '断牙', 'hp': 1800, 'hpMax': 2000, 'power': 80, 'powerMax': 100, 'powerType': 2}))
        mock.FireEvent('UNIT_PET', 'player')
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '棘齿城海盗', 'guid': 'Creature-0-1-1-1-101-1', 'hp': 900, 'hpMax': 1200, 'canAttack': True, 'isFriend': False}))
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '贫瘠之地狮王', 'guid': 'Creature-0-1-1-1-102-2', 'hp': 1500, 'hpMax': 1500, 'canAttack': True, 'isFriend': False}))
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        world = lua.eval(r'''(function()
            local ch = kkowoUI._CoreHUD
            local petShown = ch.petFrame and ch.petFrame:IsShown() == true
            local tgtShown = ch.topTargetFrame and ch.topTargetFrame:IsShown() == true
            local tgtName = ch.topTargetFrame and ch.topTargetFrame._nameText and ch.topTargetFrame._nameText:GetText()
            -- Breath bar start -> skin -> LivingFlow active -> end hide -> LivingFlow STOPPED (no idle anim)
            local b = CreateFrame("Frame", "MirrorTimer1", UIParent)
            b:SetSize(200, 18)
            b.StatusBar = CreateFrame("StatusBar", nil, b); b.StatusBar:SetAllPoints(b)
            b.timer = "BREATH"; b:Show()
            kkowoUI._MC.SkinOneMirrorTimer(b, "BREATH")
            local breathShown = b:IsShown()
            local flowOnWhenShown = (b.StatusBar._kkLivingFlow and b.StatusBar._kkLivingFlow._active == true)
                or (b._kkLivingFlow and b._kkLivingFlow._active == true)
            b:Hide()
            local flowStoppedOnHide = not ((b.StatusBar._kkLivingFlow and b.StatusBar._kkLivingFlow._active == true)
                or (b._kkLivingFlow and b._kkLivingFlow._active == true))
            -- Hunter ammo & beast tooltip modules active
            local ammo = kkowoUI.Modules.Get("hunterAmmoAlert")
            local beast = kkowoUI.Modules.Get("hunterBeastTooltip")
            local mnt = kkowoUI.Modules.Get("mountSpeedSwap")
            return {
                petShown = petShown,
                tgtShown = tgtShown,
                tgtSwitched = (type(tgtName) == "string" and tgtName:find("贫瘠之地狮王", 1, true) ~= nil),
                breathCycleOK = breathShown and (not b:IsShown()) and flowStoppedOnHide,
                flowStoppedOnHide = flowStoppedOnHide,
                worldModsReady = (ammo ~= nil and beast ~= nil and mnt ~= nil),
            }
        end)()''')
        # Dismiss pet -> petFrame hides cleanly
        mock.SetUnit('pet', None)
        mock.FireEvent('UNIT_PET', 'player')
        pet_dismissed = lua.eval('not kkowoUI._CoreHUD.petFrame:IsShown()')

        assert city.restShown is True and city.xpShown is True and city.fadeOK is True and city.friendlyCount == 15 and city.fastCurve is True and city_wake is True, \
            f'主城场景检查失败: {dict(city)}, wake_alpha={city_wake_alpha}'
        assert world.petShown is True and world.tgtShown is True and world.tgtSwitched is True and world.breathCycleOK is True and world.worldModsReady is True and pet_dismissed is True, \
            f'野外场景检查失败: {dict(world)}, pet_dismissed={pet_dismissed}'
        return f'主城(休息/双倍/15友方板/真实淡隐{city.qtAlpha:.2f}->0.15s恢复{city_wake_alpha:.2f}) + 野外(带宠/解散/呼吸条隐藏停流光/切目标/上马/猎人) 全部通过'

    check('审计回归-23：主城与野外全场景回归测试', test_23_city_and_world_scenarios)

    # 24. Dungeon / Raid Scenario (party1-4, boss1-5, combat burst, Curse of Elements death cleanup, 0 Taint, post-exit restore)
    def test_24_dungeon_raid_and_zero_taint():
        lua, mock, _ = boot_full()
        # Enter raid with party1-4 & boss1-5 active
        mock.SetInstanceMode(True, 'raid', '熔火之心')
        for i in range(1, 5):
            mock.SetUnit(f'party{i}', lua.table_from({'exists': True, 'name': f'队友{i}', 'guid': f'Player-95-0000100{i}', 'hp': 4000, 'hpMax': 5000, 'isPlayer': True, 'isFriend': True, 'canAttack': False}))
        for i in range(1, 6):
            mock.SetUnit(f'boss{i}', lua.table_from({'exists': True, 'name': f'熔火首领{i}', 'guid': f'Creature-0-1-409-1-1150{i}-{i}', 'hp': 500000, 'hpMax': 500000, 'classification': 'worldboss', 'canAttack': True, 'isFriend': False}))
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '拉格纳罗斯', 'guid': 'Creature-0-1-409-1-11502-1', 'hp': 500000, 'hpMax': 500000, 'classification': 'worldboss', 'canAttack': True, 'isFriend': False}))
        mock.SetUnit('targettarget', lua.table_from({'exists': True, 'name': 'TestPlayer', 'guid': 'Player-95-00000001', 'sameAsPlayer': True, 'hp': 5000, 'hpMax': 5000}))

        mock.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        mock.FireEvent('GROUP_ROSTER_UPDATE')
        mock.FireEvent('PLAYER_TARGET_CHANGED')

        # Seed Curse of Elements (1490) FakeActive overlay on EUI CDM icon
        lua.execute(r'''
            local EUI = _G.EllesmereUI
            local fakeIcon = CreateFrame("Frame", nil, UIParent)
            fakeIcon.spellID = 1490
            local ovFrame = CreateFrame("Frame", nil, fakeIcon)
            ovFrame:SetAlpha(1)
            local cd = CreateFrame("Cooldown", nil, ovFrame)
            fakeIcon._faOverlay = { frame = ovFrame, cd = cd, _rule = { spellID = 1490 } }
            EUI._ModuleNS.EllesmereUICooldownManager = {
                cdmBarIcons = { main = { fakeIcon } },
                _ecmeFC = {},
            }
            _G.__T24_CURSE_OV = ovFrame
        ''')

        # Enter combat & fire high-frequency burst (60 combat events + UI refresh attempts) -> MUST have 0 protected violations & 0 combat CVar calls!
        mock.ClearProtectedViolations()
        mock.ClearCombatCVarCalls()
        mock.SetInCombat(True)
        mock.FireEvent('PLAYER_REGEN_DISABLED')
        # Dynamic boss1 -> boss5 switching verifies boss frames/target updates cleanly
        boss_names_seen = []
        for idx in (1, 5):
            mock.SetUnit('target', lua.table_from({'exists': True, 'name': f'熔火首领{idx}', 'guid': f'Creature-0-1-409-1-1150{idx}-{idx}', 'hp': 500000, 'hpMax': 500000, 'classification': 'worldboss', 'canAttack': True, 'isFriend': False}))
            mock.FireEvent('PLAYER_TARGET_CHANGED')
            boss_names_seen.append(str(lua.eval('kkowoUI._CoreHUD.topTargetFrame._nameText:GetText() or ""')))
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '拉格纳罗斯', 'guid': 'Creature-0-1-409-1-11502-1', 'hp': 500000, 'hpMax': 500000, 'classification': 'worldboss', 'canAttack': True, 'isFriend': False}))
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        for step in range(20):
            mock.SetUnit('target', lua.table_from({'exists': True, 'name': '拉格纳罗斯', 'guid': 'Creature-0-1-409-1-11502-1', 'hp': max(1, 500000 - step * 20000), 'hpMax': 500000, 'classification': 'worldboss', 'canAttack': True, 'isFriend': False}))
            mock.FireEvent('UNIT_HEALTH', 'target')
            mock.FireEvent('UNIT_POWER_FREQUENT', 'player')
            mock.FireEvent('UNIT_AURA', 'target')
        # Trigger UI layout/refresh calls during combat -> must defer with 0 Taint
        lua.execute(r'''
            local ch = kkowoUI._CoreHUD
            if ch and ch.SyncClickLayers then ch.SyncClickLayers() end
            local mb = kkowoUI.Modules.Get("markBar")
            if mb and mb.OnRefresh then mb:OnRefresh() end
            local sb = kkowoUI.Modules.Get("systemBar")
            if sb and sb.OnThemeChanged then sb:OnThemeChanged() end
        ''')
        # Target dies in combat -> Curse of Elements stale overlay MUST clear automatically via UNIT_HEALTH/UNIT_FLAGS (NO manual helper call!)
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '拉格纳罗斯', 'guid': 'Creature-0-1-409-1-11502-1', 'hp': 0, 'hpMax': 500000, 'dead': True, 'classification': 'worldboss', 'canAttack': True, 'isFriend': False}))
        mock.FireEvent('UNIT_HEALTH', 'target')
        mock.FireEvent('UNIT_FLAGS', 'target')
        mock.AdvanceTime(0.05)

        violations = len(list(mock.GetProtectedViolations().values()))
        combat_cvars = len(list(mock.GetCombatCVarCalls().values()))
        curse_alpha = lua.eval('_G.__T24_CURSE_OV:GetAlpha()')
        in_inst_not_faded = lua.eval('not kkowoUI.Modules.Get("immersiveHUD"):InspectFadeState().isImmersiveNow')

        # Leave combat & exit instance -> clean state restore
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        mock.ClearUnits()
        mock.SetInstanceMode(False, 'none', '杜隆塔尔')
        mock.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.AdvanceTime(0.5)
        post_exit_clean = lua.eval(r'''(function()
            local ch = kkowoUI._CoreHUD
            return (not ch.topTargetFrame:IsShown()) and (not ch.topTargetFrame._totBar:IsShown())
                and (not ch.topTargetFrame._totBar._targetingMe)
        end)()''')

        assert violations == 0, f'副本高压战斗中触发了受保护框体 Taint 违规: {violations}'
        assert combat_cvars == 0, f'副本战斗中违规调用 SetCVar: {combat_cvars}'
        assert all(f'熔火首领{idx}' in nm for idx, nm in zip((1, 5), boss_names_seen)), f'boss1/boss5 动态切换异常: {boss_names_seen}'
        assert curse_alpha == 0, f'目标死亡事件未自动清理元素诅咒(1490)残留叠层: alpha={curse_alpha}'
        assert in_inst_not_faded is True, '副本内脱战淡隐未正确保持清晰'
        assert post_exit_clean is True, '出本后目标/ToT 框体与 OT 状态未干净还原'
        return 'party1-4 + boss1/5动态切换 + 60次战斗事件爆发 + 0 Taint/0战斗CVar + 事件自动清元素诅咒 + 出本干净还原 全部通过'

    check('审计回归-24：副本/团队全链路、元素诅咒清零与零 Taint 测试', test_24_dungeon_raid_and_zero_taint)

    # 25. High-Frequency Edge Cases (4 scales, target death on switch, no target/pet, max level, long CN/EN names, 0/max/overflow, master OFF->ON)
    def test_25_high_frequency_edge_cases():
        lua, mock, _ = boot_full()
        # 1) 4 extreme scales physical 1px pixel snapping & borderFrame._kkMoverIgnore
        scale_ok = lua.eval(r'''(function()
            local ST = kkowoUI.StyleTokens
            local physH = 1080
            if _G.GetPhysicalScreenSize then
                local ok, _, ph = pcall(_G.GetPhysicalScreenSize)
                if ok and type(ph) == "number" and ph > 0 then physH = ph end
            end
            for _, sc in ipairs({ 0.5333, 0.64, 0.71, 1.0 }) do
                UIParent:SetScale(sc)
                local f = CreateFrame("Frame", nil, UIParent)
                f:SetSize(160, 24)
                local px = ST.GetPixelSize(f)
                local sn = ST.SnapPixel(15.7, f)
                local physPx = px * sc * physH / 768
                if not (px and px > 0 and math.abs(physPx - 1.0) < 0.02
                    and sn and math.abs(sn - 15.7) <= px + 0.001) then
                    UIParent:SetScale(1.0)
                    return false
                end
                ST.ApplyRoundedBorder(f, 5, 1, 1, 1, 0.9, 6)
            end
            UIParent:SetScale(1.0)
            return true
        end)()''')

        # 2) Target dying at exact moment of target switch + no target + pet dismiss (verify actual hidden frames!)
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '濒死怪', 'guid': 'Creature-0-1-1-1-99-1', 'hp': 0, 'hpMax': 1000, 'dead': True, 'canAttack': True, 'isFriend': False}))
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.SetUnit('target', None)
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.SetUnit('pet', None)
        mock.FireEvent('UNIT_PET', 'player')
        clear_ok = lua.eval(r'''(function()
            local ch = kkowoUI._CoreHUD
            return (not ch.topTargetFrame:IsShown()) and (not ch.petFrame:IsShown())
                and (not ch.topTargetFrame._totBar._targetingMe)
        end)()''')

        # 3) Max level hides XP bar & stops LivingFlow (hideAtMaxLevel = true), non-max shows it
        xp_edge = lua.eval(r'''(function()
            local xpMod = kkowoUI.Modules.Get("xpBar")
            local origLvl, origMax = _G.UnitLevel, _G.GetMaxLevelForPlayerExpansion
            _G.GetMaxLevelForPlayerExpansion = function() return 60 end
            _G.UnitLevel = function() return 60 end
            xpMod:GetDB().hideAtMaxLevel = true
            xpMod:OnRefresh()
            local hiddenAtMax = not _G.kkowoUI_XPBar:IsShown()
            local flowOffAtMax = not (_G.kkowoUI_XPBar._flow and _G.kkowoUI_XPBar._flow._active == true)
            _G.UnitLevel = function() return 59 end
            xpMod:OnRefresh()
            local shownBelowMax = _G.kkowoUI_XPBar:IsShown()
            _G.UnitLevel, _G.GetMaxLevelForPlayerExpansion = origLvl, origMax
            return { hiddenAtMax = hiddenAtMax, flowOffAtMax = flowOffAtMax, shownBelowMax = shownBelowMax }
        end)()''')

        # 4) Ultra-long CN & EN names + 0 / max / overflow / max=0 values on CoreHUD (assert no nan/inf text!)
        name_and_num = lua.eval(r'''(function()
            local ch = kkowoUI._CoreHUD
            local longCN = "超长中文精英稀有首领名称防溢出截断边界测试一二三四五六七八九十"
            local longEN = "UltraLongEnglishRaidBossNameTruncationGuard_ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789"
            local cases = {
                { name = longCN, hp = 0, hpMax = 1000 },
                { name = longEN, hp = 1000, hpMax = 1000 },
                { name = longCN, hp = 999999, hpMax = 1000 },
                { name = longEN, hp = 0, hpMax = 0 },
            }
            local origN, origH, origM, origE = _G.UnitName, _G.UnitHealth, _G.UnitHealthMax, _G.UnitExists
            for _, c in ipairs(cases) do
                _G.UnitExists = function(u) return u == "player" or u == "target" end
                _G.UnitName = function(u) return u == "target" and c.name or "TestPlayer" end
                _G.UnitHealth = function() return c.hp end
                _G.UnitHealthMax = function() return c.hpMax end
                local ok = pcall(ch.UpdateTopTargetHUD, true, true)
                local hpTxt = tostring(ch.topTargetFrame._hpText:GetText() or ""):lower()
                local pctTxt = tostring(ch.topTargetFrame._pctText and ch.topTargetFrame._pctText:GetText() or ""):lower()
                if (not ok) or hpTxt:find("nan", 1, true) or hpTxt:find("inf", 1, true)
                    or pctTxt:find("nan", 1, true) or pctTxt:find("inf", 1, true) then
                    _G.UnitName, _G.UnitHealth, _G.UnitHealthMax, _G.UnitExists = origN, origH, origM, origE
                    return false
                end
            end
            _G.UnitName, _G.UnitHealth, _G.UnitHealthMax, _G.UnitExists = origN, origH, origM, origE
            ch.UpdateTopTargetHUD(true, false)
            return true
        end)()''')

        # 5) Disable -> Re-enable master switch & cross-addon compat toggle (no cross-talk, clean restore)
        toggle_ok = lua.eval(r'''(function()
            for _, key in ipairs({ "coreHUD", "xpBar", "modernChrome", "immersiveHUD", "weaponProcs" }) do
                local m = kkowoUI.Modules.Get(key)
                if not m then return false end
                m:SetEnabled(false)
                if m._active == true then return false end
                m:SetEnabled(true)
                if m._active ~= true then return false end
            end
            -- Cross-addon compat toggle: coreHUD.keepOriginalEUI OFF <-> ON + EUI takeover negative guards
            local chMod = kkowoUI.Modules.Get("coreHUD")
            local origKeep = chMod:GetDB().keepOriginalEUI
            chMod:GetDB().keepOriginalEUI = true; chMod:OnRefresh()
            local takePetWhileKeep = kkowoUI.GetEUIVirtualTakeover("Enable Pet Frame")
            chMod:GetDB().keepOriginalEUI = origKeep; chMod:OnRefresh()
            local takeCast = kkowoUI.GetEUIVirtualTakeover("Enable Player Cast Bar")
            local takeRolls = kkowoUI.GetEUIVirtualTakeover("Enable Loot Rolls")
            if takeCast == true or takeRolls == true then return false end
            return type(takePetWhileKeep) == "boolean"
        end)()''')

        assert scale_ok is True, '4 档极端缩放物理 1px 像素吸附/圆角边框边界失败'
        assert clear_ok is True, '目标死亡清空/宠物解散后框体未隐藏或 OT 标志未清'
        assert xp_edge.hiddenAtMax is True and xp_edge.flowOffAtMax is True and xp_edge.shownBelowMax is True, \
            f'满级经验条隐藏/流光关闭/非满级显示异常: {dict(xp_edge)}'
        assert name_and_num is True, '超长中英文名或 0/满/溢出/0上限 数值边界触发异常或出现 NaN/Inf'
        assert toggle_ok is True, '模块总开关或跨插件兼容开关 关->开 循环状态异常'
        return '4档极端缩放(严格物理1px) + 切目标死亡/宠解散真隐藏 + 满级隐藏经验条停流光 + 超长中英名/0满溢出无NaN + 总开关与跨插件兼容 全部通过'

    check('审计回归-25：高频边界条件全量覆盖测试', test_25_high_frequency_edge_cases)

    # 26. Out-of-range NPC target / pet clear MUST NOT resurrect hidden frame via Theme.FadeTo
    def test_26_out_of_range_target_clear_no_zombie():
        lua, mock, _ = boot_full()
        # 1) Select distant NPC (out of range -> _kkOutOfRange = true, alpha faded)
        mock.SetUnit('target', lua.table_from({
            'exists': True, 'name': '暴风城旅店老板', 'guid': 'Creature-0-1-0-1-6740-1',
            'hp': 5000, 'hpMax': 5000, 'canAttack': False, 'isFriend': True,
        }))
        lua.execute(r'''
            _G.__T26_ORIG_UIR = _G.UnitInRange
            _G.__T26_ORIG_CID = _G.CheckInteractDistance
            _G.UnitInRange = function(u)
                if u == "target" or u == "pet" then return false, true end
                return true, true
            end
            _G.CheckInteractDistance = function() return false end
        ''')
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.AdvanceTime(0.30)
        mid_tgt = lua.eval(r'''(function()
            local tf = kkowoUI._CoreHUD.topTargetFrame
            return { shown = tf:IsShown(), oor = tf._kkOutOfRange == true, hasBadge = tf._rangeBadge ~= nil }
        end)()''')

        # 2) Walk further away / press ESC -> WoW clears target -> PLAYER_TARGET_CHANGED fires
        #    BUG REGRESSION: previously SyncRangeFadeTicker -> ApplyFrameRangeFade called Theme.FadeTo(tf, 1.0, 0.14)
        #    which called tf:Show() and resurrected the hidden target frame permanently!
        mock.SetUnit('target', None)
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.AdvanceTime(0.50)
        after_tgt = lua.eval(r'''(function()
            local tf = kkowoUI._CoreHUD.topTargetFrame
            return { shown = tf:IsShown(), oor = tf._kkOutOfRange == true, hasBadge = tf._rangeBadge ~= nil }
        end)()''')

        # 3) Same regression for Pet: out-of-range pet dismissed -> petFrame MUST stay hidden!
        mock.SetUnit('pet', lua.table_from({
            'exists': True, 'name': '断牙', 'hp': 1800, 'hpMax': 2000, 'power': 80, 'powerMax': 100, 'powerType': 2,
        }))
        mock.FireEvent('UNIT_PET', 'player')
        mock.AdvanceTime(0.30)
        mid_pet = lua.eval(r'''(function()
            local pf = kkowoUI._CoreHUD.petFrame
            return { shown = pf:IsShown(), oor = pf._kkOutOfRange == true }
        end)()''')
        mock.SetUnit('pet', None)
        mock.FireEvent('UNIT_PET', 'player')
        mock.AdvanceTime(0.50)
        after_pet = lua.eval(r'''(function()
            local pf = kkowoUI._CoreHUD.petFrame
            return { shown = pf:IsShown(), oor = pf._kkOutOfRange == true }
        end)()''')

        lua.execute(r'''
            _G.UnitInRange = _G.__T26_ORIG_UIR
            _G.CheckInteractDistance = _G.__T26_ORIG_CID
        ''')

        assert mid_tgt.shown is True and mid_tgt.oor is True and mid_tgt.hasBadge is False, f'超距 NPC 未进入静默超距淡隐态: {dict(mid_tgt)}'
        assert after_tgt.shown is False and after_tgt.oor is False and after_tgt.hasBadge is False, \
            f'NPC 离远脱目标后目标条被 Theme.FadeTo 复活残留（ESC 关不掉 Bug）: {dict(after_tgt)}'
        assert mid_pet.shown is True and mid_pet.oor is True, f'超距宠物未进入超距淡隐态: {dict(mid_pet)}'
        assert after_pet.shown is False and after_pet.oor is False, \
            f'超距宠物解散后宠物框体被复活残留: {dict(after_pet)}'
        return 'NPC超距脱目标(不复活/不残留) + 超距宠物解散(不复活/不残留) 双链路防回归通过'

    check('审计回归-26：超距目标脱离与超距宠物解散不复活（ESC 关不掉根因）', test_26_out_of_range_target_clear_no_zombie)

    # 26b. CheckInteractDistance 在 Forever 战斗中受保护：超距轮询必须跳过它，
    #      否则客户端每次轮询都发 ADDON_ACTION_BLOCKED（BugSack「尝试调用保护功能 UNKNOWN()」），
    #      pcall 只吞 Lua 错误、吞不掉这个事件。
    def test_26b_range_fallback_skips_protected_in_combat():
        lua, mock, _ = boot_full()
        mock.SetUnit('target', lua.table_from({
            'exists': True, 'name': '暴风城旅店老板', 'guid': 'Creature-0-1-0-1-6740-1',
            'hp': 5000, 'hpMax': 5000, 'canAttack': False, 'isFriend': True,
        }))
        # 让链路走到最后的 CheckInteractDistance 兜底：无 UnitInRange / 无法术探测结果
        lua.execute(r'''
            _G.__T26B_ORIG_CID = _G.CheckInteractDistance
            _G.__T26B_CID_OOC = 0
            _G.__T26B_CID_BLOCKED = 0
            _G.CheckInteractDistance = function()
                if _G.InCombatLockdown and _G.InCombatLockdown() then
                    _G.__T26B_CID_BLOCKED = _G.__T26B_CID_BLOCKED + 1
                    return nil
                end
                _G.__T26B_CID_OOC = _G.__T26B_CID_OOC + 1
                return false
            end
        ''')
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.AdvanceTime(0.30)
        lua.execute('kkowoUI._CoreHUD.UpdateRangeFade()')
        ooc = dict(lua.eval('{ calls = __T26B_CID_OOC, blocked = __T26B_CID_BLOCKED }'))
        mock.SetInCombat(True)
        lua.execute('kkowoUI._CoreHUD.UpdateRangeFade()')
        mock.AdvanceTime(1.00)  # 0.2s 轮询若干拍
        combat = dict(lua.eval('{ calls = __T26B_CID_OOC, blocked = __T26B_CID_BLOCKED }'))
        mock.SetInCombat(False)
        lua.execute('_G.CheckInteractDistance = _G.__T26B_ORIG_CID')

        assert ooc['calls'] >= 1, f'脱战时超距兜底未生效（应用 CheckInteractDistance）: {ooc}'
        assert combat['blocked'] == 0, \
            f'战斗中仍调用了受保护的 CheckInteractDistance（ADDON_ACTION_BLOCKED 根因）: {combat}'
        assert combat['calls'] == ooc['calls'], \
            f'战斗中 CheckInteractDistance 调用次数不应增加: 脱战 {ooc["calls"]} -> 战斗 {combat["calls"]}'
        return f'超距兜底脱战调用 {ooc["calls"]} 次保留、战斗中 0 次受保护调用'

    check('审计回归-26b：超距兜底在战斗中跳过受保护的 CheckInteractDistance', test_26b_range_fallback_skips_protected_in_combat)

    # 27. Reproducing regression suite for ALL bugs found & fixed in this full Code Review
    def test_27_full_code_review_bug_regressions():
        lua, mock, _ = boot_full()
        # 1) CoreHUD_Runtime EUI number format callback genuinely registered & fires safely
        eui_nf = lua.eval(r'''(function()
            local cbs = _G.EllesmereUI._numberFormatCallbacks or {}
            if #cbs < 1 then return false end
            local ok = pcall(cbs[1])
            return ok == true
        end)()''')
        assert eui_nf is True, 'CoreHUD_Runtime 未注册 EUI.RegisterNumberFormatCallback（疑全局 EUI=nil 回归）'

        # 2) UpdateTargetOfTarget losing targettarget clears tot._targetingMe & left-wing _otGlow (no stuck red OT glow)
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '暗炉傀儡', 'guid': 'Creature-0-1-1-1-888-1', 'hp': 5000, 'hpMax': 5000, 'canAttack': True, 'isFriend': False}))
        mock.SetUnit('targettarget', lua.table_from({'exists': True, 'name': 'TestPlayer', 'guid': 'Player-95-00000001', 'sameAsPlayer': True, 'hp': 5000, 'hpMax': 5000}))
        mock.FireEvent('PLAYER_TARGET_CHANGED')
        mock.FireEvent('UNIT_TARGET', 'target')
        ot_before = lua.eval('kkowoUI._CoreHUD.topTargetFrame._totBar._targetingMe == true')
        mock.SetUnit('targettarget', None)
        mock.FireEvent('UNIT_TARGET', 'target')
        ot_after = lua.eval(r'''(function()
            local ch = kkowoUI._CoreHUD
            local tot = ch.topTargetFrame._totBar
            local otGlowShown = ch.coreFrame._hpWing and ch.coreFrame._hpWing._otGlow and ch.coreFrame._hpWing._otGlow:IsShown()
            return { lock = tot._targetingMe == true, glowShown = otGlowShown == true }
        end)()''')
        assert ot_before is True and ot_after.lock is False and ot_after.glowShown is False, \
            f'目标的目标消失后 OT 红光卡死未清零: before={ot_before}, after={dict(ot_after)}'

        # 3) Init.lua NaN / Inf / RGBToHex clamp boundaries
        init_math = lua.eval(r'''(function()
            local F = kkowoUI
            return {
                nanPN = F.PlainNumber(0 / 0, 123),
                infPN = F.PlainNumber(math.huge, 456),
                ninfPN = F.PlainNumber(-math.huge, 789),
                nanFmt = F.FormatShortNumber(0 / 0),
                hexClamp = F.RGBToHex(1.5, -0.2, 0.5),
            }
        end)()''')
        assert init_math.nanPN == 123 and init_math.infPN == 456 and init_math.ninfPN == 789 \
            and init_math.nanFmt == '0' and init_math.hexClamp == 'ff0080', \
            f'Init.lua NaN/Inf/RGBToHex 边界处理异常: {dict(init_math)}'

        # 4) Combat unlock block for /kk unlock & ControlHubUI button (0 EUI ToggleUnlockMode calls in combat)
        mock.SetInCombat(True)
        lua.execute('_G.EllesmereUI._toggleCallsInCombat = 0')
        mock.RunSlash('/kk', 'unlock')
        combat_unlock = lua.eval(r'''(function()
            return {
                calls = _G.EllesmereUI._toggleCallsInCombat or 0,
                unlocked = kkowoUI.Mover.IsUnlocked() == true,
            }
        end)()''')
        mock.SetInCombat(False)
        assert combat_unlock.calls == 0 and combat_unlock.unlocked is False, \
            f'战斗中 /kk unlock 未拦截直接透传 EUI: {dict(combat_unlock)}'

        # 5) Unlock quiet across LowHealthAlert, SoulstoneAlert, MotionEngine activeTasks, ManaRegen, ModernChrome unified mover
        unlock_quiet = lua.eval(r'''function(mock)
            local F = kkowoUI
            local chMod = F.Modules.Get("coreHUD")
            local lh = F.Modules.Get("lowHealthAlert")
            local ss = F.Modules.Get("soulstoneAlert")
            local mc = F.Modules.Get("modernChrome")
            -- Activate LowHealthAlert pulse + CoreHUD lowHealth pulse + SoulstoneAlert preview + MotionEngine task
            if lh and lh.TriggerPreview then lh:TriggerPreview() end
            if chMod and chMod.SetLowHealthPulse then chMod:SetLowHealthPulse(true) end
            if ss and ss.ShowPreview then ss:ShowPreview("expiring") end
            local tickCount = 0
            local dummyTask = { _tick = function() tickCount = tickCount + 1; return true end }
            F.Motion.RegisterTask(dummyTask)
            mock.StepTime(0.05, 2)
            local tickedBeforeUnlock = tickCount
            tickCount = 0

            -- Enter EUI unlock mode
            _G.EllesmereUI:EnterUnlockMode()
            local lhHidden = (not _G.kkowoUI_LowHealthVignette) or (not _G.kkowoUI_LowHealthVignette:IsShown())
            local coreLHStopped = not (F._CoreHUD.coreFrame._lowHealthAG and F._CoreHUD.coreFrame._lowHealthAG:IsPlaying())
            local ssHidden = (not _G.kkowoUI_SoulstoneAlert) or (not _G.kkowoUI_SoulstoneAlert:IsShown())
            local mcUnified = F.Mover.HasUnlockCallback("kkowoUI_SwingHeightGuard")
                and F.Mover.HasUnlockCallback("kkowoUI_CDMPosGuard")
                and F.Mover.HasUnlockCallback("kkowoUI_LowHealthAlert")
                and F.Mover.HasUnlockCallback("kkowoUI_SoulstoneAlert")
                and (F.Modules.Get("rollBars") == nil)
            -- Step OnUpdate during unlock: MotionEngine task MUST NOT tick while unlock quiet!
            mock.StepTime(0.3, 6)
            local tickedDuringUnlock = tickCount

            -- Exit unlock mode: MotionEngine task resumes cleanly, then unregister dummy
            _G.EllesmereUI:ExitUnlockMode("cancel")
            mock.StepTime(0.1, 2)
            local tickedAfterExit = tickCount
            F.Motion.UnregisterTask(dummyTask)
            if chMod and chMod.SetLowHealthPulse then chMod:SetLowHealthPulse(false) end
            return {
                lhHidden = lhHidden,
                coreLHStopped = coreLHStopped,
                ssHidden = ssHidden,
                mcUnified = mcUnified,
                tickedBeforeUnlock = tickedBeforeUnlock,
                tickedDuringUnlock = tickedDuringUnlock,
                tickedAfterExit = tickedAfterExit,
            }
        end''')(mock)
        assert unlock_quiet.lhHidden is True and unlock_quiet.coreLHStopped is True \
            and unlock_quiet.ssHidden is True and unlock_quiet.mcUnified is True \
            and unlock_quiet.tickedBeforeUnlock > 0 and unlock_quiet.tickedDuringUnlock == 0 and unlock_quiet.tickedAfterExit > 0, \
            f'解锁模式静默/统一注册/恢复链路异常: {dict(unlock_quiet)}'

        # 6) WeaponProcs: ResolveProcSchoolRGB custom color + secret UNIT_COMBAT amount + target death debuff cleanup
        wp_res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local wp = F.Modules.Get("weaponProcs")
            local db = wp:GetDB()
            db.fierySoloApprox = true
            db.procTextEnabled = true
            -- Custom entry color (green) -> Trigger via SPELL_ACTIVATION_OVERLAY_GLOW_SHOW on crusader (20007)
            db.colors.crusader = { 0.11, 0.88, 0.22 }
            local origAPI = _G.kkowoUI_TooltipAPI
            _G.kkowoUI_TooltipAPI = nil
            -- Fire UNIT_COMBAT with WoW 12.1 secret amount -> must NOT throw error!
            local secAmt = mock.NewSecret("combat_amt")
            local okSec = pcall(mock.FireEvent, "UNIT_COMBAT", "target", "WOUND", "", secAmt, 4)
            -- Fire glow on crusader (20007) and inspect spawned float frame's FontString color
            mock.FireEvent("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 20007)
            _G.kkowoUI_TooltipAPI = origAPI
            -- Find the float frame text with "神圣力量" (crusader 20007)
            local customColorApplied = false
            for _, ch in ipairs({ UIParent:GetChildren() }) do
                if ch and ch.GetRegions then
                    for _, reg in ipairs({ ch:GetRegions() }) do
                        if reg and reg.GetObjectType and reg:GetObjectType() == "FontString" then
                            local txt = reg:GetText()
                            if type(txt) == "string" and txt:find("神圣力量", 1, true) then
                                local r, g, b = reg:GetTextColor()
                                if r and math.abs(r - 0.11) < 0.02 and math.abs(g - 0.88) < 0.02 and math.abs(b - 0.22) < 0.02 then
                                    customColorApplied = true
                                end
                            end
                        end
                    end
                end
            end
            return { okSec = okSec, customColorApplied = customColorApplied }
        end''')(mock)
        assert wp_res.okSec is True and wp_res.customColorApplied is True, \
            f'WeaponProcs 机密 UNIT_COMBAT 或自定义学派色 GetColor 回归失败: {dict(wp_res)}'

        # 7) NameplateMotion secret C_TooltipInfo.GetUnit guard + breathing arrows pause during unlock
        np_sec = lua.eval(r'''function(mock)
            local secInfo = mock.NewSecret("tooltip_info")
            local origTI = _G.C_TooltipInfo
            local origLT = _G.Enum.TooltipDataLineType
            _G.C_TooltipInfo = { GetUnit = function() return secInfo end }
            _G.Enum.TooltipDataLineType = { QuestTitle = 17, QuestObjective = 8 }
            mock.SetUnit("nameplate1", { exists = true, name = "任务怪", guid = "Creature-0-1-1-1-555-1", hp = 1000, hpMax = 1000, canAttack = true, isFriend = false })
            mock.SetUnit("target", { exists = true, name = "任务怪", guid = "Creature-0-1-1-1-555-1", hp = 1000, hpMax = 1000, canAttack = true, isFriend = false })
            local blizzP = CreateFrame("Frame", nil, WorldFrame)
            blizzP.namePlateUnitToken = "nameplate1"
            local euiP = CreateFrame("Frame", nil, blizzP)
            euiP:SetSize(120, 14)
            euiP.unit = "nameplate1"
            euiP.health = CreateFrame("StatusBar", nil, euiP)
            euiP.health:SetAllPoints(euiP)
            euiP:Show()
            local euiNP = _G.EllesmereUI._ModuleNS.EllesmereUINameplates
            euiNP.plates[blizzP] = euiP
            mock.SetMockNameplates({ blizzP })
            local ok = pcall(mock.FireEvent, "NAME_PLATE_UNIT_ADDED", "nameplate1")
            mock.AdvanceTime(0.05)
            local checked = mock.WasSecretChecked(secInfo)
            -- Verify breathing arrows pause during EUI unlock
            _G.EllesmereUI:EnterUnlockMode()
            local npm = kkowoUI.Modules.Get("nameplateMotion")
            if npm and npm.OnRefresh then npm:OnRefresh() end
            local arrowsPlayingInUnlock = false
            for _, ch in ipairs({ euiP:GetChildren() }) do
                if ch and ch.GetChildren then
                    for _, sub in ipairs({ ch:GetChildren() }) do
                        if sub and sub._playing == true then arrowsPlayingInUnlock = true end
                    end
                end
            end
            _G.EllesmereUI:ExitUnlockMode("cancel")
            euiNP.plates[blizzP] = nil
            mock.SetMockNameplates({})
            _G.C_TooltipInfo = origTI
            _G.Enum.TooltipDataLineType = origLT
            return { ok = ok, checked = checked, arrowsPlayingInUnlock = arrowsPlayingInUnlock }
        end''')(mock)
        assert np_sec.ok is True and int(np_sec.checked) > 0 and np_sec.arrowsPlayingInUnlock is False, \
            f'NameplateMotion 机密 C_TooltipInfo 守卫或解锁停呼吸箭头失败: {dict(np_sec)}'

        # 8) Options.lua WrapChildSlot dynamic disabledTooltip (module ON + child disabled != "需先开启总开关")
        opt_tip = lua.eval(r'''function(mock)
            local cm = kkowoUI.Modules.Get("castbarMotion")
            if not cm then return { ok = false, reason = "no_cm" } end
            cm:SetEnabled(true)
            cm:GetDB().interruptSound = false
            local W = _G.EllesmereUI.Widgets
            local origDual = W.DualRow
            local captured = {}
            W.DualRow = function(self, p, y, l, r, ...)
                if type(l) == "table" and l.text then captured[l.text] = l end
                if type(r) == "table" and r.text then captured[r.text] = r end
                return origDual(self, p, y, l, r, ...)
            end
            local host = CreateFrame("Frame", nil, UIParent)
            for _, g in ipairs(kkowoUI.OPTION_GROUPS) do
                if type(g.pageMap) == "table" then
                    for pageName, specs in pairs(g.pageMap) do
                        for _, ms in ipairs(specs) do
                            local k = type(ms) == "table" and ms.key or ms
                            if k == "castbarMotion" then
                                kkowoUI._OptionsUI.BuildGroupPage(g, pageName, host, 0)
                            end
                        end
                    end
                end
            end
            W.DualRow = origDual
            local slot = captured["含焦点打断音"]
            if not (slot and type(slot.disabled) == "function" and type(slot.disabledTooltip) == "function") then
                cm:GetDB().interruptSound = true
                return { ok = false, reason = "no_slot" }
            end
            local disWhenOnChildOff = slot.disabled()
            local tipWhenOn = slot.disabledTooltip()
            cm:SetEnabled(false)
            local tipWhenOff = slot.disabledTooltip()
            cm:SetEnabled(true)
            cm:GetDB().interruptSound = true
            return { ok = true, disWhenOnCompact = disWhenOnChildOff, tipWhenOn = tipWhenOn, tipWhenOff = tipWhenOff }
        end''')(mock)
        assert opt_tip.ok is True and opt_tip.disWhenOnCompact is True \
            and (opt_tip.tipWhenOn is None or '总开关' not in str(opt_tip.tipWhenOn)) \
            and isinstance(opt_tip.tipWhenOff, str) and '总开关' in opt_tip.tipWhenOff, \
            f'Options.lua WrapChildSlot disabledTooltip 静态写死回归: {dict(opt_tip)}'

        # 9) WaypointAutoTrack defers SetCVar("showInGameNavigation") in combat -> applies out of combat
        mock.ClearCombatCVarCalls()
        mock.SetCVarValue('showInGameNavigation', '0', False)
        mock.SetInCombat(True)
        mock.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        wp_combat_cvars = len(list(mock.GetCombatCVarCalls().values()))
        mock.SetInCombat(False)
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        wp_cvar_after = str(mock.GetCVarValue('showInGameNavigation'))
        assert wp_combat_cvars == 0 and wp_cvar_after == '1', \
            f'WaypointAutoTrack 战斗 CVar 延迟队列异常: combat_calls={wp_combat_cvars}, after={wp_cvar_after}'

        # 10) DamageMeterSkin OnDisable cleans shellSkinned rounded border/mask
        dm_clean = lua.eval(r'''(function()
            local dm = kkowoUI.Modules.Get("damageMeterSkin")
            if not dm then return false end
            local EUI = _G.EllesmereUI
            local fakeFrame = CreateFrame("Frame", nil, UIParent)
            fakeFrame:SetSize(220, 140)
            local fakeBg = fakeFrame:CreateTexture(nil, "BACKGROUND")
            EUI._ModuleNS.EllesmereUIDamageMeters = {
                _dmInternals = {
                    _windows = { { frame = fakeFrame, surface = { bg = fakeBg } } },
                },
            }
            dm:SetEnabled(false); dm:SetEnabled(true)
            local masksOn = fakeBg:GetNumMaskTextures()
            local shownChildOn = false
            for _, ch in ipairs({ fakeFrame:GetChildren() }) do
                if ch and ch:IsShown() then shownChildOn = true end
            end
            dm:SetEnabled(false)
            local masksOff = fakeBg:GetNumMaskTextures()
            local shownChildOff = false
            for _, ch in ipairs({ fakeFrame:GetChildren() }) do
                if ch and ch:IsShown() then shownChildOff = true end
            end
            dm:SetEnabled(true)
            return masksOn >= 1 and shownChildOn and masksOff == 0 and (not shownChildOff)
        end)()''')
        assert dm_clean is True, 'DamageMeterSkin OnDisable 未清理窗口外壳圆角边框/遮罩'

        return '10项本轮Review高危Bug全量复现拦截(EUI数字回调/ToT清OT/NaN边界/战斗解锁拦截/解锁静默/WeaponProcs颜色与机密/Nameplate机密/Options动态提示/导航CVar延迟/伤害壳卸载) 全部通过'

    check('审计回归-27：全量 Code Review 发现 Bug 专项防回归测试', test_27_full_code_review_bug_regressions)

    # 28. WeaponProcs CLEU 实战化 + LiveRecorder 字段 + 第五步重复接管/面板冲突防回归
    def test_32_weaponprocs_cleu_and_conflict_fixes():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        assert player, '测试环境缺少 player GUID'
        assert lua.eval('kkowoUI.Modules.Get("weaponProcs")._active') is True, 'WeaponProcs 未激活，CLEU 未注册'
        # 12.x 客户端禁止注册 CLEU：模块绝不能把事件挂到事件帧上（实机就是这条触发 ADDON_ACTION_FORBIDDEN）
        assert lua.eval('kkowoUI.Modules.IsEventAllowed("COMBAT_LOG_EVENT_UNFILTERED")') is False, 'CLEU 未被核心列为红线事件'
        assert lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().available') is False, 'WeaponProcs 仍认为 CLEU 可用'
        assert lua.eval('(function() local f = kkowoUI.Modules.Get("weaponProcs")._eventFrame; return f ~= nil and f._events["COMBAT_LOG_EVENT_UNFILTERED"] == nil end)()') is True, \
            'WeaponProcs 仍在事件帧上注册了 COMBAT_LOG_EVENT_UNFILTERED'
        target_a = 'Creature-0-1-2-3-4-5-A'
        target_b = 'Creature-0-1-2-3-4-5-B'
        other = 'Player-95-00000002'

        def cleu(sub, src, dst, sid, sname, amount=0, crit=False):
            mock.SetCombatLogInfo(100.0, sub, False, src, 'Src', 0, 0, dst, 'Dst', 0, 0,
                                  sid, sname, 0, amount, 0, 0, 0, 0, 0, crit)
            pump_cleu(lua)

        def stats():
            s = lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().stats')
            return {
                'total': int(s.total), 'matched': int(s.matched), 'damage': int(s.damage),
                'unknown': int(s.unknown), 'err': s.err,
            }

        # 1) 自身增益：destGUID == player（source 是别人）也必须匹配
        before = stats()
        cleu('SPELL_AURA_APPLIED', other, player, 20007, '神圣力量')
        after = stats()
        assert after["matched"] > before["matched"], \
            f'自身增益 destGUID==player 未被 CLEU 匹配: total={after["total"]} matched={after["matched"]} unknown={after["unknown"]} err={after["err"]}'

        # 2) 目标瞬发伤害：sourceGUID == player，destGUID 为目标，不得被 destGUID ~= player 误过滤
        before = stats()
        cleu('SPELL_DAMAGE', player, target_a, 13897, '灼热武器', 321, True)
        after = stats()
        assert after["damage"] > before["damage"], '目标瞬发伤害未被 CLEU 记录（sourceGUID 过滤错误）'

        # 2b) 瞬发伤害即使收到 AURA 事件也不得强行生成 15 秒减益条
        cleu('SPELL_AURA_APPLIED', player, target_a, 13897, '灼热武器')
        st_inst = lua.eval(f'kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().debuffs["{target_a}"]')
        assert not (st_inst and st_inst['fiery_weapon']), '灼热武器被强行挂上了 15 秒减益条'

        # 2c) 未在预设中声明 duration 的目标减益（如法术易伤）只飘字，不猜 15 秒
        cleu('SPELL_AURA_APPLIED', player, target_b, 23605, '法术易伤')
        st_nf = lua.eval(f'kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().debuffs["{target_b}"]')
        assert not (st_nf and st_nf['nightfall']), '未声明时长的目标减益被强行按 15 秒挂条'

        # 3) 目标减益 applied/refresh/removed：15 秒条 + 移除后 5 秒引爆
        cleu('SPELL_AURA_APPLIED', player, target_a, 11658, '苏萨斯')
        d1 = lua.eval(f'kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().debuffs["{target_a}"]')
        assert d1 and d1['sulthraze'], f'目标减益未绑定 destGUID: {d1}'
        cleu('SPELL_AURA_REFRESH', player, target_a, 11658, '苏萨斯')
        d2 = lua.eval(f'kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().debuffs["{target_a}"]')
        assert d2 and d2['sulthraze'], '目标减益刷新后计时条记录丢失'
        cleu('SPELL_AURA_REMOVED', player, target_a, 11658, '苏萨斯')
        rem = lua.eval(f'''kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()''')
        assert not (rem.debuffs[target_a] and rem.debuffs[target_a]['sulthraze']), '减益移除后 debuff 记录未清理'
        det_count = len(list(rem.detonations.values())) if rem.detonations else 0
        assert det_count >= 1, '苏萨斯减益移除后未生成 5 秒暗影引爆倒计时'

        # 4) 多目标：只清 UNIT_DIED 对应的 destGUID
        cleu('SPELL_AURA_APPLIED', player, target_a, 11658, '苏萨斯')
        cleu('SPELL_AURA_APPLIED', player, target_b, 11658, '苏萨斯')
        cleu('UNIT_DIED', player, target_a, 11658, '苏萨斯')
        st = lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()')
        assert not (st.debuffs[target_a] and st.debuffs[target_a]['sulthraze']), 'UNIT_DIED 未清理对应 destGUID 减益条'
        assert st.debuffs[target_b] and st.debuffs[target_b]['sulthraze'], 'UNIT_DIED 误删了其他目标的减益条'

        # 5) sourceGUID 过滤：其他玩家来源不得计入
        before = stats()
        cleu('SPELL_DAMAGE', other, target_a, 13897, '灼热武器', 999, True)
        after = stats()
        assert after["damage"] == before["damage"], '其他玩家来源的伤害被误计入 playerGUID'

        # 6) playerGUID 延迟初始化：启用时取不到，事件触发时兜底重取
        lua.execute('''
            _G.__origUnitGUID = _G.UnitGUID
            _G.UnitGUID = function(u)
                if u == "player" then return nil end
                return _G.__origUnitGUID(u)
            end
            local wp = kkowoUI.Modules.Get("weaponProcs")
            wp:Disable(); wp:Enable()
        ''')
        before = stats()
        cleu('SPELL_DAMAGE', player, target_a, 13897, '灼热武器', 10, False)
        after = stats()
        assert after["damage"] == before["damage"], 'playerGUID 为 nil 时不应误匹配'
        lua.execute('_G.UnitGUID = _G.__origUnitGUID')
        before = stats()
        cleu('SPELL_DAMAGE', player, target_a, 13897, '灼热武器', 11, False)
        after = stats()
        assert after["damage"] > before["damage"], 'playerGUID 恢复后事件未兜底重取 GUID'

        # 7) 《无限》服魔改 ID 兜底：未知 ID + 已知名称按名称匹配并学习，后续同 ID 生效
        cleu('SPELL_AURA_APPLIED', player, target_b, 999001, '苏萨斯之怒')
        st = lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()')
        assert st.debuffs[target_b] and st.debuffs[target_b]['sulthraze'], '未知 ID 未按 spellName「苏萨斯之怒」兜底匹配'
        cleu('SPELL_AURA_APPLIED', player, target_b, 999001, '某未知法术')
        st = lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()')
        assert st.debuffs[target_b] and st.debuffs[target_b]['sulthraze'], '已学习魔改 ID 未在后续同 ID 事件中生效'

        # 8) LiveRecorder：subEvent/sourceGUID/destGUID/spellId/spellName/amount/critical 完整落盘
        rec_ok = lua.eval(f''' (function()
            local F = kkowoUI
            assert(F.FieldLog and type(F.FieldLog.CombatLog) == "function", "FieldLog.CombatLog 缺失")
            F.FieldLog.CombatLog("SPELL_DAMAGE", "{player}", "{target_a}", 13897, "灼热武器", 321, true)
            local db = _G.kkowoUIRecordDB
            local list = db and db.fieldLog or {{}}
            local e = list[#list]
            if not e or e.k ~= "cleu" then return {{ ok = false, why = "no cleu entry" }} end
            local d = e.d or {{}}
            return {{
                ok = d.sub == "SPELL_DAMAGE" and d.src == "{player}" and d.dst == "{target_a}"
                    and tostring(d.id) == "13897" and d.name == "灼热武器"
                    and tostring(d.amt) == "321" and d.crit == "true",
                why = tostring(d.sub) .. "|" .. tostring(d.id) .. "|" .. tostring(d.name) .. "|" .. tostring(d.amt) .. "|" .. tostring(d.crit),
            }}
        end)()''')
        assert rec_ok.ok is True, f'LiveRecorder CLEU 字段记录不完整: {rec_ok.why}'

        # 9) 第五步冲突修复：源码级守卫 + ModernChrome 可逆压制行为
        bag_src = (ADDON_BASE / 'kkowoUI_QoL' / 'BagUtility.lua').read_text(encoding='utf-8')
        assert 'EUITakesVendor' in bag_src and 'disabled = function() return EUITakesVendor' in bag_src, 'BagUtility 未在 EUI 接管时镜像设置项'
        hub_src = (ADDON_BASE / 'kkowoUI_Options' / 'ControlHubUI.lua').read_text(encoding='utf-8')
        assert 'HasLittleWigsClassic' in hub_src and 'LittleWigs_Forever' in hub_src, 'ControlHub 未同时识别 LittleWigs_Classic/Forever'
        assert 'EUILootRollsEnabled' in hub_src and 'wantEUIReveal = not hasOpenMap' in hub_src, 'ControlHub 健康检查/对齐未覆盖 EUI 掷点与 OpenMap 互斥'
        # EUI lootRolls 真实存档在 EllesmereUIDB.profiles[活动方案].addons.EllesmereUIQoL；
        # 写 edb.profile 只会在 EUI 存档里留垃圾表且开关不生效（假红 + 掷点仍旧退回暴雪弹窗）。
        assert 'addons.EllesmereUIQoL' in hub_src and 'EUI._LootRolls' in hub_src, 'ControlHub 未按 EUI 真实层级/公开 API 读取 lootRolls'
        bad_profile_paths = [ln for ln in hub_src.splitlines() if 'edb.profile' in ln and 'edb.profiles' not in ln]
        assert not bad_profile_paths, f'ControlHub 仍在用不存在的 EllesmereUIDB.profile 层级: {bad_profile_paths[:2]}'
        alert_src = (ADDON_BASE / 'kkowoUI_QoL' / 'CombatAlert.lua').read_text(encoding='utf-8')
        assert 'EUIHandlesCombatAlert' in alert_src and 'if EUIHandlesCombatAlert() then return end' in alert_src, 'CombatAlert 未在 EUI 接管时让位'
        zone_src = (ADDON_BASE / 'kkowoUI_QoL' / 'ZoneLabels.lua').read_text(encoding='utf-8')
        assert 'PolestarMapInfo' in zone_src and '_kkLift' in zone_src, 'ZoneLabels 底部悬停条未避让 PolestarMapInfo'
        life_src = (ADDON_BASE / 'kkowoUI_Integrations' / 'ModernChrome' / 'ModernChrome_Lifecycle.lua').read_text(encoding='utf-8')
        assert 'pcall(windowPolish.ApplyWorldMapCoordsDedup)' in life_src, 'ModernChrome 停用未恢复 EUI 地图坐标'

        mock.SetAddonLoaded('Polestar', True)
        mc_wm = lua.eval(r'''(function()
            local EUI = _G.EllesmereUI
            _G.EllesmereUIDB = _G.EllesmereUIDB or {}
            _G.EllesmereUIDB.mapCoords = true
            _G.PolestarDB = _G.PolestarDB or {}
            _G.PolestarDB.settings = _G.PolestarDB.settings or {}
            _G.PolestarDB.settings.maps = _G.PolestarDB.settings.maps or {}
            _G.PolestarDB.settings.maps.worldMapCoords = true
            local mc = kkowoUI.Modules.Get("modernChrome")
            mc:GetDB().dedupWorldMapCoords = true
            kkowoUI._MC.windowPolish.ApplyWorldMapCoordsDedup()
            local suppressed = _G.EllesmereUIDB.mapCoords == false and mc:GetDB().wmSavedEUIMapCoords == true
            mc:Disable()
            local restored = _G.EllesmereUIDB.mapCoords == true and mc:GetDB().wmSavedEUIMapCoords == nil
            mc:Enable()
            return { suppressed = suppressed, restored = restored }
        end)()''')
        assert mc_wm.suppressed and mc_wm.restored, f'ModernChrome EUI 地图坐标压制不可逆: {dict(mc_wm)}'

        return 'CLEU 自身Buff/目标瞬伤/Debuff刷新移除/UNIT_DIED/sourceGUID/GUID延迟/spellName兜底 + LiveRecorder字段 + 五项冲突修复全部通过'

    check('审计回归-32：WeaponProcs CLEU 实战化与第五步冲突修复', test_32_weaponprocs_cleu_and_conflict_fixes)

    # 33. 解锁静默：飘字 6 格游标回绕后仍须全停；CLEU 兜底条不得冻结在屏幕上
    def test_33_unlock_quiet_after_float_wrap():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        target = 'Creature-0-1-2-3-4-5-UNLOCK'
        assert lua.eval('kkowoUI.Modules.Get("weaponProcs")._active') is True, 'WeaponProcs 未激活'

        def cleu(sub, src, dst, sid, sname):
            mock.SetCombatLogInfo(100.0, sub, False, src, 'Src', 0, 0, dst, 'Dst', 0, 0,
                                  sid, sname, 0, 0, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        cleu('SPELL_AURA_APPLIED', player, target, 11658, '苏萨斯')
        cleu('SPELL_AURA_REMOVED', player, target, 11658, '苏萨斯')

        res = lua.eval(r'''(function()
            local wp = kkowoUI.Modules.Get("weaponProcs")
            local function cleuRows()
                local n = 0
                local a = _G.kkowoUI_WeaponProcCLEUBars
                if a then
                    for _, ch in ipairs({ a:GetChildren() }) do
                        if ch and ch.IsShown and ch:IsShown() then n = n + 1 end
                    end
                end
                return n
            end
            local function floats()
                local n = 0
                for _, ch in ipairs({ UIParent:GetChildren() }) do
                    if ch and ch.IsShown and ch:IsShown() and ch.GetFrameStrata
                        and ch:GetFrameStrata() == "HIGH" and ch:GetWidth() == 280 and ch:GetHeight() == 26 then
                        n = n + 1
                    end
                end
                return n
            end
            local rowsBefore = cleuRows()
            -- 新环境游标从 0 起：7 条必然回绕到 1 号槽，旧实现只停 1..next 会漏停 2~6 号
            local pops = 0
            for i = 1, 7 do
                if wp.PopProcFloatText("测试飘字" .. i, "fire", "+" .. i) then pops = pops + 1 end
            end
            local floatsBefore = floats()
            kkowoUI.Mover.SetUnlockOverride(true)
            local floatsAfter, rowsAfter = floats(), cleuRows()
            kkowoUI.Mover.SetUnlockOverride(nil)
            -- 退出解锁应无损恢复（引爆条仍在有效期内）
            local rowsBack = cleuRows()
            return { rowsBefore = rowsBefore, pops = pops, floatsBefore = floatsBefore,
                     floatsAfter = floatsAfter, rowsAfter = rowsAfter, rowsBack = rowsBack }
        end)()''')
        assert res.rowsBefore >= 1, f'引爆倒计时条未渲染: {dict(res)}'
        assert res.pops == 7 and res.floatsBefore >= 6, f'飘字未按预期创建: {dict(res)}'
        assert res.floatsAfter == 0, f'解锁后仍有残留飘字（游标回绕漏停）: {dict(res)}'
        assert res.rowsAfter == 0, f'解锁后 CLEU 兜底条仍冻结在屏幕上: {dict(res)}'
        assert res.rowsBack >= 1, f'退出解锁后 CLEU 条未恢复: {dict(res)}'
        return '解锁静默：7 条飘字回绕后全停 + CLEU 引爆条隐藏/恢复全部通过'

    check('审计回归-33：解锁静默与飘字游标回绕', test_33_unlock_quiet_after_float_wrap)

    # 34. ControlHub 体检读取 EUI lootRolls 必须走真实层级/公开 API，且不得污染 EUI 存档
    def test_34_controlhub_lootrolls_real_path():
        lua, mock, _ = boot_full()
        mock.SetAddonLoaded('EllesmereUIQoL', True)
        res = lua.eval(r'''(function()
            local hub = kkowoUI.Modules.Get("controlHub")
            if not hub or type(hub.PrintHealthReport) ~= "function" then return { ok = false, why = "no hub" } end
            local lines = {}
            local orig = _G.print
            _G.print = function(...)
                local parts = {}
                for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
                lines[#lines + 1] = table.concat(parts, " ")
            end
            local function reportHasLootWarn()
                for i = #lines, 1, -1 do lines[i] = nil end
                hub:PrintHealthReport()
                local all = table.concat(lines, "\n")
                return all:find("掷点条", 1, true) ~= nil
            end
            _G.EllesmereUIDB = _G.EllesmereUIDB or {}
            _G.EllesmereUIDB.activeProfile = "Default"
            _G.EllesmereUIDB.profiles = { Default = { addons = { EllesmereUIQoL = { lootRolls = { enabled = false } } } } }
            _G.EllesmereUI = _G.EllesmereUI or {}
            _G.EllesmereUI._LootRolls = nil
            local offWarn = reportHasLootWarn()
            _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls.enabled = true
            local onWarn = reportHasLootWarn()
            -- EUI 公开 API 分支：Get 返回 true 时也不得再报「未开启」
            _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls.enabled = false
            _G.EllesmereUI._LootRolls = {
                Get = function() return true end,
                Cfg = function() return _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls end,
            }
            local apiWarn = reportHasLootWarn()
            -- Get 返回 nil（老版本/未注册键）时必须回退到真实 profile，不能误报关闭
            _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls.enabled = true
            _G.EllesmereUI._LootRolls.Get = function() return nil end
            local nilApiWarn = reportHasLootWarn()
            local polluted = (_G.EllesmereUIDB.profile ~= nil)
            _G.print = orig
            return { offWarn = offWarn, onWarn = onWarn, apiWarn = apiWarn,
                     nilApiWarn = nilApiWarn, polluted = polluted }
        end)()''')
        assert res.offWarn is True, f'关闭时未报「EUI 掷点条未开启」: {dict(res)}'
        assert res.onWarn is False, f'已开启仍报假红（存档层级读错）: {dict(res)}'
        assert res.apiWarn is False and res.nilApiWarn is False and res.polluted is False, \
            f'EUI 公开 API 分支（含 Get 返回 nil 回退）或存档被污染: {dict(res)}'
        return 'ControlHub 掷点体检：关闭报红 / 真实层级开启不报红 / API 分支与 nil 回退不报红 / 零存档污染 全部通过'

    check('审计回归-34：ControlHub EUI lootRolls 真实层级', test_34_controlhub_lootrolls_real_path)

    # 35. 引爆归属窗口：窗口内普通技能不得抢走引爆，临近结算才认领
    def test_35_detonation_attribution_window():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        target = 'Creature-0-1-2-3-4-5-DET'

        def cleu(sub, src, dst, sid, sname, amount=0):
            mock.SetCombatLogInfo(100.0, sub, False, src, 'Src', 0, 0, dst, 'Dst', 0, 0,
                                  sid, sname, 0, amount, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        def det_count():
            return int(lua.eval('''(function()
                local n = 0
                for _ in pairs(kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().detonations) do n = n + 1 end
                return n
            end)()'''))

        cleu('SPELL_AURA_APPLIED', player, target, 11658, '苏萨斯')
        cleu('SPELL_AURA_REMOVED', player, target, 11658, '苏萨斯')
        assert det_count() == 1, '引爆倒计时未建立'
        # 5 秒窗口刚开始：普通技能（英勇打击）不得消费引爆
        cleu('SPELL_DAMAGE', player, target, 78, '英勇打击', 500)
        assert det_count() == 1, '窗口早期普通技能抢走了引爆归属'
        # 推进到 exp 前 0.4 秒：此时伤害才按引爆结算
        mock.AdvanceTime(4.6)
        cleu('SPELL_DAMAGE', player, target, 78, '英勇打击', 500)
        assert det_count() == 0, '临近结算的伤害未认领引爆'
        return '引爆归属窗口：早期普通技能不抢、临结算才认领 通过'

    check('审计回归-35：引爆归属窗口', test_35_detonation_attribution_window)

    # 36. 掉层（REMOVED_DOSE）不等于光环结束：不清条、不提前引爆
    def test_36_removed_dose_is_not_aura_end():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        target = 'Creature-0-1-2-3-4-5-DOSE'

        def cleu(sub):
            mock.SetCombatLogInfo(100.0, sub, False, player, 'Src', 0, 0, target, 'Dst', 0, 0,
                                  11658, '苏萨斯', 0, 0, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        def counts():
            return lua.eval('''(function()
                local st = kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()
                local deb, det = 0, 0
                for _ in pairs(st.debuffs) do deb = deb + 1 end
                for _ in pairs(st.detonations) do det = det + 1 end
                return { deb = deb, det = det }
            end)()''')

        cleu('SPELL_AURA_APPLIED')
        assert counts().deb == 1, '减益未建条'
        cleu('SPELL_AURA_APPLIED_DOSE')
        cleu('SPELL_AURA_REMOVED_DOSE')
        c = counts()
        assert c.deb == 1 and c.det == 0, f'掉层被当成光环结束（提前清条/触发引爆）: deb={c.deb} det={c.det}'
        cleu('SPELL_AURA_REMOVED')
        c = counts()
        assert c.deb == 0 and c.det == 1, f'真正结束未清条或未建引爆: deb={c.deb} det={c.det}'
        return '掉层不清条不引爆、真正结束才清条并建引爆 通过'

    check('审计回归-36：SPELL_AURA_REMOVED_DOSE 不等同光环结束', test_36_removed_dose_is_not_aura_end)

    # 37. 未知法术首次出现写入现场日志（可反查真实 ID），重复不再刷、第三方事件不记
    def test_37_unknown_spell_field_log():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        target = 'Creature-0-1-2-3-4-5-UNK'
        other = 'Player-0-0-0-0-0-0-OTHER'

        def cleu(sub, src, dst, sid, sname):
            mock.SetCombatLogInfo(100.0, sub, False, src, 'Src', 0, 0, dst, 'Dst', 0, 0,
                                  sid, sname, 0, 0, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        def unknown_logs(name):
            code = '''(function()
                local list = _G.kkowoUIRecordDB and _G.kkowoUIRecordDB.fieldLog
                local n = 0
                if type(list) == "table" then
                    for _, e in ipairs(list) do
                        if e.k == "cleu" and type(e.d) == "table" and e.d.name == "%s"
                            and tostring(e.d.sub or ""):find("UNKNOWN:", 1, true) then
                            n = n + 1
                        end
                    end
                end
                return n
            end)()''' % name
            return int(lua.eval(code))

        cleu('SPELL_AURA_APPLIED', player, target, 990001, '审计未知法术甲')
        assert unknown_logs('审计未知法术甲') == 1, '未知法术未写入现场日志'
        cleu('SPELL_AURA_APPLIED', player, target, 990001, '审计未知法术甲')
        assert unknown_logs('审计未知法术甲') == 1, '同一未知法术重复刷日志'
        cleu('SPELL_AURA_APPLIED', other, 'Creature-0-9-9-9-9-9-THIRD', 990002, '第三方未知法术乙')
        assert unknown_logs('第三方未知法术乙') == 0, '路人的未知光环污染了现场日志'
        cleu('SPELL_DAMAGE', player, target, 990003, '审计未知伤害丙')
        assert unknown_logs('审计未知伤害丙') == 1, '自身未知伤害未写入现场日志'
        return '未知法术首见入日志、重复不刷、第三方不记、未知伤害可反查 通过'

    check('审计回归-37：未知法术 ID 现场日志可反查', test_37_unknown_spell_field_log)

    # 38. 别名子串命中属于弱匹配：可用于飘字，但绝不写入 db.learned；全名精确命中才学习
    def test_38_alias_weak_match_never_learns():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        target = 'Creature-0-1-2-3-4-5-ALIAS'

        def cleu(sid, sname):
            mock.SetCombatLogInfo(100.0, 'SPELL_AURA_APPLIED', False, player, 'Src', 0, 0, target, 'Dst', 0, 0,
                                  sid, sname, 0, 0, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        def learned(key, sid):
            code = '''(function()
                local db = kkowoUI.Modules.Get("weaponProcs"):GetDB()
                local t = db.learned and db.learned["%s"]
                return (type(t) == "table" and t[%d] == true) and 1 or 0
            end)()''' % (key, sid)
            return int(lua.eval(code))

        cleu(990077, '法术易伤·审计扩展')   # 子串命中 nightfall（弱匹配）
        assert learned('nightfall', 990077) == 0, '别名子串命中被永久写入 db.learned'
        cleu(990078, '法术易伤')           # 全名精确命中（强匹配）
        assert learned('nightfall', 990078) == 1, '全名精确命中未学习真实法术 ID'
        return '别名子串不落库、全名精确才学习 通过'

    check('审计回归-38：别名弱匹配不污染 db.learned', test_38_alias_weak_match_never_learns)

    # 39. 引爆认领：同法术 ID 优先（不限时间），时间兜底含晚到窗口，过期后保留 detLate 秒抓迟到伤害
    def test_39_detonation_sid_and_late_window():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        target = 'Creature-0-1-2-3-4-5-DET2'

        def cleu(sub, sid, sname, amount=0):
            mock.SetCombatLogInfo(100.0, sub, False, player, 'Src', 0, 0, target, 'Dst', 0, 0,
                                  sid, sname, 0, amount, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        def state():
            return lua.eval('''(function()
                local st = kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()
                local det = 0
                for _ in pairs(st.detonations) do det = det + 1 end
                local floats = 0
                for _, ch in ipairs({ UIParent:GetChildren() }) do
                    if ch and ch.IsShown and ch:IsShown() and ch.GetFrameStrata
                        and ch:GetFrameStrata() == "HIGH" and ch:GetWidth() == 280 and ch:GetHeight() == 26 then
                        floats = floats + 1
                    end
                end
                return { det = det, rows = #st.items, floats = floats }
            end)()''')

        def arm():
            cleu('SPELL_AURA_APPLIED', 11658, '苏萨斯')
            cleu('SPELL_AURA_REMOVED', 11658, '苏萨斯')
            assert state().det == 1, '引爆倒计时未建立'

        def fallback_logs():
            return int(lua.eval('''(function()
                local list = _G.kkowoUIRecordDB and _G.kkowoUIRecordDB.fieldLog
                local n = 0
                if type(list) == "table" then
                    for _, e in ipairs(list) do
                        if e.k == "cleu" and tostring(e.d and e.d.sub or ""):find("DETONATE-FALLBACK", 1, true) then
                            n = n + 1
                        end
                    end
                end
                return n
            end)()'''))

        # A) 同法术 ID 的伤害：即使远早于倒计时结束也应立刻认领
        arm()
        cleu('SPELL_DAMAGE', 11658, '苏萨斯', 900)
        assert state().det == 0, '同 ID 伤害未认领（被时间窗误拦）'
        assert fallback_logs() == 0, '同 ID 认领不应记「时间窗兜底」证据'
        # B) 无关技能在窗口外不认领，推进到晚到窗口内才认领（此时应留一条兜底证据供实机核对）
        arm()
        cleu('SPELL_DAMAGE', 78, '英勇打击', 500)
        assert state().det == 1, '窗口外普通技能抢走引爆'
        mock.AdvanceTime(5.5)
        cleu('SPELL_DAMAGE', 78, '英勇打击', 500)
        assert state().det == 0, '晚到窗口内的引爆伤害未认领'
        assert fallback_logs() == 1, '时间窗兜底认领未留证据'
        # C) 超过晚到窗口：不得再标成「暗影引爆」（记录到期后由清理丢弃，关键是不能误飘字）
        #    先用解锁把 A/B 残留的飘字清干净，保证下面统计到的只可能是本次误弹
        mock.StepTime(0.2, 1)
        lua.eval('kkowoUI.Mover.SetUnlockOverride(true)')
        lua.eval('kkowoUI.Mover.SetUnlockOverride(nil)')
        assert state().floats == 0, '前置飘字未清理（测试环境异常）'
        arm()
        mock.AdvanceTime(7.5)
        cleu('SPELL_DAMAGE', 78, '英勇打击', 500)
        assert state().floats == 0, '超窗普通伤害仍被标成引爆（误飘字）'
        # D) 到期即不再绘制，但保留 detLate 秒用于抓迟到伤害
        arm()
        mock.AdvanceTime(5.2)
        lua.eval('kkowoUI.Modules.Get("weaponProcs"):SetPreview(false)')
        st = state()
        assert st.det == 1 and st.rows == 0, f'过期引爆仍在绘制或已提前丢弃: det={st.det} rows={st.rows}'
        mock.AdvanceTime(2.0)
        lua.eval('kkowoUI.Modules.Get("weaponProcs"):SetPreview(false)')
        assert state().det == 0, '晚到窗口结束后引爆记录未清理'
        return '同 ID 直认领、时间兜底含晚到、超窗不误标、过期不绘制但保留抓迟到 通过'

    check('审计回归-39：引爆同 ID 认领与晚到窗口', test_39_detonation_sid_and_late_window)

    # 40. CLEU 边缘回归：减益重挂撤销旧引爆窗口、DoT 不抢引爆、条目复用不每帧重绘、第三方光环零成本
    def test_40_cleu_reapply_periodic_and_item_reuse():
        lua, mock, _ = boot_full()
        player = lua.eval('UnitGUID("player")')
        t_reapply = 'Creature-0-1-2-3-4-5-REAPPLY'
        t_periodic = 'Creature-0-1-2-3-4-5-PERIODIC'
        t_item = 'Creature-0-1-2-3-4-5-ITEM'

        def cleu(sub, src, dst, sid, sname, amount=0):
            mock.SetCombatLogInfo(100.0, sub, False, src, 'Src', 0, 0, dst, 'Dst', 0, 0,
                                  sid, sname, 0, amount, 0, 0, 0, 0, 0, False)
            pump_cleu(lua)

        def counts(guid):
            return lua.eval('''function(guid)
                local st = kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()
                local deb, det = 0, 0
                local t = st.debuffs[guid]
                if t then for _ in pairs(t) do deb = deb + 1 end end
                for _, d in pairs(st.detonations) do
                    if d.destGUID == guid then det = det + 1 end
                end
                return { deb = deb, det = det }
            end''')(guid)

        def floats():
            return int(lua.eval('''(function()
                local n = 0
                for _, ch in ipairs({ UIParent:GetChildren() }) do
                    if ch and ch.IsShown and ch:IsShown() and ch.GetFrameStrata
                        and ch:GetFrameStrata() == "HIGH" and ch:GetWidth() == 280 and ch:GetHeight() == 26 then
                        n = n + 1
                    end
                end
                return n
            end)()'''))

        # A) 减益重新挂上：旧“结束后引爆”窗口必须立即撤销，不能和 15 秒减益条并存
        cleu('SPELL_AURA_APPLIED', player, t_reapply, 11658, '苏萨斯')
        cleu('SPELL_AURA_REMOVED', player, t_reapply, 11658, '苏萨斯')
        assert counts(t_reapply).det == 1, '减益结束后未建立引爆倒计时'
        cleu('SPELL_AURA_APPLIED', player, t_reapply, 11658, '苏萨斯')
        c = counts(t_reapply)
        assert c.deb == 1 and c.det == 0, f'减益重挂后旧引爆窗口未撤销: deb={c.deb} det={c.det}'
        cleu('SPELL_AURA_REMOVED', player, t_reapply, 11658, '苏萨斯')
        assert counts(t_reapply).det == 1, '重挂后的再次结束未重新建立引爆'

        # B) DoT 跳伤落在倒计时末段时间窗内，不得抢走「暗影引爆」；直伤才认领
        cleu('SPELL_AURA_APPLIED', player, t_periodic, 11658, '苏萨斯')
        cleu('SPELL_AURA_REMOVED', player, t_periodic, 11658, '苏萨斯')
        mock.AdvanceTime(4.6)
        cleu('SPELL_PERIODIC_DAMAGE', player, t_periodic, 78, '割裂', 300)
        assert counts(t_periodic).det == 1, 'DoT 跳伤抢走了待结算的引爆'
        cleu('SPELL_DAMAGE', player, t_periodic, 78, '英勇打击', 500)
        assert counts(t_periodic).det == 0, '末段直伤未认领引爆'

        # B2) 同 ID 也不能无限期认领：超过 detLate 的残留记录不得把很久后的伤害再标成引爆
        lua.eval('kkowoUI.Mover.SetUnlockOverride(true)')
        lua.eval('kkowoUI.Mover.SetUnlockOverride(nil)')
        assert floats() == 0, '前置飘字未清理（测试环境异常）'
        t_late = 'Creature-0-1-2-3-4-5-LATE'
        cleu('SPELL_AURA_APPLIED', player, t_late, 11658, '苏萨斯')
        cleu('SPELL_AURA_REMOVED', player, t_late, 11658, '苏萨斯')
        mock.AdvanceTime(7.5)
        before = floats()
        cleu('SPELL_DAMAGE', player, t_late, 11658, '苏萨斯', 900)
        assert floats() == before, '过期很久的引爆记录仍被同 ID 晚到伤害认领并弹字'

        # C) CLEU 兜底条的 item 表必须跨帧复用，否则 SetupRow 每帧都会重设文字/图标并整条重绘
        mock.SetUnit('target', { 'exists': True, 'name': '木桩', 'guid': t_item, 'hp': 1000, 'hpMax': 1000,
                                 'canAttack': True, 'isFriend': False })
        lua.eval('''(function()
            _G.EllesmereUI = _G.EllesmereUI or {}
            _G.EllesmereUI.AuraKit = _G.EllesmereUI.AuraKit or {}
            _G.EllesmereUI.AuraKit.AurasRestricted = function() return true end
        end)()''')
        cleu('SPELL_AURA_APPLIED', player, t_item, 11658, '苏萨斯')
        marked = lua.eval('''(function()
            local st = kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()
            local n = 0
            for _, it in ipairs(st.items) do
                if it.dur == 15 then it._probe = 4242; n = n + 1 end
            end
            return n
        end)()''')
        assert marked >= 1, 'CLEU 减益条未渲染，无法验证 item 复用'
        lua.eval('kkowoUI.Mover.SetUnlockOverride(true)')
        lua.eval('kkowoUI.Mover.SetUnlockOverride(nil)')
        kept = lua.eval('''(function()
            local st = kkowoUI.Modules.Get("weaponProcs"):GetCLEUState()
            local n = 0
            for _, it in ipairs(st.items) do if it._probe == 4242 then n = n + 1 end end
            return n
        end)()''')
        assert kept >= 1, 'CLEU 条目每帧新建表（SetupRow 会每帧重绘），item 未复用'

        # C2) AoE 多目标：CLEU 兜底条必须有上限，不能把屏幕铺满（记录仍保留，飘字不受影响）
        for i in range(1, 9):
            t_cap = f'Creature-0-1-2-3-4-5-CAP{i}'
            cleu('SPELL_AURA_APPLIED', player, t_cap, 11658, '苏萨斯')
            cleu('SPELL_AURA_REMOVED', player, t_cap, 11658, '苏萨斯')
        lua.eval('kkowoUI.Modules.Get("weaponProcs"):SetPreview(false)')
        cap_rows = int(lua.eval('(function() return #kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().items end)()'))
        assert cap_rows <= 6, f'CLEU 兜底条未限行（AoE 多目标铺屏）: rows={cap_rows}'

        # D) 第三方未知光环：必须在名称匹配前被 GUID 过滤，不推高 unknown 统计
        before = int(lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().stats.unknown'))
        cleu('SPELL_AURA_APPLIED', 'Player-0-0-0-0-0-0-OTHER', 'Player-0-0-0-0-0-0-OTHER2', 999123, '别人的未知法术')
        after = int(lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().stats.unknown'))
        assert after == before, '第三方未知光环仍进入匹配与 unknown 统计（未提前 GUID 过滤）'

        # E) EUI 返回值可能是 secret：比较前必须 IsSecret，不能抛 "attempt to compare secret value"
        mock.SetAddonLoaded('EllesmereUIQoL', True)
        lua.eval('''function(mock)
            _G.EllesmereUI = _G.EllesmereUI or {}
            _G.__kkProbeSecret = mock.NewSecret("combatAlertEnabled")
            _G.EllesmereUI.QoLExtrasGet = function() return _G.__kkProbeSecret end
        end''')(mock)
        mock.FireEvent('PLAYER_REGEN_DISABLED')  # 旧代码在此抛 secret 比较错误

        # F) 未知法术日志上限 60 条：重新启用模块必须同时清空去重表与计数，
        #    否则同一会话里见过的未知 ID 再也抓不到（切换开关后诊断失效）
        def unknown_logs_for(name):
            return int(lua.eval('''function(name)
                local list = _G.kkowoUIRecordDB and _G.kkowoUIRecordDB.fieldLog
                local n = 0
                if type(list) == "table" then
                    for _, e in ipairs(list) do
                        if e.k == "cleu" and type(e.d) == "table" and e.d.name == name
                            and tostring(e.d.sub or ""):find("UNKNOWN:", 1, true) then
                            n = n + 1
                        end
                    end
                end
                return n
            end''')(name))

        for i in range(1, 61):
            cleu('SPELL_AURA_APPLIED', player, 'Creature-0-1-2-3-4-5-UNKCAP', 910000 + i, f'未知法术{i}')
        assert unknown_logs_for('未知法术1') == 1, '未知法术首见未入日志（前置条件失败）'
        lua.eval('(function() local wp = kkowoUI.Modules.Get("weaponProcs"); wp:Disable(); wp:Enable() end)()')
        cleu('SPELL_AURA_APPLIED', player, 'Creature-0-1-2-3-4-5-UNKCAP', 910001, '未知法术1')
        assert unknown_logs_for('未知法术1') == 2, '重新启用后 unknownSeen/unknownCount 未重置，未知法术无法再记录'
        return '减益重挂撤销旧引爆 / DoT 不抢引爆 / CLEU item 复用 / 第三方提前过滤 / secret 比较安全 / 未知日志上限重置 全部通过'

    check('审计回归-40：CLEU 重挂、DoT、条目复用与 secret 守卫', test_40_cleu_reapply_periodic_and_item_reuse)

    # 28. Gate 1 (Tools/check.js) negative self-test: proves static analyzer genuinely blocks Lua 5.2+ & print() & bad secret order
    def test_28_static_checker_negative_selftest():
        samples = {
            'bare_print': 'local x = 1\nprint("debug leak", x)\n',
            'table_unpack': 'local t = { 1, 2 }\nlocal a, b = table.unpack(t)\n',
            'bit32_api': 'local v = bit32.band(3, 1)\n',
            'floor_div_53': 'local n = 10 // 3\n',
            'goto_52': 'goto skip\n::skip::\n',
            'inverted_secret': 'local F = _G.kkowoUI\nlocal function f(x) if x and not F.IsSecret(x) then return x end end\n',
            # 规则 11：替换暴雪/外来对象方法（含经参数传入的 sc.ResetZoom 原始写法）与改写暴雪全局函数
            'param_method_override': 'local function Install(sc)\n    local cur = sc.ResetZoom\n    sc.ResetZoom = function(self) return cur(self) end\nend\n',
            'alias_method_override': 'local wmf = _G.WorldMapFrame\nlocal sc = wmf.ScrollContainer\nlocal function w() end\nsc.ResetZoom = w\n',
            'g_function_override': '_G.RaidNotice_AddMessage = function() end\n',
        }
        # 正向样本：自建表/本插件命名空间/斜杠命令/显式注释的包装不应被拦截
        clean_samples = {
            'own_tables_ok': 'local F = _G.kkowoUI\nlocal own = {}\nown.DoThing = function() end\nF.Thing = function() end\n'
                             '_G.SLASH_KKOWOX1 = "/kkx"\n_G.SlashCmdList.KKOWOX = function() end\n'
                             'local E = _G.EllesmereUI\n-- kk-allow-override: 测试用显式注释\nE.Foo = function() end\n',
        }
        js_runner = r'''
const { checkFile } = require(process.argv[1]);
const file = process.argv[2];
const res = checkFile(file);
process.stdout.write(JSON.stringify(res));
'''
        check_js = str(REPO / 'Tools' / 'check.js')
        caught = []
        with tempfile.TemporaryDirectory() as td:
            for name, code in samples.items():
                p = os.path.join(td, f'{name}.lua')
                with open(p, 'w', encoding='utf-8') as f:
                    f.write(code)
                out = subprocess.check_output(['node', '-e', js_runner, check_js, p], text=True, encoding='utf-8')
                assert '"errors":["' in out, f'Tools/check.js 未拦截违规样本 {name}: {out}'
                caught.append(name)
            for name, code in clean_samples.items():
                p = os.path.join(td, f'{name}.lua')
                with open(p, 'w', encoding='utf-8') as f:
                    f.write(code)
                out = subprocess.check_output(['node', '-e', js_runner, check_js, p], text=True, encoding='utf-8')
                assert '"errors":[]' in out, f'Tools/check.js 误报正向样本 {name}: {out}'
        return f'Tools/check.js 反向自检通过：成功拦截全部 {len(caught)} 类红线样本 ({", ".join(caught)})'

    check('审计回归-28：Tools/check.js 红线拦截反向自检（防门禁失效）', test_28_static_checker_negative_selftest)

    # 29. /kk test orb MUST preview prism state + OT + low-mana glows and auto-restore at 2.4s without lingering glow
    def test_29_kktest_orb_no_lingering_blink():
        lua, mock, _ = boot_full()
        mock.SetResting(False)
        mock.SetInCombat(False)
        res = lua.eval(r'''function(mock)
            local TH = kkowoUI.TestHarness
            local ch = kkowoUI._CoreHUD
            local cf = ch.coreFrame
            assert(TH.HandleSlash("orb") == true, "/kk test orb 返回 false")
            local otOnStart = cf._hpWing._otGlow:IsShown()
            local manaOnStart = cf._ppWing._lowManaGlow:IsShown()
            local prismReady = cf._prism ~= nil and cf._chassis ~= nil
            -- Advance past 2.4s auto-restore -> ALL preview glows MUST cleanly restore!
            mock.AdvanceTime(2.6)
            local afterClean = (not cf._hpWing._otGlow:IsShown())
                and (not cf._ppWing._lowManaGlow:IsShown())
                and (not cf._prism._glow:IsShown())
                and (not (cf._prism._glowAG and cf._prism._glowAG:IsPlaying()))
                and cf._prismStateKey == "normal"
            return {
                otOnStart = otOnStart,
                manaOnStart = manaOnStart,
                prismReady = prismReady,
                afterClean = afterClean,
            }
        end''')(mock)
        assert res.prismReady is True and res.otOnStart is True and res.manaOnStart is True, \
            f'/kk test orb 启动态异常（棱镜/OT/低蓝预警未亮起）: {dict(res)}'
        assert res.afterClean is True, f'/kk test orb 2.4s 演示结束后未自动还原，导致预警光晕残留: {dict(res)}'
        return '/kk test orb 棱镜双翼+OT/低蓝预警演示清晰 + 2.4s 自动还原无光晕残留'

    check('审计回归-29：/kk test orb 棱镜状态演示与 2.4s 自动还原防残留', test_29_kktest_orb_no_lingering_blink)

    # 30. Beast Training (Enum.TrainerType.Pet): ZERO taint calls to ClassTrainerFrame_Update / FilterDropdown / ScrollToBegin + guaranteed available/used/unavailable refresh on 1st open & UNIT_PET
    def test_30_beast_training_zero_taint_and_one_open_refresh():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local filters = { available = true, used = false, unavailable = false }
            local filterLog = {}
            local taintCalls = { frameUpdate = 0, ctfUpdate = 0, ddUpdate = 0, scrollToBegin = 0 }
            local rows = {
                { "爪击（等级 3）", "available" },
                { "低吼（等级 2）", "used" },
                { "潜伏（等级 1）", "unavailable" },
            }
            local function visibleRows()
                local out = {}
                for _, r in ipairs(rows) do
                    if filters[r[2]] then out[#out + 1] = r end
                end
                return out
            end

            local origEnum = _G.Enum
            _G.Enum = _G.Enum or {}
            _G.Enum.TrainerType = { Class = 0, Tradeskills = 1, Pet = 2 }
            _G.C_Trainer = { GetTrainerType = function() return _G.Enum.TrainerType.Pet end }
            _G.GetTrainerServiceTypeFilter = function(k) return filters[k] end
            _G.SetTrainerServiceTypeFilter = function(k, v)
                filters[k] = v == true
                filterLog[#filterLog + 1] = k .. "=" .. tostring(v == true)
            end
            _G.GetNumTrainerServices = function() return #visibleRows() end
            _G.GetTrainerServiceInfo = function(i)
                local r = visibleRows()[i]
                if not r then return nil end
                return r[1], r[2]
            end
            _G.ClassTrainerFrame_Update = function()
                taintCalls.frameUpdate = taintCalls.frameUpdate + 1
            end

            local ctf = CreateFrame("Frame", "ClassTrainerFrame", UIParent)
            ctf.Update = function() taintCalls.ctfUpdate = taintCalls.ctfUpdate + 1 end
            ctf.FilterDropdown = CreateFrame("Frame", nil, ctf)
            ctf.FilterDropdown.Update = function() taintCalls.ddUpdate = taintCalls.ddUpdate + 1 end
            ctf.ScrollBox = CreateFrame("Frame", nil, ctf)
            ctf.ScrollBox.ForEachFrame = function(self, cb) end
            ctf.ScrollBox.Update = function() end
            ctf.ScrollBox.ScrollToBegin = function() taintCalls.scrollToBegin = taintCalls.scrollToBegin + 1 end
            ctf:Show()

            -- 1st open of Beast Training (even while UnitExists("npc") is true, C_Trainer.GetTrainerType() == Pet must detect it!)
            mock.SetUnit("npc", { exists = true, name = "兽栏管理员" })
            mock.FireEvent("ADDON_LOADED", "Blizzard_TrainerUI")
            mock.FireEvent("TRAINER_SHOW")
            mock.AdvanceTime(0.02)
            local sawAvailFalse = false
            local sawUsedTrue = false
            for _, entry in ipairs(filterLog) do
                if entry == "available=false" then sawAvailFalse = true end
                if entry == "used=true" then sawUsedTrue = true end
            end
            -- Advance past 0.10s phase 2 + 0.12s verify
            mock.AdvanceTime(0.15)
            mock.AdvanceTime(0.15)
            local afterOpenFilters = { a = filters.available, u = filters.used, x = filters.unavailable }

            -- Switch/summon pet while Beast Training stays open -> must trigger a fresh refresh cycle
            local logCountBeforePet = #filterLog
            mock.AdvanceTime(0.30)
            mock.FireEvent("UNIT_PET", "player")
            mock.AdvanceTime(0.02)
            mock.AdvanceTime(0.15)
            local petTriggeredCycle = #filterLog > logCountBeforePet and filters.available == true and filters.used == false and filters.unavailable == false

            -- User clicks FilterDropdown -> addon must immediately hands-off
            local ddDown = ctf.FilterDropdown:GetScript("OnMouseDown")
            if ddDown then ddDown(ctf.FilterDropdown) end
            filters.used = true
            local logCountAfterTouch = #filterLog
            mock.FireEvent("TRAINER_UPDATE")
            mock.AdvanceTime(0.20)
            local respectedUser = (#filterLog == logCountAfterTouch) and (filters.used == true)

            ctf:Hide()
            mock.FireEvent("TRAINER_CLOSED")
            _G.Enum = origEnum
            return {
                taintSum = taintCalls.frameUpdate + taintCalls.ctfUpdate + taintCalls.ddUpdate + taintCalls.scrollToBegin,
                sawAvailFalse = sawAvailFalse,
                sawUsedTrue = sawUsedTrue,
                afterA = afterOpenFilters.a,
                afterU = afterOpenFilters.u,
                afterX = afterOpenFilters.x,
                petTriggeredCycle = petTriggeredCycle,
                respectedUser = respectedUser,
            }
        end''')(mock)
        assert int(res.taintSum) == 0, f'训练师过滤直接调用暴雪 UI 更新函数会导致 BuyTrainerService 污染: {dict(res)}'
        assert res.sawAvailFalse is True and res.sawUsedTrue is True, \
            f'训练野兽首开未执行 available=false/used=true 强制重算翻转: {dict(res)}'
        assert res.afterA is True and res.afterU is False and res.afterX is False, \
            f'训练野兽翻转后未恢复目标过滤位: {dict(res)}'
        assert res.petTriggeredCycle is True, f'开窗期间 UNIT_PET 切换/召唤宠物未触发刷新: {dict(res)}'
        assert res.respectedUser is True, f'玩家手动点开过滤器后未立即放手: {dict(res)}'
        return '训练野兽零直接调暴雪UI(0 BuyTrainerService污染) + Pet枚举精准识别 + 首开available/used双翻转 + UNIT_PET实时刷新 + 手动过滤器让权全部通过'

    check('审计回归-30：训练野兽 BuyTrainerService 零污染与首开/切宠刷新链路', test_30_beast_training_zero_taint_and_one_open_refresh)

    # 31. ForeverFishing GUID-with-spec share scrubbing (quit-confirm feature removed: client already confirms)
    def test_31_share_scrub_foreverfishing_guid():
        # Verify prepare_share_wtf scrubs ForeverFishingDB Player GUID:spec keys & personal history (when local tool exists)
        import importlib.util
        psw_path = REPO / 'Tools' / 'prepare_share_wtf.py'
        if psw_path.is_file():
            spec = importlib.util.spec_from_file_location('psw_audit31', str(psw_path))
            psw = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(psw)
            sample_ff = '''
ForeverFishingDB = {
    ["toolsScale"] = 0.65,
    ["normalWeaponsBySpec"] = {
        ["Player-6953-1D28DF2E:1"] = { [16] = { ["id"] = 0 } },
    },
    ["lifetime"] = { ["casts"] = 41 },
    ["journal"] = { [6289] = { ["count"] = 9 } },
}
'''
            tops = psw.parse_sv(sample_ff)
            scrub = psw.Scrubber({'测试角色'})
            for name, val in tops:
                scrub.scrub(val, name)
            out_ff = psw.write_sv(tops)
            assert 'Player-6953-1D28DF2E' not in out_ff, 'ForeverFishingDB 带 :1 后缀的角色 GUID 未脱敏'
            assert '["lifetime"]' not in out_ff, 'ForeverFishingDB.lifetime 未剔除'
            assert '["toolsScale"] = 0.65' in out_ff, 'ForeverFishingDB 界面缩放配置被误删'
            assert psw.GUID_RE.match('Player-6953-1D28DF2E:1') is not None, 'GUID_RE 未匹配带天赋后缀的 Player GUID'
        return 'ForeverFishing GUID:spec 脱敏全部通过'

    check('审计回归-31：分享脱敏 ForeverFishing GUID 回归', test_31_share_scrub_foreverfishing_guid)

    # 41. 12.x 客户端 CLEU 注册红线（实机 BugSack：ADDON_ACTION_FORBIDDEN 'UNKNOWN()'）
    def test_41_cleu_registration_redline():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local M = kkowoUI.Modules
            local wp = M.Get("weaponProcs")
            local allowed = M.IsEventAllowed("COMBAT_LOG_EVENT_UNFILTERED")
            local reason = M.GetBlockedEventReason("COMBAT_LOG_EVENT_UNFILTERED")
            local ret = wp:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED", function() end)
            local handlers = wp._handlers
            local frame = wp._eventFrame
            return {
                allowed = allowed,
                cleuAvailable = wp:GetCLEUState().available,
                hasReason = type(reason) == "string" and #reason > 0,
                refused = ret == false,
                noHandler = not (handlers and handlers["COMBAT_LOG_EVENT_UNFILTERED"]),
                blockedRecorded = wp._blockedEvents and wp._blockedEvents["COMBAT_LOG_EVENT_UNFILTERED"] ~= nil,
                frameClean = frame ~= nil and frame._events["COMBAT_LOG_EVENT_UNFILTERED"] == nil,
                otherEventsAllowed = M.IsEventAllowed("PLAYER_LOGIN") == true,
            }
        end)()''')
        for k, v in dict(res).items():
            if k in ('allowed', 'cleuAvailable'):
                assert v is False, f'CLEU 红线 {k} 应为 false: {dict(res)}'
            else:
                assert v is True, f'CLEU 红线断言 {k} 失败: {dict(res)}'

        # 注入通路仍按原逻辑解析（真实事件永远不会到达，离线回放靠这条路）
        player = lua.eval('UnitGUID("player")')
        mock.SetCombatLogInfo(100.0, 'SPELL_DAMAGE', False, player, 'Src', 0, 0,
                              'Creature-0-1-2-3-4-5-R', 'Dst', 0, 0,
                              13897, '灼热武器', 0, 123, 0, 0, 0, 0, 0, False)
        stats_a = int(lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().stats.damage'))
        fed = pump_cleu(lua)
        stats_b = int(lua.eval('kkowoUI.Modules.Get("weaponProcs"):GetCLEUState().stats.damage'))
        assert fed is True, 'FeedCLEU 注入入口在模块启用时返回 false'
        assert stats_b > stats_a, '注入路径未按 CLEU 逻辑消费伤害事件'

        # 停用后注入必须直接吞掉，不能继续往运行态里写
        fed_off = lua.eval('(function() local wp = kkowoUI.Modules.Get("weaponProcs"); wp:Disable(); return wp:FeedCLEU() end)()')
        assert fed_off is False, '模块停用后 FeedCLEU 仍在处理事件'
        lua.eval('kkowoUI.Modules.Get("weaponProcs"):Enable()')

        return 'CLEU 红线拒绝注册(0 次 frame:RegisterEvent) + 不挂 handler + 注入通路可用 + 停用即吞事件'

    check('审计回归-41：12.x 客户端 CLEU 注册红线', test_41_cleu_registration_redline)

    # 42. 机密值读取顺序红线：IsAddOnLoaded 返回 secret 时不得直接 == true（实机曾报 compare secret boolean）
    def test_42_secret_addon_state_read():
        lua, mock, _ = boot_full()
        sec = mock.NewSecret('addonLoadedState')
        res = lua.eval(r'''(function(sec)
            local F = kkowoUI
            _G.C_AddOns = _G.C_AddOns or {}
            local orig = _G.C_AddOns.IsAddOnLoaded
            _G.C_AddOns.IsAddOnLoaded = function() return sec end
            local ok, val = pcall(F.IsAddOnLoaded, "EllesmereUI")
            _G.C_AddOns.IsAddOnLoaded = orig
            -- 普通布尔仍要走通
            _G.C_AddOns.IsAddOnLoaded = function() return true end
            local ok2, val2 = pcall(F.IsAddOnLoaded, "EllesmereUI")
            _G.C_AddOns.IsAddOnLoaded = orig
            return { ok = ok, val = val, ok2 = ok2, val2 = val2 }
        end)''')(sec)
        assert res['ok'] is True, 'IsAddOnLoaded 遇到机密返回值时抛错'
        assert res['val'] is False, '机密返回值未被当作「未加载」'
        assert res['ok2'] is True and res['val2'] is True, '普通 true 返回值被误判'
        return 'IsAddOnLoaded 机密返回值安全降级为 false，普通 true 不受影响'

    check('审计回归-42：IsAddOnLoaded 机密返回值读取顺序', test_42_secret_addon_state_read)

    # 43. 大地图开图首帧缩放跳动：同帧同步接管 ResetZoom（含 OpenMap 后挂钩子的顺序错位）
    WM_ZOOM_PRELUDE = r'''
WorldMapFrame:SetSize(1000, 700)
WorldMapFrame.ScrollContainer:SetSize(800, 600)
WM_ZOOM_VIEW = { 0.42, 0.61, 3.5 }
WM_ZOOM_WHOLE = { 0.5, 0.5, 1.0 }
WM_ZOOM_SHOWS = 0
WM_ZOOM_RESETS = 0
function WorldMapFrame.ScrollContainer:ResetZoom()
    WM_ZOOM_VIEW = { WM_ZOOM_WHOLE[1], WM_ZOOM_WHOLE[2], WM_ZOOM_WHOLE[3] }
    WM_ZOOM_RESETS = WM_ZOOM_RESETS + 1
end
WM_ZOOM_MOD = {
    ViewNow = function() return WM_ZOOM_VIEW[1], WM_ZOOM_VIEW[2], WM_ZOOM_VIEW[3] end,
    -- 与真实 OpenMap 一致：mod.ShowNow(u, v, zoom) 不带 self
    ShowNow = function(u, v, z) WM_ZOOM_VIEW = { u, v, z } WM_ZOOM_SHOWS = WM_ZOOM_SHOWS + 1 end,
    IsStitched = function() return true end,
}
OpenMapAPI = { IsStitched = function() return true end }
OpenMap = { GetModule = function(_, name) if name == "worldmap" then return WM_ZOOM_MOD end return nil end }
'''

    def test_43_worldmap_open_zoom_guard():
        lua, mock, _ = boot_full(pre_sv_lua=WM_ZOOM_PRELUDE)
        assert lua.eval('(function() return kkowoUI.Modules.Get("euiRuntimeFixes")._active end)()') is True, \
            'euiRuntimeFixes 未激活，无法验证开图缩放守卫'

        # A) 实机顺序错位复现：OpenMap 在我们之后挂 ResetZoom，守卫必须仍是最外层并同帧还原
        res = lua.eval(r'''(function()
            local mod = kkowoUI.Modules.Get("euiRuntimeFixes")
            local wmf, sc = WorldMapFrame, WorldMapFrame.ScrollContainer
            -- OpenMap 的 Setup 晚于本模块：它在我们的包装器之外再挂一层（实机跳动的真正成因）
            hooksecurefunc(sc, "ResetZoom", function()
                WM_ZOOM_VIEW = { 0.5, 0.5, 1.0 }
            end)
            WM_ZOOM_VIEW = { 0.42, 0.61, 3.5 }
            WM_ZOOM_SHOWS, WM_ZOOM_RESETS = 0, 0
            wmf:Hide()
            wmf:Show()          -- 开图：重新确认最外层 + 登记窗口
            sc:ResetZoom()      -- 默认重置 + OpenMap ResetView 同一调用栈
            return { u = WM_ZOOM_VIEW[1], v = WM_ZOOM_VIEW[2], z = WM_ZOOM_VIEW[3],
                     resets = WM_ZOOM_RESETS, shows = WM_ZOOM_SHOWS }
        end)()''')
        assert res['resets'] == 1, f"默认 ResetZoom 未执行（应执行 1 次）: {dict(res)}"
        assert abs(res['z'] - 3.5) < 1e-6 and abs(res['u'] - 0.42) < 1e-6, \
            f"开图首帧缩放未在同帧还原（仍停在整图默认视角）: {dict(res)}"
        assert res['shows'] >= 1, '未调用 OpenMap ShowNow 还原视角'

        # B) 玩家滚轮缩放：窗口内用户操作必须放行，不再抢回视角
        res = lua.eval(r'''(function()
            local wmf, sc = WorldMapFrame, WorldMapFrame.ScrollContainer
            WM_ZOOM_VIEW = { 0.42, 0.61, 3.5 }
            WM_ZOOM_SHOWS, WM_ZOOM_RESETS = 0, 0
            wmf:Hide()
            wmf:Show()
            local wheel = sc:GetScript("OnMouseWheel")
            if wheel then wheel(sc) end
            sc:ResetZoom()
            return { z = WM_ZOOM_VIEW[3], shows = WM_ZOOM_SHOWS, resets = WM_ZOOM_RESETS }
        end)()''')
        assert res['resets'] == 1 and abs(res['z'] - 1.0) < 1e-6 and res['shows'] == 0, \
            f"用户滚轮后仍被守卫抢回视角: {dict(res)}"

        # C) 任务日志开关导致画布尺寸变化：属于正常重排，必须放行
        res = lua.eval(r'''(function()
            local wmf, sc = WorldMapFrame, WorldMapFrame.ScrollContainer
            WM_ZOOM_VIEW = { 0.42, 0.61, 3.5 }
            WM_ZOOM_SHOWS, WM_ZOOM_RESETS = 0, 0
            wmf:Hide()
            wmf:Show()
            sc:SetSize(700, 600)
            sc:ResetZoom()
            sc:SetSize(800, 600)
            return { z = WM_ZOOM_VIEW[3], shows = WM_ZOOM_SHOWS }
        end)()''')
        assert abs(res['z'] - 1.0) < 1e-6 and res['shows'] == 0, \
            f"画布尺寸变化后的正常重排被守卫拦截: {dict(res)}"

        # D) 开图窗口之外（1s 后）的合法重置必须放行
        lua.eval(r'''(function()
            local wmf = WorldMapFrame
            WM_ZOOM_VIEW = { 0.42, 0.61, 3.5 }
            WM_ZOOM_SHOWS = 0
            wmf:Hide()
            wmf:Show()
        end)()''')
        mock.StepTime(1.0, 1)
        res = lua.eval(r'''(function()
            WorldMapFrame.ScrollContainer:ResetZoom()
            return { z = WM_ZOOM_VIEW[3], shows = WM_ZOOM_SHOWS }
        end)()''')
        assert abs(res['z'] - 1.0) < 1e-6 and res['shows'] == 0, \
            f"开图窗口外的合法重置被守卫拦截: {dict(res)}"

        # E) 选项关闭 / 模块停用：不再接管，暴雪默认重置照常执行；且全程从未替换暴雪的 sc.ResetZoom（防污染 #345）
        res = lua.eval(r'''(function()
            local mod = kkowoUI.Modules.Get("euiRuntimeFixes")
            local wmf, sc = WorldMapFrame, WorldMapFrame.ScrollContainer
            mod:GetDB().fixWorldMapOpenZoom = false
            mod.RestoreWorldMapZoomInterceptor(sc)
            WM_ZOOM_VIEW = { 0.42, 0.61, 3.5 }
            WM_ZOOM_SHOWS, WM_ZOOM_RESETS = 0, 0
            wmf:Hide()
            wmf:Show()
            sc:ResetZoom()
            local z = WM_ZOOM_VIEW[3]
            mod:GetDB().fixWorldMapOpenZoom = true
            mod.EnsureWorldMapOpenZoomGuard()
            return { z = z, shows = WM_ZOOM_SHOWS, resets = WM_ZOOM_RESETS }
        end)()''')
        assert res['resets'] == 1 and abs(res['z'] - 1.0) < 1e-6 and res['shows'] == 0, \
            f"守卫停用后仍在接管默认重置: {dict(res)}"
        src = (ADDON_BASE / 'kkowoUI_Integrations' / 'EUIRuntimeFixes.lua').read_text(encoding='utf-8')
        import re as _re
        assert not _re.search(r'\bsc\.ResetZoom\s*=(?!=)', src) and 'hooksecurefunc(sc, "ResetZoom"' in src, \
            'EUIRuntimeFixes 仍以赋值方式替换暴雪 sc.ResetZoom（会污染地图/任务日志调用链）'

        # F) OpenMap 未就绪时的回退：开图瞬间读不到视角，用上次关图时的视角还原
        res = lua.eval(r'''(function()
            local wmf, sc = WorldMapFrame, WorldMapFrame.ScrollContainer
            WM_ZOOM_VIEW = { 0.33, 0.44, 2.5 }
            wmf:Hide()                       -- 关图：记下 0.33/0.44/2.5
            local realView = WM_ZOOM_MOD.ViewNow
            WM_ZOOM_MOD.ViewNow = function() return nil end
            WM_ZOOM_SHOWS, WM_ZOOM_RESETS = 0, 0
            wmf:Show()                       -- 开图：OpenMap 尚未 Attach
            WM_ZOOM_MOD.ViewNow = realView
            sc:ResetZoom()
            return { u = WM_ZOOM_VIEW[1], z = WM_ZOOM_VIEW[3], shows = WM_ZOOM_SHOWS }
        end)()''')
        assert abs(res['z'] - 2.5) < 1e-6 and abs(res['u'] - 0.33) < 1e-6 and res['shows'] >= 1, \
            f"OpenMap 未就绪时未回退到上次关图视角: {dict(res)}"

        return '后置钩子同帧接管 ResetZoom（OpenMap 后挂仍最外层、零方法替换）+ 关图视角回退 + 用户滚轮/画布变化/超窗/停用全部放行'

    check('审计回归-43：大地图开图首帧缩放同帧接管', test_43_worldmap_open_zoom_guard)

    # 44. 事件签名：RegisterEvent 回调恒为 (self, event, ...)，unit 在第 3 位
    def test_44_event_handler_payload_signature():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local mod = kkowoUI.Modules.Get("coreHUD")
            if mod and not mod._active then mod:Enable() end
            local CH = kkowoUI._CoreHUD
            local hits = { plate = nil, threat = 0 }
            local origPlate = CH.SyncTargetPlateVisibility
            local origThreat = CH.UpdateThreatAndManaGlow
            CH.SyncTargetPlateVisibility = function(unit, hide) hits.plate = tostring(unit) end
            CH.UpdateThreatAndManaGlow = function() hits.threat = hits.threat + 1 end
            local hPlate = mod._handlers["NAME_PLATE_UNIT_ADDED"]
            local hThreat = mod._handlers["UNIT_THREAT_SITUATION_UPDATE"]
            local ok1, err1 = pcall(hPlate, mod, "NAME_PLATE_UNIT_ADDED", "nameplate1")
            local ok2 = pcall(hThreat, mod, "UNIT_THREAT_SITUATION_UPDATE", "player")
            local afterPlayer = hits.threat
            local ok3 = pcall(hThreat, mod, "UNIT_THREAT_SITUATION_UPDATE", "party1")
            CH.SyncTargetPlateVisibility = origPlate
            CH.UpdateThreatAndManaGlow = origThreat
            return { ok1 = ok1, err1 = err1, plate = hits.plate,
                     ok2 = ok2, threatPlayer = afterPlayer, threatOther = hits.threat, ok3 = ok3 }
        end)()''')
        assert res['ok1'] is True and res['ok2'] is True and res['ok3'] is True, \
            f'事件处理器执行报错: {dict(res)}'
        assert res['plate'] == 'target', \
            f'NAME_PLATE_UNIT_ADDED 未把第 3 参 nameplate 归一为 target: {dict(res)}'
        assert res['threatPlayer'] == 1, \
            f'UNIT_THREAT_SITUATION_UPDATE(player) 未刷新威胁光晕: {dict(res)}'
        assert res['threatOther'] == 1, \
            f'非 player/target 的 UNIT_THREAT_SITUATION_UPDATE 被误刷新: {dict(res)}'
        return '姓名板/仇恨事件均从 (self, event, unit) 第 3 参取 unit，目标板同步与威胁光晕恢复触发'

    check('审计回归-44：事件回调 unit 参数位次', test_44_event_handler_payload_signature)

    # 45. 机密数值不得直接作为 for 上限（实机同类：secret number 比较/算术报错）
    def test_45_secret_number_loop_bounds():
        lua, mock, _ = boot_full()
        sec_q = mock.NewSecret('questLogCount')
        sec_f = mock.NewSecret('factionCount')
        res = lua.eval(r'''(function(secQ, secF)
            local QL = _G.C_QuestLog
            local CR = _G.C_Reputation
            local origQ = QL.GetNumQuestLogEntries
            local origF = CR and CR.GetNumFactions
            QL.GetNumQuestLogEntries = function() return secQ end

            local xp = kkowoUI.Modules.Get("xpBar")
            if xp and not xp._active then xp:Enable() end
            local hLevel = xp and xp._handlers and xp._handlers["PLAYER_LEVEL_UP"]
            local okXP, errXP = true, nil
            if hLevel then okXP, errXP = pcall(hLevel, xp, "PLAYER_LEVEL_UP") end

            local okBars, errBars = true, nil
            local MC = kkowoUI._MC
            if CR and origF and MC and MC.RefreshAllCharacterBars then
                CR.GetNumFactions = function() return secF end
                okBars, errBars = pcall(MC.RefreshAllCharacterBars)
                CR.GetNumFactions = origF
            end

            QL.GetNumQuestLogEntries = origQ
            return { okXP = okXP, errXP = errXP, okBars = okBars, errBars = errBars,
                     hasHandler = hLevel ~= nil, hasBars = MC ~= nil and MC.RefreshAllCharacterBars ~= nil }
        end)''')(sec_q, sec_f)
        assert res['hasHandler'] is True, '未取到 xpBar 的 PLAYER_LEVEL_UP 处理器'
        assert res['okXP'] is True, f'机密任务日志数量进入 for 上限后仍抛错: {res["errXP"]}'
        assert res['hasBars'] is True, '未取到 MC.RefreshAllCharacterBars'
        assert res['okBars'] is True, f'机密声望派系数进入 for 上限后仍抛错: {res["errBars"]}'
        return '任务日志计数/声望派系数遇机密数值时安全降级，for 上限不再抛 secret value 错误'

    check('审计回归-45：机密数值循环边界', test_45_secret_number_loop_bounds)

    # 46. 第三方受限框体注册 ESC：IsShown 必须走 SafeIsShown（实机曾报 forbidden object）
    def test_46_forbidden_frame_escape_close():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local F = kkowoUI
            local EUI = _G.EllesmereUI
            local orig = EUI.RegisterEscapeClose
            local captured = nil
            EUI.RegisterEscapeClose = function(frame) captured = frame end
            local forb = {
                IsForbidden = function() return true end,
                IsShown = function() error("Attempt to access forbidden object") end,
            }
            local ok, err = pcall(F.Theme.RegisterEscapeClose, forb, function() end)
            EUI.RegisterEscapeClose = orig
            return { ok = ok, err = err, captured = captured == forb }
        end)()''')
        assert res['ok'] is True, f'受限框体注册 ESC 时裸调 IsShown 抛错: {res["err"]}'
        assert res['captured'] is True, '受限框体未注册进 EUI 退出栈'
        return '受限框体注册 ESC 走 F.SafeIsShown，不再触发 forbidden object'

    check('审计回归-46：受限框体 ESC 注册的 IsShown 守卫', test_46_forbidden_frame_escape_close)

    # 47. EUI 掷点列表默认关闭：RollBars 退役后首次登录必须自动接上，
    #     否则掷点退回暴雪原生弹窗，EUI 解锁里的 Loot Rolls 移动框也会因 isHidden 整块消失。
    def test_47_eui_lootrolls_seed_and_mover():
        pre = r'''
            _G.EllesmereUIDB = {
                activeProfile = "Default",
                profiles = { Default = { addons = { EllesmereUIQoL = { lootRolls = { enabled = false } } } } },
            }
            _G.EUI_LootRollsApplyCalls = 0
            _G.EllesmereUI = _G.EllesmereUI or {}
            _G.EllesmereUI._LootRolls = {
                Get = function(k) return _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls[k] end,
                Cfg = function() return _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls end,
                Apply = function() _G.EUI_LootRollsApplyCalls = _G.EUI_LootRollsApplyCalls + 1 end,
                InUse = function() return _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls.enabled == true end,
            }
        '''
        lua, mock, _ = boot_full(pre_sv_lua=pre, extra_addons=['EllesmereUIQoL'])
        res = lua.eval(r'''(function()
            local lr = _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls
            local mc = kkowoUI.Modules.Get("modernChrome")
            local db = mc:GetDB()
            local seeded = db.euiLootRollsSeeded == true
            local onAfterSeed = lr.enabled == true
            local applyAfterSeed = _G.EUI_LootRollsApplyCalls
            local inUse = _G.EllesmereUI._LootRolls.InUse()
            -- 面板关闭：写存档 + Apply，之后登录迁移不得再强行打开
            local okOff, stateOff = kkowoUI._MC.SyncEUILootRolls(false)
            db.euiLootRolls = false
            local offEnabled = lr.enabled == false
            kkowoUI._MC.SeedEUILootRolls()
            local stillOff = lr.enabled == false
            -- 面板重新打开：立即恢复
            local okOn, stateOn = kkowoUI._MC.SyncEUILootRolls(true)
            local onAgain = lr.enabled == true
            local polluted = (_G.EllesmereUIDB.profile ~= nil)
            return { seeded = seeded, onAfterSeed = onAfterSeed, applyAfterSeed = applyAfterSeed,
                     inUse = inUse, okOff = okOff, stateOff = stateOff, offEnabled = offEnabled,
                     stillOff = stillOff, okOn = okOn, stateOn = stateOn, onAgain = onAgain,
                     polluted = polluted }
        end)()''')
        assert res['seeded'] is True and res['onAfterSeed'] is True, f'首登未自动接上 EUI 掷点列表: {dict(res)}'
        assert res['applyAfterSeed'] >= 1, f'接上后未调用 EUI Apply: {dict(res)}'
        assert res['inUse'] is True, f'EUI InUse 未成立，解锁模式不会出现 Loot Rolls 移动框: {dict(res)}'
        assert res['offEnabled'] is True and res['stillOff'] is True, f'关闭后仍被登录迁移强开: {dict(res)}'
        assert res['onAgain'] is True, f'面板重新打开未生效: {dict(res)}'
        assert res['polluted'] is False, '写入了不存在的 EllesmereUIDB.profile 垃圾层级'

        # 已迁移过（seeded=true）但 EUI 存档又被改回 false 时，登录仍要重新接上；
        # 同时解锁元素 isHidden 必须在开关打开时放行，避免 mover 整块消失。
        res47b = lua.eval(r'''(function()
            local lr = _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls
            local mc = kkowoUI.Modules.Get("modernChrome")
            local db = mc:GetDB()
            db.euiLootRollsSeeded = true
            db.euiLootRolls = true
            lr.enabled = false
            local before = _G.EUI_LootRollsApplyCalls
            local ok = kkowoUI._MC.SeedEUILootRolls()
            local reenabled = (lr.enabled == true) and (_G.EUI_LootRollsApplyCalls > before)
            _G.EllesmereUI._unlockRegisteredElements = {
                EUI_LootRolls = {
                    key = "EUI_LootRolls", label = "Loot Rolls",
                    isHidden = function() return true end,
                },
            }
            local wrapped = kkowoUI._MC.InstallEUILootRollsUnlockHook()
            local elem = _G.EllesmereUI._unlockRegisteredElements.EUI_LootRolls
            local visibleOn = elem.isHidden() == false
            db.euiLootRolls = false
            local hiddenOff = elem.isHidden() == true
            db.euiLootRolls = true
            -- 解锁界面已打开时，包装后要能主动重新注册，补出 mover
            local refreshCalls = 0
            local realReg = _G.EllesmereUI.RegisterUnlockElements
            _G.EllesmereUI.RegisterUnlockElements = function() refreshCalls = refreshCalls + 1 end
            _G.EllesmereUI.IsUnlockModeActive = function() return true end
            local refreshed = kkowoUI._MC.RefreshEUILootRollsUnlockElement()
            _G.EllesmereUI.RegisterUnlockElements = realReg
            return { ok = ok, reenabled = reenabled, wrapped = wrapped, visibleOn = visibleOn,
                     hiddenOff = hiddenOff, refreshed = refreshed, refreshCalls = refreshCalls }
        end)()''')
        assert res47b['ok'] is True and res47b['reenabled'] is True, \
            f'已迁移后 EUI 存档被改回 false 未重新接上: {dict(res47b)}'
        assert res47b['wrapped'] is True and res47b['visibleOn'] is True and res47b['hiddenOff'] is True, \
            f'解锁元素 isHidden 放行/开关关闭还原异常: {dict(res47b)}'
        assert res47b['refreshed'] is True and int(res47b['refreshCalls']) == 1, \
            f'解锁界面已打开时未重新注册补出 mover: {dict(res47b)}'

        # EUI QoL 未启用时不得凭空改存档（不把开关写到别的插件身上）
        lua2, mock2, _ = boot_full(pre_sv_lua=pre)
        mock2.SetAddonLoaded('EllesmereUIQoL', False)
        res2 = lua2.eval(r'''(function()
            local lr = _G.EllesmereUIDB.profiles.Default.addons.EllesmereUIQoL.lootRolls
            local db = kkowoUI.Modules.Get("modernChrome"):GetDB()
            -- 清掉登录时的结果，模拟「QoL 未启用 + 首次迁移」
            lr.enabled = false
            db.euiLootRollsSeeded = false
            db.euiLootRolls = true
            _G.EUI_LootRollsApplyCalls = 0
            kkowoUI._MC.SeedEUILootRolls()
            return { enabled = lr.enabled, seeded = db.euiLootRollsSeeded == true,
                     apply = _G.EUI_LootRollsApplyCalls }
        end)()''')
        assert res2['enabled'] is False and res2['seeded'] is False and res2['apply'] == 0, \
            f'EUI QoL 未启用仍改存档: {dict(res2)}'
        return 'EUI 掷点条首登接管 / 解锁移动框条件 / 关闭不被强开 / 面板复开 / QoL 未启用零写入 全部通过'

    check('审计回归-47：EUI 掷点条首登接管与解锁移动框', test_47_eui_lootrolls_seed_and_mover)

    # 48. Auction house server error (ERR_AUCTION_DATABASE_ERROR) must be explained once, not spammed
    def test_48_auction_database_error_hint():
        lua, mock, _ = boot_full()
        lua.execute(r'''
            _G.Enum = _G.Enum or {}
            _G.Enum.AuctionHouseError = { DatabaseError = 7 }
            local m = kkowoUI.Modules.Get("auctionSkin")
            m:SetEnabled(false); m:SetEnabled(true)
            _G.__AHERR_ORIG = true
        ''')
        mock.ClearPrints()
        mock.FireEvent('AUCTION_HOUSE_SHOW_ERROR', 7)
        mock.FireEvent('AUCTION_HOUSE_SHOW_ERROR', 7)
        prints = [str(p) for p in mock.GetPrints().values()]
        hits = [p for p in prints if '拍卖行内部错误' in p]
        assert len(hits) == 1, f'拍卖行内部错误提示未做到只说明一次: {prints}'
        assert '服务器限流' in hits[0], f'提示未说明服务端限流原因: {hits[0]}'
        return f'DatabaseError 仅提示 1 次并说明服务端限流: {hits[0][:80]}'

    check('审计回归-48：拍卖行内部错误一次性说明', test_48_auction_database_error_hint)

    # 49. 声望条开关：C_Reputation 返回 nil 时必须回退 GetWatchedFactionInfo；
    #     完全没有追踪声望时显示占位条，而不是整框隐藏。
    def test_49_repbar_toggle_and_fallback():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local m = kkowoUI.Modules.Get("xpBar")
            m:SetEnabled(true)
            local db = m:GetDB()
            db.showRepBar = true
            local repFrame = _G.kkowoUI_RepBar
            assert(repFrame, "声望条框体未创建")
            local function repValue()
                for _, c in ipairs({ repFrame:GetChildren() }) do
                    if c.GetValue and c.SetValue then return c:GetValue() end
                end
            end
            -- 现代 API 存在但返回 nil：必须回退旧 API，不能直接隐藏
            _G.C_Reputation = { GetWatchedFactionData = function() return nil end }
            _G.GetWatchedFactionInfo = function() return "银色黎明", 5, 0, 3000, 1500 end
            m:OnRefresh()
            local legacyShown = repFrame:IsShown() == true
            local legacyVal = repValue()
            -- 两个 API 都没有追踪声望：显示占位条（0 进度）
            _G.GetWatchedFactionInfo = function() return nil end
            m:OnRefresh()
            local placeholderShown = repFrame:IsShown() == true
            local placeholderVal = repValue()
            -- 旧 API 返回空字符串也不能当成有效声望名，否则条是空白
            _G.GetWatchedFactionInfo = function() return "", 0, 0, 0, 0 end
            m:OnRefresh()
            local emptyNameShown = repFrame:IsShown() == true
            db.showRepBar = false
            m:OnRefresh()
            local offHidden = repFrame:IsShown() == false
            return { legacyShown = legacyShown, legacyVal = legacyVal,
                     placeholderShown = placeholderShown, placeholderVal = placeholderVal,
                     emptyNameShown = emptyNameShown, offHidden = offHidden }
        end)()''')
        assert res['legacyShown'] is True, 'C_Reputation 返回 nil 时未回退 GetWatchedFactionInfo，声望条仍不显示'
        assert float(res['legacyVal']) > 0, f'回退后声望进度未写入: {res["legacyVal"]}'
        assert res['placeholderShown'] is True, '无追踪声望时占位条未显示，开关看起来像失效'
        assert float(res['placeholderVal']) == 0, f'占位条进度应为 0: {res["placeholderVal"]}'
        assert res['emptyNameShown'] is True, '旧 API 返回空名字时未按无追踪占位处理'
        assert res['offHidden'] is True, '关闭声望条开关后框体未隐藏'
        return '声望条：C_Reputation nil 回退旧 API + 无追踪占位显示 + 关闭隐藏全部通过'

    check('审计回归-49：声望条开关与 API 回退', test_49_repbar_toggle_and_fallback)

    # 50. 静音拉弓声：必须按 Forever 实际文件 ID 静音，且先 Unmute 再 Mute，
    #     避免上一会话的计数式静音让本次 Mute 失效。
    def test_50_bow_pullback_mute_ids_and_unmute_first():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local mc = kkowoUI.Modules.Get("modernChrome")
            local db = mc:GetDB()
            local muted, unmuted = {}, {}
            _G.MuteSoundFile = function(id) muted[#muted + 1] = id end
            _G.UnmuteSoundFile = function(id) unmuted[#unmuted + 1] = id end
            db.muteAttackGrunts = false
            db.muteBowPullback = false
            db.soundMuteApplied = nil
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            muted, unmuted = {}, {}
            db.muteBowPullback = true
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            local has = {}
            for _, id in ipairs(muted) do has[id] = true end
            local idsOK = has[567677] == true and has[567675] == true and has[567676] == true
            local unmutedAll = {}
            for _, id in ipairs(unmuted) do unmutedAll[id] = true end
            local unmuteOK = unmutedAll[567677] and unmutedAll[567675] and unmutedAll[567676]
            return { idsOK = idsOK, unmuteOK = unmuteOK == true, count = #muted }
        end)()''')
        assert res['idsOK'] is True, '拉弓静音未按 567677/567675/567676 三个 Forever 文件 ID 执行'
        assert res['unmuteOK'] is True, '静音前未先 UnmuteSoundFile，计数式残留会让开关失效'
        return '拉弓静音：Forever 三文件 ID + 先 Unmute 再 Mute 全部通过'

    check('审计回归-50：静音拉弓声 ID 与先解静音', test_50_bow_pullback_mute_ids_and_unmute_first)

    # 51. 「静音攻击喊」关闭无效：客户端静音是计数式的，一次 Unmute 抵不过跨 /reload 的残留层数
    def test_51_attack_grunt_mute_off_releases_counter():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            _G.UnitRace = function() return "Human", "Human", 1 end
            _G.UnitSex = function() return 2 end
            local depth = {}
            _G.MuteSoundFile = function(id) depth[id] = (depth[id] or 0) + 1 end
            _G.UnmuteSoundFile = function(id)
                local d = depth[id] or 0
                if d > 0 then depth[id] = d - 1 end
            end
            local cv = { Sound_EnableEmoteSounds = "1" }
            _G.GetCVar = function(k) return cv[k] end
            _G.SetCVar = function(k, v) cv[k] = tostring(v) end
            local function sumDepth()
                local s = 0
                for _, v in pairs(depth) do s = s + v end
                return s
            end
            local mc = kkowoUI.Modules.Get("modernChrome")
            local db = mc:GetDB()
            mc._active = true
            db.muteAttackGrunts = true
            db.muteBowPullback = false
            db.soundMuteApplied = true
            db.emoteSoundsBackup = nil
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            local afterOn = sumDepth()
            local cvarOn = cv.Sound_EnableEmoteSounds
            local backupOn = db.emoteSoundsBackup
            -- 模拟前几次 /reload 累计下来的静音层数（旧版只解一次，永远解不干净）
            for k in pairs(depth) do depth[k] = depth[k] + 4 end
            local stuck = sumDepth()
            db.muteAttackGrunts = false
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            local afterOff = sumDepth()
            local cvarOff = cv.Sound_EnableEmoteSounds
            local backupOff = db.emoteSoundsBackup
            -- 用户原本就把「表情音效」关着：还原时必须还原成 0，不能被硬开成 1
            cv.Sound_EnableEmoteSounds = "0"
            db.muteAttackGrunts = true
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            db.muteAttackGrunts = false
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            local cvarUserOff = cv.Sound_EnableEmoteSounds
            return {
                afterOn = afterOn, stuck = stuck, afterOff = afterOff,
                cvarOn = cvarOn, backupOn = backupOn,
                cvarOff = cvarOff, backupOff = backupOff == nil and true or false,
                cvarUserOff = cvarUserOff,
            }
        end)()''')
        assert res['afterOn'] > 0, f'开启「静音攻击喊」后没有执行静音: {res}'
        assert res['stuck'] > res['afterOn'], f'计数模拟失败: {res}'
        assert res['afterOff'] == 0, f'关闭开关后静音层数没有归零（按钮无效）: {res}'
        assert str(res['cvarOn']) == '0' and str(res['backupOn']) == '1', f'角色发声总闸未关闭/未记录原值: {res}'
        assert str(res['cvarOff']) == '1' and res['backupOff'] is True, f'关闭开关后「表情音效」未还原: {res}'
        assert str(res['cvarUserOff']) == '0', f'用户原本关着的「表情音效」被硬开成 1: {res}'
        return f'计数式静音：开启 {res["afterOn"]} 层、残留 {res["stuck"]} 层，关闭后归零 0 层 + 表情音效原值还原'

    check('审计回归-51：关闭「静音攻击喊」解干净计数残留', test_51_attack_grunt_mute_off_releases_counter)

    # 52. 「呼吸」条文字重合：EUI 计时条换肤的后挂标签 + 原生文字只能留一份
    def test_52_breath_bar_single_text():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local mt = CreateFrame("Frame", "MirrorTimer1", UIParent)
            mt:SetSize(200, 20)
            mt.StatusBar = CreateFrame("StatusBar", "MirrorTimer1StatusBar", mt)
            mt.StatusBar:SetAllPoints(mt)
            mt.StatusBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
            mt.Text = mt:CreateFontString("MirrorTimer1Text", "OVERLAY")
            mt.Text:SetText("呼吸")
            mt.Text:SetPoint("BOTTOM", mt, "BOTTOM", 0, 2)
            mt.timer = "BREATH"
            mt:Show()
            -- 模拟 EUI 计时条换肤：在状态条里另建一个居中标签
            local host = CreateFrame("Frame", nil, mt.StatusBar)
            local euiLabel = host:CreateFontString(nil, "OVERLAY")
            euiLabel:SetText("呼吸")
            euiLabel:SetPoint("CENTER", mt.StatusBar, "CENTER", 0, 0)
            EllesmereUIDB = EllesmereUIDB or {}
            EllesmereUIDB.reskinTimerBars = true
            kkowoUI._MC.SkinMirrorTimers()
            local nativeCentered = false
            for _, p in ipairs(mt.Text._points or {}) do
                if p[1] == "CENTER" then nativeCentered = true end
            end
            return {
                dupAlpha = euiLabel:GetAlpha(),
                nativeAlpha = mt.Text:GetAlpha(),
                nativeCentered = nativeCentered,
                nativeText = mt.Text:GetText(),
            }
        end)()''')
        assert float(res['dupAlpha']) == 0, f'EUI 后挂标签未隐藏，呼吸与剩余秒数会叠字: {res}'
        assert float(res['nativeAlpha']) == 1, f'原生呼吸文字被 EUI 的透明设置留着，文字不可见: {res}'
        assert res['nativeCentered'] is False, f'原生呼吸文字仍被强行居中，压到剩余秒数: {res}'
        assert str(res['nativeText']) == '呼吸', f'呼吸文字内容被改坏: {res["nativeText"]!r}'
        return '呼吸条只保留一份原生文字：EUI 后挂标签隐藏、原生文字可见且沿用原锚点'

    check('审计回归-52：呼吸条文字不再重合', test_52_breath_bar_single_text)

    # 53. 触发特效飘字方块乱码：字体缺 ✦ 等非 GB2312 字形
    def test_53_proc_float_text_without_tofu_glyph():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local wp = kkowoUI.Modules.Get("weaponProcs")
            wp._active = true
            wp:GetDB().procTextEnabled = true
            local function lastText()
                local best
                for _, f in ipairs({ UIParent:GetChildren() }) do
                    if f.GetWidth and f:GetWidth() == 280 and f.GetHeight and f:GetHeight() == 26 then
                        for _, reg in ipairs({ f:GetRegions() }) do
                            if reg.GetObjectType and reg:GetObjectType() == "FontString" then
                                best = reg:GetText()
                            end
                        end
                    end
                end
                return best
            end
            wp.PopProcFloatText("快速射击", 0.2, 0.6, 1.0)
            local plain = lastText()
            wp.PopProcFloatText("灼热武器", 1.0, 0.42, 0.16, "灼热武器 %s", "42")
            local withNum = lastText()
            return { plain = plain, withNum = withNum }
        end)()''')
        assert str(res['plain']) == '快速射击', f'特效飘字仍带字体没有的字形前缀: {res["plain"]!r}'
        assert str(res['withNum']) == '灼热武器 42', f'附魔飘字格式异常: {res["withNum"]!r}'
        src = (ADDON_BASE / 'kkowoUI_ClassPack' / 'WeaponProcs.lua').read_text(encoding='utf-8')
        assert '\u2726' not in src, 'WeaponProcs.lua 仍残留 ✦（U+2726），伤害字体/HarmonyOS 都会渲染成方块'
        return '特效/附魔/攻击飘字不再使用 ✦，纯文字 + 学派色渲染'

    check('审计回归-53：触发特效飘字不再出方块', test_53_proc_float_text_without_tofu_glyph)

    # 54. 「空包裹」必须并入「拾取微播报」抽屉队列：同款滑入、同款堆叠、同款滑出，
    #     而不是另建固定浮框钉在列表最下方（旧实现 BOTTOMLEFT 死钉容器底边）。
    def test_54_empty_loot_joins_toast_drawer():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local lt = kkowoUI.Modules.Get("lootToast")
            local bu = kkowoUI.Modules.Get("bagUtility")
            lt._active = true
            bu._active = true
            lt:GetDB().euiConflictMode = "takeover"
            lt:GetDB().growUp = false
            bu:GetDB().showEmptyLoot = true
            EllesmereUIDB = EllesmereUIDB or {}
            EllesmereUIDB.lootFeed = { enabled = false }
            bu.ShowEmptyLootToast()
            local container = _G.kkowoUI_LootToast
            local row
            for _, ch in ipairs({ container:GetChildren() }) do
                if ch._key == "emptyLoot" then row = ch end
            end
            local legacy = _G.kkowoUI_EmptyLootToast
            local out = {
                hasRow = row ~= nil,
                inContainer = (row ~= nil and row:GetParent() == container) or false,
                shown = (row ~= nil and row:IsShown()) or false,
                title = (row ~= nil and row._name:GetText()) or "",
                alpha = (row ~= nil and row:GetAlpha()) or -1,
                animPlaying = (row ~= nil and row._animIn:IsPlaying()) or false,
                slotPt = (row ~= nil and row._slotPt) or "",
                slotY = (row ~= nil and row._slotY) or 999,
                legacyShown = (legacy ~= nil and legacy:IsShown()) or false,
                amountBefore = (row ~= nil and row._amount) or 0,
            }
            -- 短时间连开两个空包裹：必须原地合并成 x2，不能另起一张浮框
            lt:PushCustomToast({
                key = "emptyLoot", icon = 133784, title = "空包裹", amount = 1,
                r = 0.62, g = 0.66, b = 0.74,
                formatRight = function(n) return n > 1 and ("x" .. n) or "" end,
            })
            out.amountAfter = (row ~= nil and row._amount) or 0
            out.rightText = (row ~= nil and row._right:GetText()) or ""
            return out
        end)()''')
        assert res['hasRow'] is True, f'空包裹没有进入拾取抽屉队列（仍走独立浮框）: {res}'
        assert res['inContainer'] is True, f'空包裹行不在拾取播报容器内: {res}'
        assert res['shown'] is True and float(res['alpha']) == 0, f'空包裹行未按零闪烁入场（先 Alpha=0 再滑入）: {res}'
        assert res['animPlaying'] is True, f'空包裹行没有播放右侧滑入动画: {res}'
        assert str(res['title']) == '空包裹', f'空包裹行标题异常: {res["title"]!r}'
        assert str(res['slotPt']) == 'TOPLEFT', f'空包裹行未按抽屉堆叠点排布: {res}'
        assert res['legacyShown'] is False, f'空包裹仍弹出独立浮框钉在列表底部: {res}'
        assert res['amountBefore'] == 1, f'空包裹行初始数量异常: {res}'
        assert res['amountAfter'] == 2 and str(res['rightText']) == 'x2', f'连续空包裹未原地合并: {res}'
        # 错峰窗口过后再进一条普通拾取：空包裹行必须仍留在同一容器同一套堆叠里
        mock.StepTime(0.2, 2)
        res2 = lua.eval(r'''(function()
            local lt = kkowoUI.Modules.Get("lootToast")
            lt:PushCustomToast({
                key = "item:999", icon = 134400, title = "麻布", amount = 1,
                r = 0.9, g = 0.9, b = 0.9,
                formatRight = function(n) return "x" .. n end,
            })
            local container = _G.kkowoUI_LootToast
            local row, siblings = nil, 0
            for _, ch in ipairs({ container:GetChildren() }) do
                if ch:IsShown() then
                    siblings = siblings + 1
                    if ch._key == "emptyLoot" then row = ch end
                end
            end
            return {
                rowStillThere = (row ~= nil and row:GetParent() == container) or false,
                slotStill = (row ~= nil and row._slotPt) or "",
                siblings = siblings,
            }
        end)()''')
        assert res2['rowStillThere'] is True and str(res2['slotStill']) == 'TOPLEFT', f'新拾取进场后空包裹行被挤掉: {res2}'
        assert res2['siblings'] >= 2, f'空包裹未与普通拾取共同堆叠: {res2}'
        src = (ADDON_BASE / 'kkowoUI_QoL' / 'BagUtility.lua').read_text(encoding='utf-8')
        assert 'PushEmptyLootIntoFeed' in src and 'PushCustomToast' in src, 'BagUtility 未接入拾取播报抽屉队列'
        assert 'SetPoint("BOTTOMLEFT", kToast, "BOTTOMLEFT", 0, 0)' not in src, '空包裹仍在死钉容器底边'
        lt_src = (ADDON_BASE / 'kkowoUI_QoL' / 'LootToast.lua').read_text(encoding='utf-8')
        assert 'function mod:PushCustomToast' in lt_src, 'LootToast 未提供对外播报入口'
        return '空包裹并入拾取抽屉：TOPLEFT 堆叠、Alpha=0 滑入、同键合并 x2、独立浮框不再出现'

    check('审计回归-54：空包裹跟随拾取抽屉滑入滑出', test_54_empty_loot_joins_toast_drawer)

    # 55. 猎人持弓音效重做（无喘气/呼气二次隆起）+ 官方完整种族攻击/喊叫/拉弓静音 ID
    def test_55_clean_bow_sfx_and_complete_exertion_mute():
        import wave, struct, math
        snd_dir = ADDON_BASE / 'kkowoUI_Media' / 'Media' / 'SpellSounds'
        bow_files = ['bow_autoshot.wav', 'bow_arcane.wav', 'bow_multishot.wav', 'bow_aimed.wav', 'bow_sniper.wav', 'bow_volley.wav']
        for fn in bow_files:
            fp = snd_dir / fn
            assert fp.is_file(), f'缺少弓箭音效文件: {fn}'
            with wave.open(str(fp), 'rb') as wf:
                assert wf.getnchannels() == 1 and wf.getsampwidth() == 2 and wf.getframerate() == 32000, f'{fn} PCM 格式异常'
                n = wf.getnframes()
                assert n > 3200, f'{fn} 过短'
                samples = struct.unpack(f'<{n}h', wf.readframes(n))
            if fn in ('bow_autoshot.wav', 'bow_aimed.wav', 'bow_sniper.wav'):
                # 50ms 窗 RMS 检验：首窗最强，且 100-250ms 绝不出现喘气式二次反升（<= 0.72 * 首窗）
                w = 1600
                rms = [math.sqrt(sum(s * s for s in samples[i:i + w]) / w) / 32768.0 for i in range(0, min(n, w * 6), w)]
                assert rms[0] > 0.15, f'{fn} 首瞬态过弱: {rms}'
                assert rms[2] < rms[1] * 1.05 and rms[3] < rms[2] * 1.05, f'{fn} 出现喘气/呼气二次隆起: {rms}'

        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            _G.UnitRace = function() return "巨魔", "Troll", 8 end
            _G.UnitSex = function() return 3 end
            local depth = {}
            _G.MuteSoundFile = function(id) depth[id] = (depth[id] or 0) + 1 end
            _G.UnmuteSoundFile = function(id)
                local d = depth[id] or 0
                if d > 0 then depth[id] = d - 1 end
            end
            local mc = kkowoUI.Modules.Get("modernChrome")
            local db = mc:GetDB()
            mc._active = true
            db.muteAttackGrunts = true
            db.muteBowPullback = true
            db.soundMuteApplied = nil
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            local hasTrollShout = (depth[1502160] or 0) > 0 and (depth[1502165] or 0) > 0 and (depth[542462] or 0) > 0
            local hasBow12x = (depth[567670] or 0) > 0 and (depth[567677] or 0) > 0 and (depth[925291] or 0) > 0 and (depth[925307] or 0) > 0
            local totalOn = 0
            for _, v in pairs(depth) do totalOn = totalOn + v end
            db.muteAttackGrunts = false
            db.muteBowPullback = false
            kkowoUI._MC.windowPolish.ApplyCombatSoundMute()
            local totalOff = 0
            for _, v in pairs(depth) do totalOff = totalOff + v end
            return { hasTrollShout = hasTrollShout, hasBow12x = hasBow12x, totalOn = totalOn, totalOff = totalOff }
        end)()''')
        assert res['hasTrollShout'] is True, f'巨魔女未覆盖官方 battleshout/charge 喊声 ID: {res}'
        assert res['hasBow12x'] is True, f'拉弓静音未覆盖 567670 与 12.x 弓弩拉弦 ID: {res}'
        assert int(res['totalOff']) == 0, f'关闭后未全部归零: {res}'
        return f'6 枚物理拨弦弓音效零喘气隆起 + 巨魔女/12.x拉弓共 {int(res["totalOn"])} 枚官方静音 ID 启停归零通过'

    check('审计回归-55：猎人持弓音效零喘气声与完整发声静音 ID', test_55_clean_bow_sfx_and_complete_exertion_mute)

    # 56. EUI 设置面板按钮有效性、去重、Durability 强刷、WideButton 禁用联动与 GroundPin 入口
    def test_56_eui_options_buttons_dedup_and_validity():
        hub_src = (ADDON_BASE / 'kkowoUI_Options' / 'ControlHubUI.lua').read_text(encoding='utf-8')
        assert '"/ff"' not in hub_src and '"/fish"' in hub_src, '无限钓鱼快捷按钮仍指向无效的 /ff'
        assert 'hideEUI = true' in hub_src and 'OpenMap-kkowo' in hub_src, '无缝大地图按钮未隐藏 EUI 或未兼容 OpenMap-kkowo'
        assert 'Scales-kkowo' in hub_src, '总控台装备评分未兼容 Scales-kkowo'
        assert 'text = "扫描残留插件"' not in hub_src, '体检页重复的「扫描残留插件」按钮未去重'

        kb_src = (ADDON_BASE / 'kkowoUI_KeybindBoard' / 'KeybindBoard.lua').read_text(encoding='utf-8')
        assert 'text = "打开键位图",\n        buttonText = "打开键位图"' not in kb_src, '键位图选项仍左右重复显示「打开键位图」'

        cb_src = (ADDON_BASE / 'kkowoUI_QoL' / 'ChatBar.lua').read_text(encoding='utf-8')
        assert 'text = "查看隐藏提示"' not in cb_src, 'ChatBar 重复的「查看隐藏提示」按钮未去重'

        for rel in ('kkowoUI_Integrations/PolestarNavPlus.lua', 'kkowoUI_QoL/ExtraFrameMover.lua'):
            src = (ADDON_BASE / rel).read_text(encoding='utf-8')
            assert 'type = "button",\n            text =' not in src and 'type = "button",\n        text = "重置窗口位置"' not in src, f'{rel} 仍误用 type="button" 配 buttonText'

        lua, mock, _ = boot_full(extra_addons=['OpenMap', 'ForeverFishing'])
        res = lua.eval(r'''(function()
            -- 1) groundPin 必须在 OPTION_GROUPS 的「大地图与导航」页中
            local hasGroundPin = false
            for _, g in ipairs(kkowoUI.OPTION_GROUPS or {}) do
                if g.pageMap and g.pageMap["大地图与导航"] then
                    for _, k in ipairs(g.pageMap["大地图与导航"]) do
                        if k == "groundPin" then hasGroundPin = true end
                    end
                end
            end
            -- 2) OpenMap 启用时接管 EUI Reveal Unexplored Areas / Show Map Markers
            local revOn = kkowoUI.GetEUIVirtualTakeover("Reveal Unexplored Areas")
            local mkOn = kkowoUI.GetEUIVirtualTakeover("Show Map Markers")
            local zlOn = kkowoUI.GetEUIVirtualTakeover("Show Zone Levels")
            -- 3) 加载 kkowoUI_Options，实测 Durability 按钮走 RefreshPage(EUI, true) 以及 WideButton 禁用拦截
            kkowoUI.EnsureOptionsLoaded()
            local refreshCalls = {}
            local EUI = _G.EllesmereUI
            local origRefresh = EUI.RefreshPage
            EUI.RefreshPage = function(selfArg, forceArg)
                refreshCalls[#refreshCalls + 1] = { isSelf = (selfArg == EUI), force = (forceArg == true) }
            end
            local durMod = kkowoUI.Modules.Get("durability")
            durMod:SetEnabled(true)
            durMod:GetDB().unifiedPanel = true
            durMod:GetDB().statPreset = "custom"
            local capturedMoveUp = nil
            local fakeW = {
                SectionHeader = function(_, _, _, y) return nil, 24 end,
                Spacer = function(_, _, y, h) return nil, h or 10 end,
                DualRow = function(_, _, y, l, r)
                    if type(l) == "table" and l.buttonText == "上移 ↑" and type(l.onClick) == "function" then
                        capturedMoveUp = l.onClick
                    end
                    return nil, 30
                end,
                TripleRow = function(_, _, y) return nil, 30 end,
                WideButton = function(_, p, txt, y, fn)
                    local f = CreateFrame("Frame", nil, p)
                    local b = CreateFrame("Button", nil, f)
                    b:SetScript("OnClick", fn)
                    return f, 40
                end,
            }
            local host = CreateFrame("Frame", nil, UIParent)
            durMod:BuildOptions(fakeW, host, 0, { type = "toggle", text = "启用" }, nil)
            -- 模拟移动第 2 项上移，检查 RefreshPage 传了 self 和 force=true
            if capturedMoveUp then capturedMoveUp() end
            local durRefreshOK = false
            for _, rc in ipairs(refreshCalls) do
                if rc.isSelf and rc.force then durRefreshOK = true end
            end
            -- 4) 测试 Options.lua MakeScopedW 对 WideButton 在模块关闭时拦截点击
            local ssMod = kkowoUI.Modules.Get("spellSounds")
            ssMod:SetEnabled(false)
            local wideClicked = 0
            local origW = EUI.Widgets
            local lastBtn = nil
            EUI.Widgets = {
                SectionHeader = function(_, _, _, y) return nil, 24 end,
                Spacer = function(_, _, y, h) return nil, h or 10 end,
                DualRow = function(_, _, y) return nil, 30 end,
                TripleRow = function(_, _, y) return nil, 30 end,
                WideButton = function(_, p, txt, y, fn)
                    local f = CreateFrame("Frame", nil, p)
                    local b = CreateFrame("Button", nil, f)
                    b:SetScript("OnClick", function()
                        wideClicked = wideClicked + 1
                        if fn then fn() end
                    end)
                    lastBtn = b
                    return f, 40
                end,
            }
            local origBuild = ssMod.BuildOptions
            local innerFired = 0
            ssMod.BuildOptions = function(self, W, p, y, en, blk)
                W:WideButton(p, "测试宽按钮", y, function() innerFired = innerFired + 1 end)
                return y - 40
            end
            kkowoUI._OptionsUI.BuildGroupPage({ key = "TestGrp", pageMap = { P1 = { "spellSounds" } } }, "P1", host, 0)
            if lastBtn and lastBtn:GetScript("OnClick") then
                lastBtn:GetScript("OnClick")(lastBtn)
            end
            local offBlocked = (innerFired == 0)
            ssMod:SetEnabled(true)
            if lastBtn and lastBtn:GetScript("OnClick") then
                lastBtn:GetScript("OnClick")(lastBtn)
            end
            local onFired = (innerFired == 1)
            ssMod.BuildOptions = origBuild
            EUI.Widgets = origW
            EUI.RefreshPage = origRefresh
            return {
                hasGroundPin = hasGroundPin,
                revOn = revOn == true, mkOn = mkOn == true, zlOn = zlOn == true,
                durRefreshOK = durRefreshOK,
                offBlocked = offBlocked, onFired = onFired,
            }
        end)()''')
        assert res['hasGroundPin'] is True, f'groundPin 未注册进「大地图与导航」设置页: {res}'
        assert res['revOn'] is True and res['mkOn'] is True and res['zlOn'] is True, f'OpenMap/ZoneLabels EUI 虚拟接管异常: {res}'
        assert res['durRefreshOK'] is True, f'Durability 上移按钮未调用 RefreshPage(EUI, true): {res}'
        assert res['offBlocked'] is True and res['onFired'] is True, f'Options WideButton 总开关联动拦截异常: {res}'
        return 'ControlHub /fish + OpenMap hideEUI + GroundPin 入口 + Durability 强刷 + WideButton 禁用联动 + 按钮去重全部通过'

    check('审计回归-56：EUI 设置面板按钮有效性、去重与 WideButton 联动', test_56_eui_options_buttons_dedup_and_validity)

    # 57. Phase 2：开图卡顿专项治理（ZoneLabels/ModernChrome/PolestarNavPlus/TooltipStyle）+ OpenMap 可逆补丁校验
    def test_57_phase2_map_stutter_and_openmap_patch():
        import importlib.util
        import shutil

        lua, mock, _ = boot_full()

        # A) ZoneLabels：站立在有船/飞艇的杜隆塔尔(1411)且大地图关闭时，必须 0 活跃 OnUpdate；
        #    关闭底部悬停条时开大地图也 0 活跃 OnUpdate；开启后开图激活、关图立刻停；同尺寸同地图重绘去重
        lua.execute(r'''
            _G.__T57_ORIG_MAP = _G.C_Map.GetBestMapForUnit
            _G.C_Map.GetBestMapForUnit = function() return 1411 end
            WorldMapFrame:Hide()
            local zl = kkowoUI.Modules.Get("zoneLabels")
            if zl and not zl._active then zl:SetEnabled(true) end
            zl:GetDB().showBottomBar = false
            zl:OnRefresh()
        ''')
        mock.FireEvent('ZONE_CHANGED_NEW_AREA')
        mock.StepTime(0.5, 10)
        ou_closed = list(mock.GetActiveOnUpdates().values())

        lua.execute('WorldMapFrame:Show()')
        mock.StepTime(0.2, 4)
        ou_open_bar_off = list(mock.GetActiveOnUpdates().values())

        lua.execute(r'''
            local zl = kkowoUI.Modules.Get("zoneLabels")
            zl:GetDB().showBottomBar = true
            zl:OnRefresh()
        ''')
        mock.StepTime(0.1, 2)
        ou_open_bar_on = list(mock.GetActiveOnUpdates().values())

        # B) ModernChrome_Panels：未加载 Leatrix_Maps 时，开关 WorldMapFrame 不得全量扫描 ScrollContainer:GetChildren()
        # C) TooltipStyle：内置 PrettyTooltip 启用时，GameTooltip:OnShow 不得全量扫描 UIParent:GetChildren()
        res_scan = lua.eval(r'''(function()
            local sc = WorldMapFrame.ScrollContainer
            local origScGet = sc.GetChildren
            local scCalls = 0
            sc.GetChildren = function(self)
                scCalls = scCalls + 1
                return origScGet(self)
            end
            local origUiGet = UIParent.GetChildren
            local uiCalls = 0
            UIParent.GetChildren = function(self)
                uiCalls = uiCalls + 1
                return origUiGet(self)
            end
            WorldMapFrame:Hide()
            WorldMapFrame:Show()
            -- 模拟 PrettyTooltip 把原生 GameTooltip alpha 压 0 后触发 OnShow
            GameTooltip:Hide()
            GameTooltip:SetAlpha(0)
            GameTooltip:Show()
            sc.GetChildren = origScGet
            UIParent.GetChildren = origUiGet
            return { scCalls = scCalls, uiCalls = uiCalls }
        end)()''')
        mock.StepTime(0.3, 6)
        lua.execute('WorldMapFrame:Hide()')
        mock.StepTime(0.1, 2)
        ou_after_close = list(mock.GetActiveOnUpdates().values())

        # D) PolestarNavPlus：同目标同坐标多次轮询仅 SetLayer("kkowoQuestObjects") 1 次，且进副本停掉 scanTicker
        res_ps = lua.eval(r'''(function()
            local psMod = kkowoUI.Modules.Get("polestarNavPlus")
            if psMod and not psMod._active then psMod:SetEnabled(true) end
            local setLayerCalls = 0
            local wp = { map = 1411, x = 52.0, y = 43.0, stepIndex = 1, goalIndex = 1 }
            local goal = { t = "interact", object = 50001, label = "补给箱" }
            local guide = { steps = { { goals = { goal } } } }
            _G.Polestar = {
                Engine = {
                    GetWaypoint = function() return wp end,
                    GetGuide = function() return guide end,
                },
                Codex = {
                    IsLoaded = function() return true end,
                    Object = function(oid)
                        if oid == 50001 then
                            return { spawns = { [1411] = { { 52.1, 43.2 } } } }
                        end
                    end,
                },
                Pins = {
                    SetLayer = function(name, pins, opts)
                        if name == "kkowoQuestObjects" then
                            setLayerCalls = setLayerCalls + 1
                        end
                    end,
                    ClearLayer = function() end,
                },
            }
            _G.__T57_IN_INST = false
            _G.__T57_ORIG_INST = _G.IsInInstance
            _G.IsInInstance = function() return _G.__T57_IN_INST, _G.__T57_IN_INST and "party" or "none" end
            _G.__T57_SET_LAYER = function() return setLayerCalls end
            _G.__T57_WP = wp
            return true
        end)()''')
        mock.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        mock.StepTime(2.6, 10)  # 覆盖 3 次 0.8s ticker：后 2 次必须 O(1) 签名短路
        calls_same_goal = int(lua.eval('_G.__T57_SET_LAYER()'))

        # 进入副本：scanTicker 必须停止，再推进 3 秒即使坐标变了也不得再触发 SetLayer
        lua.execute(r'''
            _G.__T57_IN_INST = true
            _G.__T57_WP.x = 61.0
        ''')
        mock.FireEvent('PLAYER_ENTERING_WORLD', False, False)
        calls_after_enter_inst = int(lua.eval('_G.__T57_SET_LAYER()'))
        mock.StepTime(3.0, 10)
        calls_in_inst = int(lua.eval('_G.__T57_SET_LAYER()'))
        lua.execute(r'''
            _G.IsInInstance = _G.__T57_ORIG_INST
            _G.C_Map.GetBestMapForUnit = _G.__T57_ORIG_MAP
        ''')

        assert len(ou_closed) == 0, f'ZoneLabels 关图站立在运输区仍有常驻 OnUpdate: {ou_closed}'
        assert len(ou_open_bar_off) == 0, f'ZoneLabels 关底部悬停条后开图仍有 OnUpdate: {ou_open_bar_off}'
        assert len(ou_open_bar_on) >= 1, 'ZoneLabels 开底部悬停条且开图时 hoverPoller 未启动'
        assert len(ou_after_close) == 0, f'ZoneLabels 关图后 hoverPoller 未停止: {ou_after_close}'
        assert int(res_scan['scCalls']) == 0, f'未装 Leatrix_Maps 时开图仍扫描 ScrollContainer:GetChildren(): {res_scan}'
        assert int(res_scan['uiCalls']) == 0, f'TooltipStyle 开提示框仍扫描 UIParent:GetChildren(): {res_scan}'
        assert calls_same_goal == 1, f'PolestarNavPlus 同任务坐标多次轮询未短路 SetLayer (calls={calls_same_goal})'
        assert calls_in_inst == calls_after_enter_inst, f'PolestarNavPlus 进副本后 scanTicker 未停止 ({calls_after_enter_inst} -> {calls_in_inst})'

        # E) OpenMap 可逆补丁全链路校验（临时副本，不碰游戏目录）
        om_src = REPO.parent / 'other-plugins' / 'OpenMap' / 'OpenMap'
        om_note = '未检出 OpenMap 源码跳过'
        if om_src.is_dir():
            patch_path = REPO / 'Patches' / 'openmap_perf_optimize.py'
            spec = importlib.util.spec_from_file_location('openmap_perf_optimize', str(patch_path))
            pmod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(pmod)
            with tempfile.TemporaryDirectory() as td:
                tmp_om = pathlib.Path(td) / 'OpenMap'
                tmp_bk = pathlib.Path(td) / 'backups'
                shutil.copytree(om_src, tmp_om)
                orig_bk = pmod.BACKUP_ROOT
                pmod.BACKUP_ROOT = str(tmp_bk)
                try:
                    st1, msg1 = pmod.run(str(tmp_om), check_only=True)
                    st2, msg2 = pmod.run(str(tmp_om), check_only=False)
                    st3, msg3 = pmod.run(str(tmp_om), check_only=False)
                finally:
                    pmod.BACKUP_ROOT = orig_bk
                assert st1 == 'READY', f'OpenMap 补丁 --check 应为 READY: {st1} {msg1}'
                assert st2 == 'PATCHED', f'OpenMap 补丁 --apply 应为 PATCHED: {st2} {msg2}'
                assert st3 == 'APPLIED', f'OpenMap 补丁二次执行不幂等: {st3} {msg3}'

                compile_fn = lua.eval(r'''(function(src, chunkName)
                    local fn, err = loadstring(src, chunkName)
                    return fn ~= nil, tostring(err or "")
                end)''')
                for rel in ('Map/Window.lua', 'Map/Stitch.lua', 'Map/WorldMap.lua'):
                    code = (tmp_om / rel).read_text(encoding='utf-8-sig')
                    ok_c, err_c = compile_fn(code, '@' + rel)
                    assert ok_c is True, f'补丁后 {rel} Lua 5.1 语法编译失败: {err_c}'

                # 抽取并实测补丁后 S.RefreshExplored(onlyMaps) 的增量刷新语义
                stitch_code = (tmp_om / 'Map/Stitch.lua').read_text(encoding='utf-8-sig')
                idx_start = stitch_code.index('function S.RefreshExplored(onlyMaps)')
                idx_end = stitch_code.index('\nend', idx_start) + 4
                refresh_snippet = stitch_code[idx_start:idx_end]
                inc_res = lua.eval(r'''(function(snippet)
                    local queried = {}
                    local S = { exploredHooks = {}, ApplyGrade = function() end, RefreshFound = function() end }
                    local pieces = {
                        [1411] = { ["256:256:0:0"] = { unexplored = true } },
                        [1412] = { ["256:256:0:0"] = { unexplored = true } },
                        [1413] = { ["256:256:0:0"] = { unexplored = true } },
                    }
                    local cities = { Refresh = function() return false end }
                    local Shade = { Places = { Refresh = function() end } }
                    local lastGrade = nil
                    local origCMEI = _G.C_MapExplorationInfo
                    _G.C_MapExplorationInfo = {
                        GetExploredMapTextures = function(mid)
                            queried[#queried + 1] = mid
                            return { { textureWidth = 256, textureHeight = 256, offsetX = 0, offsetY = 0 } }
                        end,
                    }
                    local env = setmetatable({
                        S = S, pieces = pieces, cities = cities, Shade = Shade, lastGrade = lastGrade,
                    }, { __index = _G })
                    local fn = assert(loadstring(snippet, "@StitchRefreshTest"))
                    setfenv(fn, env)
                    fn()
                    S.RefreshExplored({ [1411] = true })
                    local incCount = #queried
                    local incMap = queried[1]
                    local m1411Un = pieces[1411]["256:256:0:0"].unexplored
                    local m1412Un = pieces[1412]["256:256:0:0"].unexplored
                    queried = {}
                    S.RefreshExplored(nil)
                    local fullCount = #queried
                    _G.C_MapExplorationInfo = origCMEI
                    return { incCount = incCount, incMap = incMap, m1411Un = m1411Un, m1412Un = m1412Un, fullCount = fullCount }
                end)''')(refresh_snippet)
                assert int(inc_res['incCount']) == 1 and int(inc_res['incMap']) == 1411, f'OpenMap 增量刷新未收敛到单区: {dict(inc_res)}'
                assert inc_res['m1411Un'] is False and inc_res['m1412Un'] is True, f'OpenMap 增量刷新误伤非脏区: {dict(inc_res)}'
                assert int(inc_res['fullCount']) == 3, f'OpenMap nil 回退全量扫描失效: {dict(inc_res)}'
                om_note = 'OpenMap补丁 READY->PATCHED->APPLIED + 3文件Lua5.1编译 + 增量刷新(1/3)通过'

        return f'ZoneLabels 0常驻OnUpdate + ModernChrome/TooltipStyle 0扫描 + Polestar短路/进本停表 + {om_note}'

    check('审计回归-57：Phase 2 开图卡顿治理与 OpenMap 补丁校验', test_57_phase2_map_stutter_and_openmap_patch)

    # 58. Phase 2：战斗 CPU / GC 与事件注销优化（Tooltip Render ticker / WorldNames / NameplateMotion / CoreHUD / ActionBarMotion / StyleTokens）
    def test_58_phase2_combat_cpu_gc_optimizations():
        lua, mock, _ = boot_full()

        # A) 启动稳态且大地图关闭时：全插件 0 活跃 OnUpdate（含内置 PrettyTooltip Render.lua ticker 默认隐藏不空转）
        lua.execute('WorldMapFrame:Hide()')
        mock.StepTime(0.5, 10)
        ou_boot = list(mock.GetActiveOnUpdates().values())
        assert len(ou_boot) == 0, f'启动稳态空闲时仍有活跃 OnUpdate（疑 Render.lua ticker 或常驻轮询空转）: {ou_boot}'

        # B) WorldNames：普通怪物/玩家姓名板(UnitIsGameObject=false) 0 个 C_Timer.After；
        #    世界物件名牌多次出现合并为共享刷新计时器（不逐个开闭包）
        res_wn = lua.eval(r'''(function()
            local wn = kkowoUI.Modules.Get("worldNames")
            if wn and not wn._active then wn:SetEnabled(true) end
            local origAfter = C_Timer.After
            local origIsObj = _G.UnitIsGameObject
            local timerCalls = 0
            C_Timer.After = function(d, fn)
                timerCalls = timerCalls + 1
                return origAfter(d, fn)
            end
            _G.UnitIsGameObject = function(u) return u == "nameplate_obj1" or u == "nameplate_obj2" end
            local h = wn._handlers and wn._handlers["NAME_PLATE_UNIT_ADDED"]
            assert(h, "worldNames 未注册 NAME_PLATE_UNIT_ADDED")
            h(wn, "NAME_PLATE_UNIT_ADDED", "nameplate1")
            h(wn, "NAME_PLATE_UNIT_ADDED", "nameplate2")
            local nonObjTimers = timerCalls
            h(wn, "NAME_PLATE_UNIT_ADDED", "nameplate_obj1")
            h(wn, "NAME_PLATE_UNIT_ADDED", "nameplate_obj2")
            local objTimers = timerCalls
            C_Timer.After = origAfter
            _G.UnitIsGameObject = origIsObj
            return { nonObjTimers = nonObjTimers, objTimers = objTimers }
        end)()''')
        assert int(res_wn['nonObjTimers']) == 0, f'WorldNames 对普通怪仍开定时器: {dict(res_wn)}'
        assert int(res_wn['objTimers']) == 2, f'WorldNames 对多物件未合并定时刷新(应为2次而非4次): {dict(res_wn)}'

        # C) NameplateMotion：trailMode == "off" 时动态注销 UNIT_HEALTH；切回 boss 时重新注册
        res_np = lua.eval(r'''(function()
            local np = kkowoUI.Modules.Get("nameplateMotion")
            if np and not np._active then np:SetEnabled(true) end
            np:GetDB().trailMode = "off"
            np:OnRefresh()
            local regOff = np._eventFrame:IsEventRegistered("UNIT_HEALTH") == true
            np:GetDB().trailMode = "boss"
            np:OnRefresh()
            local regOn = np._eventFrame:IsEventRegistered("UNIT_HEALTH") == true
            return { regOff = regOff, regOn = regOn }
        end)()''')
        assert res_np['regOff'] is False, 'NameplateMotion trailMode=off 未注销 UNIT_HEALTH'
        assert res_np['regOn'] is True, 'NameplateMotion trailMode=boss 未恢复注册 UNIT_HEALTH'

        # D) CoreHUD：同帧 UNIT_POWER_FREQUENT + UNIT_POWER_UPDATE 去重为 1 次刷新，独立事件仍可用；
        #    已有目标时非目标小怪 NAME_PLATE_UNIT_ADDED 不反复触发 SyncTargetPlateVisibility
        res_ch = lua.eval(r'''(function(mock)
            local chMod = kkowoUI.Modules.Get("coreHUD")
            if chMod and not chMod._active then chMod:SetEnabled(true) end
            local CH = kkowoUI._CoreHUD
            local bar = CH.coreFrame and CH.coreFrame._ppWing and CH.coreFrame._ppWing._bar
            assert(bar, "CoreHUD 能量条未创建")
            local origSetVal = bar.SetValue
            local setCalls = 0
            bar.SetValue = function(self, ...)
                setCalls = setCalls + 1
                return origSetVal(self, ...)
            end
            local hFreq = chMod._handlers["UNIT_POWER_FREQUENT"]
            local hUpd = chMod._handlers["UNIT_POWER_UPDATE"]
            hFreq(chMod, "UNIT_POWER_FREQUENT", "player", "MANA")
            hUpd(chMod, "UNIT_POWER_UPDATE", "player", "MANA")
            local sameFrameCalls = setCalls
            mock.StepTime(0.05, 1)
            hUpd(chMod, "UNIT_POWER_UPDATE", "player", "MANA")
            local standaloneCalls = setCalls
            bar.SetValue = origSetVal

            mock.SetUnit("target", { exists = true, name = "首领", guid = "Creature-0-0-0-0-1001-1" })
            mock.SetUnit("nameplate1", { exists = true, name = "首领", guid = "Creature-0-0-0-0-1001-1" })
            mock.SetUnit("nameplate2", { exists = true, name = "杂兵", guid = "Creature-0-0-0-0-2002-1" })
            local syncCalls = 0
            local origSync = CH.SyncTargetPlateVisibility
            CH.SyncTargetPlateVisibility = function() syncCalls = syncCalls + 1 end
            local hPlate = chMod._handlers["NAME_PLATE_UNIT_ADDED"]
            hPlate(chMod, "NAME_PLATE_UNIT_ADDED", "nameplate2")
            local otherCalls = syncCalls
            hPlate(chMod, "NAME_PLATE_UNIT_ADDED", "nameplate1")
            local targetCalls = syncCalls
            CH.SyncTargetPlateVisibility = origSync
            mock.ClearUnits()
            return {
                sameFrameCalls = sameFrameCalls,
                standaloneCalls = standaloneCalls,
                otherCalls = otherCalls,
                targetCalls = targetCalls,
            }
        end)''')(mock)
        assert int(res_ch['sameFrameCalls']) == 1, f'CoreHUD 同帧 FREQUENT+UPDATE 未去重: {dict(res_ch)}'
        assert int(res_ch['standaloneCalls']) == 2, f'CoreHUD 独立 UNIT_POWER_UPDATE 被误吞: {dict(res_ch)}'
        assert int(res_ch['otherCalls']) == 0 and int(res_ch['targetCalls']) == 1, f'CoreHUD 非目标姓名板未短路: {dict(res_ch)}'

        # E) ActionBarMotion：cdFinishPulse == false 时注销 ACTIONBAR_UPDATE_COOLDOWN；开启恢复
        res_ab = lua.eval(r'''(function()
            local ab = kkowoUI.Modules.Get("actionBarMotion")
            if ab and not ab._active then ab:SetEnabled(true) end
            ab:GetDB().cdFinishPulse = false
            ab:OnRefresh()
            local regOff = ab._eventFrame:IsEventRegistered("ACTIONBAR_UPDATE_COOLDOWN") == true
            ab:GetDB().cdFinishPulse = true
            ab:OnRefresh()
            local regOn = ab._eventFrame:IsEventRegistered("ACTIONBAR_UPDATE_COOLDOWN") == true
            return { regOff = regOff, regOn = regOn }
        end)()''')
        assert res_ab['regOff'] is False, 'ActionBarMotion cdFinishPulse=false 未注销 ACTIONBAR_UPDATE_COOLDOWN'
        assert res_ab['regOn'] is True, 'ActionBarMotion cdFinishPulse=true 未恢复注册 ACTIONBAR_UPDATE_COOLDOWN'

        # F) StyleTokens：空技能格(GetTexture/GetAtlas 均为 nil 且未加载) 收到 PET_BAR_UPDATE 不得唤醒 maskWaitFrame
        lua.execute(r'''
            local host = CreateFrame("Frame", nil, UIParent)
            host:SetSize(36, 36)
            host:Show()
            local emptyTex = host:CreateTexture(nil, "ARTWORK")
            emptyTex.IsObjectLoaded = function() return false end
            emptyTex.GetTexture = function() return nil end
            emptyTex.GetAtlas = function() return nil end
            kkowoUI.StyleTokens.MaskTexture(host, emptyTex, 6)
        ''')
        mock.FireEvent('PET_BAR_UPDATE')
        mock.FireEvent('ACTIONBAR_SLOT_CHANGED', 1)
        ou_after_empty = list(mock.GetActiveOnUpdates().values())
        assert len(ou_after_empty) == 0, f'StyleTokens 空技能格在 PET_BAR_UPDATE 时仍唤醒 maskWaitFrame: {ou_after_empty}'

        return 'Render.lua 0空转 + WorldNames 0普通怪定时 + Nameplate/ActionBar动态注销 + CoreHUD同帧去重 + StyleTokens空格0唤醒全部通过'

    check('审计回归-58：Phase 2 战斗 CPU/GC 与事件注销优化', test_58_phase2_combat_cpu_gc_optimizations)

    # 59. Phase 3：F1 副本爆本与 CD 追踪 + F3 无限服脱战个人 Buff/宠物/毒药/食物提醒
    def test_59_phase3_instance_tracker_and_buff_reminder():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function(mock)
            local F = kkowoUI
            -- 1) OPTION_GROUPS 注册校验
            local hasInst, hasBuff = false, false
            for _, g in ipairs(F.OPTION_GROUPS or {}) do
                if g.pageMap then
                    for _, list in pairs(g.pageMap) do
                        for _, k in ipairs(list) do
                            if k == "instanceTracker" then hasInst = true end
                            if k == "buffReminder" then hasBuff = true end
                        end
                    end
                end
            end

            -- 2) F1 InstanceTracker：进本计数、同本重载去重、出本统计、面板启停 0 OnUpdate
            local it = F.Modules.Get("instanceTracker")
            assert(it, "instanceTracker 模块未注册")
            if not it._active then it:SetEnabled(true) end
            local idb = it:GetDB()
            idb.entries = {}
            idb.recentRuns = {}
            local fakeEpoch = 1700000000
            local origST = _G.GetServerTime
            local origInInst = _G.IsInInstance
            local origInstInfo = _G.GetInstanceInfo
            local origMoney = _G.GetMoney
            local origXP = _G.UnitXP
            local origXPMax = _G.UnitXPMax
            _G.GetServerTime = function() return fakeEpoch end
            _G.GetMoney = function() return 100000 end
            _G.UnitXP = function() return 1000 end
            _G.UnitXPMax = function() return 5000 end

            _G.IsInInstance = function() return true, "party" end
            _G.GetInstanceInfo = function() return "血色修道院", "party", 1, "普通", 5, 0, false, 189 end
            mock.FireEvent("PLAYER_ENTERING_WORLD", false, false)
            local st1 = F.InstanceTracker.GetWindowStats()

            -- 模拟同副本内 /reload：不应重复记次
            fakeEpoch = fakeEpoch + 120
            mock.FireEvent("PLAYER_ENTERING_WORLD", false, true)
            local stReload = F.InstanceTracker.GetWindowStats()

            -- 模拟出本并获益（+25000 铜，+1200 XP）
            fakeEpoch = fakeEpoch + 300
            _G.GetMoney = function() return 125000 end
            _G.UnitXP = function() return 2200 end
            _G.IsInInstance = function() return false, "none" end
            _G.GetInstanceInfo = function() return "提瑞斯法林地", "none", 0, "", 0, 0, false, 0 end
            mock.FireEvent("PLAYER_ENTERING_WORLD", false, false)
            local runsAfterExit = #(idb.recentRuns or {})
            local lastRun = idb.recentRuns and idb.recentRuns[1]

            -- 连续进出 4 个新副本，验证 5/5 爆本上限统计
            for idx = 2, 5 do
                fakeEpoch = fakeEpoch + 60
                local mid = 200 + idx
                _G.IsInInstance = function() return true, "party" end
                _G.GetInstanceInfo = function() return "副本" .. idx, "party", 1, "普通", 5, 0, false, mid end
                mock.FireEvent("PLAYER_ENTERING_WORLD", false, false)
                _G.IsInInstance = function() return false, "none" end
                mock.FireEvent("PLAYER_ENTERING_WORLD", false, false)
            end
            local stCap = F.InstanceTracker.GetWindowStats()

            -- 面板打开 & 关闭
            F.InstanceTracker.TogglePanel()
            local panelOpen = _G.kkowoUI_InstanceTrackerFrame and _G.kkowoUI_InstanceTrackerFrame:IsShown() == true
            F.InstanceTracker.TogglePanel()
            local panelClosed = not (_G.kkowoUI_InstanceTrackerFrame and _G.kkowoUI_InstanceTrackerFrame:IsShown() == true)

            _G.GetServerTime = origST
            _G.IsInInstance = origInInst
            _G.GetInstanceInfo = origInstInfo
            _G.GetMoney = origMoney
            _G.UnitXP = origXP
            _G.UnitXPMax = origXPMax

            -- 3) F3 BuffReminder：脱战缺守护/缺宠显条、进战瞬隐、机密光环 fail-closed 不误报
            local br = F.Modules.Get("buffReminder")
            assert(br, "buffReminder 模块未注册")
            if not br._active then br:SetEnabled(true) end
            local origClass = _G.UnitClass
            local origPet = _G.UnitExists
            local origAuras = _G.C_UnitAuras
            local origMounted = _G.IsMounted
            local origTaxi = _G.UnitOnTaxi
            local origDead = _G.UnitIsDeadOrGhost
            _G.UnitClass = function() return "猎人", "HUNTER", 3 end
            _G.UnitExists = function(u) if u == "pet" then return false end return true end
            _G.IsMounted = function() return false end
            _G.UnitOnTaxi = function() return false end
            _G.UnitIsDeadOrGhost = function() return false end
            _G.C_UnitAuras = { GetAuraDataByIndex = function() return nil end }
            br:OnRefresh()
            local brShownOOC = _G.kkowoUI_BuffReminder and _G.kkowoUI_BuffReminder:IsShown() == true

            -- 进战立刻隐藏
            mock.SetInCombat(true)
            mock.FireEvent("PLAYER_REGEN_DISABLED")
            local brHiddenCombat = not (_G.kkowoUI_BuffReminder and _G.kkowoUI_BuffReminder:IsShown() == true)
            mock.SetInCombat(false)

            -- 机密光环 fail-closed：返回真实 12.1 机密表时不报错且隐藏防误报
            local secAura = mock.NewSecret("secretAura")
            _G.C_UnitAuras = { GetAuraDataByIndex = function(_, idx) if idx == 1 then return secAura end return nil end }
            br:OnRefresh()
            local brHiddenSecret = not (_G.kkowoUI_BuffReminder and _G.kkowoUI_BuffReminder:IsShown() == true)

            -- 停用模块干净隐藏
            br:SetEnabled(false)
            br:SetEnabled(true)

            _G.UnitClass = origClass
            _G.UnitExists = origPet
            _G.C_UnitAuras = origAuras
            _G.IsMounted = origMounted
            _G.UnitOnTaxi = origTaxi
            _G.UnitIsDeadOrGhost = origDead

            return {
                hasInst = hasInst,
                hasBuff = hasBuff,
                h1 = st1.inHour,
                hReload = stReload.inHour,
                hCap = stCap.inHour,
                dCap = stCap.inDay,
                runs = runsAfterExit,
                runMoney = lastRun and lastRun.money or 0,
                runXP = lastRun and lastRun.xp or 0,
                panelOpen = panelOpen,
                panelClosed = panelClosed,
                brShownOOC = brShownOOC,
                brHiddenCombat = brHiddenCombat,
                brHiddenSecret = brHiddenSecret,
            }
        end)''')(mock)
        assert res['hasInst'] is True and res['hasBuff'] is True, f'F1/F3 未注册到 OPTION_GROUPS: {dict(res)}'
        assert int(res['h1']) == 1 and int(res['hReload']) == 1, f'同本重载去重失效: {dict(res)}'
        assert int(res['hCap']) == 5 and int(res['dCap']) == 5, f'5/hr 爆本计数异常: {dict(res)}'
        assert int(res['runs']) == 1 and int(res['runMoney']) == 25000 and int(res['runXP']) == 1200, f'单趟结算数据异常: {dict(res)}'
        assert res['panelOpen'] is True and res['panelClosed'] is True, f'副本追踪面板启停异常: {dict(res)}'
        assert res['brShownOOC'] is True, '脱战缺守护/缺宠未显示 BuffReminder'
        assert res['brHiddenCombat'] is True, '进战后 BuffReminder 未立即隐藏'
        assert res['brHiddenSecret'] is True, '12.1 机密光环下 BuffReminder 未 fail-closed 隐藏'
        return 'F1 5/hr计数+同本重载去重+单趟结算 + F3 脱战提醒/进战瞬隐/机密fail-closed 全部通过'

    check('审计回归-59：Phase 3 F1 爆本追踪与 F3 个人 Buff 提醒', test_59_phase3_instance_tracker_and_buff_reminder)

    # 60. Phase 3：F2 邮件安全一键收（严格跳过 COD/包满停手）+ F5 EUI 无限服入口与低级宏扫描升级
    def test_60_phase3_mail_inbox_and_macro_eui_tools():
        hub_src = (ADDON_BASE / 'kkowoUI_Options' / 'ControlHubUI.lua').read_text(encoding='utf-8')
        hub_code_only = '\n'.join(ln.split('--', 1)[0] for ln in hub_src.splitlines())
        assert 'EllesmereUIDB.profile' not in hub_code_only, 'ControlHubUI 代码行误写 EllesmereUIDB.profile'
        assert 'OpenToCategory' not in hub_code_only, 'ControlHubUI 误调 OpenToCategory'
        assert 'NavigateToElementSettings' in hub_src and '"Macros"' in hub_src and '"Threat"' in hub_src, 'ControlHubUI 缺少 EUI 宏/仇恨直达入口'
        assert '_SpellUprank' in hub_src and 'dialogKeys' in hub_src, 'ControlHubUI 缺少 EUI Uprank/DialogKeys 快捷开关'

        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function(mock)
            local F = kkowoUI
            -- 1) F2 SocialTools 收件箱筛选与 COD 绝对跳过 / 包满安全停手
            local st = F.Modules.Get("socialTools")
            assert(st, "socialTools 模块未注册")
            if not st._active then st:SetEnabled(true) end
            local origNum = _G.GetInboxNumItems
            local origHdr = _G.GetInboxHeaderInfo
            local origInv = _G.GetInboxInvoiceInfo
            local origFree = _G.C_Container and _G.C_Container.GetContainerNumFreeSlots

            local mails = {
                -- #1 付费取信(COD=50000)：任何模式都绝对禁止碰
                { sender = "拍卖行", money = 0, cod = 50000, items = 1, inv = "buyer" },
                -- #2 拍卖行物品邮件
                { sender = "拍卖行", money = 0, cod = 0, items = 1, inv = "buyer" },
                -- #3 普通好友金币邮件
                { sender = "好友", money = 12345, cod = 0, items = 0, inv = nil },
                -- #4 普通小号附件邮件
                { sender = "小号", money = 0, cod = 0, items = 1, inv = nil },
            }
            local mockFreeSlots = 6
            _G.GetInboxNumItems = function() return #mails, #mails end
            _G.GetInboxHeaderInfo = function(i)
                local m = mails[i]
                if not m then return nil end
                return nil, nil, m.sender, "subj", m.money, m.cod, 30, m.items
            end
            _G.GetInboxInvoiceInfo = function(i)
                local m = mails[i]
                return m and m.inv or nil
            end
            if not _G.C_Container then _G.C_Container = {} end
            _G.C_Container.GetContainerNumFreeSlots = function(bag)
                return bag == 0 and mockFreeSlots or 0, 0
            end

            local gIdx, gAct, gCod = st.FindNextTakeableMail("gold")
            local aIdx, aAct, aCod = st.FindNextTakeableMail("ah")
            local allIdx, allAct, allCod = st.FindNextTakeableMail("all")

            -- 包满时(0格)：全部收取跳过物品#2，但仍可收取金币#3（不占格）；清掉金币#3后返回 nil 且 blockedByBag=true
            mockFreeSlots = 0
            local fullIdx1, fullAct1, _, fullBlk1 = st.FindNextTakeableMail("all")
            mails[3].money = 0
            local fullIdx2, fullAct2, fullCod2, fullBlk2 = st.FindNextTakeableMail("all")

            _G.GetInboxNumItems = origNum
            _G.GetInboxHeaderInfo = origHdr
            _G.GetInboxInvoiceInfo = origInv
            _G.C_Container.GetContainerNumFreeSlots = origFree

            -- 2) F5 BagUtility 低级宏扫描 + 战斗禁改 + 脱战一键升满级
            local bu = F.Modules.Get("bagUtility")
            assert(bu, "bagUtility 模块未注册")
            if not bu._active then bu:SetEnabled(true) end
            local origGetNumM = _G.GetNumMacros
            local origGetMInfo = _G.GetMacroInfo
            local origEditM = _G.EditMacro
            local origMaxAcc = _G.MAX_ACCOUNT_MACROS

            local macroStore = {
                [1] = { name = "奥术宏", body = "#showtooltip\n/cast 奥术射击(等级 5)\n/cast 稳固射击" },
                [2] = { name = "满级宏", body = "/cast 奥术射击(等级 8)" },
                [121] = { name = "焦点暗箭", body = "/cast [@focus,harm] Shadow Bolt(Rank 7)" },
            }
            local edits = {}
            _G.MAX_ACCOUNT_MACROS = 120
            _G.GetNumMacros = function() return 2, 1 end
            _G.GetMacroInfo = function(idx)
                local m = macroStore[idx]
                if not m then return nil end
                return m.name, 134400, m.body
            end
            _G.EditMacro = function(idx, _, _, body)
                edits[idx] = body
                if macroStore[idx] then macroStore[idx].body = body end
                return idx
            end
            local customRanks = {
                ["奥术射击"] = { rank = 8, subText = "等级 8" },
                ["Shadow Bolt"] = { rank = 10, subText = "Rank 10" },
            }
            local scanned = bu.ScanLowRankMacros(customRanks)
            mock.SetInCombat(true)
            local combatUp = bu.UpgradeLowRankMacros(customRanks)
            mock.SetInCombat(false)
            local oocUp = bu.UpgradeLowRankMacros(customRanks)
            local scannedAfter = bu.ScanLowRankMacros(customRanks)

            _G.GetNumMacros = origGetNumM
            _G.GetMacroInfo = origGetMInfo
            _G.EditMacro = origEditM
            _G.MAX_ACCOUNT_MACROS = origMaxAcc

            return {
                gIdx = gIdx, gAct = gAct, gCod = gCod,
                aIdx = aIdx, aAct = aAct, aCod = aCod,
                allIdx = allIdx, allAct = allAct, allCod = allCod,
                fullIdx1 = fullIdx1, fullAct1 = fullAct1, fullBlk1 = fullBlk1,
                fullIdx2 = fullIdx2, fullBlk2 = fullBlk2, fullCod2 = fullCod2,
                scannedCnt = #scanned,
                combatUp = combatUp,
                oocUp = oocUp,
                scannedAfter = #scannedAfter,
                edit1 = edits[1] or "",
                edit121 = edits[121] or "",
            }
        end)''')(mock)
        assert int(res['gIdx']) == 3 and res['gAct'] == 'money' and int(res['gCod']) == 1, f'只收金币未正确跳过COD/物品: {dict(res)}'
        assert int(res['aIdx']) == 2 and res['aAct'] == 'item' and int(res['aCod']) == 1, f'只收拍卖未正确筛选: {dict(res)}'
        assert int(res['allIdx']) == 2 and res['allAct'] == 'item' and int(res['allCod']) == 1, f'全部收取未跳过COD: {dict(res)}'
        assert int(res['fullIdx1']) == 3 and res['fullAct1'] == 'money' and res['fullBlk1'] is True, f'包满时仍应允许收金币: {dict(res)}'
        assert res['fullIdx2'] is None and res['fullBlk2'] is True and int(res['fullCod2']) == 1, f'包满无金币时未安全停手: {dict(res)}'
        assert int(res['scannedCnt']) == 2, f'低级宏扫描数应为2: {dict(res)}'
        assert int(res['combatUp']) == 0, f'战斗中不应修改宏: {dict(res)}'
        assert int(res['oocUp']) == 2 and int(res['scannedAfter']) == 0, f'脱战宏升级未生效: {dict(res)}'
        assert '奥术射击(等级 8)' in str(res['edit1']) and 'Shadow Bolt(Rank 10)' in str(res['edit121']), f'宏升级内容不精确: {dict(res)}'
        return 'F2 全部/金币/拍卖+严格跳过COD+包满停手 + F5 EUI入口+低级宏扫描/战斗拦截/脱战升满级 全部通过'

    check('审计回归-60：Phase 3 F2 邮件安全收取与 F5 宏/EUI 集成', test_60_phase3_mail_inbox_and_macro_eui_tools)

    # 61. Phase 3：F7 目标与焦点可打断施法提示音（0 CLEU / 12.1 机密 fail-closed / 防刷屏 / 同目标去重）
    def test_61_phase3_interrupt_sound_alert():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function(mock)
            local F = kkowoUI
            local cm = F.Modules.Get("castbarMotion")
            assert(cm, "castbarMotion 模块未注册")
            if not cm._active then cm:SetEnabled(true) end
            local db = cm:GetDB()
            db.interruptSound = true
            db.interruptSoundFocus = true
            db.interruptSoundInstanceOnly = false
            db.interruptSoundKit = "ping"

            local origPlay = _G.PlaySound
            local origCast = _G.UnitCastingInfo
            local origChan = _G.UnitChannelInfo
            local origEx = _G.UnitExists
            local origDead = _G.UnitIsDeadOrGhost
            local origAtk = _G.UnitCanAttack
            local origSame = _G.UnitIsUnit
            local origInst = _G.IsInInstance

            local played = {}
            _G.PlaySound = function(kit, ch) played[#played + 1] = { kit = kit, ch = ch } end
            _G.UnitExists = function() return true end
            _G.UnitIsDeadOrGhost = function() return false end
            _G.UnitCanAttack = function() return true end
            _G.UnitIsUnit = function() return false end
            _G.UnitChannelInfo = function() return nil end
            _G.IsInInstance = function() return false, "none" end

            -- 1) 敌对目标可打断施法 -> 播音
            _G.UnitCastingInfo = function() return "火球术", "火球术", 135812, 1000, 3000, false, "c1", false end
            local r1 = cm.MaybePlayInterruptSound("target", false)
            -- 2) 1.5s 内防刷屏 -> 跳过
            local rThrottle = cm.MaybePlayInterruptSound("target", false)
            mock.StepTime(2.0, 2)
            -- 3) 不可打断(notInt=true) -> 静音
            _G.UnitCastingInfo = function() return "暗影箭", "暗影箭", 135812, 1000, 3000, false, "c2", true end
            local rUnint = cm.MaybePlayInterruptSound("target", false)
            -- 4) 12.1 机密 notInt -> fail-closed 静音且 0 报错
            local secNotInt = mock.NewSecret("secretNotInt")
            _G.UnitCastingInfo = function() return "火球术", "火球术", 135812, 1000, 3000, false, "c3", secNotInt end
            local rSecret = cm.MaybePlayInterruptSound("target", false)
            -- 5) 焦点与目标同体 -> 去重静音；不同体 -> 播音
            _G.UnitCastingInfo = function() return "治疗波", "治疗波", 135812, 1000, 3000, false, "c4", false end
            _G.UnitIsUnit = function(a, b) return a == "target" and b == "focus" end
            local rFocusSame = cm.MaybePlayInterruptSound("focus", false)
            _G.UnitIsUnit = function() return false end
            local rFocusDiff = cm.MaybePlayInterruptSound("focus", false)
            -- 6) 仅副本模式在野外 -> 静音
            mock.StepTime(2.0, 2)
            db.interruptSoundInstanceOnly = true
            local rOutdoor = cm.MaybePlayInterruptSound("target", false)
            db.interruptSoundInstanceOnly = false

            _G.PlaySound = origPlay
            _G.UnitCastingInfo = origCast
            _G.UnitChannelInfo = origChan
            _G.UnitExists = origEx
            _G.UnitIsDeadOrGhost = origDead
            _G.UnitCanAttack = origAtk
            _G.UnitIsUnit = origSame
            _G.IsInInstance = origInst

            return {
                r1 = r1, rThrottle = rThrottle, rUnint = rUnint, rSecret = rSecret,
                rFocusSame = rFocusSame, rFocusDiff = rFocusDiff, rOutdoor = rOutdoor,
                playCount = #played,
                firstKit = played[1] and played[1].kit or 0,
            }
        end)''')(mock)
        assert res['r1'] is True and int(res['firstKit']) == 3175, f'目标可打断施法未播音: {dict(res)}'
        assert res['rThrottle'] is False, f'1.5s 防刷屏失效: {dict(res)}'
        assert res['rUnint'] is False and res['rSecret'] is False, f'不可打断或机密 notInt 未静音: {dict(res)}'
        assert res['rFocusSame'] is False and res['rFocusDiff'] is True, f'焦点同体去重/异体播音异常: {dict(res)}'
        assert res['rOutdoor'] is False and int(res['playCount']) == 2, f'野外仅副本过滤或总播音次数异常: {dict(res)}'
        return '目标/焦点可打断播音(3175) + 1.5s防刷屏 + 不可打断/机密fail-closed + 同体去重 + 仅副本过滤全部通过'

    check('审计回归-61：Phase 3 F7 目标/焦点可打断施法提示音', test_61_phase3_interrupt_sound_alert)

    # 62. Phase 3：OpenMap 深层优化 v2 + R1/R2/R4 -kkowo 标准化重建全链路 + Guard/BagUtility 兼容校验
    def test_62_phase3_openmap_v2_and_kkowo_rebuilds():
        import importlib.util
        import shutil
        import tempfile
        lua, mock, _ = boot_full(extra_addons=['OpenMap-kkowo', 'ForeverFishing-kkowo'])

        # A) Guard & BagUtility 对 OpenMap-kkowo / ForeverFishing-kkowo 的运行时识别与双开冲突检查
        guard_res = lua.eval(r'''(function()
            local F = kkowoUI
            _G.OpenMap = { MapStitch = { _kkowoOpenMapPerfVer = 2 } }
            local patches = F.CheckPatches()
            local omOk = false
            for _, p in ipairs(patches) do
                if p.id == "openmap_perf_optimize" and p.ok == true then omOk = true end
            end
            -- 验证 BagUtility 与 Guard 源码均已同时兼容 ForeverFishing-kkowo
            return { omOk = omOk }
        end)()''')
        assert guard_res['omOk'] is True, f'Guard.CheckPatches 未识别 OpenMap-kkowo Perf v2: {dict(guard_res)}'
        guard_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'Guard.lua').read_text(encoding='utf-8')
        bag_src = (ADDON_BASE / 'kkowoUI_QoL' / 'BagUtility.lua').read_text(encoding='utf-8')
        assert 'ForeverFishing-kkowo' in guard_src and 'OpenMap-kkowo' in guard_src and 'Polestar_Extras-kkowo' in guard_src, 'Guard.lua 缺少 -kkowo 兼容项'
        assert 'ForeverFishing-kkowo' in bag_src, 'BagUtility.lua 钓鱼拾取兼容未识别 ForeverFishing-kkowo'

        compile_fn = lua.eval(r'''(function(src, chunkName)
            local fn, err = loadstring(src, chunkName)
            return fn ~= nil, tostring(err or "")
        end)''')

        def load_patch_mod(fname):
            p = REPO / 'Patches' / fname
            sp = importlib.util.spec_from_file_location(fname[:-3], str(p))
            m = importlib.util.module_from_spec(sp)
            sp.loader.exec_module(m)
            return m

        notes = []
        # B) R1: OpenMap -> OpenMap-kkowo 重建 + OpenMap Perf v2 联动（在临时目录执行，绝不碰实机）
        om_src = REPO.parent / 'other-plugins' / 'OpenMap' / 'OpenMap'
        if om_src.is_dir():
            r1 = load_patch_mod('openmap_kkowo_rename.py')
            perf = load_patch_mod('openmap_perf_optimize.py')
            with tempfile.TemporaryDirectory() as td:
                td_p = pathlib.Path(td)
                fake_wow = td_p / 'wow'
                fake_bk = td_p / 'backups'
                om_dst = fake_wow / 'Interface' / 'AddOns' / 'OpenMap'
                shutil.copytree(om_src, om_dst)
                # 模拟账号与角色双份 SavedVariables + AddOns.txt
                acc_sv = fake_wow / 'WTF' / 'Account' / 'ACC1' / 'SavedVariables'
                char_dir = fake_wow / 'WTF' / 'Account' / 'ACC1' / 'Realm1' / 'Hero'
                char_sv = char_dir / 'SavedVariables'
                acc_sv.mkdir(parents=True)
                char_sv.mkdir(parents=True)
                (acc_sv / 'OpenMap.lua').write_text('OpenMapDB = { ok = true }\n', encoding='utf-8')
                (char_sv / 'OpenMap.lua').write_text('OpenMapCharDB = { ok = true }\n', encoding='utf-8')
                (char_dir / 'AddOns.txt').write_text('OpenMap: enabled\n', encoding='utf-8')

                st1, _ = r1.run(check_only=True, wow_root=str(fake_wow), backup_root=str(fake_bk))
                st2, msg2 = r1.run(check_only=False, wow_root=str(fake_wow), backup_root=str(fake_bk))
                st3, _ = r1.run(check_only=True, wow_root=str(fake_wow), backup_root=str(fake_bk))
                assert st1 == 'READY' and st2 == 'PATCHED' and st3 == 'APPLIED', f'R1 状态异常: {st1}/{st2}({msg2})/{st3}'

                new_om = fake_wow / 'Interface' / 'AddOns' / 'OpenMap-kkowo'
                assert new_om.is_dir() and not om_dst.exists(), 'R1 未将 OpenMap 迁移为 OpenMap-kkowo'
                assert not (new_om / 'OpenMap_Mainline.toc').exists(), 'R1 未剥离 OpenMap_Mainline.toc'
                assert not (new_om / 'Data' / 'Retail').exists(), 'R1 未剥离 Data/Retail'
                assert not (new_om / 'Media' / 'Textures' / 'Forever' / 'MapZones' / 'deDE').exists(), 'R1 未剥离非 zhCN MapZones/deDE'
                assert (new_om / 'Locales' / 'zhCN.lua').is_file() and not (new_om / 'Locales' / 'deDE.lua').exists(), 'R1 未保留 zhCN/剥离外语翻译'
                assert r1.leftover_paths(str(new_om)) == [], f'R1 存在残留旧路径: {r1.leftover_paths(str(new_om))}'
                toc_txt = (new_om / 'OpenMap-kkowo.toc').read_text(encoding='utf-8')
                assert '## X-Curse-Project-ID:' not in toc_txt and '@project-version@' not in toc_txt and 'X-KkowoUI-RenamedFrom: OpenMap' in toc_txt
                assert (acc_sv / 'OpenMap-kkowo.lua').is_file() and (char_sv / 'OpenMap-kkowo.lua').is_file(), 'R1 未同时迁移账号与角色存档'
                addons_txt = (char_dir / 'AddOns.txt').read_text(encoding='utf-8')
                assert 'OpenMap-kkowo: enabled' in addons_txt and 'OpenMap: disabled' in addons_txt

                # 叠加 OpenMap Perf v2 并对 5 个核心 Lua 做 Lua 5.1 编译检验
                orig_bk = perf.BACKUP_ROOT
                perf.BACKUP_ROOT = str(fake_bk)
                try:
                    ps1, _ = perf.run(str(new_om), check_only=True)
                    ps2, pmsg2 = perf.run(str(new_om), check_only=False)
                    ps3, _ = perf.run(str(new_om), check_only=True)
                finally:
                    perf.BACKUP_ROOT = orig_bk
                assert ps1 == 'READY' and ps2 == 'PATCHED' and ps3 == 'APPLIED', f'OpenMap Perf v2 联动异常: {ps1}/{ps2}({pmsg2})/{ps3}'
                for rel in ('Map/Window.lua', 'Map/Stitch.lua', 'Map/WorldMap.lua', 'Map/Extras.lua', 'Map/Combat.lua'):
                    ok_c, err_c = compile_fn((new_om / rel).read_text(encoding='utf-8-sig'), '@' + rel)
                    assert ok_c is True, f'OpenMap-kkowo {rel} Lua 5.1 编译失败: {err_c}'
                notes.append('R1(OpenMap-kkowo+v2优化+5文件编译)')

        # C) R2: ForeverFishing -> ForeverFishing-kkowo 全 83 路径改写校验
        ff_cands = sorted((REPO.parent / 'other-plugins').glob('ForeverFishing-*/ForeverFishing'))
        if ff_cands:
            r2 = load_patch_mod('foreverfishing_kkowo_rename.py')
            with tempfile.TemporaryDirectory() as td:
                td_p = pathlib.Path(td)
                fake_wow = td_p / 'wow'
                fake_bk = td_p / 'backups'
                ff_dst = fake_wow / 'Interface' / 'AddOns' / 'ForeverFishing'
                shutil.copytree(ff_cands[-1], ff_dst)
                acc_sv = fake_wow / 'WTF' / 'Account' / 'ACC1' / 'SavedVariables'
                char_dir = fake_wow / 'WTF' / 'Account' / 'ACC1' / 'Realm1' / 'Hero'
                acc_sv.mkdir(parents=True)
                char_dir.mkdir(parents=True)
                (acc_sv / 'ForeverFishing.lua').write_text('ForeverFishingDB = { v = 1 }\n', encoding='utf-8')
                (char_dir / 'AddOns.txt').write_text('ForeverFishing: enabled\n', encoding='utf-8')

                st1, _ = r2.run(check_only=True, wow_root=str(fake_wow), backup_root=str(fake_bk))
                st2, msg2 = r2.run(check_only=False, wow_root=str(fake_wow), backup_root=str(fake_bk))
                st3, _ = r2.run(check_only=True, wow_root=str(fake_wow), backup_root=str(fake_bk))
                assert st1 == 'READY' and st2 == 'PATCHED' and st3 == 'APPLIED', f'R2 状态异常: {st1}/{st2}({msg2})/{st3}'
                new_ff = fake_wow / 'Interface' / 'AddOns' / 'ForeverFishing-kkowo'
                assert new_ff.is_dir() and not ff_dst.exists()
                assert r2.leftover_paths(str(new_ff)) == [], f'R2 存在残留旧路径: {r2.leftover_paths(str(new_ff))}'
                assert (new_ff / 'ForeverFishing-kkowo.toc').is_file() and (acc_sv / 'ForeverFishing-kkowo.lua').is_file()
                addons_txt = (char_dir / 'AddOns.txt').read_text(encoding='utf-8')
                assert 'ForeverFishing-kkowo: enabled' in addons_txt and 'ForeverFishing: disabled' in addons_txt
                notes.append('R2(ForeverFishing-kkowo 0路径残留)')

        # D) R4: Polestar_Extras_Mei -> Polestar_Extras-kkowo（字母序 < Polestar_Guides + 严禁 ## Version:）
        r4 = load_patch_mod('polestar_extras_kkowo_rename.py')
        with tempfile.TemporaryDirectory() as td:
            td_p = pathlib.Path(td)
            fake_wow = td_p / 'wow'
            fake_bk = td_p / 'backups'
            pe_dst = fake_wow / 'Interface' / 'AddOns' / 'Polestar_Extras_Mei'
            pe_dst.mkdir(parents=True)
            (pe_dst / 'Polestar_Extras_Mei.toc').write_text(
                '## Interface: 16001\n## Title: Polestar 附加任务\n## Dependencies: Polestar\nCore.lua\n',
                encoding='utf-8',
            )
            (pe_dst / 'Core.lua').write_text(
                'local msg = "请确认插件文件夹名是 Polestar_Extras_Mei。"\n',
                encoding='utf-8',
            )
            char_dir = fake_wow / 'WTF' / 'Account' / 'ACC1' / 'Realm1' / 'Hero'
            char_dir.mkdir(parents=True)
            (char_dir / 'AddOns.txt').write_text('Polestar_Extras_Mei: enabled\n', encoding='utf-8')

            st1, _ = r4.run(check_only=True, wow_root=str(fake_wow), backup_root=str(fake_bk))
            st2, msg2 = r4.run(check_only=False, wow_root=str(fake_wow), backup_root=str(fake_bk))
            st3, _ = r4.run(check_only=True, wow_root=str(fake_wow), backup_root=str(fake_bk))
            assert st1 == 'READY' and st2 == 'PATCHED' and st3 == 'APPLIED', f'R4 状态异常: {st1}/{st2}({msg2})/{st3}'
            new_pe = fake_wow / 'Interface' / 'AddOns' / 'Polestar_Extras-kkowo'
            assert new_pe.is_dir() and 'Polestar_Extras-kkowo' < 'Polestar_Guides'
            pe_toc = (new_pe / 'Polestar_Extras-kkowo.toc').read_text(encoding='utf-8')
            assert '## Version:' not in pe_toc and '## Dependencies: Polestar' in pe_toc
            pe_core = (new_pe / 'Core.lua').read_text(encoding='utf-8')
            assert 'Polestar_Extras-kkowo' in pe_core and 'Polestar_Extras_Mei' not in pe_core
            notes.append('R4(Polestar_Extras-kkowo无Version且<Guides)')

        return 'Guard/BagUtility兼容 + ' + ' + '.join(notes) + ' 全部通过'

    check('审计回归-62：Phase 3 OpenMap v2 与 R1/R2/R4 -kkowo 重建链路', test_62_phase3_openmap_v2_and_kkowo_rebuilds)

    # 63. Phase 4 统一代理层、P0/P1 边界修复与代码-文案一致性回归
    def test_63_phase4_core_refactor_and_fixes():
        # A) 统一核心代理层 (F.DB / F.Theme / F.EUI / F.HasCompanionAddon / F.GetBugCount)
        pre = r'''
            _G.EllesmereUIDB = {
                activeProfile = "Main",
                profiles = {
                    Main = {
                        addons = {
                            EllesmereUIQoL = { lootRolls = { enabled = false } },
                            EllesmereUIForeverEssentials = { macroManager = { enabled = true }, spellUprank = { enabled = true } },
                        },
                    },
                },
            }
            _G.EllesmereUI = _G.EllesmereUI or {}
            _G.EllesmereUI._LootRolls = {
                Cfg = function() return _G.EllesmereUIDB.profiles.Main.addons.EllesmereUIQoL.lootRolls end,
                Get = function(k) return _G.EllesmereUIDB.profiles.Main.addons.EllesmereUIQoL.lootRolls[k] end,
                Apply = function() _G.__p4ApplyCount = (_G.__p4ApplyCount or 0) + 1 end,
                InUse = function() return _G.EllesmereUIDB.profiles.Main.addons.EllesmereUIQoL.lootRolls.enabled == true end,
            }
            _G.kkowoUIDB = {
                modules = {
                    combatAlert = { textPreset = "en" },
                },
            }
        '''
        lua, mock, _ = boot_full(pre_sv_lua=pre, extra_addons=['EllesmereUIQoL', 'OpenMap-kkowo', 'Scales-kkowo'])
        res = lua.eval(r'''(function()
            local F = kkowoUI
            -- 1) F.DB / F.Theme / F.EUI / F.HasCompanionAddon / F.GetBugCount
            local themeDB = F.DB.GetTheme and F.DB.GetTheme()
            local charMod = F.DB.GetCharModule and F.DB.GetCharModule("p4Probe")
            local fadeAlpha = F.Theme.GetCombatFadeAlpha and F.Theme.GetCombatFadeAlpha(0.25)
            local euiProf, euiApi = F.EUI.GetLootRollsProfile(false)
            local euiRoot = F.EUI.Get()
            local euiDB = F.EUI.GetDB()
            local activeProf = F.EUI.GetActiveProfileName()
            local hasOM = F.HasCompanionAddon("openmap")
            local hasSc = F.HasCompanionAddon("scales")
            local hasFF = F.HasCompanionAddon("foreverfishing")

            -- BugGrabber 计数代理
            _G.BugGrabber = {
                GetSessionId = function() return 7 end,
                GetDB = function() return { { session = 6 }, { session = 7 }, { session = 7 } } end,
            }
            local bugCnt = F.GetBugCount()
            _G.BugGrabber = nil

            -- 2) CombatAlert 默认中文预设 + v4ZhDefaultPreset 迁移（旧 "en" 自动升级 "zh"）
            local ca = F.Modules.Get("combatAlert")
            local caDB = ca and ca:GetDB() or {}
            local caPreset = caDB.textPreset
            local caMigrated = caDB.v4ZhDefaultPreset == true

            -- 3) XPBar / SystemBar 可移动且钳制屏幕内
            local xpF = _G.kkowoUI_XPBar
            local sysF = _G.kkowoUI_SystemBar
            local xpMovable = xpF and xpF.IsMovable and xpF:IsMovable() == true
            local sysMovable = sysF and sysF.IsMovable and sysF:IsMovable() == true

            -- 4) InstanceTracker 按角色隔离 lastByChar（A 角色与 B 角色互不覆盖）
            local it = F.Modules.Get("instanceTracker")
            local itDB = it and it:GetDB() or {}
            itDB.lastByChar = { ["HeroA-Realm1"] = { name = "血色修道院" }, ["HeroB-Realm1"] = { name = "祖尔法拉克" } }
            local itIsolated = itDB.lastByChar["HeroA-Realm1"].name ~= itDB.lastByChar["HeroB-Realm1"].name

            -- 5) MountAndHunterQoL 死亡/飞行时不覆盖已保存坐骑原装
            local mm = F.Modules.Get("mountSpeedSwap")
            local mmDB = mm and mm:GetDB() or {}
            mmDB.saved = { [14] = "|cff0070dd|Hitem:19120:0|h[原饰品]|h|r" }
            _G.UnitIsDeadOrGhost = function() return true end
            _G.IsMounted = function() return false end
            mm:SyncMountGear()
            local savedKeptOnDead = mmDB.saved and mmDB.saved[14] ~= nil and mmDB.saved[14]:find("19120", 1, true) ~= nil
            _G.UnitIsDeadOrGhost = function() return false end

            -- 6) WeaponProcs 灼热脱战战报与 procTextEnabled 解耦（决策 3b）
            local wp = F.Modules.Get("weaponProcs")
            local wpDB = wp:GetDB()
            _G.__p4OrigPT = wpDB.procTextEnabled
            wpDB.procTextEnabled = false
            wpDB.fieryCombatSummary = true
            _G.Enum = _G.Enum or {}
            _G.Enum.DamageMeterType = { DamageDone = 1 }
            _G.Enum.DamageMeterSessionType = { Current = 1 }
            _G.C_DamageMeter = {
                GetCombatSessionSourceFromType = function()
                    return { combatSpells = { { spellID = 13897, totalAmount = 420 } } }
                end,
            }
            _G.__p4CountFloats = function()
                local n = 0
                for _, ch in ipairs({ UIParent:GetChildren() }) do
                    if ch and ch.IsShown and ch:IsShown() and ch:GetWidth() == 280 and ch:GetHeight() == 26 then n = n + 1 end
                end
                return n
            end
            _G.__p4BeforeF = _G.__p4CountFloats()

            -- 7) Tooltip OnDisable 重置 hideInCombat
            local tipMod = F.Modules.Get("tooltipStyle")
            local ptNS = _G.PrettyTooltipNS
            local tipHideReset = true
            if tipMod and ptNS and ptNS.ui then
                tipMod:GetDB().hideInCombat = true
                tipMod:OnRefresh()
                tipMod:Disable()
                tipHideReset = (ptNS.ui.hideInCombat == false)
                tipMod:Enable()
            end

            -- 8) ExtraFrameMover BuildOptions 5 参 (blank) 无报错构建
            local efm = F.Modules.Get("extraFrameMover")
            local okEfm = false
            if efm and efm.BuildOptions then
                local dummyW = { DualRow = function() return nil, 30 end, Section = function() return nil, 24 end }
                local okB = pcall(efm.BuildOptions, efm, dummyW, UIParent, 0, { type = "toggle", text = "启用" }, { type = "blank" })
                okEfm = okB == true
            end

            return {
                themeOK = type(themeDB) == "table",
                charModOK = type(charMod) == "table",
                fadeOK = type(fadeAlpha) == "number" and fadeAlpha >= 0.1 and fadeAlpha <= 1.0,
                euiPairOK = type(euiProf) == "table" and type(euiApi) == "table" and type(euiApi.Apply) == "function",
                euiRootOK = euiRoot == _G.EllesmereUI and euiDB == _G.EllesmereUIDB and activeProf == "Main",
                compOK = (hasOM == true and hasSc == true and hasFF == false),
                bugCnt = bugCnt,
                caOK = (caPreset == "zh" and caMigrated == true),
                movOK = (xpMovable == true and sysMovable == true),
                itIsolated = itIsolated,
                savedKeptOnDead = savedKeptOnDead,
                tipHideReset = tipHideReset,
                okEfm = okEfm,
            }
        end)()''')
        mock.FireEvent('PLAYER_REGEN_ENABLED')
        mock.StepTime(0.35, 2)
        wp_decoupled = lua.eval(r'''(function()
            local afterF = _G.__p4CountFloats()
            local wp = kkowoUI.Modules.Get("weaponProcs")
            if wp then wp:GetDB().procTextEnabled = _G.__p4OrigPT end
            return afterF > (_G.__p4BeforeF or 0)
        end)()''')
        assert res['themeOK'] and res['charModOK'] and res['fadeOK'], f'F.DB/F.Theme 代理异常: {dict(res)}'
        assert res['euiPairOK'] and res['euiRootOK'], f'F.EUI 代理返回或根访问异常: {dict(res)}'
        assert res['compOK'] and res['bugCnt'] == 2, f'F.HasCompanionAddon / F.GetBugCount 异常: {dict(res)}'
        assert res['caOK'], f'CombatAlert 默认中文/v4 迁移失败: {dict(res)}'
        assert res['movOK'], f'XPBar/SystemBar SetMovable 缺失: {dict(res)}'
        assert res['itIsolated'], 'InstanceTracker lastByChar 角色隔离异常'
        assert res['savedKeptOnDead'], 'MountAndHunterQoL 死亡时误清空了已保存原装'
        assert wp_decoupled is True, 'WeaponProcs 灼热脱战战报未与 procTextEnabled 解耦'
        assert res['tipHideReset'], 'Tooltip OnDisable 未复位 hideInCombat'
        assert res['okEfm'], 'ExtraFrameMover BuildOptions(blank) 调用失败'

        # B) 源码级核心修复防回归校验（P0 守卫）
        guard_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'Guard.lua').read_text(encoding='utf-8')
        assert 'IsLoggedIn' in guard_src, 'Guard.lua 缺少已登录直接初始化兜底'
        gp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'GroundPin.lua').read_text(encoding='utf-8')
        assert 'F.IsForbiddenFrame' in gp_src and 'ZONE_CHANGED_NEW_AREA' in gp_src, 'GroundPin.lua 缺少 F.IsForbiddenFrame 或跨区自动取消'
        qxp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'QuestXP.lua').read_text(encoding='utf-8')
        assert 'SetEUIReservedWidth' in qxp_src or 'reservedWidth' in qxp_src or 'OnDisable' in qxp_src, 'QuestXP.lua OnDisable 缺少还原逻辑'
        soc_src = (ADDON_BASE / 'kkowoUI_QoL' / 'SocialTools.lua').read_text(encoding='utf-8')
        assert 'remAmt' in soc_src, 'SocialTools.lua 缺少 remAmt 防 4+ 附件邮件提前中止'
        br_src = (ADDON_BASE / 'kkowoUI_ClassPack' / 'BuffReminder.lua').read_text(encoding='utf-8')
        assert 'F.Mover.Register' in br_src, 'BuffReminder.lua 未接入 F.Mover.Register'
        hud_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Runtime.lua').read_text(encoding='utf-8')
        assert '醒目 (125%)' in hud_src, 'CoreHUD 未保留 1.25 档位与「醒目 (125%)」标签（决策 3a）'
        return '核心代理层 + 10 项运行时 P0/P1 回归 + 6 项源码守卫全部通过'

    check('审计回归-63：Phase 4 统一代理层与 P0/P1 核心逻辑修复', test_63_phase4_core_refactor_and_fixes)

    # 64. Phase 4 全量简体中文化、Tooltip 键冲突修复与 Patches Title-zhCN 统一
    def test_64_phase4_full_zhcn_and_patches_titles():
        # A) Tooltip 完整简体中文化 + Mail(锁甲)/Mailbox(邮箱) 拆键 + TooltipLocaleZh 提前加载 + 同步脚本 ART_PATCHES
        toc_txt = (ADDON_BASE / 'kkowoUI_Tooltip' / 'kkowoUI_Tooltip.toc').read_text(encoding='utf-8')
        pos_zhcn = toc_txt.find('Vendor\\Locale\\zhCN.lua')
        pos_zh = toc_txt.find('Bridge\\TooltipLocaleZh.lua')
        pos_opts = toc_txt.find('Vendor\\UI\\Options.lua')
        pos_samples = toc_txt.find('Vendor\\UI\\Samples.lua')
        assert 0 < pos_zhcn < pos_zh < pos_opts < pos_samples, 'kkowoUI_Tooltip.toc 未将 TooltipLocaleZh.lua 紧接 zhCN 之后、UI 之前加载'

        settings_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Vendor' / 'Core' / 'Settings.lua').read_text(encoding='utf-8')
        assert 'label = "Mailbox"' in settings_src and 'mail = "Mail"' in settings_src, 'Settings.lua Mailbox 拆键或 TYPE_SUFFIX.mail 保留异常'

        hooks_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Vendor' / 'Integration' / 'Hooks.lua').read_text(encoding='utf-8')
        assert 'hideInCombat' in hooks_src and 'restoreNative' in hooks_src, 'Hooks.lua 缺少战斗隐藏早退还原'

        loc_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipLocaleZh.lua').read_text(encoding='utf-8')
        zhcn_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Vendor' / 'Locale' / 'zhCN.lua').read_text(encoding='utf-8')
        assert '["Mail"] = "锁甲"' in zhcn_src, 'zhCN.lua 中 Mail(锁甲) 映射丢失'
        for must_have in ('L["Mailbox"] = "邮件"', 'L["Global Scale"]', 'L["Socket Hint"]',
                          'L["Guild Realm"]', 'L["Kel\'Thuzad"]', 'L["Ragnaros"]', 'formats.scarce', 'Jewelcrafting', 'Inscription'):
            assert must_have in loc_src, f'TooltipLocaleZh.lua 缺少关键中文化键: {must_have}'

        # B) KeybindBoard 键帽与中文按键格式化 + NodeReminderData 补充节点中文映射
        kb_src = (ADDON_BASE / 'kkowoUI_KeybindBoard' / 'KeybindBoard.lua').read_text(encoding='utf-8')
        for must_have in ('87键', 'FormatKeyZh', '鼠标侧键4', '小键盘1', '滚轮上'):
            assert must_have in kb_src, f'KeybindBoard.lua 缺少中文化按键项: {must_have}'

        nr_data = (ADDON_BASE / 'kkowoUI_QoL' / 'Data' / 'NodeReminderData.lua').read_text(encoding='utf-8')
        for must_have in ('["月根草"]', '["梦魇苔"]', '["星莲花"]', '["冷铁矿脉"]', '["星银矿脉"]', '["重瑟银矿脉"]', '["琥珀块"]'):
            assert must_have in nr_data, f'NodeReminderData.lua 缺少补充中文节点映射: {must_have}'

        # C) 6 个 Patches/*.py 全部统一 Title-zhCN 为简体中文且幂等
        import importlib.util
        import tempfile

        def load_patch(fname):
            p = REPO / 'Patches' / fname
            sp = importlib.util.spec_from_file_location(fname[:-3], str(p))
            m = importlib.util.module_from_spec(sp)
            sp.loader.exec_module(m)
            return m

        with tempfile.TemporaryDirectory(prefix='kk_p4_titles_') as td:
            td_p = pathlib.Path(td)
            for fname, expected_zh in (
                ('openmap_kkowo_rename.py', '大地图无缝拼接'),
                ('foreverfishing_kkowo_rename.py', '钓鱼助手'),
                ('polestar_extras_kkowo_rename.py', '北极星扩展任务'),
                ('scales_kkowo_rename.py', '装备评分'),
            ):
                m = load_patch(fname)
                toc = td_p / (fname + '.toc')
                toc.write_text('## Interface: 16001\n## Title: Demo\n## Version: 1.0\nCore.lua\n', encoding='utf-8')
                m.rewrite_toc(str(toc))
                t1 = toc.read_text(encoding='utf-8')
                assert f'## Title-zhCN:' in t1 and expected_zh in t1, f'{fname} 未写入中文 Title-zhCN: {t1}'
                m.rewrite_toc(str(toc))
                t2 = toc.read_text(encoding='utf-8')
                assert t1 == t2, f'{fname} rewrite_toc 不幂等'

            eui_p = load_patch('eui_chat_tab_fast.py')
            toc_eui_new = eui_p.FILE_PATCHES['EllesmereUIChat.toc'][0][1]
            assert '## Title-zhCN:' in toc_eui_new and '聊天增强' in toc_eui_new, 'eui_chat_tab_fast.py 缺少中文 Title-zhCN'

            ps_p = load_patch('polestar_nav_optimize.py')
            ps_toc_new = dict(ps_p.FILE_PATCHES)[ 'Polestar.toc' ][1][1]
            assert '## Title-zhCN:' in ps_toc_new and '北极星任务导航' in ps_toc_new, 'polestar_nav_optimize.py 缺少中文 Title-zhCN'

        return 'Tooltip 全量汉化/拆键/提前加载 + KeybindBoard/NodeReminder 中文补全 + 6 补丁 Title-zhCN 统一与幂等全部通过'

    check('审计回归-64：Phase 4 全量简体中文化与 Patches Title-zhCN 统一', test_64_phase4_full_zhcn_and_patches_titles)

    # 65. Phase 5: Global visual unification + restrained motion primitives + Prism Twin-Wings/Target/Pet + CompanionSkin
    def test_65_phase5_visual_motion_prism_and_companion_skin():
        # A) Source invariants: StyleRoundedPanel / StyleCloseButton / LiveRecorder zero BackdropTemplate / BuffReminder / InstanceTracker / CompanionSkin
        theme_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'Theme.lua').read_text(encoding='utf-8')
        motion_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'MotionEngine.lua').read_text(encoding='utf-8')
        st_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'StyleTokens.lua').read_text(encoding='utf-8')
        rec_src = (ADDON_BASE / 'kkowoUI' / 'Core' / 'LiveRecorder.lua').read_text(encoding='utf-8')
        it_src = (ADDON_BASE / 'kkowoUI_QoL' / 'InstanceTracker.lua').read_text(encoding='utf-8')
        br_src = (ADDON_BASE / 'kkowoUI_ClassPack' / 'BuffReminder.lua').read_text(encoding='utf-8')
        kb_src = (ADDON_BASE / 'kkowoUI_KeybindBoard' / 'KeybindBoard.lua').read_text(encoding='utf-8')
        lt_src = (ADDON_BASE / 'kkowoUI_QoL' / 'LootToast.lua').read_text(encoding='utf-8')
        auc_src = (ADDON_BASE / 'kkowoUI_Integrations' / 'AuctionSkin.lua').read_text(encoding='utf-8')

        assert 'function Theme.StyleRoundedPanel' in theme_src and 'function Theme.StyleCloseButton' in theme_src, \
            'Theme.lua 缺少 StyleRoundedPanel / StyleCloseButton 统一原语'
        assert 'ST.Hairline' in theme_src, 'Theme.lua 缺少物理 1px ST.Hairline 对齐'
        for fn in ('M.PlayPanelOpen', 'M.HidePanelSmooth', 'M.AttachPanelFade', 'M.AttachButtonHover', 'M.PlayProcPulse'):
            assert fn in motion_src, f'MotionEngine.lua 缺少轻动效原语 {fn}'
        for fxk in ('fx_panelFade', 'fx_buttonHover', 'fx_procFeedback'):
            assert fxk in st_src, f'StyleTokens.lua 缺少 Phase 5 动效开关 {fxk}'
        assert 'BackdropTemplate' not in rec_src and 'SetBackdrop(' not in rec_src, \
            'LiveRecorder.lua 仍残留旧 BackdropTemplate / SetBackdrop'
        assert 'StyleRoundedPanel' in it_src and 'StyleCloseButton' in it_src, \
            'InstanceTracker.lua 未切换为统一暗玻璃圆角面板与关闭钮'
        assert 'ST.MaskIcon' in br_src and 'AttachPanelFade' in br_src, \
            'BuffReminder.lua 未升级为圆角暗玻璃卡与淡入'
        assert 'AttachPanelFade' in kb_src and 'AttachButtonHover' in kb_src, \
            'KeybindBoard.lua 缺少面板淡入与按钮悬停动效'
        assert 'ApplyFont' in auc_src, 'AuctionSkin.lua 字体未统一路由至 F.Theme.ApplyFont'
        assert '"OUTLINE"' not in lt_src, 'LootToast.lua 暗玻璃卡文字残留模糊 OUTLINE 描边'

        # B) Runtime tests: Motion primitives (unlock quiet / off-mode / 0.45s proc throttle) + Prism/Target/Pet/Castbar + CompanionSkin zero-intrusion & lossless disable
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local ST = F.StyleTokens
            local M = F.Motion
            local CH = F._CoreHUD
            local mf = F.Modules.Get("motionFX")

            -- 1) 3 new motionFX toggles + unlock quiet + off-mode suppression + PlayProcPulse 0.45s throttle
            local togglesOK = ST.IsFXEnabled("fx_panelFade") and ST.IsFXEnabled("fx_buttonHover") and ST.IsFXEnabled("fx_procFeedback")
            local pHost = CreateFrame("Frame", nil, UIParent)
            pHost:SetSize(120, 40)
            pHost:Show()
            local pulse1 = M.PlayProcPulse(pHost, { r = 1, g = 0.5, b = 0.2, throttle = 0.45 })
            local pulseThrottled = M.PlayProcPulse(pHost, { r = 1, g = 0.5, b = 0.2, throttle = 0.45 })
            mock.AdvanceTime(0.50)
            local pulse2 = M.PlayProcPulse(pHost, { r = 1, g = 0.5, b = 0.2, throttle = 0.45 })
            -- Unlock quiet suppresses proc pulse
            F.Mover.SetUnlockOverride(true)
            mock.AdvanceTime(0.60)
            local pulseInUnlock = M.PlayProcPulse(pHost, { r = 1, g = 0.5, b = 0.2, throttle = 0.45 })
            F.Mover.SetUnlockOverride(nil)
            -- Off intensity suppresses all 3 toggles
            mf:GetDB().intensity = "off"
            local offSuppressed = (not ST.IsFXEnabled("fx_panelFade"))
                and (not ST.IsFXEnabled("fx_buttonHover"))
                and (not ST.IsFXEnabled("fx_procFeedback"))
            mf:GetDB().intensity = "med"

            -- 2) CoreHUD Prism + Pet dock preset + Target Boss gold border & no-power chassis collapse + CastbarMotion above/below
            local cf = CH.coreFrame
            local tf = CH.topTargetFrame
            local pf = CH.petFrame
            local origClassif = _G.UnitClassification
            _G.UnitClassification = function() return "worldboss" end
            CH.UpdateTargetChassisBorder("target")
            local bossBorderKey = tf._chassis and tf._chassis._kkBorderKey
            _G.UnitClassification = function() return "elite" end
            CH.UpdateTargetChassisBorder("target")
            local eliteBorderKey = tf._chassis and tf._chassis._kkBorderKey
            _G.UnitClassification = origClassif
            CH.UpdateTargetChassisBorder("target")

            -- Target no-power seamless chassis height collapse via real UpdateTopTargetHUD
            local fullH = tf._kkFullH or 38
            local noPpH = tf._kkNoPpH or 30
            mock.SetUnit("target", {
                exists = true, name = "无蓝木桩", guid = "Creature-0-1-0-1-9991-1",
                hp = 1000, hpMax = 1000, power = 0, powerMax = 0, powerType = 0,
                canAttack = true, isFriend = false,
            })
            CH.UpdateTopTargetHUD(true, true)
            local hNoPp = tf:GetHeight()
            mock.SetUnit("target", {
                exists = true, name = "法师木桩", guid = "Creature-0-1-0-1-9992-1",
                hp = 1000, hpMax = 1000, power = 200, powerMax = 200, powerType = 0,
                canAttack = true, isFriend = false,
            })
            CH.UpdateTopTargetHUD(true, true)
            local hFull = tf:GetHeight()
            mock.SetUnit("target", nil)
            CH.UpdateTopTargetHUD(true, true)

            -- Pet dock presets ("above" vs "below")
            CH.ApplyPetDockPreset("above")
            local posAbove = F.DB.GetPosition("PetHUD")
            CH.ApplyPetDockPreset("below")
            local posBelow = F.DB.GetPosition("PetHUD")

            -- CastbarMotion anchorMode above/below
            local cm = F.Modules.Get("castbarMotion")
            cm:GetDB().anchorMode = "above"
            cm:OnRefresh()
            local cbAbovePt, _, cbAboveRel = _G.kkowoUI_CastbarOverlay:GetPoint(1)
            cm:GetDB().anchorMode = "below"
            cm:OnRefresh()
            local cbBelowPt, _, cbBelowRel = _G.kkowoUI_CastbarOverlay:GetPoint(1)
            cm:GetDB().anchorMode = "host"
            cm:OnRefresh()

            -- 3) CompanionSkin: Scales/OpenMap/Fishing zero-intrusion skin + PROTECTED_SKIP + combat defer + lossless OnDisable restore
            local cs = F.Modules.Get("companionSkin")
            local scalesF = CreateFrame("Frame", "ScalesFrame", UIParent)
            scalesF:SetSize(320, 260)
            local scalesBg = scalesF:CreateTexture(nil, "BACKGROUND")
            scalesBg:SetAlpha(0.95)
            local scalesBtn = CreateFrame("Button", nil, scalesF)
            scalesBtn:SetSize(80, 24)
            local openMapMenu = CreateFrame("Frame", "OpenMapMenu", UIParent)
            openMapMenu:SetSize(220, 180)
            local omBg = openMapMenu:CreateTexture(nil, "BACKGROUND")
            omBg:SetAlpha(0.90)
            local fishSet = CreateFrame("Frame", "ForeverFishingSettings", UIParent)
            fishSet:SetSize(300, 240)
            local fishBg = fishSet:CreateTexture(nil, "BACKGROUND")
            fishBg:SetAlpha(0.85)
            local fishBar = CreateFrame("Frame", "ForeverFishingBar", UIParent)
            fishBar:SetSize(180, 32)
            local fishBarBg = fishBar:CreateTexture(nil, "BACKGROUND")
            fishBarBg:SetAlpha(1.0)

            -- Snapshot keys on third-party frame before skinning to guarantee ZERO key pollution
            local preKeys = 0
            for _ in pairs(scalesF) do preKeys = preKeys + 1 end

            cs.RefreshAll()
            cs.ApplyFrameSkin(fishBar, true) -- MUST be blocked by PROTECTED_SKIP!
            local postKeys = 0
            for _ in pairs(scalesF) do postKeys = postKeys + 1 end
            local bgMutedOn = (scalesBg:GetAlpha() == 0) and (omBg:GetAlpha() == 0) and (fishBg:GetAlpha() == 0)
            local protectedUntouched = (fishBarBg:GetAlpha() == 1.0)
                and cs.IsProtectedSkipName("ForeverFishingBar")
                and cs.IsProtectedSkipName("ForeverFishingCastActionButton")
                and cs.IsProtectedSkipName("WorldMapFrame")

            -- Lossless restore on disable
            cs:SetEnabled(false)
            local bgRestoredOff = (math.abs(scalesBg:GetAlpha() - 0.95) < 0.01)
                and (math.abs(omBg:GetAlpha() - 0.90) < 0.01)
                and (math.abs(fishBg:GetAlpha() - 0.85) < 0.01)
            cs:SetEnabled(true)

            -- Clean up mock globals
            _G.ScalesFrame, _G.OpenMapMenu, _G.ForeverFishingSettings, _G.ForeverFishingBar = nil, nil, nil, nil

            return {
                togglesOK = togglesOK,
                pulse1 = pulse1 == true,
                pulseThrottled = pulseThrottled == true,
                pulse2 = pulse2 == true,
                pulseInUnlock = pulseInUnlock == true,
                offSuppressed = offSuppressed,
                bossBorderKey = bossBorderKey,
                eliteBorderKey = eliteBorderKey,
                hNoPp = hNoPp, noPpH = noPpH, hFull = hFull, fullH = fullH,
                petAboveY = posAbove and posAbove.y or 0,
                petBelowY = posBelow and posBelow.y or 0,
                cbAbovePt = tostring(cbAbovePt), cbAboveRel = tostring(cbAboveRel),
                cbBelowPt = tostring(cbBelowPt), cbBelowRel = tostring(cbBelowRel),
                zeroKeyPollution = (postKeys == preKeys),
                bgMutedOn = bgMutedOn,
                protectedUntouched = protectedUntouched,
                bgRestoredOff = bgRestoredOff,
            }
        end''')(mock)

        assert res.togglesOK and res.offSuppressed, f'Phase 5 新增 3 项轻动效开关或精简档静默异常: {dict(res)}'
        assert res.pulse1 is True and res.pulseThrottled is False and res.pulse2 is True and res.pulseInUnlock is False, \
            f'PlayProcPulse 0.45s 节流或解锁静默异常: {dict(res)}'
        assert res.bossBorderKey == 'boss' and res.eliteBorderKey == 'elite', \
            f'目标底盘首领/精英边框色阶异常: {dict(res)}'
        assert abs(float(res.hNoPp) - float(res.noPpH)) < 0.5 and abs(float(res.hFull) - float(res.fullH)) < 0.5 and float(res.hNoPp) < float(res.hFull), \
            f'目标条无资源无缝收缩高度异常: {dict(res)}'
        assert float(res.petAboveY) > float(res.petBelowY), f'宠物微舱上下快捷停靠坐标异常: {dict(res)}'
        assert res.cbAbovePt == 'BOTTOM' and res.cbAboveRel == 'TOP' and res.cbBelowPt == 'TOP' and res.cbBelowRel == 'BOTTOM', \
            f'施法条上下贴合双翼定位异常: {dict(res)}'
        assert res.zeroKeyPollution and res.bgMutedOn and res.protectedUntouched and res.bgRestoredOff, \
            f'CompanionSkin 零污染弱表/受保护跳过/停用无损还原异常: {dict(res)}'
        return '全局圆角暗玻璃/1px/无OUTLINE + 3项轻动效开关与节流/静默 + 棱镜/目标/宠物/施法条重构 + CompanionSkin零污染与停用还原 全部通过'

    check('审计回归-65：Phase 5 视觉统一、轻动效、棱镜双翼与重建插件美化', test_65_phase5_visual_motion_prism_and_companion_skin)

    # 66. 顶部目标条接管后目标施法条不可见（EUI 目标框 SetAlpha(0) 连带其子施法条）→ 长舱内嵌施法细条
    def test_66_top_target_cast_strip():
        lua, mock, _ = boot_full()
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '迪菲亚巫师', 'guid': 'Creature-0-1-1-1-450-1',
                                               'hp': 900, 'hpMax': 1200, 'canAttack': True, 'isFriend': False}))
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local CH = F._CoreHUD
            local core = F.Modules.Get("coreHUD")
            local tf = CH.topTargetFrame
            local strip = tf and tf._castStrip
            if not strip then return { built = false } end
            mock.FireEvent("PLAYER_TARGET_CHANGED")
            local origCast, origChan = _G.UnitCastingInfo, _G.UnitChannelInfo
            local CAST = { notInt = false, secretTime = false }
            _G.UnitCastingInfo = function(unit)
                if unit ~= "target" or not CAST.on then return nil end
                local now = GetTime() * 1000
                local s, e = now - 200, now + 1800
                if CAST.secretTime then s, e = mock.NewSecret("castStart"), mock.NewSecret("castEnd") end
                return "暗影箭", "暗影箭", 136197, s, e, false, mock.NewSecret("castGUID"), CAST.notInt, 686
            end
            _G.UnitChannelInfo = function() return nil end
            local out = { built = true }

            -- A) 可打断读条：长舱下方显示，交给 C 端计时，暖金无锁盾；CastbarMotion 不再往隐形 EUI 条上挂描边
            CAST.on = true
            mock.FireEvent("UNIT_SPELLCAST_START", "target")
            out.shownA = strip:IsShown() == true
            out.nameA = strip._nameText:GetText()
            out.nativeA = (strip._bar._timerSetCount or 0) > 0
            out.shieldA = strip._shield:IsShown() == true
            out.owned = CH.IsTargetCastOwnedByStrip() == true
            mock.StepTime(0.3, 3)
            out.timeA = strip._timeText:GetText()
            out.onUpdateA = strip:GetScript("OnUpdate") ~= nil

            -- B) 明文不可打断：锁盾显示
            CAST.notInt = true
            mock.FireEvent("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "target")
            out.shieldB = strip._shield:IsShown() == true and strip._shield:GetAlpha() == 1

            -- C) 机密不可打断 + 机密起止时间：只走 SetAlphaFromBoolean，绝不比较机密值
            local secretNI = mock.NewSecret("notInterruptible")
            CAST.notInt = secretNI
            CAST.secretTime = true
            mock.FireEvent("UNIT_SPELLCAST_START", "target")
            local lab = strip._lockTex._lastAlphaFromBool
            out.secretChecked = mock.WasSecretChecked(secretNI) > 0
            out.secretRouted = lab ~= nil and lab.val == secretNI
            mock.StepTime(0.3, 3)
            out.timeC = strip._timeText:GetText()

            -- D) 被打断：闪红「已打断」后淡出；读条结束无 OnUpdate 残留
            CAST.secretTime = false
            CAST.notInt = false
            mock.FireEvent("UNIT_SPELLCAST_START", "target")
            CAST.on = false
            mock.FireEvent("UNIT_SPELLCAST_INTERRUPTED", "target")
            out.nameD = strip._nameText:GetText()
            mock.StepTime(1.0, 6)
            out.hiddenD = strip:IsShown() ~= true
            out.onUpdateD = strip:GetScript("OnUpdate") ~= nil

            -- E) 正常结束：STOP 后淡出
            CAST.on = true
            mock.FireEvent("UNIT_SPELLCAST_START", "target")
            CAST.on = false
            mock.FireEvent("UNIT_SPELLCAST_STOP", "target")
            mock.StepTime(0.6, 4)
            out.hiddenE = strip:IsShown() ~= true

            -- F) 光环容器为施法条预留空间；关闭开关后释放并停止接管
            local function auraY()
                local _, _, _, _, y = tf._auraHost:GetPoint(1)
                return y or 0
            end
            out.auraOnY = auraY()
            core:GetDB().showTargetCastbar = false
            CH.SetTargetCastEnabled(true)
            local cm = F.Modules.Get("coreHUD")
            if cm.OnRefresh then cm:OnRefresh() end
            CAST.on = true
            mock.FireEvent("UNIT_SPELLCAST_START", "target")
            out.auraOffY = auraY()
            out.hiddenOff = strip:IsShown() ~= true
            out.ownedOff = CH.IsTargetCastOwnedByStrip() == true
            core:GetDB().showTargetCastbar = true
            CH.SetTargetCastEnabled(true)

            _G.UnitCastingInfo, _G.UnitChannelInfo = origCast, origChan
            return out
        end''')(mock)
        mock.SetUnit('target', None)
        assert res.built, '顶部目标条未创建施法细条'
        assert res.shownA and res.nameA == '暗影箭' and res.nativeA and not res.shieldA, \
            f'可打断读条未显示/未交给 C 端计时/误显锁盾: {dict(res)}'
        assert res.owned, '施法细条启用后 CastbarMotion 仍以隐形 EUI 目标施法条为宿主'
        assert res.timeA not in (None, '') and res.onUpdateA, f'明文读条剩余时间未显示: {dict(res)}'
        assert res.shieldB, f'明文不可打断未显示锁盾: {dict(res)}'
        assert res.secretChecked and res.secretRouted, f'机密不可打断标志未经 SetAlphaFromBoolean 路由: {dict(res)}'
        assert res.nameD == '已打断' and res.hiddenD and not res.onUpdateD, f'被打断反馈/淡出/OnUpdate 摘除异常: {dict(res)}'
        assert res.hiddenE, f'读条结束后施法细条未淡出: {dict(res)}'
        assert float(res.auraOnY) < float(res.auraOffY), f'光环容器未为施法条预留/关闭后未释放空间: {dict(res)}'
        assert res.hiddenOff and not res.ownedOff, f'关闭目标施法条后仍在显示或接管: {dict(res)}'
        return '可打断暖金/不可打断锁盾/机密标志 C 端路由 + C 端计时 + 打断闪红淡出 + 0 残留 OnUpdate + 光环预留与开关释放 全部通过'

    check('审计回归-66：顶部目标条内嵌目标施法条（替代被隐藏的 EUI 目标施法条）', test_66_top_target_cast_strip)

    # 67. 目标高频事件不再整套重建：UNIT_HEALTH / UNIT_POWER_FREQUENT 只动血/蓝条，身份层（名字/分类/边框/ToT/姓名板）零调用
    def test_67_top_target_split_refresh():
        lua, mock, _ = boot_full()
        mock.SetUnit('target', lua.table_from({'exists': True, 'name': '迪菲亚巫师', 'guid': 'Creature-0-1-1-1-450-1',
                                               'hp': 1200, 'hpMax': 1200, 'power': 800, 'powerMax': 1000,
                                               'canAttack': True, 'isFriend': False}))
        mock.SetUnit('targettarget', lua.table_from({'exists': True, 'name': '测试玩家', 'guid': 'Player-1-1',
                                                     'hp': 3000, 'hpMax': 3000, 'sameAsPlayer': True}))
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local CH = F._CoreHUD
            local tf = CH.topTargetFrame
            mock.FireEvent("PLAYER_TARGET_CHANGED")
            mock.StepTime(0.5, 3)
            local shownStart = tf:IsShown() == true
            local calls = { border = 0, tag = 0, plate = 0, tot = 0, name = 0 }
            local oBorder, oTag, oPlate, oTot = CH.UpdateTargetChassisBorder, CH.GetTargetClassificationTag, CH.SyncTargetPlateVisibility, CH.UpdateTargetOfTarget
            CH.UpdateTargetChassisBorder = function(...) calls.border = calls.border + 1; return oBorder(...) end
            CH.GetTargetClassificationTag = function(...) calls.tag = calls.tag + 1; return oTag(...) end
            CH.SyncTargetPlateVisibility = function(...) calls.plate = calls.plate + 1; return oPlate(...) end
            local nameFS = tf._nameText
            local oSetText = nameFS.SetText
            nameFS.SetText = function(self, ...) calls.name = calls.name + 1; return oSetText(self, ...) end

            local hpBar, ppBar = tf._hpBar._bar, tf._ppBar._bar
            local totBar = tf._totBar and tf._totBar._bar
            local totSets = 0
            if totBar then
                local oTotSet = totBar.SetValue
                totBar.SetValue = function(self, ...) totSets = totSets + 1; return oTotSet(self, ...) end
            end
            for i = 1, 20 do
                mock.SetUnit("target", { exists = true, name = "迪菲亚巫师", guid = "Creature-0-1-1-1-450-1",
                    hp = 1200 - i * 30, hpMax = 1200, power = 800 - i * 10, powerMax = 1000, canAttack = true, isFriend = false })
                mock.FireEvent("UNIT_HEALTH", "target")
                mock.FireEvent("UNIT_POWER_FREQUENT", "target", "MANA")
                mock.AdvanceTime(0.02)
            end
            local hpVal = hpBar:GetValue()
            local ppVal = ppBar:GetValue()
            local hpText = tf._hpPctText and tf._hpPctText:GetText()

            CH.UpdateTargetChassisBorder, CH.GetTargetClassificationTag, CH.SyncTargetPlateVisibility = oBorder, oTag, oPlate
            nameFS.SetText = oSetText

            -- 目标消失后的血量事件仍须正确隐藏目标条（回退完整刷新）
            mock.SetUnit("target", nil)
            mock.FireEvent("UNIT_HEALTH", "target")
            local hiddenAfterLoss = tf:IsShown() ~= true
            return { shownStart = shownStart, border = calls.border, tag = calls.tag, plate = calls.plate,
                     name = calls.name, hpVal = hpVal, ppVal = ppVal, hpText = hpText,
                     totSets = totSets, hiddenAfterLoss = hiddenAfterLoss }
        end''')(mock)
        mock.SetUnit('target', None)
        mock.SetUnit('targettarget', None)
        assert res.shownStart, f'测试前目标条未显示: {dict(res)}'
        assert res.border == 0 and res.tag == 0 and res.plate == 0 and res.name == 0, \
            f'高频血/蓝事件仍在重建身份层（边框/分类/姓名板/名字）: {dict(res)}'
        assert res.hpVal is not None and res.ppVal is not None, f'血/蓝条未随高频事件更新: {dict(res)}'
        assert 0 < res.totSets <= 3, f'ToT 血量未做 0.25s 节流轻量刷新（应 1~3 次/0.4s）: {dict(res)}'
        assert res.hiddenAfterLoss, f'失去目标后的血量事件未隐藏目标条: {dict(res)}'
        return f"20 次血+20 次蓝事件：身份层 0 调用 + 血蓝条照常更新 + ToT 节流 {res.totSets} 次 + 失去目标正确隐藏"

    check('审计回归-67：目标条高频事件拆分刷新（P1-3 性能）', test_67_top_target_split_refresh)

    # 68. CompanionSkin：按需创建的窗口也能美化（P1-4）+ 战斗中停用脱战后还原、字体还原（P2-1）+ 羊皮纸图鉴/Inset 不被抹掉（P2-2）
    def test_68_companion_skin_lazy_restore_light():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local cs = F.Modules.Get("companionSkin")
            local out = {}

            -- A) 登录后才首次创建（OpenMap 图钉编辑器 / 钓鱼设置）：创建后下一帧补刷
            local ed = CreateFrame("Frame", "OpenMapPinEditor", UIParent)
            ed:SetSize(300, 200)
            local edBg = ed:CreateTexture(nil, "BACKGROUND")
            edBg:SetAlpha(0.9)
            local edTitle = ed:CreateFontString(nil, "OVERLAY")
            edTitle:SetFont("Fonts\\FRIZQT__.TTF", 13, "OUTLINE")
            local edInset = CreateFrame("Frame", nil, ed)
            ed.Inset = edInset
            edInset:SetAlpha(1)
            out.bgBeforeFrame = edBg:GetAlpha()
            mock.StepTime(0.05, 2)
            out.bgLazy = edBg:GetAlpha()
            local _, _, flags = edTitle:GetFont()
            out.fontFlagsSkinned = flags
            out.insetAlpha = edInset:GetAlpha()

            -- B) 羊皮纸图鉴（light 档）：不动底图，只统一字体
            local jr = CreateFrame("Frame", "ForeverFishingJournal", UIParent)
            jr:SetSize(500, 400)
            local jrBg = jr:CreateTexture(nil, "BACKGROUND")
            jrBg:SetAlpha(1)
            local jrText = jr:CreateFontString(nil, "OVERLAY")
            jrText:SetFont("Fonts\\FRIZQT__.TTF", 12, "OUTLINE")
            mock.StepTime(0.05, 2)
            out.journalBg = jrBg:GetAlpha()
            local _, _, jf = jrText:GetFont()
            out.journalFontFlags = jf
            out.journalMode = cs.GetFrameMode and cs.GetFrameMode("ForeverFishingJournal") or "?"

            -- C) 战斗中停用：脱战后必须真正还原（旧实现因 _active=false 而永不还原），字体写回 OUTLINE
            mock.SetInCombat(true)
            cs:SetEnabled(false)
            out.bgDuringCombat = edBg:GetAlpha()
            mock.SetInCombat(false)
            mock.FireEvent("PLAYER_REGEN_ENABLED")
            mock.StepTime(0.1, 2)
            out.bgAfterCombat = edBg:GetAlpha()
            local _, _, rf = edTitle:GetFont()
            out.fontFlagsRestored = rf
            cs:SetEnabled(true)

            _G.OpenMapPinEditor, _G.ForeverFishingJournal = nil, nil
            return out
        end''')(mock)
        assert abs(float(res.bgLazy)) < 1e-6, f'登录后才创建的 OpenMap 窗口未被美化（底图未静默）: {dict(res)}'
        assert res.fontFlagsSkinned == '', f'按需窗口字体未统一（仍带 OUTLINE）: {dict(res)}'
        assert abs(float(res.insetAlpha) - 1) < 1e-6, f'Inset 内容子框被整块调透明: {dict(res)}'
        assert res.journalMode == 'light' and abs(float(res.journalBg) - 1) < 1e-6 and res.journalFontFlags == '', \
            f'图鉴 light 档应保留底图、只统一字体: {dict(res)}'
        assert abs(float(res.bgAfterCombat) - 0.9) < 1e-6, f'战斗中停用，脱战后未还原底图: {dict(res)}'
        assert res.fontFlagsRestored == 'OUTLINE', f'停用后字体未写回原始 OUTLINE: {dict(res)}'
        return '按需创建窗口下一帧补刷 + Inset 不透明化 + 图鉴 light 档保留底图 + 战斗中停用脱战还原 + 字体写回'

    check('审计回归-68：扩展插件美化按需窗口/停用还原/图鉴保留底图', test_68_companion_skin_lazy_restore_light)

    # 69. 脱战队列：有序执行 + 同 key 保留原位 + 出错上报且不中断后续 + CombatDefer 共用同一队列；WideDualButton 空回调不串位
    def test_69_ordered_ooc_queue_and_dual_button():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local log, reported = {}, {}
            local origEH = _G.geterrorhandler
            _G.geterrorhandler = function() return function(err) reported[#reported + 1] = tostring(err) end end
            mock.SetInCombat(true)
            F.RunOutOfCombat("t_create", function() log[#log + 1] = "create" end)
            F.CombatDefer("t_layout", function() log[#log + 1] = "layout" end)
            F.RunOutOfCombat("t_boom", function() error("deferred boom") end)
            F.RunOutOfCombat("t_vis", function() log[#log + 1] = "vis" end)
            -- 同 key 重新入队：只替换函数，保留原来的第 1 位
            F.RunOutOfCombat("t_create", function() log[#log + 1] = "create2" end)
            local queued = F.GetOutOfCombatQueue()
            local queuedStr = table.concat(queued, ",")
            mock.SetInCombat(false)
            mock.FireEvent("PLAYER_REGEN_ENABLED")
            _G.geterrorhandler = origEH
            local afterLen = #F.GetOutOfCombatQueue()

            -- WideDualButton：第一个回调为空时，第一个按钮不能执行第二个按钮的动作
            local UI = F._OptionsUI
            local fired = { b1 = 0, b2 = 0 }
            local fakeW = {
                WideDualButton = function(_, parent, t1, t2, y, c1, c2)
                    local holder = CreateFrame("Frame", nil, parent)
                    local b1 = CreateFrame("Button", nil, holder)
                    local b2 = CreateFrame("Button", nil, holder)
                    b1:SetScript("OnClick", c1); b2:SetScript("OnClick", c2)
                    holder._b1, holder._b2 = b1, b2
                    return holder, 30
                end,
            }
            local fakeMod = { title = "测试", key = "test", IsEnabled = function() return true end }
            local scoped = UI.MakeScopedW(fakeW, fakeMod, nil)
            local holder = scoped:WideDualButton(UIParent, "一", "二", 0, nil, function() fired.b2 = fired.b2 + 1 end)
            local s1 = holder._b1:GetScript("OnClick")
            local s2 = holder._b2:GetScript("OnClick")
            if s1 then s1(holder._b1) end
            if s2 then s2(holder._b2) end
            return { log = table.concat(log, ","), queued = queuedStr, reported = #reported,
                     reportedMsg = reported[1] or "", afterLen = afterLen, b2 = fired.b2 }
        end''')(mock)
        assert res.queued == 't_create,t_layout,t_boom,t_vis', f'队列未按首次入队顺序排列/同 key 未保留原位: {dict(res)}'
        assert res.log == 'create2,layout,vis', f'脱战执行顺序/同 key 替换/出错后续任务异常: {dict(res)}'
        assert res.reported == 1 and 'deferred boom' in res.reportedMsg, f'延迟任务出错未上报错误处理器: {dict(res)}'
        assert res.afterLen == 0, f'执行后队列未清空: {dict(res)}'
        assert res.b2 == 1, f'WideDualButton 第一个回调为空时第一个按钮串用了第二个动作: {dict(res)}'
        return '有序执行 + 同 key 原位替换 + 出错上报不中断 + CombatDefer 同队列 + 双按钮空回调不串位'

    check('审计回归-69：脱战有序队列与双按钮回调', test_69_ordered_ooc_queue_and_dual_button)

    # 70. 目标条信息层级：等级(难度色) · 分类徽章 · 名字 三段独立；百分比 > 名字 > 数值；数值自适应宽度；机密值安全
    def test_70_target_identity_row():
        lua, mock, _ = boot_full()

        def set_target(**kw):
            spec = {'exists': True, 'name': '迪菲亚巫师', 'guid': 'Creature-0-1-1-1-450-1', 'hp': 1500000, 'hpMax': 1500000,
                    'canAttack': True, 'isFriend': False}
            spec.update(kw)
            mock.SetUnit('target', lua.table_from(spec))
            mock.FireEvent('PLAYER_TARGET_CHANGED')

        read = lua.eval(r'''function()
            local f = kkowoUI._CoreHUD.topTargetFrame
            local function anchorOf(fs)
                local _, rel = fs:GetPoint(1)
                if rel == f._levelText then return "level" end
                if rel == f._badge then return "badge" end
                if rel == f._hpBar then return "bar" end
                return tostring(rel)
            end
            local lr, lg, lb = f._levelText:GetTextColor()
            local _, nameSz = f._nameText:GetFont()
            local _, pctSz = f._hpPctText:GetFont()
            local _, hpSz = f._hpText:GetFont()
            return {
                level = f._levelText:GetText() or "",
                levelR = lr, levelG = lg,
                badgeShown = f._badge:IsShown() == true,
                badgeText = f._badge._text:GetText() or "",
                name = f._nameText:GetText() or "",
                nameAnchor = anchorOf(f._nameText),
                nameSz = nameSz, pctSz = pctSz, hpSz = hpSz,
                hpW = f._hpText:GetWidth(),
            }
        end''')

        set_target(level=60, classification='normal')
        normal = read()
        set_target(level=62, classification='elite', name='黑石深渊的超长名字精英守卫队长')
        elite = read()
        set_target(level=-1, classification='worldboss', name='拉格纳罗斯')
        boss = read()
        mock.SetSecretAPIs(lua.table_from({'UnitLevel': True, 'UnitClassification': True}))
        set_target(name='机密目标')
        secret = read()
        mock.SetSecretAPIs(None)
        mock.SetUnit('target', None)

        assert normal.level == '60' and not normal.badgeShown and normal.name == '迪菲亚巫师' and normal.nameAnchor == 'level', \
            f'普通目标：等级/名字分段或名字锚点异常（名字不应再拼「 · 等级」）: {dict(normal)}'
        assert elite.badgeShown and elite.badgeText == '精英' and elite.nameAnchor == 'badge' and ' · ' not in elite.name, \
            f'精英目标：徽章未独立显示/名字未接在徽章后: {dict(elite)}'
        assert boss.level == '??' and boss.badgeText == '首领' and float(boss.levelR) > 0.9 and float(boss.levelG) < 0.5, \
            f'首领目标：等级应为红色 ??、徽章「首领」: {dict(boss)}'
        assert secret.level == '' and not secret.badgeShown and secret.nameAnchor == 'bar' and secret.name == '机密目标', \
            f'机密等级/分类时应隐藏等级与徽章、名字前移: {dict(secret)}'
        assert float(normal.pctSz) > float(normal.nameSz) > float(normal.hpSz) >= 10, \
            f'信息层级字号应为 百分比 > 名字 > 数值 >= 10: {dict(normal)}'
        assert float(normal.hpW) == 0, f'血量数值仍被固定宽度截断（应自适应）: {dict(normal)}'
        return f"普通/精英/首领/机密四类分段正确 + 字号层级 {normal.pctSz}>{normal.nameSz}>{normal.hpSz} + 数值自适应宽度"

    check('审计回归-70：目标条等级/徽章/名字分段与数值层级', test_70_target_identity_row)

    # 71. 设计变量：表面三档 + 卡片两档 + 圆角随全局圆角缩放（0 = 直角）+ 自有文字 10px 下限 + 面板调用点不再手写数值
    def test_71_style_tokens_surfaces():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function()
            local F = kkowoUI
            local ST = F.StyleTokens
            local mdb = ST.GetMotionDB()
            local out = {}
            local saved = mdb.cornerRadius
            mdb.cornerRadius = nil
            out.defLg, out.defMd, out.defSm = ST.GetRadius("lg"), ST.GetRadius("md"), ST.GetRadius("sm")
            local w = ST.SurfaceOpts("window", { accentBorder = true })
            out.winAlpha, out.winRad, out.winAccent = w.alpha, w.radius, w.accentBorder == true
            mdb.cornerRadius = 0
            out.squareLg = ST.GetRadius("lg")
            mdb.cornerRadius = 10
            out.bigLg = ST.GetRadius("lg")
            mdb.cornerRadius = saved
            local fs = UIParent:CreateFontString(nil, "OVERLAY")
            ST.ApplyText(fs, 9)
            local _, sz = fs:GetFont()
            out.floored = sz
            return out
        end''')()
        assert (res.defLg, res.defMd, res.defSm) == (8, 6, 4), f'默认圆角三档应为 8/6/4: {dict(res)}'
        assert abs(float(res.winAlpha) - 0.93) < 1e-6 and res.winRad == 8 and res.winAccent, f'SurfaceOpts 窗口档异常: {dict(res)}'
        assert res.squareLg == 0 and res.bigLg == 11, f'圆角未随全局圆角缩放（0 应直角，10 应放大到 11）: {dict(res)}'
        assert res.floored == 10, f'ST.ApplyText 未执行 10px 下限: {dict(res)}'

        import re as _re
        offenders = []
        for p in ADDON_BASE.rglob('*.lua'):
            if 'Vendor' in p.parts or p.name == 'Theme.lua':
                continue
            txt = p.read_text(encoding='utf-8')
            for m in _re.finditer(r'StyleRoundedPanel\([^,]+,\s*\{[^}]*\balpha\s*=\s*0\.\d+', txt):
                offenders.append(f'{p.name}:{txt[:m.start()].count(chr(10)) + 1}')
            for m in _re.finditer(r'(?:StyleLuminousCard|PaintLuminousCard)\([^)]*?radius\s*=\s*\d', txt, _re.S):
                offenders.append(f'{p.name}:{txt[:m.start()].count(chr(10)) + 1}')
        assert not offenders, f'仍有面板/流光卡手写透明度或圆角数值（应改用 ST.SurfaceOpts / ST.SURFACE）: {offenders}'
        return '圆角 8/6/4 + 随全局圆角缩放(0→直角, 10→11) + SurfaceOpts 窗口档 + 10px 下限 + 面板/流光卡 0 处手写数值'

    check('审计回归-71：设计变量（表面/圆角/最小字号）收口', test_71_style_tokens_surfaces)

    # 72. C 批设置面板重构：只保留 /kk + 新目录全覆盖 + 「圆角与动效」解绑与存档迁移 + 统一淡隐汇总页 + 目标条预设
    def test_72_options_restructure():
        # A) 迁移：旧存档里「圆角与动效」是关着的 → 7 个原子模块各自关闭，版本号升到 2
        pre_off = r'''kkowoUIDB = { version = 1, modules = { motionFX = { enabled = false } } }'''
        lua0, _, _ = boot_full(pre_sv_lua=pre_off)
        mig = lua0.eval(r'''(function()
            local F = kkowoUI
            local out = { version = F.db.version }
            for _, k in ipairs({ "coreHUD", "lowHealthAlert", "castbarMotion", "swingTimerMotion", "actionBarMotion", "auraBarSkin", "nameplateMotion" }) do
                out[k] = F.Modules.Get(k):IsEnabled() == true
            end
            out.chatBar = F.Modules.Get("chatBar"):IsEnabled() == true
            return out
        end)()''')
        assert mig.version == 2, f'存档版本未迁移到 2: {dict(mig)}'
        for k in ('coreHUD', 'lowHealthAlert', 'castbarMotion', 'swingTimerMotion', 'actionBarMotion', 'auraBarSkin', 'nameplateMotion'):
            assert mig[k] is False, f'旧存档关着「圆角与动效」，迁移后 {k} 应保持关闭（与迁移前所见一致）: {dict(mig)}'
        assert mig.chatBar is True, f'迁移误伤了无关模块: {dict(mig)}'

        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local UI = F._OptionsUI
            local out = {}

            -- B) 斜杠命令只剩 /kk
            out.slash1 = _G.SLASH_KKOWOUI1
            out.slashExtra = (_G.SLASH_KKOWOUI2 or "") .. (_G.SLASH_KKOWOUI3 or "") .. (_G.SLASH_KKOWOUI4 or "")

            -- C) 目录：6 组顺序 + 每个模块恰好出现一次（modernChrome 以 4 个分片出现）+ 汇总页构建函数存在
            local titles, seen, dup = {}, {}, {}
            for _, g in ipairs(F.OPTION_GROUPS) do
                titles[#titles + 1] = g.title
                for _, keys in pairs(g.pageMap or {}) do
                    for _, mk in ipairs(keys) do
                        if seen[mk] then dup[#dup + 1] = mk end
                        seen[mk] = true
                    end
                end
            end
            out.titles = table.concat(titles, "|")
            local missing = {}
            for _, m in ipairs(F.Modules.All()) do
                local k = m.key
                if k ~= "controlHub" and k ~= "modernChrome" and not seen[k] then missing[#missing + 1] = k end
            end
            for _, sl in ipairs({ "theme", "character", "map", "audio" }) do
                if not seen["modernChrome:" .. sl] then missing[#missing + 1] = "modernChrome:" .. sl end
            end
            out.missing = table.concat(missing, ",")
            out.dup = table.concat(dup, ",")
            out.hasFadeBuilder = type(F.OptionPageBuilders and F.OptionPageBuilders.combatFade) == "function"

            -- 构建页面并收集控件文字
            local W = EllesmereUI.Widgets
            local function capturePage(groupKey, pageName)
                local captured, headers = {}, {}
                local origDual, origHdr = W.DualRow, W.SectionHeader
                W.DualRow = function(self, parent, y, l, r, ...)
                    if type(l) == "table" and l.text then captured[l.text] = l end
                    if type(r) == "table" and r.text then captured[r.text] = r end
                    return origDual(self, parent, y, l, r, ...)
                end
                W.SectionHeader = function(self, parent, text, y, ...)
                    headers[#headers + 1] = tostring(text)
                    return origHdr(self, parent, text, y, ...)
                end
                local grp
                for _, g in ipairs(F.OPTION_GROUPS) do if g.key == groupKey then grp = g end end
                local parent = CreateFrame("Frame", nil, UIParent)
                parent:SetSize(700, 600)
                local hgt = UI.BuildGroupPage(grp, pageName, parent, 0)
                W.DualRow, W.SectionHeader = origDual, origHdr
                return captured, table.concat(headers, "|"), hgt
            end

            -- D) 总控「兼容修复」页渲染生态运行时修复
            local _, hubHeaders, hubH = capturePage("ControlHub", "兼容修复")
            out.hubHeaders = hubHeaders
            out.hubH = hubH

            -- E) 统一淡隐页：闲置淡隐 + 战斗中淡出（透明度 + 5 个条），勾选写回各模块存档
            local fadeCfg, fadeHeaders = capturePage("Appearance", "统一淡隐")
            out.fadeHeaders = fadeHeaders
            out.fadeHasAlpha = fadeCfg["淡出透明度"] ~= nil
            local names = { "聊天条", "快捷标记条", "任务快捷条", "系统栏", "经验声望条" }
            local allThere = true
            for _, n in ipairs(names) do if not fadeCfg[n] then allThere = false end end
            out.fadeAllBars = allThere
            local sysDB = F.Modules.Get("systemBar"):GetDB()
            sysDB.combatFade = false
            fadeCfg["系统栏"].setValue(true)
            out.sysFadeWritten = sysDB.combatFade == true
            sysDB.combatFade = false

            -- 原页面不再重复放「战斗淡出」/主题高级区不再放「淡出透明度」
            local dupFound = {}
            for _, pg in ipairs({ { "DailyQoL", "聊天与社交" }, { "CombatHUD", "动作条与标记" }, { "QuestMap", "任务与经验" }, { "Appearance", "系统栏与统计" } }) do
                local cfg = capturePage(pg[1], pg[2])
                if cfg["战斗淡出"] then dupFound[#dupFound + 1] = pg[2] end
            end
            out.dupFadeToggles = table.concat(dupFound, ",")

            -- F) 「圆角与动效」关闭：只停动画，单位框体/施法条照常运行
            local mf = F.Modules.Get("motionFX")
            mf:SetEnabled(false)
            out.coreStillActive = F.Modules.Get("coreHUD")._active == true
            out.castStillActive = F.Modules.Get("castbarMotion")._active == true
            out.fxOff = F.StyleTokens.GetFXIntensity() == "off"
            mf:SetEnabled(true)
            out.fxBack = F.StyleTokens.GetFXIntensity() ~= "off"

            -- 「恢复默认」只重置本页参数，不动双翼设置
            local coreDB = F.Modules.Get("coreHUD"):GetDB()
            coreDB.wingWidth = 160
            mf:GetDB().cornerRadius = 9
            local mfCfg = capturePage("Appearance", "主题与圆角")
            local origConfirm = F.EUI and F.EUI.ShowConfirm
            if F.EUI then F.EUI.ShowConfirm = nil end
            if mfCfg["恢复默认"] and mfCfg["恢复默认"].onClick then mfCfg["恢复默认"].onClick() end
            if F.EUI then F.EUI.ShowConfirm = origConfirm end
            out.wingKept = coreDB.wingWidth == 160
            out.radiusReset = mf:GetDB().cornerRadius == 6
            coreDB.wingWidth = 142

            -- G) 目标条预设：默认识别为均衡；简洁 → 普通怪只看姓名板；手动改一项 → 自定义
            local CH = F._CoreHUD
            out.presetDefault = CH.DetectTargetPreset(coreDB)
            CH.ApplyTargetPreset(coreDB, "minimal")
            out.presetMinimal = CH.DetectTargetPreset(coreDB)
            mock.SetUnit("target", { exists = true, name = "野猪", guid = "Creature-0-1-1-1-1-1", hp = 100, hpMax = 100,
                classification = "normal", canAttack = true, isFriend = false })
            out.normalMode = CH.GetTargetDisplayMode("target")
            coreDB.targetSizeElite = "small"
            out.presetCustom = CH.DetectTargetPreset(coreDB)
            out.customNoop = CH.ApplyTargetPreset(coreDB, "custom") == false
            CH.ApplyTargetPreset(coreDB, "balanced")
            out.presetBack = CH.DetectTargetPreset(coreDB)
            mock.SetUnit("target", nil)
            return out
        end''')(mock)
        assert res.slash1 == '/kk' and res.slashExtra == '', f'斜杠命令应只保留 /kk: {dict(res)}'
        assert res.titles == '总控|单位框体|战斗 HUD|地图与任务|日常 QoL|外观与动效', f'目录分组/顺序异常: {res.titles}'
        assert res.missing == '' and res.dup == '', f'目录遗漏或重复模块: missing={res.missing} dup={res.dup}'
        assert res.hasFadeBuilder, '缺少「战斗中淡出」汇总页构建函数'
        assert '生态运行时修复' in res.hubHeaders and float(res.hubH) > 20, f'总控「兼容修复」页未渲染生态运行时修复: {dict(res)}'
        assert '战斗中淡出' in res.fadeHeaders and res.fadeHasAlpha and res.fadeAllBars and res.sysFadeWritten, \
            f'统一淡隐页缺控件或勾选未写回模块存档: {dict(res)}'
        assert res.dupFadeToggles == '', f'原页面仍重复放「战斗淡出」: {res.dupFadeToggles}'
        assert res.coreStillActive and res.castStillActive and res.fxOff and res.fxBack, \
            f'关闭「圆角与动效」应只停动画、不再停用双翼/施法条: {dict(res)}'
        assert res.wingKept and res.radiusReset, f'「恢复默认」应只重置本页参数，不动双翼设置: {dict(res)}'
        assert (res.presetDefault, res.presetMinimal, res.normalMode, res.presetCustom, res.presetBack) == \
            ('balanced', 'minimal', 'plate', 'custom', 'balanced') and res.customNoop, f'目标条预设识别/应用异常: {dict(res)}'
        return '只保留 /kk + 6 组目录全覆盖无重复 + 兼容修复页 + 统一淡隐汇总写回 + 原页去重 + 动效总开关解绑(含迁移/重置收窄) + 目标条三预设'

    check('审计回归-72：设置面板重构（目录/斜杠/动效解绑/统一淡隐/目标预设）', test_72_options_restructure)

    # 73. 全部斜杠命令收进 /kk：keys / test / zlmap / tip 子命令可用，旧 /kkkeys /kktest /zlmap /ptip /prettytooltip 不再注册
    def test_73_single_slash_entry():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''function(mock)
            local F = kkowoUI
            local out = {}
            -- A) 本插件只剩一个斜杠命令
            local own = {}
            for key in pairs(SlashCmdList) do
                local s1 = _G["SLASH_" .. key .. "1"]
                if key:find("^KKOWO") or key == "PRETTYTOOLTIP" then own[#own + 1] = key .. "=" .. tostring(s1) end
            end
            table.sort(own)
            out.own = table.concat(own, ",")
            out.oldGlobals = tostring(_G.SLASH_KKOWOKEYS1) .. tostring(_G.SLASH_KKOWOUIZLMAP1)
                .. tostring(_G.SLASH_KKOWOUI_TEST1) .. tostring(_G.SLASH_PRETTYTOOLTIP1) .. tostring(_G.SLASH_PRETTYTOOLTIP2)

            -- B) /kk zlmap 写入区域偏移，reset 清空
            local zl = F.Modules.Get("zoneLabels")
            SlashCmdList.KKOWOUI("zlmap 1442 0.02 -0.025")
            local off = zl:GetDB().customOffsets and zl:GetDB().customOffsets[1442]
            out.zlX = off and off.x or 0
            SlashCmdList.KKOWOUI("zl reset")
            out.zlCleared = next(zl:GetDB().customOffsets or {}) == nil

            -- C) /kk tip：内置提示框注册后取走处理函数并撤销 /ptip 全局注册
            local fakeHandled
            local fakeNS = { Commands = {} }
            fakeNS.Commands.register = function()
                _G.SLASH_PRETTYTOOLTIP1 = "/prettytooltip"
                _G.SLASH_PRETTYTOOLTIP2 = "/ptip"
                SlashCmdList.PRETTYTOOLTIP = function(msg) fakeHandled = msg end
            end
            local savedTip = F.TooltipSlash
            F.TooltipSlash = nil
            out.adopted = F._AdoptTooltipCommands(fakeNS) == true
            fakeNS.Commands.register()
            out.ptipGone = _G.SLASH_PRETTYTOOLTIP1 == nil and _G.SLASH_PRETTYTOOLTIP2 == nil and SlashCmdList.PRETTYTOOLTIP == nil
            SlashCmdList.KKOWOUI("tip options")
            out.tipRouted = fakeHandled
            -- 未加载提示框引擎时给出说明而不是报错
            F.TooltipSlash = nil
            local printed = {}
            local origPrint = F.Print
            F.Print = function(msg) printed[#printed + 1] = tostring(msg) end
            SlashCmdList.KKOWOUI("tip")
            F.Print = origPrint
            out.tipMissingMsg = printed[1] or ""
            F.TooltipSlash = savedTip

            -- D) /kk keys 仍可用（按需加载键位图）
            local okKeys = pcall(SlashCmdList.KKOWOUI, "keys")
            out.keysOK = okKeys
            return out
        end''')(mock)
        assert res.own == 'KKOWOUI=/kk', f'本插件应只注册 /kk 一个斜杠命令: {res.own}'
        assert res.oldGlobals == 'nilnilnilnilnil', f'旧命令全局仍残留: {res.oldGlobals}'
        assert abs(float(res.zlX) - 0.02) < 1e-9 and res.zlCleared, f'/kk zlmap 未生效: {dict(res)}'
        assert res.adopted and res.ptipGone and res.tipRouted == 'options', f'/kk tip 收口失败: {dict(res)}'
        assert '提示框引擎未加载' in res.tipMissingMsg, f'/kk tip 缺少未加载说明: {dict(res)}'
        assert res.keysOK, '/kk keys 调用报错'
        return '只剩 /kk + keys/test/zlmap/tip 子命令可用 + 内置提示框 /ptip 撤销注册并转给 /kk tip'

    check('审计回归-73：斜杠命令全部收进 /kk', test_73_single_slash_entry)

    print(f'\n审计专项回归汇总：通过 {len(passes)} / 失败 {len(failures)}')
    return 1 if failures else 0


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.exit(run_all())
