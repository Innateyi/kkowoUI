----------------------------------------------------------------------
--  kkowoUI — Core/LiveRecorder.lua
--  常驻只读实机事件/API 录制器（为离线回放校准 mock 提供真实游戏数据）
--  设计原则：
--    • 登录即常驻加载（绝不放在 LoD 的 kkowoUI_Options 里），不修改任何框体
--    • 绝不注册 COMBAT_LOG_EVENT_UNFILTERED（无限服禁止）
--    • 绝不在 OnUpdate 逐帧记录；战斗中仅 O(1) 环形缓冲追加，零字符串拼接
--    • 严格区分「零返回值 (n=0)」与「返回 nil (n=1, t="nil")」（坑 K2）
--    • 所有 API 包 pcall，机密值只记 { t, s=true }，绝不比较/运算/当表键（坑 K3/K4）
--    • 不存其他玩家名与 Player/BNet GUID；仅保留物品名、法术名、副本名与类型
--    • 「只录一次、按需再开」：首次部署自动待录一次，进本开录，离本即停并退出待录
----------------------------------------------------------------------
local _, F = ...
if not F then return end

local _G = _G
local ipairs, pairs, pcall, select, tonumber, tostring, type =
    ipairs, pairs, pcall, select, tonumber, tostring, type
local math_floor, math_min = math.floor, math.min
local CreateFrame = CreateFrame
local GetTime = GetTime
local InCombatLockdown = InCombatLockdown

local REC = {}
F.Recorder = REC

local SCHEMA_VERSION = 2
local AUTO_ARM_KEY = "v1_initial"
local AUTO_ARM_KEY_V2 = "v2_motion_fx"
local AUTO_ARM_KEY_V3 = "v3_acceptance_20261129"
local MAX_SESSION_ENTRIES = 1200
local MAX_TOTAL_ENTRIES = 2000
local MAX_SESSIONS = 4

local COMBAT_INSTANCE_TYPES = {
    party = true,
    raid = true,
    scenario = true,
    pvp = true,
    arena = true,
}

-- 供后续任务扩展录制事件与自动重武装标记（不破坏 v1 结构）
local EXTRA_EVENTS = {}
local EXTRA_UNIT_EVENTS = {}
local EXTRA_HOOKS = {}

local function NowStamp()
    if _G.date then
        local ok, s = pcall(_G.date, "%Y-%m-%d %H:%M:%S")
        if ok and type(s) == "string" then return s end
    end
    return tostring(math_floor(GetTime()))
end

local function IsSafeFrame(f)
    if not f then return false end
    if f.IsForbidden then
        local ok, forb = pcall(f.IsForbidden, f)
        if not ok or forb then return false end
    end
    return true
end

local function SafeFrameBool(obj, method)
    if not (obj and type(obj[method]) == "function") then return nil, false end
    local ok, val = pcall(obj[method], obj)
    if not ok then return nil, false end
    if F.IsSecret(val) then return nil, true end
    return val == true, false
end

local function SafeFrameNum(obj, method)
    if not (obj and type(obj[method]) == "function") then return nil, false end
    local ok, val = pcall(obj[method], obj)
    if not ok then return nil, false end
    if F.IsSecret(val) then return nil, true end
    return type(val) == "number" and val or nil, false
end

local function SafeFrameStr(obj, method)
    if not (obj and type(obj[method]) == "function") then return nil, false end
    local ok, val = pcall(obj[method], obj)
    if not ok then return nil, false end
    if F.IsSecret(val) then return nil, true end
    return type(val) == "string" and val or nil, false
end

-- 安全序列化单个返回值（绝不对机密值做任何比较/拼接/运算/表键）
-- kind: "redact" = 明确丢弃原文（如玩家名/GUID）；nil = 允许安全标量
local function PackValue(val, redact)
    local vt = type(val)
    local sec = F.IsSecret(val)
    if sec then
        return { t = vt, s = true }
    end
    if vt == "nil" then
        return { t = "nil", s = false }
    elseif vt == "number" or vt == "boolean" then
        return { t = vt, s = false, v = val }
    elseif vt == "string" then
        if redact then
            return { t = "string", s = false, v = "<redacted>" }
        end
        return { t = "string", s = false, v = val }
    elseif vt == "table" then
        return { t = "table", s = false }
    end
    return { t = vt, s = false }
end

-- 严格记录参数个数 n（区分 0 返回值与 1 个 nil 返回值）
local function PackTuple(redactIdxMap, ...)
    local n = select("#", ...)
    local items = {}
    for i = 1, n do
        local redact = redactIdxMap and redactIdxMap[i] == true
        items[i] = PackValue(select(i, ...), redact)
    end
    return { n = n, v = items }
end

local function PackPcallResult(redactIdxMap, ok, ...)
    if not ok then
        return { ok = false, n = 0, v = {} }
    end
    local packed = PackTuple(redactIdxMap, ...)
    packed.ok = true
    return packed
end

local function CaptureAPI(fn, redactIdxMap, ...)
    if type(fn) ~= "function" then
        return { ok = false, missing = true, n = 0, v = {} }
    end
    return PackPcallResult(redactIdxMap, pcall(fn, ...))
end

local function ReadInstanceInfoSafe()
    local inInst, instType, instSec = false, "none", false
    if type(_G.IsInInstance) == "function" then
        local ok, f, t = pcall(_G.IsInInstance)
        if ok then
            if F.IsSecret(f) or F.IsSecret(t) then
                instSec = true
            else
                inInst = (f == true)
                if type(t) == "string" then instType = t end
            end
        end
    end
    local instName, instID = nil, nil
    if type(_G.GetInstanceInfo) == "function" then
        local ok, nm, typ, _, _, _, _, _, id = pcall(_G.GetInstanceInfo)
        if ok then
            if not F.IsSecret(nm) and type(nm) == "string" then instName = nm end
            if instType == "none" and not F.IsSecret(typ) and type(typ) == "string" then
                instType = typ
                if COMBAT_INSTANCE_TYPES[instType] then inInst = true end
            end
            if not F.IsSecret(id) and type(id) == "number" then instID = id end
        end
    end
    local isCombatInst = inInst and COMBAT_INSTANCE_TYPES[instType] == true
    return isCombatInst, inInst, instType, instName, instID, instSec
end

local function CaptureContext()
    local _, inInst, instType, instName, instID, instSec = ReadInstanceInfoSafe()
    local inCombat = (InCombatLockdown and InCombatLockdown()) == true
    local grpType = "solo"
    local isRaid = false
    if type(_G.IsInRaid) == "function" then
        local ok, r = pcall(_G.IsInRaid)
        if ok and not F.IsSecret(r) and r == true then
            isRaid = true
            grpType = "raid"
        end
    end
    if not isRaid and type(_G.IsInGroup) == "function" then
        local ok, g = pcall(_G.IsInGroup)
        if ok and not F.IsSecret(g) and g == true then
            grpType = "party"
        end
    end
    local grpN = 0
    if type(_G.GetNumGroupMembers) == "function" then
        local ok, n = pcall(_G.GetNumGroupMembers)
        if ok and not F.IsSecret(n) and type(n) == "number" then
            grpN = n
        end
    end
    return {
        t = GetTime(),
        inst = inInst,
        instType = instType,
        instName = instName,
        instID = instID,
        instSec = instSec,
        combat = inCombat,
        grp = grpType,
        grpN = grpN,
    }
end

----------------------------------------------------------------------
--  SavedVariables 初始化与环形缓冲
----------------------------------------------------------------------
local function EnsureDB()
    if type(_G.kkowoUIRecordDB) ~= "table" then
        _G.kkowoUIRecordDB = {}
    end
    local db = _G.kkowoUIRecordDB
    db.schemaVersion = SCHEMA_VERSION
    if type(db.autoArmFlags) ~= "table" then db.autoArmFlags = {} end
    if type(db.sessions) ~= "table" then db.sessions = {} end
    if db.armed == nil then db.armed = false end
    if db.recording == nil then db.recording = false end
    return db
end

-- O(1) 环形缓冲追加（战斗中零 table.remove 搬移、零字符串拼接）
local FIELD_LOG_MAX = 1200
local function FieldContext()
    local zone, instType = "", ""
    if _G.GetZoneText then
        local ok, z = pcall(_G.GetZoneText)
        if ok and type(z) == "string" and not F.IsSecret(z) then zone = z end
    end
    if _G.GetInstanceInfo then
        local ok, _, it = pcall(_G.GetInstanceInfo)
        if ok and type(it) == "string" and not F.IsSecret(it) then instType = it end
    end
    local combat = false
    if _G.InCombatLockdown then
        local ok, c = pcall(_G.InCombatLockdown)
        if ok and c == true then combat = true end
    end
    return zone, instType, combat
end

local function CleanLogText(v, maxLen)
    if v == nil then return nil end
    if F.IsSecret(v) then return "<secret>" end
    local t = type(v)
    if t ~= "string" and t ~= "number" and t ~= "boolean" then return nil end
    local s = tostring(v)
    s = s:gsub("[\r\n\t]", " ")
    local limit = maxLen or 260
    if #s > limit then s = F.TruncateUTF8(s, limit) .. "…" end
    return s
end

local FieldLog = {}
F.FieldLog = FieldLog

function FieldLog.Note(kind, msg, data)
    local db = EnsureDB()
    local list = db.fieldLog
    if type(list) ~= "table" then list = {}; db.fieldLog = list end
    local zone, instType, combat = FieldContext()
    local e = {
        t = NowStamp(),
        k = CleanLogText(kind, 32) or "note",
        m = CleanLogText(msg, 260) or "",
        z = zone,
        i = instType,
        c = combat,
    }
    if type(data) == "table" then
        local safe = {}
        local n = 0
        for k, v in pairs(data) do
            if n >= 12 then break end
            local cv = CleanLogText(v, 80)
            if cv ~= nil then
                safe[CleanLogText(k, 32) or "k"] = cv
                n = n + 1
            end
        end
        if n > 0 then e.d = safe end
    end
    list[#list + 1] = e
    if #list > FIELD_LOG_MAX then
        local out = {}
        local start = #list - FIELD_LOG_MAX + 1
        for i = start, #list do out[#out + 1] = list[i] end
        db.fieldLog = out
    end
end

function FieldLog.Mark(text)
    FieldLog.Note("mark", text or "")
end

-- 战斗日志（CLEU）专用记录接口。
-- 参数顺序固定为：subEvent, sourceGUID, destGUID, spellId, spellName, amount, critical。
-- 供 WeaponProcs 等模块在实机 /combatlog 抓包时核对无限服的真实法术 ID / GUID / 伤害。
-- 所有字段都先经 CleanLogText（机密值 -> "<secret>"），不会把 secret 写进 SavedVariables。
function FieldLog.CombatLog(subEvent, sourceGUID, destGUID, spellId, spellName, amount, critical)
    local data = {
        sub  = CleanLogText(subEvent, 32),
        src  = CleanLogText(sourceGUID, 64),
        dst  = CleanLogText(destGUID, 64),
        id   = CleanLogText(spellId, 24),
        name = CleanLogText(spellName, 80),
        amt  = CleanLogText(amount, 24),
        crit = CleanLogText(critical, 8),
    }
    local msg = (data.sub or "?") .. " " .. (data.name or "-")
    if data.amt then msg = msg .. " amt=" .. data.amt end
    if data.crit then msg = msg .. " crit=" .. data.crit end
    FieldLog.Note("cleu", msg, data)
end

function FieldLog.DumpCLEU(count)
    local db = EnsureDB()
    local list = type(db.fieldLog) == "table" and db.fieldLog or nil
    if not list or #list == 0 then
        F.Print("战斗日志记录为空。")
        return
    end
    local n = math_min(count or 20, #list)
    F.Print("—— 最近 " .. n .. " 条战斗日志记录 ——")
    local shown = 0
    for i = #list, 1, -1 do
        local e = list[i]
        if e and e.k == "cleu" then
            local d = e.d or {}
            F.Print(string.format("%s %s 来源=%s 目标=%s 编号=%s 技能=%s 数值=%s 暴击=%s",
                tostring(e.t or "?"), tostring(d.sub or "?"), tostring(d.src or "-"), tostring(d.dst or "-"),
                tostring(d.id or "-"), tostring(d.name or "-"), tostring(d.amt or "-"), tostring(d.crit or "-")))
            shown = shown + 1
            if shown >= n then break end
        end
    end
    if shown == 0 then F.Print("（暂无战斗日志记录；先打一只怪触发武器特效）") end
end

-- 仅取物品名；副本内可能返回机密值，读不到就留空，绝不影响掷点。
local function SafeRollItemName(rollID)
    if type(rollID) == "nil" or F.IsSecret(rollID) then return nil end
    local fn = _G.GetLootRollItemInfo
    if type(fn) ~= "function" then
        fn = _G.C_Loot and _G.C_Loot.GetLootRollItemInfo
    end
    if type(fn) ~= "function" then return nil end
    local ok, _, itemName = pcall(fn, rollID)
    if ok and not F.IsSecret(itemName) then return CleanLogText(itemName, 120) end
    return nil
end

function FieldLog.Status()
    local db = EnsureDB()
    local n = type(db.fieldLog) == "table" and #db.fieldLog or 0
    local zone, instType = FieldContext()
    F.Print(string.format("现场日志：%d 条 · 区域 %s · 实例 %s（/reload 或下线后写入 kkowoUIRecordDB.fieldLog）",
        n, zone ~= "" and zone or "?", instType ~= "" and instType or "none"))
end

function FieldLog.Dump(count)
    local db = EnsureDB()
    local list = db.fieldLog
    if type(list) ~= "table" or #list == 0 then
        F.Print("现场日志为空。")
        return
    end
    local n = math_min(count or 20, #list)
    F.Print("—— 最近 " .. n .. " 条现场日志 ——")
    for i = #list - n + 1, #list do
        local e = list[i]
        F.Print(string.format("%s [%s] %s", e.t or "?", e.k or "?", e.m or ""))
    end
end

local function FieldEvent(_, event, ...)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        local a1, a2 = ...
        FieldLog.Note("blocked", tostring(event == "ADDON_ACTION_FORBIDDEN" and "FORBIDDEN" or "BLOCKED") .. " " .. (CleanLogText(a1, 80) or "?") .. ":" .. (CleanLogText(a2, 120) or "?"))
    elseif event == "LUA_WARNING" then
        local a1 = ...
        FieldLog.Note("lua_warning", CleanLogText(a1, 240) or "")
    elseif event == "PLAYER_REGEN_DISABLED" then
        FieldLog.Note("combat", "enter")
    elseif event == "PLAYER_REGEN_ENABLED" then
        FieldLog.Note("combat", "leave")
    elseif event == "PLAYER_LOGOUT" then
        FieldLog.Note("session", "logout")
    end
end

-- O(1) 环形缓冲追加（战斗中零 table.remove 搬移、零字符串拼接）
local function PushEntry(entry)
    local db = EnsureDB()
    local sess = db.currentSession
    if type(sess) ~= "table" then return end
    if type(sess.ring) ~= "table" then
        sess.ring = {}
        sess.head = 1
        sess.count = 0
        sess.dropped = 0
        sess.seq = 0
    end
    local cap = MAX_SESSION_ENTRIES
    sess.seq = (sess.seq or 0) + 1
    entry.seq = sess.seq
    if sess.count < cap then
        local idx = ((sess.head - 1 + sess.count) % cap) + 1
        sess.ring[idx] = entry
        sess.count = sess.count + 1
    else
        sess.ring[sess.head] = entry
        sess.head = (sess.head % cap) + 1
        sess.dropped = (sess.dropped or 0) + 1
    end
end

-- 将环形缓冲整理为有序 1..N 列表，并按总条数与总会话数裁剪最旧会话
local function MaterializeRing(sess)
    if type(sess) ~= "table" then return {} end
    if type(sess.entries) == "table" and (type(sess.ring) ~= "table" or (sess.count or 0) == 0) then
        return sess.entries
    end
    local out = {}
    local cap = MAX_SESSION_ENTRIES
    local head = sess.head or 1
    local cnt = sess.count or 0
    local ring = sess.ring or {}
    for i = 0, cnt - 1 do
        local idx = ((head - 1 + i) % cap) + 1
        local item = ring[idx]
        if item ~= nil then
            out[#out + 1] = item
        end
    end
    sess.entries = out
    sess.ring = nil
    sess.head = nil
    return out
end

local function EnforceTotalCaps(db)
    while #db.sessions > MAX_SESSIONS do
        table.remove(db.sessions, 1)
    end
    local total = 0
    for i = 1, #db.sessions do
        local e = db.sessions[i].entries
        total = total + (type(e) == "table" and #e or 0)
    end
    while total > MAX_TOTAL_ENTRIES and #db.sessions > 1 do
        local oldest = table.remove(db.sessions, 1)
        local n = type(oldest.entries) == "table" and #oldest.entries or 0
        total = total - n
    end
    if total > MAX_TOTAL_ENTRIES and #db.sessions == 1 then
        local entries = db.sessions[1].entries
        local dropN = total - MAX_TOTAL_ENTRIES
        local kept = {}
        for i = dropN + 1, #entries do
            kept[#kept + 1] = entries[i]
        end
        db.sessions[1].entries = kept
        db.sessions[1].dropped = (db.sessions[1].dropped or 0) + dropN
        db.sessions[1].count = #kept
    end
end

----------------------------------------------------------------------
--  专项只读快照采集器（全部 pcall + 机密防护）
----------------------------------------------------------------------
local function CaptureNativeRollFrames()
    local out = {}
    local function inspectOne(key, f)
        if not f then return end
        if not IsSafeFrame(f) then
            out[key] = { forbidden = true }
            return
        end
        local shown, shownSec = SafeFrameBool(f, "IsShown")
        local vis, visSec = SafeFrameBool(f, "IsVisible")
        local mc, mcSec = SafeFrameBool(f, "IsMouseClickEnabled")
        local me, meSec = SafeFrameBool(f, "IsMouseEnabled")
        local prot, protSec = SafeFrameBool(f, "IsProtected")
        local alpha, alphaSec = SafeFrameNum(f, "GetAlpha")
        out[key] = {
            shown = shown, shownSec = shownSec,
            visible = vis, visSec = visSec,
            mouseClick = mc, mouseClickSec = mcSec,
            mouseEnabled = me, mouseEnabledSec = meSec,
            protected = prot, protectedSec = protSec,
            alpha = alpha, alphaSec = alphaSec,
        }
    end
    inspectOne("GroupLootContainer", _G.GroupLootContainer)
    for i = 1, 4 do
        inspectOne("GroupLootFrame" .. i, _G["GroupLootFrame" .. i])
    end
    inspectOne("BonusRollFrame", _G.BonusRollFrame)
    return out
end

local function RawTableLen(t)
    return #t
end

local function SafeSecretTableLen(t)
    if type(t) ~= "table" then return 0 end
    if F.IsSecret(t) then return { s = true, t = "table" } end
    local ok, n = pcall(RawTableLen, t)
    if not ok then return { s = true, t = "table" } end
    if F.IsSecret(n) then return { s = true, t = "number" } end
    return n
end

local function CaptureActiveRollIDs()
    local fn = _G.GetActiveLootRollIDs
    if type(fn) ~= "function" then return { ok = false, missing = true } end
    local ok, ids = pcall(fn)
    if not ok then return { ok = false } end
    if F.IsSecret(ids) then return { ok = true, secret = true } end
    if type(ids) ~= "table" then return { ok = true, t = type(ids) } end
    local cnt = SafeSecretTableLen(ids)
    if type(cnt) ~= "number" then return { ok = true, secret = true } end
    local list = {}
    for i = 1, math_min(cnt, 16) do
        list[i] = PackValue(ids[i], false)
    end
    return { ok = true, count = cnt, list = list }
end

local function CaptureWeaponEnchants()
    local snap = {}
    if _G.C_Item and type(_G.C_Item.GetWeaponEnchantInfo) == "function" then
        local ws = _G.Enum and _G.Enum.WeaponSlot
        snap.cItemMH = CaptureAPI(_G.C_Item.GetWeaponEnchantInfo, nil, (ws and ws.MainHand) or 0)
        snap.cItemOH = CaptureAPI(_G.C_Item.GetWeaponEnchantInfo, nil, (ws and ws.OffHand) or 1)
    end
    if type(_G.GetWeaponEnchantInfo) == "function" then
        snap.legacy = CaptureAPI(_G.GetWeaponEnchantInfo, nil)
    end
    if _G.C_PaperDollInfo and type(_G.C_PaperDollInfo.GetTemporaryEnchantmentInfo) == "function" then
        snap.tempMH = CaptureAPI(_G.C_PaperDollInfo.GetTemporaryEnchantmentInfo, nil, 16)
        snap.tempOH = CaptureAPI(_G.C_PaperDollInfo.GetTemporaryEnchantmentInfo, nil, 17)
    end
    if _G.C_Secrets and type(_G.C_Secrets.ShouldAurasBeSecret) == "function" then
        snap.aurasSecret = CaptureAPI(_G.C_Secrets.ShouldAurasBeSecret, nil)
    end
    return snap
end

local function CapturePlayerAuraSample()
    local snap = {}
    if _G.C_Secrets and type(_G.C_Secrets.ShouldAurasBeSecret) == "function" then
        snap.aurasSecret = CaptureAPI(_G.C_Secrets.ShouldAurasBeSecret, nil)
    end
    local UA = _G.C_UnitAuras
    if UA and type(UA.GetAuraDataByIndex) == "function" then
        local ok, aura = pcall(UA.GetAuraDataByIndex, "player", 1, "HELPFUL")
        if not ok then
            snap.firstBuff = { ok = false }
        elseif F.IsSecret(aura) then
            snap.firstBuff = { ok = true, secret = true }
        elseif type(aura) == "table" then
            snap.firstBuff = {
                ok = true,
                spellId = PackValue(aura.spellId, false),
                name = PackValue(aura.name, false),
                duration = PackValue(aura.duration, false),
                expirationTime = PackValue(aura.expirationTime, false),
                auraInstanceID = PackValue(aura.auraInstanceID, false),
            }
        else
            snap.firstBuff = { ok = true, t = type(aura) }
        end
    end
    return snap
end

local function CaptureEnvironmentVitals()
    local snap = {}
    snap.UnitHealth = CaptureAPI(_G.UnitHealth, nil, "player")
    snap.UnitHealthMax = CaptureAPI(_G.UnitHealthMax, nil, "player")
    snap.UnitPowerType = CaptureAPI(_G.UnitPowerType, nil, "player")
    snap.UnitPower = CaptureAPI(_G.UnitPower, nil, "player", 0)
    snap.UnitPowerMax = CaptureAPI(_G.UnitPowerMax, nil, "player", 0)
    snap.UnitAffectingCombat = CaptureAPI(_G.UnitAffectingCombat, nil, "player")
    snap.UnitExistsTarget = CaptureAPI(_G.UnitExists, nil, "target")
    if _G.C_InstanceEncounter and type(_G.C_InstanceEncounter.IsEncounterInProgress) == "function" then
        snap.IsEncounterInProgress = CaptureAPI(_G.C_InstanceEncounter.IsEncounterInProgress, nil)
    end
    return snap
end

-- 只读鼠标框体栈与隐形挡点击快照（兼容 _Options 未加载、战斗中 100% 安全）
local function CaptureClickCheckForMark()
    if F._Diagnostics and type(F._Diagnostics.ScanClickBlockers) == "function" then
        local ok, res = pcall(F._Diagnostics.ScanClickBlockers, {})
        if ok and type(res) == "table" then
            local foci = {}
            for i = 1, math_min(#(res.mouseFoci or {}), 12) do
                local r = res.mouseFoci[i]
                foci[i] = {
                    name = r.name, owner = r.owner, strata = r.strata, level = r.level,
                    w = r.w, h = r.h, alpha = r.alpha, effAlpha = r.effAlpha,
                    mouseClick = r.mouseClick, isClickBlocker = r.isClickBlocker, reason = r.reason,
                }
            end
            local blockers = {}
            for i = 1, math_min(#(res.invisibleBlockers or {}), 24) do
                local r = res.invisibleBlockers[i]
                blockers[i] = {
                    name = r.name, owner = r.owner, strata = r.strata, level = r.level,
                    w = r.w, h = r.h, effAlpha = r.effAlpha, reason = r.reason,
                }
            end
            return {
                source = "diagnostics",
                mouseFoci = foci,
                invisibleBlockers = blockers,
                kkowoCount = #(res.byOwner and res.byOwner.kkowoUI or {}),
                blizzCount = #(res.byOwner and res.byOwner.Blizzard or {}),
            }
        end
    end

    -- 轻量内置兜底（无需加载 kkowoUI_Options）
    local foci = {}
    local rawFoci = nil
    if type(_G.GetMouseFoci) == "function" then
        local ok, list = pcall(_G.GetMouseFoci)
        if ok and type(list) == "table" then rawFoci = list end
    elseif type(_G.GetMouseFocus) == "function" then
        local ok, single = pcall(_G.GetMouseFocus)
        if ok and single then rawFoci = { single } end
    end
    if not F.IsSecret(rawFoci) and type(rawFoci) == "table" then
        local fociLen = SafeSecretTableLen(rawFoci)
        if type(fociLen) == "number" then
            for i = 1, math_min(fociLen, 12) do
                local fr = rawFoci[i]
                if IsSafeFrame(fr) then
                    local nm = SafeFrameStr(fr, "GetName") or "<anon>"
                    local st = SafeFrameStr(fr, "GetFrameStrata") or "?"
                    local lv = SafeFrameNum(fr, "GetFrameLevel") or 0
                    local a = SafeFrameNum(fr, "GetAlpha") or 1
                    local mc = SafeFrameBool(fr, "IsMouseClickEnabled")
                    if mc == nil then mc = SafeFrameBool(fr, "IsMouseEnabled") end
                    foci[#foci + 1] = {
                        name = nm, strata = st, level = lv, alpha = a, mouseClick = mc == true,
                    }
                end
            end
        end
    end
    return { source = "lite", mouseFoci = foci, invisibleBlockers = {} }
end

----------------------------------------------------------------------
--  录制事件框体与生命周期
----------------------------------------------------------------------
local recFrame = CreateFrame("Frame")
local recUnitFrame2 = CreateFrame("Frame")
local watchFrame = CreateFrame("Frame")
local lastPlayerAuraAt = -10
local lastPowerFreqAt = {}
local lastHealthAt = {}
local probeHealCalc = nil

local function CaptureDurationObject(fn, unit)
    if type(fn) ~= "function" then
        return { ok = false, missing = true }
    end
    local ok, obj = pcall(fn, unit)
    if not ok then return { ok = false } end
    if type(obj) == "nil" then return { ok = true, t = "nil", s = false } end
    if F.IsSecret(obj) then return { ok = true, t = type(obj), s = true } end
    local res = { ok = true, t = type(obj), s = false }
    if (type(obj) == "table" or type(obj) == "userdata") and obj.GetRemainingDuration then
        local okR, rem = pcall(obj.GetRemainingDuration, obj)
        if okR then res.rem = PackValue(rem, false) end
        if obj.GetTotalDuration then
            local okT, tot = pcall(obj.GetTotalDuration, obj)
            if okT then res.tot = PackValue(tot, false) end
        end
    end
    return res
end

local function CaptureHealPredictAndAbsorb(unit)
    local snap = {}
    snap.incomingHeals = CaptureAPI(_G.UnitGetIncomingHeals, nil, unit)
    snap.totalAbsorbs = CaptureAPI(_G.UnitGetTotalAbsorbs, nil, unit)
    snap.healAbsorbs = CaptureAPI(_G.UnitGetTotalHealAbsorbs, nil, unit)
    if type(_G.CreateUnitHealPredictionCalculator) == "function" and type(_G.UnitGetDetailedHealPrediction) == "function" then
        if not probeHealCalc then
            local okC, calc = pcall(_G.CreateUnitHealPredictionCalculator)
            if okC and calc then probeHealCalc = calc end
        end
        if probeHealCalc then
            local okU = pcall(_G.UnitGetDetailedHealPrediction, unit, nil, probeHealCalc)
            if okU then
                local cSnap = { ok = true }
                if probeHealCalc.GetIncomingHeals then
                    cSnap.heals = PackPcallResult(nil, pcall(probeHealCalc.GetIncomingHeals, probeHealCalc))
                end
                if probeHealCalc.GetDamageAbsorbs then
                    cSnap.absorbs = PackPcallResult(nil, pcall(probeHealCalc.GetDamageAbsorbs, probeHealCalc))
                end
                snap.calculator = cSnap
            else
                snap.calculator = { ok = false }
            end
        end
    else
        snap.calculator = { ok = false, missing = true }
    end
    return snap
end

local CORE_RECORD_EVENTS = {
    "START_LOOT_ROLL",
    "CANCEL_LOOT_ROLL",
    "CANCEL_ALL_LOOT_ROLLS",
    "LOOT_ROLLS_COMPLETE",
    "CONFIRM_LOOT_ROLL",
    "LOOT_READY",
    "LOOT_OPENED",
    "LOOT_CLOSED",
    "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED",
    "ENCOUNTER_START",
    "ENCOUNTER_END",
    "GROUP_ROSTER_UPDATE",
    "PLAYER_EQUIPMENT_CHANGED",
    "NAME_PLATE_UNIT_ADDED",
    "NAME_PLATE_UNIT_REMOVED",
    "PLAYER_TARGET_CHANGED",
    "UNIT_PET",
    "PLAYER_XP_UPDATE",
    "UPDATE_FACTION",
}

local CORE_PLAYER_ONLY_UNIT_EVENTS = {
    "UNIT_AURA",
    "UNIT_INVENTORY_CHANGED",
}

local CORE_CAST_UNIT_EVENTS = {
    "UNIT_SPELLCAST_START",
    "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_UPDATE",
    "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_EMPOWER_START",
    "UNIT_SPELLCAST_EMPOWER_UPDATE",
    "UNIT_SPELLCAST_EMPOWER_STOP",
}

local CORE_VITAL_UNIT_EVENTS = {
    "UNIT_HEALTH",
    "UNIT_MAXHEALTH",
    "UNIT_POWER_FREQUENT",
    "UNIT_MAXPOWER",
    "UNIT_DISPLAYPOWER",
    "UNIT_ABSORB_AMOUNT_CHANGED",
    "UNIT_HEAL_ABSORB_AMOUNT_CHANGED",
    "UNIT_HEAL_PREDICTION",
    "UNIT_COMBAT",
}

local CAST_EVENT_SET = {}
for i = 1, #CORE_CAST_UNIT_EVENTS do CAST_EVENT_SET[CORE_CAST_UNIT_EVENTS[i]] = true end

local VITAL_EVENT_SET = {}
for i = 1, #CORE_VITAL_UNIT_EVENTS do VITAL_EVENT_SET[CORE_VITAL_UNIT_EVENTS[i]] = true end

local function SyncRecordEventRegistration(active)
    recFrame:UnregisterAllEvents()
    recUnitFrame2:UnregisterAllEvents()
    if not active then return end
    for i = 1, #CORE_RECORD_EVENTS do
        pcall(recFrame.RegisterEvent, recFrame, CORE_RECORD_EVENTS[i])
    end
    for i = 1, #CORE_PLAYER_ONLY_UNIT_EVENTS do
        pcall(recFrame.RegisterUnitEvent, recFrame, CORE_PLAYER_ONLY_UNIT_EVENTS[i], "player")
    end
    for i = 1, #CORE_CAST_UNIT_EVENTS do
        pcall(recFrame.RegisterUnitEvent, recFrame, CORE_CAST_UNIT_EVENTS[i], "player", "target")
    end
    for i = 1, #CORE_VITAL_UNIT_EVENTS do
        pcall(recFrame.RegisterUnitEvent, recFrame, CORE_VITAL_UNIT_EVENTS[i], "player", "target")
        pcall(recUnitFrame2.RegisterUnitEvent, recUnitFrame2, CORE_VITAL_UNIT_EVENTS[i], "pet", "targettarget")
    end
    for i = 1, #EXTRA_EVENTS do
        pcall(recFrame.RegisterEvent, recFrame, EXTRA_EVENTS[i])
    end
    for i = 1, #EXTRA_UNIT_EVENTS do
        local spec = EXTRA_UNIT_EVENTS[i]
        pcall(recFrame.RegisterUnitEvent, recFrame, spec.event, spec.u1, spec.u2)
    end
end

local function OnRecordEvent(_, event, ...)
    local db = EnsureDB()
    if not db.recording then return end

    local ctx = CaptureContext()

    -- 玩家光环高频事件节流（0.20s），且不落盘其他玩家信息
    if event == "UNIT_AURA" then
        local unit = select(1, ...)
        local plainU = F.PlainString(unit, nil)
        if plainU == "player" then
            if ctx.t - lastPlayerAuraAt < 0.20 then return end
            lastPlayerAuraAt = ctx.t
            local updateInfo = select(2, ...)
            local uSummary = nil
            if type(updateInfo) == "table" and not F.IsSecret(updateInfo) then
                uSummary = {
                    isFullUpdate = PackValue(updateInfo.isFullUpdate, false),
                    added = SafeSecretTableLen(updateInfo.addedAuras),
                    updated = SafeSecretTableLen(updateInfo.updatedAuraInstanceIDs),
                    removed = SafeSecretTableLen(updateInfo.removedAuraInstanceIDs),
                }
            else
                uSummary = PackValue(updateInfo, true)
            end
            PushEntry({
                ev = event,
                ctx = ctx,
                args = { n = 1, v = { PackValue(unit, false) } },
                auraUpdate = uSummary,
                apis = {
                    weaponEnchants = CaptureWeaponEnchants(),
                    playerAura = CapturePlayerAuraSample(),
                },
            })
        end
        return
    end

    -- 掷点相关事件
    if event == "START_LOOT_ROLL" or event == "CANCEL_LOOT_ROLL" or event == "CONFIRM_LOOT_ROLL" then
        local rollID = select(1, ...)
        local apis = {
            nativeRoll = CaptureNativeRollFrames(),
            activeRollIDs = CaptureActiveRollIDs(),
        }
        if type(rollID) ~= "nil" then
            apis.GetLootRollItemInfo = CaptureAPI(_G.GetLootRollItemInfo, nil, rollID)
            apis.GetLootRollTimeLeft = CaptureAPI(_G.GetLootRollTimeLeft, nil, rollID)
        end
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = apis,
        })
        return
    end

    if event == "CANCEL_ALL_LOOT_ROLLS" or event == "LOOT_ROLLS_COMPLETE" then
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = {
                nativeRoll = CaptureNativeRollFrames(),
                activeRollIDs = CaptureActiveRollIDs(),
            },
        })
        return
    end

    -- 拾取窗口事件（验证 P2-28 / P2-29）
    if event == "LOOT_READY" or event == "LOOT_OPENED" or event == "LOOT_CLOSED" then
        local lf = _G.LootFrame
        local lfSnap = nil
        if lf then
            if IsSafeFrame(lf) then
                local prot, protSec = SafeFrameBool(lf, "IsProtected")
                local shown, shownSec = SafeFrameBool(lf, "IsShown")
                local a, aSec = SafeFrameNum(lf, "GetAlpha")
                lfSnap = { protected = prot, protSec = protSec, shown = shown, shownSec = shownSec, alpha = a, alphaSec = aSec }
            else
                lfSnap = { forbidden = true }
            end
        end
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = {
                lootFrame = lfSnap,
                GetNumLootItems = CaptureAPI(_G.GetNumLootItems, nil),
                LootSlotHasItem1 = CaptureAPI(_G.LootSlotHasItem, nil, 1),
            },
        })
        return
    end

    -- 武器附魔与装备变动
    if event == "UNIT_INVENTORY_CHANGED" or event == "PLAYER_EQUIPMENT_CHANGED" then
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = {
                weaponEnchants = CaptureWeaponEnchants(),
            },
        })
        return
    end

    -- 姓名板事件：记录 IsForbidden / IsProtected
    if event == "NAME_PLATE_UNIT_ADDED" or event == "NAME_PLATE_UNIT_REMOVED" then
        local unit = select(1, ...)
        local npSnap = { exists = false }
        if _G.C_NamePlate and type(_G.C_NamePlate.GetNamePlateForUnit) == "function" then
            local ok, plate = pcall(_G.C_NamePlate.GetNamePlateForUnit, unit)
            if ok and plate then
                local forb, forbSec = SafeFrameBool(plate, "IsForbidden")
                local prot, protSec = false, false
                if not forb then
                    prot, protSec = SafeFrameBool(plate, "IsProtected")
                end
                npSnap = { exists = true, forbidden = forb == true, forbSec = forbSec, protected = prot == true, protSec = protSec }
            end
        end
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = { nameplate = npSnap },
        })
        return
    end

    -- 施法事件（arg #2 是 castGUID，UNIT_SPELLCAST_INTERRUPTED arg #4 可能是打断者 GUID，明确脱敏不存原文）
    if CAST_EVENT_SET[event] then
        local unit = select(1, ...)
        local safeUnit = F.PlainString(unit, "player") or "player"
        local apis = {}
        if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_DELAYED" then
            apis.UnitCastingInfo = CaptureAPI(_G.UnitCastingInfo, { [7] = true }, safeUnit)
            apis.UnitCastingDuration = CaptureDurationObject(_G.UnitCastingDuration, safeUnit)
        elseif event == "UNIT_SPELLCAST_CHANNEL_START" or event == "UNIT_SPELLCAST_CHANNEL_UPDATE"
            or event == "UNIT_SPELLCAST_EMPOWER_START" or event == "UNIT_SPELLCAST_EMPOWER_UPDATE" then
            apis.UnitChannelInfo = CaptureAPI(_G.UnitChannelInfo, nil, safeUnit)
            apis.UnitChannelDuration = CaptureDurationObject(_G.UnitChannelDuration, safeUnit)
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" and safeUnit == "player" then
            apis.weaponEnchants = CaptureWeaponEnchants()
        end
        for i = 1, #EXTRA_HOOKS do
            pcall(EXTRA_HOOKS[i], event, ctx, apis, ...)
        end
        local redactMap = (event == "UNIT_SPELLCAST_INTERRUPTED") and { [2] = true, [4] = true } or { [2] = true }
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(redactMap, ...),
            apis = apis,
        })
        return
    end

    -- 血量/能量/治疗预估/吸收/受击事件（player/target/pet/targettarget，限流防挤掉 roll 记录）
    if VITAL_EVENT_SET[event] then
        local unit = select(1, ...)
        local uKey = F.PlainString(unit, "unknown") or "unknown"
        if event == "UNIT_POWER_FREQUENT" then
            local prevAt = lastPowerFreqAt[uKey] or -10
            if ctx.t - prevAt < 0.25 then return end
            lastPowerFreqAt[uKey] = ctx.t
        elseif event == "UNIT_HEALTH" then
            local prevAt = lastHealthAt[uKey] or -10
            if ctx.t - prevAt < 0.10 then return end
            lastHealthAt[uKey] = ctx.t
        end
        local apis = {}
        if event == "UNIT_COMBAT" then
            -- 动作类型(arg2)、标志(arg3)与伤害数字是否机密(arg4)
            local _, action, flags, amount, school = ...
            PushEntry({
                ev = event,
                ctx = ctx,
                args = {
                    n = 5,
                    v = {
                        PackValue(unit, false),
                        PackValue(action, false),
                        PackValue(flags, false),
                        PackValue(amount, false),
                        PackValue(school, false),
                    },
                },
                apis = {
                    UnitHealth = CaptureAPI(_G.UnitHealth, nil, uKey),
                    UnitHealthMax = CaptureAPI(_G.UnitHealthMax, nil, uKey),
                },
            })
            return
        elseif event == "UNIT_ABSORB_AMOUNT_CHANGED" or event == "UNIT_HEAL_ABSORB_AMOUNT_CHANGED" or event == "UNIT_HEAL_PREDICTION" then
            apis.healPredict = CaptureHealPredictAndAbsorb(uKey)
            apis.UnitHealthMax = CaptureAPI(_G.UnitHealthMax, nil, uKey)
        elseif event == "UNIT_POWER_FREQUENT" or event == "UNIT_MAXPOWER" or event == "UNIT_DISPLAYPOWER" then
            apis.UnitPower = CaptureAPI(_G.UnitPower, nil, uKey)
            apis.UnitPowerMax = CaptureAPI(_G.UnitPowerMax, nil, uKey)
            apis.UnitPowerType = CaptureAPI(_G.UnitPowerType, nil, uKey)
        else
            apis.UnitHealth = CaptureAPI(_G.UnitHealth, nil, uKey)
            apis.UnitHealthMax = CaptureAPI(_G.UnitHealthMax, nil, uKey)
        end
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = apis,
        })
        return
    end

    -- 目标切换、宠物变更、经验与声望更新
    if event == "PLAYER_TARGET_CHANGED" or event == "UNIT_PET" or event == "PLAYER_XP_UPDATE" or event == "UPDATE_FACTION" then
        local apis = {}
        if event == "PLAYER_TARGET_CHANGED" then
            apis.UnitExists = CaptureAPI(_G.UnitExists, nil, "target")
            apis.UnitHealth = CaptureAPI(_G.UnitHealth, nil, "target")
            apis.UnitHealthMax = CaptureAPI(_G.UnitHealthMax, nil, "target")
            apis.UnitPower = CaptureAPI(_G.UnitPower, nil, "target")
            apis.UnitPowerMax = CaptureAPI(_G.UnitPowerMax, nil, "target")
            apis.healPredict = CaptureHealPredictAndAbsorb("target")
            apis.UnitCastingInfo = CaptureAPI(_G.UnitCastingInfo, { [7] = true }, "target")
            apis.UnitCastingDuration = CaptureDurationObject(_G.UnitCastingDuration, "target")
        elseif event == "UNIT_PET" then
            apis.UnitExistsPet = CaptureAPI(_G.UnitExists, nil, "pet")
            apis.UnitHealthPet = CaptureAPI(_G.UnitHealth, nil, "pet")
            apis.UnitHealthMaxPet = CaptureAPI(_G.UnitHealthMax, nil, "pet")
        elseif event == "PLAYER_XP_UPDATE" then
            apis.UnitXP = CaptureAPI(_G.UnitXP, nil, "player")
            apis.UnitXPMax = CaptureAPI(_G.UnitXPMax, nil, "player")
        end
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = apis,
        })
        return
    end

    -- 战斗与首领战状态切换
    if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED"
        or event == "ENCOUNTER_START" or event == "ENCOUNTER_END"
        or event == "GROUP_ROSTER_UPDATE" then
        local apis = CaptureEnvironmentVitals()
        for i = 1, #EXTRA_HOOKS do
            pcall(EXTRA_HOOKS[i], event, ctx, apis, ...)
        end
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = apis,
        })
        return
    end

    -- 其它扩展注册事件（由扩展钩子决定是否丢弃/限流并填充 apis）
    local apis = {}
    local accept = true
    for i = 1, #EXTRA_HOOKS do
        local okH, keep = pcall(EXTRA_HOOKS[i], event, ctx, apis, ...)
        if okH and keep == false then
            accept = false
            break
        end
    end
    if accept then
        PushEntry({
            ev = event,
            ctx = ctx,
            args = PackTuple(nil, ...),
            apis = apis,
        })
    end
end

recFrame:SetScript("OnEvent", OnRecordEvent)
recUnitFrame2:SetScript("OnEvent", function(self, event, ...)
    local u = F.PlainString(select(1, ...), nil)
    if u ~= "pet" and u ~= "targettarget" then return end
    OnRecordEvent(self, event, ...)
end)

----------------------------------------------------------------------
--  状态机：只录一次、副本内重载续录、离本即停并提示一次
----------------------------------------------------------------------
local function IsSameInstance(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    if a.instID and b.instID then
        return a.instID == b.instID and a.instType == b.instType
    end
    return a.instName == b.instName and a.instType == b.instType
end

local function StartSession(instType, instName, instID, reason)
    local db = EnsureDB()
    local buildVer, buildNum, buildDate, buildToc = nil, nil, nil, nil
    if type(_G.GetBuildInfo) == "function" then
        local ok, v, b, d, toc = pcall(_G.GetBuildInfo)
        if ok then
            buildVer = F.PlainString(v, nil)
            buildNum = F.PlainString(b, nil)
            buildDate = F.PlainString(d, nil)
            buildToc = F.PlainNumber(toc, nil)
        end
    end
    db.currentSession = {
        id = NowStamp(),
        startedAt = NowStamp(),
        addonVersion = F.VERSION,
        locale = _G.GetLocale and F.PlainString(_G.GetLocale(), "") or "",
        build = { version = buildVer, build = buildNum, date = buildDate, interface = buildToc },
        instanceType = instType or "none",
        instanceName = instName or "Unknown",
        instanceID = instID,
        reason = reason or "auto",
        ring = {},
        head = 1,
        count = 0,
        dropped = 0,
        seq = 0,
    }
    db.recording = true
    db.activeInstance = { instType = instType, instName = instName, instID = instID }
    SyncRecordEventRegistration(true)

    local ctx = CaptureContext()
    local apis = CaptureEnvironmentVitals()
    apis.weaponEnchants = CaptureWeaponEnchants()
    apis.nativeRoll = CaptureNativeRollFrames()
    apis.activeRollIDs = CaptureActiveRollIDs()
    PushEntry({
        ev = "SESSION_START",
        ctx = ctx,
        args = { n = 1, v = { PackValue(reason or "auto", false) } },
        apis = apis,
    })
    if REC.UpdateMarkButton then REC.UpdateMarkButton() end
end

local function StopSession(reason, silent)
    local db = EnsureDB()
    local wasRecording = db.recording == true
    local savedCount = 0
    local instName = nil
    if wasRecording and type(db.currentSession) == "table" then
        local sess = db.currentSession
        PushEntry({
            ev = "SESSION_END",
            ctx = CaptureContext(),
            args = { n = 1, v = { PackValue(reason or "leave", false) } },
            apis = CaptureEnvironmentVitals(),
        })
        local entries = MaterializeRing(sess)
        sess.endedAt = NowStamp()
        sess.endReason = reason or "leave"
        sess.count = #entries
        savedCount = sess.count
        instName = sess.instanceName
        db.sessions[#db.sessions + 1] = sess
        db.lastSession = {
            startedAt = sess.startedAt,
            endedAt = sess.endedAt,
            instanceName = sess.instanceName,
            instanceType = sess.instanceType,
            count = sess.count,
            dropped = sess.dropped or 0,
        }
        db.currentSession = nil
        EnforceTotalCaps(db)
    end
    db.recording = false
    db.armed = false
    db.activeInstance = nil
    SyncRecordEventRegistration(false)
    if REC.UpdateMarkButton then REC.UpdateMarkButton() end

    if wasRecording and not silent then
        F.Print("本次副本录像已保存（" .. tostring(instName or "副本") .. "，共 " .. tostring(savedCount)
            .. " 条），/reload 或下线后告诉 Gemini「录像好了」即可。需要再次录制时输入 /kk rec on。")
    end
end

local function EvaluateInstanceTransition(evName, isInitialLogin, isReloadingUi)
    local db = EnsureDB()
    local isCombatInst, _, instType, instName, instID = ReadInstanceInfoSafe()
    local curInfo = { instType = instType, instName = instName, instID = instID }

    if db.recording then
        if isCombatInst then
            if db.activeInstance and not IsSameInstance(db.activeInstance, curInfo) then
                -- 切到了另一个副本：结束前一次单次录像
                StopSession("instance_changed", false)
            else
                -- 仍在同一个副本内（包括副本内 /reload 或掉线重连）：继续同一次录像
                SyncRecordEventRegistration(true)
                PushEntry({
                    ev = evName or "PLAYER_ENTERING_WORLD",
                    ctx = CaptureContext(),
                    args = PackTuple(nil, isInitialLogin, isReloadingUi),
                    apis = CaptureEnvironmentVitals(),
                })
            end
        else
            -- 离开副本回到野外/主城：自动停止并退出待录状态
            StopSession("left_instance", false)
        end
        return
    end

    if db.armed then
        if isCombatInst then
            StartSession(instType, instName, instID, "armed_enter")
            if evName == "PLAYER_ENTERING_WORLD" then
                PushEntry({
                    ev = "PLAYER_ENTERING_WORLD",
                    ctx = CaptureContext(),
                    args = PackTuple(nil, isInitialLogin, isReloadingUi),
                    apis = CaptureEnvironmentVitals(),
                })
            end
        end
        -- 野外/主城不消耗待录状态
    end
end

----------------------------------------------------------------------
--  公开接口与扩展钩子（供命令、测试与视觉升级扩展使用）
----------------------------------------------------------------------
function REC.GetDB()
    return EnsureDB()
end

function REC.GetState()
    local db = EnsureDB()
    local curCount = 0
    if type(db.currentSession) == "table" then
        curCount = db.currentSession.count or (type(db.currentSession.entries) == "table" and #db.currentSession.entries or 0)
    end
    local totalSaved = 0
    for i = 1, #db.sessions do
        local e = db.sessions[i].entries
        totalSaved = totalSaved + (type(e) == "table" and #e or 0)
    end
    return {
        armed = db.armed == true,
        recording = db.recording == true,
        currentCount = curCount,
        savedSessions = #db.sessions,
        totalSavedEntries = totalSaved,
        activeInstance = db.activeInstance,
        lastSession = db.lastSession,
    }
end

-- 供后续功能（如视觉升级任务）注册新增自动待录批次标记
function REC.EnsureAutoArm(flagKey)
    if type(flagKey) ~= "string" or flagKey == "" then return false end
    local db = EnsureDB()
    if not db.autoArmFlags[flagKey] then
        db.autoArmFlags[flagKey] = true
        if not db.recording then
            db.armed = true
        end
        return true
    end
    return false
end

-- 供后续功能扩展额外录制事件与钩子（保持单框架、无重复注册）
function REC.RegisterExtension(opts)
    if type(opts) ~= "table" then return end
    if type(opts.events) == "table" then
        for i = 1, #opts.events do
            EXTRA_EVENTS[#EXTRA_EVENTS + 1] = opts.events[i]
        end
    end
    if type(opts.unitEvents) == "table" then
        for i = 1, #opts.unitEvents do
            EXTRA_UNIT_EVENTS[#EXTRA_UNIT_EVENTS + 1] = opts.unitEvents[i]
        end
    end
    if type(opts.onEvent) == "function" then
        EXTRA_HOOKS[#EXTRA_HOOKS + 1] = opts.onEvent
    end
    if type(opts.autoArmKey) == "string" then
        REC._pendingAutoArmKeys = REC._pendingAutoArmKeys or {}
        REC._pendingAutoArmKeys[#REC._pendingAutoArmKeys + 1] = opts.autoArmKey
    end
    if EnsureDB().recording then
        SyncRecordEventRegistration(true)
    end
end

-- 暴露安全打包助手给扩展使用
REC.PackValue = PackValue
REC.PackTuple = PackTuple
REC.CaptureAPI = CaptureAPI

function REC.Arm()
    local db = EnsureDB()
    db.armed = true
    local isCombatInst, _, instType, instName, instID = ReadInstanceInfoSafe()
    if isCombatInst then
        if not db.recording then
            StartSession(instType, instName, instID, "manual_in_instance")
            F.Print("当前已在副本内（" .. tostring(instName or instType) .. "），已立即开始录制，离开副本后自动停止。")
        else
            F.Print("已在录制当前副本，离开副本后自动停止。")
        end
    else
        F.Print("已开启单次待录：下一次进入副本自动开始录制，离开副本自动停止并退出待录。")
    end
end

function REC.Stop()
    local db = EnsureDB()
    local wasRec = db.recording == true
    local wasArmed = db.armed == true
    if wasRec then
        StopSession("manual_off", false)
    else
        db.armed = false
        db.activeInstance = nil
        SyncRecordEventRegistration(false)
        if wasArmed then
            F.Print("已退出待录状态（已有录像数据已保留）。")
        else
            F.Print("当前未在录制也未待录（已有录像数据已保留）。")
        end
    end
end

function REC.Clear()
    local db = EnsureDB()
    if db.recording then
        db.recording = false
        db.activeInstance = nil
        SyncRecordEventRegistration(false)
    end
    db.currentSession = nil
    db.sessions = {}
    db.lastSession = nil
    if REC.UpdateMarkButton then REC.UpdateMarkButton() end
    F.Print("已清空全部实机录像数据（不会重新触发首次自动待录）。")
end

function REC.PrintStatus()
    local st = REC.GetState()
    F.Print("实机录制状态：待录=" .. (st.armed and "|cff52d669是|r" or "|cff888888否|r")
        .. " | 正在录=" .. (st.recording and "|cffffd166是|r" or "|cff888888否|r")
        .. " | 当前条数=" .. tostring(st.currentCount)
        .. " | 已存会话=" .. tostring(st.savedSessions)
        .. "（共 " .. tostring(st.totalSavedEntries) .. " 条）")
    if st.lastSession then
        _G.print("  上次录像：" .. tostring(st.lastSession.instanceName or "?")
            .. "（" .. tostring(st.lastSession.instanceType or "?") .. "）"
            .. " | 时间=" .. tostring(st.lastSession.endedAt or st.lastSession.startedAt or "?")
            .. " | 条数=" .. tostring(st.lastSession.count or 0))
    end
    return st
end

function REC.Mark(note)
    local cleanNote = F.PlainString(note, "") or ""
    cleanNote = cleanNote:gsub("^%s+", ""):gsub("%s+$", "")
    local db = EnsureDB()
    local snap = CaptureClickCheckForMark()
    if db.recording then
        PushEntry({
            ev = "USER_MARK",
            ctx = CaptureContext(),
            note = cleanNote,
            clickcheck = snap,
            apis = {
                nativeRoll = CaptureNativeRollFrames(),
                vitals = CaptureEnvironmentVitals(),
            },
        })
        F.Print("已在录像中打标：" .. (cleanNote ~= "" and cleanNote or "（无备注）")
            .. "（鼠标下框体=" .. tostring(#(snap.mouseFoci or {}))
            .. "，疑似隐形挡点击=" .. tostring(#(snap.invisibleBlockers or {})) .. "）")
    else
        if F._Diagnostics and type(F._Diagnostics.ClickCheck) == "function" then
            F._Diagnostics.ClickCheck("")
        else
            F.Print("鼠标下方框体数=" .. tostring(#(snap.mouseFoci or {})))
            for i = 1, #(snap.mouseFoci or {}) do
                local r = snap.mouseFoci[i]
                _G.print("  #" .. tostring(i) .. " " .. tostring(r.name) .. " [" .. tostring(r.strata) .. ":" .. tostring(r.level) .. "] a=" .. tostring(r.alpha) .. " click=" .. tostring(r.mouseClick))
            end
        end
        F.Print("当前没有在录制（输入 /kk rec on 可开启下一次副本录制）。")
    end
    return snap
end

-- 录制中显示一个可拖动的小「记」按钮：副本里不用打字，点一下就是一次现场标记。
local markButton
local function SaveMarkButtonPos(btn)
    local point, _, relPoint, x, y = btn:GetPoint(1)
    if point then
        EnsureDB().markPos = { point = point, relPoint = relPoint, x = x, y = y }
    end
end

local function EnsureMarkButton()
    if markButton then return markButton end
    local btn = CreateFrame("Button", "kkowoUIRecMarkButton", _G.UIParent)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("MEDIUM")
    btn:SetClampedToScreen(true)
    btn:SetMovable(true)
    btn:RegisterForDrag("LeftButton")
    F.SkinFrame(btn, { window = false })

    local dot = btn:CreateTexture(nil, "ARTWORK")
    dot:SetSize(7, 7)
    dot:SetPoint("CENTER", btn, "CENTER", 0, 5)
    dot:SetTexture("Interface\\Common\\Indicator-Yellow")
    dot:SetVertexColor(1.00, 0.74, 0.32, 0.96)
    local fs = F.CreateText(btn, "tiny", "CENTER")
    fs:SetPoint("BOTTOM", btn, "BOTTOM", 0, 3)
    fs:SetText("记")

    btn:SetScript("OnClick", function()
        if REC.Mark then REC.Mark("") end
    end)
    btn:SetScript("OnDragStart", function(self)
        if F.IsUnlocked and F.IsUnlocked() then return end
        self:StartMoving()
    end)
    btn:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveMarkButtonPos(self)
    end)
    btn:SetScript("OnEnter", function(self)
        local tt = _G.GameTooltip
        if not tt then return end
        tt:SetOwner(self, "ANCHOR_RIGHT")
        tt:AddLine("验收标记", 0.92, 0.94, 1.00)
        tt:AddLine("点击记录当前区域 / 实例 / 战斗 / 鼠标框体。", 0.72, 0.75, 0.82)
        tt:AddLine("拖动可移动；不需要时不用管，离开副本自动收起。", 0.60, 0.64, 0.72)
        tt:Show()
    end)
    btn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    local pos = EnsureDB().markPos
    if type(pos) == "table" and type(pos.point) == "string" then
        btn:SetPoint(pos.point, _G.UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
    else
        btn:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 12, -96)
    end
    btn:Hide()
    markButton = btn
    return btn
end

function REC.UpdateMarkButton()
    local db = EnsureDB()
    if db.recording ~= true then
        if markButton then markButton:Hide() end
        return
    end
    local btn = EnsureMarkButton()
    btn:Show()
end

function REC.HandleSlash(rest)
    local raw = F.PlainString(rest, "") or ""
    raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
    local sub, arg = raw:match("^(%S+)%s*(.*)$")
    sub = (sub or ""):lower()
    if sub == "on" or sub == "arm" or sub == "start" then
        REC.Arm()
    elseif sub == "off" or sub == "stop" then
        REC.Stop()
    elseif sub == "clear" or sub == "reset" then
        REC.Clear()
    elseif sub == "mark" or sub == "m" then
        REC.Mark(arg)
        if arg and arg ~= "" then FieldLog.Mark(arg) end
    elseif sub == "log" or sub == "fieldlog" then
        if arg == "dump" or arg == "tail" then
            FieldLog.Dump(30)
        elseif arg == "cleu" or arg == "combat" then
            FieldLog.DumpCLEU(30)
        elseif arg and arg ~= "" then
            FieldLog.Mark(arg)
            F.Print("已记录现场日志标记。")
        else
            FieldLog.Status()
        end
    elseif sub == "status" or sub == "" then
        REC.PrintStatus()
    else
        F.Print("用法：/kk rec [on|off|status|clear|mark <备注>|log [dump|cleu|<备注>]]")
    end
end

----------------------------------------------------------------------
--  开图卡顿探针（/kk mapperf）：只读 C_AddOnProfiler，每次打开世界地图后
--  约 2 秒内逐帧累计每个插件的耗时（LastTime，毫秒）与整帧时长，找出开图卡顿的插件。
--  关闭时零开销（不建 OnUpdate）；开启后待机每帧只读一次 WorldMapFrame:IsShown()。
--  开启状态跨 /reload 保留（登录后第一次开图通常最卡，也要测到）；
--  结果写入 kkowoUIRecordDB.mapPerf（/reload 或下线后落盘），不含角色名/服务器/坐标。
----------------------------------------------------------------------
do
    local MP = {}
    F.MapPerf = MP

    local WINDOW_SEC = 2.0
    local MAX_FRAMES = 600
    local MAX_RUNS = 12
    local TOP_N = 12
    local HITCH_MS = 50
    local HEAD_FRAMES = 6       -- 开图后前几帧逐帧记下（看卡在开图当帧还是之后）
    local CLOSE_SEC = 1.0       -- 关图后统计多久（关图保温等收尾工作）

    local probe, win, closeWin
    local wasShown = false
    local opensSinceLogin = 0

    local function Profiler()
        local P = _G.C_AddOnProfiler
        local M = _G.Enum and _G.Enum.AddOnProfilerMetric
        if not (P and M and M.LastTime and P.GetAddOnMetric) then return nil end
        if P.IsEnabled then
            local ok, en = pcall(P.IsEnabled)
            if ok and en == false then return nil end
        end
        return P, M.LastTime
    end

    local function MetricOf(fn, ...)
        if type(fn) ~= "function" then return nil end
        local ok, v = pcall(fn, ...)
        if not ok then return nil end
        return F.PlainNumber(v, nil)
    end

    local function PerfDB()
        local db = EnsureDB()
        if type(db.mapPerf) ~= "table" then db.mapPerf = {} end
        local mp = db.mapPerf
        if type(mp.runs) ~= "table" then mp.runs = {} end
        return mp
    end

    local function LoadedAddOns()
        local list = {}
        local CA = _G.C_AddOns
        if not (CA and CA.GetNumAddOns and CA.GetAddOnInfo and CA.IsAddOnLoaded) then return list end
        local okN, n = pcall(CA.GetNumAddOns)
        n = okN and F.PlainNumber(n, 0) or 0
        for i = 1, n do
            local okI, name = pcall(CA.GetAddOnInfo, i)
            name = okI and F.PlainString(name, nil) or nil
            if name then
                local okL, loaded = pcall(CA.IsAddOnLoaded, name)
                if okL and loaded == true then list[#list + 1] = name end
            end
        end
        return list
    end

    local function GarbageKB()
        local cg = _G.collectgarbage
        if type(cg) ~= "function" then return nil end
        local ok, kb = pcall(cg, "count")
        return ok and F.PlainNumber(kb, nil) or nil
    end

    local function Round1(v)
        return math_floor((v or 0) * 10 + 0.5) / 10
    end

    local function MapID()
        local wm = _G.WorldMapFrame
        if wm and wm.GetMapID then
            local ok, id = pcall(wm.GetMapID, wm)
            if ok then return F.PlainNumber(id, nil) end
        end
        return nil
    end

    -- OpenMap 的只读状态：贴图保温开关（/openmap warm）、kkowo 性能补丁版本、是否拼接大地图
    local function OpenMapState()
        local db = _G.OpenMapDB
        local wmdb = (type(db) == "table" and type(db.worldmap) == "table") and db.worldmap or nil
        local warm
        if wmdb then warm = (wmdb.keepWarm ~= false) end
        local stitched
        local api = _G.OpenMapAPI
        if type(api) == "table" and type(api.IsStitched) == "function" then
            local ok, s = pcall(api.IsStitched)
            if ok then stitched = (s == true) end
        end
        return warm, F.PlainNumber(_G.OPENMAP_KKOWO_PERF_VER, nil), stitched
    end

    local function Sample(elapsed)
        local w = win
        local P, LAST = Profiler()
        if not (w and P) then return end
        local frameMs = (F.PlainNumber(elapsed, 0) or 0) * 1000
        w.frames = w.frames + 1
        w.frameSum = w.frameSum + frameMs
        if frameMs > w.frameMax then w.frameMax, w.maxAt = frameMs, w.frames end
        if frameMs >= HITCH_MS then w.hitches = w.hitches + 1 end
        if w.frames <= HEAD_FRAMES then w.head[w.frames] = Round1(frameMs) end
        local sum, peak = w.sum, w.peak
        for i = 1, #w.names do
            local name = w.names[i]
            local v = MetricOf(P.GetAddOnMetric, name, LAST)
            if v and v > 0 then
                sum[name] = (sum[name] or 0) + v
                if v > (peak[name] or 0) then peak[name] = v end
            end
        end
        local all = MetricOf(P.GetOverallMetric, LAST)
        if all then
            w.addonSum = w.addonSum + all
            if all > w.addonPeak then w.addonPeak = all end
        end
        if w.frames <= HEAD_FRAMES then w.headAddon[w.frames] = Round1(all or 0) end
        local app = MetricOf(P.GetApplicationMetric, LAST)
        if app and app > w.appPeak then w.appPeak = app end
    end

    local function StartWindow()
        if not Profiler() then return end
        opensSinceLogin = opensSinceLogin + 1
        local warm, omVer, stitched = OpenMapState()
        win = {
            t0 = GetTime(), frames = 0, frameSum = 0, frameMax = 0, maxAt = 0, hitches = 0,
            addonSum = 0, addonPeak = 0, appPeak = 0, head = {}, headAddon = {},
            sum = {}, peak = {}, names = LoadedAddOns(),
            open = opensSinceLogin, kb0 = GarbageKB(), combat = InCombatLockdown() and true or false,
            warm = warm, omVer = omVer, stitched = stitched,
        }
    end

    local function WarmText(warm)
        if warm == nil then return "" end
        return warm and "，保温开" or "，保温关"
    end

    local function Finish()
        local w = win
        win = nil
        if not w then return end
        local top = {}
        for name, total in pairs(w.sum) do
            top[#top + 1] = { name = name, ms = Round1(total), peak = Round1(w.peak[name]) }
        end
        table.sort(top, function(a, b) return a.ms > b.ms end)
        for i = #top, TOP_N + 1, -1 do top[i] = nil end
        local kb1 = GarbageKB()
        local run = {
            at = NowStamp(),
            open = w.open,
            first = (w.open == 1),
            combat = w.combat,
            mapID = MapID(),
            frames = w.frames,
            sec = Round1(GetTime() - w.t0),
            frameMaxMs = Round1(w.frameMax),
            frameSumMs = Round1(w.frameSum),
            hitches = w.hitches,
            addonSumMs = Round1(w.addonSum),
            addonPeakMs = Round1(w.addonPeak),
            appPeakMs = Round1(w.appPeak),
            luaKB = (w.kb0 and kb1) and math_floor(kb1 - w.kb0 + 0.5) or nil,
            top = top,
            maxAt = w.maxAt,
            head = w.head,
            headAddon = w.headAddon,
            warm = w.warm,
            omVer = w.omVer,
            stitched = w.stitched,
            closeMaxMs = w.closeMax and Round1(w.closeMax) or nil,
        }
        w.run = run   -- （关图统计若在本窗口结束后才收尾，直接写到这条记录上）
        local runs = PerfDB().runs
        runs[#runs + 1] = run
        while #runs > MAX_RUNS do table.remove(runs, 1) end
        local parts = {}
        for i = 1, math_min(3, #top) do
            parts[#parts + 1] = string.format("%s %.0f", top[i].name, top[i].ms)
        end
        F.Print(string.format("开图测量 #%d%s%s：最长一帧 %.0f ms（第 %d 帧），卡顿帧 %d，2 秒内插件合计 %.0f ms；最多：%s",
            run.open, run.first and "（登录后首次）" or "", WarmText(run.warm), run.frameMaxMs, run.maxAt or 0,
            run.hitches, run.addonSumMs, #parts > 0 and table.concat(parts, " / ") or "无"))
    end

    -- 关图后 CLOSE_SEC 秒内的最长一帧，记到这次开图的记录上
    local function CloseFinish(c)
        if closeWin == c then closeWin = nil end
        local t = c.target
        if not t then return end
        if t.run then
            t.run.closeMaxMs = Round1(c.max)
        elseif t == win then
            t.closeMax = c.max
        elseif t.open then
            t.closeMaxMs = Round1(c.max)
        end
        F.Print(string.format("关图测量：关图后最长一帧 %.0f ms", c.max))
    end

    local function CloseSample(elapsed)
        local c = closeWin
        if not c then return end
        local ms = (F.PlainNumber(elapsed, 0) or 0) * 1000
        if ms > c.max then c.max = ms end
        if (GetTime() - c.t0) >= CLOSE_SEC then CloseFinish(c) end
    end

    local function OnUpdate(_, elapsed)
        local wm = _G.WorldMapFrame
        local shown = false
        if wm and wm.IsShown then
            local ok, s = pcall(wm.IsShown, wm)
            shown = ok and s == true
        end
        if win then
            Sample(elapsed)
            if (GetTime() - win.t0) >= WINDOW_SEC or win.frames >= MAX_FRAMES then Finish() end
        elseif shown and not wasShown then
            StartWindow()
            if win then Sample(elapsed) end
        end
        if wasShown and not shown then
            if closeWin then CloseFinish(closeWin) end   -- （1 秒内又关了一次：上一次先按已测到的收尾）
            local runs = PerfDB().runs
            closeWin = { t0 = GetTime(), max = 0, target = win or runs[#runs] }
        end
        if closeWin then CloseSample(elapsed) end
        wasShown = shown
    end

    local function Start()
        if not Profiler() then
            F.Print("此客户端没有可用的插件性能计时（C_AddOnProfiler），无法测量。")
            return false
        end
        probe = probe or CreateFrame("Frame")
        local wm = _G.WorldMapFrame
        wasShown = (wm and wm.IsShown and wm:IsShown()) and true or false
        probe:SetScript("OnUpdate", OnUpdate)
        return true
    end

    local function Stop()
        if probe then probe:SetScript("OnUpdate", nil) end
        win, closeWin = nil, nil
    end

    function MP.OnLogin()
        if PerfDB().armed == true then Start() end
    end

    function MP.Report()
        local runs = PerfDB().runs
        if #runs == 0 then
            F.Print("还没有开图测量数据：/kk mapperf on 后打开地图（M）几次。")
            return
        end
        F.Print("—— 最近 " .. #runs .. " 次开图测量（每次统计开图后约 2 秒）——")
        for _, r in ipairs(runs) do
            local parts = {}
            for i = 1, math_min(5, #(r.top or {})) do
                local t = r.top[i]
                parts[#parts + 1] = string.format("%s %.0f(峰%.0f)", t.name, t.ms, t.peak or 0)
            end
            local head = {}
            for i = 1, #(r.head or {}) do head[i] = string.format("%.0f", r.head[i]) end
            _G.print(string.format("  #%d%s%s 最长帧 %.0fms(第%d帧) 前几帧 %s 关图后 %sms 卡顿帧 %d 插件合计 %.0fms Lua +%sKB | %s",
                r.open or 0, r.first and "首" or "", WarmText(r.warm), r.frameMaxMs or 0, r.maxAt or 0,
                #head > 0 and table.concat(head, "/") or "?",
                r.closeMaxMs and string.format("%.0f", r.closeMaxMs) or "?",
                r.hitches or 0, r.addonSumMs or 0, tostring(r.luaKB or "?"), table.concat(parts, " / ")))
        end
    end

    function MP.HandleSlash(rest)
        local sub = ((F.PlainString(rest, "") or ""):gsub("^%s+", ""):gsub("%s+$", "")):lower()
        local mp = PerfDB()
        if sub == "on" or sub == "start" then
            mp.armed = true
            if Start() then
                F.Print("开图测量已开启（/reload 后仍保持）。先 /reload，再按 M 开关地图 4~5 次，每次停 2 秒；"
                    .. "然后 /kk mapperf report 查看，/kk mapperf off 关闭。")
            end
        elseif sub == "off" or sub == "stop" then
            mp.armed = false
            Stop()
            F.Print("开图测量已关闭（数据保留，/reload 后写入存档）。")
        elseif sub == "clear" or sub == "reset" then
            mp.runs = {}
            F.Print("已清空开图测量数据。")
        elseif sub == "report" or sub == "" then
            MP.Report()
        else
            F.Print("用法：/kk mapperf [on|off|report|clear]")
        end
    end
end

----------------------------------------------------------------------
--  常驻守望事件：仅 3 个低频生命周期事件，未录制时 0 额外负载
----------------------------------------------------------------------
watchFrame:RegisterEvent("PLAYER_LOGIN")
watchFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
watchFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
watchFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
watchFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
watchFrame:RegisterEvent("PLAYER_LOGOUT")
watchFrame:RegisterEvent("ADDON_ACTION_BLOCKED")
watchFrame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
watchFrame:RegisterEvent("LUA_WARNING")
watchFrame:RegisterEvent("ENCOUNTER_START")
watchFrame:RegisterEvent("ENCOUNTER_END")
watchFrame:RegisterEvent("START_LOOT_ROLL")
watchFrame:RegisterEvent("CONFIRM_LOOT_ROLL")
watchFrame:RegisterEvent("CANCEL_LOOT_ROLL")
watchFrame:SetScript("OnEvent", function(_, event, a1, a2, a3, a4, a5)
    if event == "PLAYER_LOGIN" then
        FieldLog.Note("session", "login")
        REC.EnsureAutoArm(AUTO_ARM_KEY)
        REC.EnsureAutoArm(AUTO_ARM_KEY_V2)
        REC.EnsureAutoArm(AUTO_ARM_KEY_V3)
        if type(REC._pendingAutoArmKeys) == "table" then
            for i = 1, #REC._pendingAutoArmKeys do
                REC.EnsureAutoArm(REC._pendingAutoArmKeys[i])
            end
        end
        -- 若上次在副本内 /reload 后重登，尽快恢复事件监听
        local db = EnsureDB()
        if db.recording then
            SyncRecordEventRegistration(true)
        end
        if REC.UpdateMarkButton then REC.UpdateMarkButton() end
        if F.MapPerf and F.MapPerf.OnLogin then F.MapPerf.OnLogin() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        local zone, instType = FieldContext()
        FieldLog.Note("scene", "enter", { zone = zone, instanceType = instType })
        FieldLog.Note("zone", "enter", { zone = zone, instanceType = instType })
        EvaluateInstanceTransition("PLAYER_ENTERING_WORLD", a1, a2)
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        local zone, instType = FieldContext()
        FieldLog.Note("scene", "change", { zone = zone, instanceType = instType })
        FieldLog.Note("zone", "change", { zone = zone, instanceType = instType })
        EvaluateInstanceTransition("ZONE_CHANGED_NEW_AREA", nil, nil)
    elseif event == "ENCOUNTER_START" then
        FieldLog.Note("encounter", "start", { name = a2, difficulty = a3, groupSize = a4 })
    elseif event == "ENCOUNTER_END" then
        FieldLog.Note("encounter", "end", { name = a2, difficulty = a3, groupSize = a4, success = a5 })
    elseif event == "START_LOOT_ROLL" then
        FieldLog.Note("roll", "start", { rollID = a1, item = SafeRollItemName(a1) })
    elseif event == "CONFIRM_LOOT_ROLL" then
        FieldLog.Note("roll", "confirm", { rollID = a1, rollType = a2 })
    elseif event == "CANCEL_LOOT_ROLL" then
        FieldLog.Note("roll", "cancel", { rollID = a1 })
    else
        FieldEvent(event, event, a1, a2)
    end
end)
