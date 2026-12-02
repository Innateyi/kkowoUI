----------------------------------------------------------------------
--  kkowoUI — CombatFX/HealthTrail.lua
--  血条掉血缓降拖影（仅公开 API：me.Paint("unit") + API.Attach + 自建 SetClipsChildren）
--    • 作用于 player / target / focus 三个单位框体
--    • 12.x 机密血量：直接交给 StatusBar:SetValue(hp, ExponentialEaseOut) 由客户端 C 端缓降
--    • 可读血量：使用 F.AnimKit.StartOnDemand 仅在追平期间缓降，追平即撤除 OnUpdate
--    • 服从 DaylightUI.API.MotionOn()，零内部字段依赖
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local math_max, math_min, pairs, pcall, setmetatable = math.max, math.min, pairs, pcall, setmetatable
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
local paintHandle = nil
local styleHandle = nil
local unlockHandle = nil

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
        ghost:SetAllPoints(clip)
        ghost:SetStatusBarTexture(TRAIL_TEX)
        ghost:SetStatusBarColor(1.00, 0.34, 0.30, mod:GetDB().alpha or 0.55)
        ghost:SetMinMaxValues(0, 1)
        ghost:SetValue(0)
        ghost:EnableMouse(false)
        ghost:Hide()

        st = { frame = frame, clip = clip, ghost = ghost, unit = unit, healthBar = parts.health }
        layers[frame] = st
    end
    st.unit = unit
    st.healthBar = parts.health
    st.clip:ClearAllPoints()
    st.clip:SetAllPoints(parts.health)
    if parts.health.GetFrameLevel then
        local lvl = F.PlainNumber(parts.health:GetFrameLevel(), 2) or 2
        st.clip:SetFrameLevel(lvl + 1)
        st.ghost:SetFrameLevel(lvl + 1)
    end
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

    local hp = _G.UnitHealth and _G.UnitHealth(unit) or nil
    local mx = _G.UnitHealthMax and _G.UnitHealthMax(unit) or nil
    if hp == nil or mx == nil then return end

    local ghost = st.ghost
    local a = F.PlainNumber(mod:GetDB().alpha, 0.55) or 0.55
    ghost:SetStatusBarColor(1.00, 0.34, 0.30, a)

    -- 12.x 机密血量通路：零 Lua 比较，直接交 C 端 ExponentialEaseOut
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
        ghost:Show()
        return
    end

    -- 可读血量通路：仅在掉血时启动按需缓降，追平即置 nil（零常驻 OnUpdate）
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
    local st = EnsureLayer(frame, parts, unit)
    if st then
        frameByUnit[unit] = st
        SyncUnitHealth(unit, true)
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
        styleHandle = F.me.On("StyleChanged", function()
            if not F.MotionOn() then StopAll() end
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
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
    end
end
