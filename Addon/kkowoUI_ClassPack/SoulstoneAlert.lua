----------------------------------------------------------------------
--  kkowoUI_ClassPack — SoulstoneAlert.lua
--  术士灵魂石到期提醒（适配《魔兽世界：无限》16001 / 12.x 保密值安全 + DaylightUI）
--    • 全 5 阶灵魂石（5232/16892/16893/16895/16896）与全阶复活光环（20707..20765 等）
--    • 脱战精准读队伍光环按 GUID 追踪，战斗中沿用已知过期时间戳平滑倒计时
--    • 队友死亡消耗静默清除，绝不误报过期；跨 /reload 持久化防重复播报
--    • 内置系统 TTS 中文语音提醒 + DaylightUI 卡片外壳与 Mover 定位
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, next, pairs, pcall, tonumber, tostring, type = ipairs, next, pairs, pcall, tonumber, tostring, type
local math_ceil, math_floor, math_max, math_min = math.ceil, math.floor, math.max, math.min
local string_format = string.format
local table_remove, table_sort = table.remove, table.sort
local CreateFrame = _G.CreateFrame
local C_Timer = _G.C_Timer
local GetTime = _G.GetTime
local time = _G.time or os.time
local GameTooltip = _G.GameTooltip

local mod = F.RegisterModule("soulstoneAlert", {
    title = "灵魂石到期提醒",
    desc = "监控灵魂石剩余时间，快到期时高亮卡片并播报中文语音提醒。",
    group = "class",
    order = 15,
    defaults = {
        enabled = true,
        warlockOnly = true,
        trackScope = "mine",        -- "mine" | "any"
        includeSelf = true,
        displayMode = "always",     -- "always" | "expiring"
        warnSeconds = 180,
        alertOnExpire = true,
        voiceAlert = true,
        voiceSecondAlert = false,
        voiceOnExpire = false,
        voiceIncludeName = false,
        voiceID = "auto",
        voiceRate = 0,
        voiceVolume = 100,
        soundCue = "none",          -- "none" | "ready" | "raidwarn"
        chatAlert = false,
        cardWidth = 248,
        growDown = true,
        lastKnownDuration = 1800,
    },
})

local SOULSTONE_ITEMS = { 16896, 16895, 16893, 16892, 5232 }
local SOULSTONE_ITEM_NAMES = {
    [16896] = "特效灵魂石",
    [16895] = "强效灵魂石",
    [16893] = "灵魂石",
    [16892] = "次级灵魂石",
    [5232]  = "初级灵魂石",
}

local SOULSTONE_BUFF_IDS = { 20765, 20764, 20763, 20762, 20707, 27239, 47883, 95750 }
local SOULSTONE_BUFF_ID_SET = {
    [20765] = true,
    [20764] = true,
    [20763] = true,
    [20762] = true,
    [20707] = true,
    [27239] = true,
    [47883] = true,
    [95750] = true,
}

local PRIMARY_BUFF_IDS = { 20765, 20707 }
local RANK_BUFF_IDS = { 20765, 20764, 20763, 20762, 20707 }

local SOUND_KITS = {
    none     = nil,
    ready    = 8960,
    raidwarn = 8959,
}

local FALLBACK_ICON = 136210
local CARD_HEIGHT = 44
local CARD_GAP = 6
local MAX_CARDS = 4
local EXPIRE_HOLD_SEC = 8.0

local COLOR_WARLOCK = { 0.58, 0.51, 0.79 }
local COLOR_WARN    = { 0.94, 0.75, 0.34 }
local COLOR_DANGER  = { 0.88, 0.32, 0.39 }
local COLOR_GOOD    = { 0.37, 0.88, 0.62 }
local BAR_TEX       = F.MEDIA .. "Textures\\MerfinMain.tga"

local GROUP_UNIT_SET = { player = true }
for i = 1, 4 do GROUP_UNIT_SET["party" .. i] = true end
for i = 1, 40 do GROUP_UNIT_SET["raid" .. i] = true end

local soulstoneNames = {}
local soulstoneNameSet = {}
local metadataResolved = false
local itemDataRequested = false

local container = nil
local activeCards = {}
local spareCards = {}
local tracked = {}
local previewEntries = {}
local dirtyUnits = {}
local dirtyFlushPending = false
local ticker = nil
local pendingCast = nil
local myCastTargetGUID = nil
local lastVoiceAt = 0
local lastVoiceKind = nil
local bagInfoCache = { at = 0, data = nil }
local eventsBound = false
local scanGeneration = 0
local unlockHandle = nil
local styleHandle = nil

local ScanGroup
local RenderAll
local EnsureTicker
local StopTicker
local DismissPreview

local function PlainBool(v)
    if F.IsSecret(v) or type(v) ~= "boolean" then return nil end
    return v
end

local function StripRealm(name)
    if type(name) ~= "string" then return nil end
    local short = name:match("^([^%-]+)")
    return (short and short ~= "") and short or name
end

local function FormatClock(sec)
    sec = F.PlainNumber(sec, 0) or 0
    sec = (sec > 0) and math_ceil(sec) or 0
    local m = math_floor(sec / 60)
    local s = sec % 60
    if m >= 60 then
        local h = math_floor(m / 60)
        return string_format("%d:%02d:%02d", h, m % 60, s)
    end
    return string_format("%02d:%02d", m, s)
end

local function GetClassRGB(classToken)
    if type(classToken) == "string" and classToken ~= "" then
        local api = F.API()
        if api and type(api.ClassColor) == "function" then
            local ok, r, g, b = pcall(api.ClassColor, classToken)
            if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
                return r, g, b
            end
        end
        local colors = _G.RAID_CLASS_COLORS
        local c = colors and colors[classToken]
        if c then
            local r = F.PlainNumber(c.r, nil)
            local g = F.PlainNumber(c.g, nil)
            local b = F.PlainNumber(c.b, nil)
            if r and g and b then return r, g, b end
        end
    end
    return 0.94, 0.95, 0.97
end

local function AreAurasSecret()
    local S = _G.C_Secrets
    if not S then return false end
    if S.ShouldAurasBeSecret then
        local ok, sec = pcall(S.ShouldAurasBeSecret)
        if not ok or F.IsSecret(sec) or sec == true then return true end
    end
    if S.ShouldSpellAuraBeSecret then
        for _, sid in ipairs(PRIMARY_BUFF_IDS) do
            local ok, sec = pcall(S.ShouldSpellAuraBeSecret, sid)
            if not ok or F.IsSecret(sec) or sec == true then return true end
        end
    end
    return false
end

local function AddSoulstoneName(name)
    name = F.PlainString(name, nil)
    if name and name ~= "" and not soulstoneNameSet[name] then
        soulstoneNameSet[name] = true
        soulstoneNames[#soulstoneNames + 1] = name
    end
end

local function AddSoulstoneSpellID(sid)
    sid = F.PlainNumber(sid, nil)
    if sid and sid > 0 and not SOULSTONE_BUFF_ID_SET[sid] then
        SOULSTONE_BUFF_ID_SET[sid] = true
        SOULSTONE_BUFF_IDS[#SOULSTONE_BUFF_IDS + 1] = sid
    end
end

local function ResolveSoulstoneMetadata(force)
    if metadataResolved and not force then return end
    AddSoulstoneName("灵魂石复活")
    AddSoulstoneName("Soulstone Resurrection")

    local getSpellName = (_G.C_Spell and _G.C_Spell.GetSpellName) or _G.GetSpellInfo
    if type(getSpellName) == "function" then
        for _, sid in ipairs(RANK_BUFF_IDS) do
            local ok, n = pcall(getSpellName, sid)
            if ok then AddSoulstoneName(n) end
        end
    end

    local getItemSpell = (_G.C_Item and _G.C_Item.GetItemSpell) or _G.GetItemSpell
    local requestLoad = _G.C_Item and _G.C_Item.RequestLoadItemDataByID
    if type(getItemSpell) == "function" then
        for _, itemID in ipairs(SOULSTONE_ITEMS) do
            local ok, sName, sID = pcall(getItemSpell, itemID)
            local gotAny = false
            if ok then
                sName = F.PlainString(sName, nil)
                sID = F.PlainNumber(sID, nil)
                if sName and sName ~= "" then
                    AddSoulstoneName(sName)
                    gotAny = true
                end
                if sID and sID > 0 then
                    AddSoulstoneSpellID(sID)
                    gotAny = true
                end
            end
            if not gotAny and not itemDataRequested and type(requestLoad) == "function" then
                pcall(requestLoad, itemID)
            end
        end
    end
    itemDataRequested = true
    metadataResolved = true
end

local function ResolveDefaultIcon()
    local getSpellTex = _G.C_Spell and _G.C_Spell.GetSpellTexture
    if type(getSpellTex) == "function" then
        for _, sid in ipairs(PRIMARY_BUFF_IDS) do
            local ok, tex = pcall(getSpellTex, sid)
            tex = ok and F.PlainNumber(tex, nil) or nil
            if tex and tex > 0 then return tex end
        end
    end
    local getItemIcon = (_G.C_Item and _G.C_Item.GetItemIconByID) or _G.GetItemIcon
    if type(getItemIcon) == "function" then
        local ok, tex = pcall(getItemIcon, 16896)
        tex = ok and F.PlainNumber(tex, nil) or nil
        if tex and tex > 0 then return tex end
    end
    return FALLBACK_ICON
end

local function IsSoulstoneSpell(spellID)
    spellID = F.PlainNumber(spellID, nil)
    if not spellID or spellID <= 0 then return false end
    if SOULSTONE_BUFF_ID_SET[spellID] then return true end
    ResolveSoulstoneMetadata(false)
    if SOULSTONE_BUFF_ID_SET[spellID] then return true end
    local getSpellName = (_G.C_Spell and _G.C_Spell.GetSpellName) or _G.GetSpellInfo
    if type(getSpellName) == "function" then
        local ok, name = pcall(getSpellName, spellID)
        name = ok and F.PlainString(name, nil) or nil
        if name and soulstoneNameSet[name] then
            AddSoulstoneSpellID(spellID)
            return true
        end
    end
    return false
end

local function ReadItemCooldown(itemID)
    local fn = (_G.C_Container and _G.C_Container.GetItemCooldown) or _G.GetItemCooldown
    if type(fn) ~= "function" then return 0 end
    local ok, start, dur = pcall(fn, itemID)
    if not ok then return 0 end
    start = F.PlainNumber(start, 0) or 0
    dur = F.PlainNumber(dur, 0) or 0
    if start > 0 and dur > 1.5 then
        local rem = (start + dur) - GetTime()
        if rem > 0 then return rem end
    end
    return 0
end

local function GetBagSoulstoneInfo(force)
    if F.GetPlayerClass() ~= "WARLOCK" then return nil end
    local now = GetTime()
    if not force and bagInfoCache.data and (now - bagInfoCache.at) < 1.0 then
        return bagInfoCache.data
    end
    local getCount = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
    local foundID = nil
    if type(getCount) == "function" then
        for _, itemID in ipairs(SOULSTONE_ITEMS) do
            local ok, cnt = pcall(getCount, itemID, false)
            cnt = ok and F.PlainNumber(cnt, 0) or 0
            if cnt > 0 then
                foundID = itemID
                break
            end
        end
    end
    local cdRem = ReadItemCooldown(foundID or 16896)
    local data = {
        hasStone = foundID ~= nil,
        itemID = foundID,
        itemName = foundID and SOULSTONE_ITEM_NAMES[foundID] or "特效灵魂石",
        cdRemaining = cdRem,
    }
    bagInfoCache.at = now
    bagInfoCache.data = data
    return data
end

----------------------------------------------------------------------
--  系统 TTS 中文语音提醒 + 音效兜底
----------------------------------------------------------------------
local function GetAvailableVoices()
    local out = {}
    local VC = _G.C_VoiceChat
    if not (VC and VC.GetTtsVoices) then return out end
    local ok, list = pcall(VC.GetTtsVoices)
    if not (ok and type(list) == "table") then return out end
    for _, v in ipairs(list) do
        if type(v) == "table" then
            local vid = F.PlainNumber(v.voiceID, nil)
            local name = F.PlainString(v.name, nil)
            if vid ~= nil and name and name ~= "" then
                out[#out + 1] = { voiceID = vid, name = name }
            end
        end
    end
    return out
end

local function IsChineseVoiceName(name)
    if type(name) ~= "string" then return false end
    local low = name:lower()
    return low:find("chinese", 1, true) ~= nil
        or low:find("zh%-cn") ~= nil
        or low:find("zh_cn", 1, true) ~= nil
        or low:find("zh%-tw") ~= nil
        or low:find("huihui", 1, true) ~= nil
        or low:find("yaoyao", 1, true) ~= nil
        or low:find("kangkang", 1, true) ~= nil
        or low:find("xiaoxiao", 1, true) ~= nil
        or low:find("yating", 1, true) ~= nil
        or low:find("hanhan", 1, true) ~= nil
        or name:find("中文", 1, true) ~= nil
end

local function ResolveVoiceID(pref)
    local voices = GetAvailableVoices()
    if type(pref) == "string" then
        local explicit = pref:match("^id:(%-?%d+)$")
        if explicit then
            local want = tonumber(explicit)
            if want ~= nil then
                if #voices == 0 then return want end
                for _, v in ipairs(voices) do
                    if v.voiceID == want then return want end
                end
            end
        end
    end
    if type(_G.TextToSpeech_GetSelectedVoice) == "function"
        and _G.Enum and _G.Enum.TtsVoiceType and _G.Enum.TtsVoiceType.Standard ~= nil then
        local ok, v = pcall(_G.TextToSpeech_GetSelectedVoice, _G.Enum.TtsVoiceType.Standard)
        if ok and type(v) == "table" then
            local vid = F.PlainNumber(v.voiceID, nil)
            if vid ~= nil then return vid end
        end
    end
    if _G.C_TTSSettings and _G.C_TTSSettings.GetVoiceOptionID
        and _G.Enum and _G.Enum.TtsVoiceType and _G.Enum.TtsVoiceType.Standard ~= nil then
        local ok, vid = pcall(_G.C_TTSSettings.GetVoiceOptionID, _G.Enum.TtsVoiceType.Standard)
        vid = ok and F.PlainNumber(vid, nil) or nil
        if vid ~= nil then return vid end
    end
    local loc = _G.GetLocale and _G.GetLocale() or ""
    if loc == "zhCN" or loc == "zhTW" then
        for _, v in ipairs(voices) do
            if IsChineseVoiceName(v.name) then return v.voiceID end
        end
    end
    if voices[1] then return voices[1].voiceID end
    return 0
end

local function SpeakTTS(text, interruptPrev)
    local VC = _G.C_VoiceChat
    if not (VC and VC.SpeakText) then return false end
    if type(text) ~= "string" or text == "" then return false end
    local db = mod:GetDB()
    local vid = ResolveVoiceID(db.voiceID)
    local rate = F.PlainNumber(db.voiceRate, 0) or 0
    if rate < -5 then rate = -5 elseif rate > 5 then rate = 5 end
    local vol = F.PlainNumber(db.voiceVolume, 100) or 100
    if vol < 10 then vol = 10 elseif vol > 100 then vol = 100 end
    if interruptPrev and VC.StopSpeakingText then
        pcall(VC.StopSpeakingText)
    end
    local dest = _G.Enum and _G.Enum.VoiceTtsDestination and _G.Enum.VoiceTtsDestination.LocalPlayback
    if dest ~= nil then
        local ok = pcall(VC.SpeakText, vid, text, dest, rate, vol)
        return ok
    end
    local ok = pcall(VC.SpeakText, vid, text, rate, vol, false)
    return ok
end

local function StopTTS()
    local VC = _G.C_VoiceChat
    if VC and VC.StopSpeakingText then pcall(VC.StopSpeakingText) end
end

local function BuildVoiceMessage(kind, targetName)
    local db = mod:GetDB()
    local shortName = db.voiceIncludeName == true and StripRealm(targetName) or nil
    if kind == "urgent" then
        if shortName then return shortName .. "的灵魂石即将过期，请立即补绑" end
        return "灵魂石剩余不足30秒，请立即补绑"
    elseif kind == "expired" then
        if shortName then return shortName .. "的灵魂石已过期，请重新绑定" end
        return "灵魂石已过期，请重新绑定"
    end
    if shortName then return shortName .. "的灵魂石即将到期，请及时补绑" end
    return "灵魂石即将到期，请及时补绑"
end

local function TriggerNotification(kind, entry, isPreview)
    local db = mod:GetDB()
    local now = GetTime()
    local targetName = (entry and entry.name) or "队友"

    local cueKey = db.soundCue or "none"
    local kitID = SOUND_KITS[cueKey]
    if kitID and _G.PlaySound then
        pcall(_G.PlaySound, kitID, "Master")
    end

    local allowExpiredVoice = (kind ~= "expired") or (isPreview ~= nil) or (db.voiceOnExpire == true)
    local wantVoice = (isPreview == "voice") or (db.voiceAlert ~= false and allowExpiredVoice)
    if wantVoice then
        local throttled = (not isPreview) and (lastVoiceKind == kind) and ((now - lastVoiceAt) < 2.0)
        if not throttled then
            local msg = BuildVoiceMessage(kind, targetName)
            local spoke = SpeakTTS(msg, isPreview ~= nil)
            if spoke then
                lastVoiceAt = now
                lastVoiceKind = kind
            elseif not kitID and _G.PlaySound then
                pcall(_G.PlaySound, SOUND_KITS.raidwarn, "Master")
            end
        end
    end

    if not isPreview and db.chatAlert == true then
        local remStr = (entry and entry.expireAt) and FormatClock(math_max(0, entry.expireAt - now)) or "00:00"
        if kind == "expired" then
            F.Print("|cffe05263[灵魂石]|r " .. targetName .. " 身上的灵魂石已过期，请重新绑定。")
        elseif kind == "urgent" then
            F.Print("|cffe05263[灵魂石]|r " .. targetName .. " 身上的灵魂石仅剩 " .. remStr .. "，请立即补绑！")
        else
            F.Print("|cfff0bf57[灵魂石]|r " .. targetName .. " 身上的灵魂石即将到期（剩余 " .. remStr .. "），请及时补绑。")
        end
    end
end

----------------------------------------------------------------------
--  跨 /reload 轻量持久化
----------------------------------------------------------------------
local function SaveTrackedToCharDB()
    if type(F.charDB) ~= "table" then return end
    local now = GetTime()
    local wallNow = time()
    local saved = {}
    local n = 0
    for guid, e in pairs(tracked) do
        if not e.expiredState and e.expireAt and e.expireAt > now + 2 then
            n = n + 1
            saved[guid] = {
                guid = e.guid,
                name = e.name,
                fullName = e.fullName,
                class = e.class,
                role = e.role,
                spellId = e.spellId,
                buffName = e.buffName,
                icon = e.icon,
                duration = e.duration,
                expireEpoch = wallNow + (e.expireAt - now),
                isMine = e.isMine == true,
                isSelf = e.isSelf == true,
                warned = e.warned == true,
                urgentWarned = e.urgentWarned == true,
            }
        end
    end
    F.charDB.soulstoneTracked = (n > 0) and saved or nil
end

local function RestoreTrackedFromCharDB()
    if type(F.charDB) ~= "table" or type(F.charDB.soulstoneTracked) ~= "table" then return end
    local db = mod:GetDB()
    local now = GetTime()
    local wallNow = time()
    local restoredAny = false
    for guid, s in pairs(F.charDB.soulstoneTracked) do
        if type(s) == "table" and type(s.expireEpoch) == "number" then
            local rem = s.expireEpoch - wallNow
            if rem > 2 and rem <= 7200 then
                local scopeOk = (db.trackScope == "any") or (s.isMine == true)
                local selfOk = (db.includeSelf ~= false) or (s.isSelf ~= true)
                if scopeOk and selfOk then
                    tracked[guid] = {
                        guid = s.guid or guid,
                        unit = nil,
                        name = s.name or "队友",
                        fullName = s.fullName or s.name or "队友",
                        class = s.class,
                        role = s.role,
                        spellId = s.spellId,
                        buffName = s.buffName or "灵魂石复活",
                        icon = s.icon or ResolveDefaultIcon(),
                        duration = F.PlainNumber(s.duration, db.lastKnownDuration or 1800) or 1800,
                        expireAt = now + rem,
                        auraInstanceID = nil,
                        isMine = s.isMine == true,
                        isSelf = s.isSelf == true,
                        confirmedByAura = false,
                        warned = s.warned == true,
                        urgentWarned = s.urgentWarned == true,
                        expiredState = false,
                        expiredHoldUntil = nil,
                        restoredUntil = now + 4.5,
                        lastSeenAt = now,
                    }
                    if s.isMine == true then myCastTargetGUID = guid end
                    restoredAny = true
                end
            end
        end
    end
    if restoredAny then
        EnsureTicker()
        RenderAll()
    end
end

----------------------------------------------------------------------
--  队伍枚举与光环扫描
----------------------------------------------------------------------
local function ShouldTrackForClass()
    if not mod._active then return false end
    local db = mod:GetDB()
    if db.warlockOnly ~= false and F.GetPlayerClass() ~= "WARLOCK" then
        return false
    end
    return true
end

local function SafeUnitName(unit)
    local fn = (unit == "player" and _G.UnitNameUnmodified) or _G.UnitName
    if type(fn) ~= "function" then return nil, nil end
    local ok, name, realm = pcall(fn, unit)
    if not ok then return nil, nil end
    name = F.PlainString(name, nil)
    realm = F.PlainString(realm, nil)
    if not name or name == "" then return nil, nil end
    local full = name
    if realm and realm ~= "" then
        local suffix = " " .. realm
        if name:sub(-#suffix) ~= suffix then
            full = name .. suffix
        end
    end
    return name, full
end

local function SafeUnitInfo(unit)
    if type(_G.UnitExists) ~= "function" then return nil end
    local okEx, ex = pcall(_G.UnitExists, unit)
    if not okEx or PlainBool(ex) ~= true then return nil end
    local okG, guid = pcall(_G.UnitGUID, unit)
    guid = okG and F.PlainString(guid, nil) or nil
    if not guid or guid == "" then return nil end

    local name, fullName = SafeUnitName(unit)
    local okC, _, classToken = pcall(_G.UnitClass, unit)
    classToken = okC and F.PlainString(classToken, nil) or nil

    local connected = true
    if _G.UnitIsConnected then
        local okConn, conn = pcall(_G.UnitIsConnected, unit)
        local b = okConn and PlainBool(conn)
        if b ~= nil then connected = b end
    end
    local visible = true
    if _G.UnitIsVisible then
        local okVis, vis = pcall(_G.UnitIsVisible, unit)
        local b = okVis and PlainBool(vis)
        if b ~= nil then visible = b end
    end
    local isDead = false
    if _G.UnitIsDeadOrGhost then
        local okDead, dead = pcall(_G.UnitIsDeadOrGhost, unit)
        isDead = okDead and PlainBool(dead) or false
    end

    local isSelf = (unit == "player")
    if not isSelf and _G.UnitIsUnit then
        local okS, same = pcall(_G.UnitIsUnit, unit, "player")
        if okS and PlainBool(same) == true then isSelf = true end
    end

    local role = nil
    if _G.UnitGroupRolesAssigned then
        local okR, r = pcall(_G.UnitGroupRolesAssigned, unit)
        r = okR and F.PlainString(r, nil) or nil
        if r == "TANK" or r == "HEALER" or r == "DAMAGER" then role = r end
    end

    return {
        unit = unit,
        guid = guid,
        name = name or unit,
        fullName = fullName or name or unit,
        class = classToken,
        role = role,
        connected = connected,
        visible = visible,
        dead = isDead,
        isSelf = isSelf,
    }
end

local function CollectGroupUnits()
    local units = {}
    if _G.IsInRaid then
        local okR, inRaid = pcall(_G.IsInRaid)
        if okR and PlainBool(inRaid) == true then
            local okN, n = pcall(_G.GetNumGroupMembers)
            n = okN and F.PlainNumber(n, 0) or 0
            for i = 1, math_min(40, n) do
                units[#units + 1] = "raid" .. i
            end
            return units
        end
    end
    units[1] = "player"
    if _G.IsInGroup then
        local okG, inGroup = pcall(_G.IsInGroup)
        if okG and PlainBool(inGroup) == true and _G.GetNumSubgroupMembers then
            local okN, n = pcall(_G.GetNumSubgroupMembers)
            n = okN and F.PlainNumber(n, 0) or 0
            for i = 1, math_min(4, n) do
                units[#units + 1] = "party" .. i
            end
        end
    end
    return units
end

local function ResolveUnitForGUID(guid, hintUnit)
    if not guid or not _G.UnitGUID then return nil end
    if type(hintUnit) == "string" then
        local okG, g = pcall(_G.UnitGUID, hintUnit)
        if okG and F.PlainString(g, nil) == guid then return hintUnit end
    end
    for _, u in ipairs(CollectGroupUnits()) do
        local okG, g = pcall(_G.UnitGUID, u)
        if okG and F.PlainString(g, nil) == guid then return u end
    end
    return nil
end

local function FindGroupUnitByName(targetName)
    targetName = F.PlainString(targetName, nil)
    if not targetName or targetName == "" then return nil end
    local units = CollectGroupUnits()
    local shortTarget = StripRealm(targetName)
    local fuzzyHit = nil
    local fuzzyCount = 0
    for _, u in ipairs(units) do
        local info = SafeUnitInfo(u)
        if info then
            if info.fullName == targetName then return info end
            if shortTarget and info.name == shortTarget then
                fuzzyHit = info
                fuzzyCount = fuzzyCount + 1
            end
        end
    end
    if fuzzyCount == 1 then return fuzzyHit end
    return nil
end

local function FindSoulstoneAura(unit)
    local UA = _G.C_UnitAuras
    if not UA then return nil, false end
    if AreAurasSecret() then return nil, true end
    ResolveSoulstoneMetadata(false)

    if UA.GetUnitAuraBySpellID then
        for _, sid in ipairs(SOULSTONE_BUFF_IDS) do
            local ok, aura = pcall(UA.GetUnitAuraBySpellID, unit, sid)
            if not ok or F.IsSecret(aura) then return nil, true end
            if type(aura) == "table" then return aura, false end
        end
    end
    if UA.GetAuraDataBySpellName then
        for _, sName in ipairs(soulstoneNames) do
            local ok, aura = pcall(UA.GetAuraDataBySpellName, unit, sName, "HELPFUL")
            if not ok or F.IsSecret(aura) then return nil, true end
            if type(aura) == "table" then return aura, false end
        end
    end
    return nil, false
end

local function EvaluateAuraOwnership(aura, targetGUID)
    local src = F.PlainString(aura.sourceUnit, nil)
    if src and src ~= "" then
        if src == "player" then return true, true end
        if _G.UnitIsUnit then
            local ok, same = pcall(_G.UnitIsUnit, src, "player")
            if ok then
                local b = PlainBool(same)
                if b ~= nil then return b, true end
            end
        end
        return false, true
    end
    local existing = tracked[targetGUID]
    if existing and existing.isMine then return true, false end
    if myCastTargetGUID and myCastTargetGUID == targetGUID then return true, false end
    return false, false
end

local function RemoveOtherMineEntries(keepGUID)
    for g, e in pairs(tracked) do
        if g ~= keepGUID and e.isMine then tracked[g] = nil end
    end
end

local function ProcessUnit(info)
    if not info or not info.guid then return false end
    local db = mod:GetDB()
    local guid = info.guid
    local existing = tracked[guid]

    if info.isSelf and db.includeSelf == false then
        if existing then tracked[guid] = nil; return true end
        return false
    end

    if not (info.connected and info.visible) then
        if existing then
            existing.unit = info.unit
            existing.name = info.name
            existing.fullName = info.fullName
            existing.class = info.class or existing.class
            existing.role = info.role or existing.role
        end
        return false
    end

    local aura, restricted = FindSoulstoneAura(info.unit)
    if restricted then
        if existing then existing.unit = info.unit end
        return false
    end

    local now = GetTime()
    if aura then
        local expTime = F.PlainNumber(aura.expirationTime, nil)
        local dur = F.PlainNumber(aura.duration, nil)
        local sid = F.PlainNumber(aura.spellId, nil)
        local icon = F.PlainNumber(aura.icon, nil)
        local iid = F.PlainNumber(aura.auraInstanceID, nil)
        local bName = F.PlainString(aura.name, nil)
        if expTime == nil or expTime <= 0 then return false end

        local isMine, srcCertain = EvaluateAuraOwnership(aura, guid)
        if db.trackScope ~= "any" and not isMine then
            if existing and (not existing.isMine or srcCertain) then
                tracked[guid] = nil
                if myCastTargetGUID == guid then myCastTargetGUID = nil end
                return true
            end
            return false
        end

        if dur and dur >= 60 and dur <= 7200 then
            db.lastKnownDuration = dur
        else
            dur = (existing and existing.duration) or db.lastKnownDuration or 1800
        end
        if sid and sid > 0 then AddSoulstoneSpellID(sid) end

        local isFresh = (not existing) or existing.expiredState or (expTime > (existing.expireAt or 0) + 30)
        if isMine then
            myCastTargetGUID = guid
            RemoveOtherMineEntries(guid)
        end
        if not existing then
            existing = {}
            tracked[guid] = existing
        end
        existing.guid = guid
        existing.unit = info.unit
        existing.name = info.name
        existing.fullName = info.fullName
        existing.class = info.class or existing.class
        existing.role = info.role or existing.role
        existing.spellId = sid or existing.spellId
        existing.buffName = bName or existing.buffName or "灵魂石复活"
        existing.icon = icon or existing.icon or ResolveDefaultIcon()
        existing.duration = dur
        existing.expireAt = expTime
        existing.auraInstanceID = iid
        existing.isMine = isMine
        existing.isSelf = info.isSelf
        existing.confirmedByAura = true
        existing.restoredUntil = nil
        existing.lastSeenAt = now
        if isFresh then
            existing.warned = false
            existing.urgentWarned = false
            existing.expiredState = false
            existing.expiredHoldUntil = nil
        end
        return true
    else
        if existing and not existing.expiredState then
            if (not existing.confirmedByAura and (now - (existing.lastSeenAt or 0)) < 1.5)
                or (existing.restoredUntil and now < existing.restoredUntil) then
                return false
            end
            local rem = (existing.expireAt or 0) - now
            if info.dead or rem > 15 then
                tracked[guid] = nil
                if myCastTargetGUID == guid then myCastTargetGUID = nil end
                return true
            end
            if db.alertOnExpire ~= false then
                existing.expiredState = true
                existing.expiredHoldUntil = now + EXPIRE_HOLD_SEC
                existing.auraInstanceID = nil
                TriggerNotification("expired", existing, nil)
            else
                tracked[guid] = nil
            end
            if myCastTargetGUID == guid then myCastTargetGUID = nil end
            return true
        end
    end
    return false
end

ScanGroup = function()
    if not ShouldTrackForClass() then
        local hadAny = false
        for g in pairs(tracked) do tracked[g] = nil; hadAny = true end
        if hadAny then
            SaveTrackedToCharDB()
            RenderAll()
        end
        return
    end
    if AreAurasSecret() then return end

    local units = CollectGroupUnits()
    local seenGUIDs = {}
    local rosterValid = false
    local changed = false
    for _, u in ipairs(units) do
        local info = SafeUnitInfo(u)
        if info then
            rosterValid = true
            seenGUIDs[info.guid] = true
            if ProcessUnit(info) then changed = true end
        end
    end
    if rosterValid then
        local now = GetTime()
        for guid, e in pairs(tracked) do
            if not seenGUIDs[guid] and not (e.restoredUntil and now < e.restoredUntil) then
                tracked[guid] = nil
                if myCastTargetGUID == guid then myCastTargetGUID = nil end
                changed = true
            end
        end
    end
    if changed then SaveTrackedToCharDB() end
    if next(tracked) ~= nil or #previewEntries > 0 then EnsureTicker() end
    RenderAll()
end

local function FlushDirtyUnits()
    dirtyFlushPending = false
    if not ShouldTrackForClass() or AreAurasSecret() then
        for k in pairs(dirtyUnits) do dirtyUnits[k] = nil end
        return
    end
    local changed = false
    for unit in pairs(dirtyUnits) do
        dirtyUnits[unit] = nil
        local info = SafeUnitInfo(unit)
        if info and ProcessUnit(info) then changed = true end
    end
    if changed then
        SaveTrackedToCharDB()
        if next(tracked) ~= nil or #previewEntries > 0 then EnsureTicker() end
        RenderAll()
    end
end

local function MarkUnitDirty(unit)
    dirtyUnits[unit] = true
    if not dirtyFlushPending and C_Timer and C_Timer.After then
        dirtyFlushPending = true
        C_Timer.After(0, FlushDirtyUnits)
    end
end

local function MatchTrackedInstance(idList, unitNeedsInstanceID)
    if type(idList) == "nil" then return false end
    if unitNeedsInstanceID then return true end
    if F.IsSecret(idList) or type(idList) ~= "table" then return true end
    for i = 1, #idList do
        local iid = F.PlainNumber(idList[i], nil)
        if iid == nil then return true end
        for _, e in pairs(tracked) do
            if e.auraInstanceID == iid then return true end
        end
    end
    return false
end

local function OnUnitAura(_, _, unit, updateInfo)
    unit = F.PlainString(unit, nil)
    if not (unit and GROUP_UNIT_SET[unit]) then return end
    if not ShouldTrackForClass() or AreAurasSecret() then return end

    if type(updateInfo) ~= "table" or F.IsSecret(updateInfo) then
        MarkUnitDirty(unit)
        return
    end
    local isFull = PlainBool(updateInfo.isFullUpdate)
    if isFull == nil or isFull == true then
        MarkUnitDirty(unit)
        return
    end

    local relevant = false
    local added = updateInfo.addedAuras
    if type(added) ~= "nil" then
        if F.IsSecret(added) or type(added) ~= "table" then
            relevant = true
        else
            for i = 1, #added do
                local a = added[i]
                if F.IsSecret(a) or type(a) ~= "table" then
                    relevant = true
                    break
                end
                local sid = F.PlainNumber(a.spellId, nil)
                local nm = F.PlainString(a.name, nil)
                if (sid and SOULSTONE_BUFF_ID_SET[sid]) or (nm and soulstoneNameSet[nm]) then
                    relevant = true
                    break
                end
            end
        end
    end
    if not relevant and next(tracked) ~= nil then
        local unitNeedsInstanceID = false
        for _, e in pairs(tracked) do
            if e.unit == unit and e.auraInstanceID == nil then
                unitNeedsInstanceID = true
                break
            end
        end
        if MatchTrackedInstance(updateInfo.removedAuraInstanceIDs, unitNeedsInstanceID)
            or MatchTrackedInstance(updateInfo.updatedAuraInstanceIDs, unitNeedsInstanceID) then
            relevant = true
        end
    end
    if relevant then MarkUnitDirty(unit) end
end

local function OnSpellSent(_, _, unit, targetName, castGUID, spellID)
    if unit ~= "player" or not ShouldTrackForClass() then return end
    if not IsSoulstoneSpell(spellID) then return end
    pendingCast = {
        castGUID = F.PlainString(castGUID, nil),
        targetName = F.PlainString(targetName, nil),
        spellID = F.PlainNumber(spellID, nil),
        at = GetTime(),
    }
end

local function OnSpellFailed(_, _, unit, castGUID)
    if unit ~= "player" or not pendingCast then return end
    local cg = F.PlainString(castGUID, nil)
    if cg and pendingCast.castGUID and cg == pendingCast.castGUID then
        pendingCast = nil
    end
end

local function OnSpellSucceeded(_, _, unit, castGUID, spellID)
    if unit ~= "player" or not ShouldTrackForClass() then return end
    if not IsSoulstoneSpell(spellID) then return end
    local now = GetTime()
    local db = mod:GetDB()
    local cg = F.PlainString(castGUID, nil)
    local targetName = nil
    if pendingCast then
        local sameCast = (cg and pendingCast.castGUID and cg == pendingCast.castGUID)
            or ((now - (pendingCast.at or 0)) <= 10 and pendingCast.spellID == F.PlainNumber(spellID, nil))
        if sameCast then
            targetName = pendingCast.targetName
            pendingCast = nil
        end
    end
    local info = FindGroupUnitByName(targetName)
    if info then
        if db.includeSelf == false and info.isSelf then
            RemoveOtherMineEntries(nil)
            myCastTargetGUID = nil
            bagInfoCache.at = 0
            SaveTrackedToCharDB()
            RenderAll()
        else
            local dur = F.PlainNumber(db.lastKnownDuration, 1800) or 1800
            if dur < 60 or dur > 7200 then dur = 1800 end
            local sid = F.PlainNumber(spellID, nil) or 20765
            RemoveOtherMineEntries(info.guid)
            myCastTargetGUID = info.guid
            tracked[info.guid] = {
                guid = info.guid,
                unit = info.unit,
                name = info.name,
                fullName = info.fullName,
                class = info.class,
                role = info.role,
                spellId = sid,
                buffName = "灵魂石复活",
                icon = ResolveDefaultIcon(),
                duration = dur,
                expireAt = now + dur,
                auraInstanceID = nil,
                isMine = true,
                isSelf = info.isSelf,
                confirmedByAura = false,
                warned = false,
                urgentWarned = false,
                expiredState = false,
                expiredHoldUntil = nil,
                lastSeenAt = now,
            }
            bagInfoCache.at = 0
            SaveTrackedToCharDB()
            EnsureTicker()
            RenderAll()
        end
    end
    local myGen = scanGeneration
    if C_Timer and C_Timer.After then
        C_Timer.After(0.35, function()
            if myGen == scanGeneration and ShouldTrackForClass() then ScanGroup() end
        end)
    end
end

----------------------------------------------------------------------
--  DaylightUI 卡片 UI + 呼吸预警描边（零 OnUpdate）
----------------------------------------------------------------------
local function EnsureContainer()
    if container then return end
    container = CreateFrame("Frame", "kkowoUI_SoulstoneAlert", _G.UIParent)
    container:SetSize(mod:GetDB().cardWidth or 248, CARD_HEIGHT)
    container:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 195)
    container:SetFrameStrata("MEDIUM")
    container:SetClampedToScreen(true)
    container:EnableMouse(false)

    F.RegisterMover(container, "SoulstoneAlert", "灵魂石到期提醒", { "CENTER", _G.UIParent, "CENTER", 0, 195 })
    container:Hide()
end

local function RoleTag(role)
    if role == "TANK" then return "坦克" end
    if role == "HEALER" then return "治疗" end
    if role == "DAMAGER" then return "输出" end
    return nil
end

local function ShowCardTooltip(card)
    local e = card._entry
    if not e or not GameTooltip then return end
    GameTooltip:SetOwner(card, "ANCHOR_BOTTOM", 0, -6)
    GameTooltip:SetText("灵魂石到期监控", 0.86, 0.78, 0.98)

    local cr, cg, cb = GetClassRGB(e.class)
    local roleTxt = RoleTag(e.role)
    local targetRight = roleTxt and (e.name .. "（" .. roleTxt .. "）") or (e.name or "队友")
    if e.isPreview then
        targetRight = targetRight .. " [预览]"
    elseif e.isSelf then
        targetRight = targetRight .. "（自己）"
    end
    GameTooltip:AddDoubleLine("绑定目标", targetRight, 0.68, 0.72, 0.78, cr, cg, cb)

    local now = GetTime()
    local rem = e.expiredState and 0 or math_max(0, (e.expireAt or now) - now)
    local timeStr = e.expiredState and "已过期" or FormatClock(rem)
    local tr, tg, tb = 0.94, 0.95, 0.97
    if e.expiredState or rem <= 60 then
        tr, tg, tb = COLOR_DANGER[1], COLOR_DANGER[2], COLOR_DANGER[3]
    elseif rem <= (mod:GetDB().warnSeconds or 180) then
        tr, tg, tb = COLOR_WARN[1], COLOR_WARN[2], COLOR_WARN[3]
    end
    GameTooltip:AddDoubleLine("剩余时间", timeStr, 0.68, 0.72, 0.78, tr, tg, tb)
    GameTooltip:AddDoubleLine("来源", e.isMine and "你绑定的灵魂石" or "队友术士绑定", 0.68, 0.72, 0.78, 0.84, 0.86, 0.90)

    local bag = GetBagSoulstoneInfo(false)
    if bag then
        local bagText, br, bg, bb
        if bag.hasStone then
            if bag.cdRemaining > 1 then
                bagText = bag.itemName .. "（冷却 " .. FormatClock(bag.cdRemaining) .. "）"
                br, bg, bb = COLOR_WARN[1], COLOR_WARN[2], COLOR_WARN[3]
            else
                bagText = bag.itemName .. "（已就绪）"
                br, bg, bb = COLOR_GOOD[1], COLOR_GOOD[2], COLOR_GOOD[3]
            end
        else
            if bag.cdRemaining > 1 then
                bagText = "未携带（冷却 " .. FormatClock(bag.cdRemaining) .. "）"
                br, bg, bb = COLOR_WARN[1], COLOR_WARN[2], COLOR_WARN[3]
            else
                bagText = "未携带（请先制造灵魂石）"
                br, bg, bb = COLOR_DANGER[1], COLOR_DANGER[2], COLOR_DANGER[3]
            end
        end
        GameTooltip:AddDoubleLine("背包状态", bagText, 0.68, 0.72, 0.78, br, bg, bb)
    end
    GameTooltip:AddLine(" ")
    if e.isPreview or e.expiredState then
        GameTooltip:AddLine("右键点击关闭当前提示；/dui unlock 可移动位置", 0.56, 0.60, 0.66)
    else
        GameTooltip:AddLine("输入 /dui unlock 可调整位置（计时卡不拦截点击）", 0.56, 0.60, 0.66)
    end
    GameTooltip:Show()
end

local function CreateCard()
    local card = CreateFrame("Frame", nil, container)
    card:SetSize(mod:GetDB().cardWidth or 248, CARD_HEIGHT)
    card:EnableMouse(true)
    if card.SetMouseClickEnabled then card:SetMouseClickEnabled(false) end
    card._clicksOn = false
    F.SkinFrame(card, { bgAlpha = 0.88 })

    local leftBar = card:CreateTexture(nil, "ARTWORK", nil, 1)
    leftBar:SetWidth(3)
    leftBar:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -2)
    leftBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 2)
    leftBar:SetColorTexture(COLOR_WARLOCK[1], COLOR_WARLOCK[2], COLOR_WARLOCK[3], 0.95)
    card._leftBar = leftBar

    local pulseHost = CreateFrame("Frame", nil, card)
    pulseHost:SetAllPoints()
    pulseHost:SetFrameLevel(card:GetFrameLevel() + 3)
    pulseHost:SetAlpha(0)
    pulseHost:Hide()
    local pulseEdges = {}
    local edgeSpecs = {
        { "TOPLEFT",    "TOPRIGHT",    0,  1, nil, 1 },
        { "BOTTOMLEFT", "BOTTOMRIGHT", 0, -1, nil, 1 },
        { "TOPLEFT",    "BOTTOMLEFT", -1,  0, 1, nil },
        { "TOPRIGHT",   "BOTTOMRIGHT", 1,  0, 1, nil },
    }
    for i, sp in ipairs(edgeSpecs) do
        local ln = pulseHost:CreateTexture(nil, "OVERLAY", nil, 4)
        ln:SetPoint(sp[1], pulseHost, sp[1], sp[3], sp[4])
        ln:SetPoint(sp[2], pulseHost, sp[2], sp[3], sp[4])
        if sp[5] then ln:SetWidth(sp[5]) end
        if sp[6] then ln:SetHeight(sp[6]) end
        pulseEdges[i] = ln
    end
    card._pulseHost = pulseHost
    card._pulseEdges = pulseEdges
    card._pulseAG = F.AnimKit and F.AnimKit.CreatePulseAG and F.AnimKit.CreatePulseAG(pulseHost, card, 0.18, 0.95, 0.75) or nil

    local iconBg = card:CreateTexture(nil, "ARTWORK", nil, 0)
    iconBg:SetSize(30, 30)
    iconBg:SetPoint("LEFT", card, "LEFT", 8, 1)
    iconBg:SetColorTexture(0, 0, 0, 0.85)

    local icon = card:CreateTexture(nil, "ARTWORK", nil, 1)
    icon:SetSize(28, 28)
    icon:SetPoint("CENTER", iconBg, "CENTER", 0, 0)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    card._icon = icon

    local timeFS = F.CreateText(card, "head", "RIGHT")
    timeFS:SetPoint("RIGHT", card, "RIGHT", -10, 1)
    timeFS:SetWordWrap(false)
    card._timeFS = timeFS

    local nameFS = F.CreateText(card, "small", "LEFT")
    nameFS:SetPoint("TOPLEFT", iconBg, "TOPRIGHT", 8, -1)
    nameFS:SetPoint("RIGHT", timeFS, "LEFT", -8, 0)
    nameFS:SetWordWrap(false)
    if nameFS.SetMaxLines then nameFS:SetMaxLines(1) end
    card._nameFS = nameFS

    local subFS = F.CreateText(card, "tiny", "LEFT")
    subFS:SetPoint("BOTTOMLEFT", iconBg, "BOTTOMRIGHT", 8, 1)
    subFS:SetPoint("RIGHT", timeFS, "LEFT", -8, 0)
    subFS:SetWordWrap(false)
    if subFS.SetMaxLines then subFS:SetMaxLines(1) end
    card._subFS = subFS

    local barBg = card:CreateTexture(nil, "BACKGROUND", nil, -1)
    barBg:SetHeight(2)
    barBg:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
    barBg:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    barBg:SetColorTexture(1, 1, 1, 0.08)

    local api = F.API()
    local sb = (api and type(api.Bar) == "function" and api.Bar(card)) or CreateFrame("StatusBar", nil, card)
    sb:SetHeight(2)
    sb:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
    sb:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -1, 1)
    if sb.SetStatusBarTexture then pcall(sb.SetStatusBarTexture, sb, BAR_TEX) end
    sb:SetMinMaxValues(0, 1)
    sb:SetValue(1)
    card._bar = sb

    card:SetScript("OnEnter", function(self) ShowCardTooltip(self) end)
    card:SetScript("OnLeave", function(self)
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    card:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            local e = self._entry
            if e and e.isPreview then
                DismissPreview()
            elseif e and e.expiredState and e.guid then
                tracked[e.guid] = nil
                RenderAll()
            end
        end
    end)

    card:Hide()
    return card
end

local function AcquireCard()
    return table_remove(spareCards) or CreateCard()
end

local function ReleaseCard(card)
    if not card then return end
    if card._pulseAG and card._pulseAG:IsPlaying() then card._pulseAG:Stop() end
    if card._pulseHost then card._pulseHost:Hide() end
    card._entry = nil
    card._lastTone = nil
    card._lastIcon = nil
    card._lastTitle = nil
    card._lastSubText = nil
    card._lastTimeText = nil
    card:Hide()
    spareCards[#spareCards + 1] = card
end

local function PaintCardTone(card, tone, r, g, b, pulsing)
    if card._lastTone == tone then return end
    card._lastTone = tone
    if card._leftBar then card._leftBar:SetColorTexture(r, g, b, 0.96) end
    if card._bar and card._bar.SetStatusBarColor then card._bar:SetStatusBarColor(r, g, b, 0.94) end
    local allowPulse = pulsing and F.MotionOn() and not F.IsUnlocked()
    if allowPulse and card._pulseAG then
        for _, ln in ipairs(card._pulseEdges) do
            ln:SetColorTexture(r, g, b, 0.95)
        end
        card._pulseHost:SetAlpha(1)
        card._pulseHost:Show()
        if not card._pulseAG:IsPlaying() then card._pulseAG:Play() end
    else
        if card._pulseAG and card._pulseAG:IsPlaying() then card._pulseAG:Stop() end
        card._pulseHost:SetAlpha(0)
        card._pulseHost:Hide()
    end
end

local function BuildSubtitle(e, state, bag)
    if state == "expired" then
        if bag and bag.hasStone and bag.cdRemaining <= 1 then return "已过期 · 背包就绪可立刻补绑" end
        if bag and not bag.hasStone and bag.cdRemaining <= 1 then return "已过期 · 请先制造灵魂石" end
        return "灵魂石已过期 · 请重新绑定"
    elseif state == "urgent" then
        if bag then
            if bag.cdRemaining > 1 then return "马上过期 · 冷却 " .. FormatClock(bag.cdRemaining) end
            if bag.hasStone then return "马上过期 · 背包就绪" end
            return "马上过期 · 需制造灵魂石"
        end
        return "马上过期 · 请立即补绑"
    elseif state == "warn" then
        if bag then
            if bag.cdRemaining > 1 then return "即将到期 · 冷却 " .. FormatClock(bag.cdRemaining) end
            if bag.hasStone then return "即将到期 · 背包就绪" end
            return "即将到期 · 需制造灵魂石"
        end
        return "即将到期 · 请及时补绑"
    end
    if e.isPreview then return "灵魂石生效中 · 右键关闭预览" end
    if e.isSelf then return "灵魂石已绑定（自己）" end
    if not e.isMine then return "队友灵魂石生效中" end
    return "灵魂石生效中"
end

local function CollectVisibleEntries()
    local list = {}
    local db = mod:GetDB()
    local now = GetTime()
    local warnSec = F.PlainNumber(db.warnSeconds, 180) or 180
    local onlyExpiring = (db.displayMode == "expiring")
    for _, e in pairs(tracked) do
        local rem = e.expiredState and 0 or math_max(0, (e.expireAt or now) - now)
        if e.expiredState or (not onlyExpiring) or (rem <= warnSec) then
            list[#list + 1] = e
        end
    end
    for _, p in ipairs(previewEntries) do
        list[#list + 1] = p
    end
    table_sort(list, function(a, b)
        if (a.isPreview == true) ~= (b.isPreview == true) then return a.isPreview == true end
        if (a.expiredState == true) ~= (b.expiredState == true) then return a.expiredState == true end
        local ea, eb = a.expireAt or 0, b.expireAt or 0
        if ea ~= eb then return ea < eb end
        return (a.name or "") < (b.name or "")
    end)
    return list
end

RenderAll = function()
    local list = CollectVisibleEntries()
    if #list == 0 then
        for i = #activeCards, 1, -1 do
            ReleaseCard(table_remove(activeCards, i))
        end
        if container then
            container:SetFrameStrata("MEDIUM")
            container:SetSize(F.PlainNumber(mod:GetDB().cardWidth, 248) or 248, CARD_HEIGHT)
            container:Hide()
        end
        return
    end
    EnsureContainer()
    container:SetFrameStrata(#previewEntries > 0 and "FULLSCREEN_DIALOG" or "MEDIUM")
    local db = mod:GetDB()
    local w = F.PlainNumber(db.cardWidth, 248) or 248
    local warnSec = F.PlainNumber(db.warnSeconds, 180) or 180
    local growDown = db.growDown ~= false
    local now = GetTime()
    local count = math_min(#list, MAX_CARDS)
    local bag = GetBagSoulstoneInfo(false)

    while #activeCards > count do ReleaseCard(table_remove(activeCards)) end
    while #activeCards < count do activeCards[#activeCards + 1] = AcquireCard() end

    container:SetSize(w, math_max(CARD_HEIGHT, count * CARD_HEIGHT + (count - 1) * CARD_GAP))
    container:Show()

    for i = 1, count do
        local e = list[i]
        local card = activeCards[i]
        card._entry = e
        card:SetSize(w, CARD_HEIGHT)
        card:ClearAllPoints()
        local yOff = (i - 1) * (CARD_HEIGHT + CARD_GAP)
        if growDown then
            card:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -yOff)
        else
            card:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 0, yOff)
        end

        local rem = e.expiredState and 0 or math_max(0, (e.expireAt or now) - now)
        local dur = math_max(1, F.PlainNumber(e.duration, 1800) or 1800)
        local urgentCutoff = math_min(60, math_max(20, math_floor(warnSec * 0.5)))

        local state, tr, tg, tb, pulsing
        if e.expiredState then
            state, tr, tg, tb, pulsing = "expired", COLOR_DANGER[1], COLOR_DANGER[2], COLOR_DANGER[3], true
        elseif rem <= urgentCutoff then
            state, tr, tg, tb, pulsing = "urgent", COLOR_DANGER[1], COLOR_DANGER[2], COLOR_DANGER[3], true
        elseif rem <= warnSec then
            state, tr, tg, tb, pulsing = "warn", COLOR_WARN[1], COLOR_WARN[2], COLOR_WARN[3], true
        else
            state, tr, tg, tb, pulsing = "normal", COLOR_WARLOCK[1], COLOR_WARLOCK[2], COLOR_WARLOCK[3], false
        end
        PaintCardTone(card, state, tr, tg, tb, pulsing)

        local wantClicks = (e.isPreview == true) or state == "expired"
        if card._clicksOn ~= wantClicks and card.SetMouseClickEnabled then
            card._clicksOn = wantClicks
            card:SetMouseClickEnabled(wantClicks)
        end

        local wantIcon = e.icon or ResolveDefaultIcon()
        if card._lastIcon ~= wantIcon then
            card._lastIcon = wantIcon
            card._icon:SetTexture(wantIcon)
        end
        if card._icon.SetDesaturated then card._icon:SetDesaturated(state == "expired") end

        local title = e.name or "队友"
        if e.isPreview then
            title = title .. " |cff8f96a3[预览]|r"
        elseif e.isSelf then
            title = title .. " |cff8f96a3(自己)|r"
        end
        if card._lastTitle ~= title then
            card._lastTitle = title
            local cr, cg, cb = GetClassRGB(e.class)
            card._nameFS:SetText(title)
            card._nameFS:SetTextColor(cr, cg, cb, 1)
        end

        local subText = BuildSubtitle(e, state, bag)
        if card._lastSubText ~= subText then
            card._lastSubText = subText
            card._subFS:SetText(subText)
            if state == "expired" or state == "urgent" then
                card._subFS:SetTextColor(1.0, 0.62, 0.66, 0.98)
            elseif state == "warn" then
                card._subFS:SetTextColor(0.98, 0.84, 0.50, 0.98)
            else
                card._subFS:SetTextColor(0.72, 0.74, 0.80, 0.94)
            end
        end

        if state == "expired" then
            card._timeFS:SetText("已过期")
            card._timeFS:SetTextColor(COLOR_DANGER[1], COLOR_DANGER[2], COLOR_DANGER[3], 1)
            card._bar:SetMinMaxValues(0, 1)
            card._bar:SetValue(0)
        else
            local clockStr = FormatClock(rem)
            if card._lastTimeText ~= clockStr then
                card._lastTimeText = clockStr
                card._timeFS:SetText(clockStr)
            end
            if state == "urgent" then
                card._timeFS:SetTextColor(COLOR_DANGER[1], COLOR_DANGER[2], COLOR_DANGER[3], 1)
            elseif state == "warn" then
                card._timeFS:SetTextColor(COLOR_WARN[1], COLOR_WARN[2], COLOR_WARN[3], 1)
            else
                card._timeFS:SetTextColor(0.95, 0.96, 0.98, 1)
            end
            card._bar:SetMinMaxValues(0, dur)
            card._bar:SetValue(math_min(dur, rem))
        end

        card:Show()
    end
end

local function OnTick()
    local now = GetTime()
    local db = mod:GetDB()
    local warnSec = F.PlainNumber(db.warnSeconds, 180) or 180
    local urgentVoiceSec = math_min(30, math_floor(warnSec * 0.5))
    local stateChanged = false

    for guid, e in pairs(tracked) do
        if e.expiredState then
            if now >= (e.expiredHoldUntil or 0) then
                tracked[guid] = nil
                stateChanged = true
            end
        else
            local rem = (e.expireAt or 0) - now
            if rem <= 0 then
                local isDead = false
                local curUnit = ResolveUnitForGUID(guid, e.unit)
                if curUnit then
                    e.unit = curUnit
                    if _G.UnitIsDeadOrGhost then
                        local okD, d = pcall(_G.UnitIsDeadOrGhost, curUnit)
                        if okD and PlainBool(d) == true then isDead = true end
                    end
                end
                if isDead or db.alertOnExpire == false then
                    tracked[guid] = nil
                else
                    e.expiredState = true
                    e.expiredHoldUntil = now + EXPIRE_HOLD_SEC
                    e.auraInstanceID = nil
                    TriggerNotification("expired", e, nil)
                end
                if myCastTargetGUID == guid then myCastTargetGUID = nil end
                stateChanged = true
            else
                if db.voiceSecondAlert == true and warnSec >= 60 and rem <= urgentVoiceSec and not e.urgentWarned then
                    e.warned = true
                    e.urgentWarned = true
                    TriggerNotification("urgent", e, nil)
                    stateChanged = true
                elseif rem <= warnSec and not e.warned then
                    e.warned = true
                    TriggerNotification("warn", e, nil)
                    stateChanged = true
                end
            end
        end
    end

    for i = #previewEntries, 1, -1 do
        if now >= (previewEntries[i].previewEndsAt or 0) then
            table_remove(previewEntries, i)
            stateChanged = true
        end
    end

    if stateChanged then SaveTrackedToCharDB() end
    RenderAll()
    if next(tracked) == nil and #previewEntries == 0 then StopTicker() end
end

EnsureTicker = function()
    if ticker then return end
    if C_Timer and C_Timer.NewTicker then
        ticker = C_Timer.NewTicker(0.5, OnTick)
    end
end

StopTicker = function()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
end

DismissPreview = function()
    for i = #previewEntries, 1, -1 do previewEntries[i] = nil end
    StopTTS()
    RenderAll()
    if next(tracked) == nil then StopTicker() end
end

function mod:DismissPreview()
    DismissPreview()
end

function mod:TestVoice()
    TriggerNotification("warn", { name = "圣光守护者" }, "voice")
end

function mod:ShowPreview(mode)
    if not self._active then return end
    if F.IsUnlocked() then return end
    mode = mode or "expiring"
    DismissPreview()
    EnsureContainer()
    local now = GetTime()
    local db = self:GetDB()
    local warnSec = F.PlainNumber(db.warnSeconds, 180) or 180
    local dur = math_max(60, F.PlainNumber(db.lastKnownDuration, 1800) or 1800)

    if mode == "normal" then
        previewEntries[1] = {
            guid = "preview:normal", name = "风行牧师", class = "PRIEST", role = "HEALER",
            buffName = "灵魂石复活", icon = ResolveDefaultIcon(), duration = dur,
            expireAt = now + math_max(warnSec + 600, 1520), isMine = true, isSelf = false,
            isPreview = true, expiredState = false, previewEndsAt = now + 14,
        }
    elseif mode == "expired" then
        local e = {
            guid = "preview:expired", name = "铁壁防战", class = "WARRIOR", role = "TANK",
            buffName = "灵魂石复活", icon = ResolveDefaultIcon(), duration = dur,
            expireAt = now, isMine = true, isSelf = false,
            isPreview = true, expiredState = true, previewEndsAt = now + 10,
        }
        previewEntries[1] = e
        TriggerNotification("expired", e, "preview")
    else
        local rem = math_min(warnSec, 118)
        local e = {
            guid = "preview:expiring", name = "圣光守护者", class = "PALADIN", role = "HEALER",
            buffName = "灵魂石复活", icon = ResolveDefaultIcon(), duration = dur,
            expireAt = now + rem, isMine = true, isSelf = false,
            isPreview = true, expiredState = false, previewEndsAt = now + 14,
        }
        previewEntries[1] = e
        TriggerNotification("warn", e, "preview")
    end
    EnsureTicker()
    RenderAll()
end

function mod:GetTrackedCount()
    local n = 0
    for _ in pairs(tracked) do n = n + 1 end
    return n
end

local CHAT_RESTRICTION = _G.Enum and _G.Enum.AddOnRestrictionType and _G.Enum.AddOnRestrictionType.Chat

local debouncedRosterScan = F.Debounce(0.25, function()
    if ShouldTrackForClass() then ScanGroup() end
end)

local function SchedulePostCombatScan()
    local myGen = scanGeneration
    ScanGroup()
    if C_Timer and C_Timer.After then
        C_Timer.After(0.55, function()
            if myGen == scanGeneration and ShouldTrackForClass() then ScanGroup() end
        end)
        C_Timer.After(1.60, function()
            if myGen == scanGeneration and ShouldTrackForClass() then ScanGroup() end
        end)
    end
end

local function SyncEventRegistration()
    local want = ShouldTrackForClass()
    if want == eventsBound then return end
    eventsBound = want
    if not want then
        mod:UnregisterAllEvents()
        pendingCast = nil
        for k in pairs(dirtyUnits) do dirtyUnits[k] = nil end
        for k in pairs(tracked) do tracked[k] = nil end
        RenderAll()
        if #previewEntries == 0 then StopTicker() end
        return
    end
    ResolveSoulstoneMetadata(false)
    mod:RegisterEvent("UNIT_AURA", OnUnitAura)
    mod:RegisterEvent("GROUP_ROSTER_UPDATE", debouncedRosterScan)
    mod:RegisterEvent("PLAYER_ROLES_ASSIGNED", debouncedRosterScan)
    mod:RegisterEvent("UNIT_CONNECTION", function(_, _, unit)
        unit = F.PlainString(unit, nil)
        if unit and GROUP_UNIT_SET[unit] then MarkUnitDirty(unit) end
    end)
    mod:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        ResolveSoulstoneMetadata(false)
        bagInfoCache.at = 0
        local myGen = scanGeneration
        if C_Timer and C_Timer.After then
            C_Timer.After(0.8, function()
                if myGen == scanGeneration and ShouldTrackForClass() then ScanGroup() end
            end)
            C_Timer.After(2.2, function()
                if myGen == scanGeneration and ShouldTrackForClass() then ScanGroup() end
            end)
        end
    end)
    mod:RegisterEvent("PLAYER_REGEN_ENABLED", SchedulePostCombatScan)
    mod:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED", function(_, _, rtype)
        if rtype ~= CHAT_RESTRICTION then SchedulePostCombatScan() end
    end)
    mod:RegisterEvent("BAG_UPDATE_DELAYED", function() bagInfoCache.at = 0 end)
    mod:RegisterEvent("GET_ITEM_INFO_RECEIVED", function(_, _, itemID)
        itemID = F.PlainNumber(itemID, nil)
        if itemID and SOULSTONE_ITEM_NAMES[itemID] then ResolveSoulstoneMetadata(true) end
    end)
    mod:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player", OnSpellSent)
    mod:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", OnSpellSucceeded)
    mod:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player", OnSpellFailed)
    mod:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player", OnSpellFailed)
    mod:RegisterEvent("PLAYER_LOGOUT", SaveTrackedToCharDB)

    RestoreTrackedFromCharDB()
    ScanGroup()
end

function mod:OnEnable()
    scanGeneration = scanGeneration + 1
    EnsureContainer()
    SyncEventRegistration()
    if F.me and type(F.me.On) == "function" then
        unlockHandle = F.me.On("UnlockChanged", function()
            if F.IsUnlocked() then
                DismissPreview()
                StopTicker()
                for _, c in ipairs(activeCards) do
                    if c._pulseAG and c._pulseAG:IsPlaying() then c._pulseAG:Stop() end
                    if c._pulseHost then c._pulseHost:SetAlpha(0); c._pulseHost:Hide() end
                end
            elseif mod._active then
                RenderAll()
                if next(tracked) ~= nil then EnsureTicker() end
            end
        end)
        styleHandle = F.me.On("StyleChanged", function()
            for _, c in ipairs(activeCards) do
                F.SkinFrame(c, { bgAlpha = 0.88 })
                c._lastTone = nil
            end
            RenderAll()
        end)
    end
    RenderAll()
end

function mod:OnDisable()
    local api = F.API()
    if api and api.Off then
        if unlockHandle then pcall(api.Off, unlockHandle); unlockHandle = nil end
        if styleHandle then pcall(api.Off, styleHandle); styleHandle = nil end
    end
    scanGeneration = scanGeneration + 1
    SaveTrackedToCharDB()
    eventsBound = false
    pendingCast = nil
    for k in pairs(dirtyUnits) do dirtyUnits[k] = nil end
    for k in pairs(tracked) do tracked[k] = nil end
    DismissPreview()
    StopTicker()
    if container then container:Hide() end
end
