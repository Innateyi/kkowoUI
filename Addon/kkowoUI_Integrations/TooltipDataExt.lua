----------------------------------------------------------------------
--  kkowoUI_Integrations — TooltipDataExt.lua
--  DaylightUI 鼠标提示数据扩展（纯公开 me.AddTooltipLines，兼容 Rich 与 Simple 样式）
--  数据表源自 PrettyTooltip（MIT License, Copyright (c) 2026 FallenShard），
--  详见 Data/TooltipExt/PrettyTooltip_LICENSE.txt。
--  三项独立开关（按决策补充 §2.3 顺序实现）：
--    1. disenchant（默认开）       ：装备分解产物、概率与 DaylightUI.AuctionPrices 期望估值
--    2. gatheringDrops（默认开）   ：采药/采矿/剥皮产物掉落（不重复显示采集所需技能，由 DUI 原生显示）
--    3. spellCoefficients（默认关）：法术强度/治疗强度加成系数与实时数值（术士/牧师/圣骑士实用）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_max, pairs, pcall, tonumber, tostring, type =
    ipairs, math.floor, math.max, pairs, pcall, tonumber, tostring, type
local string_format = string.format
local table_concat = table.concat

local TT = F.TooltipExt or {}
F.TooltipExt = TT

local mod = F.RegisterModule("tooltipDataExt", {
    title = "鼠标提示数据扩展",
    desc = "在 DaylightUI 提示卡中补充装备分解产物、采集/剥皮掉落以及可选法术强度系数。",
    group = "integrations",
    order = 30,
    defaults = {
        enabled = true,
        disenchant = true,         -- 1) 分解产物（默认开）
        gatheringDrops = true,     -- 2) 采集/剥皮掉落（默认开，绝不重复显示技能要求）
        spellCoefficients = false, -- 3) 法术强度系数（默认关，实验性）
    },
})

local handles = {}

local COL_DE    = { 0.72, 0.56, 1.00 }
local COL_NODE  = { 0.42, 0.88, 0.62 }
local COL_SKIN  = { 0.94, 0.74, 0.42 }
local COL_SPELL = { 0.44, 0.82, 0.98 }
local COL_HEAL  = { 0.42, 0.92, 0.56 }

local SCHOOL_INDEX = { Holy = 2, Fire = 3, Nature = 4, Frost = 5, Shadow = 6, Arcane = 7 }

local function LocalItemName(itemID, fallback)
    if itemID and _G.C_Item and _G.C_Item.GetItemNameByID then
        local ok, n = pcall(_G.C_Item.GetItemNameByID, itemID)
        n = ok and F.PlainString(n, nil) or nil
        if n and n ~= "" then return n end
    end
    if itemID and _G.GetItemInfo then
        local ok, n = pcall(_G.GetItemInfo, itemID)
        n = ok and F.PlainString(n, nil) or nil
        if n and n ~= "" then return n end
    end
    return fallback or ("物品 #" .. tostring(itemID))
end

local function LocalItemIcon(itemID)
    if itemID and _G.C_Item and _G.C_Item.GetItemIconByID then
        local ok, ic = pcall(_G.C_Item.GetItemIconByID, itemID)
        if ok and not F.IsSecret(ic) and ic then return ic end
    end
    return nil
end

local function FormatCountRange(lo, hi)
    if not lo then return "" end
    if not hi or hi == lo then
        return lo > 1 and ("×" .. tostring(lo)) or ""
    end
    return string_format("×%d-%d", lo, hi)
end

local function FormatChance(pct)
    if type(pct) ~= "number" then return "" end
    if pct == math_floor(pct) then
        return string_format("%d%%", pct)
    end
    return string_format("%.1f%%", pct)
end

local function AddRow(lines, left, right, color)
    if not lines then return end
    if type(lines.Row) == "function" then
        lines.Row(left, right, color)
    elseif type(lines.Line) == "function" then
        lines.Line(left, right, color)
    end
end

local function AddSection(lines, title)
    if not lines then return end
    if type(lines.Section) == "function" then
        lines.Section(title)
    elseif type(lines.Hint) == "function" then
        lines.Hint(title)
    end
end

----------------------------------------------------------------------
--  1) 分解产物（默认开）— "item"
----------------------------------------------------------------------
local DE_GAME_ADAPTER = {
    skill = function() return nil end,
    itemName = function(id) return LocalItemName(id, nil) end,
    itemIcon = function(id) return LocalItemIcon(id) end,
    auctionPrice = function(id) return F.GetAuctionPrice(id) end,
}

local function QueryDisenchantInfo(itemID, link)
    if type(TT.disenchantFor) ~= "function" then return nil end
    local target = link or itemID
    if not target then return nil end
    local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if type(getInfo) ~= "function" then return nil end
    local ok, _, _, quality, itemLevel, _, _, _, _, equipLoc, _, _, classID = pcall(getInfo, target)
    if not ok then return nil end
    quality = F.PlainNumber(quality, nil)
    itemLevel = F.PlainNumber(itemLevel, nil)
    equipLoc = F.PlainString(equipLoc, nil)
    classID = F.PlainNumber(classID, nil)
    if not (quality and itemLevel and classID) then return nil end
    local idNum = F.PlainNumber(itemID, nil)
        or (type(link) == "string" and tonumber(link:match("item:(%d+)")))
    return TT.disenchantFor(classID, quality, itemLevel, equipLoc, idNum, DE_GAME_ADAPTER)
end

local function AppendDisenchantLines(lines, data)
    if not (mod._active and mod:GetDB().disenchant ~= false) then return end
    if type(data) ~= "table" then return end
    local info = QueryDisenchantInfo(data.itemID, data.link)
    if not (info and type(info.rows) == "table" and #info.rows > 0) then return end

    AddSection(lines, string_format("分解产物（附魔 %d）", info.skill or 1))
    for _, r in ipairs(info.rows) do
        local cntStr = FormatCountRange(r.count and r.count[1], r.count and r.count[2])
        local label = LocalItemName(r.id, r.name) .. (cntStr ~= "" and (" " .. cntStr) or "")
        AddRow(lines, label, FormatChance(r.chance), COL_DE)
    end
    if info.value and info.value > 0 then
        AddRow(lines, "分解期望价值", F.FormatMoney(info.value), { 0.98, 0.84, 0.42 })
    end
end

----------------------------------------------------------------------
--  2) 采集掉落（默认开：矿脉/草药 "world" + 剥皮 "unit"，绝不重复技能要求）
----------------------------------------------------------------------
local function LookupNodeDrops(rawName)
    rawName = F.PlainString(rawName, nil)
    if not (rawName and rawName ~= "" and type(TT.nodeLoot) == "table") then return nil end
    local canonical = rawName
    if type(TT.nodeNames) == "table" and TT.nodeNames[rawName] then
        canonical = TT.nodeNames[rawName]
    end
    local entry = TT.nodeLoot[canonical] or TT.nodeLoot[rawName]
    return entry, canonical
end

local function IsRecipesGatherTipsOn()
    local api = F.API()
    if api and type(api.GetSetting) == "function" then
        local ok, v = pcall(api.GetSetting, "DaylightRecipes", "gatherTips")
        if ok and not F.IsSecret(v) and v == false then
            return false
        end
    end
    return true
end

local function AppendWorldNodeLines(lines, data)
    if not (mod._active and mod:GetDB().gatheringDrops ~= false) then return end
    if F.IsPluginActive and F.IsPluginActive("DaylightRecipes", IsRecipesGatherTipsOn) then return end
    if type(data) ~= "table" then return end
    local entry = LookupNodeDrops(data.name)
    if type(entry) ~= "table" or #entry == 0 then return end

    -- 注意：DaylightUI_Tooltip/Rich/World.lua 已原生显示所需采集技能等级与进度条，
    -- 这里严格只补充「采集产出与掉落概率」，绝不重复显示技能要求。
    local taps = entry.taps
    local header = "采集掉落"
    if type(taps) == "table" and taps[2] and taps[2] > 1 then
        header = string_format("采集掉落（可采 %d-%d 次）", taps[1] or 1, taps[2])
    end
    AddSection(lines, header)
    local maxShow = #entry > 5 and 5 or #entry
    for i = 1, maxShow do
        local d = entry[i]
        local itemName = LocalItemName(d[1], d[2])
        local cntStr = FormatCountRange(d[4], d[5])
        local label = itemName .. (cntStr ~= "" and (" " .. cntStr) or "")
        AddRow(lines, label, FormatChance(d[3]), COL_NODE)
    end
end

local function AppendUnitSkinningLines(lines, data)
    if not (mod._active and mod:GetDB().gatheringDrops ~= false) then return end
    if F.IsPluginActive and F.IsPluginActive("DaylightRecipes", IsRecipesGatherTipsOn) then return end
    if type(data) ~= "table" or type(TT.skinningLoot) ~= "function" then return end
    local unit = F.PlainString(data.unit, nil)
    if not unit or unit == "" then return end
    if _G.UnitIsPlayer then
        local okP, isP = pcall(_G.UnitIsPlayer, unit)
        if okP and not F.IsSecret(isP) and isP == true then return end
    end
    if not _G.UnitGUID then return end
    local okG, rawGuid = pcall(_G.UnitGUID, unit)
    local guid = okG and F.PlainString(rawGuid, nil) or nil
    local npcId = guid and tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")) or nil
    if not npcId then return end
    local drops = TT.skinningLoot(npcId)
    if type(drops) ~= "table" or #drops == 0 then return end

    AddSection(lines, "剥皮产出")
    local maxShow = #drops > 4 and 4 or #drops
    for i = 1, maxShow do
        local d = drops[i]
        local itemName = LocalItemName(d[1], d[2])
        local cntStr = FormatCountRange(d[4], d[5])
        local label = itemName .. (cntStr ~= "" and (" " .. cntStr) or "")
        AddRow(lines, label, FormatChance(d[3]), COL_SKIN)
    end
end

----------------------------------------------------------------------
--  3) 法术强度系数（默认关，实验性）— "spell"
----------------------------------------------------------------------
local function ResolvePartValue(val)
    while type(val) == "table" do
        local kind, id = val[1], val[2]
        local idx = 0
        if kind == "s" and type(_G.IsPlayerSpell) == "function" then
            local ok, k = pcall(_G.IsPlayerSpell, id)
            if ok and not F.IsSecret(k) and k == true then idx = 1 end
        elseif (kind == "a" or kind == "p") and _G.C_UnitAuras and _G.C_UnitAuras.GetUnitAuraBySpellID then
            local ok, a = pcall(_G.C_UnitAuras.GetUnitAuraBySpellID, "player", id)
            if ok and not F.IsSecret(a) and a ~= nil then idx = 1 end
        end
        val = val[3 + idx]
    end
    return type(val) == "number" and val or nil
end

local function PlayerBonusPower(school, isHealing)
    if isHealing then
        if type(_G.GetSpellBonusHealing) == "function" then
            local ok, v = pcall(_G.GetSpellBonusHealing)
            if ok then return F.PlainNumber(v, 0) or 0 end
        end
        return 0
    end
    local idx = school and SCHOOL_INDEX[school]
    if idx and type(_G.GetSpellBonusDamage) == "function" then
        local ok, v = pcall(_G.GetSpellBonusDamage, idx)
        if ok then return F.PlainNumber(v, 0) or 0 end
    end
    return 0
end

local function AppendSpellCoefficientLines(lines, data)
    if not (mod._active and mod:GetDB().spellCoefficients == true) then return end
    if type(data) ~= "table" or type(TT.spellParts) ~= "table" then return end
    local spellID = F.PlainNumber(data.spellID, nil)
    if not spellID then return end
    local entry = TT.spellParts[spellID]
    if type(entry) ~= "table" then return end

    local spellName = (_G.C_Spell and _G.C_Spell.GetSpellName and F.PlainString(_G.C_Spell.GetSpellName(spellID), nil)) or nil
    local school = type(TT.spellSchool) == "function" and TT.spellSchool(spellName, spellID) or nil

    local rows = {}
    for i = 3, #entry do
        local p = entry[i]
        if type(p) == "table" and p[1] ~= "weapon" then
            local isHeal = p.heal ~= nil
            local share = ResolvePartValue(isHeal and p.heal or p.sp)
            if share and share > 0 then
                local power = PlayerBonusPower(p.school or school, isHeal)
                local bonus = math_floor(power * share + 1e-6)
                local kindLabel
                if isHeal then
                    kindLabel = (p.ticks or p.perTick) and "持续治疗加成" or "治疗加成系数"
                else
                    kindLabel = (p.ticks or p.perTick) and "持续法伤系数" or "法伤加成系数"
                end
                local pctText = string_format("%.1f%%", share * 100)
                local valText = bonus > 0 and string_format("%s  (+%d)", pctText, bonus) or pctText
                rows[#rows + 1] = { left = kindLabel, right = valText, color = isHeal and COL_HEAL or COL_SPELL }
            end
        end
    end
    if #rows == 0 then return end
    AddSection(lines, "法术强度系数")
    for _, r in ipairs(rows) do
        AddRow(lines, r.left, r.right, r.color)
    end
end

-- 供单测与外部直接调用验证
mod.QueryDisenchantInfo = QueryDisenchantInfo
mod.LookupNodeDrops = LookupNodeDrops
mod.AppendDisenchantLines = AppendDisenchantLines
mod.AppendWorldNodeLines = AppendWorldNodeLines
mod.AppendUnitSkinningLines = AppendUnitSkinningLines
mod.AppendSpellCoefficientLines = AppendSpellCoefficientLines

function mod:OnEnable()
    if #handles > 0 then return end
    if not (F.me and type(F.me.AddTooltipLines) == "function") then return end
    handles[#handles + 1] = F.me.AddTooltipLines("item", AppendDisenchantLines)
    handles[#handles + 1] = F.me.AddTooltipLines("world", AppendWorldNodeLines)
    handles[#handles + 1] = F.me.AddTooltipLines("unit", AppendUnitSkinningLines)
    handles[#handles + 1] = F.me.AddTooltipLines("spell", AppendSpellCoefficientLines)
end

function mod:OnDisable()
    local api = F.API()
    for i = #handles, 1, -1 do
        local h = handles[i]
        handles[i] = nil
        if api and type(api.Off) == "function" then pcall(api.Off, h) end
    end
end
