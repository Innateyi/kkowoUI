----------------------------------------------------------------------
--  kkowoUI — Modules/ExtraFrameMover.lua
--  补齐 EllesmereUI Shifter 未收录的 3 个无限服常用非战斗窗体拖动与缩放
--  （替代独立 BlizzMove 插件，零污染，绝不向暴雪框体写自定义字段）：
--    • GameMenuFrame（ESC 系统菜单，默认记忆 0.80 缩放与位置）
--    • TaxiFrame（经典鸟点飞行地图）
--    • TradeFrame（玩家交易窗口）
--  操作手感与 EUI Shifter 完全一致：
--    • Shift + 左键拖动：永久保存位置
--    • Ctrl + 滚轮：调整缩放（0.60 ~ 1.40）并永久保存
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, math_floor, math_max, math_min, pairs, pcall, setmetatable, type =
    ipairs, math.floor, math.max, math.min, pairs, pcall, setmetatable, type
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local IsShiftKeyDown = IsShiftKeyDown
local IsControlKeyDown = IsControlKeyDown
local C_Timer = C_Timer

local TARGET_FRAMES = {
    { name = "GameMenuFrame", label = "ESC 菜单", defaultScale = 0.80 },
    { name = "TaxiFrame",     label = "飞行路线图", defaultScale = 1.00 },
    { name = "TradeFrame",    label = "交易窗口",   defaultScale = 1.00 },
}

local mod = F.RegisterModule("extraFrameMover", {
    title = "补充窗口拖动",
    desc = "为系统菜单、飞行路线图与交易窗口补充拖动缩放，并提供退出游戏确认。",
    group = "theme",
    order = 44,
    defaults = {
        enabled = true,
        confirmQuit = true,
        positions = {},
        scales = {
            GameMenuFrame = 0.80,
        },
    },
})

local hookedFrames = setmetatable({}, { __mode = "k" })
local draggingFrame = setmetatable({}, { __mode = "k" })
local quitHookedFrames = setmetatable({}, { __mode = "k" })
local quitOverlay = nil
local quitTargetBtn = nil
local pendingQuit = nil
local fallbackQuitPopup = nil

local function IsSafeFrame(f)
    return type(f) == "table" and not F.IsForbiddenFrame(f)
end

local function IsQuitButtonMatch(btn)
    if not (IsSafeFrame(btn) and F.SafeIsShown(btn) and btn.GetText) then return false end
    local okT, rawT = pcall(btn.GetText, btn)
    local txt = okT and F.PlainString(rawT, nil) or nil
    if not txt or txt == "" then return false end
    local gExit = F.PlainString(_G.EXIT_GAME, nil)
    local gMenuExit = F.PlainString(_G.GAMEMENU_EXIT_GAME, nil)
    return (gExit and txt == gExit)
        or (gMenuExit and txt == gMenuExit)
        or txt == "退出游戏"
        or txt == "Exit Game"
end

local function FindQuitMenuButton(gm)
    if not IsSafeFrame(gm) then return nil end
    if gm.buttonPool and type(gm.buttonPool.EnumerateActive) == "function" then
        local okE, iter, state, init = pcall(gm.buttonPool.EnumerateActive, gm.buttonPool)
        if okE and type(iter) == "function" then
            for btn in iter, state, init do
                if IsQuitButtonMatch(btn) then
                    return btn
                end
            end
        end
    end
    local legacy = _G.GameMenuButtonQuit
    if IsSafeFrame(legacy) and F.SafeIsShown(legacy) then
        return legacy
    end
    return nil
end

local function IsQuitButtonUsable(btn)
    if not (IsSafeFrame(btn) and F.SafeIsShown(btn)) then return false end
    if btn.IsProtected then
        local okP, prot = pcall(btn.IsProtected, btn)
        if not okP or F.IsSecret(prot) or prot == true then return false end
    end
    if btn.IsEnabled then
        local okEn, en = pcall(btn.IsEnabled, btn)
        if okEn and (not F.IsSecret(en)) and en == false then return false end
    end
    return true
end

local function InvalidateQuitConfirm()
    local old = pendingQuit
    pendingQuit = nil
    if old and old.handle then
        local EUI = _G.EllesmereUI
        if type(EUI) == "table" and type(EUI.CloseConfirmPopup) == "function" then
            pcall(EUI.CloseConfirmPopup, EUI, old.handle)
        end
    end
    if fallbackQuitPopup and F.SafeIsShown(fallbackQuitPopup) then
        fallbackQuitPopup:Hide()
    end
end

local function ShowFallbackQuitPopup(req, confirmGate)
    if not fallbackQuitPopup then
        local dim = CreateFrame("Frame", "kkowoUI_QuitConfirmDimmer", _G.UIParent)
        dim:SetFrameStrata("FULLSCREEN_DIALOG")
        dim:SetFrameLevel(120)
        dim:SetAllPoints(_G.UIParent)
        dim:EnableMouse(true)
        dim:Hide()
        local dimBg = dim:CreateTexture(nil, "BACKGROUND")
        dimBg:SetAllPoints()
        dimBg:SetColorTexture(0, 0, 0, 0.35)

        local box = CreateFrame("Frame", "kkowoUI_QuitConfirmBox", dim)
        box:SetSize(340, 148)
        box:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 40)
        box:SetFrameStrata("FULLSCREEN_DIALOG")
        box:SetFrameLevel(130)
        local bg = box:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.06, 0.07, 0.10, 0.94)
        if F.StyleTokens and F.StyleTokens.MaskTexture then
            F.StyleTokens.MaskTexture(box, bg, 8)
            F.StyleTokens.ApplyRoundedBorder(box, 8, 0.32, 0.38, 0.48, 0.85, 2)
        end

        local title = box:CreateFontString(nil, "OVERLAY")
        title:SetFont(F.Theme and F.Theme.GetFont and F.Theme.GetFont() or "Fonts\\ARKai_T.ttf", 15, "")
        title:SetTextColor(1, 1, 1, 1)
        title:SetPoint("TOP", box, "TOP", 0, -20)
        title:SetText("确认退出游戏")

        local msg = box:CreateFontString(nil, "OVERLAY")
        msg:SetFont(F.Theme and F.Theme.GetFont and F.Theme.GetFont() or "Fonts\\ARKai_T.ttf", 12, "")
        msg:SetTextColor(0.82, 0.86, 0.92, 0.92)
        msg:SetPoint("TOP", title, "BOTTOM", 0, -12)
        msg:SetText("确定要退出魔兽世界吗？")

        local cancelBtn = CreateFrame("Button", nil, box)
        cancelBtn:SetSize(116, 28)
        cancelBtn:SetPoint("BOTTOMRIGHT", box, "BOTTOM", -8, 16)
        local cBg = cancelBtn:CreateTexture(nil, "BACKGROUND")
        cBg:SetAllPoints()
        cBg:SetColorTexture(0.14, 0.16, 0.21, 0.92)
        local cTxt = cancelBtn:CreateFontString(nil, "OVERLAY")
        cTxt:SetFont(F.Theme and F.Theme.GetFont and F.Theme.GetFont() or "Fonts\\ARKai_T.ttf", 12, "")
        cTxt:SetTextColor(0.88, 0.90, 0.94, 1)
        cTxt:SetPoint("CENTER")
        cTxt:SetText("取消")
        cancelBtn:SetScript("OnClick", function() InvalidateQuitConfirm() end)

        local okBtn = CreateFrame("Button", "kkowoUI_QuitConfirmAccept", box, "InsecureActionButtonTemplate")
        okBtn:SetSize(116, 28)
        okBtn:SetPoint("BOTTOMLEFT", box, "BOTTOM", 8, 16)
        okBtn:RegisterForClicks("AnyUp")
        okBtn:SetAttribute("useOnKeyDown", false)
        local oBg = okBtn:CreateTexture(nil, "BACKGROUND")
        oBg:SetAllPoints()
        oBg:SetColorTexture(0.18, 0.42, 0.28, 0.94)
        local oTxt = okBtn:CreateFontString(nil, "OVERLAY")
        oTxt:SetFont(F.Theme and F.Theme.GetFont and F.Theme.GetFont() or "Fonts\\ARKai_T.ttf", 12, "")
        oTxt:SetTextColor(1, 1, 1, 1)
        oTxt:SetPoint("CENTER")
        oTxt:SetText("确认退出")
        okBtn:SetScript("PreClick", function(self)
            self:SetAttribute("type", nil)
            if self._gate and self._gate() then
                self:SetAttribute("type", "click")
            end
        end)
        okBtn:HookScript("OnClick", function()
            InvalidateQuitConfirm()
        end)
        dim._okBtn = okBtn
        fallbackQuitPopup = dim
    end
    local okBtn = fallbackQuitPopup._okBtn
    okBtn._gate = confirmGate
    okBtn:SetAttribute("clickbutton", req.button)
    fallbackQuitPopup:Show()
end

local function OpenQuitConfirmPopup(btn)
    if not (mod._active and mod:GetDB().confirmQuit ~= false) then return end
    if InCombatLockdown and InCombatLockdown() then
        if quitOverlay then quitOverlay:Hide() end
        return
    end
    local gm = _G.GameMenuFrame
    if not (F.SafeIsShown(gm) and IsQuitButtonUsable(btn)) then
        if quitOverlay then quitOverlay:Hide() end
        return
    end
    InvalidateQuitConfirm()
    local req = { button = btn }
    pendingQuit = req
    local function ConfirmGate()
        return pendingQuit == req
            and mod._active
            and mod:GetDB().confirmQuit ~= false
            and not (InCombatLockdown and InCombatLockdown())
            and F.SafeIsShown(_G.GameMenuFrame)
            and IsQuitButtonUsable(req.button)
    end
    local EUI = _G.EllesmereUI
    if type(EUI) == "table" and type(EUI.ShowConfirmPopup) == "function" then
        req.handle = EUI:ShowConfirmPopup({
            title = "确认退出游戏",
            message = "确定要退出魔兽世界吗？",
            confirmText = "确认退出",
            cancelText = "取消",
            confirmClick = btn,
            confirmGate = ConfirmGate,
            onCancel = function()
                if pendingQuit == req then pendingQuit = nil end
            end,
            onConfirm = function()
                if pendingQuit == req then pendingQuit = nil end
            end,
        })
    else
        ShowFallbackQuitPopup(req, ConfirmGate)
    end
end

local function EnsureQuitOverlay(gm)
    if quitOverlay then
        if quitOverlay.GetParent and quitOverlay:GetParent() ~= gm and quitOverlay.SetParent then
            pcall(quitOverlay.SetParent, quitOverlay, gm)
        end
        return quitOverlay
    end
    local ov = CreateFrame("Button", "kkowoUI_GameMenuQuitOverlay", gm)
    ov._kkMoverIgnore = true
    ov:RegisterForClicks("LeftButtonUp")
    local hl = ov:CreateTexture(nil, "HIGHLIGHT")
    hl:SetPoint("TOPLEFT", ov, "TOPLEFT", 2, -2)
    hl:SetPoint("BOTTOMRIGHT", ov, "BOTTOMRIGHT", -2, 2)
    hl:SetColorTexture(1, 1, 1, 0.10)
    ov:SetScript("OnClick", function()
        OpenQuitConfirmPopup(quitTargetBtn)
    end)
    ov:Hide()
    quitOverlay = ov
    return ov
end

local function SyncQuitConfirmOverlay()
    local gm = _G.GameMenuFrame
    local want = mod._active and (mod:GetDB().confirmQuit ~= false)
        and not (InCombatLockdown and InCombatLockdown())
        and F.SafeIsShown(gm)
    if not want then
        quitTargetBtn = nil
        if quitOverlay then quitOverlay:Hide() end
        InvalidateQuitConfirm()
        return
    end
    local btn = FindQuitMenuButton(gm)
    if not IsQuitButtonUsable(btn) then
        quitTargetBtn = nil
        if quitOverlay then quitOverlay:Hide() end
        return
    end
    quitTargetBtn = btn
    local ov = EnsureQuitOverlay(gm)
    ov:ClearAllPoints()
    ov:SetAllPoints(btn)
    local bLvl = F.PlainNumber(btn.GetFrameLevel and btn:GetFrameLevel(), 1) or 1
    ov:SetFrameLevel(bLvl + 5)
    ov:Show()
end

local function HookQuitConfirmOnce()
    local gm = _G.GameMenuFrame
    if not IsSafeFrame(gm) or quitHookedFrames[gm] then return end
    quitHookedFrames[gm] = true
    if _G.hooksecurefunc then
        if type(gm.InitButtons) == "function" then
            _G.hooksecurefunc(gm, "InitButtons", SyncQuitConfirmOverlay)
        end
        if type(gm.Layout) == "function" then
            _G.hooksecurefunc(gm, "Layout", SyncQuitConfirmOverlay)
        end
    end
    if gm.HookScript then
        gm:HookScript("OnShow", function()
            SyncQuitConfirmOverlay()
            if C_Timer and C_Timer.After then
                C_Timer.After(0, SyncQuitConfirmOverlay)
            end
        end)
        gm:HookScript("OnHide", function()
            quitTargetBtn = nil
            if quitOverlay then quitOverlay:Hide() end
            InvalidateQuitConfirm()
        end)
    end
    SyncQuitConfirmOverlay()
end

local SaveFramePosition -- forward

local function StopAllDrags(savePos)
    local inCombat = InCombatLockdown and InCombatLockdown()
    for _, spec in ipairs(TARGET_FRAMES) do
        local fr = _G[spec.name]
        if fr and draggingFrame[fr] then
            draggingFrame[fr] = nil
            if IsSafeFrame(fr) and not inCombat then
                if fr.StopMovingOrSizing then pcall(fr.StopMovingOrSizing, fr) end
                if savePos and SaveFramePosition then SaveFramePosition(fr, spec.name) end
            end
        end
    end
end

local function ClampScale(s)
    s = F.PlainNumber(s, 1.0) or 1.0
    s = math_floor(s * 20 + 0.5) / 20
    return math_max(0.60, math_min(1.40, s))
end

local function ApplySavedState(frame, key)
    if not (mod._active and IsSafeFrame(frame)) then
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        return
    end
    local db = mod:GetDB()
    local scales = type(db.scales) == "table" and db.scales or nil
    local sc = scales and F.PlainNumber(scales[key], nil) or nil
    if sc and sc > 0 and frame.SetScale then
        pcall(frame.SetScale, frame, ClampScale(sc))
    end
    local positions = type(db.positions) == "table" and db.positions or nil
    local pos = positions and positions[key]
    if type(pos) == "table" and pos.point and frame.ClearAllPoints and frame.SetPoint then
        pcall(frame.ClearAllPoints, frame)
        pcall(frame.SetPoint, frame, pos.point, _G.UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
    end
end

SaveFramePosition = function(frame, key)
    if not (frame and frame.GetPoint) then
        return
    end
    local ok, pt, _, rpt, x, y = pcall(frame.GetPoint, frame, 1)
    if not (ok and type(pt) == "string") then
        return
    end
    local db = mod:GetDB()
    if type(db.positions) ~= "table" then
        db.positions = {}
    end
    db.positions[key] = {
        point = pt,
        relPoint = type(rpt) == "string" and rpt or pt,
        x = F.PlainNumber(x, 0) or 0,
        y = F.PlainNumber(y, 0) or 0,
    }
end

local function HookOneFrame(spec)
    local key = spec.name
    local frame = _G[key]
    if not (IsSafeFrame(frame) and not hookedFrames[frame]) then
        return
    end
    hookedFrames[frame] = true

    F.RunOutOfCombat("kkowoUI_EFM_" .. key, function()
        if not IsSafeFrame(frame) then return end
        pcall(frame.SetMovable, frame, true)
        pcall(frame.SetClampedToScreen, frame, true)
        pcall(frame.EnableMouse, frame, true)
        pcall(frame.EnableMouseWheel, frame, true)
        pcall(frame.RegisterForDrag, frame, "LeftButton")
    end)

    frame:HookScript("OnDragStart", function(self)
        if not (mod._active and IsSafeFrame(self)) then return end
        if InCombatLockdown and InCombatLockdown() then return end
        if F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked() then return end
        local euiDB = _G.EllesmereUIDB
        local noShift = type(euiDB) == "table" and euiDB.shifterNoShift == true
        if not noShift and not (IsShiftKeyDown and IsShiftKeyDown()) then return end
        draggingFrame[self] = true
        pcall(self.StartMoving, self)
    end)

    frame:HookScript("OnDragStop", function(self)
        if not draggingFrame[self] then return end
        draggingFrame[self] = nil
        if not IsSafeFrame(self) or (InCombatLockdown and InCombatLockdown()) then return end
        pcall(self.StopMovingOrSizing, self)
        SaveFramePosition(self, key)
    end)

    frame:HookScript("OnHide", function(self)
        if not draggingFrame[self] then return end
        draggingFrame[self] = nil
        if IsSafeFrame(self) and not (InCombatLockdown and InCombatLockdown()) then
            pcall(self.StopMovingOrSizing, self)
        end
    end)

    frame:HookScript("OnMouseWheel", function(self, delta)
        if not (mod._active and IsSafeFrame(self)) then return end
        if InCombatLockdown and InCombatLockdown() then return end
        if not (IsControlKeyDown and IsControlKeyDown()) then return end
        local db = mod:GetDB()
        if type(db.scales) ~= "table" then db.scales = {} end
        local cur = F.PlainNumber(db.scales[key], nil)
        if not cur and self.GetScale then
            local ok, sc = pcall(self.GetScale, self)
            cur = ok and F.PlainNumber(sc, 1.0) or 1.0
        end
        local nextScale = ClampScale((cur or 1.0) + (delta > 0 and 0.05 or -0.05))
        db.scales[key] = nextScale
        pcall(self.SetScale, self, nextScale)
    end)

    frame:HookScript("OnShow", function(self)
        ApplySavedState(self, key)
        C_Timer.After(0, function()
            if IsSafeFrame(self) and F.SafeIsShown(self) then
                ApplySavedState(self, key)
            end
        end)
    end)

    if F.SafeIsShown(frame) then
        ApplySavedState(frame, key)
    end
end

local function HookAll()
    for _, spec in ipairs(TARGET_FRAMES) do
        HookOneFrame(spec)
    end
    HookQuitConfirmOnce()
    SyncQuitConfirmOverlay()
end

mod.SyncQuitConfirmOverlay = SyncQuitConfirmOverlay
mod.InvalidateQuitConfirm = InvalidateQuitConfirm

local function ResetAll()
    local db = mod:GetDB()
    db.positions = {}
    db.scales = { GameMenuFrame = 0.80 }
    F.RunOutOfCombat("kkowoUI_EFM_Reset", function()
        for _, spec in ipairs(TARGET_FRAMES) do
            local frame = _G[spec.name]
            if IsSafeFrame(frame) and frame.SetScale then
                pcall(frame.SetScale, frame, spec.defaultScale or 1.0)
            end
        end
    end)
    F.Print("已重置补充窗口位置与缩放，重载后生效。")
end

function mod:OnEnable()
    HookAll()
    self:RegisterEvent("TAXIMAP_OPENED", function()
        HookOneFrame(TARGET_FRAMES[2])
        ApplySavedState(_G.TaxiFrame, "TaxiFrame")
    end)
    self:RegisterEvent("TRADE_SHOW", function()
        HookOneFrame(TARGET_FRAMES[3])
        ApplySavedState(_G.TradeFrame, "TradeFrame")
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        C_Timer.After(0.5, HookAll)
    end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        StopAllDrags(true)
        quitTargetBtn = nil
        if quitOverlay then quitOverlay:Hide() end
        InvalidateQuitConfirm()
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        if F.SafeIsShown(_G.GameMenuFrame) then
            SyncQuitConfirmOverlay()
        end
    end)
end

function mod:OnDisable()
    StopAllDrags(false)
    quitTargetBtn = nil
    if quitOverlay then quitOverlay:Hide() end
    InvalidateQuitConfirm()
    F.RunOutOfCombat("kkowoUI_EFM_Disable", function()
        if mod._active then return end
        for _, spec in ipairs(TARGET_FRAMES) do
            local frame = _G[spec.name]
            if IsSafeFrame(frame) and frame.SetScale then
                pcall(frame.SetScale, frame, 1.0)
            end
        end
    end)
end

function mod:BuildOptions(W, parent, y, enableSlot)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "slider",
        text = "系统菜单缩放",
        tooltip = "调节 ESC 菜单大小（默认 0.80，也可 Ctrl+滚轮）。",
        min = 0.60, max = 1.25, step = 0.05,
        getValue = function()
            local sc = type(db.scales) == "table" and db.scales.GameMenuFrame
            return F.PlainNumber(sc, 0.80) or 0.80
        end,
        setValue = function(v)
            if type(db.scales) ~= "table" then db.scales = {} end
            db.scales.GameMenuFrame = ClampScale(v)
            if _G.GameMenuFrame and not (InCombatLockdown and InCombatLockdown()) then
                pcall(_G.GameMenuFrame.SetScale, _G.GameMenuFrame, db.scales.GameMenuFrame)
            end
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "button",
        text = "重置窗口位置",
        buttonText = "恢复默认",
        noCapture = true,
        tooltip = "重置 ESC 菜单、经典飞行路线图与交易窗口的拖动位置与缩放。",
        onClick = ResetAll,
    }, {
        type = "toggle",
        text = "退出游戏确认",
        tooltip = "点击 ESC 菜单退出游戏前弹出二次确认，防止主城误点直接关闭客户端。",
        getValue = function() return db.confirmQuit ~= false end,
        setValue = function(v)
            db.confirmQuit = v == true
            SyncQuitConfirmOverlay()
        end,
    })
    y = y - h
    return y
end
