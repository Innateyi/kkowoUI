----------------------------------------------------------------------
--  kkowoUI — Core/LocaleFix.lua
--  [首位加载] 轻量 zhCN 运行时兜底模块：
--    • PR-1 已将完整 120+ 条 zhCN 词条与语义修正合入上游 DaylightUI/Locales/zhCN.lua
--    • 本模块仅作轻量兜底：仅当 DaylightUI.LOCALE == "zhCN" 且上游 DaylightUI.L
--      中 rawget(L, k) == nil（缺失词条）时才补入，绝不重复覆盖上游已有译文；
--      另对旧版未合入 PR-1 的 4 条 "show below, in minutes" 误翻（含"下方"）做条件修正
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local pairs, rawget, type = pairs, rawget, type
local string_find = string.find

local LocaleFix = {
    appliedCount = 0,
    skippedUpstream = 0,
    active = false,
    entries = {},
    appliedKeys = {},
    legacyGuards = {},
}
F.LocaleFix = LocaleFix

-- 返回状态："write"（需写入兜底） | "owned"（此前已由本模块写入） | "upstream"（上游已有译文，跳过） | "invalid"
local function ClassifyEntry(L, k, v)
    if type(k) ~= "string" or type(v) ~= "string" or v == "" then
        return "invalid"
    end
    local existing = rawget(L, k)
    if existing == nil then
        return "write"
    end
    if LocaleFix.appliedKeys[k] and existing == v then
        return "owned"
    end
    local badSub = LocaleFix.legacyGuards[k]
    if badSub and type(existing) == "string" and string_find(existing, badSub, 1, true) then
        return "write"
    end
    return "upstream"
end

function LocaleFix.RegisterLegacyGuards(guards)
    if type(guards) ~= "table" then return end
    for k, badSub in pairs(guards) do
        if type(k) == "string" and type(badSub) == "string" and badSub ~= "" then
            LocaleFix.legacyGuards[k] = badSub
        end
    end
end

local function SyncAll()
    local DUI = _G.DaylightUI
    if type(DUI) ~= "table" or DUI.LOCALE ~= "zhCN" or type(DUI.L) ~= "table" then
        LocaleFix.appliedCount = 0
        LocaleFix.skippedUpstream = 0
        LocaleFix.active = false
        return 0
    end
    local L = DUI.L
    local applied = 0
    local skipped = 0
    for k, v in pairs(LocaleFix.entries) do
        local st = ClassifyEntry(L, k, v)
        if st == "write" then
            L[k] = v
            LocaleFix.appliedKeys[k] = true
            applied = applied + 1
        elseif st == "owned" then
            applied = applied + 1
        elseif st == "upstream" then
            LocaleFix.appliedKeys[k] = nil
            skipped = skipped + 1
        end
    end
    LocaleFix.appliedCount = applied
    LocaleFix.skippedUpstream = skipped
    LocaleFix.active = (applied > 0 or skipped > 0)
    return applied
end

function LocaleFix.Apply(dict)
    if type(dict) ~= "table" then
        return 0
    end
    for k, v in pairs(dict) do
        LocaleFix.entries[k] = v
    end
    return SyncAll()
end

function LocaleFix.Reapply()
    return SyncAll()
end

function LocaleFix.GetStats()
    local total = 0
    for _ in pairs(LocaleFix.entries) do
        total = total + 1
    end
    return {
        active = LocaleFix.active,
        appliedCount = LocaleFix.appliedCount,
        skippedUpstream = LocaleFix.skippedUpstream,
        totalEntries = total,
    }
end
