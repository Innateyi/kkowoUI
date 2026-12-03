----------------------------------------------------------------------
--  kkowoUI_Integrations — PatchAndGuard.lua
--  生态守卫与补丁巡检：
--    • PatchGuard：登录后巡检外置补丁状态（OpenMap 性能补丁 / plugin_zhcn_patch）
--    • DaylightFishing 防冲突：检测到 DaylightFishing 时，
--      通过公开 API me.Override("QoL", "fishClick", false) 临时关闭 DaylightUI 右键钓鱼，
--      绝不直接改写 DaylightUI SavedVariables，停用或卸载时自动还原
--    • 通用安全斜杠命令调度 F.RunSlashCommand
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local table_concat = table.concat
local C_Timer = _G.C_Timer
local InCombatLockdown = _G.InCombatLockdown

local mod = F.RegisterModule("patchAndGuard", {
    title = "补丁巡检与钓鱼防冲突",
    desc = "巡检 OpenMap 与第三方中文补丁状态，并在启用 DaylightFishing 时自动让渡 DaylightUI 右键钓鱼。",
    group = "integrations",
    order = 5,
    defaults = {
        enabled = true,
        patchGuardAlert = true,
        fishingOverride = true,
    },
})

local fishOverrideHandle = nil

----------------------------------------------------------------------
--  1) 通用安全斜杠命令调度（12.x 优先查 hash_SlashCmdList）
----------------------------------------------------------------------
function F.RunSlashCommand(slash, arg)
    if InCombatLockdown and InCombatLockdown() then
        F.Print("|cffe0a24b战斗中无法打开设置，脱战后再试。|r")
        return false
    end
    local target = tostring(slash or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if target == "" then return false end
    if target:sub(1, 1) ~= "/" then target = "/" .. target end
    local targetUpper = target:upper()
    local targetLower = target:lower()

    if type(_G.hash_SlashCmdList) == "table" then
        local hashed = _G.hash_SlashCmdList[targetUpper]
        if type(hashed) == "function" then
            return pcall(hashed, arg or "") == true
        end
    end
    if type(_G.SlashCmdList) == "table" then
        for key, handler in pairs(_G.SlashCmdList) do
            if type(handler) == "function" then
                for i = 1, 16 do
                    local cmd = _G["SLASH_" .. key .. tostring(i)]
                    if not cmd then break end
                    if type(cmd) == "string" and cmd:lower() == targetLower then
                        return pcall(handler, arg or "") == true
                    end
                end
            end
        end
    end
    return false
end

----------------------------------------------------------------------
--  2) PatchGuard：巡检 OpenMap 性能补丁与 plugin_zhcn_patch 签名
----------------------------------------------------------------------
function F.CheckPatches()
    local results = {}
    if F.IsAddOnLoaded("OpenMap") then
        local ok = (type(_G.OPENMAP_KKOWO_PERF_VER) == "number" and _G.OPENMAP_KKOWO_PERF_VER >= 2)
            or (_G.OPENMAP_KKOWO_PINCH_PATCHED == true)
            or (type(_G.OpenMapAPI) == "table" and _G.OpenMapAPI._kkowoPinch == true)
        if _G.OPENMAP_KKOWO_PINCH_PATCHED == false or _G.OPENMAP_KKOWO_PERF_VER == false then
            ok = false
        end
        results[#results + 1] = {
            id = "openmap_perf",
            name = "OpenMap 性能补丁",
            ok = ok,
            hint = "运行 python Tools/apply_patches.py --apply 重打 OpenMap 补丁",
        }
    end
    if F.IsAddOnLoaded("Polestar") then -- kk-allow-polestar-interop: 只读巡检导航补丁标记
        local ps = _G.Polestar -- kk-allow-polestar-interop: 只读巡检导航补丁标记
        local ok = type(ps) == "table" and ps._kkowoNavOpt == true
        results[#results + 1] = {
            id = "polestar_nav_opt", -- kk-allow-polestar-interop: 只读巡检导航补丁标记
            name = "Polestar 导航优化补丁", -- kk-allow-polestar-interop: 只读巡检导航补丁标记
            ok = ok,
            hint = "运行 python Tools/apply_patches.py --apply 重打 Polestar 补丁", -- kk-allow-polestar-interop: 只读巡检导航补丁标记
        }
    end
    local isZh = (_G.GetLocale and _G.GetLocale() == "zhCN")
        or (F.DUI() and F.DUI().LOCALE == "zhCN")
    if isZh then
        if F.IsAddOnLoaded("DaylightFieldKit") then
            local ok = (_G.DAYLIGHT_FIELDKIT_KKOWO_ZHCN ~= nil and _G.DAYLIGHT_FIELDKIT_KKOWO_ZHCN ~= false)
            results[#results + 1] = {
                id = "plugin_zhcn_fieldkit",
                name = "FieldKit 简体中文补丁",
                ok = ok,
                hint = "运行 python Patches/plugin_zhcn_patch.py --apply 补打中文补丁",
            }
        end
        if F.IsAddOnLoaded("DaylightJunkDrop") then
            local ok = (_G.DAYLIGHT_JUNKDROP_KKOWO_ZHCN ~= nil and _G.DAYLIGHT_JUNKDROP_KKOWO_ZHCN ~= false)
            results[#results + 1] = {
                id = "plugin_zhcn_junkdrop",
                name = "JunkDrop 简体中文补丁",
                ok = ok,
                hint = "运行 python Patches/plugin_zhcn_patch.py --apply 补打中文补丁",
            }
        end
        if F.IsAddOnLoaded("DaylightUI_HALO") then
            local ok = (_G.DAYLIGHT_HALO_KKOWO_ZHCN ~= nil and _G.DAYLIGHT_HALO_KKOWO_ZHCN ~= false)
            results[#results + 1] = {
                id = "plugin_zhcn_halo",
                name = "HALO 简体中文加载期补丁",
                ok = ok,
                hint = "运行 python Patches/plugin_zhcn_patch.py --apply 补打中文补丁",
            }
        end
    end
    return results
end

----------------------------------------------------------------------
--  3) DaylightFishing 与 DaylightUI 右键钓鱼防冲突（纯公开 me.Override）
----------------------------------------------------------------------
local function ReleaseFishOverride()
    if fishOverrideHandle then
        local api = F.API()
        if api and type(api.Off) == "function" then
            pcall(api.Off, fishOverrideHandle)
        end
        fishOverrideHandle = nil
    end
end

local function SyncFishingOverride()
    local db = mod:GetDB()
    local hasDF = F.IsAddOnLoaded("DaylightFishing")
    if mod._active and db.fishingOverride ~= false and hasDF then
        if not fishOverrideHandle and F.me and type(F.me.Override) == "function" then
            local ok, handle = pcall(F.me.Override, "QoL", "fishClick", false)
            if ok and handle then
                fishOverrideHandle = handle
            end
        end
    else
        ReleaseFishOverride()
    end
end

function mod:SyncFishingOverride()
    SyncFishingOverride()
    return fishOverrideHandle ~= nil
end

function mod:HasFishOverride()
    return fishOverrideHandle ~= nil
end

function mod:OnEnable()
    SyncFishingOverride()
    self:RegisterEvent("ADDON_LOADED", function(_, _, addonName)
        local n = F.PlainString(addonName, "")
        if n == "DaylightFishing" then
            SyncFishingOverride()
        end
    end)
    if C_Timer and C_Timer.After then
        C_Timer.After(4.5, function()
            if not (mod._active and mod:GetDB().patchGuardAlert ~= false) then return end
            local missing = {}
            for _, p in ipairs(F.CheckPatches()) do
                if not p.ok then missing[#missing + 1] = p.name end
            end
            if #missing > 0 then
                F.Print("|cffffb84d以下外置补丁可能被更新覆盖|r：" .. table_concat(missing, "、")
                    .. "；退出游戏后运行 python Tools/apply_patches.py --apply 恢复。")
            end
        end)
    end
end

function mod:OnDisable()
    ReleaseFishOverride()
end
