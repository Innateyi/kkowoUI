----------------------------------------------------------------------
--  kkowoUI — QoL/PolishAndAudio.lua
--  体验细节打磨与静音套件（完全脱离旧框架，仅调用暴雪官方 API 与 DaylightUI.API）：
--    1) 经典 8 大种族攻击喊声静音 + 拉弓吱嘎声静音（8 轮计数归零，关闭立即还原）
--    2) 职业训练师 & 猎人「训练野兽」(Enum.TrainerType.Pet) 零污染 C-API 智能过滤
--    3) 鸿蒙字体全界面防顶部裁切 + GossipFrame / 任务对话防文字重叠
--    4) 无限服「世界刷新」倒计时横幅去重美化与 Shift+左键记忆拖动
--    5) 战斗飘字智能分级（受伤放大 / 经验缩小；伤害数字字体交由 DaylightUI 原生接管）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, math_abs, math_floor, math_max, math_min, next, pcall, setmetatable, tostring, type =
    ipairs, pairs, math.abs, math.floor, math.max, math.min, next, pcall, setmetatable, tostring, type
local string_format = string.format
local table_sort = table.sort
local CreateFrame = CreateFrame
local C_Timer = C_Timer

local mod = F.RegisterModule("polishAndAudio", {
    title = "静音、训练师与字形打磨",
    desc = "攻击/拉弓静音、猎人野兽训练师零污染过滤、鸿蒙字防裁切、世界刷新条美化与战斗飘字分级。",
    group = "qol",
    order = 65,
    defaults = {
        enabled = true,
        muteHitGroan = true,
        muteBowPull = false,
        trainerHideUsed = true,
        trainerHideUnavailable = true,
        harmonyFontGuard = true,
        skinWorldRefresh = true,
        smartCombatText = true,
        worldTextScale = 1.00,
        damageArcMode = "keep",
        incomingDamageSize = 34,
        combatXPSize = 15,
    },
})

----------------------------------------------------------------------
--  1. 攻击喊声与拉弓声静音（经典 8 大种族全量 FileDataID + EmoteSounds 总闸）
----------------------------------------------------------------------
local ATTACK_GRUNT_IDS = {
    Human_2    = { 542370, 542373, 542374, 951346, 951348, 951350, 951352, 951354, 951356, 951358, 1343322, 1343323, 1343324, 1343325, 1343326, 1343327, 1343328, 1343329, 1343330, 1343331, 1343332, 1343333, 1343334, 1343335, 1343336, 1343337, 1343338, 1343339, 1343340, 1343341, 1343342, 1343343, 1343344, 1343345, 1343346, 1343347, 1343348, 1343349, 1343350 },
    Human_3    = { 542360, 542361, 542362, 542368, 951308, 951310, 951312, 951314, 951316, 951318, 1343353, 1343354, 1343355, 1343356, 1343357, 1343358, 1343359, 1343360, 1343361, 1343362, 1343363, 1343364, 1343365, 1343366, 1343367, 1343368, 1343369, 1343370, 1343371, 1343372, 1343373, 1343374, 1343375, 1343376, 1343377, 1343378, 1343379, 1343380, 1343381, 1343382, 1343383, 1343384, 1343385 },
    Dwarf_2    = { 542323, 542326, 542330, 542331, 951190, 951192, 951194, 951196, 951198, 951200, 1512838, 1512839, 1512840, 1512841, 1512842, 1512843, 1512844, 1512845, 1512846, 1512847, 1512848, 1512849, 1512850, 1512851, 1512852 },
    Dwarf_3    = { 542310, 542315, 542316, 542318, 951142, 951144, 951146, 951148, 951150, 951152, 1512949, 1512950, 1512951, 1512952, 1512953, 1512954, 1512955, 1512956, 1512957, 1512958, 1512959, 1512960, 1512961, 1512962, 1512963 },
    NightElf_2 = { 542397, 542400, 542403, 542404, 951434, 951436, 951438, 951440, 951442, 951444 },
    NightElf_3 = { 542381, 542382, 542383, 542384, 951396, 951398, 951400, 951402, 951404, 951406 },
    Gnome_2    = { 542345, 542351, 542352, 542356, 951264, 951266, 951268, 951270, 951272, 951274, 1512976, 1512977, 1512978, 1512979, 1512980, 1512981, 1512982, 1512983, 1512984, 1512985, 1512986, 1512987, 1512988, 1512989, 1512990 },
    Gnome_3    = { 542334, 542335, 542336, 542339, 951228, 951230, 951232, 951234, 951236, 951238 },
    Orc_2      = { 542418, 542420, 542426, 951510, 951512, 951514, 951516, 951518, 951520 },
    Orc_3      = { 542405, 542406, 542415, 542416, 951480, 951482, 951484, 951486, 951488 },
    Scourge_2  = { 542488, 542492, 542493, 542495, 951764, 951766, 951768, 951770, 1383684, 1383685, 1383686, 1383687, 1383688, 1383689, 1383690, 1383691, 1383692, 1383693, 1383694, 1383695, 1383696, 1383697, 1383698, 1383699, 1383700, 1383701, 1383702, 1383703, 1383704, 1383705, 1383706, 1383707, 1383708, 1383709, 1383710, 1383711, 1383712, 1383713, 1383714, 1387401 },
    Scourge_3  = { 542481, 542482, 542485, 542486, 951720, 951722, 951724, 951726, 951728, 951730 },
    Tauren_2   = { 542442, 542443, 542445, 542446, 951596, 951598, 951600, 951602, 951604, 951606, 1502087, 1502088, 1502089, 1502090, 1502091, 1502092, 1502093, 1502094, 1502095, 1502096, 1502097, 1502098, 1502099, 1502100, 1502101, 1502102, 1502103, 1502104, 1502105 },
    Tauren_3   = { 542430, 542433, 542434, 542437, 951552, 951554, 951556, 951558, 951560, 951562 },
    Troll_2    = { 542466, 542467, 542468, 542471, 951686, 951688, 951690, 951692, 951694, 1512813, 1512814, 1512815, 1512816, 1512817, 1512818, 1512819, 1512820, 1512821, 1512822, 1512823, 1512824, 1512825, 1512826 },
    Troll_3    = { 542453, 542454, 542460, 542462, 951642, 951644, 951646, 951648, 951650, 1502160, 1502161, 1502162, 1502163, 1502164, 1502165, 1502166, 1502167, 1502168, 1502169, 1502170, 1502171, 1502172, 1502173, 1502174, 1502175, 1502176 },
}
local BOW_PULLBACK_IDS = {
    567670, 567675, 567676, 567677,
    925291, 925293, 925295, 925297, 925299, 925301, 925303, 925305,
    925307, 925309, 925311, 925313, 925315, 925317,
}
local mutedSoundIDs = {}
local staleMuteSwept = false

local function HardUnmute(unmuteFn, id)
    if type(unmuteFn) ~= "function" then return end
    for _ = 1, 8 do pcall(unmuteFn, id) end
end

local function ApplyEmoteSoundSuppression(db, on)
    local getCvar = _G.GetCVar
    if type(getCvar) ~= "function" or type(_G.SetCVar) ~= "function" then return end
    local value
    if on then
        if db.emoteSoundsBackup == nil then
            db.emoteSoundsBackup = F.PlainString(getCvar("Sound_EnableEmoteSounds"), nil) or "1"
        end
        value = "0"
    elseif db.emoteSoundsBackup ~= nil then
        value = db.emoteSoundsBackup
        db.emoteSoundsBackup = nil
    end
    if value then
        F.RunOutOfCombat("kkowoUI_EmoteSoundMute", function()
            if type(_G.SetCVar) == "function" then
                pcall(_G.SetCVar, "Sound_EnableEmoteSounds", value)
            end
        end)
    end
end

local function ApplyCombatSoundMute()
    local muteFn, unmuteFn = _G.MuteSoundFile, _G.UnmuteSoundFile
    local db = mod:GetDB()
    if type(muteFn) ~= "function" then
        ApplyEmoteSoundSuppression(db, mod._active and db.muteHitGroan ~= false)
        return
    end
    local want = {}
    if mod._active and db.muteHitGroan ~= false then
        local raceFile = nil
        if _G.UnitRace then
            local okR, _, rf = pcall(_G.UnitRace, "player")
            if okR and type(rf) == "string" and not F.IsSecret(rf) then raceFile = rf end
        end
        local sex = _G.UnitSex and F.PlainNumber(_G.UnitSex("player"), 0) or 0
        local list = raceFile and (sex == 2 or sex == 3) and ATTACK_GRUNT_IDS[raceFile .. "_" .. sex] or nil
        if list then
            for i = 1, #list do want[list[i]] = true end
        elseif raceFile then
            for _, s in ipairs({ 2, 3 }) do
                local sub = ATTACK_GRUNT_IDS[raceFile .. "_" .. s]
                if sub then for i = 1, #sub do want[sub[i]] = true end end
            end
        else
            for _, sub in pairs(ATTACK_GRUNT_IDS) do
                for i = 1, #sub do want[sub[i]] = true end
            end
        end
    end
    if mod._active and db.muteBowPull == true then
        for i = 1, #BOW_PULLBACK_IDS do want[BOW_PULLBACK_IDS[i]] = true end
    end
    if not staleMuteSwept then
        staleMuteSwept = true
        for i = 1, #BOW_PULLBACK_IDS do
            local id = BOW_PULLBACK_IDS[i]
            if not want[id] then HardUnmute(unmuteFn, id) end
        end
        if db.soundMuteApplied then
            for _, sub in pairs(ATTACK_GRUNT_IDS) do
                for i = 1, #sub do
                    if not want[sub[i]] then HardUnmute(unmuteFn, sub[i]) end
                end
            end
        end
    end
    for id in pairs(mutedSoundIDs) do
        if not want[id] then
            HardUnmute(unmuteFn, id)
            mutedSoundIDs[id] = nil
        end
    end
    ApplyEmoteSoundSuppression(db, mod._active and db.muteHitGroan ~= false)
    for id in pairs(want) do
        if not mutedSoundIDs[id] then
            HardUnmute(unmuteFn, id)
            pcall(muteFn, id)
            mutedSoundIDs[id] = true
        end
    end
    db.soundMuteApplied = (next(mutedSoundIDs) ~= nil) or nil
end

----------------------------------------------------------------------
--  2. 训练师 / 猎人野兽训练师零污染 C-API 智能过滤
----------------------------------------------------------------------
local trainerHooked = false
local trainerDropdownHooked = false
local trainerOpenGen = 0
local trainerDoneGen = 0
local trainerUserTouchedGen = 0
local trainerAttemptsForGen = 0
local trainerCyclingGen = 0
local trainerBeastCycledGen = 0
local trainerSessionActive = false
local trainerSessionStartedAt = 0
local applyingTrainerFilter = false

local function IsFilterFlagOn(v)
    if F.IsSecret(v) then return false end
    return v == true or v == 1
end

local function ExtractServiceCategory(i)
    if not _G.GetTrainerServiceInfo then return nil end
    local ok, _, r2, r3, r4 = pcall(_G.GetTrainerServiceInfo, i)
    if not ok then return nil end
    for _, raw in ipairs({ r2, r3, r4 }) do
        local s = F.PlainString(raw, nil)
        if s == "available" or s == "unavailable" or s == "used" then return s end
    end
    return nil
end

local function ScanTrainerServices(wantHideUsed, wantHideUnavail)
    local numSvc = _G.GetNumTrainerServices and F.PlainNumber(_G.GetNumTrainerServices(), 0) or 0
    local hasUsed, hasUnavail = false, false
    for i = 1, numSvc do
        local cat = ExtractServiceCategory(i)
        if wantHideUsed and cat == "used" then hasUsed = true
        elseif wantHideUnavail and cat == "unavailable" then hasUnavail = true end
        if (not wantHideUsed or hasUsed) and (not wantHideUnavail or hasUnavail) then break end
    end
    return numSvc, hasUsed, hasUnavail
end

local function IsBeastTrainingContext()
    local CT = _G.C_Trainer
    local petEnum = _G.Enum and _G.Enum.TrainerType and _G.Enum.TrainerType.Pet
    if CT and type(CT.GetTrainerType) == "function" and petEnum ~= nil then
        local okT, tt = pcall(CT.GetTrainerType)
        if okT and (not F.IsSecret(tt)) and tt ~= nil then
            return tt == petEnum
        end
    end
    if not _G.UnitExists then return false end
    local ok, ex = pcall(_G.UnitExists, "npc")
    return not (ok and not F.IsSecret(ex) and ex == true)
end

-- 严格仅写 C 接口 SetTrainerServiceTypeFilter，绝不直接调用 ClassTrainerFrame_Update（防野兽训练 BuyTrainerService 污染）
local function ApplyFilterFinal(wantHideUsed, wantHideUnavail)
    applyingTrainerFilter = true
    pcall(function()
        _G.SetTrainerServiceTypeFilter("available", true)
        if wantHideUsed then _G.SetTrainerServiceTypeFilter("used", false) end
        if wantHideUnavail then _G.SetTrainerServiceTypeFilter("unavailable", false) end
    end)
    applyingTrainerFilter = false
end

local function ResetTrainerSession()
    trainerOpenGen = trainerOpenGen + 1
    trainerSessionActive = false
    trainerSessionStartedAt = 0
    trainerDoneGen = 0
    trainerAttemptsForGen = 0
    trainerUserTouchedGen = 0
    trainerCyclingGen = 0
end

local function ApplyTrainerFilterForOpen(gen, reason)
    if applyingTrainerFilter or not mod._active then return end
    if gen ~= trainerOpenGen then return end
    if trainerDoneGen == gen or trainerUserTouchedGen == gen or trainerCyclingGen == gen then return end
    if trainerAttemptsForGen >= 4 then trainerDoneGen = gen; return end

    local db = mod:GetDB()
    local wantHideUsed = db.trainerHideUsed ~= false
    local wantHideUnavail = db.trainerHideUnavailable ~= false
    local isBeast = IsBeastTrainingContext()
    if (not wantHideUsed) and (not wantHideUnavail) and (not isBeast) then
        trainerDoneGen = gen
        return
    end
    if not _G.SetTrainerServiceTypeFilter then return end
    if not F.SafeIsShown(_G.ClassTrainerFrame) then return end

    local getFilter = _G.GetTrainerServiceTypeFilter
    local curAvail, curUsed, curUnavail = false, false, false
    if getFilter then
        local okA, rawA = pcall(getFilter, "available")
        local okU, rawU = pcall(getFilter, "used")
        local okX, rawX = pcall(getFilter, "unavailable")
        curAvail = okA and IsFilterFlagOn(rawA) or false
        curUsed = okU and IsFilterFlagOn(rawU) or false
        curUnavail = okX and IsFilterFlagOn(rawX) or false
    end

    local numSvc, hasUsed, hasUnavail = ScanTrainerServices(wantHideUsed, wantHideUnavail)
    local needBeastForceCycle = isBeast and numSvc > 0 and trainerBeastCycledGen ~= gen
    local flagNeedsFix = (getFilter == nil) or (not curAvail)
        or (wantHideUsed and curUsed) or (wantHideUnavail and curUnavail)
    local staleRows = (hasUsed or hasUnavail) or needBeastForceCycle

    if (not flagNeedsFix) and (not staleRows) then
        if numSvc > 0 and (not isBeast or trainerBeastCycledGen == gen)
            and (reason == "verify" or reason == "late" or reason == "update") then
            trainerDoneGen = gen
        end
        return
    end

    trainerAttemptsForGen = trainerAttemptsForGen + 1
    if flagNeedsFix and not needBeastForceCycle then
        ApplyFilterFinal(wantHideUsed, wantHideUnavail)
        C_Timer.After(0.10, function()
            if trainerOpenGen == gen and trainerDoneGen ~= gen and trainerUserTouchedGen ~= gen then
                ApplyTrainerFilterForOpen(gen, "verify")
            end
        end)
        return
    end

    if needBeastForceCycle then trainerBeastCycledGen = gen end
    trainerCyclingGen = gen
    applyingTrainerFilter = true
    pcall(function()
        _G.SetTrainerServiceTypeFilter("available", false)
        if wantHideUsed then _G.SetTrainerServiceTypeFilter("used", true) end
        if wantHideUnavail then _G.SetTrainerServiceTypeFilter("unavailable", true) end
    end)
    applyingTrainerFilter = false

    C_Timer.After(0.10, function()
        if trainerCyclingGen == gen then trainerCyclingGen = 0 end
        if not mod._active or gen ~= trainerOpenGen or trainerUserTouchedGen == gen then return end
        if not F.SafeIsShown(_G.ClassTrainerFrame) then return end
        ApplyFilterFinal(wantHideUsed, wantHideUnavail)
        C_Timer.After(0.12, function()
            if trainerOpenGen == gen and trainerDoneGen ~= gen and trainerUserTouchedGen ~= gen then
                ApplyTrainerFilterForOpen(gen, "verify")
            end
        end)
    end)
end

local function BeginTrainerOpenSession(forceNew)
    if applyingTrainerFilter or not mod._active then return end
    local now = _G.GetTime and F.PlainNumber(_G.GetTime(), 0) or 0
    if trainerSessionActive then
        if forceNew and (now - trainerSessionStartedAt) > 0.15 then
            trainerSessionActive = false
        else
            return
        end
    end
    trainerSessionActive = true
    trainerSessionStartedAt = now
    trainerOpenGen = trainerOpenGen + 1
    trainerDoneGen = 0
    trainerUserTouchedGen = 0
    trainerAttemptsForGen = 0
    trainerCyclingGen = 0
    local gen = trainerOpenGen
    for _, step in ipairs({ { 0, "open" }, { 0.14, "open2" }, { 0.32, "delay" }, { 0.60, "late" } }) do
        C_Timer.After(step[1], function()
            if trainerOpenGen == gen and trainerDoneGen ~= gen then
                ApplyTrainerFilterForOpen(gen, step[2])
            end
        end)
    end
end

local function HookTrainerFrameIfReady()
    local ctf = _G.ClassTrainerFrame
    if not ctf then return end
    if not trainerHooked and ctf.HookScript then
        trainerHooked = true
        ctf:HookScript("OnShow", function() BeginTrainerOpenSession(false) end)
        ctf:HookScript("OnHide", ResetTrainerSession)
    end
    if ctf.FilterDropdown and not trainerDropdownHooked and ctf.FilterDropdown.HookScript then
        trainerDropdownHooked = true
        ctf.FilterDropdown:HookScript("OnMouseDown", function()
            trainerUserTouchedGen = trainerOpenGen
            trainerDoneGen = trainerOpenGen
        end)
    end
end

F.DumpTrainerDebug = function()
    local n = _G.GetNumTrainerServices and F.PlainNumber(_G.GetNumTrainerServices(), 0) or 0
    F.Print(string_format("训练师诊断：显示=%s 野兽训练=%s 代次=%d/%d 项数=%d",
        F.SafeIsShown(_G.ClassTrainerFrame) and "是" or "否",
        IsBeastTrainingContext() and "是" or "否",
        trainerOpenGen, trainerDoneGen, n))
end

----------------------------------------------------------------------
--  3. 鸿蒙字体防顶部裁切 + GossipFrame 防行重叠
----------------------------------------------------------------------
local origAnchor = setmetatable({}, { __mode = "k" })
local appliedAnchor = setmetatable({}, { __mode = "k" })
local origHeight = setmetatable({}, { __mode = "k" })
local hookedSF = setmetatable({}, { __mode = "k" })
local hookedWin = setmetatable({}, { __mode = "k" })
local gossipRowOrigH = setmetatable({}, { __mode = "k" })
local gossipReflowBusy = false

local FONT_GUARD_WINDOWS = {
    "CharacterFrame", "PaperDollFrame", "SkillsFrame", "ReputationFrame",
    "QuestFrame", "QuestLogFrame", "GossipFrame",
    "MailFrame", "OpenMailFrame", "SendMailFrame",
    "MerchantFrame", "FriendsFrame", "GuildFrame",
    "ClassTrainerFrame", "TradeSkillFrame", "CraftFrame",
    "SpellBookFrame", "PlayerSpellsFrame", "MacroFrame",
}

local MULTILINE_DIALOG_FS = {
    "GreetingText", "QuestInfoDescriptionText", "QuestInfoObjectivesText",
    "QuestInfoRewardText", "QuestProgressText", "OpenMailBodyText", "ItemTextPageText",
}

local function IsTopPoint(pt)
    return pt == "TOP" or pt == "TOPLEFT" or pt == "TOPRIGHT"
end

local function ShiftAnchorY(region, deltaY, want, minY)
    if F.IsForbiddenFrame(region) or not (region.GetPoint and region.SetPoint) then return end
    local okP, pt, rel, rpt, x, y = pcall(region.GetPoint, region, 1)
    if not (okP and type(pt) == "string") then return end
    x, y = F.PlainNumber(x, 0) or 0, F.PlainNumber(y, 0) or 0
    local ap = appliedAnchor[region]
    local ours = ap ~= nil and ap[1] == pt and ap[2] == rel and ap[3] == rpt
        and math_abs(ap[4] - x) < 0.01 and math_abs(ap[5] - y) < 0.01
    if ours then
        if not want and origAnchor[region] then
            local o = origAnchor[region]
            pcall(region.ClearAllPoints, region)
            pcall(region.SetPoint, region, o[1], o[2], o[3], o[4], o[5])
            origAnchor[region] = nil
            appliedAnchor[region] = nil
        end
        return
    end
    origAnchor[region] = nil
    appliedAnchor[region] = nil
    if not want or not IsTopPoint(pt) or (minY and y < minY) then return end
    origAnchor[region] = { pt, rel, rpt, x, y }
    local ny = y + deltaY
    pcall(region.ClearAllPoints, region)
    pcall(region.SetPoint, region, pt, rel, rpt, x, ny)
    appliedAnchor[region] = { pt, rel, rpt, x, ny }
end

local function GuardFontStringHeight(fs, want)
    if F.IsForbiddenFrame(fs) or not (fs.GetFont and fs.GetHeight and fs.SetHeight) then return end
    local okF, _, sz = pcall(fs.GetFont, fs)
    sz = okF and F.PlainNumber(sz, 0) or 0
    if sz < 9 then return end
    local h = F.PlainNumber(fs:GetHeight(), 0) or 0
    if origHeight[fs] == nil then
        if h > 0 and h < sz * 1.40 then origHeight[fs] = h else return end
    end
    if want then
        local wrapped = fs.CanWordWrap and fs:CanWordWrap()
        local txt = fs.GetText and F.PlainString(fs:GetText(), "") or ""
        if wrapped and #txt > 18 then
            pcall(fs.SetHeight, fs, 0)
        else
            local wantH = math_floor(sz * 1.48 + 0.5)
            if h == 0 or h < wantH then pcall(fs.SetHeight, fs, wantH) end
        end
    else
        pcall(fs.SetHeight, fs, origHeight[fs])
    end
end

local function SyncScrollFrameTopGuard(sf, want)
    if F.IsForbiddenFrame(sf) then return end
    local sc = sf.GetScrollChild and sf:GetScrollChild()
    if F.IsForbiddenFrame(sc) then return end
    if sc.GetRegions then
        for _, reg in ipairs({ sc:GetRegions() }) do
            if not F.IsForbiddenFrame(reg) and reg.GetObjectType and reg:GetObjectType() == "FontString" then
                ShiftAnchorY(reg, -6, want, -3)
                GuardFontStringHeight(reg, want)
            end
        end
    end
end

local function ReflowGossipScrollBox()
    if gossipReflowBusy or (_G.InCombatLockdown and _G.InCombatLockdown()) then return end
    local gf = _G.GossipFrame
    local sb = gf and gf.GreetingPanel and gf.GreetingPanel.ScrollBox
    if not (F.SafeIsShown(gf) and F.SafeIsShown(sb)) then return end
    local target = sb.ScrollTarget
    if F.IsForbiddenFrame(target) then return end
    local rows = {}
    if sb.ForEachFrame then
        pcall(sb.ForEachFrame, sb, function(fr)
            if F.SafeIsShown(fr) then rows[#rows + 1] = fr end
        end)
    end
    if #rows == 0 then return end
    table_sort(rows, function(a, b)
        local ia = a.GetElementDataIndex and F.PlainNumber(a:GetElementDataIndex(), nil)
        local ib = b.GetElementDataIndex and F.PlainNumber(b:GetElementDataIndex(), nil)
        if ia and ib and ia ~= ib then return ia < ib end
        return (a.GetTop and F.PlainNumber(a:GetTop(), 0) or 0) > (b.GetTop and F.PlainNumber(b:GetTop(), 0) or 0)
    end)
    gossipReflowBusy = true
    local cursorY = -4
    for _, row in ipairs(rows) do
        local isGreeting = (row.GreetingText ~= nil)
        local curH = F.PlainNumber(row.GetHeight and row:GetHeight(), 20) or 20
        if not gossipRowOrigH[row] and curH > 0 then gossipRowOrigH[row] = curH end
        local needH = math_max(20, curH)
        if row.GreetingText and not F.IsForbiddenFrame(row.GreetingText) and row.GreetingText.GetStringHeight then
            pcall(row.GreetingText.SetHeight, row.GreetingText, 0)
            local sh = F.PlainNumber(row.GreetingText:GetStringHeight(), 0) or 0
            if sh > 0 then needH = math_max(needH, math_floor(sh + 14 + 0.5)) end
        end
        if math_abs(needH - curH) > 1 and row.SetHeight then pcall(row.SetHeight, row, needH) end
        if row.ClearAllPoints and row.SetPoint then
            pcall(row.ClearAllPoints, row)
            pcall(row.SetPoint, row, "TOPLEFT", target, "TOPLEFT", 0, cursorY)
            pcall(row.SetPoint, row, "TOPRIGHT", target, "TOPRIGHT", 0, cursorY)
        end
        cursorY = cursorY - needH - (isGreeting and 10 or 4)
    end
    gossipReflowBusy = false
end

local function ApplyFontClipGuard()
    local want = mod._active and (mod:GetDB().harmonyFontGuard ~= false)
    for _, name in ipairs(MULTILINE_DIALOG_FS) do
        local fs = _G[name]
        if not F.IsForbiddenFrame(fs) and fs.SetHeight and want then
            pcall(fs.SetHeight, fs, 0)
        end
    end
    for _, winName in ipairs(FONT_GUARD_WINDOWS) do
        local win = _G[winName]
        if not F.IsForbiddenFrame(win) then
            if not hookedWin[win] and win.HookScript then
                hookedWin[win] = true
                win:HookScript("OnShow", function()
                    if mod._active and mod:GetDB().harmonyFontGuard ~= false then
                        C_Timer.After(0, ApplyFontClipGuard)
                    end
                end)
            end
            if win.GetChildren then
                for _, ch in ipairs({ win:GetChildren() }) do
                    if not F.IsForbiddenFrame(ch) and ch.GetObjectType and ch:GetObjectType() == "ScrollFrame" then
                        SyncScrollFrameTopGuard(ch, want)
                        if not hookedSF[ch] and ch.HookScript then
                            hookedSF[ch] = true
                            ch:HookScript("OnShow", function(self)
                                SyncScrollFrameTopGuard(self, mod._active and mod:GetDB().harmonyFontGuard ~= false)
                            end)
                        end
                    end
                end
            end
        end
    end
    if want then ReflowGossipScrollBox() end
end

----------------------------------------------------------------------
--  4. 无限服「世界刷新」倒计时横幅美化与去重
----------------------------------------------------------------------
local wrSkin = setmetatable({}, { __mode = "k" })
local wrKnown = setmetatable({}, { __mode = "k" })
local wrList = setmetatable({}, { __mode = "v" })
local wrTicker = nil

local SKIP_PREFIXES = {
    "kkowoUI", "DaylightUI", "Questie", "BigWigs",
    "Polestar", -- kk-allow-polestar-interop: 世界刷新横幅扫描跳过前缀
    "ChatFrame", "ActionBar", "MultiBar", "GameTooltip", "WorldMap",
    "CharacterFrame", "SpellBook", "FriendsFrame", "BugSack", "WorldFrame",
    "ContainerFrame", "PlayerFrame", "TargetFrame", "Minimap", "BuffFrame", "DebuffFrame",
    "StaticPopup", "LFGDungeonReady", "ReadyCheckFrame",
}

local function IsWorldRefreshText(txt)
    if type(txt) ~= "string" or txt == "" then return false end
    if txt:find("世界会在", 1, true) and (txt:find("刷新", 1, true) or txt:find("分钟", 1, true) or txt:find("秒", 1, true)) then
        return true
    end
    if txt:find("周围的世界", 1, true) and txt:find("刷新", 1, true) then return true end
    local low = txt:lower()
    return low:find("world around you will refresh", 1, true) ~= nil
        or low:find("world will refresh", 1, true) ~= nil
end

local function ShouldSkipRefreshFrame(f)
    if F.IsForbiddenFrame(f) then return true end
    local okD, isDlg = pcall(function() return f.which ~= nil and f.button1 ~= nil end)
    if okD and isDlg then return true end
    if f.GetName then
        local okN, raw = pcall(f.GetName, f)
        local nm = okN and F.PlainString(raw, nil) or nil
        if nm then
            for _, p in ipairs(SKIP_PREFIXES) do
                if nm:sub(1, #p) == p then return true end
            end
        end
    end
    return false
end

local function SearchRefreshInFrame(f, depth)
    if F.IsForbiddenFrame(f) or depth > 3 then return nil end
    if f.GetRegions then
        local okR, regs = pcall(function() return { f:GetRegions() } end)
        if okR and type(regs) == "table" then
            for _, reg in ipairs(regs) do
                if not F.IsForbiddenFrame(reg) and reg.GetObjectType and reg:GetObjectType() == "FontString" and reg.GetText then
                    local okT, t = pcall(reg.GetText, reg)
                    if okT and IsWorldRefreshText(F.PlainString(t, nil)) then return f end
                end
            end
        end
    end
    if depth < 3 and f.GetChildren then
        local okC, kids = pcall(function() return { f:GetChildren() } end)
        if okC and type(kids) == "table" then
            for _, ch in ipairs(kids) do
                if F.SafeIsShown(ch) then
                    local hit = SearchRefreshInFrame(ch, depth + 1)
                    if hit then return hit end
                end
            end
        end
    end
    return nil
end

local function StyleWorldRefreshBanner(box, want)
    if F.IsForbiddenFrame(box) then return end
    local ov = wrSkin[box]
    if not want then
        if ov then ov:Hide() end
        return
    end
    if not ov then
        ov = CreateFrame("Frame", nil, box)
        ov:SetAllPoints(box)
        ov:SetFrameLevel(math_max(0, (F.PlainNumber(box:GetFrameLevel(), 2) or 2) - 1))
        ov:EnableMouse(false)
        F.SkinFrame(ov, { rounded = true })
        wrSkin[box] = ov
    end
    ov:Show()
end

local function RefreshWorldRefreshBanner()
    local want = mod._active and (mod:GetDB().skinWorldRefresh ~= false)
    if not want then
        for _, b in pairs(wrList) do StyleWorldRefreshBanner(b, false) end
        return
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then return end
    local ui = _G.UIParent
    if ui and ui.GetChildren then
        local okC, kids = pcall(function() return { ui:GetChildren() } end)
        if okC and type(kids) == "table" then
            for _, ch in ipairs(kids) do
                if not wrKnown[ch] and not ShouldSkipRefreshFrame(ch) and F.SafeIsShown(ch) then
                    local cw = ch.GetWidth and F.PlainNumber(ch:GetWidth(), 0) or 0
                    local chH = ch.GetHeight and F.PlainNumber(ch:GetHeight(), 0) or 0
                    if cw >= 120 and cw <= 720 and chH >= 24 and chH <= 260 then
                        local hit = SearchRefreshInFrame(ch, 0)
                        if hit and not wrKnown[hit] then
                            wrKnown[hit] = true
                            wrList[#wrList + 1] = hit
                        end
                    end
                end
            end
        end
    end
    local primary = nil
    for _, b in pairs(wrList) do
        if F.SafeIsShown(b) then
            if not primary then
                primary = b
                pcall(b.SetAlpha, b, 1)
                StyleWorldRefreshBanner(b, true)
            else
                pcall(b.SetAlpha, b, 0)
                StyleWorldRefreshBanner(b, false)
            end
        end
    end
end

----------------------------------------------------------------------
--  5. 战斗飘字智能分级（伤害数字字体交由 DaylightUI 原生设置接管）
----------------------------------------------------------------------
local combatTextHooked = false

local function IsEssentialsNameplateTextOn()
    local api = F.API()
    if api and type(api.GetSetting) == "function" then
        local ok, v = pcall(api.GetSetting, "DaylightEssentials", "plateText.enabled")
        if ok and not F.IsSecret(v) and v == true then
            return true
        end
    end
    local sv = _G.DaylightEssentialsSettings or _G.DaylightEssentialsDB
    if type(sv) == "table" and type(sv.plateText) == "table" and sv.plateText.enabled == true then
        return true
    end
    return false
end

local function ApplyWorldTextScale()
    local db = mod:GetDB()
    if not (mod._active and db.smartCombatText ~= false) then return end
    if F.IsPluginActive and F.IsPluginActive("DaylightEssentials", IsEssentialsNameplateTextOn) then return end
    local scale = math_max(0.50, math_min(2.00, F.PlainNumber(db.worldTextScale, 1.00) or 1.00))
    F.RunOutOfCombat("kkowoUI_WorldTextScale", function()
        local CV = _G.C_CVar
        if not (CV and CV.GetCVar and CV.SetCVar) then return end
        local curDB = mod:GetDB()
        if type(curDB.savedWorldTextScale) ~= "table" then
            local snap = {}
            for _, cv in ipairs({ "WorldTextScale_v2", "WorldTextScale" }) do
                local ok, orig = pcall(CV.GetCVar, cv)
                if ok and orig ~= nil then snap[cv] = F.PlainString(orig, nil) end
            end
            curDB.savedWorldTextScale = snap
        end
        pcall(CV.SetCVar, "WorldTextScale_v2", tostring(scale))
        pcall(CV.SetCVar, "WorldTextScale", tostring(scale))
    end)
end

local function RestoreWorldTextScale()
    F.RunOutOfCombat("kkowoUI_WorldTextScale", function()
        local db = mod:GetDB()
        local CV = _G.C_CVar
        if CV and CV.SetCVar and type(db.savedWorldTextScale) == "table" then
            for cv, orig in pairs(db.savedWorldTextScale) do
                if orig ~= nil then pcall(CV.SetCVar, cv, tostring(orig)) end
            end
            db.savedWorldTextScale = nil
        end
    end)
end

local function OnCombatTextAddMessage(message, _, r, g, b, displayType)
    if not (mod._active and mod:GetDB().smartCombatText ~= false) then return end
    if F.IsPluginActive and F.IsPluginActive("DaylightEssentials", IsEssentialsNameplateTextOn) then return end
    if F.PlainString(displayType, nil) == "crit" then return end
    local animList = _G.COMBAT_TEXT_TO_ANIMATE
    local fs = (type(animList) == "table" and #animList > 0) and animList[#animList] or nil
    if F.IsForbiddenFrame(fs) or not fs.SetTextHeight then return end

    local db = mod:GetDB()
    local plain = F.PlainString(message, nil)
    local rn, gn, bn = F.PlainNumber(r, nil), F.PlainNumber(g, nil), F.PlainNumber(b, nil)

    local isXP = false
    if plain then
        local low = plain:lower()
        if plain:find("经验", 1, true) or plain:find("声望", 1, true) or plain:find("荣誉", 1, true)
            or low:find("xp", 1, true) or low:find("reputation", 1, true) then
            isXP = true
        end
    end
    if not isXP and rn and gn and bn and rn <= 0.22 and gn <= 0.22 and bn >= 0.88 then
        isXP = true
    end

    local isIncomingDmg = false
    if not isXP then
        local hasDigits = (plain == nil) or (plain:find("%d") ~= nil)
        if hasDigits and rn and gn and bn and ((rn >= 0.88 and gn <= 0.28 and bn <= 0.28)
            or (math_abs(rn - 0.79) <= 0.08 and math_abs(gn - 0.30) <= 0.08 and math_abs(bn - 0.85) <= 0.08)) then
            isIncomingDmg = true
        end
    end

    local sz = isXP and math_max(10, math_min(26, F.PlainNumber(db.combatXPSize, 15) or 15))
        or (isIncomingDmg and math_max(20, math_min(48, F.PlainNumber(db.incomingDamageSize, 34) or 34)) or 22)
    pcall(fs.SetTextHeight, fs, sz)
end

mod.OnCombatTextAddMessage = OnCombatTextAddMessage

local function HookCombatTextSizing()
    if combatTextHooked then return end
    if type(_G.CombatText_AddMessage) == "function" and type(_G.hooksecurefunc) == "function" then
        combatTextHooked = true
        _G.hooksecurefunc("CombatText_AddMessage", function(m, sf, r, g, b, dt)
            pcall(OnCombatTextAddMessage, m, sf, r, g, b, dt)
        end)
    end
end

function mod:OnEnable()
    ApplyCombatSoundMute()
    ApplyWorldTextScale()
    HookCombatTextSizing()
    HookTrainerFrameIfReady()
    ApplyFontClipGuard()

    if not wrTicker and C_Timer and C_Timer.NewTicker then
        wrTicker = C_Timer.NewTicker(15.0, RefreshWorldRefreshBanner)
    end

    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        ApplyCombatSoundMute()
        ApplyWorldTextScale()
        ApplyFontClipGuard()
        RefreshWorldRefreshBanner()
    end)
    self:RegisterEvent("TRAINER_SHOW", function()
        HookTrainerFrameIfReady()
        BeginTrainerOpenSession(true)
    end)
    self:RegisterEvent("TRAINER_UPDATE", function()
        if applyingTrainerFilter then return end
        HookTrainerFrameIfReady()
        if F.SafeIsShown(_G.ClassTrainerFrame) and not trainerSessionActive then
            BeginTrainerOpenSession(false)
        elseif trainerOpenGen > 0 and trainerDoneGen ~= trainerOpenGen and trainerUserTouchedGen ~= trainerOpenGen then
            ApplyTrainerFilterForOpen(trainerOpenGen, "update")
        end
    end)
    self:RegisterEvent("TRAINER_CLOSED", ResetTrainerSession)
    self:RegisterUnitEvent("UNIT_PET", "player", function()
        if F.SafeIsShown(_G.ClassTrainerFrame) and IsBeastTrainingContext() then
            trainerSessionActive = false
            BeginTrainerOpenSession(true)
        end
    end)
    self:RegisterEvent("ADDON_LOADED", function(_, _, name)
        if name == "Blizzard_TrainerUI" then
            HookTrainerFrameIfReady()
            if F.SafeIsShown(_G.ClassTrainerFrame) then BeginTrainerOpenSession(false) end
        elseif name == "Blizzard_CombatText" then
            HookCombatTextSizing()
        end
        if type(name) == "string" and name:sub(1, 9) == "Blizzard_" then
            C_Timer.After(0.05, function() if mod._active then ApplyFontClipGuard() end end)
        end
    end)
    self:RegisterEvent("CHAT_MSG_SYSTEM", function(_, _, msg)
        local plain = F.PlainString(msg, nil)
        if plain and (plain:find("刷新", 1, true) or plain:lower():find("refresh", 1, true)) then
            RefreshWorldRefreshBanner()
            C_Timer.After(0.25, RefreshWorldRefreshBanner)
        end
    end)
end

function mod:OnDisable()
    if wrTicker then wrTicker:Cancel(); wrTicker = nil end
    for _, b in pairs(wrList) do StyleWorldRefreshBanner(b, false) end
    ApplyCombatSoundMute()
    RestoreWorldTextScale()
    ApplyFontClipGuard()
end
