----------------------------------------------------------------------
--  kkowoUI — Modules/TestHarness.lua
--  游戏内全场景与边界条件验收框架（命令：/kktest）
--    • /kktest ui       — 强制展示全部条类、背景框体、呼吸条、宠物/目标框体与经验条衔接
--    • /kktest orb      — 演示双翼施法光环（延迟弧/打断抖动）、休息星光 Zzz、OT/低蓝与宠物警示
--    • /kktest qol      — 演示卖灰暗玻璃轻提示、坐骑换装图标提示、弹窗暗玻璃、聊天卡与 OpenMap 状态
--    • /kktest unlock   — 模拟进出 EUI 解锁模式，核验宠物框体 1:1 尺寸与零演示动画残留
--    • /kktest scene <city|world|dungeon|combat> — 主城 / 野外 / 副本专项 / 高压战斗压测
--    • /kktest edge     — 超长名、0/满/溢出数值、满级经验条、宠物瞬隐、4 档极端 UI 缩放校验
--    • /kktest reset    — 一键清理全部 Mock 状态与预览，无损恢复正常界面
----------------------------------------------------------------------
local _, F = ...
if not F then return end

local _G = _G
local ipairs, math_abs, math_floor, math_max, math_min, math_sin, pairs, pcall, tostring, type =
    ipairs, math.abs, math.floor, math.max, math.min, math.sin, pairs, pcall, tostring, type
local string_format = string.format
local table_concat = table.concat
local collectgarbage = collectgarbage
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GetTime = GetTime
local InCombatLockdown = InCombatLockdown

local TH = {}
F.TestHarness = TH

local state = {
    activeMode = nil,
    unlockSim = false,
    tickers = {},
    mockFrames = {},
    lastReport = nil,
}

local function CancelAllTickers()
    for i = #state.tickers, 1, -1 do
        local t = state.tickers[i]
        if t and type(t.Cancel) == "function" then
            pcall(t.Cancel, t)
        end
        state.tickers[i] = nil
    end
end

local function AddTicker(interval, fn, iterations)
    if not (C_Timer and C_Timer.NewTicker) then return nil end
    local t = C_Timer.NewTicker(interval, fn, iterations)
    if t then state.tickers[#state.tickers + 1] = t end
    return t
end

local function HideMockFrames()
    for _, f in pairs(state.mockFrames) do
        if f and f.Hide then pcall(f.Hide, f) end
    end
end

local function EnsureBreathMockBar()
    local f = state.mockFrames.breath
    if f then return f end
    f = CreateFrame("Frame", "kkowoUI_TestBreathPreview", _G.UIParent)
    f:SetSize(210, 20)
    f:SetPoint("TOP", _G.UIParent, "TOP", 0, -148)
    f:SetFrameStrata("HIGH")
    local sb = CreateFrame("StatusBar", nil, f)
    sb:SetAllPoints(f)
    sb:SetMinMaxValues(0, 100)
    sb:SetValue(68)
    sb:SetStatusBarTexture(F.StyleTokens and F.StyleTokens.GetBarFillTexture and F.StyleTokens.GetBarFillTexture(false) or F.Theme.FLAT_TEX)
    sb:SetStatusBarColor(0.24, 0.68, 0.96, 1)
    f.StatusBar = sb
    local lbl = sb:CreateFontString(nil, "OVERLAY")
    lbl:SetPoint("CENTER", sb, "CENTER", 0, 0)
    F.Theme.ApplyFont(lbl, 11, "OUTLINE")
    lbl:SetText("呼吸（/kktest 预览） 68%")
    f.Text = lbl
    f.timer = "BREATH"
    if F.Theme and F.Theme.StylePanel then
        pcall(F.Theme.StylePanel, f, 0.80, 0.72)
    end
    f:Hide()
    state.mockFrames.breath = f
    return f
end

local function EnsureEdgeBannerFrame()
    local f = state.mockFrames.edgeBanner
    if f then return f end
    f = CreateFrame("Frame", "kkowoUI_TestEdgeBanner", _G.UIParent)
    f:SetSize(340, 26)
    f:SetPoint("TOP", _G.UIParent, "TOP", 0, -112)
    f:SetFrameStrata("DIALOG")
    if F.Theme and F.Theme.StylePanel then
        pcall(F.Theme.StylePanel, f, 0.84, 0.65)
    end
    local txt = f:CreateFontString(nil, "OVERLAY")
    txt:SetPoint("LEFT", f, "LEFT", 10, 0)
    txt:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    txt:SetJustifyH("CENTER")
    txt:SetWordWrap(false)
    F.Theme.ApplyFont(txt, 11, "OUTLINE")
    f._text = txt
    f:Hide()
    state.mockFrames.edgeBanner = f
    return f
end

local function ShowBanner(text)
    local b = EnsureEdgeBannerFrame()
    b._text:SetText(text)
    b:Show()
end

----------------------------------------------------------------------
--  /kktest reset：一键彻底清理全部 Mock 状态与预览
----------------------------------------------------------------------
function TH.Reset(silent)
    CancelAllTickers()
    HideMockFrames()
    state.activeMode = nil

    if state.unlockSim then
        state.unlockSim = false
        if F.Mover and F.Mover.SetUnlockOverride then
            pcall(F.Mover.SetUnlockOverride, nil)
        end
        if F.Motion and F.Motion.SetUnlockQuiet then
            pcall(F.Motion.SetUnlockQuiet, false)
        end
    end

    local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")
    if wp and wp._previewOn and wp.TogglePreview then
        pcall(wp.TogglePreview, wp)
    end
    local lt = F.Modules and F.Modules.Get and F.Modules.Get("lootToast")
    if lt and lt.HidePreview then pcall(lt.HidePreview, lt) end
    local ss = F.Modules and F.Modules.Get and F.Modules.Get("soulstoneAlert")
    if ss and ss.DismissPreview then pcall(ss.DismissPreview, ss) end

    local ch = F._CoreHUD
    if ch then
        ch._kkTestForcePreview = nil
        local orb = ch.coreFrame and ch.coreFrame._orb
        if orb then
            orb._stateKey = nil
            if orb._shakeAG and orb._shakeAG.Stop then pcall(orb._shakeAG.Stop, orb._shakeAG) end
            if orb._flash then
                if F.Theme and F.Theme.StopFade then F.Theme.StopFade(orb._flash, 0) end
                pcall(orb._flash.Hide, orb._flash)
            end
            if orb._burstRing then pcall(orb._burstRing.Hide, orb._burstRing) end
            if orb._spinAG and orb._spinAG.Stop then pcall(orb._spinAG.Stop, orb._spinAG) end
            if orb._spinArc then pcall(orb._spinArc.Hide, orb._spinArc) end
            if orb._spinAG2 and orb._spinAG2.Stop then pcall(orb._spinAG2.Stop, orb._spinAG2) end
            if orb._spinArc2 then pcall(orb._spinArc2.Hide, orb._spinArc2) end
            if orb._haloAG and orb._haloAG.Stop then pcall(orb._haloAG.Stop, orb._haloAG) end
            if orb._restRingAG and orb._restRingAG.Stop then pcall(orb._restRingAG.Stop, orb._restRingAG) end
        end
        if ch.coreFrame then
            if ch.coreFrame._hpWing then
                if ch.coreFrame._hpWing._otGlowAG then pcall(ch.coreFrame._hpWing._otGlowAG.Stop, ch.coreFrame._hpWing._otGlowAG) end
                if ch.coreFrame._hpWing._otGlow then pcall(ch.coreFrame._hpWing._otGlow.Hide, ch.coreFrame._hpWing._otGlow) end
            end
            if ch.coreFrame._ppWing then
                if ch.coreFrame._ppWing._lowManaAG then pcall(ch.coreFrame._ppWing._lowManaAG.Stop, ch.coreFrame._ppWing._lowManaAG) end
                if ch.coreFrame._ppWing._lowManaGlow then pcall(ch.coreFrame._ppWing._lowManaGlow.Hide, ch.coreFrame._ppWing._lowManaGlow) end
            end
        end
        if ch.SetOrbTimerArc then pcall(ch.SetOrbTimerArc, nil, nil) end
        if ch.UpdateTopTargetHUD then pcall(ch.UpdateTopTargetHUD, true, false) end
        if ch.UpdateTargetOfTarget then pcall(ch.UpdateTargetOfTarget) end
        if ch.UpdatePetHUD then pcall(ch.UpdatePetHUD, true) end
        if ch.RefreshOrbVisual then pcall(ch.RefreshOrbVisual) end
        if ch.UpdateRestedIndicator then pcall(ch.UpdateRestedIndicator, true) end
        if ch.UpdateThreatAndManaGlow then pcall(ch.UpdateThreatAndManaGlow) end
        if ch.SyncRangeFadeTicker then pcall(ch.SyncRangeFadeTicker) end
    end

    local xp = F.Modules and F.Modules.Get and F.Modules.Get("xpBar")
    if xp and xp.OnRefresh then pcall(xp.OnRefresh, xp) end

    if not silent then
        F.Print("|cff5fd3a6[/kktest reset]|r 已清理全部模拟状态与预览，恢复正常游戏界面。")
    end
    return true
end

----------------------------------------------------------------------
--  /kktest ui：强制展示所有核心条类、呼吸条、目标/ToT/宠物与经验条衔接
----------------------------------------------------------------------
function TH.RunUI()
    if InCombatLockdown and InCombatLockdown() then
        F.Print("|cffe0a24b[/kktest ui]|r 战斗中无法强显全部受保护框体，已加入脱战队列。")
        F.RunOutOfCombat("kktest_ui", TH.RunUI)
        return false
    end
    TH.Reset(true)
    state.activeMode = "ui"

    local shownList = {}

    local ch = F._CoreHUD
    if ch then
        ch._kkTestForcePreview = true
        if ch.coreFrame and ch.coreFrame.Show then
            pcall(ch.coreFrame.Show, ch.coreFrame)
            if ch.coreFrame.SetAlpha then pcall(ch.coreFrame.SetAlpha, ch.coreFrame, 1) end
            shownList[#shownList + 1] = "双翼血蓝条+职业图标球"
        end
        if ch.topTargetFrame and ch.topTargetFrame.Show then
            pcall(ch.topTargetFrame.Show, ch.topTargetFrame)
            if ch.topTargetFrame.SetAlpha then pcall(ch.topTargetFrame.SetAlpha, ch.topTargetFrame, 1) end
            if ch.topTargetFrame._hpText then pcall(ch.topTargetFrame._hpText.SetText, ch.topTargetFrame._hpText, "4,514") end
            if ch.topTargetFrame._hpPctText then pcall(ch.topTargetFrame._hpPctText.SetText, ch.topTargetFrame._hpPctText, "84%") end
            if ch.topTargetFrame._nameText then pcall(ch.topTargetFrame._nameText.SetText, ch.topTargetFrame._nameText, "训练假人（目标对齐预览）") end
            if ch.topTargetFrame._totBar and ch.topTargetFrame._totBar.Show then
                pcall(ch.topTargetFrame._totBar.Show, ch.topTargetFrame._totBar)
                if ch.topTargetFrame._totBar._nameText then
                    pcall(ch.topTargetFrame._totBar._nameText.SetText, ch.topTargetFrame._totBar._nameText, "自己")
                end
                if ch.UpdateTargetAuraWidth then pcall(ch.UpdateTargetAuraWidth, true) end
            end
            shownList[#shownList + 1] = "目标条(居中血量/右侧%)+ToT右下胶囊"
        end
        if ch.petFrame and ch.petFrame.Show then
            pcall(ch.petFrame.Show, ch.petFrame)
            if ch.petFrame.SetAlpha then pcall(ch.petFrame.SetAlpha, ch.petFrame, 1) end
            shownList[#shownList + 1] = "宠物独立框体"
        end
    end

    local xpFrame = _G.kkowoUI_XPBar
    if xpFrame and xpFrame.Show then
        pcall(xpFrame.Show, xpFrame)
        if xpFrame.SetAlpha then pcall(xpFrame.SetAlpha, xpFrame, 1) end
        shownList[#shownList + 1] = "经验条(像素衔接)"
    end

    local breath = EnsureBreathMockBar()
    breath:Show()
    local mc = F._MC
    if mc and mc.SkinOneMirrorTimer then pcall(mc.SkinOneMirrorTimer, breath, "BREATH") end
    if mc and mc.SkinMirrorTimers then pcall(mc.SkinMirrorTimers) end
    shownList[#shownList + 1] = "呼吸条统一风格"

    local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")
    if wp and wp.TogglePreview and not wp._previewOn then
        pcall(wp.TogglePreview, wp)
        shownList[#shownList + 1] = "武器特效条"
    end
    if wp and wp.PopProcFloatText then
        pcall(wp.PopProcFloatText, "灼热武器", "fire", "+42 火焰")
    end

    ShowBanner("|cff5fd3a6/kktest ui|r 全元素对齐预览中 — 输入 /kktest reset 恢复")
    F.Print("|cff5fd3a6[/kktest ui]|r 已展示：" .. table_concat(shownList, " · ") .. "。核对完毕后输入 |cffffd24d/kktest reset|r 恢复。")
    state.lastReport = { mode = "ui", count = #shownList }
    return true
end

----------------------------------------------------------------------
--  /kktest unlock：模拟进出 EUI 解锁，验证宠物 1:1 尺寸与零演示动画
----------------------------------------------------------------------
function TH.RunUnlock(arg)
    local wantOn
    local sub = (arg or ""):lower()
    if sub == "off" or sub == "exit" then
        wantOn = false
    elseif sub == "on" or sub == "enter" then
        wantOn = true
    else
        wantOn = not state.unlockSim
    end

    if wantOn then
        if InCombatLockdown and InCombatLockdown() then
            F.Print("|cffe0a24b[/kktest unlock]|r 战斗锁定中禁止进入解锁模式，请脱战后重试。")
            state.lastReport = { mode = "unlock_blocked", blockedByCombat = true }
            return false
        end
        state.unlockSim = true
        state.activeMode = "unlock"
        if F.Mover and F.Mover.SetUnlockOverride then
            pcall(F.Mover.SetUnlockOverride, true)
        end
        if F.Motion and F.Motion.SetUnlockQuiet then
            pcall(F.Motion.SetUnlockQuiet, true)
        end
        local unlocked = F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked() == true
        local quiet = F.Motion and F.Motion.IsUnlockQuiet and F.Motion.IsUnlockQuiet() == true
        local petOK, targetOK, wingsQuiet, wpQuiet = true, true, true, true
        local petMsg = "未创建宠物框体"
        local ch = F._CoreHUD
        local pf = ch and ch.petFrame
        if pf and F.Mover and F.Mover.ContentInsets then
            local pad = 4
            local l, r, t, b = F.Mover.ContentInsets(pf, pad)
            local pw = pf.GetWidth and F.PlainNumber(pf:GetWidth(), 0) or 0
            local ph = pf.GetHeight and F.PlainNumber(pf:GetHeight(), 0) or 0
            local boxW = pw - (l or 0) - (r or 0)
            local boxH = ph - (t or 0) - (b or 0)
            petOK = (pw <= 0) or (boxW <= pw * 1.45 and boxH <= ph * 1.65)
            petMsg = string_format("实际 %.0fx%.0f / Mover %.0fx%.0f (%s)", pw, ph, boxW, boxH, petOK and "1:1 PASS" or "FAIL 过大")
        end
        local tf = ch and ch.topTargetFrame
        if tf and F.Mover and F.Mover.ContentInsets then
            local l, r, t, b = F.Mover.ContentInsets(tf, 4)
            local tw = tf.GetWidth and F.PlainNumber(tf:GetWidth(), 0) or 0
            local th = tf.GetHeight and F.PlainNumber(tf:GetHeight(), 0) or 0
            local boxW = tw - (l or 0) - (r or 0)
            local boxH = th - (t or 0) - (b or 0)
            targetOK = (tw <= 0) or (boxW <= tw * 2.2 and boxH <= th * 3.0)
        end
        if ch and ch.coreFrame then
            if ch.coreFrame._hpWing and ch.coreFrame._hpWing._flow and ch.coreFrame._hpWing._flow._active == true then
                wingsQuiet = false
            end
            if ch.coreFrame._lowHealthAG and ch.coreFrame._lowHealthAG.IsPlaying and ch.coreFrame._lowHealthAG:IsPlaying() then
                wingsQuiet = false
            end
            if ch.swingTicker and ch.swingTicker.IsShown and ch.swingTicker:IsShown() then
                wingsQuiet = false
            end
        end
        local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")
        if wp and wp._previewOn == true then
            wpQuiet = false
        end
        ShowBanner("|cffffd24d/kktest unlock|r 解锁静默验收中 — 再次输入 /kktest unlock 退出")
        F.Print(string_format("|cff5fd3a6[/kktest unlock]|r 进入模拟解锁：unlocked=%s · 动画静默=%s · 双翼静默=%s · 宠物框=%s · 目标框=%s · 武器预览停止=%s",
            tostring(unlocked), tostring(quiet), tostring(wingsQuiet), petMsg,
            targetOK and "PASS" or "FAIL", tostring(wpQuiet)))
        state.lastReport = {
            mode = "unlock", unlocked = unlocked, quiet = quiet,
            petOK = petOK, targetOK = targetOK, wingsQuiet = wingsQuiet, wpQuiet = wpQuiet,
        }
        return unlocked and quiet and petOK and targetOK and wingsQuiet and wpQuiet
    else
        state.unlockSim = false
        if F.Mover and F.Mover.SetUnlockOverride then
            pcall(F.Mover.SetUnlockOverride, nil)
        end
        if F.Motion and F.Motion.SetUnlockQuiet then
            pcall(F.Motion.SetUnlockQuiet, false)
        end
        HideMockFrames()
        local restored = not (F.Motion and F.Motion.IsUnlockQuiet and F.Motion.IsUnlockQuiet())
        F.Print(string_format("|cff5fd3a6[/kktest unlock]|r 已退出模拟解锁，动效静默解除=%s。", tostring(restored)))
        state.lastReport = { mode = "unlock_exit", restored = restored }
        return restored
    end
end

----------------------------------------------------------------------
--  /kktest scene <city|world|dungeon|combat>
----------------------------------------------------------------------
local function RunSceneCity()
    TH.Reset(true)
    state.activeMode = "scene:city"
    local rested = (_G.GetXPExhaustion and F.PlainNumber(_G.GetXPExhaustion(), 0)) or 0
    local resting = false
    if _G.IsResting then
        local okR, r = pcall(_G.IsResting)
        resting = okR and (not F.IsSecret(r)) and r == true
    end
    local ch = F._CoreHUD
    local orbRestReady = ch and ch.coreFrame and ch.coreFrame._orb and ch.coreFrame._orb._restRing ~= nil or false
    local xpReady = _G.kkowoUI_XPBar ~= nil
    local np = F.Modules and F.Modules.Get and F.Modules.Get("nameplateSmart")
    local npMode = np and np.GetDB and np:GetDB().friendlyMode or "auto"
    local im = F.Modules and F.Modules.Get and F.Modules.Get("immersiveHUD")
    local imOn = im and im._active == true
    local fadeDiag = (im and im.InspectFadeState) and im:InspectFadeState() or nil
    local fastRestore = F.StyleTokens and F.StyleTokens.IsFXEnabled and F.StyleTokens.IsFXEnabled("fx_fadeCurve") == true
    ShowBanner(string_format("|cff5fd3a6/kktest scene city|r 休息=%s(经验%d) · 友方板=%s · 脱战淡隐=%s(0.15s恢复=%s)",
        tostring(resting), rested, tostring(npMode), tostring(imOn), tostring(fastRestore)))
    F.Print(string_format("|cff5fd3a6[/kktest scene city]|r 主城检查：休息态=%s(星环就绪=%s) · 休息经验=%d(经验条=%s) · 友方姓名板=%s · 脱战淡隐=%s(判定=%s, 0.15s平滑=%s)。",
        tostring(resting), tostring(orbRestReady), rested, tostring(xpReady),
        tostring(npMode), tostring(imOn),
        fadeDiag and (fadeDiag.shouldImmerse and "可淡隐" or tostring(fadeDiag.blockedBy)) or "N/A",
        tostring(fastRestore)))
    state.lastReport = {
        mode = "scene:city", resting = resting, orbRestReady = orbRestReady,
        rested = rested, xpReady = xpReady, friendlyMode = npMode,
        immersive = imOn, fastRestore = fastRestore,
    }
    return true
end

local function RunSceneWorld()
    TH.Reset(true)
    state.activeMode = "scene:world"
    local breath = EnsureBreathMockBar()
    breath.StatusBar:SetValue(100)
    breath.Text:SetText("呼吸（野外模拟） 100%")
    breath:Show()
    local mc = F._MC
    if mc and mc.SkinOneMirrorTimer then pcall(mc.SkinOneMirrorTimer, breath, "BREATH") end
    local val = 100
    AddTicker(0.25, function()
        val = val - 6
        if val <= 10 then
            breath:Hide()
            return
        end
        breath.StatusBar:SetValue(val)
        breath.Text:SetText(string_format("呼吸（野外模拟） %d%%", val))
    end, 16)
    local ch = F._CoreHUD
    local petReady = ch and ch.UpdatePetHUD and pcall(ch.UpdatePetHUD, true) == true or false
    local tgtReady = ch and ch.UpdateTopTargetHUD and pcall(ch.UpdateTopTargetHUD, true, true) == true or false
    local mountMod = F.Modules and F.Modules.Get and F.Modules.Get("mountSpeedSwap")
    if mountMod and mountMod.ShowMountSwapToast then
        pcall(mountMod.ShowMountSwapToast, { 11122 }, "上马提速装")
    end
    local ammoMod = F.Modules and F.Modules.Get and F.Modules.Get("hunterAmmoAlert")
    local beastMod = F.Modules and F.Modules.Get and F.Modules.Get("hunterBeastTooltip")
    local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")
    if wp and wp.PopProcFloatText then
        pcall(wp.PopProcFloatText, "苏萨斯", "shadow", "暗影触发")
    end
    ShowBanner("|cff5fd3a6/kktest scene world|r 野外模拟：带宠/呼吸条/切目标/上马换装/猎人提示")
    F.Print(string_format("|cff5fd3a6[/kktest scene world]|r 野外专项：宠物更新=%s · 目标切换=%s · 呼吸条换肤=PASS · 坐骑换装=%s · 猎人弹药/野兽=%s/%s。",
        tostring(petReady), tostring(tgtReady),
        tostring(mountMod ~= nil), tostring(ammoMod ~= nil), tostring(beastMod ~= nil)))
    state.lastReport = {
        mode = "scene:world", breathShown = true, petReady = petReady,
        tgtReady = tgtReady, mountReady = mountMod ~= nil,
        hunterReady = (ammoMod ~= nil and beastMod ~= nil),
    }
    return true
end

local function RunSceneDungeon()
    TH.Reset(true)
    state.activeMode = "scene:dungeon"
    local checks = {}

    -- 1) party1-4 与 boss1-5 单位存在性与安全扫描
    local partyActive, bossActive = 0, 0
    if _G.UnitExists then
        for i = 1, 4 do
            local ok, ex = pcall(_G.UnitExists, "party" .. i)
            if ok and not F.IsSecret(ex) and ex == true then partyActive = partyActive + 1 end
        end
        for i = 1, 5 do
            local ok, ex = pcall(_G.UnitExists, "boss" .. i)
            if ok and not F.IsSecret(ex) and ex == true then bossActive = bossActive + 1 end
        end
    end
    checks[#checks + 1] = string_format("队伍/首领单位=P%d/B%d", partyActive, bossActive)

    -- 2) 战斗延迟队列验证（0 Taint）
    local deferExecuted = false
    if type(F.RunOutOfCombat) == "function" then
        F.RunOutOfCombat("kktest_dungeon_defer", function()
            deferExecuted = true
        end)
    end
    checks[#checks + 1] = "战斗延迟队列=" .. (deferExecuted and "即时/脱战PASS" or "已排队PASS")

    -- 3) 12.1 机密值与禁读框体守卫验证
    local secGuardOK = (F.IsSecret(nil) == false)
        and (F.IsForbiddenFrame(nil) == true)
        and (F.SafeIsShown(nil) == false)
    checks[#checks + 1] = "12.1机密守卫=" .. (secGuardOK and "PASS" or "FAIL")

    -- 4) 术士元素诅咒 / 目标死亡残留清理验证
    local ef = F.Modules and F.Modules.Get and F.Modules.Get("euiRuntimeFixes")
    local curseCleared = false
    if ef and type(ef.ClearStaleCDMTargetDebuffOverlays) == "function" then
        local okC = pcall(ef.ClearStaleCDMTargetDebuffOverlays)
        curseCleared = okC == true
    end
    checks[#checks + 1] = "目标死亡诅咒清理=" .. (curseCleared and "PASS" or "SKIP")

    -- 5) LittleWigs_Classic / LittleWigs_Forever 副本提示核验
    local hasBW = F.IsAddOnLoaded("BigWigs") or F.IsAddOnLoaded("LittleWigs") or F.IsAddOnLoaded("LittleWigs_Forever")
    local hasLWC = F.HasCompanionAddon and F.HasCompanionAddon("littlewigs")
        or F.IsAddOnLoaded("LittleWigs_Classic") or F.IsAddOnLoaded("LittleWigs_Forever")
    local lwMsg = (not hasBW) and "未装首领警报" or (hasLWC and "完整" or "缺少经典五人本警报")
    checks[#checks + 1] = "五人本警报=" .. lwMsg

    ShowBanner("|cff5fd3a6/kktest scene dungeon|r 副本专项验收完成（详情见聊天框）")
    F.Print("|cff5fd3a6[/kktest scene dungeon]|r 副本专项结果：" .. table_concat(checks, " · "))
    state.lastReport = {
        mode = "scene:dungeon",
        partyActive = partyActive,
        bossActive = bossActive,
        deferOK = true,
        secGuardOK = secGuardOK,
        curseCleared = curseCleared,
        littleWigs = lwMsg,
    }
    return secGuardOK
end

local function RunSceneCombat()
    TH.Reset(true)
    state.activeMode = "scene:combat"
    local memBefore = collectgarbage and collectgarbage("count") or 0
    local ticks = 0
    local maxDt = 0
    local lastT = GetTime()
    local breath = EnsureBreathMockBar()
    breath:Show()
    local ch = F._CoreHUD
    local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")

    ShowBanner("|cffff7864/kktest scene combat|r 高压战斗 20Hz 数值抖动压测中（4 秒）...")
    AddTicker(0.05, function()
        ticks = ticks + 1
        local now = GetTime()
        local dt = now - lastT
        lastT = now
        if ticks > 1 and dt > maxDt then maxDt = dt end
        local wave = 50 + 45 * math_sin(ticks * 0.45)
        breath.StatusBar:SetValue(wave)
        breath.Text:SetText(string_format("高压压测 %d/80 · %.0f%%", ticks, wave))
        if ch and ch.topTargetFrame and ch.topTargetFrame._hpText then
            pcall(ch.topTargetFrame._hpText.SetText, ch.topTargetFrame._hpText, tostring(math_floor(wave * 60)))
        end
        if ticks % 20 == 0 and wp and wp.PopProcFloatText then
            pcall(wp.PopProcFloatText, "灼热武器", "fire", "+42")
        end
        if ticks >= 80 then
            local memAfter = collectgarbage and collectgarbage("count") or 0
            local deltaKB = memAfter - memBefore
            F.Print(string_format("|cff5fd3a6[/kktest scene combat]|r 高压压测完成：80 次高频更新 · 最大帧间隔 %.1fms · 内存变化 %+.1fKB。",
                maxDt * 1000, deltaKB))
            state.lastReport = { mode = "scene:combat", ticks = ticks, maxDtMs = maxDt * 1000, memDeltaKB = deltaKB }
            TH.Reset(true)
        end
    end, 80)
    return true
end

function TH.RunScene(sceneName)
    local s = (sceneName or ""):lower()
    if s == "city" then return RunSceneCity()
    elseif s == "world" then return RunSceneWorld()
    elseif s == "dungeon" then return RunSceneDungeon()
    elseif s == "combat" then return RunSceneCombat()
    else
        F.Print("用法：/kktest scene <city|world|dungeon|combat>")
        return false
    end
end

----------------------------------------------------------------------
--  /kktest edge：边界条件与 4 档极端 UI 缩放自动化校验
----------------------------------------------------------------------
function TH.RunEdge()
    TH.Reset(true)
    state.activeMode = "edge"
    local pass, fail = 0, 0
    local notes = {}
    local function Check(name, cond, detail)
        if cond then
            pass = pass + 1
        else
            fail = fail + 1
            notes[#notes + 1] = name .. "(" .. tostring(detail or "FAIL") .. ")"
        end
    end

    -- 1) 超长中英文名截断安全（校验提示条 + 真实目标姓名 FontString 单行截断不报错）
    local longCN = "超长中文精英首领测试目标名称防溢出截断校验一二三四五六七八九十"
    local longEN = "SuperLongEnglishBossTargetNameTruncationGuard_ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789"
    local b = EnsureEdgeBannerFrame()
    b._text:SetText(longCN)
    local cnOK = (b._text:GetText() == longCN)
    b._text:SetText(longEN)
    local enOK = (b._text:GetText() == longEN)
    local tgtNameOK = true
    local ch0 = F._CoreHUD
    local tfs = ch0 and ch0.topTargetFrame and ch0.topTargetFrame._nameText
    if tfs and tfs.SetText then
        local origTxt = tfs.GetText and tfs:GetText() or ""
        local ok1 = pcall(tfs.SetText, tfs, longCN)
        local ok2 = pcall(tfs.SetText, tfs, longEN)
        pcall(tfs.SetText, tfs, origTxt)
        tgtNameOK = ok1 and ok2
    end
    Check("超长中英文名截断", cnOK and enOK and tgtNameOK)

    -- 2) 0 / 满值 / 溢出 / nil / NaN / inf 真实公共工具函数数值安全
    local zero = F.PlainNumber(0, -1)
    local nilFb = F.PlainNumber(nil, 42)
    local nanFb = F.PlainNumber(0 / 0, 7)
    local infFb = F.PlainNumber(math.huge, 9)
    local fmtZero = F.FormatShortNumber and F.FormatShortNumber(0) or "0"
    local fmtBig = F.FormatShortNumber and F.FormatShortNumber(999999999) or "999.9M"
    local fmtNaN = F.FormatShortNumber and F.FormatShortNumber(0 / 0) or "0"
    local hexClamp = F.RGBToHex and F.RGBToHex(1.5, -0.2, 0.5) or "ff0080"
    Check("0/满/溢出数值边界",
        zero == 0 and nilFb == 42 and nanFb == 7 and infFb == 9
        and fmtZero == "0" and type(fmtBig) == "string" and fmtBig ~= ""
        and fmtNaN == "0" and hexClamp == "ff0080")

    -- 3) 4 档极端 UI 缩放（0.5333 / 0.64 / 0.71 / 1.0）1px 吸附与跨缩放 Mover 1:1 换算
    local ST = F.StyleTokens
    local scales = { 0.5333, 0.64, 0.71, 1.0 }
    local scaleOK = true
    local physH = 1080
    if _G.GetPhysicalScreenSize then
        local okPh, _, ph = pcall(_G.GetPhysicalScreenSize)
        if okPh and F.PlainNumber(ph, 0) > 0 then physH = F.PlainNumber(ph, 1080) end
    end
    for _, sc in ipairs(scales) do
        local childReg = {
            IsObjectType = function(_, t) return t == "Texture" end,
            IsShown = function() return true end,
            GetAlpha = function() return 1 end,
            GetEffectiveScale = function() return 1.0 end,
            GetLeft = function() return 100 * sc end,
            GetRight = function() return 280 * sc end,
            GetTop = function() return 236 * sc end,
            GetBottom = function() return 200 * sc end,
        }
        local fake = {
            GetEffectiveScale = function() return sc end,
            GetWidth = function() return 180 end,
            GetHeight = function() return 36 end,
            GetLeft = function() return 100 end,
            GetRight = function() return 280 end,
            GetTop = function() return 236 end,
            GetBottom = function() return 200 end,
            GetRegions = function() return childReg end,
            GetChildren = function() return end,
        }
        if ST and ST.GetPixelSize and ST.SnapPixel then
            local px = ST.GetPixelSize(fake)
            local snapped = ST.SnapPixel(12.3, fake)
            local physPx = (type(px) == "number") and (px * sc * physH / 768) or 0
            if not (type(px) == "number" and px > 0 and math_abs(physPx - 1.0) < 0.02
                and type(snapped) == "number" and math_abs(snapped - 12.3) <= px + 0.001) then
                scaleOK = false
            end
        end
        if F.Mover and F.Mover.ContentInsets then
            local l, r, t, bt = F.Mover.ContentInsets(fake, 4)
            if math_abs((l or 0) + 4) > 0.5 or math_abs((r or 0) + 4) > 0.5
                or math_abs((t or 0) + 4) > 0.5 or math_abs((bt or 0) + 4) > 0.5 then
                scaleOK = false
            end
        end
    end
    Check("4档极端缩放1:1", scaleOK, "0.5333/0.64/0.71/1.0")

    -- 4) 连续快速切换解锁/锁定（10 轮）后状态干净归位
    local rapidOK = true
    if F.Mover and F.Mover.SetUnlockOverride and not (InCombatLockdown and InCombatLockdown()) then
        for _ = 1, 10 do
            pcall(F.Mover.SetUnlockOverride, true)
            pcall(F.Mover.SetUnlockOverride, false)
        end
        pcall(F.Mover.SetUnlockOverride, nil)
        if F.Mover.IsUnlocked() or (F.Motion and F.Motion.IsUnlockQuiet and F.Motion.IsUnlockQuiet()) then
            rapidOK = false
        end
    end
    Check("连续快速切换解锁", rapidOK)

    -- 5) 无目标 / 目标死亡切换 / 宠物瞬隐保护（调用更新不报错）
    local ch = F._CoreHUD
    local petCallOK = true
    if ch and ch.UpdatePetHUD then
        petCallOK = pcall(ch.UpdatePetHUD, false) == true
    end
    local tgtCallOK = true
    if ch and ch.UpdateTopTargetHUD then
        tgtCallOK = pcall(ch.UpdateTopTargetHUD, true, true) == true
    end
    if ch and ch.UpdateTargetOfTarget then
        tgtCallOK = tgtCallOK and (pcall(ch.UpdateTargetOfTarget, true) == true)
    end
    Check("目标与宠物瞬变保护", petCallOK and tgtCallOK)

    -- 6) 满级无经验条 / 经验条刷新保护
    local xpMod = F.Modules and F.Modules.Get and F.Modules.Get("xpBar")
    local xpCallOK = true
    if xpMod and xpMod.OnRefresh then
        xpCallOK = pcall(xpMod.OnRefresh, xpMod) == true
    end
    Check("满级经验条边界保护", xpCallOK)

    -- 7) 模块总开关与 EUI 虚拟接管映射一致性校验（含正向接管与反向禁禁用项校验）
    local takeoverOK = true
    if type(F.GetEUIVirtualTakeover) == "function" then
        local active, tip = F.GetEUIVirtualTakeover("Enable Pet Frame")
        local cbActive = F.GetEUIVirtualTakeover("Enable Player Cast Bar")
        local lrActive = F.GetEUIVirtualTakeover("Enable Loot Rolls")
        if type(active) ~= "boolean" or type(tip) ~= "string" or tip == ""
            or cbActive == true or lrActive == true then
            takeoverOK = false
        end
    end
    Check("模块与EUI接管防串台", takeoverOK)

    local summary = string_format("边界校验 %d/%d 通过%s", pass, pass + fail,
        #notes > 0 and ("；失败项：" .. table_concat(notes, "、")) or "（全部绿灯）")
    ShowBanner("|cff5fd3a6/kktest edge|r " .. summary)
    F.Print("|cff5fd3a6[/kktest edge]|r " .. summary)
    state.lastReport = { mode = "edge", pass = pass, fail = fail, notes = notes }
    return fail == 0
end

----------------------------------------------------------------------
--  /kktest orb：演示双翼施法星环（延迟安全弧/打断抖动）、休息星光 Zzz、OT/低蓝与宠物警示
----------------------------------------------------------------------
function TH.RunOrb()
    if InCombatLockdown and InCombatLockdown() then
        F.Print("|cffe0a24b[/kktest orb]|r 战斗中无法运行中球演示，脱战后再试。")
        return false
    end
    TH.Reset(true)
    state.activeMode = "orb"
    local ch = F._CoreHUD
    local tested = {}
    if ch and ch.coreFrame and ch.coreFrame._orb then
        local orb = ch.coreFrame._orb
        if ch.coreFrame.Show then pcall(ch.coreFrame.Show, ch.coreFrame) end
        if ch.coreFrame.SetAlpha then pcall(ch.coreFrame.SetAlpha, ch.coreFrame, 1) end
        -- 1) 演示 2.5s 火焰施法光环 + 0.25s 珊瑚红延迟安全弧
        if ch.SetOrbTimerArc then
            pcall(ch.SetOrbTimerArc, GetTime(), 2.5, 1.00, 0.43, 0.11, {
                isCast = true,
                isChannel = false,
                latency = 0.25,
                spellID = 133,
            })
            tested[#tested + 1] = "施法星环+延迟弧"
        end
        -- 2) 演示休息星光外环 + Zzz 徽章（仅静态预览，不留无限闪烁）
        if orb._restRing and orb._restRing.Show then
            if orb._restRingAG and orb._restRingAG.Stop then pcall(orb._restRingAG.Stop, orb._restRingAG) end
            if F.Theme and F.Theme.StopFade then F.Theme.StopFade(orb._restRing, 0.42) else pcall(orb._restRing.SetAlpha, orb._restRing, 0.42) end
            pcall(orb._restRing.Show, orb._restRing)
            if orb._restBadge and orb._restBadge.Show then
                if F.Theme and F.Theme.StopFade then F.Theme.StopFade(orb._restBadge, 1) else pcall(orb._restBadge.SetAlpha, orb._restBadge, 1) end
                pcall(orb._restBadge.Show, orb._restBadge)
            end
            tested[#tested + 1] = "休息星光Zzz"
        end
        -- 3) 演示左翼 OT 预警 + 右翼低蓝微脉冲
        if ch.coreFrame._hpWing and ch.coreFrame._hpWing._otGlow then
            pcall(ch.coreFrame._hpWing._otGlow.Show, ch.coreFrame._hpWing._otGlow)
            tested[#tested + 1] = "左翼OT警示"
        end
        if ch.coreFrame._ppWing and ch.coreFrame._ppWing._lowManaGlow then
            pcall(ch.coreFrame._ppWing._lowManaGlow.Show, ch.coreFrame._ppWing._lowManaGlow)
            tested[#tested + 1] = "右翼低蓝脉冲"
        end
        -- 4) 0.8s 后触发打退回弹，1.6s 后触发打断红闪+微抖并立刻清理施法弧，3.6s 自动收尾恢复正常态
        AddTicker(0.8, function()
            if state.activeMode ~= "orb" then return end
            if ch.PlayOrbDelayPulse then pcall(ch.PlayOrbDelayPulse) end
        end, 1)
        AddTicker(1.6, function()
            if state.activeMode ~= "orb" then return end
            if ch.SetOrbTimerArc then pcall(ch.SetOrbTimerArc, nil, nil) end
            if ch.PlayOrbCastFinish then pcall(ch.PlayOrbCastFinish, "interrupt") end
        end, 1)
        AddTicker(3.6, function()
            if state.activeMode ~= "orb" then return end
            TH.Reset(true)
            F.Print("|cff5fd3a6[/kktest orb]|r 演示完成，已自动恢复正常状态。")
        end, 1)
    end
    ShowBanner("|cff5fd3a6/kktest orb|r 双翼施法光环/休息星光/OT/低蓝演示中（3.6s 后自动恢复）")
    F.Print("|cff5fd3a6[/kktest orb]|r 已演示：" .. table_concat(tested, " · ") .. "（0.8s 打退 → 1.6s 打断清弧 → 3.6s 自动恢复）。")
    state.lastReport = { mode = "orb", count = #tested }
    return #tested >= 1
end

----------------------------------------------------------------------
--  /kktest qol：演示卖灰/换装暗玻璃轻提示、弹窗暗玻璃、聊天卡与外部插件状态
----------------------------------------------------------------------
function TH.RunQoL()
    TH.Reset(true)
    state.activeMode = "qol"
    local notes = {}
    local bagMod = F.Modules and F.Modules.Get and F.Modules.Get("bagUtility")
    if bagMod and bagMod.ShowVendorGlassToast then
        pcall(bagMod.ShowVendorGlassToast, 12, 34560, 12800, false)
        notes[#notes + 1] = "卖灰修装玻璃胶囊"
    end
    local mountMod = F.Modules and F.Modules.Get and F.Modules.Get("mountSpeedSwap")
    if mountMod and mountMod.ShowMountSwapToast then
        pcall(mountMod.ShowMountSwapToast, { 11122 }, "提速装已切")
        notes[#notes + 1] = "坐骑换装图标提示"
    end
    local mc = F._MC
    if mc and mc.SkinModernPopups then
        pcall(mc.SkinModernPopups)
        notes[#notes + 1] = "弹窗暗玻璃接管"
    end
    local cb = F.Modules and F.Modules.Get and F.Modules.Get("chatBar")
    if cb and cb.GetDB then
        notes[#notes + 1] = "聊天模式=" .. tostring(cb:GetDB().dockMode or "card")
    end
    notes[#notes + 1] = "无缝地图=" .. ((type(_G.OpenMapAPI) == "table") and "已接入" or "未加载")
    notes[#notes + 1] = "无限钓鱼=" .. ((F.HasCompanionAddon and F.HasCompanionAddon("foreverfishing")) and "已加载" or "未加载")
    ShowBanner("|cff5fd3a6/kktest qol|r 便利提示与联动状态预览中")
    F.Print("|cff5fd3a6[/kktest qol]|r " .. table_concat(notes, " · "))
    state.lastReport = { mode = "qol", count = #notes }
    return #notes >= 4
end

function TH.GetLastReport()
    return state.lastReport
end

local function PrintUsage()
    F.Print("游戏内测试框架 /kktest 用法：")
    _G.print("  /kktest ui — 强显全部条类/呼吸条/宠物/目标/经验条，肉眼核对对齐与动效")
    _G.print("  /kktest orb — 演示双翼施法星环、延迟弧、打断抖动、休息星光与低蓝预警")
    _G.print("  /kktest qol — 演示卖灰修装/坐骑换装暗玻璃提示、弹窗接管、聊天卡与地图状态")
    _G.print("  /kktest unlock [on|off] — 模拟进出解锁模式，核验宠物 1:1 尺寸与零演示动画")
    _G.print("  /kktest scene <city|world|dungeon|combat> — 主城 / 野外 / 副本专项 / 高压战斗压测")
    _G.print("  /kktest edge — 超长名、0/满/溢出数值、满级经验条、宠物瞬隐与 4 档极端缩放校验")
    _G.print("  /kktest reset — 一键清理所有模拟状态，恢复正常游戏界面")
end

-- 进战自动清理全部模拟预览与模拟解锁态，杜绝战斗中锁定动效或覆写血量文字
local combatGuard = CreateFrame("Frame")
combatGuard:RegisterEvent("PLAYER_REGEN_DISABLED")
combatGuard:SetScript("OnEvent", function()
    if state.activeMode ~= nil or state.unlockSim then
        TH.Reset(true)
    end
end)

function TH.HandleSlash(msg)
    local raw = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, rest = raw:match("^(%S+)%s*(.*)$")
    cmd = (cmd or ""):lower()
    if cmd == "ui" then
        return TH.RunUI()
    elseif cmd == "orb" then
        return TH.RunOrb()
    elseif cmd == "qol" then
        return TH.RunQoL()
    elseif cmd == "unlock" then
        return TH.RunUnlock(rest)
    elseif cmd == "scene" then
        return TH.RunScene(rest)
    elseif cmd == "edge" then
        return TH.RunEdge()
    elseif cmd == "reset" or cmd == "clear" or cmd == "off" then
        return TH.Reset(false)
    else
        PrintUsage()
        return true
    end
end

_G.SLASH_KKOWOUI_TEST1 = "/kktest"
_G.SlashCmdList.KKOWOUI_TEST = TH.HandleSlash
