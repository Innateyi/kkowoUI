----------------------------------------------------------------------
--  kkowoUI — Core/Mover.lua
--  统一框体定位：原生接入 EllesmereUI 解锁模式 + 兜底 Shift 拖拽
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local UIParent = _G.UIParent
local InCombatLockdown = _G.InCombatLockdown

local Mover = {}
F.Mover = Mover

local VALID_POINTS = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true,
    LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}

local function IsValidPos(pos)
    if type(pos) ~= "table" then return false end
    local pt = F.PlainString(pos.point, nil)
    local rpt = pos.relPoint ~= nil and F.PlainString(pos.relPoint, nil) or nil
    local nx = F.PlainNumber(pos.x, nil)
    local ny = F.PlainNumber(pos.y, nil)
    return pt ~= nil and VALID_POINTS[pt] == true
        and (pos.relPoint == nil or (rpt ~= nil and VALID_POINTS[rpt] == true))
        and nx ~= nil and ny ~= nil
        and nx == nx and ny == ny
end

-- 解锁框体的真实视觉包围盒：从框体自身矩形出发，把已经显示的子框体/贴图/文字
-- （例如目标条左侧头像、右侧目标的目标、下方 BUFF）一起算进去。
-- 关键修正：
--   1) { obj:GetRegions() } / { obj:GetChildren() } 收集全部返回值，避免旧代码单变量截断；
--   2) 跨 SetIgnoreParentScale 边界按 rScale / fScale 换算回 frame 本地坐标系，根治宠物框体异常放大；
--   3) 尊重 DoesClipChildren() 裁剪边界，并跳过 MaskTexture、光晕/装饰层与隐藏节点；
--   4) EUI getInsets 直接要求「frame 本地单位」，不再重复除以 effectiveScale。
function Mover.ContentInsets(frame, pad)
    if not (frame and frame.GetLeft) or (F.IsForbiddenFrame and F.IsForbiddenFrame(frame)) then
        return 0, 0, 0, 0
    end
    local okL, rawFL = pcall(frame.GetLeft, frame)
    local okR, rawFR = pcall(frame.GetRight, frame)
    local okT, rawFT = pcall(frame.GetTop, frame)
    local okB, rawFB = pcall(frame.GetBottom, frame)
    if not (okL and okR and okT and okB) then return 0, 0, 0, 0 end
    local fl = F.PlainNumber(rawFL, nil)
    local fr = F.PlainNumber(rawFR, nil)
    local ft = F.PlainNumber(rawFT, nil)
    local fb = F.PlainNumber(rawFB, nil)
    local okFS, rawFS = false, nil
    if frame.GetEffectiveScale then
        okFS, rawFS = pcall(frame.GetEffectiveScale, frame)
    end
    local fScale = (okFS and F.PlainNumber(rawFS, 1)) or 1
    if not (fl and fr and ft and fb) or fScale <= 0 then return 0, 0, 0, 0 end

    local minL, maxR, minB, maxT = fl, fr, fb, ft

    local function ReadBoundsInFrameSpace(obj, fallbackScale)
        if not obj or (F.IsForbiddenFrame and F.IsForbiddenFrame(obj)) then return nil end
        if not (obj.GetLeft and obj.GetRight and obj.GetTop and obj.GetBottom) then return nil end
        local okL, rawL = pcall(obj.GetLeft, obj)
        local okR, rawR = pcall(obj.GetRight, obj)
        local okT, rawT = pcall(obj.GetTop, obj)
        local okB, rawB = pcall(obj.GetBottom, obj)
        if not (okL and okR and okT and okB) then return nil end
        local l = F.PlainNumber(rawL, nil)
        local rr = F.PlainNumber(rawR, nil)
        local t = F.PlainNumber(rawT, nil)
        local b = F.PlainNumber(rawB, nil)
        if not (l and rr and t and b) or rr <= l or t <= b then return nil end
        local oScale = fallbackScale
        if obj.GetEffectiveScale then
            local okS, sc = pcall(obj.GetEffectiveScale, obj)
            if okS then
                local ps = F.PlainNumber(sc, nil)
                if ps and ps > 0 then oScale = ps end
            end
        end
        local ratio = (oScale and oScale > 0) and (oScale / fScale) or 1
        return l * ratio, rr * ratio, b * ratio, t * ratio, oScale
    end

    local function Visit(obj, depth, parentScale, clipL, clipR, clipB, clipT)
        if not obj or depth > 5 then return end
        if F.IsForbiddenFrame and F.IsForbiddenFrame(obj) then return end
        if obj._kkMoverIgnore then return end

        local objScale = parentScale
        if obj.GetEffectiveScale then
            local okS, sc = pcall(obj.GetEffectiveScale, obj)
            if okS then
                local ps = F.PlainNumber(sc, nil)
                if ps and ps > 0 then objScale = ps end
            end
        end

        local nextClipL, nextClipR, nextClipB, nextClipT = clipL, clipR, clipB, clipT
        if obj.DoesClipChildren then
            local okC, clips = pcall(obj.DoesClipChildren, obj)
            if okC and (not F.IsSecret(clips)) and clips == true then
                local cl, cr, cb, ct = ReadBoundsInFrameSpace(obj, objScale)
                if cl then
                    if not nextClipL or cl > nextClipL then nextClipL = cl end
                    if not nextClipR or cr < nextClipR then nextClipR = cr end
                    if not nextClipB or cb > nextClipB then nextClipB = cb end
                    if not nextClipT or ct < nextClipT then nextClipT = ct end
                end
            end
        end

        if obj.GetRegions then
            local okReg, regions = pcall(function() return { obj:GetRegions() } end)
            if okReg and type(regions) == "table" then
                for i = 1, #regions do
                    local r = regions[i]
                    if r and not (F.IsForbiddenFrame and F.IsForbiddenFrame(r)) and not r._kkMoverIgnore then
                        local isMask = false
                        if r.IsObjectType then
                            local okM, m = pcall(r.IsObjectType, r, "MaskTexture")
                            if okM and (not F.IsSecret(m)) and m == true then isMask = true end
                        end
                        if not isMask then
                            local shown = true
                            if r.IsShown then
                                local okSh, sh = pcall(r.IsShown, r)
                                shown = okSh and (not F.IsSecret(sh)) and sh == true
                            end
                            if shown then
                                local a = 1
                                if r.GetAlpha then
                                    local okA, av = pcall(r.GetAlpha, r)
                                    a = okA and (F.PlainNumber(av, 1) or 1) or 1
                                end
                                if a > 0.02 then
                                    local l, rr, b, t = ReadBoundsInFrameSpace(r, objScale)
                                    if l then
                                        if nextClipL and l < nextClipL then l = nextClipL end
                                        if nextClipR and rr > nextClipR then rr = nextClipR end
                                        if nextClipB and b < nextClipB then b = nextClipB end
                                        if nextClipT and t > nextClipT then t = nextClipT end
                                        if rr > l and t > b then
                                            if l < minL then minL = l end
                                            if rr > maxR then maxR = rr end
                                            if b < minB then minB = b end
                                            if t > maxT then maxT = t end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if obj.GetChildren then
            local okCh, children = pcall(function() return { obj:GetChildren() } end)
            if okCh and type(children) == "table" then
                for i = 1, #children do
                    local c = children[i]
                    if c and not (F.IsForbiddenFrame and F.IsForbiddenFrame(c)) and not c._kkMoverIgnore then
                        local shown = true
                        if c.IsShown then
                            local okSh, sh = pcall(c.IsShown, c)
                            shown = okSh and (not F.IsSecret(sh)) and sh == true
                        end
                        local a = 1
                        if shown and c.GetAlpha then
                            local okA, av = pcall(c.GetAlpha, c)
                            a = okA and (F.PlainNumber(av, 1) or 1) or 1
                        end
                        if shown and a > 0.02 then
                            Visit(c, depth + 1, objScale, nextClipL, nextClipR, nextClipB, nextClipT)
                        end
                    end
                end
            end
        end
    end

    Visit(frame, 0, fScale, nil, nil, nil, nil)

    pad = F.PlainNumber(pad, 1.5) or 1.5
    local dl = (fl - minL) + pad
    local dr = (maxR - fr) + pad
    local dt = (maxT - ft) + pad
    local db = (fb - minB) + pad
    if dl < 0 then dl = 0 end
    if dr < 0 then dr = 0 end
    if dt < 0 then dt = 0 end
    if db < 0 then db = 0 end
    return -dl, -dr, -dt, -db
end

----------------------------------------------------------------------
--  全局解锁静默协议：进入 EUI 解锁模式时冻结所有演示与循环动效，退出无损恢复
----------------------------------------------------------------------
local unlockOverride = nil
local unlockCallbacks = {}
local unlockBridgeInstalled = false

function Mover.IsUnlocked()
    if unlockOverride ~= nil then return unlockOverride == true end
    local EUI = _G.EllesmereUI
    return (EUI and EUI._unlockActive == true) == true
end

local function DispatchUnlockState(active, closeAction)
    if F.Motion and type(F.Motion.SetUnlockQuiet) == "function" then
        pcall(F.Motion.SetUnlockQuiet, active == true)
    end
    for _, cb in pairs(unlockCallbacks) do
        if type(cb) == "function" then
            pcall(cb, active == true, closeAction)
        end
    end
end

function Mover.SetUnlockOverride(state)
    if state == nil then
        unlockOverride = nil
        DispatchUnlockState(Mover.IsUnlocked(), "reset")
    else
        unlockOverride = state == true
        DispatchUnlockState(unlockOverride, unlockOverride and "enter" or "cancel")
    end
end

local EnsureUnlockBridge

function Mover.RegisterUnlockCallback(key, fn)
    if key == nil then return end
    unlockCallbacks[key] = type(fn) == "function" and fn or nil
    if fn ~= nil then
        EnsureUnlockBridge()
    end
end

function Mover.HasUnlockCallback(key)
    return key ~= nil and type(unlockCallbacks[key]) == "function"
end

EnsureUnlockBridge = function()
    if unlockBridgeInstalled then return end
    local EUI = _G.EllesmereUI
    if EUI and type(EUI.RegisterUnlockModeListener) == "function" then
        unlockBridgeInstalled = true
        pcall(EUI.RegisterUnlockModeListener, EUI, "kkowoUI_GlobalUnlockQuiet", function(active, closeAction)
            unlockOverride = nil
            DispatchUnlockState(active == true, closeAction)
        end)
    end
end

local registeredElements = {}
local registeredApply = {}
local pendingUnlock = {}
local flushed = false
local activeDragStop = nil
local dragCombatGuard = nil

local function EnsureDragCombatGuard()
    if dragCombatGuard or not _G.CreateFrame then return end
    dragCombatGuard = _G.CreateFrame("Frame")
    dragCombatGuard:RegisterEvent("PLAYER_REGEN_DISABLED")
    dragCombatGuard:SetScript("OnEvent", function()
        if activeDragStop then
            local fn = activeDragStop
            activeDragStop = nil
            pcall(fn)
        end
    end)
end

function Mover.ApplyPosition(frame, key, defaultPoint, defaultRelPoint, defaultX, defaultY)
    if not frame then
        return
    end
    local function doApply()
        local saved = F.DB.GetPosition(key)
        if saved and not IsValidPos(saved) then
            F.DB.ClearPosition(key)
            saved = nil
        end
        local pt = (saved and F.PlainString(saved.point, nil)) or defaultPoint or "CENTER"
        local rpt = (saved and F.PlainString(saved.relPoint, nil)) or defaultRelPoint or pt
        local x = (saved and F.PlainNumber(saved.x, nil)) or defaultX or 0
        local y = (saved and F.PlainNumber(saved.y, nil)) or defaultY or 0
        if not VALID_POINTS[pt] then pt = "CENTER" end
        if not VALID_POINTS[rpt] then rpt = pt end
        if type(x) ~= "number" or x ~= x then x = 0 end
        if type(y) ~= "number" or y ~= y then y = 0 end
        frame:ClearAllPoints()
        frame:SetPoint(pt, UIParent, rpt, x, y)
    end
    if frame.IsProtected and frame:IsProtected() and InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("FUI_Move_" .. tostring(key), doApply)
        return
    end
    doApply()
end

function Mover.Register(opts)
    local key = opts.key
    local frame = opts.frame
    if not (key and frame) then
        return
    end
    if registeredApply[key] then
        registeredApply[key]()
        return registeredApply[key]
    end

    local defPt = opts.defaultPoint or "CENTER"
    local defRel = opts.defaultRelPoint or defPt
    local defX = opts.defaultX or 0
    local defY = opts.defaultY or 0

    local function applyPos()
        if opts.isAnchored and opts.isAnchored() then
            if opts.onReanchor then opts.onReanchor() end
            return
        end
        Mover.ApplyPosition(frame, key, defPt, defRel, defX, defY)
    end
    registeredApply[key] = applyPos

    applyPos()

    -- 兜底 Shift + 左键拖动（未开 EUI 解锁模式时也能微调；仅在真正开始拖动时才执行 StopMoving，避免误吞点击）
    if opts.allowShiftDrag ~= false then
        EnsureDragCombatGuard()
        local dragging = false
        local function finishDrag(self, savePos)
            if not dragging then return end
            dragging = false
            if activeDragStop then activeDragStop = nil end
            if not (self.IsProtected and self:IsProtected() and InCombatLockdown and InCombatLockdown()) then
                pcall(self.StopMovingOrSizing, self)
            else
                F.RunOutOfCombat("FUI_StopDrag_" .. tostring(key), function()
                    if self.StopMovingOrSizing then pcall(self.StopMovingOrSizing, self) end
                end)
            end
            if savePos then
                local pt, _, rpt, x, y = self:GetPoint(1)
                pt = F.PlainString(pt, nil)
                rpt = F.PlainString(rpt, nil)
                x = F.PlainNumber(x, nil)
                y = F.PlainNumber(y, nil)
                if pt and VALID_POINTS[pt] and x and y then
                    F.DB.SavePosition(key, pt, (rpt and VALID_POINTS[rpt]) and rpt or pt, x, y)
                end
            end
        end
        frame:SetMovable(true)
        frame:SetClampedToScreen(true)
        frame:RegisterForDrag("LeftButton")
        frame:HookScript("OnDragStart", function(self)
            if _G.IsShiftKeyDown() and not Mover.IsUnlocked() and not (InCombatLockdown and InCombatLockdown()) then
                dragging = true
                activeDragStop = function() finishDrag(self, true) end
                self:StartMoving()
            end
        end)
        frame:HookScript("OnDragStop", function(self)
            finishDrag(self, true)
        end)
        frame:HookScript("OnHide", function(self)
            finishDrag(self, false)
        end)
    end

    EnsureUnlockBridge()
    local EUI = _G.EllesmereUI
    if EUI and EUI.MakeUnlockElement then
        local el = EUI.MakeUnlockElement({
            key = "FUI_" .. key,
            label = opts.label or key,
            group = "kkowoUI",
            order = opts.order or 50,
            getFrame = function() return frame end,
            getSize = function()
                local fEff = F.PlainNumber(frame.GetEffectiveScale and frame:GetEffectiveScale(), nil)
                local uiEff = UIParent and F.PlainNumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale(), nil) or nil
                local s = (fEff and uiEff and uiEff > 0) and (fEff / uiEff)
                    or (F.PlainNumber(frame.GetScale and frame:GetScale(), 1) or 1)
                local w = F.PlainNumber(frame.GetWidth and frame:GetWidth(), 0) or 0
                local h = F.PlainNumber(frame.GetHeight and frame:GetHeight(), 0) or 0
                return w * s, h * s
            end,
            -- EUI UnlockMode 协议：savePosition(barKey, point, relPoint, x, y)
            -- 兼容直接 4 参调用或带首参 key 的 5 参调用，彻底杜绝坐标错位损坏
            savePos = function(a1, a2, a3, a4, a5)
                local p1 = F.PlainString(a1, nil)
                local n3 = F.PlainNumber(a3, nil)
                local pt, rpt, x, y
                if p1 and VALID_POINTS[p1] and n3 then
                    pt, rpt, x, y = p1, F.PlainString(a2, nil), n3, F.PlainNumber(a4, nil)
                else
                    pt, rpt, x, y = F.PlainString(a2, nil), F.PlainString(a3, nil), F.PlainNumber(a4, nil), F.PlainNumber(a5, nil)
                end
                if pt and VALID_POINTS[pt] and x and y then
                    F.DB.SavePosition(key, pt, (rpt and VALID_POINTS[rpt]) and rpt or pt, x, y)
                end
            end,
            -- EUI UnlockMode 协议：loadPosition(key) 必须返回 { point, relPoint, x, y } 表
            loadPos = function()
                local s = F.DB.GetPosition(key)
                if IsValidPos(s) then
                    return { point = s.point, relPoint = s.relPoint or s.point, x = s.x, y = s.y }
                end
                return { point = defPt, relPoint = defRel, x = defX, y = defY }
            end,
            clearPos = function()
                F.DB.ClearPosition(key)
                applyPos()
            end,
            applyPos = applyPos,
            noResize = true,
            isHidden = opts.isHidden,
            isAnchored = opts.isAnchored,
            ownsPosition = opts.ownsPosition,
            noInitHook = opts.noInitHook,
            getInsets = opts.getInsets,
            getBottomExtra = opts.getBottomExtra,
        })
        registeredElements[key] = el
        pendingUnlock[#pendingUnlock + 1] = el
        if flushed and EUI.RegisterUnlockElements then
            pcall(EUI.RegisterUnlockElements, EUI, { el }, F.NAME)
        end
    end

    return applyPos
end

function Mover.ApplyRegistered(key)
    local fn = key and registeredApply[key]
    if type(fn) == "function" then
        fn()
        return true
    end
    return false
end

function Mover.FlushRegistration()
    EnsureUnlockBridge()
    if flushed then
        return
    end
    flushed = true
    local EUI = _G.EllesmereUI
    if EUI and EUI.RegisterUnlockElements and #pendingUnlock > 0 then
        pcall(EUI.RegisterUnlockElements, EUI, pendingUnlock, F.NAME)
    end
end
