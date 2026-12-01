----------------------------------------------------------------------
--  kkowoUI_Tooltip — Bridge/Compat.lua
--  MIT 合规内嵌 PrettyTooltip 引擎桥接层：
--    1) 动态计算本插件目录的 Vendor\art\ 贴图路径，兼容改名与打包
--    2) 若玩家目录里仍误开独立版 PrettyTooltip，自动让位避免双重 Hook
----------------------------------------------------------------------
local addonName, ns = ...
local _G = _G

ns._addonName = addonName
ns._artPath = "Interface\\AddOns\\" .. addonName .. "\\Vendor\\art\\"

local function IsSecret(v)
    return type(_G.issecretvalue) == "function" and _G.issecretvalue(v) == true
end

local function IsStandaloneActive()
    local ca = _G.C_AddOns
    local isLoaded = (ca and ca.IsAddOnLoaded) or _G.IsAddOnLoaded
    if type(isLoaded) == "function" then
        local ok, loaded = pcall(isLoaded, "PrettyTooltip")
        if ok and not IsSecret(loaded) and loaded == true then
            return true
        end
    end
    local getState = (ca and ca.GetAddOnEnableState) or _G.GetAddOnEnableState
    if type(getState) == "function" then
        local guid = nil
        if type(_G.UnitGUID) == "function" then
            local okG, g = pcall(_G.UnitGUID, "player")
            if okG and not IsSecret(g) and type(g) == "string" and g ~= "" then
                guid = g
            end
        end
        local ok, state
        if guid then
            ok, state = pcall(getState, "PrettyTooltip", guid)
            if ok and not IsSecret(state) and type(state) == "number" and state > 0 then
                return true
            end
        end
        ok, state = pcall(getState, "PrettyTooltip")
        if ok and not IsSecret(state) and type(state) == "number" and state > 0 then
            return true
        end
    end
    return false
end

if IsStandaloneActive() then
    ns._yielded = true
end
