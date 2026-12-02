----------------------------------------------------------------------
--  kkowoUI_CoreHUD — CoreHUD/CoreHUD_TargetCast.lua
--  顶部目标长舱内嵌施法细条
--    • 顶部目标条接管目标后，EUI 目标框被透明隐藏，它的施法条（子框体）一起不可见；
--      这里在长舱正下方补一条同源圆角施法条，目标读条始终可见。
--    • 12.x 机密值安全：进度优先交给 C 端 SetTimerDuration（UnitCastingDuration /
--      UnitChannelDuration），起止时间明文时才走 Lua 计时；不可打断标志为机密值时用
--      SetAlphaFromBoolean 控制锁定叠层，绝不对机密值做比较。
--    • 0 常驻轮询：只在读条期间挂 OnUpdate（明文计时 / 剩余时间文字 10Hz），读条结束即摘除。
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local CH = F._CoreHUD
if not CH then return end

local math_floor, math_max, math_min, pcall, type = math.floor, math.max, math.min, pcall, type
local string_format = string.format
local CreateFrame = CreateFrame
local GetTime = GetTime

local ST = F.StyleTokens
local mod = CH.mod
local CreateWingBar = CH.CreateWingBar

-- 可打断：暖金；不可打断：冷灰 + 锁盾；被打断：红色闪一下
local COLOR_INT = { 0.98, 0.74, 0.30, 0.98, 0.86, 0.52 }
local COLOR_LOCK = { 0.50, 0.54, 0.62, 0.66, 0.70, 0.78 }
local COLOR_BROKEN = { 0.96, 0.30, 0.32 }

local CAST_EVENTS = {
    "UNIT_SPELLCAST_START",
    "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_UPDATE",
    "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_INTERRUPTIBLE",
    "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
}

local state = {
    active = false,
    isChannel = false,
    plainStart = nil,
    plainEnd = nil,
    native = false,
    durObj = nil,
    textAcc = 0,
}

local eventFrame = nil
local enabled = false

local function WantStrip()
    if not (mod and mod._active) then return false end
    local db = mod:GetDB()
    return db.showTargetCastbar ~= false and db.enableTopTarget ~= false
end

local function GetStrip()
    local f = CH.topTargetFrame
    return f and f._castStrip or nil
end

local function SetFillColor(strip, c)
    local bar = strip._bar
    local fillTex = bar and bar:GetStatusBarTexture()
    if fillTex then
        ST.ApplyGradient(fillTex, "HORIZONTAL", c[1], c[2], c[3], 1, c[4] or c[1], c[5] or c[2], c[6] or c[3], 1)
    end
end

-- notInt 可能是机密布尔：明文直接设色，机密时交给 C 端 SetAlphaFromBoolean
local function ApplyInterruptState(strip, notInt)
    SetFillColor(strip, COLOR_INT)
    local lock, shield = strip._lockTex, strip._shield
    if F.IsSecret(notInt) then
        lock:Show(); shield:Show()
        if lock.SetAlphaFromBoolean then
            pcall(lock.SetAlphaFromBoolean, lock, notInt, 0.82, 0)
            pcall(shield.SetAlphaFromBoolean, shield, notInt, 1, 0)
        else
            lock:SetAlpha(0); shield:SetAlpha(0)
        end
        strip._kkNotInt = nil
        return
    end
    local locked = notInt == true
    strip._kkNotInt = locked
    if locked then
        SetFillColor(strip, COLOR_LOCK)
        lock:SetAlpha(0); lock:Hide()
        shield:SetAlpha(1); shield:Show()
    else
        lock:SetAlpha(0); lock:Hide()
        shield:SetAlpha(0); shield:Hide()
    end
end

local function ReadCast()
    local okC, name, _, tex, startMS, endMS, _, _, notInt = pcall(_G.UnitCastingInfo or function() end, "target")
    if okC and type(name) ~= "nil" then
        return false, name, tex, startMS, endMS, notInt
    end
    local okH, cname, _, ctex, cstart, cend, _, cnotInt = pcall(_G.UnitChannelInfo or function() end, "target")
    if okH and type(cname) ~= "nil" then
        return true, cname, ctex, cstart, cend, cnotInt
    end
    return nil
end

local function StopTicker(strip)
    strip:SetScript("OnUpdate", nil)
end

local function FormatRemain(rem)
    if rem < 0 then rem = 0 end
    if rem >= 10 then return string_format("%d", math_floor(rem + 0.5)) end
    return string_format("%.1f", rem)
end

local function OnCastUpdate(strip, elapsed)
    if not state.active then
        StopTicker(strip)
        return
    end
    local now = GetTime()
    local rem
    if state.plainStart and state.plainEnd then
        local dur = math_max(0.01, state.plainEnd - state.plainStart)
        local prog = (now - state.plainStart) / dur
        if prog < 0 then prog = 0 elseif prog > 1 then prog = 1 end
        if not state.native then
            strip._bar:SetValue(state.isChannel and (1 - prog) or prog)
        end
        rem = state.plainEnd - now
    elseif state.durObj and state.durObj.GetRemainingDuration then
        local okR, r = pcall(state.durObj.GetRemainingDuration, state.durObj)
        rem = okR and F.PlainNumber(r, nil) or nil
    end
    state.textAcc = state.textAcc + (elapsed or 0)
    if state.textAcc >= 0.1 then
        state.textAcc = 0
        if rem then
            strip._timeText:SetText(FormatRemain(rem))
        else
            strip._timeText:SetText("")
        end
    end
end

local function HideStrip(instant)
    local strip = GetStrip()
    state.active = false
    state.durObj = nil
    if not strip then return end
    StopTicker(strip)
    if instant or not (F.Theme and F.Theme.FadeTo) or not strip:IsShown() then
        if F.Theme and F.Theme.StopFade then F.Theme.StopFade(strip, 1) end
        strip:Hide()
    else
        F.Theme.FadeTo(strip, 0, 0.18, true)
    end
end

local function StartFromUnit()
    local strip = GetStrip()
    if not (strip and WantStrip()) then
        HideStrip(true)
        return false
    end
    local isChannel, name, tex, startMS, endMS, notInt = ReadCast()
    if isChannel == nil then
        HideStrip(true)
        return false
    end

    state.active = true
    state.isChannel = isChannel == true
    state.textAcc = 1
    local sMS, eMS = F.PlainNumber(startMS, nil), F.PlainNumber(endMS, nil)
    if sMS and eMS and eMS > sMS then
        state.plainStart, state.plainEnd = sMS / 1000, eMS / 1000
    else
        state.plainStart, state.plainEnd = nil, nil
    end

    local bar = strip._bar
    state.native = false
    state.durObj = nil
    local durFn = isChannel and _G.UnitChannelDuration or _G.UnitCastingDuration
    local dirEnum = _G.Enum and _G.Enum.StatusBarTimerDirection
    if type(bar.SetTimerDuration) == "function" and type(durFn) == "function" and dirEnum then
        local okD, durObj = pcall(durFn, "target")
        if okD and type(durObj) ~= "nil" then
            local imm = _G.Enum.StatusBarInterpolation and _G.Enum.StatusBarInterpolation.Immediate or nil
            local dir = isChannel and dirEnum.RemainingTime or dirEnum.ElapsedTime
            if pcall(bar.SetTimerDuration, bar, durObj, imm, dir) then
                state.native = true
                state.durObj = durObj
            end
        end
    end
    if not state.native then
        bar:SetMinMaxValues(0, 1)
        if not state.plainStart then
            -- 起止时间机密且无 C 端计时：整条常亮，只显示法术名
            bar:SetValue(1)
        end
    end

    if tex then strip._icon:SetTexture(tex) end
    local plainName = F.PlainString(name, nil)
    if plainName then
        strip._nameText:SetText(plainName)
    else
        pcall(strip._nameText.SetText, strip._nameText, name)
    end
    strip._timeText:SetText("")
    ApplyInterruptState(strip, notInt)

    if F.Theme and F.Theme.StopFade then F.Theme.StopFade(strip, 1) end
    strip:SetAlpha(1)
    strip:Show()
    strip:SetScript("OnUpdate", OnCastUpdate)
    return true
end

local function FlashInterrupted()
    local strip = GetStrip()
    if not (strip and strip:IsShown()) then
        HideStrip(true)
        return
    end
    state.active = false
    StopTicker(strip)
    SetFillColor(strip, { COLOR_BROKEN[1], COLOR_BROKEN[2], COLOR_BROKEN[3] })
    strip._bar:SetMinMaxValues(0, 1)
    strip._bar:SetValue(1)
    strip._timeText:SetText("")
    strip._nameText:SetText("已打断")
    strip._lockTex:Hide()
    strip._shield:Hide()
    if F.Theme and F.Theme.FadeTo then
        F.Theme.FadeTo(strip, 0, 0.45, true)
    else
        strip:Hide()
    end
end

local function OnEvent(_, ev, unit)
    if not enabled then return end
    if ev == "PLAYER_TARGET_CHANGED" then
        StartFromUnit()
        return
    end
    if unit ~= "target" then return end
    if ev == "UNIT_SPELLCAST_INTERRUPTED" then
        FlashInterrupted()
    elseif ev == "UNIT_SPELLCAST_STOP" or ev == "UNIT_SPELLCAST_CHANNEL_STOP" or ev == "UNIT_SPELLCAST_FAILED" then
        -- 引导被新读条立即接上时 STOP 之后紧跟 START；仍在读条就刷新，否则柔和淡出
        if ReadCast() ~= nil then
            StartFromUnit()
        else
            HideStrip(false)
        end
    elseif ev == "UNIT_SPELLCAST_INTERRUPTIBLE" or ev == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
        local strip = GetStrip()
        if strip and state.active then
            local _, _, _, _, _, notInt = ReadCast()
            ApplyInterruptState(strip, notInt)
        end
    else
        StartFromUnit()
    end
end

----------------------------------------------------------------------
--  构建 / 布局 / 启停（由 CoreHUD_PetAndTarget 与 CoreHUD_Runtime 调用）
----------------------------------------------------------------------
function CH.BuildTargetCastStrip(f)
    if not f or f._castStrip then return f and f._castStrip end
    local strip = CreateWingBar(f, 264, 12, false)
    strip._noOwnBorder = false
    strip:SetFrameLevel((f._chassis and f._chassis:GetFrameLevel() or f:GetFrameLevel()) + 2)
    strip:Hide()

    local textLayer = CreateFrame("Frame", nil, strip)
    textLayer:SetAllPoints(strip)
    textLayer:SetFrameLevel(strip:GetFrameLevel() + 4)
    textLayer:EnableMouse(false)
    strip._textLayer = textLayer

    -- 机密不可打断时的冷灰叠层（盖在填充上）
    local lock = strip._bar:CreateTexture(nil, "ARTWORK", nil, 3)
    lock:SetTexture(ST.TEX.FLAT)
    lock:SetVertexColor(COLOR_LOCK[1], COLOR_LOCK[2], COLOR_LOCK[3], 1)
    local fillTex = strip._bar:GetStatusBarTexture()
    if fillTex then lock:SetAllPoints(fillTex) else lock:SetAllPoints(strip._bar) end
    lock:SetAlpha(0)
    lock:Hide()
    strip._lockTex = lock

    local icon = textLayer:CreateTexture(nil, "OVERLAY")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    strip._icon = icon

    local shield = textLayer:CreateTexture(nil, "OVERLAY", nil, 2)
    shield:SetTexture(ST.TEX.LOCK_SHIELD)
    shield:SetVertexColor(0.86, 0.90, 0.96, 1)
    shield:SetAlpha(0)
    shield:Hide()
    strip._shield = shield

    local nameText = textLayer:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(nameText, 10, 0.98, 0.99, 1.00, 1)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    strip._nameText = nameText

    local timeText = textLayer:CreateFontString(nil, "OVERLAY")
    ST.ApplyText(timeText, 10, 0.92, 0.94, 0.98, 0.94)
    timeText:SetJustifyH("RIGHT")
    timeText:SetWordWrap(false)
    strip._timeText = timeText

    f._castStrip = strip
    return strip
end

-- 返回为施法条预留的总高度（含间距），供光环容器下移；关闭时返回 0
function CH.LayoutTargetCastStrip(f, ts, totalW)
    local strip = f and f._castStrip
    if not strip then return 0 end
    if not WantStrip() then
        HideStrip(true)
        return 0
    end
    local function px(base, minV)
        local v = math_floor(base * ts + 0.5)
        if minV and v < minV then v = minV end
        return v
    end
    local h = px(12, 9)
    local gap = px(3, 2)
    strip:SetSize(totalW, h)
    strip:ClearAllPoints()
    strip:SetPoint("TOPLEFT", f._chassis, "BOTTOMLEFT", 0, -gap)

    local iconSz = h
    strip._icon:SetSize(iconSz, iconSz)
    strip._icon:ClearAllPoints()
    strip._icon:SetPoint("LEFT", strip, "LEFT", 0, 0)
    local shSz = math_max(8, h - 2)
    strip._shield:SetSize(shSz, shSz)
    strip._shield:ClearAllPoints()
    strip._shield:SetPoint("LEFT", strip._icon, "RIGHT", px(4, 3), 0)

    local font = math_max(10, math_min(16, px(10, 10)))
    ST.ApplyText(strip._nameText, font, 0.98, 0.99, 1.00, 1)
    ST.ApplyText(strip._timeText, font, 0.92, 0.94, 0.98, 0.94)
    local edge = px(6, 4)
    strip._timeText:ClearAllPoints()
    strip._timeText:SetPoint("RIGHT", strip, "RIGHT", -edge, 0)
    strip._timeText:SetWidth(px(30, 24))
    strip._nameText:ClearAllPoints()
    strip._nameText:SetPoint("LEFT", strip._icon, "RIGHT", px(4, 3) + shSz + px(3, 2), 0)
    strip._nameText:SetPoint("RIGHT", strip._timeText, "LEFT", -px(4, 3), 0)

    if CH.ApplyWingStyle then
        local rad = CH.GetBarRadius and CH.GetBarRadius(h) or 0
        CH.ApplyWingStyle(strip, 0.30, 0.24, 0.12, 0.30, 0.24, 0.12, rad)
        if rad > 0 then
            ST.MaskTexture(strip, strip._lockTex, rad)
            ST.MaskTexture(strip, strip._icon, math_min(rad, 3))
        end
    end
    -- ApplyWingStyle 可能换填充材质（颜色被重置）：读条中重新读一次状态
    if state.active then
        StartFromUnit()
    end
    return h + gap
end

function CH.SetTargetCastEnabled(on)
    on = on == true and WantStrip()
    enabled = on
    if not eventFrame then
        eventFrame = CreateFrame("Frame")
        eventFrame:SetScript("OnEvent", OnEvent)
    end
    eventFrame:UnregisterAllEvents()
    if on then
        eventFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
        for i = 1, #CAST_EVENTS do
            pcall(eventFrame.RegisterUnitEvent, eventFrame, CAST_EVENTS[i], "target")
        end
        StartFromUnit()
    else
        HideStrip(true)
    end
end

-- 顶部目标条接管目标时，CastbarMotion 不再往隐形的 EUI 目标施法条上挂描边
function CH.IsTargetCastOwnedByStrip()
    return enabled == true and GetStrip() ~= nil
end

-- 供测试与 /kk test 使用
CH.TargetCastState = state
CH.RefreshTargetCast = StartFromUnit
