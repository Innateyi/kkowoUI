----------------------------------------------------------------------
--  kkowoUI_Integrations — CompanionSkin.lua
--  同风格扩展插件运行时美化（零侵入弱表架构，停用即还原）：
--    • Scales-kkowo（装备评分窗口与设置页）
--    • OpenMap-kkowo（大地图菜单/图钉/笔记/副本选择等非画布弹窗；绝不触碰地图 ScrollContainer 与 PadView）
--    • ForeverFishing-kkowo（钓鱼设置/诊断等非受保护窗口；绝不改写安全钓鱼条属性与布局）
--  美化档位：
--    • full ：静默窗口自身底/边贴图，叠暗玻璃圆角底板，统一字体与按钮悬停；
--    • light：自带美术底图的窗口（钓鱼图鉴的羊皮纸页面）只统一字体与按钮悬停，不动底图。
--  按需创建的窗口（OpenMap 图钉/笔记编辑器、钓鱼设置、Scales 主窗）在创建后下一帧补刷，
--  不再依赖登录/过图时机。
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

-- name -> { group = 设置开关分组, mode = "full" | "light" }
local FRAME_SPECS = {
    ScalesFrame                      = { group = "scales",  mode = "full" },
    ScalesOptionsFrame               = { group = "scales",  mode = "full" },
    OpenMapMenu                      = { group = "openmap", mode = "full" },
    OpenMapPins                      = { group = "openmap", mode = "full" },
    OpenMapPinEditor                 = { group = "openmap", mode = "full" },
    OpenMapPinsCode                  = { group = "openmap", mode = "full" },
    OpenMapNoteEditor                = { group = "openmap", mode = "full" },
    OpenMapNotesExport               = { group = "openmap", mode = "full" },
    OpenMapNews                      = { group = "openmap", mode = "full" },
    OpenMapReport                    = { group = "openmap", mode = "full" },
    OpenMapDungeonChooser            = { group = "openmap", mode = "full" },
    -- 仅美化非受保护的设置/诊断窗口；严禁触碰 ForeverFishingBar / ForeverFishingTools / ForeverFishingCastActionButton
    ForeverFishingSettings           = { group = "fishing", mode = "full" },
    ForeverFishingScanDiagnostics    = { group = "fishing", mode = "full" },
    -- 图鉴与路线选择是羊皮纸美术页面：只统一字体与悬停，保留原底图
    ForeverFishingJournal            = { group = "fishing", mode = "light" },
    ForeverFishingJournalRoutePicker = { group = "fishing", mode = "light" },
}
local FRAME_ORDER = {
    "ScalesFrame", "ScalesOptionsFrame",
    "OpenMapMenu", "OpenMapPins", "OpenMapPinEditor", "OpenMapPinsCode", "OpenMapNoteEditor",
    "OpenMapNotesExport", "OpenMapNews", "OpenMapReport", "OpenMapDungeonChooser",
    "ForeverFishingSettings", "ForeverFishingScanDiagnostics",
    "ForeverFishingJournal", "ForeverFishingJournalRoutePicker",
}

local PROTECTED_SKIP = {
    ForeverFishingBar = true,
    ForeverFishingTools = true,
    ForeverFishingCastActionButton = true,
    WorldMapFrame = true,
}

-- 只静默这些「纯底板」子件；Inset 是承载内容的子框体，不能整块调透明
local CHROME_KEYS = { "NineSlice", "Bg", "TopTileStreaks", "TitleBg", "InsetBg" }

-- 全部状态存于弱表，绝不向第三方框体写入任何字段
local skinOverlays = setmetatable({}, { __mode = "k" })
local hookedFrames = setmetatable({}, { __mode = "k" })
local mutedRegions = setmetatable({}, { __mode = "k" }) -- region -> origAlpha
local skinnedButtons = setmetatable({}, { __mode = "k" })
local origFonts = setmetatable({}, { __mode = "k" })    -- fontString -> { path, size, flags }
local fontOwners = setmetatable({}, { __mode = "k" })   -- frame -> { fontString, ... }
local skinnedList = {}
local activeMap = setmetatable({}, { __mode = "k" })    -- frame -> mode
local nameOf = setmetatable({}, { __mode = "k" })

local function GroupEnabled(group)
    if not mod._active then return false end
    local db = mod:GetDB()
    if group == "scales" then return db.skinScales ~= false end
    if group == "openmap" then return db.skinOpenMap ~= false end
    if group == "fishing" then return db.skinFishing ~= false end
    return false
end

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

-- 统一字体前记下原字体，停用时逐个写回
local function SkinFont(owner, fs, size)
    if not (fs and fs.GetFont and F.Theme and F.Theme.ApplyFont) then return end
    if not origFonts[fs] then
        local okF, path, sz, flags = pcall(fs.GetFont, fs)
        if not (okF and path) then return end
        origFonts[fs] = { path, sz, flags or "" }
        local list = fontOwners[owner]
        if not list then
            list = {}
            fontOwners[owner] = list
        end
        list[#list + 1] = fs
    end
    F.Theme.ApplyFont(fs, size, "")
end

local function RestoreFonts(owner)
    local list = fontOwners[owner]
    if not list then return end
    for i = 1, #list do
        local fs = list[i]
        local o = fs and origFonts[fs]
        if o and fs.SetFont then
            pcall(fs.SetFont, fs, o[1], o[2], o[3])
        end
        if fs then origFonts[fs] = nil end
    end
    fontOwners[owner] = nil
end

local function MuteFrameChrome(frame, mute, mode)
    if not IsSafeFrame(frame) then return end
    local full = mode ~= "light"
    -- 1) 静默原生 NineSlice / Bg / 常见装饰纹理（light 档不动底图）
    if full or not mute then
        for _, key in ipairs(CHROME_KEYS) do
            local sub = frame[key]
            if sub and not F.IsForbiddenFrame(sub) then
                MuteRegion(sub, mute)
            end
        end
    end
    -- 2) 窗口自身的底/边贴图（BackdropTemplate 等）透明化；字体统一
    if frame.GetRegions then
        local okR, regs = pcall(function() return { frame:GetRegions() } end)
        if okR and type(regs) == "table" then
            for _, reg in ipairs(regs) do
                if reg and not F.IsForbiddenFrame(reg) and reg.GetObjectType then
                    local okT, objType = pcall(reg.GetObjectType, reg)
                    if okT and not F.IsSecret(objType) then
                        if objType == "Texture" then
                            if full or not mute then
                                local layer = reg.GetDrawLayer and F.PlainString(reg:GetDrawLayer(), nil) or nil
                                if layer == "BACKGROUND" or layer == "BORDER" then
                                    MuteRegion(reg, mute and full)
                                end
                            end
                        elseif objType == "FontString" and mute then
                            local okF, _, fSz = pcall(reg.GetFont, reg)
                            local sz = okF and F.PlainNumber(fSz, nil) or nil
                            if sz and sz >= 8 and sz <= 24 then
                                SkinFont(frame, reg, sz)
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
                        if fs and not F.IsForbiddenFrame(fs) then
                            local okF, _, fSz = pcall(fs.GetFont, fs)
                            SkinFont(frame, fs, okF and F.PlainNumber(fSz, 12) or 12)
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

local ApplyFrameSkin

-- 战斗中被推迟的启用/停用：脱战后按当前状态重放（停用时 mod._active 已为 false，也必须还原）
local function ReplayAfterCombat()
    if mod._active then
        mod:OnRefresh()
    else
        for i = 1, #skinnedList do
            local fr = skinnedList[i]
            if fr and activeMap[fr] then ApplyFrameSkin(fr, false) end
        end
    end
end

ApplyFrameSkin = function(frame, enable, mode)
    if not IsSafeFrame(frame) then return end
    if InCombatLockdown and InCombatLockdown() then
        F.CombatDefer("kkowoUI_CompanionSkin_Pass", ReplayAfterCombat)
        return
    end
    if mode == nil then
        local nm = nameOf[frame] or (frame.GetName and F.PlainString(frame:GetName(), nil))
        local spec = nm and FRAME_SPECS[nm]
        mode = spec and spec.mode or "full"
    end

    local db = mod:GetDB()
    local M = F.Motion
    if enable then
        if not activeMap[frame] then
            skinnedList[#skinnedList + 1] = frame
        end
        activeMap[frame] = mode
        MuteFrameChrome(frame, true, mode)
        if mode == "full" then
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
        end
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
                local m = activeMap[self]
                if mod._active and m then
                    MuteFrameChrome(self, true, m)
                    SkinChildButtons(self, true)
                end
            end)
        end
    else
        activeMap[frame] = nil
        MuteFrameChrome(frame, false, "full")
        SkinChildButtons(frame, false)
        RestoreFonts(frame)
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

local function ApplyByName(name)
    local spec = FRAME_SPECS[name]
    local fr = spec and _G[name]
    if not fr then return end
    nameOf[fr] = name
    local want = GroupEnabled(spec.group)
    if want or activeMap[fr] then
        ApplyFrameSkin(fr, want, spec.mode)
    end
end

local function RefreshAll()
    for i = 1, #FRAME_ORDER do
        ApplyByName(FRAME_ORDER[i])
    end
end

-- 按需创建的窗口：CreateFrame 后置钩子只做一次名字查表，命中后下一帧（子件建好后）补刷
local pendingNames = {}
local pendingScheduled = false
local createHooked = false

local function FlushPending()
    pendingScheduled = false
    for name in pairs(pendingNames) do
        pendingNames[name] = nil
        if mod._active then ApplyByName(name) end
    end
end

local function OnFrameCreated(_, name)
    if not mod._active or type(name) ~= "string" or not FRAME_SPECS[name] then return end
    pendingNames[name] = true
    if not pendingScheduled then
        pendingScheduled = true
        if C_Timer and C_Timer.After then
            C_Timer.After(0, FlushPending)
        else
            FlushPending()
        end
    end
end

local function EnsureCreateHook()
    if createHooked or not _G.hooksecurefunc then return end
    createHooked = true
    _G.hooksecurefunc("CreateFrame", OnFrameCreated)
end

-- 供测试与外部排查调用
mod.ApplyFrameSkin = ApplyFrameSkin
mod.RefreshAll = RefreshAll
mod.IsProtectedSkipName = function(name) return PROTECTED_SKIP[name] == true end
mod.GetFrameMode = function(name) local s = FRAME_SPECS[name]; return s and s.mode or nil end

function mod:OnEnable()
    EnsureCreateHook()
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
        if fr and activeMap[fr] then
            ApplyFrameSkin(fr, false)
        end
    end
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
