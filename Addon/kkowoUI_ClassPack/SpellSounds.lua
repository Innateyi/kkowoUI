----------------------------------------------------------------------
--  kkowoUI_ClassPack — SpellSounds.lua
--  猎人技能自定义音效（弓/弩/枪自动识别、职业过滤、急速射击脱战自动停播）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, type = ipairs, pairs, pcall, type
local GetTime = _G.GetTime

local mod = F.RegisterModule("spellSounds", {
    title = "猎人技能音效",
    desc = "为射击、陷阱、手雷等技能播放自定义音效，自动按远程装备切换枪械或弓弩。",
    group = "class",
    order = 20,
    defaults = {
        enabled = true,
        hunterOnly = true,
        stopLongOnOOC = true,
        weaponMode = "auto", -- "auto" | "gun" | "bow"
        channel = "Dialog",
        off = {},
    },
})

local MEDIA = F.MEDIA .. "SpellSounds\\"

local ENTRIES = {
    { key = "autoshot",  spell = "自动射击", sound = "98K 换弹",      file = "autoshot.mp3",  dur = 1.9,  bowSound = "重弦猎弓",   bowFile = "bow_autoshot.wav",  bowDur = 0.54, names = { "自动射击" } },
    { key = "arcane",    spell = "奥术射击", sound = "M24 消音",      file = "arcane.mp3",    dur = 1.6,  bowSound = "奥术磁轨弓", bowFile = "bow_arcane.wav",    bowDur = 0.94, names = { "奥术射击" } },
    { key = "multishot", spell = "多重射击", sound = "喷子退壳",      file = "multishot.mp3", dur = 1.2,  bowSound = "重弩三连射", bowFile = "bow_multishot.wav", bowDur = 0.87, names = { "多重射击" } },
    { key = "aimed",     spell = "瞄准射击", sound = "AWM",           file = "aimed.mp3",     dur = 1.9,  bowSound = "百磅重战弓", bowFile = "bow_aimed.wav",     bowDur = 1.14, names = { "瞄准射击" } },
    { key = "volley",    spell = "乱射",     sound = "加特林",        file = "volley.mp3",    dur = 6.0,  bowSound = "战阵箭雨",   bowFile = "bow_volley.wav",    bowDur = 6.0,  names = { "乱射" }, channel = true },
    { key = "sniper",    spell = "狙击射击", sound = "巴雷特",        file = "sniper.mp3",    dur = 1.3,  bowSound = "猎龙重弩",   bowFile = "bow_sniper.wav",    bowDur = 1.20, names = { "狙击射击", "狙击" } },
    { key = "grenade",   spell = "工程手雷", sound = "小心手雷",      file = "grenade.mp3",   dur = 1.4,  patterns = { "手雷", "手榴弹", "炸弹", "炸药" }, noCraft = true },
    { key = "trap",      spell = "各类陷阱", sound = "炸弹已布设",    file = "trap.mp3",      dur = 1.5,  patterns = { "陷阱$" } },
    { key = "rapidfire", spell = "急速射击", sound = "战歌（15 秒）", file = "rapidfire.mp3", dur = 15.0, names = { "急速射击" }, longBGM = true },
    { key = "raptor",    spell = "猛禽一击", sound = "传奇攻杀",      file = "raptor.mp3",    dur = 0.6,  names = { "猛禽一击" } },
}

local playing = {}
local spellCache = {}
local equippedRangedKind = nil

local function DetectRangedWeaponKind()
    local slot = _G.INVSLOT_RANGED or 18
    local itemID = _G.GetInventoryItemID and F.PlainNumber(_G.GetInventoryItemID("player", slot), nil) or nil
    if not itemID then
        return "gun"
    end
    local getInstant = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if type(getInstant) == "function" then
        local ok, _, _, subType, _, _, classID, subClassID = pcall(getInstant, itemID)
        if ok then
            local cid = F.PlainNumber(classID, nil)
            local scid = F.PlainNumber(subClassID, nil)
            if cid == 2 then
                if scid == 2 or scid == 18 then
                    return "bow"
                elseif scid == 3 then
                    return "gun"
                end
            end
            local st = F.PlainString(subType, nil)
            if st then
                local low = st:lower()
                if st:find("弓") or st:find("弩") or low:find("bow") then
                    return "bow"
                elseif st:find("枪") or low:find("gun") then
                    return "gun"
                end
            end
        end
    end
    return "gun"
end

local function RefreshEquippedWeapon()
    equippedRangedKind = DetectRangedWeaponKind()
end

local function GetActiveWeaponKind()
    local mode = mod:GetDB().weaponMode or "auto"
    if mode == "bow" then return "bow" end
    if mode == "gun" then return "gun" end
    if not equippedRangedKind then
        RefreshEquippedWeapon()
    end
    return equippedRangedKind or "gun"
end

local function ResolveEntrySound(e, forcedKind)
    local kind = forcedKind or GetActiveWeaponKind()
    if kind == "bow" and e.bowFile then
        return e.bowFile, e.bowDur or e.dur, e.bowSound or e.sound
    end
    return e.file, e.dur, e.sound
end

local function StopEntry(key, fade)
    local p = playing[key]
    if not p then return end
    playing[key] = nil
    if p.handle and _G.StopSound and GetTime() < (p.endsAt or 0) then
        pcall(_G.StopSound, p.handle, fade or 0)
    end
end

local function StopAll(fade)
    for k in pairs(playing) do
        StopEntry(k, fade or 200)
    end
end

local function PlayEntry(e, forcedKind)
    StopEntry(e.key, 0)
    local db = mod:GetDB()
    local chan = db.channel or "Dialog"
    local file, dur = ResolveEntrySound(e, forcedKind)
    if _G.PlaySoundFile and file then
        local ok, willPlay, handle = pcall(_G.PlaySoundFile, MEDIA .. file, chan)
        if ok and willPlay then
            playing[e.key] = { handle = handle, endsAt = GetTime() + dur, longBGM = e.longBGM, channel = e.channel }
        end
    end
end

local function ResolveSpellName(id)
    local name
    if _G.C_Spell and _G.C_Spell.GetSpellName then
        local ok, n = pcall(_G.C_Spell.GetSpellName, id)
        if ok then name = n end
    end
    if name == nil and _G.GetSpellInfo then
        local ok, n = pcall(_G.GetSpellInfo, id)
        if ok then name = n end
    end
    return F.PlainString(name, nil)
end

local function MatchName(name)
    for _, e in ipairs(ENTRIES) do
        if e.names then
            for _, n in ipairs(e.names) do
                if name == n then return e end
            end
        end
        if e.patterns then
            for _, pat in ipairs(e.patterns) do
                if name:find(pat) then return e end
            end
        end
    end
    return nil
end

local function EntryForSpell(spellID)
    spellID = F.PlainNumber(spellID, nil)
    if not spellID then return nil end
    local hit = spellCache[spellID]
    if hit == nil then
        local name = ResolveSpellName(spellID)
        if not name or name == "" then return nil end
        hit = MatchName(name) or false
        spellCache[spellID] = hit
    end
    return hit or nil
end

local function IsCraftingOpen()
    for _, n in ipairs({ "TradeSkillFrame", "ProfessionsFrame", "DaylightUICraft" }) do
        local f = _G[n]
        if f and F.SafeIsShown(f) then
            return true
        end
    end
    return false
end

local function ShouldRunForClass()
    local db = mod:GetDB()
    if db.hunterOnly ~= false and F.GetPlayerClass() ~= "HUNTER" then
        return false
    end
    return true
end

function mod:GetActiveWeaponKind()
    return GetActiveWeaponKind()
end

function mod:RefreshWeaponKind()
    RefreshEquippedWeapon()
    return equippedRangedKind
end

function mod:TestSound(key, forcedKind)
    for _, e in ipairs(ENTRIES) do
        if e.key == key then
            PlayEntry(e, forcedKind)
            return true
        end
    end
    return false
end

function mod:StopAll()
    StopAll(150)
end

function mod:OnSpellEvent(event, _, _, spellID)
    if event == "PLAYER_DEAD" then
        StopAll(150)
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        if self:GetDB().stopLongOnOOC ~= false then
            for k, p in pairs(playing) do
                if p.longBGM then
                    StopEntry(k, 400)
                end
            end
        end
        return
    end
    if not ShouldRunForClass() then return end
    if event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        local e = EntryForSpell(spellID)
        if e and e.channel then
            StopEntry(e.key, 300)
        else
            for k, p in pairs(playing) do
                if p.channel then StopEntry(k, 300) end
            end
        end
        return
    end
    local e = EntryForSpell(spellID)
    local offTbl = self:GetDB().off
    if not e or (type(offTbl) == "table" and offTbl[e.key] == true) then
        return
    end
    if event == "UNIT_SPELLCAST_CHANNEL_START" then
        if e.channel then PlayEntry(e) end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if e.channel then return end
        if e.noCraft and IsCraftingOpen() then return end
        PlayEntry(e)
    end
end

function mod:OnEnable()
    RefreshEquippedWeapon()
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", self.OnSpellEvent)
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player", self.OnSpellEvent)
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player", self.OnSpellEvent)
    self:RegisterEvent("PLAYER_DEAD", self.OnSpellEvent)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", self.OnSpellEvent)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", RefreshEquippedWeapon)
    self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED", function(_, _, slot)
        local rangedSlot = _G.INVSLOT_RANGED or 18
        if slot == nil or slot == rangedSlot then
            RefreshEquippedWeapon()
        end
    end)
end

function mod:OnDisable()
    StopAll(150)
end
