----------------------------------------------------------------------
--  kkowoUI_Integrations — ScalesBridge.lua
--  Scales-kkowo 装备评分 × DaylightUI 背包/银行桥接（接入 PR-5 _G.ScalesAPI）：
--    • 通过 F.me.Paint("bagslot", ...) 在 DaylightUI 背包与银行格上绘制升级/降级/副天赋箭标
--    • 当 DaylightUI_Bags 的 Baganator.API 兼容层已激活 Scales 原生 "scales_arrow" 角标时自动让路，避免左上角重影双箭头
--    • 直接调用 _G.ScalesAPI.ArrowFor(link) 并安全挂接 _G.ScalesAPI.Refresh 同步重绘
--    • 贴图挂在 API.Attach(slot) 图层且状态保存在弱表，绝不污染受保护物品按钮
--    • 通过 F.me.RegisterSkin("Scales-kkowo", ...) 统一 ScalesFrame / ScalesOptionsFrame 风格
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local pairs, pcall, setmetatable, type = pairs, pcall, setmetatable, type

local mod = F.RegisterModule("scalesBridge", {
    title = "Scales 背包箭标桥接",
    desc = "在 DaylightUI 背包格上叠加 Scales 装备升级/降级/副天赋箭标，并统一 Scales 窗口皮肤。",
    group = "integrations",
    order = 10,
    defaults = {
        enabled = true,
        showBagArrows = true,
        arrowSize = 15,
    },
})

local FALLBACK_ARROW = F.MEDIA .. "Icons\\ArrowRight.tga"

local arrowTexBySlot = setmetatable({}, { __mode = "k" })
local slotInfoBySlot = setmetatable({}, { __mode = "k" })
local paintHandle = nil
local skinRegistered = false
local refreshHooked = false
local customVerdictProvider = nil

local function GetArrowTexturePath(verdict)
    local addon = F.IsAddOnLoaded("Scales-kkowo") and "Scales-kkowo" or "Scales"
    local base = "Interface\\AddOns\\" .. addon .. "\\Media\\"
    if verdict == "up" then
        return base .. "ArrowUp"
    elseif verdict == "other" then
        return base .. "ArrowOther"
    elseif verdict == "down" then
        return base .. "ArrowDown"
    end
    return FALLBACK_ARROW
end

local function IsNativeBaganatorArrowActive()
    local B = _G.Baganator
    local api = type(B) == "table" and B.API
    if type(api) == "table" and type(api.IsCornerWidgetActive) == "function" then
        local ok, active = pcall(api.IsCornerWidgetActive, "scales_arrow")
        if ok and active == true then
            return true
        end
    end
    return false
end

local function HideAllArrows()
    for _, tex in pairs(arrowTexBySlot) do
        if tex and tex.Hide then pcall(tex.Hide, tex) end
    end
end

-- 允许外部或测试注入自定义评分函数（返回 "up" | "down" | "other" | nil）
function mod:SetVerdictProvider(fn)
    customVerdictProvider = type(fn) == "function" and fn or nil
end

function mod:IsYieldingToNativeCornerWidget()
    return (not customVerdictProvider) and IsNativeBaganatorArrowActive()
end

local function ResolveScalesVerdict(link)
    if type(link) ~= "string" or link == "" then return nil end
    if customVerdictProvider then
        local ok, v = pcall(customVerdictProvider, link)
        if ok and (v == "up" or v == "down" or v == "other") then return v end
        return nil
    end
    -- 优先使用 PR-5 暴露的只读 _G.ScalesAPI.ArrowFor，兼容外部 Scales 接口
    local S = _G.ScalesAPI or _G.Scales
    if type(S) == "table" then
        local fn = S.ArrowFor or S.GetVerdict or (S.Compare and S.Compare.Verdict)
        if type(fn) == "function" then
            local ok, v = pcall(fn, link)
            if ok and (v == "up" or v == "down" or v == "other") then
                return v
            end
        end
    end
    return nil
end

local function ApplyArrowVisual(tex, verdict)
    if not tex then return end
    if verdict == "up" or verdict == "other" or verdict == "down" then
        tex:SetTexture(GetArrowTexturePath(verdict))
        -- Scales 原生箭头贴图已自带绿/金/红配色，保持原色避免二次压暗
        tex:SetVertexColor(1, 1, 1, 1)
        tex:Show()
    else
        tex:Hide()
    end
end

local function PaintBagSlot(slot, _, item)
    if not slot or F.IsForbiddenFrame(slot) then return end
    local db = mod:GetDB()
    local link = type(item) == "table" and F.PlainString(item.link, nil) or nil
    local bag = type(item) == "table" and F.PlainNumber(item.bag, nil) or nil
    local slotIdx = type(item) == "table" and F.PlainNumber(item.slot, nil) or nil
    local rec = slotInfoBySlot[slot]
    if not rec then
        rec = {}
        slotInfoBySlot[slot] = rec
    end
    rec.bag = bag
    rec.slot = slotIdx
    rec.link = link

    if not (mod._active and db.showBagArrows ~= false)
        or (not customVerdictProvider and IsNativeBaganatorArrowActive()) then
        local old = arrowTexBySlot[slot]
        if old then old:Hide() end
        return
    end
    local verdict = link and ResolveScalesVerdict(link) or nil
    local tex = arrowTexBySlot[slot]
    if verdict and not tex then
        local api = F.API()
        local host = (api and type(api.Attach) == "function" and api.Attach(slot)) or slot
        tex = host:CreateTexture(nil, "OVERLAY", nil, 7)
        local sz = F.PlainNumber(db.arrowSize, 15) or 15
        tex:SetSize(sz, sz)
        tex:SetPoint("TOPLEFT", host, "TOPLEFT", 1, -1)
        tex:SetTexture(FALLBACK_ARROW)
        arrowTexBySlot[slot] = tex
    end
    if tex then
        ApplyArrowVisual(tex, verdict)
    end
end

local function RepaintTrackedSlots()
    if not mod._active then return 0 end
    if not customVerdictProvider and IsNativeBaganatorArrowActive() then
        HideAllArrows()
        return 0
    end
    local C = _G.C_Container
    local getLink = C and C.GetContainerItemLink
    local updated = 0
    for slot, info in pairs(slotInfoBySlot) do
        if slot and not F.IsForbiddenFrame(slot) and F.SafeIsShown(slot) then
            local link = info.link
            if type(getLink) == "function" and info.bag ~= nil and info.slot ~= nil then
                local okL, live = pcall(getLink, info.bag, info.slot)
                if okL then link = F.PlainString(live, nil) end
            end
            info.link = link
            PaintBagSlot(slot, nil, info)
            updated = updated + 1
        end
    end
    return updated
end

local function OnScalesRefreshed()
    if mod._active then
        RepaintTrackedSlots()
    end
end

local function HookScalesRefreshOnce()
    if refreshHooked then return end
    local S = _G.ScalesAPI
    if type(S) ~= "table" then return end
    if type(S.OnRefresh) == "function" then
        local ok, reg = pcall(S.OnRefresh, OnScalesRefreshed)
        if ok and reg ~= false then
            refreshHooked = true
            return
        end
    end
    if type(S.Refresh) == "function" and type(_G.hooksecurefunc) == "function" then
        refreshHooked = true
        pcall(_G.hooksecurefunc, S, "Refresh", OnScalesRefreshed)
    end
end

local function RegisterScalesSkinOnce()
    if skinRegistered then return end
    if not (F.me and type(F.me.RegisterSkin) == "function") then return end
    skinRegistered = true
    local function skinFn(Kit)
        local main = _G.ScalesFrame
        local opt = _G.ScalesOptionsFrame
        if not main and not opt then return false end
        if main and not F.IsForbiddenFrame(main) then
            if Kit and Kit.Window then pcall(Kit.Window, main) end
            if Kit and Kit.Auto then pcall(Kit.Auto, main) end
        end
        if opt and not F.IsForbiddenFrame(opt) then
            if Kit and Kit.Window then pcall(Kit.Window, opt) end
            if Kit and Kit.Auto then pcall(Kit.Auto, opt) end
        end
        return true
    end
    pcall(F.me.RegisterSkin, "Scales-kkowo", skinFn)
    pcall(F.me.RegisterSkin, "Scales", skinFn)
end

-- 供测试与外部刷新直接调用
function mod:PaintSlot(slot, item)
    PaintBagSlot(slot, nil, item)
    return arrowTexBySlot[slot]
end

function mod:RefreshNow()
    return RepaintTrackedSlots()
end

function mod:OnEnable()
    RegisterScalesSkinOnce()
    HookScalesRefreshOnce()
    if not paintHandle and F.me and type(F.me.Paint) == "function" then
        paintHandle = F.me.Paint("bagslot", PaintBagSlot)
    end
    self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED", function()
        RepaintTrackedSlots()
    end)
    self:RegisterEvent("PLAYER_LOGIN", function()
        HookScalesRefreshOnce()
        RepaintTrackedSlots()
    end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        HookScalesRefreshOnce()
        RepaintTrackedSlots()
    end)
end

function mod:OnDisable()
    if paintHandle then
        local api = F.API()
        if api and type(api.Off) == "function" then
            pcall(api.Off, paintHandle)
        end
        paintHandle = nil
    end
    HideAllArrows()
end
