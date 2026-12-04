----------------------------------------------------------------------
--  kkowoUI — CombatFX/HealthTrail.lua
--  血条掉血缓降拖影（仅公开 API：me.Paint("unit") + API.Attach + 缺失段裁切 + 宿主斜切遮罩同步）
--    • 作用于 player / target / focus 三个实时单位框体（忽略选项预览框）
--    • 裁切框严格锚定在当前血条填充边之后的缺失血量段，绝不压盖存活血条本体
--    • 通过 WoW 标准 Texture Mask API 复制 parts.healthBack 静态斜切遮罩，斜边零溢出
--    • 镜像宿主血条方向（GetOrientation / GetReverseFill），目标反向填充方向一致
--    • 12.x 机密血量：C 端 ExponentialEaseOut 缓降 + 满血 alpha=0 曲线双保险
--    • 可读血量：使用 F.AnimKit.StartOnDemand 仅在追平期间缓降，追平即撤除 OnUpdate
--    • 服从 DaylightUI.API.MotionOn()，零内部字段依赖
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local math_max, math_min, pairs, pcall, setmetatable, type = math.max, math.min, pairs, pcall, setmetatable, type
local CreateFrame = _G.CreateFrame

local mod = F.RegisterModule("fxHealthTrail", {
    title = "血条掉血拖影",
    desc = "在玩家、目标与焦点血条上叠加柔和的掉血缓降拖影，零常驻轮询。",
    group = "combatfx",
    order = 10,
    defaults = {
        enabled = true,
        speed = 5.5,
        alpha = 0.55,
    },
})

local WATCH_UNITS = { player = true, target = true, focus = true }
local TRAIL_TEX = F.MEDIA .. "Textures\\MerfinMain.tga"

local layers = setmetatable({}, { __mode = "k" })
local frameByUnit = {}
local maskScratch = {}
local fullHealthCurve = nil
local paintHandle = nil
local frameStyledHandle = nil
local styleHandle = nil
local unlockHandle = nil

local function IsLiveUnitFrame(frame, unit)
    local api = F.API()
    if not (api and type(api.Frames) == "function") then
        return true
    end
    local ok, iter = pcall(api.Frames, "unit")
    if not (ok and type(iter) == "function") then
        return true
    end
    for liveFrame, liveUnit in iter do
        if liveFrame == frame and (unit == nil or liveUnit == unit) then
            return true
        end
    end
    return false
end

local function EnsureFullHealthCurve()
    if fullHealthCurve ~= nil then
        return fullHealthCurve or nil
    end
    if not (F.AnimKit and F.AnimKit.CreateAlphaCurve) then
        fullHealthCurve = false
        return nil
    end
    local curve = F.AnimKit.CreateAlphaCurve({
        { 0.0,   1.0 },
        { 0.999, 1.0 },
        { 1.0,   0.0 },
    })
    if curve then
        local linearType = _G.Enum and _G.Enum.LuaCurveType and _G.Enum.LuaCurveType.Linear
        if linearType ~= nil and curve.SetType then
            pcall(curve.SetType, curve, linearType)
        end
        fullHealthCurve = curve
        return curve
    end
    fullHealthCurve = false
    return nil
end

local function SyncMasksFrom(dstTex, srcTex, applied)
    if not (dstTex and dstTex.AddMaskTexture and dstTex.RemoveMaskTexture) then
        return
    end
    local n = 0
    if srcTex and srcTex.GetNumMaskTextures and srcTex.GetMaskTexture then
        local okN, cnt = pcall(srcTex.GetNumMaskTextures, srcTex)
        if okN and not F.IsSecret(cnt) and type(cnt) == "number" and cnt > 0 then
            local lim = math_min(3, cnt)
            for i = 1, lim do
                local okM, m = pcall(srcTex.GetMaskTexture, srcTex, i)
                if okM and not F.IsSecret(m) and m ~= nil then
                    n = n + 1
                    maskScratch[n] = m
                end
            end
        end
    end
    local oldN = #applied
    local same = (oldN == n)
    if same then
        for i = 1, n do
            if applied[i] ~= maskScratch[i] then
                same = false
                break
            end
        end
    end
    if same then
        for i = 1, n do maskScratch[i] = nil end
        return
    end
    -- 先摘除不再需要的旧遮罩，确保始终不超过 WoW 单贴图 3 遮罩硬件上限
    for i = 1, oldN do
        local old = applied[i]
        local keep = false
        for j = 1, n do
            if maskScratch[j] == old then
                keep = true
                break
            end
        end
        if not keep then
            pcall(dstTex.RemoveMaskTexture, dstTex, old)
        end
    end
    for j = 1, n do
        local m = maskScratch[j]
        local already = false
        for i = 1, oldN do
            if applied[i] == m then
                already = true
                break
            end
        end
        if not already then
            pcall(dstTex.AddMaskTexture, dstTex, m)
        end
    end
    for i = 1, n do
        applied[i] = maskScratch[i]
        maskScratch[i] = nil
    end
    for i = oldN, n + 1, -1 do
        applied[i] = nil
    end
end

local function SyncClipAndGhost(st)
    if not (st and st.healthBar and st.clip and st.ghost) then return end
    local health = st.healthBar
    local fill = st.healthFill or (health.GetStatusBarTexture and health:GetStatusBarTexture()) or nil
    local orient = "HORIZONTAL"
    if health.GetOrientation then
        local okO, o = pcall(health.GetOrientation, health)
        if okO and not F.IsSecret(o) and type(o) == "string" and o ~= "" then
            orient = o
        end
    end
    local rev = false
    if health.GetReverseFill then
        local okR, r = pcall(health.GetReverseFill, health)
        if okR and not F.IsSecret(r) and r == true then
            rev = true
        end
    end

    if st.laidHealth ~= health or st.laidFill ~= fill or st.laidOrient ~= orient or st.laidRev ~= rev then
        st.laidHealth = health
        st.laidFill = fill
        st.laidOrient = orient
        st.laidRev = rev

        local clip = st.clip
        local ghost = st.ghost
        clip:ClearAllPoints()
        if fill then
            if orient == "VERTICAL" then
                clip:SetPoint("LEFT", health, "LEFT", 0, 0)
                clip:SetPoint("RIGHT", health, "RIGHT", 0, 0)
                if rev then
                    clip:SetPoint("TOP", fill, "BOTTOM", 0, 0)
                    clip:SetPoint("BOTTOM", health, "BOTTOM", 0, 0)
                else
                    clip:SetPoint("TOP", health, "TOP", 0, 0)
                    clip:SetPoint("BOTTOM", fill, "TOP", 0, 0)
                end
            else
                clip:SetPoint("TOP", health, "TOP", 0, 0)
                clip:SetPoint("BOTTOM", health, "BOTTOM", 0, 0)
                if rev then
                    clip:SetPoint("LEFT", health, "LEFT", 0, 0)
                    clip:SetPoint("RIGHT", fill, "LEFT", 0, 0)
                else
                    clip:SetPoint("LEFT", fill, "RIGHT", 0, 0)
                    clip:SetPoint("RIGHT", health, "RIGHT", 0, 0)
                end
            end
        else
            clip:SetAllPoints(health)
        end

        ghost:ClearAllPoints()
        ghost:SetAllPoints(health)
        if ghost.SetOrientation then pcall(ghost.SetOrientation, ghost, orient) end
        if ghost.SetReverseFill then pcall(ghost.SetReverseFill, ghost, rev) end
    end

    if health.GetFrameLevel then
        local lvl = F.PlainNumber(health:GetFrameLevel(), 2) or 2
        if st.laidLevel ~= lvl then
            st.laidLevel = lvl
            st.clip:SetFrameLevel(lvl + 1)
            st.ghost:SetFrameLevel(lvl + 1)
        end
    end

    -- 仅复制 parts.healthBack 的静态框体斜切遮罩（绝不复制 healthFill 动态边遮罩，以免裁掉缺失段残影）
    local ghostTex = st.ghost.GetStatusBarTexture and st.ghost:GetStatusBarTexture() or nil
    if ghostTex then
        if st.ghostTex ~= ghostTex then
            st.ghostTex = ghostTex
            st.masks = {}
        end
        SyncMasksFrom(ghostTex, st.healthBack, st.masks)
    end
end

local function StopLayer(st)
    if not st then return end
    if st.ghost then
        if F.AnimKit and F.AnimKit.StopOnDemand then
            F.AnimKit.StopOnDemand(st.ghost)
        else
            st.ghost:SetScript("OnUpdate", nil)
        end
        st.ghost:Hide()
    end
    if st.clip then
        st.clip:SetAlpha(1)
    end
    st.curVal = nil
    st.targetVal = nil
end

local function EnsureLayer(frame, parts, unit)
    if not (frame and parts and parts.health) or F.IsForbiddenFrame(frame) then return nil end
    local st = layers[frame]
    if not st then
        local api = F.API()
        local host = (api and type(api.Attach) == "function" and api.Attach(frame)) or frame
        local clip = CreateFrame("Frame", nil, host)
        clip:SetClipsChildren(true)
        clip:EnableMouse(false)

        local ghost = CreateFrame("StatusBar", nil, clip)
        ghost:SetAllPoints(parts.health)
        ghost:SetStatusBarTexture(TRAIL_TEX)
        ghost:SetStatusBarColor(1.00, 0.34, 0.30, mod:GetDB().alpha or 0.55)
        ghost:SetMinMaxValues(0, 1)
        ghost:SetValue(0)
        ghost:EnableMouse(false)
        ghost:Hide()

        st = {
            frame = frame,
            clip = clip,
            ghost = ghost,
            unit = unit,
            healthBar = parts.health,
            healthFill = parts.healthFill,
            healthBack = parts.healthBack,
            masks = {},
        }
        layers[frame] = st
    end
    st.unit = unit
    st.healthBar = parts.health
    st.healthFill = parts.healthFill or (parts.health.GetStatusBarTexture and parts.health:GetStatusBarTexture()) or nil
    st.healthBack = parts.healthBack
    SyncClipAndGhost(st)
    return st
end

local function SyncUnitHealth(unit, snapOnly)
    if not (mod._active and WATCH_UNITS[unit]) then return end
    local st = frameByUnit[unit]
    if not st then return end
    if not F.MotionOn() or F.IsUnlocked() then
        StopLayer(st)
        return
    end
    if type(_G.UnitExists) == "function" then
        local okE, ex = pcall(_G.UnitExists, unit)
        if not (okE and not F.IsSecret(ex) and ex == true) then
            StopLayer(st)
            return
        end
    end

    SyncClipAndGhost(st)

    local hp = _G.UnitHealth and _G.UnitHealth(unit) or nil
    local mx = _G.UnitHealthMax and _G.UnitHealthMax(unit) or nil
    if hp == nil or mx == nil then return end

    local ghost = st.ghost
    local a = F.PlainNumber(mod:GetDB().alpha, 0.55) or 0.55
    ghost:SetStatusBarColor(1.00, 0.34, 0.30, a)

    -- 12.x 机密血量通路：零 Lua 比较，交 C 端 ExponentialEaseOut + 满血 alpha=0 曲线门控
    if F.IsSecret(hp) or F.IsSecret(mx) then
        if F.AnimKit and F.AnimKit.StopOnDemand then F.AnimKit.StopOnDemand(ghost) end
        st.curVal, st.targetVal = nil, nil
        pcall(ghost.SetMinMaxValues, ghost, 0, mx)
        local interp = _G.Enum and _G.Enum.StatusBarInterpolation and _G.Enum.StatusBarInterpolation.ExponentialEaseOut
        if interp ~= nil and not snapOnly then
            pcall(ghost.SetValue, ghost, hp, interp)
        else
            pcall(ghost.SetValue, ghost, hp)
        end
        local curve = EnsureFullHealthCurve()
        if curve and type(_G.UnitHealthPercent) == "function" then
            local okA, alphaVal = pcall(_G.UnitHealthPercent, unit, true, curve)
            if okA and alphaVal ~= nil then
                pcall(st.clip.SetAlpha, st.clip, alphaVal)
            else
                st.clip:SetAlpha(1)
            end
        else
            st.clip:SetAlpha(1)
        end
        ghost:Show()
        return
    end

    -- 可读血量通路：恢复 clip 满透明并仅在掉血时启动按需缓降，追平即置 nil（零常驻 OnUpdate）
    st.clip:SetAlpha(1)
    if type(hp) ~= "number" or type(mx) ~= "number" or mx <= 0 then return end
    ghost:SetMinMaxValues(0, mx)
    if snapOnly or st.curVal == nil or hp >= st.curVal then
        if F.AnimKit and F.AnimKit.StopOnDemand then F.AnimKit.StopOnDemand(ghost) end
        st.curVal = hp
        st.targetVal = hp
        ghost:SetValue(hp)
        ghost:Hide()
        return
    end

    st.targetVal = hp
    ghost:SetValue(st.curVal)
    ghost:Show()
    local spd = math_max(1.5, math_min(16, F.PlainNumber(mod:GetDB().speed, 5.5) or 5.5))
    if F.AnimKit and F.AnimKit.StartOnDemand then
        F.AnimKit.StartOnDemand(ghost, function(elapsed)
            if not (mod._active and F.MotionOn() and not F.IsUnlocked()) then
                ghost:Hide()
                return true
            end
            local cur = st.curVal or st.targetVal or 0
            local tgt = st.targetVal or 0
            if cur <= tgt + 0.5 then
                st.curVal = tgt
                ghost:SetValue(tgt)
                ghost:Hide()
                return true
            end
            local k = math_min(1, (elapsed or 0.016) * spd)
            cur = cur + (tgt - cur) * k
            st.curVal = cur
            ghost:SetValue(cur)
            return false
        end)
    else
        st.curVal = hp
        ghost:SetValue(hp)
        ghost:Hide()
    end
end

local function OnPaintUnit(frame, parts, unit)
    if not (mod._active and WATCH_UNITS[unit]) then return end
    if not IsLiveUnitFrame(frame, unit) then return end
    local st = EnsureLayer(frame, parts, unit)
    if st then
        frameByUnit[unit] = st
        SyncUnitHealth(unit, true)
    end
end

local function OnFrameStyled(kind, frame, unit, isPreview)
    if not mod._active or isPreview == true then return end
    if kind ~= "unit" or not WATCH_UNITS[unit] or not frame then return end
    if not IsLiveUnitFrame(frame, unit) then return end
    local api = F.API()
    local parts = api and type(api.Parts) == "function" and api.Parts(frame) or nil
    if parts and parts.health then
        local st = EnsureLayer(frame, parts, unit)
        if st then
            frameByUnit[unit] = st
        end
    else
        local st = layers[frame]
        if st then SyncClipAndGhost(st) end
    end
end

local function StopAll()
    for _, st in pairs(frameByUnit) do
        StopLayer(st)
    end
end

function mod:GetLayerForUnit(unit)
    return frameByUnit[unit]
end

function mod:OnEnable()
    if F.me and type(F.me.Paint) == "function" then
        paintHandle = F.me.Paint("unit", OnPaintUnit)
    end
    if F.me and type(F.me.On) == "function" then
        frameStyledHandle = F.me.On("FrameStyled", OnFrameStyled)
        styleHandle = F.me.On("StyleChanged", function()
            if not F.MotionOn() then
                StopAll()
            else
                for _, st in pairs(frameByUnit) do
                    SyncClipAndGhost(st)
                end
            end
        end)
        unlockHandle = F.me.On("UnlockChanged", function()
            if F.IsUnlocked() then StopAll() end
        end)
    end
    self:RegisterEvent("UNIT_HEALTH", function(_, _, u)
        u = F.PlainString(u, nil)
        if u and WATCH_UNITS[u] then SyncUnitHealth(u, false) end
    end)
    self:RegisterEvent("UNIT_MAXHEALTH", function(_, _, u)
        u = F.PlainString(u, nil)
        if u and WATCH_UNITS[u] then SyncUnitHealth(u, true) end
    end)
    self:RegisterEvent("PLAYER_TARGET_CHANGED", function() SyncUnitHealth("target", true) end)
    self:RegisterEvent("PLAYER_FOCUS_CHANGED", function() SyncUnitHealth("focus", true) end)
end

function mod:OnDisable()
    StopAll()
    local api = F.API()
    if api and type(api.Off) == "function" then
        if paintHandle then pcall(api.Off, paintHandle); paintHandle = nil end
        if frameStyledHandle then pcall(api.Off, frameStyledHandle); frameStyledHandle = nil end
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
