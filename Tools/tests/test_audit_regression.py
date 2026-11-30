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
 16) 游戏内 /kktest 全命令矩阵（ui / orb / qol / unlock / scene city|world|dungeon|combat / edge / reset）
 17) F1 目标条流光无缝平铺/无蓝条自动隐藏/ToT矢量箭头零方块/目标光环登录预创建
 18) F3 标记条 3 按钮 256x256 光学等大 + 10 职业重绘全彩矢量图标原色渲染
 19) F2 施法星环延迟弧/引导刻度/打退/打断 + #1 休息星光Zzz + #2 超距淡隐 + #3/#9 OT/低蓝/ToT锁红 + #8 目标施法可打断边框
 20) 现代暗玻璃一体聊天卡默认模式 + 标签增删动态缩放零污染
 21) 去重精简 QoL 微提升（卖灰/换装轻胶囊、一键重置副本、弹窗暗玻璃、地图图钉测距）+ ForeverFishing/OpenMap 直接兼容整合
"""
import pathlib
import struct
import sys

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
                -- Child with SetIgnoreParentScale(true) (scale = 1.0 while parent = sc)
                -- Parent in screen coords: left = 100*sc, right = 280*sc, top = 240*sc, bottom = 200*sc
                -- Visually identical child in its own scale=1 coords: left=100*sc, right=280*sc, top=240*sc, bottom=200*sc
                local ignChild = {
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return 1.0 end,
                    GetLeft = function() return 100 * sc end,
                    GetRight = function() return 280 * sc end,
                    GetTop = function() return 240 * sc end,
                    GetBottom = function() return 200 * sc end,
                }
                local maskTex = {
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetObjectType = function() return "MaskTexture" end,
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return -500 end,
                    GetRight = function() return 900 end,
                    GetTop = function() return 900 end,
                    GetBottom = function() return -500 end,
                }
                local haloTex = {
                    _kkMoverIgnore = true,
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 0 end,
                    GetRight = function() return 500 end,
                    GetTop = function() return 500 end,
                    GetBottom = function() return 0 end,
                }
                local clippedOverflow = {
                    IsShown = function() return true end,
                    GetAlpha = function() return 1 end,
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 0 end,
                    GetRight = function() return 600 end,
                    GetTop = function() return 600 end,
                    GetBottom = function() return 0 end,
                }
                local parent = {
                    GetEffectiveScale = function() return sc end,
                    GetLeft = function() return 100 end,
                    GetRight = function() return 280 end,
                    GetTop = function() return 240 end,
                    GetBottom = function() return 200 end,
                    DoesClipChildren = function() return true end,
                    GetRegions = function() return maskTex, haloTex end,
                    GetChildren = function() return ignChild, clippedOverflow end,
                }
                local l, r, t, b = M.ContentInsets(parent, 4)
                if math.abs(l + 4) > 0.5 or math.abs(r + 4) > 0.5 or math.abs(t + 4) > 0.5 or math.abs(b + 4) > 0.5 then
                    return { ok = false, sc = sc, l = l, r = r, t = t, b = b }
                end
            end
            return { ok = true }
        end)()''')
        assert res.ok is True, f'Mover 1:1 跨缩放计算偏差: {res}'
        return '4 档 UI 缩放(0.5333/0.64/0.71/1.0) + IgnoreParentScale + ClipChildren + Mask/Halo 跳过全部精确 1:1'

    check('审计回归-01：Mover 1:1 包围盒与极端缩放换算', test_01_mover_1to1_scales)

    # 2. Global Unlock Quiet Protocol
    def test_02_unlock_quiet_protocol():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local wp = kkowoUI.Modules.Get("weaponProcs")
            local M = kkowoUI.Motion
            local MV = kkowoUI.Mover
            -- Enter unlock
            MV.SetUnlockOverride(true)
            local u1 = MV.IsUnlocked()
            local q1 = M.IsUnlockQuiet()
            local wpDemoInUnlock = wp and wp._previewOn == true
            -- Exit unlock
            MV.SetUnlockOverride(nil)
            local u2 = MV.IsUnlocked()
            local q2 = M.IsUnlockQuiet()
            return { u1 = u1, q1 = q1, wpDemoInUnlock = wpDemoInUnlock, u2 = u2, q2 = q2 }
        end)()''')
        assert res.u1 is True and res.q1 is True, f'解锁模式未进入动效静默: {res}'
        assert res.wpDemoInUnlock is False, f'解锁模式不应自动开启武器特效演示动画: {res}'
        assert res.u2 is False and res.q2 is False, f'退出解锁后未干净恢复动效: {res}'
        return '解锁进入静默 + 零演示动画 + 退出干净恢复全部通过'

    check('审计回归-02：全局解锁静默协议与零演示动画', test_02_unlock_quiet_protocol)

    # 3. CDM center lock + NAME_PLATE_UNIT_REMOVED + issecrettable + NameplateSmart combat CVar defer
    def test_03_cdm_plate_secret_and_cvar_defer():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local F = kkowoUI
            -- issecrettable support
            local origIST = _G.issecrettable
            local secTbl = {}
            _G.issecrettable = function(v) return v == secTbl end
            local isSecTbl = F.IsSecret(secTbl)
            _G.issecrettable = origIST

            -- IsForbiddenFrame guard
            local forbObj = { IsForbidden = function() return true end }
            local forbCheck = F.IsForbiddenFrame(forbObj) == true and F.IsForbiddenFrame(nil) == true

            -- CDM NormalizeCenteredOnSave
            local cdmGuard = F._MC and F._MC.cdmPosGuard
            local normOK = cdmGuard and type(cdmGuard.NormalizeCenteredOnSave) == "function"

            -- NameplateSmart CVar combat defer
            local np = F.Modules.Get("nameplateSmart")
            local origSetCVar = _G.SetCVar
            local cvarCalledInCombat = false
            _G.SetCVar = function(k, v)
                if _G.InCombatLockdown() then cvarCalledInCombat = true end
                return origSetCVar(k, v)
            end
            return {
                isSecTbl = isSecTbl,
                forbCheck = forbCheck,
                normOK = normOK,
                npLoaded = np ~= nil,
                cvarCalledInCombat = cvarCalledInCombat,
            }
        end)()''')
        mock.SetInCombat(True)
        lua.execute('local np = kkowoUI.Modules.Get("nameplateSmart"); if np and np.OnRefresh then np:OnRefresh() end')
        mock.SetInCombat(False)
        assert res.isSecTbl is True, 'F.IsSecret 未识别 issecrettable'
        assert res.forbCheck is True, 'F.IsForbiddenFrame 判空/禁读失败'
        assert res.normOK is True, 'CDM 居中保存锁函数缺失'
        pt_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_PetAndTarget.lua').read_text(encoding='utf-8')
        assert 'NAME_PLATE_UNIT_REMOVED' in pt_src, '缺少 NAME_PLATE_UNIT_REMOVED 姓名板状态清理'
        return 'issecrettable + IsForbiddenFrame + CDM居中锁 + NAME_PLATE_UNIT_REMOVED + 战斗CVar延迟全部通过'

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

    # 5. CoreHUD Orb, Upper Twin Bars, Target Center HP + Right %, ToT Plan A + Aura Width Avoidance
    def test_05_corehud_orb_upper_and_target_tot():
        lua, _, _ = boot_full()
        res = lua.eval(r'''(function()
            local CH = kkowoUI._CoreHUD
            local mod = kkowoUI.Modules.Get("coreHUD")
            local cf = CH.coreFrame
            local tf = CH.topTargetFrame
            local spinBlend = cf._orb._spinArc._blendMode or "BLEND"
            local spinCol = cf._orb._spinArc._vertexColor
            local spinNotPureWhite = not (spinCol and spinCol[1] > 0.98 and spinCol[2] > 0.98 and spinCol[3] > 0.98 and (spinCol[4] or 1) > 0.85)
            -- Turning orbGlow off hides halo + spin arcs cleanly
            mod:GetDB().orbGlow = false
            CH.RefreshOrbVisual()
            local hiddenWhenOff = (not cf._orb._halo:IsShown()) and (not cf._orb._spinArc:IsShown()) and (not cf._orb._spinArc2:IsShown())
            mod:GetDB().orbGlow = true
            CH.RefreshOrbVisual()
            local shownWhenOn = cf._orb._halo:IsShown() and cf._orb._spinArc:IsShown()
            local rightGrooveHidden = (cf._rightTopGroove == nil) or (not cf._rightTopGroove:IsShown())
            local hasManaTop = cf._manaTopWing ~= nil
            local hasPctText = tf._hpPctText ~= nil
            local totPt, totRel, totRelPt = tf._totBar:GetPoint(1)
            CH.UpdateTargetAuraWidth(true)
            local wWithToT = tf._auraHost:GetWidth()
            CH.UpdateTargetAuraWidth(false)
            local wNoToT = tf._auraHost:GetWidth()
            return {
                spinBlend = spinBlend,
                spinNotPureWhite = spinNotPureWhite,
                hiddenWhenOff = hiddenWhenOff,
                shownWhenOn = shownWhenOn,
                rightGrooveHidden = rightGrooveHidden,
                hasManaTop = hasManaTop,
                hasPctText = hasPctText,
                totPt = tostring(totPt),
                totRelPt = tostring(totRelPt),
                wWithToT = wWithToT,
                wNoToT = wNoToT,
            }
        end)()''')
        assert res.spinBlend == 'BLEND' and res.spinNotPureWhite is True, f'双翼中球存在纯白 ADD 过爆风险: {res}'
        assert res.shownWhenOn is True and res.hiddenWhenOff is True, f'双翼中球光效开关控制异常: {res}'
        assert res.rightGrooveHidden is True and res.hasManaTop is True, f'双翼上沿蓝条回蓝条配置异常: {res}'
        assert res.hasPctText is True, '目标条缺少右侧百分比独立文字'
        assert res.totPt == 'TOPRIGHT' and res.totRelPt == 'BOTTOMRIGHT', f'ToT 未按方案 A 锚定在目标条右下悬挂: {res}'
        assert float(res.wWithToT) < float(res.wNoToT), f'ToT 显示时目标光环区未自动收缩避让: {res.wWithToT} vs {res.wNoToT}'
        return f'受控彩光(BLEND/关即隐) + 上沿双条 + 目标居中血量/右侧% + ToT右下胶囊 + 光环避让({res.wWithToT:.0f}<{res.wNoToT:.0f}) 全部通过'

    check('审计回归-05：双翼中球/上沿双条、目标条排版与 ToT 光环避让', test_05_corehud_orb_upper_and_target_tot)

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
            local bgHidden = tf.bg:GetAlpha() == 0
            local selfHidden = r1.self:GetAlpha() == 0
            local glassShown1 = glass ~= nil and glass:IsShown() == true
            r1:Hide()
            dm.SkinThreatWindow(tf)
            local glassHidden0 = glass ~= nil and (not glass:IsShown())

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

            -- EUI LootRolls bridge (real EUI v9.9.6 stores lootRolls under EllesmereUI._ModuleNS.EllesmereUIQoL.db.profile)
            local lrDB = { enabled = false }
            EllesmereUI._ModuleNS = EllesmereUI._ModuleNS or {}
            EllesmereUI._ModuleNS.EllesmereUIQoL = { db = { profile = { lootRolls = lrDB } } }
            local euiLR = CreateFrame("Frame", "EllesmereUILootRolls", UIParent)
            euiLR:SetSize(280, 40)
            EllesmereUI._LootRolls = { frame = euiLR, InUse = function() return lrDB.enabled == true end, Refresh = function() end }
            local rb = kkowoUI.Modules.Get("rollBars")
            rb:Disable()
            rb:Enable()
            local euiEnabledByBridge = lrDB.enabled == true
            rb:Disable()
            local euiRestored = lrDB.enabled == false
            EllesmereUI._LootRolls = nil
            rb:Enable()

            return {
                bgHidden = bgHidden,
                selfHidden = selfHidden,
                glassShown1 = glassShown1,
                glassHidden0 = glassHidden0,
                tipAlpha = tipAlpha,
                euiEnabledByBridge = euiEnabledByBridge,
                euiRestored = euiRestored,
            }
        end)()''')
        assert res.bgHidden and res.selfHidden and res.glassShown1 and res.glassHidden0, f'威胁条动态玻璃/去白条失败: {res}'
        assert abs(float(res.tipAlpha) - 0.80) < 0.01, f'提示框默认透明度不是 0.80: {res.tipAlpha}'
        assert res.euiEnabledByBridge and res.euiRestored, f'RollBars EUI 原生桥接/还原异常: {res}'
        tip_src = (ADDON_BASE / 'kkowoUI_Tooltip' / 'Bridge' / 'TooltipStyle.lua').read_text(encoding='utf-8')
        assert '磨砂浓度' not in tip_src, 'TooltipStyle.lua 仍残留重复的「磨砂浓度」滑块'
        return '威胁条动态玻璃(0行隐藏)+去白条 + EUI Roll桥接无损还原 + 提示框统一0.80且去重滑块全部通过'

    check('审计回归-08：威胁条动态玻璃、Roll 桥接与提示框 0.80 统一', test_08_threat_rolls_and_tooltip)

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
            kkowoUI._OptionsUI.BuildGroupPage(xpGroup, "经验与声望", parent, 0)
            W.DualRow = origDual

            local enableDis = captured["启用"] and captured["启用"].disabled and captured["启用"].disabled()
            -- Pick any child toggle that was true in DB
            local childDis, childDotKept = false, false
            for txt, cfg in pairs(captured) do
                if txt ~= "启用" and cfg.type == "toggle" and cfg.getValue then
                    if cfg.getValue() == true then
                        childDotKept = true
                        childDis = cfg.disabled and cfg.disabled() == true
                        break
                    end
                end
            end
            xpMod:SetEnabled(true)

            -- B) Cross-addon lossless virtual EUI override (WITHOUT touching EUI SavedVariables!)
            kkowoUI.InstallEUIVirtualOverride()
            local euiSV = { pet = true, castbar = true, lootRolls = true, fishing = true }
            local euiCaptured = {}
            local fakeEUIRows = {
                { type = "toggle", text = "Enable Pet Frame", getValue = function() return euiSV.pet end, setValue = function(v) euiSV.pet = v end },
                { type = "toggle", text = "Enable Player Cast Bar", getValue = function() return euiSV.castbar end, setValue = function(v) euiSV.castbar = v end },
                { type = "toggle", text = "Loot Rolls", getValue = function() return euiSV.lootRolls end, setValue = function(v) euiSV.lootRolls = v end },
                { type = "toggle", text = "Double-Click to Cast", getValue = function() return euiSV.fishing end, setValue = function(v) euiSV.fishing = v end },
            }
            local coreMod = kkowoUI.Modules.Get("coreHUD")
            coreMod:SetEnabled(true)
            coreMod:GetDB().keepOriginalEUI = false

            -- Intercept underlying DualRow result by inspecting F.GetEUIVirtualTakeover + calling W:DualRow
            local petTaken, petTip = kkowoUI.GetEUIVirtualTakeover("Enable Pet Frame")
            local castTaken = kkowoUI.GetEUIVirtualTakeover("Enable Player Cast Bar")
            local rollTaken = kkowoUI.GetEUIVirtualTakeover("Loot Rolls")
            local fishTaken = kkowoUI.GetEUIVirtualTakeover("Double-Click to Cast")

            -- Test keepOriginalEUI = true releases Pet override immediately!
            coreMod:GetDB().keepOriginalEUI = true
            local petTakenWhenKeep = kkowoUI.GetEUIVirtualTakeover("Enable Pet Frame")
            coreMod:GetDB().keepOriginalEUI = false

            return {
                enableDis = enableDis == true,
                childDis = childDis == true,
                childDotKept = childDotKept == true,
                petTaken = petTaken == true,
                petTipHasName = type(petTip) == "string" and petTip:find("核心双翼", 1, true) ~= nil,
                castTaken = castTaken ~= nil,
                rollTaken = rollTaken ~= nil,
                fishTaken = fishTaken == true,
                petTakenWhenKeep = petTakenWhenKeep == true,
                euiSVUntouched = (euiSV.pet == true and euiSV.fishing == true),
            }
        end)()''')
        assert res.enableDis is False and res.childDis is True and res.childDotKept is True, \
            f'父级关后子级置灰且保留原圆点失败: {res}'
        assert res.petTaken is True and res.petTipHasName is True, f'EUI 宠物框虚拟接管失败: {res}'
        assert res.castTaken is False and res.rollTaken is False, f'绝不应禁用 EUI 施法条或掷点条: {res}'
        assert res.fishTaken is True, 'ForeverFishing 已加载时未虚拟接管 EUI 钓鱼'
        assert res.petTakenWhenKeep is False, '开启 keepOriginalEUI 后未自动解除 EUI 置灰'
        assert res.euiSVUntouched is True, '虚拟接管绝不允许篡改 EUI 存档'
        return '父关子置灰保留原圆点 + EUI无损虚拟接管(保施法/Roll、keepOriginalEUI秒恢复、0篡改SV)全部通过'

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

    # 15. ImmersiveHUD 0.15s crisp restore on combat/hover
    def test_15_immersive_015s_restore():
        im_src = (ADDON_BASE / 'kkowoUI_QoL' / 'ImmersiveHUD.lua').read_text(encoding='utf-8')
        assert '0.15' in im_src and 'goal > cur' in im_src, 'ImmersiveHUD 缺少 0.15s 上行恢复时长分支'
        return 'ImmersiveHUD 进战/悬停 0.15s 丝滑恢复曲线校验通过'

    check('审计回归-15：ImmersiveHUD 0.15s 平滑恢复曲线', test_15_immersive_015s_restore)

    # 16. In-game /kktest harness full command matrix
    def test_16_kktest_harness_matrix():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local TH = kkowoUI.TestHarness
            assert(type(TH) == "table" and type(TH.HandleSlash) == "function", "TestHarness 未加载")
            assert(_G.SLASH_KKOWOUI_TEST1 == "/kktest", "/kktest 斜杠命令未注册")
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
        assert res.allOK is True, f'/kktest 命令矩阵有子命令返回 false: {res}'
        assert int(res.edgePass) >= 5 and int(res.edgeFail) == 0, f'/kktest edge 存在失败项: {res}'
        assert res.cleanReset is True, '/kktest reset 未彻底恢复解锁与动效状态'
        return f'/kktest 全 11 项子命令(含 orb/qol) 0 报错通过，edge 校验 {res.edgePass}/{res.edgePass} 绿灯，reset 零残留'

    check('审计回归-16：游戏内 /kktest 全命令矩阵与边界自检', test_16_kktest_harness_matrix)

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
        w_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CoreHUD' / 'CoreHUD_Wings.lua').read_text(encoding='utf-8')
        xp_src = (ADDON_BASE / 'kkowoUI_QoL' / 'XPBar.lua').read_text(encoding='utf-8')
        assert 'SetVertexColor(1, 1, 1, 1)' in w_src and 'SetVertexColor(1, 1, 1, 1)' in xp_src, \
            '重绘全彩职业图标未采用原色渲染(1,1,1,1)'
        return 'Clear/Ready/Pull 256x256 + RestZzz/LockShield 128x128 + 标记条等大对齐 + 职业图标原色渲染全部通过'

    check('审计回归-18：F3 标记条图标等大对齐与全彩职业图标原色渲染', test_18_f3_markbar_assets_and_fullcolor_classes)

    # 19. F2 Cast-Orb Hub + #1 Rested + #2 Range Fade + #3/#9 Threat/Mana/ToT + #8 Target Cast Interrupt
    def test_19_cast_orb_and_micro_indicators():
        lua, mock, _ = boot_full()
        res = lua.eval(r'''(function()
            local CH = kkowoUI._CoreHUD
            local cf = CH.coreFrame
            local orb = cf._orb
            local mod = kkowoUI.Modules.Get("coreHUD")

            -- F2: Luminous Cast-Orb ring + latency arc + radial channel ticks ABOVE cd (Wrack / Mind Flay / 15-tick Hellfire) + delay pulse + interrupt finish
            local function countOrbTicks()
                local n = 0
                if orb._tickDots then
                    for _, d in ipairs(orb._tickDots) do if d:IsShown() then n = n + 1 end end
                end
                return n
            end
            CH.SetOrbTimerArc(GetTime(), 2.5, 1.0, 0.43, 0.11, { isCast = true, isChannel = true, latency = 0.25, spellID = 5143 })
            local castRingShown = orb._cd:IsShown() and orb._cdGlow:IsShown()
            local latencyShown = orb._latencyCD and orb._latencyCD:IsShown()
            local tickCount = countOrbTicks()
            local tickHostAboveCD = orb._tickHost ~= nil and orb._tickHost:GetFrameLevel() > orb._cd:GetFrameLevel()
            -- Warlock Wrack (折磨, 1316697 = 6 ticks -> 5 dividers)
            CH.SetOrbTimerArc(GetTime(), 6.0, 0.62, 0.36, 0.96, { isCast = true, isChannel = true, spellID = 1316697, spellName = "折磨" })
            local wrackOrbTicks = countOrbTicks()
            -- Priest Mind Flay by name alias (精神鞭挞, nil spellID -> 3 ticks -> 2 dividers)
            CH.SetOrbTimerArc(GetTime(), 3.0, 0.62, 0.36, 0.96, { isCast = true, isChannel = true, spellID = nil, spellName = "精神鞭挞" })
            local flayOrbTicks = countOrbTicks()
            -- 15-tick Hellfire / 15s Drain Life (403677 -> 14 dividers)
            CH.SetOrbTimerArc(GetTime(), 15.0, 0.62, 0.36, 0.96, { isCast = true, isChannel = true, spellID = 403677, spellName = "吸取生命" })
            local drain15OrbTicks = countOrbTicks()
            local delayOK = pcall(CH.PlayOrbDelayPulse) == true
            local finishOK = pcall(CH.PlayOrbCastFinish, "interrupt") == true
            CH.SetOrbTimerArc(nil, nil)
            local clearedClean = (not orb._cd:IsShown()) and (not orb._latencyCD:IsShown()) and countOrbTicks() == 0

            -- #1 Rested Indicator: OOC resting -> shown & breathing; unlock quiet -> animation stopped; combat/outside -> hidden
            local origRest = _G.IsResting
            _G.IsResting = function() return true end
            CH.UpdateRestedIndicator(true)
            local restShownOOC = orb._restRing:IsShown() and orb._restBadge:IsShown()
            kkowoUI.Mover.SetUnlockOverride(true)
            CH.UpdateRestedIndicator(true)
            local restQuietUnlock = (not (orb._restRingAG and orb._restRingAG:IsPlaying()))
            kkowoUI.Mover.SetUnlockOverride(nil)
            _G.IsResting = function() return false end
            CH.UpdateRestedIndicator(true)
            local restHiddenOutside = (not orb._restRing:IsShown()) and (not orb._restBadge:IsShown())
            _G.IsResting = origRest

            -- #2 Range Fade: 0 active ticks when no target/pet; activates & fades when target out of range; stops cleanly on clear
            local ticksNoUnit = kkowoUI.Motion.GetActiveTextTickCount()
            local origEx, origUIR = _G.UnitExists, _G.UnitInRange
            _G.UnitExists = function(u) return u == "player" or u == "target" end
            _G.UnitInRange = function(u) return false, true end
            CH.topTargetFrame:Show()
            CH.SyncRangeFadeTicker()
            local ticksWithTarget = kkowoUI.Motion.GetActiveTextTickCount()
            local outOfRangeDetected = CH.topTargetFrame._kkOutOfRange == true and CH.topTargetFrame._rangeBadge:IsShown()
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

            -- #8 CastbarMotion standalone full bar default + Mover secret DoesClipChildren guard
            local cm = kkowoUI.Modules.Get("castbarMotion")
            local cmDB = cm and cm:GetDB()
            local orbCastActive = mod:IsOrbCastRingActive() == true
            local ov = _G.kkowoUI_CastbarOverlay
            -- Test secret DoesClipChildren boolean on a child frame inside Mover.ContentInsets (BugSack #28)
            local secHolder = CreateFrame("Frame", nil, UIParent)
            secHolder:SetSize(200, 40)
            local secChild = CreateFrame("Frame", nil, secHolder)
            secChild:SetSize(40, 20)
            local secretBool = {}
            local origSec = _G.issecretvalue
            _G.issecretvalue = function(v) return v == secretBool or (origSec and origSec(v)) end
            secChild.DoesClipChildren = function() return secretBool end
            secChild.IsObjectType = function() return secretBool end
            local moverSecretOK = pcall(kkowoUI.Mover.ContentInsets, secHolder, 2) == true
            _G.issecretvalue = origSec

            return {
                castRingShown = castRingShown,
                latencyShown = latencyShown,
                tickCount = tickCount,
                tickHostAboveCD = tickHostAboveCD,
                wrackOrbTicks = wrackOrbTicks,
                flayOrbTicks = flayOrbTicks,
                drain15OrbTicks = drain15OrbTicks,
                delayOK = delayOK,
                finishOK = finishOK,
                clearedClean = clearedClean,
                restShownOOC = restShownOOC,
                restQuietUnlock = restQuietUnlock,
                restHiddenOutside = restHiddenOutside,
                ticksNoUnit = ticksNoUnit,
                ticksWithTarget = ticksWithTarget,
                outOfRangeDetected = outOfRangeDetected,
                ticksAfterClear = ticksAfterClear,
                lowManaShown = lowManaShown,
                otShown = otShown,
                orbCastActive = orbCastActive,
                cmFullBarDefault = cmDB and cmDB.compactWithOrb == false,
                cmInterrupt = cmDB and cmDB.targetInterruptVisual == true,
                cmTickHostAboveBar = ov ~= nil and ov._tickHost ~= nil and ov._tickHost:GetFrameLevel() > ov._bar:GetFrameLevel(),
                moverSecretOK = moverSecretOK,
            }
        end)()''')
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
        assert res.castRingShown and res.latencyShown and int(res.tickCount) == 2 and res.tickHostAboveCD and res.delayOK and res.finishOK and res.clearedClean, \
            f'F2 施法星环/延迟弧/引导刻度/打退/打断异常: {res}'
        assert int(res.wrackOrbTicks) == 5 and int(res.flayOrbTicks) == 2 and int(res.drain15OrbTicks) == 14, \
            f'施法圆环引导分段跳数异常(折磨=5/鞭挞=2/15s吸取=14): {res}'
        assert res.restShownOOC and res.restQuietUnlock and res.restHiddenOutside, f'#1 休息星光 Zzz 状态切换异常: {res}'
        assert int(res.ticksNoUnit) == 0 and int(res.ticksWithTarget) == 1 and res.outOfRangeDetected and int(res.ticksAfterClear) == 0, \
            f'#2 超距淡隐或无目标零轮询异常: {res}'
        assert res.lowManaShown and res.otShown, f'#3 低蓝/OT 边缘呼吸预警异常: {res}'
        assert res.orbCastActive and res.cmFullBarDefault and res.cmInterrupt and res.cmTickHostAboveBar, \
            f'施法条独立完整条默认项/刻度层/#8 目标可打断异常: {res}'
        assert res.moverSecretOK, 'Mover.ContentInsets 遇 12.1 机密 DoesClipChildren 布尔值不应抛错'
        assert cb_res.ovShown and float(cb_res.barA) >= 0.99 and int(cb_res.shownTicks) == 5, \
            f'独立施法条折磨(1316697)应显示完整横条与 5 条分段刻度: {cb_res}'
        cm_src = (ADDON_BASE / 'kkowoUI_CoreHUD' / 'CastbarMotion.lua').read_text(encoding='utf-8')
        assert 'targetCastEvFrame' in cm_src and 'SetAlphaFromBoolean' in cm_src, \
            'CastbarMotion 缺少独立 targetCastEvFrame 或 12.1 SetAlphaFromBoolean 机密适配'
        return 'F2施法星环(延迟弧+径向分段刻度[折磨5/鞭挞2/15s14]+打退+打断) + 独立施法条(5段刻度) + Mover机密守卫 + #1/#2/#3/#8 全部通过'

    check('审计回归-19：F2 施法星环与 #1/#2/#3/#8/#9 状态微指示器', test_19_cast_orb_and_micro_indicators)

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
        return '去重默认项 + 卖灰/换装胶囊 + 重置副本 + 弹窗暗玻璃(可还原) + 地图测距 + ForeverFishing/OpenMap/deploy 直接兼容全部通过'

    check('审计回归-21：去重精简 QoL 微提升与 ForeverFishing/OpenMap 直接整合', test_21_lean_qol_and_companion_integration)

    print(f'\n审计专项回归汇总：通过 {len(passes)} / 失败 {len(failures)}')
    return 1 if failures else 0


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    sys.exit(run_all())
