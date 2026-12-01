----------------------------------------------------------------------
--  kkowoUI_Integrations — DamageMeterSkin.lua
--  零补丁美化 EllesmereUIDamageMeters：
--    • 悬停明细卡片（_ttFrame）：统一为 kkowoUI 圆角黑曜石类 PrettyTooltip 面板
--      （深色纵向渐变 + 顶色带 + 2px 亮顶边 + 外柔光 + 抗锯齿圆角）
--    • 明细内技能/目标条与技能图标：圆角进度条 + 圆角技能图标 + 柔和暗底轨
--    • 主伤害统计条（rowPool / stickyPlayer）：12.1 保密值安全 C++ 锚点圆角遮罩
--    • 100% 弱表、零污染、关闭即刻无损还原
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_max, math_min, pairs, pcall, select, setmetatable, tostring, type =
    ipairs, math.floor, math.max, math.min, pairs, pcall, select, setmetatable, tostring, type
local CreateFrame = CreateFrame
local C_Timer = C_Timer

local ST = F.StyleTokens

local mod = F.RegisterModule("damageMeterSkin", {
    title = "伤害统计美化",
    desc = "为伤害统计主进度条与悬停明细卡应用统一圆角与卡片样式。",
    group = "theme",
    order = 12,
    defaults = {
        enabled = true,
        skinTooltip = true,
        roundMainBars = true,
        barRadius = 4,
        tooltipRadius = 8,
        threatAlwaysShow = true,
    },
})

local EUI_ROUND_DIR = "Interface\\AddOns\\EllesmereUI\\media\\rounded\\"
local skinnedBars = setmetatable({}, { __mode = "k" })
local skinnedIcons = setmetatable({}, { __mode = "k" })
local hookedSetTex = setmetatable({}, { __mode = "k" })
local hookedTooltip = setmetatable({}, { __mode = "k" })
local hookedWindow = setmetatable({}, { __mode = "k" })
local allTrackedBars = setmetatable({}, { __mode = "k" })
local allTrackedRows = setmetatable({}, { __mode = "k" })
local ttBgHosts = setmetatable({}, { __mode = "k" })
local cachedTT = nil
local dmHooked = false

local function IsSafe(f)
    return not F.IsForbiddenFrame(f)
end

local function GetDMInternals()
    local ns = F.EUI and F.EUI.GetModuleNS and F.EUI.GetModuleNS("EllesmereUIDamageMeters") or nil
    return ns and ns._dmInternals or nil, ns
end

local function GetBarRadius()
    local db = mod:GetDB()
    return math_max(2, math_min(8, math_floor((F.PlainNumber(db.barRadius, 4) or 4) + 0.5)))
end

local function GetTooltipRadius()
    local db = mod:GetDB()
    return math_max(4, math_min(12, math_floor((F.PlainNumber(db.tooltipRadius, 8) or 8) + 0.5)))
end

local function SetupNineSliceMask(mask, rad)
    local path = (ST and ST.ResolveMaskPath) and select(1, ST.ResolveMaskPath(rad))
        or (EUI_ROUND_DIR .. "rounded-" .. tostring(rad) .. ".tga")
    if mask.SetBlockingLoadsRequested then
        pcall(mask.SetBlockingLoadsRequested, mask, true)
    end
    pcall(mask.SetTexture, mask, path, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    if mask.SetTextureSliceMargins then
        pcall(mask.SetTextureSliceMargins, mask, rad, rad, rad, rad)
    end
    local sm = _G.Enum and _G.Enum.UITextureSliceMode and _G.Enum.UITextureSliceMode.Stretched
    if sm and mask.SetTextureSliceMode then
        pcall(mask.SetTextureSliceMode, mask, sm)
    end
end

local dmBarTexBusy = false

-- 为单个 StatusBar 的填充贴图附加独立圆角 MaskTexture：
-- 锚点直接 SetAllPoints(fillTex)（纯 C++ 引擎锚定，零 Lua 宽度测量，100% 兼容 12.1 保密数值条）
local function ApplyRoundedStatusBar(fillBar, enable, rad, addTrack)
    if not IsSafe(fillBar) then return end
    local tex = fillBar.GetStatusBarTexture and fillBar:GetStatusBarTexture() or nil
    local rec = skinnedBars[fillBar]
    allTrackedBars[fillBar] = true

    if not enable then
        if rec then
            if rec.attachedTex and rec.mask and rec.attachedTex.RemoveMaskTexture then
                pcall(rec.attachedTex.RemoveMaskTexture, rec.attachedTex, rec.mask)
            end
            rec.attachedTex = nil
            if rec.origFillTex then
                if tex and tex.SetTexture then
                    pcall(tex.SetTexture, tex, rec.origFillTex)
                elseif fillBar.SetStatusBarTexture then
                    dmBarTexBusy = true
                    pcall(fillBar.SetStatusBarTexture, fillBar, rec.origFillTex)
                    dmBarTexBusy = false
                end
                rec.origFillTex = nil
                rec.appliedFillTex = nil
            end
            if rec.track then rec.track:Hide() end
            if rec.trackMask and rec.track and rec.track.RemoveMaskTexture then
                pcall(rec.track.RemoveMaskTexture, rec.track, rec.trackMask)
                rec.trackMasked = false
            end
        end
        return
    end

    if not rec then
        rec = {}
        skinnedBars[fillBar] = rec
    end

    -- 统一主伤害条/明细条材质为自制立体液态玻璃条体：
    -- 直接改 fillTex:SetTexture 绝不重置机密伤害 StatusBar 进度，按 appliedFillTex 幂等防副本内反复 OnShow 脱罩
    local texOn = ST and ST.IsFXEnabled and ST.IsFXEnabled("fx_barTexture")
    if texOn then
        local wantFill = ST.GetBarFillTexture and ST.GetBarFillTexture(false) or nil
        if wantFill and rec.appliedFillTex ~= wantFill then
            local curP = nil
            if tex and tex.GetTexture then
                local okP, rawP = pcall(tex.GetTexture, tex)
                if okP and not F.IsSecret(rawP) then curP = rawP end
            end
            local already = curP and ST.SameTexturePath and ST.SameTexturePath(curP, wantFill)
            if rec.origFillTex == nil and curP and not already then
                rec.origFillTex = curP
            end
            if not already then
                if tex and tex.SetTexture then
                    pcall(tex.SetTexture, tex, wantFill)
                elseif fillBar.SetStatusBarTexture then
                    dmBarTexBusy = true
                    pcall(fillBar.SetStatusBarTexture, fillBar, wantFill)
                    dmBarTexBusy = false
                    tex = fillBar.GetStatusBarTexture and fillBar:GetStatusBarTexture() or tex
                end
            end
            rec.appliedFillTex = wantFill
        end
    elseif rec.origFillTex then
        if tex and tex.SetTexture then
            pcall(tex.SetTexture, tex, rec.origFillTex)
        elseif fillBar.SetStatusBarTexture then
            dmBarTexBusy = true
            pcall(fillBar.SetStatusBarTexture, fillBar, rec.origFillTex)
            dmBarTexBusy = false
            tex = fillBar.GetStatusBarTexture and fillBar:GetStatusBarTexture() or tex
        end
        rec.origFillTex = nil
        rec.appliedFillTex = nil
    end

    if not rec.mask and fillBar.CreateMaskTexture then
        rec.mask = fillBar:CreateMaskTexture()
    end
    if rec.mask and rec.rad ~= rad then
        SetupNineSliceMask(rec.mask, rad)
        rec.rad = rad
    end
    if tex and rec.mask and tex.AddMaskTexture then
        if rec.attachedTex and rec.attachedTex ~= tex and rec.attachedTex.RemoveMaskTexture then
            pcall(rec.attachedTex.RemoveMaskTexture, rec.attachedTex, rec.mask)
            rec.attachedTex = nil
        end
        rec.mask:ClearAllPoints()
        rec.mask:SetAllPoints(tex)
        if rec.attachedTex ~= tex then
            pcall(tex.AddMaskTexture, tex, rec.mask)
            rec.attachedTex = tex
        end
    end

    if addTrack then
        if not rec.track then
            local tr = fillBar:CreateTexture(nil, "BACKGROUND", nil, -4)
            tr:SetAllPoints(fillBar)
            tr:SetColorTexture(0.05, 0.055, 0.075, 0.55)
            rec.track = tr
        end
        if not rec.trackMask and fillBar.CreateMaskTexture then
            rec.trackMask = fillBar:CreateMaskTexture()
            rec.trackMask:SetAllPoints(fillBar)
        end
        if rec.trackMask and rec.trackRad ~= rad then
            SetupNineSliceMask(rec.trackMask, rad)
            rec.trackRad = rad
        end
        if rec.track and rec.trackMask and not rec.trackMasked and rec.track.AddMaskTexture then
            pcall(rec.track.AddMaskTexture, rec.track, rec.trackMask)
            rec.trackMasked = true
        end
        if rec.track then rec.track:Show() end
    elseif rec.track then
        rec.track:Hide()
    end

    if not hookedSetTex[fillBar] and type(fillBar.SetStatusBarTexture) == "function" then
        hookedSetTex[fillBar] = true
        _G.hooksecurefunc(fillBar, "SetStatusBarTexture", function(self)
            if dmBarTexBusy then return end
            rec.appliedFillTex = nil
            if mod._active then
                local wantMain = mod:GetDB().roundMainBars ~= false
                local isTT = rec.isTooltipBar == true
                local on = isTT and (mod:GetDB().skinTooltip ~= false) or wantMain
                if on then
                    ApplyRoundedStatusBar(self, true, GetBarRadius(), isTT)
                end
            end
        end)
    end
end

-- 动态 CASC 技能/职业图标严格使用 64x64 整图圆角遮罩（ST.SetWholeIconMask + ST.AttachCustomMask），
-- 遵循 WoW 12.1 D3D12 铁律：绝不对动态游戏图标挂 9 宫格切片遮罩，杜绝整格空白或碎角
local function ApplyRoundedIcon(parentRow, iconTex, enable, rad, sizeHint)
    if not (IsSafe(parentRow) and IsSafe(iconTex)) then return end
    local rec = skinnedIcons[iconTex]
    if not enable then
        if rec and rec.mask then
            if ST and ST.DetachCustomMask then
                ST.DetachCustomMask(iconTex, rec.mask)
            elseif iconTex.RemoveMaskTexture then
                pcall(iconTex.RemoveMaskTexture, iconTex, rec.mask)
            end
        end
        return
    end
    if not rec then
        rec = {}
        skinnedIcons[iconTex] = rec
    end
    if not rec.mask and parentRow.CreateMaskTexture then
        rec.mask = parentRow:CreateMaskTexture()
    end
    if rec.mask then
        local sz = sizeHint or 16
        if rec.rad ~= rad or rec.sz ~= sz then
            if ST and ST.SetWholeIconMask then
                ST.SetWholeIconMask(rec.mask, rad, sz, sz, 0)
            end
            rec.rad = rad
            rec.sz = sz
        end
        rec.mask:ClearAllPoints()
        rec.mask:SetAllPoints(iconTex)
        if ST and ST.AttachCustomMask then
            ST.AttachCustomMask(parentRow, iconTex, rec.mask, { isIcon = true })
        elseif iconTex.AddMaskTexture then
            pcall(iconTex.AddMaskTexture, iconTex, rec.mask)
        end
    end
end

local function EnsureTTBgHost(tt)
    local host = ttBgHosts[tt]
    if host then return host end
    host = CreateFrame("Frame", nil, tt)
    host:SetPoint("TOPLEFT", tt, "TOPLEFT", -6, 5)
    host:SetPoint("BOTTOMRIGHT", tt, "BOTTOMRIGHT", 6, -6)
    host:EnableMouse(false)
    local lvl = F.PlainNumber(tt.GetFrameLevel and tt:GetFrameLevel(), 1) or 1
    pcall(host.SetFrameLevel, host, math_max(1, lvl))
    ttBgHosts[tt] = host
    return host
end

-- ---------------------------------------------------------------------------
-- 1) 悬停伤害明细卡（_ttFrame）圆角 PrettyTooltip 风格美化
-- ---------------------------------------------------------------------------
local function SkinBreakdownTooltip(tt)
    if not IsSafe(tt) then return end
    cachedTT = tt
    local db = mod:GetDB()
    local active = mod._active and db.skinTooltip ~= false
    local EUI = _G.EllesmereUI
    local bgHost = ttBgHosts[tt]

    if not active then
        if bgHost then
            F.Theme.HidePrettyCardOverlay(bgHost)
            bgHost:Hide()
        end
        F.Theme.HidePrettyCardOverlay(tt)
        if tt._bg and tt._bg.SetAlpha then pcall(tt._bg.SetAlpha, tt._bg, 1) end
        if tt._hdrBg and tt._hdrBg.SetAlpha then pcall(tt._hdrBg.SetAlpha, tt._hdrBg, 1) end
        if tt._fvRim and tt._fvRim.SetAlpha then pcall(tt._fvRim.SetAlpha, tt._fvRim, 1) end
        if tt._legacyBorder and tt._legacyBorder._frame then pcall(tt._legacyBorder._frame.Show, tt._legacyBorder._frame) end
    else
        bgHost = EnsureTTBgHost(tt)
        local lvl = F.PlainNumber(tt.GetFrameLevel and tt:GetFrameLevel(), 1) or 1
        pcall(bgHost.SetFrameLevel, bgHost, math_max(1, lvl))
        bgHost:Show()
        local ar, ag, ab = F.Theme.GetAccent()
        local rad = GetTooltipRadius()
        local ttMod = F.Modules and F.Modules.Get and F.Modules.Get("tooltipStyle")
        local ttDB = ttMod and ttMod.GetDB and ttMod:GetDB() or nil
        local unifiedAlpha = (ttDB and F.PlainNumber(ttDB.glassOpacity, nil)) or 0.80
        F.Theme.PaintPrettyCardOverlay(bgHost, ar, ag, ab, 28, {
            rounded = true,
            radius = rad,
            alpha = unifiedAlpha,
            haloAlpha = 0.22,
            headerTopAlpha = 0.30,
        })
        if tt._bg and tt._bg.SetAlpha then pcall(tt._bg.SetAlpha, tt._bg, 0) end
        if tt._hdrBg and tt._hdrBg.SetAlpha then pcall(tt._hdrBg.SetAlpha, tt._hdrBg, 0) end
        if tt._fvRim and tt._fvRim.SetAlpha then pcall(tt._fvRim.SetAlpha, tt._fvRim, 0) end
        if tt._legacyBorder and tt._legacyBorder._frame then pcall(tt._legacyBorder._frame.Hide, tt._legacyBorder._frame) end
        if EUI and type(EUI._hideBlizzardConfiguredBorder) == "function" then
            pcall(EUI._hideBlizzardConfiguredBorder, tt)
        end
    end

    local I = GetDMInternals()
    local barRad = GetBarRadius()
    if I and type(I._ttBars) == "table" then
        for _, b in ipairs(I._ttBars) do
            if type(b) == "table" then
                if b.fill then
                    local r = skinnedBars[b.fill]
                    if not r then r = {}; skinnedBars[b.fill] = r end
                    r.isTooltipBar = true
                    ApplyRoundedStatusBar(b.fill, active, barRad, true)
                end
                if b.row and b.spellIcon then
                    ApplyRoundedIcon(b.row, b.spellIcon, active, math_min(barRad, 4), 16)
                end
            end
        end
    end
    if type(tt._tgtBars) == "table" then
        for _, tb in ipairs(tt._tgtBars) do
            if type(tb) == "table" and tb.fill then
                local r = skinnedBars[tb.fill]
                if not r then r = {}; skinnedBars[tb.fill] = r end
                r.isTooltipBar = true
                ApplyRoundedStatusBar(tb.fill, active, barRad, true)
            end
        end
    end
end

local function HookBreakdownTooltip(tt)
    if not IsSafe(tt) then return end
    cachedTT = tt
    if not hookedTooltip[tt] and tt.HookScript then
        hookedTooltip[tt] = true
        tt:HookScript("OnShow", function(self)
            SkinBreakdownTooltip(self)
        end)
        tt:HookScript("OnSizeChanged", function(self)
            if F.SafeIsShown(self) then
                SkinBreakdownTooltip(self)
            end
        end)
    end
    SkinBreakdownTooltip(tt)
end

local function FindDMTooltipFrame()
    if cachedTT and IsSafe(cachedTT) then return cachedTT end
    local ui = _G.UIParent
    if not (ui and ui.GetChildren) then return nil end
    local children = { ui:GetChildren() }
    for _, child in ipairs(children) do
        if IsSafe(child) and child._hdr and child._hdrText and child._combatMsg and child._bg then
            local okS, strata = pcall(child.GetFrameStrata, child)
            if okS and (not F.IsSecret(strata)) and strata == "TOOLTIP" then
                cachedTT = child
                return child
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- 2) 主伤害统计条（rowPool / stickyPlayer）圆角美化
-- ---------------------------------------------------------------------------
-- 面板外壳圆角：行内圆角之外，窗口底/标题也会保留直角，实机看就是「没有圆角」。
-- 对 surface.bg / header.bg 加同一套遮罩，并补细边。
local shellSkinned = setmetatable({}, { __mode = "k" })
local function UnskinWindowShell(f)
    if not f then return end
    if ST and ST.ApplyRoundedBorder then ST.ApplyRoundedBorder(f, 0) end
    if ST and ST.ClearRoundedMask then ST.ClearRoundedMask(f) end
    shellSkinned[f] = nil
end

local function SkinWindowShell(w)
    if type(w) ~= "table" then return end
    local surf = w.surface
    local f = w.frame or (surf and surf.bg and w) or (w.bg and w) or nil
    if not (f and IsSafe(f)) then return end
    if not mod._active or mod:GetDB().roundMainBars == false then
        if shellSkinned[f] then UnskinWindowShell(f) end
        return
    end
    local rad = GetBarRadius()
    local bodyBg = (surf and surf.bg) or f._bg or f.bg or w._bg
    local headerBg = (surf and surf.header and surf.header.bg)
        or (w.header and (w.header._hdrBg or w.header.bg))
    if bodyBg and ST and ST.MaskTexture then ST.MaskTexture(f, bodyBg, rad) end
    if headerBg and ST and ST.MaskTexture then ST.MaskTexture(f, headerBg, rad) end
    -- EUI 的窗口描边是独立 windowBorderTarget 上的四条贴图/线；
    -- 只遮底图时，描边四角仍是直角，看起来就像“没圆角”。逐条贴图一起裁。
    local borderHost = w.windowBorderTarget or w.borderTarget
    if borderHost and borderHost.GetRegions and ST and ST.MaskTexture then
        -- GetRegions() 返回多返回值，不是数组；必须包成表再遍历。
        local ok, regions = pcall(function() return { borderHost:GetRegions() } end)
        if ok and type(regions) == "table" then
            for _, region in ipairs(regions) do
                if region and region.AddMaskTexture then
                    ST.MaskTexture(f, region, rad)
                end
            end
        end
    end
    if ST and ST.ApplyRoundedBorder and shellSkinned[f] ~= rad then
        shellSkinned[f] = rad
        ST.ApplyRoundedBorder(f, rad, 0.05, 0.06, 0.09, 0.86, 6)
    end
end

local function SkinWindowBars(w)
    if type(w) ~= "table" then return end
    SkinWindowShell(w)
    local active = mod._active and mod:GetDB().roundMainBars ~= false
    local rad = GetBarRadius()

    local function skinRow(bar)
        if type(bar) ~= "table" or not bar.fill then return end
        local rec = skinnedBars[bar.fill]
        if not rec then rec = {}; skinnedBars[bar.fill] = rec end
        rec.isTooltipBar = false
        ApplyRoundedStatusBar(bar.fill, active, rad, false)
        local bgTex = bar._bg or bar.bg
        if bgTex and bar.row and ST and ST.MaskTexture then
            allTrackedRows[bar.row] = bar
            if active then
                ST.MaskTexture(bar.row, bgTex, rad)
            else
                ST.ClearRoundedMask(bar.row)
            end
        end
        if bar.row and bar.classIcon then
            ApplyRoundedIcon(bar.row, bar.classIcon, active, math_min(rad, 4), 18)
        end
    end

    if type(w.rowPool) == "table" then
        for _, bar in ipairs(w.rowPool) do
            skinRow(bar)
        end
    end
    if type(w.stickyPlayer) == "table" then
        skinRow(w.stickyPlayer)
    end

    if w.frame and IsSafe(w.frame) and not hookedWindow[w.frame] and w.frame.HookScript then
        hookedWindow[w.frame] = true
        w.frame:HookScript("OnShow", function()
            if mod._active then SkinWindowBars(w) end
        end)
    end
end
mod.SkinWindow = SkinWindowBars  -- 供测试/其它统计窗口直接重刷（幂等）

local SkinThreatWindow  -- 前置声明：RefreshAll 先于威胁窗皮肤定义

local function RefreshAll()
    local I, ns = GetDMInternals()
    if I then
        if not dmHooked then
            dmHooked = true
            if type(I.ttFrameSetters) == "table" then
                I.ttFrameSetters[#I.ttFrameSetters + 1] = function(frame)
                    if frame then HookBreakdownTooltip(frame) end
                end
            end
            if type(I.EnsureTooltipFrame) == "function" then
                _G.hooksecurefunc(I, "EnsureTooltipFrame", function()
                    local tt = FindDMTooltipFrame()
                    if tt then HookBreakdownTooltip(tt) end
                end)
            end
            -- 切换统计类型/改边框样式时 EUI 会重建 windowBorderTarget 的描边贴图，
            -- 新贴图需要重新套圆角，否则治疗/承伤面板又会变回直角。
            if ns and type(ns.ApplyWindowBorder) == "function" then
                _G.hooksecurefunc(ns, "ApplyWindowBorder", function()
                    if not mod._active or type(I._windows) ~= "table" then return end
                    for _, w in ipairs(I._windows) do SkinWindowBars(w) end
                end)
            end
        end
        if type(I._windows) == "table" then
            for _, w in ipairs(I._windows) do
                SkinWindowBars(w)
            end
        end
    end
    local tt = FindDMTooltipFrame()
    if tt then HookBreakdownTooltip(tt) end

    -- 威胁统计窗独立于 DamageMeters 的 _windows，单独接入（未创建时等它 OnShow 再补）
    local threat = _G.EllesmereUIThreatMeterFrame
    if threat then SkinThreatWindow(threat) end
end

-- ---------------------------------------------------------------------------
-- 3) 威胁统计窗（EllesmereUIThreatMeterFrame）：
--    • 与伤害面板一致地纯透明：不再额外铺暗色玻璃卡，只保留 EUI 自己的底图（透明度由 EUI 外观控制）
--    • 底图/标题底/描边裁圆角，隐藏外凸纯白 row.self 竖条，改为条内柔和自身高光
--    • 「仇恨条常驻」开关同步 EUI：visibility=always + onlyWithThreat=false，停用还原
-- ---------------------------------------------------------------------------
local threatWindows = setmetatable({}, { __mode = "k" })
local threatRowState = setmetatable({}, { __mode = "k" })

-- 旧版曾给仇恨条额外盖一层暗色玻璃卡，和伤害面板的「纯透明」不一致。
-- 这里只保留 EUI 自己的底图/描边（其透明度由 EUI 外观设置控制），
-- 残留的旧玻璃卡在重刷时清掉。
local function UpdateThreatDynamicGlass(f)
    local rec = threatWindows[f]
    if not (rec and rec.glass) then return end
    F.Theme.HidePrettyCardOverlay(rec.glass)
    rec.glass:Hide()
    rec.glass = nil
end

-- 仇恨条常驻：EUI 默认「仅战斗中显示」，且只有有仇恨时才出现。
-- 与伤害面板一致地一直显示：visibility=always + onlyWithThreat=false。
-- 原始 EUI 值存进 kkowoUI 账号存档（随 /reload 保留），停用模块/关闭开关时还回去；
-- 不能只放临时变量，因为 EUI 会把 always 写进它自己的 SavedVariables。
local function ApplyThreatAlwaysShow(forceRestore)
    local EUI = _G.EllesmereUI
    local api = EUI and EUI._ThreatMeter
    if not (api and type(api.Cfg) == "function") then return end
    if type(_G.EllesmereUIDB) ~= "table" then return end
    local okCfg, cfg = pcall(api.Cfg)
    if not (okCfg and type(cfg) == "table") then return end
    local db = mod:GetDB()
    local want = (not forceRestore) and mod._active and db.threatAlwaysShow ~= false
    if want then
        if type(db.threatVisBackup) ~= "table" then
            db.threatVisBackup = {
                hasOnly = cfg.onlyWithThreat ~= nil,
                only = cfg.onlyWithThreat,
                hasVis = cfg.visibility ~= nil,
                vis = cfg.visibility,
            }
        end
        cfg.onlyWithThreat = false
        -- 新版 EUI 可能把 visibility 存成条件表；只在标量模式下改，
        -- 条件表交给用户自己的 EUI 设置，避免破坏其可见性规则。
        if type(cfg.visibility) ~= "table" then cfg.visibility = "always" end
    elseif type(db.threatVisBackup) == "table" then
        local backup = db.threatVisBackup
        if backup.hasOnly then cfg.onlyWithThreat = backup.only else cfg.onlyWithThreat = nil end
        if backup.hasVis then cfg.visibility = backup.vis else cfg.visibility = nil end
        db.threatVisBackup = nil
    else
        return
    end
    if type(api.Apply) == "function" then pcall(api.Apply) end
end
mod.ApplyThreatAlwaysShow = ApplyThreatAlwaysShow


local function GetFrameRegionsRaw(obj)
    return { obj:GetRegions() }
end

local function SkinThreatRow(f, row, rad, rec)
    if type(row) ~= "table" or not row.fill then return end
    local rst = threatRowState[row]
    if not rst then
        rst = {}
        threatRowState[row] = rst
    end
    local needMask = (rst.maskedRad ~= rad)
    if needMask then
        rst.maskedRad = rad
        ApplyRoundedStatusBar(row.fill, true, rad, true)
        if row.bg and ST and ST.MaskTexture then
            ST.MaskTexture(row, row.bg, rad)
        end
        if row.classIcon then
            ApplyRoundedIcon(row, row.classIcon, true, math_min(rad, 4), 18)
        end
        if row.petIcon then
            ApplyRoundedIcon(row, row.petIcon, true, math_min(rad, 4), 18)
        end
    end
    -- 隐藏左侧外凸纯白竖条 row.self，替换为圆角条内柔和自身高亮柔边（全弱表零污染）
    if row.self then
        if row.self.SetAlpha then pcall(row.self.SetAlpha, row.self, 0) end
        if not rst.selfGlow and row.fill.CreateTexture then
            local gl = row.fill:CreateTexture(nil, "OVERLAY", nil, 3)
            gl:SetAllPoints(row.fill)
            gl:SetTexture(ST and ST.TEX and ST.TEX.FLAT or "Interface\\Buttons\\WHITE8x8")
            gl:SetBlendMode("ADD")
            gl:SetVertexColor(1, 1, 1, 0.14)
            if ST and ST.MaskTexture then ST.MaskTexture(row.fill, gl, rad) end
            gl:Hide()
            rst.selfGlow = gl
        end
        if rst.selfGlow then
            local own = (row._own == true) or F.SafeIsShown(row.self)
            rst.selfGlow:SetShown(own)
            if needMask and ST and ST.MaskTexture then ST.MaskTexture(row.fill, rst.selfGlow, rad) end
        end
    end
    if not rst.hooked and row.HookScript then
        rst.hooked = true
        row:HookScript("OnShow", function()
            if mod._active then
                UpdateThreatDynamicGlass(f)
                if rst.selfGlow and row.self then
                    rst.selfGlow:SetShown((row._own == true) or F.SafeIsShown(row.self))
                end
            end
        end)
        row:HookScript("OnHide", function()
            if mod._active then UpdateThreatDynamicGlass(f) end
        end)
    end
    rec.rows[#rec.rows + 1] = row
end

local function SkinThreatWindowImpl(f)
    if not (mod._active and IsSafe(f) and type(f.rows) == "table") then return end
    local rad = GetBarRadius()
    local rec = threatWindows[f]
    if not rec then
        rec = { rows = {} }
        threatWindows[f] = rec
    end
    UpdateThreatDynamicGlass(f)
    -- 与伤害面板一致：仅在圆角半径变化或未处理过时给底图/标题底/静态描边挂遮罩，消除战斗中每 0.08s 建闭包扫 GetRegions
    if rec.shellMaskedRad ~= rad then
        rec.shellMaskedRad = rad
        if f.bg and ST and ST.MaskTexture then ST.MaskTexture(f, f.bg, rad) end
        if f.header and f.header.bg and ST and ST.MaskTexture then ST.MaskTexture(f, f.header.bg, rad) end
        if f.header and f.header.line and ST and ST.MaskTexture then ST.MaskTexture(f, f.header.line, rad) end
        local borderHost = f.border
        if borderHost and borderHost.GetRegions and ST and ST.MaskTexture then
            local ok, regions = pcall(GetFrameRegionsRaw, borderHost)
            if ok and type(regions) == "table" then
                for i = 1, #regions do
                    local region = regions[i]
                    if region and region.AddMaskTexture then
                        ST.MaskTexture(f, region, rad)
                    end
                end
            end
        end
    end

    local rowsBuf = rec.rows
    for i = #rowsBuf, 1, -1 do rowsBuf[i] = nil end
    for i = 1, #f.rows do
        SkinThreatRow(f, f.rows[i], rad, rec)
    end

    if not rec.hooked and f.HookScript then
        rec.hooked = true
        f:HookScript("OnShow", function()
            if mod._active then SkinThreatWindow(f) end
        end)
        f:HookScript("OnHide", function()
            -- 纯透明皮肤没有额外玻璃卡；只清理旧版残留即可。
            if rec.glass then rec.glass:Hide() end
        end)
    end
end


SkinThreatWindow = SkinThreatWindowImpl
mod.SkinThreatWindow = SkinThreatWindowImpl  -- 供测试/外部窗口重刷直接调用（幂等）
mod.GetThreatGlass = function(f)
    local rec = f and threatWindows[f]
    return rec and rec.glass or nil
end

local function UnskinThreatWindows()
    for f, rec in pairs(threatWindows) do
        if rec.glass then
            F.Theme.HidePrettyCardOverlay(rec.glass)
            rec.glass:Hide()
        end
        if IsSafe(f) then
            -- 本版不再改动 EUI 底图透明度，只需撤销我们加的圆角遮罩。
            if ST and ST.ClearRoundedMask then
                ST.ClearRoundedMask(f)
                if f.header then ST.ClearRoundedMask(f.header) end
            end
        end
        for _, row in ipairs(rec.rows or {}) do
            local rst = threatRowState[row]
            if rst then rst.maskedRad = nil end
            if row.fill then ApplyRoundedStatusBar(row.fill, false, 4, false) end
            if ST and ST.ClearRoundedMask then ST.ClearRoundedMask(row) end
            if row.classIcon then ApplyRoundedIcon(row, row.classIcon, false, 4, 18) end
            if row.petIcon then ApplyRoundedIcon(row, row.petIcon, false, 4, 18) end
            if row.self and row.self.SetAlpha then pcall(row.self.SetAlpha, row.self, 0.95) end
            if rst and rst.selfGlow then rst.selfGlow:Hide() end
        end
        rec.shellMaskedRad = nil
        local rowsBuf = rec.rows
        if rowsBuf then
            for i = #rowsBuf, 1, -1 do rowsBuf[i] = nil end
        end
    end
end

function mod:OnEnable()
    self:RegisterEvent("ADDON_LOADED", function(_, _, loadedName)
        if loadedName == "EllesmereUIDamageMeters" or loadedName == "EllesmereUIForeverEssentials" then
            ApplyThreatAlwaysShow()
            RefreshAll()
        end
    end)
    if not F.IsAddOnLoaded("EllesmereUIDamageMeters") and not F.IsAddOnLoaded("EllesmereUIForeverEssentials") then return end
    -- 先让 EUI 按「常驻」重建/显示，再套皮肤，避免 Apply 重建窗口后皮肤丢失
    ApplyThreatAlwaysShow()
    RefreshAll()
    C_Timer.After(1.0, function() if mod._active then ApplyThreatAlwaysShow(); RefreshAll() end end)
    local QueueThreatReskin = F.Debounce(0.08, function()
        if not mod._active then return end
        local threat = _G.EllesmereUIThreatMeterFrame
        if threat and F.SafeIsShown(threat) then SkinThreatWindow(threat) end
    end)
    self:RegisterEvent("UNIT_THREAT_LIST_UPDATE", QueueThreatReskin)
    self:RegisterEvent("PLAYER_TARGET_CHANGED", QueueThreatReskin)
    self:RegisterEvent("GROUP_ROSTER_UPDATE", QueueThreatReskin)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        ApplyThreatAlwaysShow()
        RefreshAll()
        C_Timer.After(1.0, function() if mod._active then ApplyThreatAlwaysShow(); RefreshAll() end end)
    end)
    C_Timer.After(0.6, function() if mod._active then RefreshAll() end end)
    C_Timer.After(2.0, function() if mod._active then RefreshAll() end end)
end

function mod:OnDisable()
    ApplyThreatAlwaysShow(true)
    UnskinThreatWindows()
    for f in pairs(shellSkinned) do
        UnskinWindowShell(f)
    end
    for fillBar in pairs(allTrackedBars) do
        ApplyRoundedStatusBar(fillBar, false, 4, false)
    end
    for row, bar in pairs(allTrackedRows) do
        if ST and ST.ClearRoundedMask then
            ST.ClearRoundedMask(row)
        end
        if type(bar) == "table" and bar.classIcon then
            ApplyRoundedIcon(row, bar.classIcon, false, 4, 18)
        end
    end
    if cachedTT and IsSafe(cachedTT) then
        SkinBreakdownTooltip(cachedTT)
    end
end

function mod:OnThemeChanged()
    RefreshAll()
end

function mod:OnRefresh()
    RefreshAll()
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "明细卡样式",
        tooltip = "为伤害统计悬停明细卡应用圆角暗色底板与统一技能图标。",
        getValue = function() return db.skinTooltip ~= false end,
        setValue = function(v) db.skinTooltip = v == true; if mod._active then RefreshAll() end end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "主进度条圆角",
        tooltip = "为伤害与治疗统计主列表进度条添加柔和圆角。",
        getValue = function() return db.roundMainBars ~= false end,
        setValue = function(v) db.roundMainBars = v == true; if mod._active then RefreshAll() end end,
    }, {
        type = "slider",
        text = "进度条圆角",
        min = 2, max = 8, step = 1,
        getValue = function() return GetBarRadius() end,
        setValue = function(v) db.barRadius = math_floor(v + 0.5); if mod._active then RefreshAll() end end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "仇恨条常驻",
        tooltip = "取消仇恨条脱战隐藏并常驻显示，底图透明度仍由 EUI 控制。",
        getValue = function() return db.threatAlwaysShow ~= false end,
        setValue = function(v)
            db.threatAlwaysShow = v == true
            if mod._active then
                ApplyThreatAlwaysShow()
                RefreshAll()
            end
        end,
    }, blank)
    y = y - h

    return y
end
