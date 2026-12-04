-- Minimal WoW 12.x (Interface 16001) Lua 5.1 mock environment for kkowoUI offline tests
local M = {}

local _now = 100.0
local _inCombat = false
local _inInstance = false
local _instanceType = "none"
local _instanceName = "Kalimdor"
local _zoneText = "杜隆塔尔"
local _subZoneText = "森金村"
local _resting = false
local _cvarEvents = false
local _aurasSecret = false
local _secretAPIs = {}
local _zeroReturnAPIs = {}
local _mouseFoci = {}
local _cursorX, _cursorY = 960, 540
local _mouselooking = false
local _userWaypoint = nil
local _superTrackWp = false
local _superTrackQuestID = 0
local _navProjector = nil
local _navLatencyFrames = 0
local _navPendingWp = nil
local _navAppliedWp = nil
local _navPendingAge = 0
local _navFrame = nil
local _locale = "zhCN"
local _eventListeners = {}
local _timers = {}
local _tickers = {}
local _activeAnimGroups = {}
local _mockHealPred = {}
local _combatCVarCalls = {}
local _cvars = {
    UnitNameFriendlyPlayerName = "0",
    nameplateShowFriends = "0",
    nameplateShowFriendlyPlayers = "0",
    nameplateShowFriendlyNPCs = "0",
    nameplateShowAll = "1",
    showInGameNavigation = "1",
    chatBubbles = "1",
    chatBubblesParty = "1",
    Outline = "2",
    SoftTargetInteract = "1",
    outlineModeShowLootEffectWhenDisabled = "0",
    WorldTextScale = "1",
}
local _loadedAddons = {
    DaylightUI = true,
    DaylightUI_UnitFrames = true,
    DaylightUI_ActionBars = true,
    DaylightUI_Nameplates = true,
    DaylightUI_Buffs = true,
    DaylightUI_InfoPanel = true,
    DaylightUI_Quests = true,
    DaylightUI_Chat = true,
    DaylightUI_Bags = true,
    DaylightUI_Tooltip = true,
    DaylightUI_Skins = true,
    DaylightUI_QoL = true,
    DaylightUI_Procs = true,
    DaylightUI_AuctionHouse = true,
    Questie = true,
    BigWigs = true,
    BugSack = true,
    GTFO = true,
    ["Scales-kkowo"] = true,
    OpenMap = true,
    DungeonsForever = true,
}
local _addonEnabled = {}
for k in pairs(_loadedAddons) do _addonEnabled[k] = 2 end
local _lodLoader = nil
local _prints = {}
local _protectedViolations = {}
local _allFrames = {}
local _secretSentinels = setmetatable({}, { __mode = "k" })
local _secretChecked = setmetatable({}, { __mode = "k" })
local _mockUnits = {}

local function makeSecretMT(label)
    local function forbid(op)
        return function()
            error("attempt to perform " .. op .. " on secret value (" .. tostring(label or "secret") .. ")", 2)
        end
    end
    return {
        __eq = forbid("comparison (==)"),
        __lt = forbid("comparison (<)"),
        __le = forbid("comparison (<=)"),
        __add = forbid("arithmetic (+)"),
        __sub = forbid("arithmetic (-)"),
        __mul = forbid("arithmetic (*)"),
        __div = forbid("arithmetic (/)"),
        __mod = forbid("arithmetic (%)"),
        __pow = forbid("arithmetic (^)"),
        __unm = forbid("unary minus (-)"),
        __len = forbid("length (#)"),
        __concat = forbid("concatenation (..)"),
        __tostring = function() return "<secret:" .. tostring(label or "value") .. ">" end,
    }
end

local function newSecretSentinel(label)
    local s = setmetatable({}, makeSecretMT(label))
    _secretSentinels[s] = true
    return s
end
M.NewSecret = newSecretSentinel

local function recordProtected(api, obj)
    if _inCombat then
        _protectedViolations[#_protectedViolations + 1] = api .. " on " .. tostring(obj and obj._name or obj)
    end
end

-- WoW string/math/table/bit extensions
string.trim = function(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
string.split = function(sep, s, max)
    local out = {}
    if not s then return end
    local pat = "([^" .. sep .. "]+)"
    for part in tostring(s):gmatch(pat) do
        out[#out + 1] = part
        if max and #out >= max then break end
    end
    return unpack(out)
end
function strsplit(sep, s, max) return string.split(sep, s, max) end
function strtrim(s) return string.trim(s) end
function wipe(t)
    if type(t) ~= "table" then return t end
    for k in pairs(t) do t[k] = nil end
    return t
end
table.wipe = wipe
function tinsert(t, a, b)
    if b == nil then table.insert(t, a) else table.insert(t, a, b) end
end
function tremove(t, i) return table.remove(t, i) end
function tContains(t, v)
    if type(t) ~= "table" then return false end
    for _, x in ipairs(t) do if x == v then return true end end
    return false
end
function CopyTable(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = CopyTable(v) end
    return o
end
function Mixin(obj, ...)
    for i = 1, select("#", ...) do
        local m = select(i, ...)
        if type(m) == "table" then
            for k, v in pairs(m) do obj[k] = v end
        end
    end
    return obj
end
bit = bit or {
    band = function(a, b)
        local r, p = 0, 1
        a, b = math.floor(a or 0), math.floor(b or 0)
        while a > 0 and b > 0 do
            if (a % 2 == 1) and (b % 2 == 1) then r = r + p end
            a = math.floor(a / 2); b = math.floor(b / 2); p = p * 2
        end
        return r
    end,
    bor = function(a, b)
        local r, p = 0, 1
        a, b = math.floor(a or 0), math.floor(b or 0)
        while a > 0 or b > 0 do
            if (a % 2 == 1) or (b % 2 == 1) then r = r + p end
            a = math.floor(a / 2); b = math.floor(b / 2); p = p * 2
        end
        return r
    end,
    lshift = function(a, n) return math.floor((a or 0) * (2 ^ (n or 0))) end,
    rshift = function(a, n) return math.floor((a or 0) / (2 ^ (n or 0))) end,
}

-- ColorMixin
function CreateColor(r, g, b, a)
    local c = { r = r or 1, g = g or 1, b = b or 1, a = a or 1 }
    function c:SetRGBA(nr, ng, nb, na) self.r, self.g, self.b, self.a = nr, ng, nb, na or 1 end
    function c:GetRGBA() return self.r, self.g, self.b, self.a end
    function c:GetRGB() return self.r, self.g, self.b end
    function c:GenerateHexColor()
        return string.format("%02x%02x%02x%02x",
            math.floor((self.a or 1) * 255), math.floor((self.r or 1) * 255),
            math.floor((self.g or 1) * 255), math.floor((self.b or 1) * 255))
    end
    function c:WrapTextInColorCode(t) return "|c" .. self:GenerateHexColor() .. tostring(t) .. "|r" end
    return c
end

-- Base Region / Frame prototype
local RegionProto = {}
RegionProto.__index = RegionProto

local function newRegion(objType, name, parent)
    local interactiveDefault = (objType == "Button" or objType == "CheckButton" or objType == "EditBox" or objType == "Slider")
    local r = setmetatable({
        _type = objType,
        _name = name,
        _parent = parent,
        _shown = true,
        _alpha = 1,
        _scale = 1,
        _w = 100,
        _h = 24,
        _points = {},
        _strata = "MEDIUM",
        _level = 1,
        _scripts = {},
        _events = {},
        _children = {},
        _regions = {},
        _attrs = {},
        _text = "",
        _font = { "Fonts\\ARKai_T.ttf", 12, "" },
        _drawLayer = "ARTWORK",
        _drawSublevel = 0,
        _mouseClick = interactiveDefault,
        _mouseMotion = interactiveDefault,
        _dragRegistered = false,
        _isMoving = false,
        _forbidden = false,
        _protected = false,
        _messages = {},
        _min = 0, _max = 100, _val = 50,
    }, RegionProto)
    if name and type(name) == "string" and name ~= "" then
        _G[name] = r
    end
    if parent and type(parent) == "table" then
        if objType == "Texture" or objType == "FontString" or objType == "MaskTexture" then
            if parent._regions then parent._regions[#parent._regions + 1] = r end
        else
            if parent._children then parent._children[#parent._children + 1] = r end
        end
    end
    return r
end

function RegionProto:GetObjectType() return self._type end
function RegionProto:IsObjectType(t) return self._type == t end
function RegionProto:GetName() return self._name end
function RegionProto:IsForbidden() return self._forbidden == true end
function RegionProto:IsProtected() return self._protected == true end
function RegionProto:GetParent() return self._parent end
function RegionProto:SetParent(p)
    if self._protected then recordProtected("SetParent", self) end
    self._parent = p
end
function RegionProto:GetChildren()
    if self._forbidden then error("Cannot access forbidden object: GetChildren") end
    return unpack(self._children)
end
function RegionProto:GetNumChildren()
    if self._forbidden then error("Cannot access forbidden object: GetNumChildren") end
    return #self._children
end
function RegionProto:GetRegions()
    if self._forbidden then error("Cannot access forbidden object: GetRegions") end
    return unpack(self._regions)
end
function RegionProto:GetNumRegions()
    if self._forbidden then error("Cannot access forbidden object: GetNumRegions") end
    return #self._regions
end
function RegionProto:Show()
    if self._protected then recordProtected("Show", self) end
    local was = self._shown
    self._shown = true
    if not was and self._scripts.OnShow then self._scripts.OnShow(self) end
end
function RegionProto:Hide()
    if self._protected then recordProtected("Hide", self) end
    local was = self._shown
    self._shown = false
    if was and self._scripts.OnHide then self._scripts.OnHide(self) end
end
function RegionProto:SetShown(v) if v then self:Show() else self:Hide() end end
function RegionProto:IsShown() return self._shown == true end
function RegionProto:IsVisible()
    local cur = self
    local guard = 0
    while cur and guard < 32 do
        guard = guard + 1
        if cur._shown == false then return false end
        local par = cur._parent
        if par == cur then break end
        cur = par
    end
    return true
end
function RegionProto:SetAlpha(a) self._alpha = a or 1 end
function RegionProto:GetAlpha() return self._alpha or 1 end
function RegionProto:SetAlphaFromBoolean(boolVal, trueAlpha, falseAlpha)
    local ta = trueAlpha ~= nil and trueAlpha or 1
    local fa = falseAlpha ~= nil and falseAlpha or 0
    self._lastAlphaFromBool = { val = boolVal, trueAlpha = ta, falseAlpha = fa }
    if _secretSentinels[boolVal] then
        self._alpha = ta
    else
        self._alpha = boolVal and ta or fa
    end
end
function RegionProto:SetVertexColorFromBoolean(boolVal, trueCol, falseCol)
    self._lastVertexColorFromBool = { val = boolVal, trueCol = trueCol, falseCol = falseCol }
    local c = (_secretSentinels[boolVal] or boolVal) and trueCol or falseCol
    if type(c) == "table" and c.r then
        self._vertexColor = { c.r, c.g, c.b, c.a or 1 }
    end
end
function RegionProto:GetEffectiveAlpha()
    local acc = 1
    local cur = self
    local guard = 0
    while cur and guard < 32 do
        guard = guard + 1
        acc = acc * (cur._alpha or 1)
        local par = cur._parent
        if par == cur then break end
        cur = par
    end
    return acc
end
function RegionProto:SetScale(s)
    if self._protected then recordProtected("SetScale", self) end
    self._scale = s or 1
end
function RegionProto:GetScale() return self._scale or 1 end
function RegionProto:SetIgnoreParentScale(on) self._ignoreParentScale = on == true end
function RegionProto:IsIgnoringParentScale() return self._ignoreParentScale == true end
function RegionProto:GetEffectiveScale()
    local acc = self._scale or 1
    if self._ignoreParentScale then return acc end
    local cur = self._parent
    local guard = 0
    while cur and guard < 32 do
        guard = guard + 1
        acc = acc * (cur._scale or 1)
        if cur._ignoreParentScale then break end
        local par = cur._parent
        if par == cur then break end
        cur = par
    end
    return acc
end
function RegionProto:SetWidth(w)
    if self._protected then recordProtected("SetWidth", self) end
    self._w = w or 0
end
function RegionProto:SetHeight(h)
    if self._protected then recordProtected("SetHeight", self) end
    self._h = h or 0
end
function RegionProto:SetSize(w, h)
    if self._protected then recordProtected("SetSize", self) end
    self._w, self._h = w or 0, h or w or 0
end
function RegionProto:GetWidth() return self._w or 0 end
function RegionProto:GetHeight() return self._h or 0 end
function RegionProto:GetSize() return self._w or 0, self._h or 0 end
local function mockOriginScaleFactor(self)
    local eff = self:GetEffectiveScale()
    local uiS = (_G.UIParent and _G.UIParent.GetEffectiveScale) and _G.UIParent:GetEffectiveScale() or 1
    if eff and eff > 0 and uiS and uiS > 0 then
        return uiS / eff
    end
    return 1
end
function RegionProto:GetLeft() return 100 * mockOriginScaleFactor(self) end
function RegionProto:GetRight() return 100 * mockOriginScaleFactor(self) + (self._w or 0) end
function RegionProto:GetTop() return 500 * mockOriginScaleFactor(self) end
function RegionProto:GetBottom() return 500 * mockOriginScaleFactor(self) - (self._h or 0) end
function RegionProto:GetCenter()
    local k = mockOriginScaleFactor(self)
    return 100 * k + (self._w or 0) / 2, 500 * k - (self._h or 0) / 2
end
function RegionProto:GetRect()
    local k = mockOriginScaleFactor(self)
    return 100 * k, 500 * k - (self._h or 0), self._w or 0, self._h or 0
end
function RegionProto:ClearAllPoints()
    if self._protected then recordProtected("ClearAllPoints", self) end
    self._points = {}
end
function RegionProto:SetPoint(pt, rel, rpt, x, y)
    if self._protected then recordProtected("SetPoint", self) end
    if type(rel) == "number" then x, y, rel, rpt = rel, rpt, self._parent, pt end
    self._points[#self._points + 1] = { pt or "CENTER", rel or self._parent, rpt or pt or "CENTER", x or 0, y or 0 }
end
function RegionProto:SetAllPoints(rel)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", rel or self._parent, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", rel or self._parent, "BOTTOMRIGHT", 0, 0)
end
function RegionProto:GetNumPoints() return #self._points end
function RegionProto:GetPoint(i)
    local p = self._points[i or 1]
    if not p then return nil end
    return p[1], p[2], p[3], p[4], p[5]
end
function RegionProto:SetFrameStrata(s) self._strata = s end
function RegionProto:GetFrameStrata() return self._strata end
function RegionProto:SetFrameLevel(l) self._level = l or 1 end
function RegionProto:GetFrameLevel() return self._level or 1 end
function RegionProto:SetFixedFrameStrata() end
function RegionProto:SetFixedFrameLevel() end
function RegionProto:SetToplevel() end
function RegionProto:Raise() end
function RegionProto:Lower() end
function RegionProto:SetClampedToScreen() end
function RegionProto:SetClampRectInsets() end
function RegionProto:SetClipsChildren(v) self._clipsChildren = (v == true) end
function RegionProto:DoesClipChildren() return self._clipsChildren == true end
function RegionProto:EnableMouse(on)
    if self._protected then recordProtected("EnableMouse", self) end
    local v = (on == true)
    self._mouseClick = v
    self._mouseMotion = v
end
function RegionProto:SetMouseClickEnabled(on)
    if self._protected then recordProtected("SetMouseClickEnabled", self) end
    self._mouseClick = (on == true)
end
function RegionProto:SetMouseMotionEnabled(on)
    self._mouseMotion = (on == true)
end
function RegionProto:IsMouseClickEnabled() return self._mouseClick == true end
function RegionProto:IsMouseMotionEnabled() return self._mouseMotion == true end
function RegionProto:EnableMouseWheel() end
function RegionProto:EnableKeyboard(on)
    if self._protected then recordProtected("EnableKeyboard", self) end
    self._keyboard = (on == true)
end
function RegionProto:SetPropagateKeyboardInput(allow)
    -- WoW 12.x: SetPropagateKeyboardInput 在战斗锁定期间对任意框体均为受保护调用
    recordProtected("SetPropagateKeyboardInput", self)
    self._propagateKeyboard = (allow == true)
end
function RegionProto:SetMovable(v) self._movable = (v == true) end
function RegionProto:IsMovable() return self._movable == true end
function RegionProto:SetResizable() end
function RegionProto:SetUserPlaced() end
function RegionProto:IsUserPlaced() return false end
function RegionProto:IsMouseOver() return self._mouseOver == true end
function RegionProto:IsMouseEnabled() return self._mouseClick == true or self._mouseMotion == true end
function RegionProto:StartMoving()
    if self._protected then recordProtected("StartMoving", self) end
    self._isMoving = true
end
function RegionProto:StopMovingOrSizing()
    if self._protected then recordProtected("StopMovingOrSizing", self) end
    self._isMoving = false
end
function RegionProto:RegisterForDrag(...)
    local has = select("#", ...) > 0
    self._dragRegistered = has
    if has then
        -- 模拟客户端中 RegisterForDrag 令框体参与鼠标拖拽命中（用于暴露被动容器未设 allowShiftDrag=false 的挡点击隐患）
        self._mouseClick = true
        self._mouseMotion = true
    end
end
function RegionProto:RegisterForClicks() end
function RegionProto:SetHitRectInsets() end
function RegionProto:SetIgnoreParentAlpha() end
function RegionProto:SetAttribute(k, v)
    if self._protected then recordProtected("SetAttribute", self) end
    self._attrs[k] = v
end
function RegionProto:GetAttribute(k) return self._attrs[k] end
function RegionProto:SetFrameRef(k, f)
    if self._protected then recordProtected("SetFrameRef", self) end
    self._frameRefs = self._frameRefs or {}
    self._frameRefs[k] = f
end
function RegionProto:GetFrameRef(k) return self._frameRefs and self._frameRefs[k] or nil end
function RegionProto:SetID(id) self._id = id end
function RegionProto:GetID() return self._id or 0 end
function RegionProto:SetBackdrop(b) self._backdrop = b end
function RegionProto:GetBackdrop() return self._backdrop end
function RegionProto:SetBackdropColor() end
function RegionProto:SetBackdropBorderColor() end
function RegionProto:SetScript(name, fn) self._scripts[name] = fn end
function RegionProto:GetScript(name) return self._scripts[name] end
function RegionProto:HasScript() return true end
function RegionProto:HookScript(name, fn)
    local prev = self._scripts[name]
    if prev then
        self._scripts[name] = function(...)
            prev(...)
            fn(...)
        end
    else
        self._scripts[name] = fn
    end
end
function RegionProto:RegisterEvent(ev)
    self._events[ev] = true
    if self._unitEvents then self._unitEvents[ev] = nil end
    _eventListeners[ev] = _eventListeners[ev] or {}
    _eventListeners[ev][self] = true
end
function RegionProto:RegisterUnitEvent(ev, u1, u2)
    self:RegisterEvent(ev)
    self._unitEvents = self._unitEvents or {}
    if u1 ~= nil or u2 ~= nil then
        local set = {}
        if u1 ~= nil then set[u1] = true end
        if u2 ~= nil then set[u2] = true end
        self._unitEvents[ev] = set
    else
        self._unitEvents[ev] = nil
    end
end
function RegionProto:UnregisterEvent(ev)
    self._events[ev] = nil
    if self._unitEvents then self._unitEvents[ev] = nil end
    if _eventListeners[ev] then _eventListeners[ev][self] = nil end
end
function RegionProto:UnregisterAllEvents()
    for ev in pairs(self._events) do
        if _eventListeners[ev] then _eventListeners[ev][self] = nil end
    end
    self._events = {}
    self._unitEvents = nil
end
function RegionProto:IsEventRegistered(ev) return self._events[ev] == true end

-- Texture / FontString / StatusBar / Button / EditBox / SMF / Animation methods
local function assertDrawSublevel(apiName, sublevel)
    if sublevel == nil then return 0 end
    if type(sublevel) ~= "number" or sublevel < -8 or sublevel > 7 then
        error(apiName .. "(): Sublevel must be between -8 and 7", 3)
    end
    return sublevel
end
function RegionProto:CreateTexture(name, layer, _, sublevel)
    local sub = assertDrawSublevel("Frame:CreateTexture", sublevel)
    local t = newRegion("Texture", name, self)
    t._drawLayer = layer or "ARTWORK"
    t._drawSublevel = sub
    return t
end
function RegionProto:CreateMaskTexture(name) return newRegion("MaskTexture", name, self) end
function RegionProto:CreateFontString(name, layer, _, sublevel)
    local sub = assertDrawSublevel("Frame:CreateFontString", sublevel)
    local fs = newRegion("FontString", name, self)
    fs._drawLayer = layer or "OVERLAY"
    fs._drawSublevel = sub
    return fs
end
function RegionProto:CreateLine(name) return newRegion("Line", name, self) end
function RegionProto:CreateAnimationGroup()
    local ag = newRegion("AnimationGroup", nil, self)
    ag._playing = false
    ag._elapsed = 0
    ag._looping = "NONE"
    ag._anims = {}
    ag._toFinalAlpha = false
    local function calcTotalDuration(group)
        local byOrder = {}
        for _, anim in ipairs(group._anims) do
            local ord = anim._order or 1
            local span = (anim._startDelay or 0) + (anim._duration or 0) + (anim._endDelay or 0)
            if not byOrder[ord] or span > byOrder[ord] then
                byOrder[ord] = span
            end
        end
        local total = 0
        for _, span in pairs(byOrder) do
            total = total + span
        end
        return total
    end
    function ag:CreateAnimation(kind)
        local a = newRegion("Animation", nil, self)
        a._kind = kind
        a._order = 1
        a._duration = 0
        a._startDelay = 0
        a._endDelay = 0
        function a:SetFromAlpha(v) self._fromAlpha = v end
        function a:SetToAlpha(v) self._toAlpha = v end
        function a:SetDuration(d) self._duration = d or 0 end
        function a:GetDuration() return self._duration or 0 end
        function a:SetSmoothing(s) self._smoothing = s end
        function a:SetOrder(o) self._order = o or 1 end
        function a:SetOffset(x, y) self._dx, self._dy = x or 0, y or 0 end
        function a:SetScale(x, y) self._sx, self._sy = x, y end
        function a:SetScaleFrom(x, y) self._sfX, self._sfY = x, y end
        function a:SetScaleTo(x, y) self._stX, self._stY = x, y end
        function a:SetDegrees(d) self._deg = d end
        function a:SetOrigin() end
        function a:SetStartDelay(d) self._startDelay = d or 0 end
        function a:SetEndDelay(d) self._endDelay = d or 0 end
        function a:GetSmoothProgress()
            local tot = calcTotalDuration(ag)
            if tot <= 0 then return 1 end
            return math.min(1, math.max(0, (ag._elapsed or 0) / tot))
        end
        ag._anims[#ag._anims + 1] = a
        return a
    end
    function ag:Play()
        self._playing = true
        self._elapsed = 0
        self._totalDur = calcTotalDuration(self)
        _activeAnimGroups[self] = true
        if self._scripts.OnPlay then self._scripts.OnPlay(self) end
    end
    function ag:Stop()
        local was = self._playing
        self._playing = false
        self._elapsed = 0
        _activeAnimGroups[self] = nil
        if was and self._scripts.OnStop then self._scripts.OnStop(self) end
    end
    function ag:Restart()
        self:Stop()
        self:Play()
    end
    function ag:Pause()
        self._playing = false
        _activeAnimGroups[self] = nil
    end
    function ag:IsPlaying() return self._playing end
    function ag:SetLooping(mode) self._looping = mode or "NONE" end
    function ag:GetLooping() return self._looping or "NONE" end
    function ag:SetToFinalAlpha(v) self._toFinalAlpha = v == true end
    function ag:SetAnimationSpeedMultiplier(m) self._speedMul = m or 1 end
    function ag:GetProgress()
        local tot = self._totalDur or calcTotalDuration(self)
        if tot <= 0 then return 0.5 end
        return math.min(1, math.max(0, (self._elapsed or 0) / tot))
    end
    return ag
end
function RegionProto:AddAuraShownAnimation(ag)
    self._auraShownAnims = self._auraShownAnims or {}
    self._auraShownAnims[ag] = true
end
function RegionProto:RemoveAuraShownAnimation(ag)
    if self._auraShownAnims then self._auraShownAnims[ag] = nil end
end
function RegionProto:SetButtonState(state, locked)
    self._buttonState = state or "NORMAL"
    self._buttonStateLocked = locked == true
end
function RegionProto:GetButtonState()
    return self._buttonState or "NORMAL"
end
function RegionProto:SetTexture(t) self._texture = t; return true end
function RegionProto:GetTexture()
    if self._texture ~= nil then return self._texture end
    if self._colorTex ~= nil then return "Color-mock" end
    return nil
end
function RegionProto:SetAtlas(a) self._atlas = a; return true end
function RegionProto:GetAtlas() return self._atlas end
function RegionProto:SetColorTexture(r, g, b, a) self._colorTex = { r, g, b, a }; self._colorTexture = true end
function RegionProto:SetVertexColor(r, g, b, a) self._vertexColor = { r, g, b, a or 1 } end
function RegionProto:GetVertexColor()
    local c = self._vertexColor
    if c then return c[1], c[2], c[3], c[4] end
    return 1, 1, 1, 1
end
function RegionProto:SetDesaturated() end
function RegionProto:SetBlendMode(m) self._blendMode = m end
function RegionProto:GetBlendMode() return self._blendMode or "BLEND" end
function RegionProto:SetTexCoord(l, r, t, b, ...)
    self._texCoord = { l or 0, r or 1, t or 0, b or 1 }
end
function RegionProto:GetTexCoord()
    local c = self._texCoord
    if c then return c[1], c[2], c[3], c[4] end
    return 0, 1, 0, 1
end
function RegionProto:SetRotation() end
function RegionProto:SetHorizTile(v) self._horizTile = (v == true) end
function RegionProto:SetVertTile(v) self._vertTile = (v == true) end
function RegionProto:GetHorizTile() return self._horizTile == true end
function RegionProto:GetVertTile() return self._vertTile == true end
function RegionProto:SetDrawLayer(layer, sub)
    self._drawLayer = layer or "ARTWORK"
    self._drawSublevel = assertDrawSublevel("Region:SetDrawLayer", sub)
end
function RegionProto:GetDrawLayer() return self._drawLayer or "ARTWORK", self._drawSublevel or 0 end
function RegionProto:SetGradient() end
function RegionProto:SetSnapToPixelGrid() end
function RegionProto:SetTexelSnappingBias() end
function RegionProto:SetBlockingLoadsRequested() end
function RegionProto:SetTextureSliceMargins() end
function RegionProto:SetTextureSliceMode() end
function RegionProto:AddMaskTexture(m)
    if not m then return end
    self._masks = self._masks or {}
    for i = 1, #self._masks do
        if self._masks[i] == m then return end
    end
    self._masks[#self._masks + 1] = m
end
function RegionProto:RemoveMaskTexture(m)
    if not (m and self._masks) then return end
    for i = #self._masks, 1, -1 do
        if self._masks[i] == m then
            table.remove(self._masks, i)
        end
    end
end
function RegionProto:GetNumMaskTextures()
    return self._masks and #self._masks or 0
end
function RegionProto:GetMaskTexture(i)
    return self._masks and self._masks[i or 1] or nil
end
function RegionProto:IsObjectLoaded()
    return self._notLoaded ~= true
end
function RegionProto:SetFont(p, sz, fl) self._font = { p, sz, fl }; return true end
function RegionProto:GetFont() return self._font[1], self._font[2], self._font[3] end
function RegionProto:SetFontObject() end
function RegionProto:GetFontObject() return nil end
function RegionProto:SetText(t)
    if _secretSentinels[t] then
        self._text = t
    else
        self._text = t ~= nil and tostring(t) or ""
    end
end
function RegionProto:GetText() return self._text or "" end
function RegionProto:SetFormattedText(fmt, ...) self._text = string.format(fmt, ...) end
function RegionProto:SetTextColor(r, g, b, a)
    self._textColor = { r or 1, g or 1, b or 1, a or 1 }
end
function RegionProto:GetTextColor()
    local c = self._textColor
    if c then return c[1], c[2], c[3], c[4] end
    return 1, 1, 1, 1
end
function RegionProto:SetShadowColor() end
function RegionProto:SetShadowOffset() end
function RegionProto:SetJustifyH() end
function RegionProto:SetJustifyV() end
function RegionProto:SetWordWrap() end
function RegionProto:SetNonSpaceWrap() end
function RegionProto:SetMaxLines() end
function RegionProto:SetSpacing() end
function RegionProto:GetStringWidth() return #(self._text or "") * 6 end
function RegionProto:GetStringHeight() return 14 end
function RegionProto:GetNumLines() return 1 end
function RegionProto:GetFontString()
    if not self._fs then self._fs = self:CreateFontString() end
    return self._fs
end
function RegionProto:SetFontString(fs) self._fs = fs end
function RegionProto:SetNormalTexture() end
function RegionProto:GetNormalTexture() return self._normTex or self:CreateTexture() end
function RegionProto:SetPushedTexture() end
function RegionProto:SetHighlightTexture() end
function RegionProto:SetDisabledTexture() end
function RegionProto:SetPushedTextOffset() end
function RegionProto:SetEnabled(v) self._enabled = v ~= false end
function RegionProto:Enable() self._enabled = true end
function RegionProto:Disable() self._enabled = false end
function RegionProto:IsEnabled() return self._enabled ~= false end
function RegionProto:SetChecked(v) self._checked = v == true end
function RegionProto:GetChecked() return self._checked == true end
function RegionProto:Click()
    if self._scripts.OnClick then self._scripts.OnClick(self, "LeftButton") end
end
function RegionProto:SetStatusBarTexture(t)
    if type(t) == "table" and t.GetObjectType then
        self._sbTex = t
    else
        self._sbTex = self:CreateTexture()
        self._sbTex:SetTexture(t)
    end
end
function RegionProto:GetStatusBarTexture()
    if not self._sbTex then self._sbTex = self:CreateTexture() end
    return self._sbTex
end
function RegionProto:SetStatusBarColor() end
function RegionProto:GetStatusBarColor() return 1, 1, 1, 1 end
function RegionProto:SetMinMaxValues(mn, mx)
    self._min, self._max = mn or 0, mx or 100
    self._minMaxCount = (self._minMaxCount or 0) + 1
end
function RegionProto:GetMinMaxValues() return self._min or 0, self._max or 100 end
function RegionProto:SetValue(...)
    local argc = select("#", ...)
    local v, interp = select(1, ...), select(2, ...)
    self._val = v or 0
    self._lastSetValueArgc = argc
    self._lastInterp = interp
    self._timerDuration = nil
end
function RegionProto:GetValue() return self._val or 0 end
function RegionProto:SetTimerDuration(durObj, interp, dir)
    self._timerDuration = durObj
    self._timerInterp = interp
    self._timerDir = dir
    self._timerSetCount = (self._timerSetCount or 0) + 1
    if type(durObj) == "table" and durObj.GetTotalDuration then
        local okT, tot = pcall(durObj.GetTotalDuration, durObj)
        local okR, rem = pcall(durObj.GetRemainingDuration, durObj)
        if okT and not _secretSentinels[tot] and type(tot) == "number" and tot > 0 then
            self._min, self._max = 0, tot
            if okR and not _secretSentinels[rem] and type(rem) == "number" then
                local isRem = (Enum and Enum.StatusBarTimerDirection and dir == Enum.StatusBarTimerDirection.RemainingTime)
                self._val = isRem and rem or math.max(0, tot - rem)
            end
        end
    end
end
function RegionProto:SetToTargetValue() end
function RegionProto:SetValueStep() end
function RegionProto:SetObeyStepOnDrag() end
function RegionProto:ClearLines() end
function RegionProto:GetFading() return false end
function RegionProto:SetOrientation(o) self._orientation = o or "HORIZONTAL" end
function RegionProto:GetOrientation() return self._orientation or "HORIZONTAL" end
function RegionProto:SetReverseFill(v) self._reverseFill = v == true end
function RegionProto:GetReverseFill() return self._reverseFill == true end
function RegionProto:SetCooldown() end
function RegionProto:Clear() self._messages = {} end
function RegionProto:SetAutoFocus() end
function RegionProto:SetMultiLine() end
function RegionProto:SetNumeric() end
function RegionProto:SetMaxLetters() end
function RegionProto:HasFocus() return false end
function RegionProto:ClearFocus() end
function RegionProto:SetFocus() end
function RegionProto:HighlightText() end
function RegionProto:Insert(t) self._text = (self._text or "") .. tostring(t) end
function RegionProto:SetScrollChild(ch) self._scrollChild = ch end
function RegionProto:GetScrollChild() return self._scrollChild end
function RegionProto:SetVerticalScroll() end
function RegionProto:GetVerticalScroll() return 0 end
function RegionProto:GetVerticalScrollRange() return 0 end
function RegionProto:SetFading() end
function RegionProto:SetTimeVisible() end
function RegionProto:SetMaxLines() end
function RegionProto:ScrollToBottom() end
function RegionProto:AtBottom() return true end
function RegionProto:GetScrollOffset() return 0 end
function RegionProto:SetScrollOffset() end
function RegionProto:AddMessage(msg)
    self._messages[#self._messages + 1] = tostring(msg or "")
end
function RegionProto:GetNumMessages() return #self._messages end
function RegionProto:GetMessageInfo(i) return self._messages[i] end
function RegionProto:RemoveMessagesByPredicate(pred)
    local kept = {}
    for _, m in ipairs(self._messages) do
        if not pred(m) then kept[#kept + 1] = m end
    end
    self._messages = kept
end
function RegionProto:SetOwner() end
function RegionProto:AddLine() end
function RegionProto:AddDoubleLine() end
function RegionProto:SetHyperlink() end
function RegionProto:SetSpellByID() end
function RegionProto:SetItemByID() end
function RegionProto:SetUnit() end
function RegionProto:NumLines() return 0 end
function RegionProto:SetStartPoint() end
function RegionProto:SetEndPoint() end
function RegionProto:SetThickness() end

function CreateFrame(frameType, name, parent, template)
    local f = newRegion(frameType or "Frame", name, parent or UIParent)
    f._template = template
    if type(template) == "string" and template:find("Secure") then
        f._protected = true
    end
    if frameType == "AuraContainer" then
        f._auraUnit = nil
        f._auraSlots = {}
        function f:SetUnit(u) self._auraUnit = u end
        function f:AddAuraSlot(skey, filter, spec)
            local btn = CreateFrame("Frame", nil, self)
            btn._auraAnims = {}
            btn._auraLocked = false
            function btn:ClearAuraShownAnimations()
                if self._auraLocked then error("bad self: aura button locked during restrictions") end
                self._auraAnims = {}
            end
            function btn:AddAuraShownAnimation(g)
                if self._auraLocked then error("bad self: aura button locked during restrictions") end
                self._auraAnims[#self._auraAnims + 1] = g
            end
            function btn:SetApplicationBar(bar, opts)
                self._appBar = bar
                self._appOpts = opts
            end
            function btn:SetIcon(tex) self._auraIcon = tex end
            function btn:SetDurationBar(bar, opts)
                self._auraDurationBar = bar
                self._auraDurationBarOpts = opts
            end
            function btn:SetDurationText(fs, opts)
                self._auraDurationText = fs
                self._auraDurationTextOpts = opts
            end
            function btn:SetApplicationCount(fs, opts)
                self._auraAppCount = fs
                self._auraAppCountOpts = opts
            end
            local origSetScript = btn.SetScript
            local origHookScript = btn.HookScript
            function btn:SetScript(ev, fn)
                if ev == "OnShow" or ev == "OnSizeChanged" or ev == "OnUpdate" then
                    error("Cannot attach " .. tostring(ev) .. " script to AuraContainer engine button")
                end
                return origSetScript(self, ev, fn)
            end
            function btn:HookScript(ev, fn)
                if ev == "OnShow" or ev == "OnSizeChanged" or ev == "OnUpdate" then
                    error("Cannot hook " .. tostring(ev) .. " script on AuraContainer engine button")
                end
                return origHookScript(self, ev, fn)
            end
            self._auraSlots[skey] = { filter = filter, spec = spec, button = btn, enabled = true }
            if spec and type(spec.initializeFrame) == "function" then
                spec.initializeFrame(btn)
            end
            if _inCombat or _aurasSecret then
                btn._auraLocked = true
            end
            return true
        end
        function f:SetAuraSlotEnabled(skey, on)
            local s = self._auraSlots[skey]
            if s then s.enabled = (on == true) end
        end
    end
    _allFrames[#_allFrames + 1] = f
    return f
end

-- Core global frames
UIParent = newRegion("Frame", "UIParent", nil)
UIParent:SetSize(1920, 1080)
WorldFrame = newRegion("Frame", "WorldFrame", nil)
WorldMapFrame = CreateFrame("Frame", "WorldMapFrame", UIParent)
WorldMapFrame.ScrollContainer = CreateFrame("Frame", nil, WorldMapFrame)
WorldMapFrame.ScrollContainer.Child = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
function WorldMapFrame:GetMapID() return 1411 end
function WorldMapFrame:IsMaximized() return false end
function WorldMapFrame:OnMapChanged() end
GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)
ItemRefTooltip = CreateFrame("GameTooltip", "ItemRefTooltip", UIParent)
ShoppingTooltip1 = CreateFrame("GameTooltip", "ShoppingTooltip1", UIParent)
ShoppingTooltip2 = CreateFrame("GameTooltip", "ShoppingTooltip2", UIParent)
GameMenuFrame = CreateFrame("Frame", "GameMenuFrame", UIParent); GameMenuFrame:Hide()
TaxiFrame = CreateFrame("Frame", "TaxiFrame", UIParent); TaxiFrame:Hide()
TradeFrame = CreateFrame("Frame", "TradeFrame", UIParent); TradeFrame:Hide()
SettingsPanel = CreateFrame("Frame", "SettingsPanel", UIParent); SettingsPanel:Hide()
QuestFrame = CreateFrame("Frame", "QuestFrame", UIParent); QuestFrame:Hide()
CharacterFrame = CreateFrame("Frame", "CharacterFrame", UIParent); CharacterFrame:Hide()
PlayerFrame = CreateFrame("Frame", "PlayerFrame", UIParent)
TargetFrame = CreateFrame("Frame", "TargetFrame", UIParent)
PetFrame = CreateFrame("Frame", "PetFrame", UIParent)
Minimap = CreateFrame("Frame", "Minimap", UIParent)
MinimapCluster = CreateFrame("Frame", "MinimapCluster", UIParent)
BuffFrame = CreateFrame("Frame", "BuffFrame", UIParent)
DebuffFrame = CreateFrame("Frame", "DebuffFrame", UIParent)
MainMenuBar = CreateFrame("Frame", "MainMenuBar", UIParent)
ChatFrame1 = CreateFrame("ScrollingMessageFrame", "ChatFrame1", UIParent)
ChatFrame1:SetID(1)
UIErrorsFrame = CreateFrame("Frame", "UIErrorsFrame", UIParent)
ChatFrame1EditBox = CreateFrame("EditBox", "ChatFrame1EditBox", UIParent); ChatFrame1EditBox:Hide()
ChatFrame1Tab = CreateFrame("Button", "ChatFrame1Tab", UIParent)
ChatFrame1Tab:SetScript("OnClick", function() FCFDock_SelectWindow(GENERAL_CHAT_DOCK, ChatFrame1) end)
ChatFrame2 = CreateFrame("ScrollingMessageFrame", "ChatFrame2", UIParent)
ChatFrame2:SetID(2)
ChatFrame2.FontStringContainer = CreateFrame("Frame", nil, ChatFrame2)
ChatFrame2.ScrollBar = CreateFrame("Frame", nil, ChatFrame2)
ChatFrame2Tab = CreateFrame("Button", "ChatFrame2Tab", UIParent)
ChatFrame2Tab:SetScript("OnClick", function() FCFDock_SelectWindow(GENERAL_CHAT_DOCK, ChatFrame2) end)
CombatLogQuickButtonFrame_Custom = CreateFrame("Frame", "CombatLogQuickButtonFrame_Custom", ChatFrame2)
GENERAL_CHAT_DOCK = { selected = ChatFrame1, DOCKED_CHAT_FRAMES = { ChatFrame1, ChatFrame2 } }
function FCFDock_GetSelectedWindow(dock) return dock and dock.selected or ChatFrame1 end
function FCFDock_SelectWindow(dock, cf) if dock then dock.selected = cf end end
function FCF_GetCurrentChatFrame() return GENERAL_CHAT_DOCK.selected end
NUM_CHAT_WINDOWS = 10
CHAT_FRAMES = { "ChatFrame1", "ChatFrame2" }
UISpecialFrames = {}
StaticPopupDialogs = {}
function StaticPopup_Show(which) return which end
function StaticPopup_Hide(which) return which end
BackdropTemplateMixin = {}
STANDARD_TEXT_FONT = "Fonts\\ARKai_T.ttf"
DAMAGE_TEXT_FONT = "Fonts\\ARKai_C.ttf"
CombatTextFont = CreateFrame("Frame", "CombatTextFont", UIParent)
HelpTip = { Show = function() end }
function MainMenuMicroButton_ShowAlert() end
function SharedTooltip_SetBackdropStyle() end
function GameTooltip_SetDefaultAnchor() end
function SetRaidTargetIconTexture() end
function GroupLootFrame_OpenNewFrame() end
function GroupLootContainer_AddFrame() end
function GroupLootContainer_Update() end
function ConfirmLootRoll() end
function RollOnLoot() end
local _activeRolls = {}
function GetActiveLootRollIDs()
    local out = {}
    for id in pairs(_activeRolls) do out[#out + 1] = id end
    return out
end
function GetLootRollItemInfo(id)
    local r = _activeRolls[id]
    if not r then return nil end
    if _secretAPIs.GetLootRollItemInfo then
        return r.tex or 135489, newSecretSentinel("rollName"), 1, r.quality or 4,
            newSecretSentinel("rollBoP"), newSecretSentinel("rollNeed"),
            newSecretSentinel("rollGreed"), newSecretSentinel("rollDisenchant")
    end
    return r.tex or 135489, r.name or "测试装备", r.count or 1, r.quality or 4,
        r.bop == true, r.canNeed ~= false, r.canGreed ~= false, r.canDisenchant == true
end
function GetLootRollItemLink(id)
    local r = _activeRolls[id]
    return r and r.link or ("|cffa335ee|Hitem:19019::::::::60:::::::|h[" .. tostring(r and r.name or "测试装备") .. "]|h|r")
end
function GetLootRollTimeLeft(id)
    if _secretAPIs.GetLootRollTimeLeft then
        return newSecretSentinel("rollTimeLeft")
    end
    local r = _activeRolls[id]
    if not r then return 0 end
    local left = (r.endAt or (_now + 60)) - _now
    return left > 0 and math.floor(left * 1000) or 0
end
function EnumerateFrames(prev)
    if prev == nil then return _allFrames[1] end
    for i = 1, #_allFrames do
        if _allFrames[i] == prev then return _allFrames[i + 1] end
    end
    return nil
end
function GetMouseFoci() return _mouseFoci end
function GetMouseFocus() return _mouseFoci[1] end
C_Secrets = {
    ShouldAurasBeSecret = function() return _aurasSecret == true end,
    ShouldSpellAuraBeSecret = function() return _aurasSecret == true end,
}
function ChatEdit_InsertLink() return true end
function SetItemRef() end
function UseAction() end
function ReloadUI() end
ChatFrameUtil = { InsertLink = function() return true end, GetActiveWindow = function() return nil end, ActivateChat = function() end }

-- Globals & Slash commands
SlashCmdList = {}
hash_SlashCmdList = {}
local _origPrint = print
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
    _prints[#_prints + 1] = table.concat(parts, "\t")
end

-- 与实机一致：后置钩子不改变原函数的返回值个数（否则被钩的 CreateFrame 会多返回 nil，
-- 经 lupa unpack_returned_tuples 变成元组）
local function packRets(...)
    return select("#", ...), { ... }
end
function hooksecurefunc(a, b, c)
    if type(a) == "string" then
        local fnName, hookFn = a, b
        local orig = _G[fnName]
        _G[fnName] = function(...)
            local n, rets = 0, nil
            if type(orig) == "function" then n, rets = packRets(orig(...)) end
            hookFn(...)
            if rets then return unpack(rets, 1, n) end
        end
    elseif type(a) == "table" and type(b) == "string" and type(c) == "function" then
        local tbl, fnName, hookFn = a, b, c
        local orig = tbl[fnName]
        tbl[fnName] = function(...)
            local n, rets = 0, nil
            if type(orig) == "function" then n, rets = packRets(orig(...)) end
            hookFn(...)
            if rets then return unpack(rets, 1, n) end
        end
    end
end

-- Core WoW APIs
function GetTime() return _now end
function GetLocale() return _locale end
function InCombatLockdown() return _inCombat end
function issecretvalue(v)
    if v ~= nil and _secretSentinels[v] then
        _secretChecked[v] = (_secretChecked[v] or 0) + 1
        return true
    end
    return false
end
function issecrettable(v)
    if type(v) == "table" and _secretSentinels[v] then
        _secretChecked[v] = (_secretChecked[v] or 0) + 1
        return true
    end
    return false
end
function IsShiftKeyDown() return false end
function IsControlKeyDown() return false end
function IsAltKeyDown() return false end
function GetRealmName() return "TestRealm" end
function UnitName(u)
    if _zeroReturnAPIs.UnitName then return end
    if _secretAPIs.UnitName then return newSecretSentinel("UnitName:" .. tostring(u)) end
    local mu = _mockUnits[u]
    if mu ~= nil then return mu.name end
    return u == "player" and "TestPlayer" or nil
end
function UnitFullName(u)
    local mu = _mockUnits[u]
    if mu ~= nil then return mu.name, mu.realm or "TestRealm" end
    return u == "player" and "TestPlayer" or nil, "TestRealm"
end
function UnitClass(u)
    local mu = _mockUnits[u]
    if mu and mu.classToken then return mu.className or mu.classToken, mu.classToken, mu.classID or 3 end
    return "猎人", "HUNTER", 3
end
function UnitGUID(u)
    if _secretAPIs.UnitGUID then return newSecretSentinel("UnitGUID:" .. tostring(u)) end
    local mu = _mockUnits[u]
    if mu ~= nil then return mu.guid end
    return u == "player" and "Player-95-00000001" or nil
end
function UnitLevel(u)
    if _secretAPIs.UnitLevel then return newSecretSentinel("UnitLevel:" .. tostring(u)) end
    local mu = _mockUnits[u]
    if mu and mu.level ~= nil then return mu.level end
    return 60
end
function UnitExists(u)
    if _secretAPIs.UnitExists then return newSecretSentinel("UnitExists:" .. tostring(u)) end
    local mu = _mockUnits[u]
    if mu ~= nil then return mu.exists ~= false end
    return u == "player"
end
function UnitIsDeadOrGhost(u)
    if _secretAPIs.UnitIsDeadOrGhost then return newSecretSentinel("UnitIsDeadOrGhost:" .. tostring(u)) end
    local mu = _mockUnits[u]
    if mu ~= nil then return mu.dead == true end
    return false
end
function UnitAffectingCombat(u)
    if _secretAPIs.UnitAffectingCombat then return newSecretSentinel("UnitAffectingCombat") end
    local mu = _mockUnits[u]
    if mu and mu.inCombat ~= nil then return mu.inCombat == true end
    return _inCombat
end
function UnitHealth(u)
    if _secretAPIs.UnitHealth then return newSecretSentinel("UnitHealth") end
    local mu = _mockUnits[u]
    if mu and mu.hp ~= nil then return mu.hp end
    return 5000
end
function UnitHealthMax(u)
    if _secretAPIs.UnitHealthMax then return newSecretSentinel("UnitHealthMax") end
    local mu = _mockUnits[u]
    if mu and mu.hpMax ~= nil then return mu.hpMax end
    return 5000
end
function UnitPower(u)
    if _secretAPIs.UnitPower then return newSecretSentinel("UnitPower") end
    local mu = _mockUnits[u]
    if mu and mu.power ~= nil then return mu.power end
    return 3000
end
function UnitPowerMax(u)
    if _secretAPIs.UnitPowerMax then return newSecretSentinel("UnitPowerMax") end
    local mu = _mockUnits[u]
    if mu and mu.powerMax ~= nil then return mu.powerMax end
    return 3000
end
function UnitPowerType(u)
    if _secretAPIs.UnitPowerType then return newSecretSentinel("UnitPowerType"), newSecretSentinel("UnitPowerToken") end
    local mu = _mockUnits[u]
    if mu and mu.powerType ~= nil then return mu.powerType, mu.powerToken or "MANA" end
    return 0, "MANA"
end
function UnitXP() return 1000 end
function UnitXPMax() return 10000 end
function GetXPExhaustion() return 500 end
function UnitFactionGroup() return "Horde", "部落" end
function UnitReaction(u)
    local mu = _mockUnits[u]
    if mu and mu.reaction ~= nil then return mu.reaction end
    return 5
end
function UnitIsPlayer(u)
    local mu = _mockUnits[u]
    if mu and mu.isPlayer ~= nil then return mu.isPlayer == true end
    return u == "player"
end
function UnitClassification(u)
    if _secretAPIs.UnitClassification then return newSecretSentinel("UnitClassification") end
    local mu = _mockUnits[u]
    if mu and mu.classification ~= nil then return mu.classification end
    return "normal"
end
function UnitCanAttack(a, b)
    if _secretAPIs.UnitCanAttack then return newSecretSentinel("UnitCanAttack") end
    local mu = _mockUnits[b]
    if mu and mu.canAttack ~= nil then return mu.canAttack == true end
    if b == "player" or b == "pet" then return false end
    return a == "player"
end
function UnitIsEnemy(a, b)
    local mu = _mockUnits[b]
    if mu and mu.isEnemy ~= nil then return mu.isEnemy == true end
    return false
end
function UnitIsFriend(a, b)
    local mu = _mockUnits[b]
    if mu and mu.isFriend ~= nil then return mu.isFriend == true end
    return true
end
function UnitIsUnit(a, b)
    if a == b then return true end
    local ma, mb = _mockUnits[a], _mockUnits[b]
    if ma and mb and ma.guid and mb.guid then return ma.guid == mb.guid end
    if a == "player" and mb and mb.sameAsPlayer then return true end
    if b == "player" and ma and ma.sameAsPlayer then return true end
    return false
end
function UnitCastingInfo()
    if _zeroReturnAPIs.UnitCastingInfo then return end
    if _secretAPIs.UnitCastingInfo then
        return "稳固射击", "稳固射击", 132213, newSecretSentinel("castStart"), newSecretSentinel("castEnd"), false, newSecretSentinel("castGUID"), false, newSecretSentinel("castSpellID")
    end
    return
end
function UnitChannelInfo()
    if _zeroReturnAPIs.UnitChannelInfo then return end
    if _secretAPIs.UnitChannelInfo then
        return "乱射", "乱射", 132222, newSecretSentinel("chanStart"), newSecretSentinel("chanEnd"), false, false, newSecretSentinel("chanSpellID")
    end
    return
end

-- 12.x DurationObject & C_DurationUtil（行为参照 EUI SwingTimer / LootRolls / CastBar，待实机录像进一步校准）
local function newDurationObj(startSec, durSec, isSecret)
    local d = {
        _start = startSec or 0,
        _dur = durSec or 0,
        _secret = isSecret == true,
    }
    function d:SetTimeFromStart(startTime, duration)
        self._start = startTime or _now
        self._dur = duration or 0
        self._secret = _secretSentinels[startTime] == true or _secretSentinels[duration] == true
    end
    function d:SetTimeSpan(startTime, endTime)
        self._start = startTime or _now
        if _secretSentinels[startTime] or _secretSentinels[endTime] then
            self._dur = newSecretSentinel("durSpan")
            self._end = endTime
            self._secret = true
        else
            self._end = endTime or self._start
            self._dur = math.max(0, self._end - self._start)
            self._secret = false
        end
    end
    function d:GetStartTime()
        if self._secret then return newSecretSentinel("durStart") end
        return self._start
    end
    function d:GetEndTime()
        if self._secret then return newSecretSentinel("durEnd") end
        return self._end or (self._start + self._dur)
    end
    function d:GetTotalDuration()
        if self._secret then return newSecretSentinel("durTotal") end
        return self._dur
    end
    function d:GetElapsedDuration()
        if self._secret then return newSecretSentinel("durElapsed") end
        return math.max(0, math.min(self._dur, _now - self._start))
    end
    function d:GetRemainingDuration()
        if self._secret then return newSecretSentinel("durRemain") end
        local e = self._end or (self._start + self._dur)
        return math.max(0, e - _now)
    end
    function d:IsZero()
        if self._secret then return newSecretSentinel("durIsZero") end
        return (self._dur or 0) <= 0
    end
    function d:EvaluateRemainingPercent(curve)
        if self._secret then return newSecretSentinel("durRemPct") end
        local pct = (self._dur > 0) and (self:GetRemainingDuration() / self._dur) or 0
        if curve and curve.Evaluate then return curve:Evaluate(pct) end
        return pct
    end
    function d:EvaluateElapsedPercent(curve)
        if self._secret then return newSecretSentinel("durElPct") end
        local pct = (self._dur > 0) and (self:GetElapsedDuration() / self._dur) or 0
        if curve and curve.Evaluate then return curve:Evaluate(pct) end
        return pct
    end
    return d
end

C_DurationUtil = {
    CreateDuration = function()
        return newDurationObj(_now, 0, false)
    end,
}

function UnitCastingDuration(unit)
    if _zeroReturnAPIs.UnitCastingDuration then return end
    if _secretAPIs.UnitCastingDuration then
        return newDurationObj(_now, 2.0, true)
    end
    local name, _, _, st, en = UnitCastingInfo(unit)
    if type(name) == "nil" then return nil end
    if _secretSentinels[st] or _secretSentinels[en] then
        return newDurationObj(_now, 2.0, true)
    end
    local s = (st or 0) / 1000
    local e = (en or 0) / 1000
    return newDurationObj(s, math.max(0.01, e - s), false)
end

function UnitChannelDuration(unit)
    if _zeroReturnAPIs.UnitChannelDuration then return end
    if _secretAPIs.UnitChannelDuration then
        return newDurationObj(_now, 3.0, true)
    end
    local name, _, _, st, en = UnitChannelInfo(unit)
    if type(name) == "nil" then return nil end
    if _secretSentinels[st] or _secretSentinels[en] then
        return newDurationObj(_now, 3.0, true)
    end
    local s = (st or 0) / 1000
    local e = (en or 0) / 1000
    return newDurationObj(s, math.max(0.01, e - s), false)
end

function UnitEmpoweredChannelDuration(unit)
    return UnitChannelDuration(unit)
end

-- 12.x 治疗预估与吸收计算器（参照 EUI AbsorbGlow / RaidFrames_Absorb，待实机录像进一步校准）
function UnitGetIncomingHeals(unit)
    if _secretAPIs.UnitGetIncomingHeals then return newSecretSentinel("incomingHeals") end
    local info = _mockHealPred[unit or "player"]
    return info and info.heals or 0
end

function UnitGetTotalAbsorbs(unit)
    if _secretAPIs.UnitGetTotalAbsorbs then return newSecretSentinel("totalAbsorbs") end
    local info = _mockHealPred[unit or "player"]
    return info and info.absorbs or 0
end

function UnitGetTotalHealAbsorbs(unit)
    if _secretAPIs.UnitGetTotalHealAbsorbs then return newSecretSentinel("healAbsorbs") end
    local info = _mockHealPred[unit or "player"]
    return info and info.healAbsorbs or 0
end

function CreateUnitHealPredictionCalculator()
    local calc = {
        _absorbClamp = 0,
        _healClamp = 0,
        _overflow = 1.0,
        _maxMode = 0,
        _heals = 0,
        _absorbs = 0,
        _overshield = false,
        _healAbsorbs = 0,
    }
    function calc:SetDamageAbsorbClampMode(m) self._absorbClamp = m end
    function calc:SetIncomingHealClampMode(m) self._healClamp = m end
    function calc:SetIncomingHealOverflowPercent(p) self._overflow = p or 1.0 end
    function calc:SetMaximumHealthMode(m) self._maxMode = m end
    function calc:GetIncomingHeals() return self._heals end
    function calc:GetDamageAbsorbs() return self._absorbs, self._overshield end
    function calc:GetHealAbsorbs() return self._healAbsorbs end
    return calc
end

function UnitGetDetailedHealPrediction(unit, _healer, calc)
    if type(calc) ~= "table" then return end
    if _secretAPIs.HealPrediction then
        calc._heals = newSecretSentinel("calcHeals")
        calc._absorbs = newSecretSentinel("calcAbsorbs")
        calc._overshield = newSecretSentinel("calcOvershield")
        calc._healAbsorbs = newSecretSentinel("calcHealAbsorbs")
        return
    end
    local hp = UnitHealth(unit)
    local mx = UnitHealthMax(unit)
    local rawHeals = UnitGetIncomingHeals(unit)
    local rawAbs = UnitGetTotalAbsorbs(unit)
    local rawHealAbs = UnitGetTotalHealAbsorbs(unit)
    if _secretSentinels[hp] or _secretSentinels[mx] or _secretSentinels[rawHeals] or _secretSentinels[rawAbs] then
        calc._heals = newSecretSentinel("calcHeals")
        calc._absorbs = newSecretSentinel("calcAbsorbs")
        calc._overshield = newSecretSentinel("calcOvershield")
        calc._healAbsorbs = newSecretSentinel("calcHealAbsorbs")
        return
    end
    local missing = math.max(0, (mx or 1) - (hp or 0))
    local maxHeal = missing + (mx or 1) * math.max(0, (calc._overflow or 1) - 1)
    calc._heals = math.min(rawHeals or 0, maxHeal)
    if calc._absorbClamp == 0 then
        calc._absorbs = math.min(rawAbs or 0, missing)
        calc._overshield = (rawAbs or 0) > missing
    else
        calc._absorbs = rawAbs or 0
        calc._overshield = (hp or 0) + (rawAbs or 0) > (mx or 1)
    end
    calc._healAbsorbs = rawHealAbs or 0
end

-- 12.x C_CurveUtil & UnitHealthPercent
C_CurveUtil = {
    CreateCurve = function()
        local cv = { _type = 0, _pts = {} }
        function cv:SetType(t) self._type = t or 0 end
        function cv:AddPoint(x, y)
            self._pts[#self._pts + 1] = { x = x, y = y }
            table.sort(self._pts, function(a, b) return a.x < b.x end)
        end
        function cv:Evaluate(x)
            if _secretSentinels[x] then return newSecretSentinel("curveEval") end
            if #self._pts == 0 then return x end
            if x <= self._pts[1].x then return self._pts[1].y end
            if x >= self._pts[#self._pts].x then return self._pts[#self._pts].y end
            for i = 1, #self._pts - 1 do
                local a, b = self._pts[i], self._pts[i + 1]
                if x >= a.x and x <= b.x then
                    if self._type == 1 or b.x == a.x then return a.y end
                    local t = (x - a.x) / (b.x - a.x)
                    return a.y + (b.y - a.y) * t
                end
            end
            return self._pts[#self._pts].y
        end
        return cv
    end,
    CreateColorCurve = function()
        local cv = { _type = 0, _pts = {}, _isColorCurve = true }
        function cv:SetType(t) self._type = t or 0 end
        function cv:AddPoint(x, col)
            self._pts[#self._pts + 1] = { x = x, col = col }
            table.sort(self._pts, function(a, b) return a.x < b.x end)
        end
        function cv:Evaluate(x)
            if _secretSentinels[x] then return CreateColor(0.86, 0.12, 0.16, 1) end
            if #self._pts == 0 then return CreateColor(1, 1, 1, 1) end
            if x <= self._pts[1].x then return self._pts[1].col end
            if x >= self._pts[#self._pts].x then return self._pts[#self._pts].col end
            for i = 1, #self._pts - 1 do
                local a, b = self._pts[i], self._pts[i + 1]
                if x >= a.x and x <= b.x then return a.col end
            end
            return self._pts[#self._pts].col
        end
        return cv
    end,
}

function UnitHealthPercent(unit, scaleTo100, curve)
    local hp = UnitHealth(unit)
    local mx = UnitHealthMax(unit)
    if _secretSentinels[hp] or _secretSentinels[mx] then
        return newSecretSentinel("healthPct")
    end
    local frac = (mx and mx > 0) and (hp / mx) or 0
    if curve and curve.Evaluate then return curve:Evaluate(frac) end
    return scaleTo100 and (frac * 100) or frac
end
function UnitPowerPercent(unit, powerType, scaleTo100, curve)
    local cur = UnitPower(unit, powerType)
    local mx = UnitPowerMax(unit, powerType)
    if _secretSentinels[cur] or _secretSentinels[mx] then
        return newSecretSentinel("powerPct")
    end
    local frac = (mx and mx > 0) and (cur / mx) or 0
    if curve and curve.Evaluate then return curve:Evaluate(frac) end
    return scaleTo100 and (frac * 100) or frac
end
function GetCursorPosition() return _cursorX, _cursorY end
function IsMouselooking() return _mouselooking == true end
function CreateVector2D(x, y)
    return { x = x or 0, y = y or 0, GetXY = function(self) return self.x, self.y end }
end
UiMapPoint = {
    CreateFromCoordinates = function(mapID, x, y)
        return { uiMapID = mapID, position = CreateVector2D(x, y) }
    end,
    CreateFromVector2D = function(mapID, vec)
        return { uiMapID = mapID, position = vec }
    end,
}
function GetRaidTargetIndex() return nil end
function IsInGroup() return false end
function IsInRaid() return false end
function IsInInstance() return _inInstance == true, _instanceType or "none" end
function GetInstanceInfo() return _instanceName or "Kalimdor", _instanceType or "none", 0, "", 0, 0, false, 1 end
function IsResting() return _resting == true end
function GetZoneText() return _zoneText or "杜隆塔尔" end
function GetSubZoneText() return _subZoneText or "森金村" end
function GetBuildInfo() return "1.15.8", "60000", "Nov 2026", 16001 end
function GetFramerate() return 120 end
function GetNetStats() return 0, 0, 20, 22 end
function UpdateAddOnMemoryUsage() end
function GetAddOnMemoryUsage() return 1024 end
function GetMoney() return 123456 end
function GetNumGroupMembers() return 0 end
function GetBindingAction() return "" end
function GetBindingKey() return nil end
function SetBinding() return true end
function SaveBindings() end
function GetCurrentBindingSet() return 1 end
function GetActionInfo() return nil end
function GetActionTexture() return nil end
function GetCursorInfo() return nil end
function ClearCursor() end
function PlaySoundFile() return true end
function PlaySound() return true end
function GetCVar(k) return _cvars[k] end
function SetCVar(k, v)
    if _inCombat then
        _combatCVarCalls[#_combatCVarCalls + 1] = { key = k, value = tostring(v) }
    end
    local old = _cvars[k]
    _cvars[k] = tostring(v)
    if _cvarEvents and old ~= _cvars[k] then
        M.FireEvent("CVAR_UPDATE", k, _cvars[k])
    end
    return true
end
function GetCVarBool(k) return _cvars[k] == "1" or _cvars[k] == "true" end
function IsAddOnLoaded(n) return _loadedAddons[n] == true, _loadedAddons[n] == true end
function LoadAddOn(n) return C_AddOns.LoadAddOn(n) end
function EnableAddOn(n) _addonEnabled[n] = 2 end
function DisableAddOn(n) _addonEnabled[n] = 0 end

RAID_CLASS_COLORS = {
    HUNTER = CreateColor(0.67, 0.83, 0.45, 1),
    WARLOCK = CreateColor(0.53, 0.53, 0.93, 1),
    WARRIOR = CreateColor(0.78, 0.61, 0.43, 1),
    MAGE = CreateColor(0.25, 0.78, 0.92, 1),
    PRIEST = CreateColor(1.0, 1.0, 1.0, 1),
    PALADIN = CreateColor(0.96, 0.55, 0.73, 1),
    ROGUE = CreateColor(1.0, 0.96, 0.41, 1),
    SHAMAN = CreateColor(0.0, 0.44, 0.87, 1),
    DRUID = CreateColor(1.0, 0.49, 0.04, 1),
}
C_ClassColor = { GetClassColor = function(tok) return RAID_CLASS_COLORS[tok] end }

C_CVar = {
    GetCVar = GetCVar,
    SetCVar = SetCVar,
    GetCVarBool = GetCVarBool,
    GetCVarDefault = function(k) return _cvars[k] or "0" end,
    GetCVarInfo = function(k) return _cvars[k], _cvars[k], false, false, false, false, false end,
}

C_Timer = {
    After = function(delay, fn)
        _timers[#_timers + 1] = { at = _now + (delay or 0), fn = fn }
    end,
    NewTimer = function(delay, fn)
        local t = { at = _now + (delay or 0), fn = fn, cancelled = false }
        function t:Cancel() self.cancelled = true end
        function t:IsCancelled() return self.cancelled end
        _timers[#_timers + 1] = t
        return t
    end,
    NewTicker = function(interval, fn, iters)
        local iv = interval or 1
        local tk = { interval = iv, fn = fn, cancelled = false, iters = iters, nextAt = _now + iv, runs = 0 }
        function tk:Cancel() self.cancelled = true end
        function tk:IsCancelled() return self.cancelled end
        _tickers[#_tickers + 1] = tk
        return tk
    end,
}

C_AddOns = {
    IsAddOnLoaded = function(n) return _loadedAddons[n] == true, _loadedAddons[n] == true end,
    DoesAddOnExist = function(n) return _loadedAddons[n] ~= nil or _addonEnabled[n] ~= nil end,
    GetAddOnEnableState = function(n) return _addonEnabled[n] or (_loadedAddons[n] and 2 or 0) end,
    EnableAddOn = function(n) _addonEnabled[n] = 2 end,
    DisableAddOn = function(n) _addonEnabled[n] = 0 end,
    SaveAddOns = function() end,
    GetAddOnMetadata = function(n, field)
        if field == "Version" then return "2.0.0" end
        return nil
    end,
    GetNumAddOns = function() return 0 end,
    LoadAddOn = function(n)
        if _loadedAddons[n] then return true end
        if _lodLoader then
            local ok, err = _lodLoader(n)
            if ok then
                _loadedAddons[n] = true
                return true
            end
            return false, err or "LOAD_FAILED"
        end
        return false, "MISSING"
    end,
}

local _mockNameplates = {}
C_NamePlate = {
    GetNamePlates = function() return _mockNameplates end,
    GetNamePlateForUnit = function(u) return _mockNameplates[u] end,
}
C_QuestLog = {
    GetNumQuestLogEntries = function() return 0 end,
    GetInfo = function() return nil end,
    IsComplete = function() return false end,
    GetTitleForQuestID = function() return nil end,
    GetLogIndexForQuestID = function() return nil end,
    GetQuestObjectives = function() return {} end,
    IsQuestTrivial = function() return false end,
}
local function EnsureNavFrame()
    if not _navFrame then
        _navFrame = CreateFrame("Frame", "SuperTrackedFrame", UIParent)
        _navFrame:SetSize(24, 24)
        _navFrame.GetCenter = function(self)
            if self._projX ~= nil and self._projY ~= nil then
                return self._projX, self._projY
            end
            return 960, 540
        end
    end
    return _navFrame
end

local function SyncNavProjection()
    local nf = EnsureNavFrame()
    local wp = _navAppliedWp
    if _navProjector and wp and wp.position then
        local ok, sx, sy, dist, valid, clamped = pcall(_navProjector, wp)
        if ok then
            nf._projValid = (valid ~= false)
            nf._projClamped = (clamped == true)
            nf._projDist = dist
            if sx ~= nil and sy ~= nil then
                nf._projX = sx
                nf._projY = sy
            end
            return
        end
    end
    nf._projValid = false
    nf._projClamped = false
    nf._projDist = nil
end

C_Map = {
    GetBestMapForUnit = function() return 1411 end,
    GetMapInfo = function(id) return { mapID = id, name = "杜隆塔尔", mapType = 3 } end,
    GetAreaInfo = function() return "杜隆塔尔" end,
    GetMapWorldSize = function() return 1000, 1000 end,
    GetPlayerMapPosition = function() return CreateVector2D(0.5, 0.5) end,
    CanSetUserWaypointOnMap = function() return true end,
    GetUserWaypoint = function() return _userWaypoint end,
    HasUserWaypoint = function() return _userWaypoint ~= nil end,
    SetUserWaypoint = function(pt)
        _userWaypoint = pt
        if _navLatencyFrames <= 0 then
            _navAppliedWp = pt
            _navPendingWp = nil
            _navPendingAge = 0
            SyncNavProjection()
        else
            _navPendingWp = pt
            _navPendingAge = 0
        end
        M.FireEvent("USER_WAYPOINT_UPDATED")
    end,
    ClearUserWaypoint = function()
        _userWaypoint = nil
        _navPendingWp = nil
        _navAppliedWp = nil
        _navPendingAge = 0
        SyncNavProjection()
        M.FireEvent("USER_WAYPOINT_UPDATED")
    end,
}
C_SuperTrack = {
    IsSuperTrackingAnything = function() return _superTrackWp or (_superTrackQuestID and _superTrackQuestID > 0) end,
    IsSuperTrackingUserWaypoint = function() return _superTrackWp == true end,
    SetSuperTrackedUserWaypoint = function(v)
        _superTrackWp = (v == true)
        if _superTrackWp then _superTrackQuestID = 0 end
    end,
    GetSuperTrackedQuestID = function() return _superTrackQuestID or 0 end,
    SetSuperTrackedQuestID = function(qid)
        _superTrackQuestID = qid or 0
        if _superTrackQuestID > 0 then _superTrackWp = false end
    end,
    GetHighestPrioritySuperTrackingType = function()
        if _superTrackWp then return Enum.SuperTrackingType.UserWaypoint end
        return nil
    end,
}
C_Navigation = {
    GetFrame = function()
        return EnsureNavFrame()
    end,
    HasValidScreenPosition = function()
        return _navFrame ~= nil and _navFrame._projValid == true
    end,
    WasClampedToScreen = function()
        return _navFrame ~= nil and _navFrame._projClamped == true
    end,
    GetDistance = function()
        return _navFrame and _navFrame._projDist or nil
    end,
}
C_Spell = {
    GetSpellInfo = function() return nil end,
    GetSpellName = function() return nil end,
    GetSpellTexture = function() return nil end,
    GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true } end,
}
C_Item = {
    GetItemInfo = function() return nil end,
    GetItemCount = function() return 0 end,
    IsUsableItem = function() return true end,
}
C_Container = {
    GetContainerNumSlots = function() return 0 end,
    GetContainerItemInfo = function() return nil end,
    GetContainerNumFreeSlots = function() return 16, 0 end,
}
C_ChatInfo = {
    InChatMessagingLockdown = function() return false end,
    SendChatMessage = function() end,
}
C_GossipInfo = {
    GetOptions = function() return {} end,
    GetAvailableQuests = function() return {} end,
    GetActiveQuests = function() return {} end,
}
Enum = {
    UITextureSliceMode = { Stretched = 0, Tiled = 1 },
    SuperTrackingType = { UserWaypoint = 2 },
    ItemQuality = { Poor = 0, Common = 1, Uncommon = 2, Rare = 3, Epic = 4 },
    StatusBarInterpolation = { Immediate = 0, ExponentialEaseOut = 1 },
    StatusBarTimerDirection = { ElapsedTime = 0, RemainingTime = 1 },
    UnitDamageAbsorbClampMode = { MissingHealth = 0, MaximumHealth = 1 },
    UnitIncomingHealClampMode = { MissingHealth = 0, MaximumHealth = 1 },
    UnitMaximumHealthMode = { Default = 0, WithAbsorbs = 1 },
    CurveType = { Linear = 0, Step = 1 },
    LuaCurveType = { Linear = 0, Step = 1 },
    PowerType = { Mana = 0, Rage = 1, Focus = 2, Energy = 3, ComboPoints = 4, RunicPower = 6 },
    TooltipDataType = { Item = 0, Spell = 1, Unit = 2 },
}

-- LibStub + LibSharedMedia-3.0 mock
local _lsmMedia = { font = {}, statusbar = {}, sound = {}, border = {}, background = {} }
local _lsm = {
    Register = function(_, mtype, key, path)
        _lsmMedia[mtype] = _lsmMedia[mtype] or {}
        _lsmMedia[mtype][key] = path
        return true
    end,
    Fetch = function(_, mtype, key)
        return _lsmMedia[mtype] and _lsmMedia[mtype][key] or nil
    end,
    HashTable = function(_, mtype) return _lsmMedia[mtype] or {} end,
    List = function(_, mtype)
        local o = {}
        for k in pairs(_lsmMedia[mtype] or {}) do o[#o + 1] = k end
        return o
    end,
}
function LibStub(name)
    if name == "LibSharedMedia-3.0" then return _lsm end
    return nil
end

-- 12.x 安全状态驱动器模拟：挂接 RegisterStateDriver 后该框体在战斗中受保护
function RegisterStateDriver(frame, state, values)
    if type(frame) ~= "table" then return end
    frame._protected = true
    frame._stateDrivers = frame._stateDrivers or {}
    frame._stateDrivers[state] = values
end
function UnregisterStateDriver(frame, state)
    if type(frame) ~= "table" or not frame._stateDrivers then return end
    frame._stateDrivers[state] = nil
end
function SecureHandlerWrapScript(frame, script, header, preBody, postBody)
    if type(frame) ~= "table" then return end
    if frame._protected then recordProtected("SecureHandlerWrapScript", frame) end
    frame._wrappedScripts = frame._wrappedScripts or {}
    frame._wrappedScripts[script] = { header = header, preBody = preBody, postBody = postBody }
end

-- DaylightUI v2.5.6 (API v1.22) 模拟层（供 kkowoUI 离线测试；真实测试同时按路径核验 D:\code\wow\DaylightUI）
do
    local _duiMotionOn = true
    local _duiUnlocked = false
    local _duiTestParts = {}
    local _duiTestActive = false
    local _duiPlugins = {}
    local _duiModules = {}
    local _duiMovers = {}
    local _duiCommands = {}
    local _duiEvents = {}
    local _duiPaints = {}
    local _duiDataTexts = {}
    local _duiTooltipLines = {}
    local _duiGlowStyles = {}
    local _duiThemes = {}
    local _duiThemeOrder = {}
    local _duiThemeKeys = {
        accent = true, accentColor = true, accentGradient = true, font = true, gameText = true,
        textOutline = true, textShadow = true, barTexture = true, barBack = true, windowBar = true, windowBack = true,
        shellStyle = true, windowMotion = true, buttonGlow = true, soundKinds = true,
        palette = true, softness = true, brightness = true,
        heavyBorder = true, gradientBorder = true, borderPx = true, cornerPx = true, borderAlpha = true,
        shadowPx = true, shadowAlpha = true, windowAlpha = true, windowTint = true, windowTintColor = true,
        borderColor = true, borderCustom = true, shadowColor = true, shadowCustom = true,
    }
    local _duiGeneralDefaults = {
        accent = "classGradient", windowTint = "daylight", windowAlpha = 0.85,
        borderColor = "shell", shadowColor = "black", borderPx = 8, cornerPx = 6,
        borderAlpha = 1, shadowPx = 4, shadowAlpha = 0.35, heavyBorder = true,
        gradientBorder = false, textOutline = "OUTLINE", textShadow = true,
        softness = 0.15, brightness = 0.95, palette = {},
    }
    local _duiProcAlerts = {}
    local _duiActiveProcs = {}
    local _duiCooldownPresets = {}
    local _duiSettings = {}
    local _duiModuleEnabled = {}
    local _duiSkins = {}
    local _duiOverrides = {}
    local _duiChatFormatters = {}
    local _duiAttachMap = setmetatable({}, { __mode = "k" })

    local VALID_PROC_DESIGNS = {
        wings = true, talons = true, pillars = true, shards = true, flames = true, bolt = true,
        comet = true, crown = true, sigil = true, sun = true, ring = true, wave = true,
    }
    local VALID_PROC_ANIMS = {
        strike = true, breathe = true, pulse = true, impact = true, flash = true, still = true,
    }
    local VALID_PRESET_CLASSES = {
        WARRIOR = true, PALADIN = true, HUNTER = true, ROGUE = true, PRIEST = true,
        SHAMAN = true, MAGE = true, WARLOCK = true, DRUID = true, ALL = true,
    }

    local function makeUnitFrame(unit, isPreview)
        local name = isPreview and ("DaylightUIUnitPreview_" .. unit) or ("DaylightUIUnit_" .. unit)
        local f = CreateFrame("Button", name, UIParent)
        f:SetSize(220, 42)
        local hp = CreateFrame("StatusBar", nil, f)
        hp:SetAllPoints(f)
        local hpBack = hp:CreateTexture(nil, "BACKGROUND")
        hpBack:SetAllPoints(hp)
        local hpFill = hp:CreateTexture(nil, "ARTWORK")
        hpFill:SetAllPoints(hp)
        hp:SetStatusBarTexture(hpFill)
        local pw = CreateFrame("StatusBar", nil, f)
        pw:SetSize(220, 8)
        local pwBack = pw:CreateTexture(nil, "BACKGROUND")
        pwBack:SetAllPoints(pw)
        local pwFill = pw:CreateTexture(nil, "ARTWORK")
        pwFill:SetAllPoints(pw)
        pw:SetStatusBarTexture(pwFill)
        local growLeft = (unit == "target")
        hp:SetReverseFill(growLeft)
        pw:SetReverseFill(growLeft)
        if unit == "player" or unit == "target" or unit == "focus" then
            local side = growLeft and "l" or "r"
            local hpSlant = hp:CreateMaskTexture()
            hpSlant:SetTexture("Interface\\AddOns\\DaylightUI\\Media\\mask-slant-" .. side .. ".png")
            hpBack:AddMaskTexture(hpSlant)
            hpFill:AddMaskTexture(hpSlant)
            local hpEdge = hp:CreateMaskTexture()
            hpEdge:SetTexture("Interface\\AddOns\\DaylightUI\\Media\\mask-angle-fill-" .. side .. ".png")
            hpFill:AddMaskTexture(hpEdge)
            local pwSlant = pw:CreateMaskTexture()
            pwSlant:SetTexture("Interface\\AddOns\\DaylightUI\\Media\\mask-slant-" .. side .. ".png")
            pwBack:AddMaskTexture(pwSlant)
            pwFill:AddMaskTexture(pwSlant)
            f._slantMask = hpSlant
            f._movingEdgeMask = hpEdge
            f._pwSlantMask = pwSlant
        end
        local portrait = CreateFrame("Frame", isPreview and nil or ("DaylightUIPortrait_" .. unit), f)
        portrait:SetSize(48, 48)
        f._parts = {
            health = hp, healthFill = hpFill, healthBack = hpBack,
            power = pw, powerFill = pwFill, powerBack = pwBack,
            portrait = portrait, style = "daylight",
        }
        return f
    end

    local function makeCastBar(unit)
        local cb = CreateFrame("Frame", "DaylightUICast_" .. unit, UIParent)
        cb:SetSize(220, 18)
        local bar = CreateFrame("StatusBar", nil, cb)
        bar:SetAllPoints(cb)
        local fill = bar:CreateTexture(nil, "ARTWORK")
        bar:SetStatusBarTexture(fill)
        cb._parts = { bar = bar, fill = fill }
        return cb
    end

    local _duiUnitFrames = {
        player = makeUnitFrame("player"),
        target = makeUnitFrame("target"),
        focus  = makeUnitFrame("focus"),
        pet    = makeUnitFrame("pet"),
    }
    local _duiCastBars = {
        player = makeCastBar("player"),
        target = makeCastBar("target"),
    }
    local _duiNamedFrames = {
        chat = CreateFrame("Frame", "DaylightUIChatHolder", UIParent),
        procs = CreateFrame("Frame", "DaylightUIProcsHolder", UIParent),
        infopanel = CreateFrame("Frame", "DaylightUIInfoPanel", UIParent),
        databar = CreateFrame("Frame", "DaylightUIDataBar", UIParent),
        questtracker = CreateFrame("Frame", "DaylightUIQuestTracker", UIParent),
        bags = CreateFrame("Frame", "DaylightUIBags", UIParent),
    }
    _duiNamedFrames.chat:SetSize(420, 220)
    _duiNamedFrames.chat:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 12, 12)
    _duiNamedFrames.procs:SetSize(360, 360)
    _duiNamedFrames.procs:SetPoint("CENTER", UIParent, "CENTER", 0, 0)

    local _duiL = setmetatable({}, { __index = function(_, k) return k end })
    local _duiFire = function(ev, ...)
        for _, entry in ipairs(_duiEvents[ev] or {}) do
            entry.fn(...)
        end
    end

    local API = {
        major = 1,
        minor = 22,
        Speed = { FAST = 0.12, NORMAL = 0.2, SLOW = 0.4 },
        Skin = function(frame, opts)
            if not frame then return end
            if frame._protected then recordProtected("API.Skin", frame) end
            frame._duiSkinned = opts or true
        end,
        Text = function(parent, size, justify)
            local fs = parent:CreateFontString(nil, "OVERLAY")
            local sz = ({ tiny = 10, small = 12, body = 13, head = 15, title = 18 })[size] or 13
            fs:SetFont("Fonts\\ARKai_T.ttf", sz, "")
            if justify then fs:SetJustifyH(justify) end
            return fs
        end,
        Bar = function(parent)
            local sb = CreateFrame("StatusBar", nil, parent)
            sb:SetMinMaxValues(0, 1)
            sb:SetValue(1)
            return sb
        end,
        Button = function(parent, text, height)
            local b = CreateFrame("Button", nil, parent)
            b:SetSize(80, height or 24)
            local fs = b:CreateFontString(nil, "OVERLAY")
            fs:SetPoint("CENTER")
            fs:SetText(text or "")
            b._text = fs
            return b
        end,
        Close = function(parent, onClick, size)
            local b = CreateFrame("Button", nil, parent)
            b:SetSize(size or 20, size or 20)
            if onClick then b:SetScript("OnClick", onClick) end
            return b
        end,
        Tab = function(parent, text)
            local b = CreateFrame("Button", nil, parent)
            b:SetSize(64, 22)
            local fs = b:CreateFontString(nil, "OVERLAY")
            fs:SetPoint("CENTER")
            fs:SetText(text or "")
            b._picked = false
            b.Pick = function(on) b._picked = on == true end
            b.SetOff = function(on) b._off = on == true end
            b.FitWidth = function() end
            return b
        end,
        Input = function(parent, opts)
            local eb = CreateFrame("EditBox", nil, parent)
            eb:SetSize(160, 22)
            return eb
        end,
        Accent = function() return 0.86, 0.65, 0.50 end,
        Colors = function()
            return {
                TITLE = { 0.96, 0.96, 0.98 }, VALUE = { 1, 1, 1 }, TEXT = { 0.86, 0.88, 0.92 },
                LABEL = { 0.78, 0.70, 0.58 }, OFF = { 0.5, 0.52, 0.56 }, GOOD = { 0.36, 0.84, 0.52 },
                WARN = { 0.96, 0.78, 0.32 }, BAD = { 0.92, 0.34, 0.36 }, DAMAGE = { 0.95, 0.42, 0.32 },
                MONEY = { 1, 0.82, 0.25 },
            }
        end,
        CardColors = function()
            return {
                window = { 0.07, 0.08, 0.10, 0.94 }, sidebar = { 0.05, 0.06, 0.08, 0.96 },
                list = { 0.06, 0.07, 0.09, 0.92 }, stage = { 0.08, 0.09, 0.11, 0.94 },
                card = { 0.10, 0.11, 0.14, 0.90 }, cardEdge = { 0.22, 0.24, 0.28, 0.85 },
                cardLit = { 0.16, 0.18, 0.22, 0.95 }, line = { 0.25, 0.27, 0.32, 0.55 },
                control = { 0.12, 0.13, 0.16, 0.92 }, controlHover = { 0.18, 0.20, 0.24, 0.96 },
                track = { 0.05, 0.06, 0.08, 0.85 },
            }
        end,
        Font = function() return "Fonts\\ARKai_T.ttf" end,
        ClassColor = function() return 0.67, 0.83, 0.45 end,
        MotionOn = function() return _duiMotionOn end,
        IsUnlocked = function() return _duiUnlocked end,
        GetFrame = function(name) return _duiNamedFrames[name] end,
        GetUnitFrame = function(unit) return _duiUnitFrames[unit] end,
        Parts = function(frame) return frame and frame._parts or nil end,
        GetPart = function(frame, part) return frame and frame._parts and frame._parts[part] or nil end,
        Attach = function(frame)
            if not frame then return nil end
            local h = _duiAttachMap[frame]
            if not h then
                h = CreateFrame("Frame", nil, frame)
                h:SetAllPoints(frame)
                _duiAttachMap[frame] = h
            end
            return h
        end,
        Frames = function(kind)
            local list = {}
            if kind == "unit" then
                for u, f in pairs(_duiUnitFrames) do list[#list + 1] = { f, u } end
            elseif kind == "castbar" then
                for u, f in pairs(_duiCastBars) do list[#list + 1] = { f, u } end
            end
            local i = 0
            return function()
                i = i + 1
                if list[i] then return list[i][1], list[i][2] end
            end
        end,
        On = function(ev, fn, owner)
            _duiEvents[ev] = _duiEvents[ev] or {}
            local h = { ev = ev, fn = fn, owner = owner }
            _duiEvents[ev][#_duiEvents[ev] + 1] = h
            return h
        end,
        Off = function(h)
            if type(h) ~= "table" then return end
            if h.ev and _duiEvents[h.ev] then
                for i = #_duiEvents[h.ev], 1, -1 do
                    if _duiEvents[h.ev][i] == h then table.remove(_duiEvents[h.ev], i) end
                end
            elseif h.kind and _duiPaints[h.kind] then
                for i = #_duiPaints[h.kind], 1, -1 do
                    if _duiPaints[h.kind][i] == h then table.remove(_duiPaints[h.kind], i) end
                end
            elseif h.kind and _duiTooltipLines[h.kind] then
                for i = #_duiTooltipLines[h.kind], 1, -1 do
                    if _duiTooltipLines[h.kind][i] == h then table.remove(_duiTooltipLines[h.kind], i) end
                end
            elseif h.key and _duiOverrides[h.key] then
                _duiOverrides[h.key] = nil
            end
        end,
        GetSetting = function(scope, path)
            if type(scope) ~= "string" or type(path) ~= "string" then return nil end
            return _duiSettings[scope .. "." .. path]
        end,
        IsModuleEnabled = function(name)
            if _duiModuleEnabled[name] ~= nil then return _duiModuleEnabled[name] == true end
            return true
        end,
        GlowStyles = function()
            local out = {
                { key = "circle", label = "Circling" }, { key = "comet", label = "Comet" },
                { key = "breathe", label = "Breathe" }, { key = "twinkle", label = "Twinkle" },
                { key = "shine", label = "Shine" },
            }
            for k, v in pairs(_duiGlowStyles) do out[#out + 1] = { key = k, label = v.label } end
            return out
        end,
        Glow = function() return true end,
        TooltipStyle = function() return "rich" end,
        ThemeSupports = function(key) return _duiThemeKeys[key] == true end,
        Themes = function()
            local out = { { key = "daylight", label = "Daylight" } }
            for _, k in ipairs(_duiThemeOrder) do
                local t = _duiThemes[k]
                out[#out + 1] = { key = t.key, label = t.label, owner = t.owner }
            end
            return out
        end,
        ApplyTheme = function(key)
            if key == "daylight" then
                for k, v in pairs(_duiGeneralDefaults) do
                    DaylightUI:Set("general", k, CopyTable(v))
                end
                _duiFire("ThemeApplied", "daylight")
                return true
            end
            local t = _duiThemes[key]
            if not t then return false end
            for k, v in pairs(t.settings or {}) do
                DaylightUI:Set("general", k, CopyTable(v))
            end
            _duiFire("ThemeApplied", key)
            return true
        end,
        For = function(pluginName)
            local pfx = tostring(pluginName or "Plugin")
            return {
                On = function(ev, fn) return DaylightUI.API.On(ev, fn, pfx) end,
                RegisterMover = function(frame, key, label, default, opts)
                    if not frame or not key then return false end
                    local full = "plugin." .. pfx .. "." .. key
                    _duiMovers[full] = { frame = frame, label = label, default = default, opts = opts }
                    if type(default) == "table" and frame.SetPoint then
                        frame:ClearAllPoints()
                        frame:SetPoint(default[1] or "CENTER", default[2] or UIParent, default[3] or "CENTER", default[4] or 0, default[5] or 0)
                    end
                    return true
                end,
                RegisterCommand = function(word, fn, help)
                    _duiCommands[word] = { fn = fn, help = help, owner = pfx }
                    return true
                end,
                RegisterTestPart = function(key, label, avail)
                    _duiTestParts["plugin." .. pfx .. "." .. key] = { label = label, available = avail }
                    return true
                end,
                RegisterSkin = function(addon, fn)
                    _duiSkins[addon] = { fn = fn, owner = pfx }
                    return true
                end,
                Paint = function(kind, fn, opts)
                    _duiPaints[kind] = _duiPaints[kind] or {}
                    local h = { kind = kind, fn = fn, opts = opts, owner = pfx }
                    _duiPaints[kind][#_duiPaints[kind] + 1] = h
                    if kind == "unit" then
                        for u, fr in pairs(_duiUnitFrames) do fn(fr, fr._parts, u) end
                    elseif kind == "castbar" then
                        for u, fr in pairs(_duiCastBars) do fn(fr, fr._parts, { unit = u }) end
                    end
                    return h
                end,
                AddDataText = function(key, spec)
                    -- 严格对齐真实 DaylightUI API.lua:2995 & Broker.lua:158 契约（拒绝/忽略非法字段 tip/interval）
                    if type(key) ~= "string" or key == "" or type(spec) ~= "table"
                        or type(spec.label) ~= "string" or type(spec.text) ~= "function" then
                        return false
                    end
                    local full = pfx .. ":" .. key
                    _duiDataTexts[full] = {
                        key = full,
                        owner = pfx,
                        label = spec.label,
                        text = spec.text,
                        events = type(spec.events) == "table" and spec.events or nil,
                        onEvent = type(spec.onEvent) == "function" and spec.onEvent or nil,
                        poll = spec.poll == true,
                        tooltip = type(spec.tooltip) == "function" and spec.tooltip or nil,
                        click = type(spec.click) == "function" and spec.click or nil,
                        wheel = type(spec.wheel) == "function" and spec.wheel or nil,
                        icon = (type(spec.icon) == "string" or type(spec.icon) == "number" or type(spec.icon) == "function") and spec.icon or nil,
                        sample = spec.sample,
                    }
                    return true
                end,
                UpdateDataText = function(key) return true end,
                AddTooltipLines = function(kind, fn)
                    _duiTooltipLines[kind] = _duiTooltipLines[kind] or {}
                    local h = { kind = kind, fn = fn, owner = pfx }
                    _duiTooltipLines[kind][#_duiTooltipLines[kind] + 1] = h
                    return h
                end,
                AddGlowStyle = function(key, spec)
                    _duiGlowStyles[pfx .. ":" .. key] = spec
                    return true
                end,
                AddTheme = function(key, spec)
                    if type(key) ~= "string" or key == "" or type(spec) ~= "table"
                        or type(spec.label) ~= "string" or type(spec.settings) ~= "table" then
                        return false
                    end
                    local full = pfx .. ":" .. key
                    if not _duiThemes[full] then _duiThemeOrder[#_duiThemeOrder + 1] = full end
                    _duiThemes[full] = {
                        key = full, label = spec.label, desc = spec.desc, owner = pfx,
                        settings = CopyTable(spec.settings),
                    }
                    return true
                end,
                AddProcAlert = function(key, spec)
                    if type(key) ~= "string" or key == "" or type(spec) ~= "table" then return false end
                    local design, anim = spec.design or "sun", spec.anim or "pulse"
                    if not (VALID_PROC_DESIGNS[design] and VALID_PROC_ANIMS[anim]) then return false end
                    local unit = spec.unit or "player"
                    if unit ~= "player" and unit ~= "target" then return false end
                    local filter = spec.filter
                    if filter ~= nil and filter ~= "HELPFUL" and filter ~= "HARMFUL" then return false end
                    local buffIds = nil
                    if spec.buffIds ~= nil then
                        if type(spec.buffIds) ~= "table" then return false end
                        buffIds = {}
                        for _, id in ipairs(spec.buffIds) do
                            if type(id) == "number" and id > 0 then buffIds[#buffIds + 1] = math.floor(id) end
                        end
                        if #buffIds == 0 then return false end
                    end
                    local full = pfx .. ":" .. key
                    _duiProcAlerts[full] = {
                        key = full, owner = pfx, name = spec.name or key,
                        design = design, anim = anim, sound = spec.sound or (buffIds and "none" or nil),
                        mode = buffIds and "aura" or nil, buffIds = buffIds,
                        unit = unit, filter = filter or (unit == "target" and "HARMFUL" or "HELPFUL"),
                        off = spec.enabled == false,
                        pluginHidden = spec.enabled == false,
                    }
                    return true
                end,
                ShowProcAlert = function(key, info)
                    local full = pfx .. ":" .. key
                    local p = _duiProcAlerts[full]
                    if not p then return false end
                    if p.mode == "aura" and p.buffIds and #p.buffIds > 0 then
                        if _duiModuleEnabled.Procs == false then return false end
                        p.off = false
                        p.pluginHidden = false
                        return true
                    end
                    _duiActiveProcs[full] = info or {}
                    _duiFire("ProcShown", full, info and info.stacks or 1)
                    return true
                end,
                HideProcAlert = function(key)
                    local full = pfx .. ":" .. key
                    local p = _duiProcAlerts[full]
                    if p and p.mode == "aura" and p.buffIds and #p.buffIds > 0 then
                        if p.off and p.pluginHidden then return false end
                        p.off = true
                        p.pluginHidden = true
                        return true
                    end
                    local had = _duiActiveProcs[full] ~= nil
                    _duiActiveProcs[full] = nil
                    if had then _duiFire("ProcHidden", full) end
                    return had
                end,
                AddCooldownPreset = function(key, spec)
                    if type(key) ~= "string" or key == "" or type(spec) ~= "table" then return false end
                    if type(spec.label) ~= "string" or spec.label == "" then return false end
                    local cls = type(spec.class) == "string" and string.upper(spec.class) or "ALL"
                    if not VALID_PRESET_CLASSES[cls] then return false end
                    if type(spec.data) ~= "table" and (type(spec.data) ~= "string" or spec.data == "") then return false end
                    local full = pfx .. ":" .. key
                    _duiCooldownPresets[full] = {
                        key = full, owner = pfx, class = cls, label = spec.label,
                        desc = spec.desc, data = spec.data,
                    }
                    _duiFire("CooldownPresetsChanged")
                    _duiFire("OptionsChanged")
                    return true
                end,
                FormatChat = function(fn)
                    _duiChatFormatters[#_duiChatFormatters + 1] = fn
                    return true
                end,
                Override = function(scope, path, value)
                    local k = scope .. "." .. path
                    _duiOverrides[k] = value
                    return { key = k }
                end,
                AddOptionsGroup = function() return true end,
            }
        end,
    }

    DaylightUI = {
        LOCALE = "zhCN",
        L = _duiL,
        API = API,
        Get = function(self, scope, path)
            local s = _duiSettings[scope]
            if type(s) == "table" and s[path] ~= nil then return s[path] end
            if scope == "general" and _duiGeneralDefaults[path] ~= nil then return CopyTable(_duiGeneralDefaults[path]) end
            return nil
        end,
        Set = function(self, scope, path, value)
            _duiSettings[scope] = _duiSettings[scope] or {}
            _duiSettings[scope][path] = CopyTable(value)
            _duiFire("SettingChanged", scope, path, value)
            if scope == "general" then _duiFire("StyleChanged") end
            return true
        end,
        AuctionPrices = {
            CUT = 0.05,
            Item = function(id) return id == 6303 and 2500 or nil, 100 end,
            Vendor = function() return nil end,
        },
        RegisterPlugin = function(self, name, spec)
            _duiPlugins[name] = spec
            return true
        end,
        RegisterModule = function(self, name, spec)
            -- 对齐真实 DaylightUI Options/Registry.lua Validate 规则：校验 toggle 项的 get/set/default 契约
            if type(spec) == "table" and type(spec.options) == "table" and type(spec.options.pages) == "table" then
                for _, pg in ipairs(spec.options.pages) do
                    for _, grp in ipairs(pg.groups or {}) do
                        for _, item in ipairs(grp.items or {}) do
                            if item.type == "toggle" and (item.get or item.set) then
                                assert(type(item.get) == "function" and type(item.set) == "function",
                                    "Options.Validate: get without set on " .. tostring(item.label))
                                if item.default ~= nil then
                                    assert(type(item.default) == "function",
                                        "Options.Validate: default must be a function on " .. tostring(item.label))
                                end
                            end
                        end
                    end
                end
            end
            _duiModules[name] = spec
            return true
        end,
        TestPartShown = function(key) return _duiTestActive and _duiTestParts[key] ~= nil end,
        _Mock = {
            MakeBrokerTip = function()
                local lines = {}
                local tip = {
                    lines = lines,
                    Title = function(t) lines[#lines + 1] = { kind = "title", text = t } end,
                    Line = function(l, v) lines[#lines + 1] = { kind = "line", label = l, value = v } end,
                    Text = function(t) lines[#lines + 1] = { kind = "text", text = t } end,
                    Hint = function(t) lines[#lines + 1] = { kind = "hint", text = t } end,
                }
                return tip
            end,
            Plugins = _duiPlugins,
            Modules = _duiModules,
            Movers = _duiMovers,
            Commands = _duiCommands,
            Paints = _duiPaints,
            DataTexts = _duiDataTexts,
            TooltipLines = _duiTooltipLines,
            GlowStyles = _duiGlowStyles,
            Themes = _duiThemes,
            ThemeOrder = _duiThemeOrder,
            ProcAlerts = _duiProcAlerts,
            ActiveProcs = _duiActiveProcs,
            CooldownPresets = _duiCooldownPresets,
            Settings = _duiSettings,
            Skins = _duiSkins,
            Overrides = _duiOverrides,
            ChatFormatters = _duiChatFormatters,
            UnitFrames = _duiUnitFrames,
            CastBars = _duiCastBars,
            NamedFrames = _duiNamedFrames,
            Fire = _duiFire,
            SetSetting = function(scope, path, val) _duiSettings[scope .. "." .. path] = val end,
            SetModuleEnabled = function(name, on) _duiModuleEnabled[name] = on == true end,
            FireUnitPaint = function(unit, customParts)
                local fr = _duiUnitFrames[unit]
                if not fr then return end
                local pts = customParts ~= nil and customParts or fr._parts
                for _, h in ipairs(_duiPaints.unit or {}) do
                    h.fn(fr, pts, unit)
                end
            end,
            MakePreviewUnitFrame = function(unit)
                return makeUnitFrame(unit, true)
            end,
            FirePreviewUnitPaint = function(unit, previewFrame)
                if not previewFrame then return end
                for _, h in ipairs(_duiPaints.unit or {}) do
                    h.fn(previewFrame, previewFrame._parts, unit)
                end
            end,
            FireFrameStyled = function(kind, frame, unit, isPreview)
                _duiFire("FrameStyled", kind, frame, unit, isPreview == true)
            end,
            FireCastBarPaint = function(unit, info)
                local fr = _duiCastBars[unit]
                if not fr then return end
                local payload = type(info) == "table" and info or { unit = unit }
                if payload.unit == nil then payload.unit = unit end
                for _, h in ipairs(_duiPaints.castbar or {}) do
                    h.fn(fr, fr._parts, payload)
                end
            end,
            FireCastInterrupted = function(unit)
                local fr = _duiCastBars[unit]
                _duiFire("CastInterrupted", unit, fr)
            end,
            SetMotionOn = function(v) _duiMotionOn = v == true end,
            SetUnlocked = function(v) _duiUnlocked = v == true; _duiFire("UnlockChanged") end,
            SetTestActive = function(v) _duiTestActive = v == true; _duiFire("TestModeChanged") end,
        },
    }
    _G.SLASH_DAYLIGHTUI1 = "/dui"
    _G.SlashCmdList["DAYLIGHTUI"] = function(rest)
        local w, arg = tostring(rest or ""):match("^(%S+)%s*(.*)$")
        if w and _duiCommands[w] and _duiCommands[w].fn then
            _duiCommands[w].fn(arg)
        end
    end
end

-- PR-5 Scales-kkowo 只读全局接口模拟层（含 OnRefresh 订阅回调）
do
    local _scalesVerdicts = {}
    local _scalesRefreshCount = 0
    local _scalesListeners = {}
    local function notifyListeners()
        for _, fn in ipairs(_scalesListeners) do pcall(fn) end
    end
    _G.ScalesAPI = {
        ArrowFor = function(link) return _scalesVerdicts[link] end,
        Refresh = function()
            _scalesRefreshCount = _scalesRefreshCount + 1
            notifyListeners()
        end,
        OnRefresh = function(fn)
            if type(fn) ~= "function" then return false end
            for _, ex in ipairs(_scalesListeners) do if ex == fn then return true end end
            _scalesListeners[#_scalesListeners + 1] = fn
            return true
        end,
        _SetVerdict = function(link, verdict) _scalesVerdicts[link] = verdict end,
        _NotifyInternalFullRefresh = function() notifyListeners() end,
        _GetRefreshCount = function() return _scalesRefreshCount end,
    }
end

BugGrabberDB = { session = 1, errors = {} }
BugGrabber = {
    GetDB = function() return BugGrabberDB.errors end,
    GetSessionId = function() return BugGrabberDB.session end,
}
GTFOLocal = {}
BugSack = {
    L = {
        ["All bugs"] = "全部错误", ["Auto popup"] = "自动弹出",
        ["Current session"] = "本次会话", ["Font size"] = "字体大小",
        ["Minimap icon"] = "小地图图标", ["Mute"] = "静音",
        ["Send"] = "发送", ["Small"] = "小", ["Sound"] = "声音", ["Today"] = "今天",
    },
}

-- Harness control helpers
function M.SetLoDLoader(fn) _lodLoader = fn end
function M.SetAddonLoaded(name, val) _loadedAddons[name] = val; _addonEnabled[name] = val and 2 or 0 end
function M.SetInCombat(v) _inCombat = v == true end
function M.SetInstanceMode(inInst, instType, instName)
    _inInstance = inInst == true
    _instanceType = instType or (inInst and "party" or "none")
    _instanceName = instName or (inInst and "死亡矿井" or "Kalimdor")
end
function M.SetZoneText(zone, sub)
    _zoneText = zone
    _subZoneText = sub or zone
end
function M.SetResting(v)
    _resting = v == true
    M.FireEvent("PLAYER_UPDATE_RESTING")
end
function M.SetCVarEvents(v) _cvarEvents = v ~= false end
function M.SetCVarValue(k, v, fire)
    local old = _cvars[k]
    _cvars[k] = tostring(v)
    if fire and old ~= _cvars[k] then M.FireEvent("CVAR_UPDATE", k, _cvars[k]) end
end
function M.GetCVarValue(k) return _cvars[k] end
function M.SetAurasSecret(v) _aurasSecret = v == true end
function M.SetSecretAPIs(map)
    _secretAPIs = {}
    if type(map) == "table" then
        for k, v in pairs(map) do _secretAPIs[k] = v end
    end
end
function M.SetZeroReturnAPIs(map)
    _zeroReturnAPIs = {}
    if type(map) == "table" then
        for k, v in pairs(map) do _zeroReturnAPIs[k] = v end
    end
end
function M.NewSecret(label) return newSecretSentinel(label) end
function M.WasSecretChecked(v) return _secretChecked[v] or 0 end
function M.SetUnit(unit, spec)
    if unit == nil then
        _mockUnits = {}
    else
        _mockUnits[unit] = spec
    end
end
function M.ClearUnits() _mockUnits = {} end
function M.NewSecretDuration(startTime, dur) return newDurationObj(startTime or _now, dur or 2.0, true) end
function M.SetMockHealPrediction(unit, tbl)
    if unit == nil then
        _mockHealPred = {}
    else
        _mockHealPred[unit] = tbl
    end
end
function M.SetMouseFoci(list) _mouseFoci = type(list) == "table" and list or {} end
function M.SetCursorPosition(x, y) _cursorX, _cursorY = x or 960, y or 540 end
function M.SetMouselooking(v) _mouselooking = (v == true) end
function M.SetNavProjector(fn, latencyFrames)
    _navProjector = fn
    _navLatencyFrames = latencyFrames or 0
    if _navLatencyFrames <= 0 then
        _navAppliedWp = _userWaypoint
        _navPendingWp = nil
        _navPendingAge = 0
    end
    SyncNavProjection()
end
function M.SetActiveRolls(map)
    _activeRolls = {}
    if type(map) == "table" then
        for k, v in pairs(map) do _activeRolls[k] = v end
    end
end
function M.ResetScenario()
    _inCombat = false
    _inInstance = false
    _instanceType = "none"
    _instanceName = "Kalimdor"
    _zoneText = "杜隆塔尔"
    _subZoneText = "森金村"
    _aurasSecret = false
    _secretAPIs = {}
    _zeroReturnAPIs = {}
    _mockUnits = {}
    _mouseFoci = {}
    _cursorX, _cursorY = 960, 540
    _mouselooking = false
    _userWaypoint = nil
    _superTrackWp = false
    _superTrackQuestID = 0
    _navProjector = nil
    _navLatencyFrames = 0
    _navPendingWp = nil
    _navAppliedWp = nil
    _navPendingAge = 0
    _activeRolls = {}
    _mockHealPred = {}
    _protectedViolations = {}
    _combatCVarCalls = {}
end
function M.GetProtectedViolations() return _protectedViolations end
function M.ClearProtectedViolations() _protectedViolations = {} end
function M.GetCombatCVarCalls() return _combatCVarCalls end
function M.ClearCombatCVarCalls() _combatCVarCalls = {} end
function M.GetPrints() return _prints end
function M.ClearPrints() _prints = {} end
function M.SetMockNameplates(list) _mockNameplates = list end
function M.CreateForbiddenPlate()
    local f = CreateFrame("Frame", nil, WorldFrame)
    f._forbidden = true
    return f
end
function M.TickOnUpdates(dt)
    dt = dt or 0.1
    if _navPendingWp ~= nil then
        _navPendingAge = _navPendingAge + 1
        if _navPendingAge >= _navLatencyFrames then
            _navAppliedWp = _navPendingWp
            _navPendingWp = nil
            _navPendingAge = 0
            SyncNavProjection()
        end
    end
    for i = 1, #_allFrames do
        local f = _allFrames[i]
        if f and f._scripts and f._scripts.OnUpdate and f:IsVisible() then
            f._scripts.OnUpdate(f, dt)
        end
    end
end
function M.StepTime(totalDt, steps)
    steps = steps or 1
    local sub = (totalDt or 0.1) / steps
    for _ = 1, steps do
        M.AdvanceTime(sub)
        M.TickOnUpdates(sub)
    end
end
function M.GetActiveOnUpdates()
    local out = {}
    for i = 1, #_allFrames do
        local f = _allFrames[i]
        if f and f._scripts and f._scripts.OnUpdate and f:IsVisible() then
            out[#out + 1] = f._name or ("<anon:" .. tostring(f._type) .. ">")
        end
    end
    return out
end
function M.GetActiveTickers()
    local out = {}
    for i = 1, #_tickers do
        if not _tickers[i].cancelled then out[#out + 1] = _tickers[i] end
    end
    return out
end
function M.GetPendingTimers()
    local out = {}
    for i = 1, #_timers do
        if not _timers[i].cancelled then out[#out + 1] = _timers[i] end
    end
    return out
end
function M.FireEvent(ev, ...)
    local listeners = _eventListeners[ev]
    if not listeners then return end
    local arg1 = select(1, ...)
    local snap = {}
    for frame in pairs(listeners) do snap[#snap + 1] = frame end
    for _, frame in ipairs(snap) do
        if frame._events[ev] and frame._scripts.OnEvent then
            local uf = frame._unitEvents and frame._unitEvents[ev]
            if (not uf) or (arg1 ~= nil and uf[arg1]) then
                frame._scripts.OnEvent(frame, ev, ...)
            end
        end
    end
end
function M.AdvanceTime(dt)
    local delta = dt or 0.1
    _now = _now + delta
    local ran = true
    local guard = 0
    while ran and guard < 20 do
        ran = false
        guard = guard + 1
        local due = {}
        local keep = {}
        for _, t in ipairs(_timers) do
            if not t.cancelled then
                if t.at <= _now then due[#due + 1] = t else keep[#keep + 1] = t end
            end
        end
        _timers = keep
        for _, t in ipairs(due) do
            ran = true
            t.fn()
        end
    end
    -- 推进所有活跃中的 C_Timer.NewTicker
    local snapTk = {}
    for i = 1, #_tickers do snapTk[i] = _tickers[i] end
    for _, tk in ipairs(snapTk) do
        if not tk.cancelled and tk.nextAt and tk.nextAt <= _now then
            local iv = (tk.interval and tk.interval > 0) and tk.interval or 0.1
            tk.nextAt = _now + iv
            tk.runs = (tk.runs or 0) + 1
            tk.fn(tk)
            if tk.iters and tk.runs >= tk.iters then
                tk.cancelled = true
            end
        end
    end
    -- 推进所有播放中的 AnimationGroup，非循环组到期后触发 OnFinished
    local snapAG = {}
    for ag in pairs(_activeAnimGroups) do snapAG[#snapAG + 1] = ag end
    for _, ag in ipairs(snapAG) do
        if ag._playing then
            ag._elapsed = (ag._elapsed or 0) + delta
            local tot = ag._totalDur or 0
            local loop = ag._looping or "NONE"
            if loop == "REPEAT" or loop == "BOUNCE" then
                if tot > 0 and ag._elapsed >= tot then
                    ag._elapsed = ag._elapsed % tot
                end
            else
                if ag._elapsed >= tot then
                    ag._playing = false
                    _activeAnimGroups[ag] = nil
                    if ag._scripts and ag._scripts.OnFinished then
                        ag._scripts.OnFinished(ag)
                    end
                end
            end
        else
            _activeAnimGroups[ag] = nil
        end
    end
end
function M.RunTickersOnce()
    for _, tk in ipairs(_tickers) do
        if not tk.cancelled then tk.fn(tk) end
    end
end
function M.RunSlash(cmd, arg)
    local key = cmd:upper()
    if hash_SlashCmdList[key] then
        return hash_SlashCmdList[key](arg or "")
    end
    for k, fn in pairs(SlashCmdList) do
        for i = 1, 8 do
            local s = _G["SLASH_" .. k .. tostring(i)]
            if s and s:lower() == cmd:lower() then
                return fn(arg or "")
            end
        end
    end
    error("Unknown slash command: " .. tostring(cmd))
end

-- 战斗日志（CLEU）注入：测试用 M.SetCombatLogInfo(...) 后 FireEvent("COMBAT_LOG_EVENT_UNFILTERED")
local _cleuArgs, _cleuN = nil, 0
function CombatLogGetCurrentEventInfo()
    if not _cleuArgs then return nil end
    return unpack(_cleuArgs, 1, _cleuN)
end
function M.SetCombatLogInfo(...)
    _cleuArgs = { ... }
    _cleuN = select("#", ...)
end
function M.ClearCombatLogInfo()
    _cleuArgs, _cleuN = nil, 0
end

return M
