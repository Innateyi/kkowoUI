----------------------------------------------------------------------
--  kkowoUI — Modules/EUIRuntimeFixes.lua
--  EllesmereUI 零文件修改运行时修复（替代原 2 个 EUI 姓名板文件补丁）：
--    1) 拦截 EllesmereUINameplates 每次登录强制打开原生友方玩家名字 CVar
--       （替代 Patches/eui_friendly_player_names.py；仅首次安装放行）
--    2) 姓名板任务计数与怪物名字防重叠 + 上方槽位字号自动对齐
--       （替代 Patches/eui_np_questtext_name.py；零污染 hooksecurefunc）
--    3) 大地图打开首帧防自动缩放跳动（零补丁兜底 OpenMap FlushLogRefit 同尺寸误重置）
--  所有状态均存放在弱表中，绝不向暴雪/EUI 框体写入自定义字段。
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, math_abs, math_max, pairs, pcall, setmetatable, type =
    ipairs, math.abs, math.max, pairs, pcall, setmetatable, type
local C_Timer = C_Timer
local GetTime = GetTime
local InCombatLockdown = InCombatLockdown

local mod = F.RegisterModule("euiRuntimeFixes", {
    title = "生态运行时修复",
    desc = "防止登录强开友方名、姓名板计数压字、下拉菜单重叠及打开大地图自动跳缩放。",
    group = "theme",
    order = 42,
    defaults = {
        enabled = true,
        guardFriendlyNameCVar = true,
        fixNameplateQuestOverlap = true,
        fixMenuOverlap = true,
        fixWorldMapOpenZoom = true,
    },
})

----------------------------------------------------------------------
--  1) 顶层尽早包装 EllesmereUI.SetCVar（在 PLAYER_LOGIN 前拦截），停用时无损还原
----------------------------------------------------------------------
local origEUISetCVar = nil
local wrappedEUISetCVar = nil

local function ShouldGuardFriendlyCVar()
    if F.Modules and F.Modules.IsBooted and F.Modules.IsBooted() and not mod._active then
        return false
    end
    local sv = _G.kkowoUIDB or _G.KkowoUIDB
    local cfg = type(sv) == "table" and type(sv.modules) == "table" and sv.modules.euiRuntimeFixes
    if type(cfg) == "table" then
        if cfg.enabled == false or cfg.guardFriendlyNameCVar == false then
            return false
        end
    end
    return true
end

local function InstallEUISetCVarHook()
    local EUI = _G.EllesmereUI
    if type(EUI) ~= "table" or type(EUI.SetCVar) ~= "function" then return end
    if origEUISetCVar then return end
    origEUISetCVar = EUI.SetCVar
    wrappedEUISetCVar = function(name, value, owner)
        local orig = origEUISetCVar
        if name == "UnitNameFriendlyPlayerName"
            and owner == "EllesmereUINameplates"
            and (value == 1 or value == "1" or value == true)
            and not EUI._firstInstallPending
            and ShouldGuardFriendlyCVar() then
            return false
        end
        if type(orig) == "function" then
            return orig(name, value, owner)
        end
        return false
    end
    -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
    EUI.SetCVar = wrappedEUISetCVar
end

local function RestoreEUISetCVarHook()
    local EUI = _G.EllesmereUI
    if not origEUISetCVar then return end
    if type(EUI) == "table" and EUI.SetCVar == wrappedEUISetCVar then
        -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
        EUI.SetCVar = origEUISetCVar
        origEUISetCVar = nil
        wrappedEUISetCVar = nil
    end
    -- 若已有第三方插件在 wrappedEUISetCVar 外层再次包装，保留 origEUISetCVar 让停用态安全直通不报错
end

InstallEUISetCVarHook()

----------------------------------------------------------------------
--  2) 姓名板任务计数与名字防重叠 + 上方任务计数字号同步
----------------------------------------------------------------------
local hookedPlates = setmetatable({}, { __mode = "k" })
local plateShiftState = setmetatable({}, { __mode = "k" })

local function GetEUIActiveNameplateProfile()
    local db = _G.EllesmereUINameplatesDB
    if type(db) ~= "table" or type(db.profiles) ~= "table" then
        return nil
    end
    local profName = db.activeProfile or "Default"
    local prof = db.profiles[profName]
    if type(prof) == "table" then
        return prof
    end
    for _, v in pairs(db.profiles) do
        if type(v) == "table" then
            return v
        end
    end
    return nil
end

local function IsSafeFrame(f)
    return not F.IsForbiddenFrame(f)
end

local function IsTopRowFrame(frame, health)
    if not (F.SafeIsShown(frame) and IsSafeFrame(health)) then
        return false, nil
    end
    local ok, p, rel, rp = pcall(frame.GetPoint, frame, 1)
    if not (ok and rel == health and type(rp) == "string") then
        return false, nil
    end
    if rp == "TOPLEFT" then
        return true, "left"
    elseif rp == "TOPRIGHT" then
        return true, "right"
    elseif rp == "TOP" then
        return true, "center"
    end
    return false, nil
end

local function FrameWidthSafe(frame)
    if not (IsSafeFrame(frame) and frame.GetWidth) then
        return 0
    end
    local w = F.PlainNumber(frame._npW, nil)
    if not w or w <= 0 then
        w = F.PlainNumber(frame._npSz, nil)
    end
    if not w or w <= 0 then
        local ok, raw = pcall(frame.GetWidth, frame)
        w = ok and F.PlainNumber(raw, 0) or 0
    end
    return w or 0
end

local function SyncQuestTextFontSize(plate)
    if not (mod._active and mod:GetDB().fixNameplateQuestOverlap ~= false) then
        return
    end
    if not IsSafeFrame(plate) then return end
    local qf = plate.questTextFrame
    local nameFS = plate.name
    local health = plate.health
    if not (F.SafeIsShown(qf) and IsSafeFrame(nameFS) and IsSafeFrame(health)) then
        return
    end
    local onTop = IsTopRowFrame(qf, health)
    if not onTop then
        return
    end
    local prof = GetEUIActiveNameplateProfile()
    if type(prof) == "table" and prof.questObjectiveTextSize ~= nil then
        return
    end
    local okN, nFont, nSize, nFlags = pcall(nameFS.GetFont, nameFS)
    nSize = okN and F.PlainNumber(nSize, nil) or nil
    if not (nFont and nSize and nSize >= 6) then
        return
    end
    -- EUI questTextFrame 内部 FontString 可能是 qf.text / qf.fs 或唯一子 FontString
    local qfs = qf.text or qf.fs
    if not qfs and qf.GetRegions then
        local okR, regs = pcall(function() return { qf:GetRegions() } end)
        if okR and type(regs) == "table" then
            for i = 1, #regs do
                local r = regs[i]
                if IsSafeFrame(r) and r.GetObjectType and r:GetObjectType() == "FontString" then
                    qfs = r
                    break
                end
            end
        end
    end
    if not (IsSafeFrame(qfs) and qfs.GetFont and qfs.SetFont) then
        return
    end
    local okQ, qFont, qSize, qFlags = pcall(qfs.GetFont, qfs)
    qSize = okQ and F.PlainNumber(qSize, nil) or nil
    if qSize and math_abs(qSize - nSize) < 0.25 then
        return
    end
    pcall(qfs.SetFont, qfs, qFont or nFont, nSize, qFlags or nFlags or "")
    if qfs.GetStringWidth and qf.SetWidth then
        local okW, sw = pcall(qfs.GetStringWidth, qfs)
        sw = okW and F.PlainNumber(sw, nil) or nil
        if sw and sw > 0 then
            pcall(qf.SetWidth, qf, sw + 2)
        end
    end
end

local function AdjustTopNameShift(plate)
    if not (mod._active and mod:GetDB().fixNameplateQuestOverlap ~= false) then
        return
    end
    if not IsSafeFrame(plate) then return end
    local nameFS = plate.name
    local health = plate.health
    if not (IsSafeFrame(nameFS) and IsSafeFrame(health) and nameFS.GetPoint) then
        return
    end
    local okP, pt, rel, rpt, xOff, yOff = pcall(nameFS.GetPoint, nameFS, 1)
    if not (okP and pt == "BOTTOM" and rel == health and rpt == "TOP") then
        return
    end
    xOff = F.PlainNumber(xOff, 0) or 0
    yOff = F.PlainNumber(yOff, 0) or 0

    -- 先还原上次我们施加的平移量，算出 EUI 原始基准 x
    local st = plateShiftState[plate]
    local prevShift = st and st.applied or 0
    local baseX = xOff - prevShift

    local leftRes, rightRes = 0, 0
    local candidates = {
        { frame = plate.raidFrame, pad = 2 },
        { frame = plate.classFrame, pad = 4 },
        { frame = plate.questFrame, pad = 4 },
        { frame = plate.questTextFrame, pad = 4 },
        { frame = plate.factionFrame, pad = 4 },
    }
    for i = 1, #candidates do
        local c = candidates[i]
        local onTop, side = IsTopRowFrame(c.frame, health)
        if onTop and (side == "left" or side == "right") then
            local w = FrameWidthSafe(c.frame)
            if w > 0 then
                if side == "left" then
                    leftRes = leftRes + w + c.pad
                else
                    rightRes = rightRes + w + c.pad
                end
            end
        end
    end

    local newShift = (leftRes - rightRes) * 0.5
    if math_abs(newShift - prevShift) < 0.25 and math_abs(newShift) < 0.25 then
        if st then st.applied = 0 end
        return
    end

    if not st then
        st = {}
        plateShiftState[plate] = st
    end
    st.applied = newShift

    pcall(nameFS.ClearAllPoints, nameFS)
    pcall(nameFS.SetPoint, nameFS, "BOTTOM", health, "TOP", baseX + newShift, yOff)

    -- 同步收紧名字最大宽度，确保不越界压入左侧/右侧任务计数
    if health.GetWidth and nameFS.GetWidth and nameFS.SetWidth then
        local okHB, hbW = pcall(health.GetWidth, health)
        local okNW, curNW = pcall(nameFS.GetWidth, nameFS)
        hbW = okHB and F.PlainNumber(hbW, nil) or nil
        curNW = okNW and F.PlainNumber(curNW, nil) or nil
        if hbW and curNW and (leftRes > 0 or rightRes > 0) then
            local avail = math_max(hbW - leftRes - rightRes, 24)
            if curNW > avail then
                pcall(nameFS.SetWidth, nameFS, avail)
            end
        end
    end
end

local function FindEUIPlateFromBlizzPlate(blizzPlate)
    if type(blizzPlate) ~= "table" or not IsSafeFrame(blizzPlate) then
        return nil
    end
    -- EUI 姓名板挂载为暴雪 nameplate 的子框体，具备 health + name + UpdateNameWidth 方法
    if blizzPlate.GetChildren then
        local okC, children = pcall(function() return { blizzPlate:GetChildren() } end)
        if not (okC and type(children) == "table") then return nil end
        for i = 1, #children do
            local ch = children[i]
            if type(ch) == "table" and IsSafeFrame(ch) and ch.health and ch.name and type(ch.UpdateNameWidth) == "function" then
                return ch
            end
        end
    end
    return nil
end

local function HookEUIPlate(plate)
    if not (plate and IsSafeFrame(plate) and not hookedPlates[plate] and _G.hooksecurefunc) then
        return
    end
    hookedPlates[plate] = true
    if type(plate.UpdateQuestText) == "function" then
        _G.hooksecurefunc(plate, "UpdateQuestText", function(self)
            SyncQuestTextFontSize(self)
            AdjustTopNameShift(self)
        end)
    end
    if type(plate.UpdateNameWidth) == "function" then
        _G.hooksecurefunc(plate, "UpdateNameWidth", function(self)
            AdjustTopNameShift(self)
        end)
    end
    if type(plate.RefreshNamePosition) == "function" then
        _G.hooksecurefunc(plate, "RefreshNamePosition", function(self)
            local st = plateShiftState[self]
            if st then st.applied = 0 end
            AdjustTopNameShift(self)
        end)
    end
    SyncQuestTextFontSize(plate)
    AdjustTopNameShift(plate)
end

local function ScanAllPlates()
    local NP = _G.C_NamePlate
    if not (NP and type(NP.GetNamePlates) == "function") then
        return
    end
    local ok, list = pcall(NP.GetNamePlates)
    if not (ok and type(list) == "table") then
        return
    end
    for i = 1, #list do
        local ep = FindEUIPlateFromBlizzPlate(list[i])
        if ep then
            HookEUIPlate(ep)
        end
    end
end

----------------------------------------------------------------------
--  3) 零污染下拉菜单防穿透与右侧边缘防重叠（修复小地图子菜单叠在父菜单上）
----------------------------------------------------------------------
local menuHooksInstalled = false
local menuPending = {}
local menuFlushArmed = false
local openMenus = {}

local function GetScaledRect(f)
    if not (f and f.GetLeft and f.GetRight and f.GetTop and f.GetBottom) then return nil end
    local okL, l = pcall(f.GetLeft, f)
    local okR, r = pcall(f.GetRight, f)
    local okT, t = pcall(f.GetTop, f)
    local okB, b = pcall(f.GetBottom, f)
    l = okL and F.PlainNumber(l, nil) or nil
    r = okR and F.PlainNumber(r, nil) or nil
    t = okT and F.PlainNumber(t, nil) or nil
    b = okB and F.PlainNumber(b, nil) or nil
    if not (l and r and t and b) then return nil end
    local s = (f.GetEffectiveScale and F.PlainNumber(f:GetEffectiveScale(), 1)) or 1
    if s <= 0 then s = 1 end
    return l * s, r * s, t * s, b * s, s
end

local function BoostMenuBackdropOpacity(menu)
    if not (menu and menu.GetRegions) then return end
    local okR, regs = pcall(function() return { menu:GetRegions() } end)
    if not (okR and type(regs) == "table") then return end
    for i = 1, #regs do
        local reg = regs[i]
        if IsSafeFrame(reg) and reg.GetObjectType then
            local okObj, objType = pcall(reg.GetObjectType, reg)
            if okObj and not F.IsSecret(objType) and objType == "Texture" then
                local okL, layer = pcall(reg.GetDrawLayer, reg)
                if okL and not F.IsSecret(layer) and layer == "BACKGROUND" then
                    local okT, tex = pcall(reg.GetTexture, reg)
                    local okA, a = pcall(reg.GetAlpha, reg)
                    a = okA and F.PlainNumber(a, 1) or 1
                    if a > 0.05 then
                        local plainTex = okT and F.PlainString(tex, nil) or nil
                        local isSolid = (type(tex) == "nil") or (plainTex and (plainTex:find("WHITE8", 1, true) or plainTex == "Color-00000000"))
                        if isSolid and reg.SetColorTexture then
                            pcall(reg.SetColorTexture, reg, 0.055, 0.062, 0.080, 0.96)
                        elseif a < 0.95 and reg.SetAlpha then
                            pcall(reg.SetAlpha, reg, 0.96)
                        end
                    end
                end
            end
        end
    end
end

local function TreatMenuFrame(menu)
    if not (mod._active and mod:GetDB().fixMenuOverlap ~= false) then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then return end
    if not F.SafeIsShown(menu) then return end

    BoostMenuBackdropOpacity(menu)

    -- 清理已关闭的旧菜单
    local kept = {}
    local already = false
    for i = 1, #openMenus do
        local m = openMenus[i]
        if F.SafeIsShown(m) then
            kept[#kept + 1] = m
            if m == menu then already = true end
        end
    end
    if not already then
        kept[#kept + 1] = menu
    end
    openMenus = kept

    -- 若刚弹出的子菜单在屏幕右侧被夹回并叠在上一级菜单上，则优雅左翻紧贴父菜单左缘
    if #openMenus < 2 then return end
    local ml, mr, mt, mb, ms = GetScaledRect(menu)
    if not ml then return end
    local mw = mr - ml

    local parentMenu = nil
    for i = #openMenus, 1, -1 do
        local cand = openMenus[i]
        if cand ~= menu then
            local pl, pr, pt, pb = GetScaledRect(cand)
            if pl and ml < pr - 2 and mr > pl + 2 and mb < pt - 2 and mt > pb + 2 then
                parentMenu = cand
                if (pl - mw) >= 6 and menu.ClearAllPoints and menu.SetPoint then
                    local yOff = (mt - pt) / ms
                    pcall(menu.ClearAllPoints, menu)
                    pcall(menu.SetPoint, menu, "TOPRIGHT", cand, "TOPLEFT", -2, yOff)
                end
                break
            end
        end
    end
    if parentMenu and menu.GetFrameLevel and menu.SetFrameLevel and parentMenu.GetFrameLevel then
        local plvl = F.PlainNumber(parentMenu:GetFrameLevel(), 100) or 100
        local mlvl = F.PlainNumber(menu:GetFrameLevel(), 100) or 100
        if mlvl <= plvl then
            pcall(menu.SetFrameLevel, menu, plvl + 10)
        end
    end
end

local function FlushMenus()
    menuFlushArmed = false
    local batch = {}
    for i = 1, #menuPending do
        batch[i] = menuPending[i]
        menuPending[i] = nil
    end
    for i = 1, #batch do
        TreatMenuFrame(batch[i])
    end
    -- EUI 皮肤在下一帧也会重绘底色，0.02s 后再补校一次透明度与位置
    if #batch > 0 and C_Timer and C_Timer.After then
        C_Timer.After(0.02, function()
            for i = 1, #batch do
                TreatMenuFrame(batch[i])
            end
        end)
    end
end

local function OnMenuStyleGenerate(menuFrame)
    if not (mod._active and mod:GetDB().fixMenuOverlap ~= false) then return end
    menuPending[#menuPending + 1] = menuFrame
    if not menuFlushArmed and C_Timer and C_Timer.After then
        menuFlushArmed = true
        C_Timer.After(0, FlushMenus)
    end
end

local function EnsureMenuOverlapHooks()
    if menuHooksInstalled or type(_G.hooksecurefunc) ~= "function" then return end
    local hookedAny = false
    if type(_G.MenuStyle1Mixin) == "table" and type(_G.MenuStyle1Mixin.Generate) == "function" then
        _G.hooksecurefunc(_G.MenuStyle1Mixin, "Generate", OnMenuStyleGenerate)
        hookedAny = true
    end
    if type(_G.MenuStyle2Mixin) == "table" and type(_G.MenuStyle2Mixin.Generate) == "function" then
        _G.hooksecurefunc(_G.MenuStyle2Mixin, "Generate", OnMenuStyleGenerate)
        hookedAny = true
    end
    if hookedAny then
        menuHooksInstalled = true
    end
end

----------------------------------------------------------------------
--  3) EUI 冷却管理器（CDM）目标减益残留清零守护（术士元素诅咒等怪死不消失）
--     + 条发光面板灰显不可编辑图标中文悬停引导
----------------------------------------------------------------------
local TARGET_DEBUFF_CURSE_IDS = {
    [1490]  = true, [11721] = true, [11722] = true, -- 元素诅咒
    [17862] = true, [17937] = true,                 -- 暗影诅咒
    [704]   = true, [7658]  = true, [7659]  = true, [11717] = true, -- 鲁莽诅咒
    [1714]  = true, [11719] = true,                 -- 语言诅咒
    [702]   = true, [1108]  = true, [6205]  = true, [7646]  = true, [11707] = true, [11708] = true, -- 虚弱诅咒
    [980]   = true, [1014]  = true, [6217]  = true, [11711] = true, [11712] = true, [11713] = true, -- 痛苦诅咒
    [603]   = true,                                 -- 厄运诅咒
    [172]   = true, [6222]  = true, [6223]  = true, [7648]  = true, [11671] = true, [11672] = true, [25311] = true, -- 腐蚀术
    [1130]  = true, [14323] = true, [14324] = true, [14325] = true, -- 猎人印记
    [770]   = true, [778]   = true, [9749]  = true, [9907]  = true, [16857] = true, -- 精灵之火
}

local function IsTargetMissingOrDead()
    if not _G.UnitExists then return true end
    local okE, ex = pcall(_G.UnitExists, "target")
    if not (okE and not F.IsSecret(ex) and ex == true) then return true end
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "target")
        if okD and not F.IsSecret(dead) and dead == true then return true end
    end
    return false
end

local function ClearStaleCDMTargetDebuffOverlays()
    if not mod._active then return end
    if not IsTargetMissingOrDead() then return end
    local cdmNS = F.EUI and F.EUI.GetModuleNS and F.EUI.GetModuleNS("EllesmereUICooldownManager") or nil
    if type(cdmNS) ~= "table" then return end

    local icons = cdmNS.cdmBarIcons
    local fcTbl = cdmNS._ecmeFC
    local clearedCount = 0
    if type(icons) == "table" then
        for _, list in pairs(icons) do
            if type(list) == "table" then
                for _, icon in ipairs(list) do
                    if IsSafeFrame(icon) then
                        local fc = type(fcTbl) == "table" and fcTbl[icon] or nil
                        local sid = (fc and F.PlainNumber(fc.spellID, nil))
                            or F.PlainNumber(icon.spellID, nil)
                            or F.PlainNumber(icon.cooldownID, nil)
                        if sid and TARGET_DEBUFF_CURSE_IDS[sid] then
                            -- 清理 EUI FakeActive 叠层在目标死亡后残留的倒计时（如 4m 元素诅咒）
                            local ov = icon._faOverlay or (fc and fc._faOverlay)
                            if type(ov) == "table" then
                                if ov.cd and ov.cd.Clear then pcall(ov.cd.Clear, ov.cd) end
                                if ov.frame and ov.frame.SetAlpha then pcall(ov.frame.SetAlpha, ov.frame, 0) end
                                ov._rule = nil
                                clearedCount = clearedCount + 1
                            end
                            -- 同步扫子框体里属于 FakeActive 的 Cooldown 计时叠层（不碰暴雪原生真实冷却）
                            if icon.GetChildren then
                                local okC, children = pcall(function() return { icon:GetChildren() } end)
                                if okC and type(children) == "table" then
                                    for _, ch in ipairs(children) do
                                        if IsSafeFrame(ch) and ch._faActive == true then
                                            if ch.cd and ch.cd.Clear then pcall(ch.cd.Clear, ch.cd) end
                                            pcall(ch.SetAlpha, ch, 0)
                                            clearedCount = clearedCount + 1
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if clearedCount > 0 and type(cdmNS.FakeActive_QueueCdStateEval) == "function" then
        pcall(cdmNS.FakeActive_QueueCdStateEval)
    end
    return clearedCount
end
mod.ClearStaleCDMTargetDebuffOverlays = ClearStaleCDMTargetDebuffOverlays

local function IsViewingEUIAddon(EUI, needle)
    if type(EUI) ~= "table" then return false end
    for _, key in ipairs({ "_activeSection", "_activePage", "_selectedAddon", "_currentAddon", "_selectedKey" }) do
        local v = F.PlainString(EUI[key], nil)
        if v and v ~= "" then
            if v:lower():find(needle, 1, true) then return true end
            return false
        end
    end
    return true
end

local cdmGlowHintHooked = setmetatable({}, { __mode = "k" })
local function AttachCDMGreyGlowHints()
    if not mod._active then return end
    local EUI = _G.EllesmereUI
    local main = EUI and EUI._mainFrame
    if not F.SafeIsShown(main) then return end
    if not IsViewingEUIAddon(EUI, "cooldown") then return end
    local function ScanForDesaturatedButtons(parent, depth)
        if not IsSafeFrame(parent) or depth > 6 or not parent.GetChildren then return end
        local okC, children = pcall(function() return { parent:GetChildren() } end)
        if not (okC and type(children) == "table") then return end
        for _, ch in ipairs(children) do
            if F.SafeIsShown(ch) then
                if not cdmGlowHintHooked[ch] and ch._shapeApplied and ch.GetRegions and ch.HookScript then
                    local isDesat = false
                    local okR, regs = pcall(function() return { ch:GetRegions() } end)
                    if okR and type(regs) == "table" then
                        for _, r in ipairs(regs) do
                            if r and r.IsDesaturated then
                                local okD, ds = pcall(r.IsDesaturated, r)
                                if okD and (not F.IsSecret(ds)) and ds == true then isDesat = true; break end
                            end
                        end
                    end
                    if isDesat then
                        cdmGlowHintHooked[ch] = true
                        ch:HookScript("OnEnter", function(self)
                            if not mod._active then return end
                            if EUI and type(EUI.ShowWidgetTooltip) == "function" then
                                pcall(EUI.ShowWidgetTooltip, self,
                                    "该技能属于无暴雪原生高亮的目标减益/直伤法术（如术士元素诅咒），EUI 条发光不支持编辑。\n建议在 /kk → 职业专属 → 武器特效 中启用「目标关键减益」追踪，怪物死亡自动清零。")
                            end
                        end)
                        ch:HookScript("OnLeave", function()
                            if EUI and type(EUI.HideWidgetTooltip) == "function" then
                                pcall(EUI.HideWidgetTooltip)
                            end
                        end)
                    end
                end
                ScanForDesaturatedButtons(ch, depth + 1)
            end
        end
    end
    ScanForDesaturatedButtons(main, 0)
end

----------------------------------------------------------------------
--  5) 打开大地图首帧防自动缩放跳动（零补丁兼容 OpenMap）
--     根因：窗口化打开 WorldMapFrame 且任务日志展开时，OpenMap 的 Log:OnShow 延迟一帧
--     执行 FlushLogRefit -> Refit -> sc:ResetZoom()；此时 OpenMap 的 live 视图已写入、
--     画布宽高未变，ResetView 落到整图默认缩放，于是开图后第 1 帧肉眼可见地缩放跳动。
--
--     早期实现只挂一次 hooksecurefunc 后置补回，挂钩时机早于 OpenMap 的 Setup 时执行顺序会
--     变成「我们补回 -> OpenMap 再 ResetView」，补回被覆盖；随后一版改为直接替换
--     sc.ResetZoom 包装器，虽能同帧接管，但暴雪代码一调 ResetZoom 就会进入被污染的执行路径
--     （OpenMap 源码 #345 明确警告：会污染任务日志后续的受保护调用）。现在的做法：
--       · 只用 hooksecurefunc 后置钩子，绝不替换暴雪方法；
--       · 每次开图确认自己的钩子仍是最外层（OpenMap 后挂了就再挂一层，旧层自动失效），
--         因此还原一定排在 OpenMap 的 ResetView 之后，同一调用栈内完成，不产生可见帧；
--       · 视角在开图瞬间登记（OpenMap 尚未就绪时回退到上次关图时的视角）；
--       · 仅在「开图窗口内 + 同地图 + 画布尺寸未变 + 无鼠标操作 + 脱战 + 非最大化/任务详情」
--         时接管：玩家自己缩放、拖拽、开关任务日志、切换地图都不受影响。
----------------------------------------------------------------------
local WM_OPEN_ZOOM_WINDOW = 0.5       -- 开图后接管默认 ResetZoom 的时间窗（秒）
local WM_OPEN_ZOOM_MAX_RESTORES = 6   -- 单次开图最多还原次数（防御性上限，正常只需 1 次）

local wmZoomTop = setmetatable({}, { __mode = "k" })   -- sc -> 我们最近一层钩子挂上后的 sc.ResetZoom
local wmZoomHookedFrame = setmetatable({}, { __mode = "k" })
local wmZoomRestoring = false
local wmOpenSession = nil
local wmOpenSessionBuf = { at = 0, w = 0, h = 0, mapID = 0, userActed = false, restores = 0, u = nil, v = nil, z = nil }
local wmLastView = { u = nil, v = nil, z = nil }

local function GetOpenMapWorldMap()
    local om = _G.OpenMap
    if type(om) ~= "table" or type(om.GetModule) ~= "function" then
        return nil
    end
    local ok, wmMod = pcall(om.GetModule, om, "worldmap")
    if ok and type(wmMod) == "table" and type(wmMod.ViewNow) == "function" and type(wmMod.ShowNow) == "function" then
        return wmMod
    end
    return nil
end

local function IsOpenMapStitchedNow(wmMod)
    local api = _G.OpenMapAPI
    if type(api) == "table" and type(api.IsStitched) == "function" then
        local ok, st = pcall(api.IsStitched)
        if ok and (not F.IsSecret(st)) then
            return st == true
        end
    end
    if type(wmMod) == "table" and type(wmMod.IsStitched) == "function" then
        local ok, st = pcall(wmMod.IsStitched)
        if ok and (not F.IsSecret(st)) then
            return st == true
        end
    end
    return false
end

local function ReadOpenMapView(wmMod)
    if type(wmMod) == "table" and type(wmMod.ViewNow) == "function" then
        local ok, u, v, zoom = pcall(wmMod.ViewNow)
        if ok then
            local nu = F.PlainNumber(u, nil)
            local nv = F.PlainNumber(v, nil)
            local nz = F.PlainNumber(zoom, nil)
            if nu and nv and nz and nz > 0 then
                return nu, nv, nz
            end
        end
    end
    local api = _G.OpenMapAPI
    if type(api) == "table" and type(api.GetView) == "function" then
        local ok, u, v, zoom = pcall(api.GetView)
        if ok then
            local nu = F.PlainNumber(u, nil)
            local nv = F.PlainNumber(v, nil)
            local nz = F.PlainNumber(zoom, nil)
            if nu and nv and nz and nz > 0 then
                return nu, nv, nz
            end
        end
    end
    return nil, nil, nil
end

local function IsWorldMapMaximized(wmf)
    if not IsSafeFrame(wmf) then return false end
    if type(wmf.IsMaximized) == "function" then
        local ok, mx = pcall(wmf.IsMaximized, wmf)
        if ok and (not F.IsSecret(mx)) then
            return mx == true
        end
    end
    return false
end

local function IsQuestDetailsShown()
    local qmf = _G.QuestMapFrame
    local df = type(qmf) == "table" and qmf.DetailsFrame or nil
    return df ~= nil and F.SafeIsShown(df)
end

local function ClearWorldMapOpenSession()
    wmOpenSession = nil
end

local function IsWorldMapZoomGuardEnabled()
    return mod._active and mod:GetDB().fixWorldMapOpenZoom ~= false
end

local function MarkWorldMapUserActed()
    if wmOpenSession then
        wmOpenSession.userActed = true
    end
end

-- 开图瞬间登记窗口：记时间/地图/画布尺寸与当下视角；OpenMap 尚未 Attach（ViewNow 为空）
-- 时回退到上次关图时记下的视角。
local function RememberWorldMapLastView()
    local wmMod = GetOpenMapWorldMap()
    if not wmMod then return end
    local u, v, z = ReadOpenMapView(wmMod)
    if u then
        wmLastView.u, wmLastView.v, wmLastView.z = u, v, z
    end
end

local function OnWorldMapHidden()
    if IsWorldMapZoomGuardEnabled() then
        RememberWorldMapLastView()
    end
    ClearWorldMapOpenSession()
end

local function ArmWorldMapOpenSession(wmf)
    wmOpenSession = nil
    if not IsWorldMapZoomGuardEnabled() then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if not IsSafeFrame(wmf) or not F.SafeIsShown(wmf) then return end
    if IsWorldMapMaximized(wmf) or IsQuestDetailsShown() then return end
    local sc = wmf.ScrollContainer
    if not IsSafeFrame(sc) then return end
    local w = F.PlainNumber(sc.GetWidth and sc:GetWidth(), nil)
    local h = F.PlainNumber(sc.GetHeight and sc:GetHeight(), nil)
    local mapID = wmf.GetMapID and F.PlainNumber(wmf:GetMapID(), nil) or nil
    if not (w and h and w > 0 and h > 0 and mapID) then return end
    local u, v, z = ReadOpenMapView(GetOpenMapWorldMap())
    if not u then
        u, v, z = wmLastView.u, wmLastView.v, wmLastView.z
    end
    wmOpenSessionBuf.at = GetTime and F.PlainNumber(GetTime(), 0) or 0
    wmOpenSessionBuf.w = w
    wmOpenSessionBuf.h = h
    wmOpenSessionBuf.mapID = mapID
    wmOpenSessionBuf.userActed = false
    wmOpenSessionBuf.restores = 0
    wmOpenSessionBuf.u, wmOpenSessionBuf.v, wmOpenSessionBuf.z = u, v, z
    wmOpenSession = wmOpenSessionBuf
end

-- 判定这一次 ResetZoom 是否属于「开图首帧的默认重置」，是则返回 OpenMap 模块
local function ShouldTakeOverOpenReset(sc, wmf)
    if wmZoomRestoring then return false end
    if not IsWorldMapZoomGuardEnabled() then return false end
    local sess = wmOpenSession
    if not sess or sess.userActed or sess.restores >= WM_OPEN_ZOOM_MAX_RESTORES then return false end
    if InCombatLockdown and InCombatLockdown() then
        wmOpenSession = nil
        return false
    end
    if not IsSafeFrame(wmf) or not F.SafeIsShown(wmf) then return false end
    if IsWorldMapMaximized(wmf) or IsQuestDetailsShown() then return false end
    local now = GetTime and F.PlainNumber(GetTime(), 0) or 0
    local elapsed = now - sess.at
    if elapsed < 0 or elapsed > WM_OPEN_ZOOM_WINDOW then
        wmOpenSession = nil
        return false
    end
    local mapID = wmf.GetMapID and F.PlainNumber(wmf:GetMapID(), nil) or nil
    if not mapID or mapID ~= sess.mapID then
        wmOpenSession = nil
        return false
    end
    local curW = F.PlainNumber(sc and sc.GetWidth and sc:GetWidth(), nil)
    local curH = F.PlainNumber(sc and sc.GetHeight and sc:GetHeight(), nil)
    if not (curW and curH) then return false end
    -- 画布尺寸真的变了（开关任务日志、拖拽窗口）：这是正常重排，放行默认重置
    if math_abs(curW - sess.w) > 4 or math_abs(curH - sess.h) > 4 then
        wmOpenSession = nil
        return false
    end
    local wmMod = GetOpenMapWorldMap()
    if not (wmMod and IsOpenMapStitchedNow(wmMod)) then return false end
    return true, wmMod
end

-- 只用 hooksecurefunc 后置钩子（绝不替换暴雪的 sc.ResetZoom，避免污染其调用链）。
-- 幂等：若 sc.ResetZoom 已不是我们最近一层挂上后的函数（OpenMap 又在外面挂了一层），
-- 就再挂一层；只有最外层那一层真正执行还原，旧层自动失效。
local function OnWorldMapResetZoomPost(sc, layerTop)
    -- 只让最外层执行：内层钩子运行时 sc.ResetZoom 是更外层的函数
    if sc.ResetZoom ~= layerTop[1] then return end
    local wmf = _G.WorldMapFrame
    local takeover, wmMod = ShouldTakeOverOpenReset(sc, wmf)
    if not takeover then return end
    local sess = wmOpenSession
    local u, v, zoom = sess and sess.u, sess and sess.v, sess and sess.z
    if not (u and v and zoom) then return end
    local nu, nv, nz = ReadOpenMapView(wmMod)
    local drifted = not (nu and nv and nz)
        or math_abs(nu - u) > 1e-3
        or math_abs(nv - v) > 1e-3
        or math_abs(nz - zoom) > 1e-2
    if drifted then
        wmZoomRestoring = true
        pcall(wmMod.ShowNow, u, v, zoom)
        wmZoomRestoring = false
        sess.restores = sess.restores + 1
    end
end

local function InstallWorldMapZoomInterceptor(sc)
    if not (sc and type(sc.ResetZoom) == "function" and _G.hooksecurefunc) then return false end
    local top = wmZoomTop[sc]
    if top and sc.ResetZoom == top[1] then return true end
    local layerTop = {}
    _G.hooksecurefunc(sc, "ResetZoom", function(self)
        if self == sc then OnWorldMapResetZoomPost(sc, layerTop) end
    end)
    layerTop[1] = sc.ResetZoom
    wmZoomTop[sc] = layerTop
    return true
end

-- 钩子无法摘除：停用时只需清掉开图会话，各层钩子的 ShouldTakeOverOpenReset 自然放行
local function RestoreWorldMapZoomInterceptor(sc)
    ClearWorldMapOpenSession()
    return sc ~= nil
end

local function EnsureWorldMapOpenZoomGuard()
    if not IsWorldMapZoomGuardEnabled() then return false end
    local wmf = _G.WorldMapFrame
    if not IsSafeFrame(wmf) then return false end
    local sc = wmf.ScrollContainer
    if not IsSafeFrame(sc) then return false end
    -- 没有 OpenMap 接管时，暴雪自己的 ResetZoom 就是正确行为，不接管
    local wmMod = GetOpenMapWorldMap()
    if not wmMod then return false end

    -- 每次调用都确认自己仍是最外层：OpenMap 的 Setup 可能晚于本模块登录时执行，
    -- 若它把 hooksecurefunc 挂在我们之后，这里就再挂一层后置钩子。
    InstallWorldMapZoomInterceptor(sc)

    if not wmZoomHookedFrame[wmf] then
        wmZoomHookedFrame[wmf] = true
        if sc.HookScript then
            sc:HookScript("OnMouseDown", MarkWorldMapUserActed)
            sc:HookScript("OnMouseWheel", MarkWorldMapUserActed)
        end
        if wmf.HookScript then
            wmf:HookScript("OnShow", function(self)
                if not IsWorldMapZoomGuardEnabled() then
                    ClearWorldMapOpenSession()
                    return
                end
                -- 开图/切图的第一时间重新确认最外层并登记窗口，晚一帧的 FlushLogRefit 就能被同帧接管
                InstallWorldMapZoomInterceptor(sc)
                ArmWorldMapOpenSession(self)
            end)
            wmf:HookScript("OnHide", OnWorldMapHidden)
        end
        if _G.hooksecurefunc then
            if type(wmf.Maximize) == "function" then
                _G.hooksecurefunc(wmf, "Maximize", ClearWorldMapOpenSession)
            end
            if type(wmf.Minimize) == "function" then
                _G.hooksecurefunc(wmf, "Minimize", ClearWorldMapOpenSession)
            end
        end
    end
    return true
end
mod.EnsureWorldMapOpenZoomGuard = EnsureWorldMapOpenZoomGuard
mod.RestoreWorldMapZoomInterceptor = RestoreWorldMapZoomInterceptor

function mod:OnEnable()
    InstallEUISetCVarHook()
    EnsureMenuOverlapHooks()
    EnsureWorldMapOpenZoomGuard()
    self:RegisterEvent("PLAYER_TARGET_CHANGED", ClearStaleCDMTargetDebuffOverlays)
    local function OnTargetStateChanged()
        if IsTargetMissingOrDead() then ClearStaleCDMTargetDebuffOverlays() end
    end
    self:RegisterUnitEvent("UNIT_HEALTH", "target", OnTargetStateChanged)
    self:RegisterUnitEvent("UNIT_FLAGS", "target", OnTargetStateChanged)
    local EUI = _G.EllesmereUI
    if EUI and type(EUI.RefreshPage) == "function" and not mod._cdmGlowPageHooked then
        mod._cdmGlowPageHooked = true
        _G.hooksecurefunc(EUI, "RefreshPage", function()
            if mod._active then C_Timer.After(0.05, AttachCDMGreyGlowHints) end
        end)
    end
    self:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, _, unit)
        local NP = _G.C_NamePlate
        if NP and NP.GetNamePlateForUnit and unit then
            local ok, bp = pcall(NP.GetNamePlateForUnit, unit)
            if ok and bp then
                local ep = FindEUIPlateFromBlizzPlate(bp)
                if ep then
                    HookEUIPlate(ep)
                    return
                end
            end
        end
        C_Timer.After(0, ScanAllPlates)
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        EnsureMenuOverlapHooks()
        EnsureWorldMapOpenZoomGuard()
        C_Timer.After(0.5, function()
            if mod._active then
                EnsureWorldMapOpenZoomGuard()
                ScanAllPlates()
            end
        end)
    end)
    C_Timer.After(0.5, function()
        if mod._active then
            EnsureWorldMapOpenZoomGuard()
            ScanAllPlates()
        end
    end)
end

function mod:OnDisable()
    RestoreEUISetCVarHook()
    ClearWorldMapOpenSession()
    local wmf = _G.WorldMapFrame
    if wmf and wmf.ScrollContainer then
        RestoreWorldMapZoomInterceptor(wmf.ScrollContainer)
    end
    for i = #openMenus, 1, -1 do openMenus[i] = nil end
    for i = #menuPending, 1, -1 do menuPending[i] = nil end
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "防强开友方名",
        tooltip = "阻止 EUI 登录时强开友方玩家名字，尊重游戏界面设置。",
        getValue = function() return db.guardFriendlyNameCVar ~= false end,
        setValue = function(v) db.guardFriendlyNameCVar = v == true end,
    })
    y = y - h
    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "计数防压字",
        tooltip = "按任务计数与稀有图标宽度平移怪物名字并同步字号。",
        getValue = function() return db.fixNameplateQuestOverlap ~= false end,
        setValue = function(v)
            db.fixNameplateQuestOverlap = v == true
            if db.fixNameplateQuestOverlap then ScanAllPlates() end
        end,
    }, {
        type = "toggle",
        text = "菜单防重叠",
        tooltip = "提高小地图等下拉菜单底板不透明度，贴边子菜单自动左翻。",
        getValue = function() return db.fixMenuOverlap ~= false end,
        setValue = function(v) db.fixMenuOverlap = v == true end,
    })
    y = y - h
    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "开图防跳缩放",
        tooltip = "拦截 OpenMap 窗口化开图首帧后的误重置缩放，保留正常缩放与拖拽。",
        getValue = function() return db.fixWorldMapOpenZoom ~= false end,
        setValue = function(v)
            db.fixWorldMapOpenZoom = v == true
            if db.fixWorldMapOpenZoom then
                EnsureWorldMapOpenZoomGuard()
            else
                ClearWorldMapOpenSession()
                local wmf = _G.WorldMapFrame
                if wmf and wmf.ScrollContainer then
                    RestoreWorldMapZoomInterceptor(wmf.ScrollContainer)
                end
            end
        end,
    }, blank)
    y = y - h
    return y
end
