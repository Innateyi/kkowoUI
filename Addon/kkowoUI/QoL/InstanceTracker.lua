----------------------------------------------------------------------
--  kkowoUI — QoL/InstanceTracker.lua
--  副本爆本计时 + 多角色 CD 追踪 + DaylightUI DataText 接入（instances 与 xprate）
--    • 滚动 1 小时（默认 5 次上限）与 24 小时（默认 30 次上限）进本计数与解锁倒计时
--    • 智能续接同一未重置副本（跑尸 / /reload / 1 小时内重进不重复计爆本）
--    • 单趟刷本耗时 / 经验 / 金币自动汇总，出本可选播报
--    • 注册两个 DaylightUI DataText：
--        1) "instances" — 显示 1 小时爆本计数，点击切换爆本明细面板，悬停看全账号进度
--        2) "xprate"    — 显示经验速率（XP/时）与可交任务经验预测，右键重置统计
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local math_ceil, math_floor, math_max, math_min = math.ceil, math.floor, math.max, math.min
local string_format = string.format
local table_remove, table_sort = table.remove, table.sort
local CreateFrame = CreateFrame
local C_Timer = _G.C_Timer
local GetTime = GetTime

local mod = F.RegisterModule("instanceTracker", {
    title = "爆本与经验速率",
    desc = "追踪每小时爆本倒计时、多角色副本 CD，并向 DaylightUI 信息条注册「爆本」与「经验速率」两枚数据文本。",
    group = "qol",
    order = 45,
    defaults = {
        enabled = true,
        hourCap = 5,
        dayCap = 30,
        announceRunSummary = true,
        entries = {},
        recentRuns = {},
        lockouts = {},
        lastByChar = {},
    },
})

local HOUR_SEC = 3600
local DAY_SEC = 86400
local MAX_RECENT_RUNS = 15

local activeRun = nil
local panelFrame = nil
local panelTicker = nil
local panelRows = {}
local scratchTimes = {}
local dataTextsRegistered = false
local cachedQuestXP = 0
local questXPDirty = true

-- 升级还需击杀数估算（纯事件驱动，无 OnUpdate）
local KILL_WINDOW_SIZE = 10
local QUEST_XP_IGNORE_WINDOW = 2.0
local QUEST_XP_ROLLBACK_WINDOW = 0.5
local killXPHistory = {}
local lastQuestTurnInAt = -100
local lastKillSampleAt = -100
local killPrevXP = nil
local killPrevMaxXP = nil
local killPrevLevel = nil
local killPendingLevel = nil

----------------------------------------------------------------------
--  1. 通用辅助
----------------------------------------------------------------------
local function NowEpoch()
    if type(_G.GetServerTime) == "function" then
        local ok, t = pcall(_G.GetServerTime)
        local n = ok and F.PlainNumber(t, nil) or nil
        if n and n > 0 then return n end
    end
    if type(_G.time) == "function" then
        local ok, t = pcall(_G.time)
        local n = ok and F.PlainNumber(t, nil) or nil
        if n and n > 0 then return n end
    end
    return 0
end

local function CurrentCharKey()
    if type(F.GetCharKey) == "function" then
        local k = F.GetCharKey()
        if type(k) == "string" and k ~= "" then return k end
    end
    return "当前角色"
end

local function GetCharLastEntry(db, charKey)
    if type(db.lastByChar) ~= "table" then db.lastByChar = {} end
    local rec = db.lastByChar[charKey]
    if type(rec) ~= "table" then
        rec = {}
        db.lastByChar[charKey] = rec
    end
    return rec
end

local function FormatDuration(sec)
    sec = math_max(0, math_floor(F.PlainNumber(sec, 0) or 0))
    local h = math_floor(sec / 3600)
    local m = math_floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then
        return string_format("%d时%02d分", h, m)
    elseif m > 0 then
        return string_format("%d分%02d秒", m, s)
    end
    return string_format("%d秒", s)
end

local function SafeMoney()
    if type(_G.GetMoney) ~= "function" then return 0 end
    local ok, m = pcall(_G.GetMoney)
    return ok and (F.PlainNumber(m, 0) or 0) or 0
end

local function SafeXP()
    if type(_G.UnitXP) ~= "function" then return 0 end
    local ok, x = pcall(_G.UnitXP, "player")
    return ok and (F.PlainNumber(x, 0) or 0) or 0
end

local function SafeXPMax()
    if type(_G.UnitXPMax) ~= "function" then return 0 end
    local ok, x = pcall(_G.UnitXPMax, "player")
    return ok and (F.PlainNumber(x, 0) or 0) or 0
end

local function SafeLevel()
    if type(_G.UnitLevel) ~= "function" then return 0 end
    local ok, lv = pcall(_G.UnitLevel, "player")
    return ok and (F.PlainNumber(lv, 0) or 0) or 0
end

----------------------------------------------------------------------
--  2. 爆本窗口与多角色进度计算
----------------------------------------------------------------------
local function PruneEntries(db, now)
    local entries = db.entries
    if type(entries) ~= "table" then
        db.entries = {}
        return db.entries
    end
    local cutoff = now - DAY_SEC
    for i = #entries, 1, -1 do
        local e = entries[i]
        local t = type(e) == "table" and F.PlainNumber(e.t, nil) or nil
        if not t or t < cutoff or t > now + 300 then
            table_remove(entries, i)
        end
    end
    return entries
end

local function ComputeWindowStats()
    local db = mod:GetDB()
    local now = NowEpoch()
    local entries = PruneEntries(db, now)
    local hourCap = math_max(1, F.PlainNumber(db.hourCap, 5) or 5)
    local dayCap = math_max(0, F.PlainNumber(db.dayCap, 30) or 30)

    local inHour, inDay = 0, 0
    for i = 1, #entries do
        local t = F.PlainNumber(entries[i].t, nil)
        if t and t <= now then
            if t > now - DAY_SEC then inDay = inDay + 1 end
            if t > now - HOUR_SEC then
                inHour = inHour + 1
                scratchTimes[inHour] = t
            end
        end
    end
    for i = #scratchTimes, inHour + 1, -1 do scratchTimes[i] = nil end
    if inHour > 1 then table_sort(scratchTimes) end

    local nextFreeSec = 0
    if inHour > 0 then
        local idx = (inHour >= hourCap) and (inHour - hourCap + 1) or 1
        nextFreeSec = math_max(0, (scratchTimes[idx] + HOUR_SEC) - now)
    end

    return {
        inHour = inHour,
        hourCap = hourCap,
        inDay = inDay,
        dayCap = dayCap,
        locked = inHour >= hourCap,
        nextFreeSec = nextFreeSec,
        now = now,
    }
end

local function RecordLockouts()
    if not mod._active then return end
    if type(_G.GetNumSavedInstances) ~= "function" or type(_G.GetSavedInstanceInfo) ~= "function" then
        return
    end
    local db = mod:GetDB()
    db.lockouts = type(db.lockouts) == "table" and db.lockouts or {}
    local now = NowEpoch()
    local okN, num = pcall(_G.GetNumSavedInstances)
    local count = okN and (F.PlainNumber(num, 0) or 0) or 0
    local list = {}
    for i = 1, count do
        local ok, name, id, reset, _, locked, extended, _, _, _, diffName, maxEnc, encProg = pcall(_G.GetSavedInstanceInfo, i)
        if ok then
            local cleanName = F.PlainString(name, nil)
            local cleanReset = F.PlainNumber(reset, 0) or 0
            local isLocked = (not F.IsSecret(locked) and locked == true)
                or (not F.IsSecret(extended) and extended == true)
            if cleanName and isLocked and cleanReset > 0 then
                list[#list + 1] = {
                    name = cleanName,
                    id = F.PlainNumber(id, 0) or 0,
                    resetAt = now + cleanReset,
                    diff = F.PlainString(diffName, "") or "",
                    done = F.PlainNumber(encProg, 0) or 0,
                    total = F.PlainNumber(maxEnc, 0) or 0,
                }
            end
        end
    end
    local key = CurrentCharKey()
    db.lockouts[key] = (#list > 0) and list or nil
end

local function CollectActiveLockouts()
    local db = mod:GetDB()
    local now = NowEpoch()
    local out = {}
    if type(db.lockouts) ~= "table" then return out end
    for charKey, list in pairs(db.lockouts) do
        if type(list) == "table" then
            for i = #list, 1, -1 do
                local item = list[i]
                local resetAt = type(item) == "table" and F.PlainNumber(item.resetAt, 0) or 0
                if resetAt <= now then
                    table_remove(list, i)
                else
                    out[#out + 1] = {
                        char = charKey,
                        name = item.name or "?",
                        diff = item.diff or "",
                        done = item.done or 0,
                        total = item.total or 0,
                        rem = resetAt - now,
                    }
                end
            end
            if #list == 0 then db.lockouts[charKey] = nil end
        end
    end
    table_sort(out, function(a, b)
        if a.char ~= b.char then return a.char < b.char end
        return a.rem < b.rem
    end)
    return out
end

local function OnPlayerXPUpdate()
    if activeRun then
        local curXP = SafeXP()
        local curMax = SafeXPMax()
        local curLv = SafeLevel()
        local delta = 0
        if curLv > (activeRun.lastLevel or curLv) then
            delta = math_max(0, (activeRun.lastXPMax or 0) - (activeRun.lastXP or 0)) + curXP
        else
            delta = math_max(0, curXP - (activeRun.lastXP or 0))
        end
        activeRun.xpGained = (activeRun.xpGained or 0) + delta
        activeRun.lastXP = curXP
        activeRun.lastXPMax = curMax
        activeRun.lastLevel = curLv
    end
end

local function FinishActiveRun(reason)
    if not activeRun then return end
    OnPlayerXPUpdate()
    local run = activeRun
    activeRun = nil
    local now = NowEpoch()
    local dur = math_max(0, now - (run.enteredAt or now))
    local xpGain = run.xpGained or 0
    local moneyDiff = SafeMoney() - (run.startMoney or 0)
    local db = mod:GetDB()
    db.recentRuns = type(db.recentRuns) == "table" and db.recentRuns or {}
    if dur >= 15 or xpGain > 0 then
        local rec = {
            name = run.name or "未知副本",
            duration = dur,
            xp = xpGain,
            money = moneyDiff,
            endedAt = now,
            char = run.char or CurrentCharKey(),
        }
        table_remove(db.recentRuns, MAX_RECENT_RUNS)
        for i = #db.recentRuns, 1, -1 do
            db.recentRuns[i + 1] = db.recentRuns[i]
        end
        db.recentRuns[1] = rec
        if db.announceRunSummary ~= false and reason ~= "logout" then
            local st = ComputeWindowStats()
            local xpPart = xpGain > 0 and (" | 经验 +" .. tostring(xpGain)) or ""
            local goldPart = moneyDiff ~= 0 and (" | 金币 " .. F.FormatMoney(moneyDiff < 0 and -moneyDiff or moneyDiff)) or ""
            F.Print(string_format(
                "离开 |cff5fd3a6%s|r（耗时 %s%s%s）· 1小时进本 %d/%d",
                rec.name, FormatDuration(dur), xpPart, goldPart, st.inHour, st.hourCap
            ))
        end
    end
end

local function UpdateInstanceState()
    if not mod._active then return end
    if type(_G.GetInstanceInfo) ~= "function" then return end
    local ok, name, instType, _, _, _, _, _, instanceID = pcall(_G.GetInstanceInfo)
    if not ok then return end
    local cleanType = F.PlainString(instType, "none") or "none"
    local cleanName = F.PlainString(name, nil)
    local cleanID = F.PlainNumber(instanceID, 0) or 0

    local tracked = (cleanType == "party" or cleanType == "raid") and cleanName and cleanID > 0
    if not tracked then
        if activeRun then
            activeRun.leftAt = NowEpoch()
            FinishActiveRun("leave")
        end
        return
    end
    if activeRun and activeRun.mapID == cleanID and not activeRun.resetSeen then
        return
    end
    if activeRun then FinishActiveRun("switch") end

    local now = NowEpoch()
    local db = mod:GetDB()
    local entries = PruneEntries(db, now)
    local charKey = CurrentCharKey()
    local lastRec = GetCharLastEntry(db, charKey)
    local sameRecent = lastRec.id == cleanID and not lastRec.reset
        and (now - (F.PlainNumber(lastRec.at, 0) or 0)) < HOUR_SEC
    lastRec.id = cleanID
    lastRec.at = now
    lastRec.reset = false

    if not sameRecent then
        entries[#entries + 1] = {
            t = now,
            name = cleanName,
            mapID = cleanID,
            char = charKey,
        }
    end

    activeRun = {
        mapID = cleanID,
        name = cleanName,
        kind = cleanType,
        char = charKey,
        enteredAt = now,
        lastXP = SafeXP(),
        lastXPMax = SafeXPMax(),
        lastLevel = SafeLevel(),
        xpGained = 0,
        startMoney = SafeMoney(),
        resetSeen = false,
    }
    if type(_G.RequestRaidInfo) == "function" then
        pcall(_G.RequestRaidInfo)
    end
end

local function OnSystemMessage(_, _, msg)
    local plain = F.PlainString(msg, nil)
    if not plain or plain == "" then return end
    if plain:find("已重置", 1, true) or plain:find("has been reset", 1, true) then
        local db = mod:GetDB()
        local lastRec = GetCharLastEntry(db, CurrentCharKey())
        lastRec.reset = true
        if activeRun then activeRun.resetSeen = true end
    end
end

local function SafeResetAllInstances()
    if not mod._active then
        F.Print("|cffe0a24b请先启用爆本与经验速率模块。|r")
        return false
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("|cffe0a24b战斗中无法重置副本。|r")
        return false
    end
    if type(_G.IsInInstance) == "function" then
        local okI, inInst, instType = pcall(_G.IsInInstance)
        local cleanType = okI and F.PlainString(instType, "none") or "none"
        if okI and (not F.IsSecret(inInst)) and inInst == true and (cleanType == "party" or cleanType == "raid") then
            F.Print("|cffe0a24b当前仍在副本内，请离开副本后再重置。|r")
            return false
        end
    end
    local inGroup = false
    if type(_G.IsInGroup) == "function" then
        local okG, g = pcall(_G.IsInGroup)
        if okG and (not F.IsSecret(g)) and g == true then inGroup = true end
    end
    if not inGroup and type(_G.IsInRaid) == "function" then
        local okR, r = pcall(_G.IsInRaid)
        if okR and (not F.IsSecret(r)) and r == true then inGroup = true end
    end
    if inGroup and type(_G.UnitIsGroupLeader) == "function" then
        local okL, isLead = pcall(_G.UnitIsGroupLeader, "player")
        if okL and (not F.IsSecret(isLead)) and isLead ~= true then
            F.Print("|cffe0a24b仅队长可重置所有副本。|r")
            return false
        end
    end
    if type(_G.ResetInstances) == "function" then
        pcall(_G.ResetInstances)
        local db = mod:GetDB()
        local lastRec = GetCharLastEntry(db, CurrentCharKey())
        lastRec.reset = true
        F.Print("|cff5fd3a6已请求重置所有副本。|r")
        return true
    end
    return false
end

----------------------------------------------------------------------
--  3. 经验速率会话计算（原 XPBar 独占速率逻辑 -> xprate DataText）
----------------------------------------------------------------------
local function GetCompletedQuestXP(force)
    if not force and not questXPDirty then return cachedQuestXP end
    questXPDirty = false
    local QL = _G.C_QuestLog
    if not (QL and QL.GetNumQuestLogEntries and QL.GetInfo and QL.IsComplete and _G.GetQuestLogRewardXP) then
        cachedQuestXP = 0
        return 0
    end
    local total = 0
    local questCount = F.PlainNumber(QL.GetNumQuestLogEntries(), 0) or 0
    for i = 1, questCount do
        local info = QL.GetInfo(i)
        if info and info.questID and not info.isHeader and QL.IsComplete(info.questID) then
            local ok, val = pcall(_G.GetQuestLogRewardXP, info.questID)
            val = ok and F.PlainNumber(val, nil) or nil
            if val and val > 0 then total = total + val end
        end
    end
    cachedQuestXP = total
    return total
end

local function ResetKillXPEstimator(keepHistory)
    killPrevXP = SafeXP()
    killPrevMaxXP = SafeXPMax()
    killPrevLevel = SafeLevel()
    killPendingLevel = nil
    lastKillSampleAt = -100
    if not keepHistory then
        for i = #killXPHistory, 1, -1 do killXPHistory[i] = nil end
    end
end

local function OnQuestTurnedIn(_, _, _, xpReward)
    local now = GetTime()
    lastQuestTurnInAt = now
    -- 经典/无限服偶发 PLAYER_XP_UPDATE 先于 QUEST_TURNED_IN 同帧到达：
    -- 仅当 0.5 秒内刚写入的末条样本与本次任务经验 xpReward 一致时回滚，绝不误删正常击杀样本
    local qxp = F.PlainNumber(xpReward, nil)
    if qxp and qxp > 0 and #killXPHistory > 0 and (now - lastKillSampleAt) <= QUEST_XP_ROLLBACK_WINDOW then
        if killXPHistory[#killXPHistory] == qxp then
            table_remove(killXPHistory, #killXPHistory)
            lastKillSampleAt = -100
        end
    end
end

local function RecordKillXPSample()
    local newXP = SafeXP()
    local newMaxXP = SafeXPMax()
    local newLevel = SafeLevel()
    if killPrevXP == nil or killPrevMaxXP == nil or killPrevMaxXP <= 0 then
        killPrevXP = newXP
        killPrevMaxXP = newMaxXP
        killPrevLevel = newLevel
        killPendingLevel = nil
        return 0, false
    end
    -- 防止登出/加载瞬间瞬态 0 污染缓存
    if newXP == 0 and newMaxXP == 0 then
        return 0, false
    end
    local leveled = (killPrevLevel ~= nil and newLevel > killPrevLevel)
    local prepaid = leveled and killPendingLevel ~= nil and newLevel <= killPendingLevel
    local wrapped = (not leveled) and newXP < killPrevXP
    if leveled and (prepaid or newXP == killPrevXP) then
        -- 跨级前 XP 已先回绕计入，此处仅同步新等级/上限，严禁二次累加满级经验
        killPrevXP = newXP
        killPrevMaxXP = newMaxXP
        killPrevLevel = newLevel
        killPendingLevel = nil
        return 0, false
    end
    local delta = 0
    if (leveled and not prepaid) or wrapped then
        -- 跨级瞬间按 (prevMaxXP - prevXP) + newXP 计算真实正向增量
        delta = math_max(0, killPrevMaxXP - killPrevXP) + newXP
    else
        delta = newXP - killPrevXP
    end
    killPrevXP = newXP
    killPrevMaxXP = newMaxXP
    killPrevLevel = newLevel
    if wrapped then
        killPendingLevel = newLevel + 1
    elseif leveled then
        killPendingLevel = nil
    end

    local now = GetTime()
    if (now - lastQuestTurnInAt) <= QUEST_XP_IGNORE_WINDOW then
        return delta, false
    end
    if delta > 0 then
        killXPHistory[#killXPHistory + 1] = delta
        while #killXPHistory > KILL_WINDOW_SIZE do
            table_remove(killXPHistory, 1)
        end
        lastKillSampleAt = now
        return delta, true
    end
    return 0, false
end

local function GetKillsToLevelInfo()
    local maxLvl = (_G.GetMaxPlayerLevel and F.PlainNumber(_G.GetMaxPlayerLevel(), 60)) or 60
    local level = SafeLevel()
    if level >= maxLvl or #killXPHistory == 0 then
        return nil
    end
    local sum = 0
    for i = 1, #killXPHistory do
        sum = sum + killXPHistory[i]
    end
    local avg = sum / #killXPHistory
    if avg <= 0 then return nil end
    local cur = SafeXP()
    local maxXP = SafeXPMax()
    local rem = math_max(0, maxXP - cur)
    local kills = rem > 0 and math_max(1, math_ceil(rem / avg)) or 0
    return {
        kills = kills,
        avgXP = avg,
        samples = #killXPHistory,
        remaining = rem,
        text = string_format("还需约 %d 次击杀升级", kills),
    }
end

local function ResetXPSession(silent)
    local s = F.charDB and F.charDB.xpSession
    ResetKillXPEstimator(false)
    if not s then return end
    local now = GetTime()
    s.startTime = now
    s.gainedXP = 0
    s.lastXP = SafeXP()
    s.maxXP = math_max(1, SafeXPMax())
    s.lastLevel = SafeLevel()
    s.pendingLevel = nil
    s.v7RateClean = true
    if not s.levelStartTime or s.levelStartTime == 0 or s.levelStartTime > now then
        s.levelStartTime = now
    end
    if not silent then F.Print("经验速率：已重置本次升级速率统计。") end
end

local function UpdateXPSession()
    local s = F.charDB and F.charDB.xpSession
    local cur = SafeXP()
    local max = math_max(1, SafeXPMax())
    local level = SafeLevel()
    if not s then
        return { cur = cur, max = max, level = level, gained = 0, perHour = 0, sessionSec = 1, levelSec = 1 }
    end
    local now = GetTime()
    if level <= 0 or max <= 1 then
        local sSec = (s.startTime and s.startTime > 0 and s.startTime <= now) and math_max(1, now - s.startTime) or 1
        local lSec = (s.levelStartTime and s.levelStartTime > 0 and s.levelStartTime <= now) and math_max(1, now - s.levelStartTime) or 1
        return { cur = cur, max = max, level = level, gained = s.gainedXP or 0, perHour = 0, sessionSec = sSec, levelSec = lSec }
    end

    local needReset = (not s.v7RateClean)
        or (not s.startTime or s.startTime == 0 or s.startTime > now)
        or (s.lastLevel and s.lastLevel > 0 and level < s.lastLevel)
    if needReset then
        s.startTime = now
        s.gainedXP = 0
        s.lastXP = cur
        s.maxXP = max
        s.lastLevel = level
        s.pendingLevel = nil
        s.v7RateClean = true
    else
        local isTransientZero = (s.lastLevel == level and cur == 0 and (s.lastXP or 0) > 0)
        if not isTransientZero then
            local lastXP = s.lastXP or 0
            local leveled = (s.lastLevel ~= nil and s.lastLevel > 0 and level > s.lastLevel)
            local prepaid = leveled and s.pendingLevel ~= nil and level <= s.pendingLevel
            local wrapped = (not leveled) and cur < lastXP
            if not (leveled and not prepaid and cur == lastXP) then
                local delta = 0
                if ((leveled and not prepaid) or wrapped) and s.maxXP and s.maxXP > 0 then
                    delta = math_max(0, s.maxXP - lastXP) + cur
                    s.levelStartTime = now
                elseif cur > lastXP then
                    delta = cur - lastXP
                end
                if delta > 0 then s.gainedXP = (s.gainedXP or 0) + delta end
                s.lastXP = cur
                s.maxXP = max
                s.lastLevel = level
                if wrapped then
                    s.pendingLevel = level + 1
                elseif leveled then
                    s.pendingLevel = nil
                end
            end
        end
    end
    if not s.levelStartTime or s.levelStartTime == 0 or s.levelStartTime > now then
        s.levelStartTime = now
    end
    local sessionSec = math_max(1, now - s.startTime)
    local levelSec = math_max(1, now - s.levelStartTime)
    local gained = s.gainedXP or 0
    local perHour = gained > 0 and (gained / math_max(sessionSec, 180) * 3600) or 0
    return {
        cur = cur,
        max = max,
        level = level,
        gained = gained,
        perHour = perHour,
        sessionSec = sessionSec,
        levelSec = levelSec,
    }
end

----------------------------------------------------------------------
--  4. 爆本明细面板（DaylightUI.API 风格）
----------------------------------------------------------------------
local function RefreshPanel()
    if not (panelFrame and F.SafeIsShown(panelFrame)) then return end
    if F.IsUnlocked() then return end
    local st = ComputeWindowStats()
    local statusColor = st.locked and "|cffe05263" or (st.inHour >= st.hourCap - 1 and "|cfff0bf57" or "|cff5fd3a6")
    local cdText = st.inHour > 0
        and ((st.locked and "解锁还需 " or "最早过期 ") .. FormatDuration(st.nextFreeSec))
        or "当前无爆本冷却"
    panelFrame._summary:SetText(string_format(
        "1 小时进本：%s%d / %d|r（%s） · 24 小时：%d / %d",
        statusColor, st.inHour, st.hourCap, cdText, st.inDay, st.dayCap
    ))

    local lines = {}
    local locks = CollectActiveLockouts()
    lines[#lines + 1] = { header = true, left = "全账号副本进度 (" .. tostring(#locks) .. ")", right = "剩余重置" }
    if #locks == 0 then
        lines[#lines + 1] = { left = "  暂无已保存的副本进度", right = "" }
    else
        for i = 1, math_min(#locks, 8) do
            local lk = locks[i]
            lines[#lines + 1] = {
                left = string_format("  %s · %s (%d/%d)", lk.char, lk.name, lk.done, lk.total),
                right = FormatDuration(lk.rem),
            }
        end
    end

    local db = mod:GetDB()
    local runs = type(db.recentRuns) == "table" and db.recentRuns or {}
    lines[#lines + 1] = { header = true, left = "最近刷本记录 (" .. tostring(#runs) .. ")", right = "耗时 / 收益" }
    if #runs == 0 then
        lines[#lines + 1] = { left = "  暂无记录（完成一次副本后自动记入）", right = "" }
    else
        for i = 1, math_min(#runs, 8) do
            local r = runs[i]
            local extra = ""
            if (r.xp or 0) > 0 then extra = extra .. " +" .. tostring(r.xp) .. " 经验" end
            if (r.money or 0) ~= 0 then
                extra = extra .. " " .. F.FormatMoney(r.money < 0 and -r.money or r.money)
            end
            lines[#lines + 1] = {
                left = "  " .. tostring(r.name or "未知副本"),
                right = FormatDuration(r.duration or 0) .. extra,
            }
        end
    end

    for i = 1, #panelRows do panelRows[i]:Hide() end
    local y = -62
    local ar, ag, ab = F.GetAccent()
    for i = 1, #lines do
        local row = panelRows[i]
        if not row then
            row = CreateFrame("Frame", nil, panelFrame)
            row:SetSize(416, 18)
            local lfs = F.CreateText(row, "small", "LEFT")
            lfs:SetPoint("LEFT", 0, 0)
            lfs:SetWidth(248)
            lfs:SetWordWrap(false)
            local rfs = F.CreateText(row, "small", "RIGHT")
            rfs:SetPoint("RIGHT", 0, 0)
            rfs:SetWidth(162)
            rfs:SetWordWrap(false)
            row._l = lfs
            row._r = rfs
            panelRows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panelFrame, "TOPLEFT", 14, y)
        local item = lines[i]
        if item.header then
            row._l:SetTextColor(ar, ag, ab, 1)
            row._r:SetTextColor(0.62, 0.66, 0.72, 1)
        else
            row._l:SetTextColor(0.88, 0.90, 0.94, 1)
            row._r:SetTextColor(0.75, 0.80, 0.86, 1)
        end
        row._l:SetText(item.left)
        row._r:SetText(item.right)
        row:Show()
        y = y - 19
    end
    panelFrame:SetHeight(math_max(180, (-y) + 46))
end

local function StopPanelTicker()
    if panelTicker and panelTicker.Cancel then pcall(panelTicker.Cancel, panelTicker) end
    panelTicker = nil
end

local function EnsurePanel()
    if panelFrame then return panelFrame end
    local f = CreateFrame("Frame", "kkowoUI_InstanceTrackerFrame", _G.UIParent)
    f:SetSize(444, 280)
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 40)
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self)
        if not (_G.InCombatLockdown and _G.InCombatLockdown()) and not F.IsUnlocked() then
            self:StartMoving()
        end
    end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    F.SkinFrame(f, { rounded = true })
    F.RegisterEscapeClose(f)

    local title = F.CreateText(f, "head", "LEFT")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("爆本计时与副本进度")

    local closeBtn = F.CreateCloseButton(f, function() f:Hide() end, 22)
    closeBtn:SetPoint("TOPRIGHT", -10, -9)

    local summary = F.CreateText(f, "small", "LEFT")
    summary:SetPoint("TOPLEFT", 14, -40)
    summary:SetPoint("TOPRIGHT", -14, -40)
    summary:SetWordWrap(false)
    f._summary = summary

    local resetBtn = F.CreateButton(f, "重置所有副本", 24)
    resetBtn:SetWidth(112)
    resetBtn:SetPoint("BOTTOMLEFT", 14, 12)
    resetBtn:SetScript("OnClick", function()
        SafeResetAllInstances()
        RefreshPanel()
    end)

    local clearBtn = F.CreateButton(f, "清空刷本记录", 24)
    clearBtn:SetWidth(104)
    clearBtn:SetPoint("BOTTOMRIGHT", -14, 12)
    clearBtn:SetScript("OnClick", function()
        mod:GetDB().recentRuns = {}
        RefreshPanel()
        F.Print("已清空最近刷本记录。")
    end)

    f:SetScript("OnShow", function()
        if type(_G.RequestRaidInfo) == "function" then pcall(_G.RequestRaidInfo) end
        RefreshPanel()
        StopPanelTicker()
        if C_Timer and C_Timer.NewTicker then
            panelTicker = C_Timer.NewTicker(1.0, RefreshPanel)
        end
    end)
    f:SetScript("OnHide", StopPanelTicker)
    f:Hide()
    panelFrame = f
    return f
end

local function TogglePanel()
    if not mod._active then
        F.Print("|cffe0a24b请先启用爆本与经验速率模块。|r")
        return
    end
    local f = EnsurePanel()
    if f:IsShown() then
        f:Hide()
    else
        if _G.InCombatLockdown and _G.InCombatLockdown() then
            F.Print("|cffe0a24b战斗中无法打开爆本进度面板。|r")
            return
        end
        f:Show()
    end
end

----------------------------------------------------------------------
--  5. 注册 DaylightUI DataText：instances 与 xprate
----------------------------------------------------------------------
local function RegisterDataTextsOnce()
    if dataTextsRegistered then return end
    dataTextsRegistered = true
    local me = F.me
    if not (me and type(me.AddDataText) == "function") then return end

    pcall(me.AddDataText, "instances", {
        label = "爆本计数",
        events = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "UPDATE_INSTANCE_INFO" },
        poll = true,
        text = function()
            if not mod._active then return nil end
            local st = ComputeWindowStats()
            local c = F.GetColors()
            local col = st.locked and c.BAD or (st.inHour >= st.hourCap - 1 and c.WARN or c.GOOD)
            return "爆本", string_format("%d/%d", st.inHour, st.hourCap), col[1], col[2], col[3]
        end,
        tooltip = function(tip)
            if not (tip and tip.Line) then return end
            local st = ComputeWindowStats()
            tip.Line("1 小时进本", string_format("%d / %d", st.inHour, st.hourCap))
            if st.inHour > 0 then
                tip.Line(st.locked and "解锁倒计时" or "最早过期", FormatDuration(st.nextFreeSec))
            end
            if st.dayCap > 0 then
                tip.Line("24 小时进本", string_format("%d / %d", st.inDay, st.dayCap))
            end
            local locks = CollectActiveLockouts()
            if #locks > 0 then
                if tip.Text then tip.Text(" ") end
                if tip.Title then tip.Title("全账号副本 CD") end
                for i = 1, math_min(#locks, 6) do
                    local lk = locks[i]
                    tip.Line(string_format("%s · %s (%d/%d)", lk.char, lk.name, lk.done, lk.total), FormatDuration(lk.rem))
                end
            end
            if tip.Hint then tip.Hint("左键：打开爆本明细面板 · 右键：重置所有副本") end
        end,
        click = function(btn)
            if btn == "RightButton" then
                SafeResetAllInstances()
            else
                TogglePanel()
            end
        end,
    })

    pcall(me.AddDataText, "xprate", {
        label = "经验速率",
        events = { "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "QUEST_LOG_UPDATE" },
        poll = true,
        text = function()
            if not mod._active then return nil end
            local maxLvl = (_G.GetMaxPlayerLevel and F.PlainNumber(_G.GetMaxPlayerLevel(), 60)) or 60
            local xp = UpdateXPSession()
            if xp.level >= maxLvl then
                return "经验", "满级"
            end
            local kInfo = GetKillsToLevelInfo()
            if xp.perHour > 0 then
                local rateText = string_format("%s/时", F.FormatShortNumber(xp.perHour))
                if kInfo and kInfo.kills > 0 then
                    return "经验", rateText .. " · " .. kInfo.text
                end
                return "经验", rateText
            end
            if kInfo and kInfo.kills > 0 then
                return "经验", kInfo.text
            end
            local pct = (xp.max > 0) and (xp.cur / xp.max * 100) or 0
            return "经验", string_format("%.1f%%", pct)
        end,
        tooltip = function(tip)
            if not (tip and tip.Line) then return end
            local xp = UpdateXPSession()
            local questXP = GetCompletedQuestXP(false)
            local rem = math_max(0, xp.max - xp.cur)
            tip.Line("当前等级", string_format("%d 级", xp.level))
            tip.Line("当前 / 上限", string_format("%s / %s (%.1f%%)", F.FormatShortNumber(xp.cur), F.FormatShortNumber(xp.max), xp.cur / math_max(1, xp.max) * 100))
            tip.Line("升级还需", F.FormatShortNumber(rem))
            local kInfo = GetKillsToLevelInfo()
            if kInfo and kInfo.kills > 0 then
                tip.Line("击杀估算", string_format("%s（近%d杀均 %s）", kInfo.text, kInfo.samples, F.FormatShortNumber(kInfo.avgXP)))
            end
            if questXP > 0 then
                tip.Line("可交任务经验", "+" .. F.FormatShortNumber(questXP))
            end
            tip.Line("本次获得 / 速率", string_format("%s (%s/时)", F.FormatShortNumber(xp.gained), F.FormatShortNumber(xp.perHour)))
            tip.Line("本级耗时 / 在线", string_format("%s / %s", FormatDuration(xp.levelSec), FormatDuration(xp.sessionSec)))
            if xp.perHour > 0 and rem > 0 then
                tip.Line("预计升级耗时", FormatDuration(rem / xp.perHour * 3600))
            end
            if tip.Hint then tip.Hint("右键：重置本次经验速率统计") end
        end,
        click = function(btn)
            if btn == "RightButton" then
                ResetXPSession(false)
            end
        end,
    })
end

F.InstanceTracker = {
    GetWindowStats = ComputeWindowStats,
    TogglePanel = TogglePanel,
    ResetAllInstances = SafeResetAllInstances,
    RecordLockouts = RecordLockouts,
    UpdateXPSession = UpdateXPSession,
    ResetXPSession = ResetXPSession,
    GetKillsToLevelInfo = GetKillsToLevelInfo,
}

function mod:OnEnable()
    RegisterDataTextsOnce()
    ResetKillXPEstimator(true)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        UpdateInstanceState()
        RecordLockouts()
        UpdateXPSession()
        ResetKillXPEstimator(true)
        if type(_G.RequestRaidInfo) == "function" then pcall(_G.RequestRaidInfo) end
    end)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", UpdateInstanceState)
    self:RegisterEvent("UPDATE_INSTANCE_INFO", function()
        RecordLockouts()
        RefreshPanel()
    end)
    self:RegisterEvent("QUEST_TURNED_IN", OnQuestTurnedIn)
    self:RegisterEvent("PLAYER_XP_UPDATE", function()
        OnPlayerXPUpdate()
        RecordKillXPSample()
        UpdateXPSession()
    end)
    self:RegisterEvent("QUEST_LOG_UPDATE", function() questXPDirty = true end)
    self:RegisterEvent("CHAT_MSG_SYSTEM", OnSystemMessage)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        if panelFrame and panelFrame.StopMovingOrSizing then
            pcall(panelFrame.StopMovingOrSizing, panelFrame)
        end
    end)
    self:RegisterEvent("PLAYER_LOGOUT", function() FinishActiveRun("logout") end)
    UpdateInstanceState()
    RecordLockouts()
    UpdateXPSession()
end

function mod:OnDisable()
    StopPanelTicker()
    if panelFrame then panelFrame:Hide() end
    activeRun = nil
end

function mod:OnThemeChanged()
    if panelFrame then F.SkinFrame(panelFrame, { rounded = true }) end
    RefreshPanel()
end
