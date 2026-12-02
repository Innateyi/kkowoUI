----------------------------------------------------------------------
--  kkowoUI — Core/LocaleFix.lua
--  [首位加载] 仅当 DaylightUI.LOCALE == "zhCN" 时，运行时向 DaylightUI.L
--  补齐缺失词条、修正语义误翻与统一中文术语（不修改 DaylightUI 任何源文件）。
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local pairs, type = pairs, type

local LocaleFix = {
    appliedCount = 0,
    active = false,
    entries = {},
}
F.LocaleFix = LocaleFix

function LocaleFix.Apply(dict)
    if type(dict) ~= "table" then
        return 0
    end
    local DUI = _G.DaylightUI
    if type(DUI) ~= "table" or DUI.LOCALE ~= "zhCN" or type(DUI.L) ~= "table" then
        for k, v in pairs(dict) do
            LocaleFix.entries[k] = v
        end
        return 0
    end
    local L = DUI.L
    local n = 0
    for k, v in pairs(dict) do
        LocaleFix.entries[k] = v
        if type(k) == "string" and type(v) == "string" and v ~= "" then
            L[k] = v
            n = n + 1
        end
    end
    LocaleFix.appliedCount = LocaleFix.appliedCount + n
    LocaleFix.active = true
    return n
end

function LocaleFix.Reapply()
    local DUI = _G.DaylightUI
    if type(DUI) ~= "table" or DUI.LOCALE ~= "zhCN" or type(DUI.L) ~= "table" then
        return 0
    end
    local L = DUI.L
    local n = 0
    for k, v in pairs(LocaleFix.entries) do
        if type(k) == "string" and type(v) == "string" and v ~= "" then
            L[k] = v
            n = n + 1
        end
    end
    LocaleFix.appliedCount = n
    LocaleFix.active = n > 0
    return n
end

function LocaleFix.GetStats()
    local total = 0
    for _ in pairs(LocaleFix.entries) do
        total = total + 1
    end
    return {
        active = LocaleFix.active,
        appliedCount = LocaleFix.appliedCount,
        totalEntries = total,
    }
end
