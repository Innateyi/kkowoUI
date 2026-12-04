----------------------------------------------------------------------
--  kkowoUI — QoL/MarkBar.lua
--  目标头像 11 按钮安全圆环 + 可选独立横条（DaylightUI Plugin）：
--    • 支持 mode = "ring"（默认）| "bar"；"ring" 模式下隐藏独立横条 barFrame，
--      保留全局 SetRaidTargetIconTexture 高清图集替换钩子
--    • 第一版仅实现 "edge" 边缘小箭头触发模式（绝不介入目标单位框体点击，杜绝单位框体 taint）
--    • 两层安全架构（严禁直接把 visibility StateDriver 挂在圆环本体上）：
--        1) 外层 anchorFrame（SecureHandlerStateTemplate）：通过 DUI 公开 me.Paint("unit")
--           在 target 帧幂等锚定至 parts.portrait 外沿（无头像时降级至 frame 侧边，战斗中跳过布局）；
--           挂接 RegisterStateDriver(anchorFrame, "visibility", "[@target,exists] show; hide")
--           与 targetexists 状态驱动（目标丢失时由安全环境强制 ringFrame:Hide()）
--        2) 内层 ringFrame（SecureHandlerBaseTemplate）：默认隐藏，由边缘 SecureHandlerClickTemplate
--           按钮切换显隐；环上 11 枚按钮（8 标记 /tm 8..1 + 清除 /tm 0 + 就位 /readycheck + 倒数 /countdown N）
--           均为 SecureActionButtonTemplate（useOnKeyDown = false），通过
--           SecureHandlerWrapScript(btn, "OnClick", ringFrame, nil, "owner:Hide()") 战斗内安全自动收起
--    • 高亮当前目标标记严格走机密值安全封装（F.PlainNumber）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_cos, math_floor, math_max, math_min, math_pi, math_sin, pairs, pcall, tostring, type =
    ipairs, math.cos, math.floor, math.max, math.min, math.pi, math.sin, pairs, pcall, tostring, type
local setmetatable = setmetatable
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GameTooltip = _G.GameTooltip
local InCombatLockdown = _G.InCombatLockdown

local mod = F.RegisterModule("markBar", {
    title = "快捷标记环 / 标记条",
    desc = "默认在目标头像外沿提供 11 键安全标记圆环（含就位/倒数），支持切回独立横条并替换为高清团队标记图集。",
    group = "qol",
    order = 40,
    defaults = {
        enabled = true,
        mode = "ring",            -- "ring" | "bar"
        ringTrigger = "edge",     -- 第一版仅实现 "edge" 边缘小箭头触发
        ringRadius = 0,           -- 0 = 自动按头像尺寸推算，>0 手动微调
        iconPack = "modern",
        showBackdrop = true,
        hideWithoutPermission = true,
        hoverReveal = true,
        idleAlpha = 0.78,
        iconSize = 20,
        pullSeconds = 10,
    },
})

local MARK_DIR = F.MEDIA .. "MarkBar\\"
local RAID_ATLAS = MARK_DIR .. "UI-RaidTargetingIcons.blp"
local globalIconHooked = false
local replacedRaidTex = setmetatable({}, { __mode = "k" })

local function DisablePixelSnap(tex)
    if not tex then return end
    if tex.SetSnapToPixelGrid then pcall(tex.SetSnapToPixelGrid, tex, false) end
    if tex.SetTexelSnappingBias then pcall(tex.SetTexelSnappingBias, tex, 0) end
end

local function InstallGlobalRaidIconHook()
    if globalIconHooked or type(_G.hooksecurefunc) ~= "function" then return end
    if type(_G.SetRaidTargetIconTexture) ~= "function" then return end
    globalIconHooked = true
    _G.hooksecurefunc("SetRaidTargetIconTexture", function(tex, idx)
        if not tex or type(tex.SetTexture) ~= "function" then return end
        if F.IsForbiddenFrame(tex) then return end
        if type(idx) == "nil" then return end
        local wantModern = mod._active and (mod:GetDB().iconPack or "modern") ~= "blizzard"
        if wantModern then
            pcall(tex.SetTexture, tex, RAID_ATLAS, nil, nil, "TRILINEAR")
            DisablePixelSnap(tex)
            replacedRaidTex[tex] = true
        elseif replacedRaidTex[tex] then
            pcall(tex.SetTexture, tex, "Interface\\TargetingFrame\\UI-RaidTargetingIcons")
            replacedRaidTex[tex] = nil
        else
            return
        end
        local n = F.PlainNumber(idx, nil)
        if n and n >= 1 and n <= 8 and tex.SetTexCoord then
            local zero = n - 1
            local left = (zero % 4) * 0.25
            local top = math_floor(zero / 4) * 0.25
            pcall(tex.SetTexCoord, tex, left, left + 0.25, top, top + 0.25)
        end
    end)
end

local function SyncAllRaidIcons()
    local wantModern = mod._active and (mod:GetDB().iconPack or "modern") ~= "blizzard"
    local list = {}
    for tex in pairs(replacedRaidTex) do list[#list + 1] = tex end
    for _, tex in ipairs(list) do
        if not F.IsForbiddenFrame(tex) and type(tex.SetTexture) == "function" then
            if wantModern then
                pcall(tex.SetTexture, tex, RAID_ATLAS, nil, nil, "TRILINEAR")
                DisablePixelSnap(tex)
            else
                pcall(tex.SetTexture, tex, "Interface\\TargetingFrame\\UI-RaidTargetingIcons")
                replacedRaidTex[tex] = nil
            end
        end
    end
end

local MARK_SPECS = {
    { index = 8, name = "骷髅", file = "Mark8.tga", color = { 0.96, 0.97, 1.00 } },
    { index = 7, name = "红叉", file = "Mark7.tga", color = { 0.96, 0.34, 0.38 } },
    { index = 6, name = "方块", file = "Mark6.tga", color = { 0.28, 0.76, 0.98 } },
    { index = 5, name = "月亮", file = "Mark5.tga", color = { 0.80, 0.86, 0.95 } },
    { index = 4, name = "三角", file = "Mark4.tga", color = { 0.24, 0.86, 0.48 } },
    { index = 3, name = "菱形", file = "Mark3.tga", color = { 0.78, 0.48, 0.98 } },
    { index = 2, name = "大饼", file = "Mark2.tga", color = { 0.99, 0.62, 0.24 } },
    { index = 1, name = "星星", file = "Mark1.tga", color = { 0.99, 0.84, 0.30 } },
}

local ACTION_SPECS = {
    {
        id = "clear",
        file = "Clear.tga",
        label = "清除目标标记",
        color = { 0.94, 0.50, 0.54 },
        macro = "/tm 0",
    },
    {
        id = "ready",
        file = "Ready.tga",
        label = "发起就位确认",
        color = { 0.40, 0.88, 0.62 },
        macro = "/readycheck",
    },
    {
        id = "pull",
        file = "Pull.tga",
        label = "发起开怪倒数",
        color = { 0.98, 0.78, 0.36 },
        macroFn = function()
            return "/countdown " .. tostring(mod:GetDB().pullSeconds or 10)
        end,
    },
}

-- 横条模式状态
local barFrame = nil
local sepTex = nil
local markBtns = {}
local actionBtns = {}
local isHovered = false

-- 圆环模式状态（两层安全架构）
local anchorFrame = nil
local toggleBtn = nil
local ringFrame = nil
local ringMarkBtns = {}
local ringActionBtns = {}
local ringAllBtns = {}
local boundTargetFrame = nil
local boundTargetPortrait = nil
local boundPortraitShown = false
local boundPortraitSize = 0
local boundHostStrata = nil
local boundHostLevel = nil
local unitPaintHandle = nil
local ringDriversActive = false

local VALID_STRATA = {
    BACKGROUND = true,
    LOW = true,
    MEDIUM = true,
    HIGH = true,
    DIALOG = true,
    FULLSCREEN = true,
    FULLSCREEN_DIALOG = true,
    TOOLTIP = true,
}

local currentTargetMark = 0

local function GetCurrentMode()
    local m = mod:GetDB().mode
    return (m == "bar") and "bar" or "ring"
end

local function HasMarkPermission()
    local inGroup = false
    if type(_G.IsInGroup) == "function" then
        local okG, g = pcall(_G.IsInGroup)
        if okG and not F.IsSecret(g) and g == true then inGroup = true end
    end
    if not inGroup then return true end
    local inRaid = false
    if type(_G.IsInRaid) == "function" then
        local okR, r = pcall(_G.IsInRaid)
        if okR and not F.IsSecret(r) and r == true then inRaid = true end
    end
    if not inRaid then return true end
    if type(_G.UnitIsGroupLeader) == "function" then
        local okL, l = pcall(_G.UnitIsGroupLeader, "player")
        if okL and not F.IsSecret(l) and l == true then return true end
    end
    if type(_G.UnitIsGroupAssistant) == "function" then
        local okA, a = pcall(_G.UnitIsGroupAssistant, "player")
        if okA and not F.IsSecret(a) and a == true then return true end
    end
    return false
end

local function SyncAlpha()
    if not (barFrame and barFrame:IsShown()) then return end
    local db = mod:GetDB()
    local over = isHovered or (barFrame.IsMouseOver and barFrame:IsMouseOver())
    local goal = 1.0
    if not over and db.hoverReveal ~= false then
        goal = db.idleAlpha or 0.78
    end
    barFrame:SetAlpha(goal)
end

local function ScheduleLeaveCheck()
    C_Timer.After(0.10, function()
        if not (barFrame and barFrame:IsMouseOver()) then
            isHovered = false
            SyncAlpha()
        end
    end)
end

local function PaintCellState(btn, isActive)
    if not btn then return end
    local hovered = btn._isHovered == true
    local col = btn._color or { 0.85, 0.88, 0.92 }
    if hovered then
        btn._cellBg:SetColorTexture(col[1], col[2], col[3], 0.26)
        btn._underline:SetColorTexture(col[1], col[2], col[3], 0.98)
        btn._underline:Show()
        if btn._icon then btn._icon:SetAlpha(1.0) end
    elseif isActive then
        btn._cellBg:SetColorTexture(col[1], col[2], col[3], 0.20)
        btn._underline:SetColorTexture(col[1], col[2], col[3], 0.94)
        btn._underline:Show()
        if btn._icon then btn._icon:SetAlpha(1.0) end
    else
        local showBg = btn._isRingBtn or (mod:GetDB().showBackdrop ~= false)
        btn._cellBg:SetColorTexture(0.08, 0.09, 0.12, btn._isRingBtn and 0.88 or (showBg and 0.035 or 0))
        btn._underline:Hide()
        if btn._icon then
            btn._icon:SetAlpha(0.92)
            if btn._actionColor then
                btn._icon:SetVertexColor(col[1], col[2], col[3], 0.92)
            end
        end
    end
end

local function RefreshTargetMarkHighlight()
    local idx = 0
    if _G.UnitExists and _G.GetRaidTargetIndex then
        local okE, exists = pcall(_G.UnitExists, "target")
        if okE and not F.IsSecret(exists) and exists == true then
            local okR, rIdx = pcall(_G.GetRaidTargetIndex, "target")
            if okR then idx = F.PlainNumber(rIdx, 0) or 0 end
        end
    end
    currentTargetMark = idx
    for _, btn in ipairs(markBtns) do
        PaintCellState(btn, idx > 0 and btn._markIndex == idx)
    end
    for _, btn in ipairs(ringMarkBtns) do
        PaintCellState(btn, idx > 0 and btn._markIndex == idx)
    end
end

local function ApplyButtonIconTexture(btn, iconSz, useModern)
    if not (btn and btn._icon and btn._spec) then return end
    btn._icon:SetSize(iconSz, iconSz)
    if btn._markIndex then
        if useModern then
            btn._icon:SetTexCoord(0, 1, 0, 1)
            pcall(btn._icon.SetTexture, btn._icon, MARK_DIR .. btn._spec.file, nil, nil, "TRILINEAR")
            DisablePixelSnap(btn._icon)
            btn._icon:SetVertexColor(1, 1, 1, 1)
        else
            btn._icon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
            if _G.SetRaidTargetIconTexture then
                _G.SetRaidTargetIconTexture(btn._icon, btn._markIndex)
            end
            btn._icon:SetVertexColor(1, 1, 1, 1)
        end
    else
        pcall(btn._icon.SetTexture, btn._icon, MARK_DIR .. btn._spec.file, nil, nil, "TRILINEAR")
        DisablePixelSnap(btn._icon)
    end
end

local function CreateCellButton(parent, color, macroText, isRingBtn)
    local btn = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
    btn._color = color
    btn._isRingBtn = isRingBtn == true
    btn:RegisterForClicks("LeftButtonUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("type1", "macro")
    if macroText then
        btn:SetAttribute("macrotext", macroText)
    end

    local cellBg = btn:CreateTexture(nil, "BACKGROUND", nil, -1)
    cellBg:SetAllPoints()
    btn._cellBg = cellBg

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
    btn._icon = icon

    local underline = btn:CreateTexture(nil, "OVERLAY", nil, 6)
    underline:SetHeight(2)
    underline:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 3, 1)
    underline:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -3, 1)
    underline:Hide()
    btn._underline = underline

    return btn
end

----------------------------------------------------------------------
--  1. 两层安全目标头像圆环（"ring" 模式，仅 "edge" 边缘箭头触发）
----------------------------------------------------------------------
local function ResolvePortraitRegion()
    if boundTargetPortrait and not F.IsForbiddenFrame(boundTargetPortrait) then
        if (not boundTargetPortrait.IsShown) or F.SafeIsShown(boundTargetPortrait) then
            local pw = boundTargetPortrait.GetWidth and F.PlainNumber(boundTargetPortrait:GetWidth(), 0) or 0
            local ph = boundTargetPortrait.GetHeight and F.PlainNumber(boundTargetPortrait:GetHeight(), 0) or 0
            if pw > 8 and ph > 8 then
                return boundTargetPortrait, math_max(pw, ph)
            end
        end
    end
    return nil, 0
end

local function ResolveHostLayer(portrait, fallbackFrame)
    local host = portrait
    if not host then
        local tf = fallbackFrame or boundTargetFrame
        if tf and not F.IsForbiddenFrame(tf) then
            host = tf
        end
    end
    local strata = "MEDIUM"
    local level = 1
    if host then
        if type(host.GetFrameStrata) == "function" then
            local okS, s = pcall(host.GetFrameStrata, host)
            local ps = okS and F.PlainString(s, nil) or nil
            if ps and VALID_STRATA[ps] then
                strata = ps
            end
        end
        if type(host.GetFrameLevel) == "function" then
            local okL, lv = pcall(host.GetFrameLevel, host)
            local pl = okL and F.PlainNumber(lv, nil) or nil
            if pl and pl >= 0 then
                level = math_floor(pl)
            end
        end
    end
    return strata, level
end

local function ComputeRingRadius(portraitSize, cellSz)
    local db = mod:GetDB()
    local custom = F.PlainNumber(db.ringRadius, 0) or 0
    if custom >= 30 then
        return math_min(110, math_floor(custom + 0.5))
    end
    local minNeeded = math_floor((cellSz * 11) / (2 * math_pi) + 4)
    local fromPortrait = portraitSize > 0 and math_floor(portraitSize * 0.5 + cellSz * 0.55 + 6) or 50
    return math_max(42, math_max(minNeeded, math_min(92, fromPortrait)))
end

local function LayoutRing()
    if not (anchorFrame and ringFrame) then return end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkRingLayout", LayoutRing)
        return
    end
    local db = mod:GetDB()
    local useModern = (db.iconPack or "modern") ~= "blizzard"
    local iconSz = math_max(16, math_min(28, math_floor((F.PlainNumber(db.iconSize, 20) or 20) + 0.5)))
    local cellSz = iconSz + 6

    local portrait, portraitSize = ResolvePortraitRegion()
    local radius = ComputeRingRadius(portraitSize, cellSz)
    local hostStrata, hostLevel = ResolveHostLayer(portrait)
    -- 跟随目标头像/目标框体所在 FrameStrata（通常为 MEDIUM/LOW），避免打开世界地图或面板时浮在界面之上；
    -- 有头像时略高于 DaylightUI 独立头像点击层（+20），无头像时紧贴目标框体层级（+5）。
    local anchorLevel = math_min(9900, hostLevel + (portrait and 22 or 5))
    local ringLevel = math_min(9910, anchorLevel + 10)
    if anchorFrame.SetFrameStrata then anchorFrame:SetFrameStrata(hostStrata) end
    if anchorFrame.SetFrameLevel then anchorFrame:SetFrameLevel(anchorLevel) end
    if ringFrame.SetFrameStrata then ringFrame:SetFrameStrata(hostStrata) end
    if ringFrame.SetFrameLevel then ringFrame:SetFrameLevel(ringLevel) end
    boundHostStrata = hostStrata
    boundHostLevel = hostLevel

    anchorFrame:ClearAllPoints()
    ringFrame:ClearAllPoints()
    if portrait then
        -- 锚定到目标头像外沿（不写入或修改目标框体自身）
        anchorFrame:SetPoint("BOTTOMRIGHT", portrait, "BOTTOMRIGHT", 8, -4)
        ringFrame:SetPoint("CENTER", portrait, "CENTER", 0, 0)
    elseif boundTargetFrame and not F.IsForbiddenFrame(boundTargetFrame) then
        -- 无头像时优雅降级到目标框体侧边
        anchorFrame:SetPoint("LEFT", boundTargetFrame, "RIGHT", 6, 0)
        ringFrame:SetPoint("LEFT", anchorFrame, "RIGHT", radius + 4, 0)
    else
        anchorFrame:SetPoint("CENTER", _G.UIParent, "CENTER", 140, -120)
        ringFrame:SetPoint("CENTER", anchorFrame, "CENTER", 0, 0)
    end

    local ringSpan = (radius + cellSz) * 2
    ringFrame:SetSize(ringSpan, ringSpan)

    local total = #ringAllBtns
    local step = (total > 0) and (2 * math_pi / total) or 0
    for i, btn in ipairs(ringAllBtns) do
        local angle = (math_pi * 0.5) - (i - 1) * step
        local dx = math_floor(math_cos(angle) * radius + 0.5)
        local dy = math_floor(math_sin(angle) * radius + 0.5)
        btn:ClearAllPoints()
        btn:SetSize(cellSz, cellSz)
        btn:SetPoint("CENTER", ringFrame, "CENTER", dx, dy)
        ApplyButtonIconTexture(btn, iconSz, useModern)
        if btn._spec and btn._spec.macroFn then
            btn:SetAttribute("macrotext", btn._spec.macroFn())
        end
        PaintCellState(btn, btn._markIndex ~= nil and currentTargetMark > 0 and btn._markIndex == currentTargetMark)
    end

    if toggleBtn then
        F.SkinFrame(toggleBtn, { rounded = true, bgAlpha = 0.90 })
        if toggleBtn._arrowTex and not toggleBtn._isHovered then
            local ar, ag, ab = F.GetAccent()
            toggleBtn._arrowTex:SetVertexColor(ar, ag, ab, 1)
        end
    end
end

local function EnsureRing()
    if anchorFrame then return end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkRingCreate", function()
            if mod._active then
                EnsureRing()
                LayoutRing()
                mod:RefreshVisibility()
            end
        end)
        return
    end

    -- 1) 外层 anchorFrame（承载边缘触发箭头 + 目标存在状态驱动）
    anchorFrame = CreateFrame("Frame", "kkowoUI_MarkRingAnchor", _G.UIParent, "SecureHandlerStateTemplate")
    anchorFrame:SetSize(20, 20)
    anchorFrame:SetFrameStrata("MEDIUM")
    anchorFrame:SetFrameLevel(10)
    anchorFrame:Hide()

    -- 2) 内层 ringFrame（默认隐藏，绝不挂 visibility StateDriver）
    ringFrame = CreateFrame("Frame", "kkowoUI_MarkRing", anchorFrame, "SecureHandlerBaseTemplate")
    ringFrame:SetSize(140, 140)
    ringFrame:SetFrameStrata("MEDIUM")
    ringFrame:SetFrameLevel(20)
    ringFrame:Hide()

    -- 目标丢失时由安全环境强制收起 ringFrame
    if anchorFrame.SetFrameRef then
        pcall(anchorFrame.SetFrameRef, anchorFrame, "ringFrame", ringFrame)
    end
    anchorFrame:SetAttribute("_onstate-targetexists", [[
        local ring = self:GetFrameRef("ringFrame")
        if ring and newstate ~= 1 and newstate ~= "1" then
            ring:Hide()
        end
    ]])

    -- 3) 边缘小箭头触发按钮（SecureHandlerClickTemplate，战斗内外安全切换圆环）
    toggleBtn = CreateFrame("Button", "kkowoUI_MarkRingToggle", anchorFrame, "SecureHandlerClickTemplate")
    toggleBtn:SetSize(20, 20)
    toggleBtn:SetPoint("CENTER", anchorFrame, "CENTER", 0, 0)
    toggleBtn:RegisterForClicks("LeftButtonUp")
    toggleBtn:SetAttribute("useOnKeyDown", false)
    if toggleBtn.SetFrameRef then
        pcall(toggleBtn.SetFrameRef, toggleBtn, "ringFrame", ringFrame)
    end
    toggleBtn:SetAttribute("_onclick", [[
        local ring = self:GetFrameRef("ringFrame")
        if not ring then return end
        if ring:IsShown() then
            ring:Hide()
        else
            ring:Show()
        end
    ]])
    F.SkinFrame(toggleBtn, { rounded = true, bgAlpha = 0.90 })
    local arrowTex = toggleBtn:CreateTexture(nil, "ARTWORK", nil, 1)
    arrowTex:SetSize(15, 15)
    arrowTex:SetPoint("CENTER", toggleBtn, "CENTER", 0, 0)
    pcall(arrowTex.SetTexture, arrowTex, F.MEDIA .. "Icons\\ArrowRight.tga", nil, nil, "TRILINEAR")
    DisablePixelSnap(arrowTex)
    local ar, ag, ab = F.GetAccent()
    arrowTex:SetVertexColor(ar, ag, ab, 1)
    toggleBtn._arrowTex = arrowTex

    toggleBtn:SetScript("OnEnter", function(self)
        self._isHovered = true
        local cr, cg, cb = F.GetAccent()
        if self._arrowTex then self._arrowTex:SetVertexColor(1, 1, 1, 1) end
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT", 4, 0)
            GameTooltip:AddLine("目标标记圆环", cr, cg, cb)
            GameTooltip:AddLine("左键点击展开/收起 11 键安全圆环（战斗可用）", 0.84, 0.87, 0.91)
            GameTooltip:Show()
        end
    end)
    toggleBtn:SetScript("OnLeave", function(self)
        self._isHovered = false
        local cr, cg, cb = F.GetAccent()
        if self._arrowTex then self._arrowTex:SetVertexColor(cr, cg, cb, 1) end
        if GameTooltip then GameTooltip:Hide() end
    end)

    -- 4) 环上 11 枚安全按钮（8 标记 + 清除 + 就位 + 倒数），点击后安全环境自动收起
    local function attachRingButton(btn, tipTitle, tipSub)
        if type(_G.SecureHandlerWrapScript) == "function" then
            pcall(_G.SecureHandlerWrapScript, btn, "OnClick", ringFrame, nil, "owner:Hide()")
        end
        btn:SetScript("OnEnter", function(self)
            self._isHovered = true
            PaintCellState(self, self._markIndex ~= nil and currentTargetMark == self._markIndex)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT", 4, 0)
                local title = tipTitle
                if self._spec and self._spec.id == "pull" then
                    title = self._spec.label .. " (" .. tostring(mod:GetDB().pullSeconds or 10) .. "秒)"
                end
                local col = self._color or { 1, 1, 1 }
                GameTooltip:AddLine(title, col[1], col[2], col[3])
                if tipSub then
                    GameTooltip:AddLine(tipSub, 0.82, 0.85, 0.89)
                end
                GameTooltip:Show()
            end
        end)
        btn:SetScript("OnLeave", function(self)
            self._isHovered = false
            PaintCellState(self, self._markIndex ~= nil and currentTargetMark == self._markIndex)
            if GameTooltip then GameTooltip:Hide() end
        end)
        ringAllBtns[#ringAllBtns + 1] = btn
    end

    for i, spec in ipairs(MARK_SPECS) do
        local btn = CreateCellButton(ringFrame, spec.color, "/tm " .. tostring(spec.index), true)
        btn._spec = spec
        btn._markIndex = spec.index
        ringMarkBtns[i] = btn
        attachRingButton(btn, "标记：" .. spec.name, "左键点击给当前目标上标记（再次点击清除）")
    end

    for i, spec in ipairs(ACTION_SPECS) do
        local macro = spec.macroFn and spec.macroFn() or spec.macro
        local btn = CreateCellButton(ringFrame, spec.color, macro, true)
        btn._spec = spec
        btn._actionColor = true
        ringActionBtns[i] = btn
        attachRingButton(btn, spec.label, nil)
    end
end

local function BindUnitFramePaint(frame, a2, a3)
    if not mod._active or not frame or F.IsForbiddenFrame(frame) then return end
    -- 兼容 DaylightUI 公开契约 (frame, parts, unit) 与防御性 (frame, unit, parts)
    local parts, unit = a2, a3
    if type(a2) == "string" and (type(a3) == "table" or a3 == nil) then
        unit, parts = a2, a3
    end
    local isTarget = (unit == "target")
    if not isTarget and unit == nil then
        local api = F.API()
        if api and type(api.GetUnitFrame) == "function" then
            local ok, tf = pcall(api.GetUnitFrame, "target")
            if ok and tf == frame then isTarget = true end
        end
    end
    if not isTarget then return end

    local newPortrait = (type(parts) == "table" and parts.portrait) or nil
    local prevPortrait = boundTargetPortrait
    boundTargetPortrait = newPortrait
    local resolvedPortrait, resolvedSize = ResolvePortraitRegion()
    local newShown = resolvedPortrait ~= nil
    local newStrata, newLevel = ResolveHostLayer(resolvedPortrait, frame)
    if boundTargetFrame == frame and prevPortrait == newPortrait
        and boundPortraitShown == newShown and boundPortraitSize == resolvedSize
        and boundHostStrata == newStrata and boundHostLevel == newLevel
        and anchorFrame ~= nil then
        return
    end
    boundTargetFrame = frame
    boundPortraitShown = newShown
    boundPortraitSize = resolvedSize
    boundHostStrata = newStrata
    boundHostLevel = newLevel

    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkRingLayout", function()
            if not mod._active then return end
            EnsureRing()
            LayoutRing()
            mod:RefreshVisibility()
        end)
        return
    end
    EnsureRing()
    LayoutRing()
    mod:RefreshVisibility()
end

----------------------------------------------------------------------
--  2. 独立横条模式（"bar" 模式，向后兼容）
----------------------------------------------------------------------
local function LayoutBar()
    if not barFrame then return end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkBarLayout", LayoutBar)
        return
    end
    local db = mod:GetDB()
    local showBg = db.showBackdrop ~= false
    local useModern = (db.iconPack or "modern") ~= "blizzard"
    local iconSz = math_max(16, math_min(32, math_floor((F.PlainNumber(db.iconSize, 20) or 20) + 0.5)))
    local cellSz = iconSz + 6
    local gap = 2
    local padX = showBg and 6 or 2
    local padY = showBg and 4 or 2
    local sepSpace = 9

    if showBg then
        F.SkinFrame(barFrame, { rounded = true })
    end

    local x = padX
    for _, btn in ipairs(markBtns) do
        btn:ClearAllPoints()
        btn:SetSize(cellSz, cellSz)
        btn:SetPoint("LEFT", barFrame, "LEFT", x, 0)
        ApplyButtonIconTexture(btn, iconSz, useModern)
        PaintCellState(btn, currentTargetMark > 0 and btn._markIndex == currentTargetMark)
        x = x + cellSz + gap
    end

    if sepTex then
        sepTex:ClearAllPoints()
        sepTex:SetWidth(1)
        sepTex:SetHeight(math_max(10, cellSz - 8))
        sepTex:SetPoint("LEFT", barFrame, "LEFT", x + math_floor((sepSpace - gap) / 2), 0)
        sepTex:SetColorTexture(1, 1, 1, showBg and 0.16 or 0.24)
    end
    x = x + (sepSpace - gap)

    for _, btn in ipairs(actionBtns) do
        btn:ClearAllPoints()
        btn:SetSize(cellSz, cellSz)
        btn:SetPoint("LEFT", barFrame, "LEFT", x, 0)
        ApplyButtonIconTexture(btn, iconSz, useModern)
        if btn._spec and btn._spec.macroFn then
            btn:SetAttribute("macrotext", btn._spec.macroFn())
        end
        PaintCellState(btn, false)
        x = x + cellSz + gap
    end

    barFrame:SetSize(x - gap + padX, cellSz + padY * 2)
    SyncAlpha()
end

local function CreateBar()
    if barFrame then return end
    barFrame = CreateFrame("Frame", "kkowoUI_MarkBar", _G.UIParent)
    barFrame:SetSize(310, 32)
    barFrame:SetFrameStrata("MEDIUM")
    barFrame:SetFrameLevel(20)
    barFrame:EnableMouse(true)
    sepTex = barFrame:CreateTexture(nil, "ARTWORK")

    barFrame:SetScript("OnEnter", function()
        isHovered = true
        SyncAlpha()
    end)
    barFrame:SetScript("OnLeave", ScheduleLeaveCheck)

    for i, spec in ipairs(MARK_SPECS) do
        local btn = CreateCellButton(barFrame, spec.color, "/tm " .. tostring(spec.index), false)
        btn._spec = spec
        btn._markIndex = spec.index
        btn:SetScript("OnEnter", function(self)
            isHovered = true
            self._isHovered = true
            SyncAlpha()
            PaintCellState(self, currentTargetMark == spec.index)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM", 0, -4)
                GameTooltip:AddLine("标记：" .. spec.name, spec.color[1], spec.color[2], spec.color[3])
                GameTooltip:AddLine("左键点击给当前目标上标记（再次点击清除）", 0.82, 0.85, 0.89)
                GameTooltip:Show()
            end
        end)
        btn:SetScript("OnLeave", function(self)
            self._isHovered = false
            PaintCellState(self, currentTargetMark == spec.index)
            if GameTooltip then GameTooltip:Hide() end
            ScheduleLeaveCheck()
        end)
        markBtns[i] = btn
    end

    for i, spec in ipairs(ACTION_SPECS) do
        local macro = spec.macroFn and spec.macroFn() or spec.macro
        local btn = CreateCellButton(barFrame, spec.color, macro, false)
        btn._spec = spec
        btn._actionColor = true
        btn:SetScript("OnEnter", function(self)
            isHovered = true
            self._isHovered = true
            SyncAlpha()
            PaintCellState(self, false)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM", 0, -4)
                local title = spec.label
                if spec.id == "pull" then
                    title = spec.label .. " (" .. tostring(mod:GetDB().pullSeconds or 10) .. "秒)"
                end
                GameTooltip:AddLine(title, spec.color[1], spec.color[2], spec.color[3])
                GameTooltip:Show()
            end
        end)
        btn:SetScript("OnLeave", function(self)
            self._isHovered = false
            PaintCellState(self, false)
            if GameTooltip then GameTooltip:Hide() end
            ScheduleLeaveCheck()
        end)
        actionBtns[i] = btn
    end

    F.RegisterMover(barFrame, "MarkBar", "快捷标记条", { "TOP", _G.UIParent, "TOP", 0, -44 })
end

----------------------------------------------------------------------
--  3. 模式与显隐调度（严格战斗安全）
----------------------------------------------------------------------
local function SetRingDrivers(enable)
    if not anchorFrame then return end
    if enable then
        if not ringDriversActive then
            if type(_G.RegisterStateDriver) == "function" then
                pcall(_G.RegisterStateDriver, anchorFrame, "visibility", "[@target,exists] show; hide")
                pcall(_G.RegisterStateDriver, anchorFrame, "targetexists", "[@target,exists] 1; 0")
            end
            ringDriversActive = true
        end
    else
        if ringDriversActive then
            if type(_G.UnregisterStateDriver) == "function" then
                pcall(_G.UnregisterStateDriver, anchorFrame, "visibility")
                pcall(_G.UnregisterStateDriver, anchorFrame, "targetexists")
            end
            ringDriversActive = false
        end
        if ringFrame then ringFrame:Hide() end
        anchorFrame:Hide()
    end
end

local function UpdateVisibility()
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkBarVis", UpdateVisibility)
        return
    end
    local db = mod:GetDB()
    local allowed = mod._active and (not db.hideWithoutPermission or HasMarkPermission())
    local mode = GetCurrentMode()

    if not allowed then
        if barFrame then barFrame:Hide() end
        SetRingDrivers(false)
        return
    end

    if mode == "ring" then
        -- "ring" 模式完全隐藏独立横条 barFrame，启用外层 anchorFrame 状态驱动
        if barFrame then barFrame:Hide() end
        EnsureRing()
        LayoutRing()
        SetRingDrivers(true)
        RefreshTargetMarkHighlight()
    else
        -- "bar" 模式关闭圆环并恢复原有独立横条
        SetRingDrivers(false)
        CreateBar()
        LayoutBar()
        if barFrame then
            barFrame:Show()
            RefreshTargetMarkHighlight()
            SyncAlpha()
        end
    end
end

function mod:RefreshVisibility()
    UpdateVisibility()
end

function mod:SetMode(mode)
    local nextMode = (mode == "bar") and "bar" or "ring"
    self:GetDB().mode = nextMode
    UpdateVisibility()
    return nextMode
end

function mod:GetRingFrames()
    return {
        anchor = anchorFrame,
        toggle = toggleBtn,
        ring = ringFrame,
        buttons = ringAllBtns,
        markButtons = ringMarkBtns,
        actionButtons = ringActionBtns,
        bar = barFrame,
    }
end

function mod:OnEnable()
    InstallGlobalRaidIconHook()
    if not unitPaintHandle and F.me and type(F.me.Paint) == "function" then
        local ok, h = pcall(F.me.Paint, "unit", BindUnitFramePaint)
        if ok and h then unitPaintHandle = h end
    end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkBarCreate", function()
            if not mod._active then return end
            CreateBar()
            EnsureRing()
            LayoutBar()
            LayoutRing()
            UpdateVisibility()
        end)
    else
        CreateBar()
        EnsureRing()
        LayoutBar()
        LayoutRing()
        UpdateVisibility()
    end
    self:RegisterEvent("GROUP_ROSTER_UPDATE", UpdateVisibility)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        UpdateVisibility()
        SyncAllRaidIcons()
    end)
    self:RegisterEvent("PLAYER_TARGET_CHANGED", RefreshTargetMarkHighlight)
    self:RegisterEvent("RAID_TARGET_UPDATE", RefreshTargetMarkHighlight)
    SyncAllRaidIcons()
end

function mod:OnDisable()
    SyncAllRaidIcons()
    if unitPaintHandle then
        local api = F.API()
        if api and type(api.Off) == "function" then pcall(api.Off, unitPaintHandle) end
        unitPaintHandle = nil
    end
    F.RunOutOfCombat("kkowoUI_MarkBarVis", function()
        if not mod._active then
            if barFrame then barFrame:Hide() end
            SetRingDrivers(false)
        end
    end)
end

function mod:OnThemeChanged()
    LayoutBar()
    LayoutRing()
end
