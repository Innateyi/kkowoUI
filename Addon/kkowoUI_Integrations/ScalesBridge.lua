----------------------------------------------------------------------
--  kkowoUI_Integrations — ScalesBridge.lua
--  Scales-kkowo 装备评分 × DaylightUI 背包/银行桥接：
--    • 通过 F.me.Paint("bagslot", ...) 在 DaylightUI 背包与银行格上绘制升级/降级/副天赋箭标
--    • 贴图挂在 API.Attach(slot) 图层且状态保存在弱表，绝不污染受保护物品按钮
--    • 通过 F.me.RegisterSkin("Scales-kkowo", ...) 统一 ScalesFrame / ScalesOptionsFrame 风格
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local pcall, setmetatable, type = pcall, setmetatable, type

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

local ARROW_UP    = "Interface\\AddOns\\Scales-kkowo\\Media\\ArrowUp.tga"
local ARROW_DOWN  = "Interface\\AddOns\\Scales-kkowo\\Media\\ArrowDown.tga"
local ARROW_OTHER = "Interface\\AddOns\\Scales-kkowo\\Media\\ArrowOther.tga"
local FALLBACK_ARROW = F.MEDIA .. "Icons\\ArrowRight.tga"

local arrowTexBySlot = setmetatable({}, { __mode = "k" })
local paintHandle = nil
local skinRegistered = false
local customVerdictProvider = nil

-- 允许外部或测试注入自定义评分函数（返回 "up" | "down" | "other" | nil）
function mod:SetVerdictProvider(fn)
    customVerdictProvider = type(fn) == "function" and fn or nil
end

local function ResolveScalesVerdict(link)
    if type(link) ~= "string" or link == "" then return nil end
    if customVerdictProvider then
        local ok, v = pcall(customVerdictProvider, link)
        if ok and (v == "up" or v == "down" or v == "other") then return v end
        return nil
    end
    -- 自动探测 Scales-kkowo / Scales 公开评分接口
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
    if verdict == "up" then
        tex:SetTexture(ARROW_UP)
        tex:SetVertexColor(0.32, 0.94, 0.50, 1)
        tex:Show()
    elseif verdict == "other" then
        tex:SetTexture(ARROW_OTHER)
        tex:SetVertexColor(1.00, 0.82, 0.28, 1)
        tex:Show()
    elseif verdict == "down" then
        tex:SetTexture(ARROW_DOWN)
        tex:SetVertexColor(0.96, 0.34, 0.38, 1)
        tex:Show()
    else
        tex:Hide()
    end
end

local function PaintBagSlot(slot, _, item)
    if not slot or F.IsForbiddenFrame(slot) then return end
    local db = mod:GetDB()
    if not (mod._active and db.showBagArrows ~= false) then
        local old = arrowTexBySlot[slot]
        if old then old:Hide() end
        return
    end
    local link = type(item) == "table" and F.PlainString(item.link, nil) or nil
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

function mod:OnEnable()
    RegisterScalesSkinOnce()
    if not paintHandle and F.me and type(F.me.Paint) == "function" then
        paintHandle = F.me.Paint("bagslot", PaintBagSlot)
    end
end

function mod:OnDisable()
    if paintHandle then
        local api = F.API()
        if api and type(api.Off) == "function" then
            pcall(api.Off, paintHandle)
        end
        paintHandle = nil
    end
    for _, tex in pairs(arrowTexBySlot) do
        if tex and tex.Hide then pcall(tex.Hide, tex) end
    end
end
