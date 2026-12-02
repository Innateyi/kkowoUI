----------------------------------------------------------------------
--  kkowoUI_Integrations — CompanionSkin.lua
--  同风格扩展插件运行时美化（零侵入弱表架构，停用即还原）：
--    • Scales-kkowo（装备评分窗口与设置页）
--    • OpenMap-kkowo（大地图菜单/图钉/笔记/副本选择等非画布弹窗；绝不触碰地图 ScrollContainer 与 PadView）
--    • ForeverFishing-kkowo（钓鱼设置/图鉴/路线/诊断等非受保护窗口；绝不改写安全钓鱼条属性与布局）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, setmetatable, type =
    ipairs, pairs, pcall, setmetatable, type
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local InCombatLockdown = InCombatLockdown

local mod = F.RegisterModule("companionSkin", {
    title = "扩展插件美化",
    desc = "将重建插件的非战斗窗口统一为暗玻璃圆角与柔和淡入风格。",
    group = "appearance",
    order = 12,
    defaults = {
        enabled = true,
        skinScales = true,
        skinOpenMap = true,
        skinFishing = true,
        panelFade = true,
    },
})

local SCALES_FRAMES = {
    "ScalesFrame",
    "ScalesOptionsFrame",
}

local OPENMAP_FRAMES = {
    "OpenMapMenu",
    "OpenMapPins",
    "OpenMapPinEditor",
    "OpenMapPinsCode",
    "OpenMapNoteEditor",
    "OpenMapNotesExport",
    "OpenMapNews",
    "OpenMapReport",
    "OpenMapDungeonChooser",
}

-- 仅美化非受保护的设置/图鉴/日志窗口；严禁触碰 ForeverFishingBar / ForeverFishingTools / ForeverFishingCastActionButton
local FISHING_FRAMES = {
    "ForeverFishingSettings",
    "ForeverFishingJournal",
    "ForeverFishingJournalRoutePicker",
    "ForeverFishingScanDiagnostics",
    "ForeverFishingCatchRecap",
    "ForeverFishingAchievementNotice",
}

local PROTECTED_SKIP = {
    ForeverFishingBar = true,
    ForeverFishingTools = true,
    ForeverFishingCastActionButton = true,
    WorldMapFrame = true,
}

-- 全部状态存于弱表，绝不向第三方框体写入任何字段
local skinOverlays = setmetatable({}, { __mode = "k" })
local hookedFrames = setmetatable({}, { __mode = "k" })
local mutedRegions = setmetatable({}, { __mode = "k" }) -- region -> origAlpha
local skinnedButtons = setmetatable({}, { __mode = "k" })
local skinnedList = {}
local activeMap = setmetatable({}, { __mode = "k" })

local function IsSafeFrame(f)
    if not f or type(f) ~= "table" then return false end
    if F.IsForbiddenFrame and F.IsForbiddenFrame(f) then return false end
    local name = f.GetName and F.PlainString(f:GetName(), nil) or nil
    if name and PROTECTED_SKIP[name] then return false end
    if f.IsProtected then
        local okP, prot = pcall(f.IsProtected, f)
        if okP and not F.IsSecret(prot) and prot == true then
            return false
        end
    end
    return true
end

local function MuteRegion(reg, mute)
    if not reg or F.IsForbiddenFrame(reg) then return end
    if mute then
        if mutedRegions[reg] == nil and reg.GetAlpha then
            local okA, a = pcall(reg.GetAlpha, reg)
            mutedRegions[reg] = (okA and F.PlainNumber(a, 1)) or 1
        end
        if reg.SetAlpha then pcall(reg.SetAlpha, reg, 0) end
    elseif mutedRegions[reg] ~= nil then
        local orig = mutedRegions[reg]
        mutedRegions[reg] = nil
        if reg.SetAlpha then pcall(reg.SetAlpha, reg, orig) end
    end
end

local function MuteFrameChrome(frame, mute)
    if not IsSafeFrame(frame) then return end
    -- 1) 静默原生 NineSlice / Bg / BorderContainer / 常见装饰纹理
    for _, key in ipairs({ "NineSlice", "Bg", "TopTileStreaks", "TitleBg", "Inset", "InsetBg" }) do
        local sub = frame[key]
        if sub and not F.IsForbiddenFrame(sub) then
            MuteRegion(sub, mute)
        end
    end
    -- 2) BackdropTemplate 边底（SetBackdropColor/BorderColor 不可靠还原，改用底层 regions 透明化或弱表记录）
    if frame.GetRegions then
        local okR, regs = pcall(function() return { frame:GetRegions() } end)
        if okR and type(regs) == "table" then
            for _, reg in ipairs(regs) do
                if reg and not F.IsForbiddenFrame(reg) and reg.GetObjectType then
                    local okT, objType = pcall(reg.GetObjectType, reg)
                    if okT and not F.IsSecret(objType) then
                        if objType == "Texture" then
                            local layer = reg.GetDrawLayer and F.PlainString(reg:GetDrawLayer(), nil) or nil
                            if layer == "BACKGROUND" or layer == "BORDER" then
                                MuteRegion(reg, mute)
                            end
                        elseif objType == "FontString" and mute and F.Theme and F.Theme.ApplyFont then
                            local okF, _, fSz = pcall(reg.GetFont, reg)
                            local sz = okF and F.PlainNumber(fSz, nil) or nil
                            if sz and sz >= 8 and sz <= 24 then
                                F.Theme.ApplyFont(reg, sz, "")
                            end
                        end
                    end
                end
            end
        end
    end
end

local function SkinChildButtons(frame, enable)
    if not (IsSafeFrame(frame) and frame.GetChildren) then return end
    local M = F.Motion
    local okC, children = pcall(function() return { frame:GetChildren() } end)
    if not (okC and type(children) == "table") then return end
    for _, child in ipairs(children) do
        if child and child ~= skinOverlays[frame] and IsSafeFrame(child) and child.GetObjectType then
            local okT, objType = pcall(child.GetObjectType, child)
            if okT and not F.IsSecret(objType) and objType == "Button" then
                local w = child.GetWidth and F.PlainNumber(child:GetWidth(), 0) or 0
                local h = child.GetHeight and F.PlainNumber(child:GetHeight(), 0) or 0
                if w >= 14 and h >= 14 and w <= 260 and h <= 44 then
                    if enable then
                        skinnedButtons[child] = true
                        if M and M.AttachButtonHover then
                            M.AttachButtonHover(child, { radius = 5, peakAlpha = 0.16, disabled = false })
                        end
                        local fs = child.GetFontString and child:GetFontString()
                        if fs and not F.IsForbiddenFrame(fs) and F.Theme and F.Theme.ApplyFont then
                            local okF, _, fSz = pcall(fs.GetFont, fs)
                            local sz = okF and F.PlainNumber(fSz, 12) or 12
                            F.Theme.ApplyFont(fs, sz, "")
                        end
                    elseif skinnedButtons[child] then
                        skinnedButtons[child] = nil
                        if M and M.AttachButtonHover then
                            M.AttachButtonHover(child, { disabled = true })
                        end
                    end
                end
            end
        end
    end
end

local function EnsureOverlay(frame)
    local ov = skinOverlays[frame]
    if ov then return ov end
    ov = CreateFrame("Frame", nil, frame)
    ov:SetAllPoints(frame)
    ov:EnableMouse(false)
    local lvl = F.PlainNumber(frame.GetFrameLevel and frame:GetFrameLevel(), 10) or 10
    ov:SetFrameLevel(lvl > 0 and (lvl - 1) or 0)
    skinOverlays[frame] = ov
    return ov
end

local function ApplyFrameSkin(frame, enable)
    if not IsSafeFrame(frame) then return end
    if InCombatLockdown and InCombatLockdown() then
        F.CombatDefer("kkowoUI_CompanionSkin_Pass", function()
            if mod._active then mod:OnRefresh() end
        end)
        return
    end

    local db = mod:GetDB()
    local M = F.Motion
    if enable then
        if not activeMap[frame] then
            activeMap[frame] = true
            skinnedList[#skinnedList + 1] = frame
        end
        MuteFrameChrome(frame, true)
        local ov = EnsureOverlay(frame)
        local lvl = F.PlainNumber(frame.GetFrameLevel and frame:GetFrameLevel(), 10) or 10
        ov:SetFrameLevel(lvl > 0 and (lvl - 1) or 0)
        if F.Theme and F.Theme.StyleRoundedPanel then
            F.Theme.StyleRoundedPanel(ov, {
                radius = 8,
                alpha = 0.93,
                borderAlpha = 0.88,
                borderLevel = 5,
                fade = false,
            })
        end
        ov:Show()
        SkinChildButtons(frame, true)
        if M and M.AttachPanelFade then
            M.AttachPanelFade(frame, {
                dy = -4,
                duration = 0.15,
                disabled = (db.panelFade == false),
            })
        end
        if not hookedFrames[frame] and frame.HookScript then
            hookedFrames[frame] = true
            pcall(frame.HookScript, frame, "OnShow", function(self)
                if mod._active and activeMap[self] then
                    MuteFrameChrome(self, true)
                    SkinChildButtons(self, true)
                end
            end)
        end
    else
        activeMap[frame] = nil
        MuteFrameChrome(frame, false)
        SkinChildButtons(frame, false)
        local ov = skinOverlays[frame]
        if ov then
            if F.StyleTokens and F.StyleTokens.ClearRoundedMask then
                F.StyleTokens.ClearRoundedMask(ov)
            end
            ov:Hide()
        end
        if M and M.AttachPanelFade then
            M.AttachPanelFade(frame, { disabled = true })
        end
    end
end

local function ApplyGroup(names, wantEnable)
    for _, name in ipairs(names) do
        local fr = _G[name]
        if fr then
            ApplyFrameSkin(fr, wantEnable)
        end
    end
end

local function RefreshAll()
    local db = mod:GetDB()
    local on = mod._active == true
    ApplyGroup(SCALES_FRAMES, on and db.skinScales ~= false)
    ApplyGroup(OPENMAP_FRAMES, on and db.skinOpenMap ~= false)
    ApplyGroup(FISHING_FRAMES, on and db.skinFishing ~= false)
end

-- 供测试与外部排查调用
mod.ApplyFrameSkin = ApplyFrameSkin
mod.RefreshAll = RefreshAll
mod.IsProtectedSkipName = function(name) return PROTECTED_SKIP[name] == true end

function mod:OnEnable()
    RefreshAll()
    self:RegisterEvent("ADDON_LOADED", function(_, _, addonName)
        local n = F.PlainString(addonName, "")
        if n == "Scales-kkowo" or n == "Scales"
            or n == "OpenMap-kkowo" or n == "OpenMap"
            or n == "ForeverFishing-kkowo" or n == "ForeverFishing" then
            if C_Timer and C_Timer.After then
                C_Timer.After(0.2, function() if mod._active then RefreshAll() end end)
            else
                RefreshAll()
            end
        end
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        if C_Timer and C_Timer.After then
            C_Timer.After(0.4, function() if mod._active then RefreshAll() end end)
        else
            RefreshAll()
        end
    end)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.6, function() if mod._active then RefreshAll() end end)
    end
end

function mod:OnDisable()
    for i = 1, #skinnedList do
        local fr = skinnedList[i]
        if fr then
            ApplyFrameSkin(fr, false)
        end
    end
    RefreshAll()
end

function mod:OnRefresh()
    RefreshAll()
end

function mod:OnThemeChanged()
    if mod._active then RefreshAll() end
end

function mod:BuildOptions(W, parent, y, enableSlot)
    local db = self:GetDB()
    local _, h

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "窗口平滑淡入",
        tooltip = "打开已美化的扩展插件窗口时播放柔和淡入动效。",
        getValue = function() return db.panelFade ~= false end,
        setValue = function(v) db.panelFade = v == true; if mod._active then RefreshAll() end end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "装备评分美化",
        tooltip = "统一装备评分窗口与设置页的暗玻璃圆角边框与字体。",
        getValue = function() return db.skinScales ~= false end,
        setValue = function(v) db.skinScales = v == true; if mod._active then RefreshAll() end end,
    }, {
        type = "toggle",
        text = "地图扩展美化",
        tooltip = "统一大地图图钉与笔记弹窗风格，不触碰地图画布。",
        getValue = function() return db.skinOpenMap ~= false end,
        setValue = function(v) db.skinOpenMap = v == true; if mod._active then RefreshAll() end end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "钓鱼助手美化",
        tooltip = "统一钓鱼设置、图鉴与统计弹窗风格，不改安全钓鱼条。",
        getValue = function() return db.skinFishing ~= false end,
        setValue = function(v) db.skinFishing = v == true; if mod._active then RefreshAll() end end,
    }, nil)
    y = y - h

    return y
end
