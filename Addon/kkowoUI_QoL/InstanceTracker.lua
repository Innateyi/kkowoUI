----------------------------------------------------------------------
--  kkowoUI — Modules/InstanceTracker.lua
--  副本爆本计时与多角色 CD 追踪（Phase 3 · F1）：
--    • 滚动 1 小时（默认 5 次上限）与 24 小时（默认 30 次上限）进本计数与解锁倒计时
--    • 智能续接同一未重置副本（跑尸 / /reload / 1 小时内重进不重复计爆本）
--    • 单趟刷本耗时 / 经验 / 金币自动汇总，出本可选播报
--    • 全账号多角色团本/英雄本 CD 持久化记录（GetSavedInstanceInfo），悬停系统栏重置按钮即可预览
--    • 支持 /kk inst（别名 /kk cd）或右键系统栏「重置所有副本」打开明细面板，0 闲置 OnUpdate，12.1 机密安全
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local math_floor, math_max = math.floor, math.max
local string_format = string.format
local table_remove, table_sort = table.remove, table.sort
local CreateFrame = CreateFrame
local C_Timer = _G.C_Timer

local mod = F.RegisterModule("instanceTracker", {
    title = "爆本进度追踪",
    desc = "追踪每小时爆本倒计时、单趟刷本收益与多角色副本进度。",
    group = "quest",
    order = 45,
    defaults = {
        enabled = true,
        hourCap = 5,
        dayCap = 30,
        announceRunSummary = true,
        entries = {},       -- { { t = epoch, name = str, mapID = num, char = str }, ... }
        recentRuns = {},    -- 最近 15 趟 { name, duration, xp, money, endedAt, char }
        lockouts = {},      -- [charKey] = { { name, id, resetAt, encounters, total, diff }, ... }
        lastByChar = {},    -- [charKey] = { id = mapID, at = epoch, reset = bool }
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
        if type(k) == "string" and k ~= "" then
            return k
        end
    end
    local name = _G.UnitName and F.PlainString(_G.UnitName("player"), nil) or "当前角色"
    local realm = _G.GetRealmName and F.PlainString(_G.GetRealmName(), nil) or ""
    if realm and realm ~= "" then
        return name .. "-" .. realm
    end
    return name
end

local function GetCharLastEntry(db, charKey)
    if type(db.lastByChar) ~= "table" then
        db.lastByChar = {}
    end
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

local function FormatCopper(copper)
    copper = math_floor(F.PlainNumber(copper, 0) or 0)
    local sign = copper < 0 and "-" or ""
    local absC = copper < 0 and -copper or copper
    if type(F.FormatMoney) == "function" then
        return sign .. F.FormatMoney(absC)
    end
    local g = math_floor(absC / 10000)
    local s = math_floor((absC % 10000) / 100)
    local c = absC % 100
    if g > 0 then
        return string_format("%s%d金%02d银", sign, g, s)
    elseif s > 0 then
        return string_format("%s%d银%02d铜", sign, s, c)
    end
    return string_format("%s%d铜", sign, c)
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
            if t > now - DAY_SEC then
                inDay = inDay + 1
            end
            if t > now - HOUR_SEC then
                inHour = inHour + 1
                scratchTimes[inHour] = t
            end
        end
    end
    for i = #scratchTimes, inHour + 1, -1 do
        scratchTimes[i] = nil
    end
    if inHour > 1 then
        table_sort(scratchTimes)
    end

    local nextFreeSec = 0
    if inHour > 0 then
        -- 如果已达爆本上限，算解锁 1 个名额需等待多久；未满则算最早那条过期倒计时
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
    if #list > 0 then
        db.lockouts[key] = list
    else
        db.lockouts[key] = nil
    end
end

local function OnPlayerXPUpdate()
    if not activeRun then return end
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
            local goldPart = moneyDiff ~= 0 and (" | 金币 " .. FormatCopper(moneyDiff)) or ""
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

    local now = NowEpoch()
    -- 若已在同一未重置副本内（重载 / 同副本切层），续接不重复计数
    if activeRun and activeRun.mapID == cleanID and not activeRun.resetSeen then
        return
    end
    if activeRun then
        FinishActiveRun("switch")
    end

    local db = mod:GetDB()
    local entries = PruneEntries(db, now)
    local charKey = CurrentCharKey()
    local lastRec = GetCharLastEntry(db, charKey)
    -- 按角色隔离：检测是否 1 小时内重进同一未重置副本（跑尸/回城返本）
    local sameRecent = false
    if lastRec.id == cleanID and not lastRec.reset
        and (now - (F.PlainNumber(lastRec.at, 0) or 0)) < HOUR_SEC then
        sameRecent = true
    end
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
        if activeRun then
            activeRun.resetSeen = true
        end
    end
end

local function SafeResetAllInstances()
    if not mod._active then
        F.Print("|cffe0a24b请先启用爆本进度追踪模块。|r")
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
            if #list == 0 then
                db.lockouts[charKey] = nil
            end
        end
    end
    table_sort(out, function(a, b)
        if a.char ~= b.char then return a.char < b.char end
        return a.rem < b.rem
    end)
    return out
end

local function AppendTooltip(tip)
    if not (mod._active and tip and tip.AddDoubleLine) then return end
    local st = ComputeWindowStats()
    local r, g, b = 0.37, 0.83, 0.65
    if st.locked then
        r, g, b = 0.92, 0.38, 0.42
    elseif st.inHour >= st.hourCap - 1 then
        r, g, b = 0.94, 0.75, 0.34
    end
    tip:AddLine(" ")
    tip:AddDoubleLine("1 小时爆本计数", string_format("%d / %d", st.inHour, st.hourCap), 0.72, 0.75, 0.80, r, g, b)
    if st.inHour > 0 then
        local lbl = st.locked and "爆本解锁倒计时" or "最早进本过期"
        tip:AddDoubleLine(lbl, FormatDuration(st.nextFreeSec), 0.72, 0.75, 0.80, 0.94, 0.82, 0.48)
    end
    if st.dayCap > 0 then
        tip:AddDoubleLine("24 小时进本", string_format("%d / %d", st.inDay, st.dayCap), 0.72, 0.75, 0.80, 0.85, 0.88, 0.92)
    end
    local locks = CollectActiveLockouts()
    if #locks > 0 then
        tip:AddLine(" ")
        tip:AddLine("已保存副本进度（全账号）", 0.94, 0.82, 0.48)
        for i = 1, #locks do
            if i > 8 then
                tip:AddLine(string_format("…其余 %d 条，右键查看全部", #locks - 8), 0.62, 0.66, 0.72)
                break
            end
            local lk = locks[i]
            local shortChar = lk.char:match("^([^%-]+)") or lk.char
            local left = string_format("%s · %s (%d/%d)", shortChar:gsub("%s+$", ""), lk.name, lk.done, lk.total)
            tip:AddDoubleLine(left, FormatDuration(lk.rem), 0.86, 0.88, 0.92, 0.68, 0.74, 0.82)
        end
    end
    tip:AddLine("右键：打开爆本计时与副本进度面板 (/kk inst)", 0.37, 0.83, 0.65)
end

local function RefreshPanel()
    if not (panelFrame and F.SafeIsShown(panelFrame)) then return end
    if F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked() then return end
    local st = ComputeWindowStats()
    local statusColor = st.locked and "|cffe05263" or (st.inHour >= st.hourCap - 1 and "|cfff0bf57" or "|cff5fd3a6")
    local cdText = st.inHour > 0
        and ((st.locked and "解锁还需 " or "最早过期 ") .. FormatDuration(st.nextFreeSec))
        or "当前无爆本冷却"
    panelFrame._summary:SetText(string_format(
        "1 小时进本：%s%d / %d|r  （%s）   ·   24 小时：%d / %d",
        statusColor, st.inHour, st.hourCap, cdText, st.inDay, st.dayCap
    ))

    local lines = {}
    local locks = CollectActiveLockouts()
    lines[#lines + 1] = { header = true, left = "全账号副本进度 (" .. tostring(#locks) .. ")", right = "剩余重置" }
    if #locks == 0 then
        lines[#lines + 1] = { left = "  暂无已保存的副本进度", right = "" }
    else
        for i = 1, #locks do
            if i > 8 then break end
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
        lines[#lines + 1] = { left = "  暂无记录（完成一次五人本/团本后自动记入）", right = "" }
    else
        for i = 1, #runs do
            if i > 8 then break end
            local r = runs[i]
            local extra = ""
            if (r.xp or 0) > 0 then extra = extra .. " +" .. tostring(r.xp) .. " 经验" end
            if (r.money or 0) ~= 0 then extra = extra .. " " .. FormatCopper(r.money) end
            lines[#lines + 1] = {
                left = "  " .. tostring(r.name or "未知副本"),
                right = FormatDuration(r.duration or 0) .. extra,
            }
        end
    end

    for i = 1, #panelRows do
        panelRows[i]:Hide()
    end
    local y = -62
    for i = 1, #lines do
        local row = panelRows[i]
        if not row then
            row = CreateFrame("Frame", nil, panelFrame)
            row:SetSize(416, 18)
            local lfs = row:CreateFontString(nil, "OVERLAY")
            F.Theme.ApplyFont(lfs, 11, "", 0.88, 0.90, 0.94, 1)
            lfs:SetPoint("LEFT", 0, 0)
            lfs:SetWidth(248)
            lfs:SetJustifyH("LEFT")
            lfs:SetWordWrap(false)
            local rfs = row:CreateFontString(nil, "OVERLAY")
            F.Theme.ApplyFont(rfs, 11, "", 0.72, 0.76, 0.82, 1)
            rfs:SetPoint("RIGHT", 0, 0)
            rfs:SetWidth(162)
            rfs:SetJustifyH("RIGHT")
            rfs:SetWordWrap(false)
            row._l = lfs
            row._r = rfs
            panelRows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panelFrame, "TOPLEFT", 14, y)
        local item = lines[i]
        if item.header then
            local ar, ag, ab = F.Theme.GetAccent()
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
    if panelTicker and panelTicker.Cancel then
        pcall(panelTicker.Cancel, panelTicker)
    end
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
        if not (_G.InCombatLockdown and _G.InCombatLockdown())
            and not (F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked()) then
            self:StartMoving()
        end
    end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    F.Theme.StyleRoundedPanel(f, { alpha = 0.94, borderAlpha = 0.88, radius = 8, accentBorder = false })
    local function ClosePanel()
        if F.Theme and F.Theme.StopFade then F.Theme.StopFade(f, 1) end
        f:Hide()
    end
    F.Theme.RegisterEscapeClose(f, ClosePanel)

    local title = f:CreateFontString(nil, "OVERLAY")
    F.Theme.ApplyFont(title, 13, "", 0.96, 0.96, 0.98, 1)
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("爆本计时与副本进度")

    local closeBtn = CreateFrame("Button", nil, f)
    closeBtn:SetPoint("TOPRIGHT", -10, -9)
    F.Theme.StyleCloseButton(closeBtn, 22)
    closeBtn:SetScript("OnClick", ClosePanel)

    local hdrLine = f:CreateTexture(nil, "ARTWORK")
    hdrLine:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -32)
    hdrLine:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -32)
    hdrLine:SetColorTexture(1, 1, 1, 0.10)
    if F.StyleTokens and F.StyleTokens.Hairline then F.StyleTokens.Hairline(hdrLine, false) end

    local summary = f:CreateFontString(nil, "OVERLAY")
    F.Theme.ApplyFont(summary, 11, "", 0.86, 0.88, 0.92, 1)
    summary:SetPoint("TOPLEFT", 14, -40)
    summary:SetPoint("TOPRIGHT", -14, -40)
    summary:SetJustifyH("LEFT")
    summary:SetWordWrap(false)
    f._summary = summary

    local resetBtn = CreateFrame("Button", nil, f)
    resetBtn:SetSize(112, 24)
    resetBtn:SetPoint("BOTTOMLEFT", 14, 12)
    F.Theme.StyleButton(resetBtn, 11)
    resetBtn:SetText("重置所有副本")
    resetBtn:SetScript("OnClick", function()
        SafeResetAllInstances()
        RefreshPanel()
    end)

    local clearBtn = CreateFrame("Button", nil, f)
    clearBtn:SetSize(96, 24)
    clearBtn:SetPoint("BOTTOMRIGHT", -14, 12)
    F.Theme.StyleButton(clearBtn, 11)
    clearBtn:SetText("清空刷本记录")
    clearBtn:SetScript("OnClick", function()
        local db = mod:GetDB()
        db.recentRuns = {}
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
        F.Print("|cffe0a24b请先启用爆本进度追踪模块。|r")
        return
    end
    local f = EnsurePanel()
    if f:IsShown() then
        if F.Theme and F.Theme.StopFade then F.Theme.StopFade(f, 1) end
        f:Hide()
    else
        if _G.InCombatLockdown and _G.InCombatLockdown() then
            F.Print("|cffe0a24b战斗中无法打开爆本进度面板。|r")
            return
        end
        f:Show()
    end
end

F.InstanceTracker = {
    GetWindowStats = ComputeWindowStats,
    AppendTooltip = AppendTooltip,
    TogglePanel = TogglePanel,
    ResetAllInstances = SafeResetAllInstances,
    RecordLockouts = RecordLockouts,
}

function mod:OnEnable()
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        UpdateInstanceState()
        RecordLockouts()
        if type(_G.RequestRaidInfo) == "function" then
            pcall(_G.RequestRaidInfo)
        end
    end)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", UpdateInstanceState)
    self:RegisterEvent("UPDATE_INSTANCE_INFO", function()
        RecordLockouts()
        RefreshPanel()
    end)
    self:RegisterEvent("PLAYER_XP_UPDATE", OnPlayerXPUpdate)
    self:RegisterEvent("CHAT_MSG_SYSTEM", OnSystemMessage)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        if panelFrame and panelFrame.StopMovingOrSizing then
            pcall(panelFrame.StopMovingOrSizing, panelFrame)
        end
    end)
    self:RegisterEvent("PLAYER_LOGOUT", function() FinishActiveRun("logout") end)
    UpdateInstanceState()
    RecordLockouts()
end

function mod:OnDisable()
    StopPanelTicker()
    if panelFrame then panelFrame:Hide() end
    activeRun = nil
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "出本摘要播报",
        tooltip = "离开五人本或团本时在聊天框输出耗时、经验与金币收益摘要。",
        getValue = function() return db.announceRunSummary ~= false end,
        setValue = function(v) db.announceRunSummary = v == true end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "labeledButton",
        text = "爆本进度面板",
        buttonText = "查看面板",
        width = 110,
        tooltip = "查看爆本倒计时、近期刷本记录与全账号进度（/kk inst）。",
        onClick = function()
            if type(F.LaunchFromEUI) == "function" then
                F.LaunchFromEUI(TogglePanel, function() return _G.kkowoUI_InstanceTrackerFrame end)
            else
                TogglePanel()
            end
        end,
    }, {
        type = "labeledButton",
        text = "副本重置",
        buttonText = "立即重置",
        width = 110,
        tooltip = "重置所有五人副本（本内自动防误触，需为单人或队长）。",
        onClick = SafeResetAllInstances,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "每小时上限",
        min = 3, max = 10, step = 1,
        getValue = function() return F.PlainNumber(db.hourCap, 5) or 5 end,
        setValue = function(v) db.hourCap = math_floor(v + 0.5); RefreshPanel() end,
    }, blank)
    y = y - h
    return y
end
