----------------------------------------------------------------------
--  kkowoUI_Integrations — CooldownPresets.lua
--  职业一键冷却预设（通过 DaylightUI PR-3 公开 API me.AddCooldownPreset 接入）：
--    • 向 /cdm 布局编辑器与「冷却布局 > 配置文件 > 预设」下拉菜单注册 9 职业预设
--    • 玩家点击并二次确认后新建独立配置，永不覆盖玩家已自定义的冷却布局
--    • 仅使用公开 API，绝不访问 DaylightUI 任何内部 ns 表
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pcall, type = ipairs, pcall, type
local string_lower = string.lower

local mod = F.RegisterModule("cdPresets", {
    title = "CDM 职业冷却预设",
    desc = "向 DaylightUI /cdm 布局编辑器的「预设」菜单注册 9 职业一键冷却条预设（就绪隐藏，冷却时显示，导入不覆盖现有布局）。",
    group = "integrations",
    order = 15,
    defaults = {
        enabled = true,
    },
})

local CLASS_ORDER = {
    { token = "HUNTER",  zh = "猎人" },
    { token = "WARRIOR", zh = "战士" },
    { token = "ROGUE",   zh = "潜行者" },
    { token = "MAGE",    zh = "法师" },
    { token = "PRIEST",  zh = "牧师" },
    { token = "PALADIN", zh = "圣骑士" },
    { token = "SHAMAN",  zh = "萨满祭司" },
    { token = "WARLOCK", zh = "术士" },
    { token = "DRUID",   zh = "德鲁伊" },
}

local registeredKeys = {}
local registeredCount = 0

local function RegisterAllPresets()
    if not (F.me and type(F.me.AddCooldownPreset) == "function") then
        return 0
    end
    local bank = F.CooldownPresets
    if type(bank) ~= "table" then return 0 end

    local count = 0
    for _, cls in ipairs(CLASS_ORDER) do
        local list = bank[cls.token]
        if type(list) == "table" and #list > 0 then
            local key = "cdm_" .. string_lower(cls.token)
            local ok, added = pcall(F.me.AddCooldownPreset, key, {
                class = cls.token,
                label = "kkowoUI " .. cls.zh .. "冷却条",
                desc = "《魔兽世界：无限》" .. cls.zh .. "常用循环/爆发/保命/打断冷却条（就绪自动隐藏，导入新建配置不覆盖当前布局）。",
                data = {
                    shape = "bar",
                    onReady = "hide",
                    width = 220,
                    height = 20,
                    spacing = 2,
                    entries = list,
                },
            })
            if ok and added == true then
                registeredKeys[cls.token] = "kkowoUI:" .. key
                count = count + 1
            end
        end
    end
    registeredCount = count
    return count
end

function mod:GetRegisteredCount()
    return registeredCount
end

function mod:GetRegisteredKey(classToken)
    return registeredKeys[classToken]
end

function mod:OnEnable()
    RegisterAllPresets()
end

function mod:OnDisable()
    -- 已注册至 /cdm 菜单的预设仅在玩家主动点选确认后导入，停用不触碰已导入配置
end
