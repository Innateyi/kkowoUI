----------------------------------------------------------------------
--  kkowoUI — QoL/MarkBar.lua
--  现代扁平矢量团队标记条（DaylightUI Plugin）：
--    • 8 枚高清矢量团队标记（骷髅/红叉/方块/月亮/三角/菱形/大饼/星星）+ 清除/就位/开怪倒数
--    • 全部按钮使用 SecureActionButtonTemplate + useOnKeyDown = false，16001 战斗内外零 taint
--    • 实时监听目标当前标记（RAID_TARGET_UPDATE / PLAYER_TARGET_CHANGED）并高亮对应按钮（保密值安全）
--    • 保留全局 SetRaidTargetIconTexture 高清图集替换钩子；已彻底移除旧版 EUI 姓名板尺寸干预
--    • 接入 DaylightUI.API.Skin + F.RegisterMover（/dui unlock 自由拖拽）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_max, math_min, pairs, pcall, tostring, type =
    ipairs, math.floor, math.max, math.min, pairs, pcall, tostring, type
local setmetatable = setmetatable
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GameTooltip = _G.GameTooltip

local mod = F.RegisterModule("markBar", {
    title = "快捷标记条",
    desc = "提供团队快捷标记、就位确认与开怪倒数按钮，并可选替换为高清团队标记图集。",
    group = "qol",
    order = 40,
    defaults = {
        enabled = true,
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

local barFrame = nil
local sepTex = nil
local markBtns = {}
local actionBtns = {}
local isHovered = false
local currentTargetMark = 0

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
    local hovered = btn._isHovered == true
    local col = btn._color or { 0.85, 0.88, 0.92 }
    if hovered then
        btn._cellBg:SetColorTexture(col[1], col[2], col[3], 0.22)
        btn._underline:SetColorTexture(col[1], col[2], col[3], 0.95)
        btn._underline:Show()
        if btn._icon then btn._icon:SetAlpha(1.0) end
    elseif isActive then
        btn._cellBg:SetColorTexture(col[1], col[2], col[3], 0.16)
        btn._underline:SetColorTexture(col[1], col[2], col[3], 0.92)
        btn._underline:Show()
        if btn._icon then btn._icon:SetAlpha(1.0) end
    else
        local showBg = mod:GetDB().showBackdrop ~= false
        btn._cellBg:SetColorTexture(1, 1, 1, showBg and 0.035 or 0)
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
end

local function LayoutAndStyle()
    if not barFrame then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkBarLayout", LayoutAndStyle)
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
        btn._icon:SetSize(iconSz, iconSz)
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
        btn._icon:SetSize(iconSz, iconSz)
        pcall(btn._icon.SetTexture, btn._icon, MARK_DIR .. btn._spec.file, nil, nil, "TRILINEAR")
        DisablePixelSnap(btn._icon)
        PaintCellState(btn, false)
        x = x + cellSz + gap
    end

    barFrame:SetSize(x - gap + padX, cellSz + padY * 2)
    SyncAlpha()
end

local function UpdateVisibility()
    if not barFrame then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkBarVis", UpdateVisibility)
        return
    end
    local db = mod:GetDB()
    if not mod._active then
        barFrame:Hide()
        return
    end
    if db.hideWithoutPermission and not HasMarkPermission() then
        barFrame:Hide()
    else
        barFrame:Show()
        RefreshTargetMarkHighlight()
        SyncAlpha()
    end
end

local function CreateCellButton(parent, color, macroText)
    local btn = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
    btn._color = color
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

local function CreateBar()
    if barFrame then return end
    barFrame = CreateFrame("Frame", "kkowoUI_MarkBar", _G.UIParent)
    barFrame:SetSize(310, 32)
    barFrame:SetFrameStrata("HIGH")
    barFrame:EnableMouse(true)
    sepTex = barFrame:CreateTexture(nil, "ARTWORK")

    barFrame:SetScript("OnEnter", function()
        isHovered = true
        SyncAlpha()
    end)
    barFrame:SetScript("OnLeave", ScheduleLeaveCheck)

    for i, spec in ipairs(MARK_SPECS) do
        local btn = CreateCellButton(barFrame, spec.color, "/tm " .. tostring(spec.index))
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
        local btn = CreateCellButton(barFrame, spec.color, macro)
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

function mod:OnEnable()
    InstallGlobalRaidIconHook()
    if not barFrame and _G.InCombatLockdown and _G.InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MarkBarCreate", function()
            if not mod._active then return end
            CreateBar()
            LayoutAndStyle()
            UpdateVisibility()
        end)
    else
        CreateBar()
        LayoutAndStyle()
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
    if barFrame then
        F.RunOutOfCombat("kkowoUI_MarkBarVis", function()
            if barFrame and not mod._active then barFrame:Hide() end
        end)
    end
end

function mod:OnThemeChanged()
    LayoutAndStyle()
end
