----------------------------------------------------------------------
--  kkowoUI — Core/AnimKit.lua
--  精简动效原语库：纯 AnimationGroup + C_CurveUtil + 按需启停缓动
--  红线：
--    • 全局服从 DaylightUI.API.MotionOn()
--    • 零常驻 OnUpdate 轮询（按需缓动完成即置 nil）
--    • 循环 AnimationGroup 自动绑定 OnShow 与 LOADING_SCREEN_DISABLED 重启保护
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local pairs, pcall, type, setmetatable = pairs, pcall, type, setmetatable
local CreateFrame = CreateFrame

local AK = {}
F.AnimKit = AK

local loopingGroups = setmetatable({}, { __mode = "k" })

local reloadWatch = CreateFrame("Frame")
reloadWatch:RegisterEvent("LOADING_SCREEN_DISABLED")
reloadWatch:SetScript("OnEvent", function()
    if not F.MotionOn() then return end
    for ag, owner in pairs(loopingGroups) do
        if owner and F.SafeIsShown(owner) and ag._kkWantPlay and ag.Play then
            pcall(ag.Stop, ag)
            pcall(ag.Play, ag)
        end
    end
end)

function AK.MotionOn()
    return F.MotionOn()
end

-- 创建循环呼吸动画（BOUNCE Alpha），自动防隐藏/过蓝条停摆
function AK.CreatePulseAG(region, ownerFrame, minA, maxA, dur)
    if not (region and region.CreateAnimationGroup) then return nil end
    local ag = region:CreateAnimationGroup()
    ag:SetLooping("BOUNCE")
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(minA or 0.25)
    a:SetToAlpha(maxA or 0.85)
    a:SetDuration(dur or 1.0)
    a:SetSmoothing("IN_OUT")
    ag._kkWantPlay = false
    loopingGroups[ag] = ownerFrame or region

    if ownerFrame and ownerFrame.HookScript then
        ownerFrame:HookScript("OnShow", function()
            if ag._kkWantPlay and F.MotionOn() then
                pcall(ag.Play, ag)
            end
        end)
        ownerFrame:HookScript("OnHide", function()
            pcall(ag.Stop, ag)
        end)
    end
    return ag
end

function AK.SetPulsePlaying(ag, play)
    if not ag then return end
    ag._kkWantPlay = (play == true)
    if play and F.MotionOn() then
        if not (ag.IsPlaying and ag:IsPlaying()) then
            pcall(ag.Play, ag)
        end
    else
        pcall(ag.Stop, ag)
    end
end

-- 创建一次性闪光淡出动画（播完自动隐藏目标纹理）
function AK.CreateFlashAG(region, fromA, toA, dur, hideOnFinish)
    if not (region and region.CreateAnimationGroup) then return nil end
    local ag = region:CreateAnimationGroup()
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(fromA or 0.85)
    a:SetToAlpha(toA or 0)
    a:SetDuration(dur or 0.24)
    a:SetSmoothing("OUT")
    if hideOnFinish ~= false then
        ag:SetScript("OnFinished", function()
            if region.Hide then pcall(region.Hide, region) end
        end)
        ag:SetScript("OnStop", function()
            if region.Hide then pcall(region.Hide, region) end
        end)
    end
    return ag
end

-- 创建一次性横扫光带动画（Translation + Alpha）
function AK.CreateSweepAG(region, travelX, dur)
    if not (region and region.CreateAnimationGroup) then return nil end
    local ag = region:CreateAnimationGroup()
    local tr = ag:CreateAnimation("Translation")
    tr:SetOffset(travelX or 160, 0)
    tr:SetDuration(dur or 0.22)
    tr:SetSmoothing("OUT")
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(0.90)
    a:SetToAlpha(0.0)
    a:SetDuration(dur or 0.22)
    a:SetSmoothing("OUT")
    ag._trans = tr
    ag:SetScript("OnFinished", function()
        if region.Hide then pcall(region.Hide, region) end
    end)
    ag:SetScript("OnStop", function()
        if region.Hide then pcall(region.Hide, region) end
    end)
    return ag
end

-- 12.x 保密值安全曲线工厂（C_CurveUtil.CreateCurve / CreateColorCurve）
function AK.CreateAlphaCurve(points)
    local cu = _G.C_CurveUtil
    if type(cu) ~= "table" or type(cu.CreateCurve) ~= "function" then
        return nil
    end
    local ok, curve = pcall(cu.CreateCurve)
    if not ok or not curve then return nil end
    if type(points) == "table" and curve.AddPoint then
        for i = 1, #points do
            local pt = points[i]
            pcall(curve.AddPoint, curve, pt[1], pt[2])
        end
    end
    return curve
end

function AK.CreateColorCurve(points)
    local cu = _G.C_CurveUtil
    if type(cu) ~= "table" or type(cu.CreateColorCurve) ~= "function" then
        return nil
    end
    local ok, curve = pcall(cu.CreateColorCurve)
    if not ok or not curve then return nil end
    if type(points) == "table" and curve.AddPoint then
        for i = 1, #points do
            local pt = points[i]
            local col = _G.CreateColor and _G.CreateColor(pt[2], pt[3], pt[4], pt[5] or 1) or nil
            if col then
                pcall(curve.AddPoint, curve, pt[1], col)
            end
        end
    end
    return curve
end

-- 按需启停 OnUpdate 驱动器：stepFn(elapsed) 返回 true 时立即撤除 OnUpdate，零常驻空转
function AK.StartOnDemand(frame, stepFn)
    if not (frame and type(stepFn) == "function") then return end
    frame:SetScript("OnUpdate", function(self, elapsed)
        local done = stepFn(elapsed or 0)
        if done then
            self:SetScript("OnUpdate", nil)
        end
    end)
end

function AK.StopOnDemand(frame)
    if frame and frame.SetScript then
        frame:SetScript("OnUpdate", nil)
    end
end
