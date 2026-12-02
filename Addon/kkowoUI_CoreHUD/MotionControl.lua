----------------------------------------------------------------------
--  kkowoUI — Modules/MotionControl.lua
--  「动效与视觉增强」总控中心：
--    • 一键总开关（关闭时自动无损休眠全部动效子模块，零事件/零 OnUpdate 占用）
--    • 全局圆角半径、全职业渐变风格切换、以及一键恢复默认（带 EUI 确认弹窗）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, pairs, pcall, type, math_floor = ipairs, pairs, pcall, type, math.floor

local MOTION_SUBMODULES = {
    "coreHUD",
    "lowHealthAlert",
    "castbarMotion",
    "swingTimerMotion",
    "actionBarMotion",
    "auraBarSkin",
    "nameplateMotion",
}

-- 接入总开关但不随总开关停用主体功能的模块：总开关/强度变动时仅刷新其动效状态
local FX_CONSUMER_MODULES = {
    "weaponProcs",
    "xpBar",
    "soulstoneAlert",
    "immersiveHUD",
    "damageMeterSkin",
    "modernChrome",
    "buffReminder",
    "combatAlert",
    "lootToast",
    "companionSkin",
}

local mod = F.RegisterModule("motionFX", {
    title = "圆角与动效",
    desc = "统一设置全局圆角半径、职业色渐变风格与条形动效开关，关闭即恢复原样。",
    group = "motion",
    order = 1,
    defaults = {
        enabled         = true,
        gradientStyle   = "bright",   -- "bright" = 职业色→柔白高光 | "dark" = 暗职业基调→亮职业色
        cornerRadius    = 6,          -- 全局圆角半径（0~10px）
        intensity       = "standard", -- "off" | "soft" | "standard"
        smoothBars      = true,       -- 条平滑子开关
        fx_smoothMain   = true,
        fx_trailTune    = true,
        fx_hitFlash     = true,
        fx_castTimer    = true,
        fx_castFinish   = true,
        fx_healPredict  = true,
        fx_targetArrive = true,
        fx_xpSmooth     = true,
        fx_timerBars    = true,
        fx_buttonPress  = true,
        fx_auraFeel     = true,
        fx_fadeCurve    = true,
        fx_plateOutline = true,
        fx_barTexture   = true,
        fx_barFlow      = true,
        fx_panelFade    = true,
        fx_buttonHover  = true,
        fx_procFeedback = true,
    },
})

local function RefreshFXConsumers()
    for _, key in ipairs(FX_CONSUMER_MODULES) do
        local sub = F.Modules.Get(key)
        if sub and sub._active then
            sub:Refresh()
        end
    end
end

local function SyncSubModules()
    local masterOn = mod._active == true
    for _, key in ipairs(MOTION_SUBMODULES) do
        local sub = F.Modules.Get(key)
        if sub then
            if masterOn then
                if sub:IsEnabled() then
                    if not sub._active then
                        sub:Enable()
                    else
                        sub:Refresh()
                    end
                elseif sub._active then
                    sub:Disable()
                end
            else
                if sub._active then
                    sub:Disable()
                end
            end
        end
    end
    RefreshFXConsumers()
end

local function RefreshAllMotion()
    for _, key in ipairs(MOTION_SUBMODULES) do
        local sub = F.Modules.Get(key)
        if sub and sub._active then
            sub:Refresh()
        end
    end
    RefreshFXConsumers()
    local tt = F.Modules.Get("tooltipStyle")
    if tt and tt._active then tt:Refresh() end
end

local function ResetAllMotionDefaults()
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("战斗中无法重置动效默认设置，请脱战后重试。")
        return
    end
    if not (F.db and F.db.modules) then return end
    local keys = { "motionFX" }
    for _, k in ipairs(MOTION_SUBMODULES) do keys[#keys + 1] = k end
    for _, k in ipairs(keys) do
        local sub = F.Modules.Get(k)
        if sub and sub.defaults then
            local old = F.db.modules[k]
            local fresh = F.DeepCopy(sub.defaults)
            if fresh.enabled == nil then
                fresh.enabled = true
            end
            -- defaults 已是最新版本默认值：所有 ^v%d+ 一次性迁移标记保持为 true，避免下次 /reload 重跑旧迁移覆盖用户设置
            for dk, dv in pairs(fresh) do
                if type(dk) == "string" and dk:find("^v%d+") and type(dv) == "boolean" then
                    fresh[dk] = true
                end
            end
            -- saved* 是模块改动 EUI 存档前备份的「用户原值」（如 EUI 姓名板圆角）：重置绝不能丢，
            -- 否则下次会把已被改过的值当成原值，停用后再也还原不回用户自己的设置
            if type(old) == "table" then
                for key, val in pairs(old) do
                    if type(key) == "string" and key:find("^saved") and val ~= nil then
                        fresh[key] = val
                    end
                end
                -- 原地覆写旧表，确保当前打开的设置页缓存的 db 引用即时生效不孤立
                for key in pairs(old) do
                    old[key] = nil
                end
                for key, val in pairs(fresh) do
                    old[key] = val
                end
            else
                F.db.modules[k] = fresh
            end
        end
    end
    -- 清空新增 HUD 自定义拖动坐标并立即归位
    local posKeys = { "CoreHUD", "PetHUD", "TopTargetHUD", "SwingTimerHUD", "CastbarOverlay" }
    if F.DB and F.DB.ClearPosition then
        for _, pk in ipairs(posKeys) do
            F.DB.ClearPosition(pk)
        end
    end
    if F.Mover and F.Mover.ApplyRegistered then
        for _, pk in ipairs(posKeys) do
            F.Mover.ApplyRegistered(pk)
        end
    end
    if mod:IsEnabled() and not mod._active then
        mod:Enable()
    elseif not mod:IsEnabled() and mod._active then
        mod:Disable()
    else
        SyncSubModules()
    end
    RefreshAllMotion()
    if F.EUI and F.EUI.RefreshPage then F.EUI.RefreshPage(true) end
    F.Print("已恢复动效与圆角默认设置。")
end

function mod:OnEnable()
    SyncSubModules()
end

function mod:OnDisable()
    SyncSubModules()
end

function mod:OnThemeChanged()
    RefreshAllMotion()
end

function mod:OnRefresh()
    RefreshAllMotion()
end

function mod:BuildOptions(W, parent, y, enableSlot)
    local db = self:GetDB()
    local _, h

    _, h = W:DualRow(parent, y, enableSlot, {
        type = "dropdown",
        text = "职业渐变风格",
        tooltip = "切换血蓝、施法、挥砍与目标条的职业色渐变基调。",
        values = {
            bright = "通透高光（职业色 → 柔白尾光）",
            dark   = "暗黑沉稳（深暗底色 → 职业亮色）",
        },
        order = { "bright", "dark" },
        getValue = function() return db.gradientStyle or "bright" end,
        setValue = function(v)
            db.gradientStyle = v
            RefreshAllMotion()
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "全局圆角",
        tooltip = "统一调整双翼、施法条、动作条与提示框的圆角弧度。",
        min = 0, max = 10, step = 1,
        getValue = function() return F.PlainNumber(db.cornerRadius, 6) or 6 end,
        setValue = function(v)
            db.cornerRadius = math_floor(v + 0.5)
            RefreshAllMotion()
        end,
    }, {
        type = "labeledButton",
        text = "恢复默认",
        buttonText = "一键重置",
        width = 110,
        tooltip = "重置动效开关、圆角与坐标，不影响 EUI 配置。",
        onClick = function()
            if F.EUI and F.EUI.ShowConfirm then
                F.EUI.ShowConfirm({
                    title = "重置圆角与动效",
                    message = "仅重置「圆角与动效」参数与坐标，不影响 EUI 布局与其它模块。确定继续？",
                    confirmText = "确认恢复",
                    cancelText = "取消",
                    onConfirm = ResetAllMotionDefaults,
                })
            else
                ResetAllMotionDefaults()
            end
        end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "dropdown",
        text = "动效强度",
        tooltip = "调节平滑、闪光与拖尾的整体强度，设为「关」即恢复原样。",
        values = {
            off      = "关（恢复改动前原样）",
            soft     = "柔和（闪光与拖尾更克制）",
            standard = "标准（推荐默认）",
        },
        order = { "off", "soft", "standard" },
        getValue = function() return db.intensity or "standard" end,
        setValue = function(v)
            db.intensity = v
            RefreshAllMotion()
        end,
    }, {
        type = "toggle",
        text = "条平滑过渡",
        tooltip = "开启后血蓝、能量与经验条变化时平滑推进。",
        getValue = function() return db.smoothBars ~= false end,
        setValue = function(v)
            db.smoothBars = v == true
            RefreshAllMotion()
        end,
    })
    y = y - h

    local ST = F.StyleTokens
    local items = ST and ST.FX_ITEMS
    if type(items) == "table" and #items > 0 then
        local function makeSlot(item)
            if not item then return nil end
            local k = item.key
            return {
                type = "toggle",
                text = item.label,
                tooltip = item.tip,
                getValue = function() return db[k] ~= false end,
                setValue = function(v)
                    db[k] = v == true
                    RefreshAllMotion()
                end,
            }
        end
        local i = 1
        while i <= #items do
            local leftSlot = makeSlot(items[i])
            local rightSlot = makeSlot(items[i + 1])
            _, h = W:DualRow(parent, y, leftSlot, rightSlot)
            y = y - h
            i = i + 2
        end
    end

    return y
end
