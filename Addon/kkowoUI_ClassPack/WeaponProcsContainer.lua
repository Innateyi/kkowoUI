----------------------------------------------------------------------
--  kkowoUI_ClassPack — WeaponProcsContainer.lua
--  原创客户端原生光环容器（AuraContainer / CustomAuraContainerTemplate）封装：
--    • 100% 直接调用 WoW 16001 原生客户端 API，不复制任何 DaylightUI 代码/贴图
--    • 静态构建按钮视觉（仅在 initializeFrame 或非受限期操作，绝不挂 OnShow/OnSizeChanged）
--    • 贴图全源自 kkowoUI_Media（MerfinMain.tga / SoftGlow.tga）
--    • 位置默认对齐 API.GetFrame("procs") 避开光效区，并接入 F.RegisterMover
--    • 止损保护：若客户端原生容器 API 不可用或触发异常，立即降级返回 supported=false，
--      绝不强行 hack 或引起战斗 taint，完整信息供上游 PR 清单留证
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, table_concat, table_sort, tostring, type =
    ipairs, pairs, pcall, table.concat, table.sort, tostring, type
local CreateFrame = _G.CreateFrame
local C_Timer = _G.C_Timer
local InCombatLockdown = _G.InCombatLockdown

local WPC = {}
F.ClassPack = F.ClassPack or {}
F.ClassPack.WeaponProcsContainer = WPC

local BAR_TEX  = F.MEDIA .. "Textures\\MerfinMain.tga"
local GLOW_TEX = F.MEDIA .. "Textures\\SoftGlow.tga"

local state = {
    anchor = nil,
    playerContainer = nil,
    targetContainer = nil,
    playerSlots = {},
    targetSlots = {},
    fingerprint = nil,
    gen = 0,
    supported = nil,     -- nil = 未探测 | true = 可用 | false = 止损不可用
    stopLossReason = nil,
    buildToken = 0,
    targetEnabled = true,
    activeEntries = {},
}

local function FormatDurationRule()
    local SU = _G.C_StringUtil
    local R = _G.Enum and _G.Enum.NumericRuleFormatRounding
    if SU and SU.CreateNumericRuleFormatter and R and R.Nearest and R.Up then
        local okF, nf = pcall(SU.CreateNumericRuleFormatter)
        if okF and nf and nf.SetBreakpoints then
            local okB = pcall(nf.SetBreakpoints, nf, {
                { threshold = 0,    format = "%.1f", step = 0.1, rounding = R.Nearest },
                { threshold = 10,   format = "%d",   step = 1,   rounding = R.Up },
                { threshold = 90,   format = "%dm",  step = 60,  rounding = R.Up, components = { { div = 60 } } },
                { threshold = 5401, format = "%dh",  step = 3600, rounding = R.Up, components = { { div = 3600 } } },
            })
            if okB then return nf end
        end
    end
    return nil
end

local durationFormatter = nil

local function BuildSlotVisual(btn, entry, cfg)
    -- 严禁在此按钮上挂任何 OnShow/OnSizeChanged/OnUpdate 脚本（12.x/16001 引擎 SetShown(secret) 约束）
    local w = cfg.width or 196
    local h = cfg.height or 18
    local showIcon = cfg.showIcon ~= false
    local r, g, b = entry.r or 0.98, entry.g or 0.80, entry.b or 0.34

    if btn.SetSize then btn:SetSize(w, h) end
    if btn.EnableMouse then btn:EnableMouse(false) end
    if btn.SetMouseClickEnabled then pcall(btn.SetMouseClickEnabled, btn, false) end
    if btn.SetMouseMotionEnabled then pcall(btn.SetMouseMotionEnabled, btn, false) end

    local bg = btn:CreateTexture(nil, "BACKGROUND", nil, -2)
    bg:SetAllPoints()
    bg:SetColorTexture(0.05, 0.06, 0.08, 0.84)

    local glow = btn:CreateTexture(nil, "BACKGROUND", nil, -1)
    glow:SetPoint("TOPLEFT", -4, 4)
    glow:SetPoint("BOTTOMRIGHT", 4, -4)
    glow:SetTexture(GLOW_TEX)
    glow:SetVertexColor(r, g, b, 0.22)

    local iconW = showIcon and h or 0
    local iconTex = nil
    if showIcon then
        iconTex = btn:CreateTexture(nil, "ARTWORK", nil, 1)
        iconTex:SetSize(h, h)
        iconTex:SetPoint("LEFT", btn, "LEFT", 0, 0)
        iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        iconTex:SetTexture(entry.icon or 134400)
    end

    local bar = CreateFrame("StatusBar", nil, btn)
    bar:SetPoint("TOPLEFT", btn, "TOPLEFT", iconW + (showIcon and 2 or 0), -1)
    bar:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
    bar:SetStatusBarTexture(BAR_TEX)
    bar:SetStatusBarColor(r, g, b, 0.92)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(1)

    local nameFS = bar:CreateFontString(nil, "OVERLAY")
    if nameFS.SetFont then pcall(nameFS.SetFont, nameFS, F.GetFont(), 11, "OUTLINE") end
    nameFS:SetPoint("LEFT", bar, "LEFT", 5, 0)
    nameFS:SetJustifyH("LEFT")
    nameFS:SetTextColor(0.96, 0.97, 0.99, 1)
    nameFS:SetText(cfg.showName ~= false and (entry.label or "") or "")

    local timeFS = bar:CreateFontString(nil, "OVERLAY")
    if timeFS.SetFont then pcall(timeFS.SetFont, timeFS, F.GetFont(), 11, "OUTLINE") end
    timeFS:SetPoint("RIGHT", bar, "RIGHT", -5, 0)
    timeFS:SetJustifyH("RIGHT")
    timeFS:SetTextColor(0.98, 0.98, 1.00, 1)

    local countFS = bar:CreateFontString(nil, "OVERLAY")
    if countFS.SetFont then pcall(countFS.SetFont, countFS, F.GetFont(), 10, "OUTLINE") end
    countFS:SetPoint("RIGHT", timeFS, "LEFT", -6, 0)
    countFS:SetJustifyH("RIGHT")
    countFS:SetTextColor(1.00, 0.88, 0.45, 1)

    -- 绑定原生 AuraButton 驱动接口（战斗中由客户端 C++ 直接刷新，零 Lua 读秘密值）
    if iconTex and btn.SetIcon then pcall(btn.SetIcon, btn, iconTex) end

    local E = _G.Enum
    local remDir = E and E.StatusBarTimerDirection and E.StatusBarTimerDirection.RemainingTime or nil
    local immInterp = E and E.StatusBarInterpolation and E.StatusBarInterpolation.Immediate or nil
    local okBar = false
    if btn.SetDurationBar then
        if remDir ~= nil or immInterp ~= nil then
            local opts = {}
            if remDir ~= nil then opts.direction = remDir end
            if immInterp ~= nil then opts.interpolation = immInterp end
            okBar = pcall(btn.SetDurationBar, btn, bar, opts)
        end
        if not okBar then okBar = pcall(btn.SetDurationBar, btn, bar, {}) end
        if not okBar then okBar = pcall(btn.SetDurationBar, btn, bar) end
    end
    if not okBar then
        state.supported = false
        state.stopLossReason = "AuraContainer button.SetDurationBar 不可用（需转入上游 PR 方案）"
    end

    if btn.SetDurationText then
        if durationFormatter == nil then durationFormatter = FormatDurationRule() or false end
        local opts = durationFormatter and { textFormatter = durationFormatter } or {}
        pcall(btn.SetDurationText, btn, timeFS, opts)
    end
    if btn.SetApplicationCount then
        pcall(btn.SetApplicationCount, btn, countFS, {})
    end

    -- 使用原生 AuraShown 动画（无需 OnShow 脚本，不附带 Hide 回调）
    if F.MotionOn() and btn.AddAuraShownAnimation and F.AnimKit and F.AnimKit.CreateFlashAG then
        local flashAG = F.AnimKit.CreateFlashAG(glow, 0.65, 0.18, 0.25, false)
        if flashAG then pcall(btn.AddAuraShownAnimation, btn, flashAG) end
    end

    btn._kkSlotVisual = { bg = bg, glow = glow, icon = iconTex, bar = bar, name = nameFS, time = timeFS, count = countFS }
end

function WPC.EnsureAnchor(cfg)
    if state.anchor then return state.anchor end
    local w = (cfg and cfg.width) or 196
    local h = (cfg and cfg.height) or 18
    local f = CreateFrame("Frame", "kkowoUI_WeaponProcsAnchor", _G.UIParent)
    f:SetSize(w, h)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(25)
    f:EnableMouse(false)

    -- 优先避开 DaylightUI_Procs 光效区（位于其正下方，避免重叠）
    local api = F.API()
    local procsFrame = api and type(api.GetFrame) == "function" and api.GetFrame("procs") or nil
    if procsFrame and not F.IsForbiddenFrame(procsFrame) then
        f:SetPoint("TOP", procsFrame, "BOTTOM", 0, -18)
    else
        f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -155)
    end

    F.RegisterMover(f, "WeaponProcs", "武器触发计时条", { "CENTER", _G.UIParent, "CENTER", 0, -155 })
    state.anchor = f
    return f
end

local function ComputeFingerprint(entries, cfg)
    local parts = {
        tostring(cfg.width or 196),
        tostring(cfg.height or 18),
        tostring(cfg.spacing or 4),
        tostring(cfg.growUp == true),
        tostring(cfg.showIcon ~= false),
        tostring(cfg.showName ~= false),
    }
    for _, e in ipairs(entries) do
        local ids = {}
        for _, id in ipairs(e.idList or {}) do ids[#ids + 1] = id end
        table_sort(ids)
        parts[#parts + 1] = e.key .. ":" .. (e.unit or "player") .. ":" .. table_concat(ids, ",")
    end
    return table_concat(parts, "|")
end

local function DisableContainerSlots(cont, slotList)
    if not cont then return end
    if cont.SetAuraSlotEnabled then
        for _, slotKey in ipairs(slotList) do
            pcall(cont.SetAuraSlotEnabled, cont, slotKey, false)
        end
    end
    if cont.Hide and not (InCombatLockdown and InCombatLockdown()) then
        pcall(cont.Hide, cont)
    end
end

function WPC.Release()
    DisableContainerSlots(state.playerContainer, state.playerSlots)
    DisableContainerSlots(state.targetContainer, state.targetSlots)
    state.playerContainer = nil
    state.targetContainer = nil
    state.playerSlots = {}
    state.targetSlots = {}
    state.fingerprint = nil
    state.activeEntries = {}
end

local function BuildUnitContainer(unit, filter, list, cfg, yOffset)
    state.gen = state.gen + 1
    local cName = "kkowoUI_WP_" .. unit .. "_" .. tostring(state.gen)
    local okC, cont = pcall(_G.CreateFrame, "AuraContainer", cName, state.anchor, "CustomAuraContainerTemplate")
    if not okC or not cont then
        return nil, nil, "客户端不支持 CreateFrame('AuraContainer', ..., 'CustomAuraContainerTemplate')"
    end
    if type(cont.SetUnit) ~= "function" or type(cont.AddAuraSlot) ~= "function" then
        return nil, nil, "AuraContainer 缺少 SetUnit / AddAuraSlot 接口"
    end

    local w = cfg.width or 196
    local h = cfg.height or 18
    local gap = cfg.spacing or 4
    local up = cfg.growUp == true

    cont:ClearAllPoints()
    cont:SetPoint(up and "BOTTOMLEFT" or "TOPLEFT", state.anchor, up and "BOTTOMLEFT" or "TOPLEFT", 0, yOffset or 0)
    cont:SetSize(w, h)
    pcall(cont.SetUnit, cont, unit)

    local slotKeys = {}
    for idx, entry in ipairs(list) do
        local idSet = {}
        for _, id in ipairs(entry.idList or {}) do
            idSet[id] = true
        end
        local slotKey = "kkWP_" .. unit .. "_" .. entry.key .. "_" .. tostring(state.gen)
        local slotOffsetY = (idx - 1) * (h + gap) * (up and 1 or -1)
        local okAdd = pcall(cont.AddAuraSlot, cont, slotKey, filter, {
            candidateFilters = { includeSpellIDs = idSet },
            initializeFrame = function(btn)
                btn:ClearAllPoints()
                btn:SetPoint(up and "BOTTOMLEFT" or "TOPLEFT", cont, up and "BOTTOMLEFT" or "TOPLEFT", 0, slotOffsetY)
                BuildSlotVisual(btn, entry, cfg)
            end,
        })
        if not okAdd then
            return nil, nil, "AuraContainer:AddAuraSlot 调用失败"
        end
        slotKeys[#slotKeys + 1] = slotKey
        if cont.SetAuraSlotEnabled then
            pcall(cont.SetAuraSlotEnabled, cont, slotKey, unit ~= "target" or state.targetEnabled)
        end
    end

    if cont.Show then pcall(cont.Show, cont) end
    return cont, slotKeys, nil
end

function WPC.BuildNow(entries, cfg)
    if state.supported == false then return false end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_WP_ContainerBuild", function()
            WPC.BuildNow(entries, cfg)
        end)
        return false
    end

    cfg = cfg or {}
    WPC.EnsureAnchor(cfg)

    local playerList, targetList = {}, {}
    for _, e in ipairs(entries or {}) do
        if e.enabled and not e.instantProc and e.idList and e.idList[1] then
            if e.unit == "target" then
                targetList[#targetList + 1] = e
            else
                playerList[#playerList + 1] = e
            end
        end
    end

    local combined = {}
    for _, e in ipairs(playerList) do combined[#combined + 1] = e end
    for _, e in ipairs(targetList) do combined[#combined + 1] = e end
    local fp = ComputeFingerprint(combined, cfg)
    if (state.playerContainer or state.targetContainer) and state.fingerprint == fp then
        return true
    end

    WPC.Release()
    if #combined == 0 then
        state.fingerprint = fp
        return true
    end

    local h = cfg.height or 18
    local gap = cfg.spacing or 4
    local up = cfg.growUp == true

    if #playerList > 0 then
        local c, slots, err = BuildUnitContainer("player", "HELPFUL", playerList, cfg, 0)
        if not c then
            state.supported = false
            state.stopLossReason = err
            WPC.Release()
            return false
        end
        state.playerContainer = c
        state.playerSlots = slots
    end

    if #targetList > 0 then
        local yOff = (#playerList > 0) and ((#playerList * (h + gap)) * (up and 1 or -1)) or 0
        local tc, tSlots, err = BuildUnitContainer("target", "HARMFUL", targetList, cfg, yOff)
        if not tc then
            state.supported = false
            state.stopLossReason = err
            WPC.Release()
            return false
        end
        state.targetContainer = tc
        state.targetSlots = tSlots
    end

    if state.supported == false then
        WPC.Release()
        return false
    end

    state.supported = true
    state.stopLossReason = nil
    state.fingerprint = fp
    for _, e in ipairs(combined) do
        state.activeEntries[e.key] = true
    end
    return true
end

function WPC.ScheduleBuild(entries, cfg)
    state.buildToken = state.buildToken + 1
    local tok = state.buildToken
    if C_Timer and C_Timer.After then
        C_Timer.After(0.35, function()
            if tok ~= state.buildToken then return end
            WPC.BuildNow(entries, cfg)
        end)
    else
        WPC.BuildNow(entries, cfg)
    end
end

-- 战斗安全：通过 SetAuraSlotEnabled 切换目标减益槽（避免友方目标误显示）
function WPC.SetTargetActive(allow)
    state.targetEnabled = allow == true
    local tc = state.targetContainer
    if tc and tc.SetAuraSlotEnabled then
        for _, slotKey in ipairs(state.targetSlots) do
            pcall(tc.SetAuraSlotEnabled, tc, slotKey, state.targetEnabled)
        end
    end
end

function WPC.IsSupported()
    return state.supported == true
end

function WPC.IsActive()
    return state.supported == true and (state.playerContainer ~= nil or state.targetContainer ~= nil)
end

function WPC.HasEntry(key)
    return state.activeEntries[key] == true
end

function WPC.GetStopLossReport()
    return {
        supported = state.supported,
        reason = state.stopLossReason,
    }
end

function WPC.ResetForTest()
    WPC.Release()
    state.supported = nil
    state.stopLossReason = nil
end
