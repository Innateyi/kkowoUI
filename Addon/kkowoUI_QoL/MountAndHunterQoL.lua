----------------------------------------------------------------------
--  kkowoUI_QoL — MountAndHunterQoL.lua
--  轻量原生实用三件套（均独立开关、零常驻开销、100% 脱战安全）：
--    1) mountSpeedSwap     ：上马自动换提速装（胡萝卜/马鞭/秘银马刺鞋/骑术手套），下马无损还原
--    2) hunterAmmoAlert    ：猎人弹药低量温和提醒（统计弹药格+背包箭矢/子弹，防刷屏节流）
--    3) hunterBeastTooltip ：猎人鼠标指向野兽显示驯服可学技能与等级（12.1 机密值安全）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, pairs, pcall, select, tonumber, tostring, type =
    ipairs, math.floor, pairs, pcall, select, tonumber, tostring, type
local string_format = string.format
local table_concat = table.concat
local C_Timer = C_Timer
local GetTime = GetTime
local InCombatLockdown = InCombatLockdown

local function IsHunterPlayer()
    if not _G.UnitClass then return false end
    local ok, _, cls = pcall(_G.UnitClass, "player")
    return ok and F.PlainString(cls, nil) == "HUNTER"
end

-- ===========================================================================
-- 1) 上马自动换提速装（mountSpeedSwap）
-- ===========================================================================
local mountMod = F.RegisterModule("mountSpeedSwap", {
    title = "上马换提速装",
    desc = "脱战上马自动换提速饰品、马刺鞋与骑术手套，下马还原。",
    group = "qol",
    order = 56,
    yieldIfLoaded = { "GearInsight_Forever" },
    defaults = {
        enabled = true,
        swapTrinket = true,
        swapBoots = true,
        swapGloves = true,
        swapToast = true,          -- 提案 #10：上马/下马自动换装在屏幕右中侧浮现 1.5s 极简装备图标轻回执
        announce = false,
    },
})

-- 优先度从高到低：马鞭 (+10%) > 天碎马鞭 (+10%) > 棍子上的胡萝卜 (+3%)
local SPEED_TRINKETS = { 25653, 32863, 11122 }
local SPEED_TRINKET_SET = { [25653] = true, [32863] = true, [11122] = true }
local ENCHANT_MITHRIL_SPURS = 464
local ENCHANT_RIDING_GLOVES = 930

local SLOT_FEET = 8
local SLOT_HANDS = 10
local SLOT_TRINKET2 = 14

local function ParseItemLink(link)
    link = F.PlainString(link, nil)
    if not link then return nil, nil end
    local idStr, enchStr = link:match("item:(%d+):(%d*)")
    return tonumber(idStr), tonumber(enchStr) or 0
end

local function GetSlotItemInfo(slot)
    if not _G.GetInventoryItemLink then return nil, nil, nil end
    local ok, link = pcall(_G.GetInventoryItemLink, "player", slot)
    if not ok then return nil, nil, nil end
    local itemID, enchID = ParseItemLink(link)
    return itemID, enchID, F.PlainString(link, nil)
end

local function FindBagItem(predicate)
    local CC = _G.C_Container
    local getSlots = (CC and CC.GetContainerNumSlots) or _G.GetContainerNumSlots
    local getLink = (CC and CC.GetContainerItemLink) or _G.GetContainerItemLink
    if not (getSlots and getLink) then return nil, nil, nil end
    for bag = 0, 4 do
        local okN, numSlots = pcall(getSlots, bag)
        numSlots = okN and F.PlainNumber(numSlots, 0) or 0
        for slot = 1, numSlots do
            local okL, link = pcall(getLink, bag, slot)
            if okL and link then
                local itemID, enchID = ParseItemLink(link)
                if itemID and predicate(itemID, enchID, link) then
                    return bag, slot, itemID
                end
            end
        end
    end
    return nil, nil, nil
end

local function EquipBagItemToSlot(bag, slot, invSlot)
    if InCombatLockdown and InCombatLockdown() then return false end
    local CC = _G.C_Container
    local pickup = (CC and CC.PickupContainerItem) or _G.PickupContainerItem
    local equipCursor = _G.EquipCursorItem
    local clearCursor = _G.ClearCursor
    if not (pickup and equipCursor) then return false end
    if clearCursor then pcall(clearCursor) end
    local okP = pcall(pickup, bag, slot)
    if not okP then return false end
    local okE = pcall(equipCursor, invSlot)
    if clearCursor then pcall(clearCursor) end
    return okE == true
end

local function GetSavedSwapTable()
    if not F.charDB then return nil end
    if type(F.charDB.mountSwapSaved) ~= "table" then
        F.charDB.mountSwapSaved = {}
    end
    return F.charDB.mountSwapSaved
end

local function IsPlayerDeadOrOnTaxi()
    if _G.UnitOnTaxi then
        local okT, onTaxi = pcall(_G.UnitOnTaxi, "player")
        if okT and not F.IsSecret(onTaxi) and onTaxi == true then return true end
    end
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "player")
        if okD and not F.IsSecret(dead) and dead == true then return true end
    end
    return false
end

local function IsPlayerMountedSafe()
    if IsPlayerDeadOrOnTaxi() then return false end
    if _G.IsMounted then
        local okM, mounted = pcall(_G.IsMounted)
        if okM and not F.IsSecret(mounted) then return mounted == true end
    end
    return false
end

local mountToastFrame = nil
local mountToastGen = 0

local function GetItemIconSafe(itemID)
    if not itemID then return nil end
    if _G.C_Item and _G.C_Item.GetItemIconByID then
        local ok, ic = pcall(_G.C_Item.GetItemIconByID, itemID)
        if ok and ic then return ic end
    end
    if _G.GetItemIcon then
        local ok, ic = pcall(_G.GetItemIcon, itemID)
        if ok and ic then return ic end
    end
    return nil
end

local function ShowMountSwapToast(itemIDs, label)
    local ST = F.StyleTokens
    if not (ST and itemIDs and #itemIDs > 0) then return end
    if F.Motion and F.Motion.IsUnlockQuiet and F.Motion.IsUnlockQuiet() then return end
    if not mountToastFrame then
        local f = CreateFrame("Frame", "kkowoUI_MountSwapToast", _G.UIParent)
        f:SetSize(148, 30)
        f:SetPoint("RIGHT", _G.UIParent, "CENTER", 270, -40)
        f:SetFrameStrata("MEDIUM")
        f:SetFrameLevel(30)
        f:EnableMouse(false)
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.06, 0.09, 0.82)
        ST.MaskTexture(f, bg, 8)
        ST.ApplyRoundedBorder(f, 8, 0.28, 0.42, 0.56, 0.78, 5)
        f._icons = {}
        for i = 1, 3 do
            local ic = f:CreateTexture(nil, "ARTWORK")
            ic:SetSize(20, 20)
            ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            ic:Hide()
            f._icons[i] = ic
        end
        local txt = f:CreateFontString(nil, "OVERLAY")
        ST.ApplyText(txt, 11, 0.94, 0.97, 1.00, 1)
        txt:SetJustifyH("LEFT")
        f._text = txt
        f:Hide()
        mountToastFrame = f
    end
    local shownIcons = 0
    for i = 1, 3 do
        local ic = mountToastFrame._icons[i]
        local tex = itemIDs[i] and GetItemIconSafe(itemIDs[i]) or nil
        if tex then
            shownIcons = shownIcons + 1
            ic:ClearAllPoints()
            ic:SetPoint("LEFT", mountToastFrame, "LEFT", 7 + (shownIcons - 1) * 23, 0)
            ic:SetTexture(tex)
            ic:Show()
        else
            ic:Hide()
        end
    end
    mountToastFrame._text:ClearAllPoints()
    mountToastFrame._text:SetPoint("LEFT", mountToastFrame, "LEFT", 10 + shownIcons * 23, 0)
    mountToastFrame._text:SetText(label or "提速装已切")
    local tw = mountToastFrame._text.GetStringWidth and F.PlainNumber(mountToastFrame._text:GetStringWidth(), 64) or 64
    mountToastFrame:SetWidth(20 + shownIcons * 23 + math_floor(tw + 0.5))
    mountToastFrame:SetAlpha(0)
    mountToastFrame:Show()
    F.Theme.FadeTo(mountToastFrame, 1, 0.14, false)
    mountToastGen = mountToastGen + 1
    local gen = mountToastGen
    C_Timer.After(1.5, function()
        if mountToastGen == gen and mountToastFrame and mountToastFrame:IsShown() then
            F.Theme.FadeTo(mountToastFrame, 0, 0.26, true)
        end
    end)
    return mountToastFrame
end
mountMod.ShowMountSwapToast = ShowMountSwapToast

local function EquipSpeedGearNow()
    if not mountMod._active then return false end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MountSpeedSwap", function()
            if mountMod._active then mountMod:SyncMountGear() end
        end)
        return false
    end
    local db = mountMod:GetDB()
    local saved = GetSavedSwapTable()
    if not saved then return false end
    local changed = 0
    local swappedIDs = {}

    if db.swapTrinket ~= false then
        local eq13 = GetSlotItemInfo(13)
        local eq14, _, eq14Link = GetSlotItemInfo(SLOT_TRINKET2)
        if not (SPEED_TRINKET_SET[eq13 or 0] or SPEED_TRINKET_SET[eq14 or 0]) then
            for _, tid in ipairs(SPEED_TRINKETS) do
                local bag, slot = FindBagItem(function(id) return id == tid end)
                if bag then
                    if eq14 and not saved[SLOT_TRINKET2] then saved[SLOT_TRINKET2] = eq14Link or eq14 end
                    if EquipBagItemToSlot(bag, slot, SLOT_TRINKET2) then
                        changed = changed + 1
                        swappedIDs[#swappedIDs + 1] = tid
                    end
                    break
                end
            end
        end
    end

    if db.swapBoots ~= false then
        local eqID, eqEnch, eqLink = GetSlotItemInfo(SLOT_FEET)
        if eqEnch ~= ENCHANT_MITHRIL_SPURS then
            local bag, slot, foundID = FindBagItem(function(_, ench) return ench == ENCHANT_MITHRIL_SPURS end)
            if bag then
                if eqID and not saved[SLOT_FEET] then saved[SLOT_FEET] = eqLink or eqID end
                if EquipBagItemToSlot(bag, slot, SLOT_FEET) then
                    changed = changed + 1
                    if foundID then swappedIDs[#swappedIDs + 1] = foundID end
                end
            end
        end
    end

    if db.swapGloves ~= false then
        local eqID, eqEnch, eqLink = GetSlotItemInfo(SLOT_HANDS)
        if eqEnch ~= ENCHANT_RIDING_GLOVES then
            local bag, slot, foundID = FindBagItem(function(_, ench) return ench == ENCHANT_RIDING_GLOVES end)
            if bag then
                if eqID and not saved[SLOT_HANDS] then saved[SLOT_HANDS] = eqLink or eqID end
                if EquipBagItemToSlot(bag, slot, SLOT_HANDS) then
                    changed = changed + 1
                    if foundID then swappedIDs[#swappedIDs + 1] = foundID end
                end
            end
        end
    end

    if changed > 0 then
        if db.swapToast ~= false then
            ShowMountSwapToast(swappedIDs, "提速装已切")
        end
        if db.announce == true then
            F.Print(string_format("上马已自动换上 %d 件提速装。", changed))
        end
    end
    return changed > 0
end

local function RestoreNormalGearNow()
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_MountSpeedSwap", RestoreNormalGearNow)
        return false
    end
    -- 死亡、灵魂或飞行路线途中无法换装：保留原装备记录，待复活/落地后再无损还原
    if IsPlayerDeadOrOnTaxi() then
        return false
    end
    local saved = F.charDB and F.charDB.mountSwapSaved
    if type(saved) ~= "table" then return false end
    local restored = 0
    local restoredIDs = {}
    for _, invSlot in ipairs({ SLOT_TRINKET2, SLOT_FEET, SLOT_HANDS }) do
        local origVal = saved[invSlot]
        local origLink = type(origVal) == "string" and origVal or nil
        local origID = type(origVal) == "number" and origVal or (origLink and ParseItemLink(origLink) or nil)
        if type(origID) == "number" and origID > 0 then
            local curID, _, curLink = GetSlotItemInfo(invSlot)
            local alreadyWearing = (origLink and curLink and curLink == origLink)
                or ((not origLink) and curID == origID)
            if alreadyWearing then
                saved[invSlot] = nil
            else
                local bag, slot
                if origLink then
                    bag, slot = FindBagItem(function(_, _, lnk) return F.PlainString(lnk, nil) == origLink end)
                end
                if not bag then
                    bag, slot = FindBagItem(function(id) return id == origID end)
                end
                if bag then
                    if EquipBagItemToSlot(bag, slot, invSlot) then
                        restored = restored + 1
                        restoredIDs[#restoredIDs + 1] = origID
                        saved[invSlot] = nil
                    end
                else
                    -- 原装备已不在背包（如已存银行/出售）：清理过期记录避免反复尝试
                    saved[invSlot] = nil
                end
            end
        end
    end
    if restored > 0 and mountMod._active then
        local db = mountMod:GetDB()
        if db.swapToast ~= false then
            ShowMountSwapToast(restoredIDs, "战斗装已还原")
        end
        if db.announce == true then
            F.Print(string_format("下马已自动换回 %d 件原装备。", restored))
        end
    end
    return restored > 0
end

local lastMountedState = nil

function mountMod:SyncMountGear()
    if not self._active then return end
    local mounted = IsPlayerMountedSafe()
    if mounted == lastMountedState then return end
    lastMountedState = mounted
    if mounted then
        EquipSpeedGearNow()
    else
        RestoreNormalGearNow()
    end
end

function mountMod:OnEnable()
    lastMountedState = nil
    self:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED", function() self:SyncMountGear() end)
    self:RegisterUnitEvent("UNIT_AURA", "player", function() self:SyncMountGear() end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        lastMountedState = nil
        C_Timer.After(0.5, function()
            if mountMod._active then mountMod:SyncMountGear() end
        end)
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        lastMountedState = nil
        if mountMod._active then mountMod:SyncMountGear() end
    end)
    self:RegisterEvent("PLAYER_ALIVE", function()
        lastMountedState = nil
        if mountMod._active then mountMod:SyncMountGear() end
    end)
    self:RegisterEvent("PLAYER_UNGHOST", function()
        lastMountedState = nil
        if mountMod._active then mountMod:SyncMountGear() end
    end)
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback("kkowoUI_MountToast", function(active)
            if active and mountToastFrame then
                mountToastGen = mountToastGen + 1
                mountToastFrame:Hide()
            end
        end)
    end
    self:SyncMountGear()
end

function mountMod:OnDisable()
    lastMountedState = nil
    mountToastGen = mountToastGen + 1
    if mountToastFrame then mountToastFrame:Hide() end
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback("kkowoUI_MountToast", nil)
    end
    RestoreNormalGearNow()
end

function mountMod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "换提速饰品",
        tooltip = "自动切换棍子上的胡萝卜 / 马鞭 / 天碎马鞭到副饰品格。",
        getValue = function() return db.swapTrinket ~= false end,
        setValue = function(v) db.swapTrinket = v == true end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "换马刺鞋",
        tooltip = "上马时自动换上背包里附魔秘银马刺的鞋子，下马还原。",
        getValue = function() return db.swapBoots ~= false end,
        setValue = function(v) db.swapBoots = v == true end,
    }, {
        type = "toggle",
        text = "换骑术手套",
        tooltip = "上马时自动换上背包里附魔骑乘加速的手套，下马还原。",
        getValue = function() return db.swapGloves ~= false end,
        setValue = function(v) db.swapGloves = v == true end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "换装图标提示",
        tooltip = "换装时在屏幕右侧短暂弹出装备图标提示，不刷屏。",
        getValue = function() return db.swapToast ~= false end,
        setValue = function(v) db.swapToast = v == true end,
    }, {
        type = "toggle",
        text = "换装聊天提示",
        tooltip = "上马或下马换装时在聊天框输出提示，默认关闭。",
        getValue = function() return db.announce == true end,
        setValue = function(v) db.announce = v == true end,
    })
    y = y - h
    return y
end

-- ===========================================================================
-- 2) 猎人弹药低量提醒（hunterAmmoAlert）
-- ===========================================================================
local ammoMod = F.RegisterModule("hunterAmmoAlert", {
    title = "弹药低量提醒",
    desc = "仅猎人生效：弹药格与背包弹药低于阈值时提醒补给。",
    group = "class",
    order = 83,
    yieldIfLoaded = { "GearInsight_Forever_ClassHunter" },
    defaults = {
        enabled = true,
        threshold = 200,
        cooldownSec = 90,
        screenNotice = true,
    },
})

local lastAmmoWarnAt = 0

local function CountPlayerAmmo()
    local total = 0
    if _G.GetInventoryItemCount then
        local ok, c = pcall(_G.GetInventoryItemCount, "player", 0)
        c = ok and F.PlainNumber(c, 0) or 0
        if c > 0 then total = total + c end
    end
    local CC = _G.C_Container
    local getSlots = (CC and CC.GetContainerNumSlots) or _G.GetContainerNumSlots
    local getInfo = CC and CC.GetContainerItemInfo
    local getItemInfoInstant = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if getSlots and getInfo and getItemInfoInstant then
        for bag = 0, 4 do
            local okN, numSlots = pcall(getSlots, bag)
            numSlots = okN and F.PlainNumber(numSlots, 0) or 0
            for slot = 1, numSlots do
                local okI, info = pcall(getInfo, bag, slot)
                if okI and type(info) == "table" and not F.IsSecret(info) and F.PlainNumber(info.itemID, nil) then
                    local okC, _, _, _, _, _, classID = pcall(getItemInfoInstant, info.itemID)
                    if okC and F.PlainNumber(classID, nil) == 6 then
                        local cnt = F.PlainNumber(info.stackCount, 0) or 0
                        if cnt > 0 then total = total + cnt end
                    end
                end
            end
        end
    end
    return total
end

function ammoMod:CheckAmmo(force)
    if not (self._active and IsHunterPlayer()) then return nil end
    local db = self:GetDB()
    local threshold = F.PlainNumber(db.threshold, 200) or 200
    local total = CountPlayerAmmo()
    if total > threshold then return total end
    -- 仅在装备了弓/枪时提示（避免 1 级无远程武器误报）
    if _G.GetInventoryItemID then
        local okR, rangedID = pcall(_G.GetInventoryItemID, "player", 18)
        if not (okR and F.PlainNumber(rangedID, nil)) then return total end
    end
    local now = GetTime()
    local cd = F.PlainNumber(db.cooldownSec, 90) or 90
    if not force and (now - lastAmmoWarnAt) < cd then
        return total
    end
    lastAmmoWarnAt = now
    local msg = total == 0
        and "|cffff5555弹药已耗尽！|r 请尽快补充箭矢或子弹。"
        or string_format("|cffffb84d弹药偏低：|r仅剩 |cffffd24d%d|r 发（阈值 %d）。", total, threshold)
    F.Print(msg)
    if db.screenNotice ~= false and _G.UIErrorsFrame and _G.UIErrorsFrame.AddMessage then
        pcall(_G.UIErrorsFrame.AddMessage, _G.UIErrorsFrame,
            total == 0 and "弹药已耗尽！" or ("弹药偏低：仅剩 " .. tostring(total) .. " 发"),
            1.0, 0.72, 0.28, 1.0)
    end
    return total
end

function ammoMod:OnEnable()
    if not IsHunterPlayer() then return end
    self:RegisterEvent("BAG_UPDATE_DELAYED", function()
        if not (InCombatLockdown and InCombatLockdown()) then
            self:CheckAmmo(false)
        end
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function() self:CheckAmmo(false) end)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        C_Timer.After(2.0, function()
            if ammoMod._active then ammoMod:CheckAmmo(false) end
        end)
    end)
end

function ammoMod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "slider",
        text = "低量警戒阈值",
        tooltip = "弹药总数（弹药格 + 背包）低于此数值时提醒，默认 200 发。",
        min = 50, max = 1000, step = 50,
        getValue = function() return db.threshold or 200 end,
        setValue = function(v) db.threshold = math_floor(v + 0.5) end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "屏幕轻提醒",
        tooltip = "弹药不足时同步在屏幕上方显示一条琥珀色提醒。",
        getValue = function() return db.screenNotice ~= false end,
        setValue = function(v) db.screenNotice = v == true end,
    }, blank)
    y = y - h
    return y
end

-- ===========================================================================
-- 3) 猎人野兽可学技能提示（hunterBeastTooltip）
--    开放数据源自 cMaNGOS classic-db (GPL-3.0) / pfQuest (MIT) / 无限服驯服记录
-- ===========================================================================
local beastMod = F.RegisterModule("hunterBeastTooltip", {
    title = "野兽技能提示",
    desc = "仅猎人生效：指向可驯服野兽时显示可学的宠物技能。",
    group = "class",
    order = 84,
    yieldIfLoaded = { "GearInsight_Forever_ClassHunter" },
    defaults = {
        enabled = true,
        showSourceTag = false,
    },
})

local BEAST_SKILL_NAMES = {
    [1]  = "撕咬",
    [2]  = "狂怒之嚎",
    [3]  = "突进",
    [4]  = "潜伏",
    [5]  = "爪击",
    [6]  = "横扫",
    [7]  = "雷霆践踏",
    [8]  = "冲锋",
    [9]  = "蝎毒",
    [10] = "甲壳护盾",
    [11] = "野蛮撕扯",
    [12] = "蛛网",
    [13] = "裂噬",
    [14] = "尘雾之云",
    [15] = "俯冲",
    [16] = "挫志尖啸",
    [17] = "裂筋",
    [18] = "归我了！",
    [19] = "闪电吐息",
}

local BEAST_PACKED = table_concat({
    ";113=7371:8:1:1;118=17255:1:2:1;119=7371:8:1:1;154=24423:16:1:1;157=26177:8:2:1;199=24423:16:1:1;330=7371:8:1:1;345=26178:8:3:1;454=26177:8:2:1;471=17255:1:2:0;505=17256:1:3:1;524=7371:8:1:1;547=26177:8:2:1;574=17257:1:4:0;616=17256:1:3:0;628=17257:1:4:0",
    ";682=23099:3:1:1;683=23099:3:1:1;684=24450:4:1:0;731=16832:5:6:1,24452:4:2:1,!3;767=23099:3:1:0;769=17259:1:6:0;822=16828:5:2:1;833=17255:1:2:0,24604:2:1:0;834=17255:1:2:1;922=16832:5:6:0;1020=1265066:11:2:1;1022=1265066:11:2:1;1087=17259:1:6:0;1088=16832:5:6:0;1108=26090:7:1:0;1112=17257:1:4:0",
    ";1114=26090:7:1:0;1125=7371:8:1:1;1127=7371:8:1:1;1129=16827:5:1:0;1130=16828:5:2:0;1132=17255:1:2:0;1188=1264494:6:1:1;1192=26177:8:2:1;1195=17255:1:2:0;1196=16827:5:1:1;1216=16829:5:3:0;1225=16829:5:3:0;1417=1264758:13:1:1;1505=17253:1:1:0;1555=17255:1:2:0;1557=26187:7:2:0",
    ";1693=17255:1:2:0;1713=23109:3:2:0,24452:4:2:0;1765=17255:1:2:1,24604:2:1:1;1809=23148:15:3:0,24578:16:3:0;1816=3010:5:7:0;1817=17260:1:7:0;1824=17260:1:7:0;1923=17256:1:3:0;1984=7371:8:1:0;1995=16827:5:1:0;1997=16828:5:2:1;1999=17253:1:1:0;2089=17257:1:4:0;2163=16828:5:2:1;2232=16828:5:2:0;2348=17257:1:4:1",
    ";2349=17257:1:4:1,1265878:12:2:1;2350=17256:1:3:1;2351=16829:5:3:1;2356=1264497:6:2:1;2406=24450:4:1:1;2408=17257:1:4:1,26064:10:1:1;2476=17256:1:3:0;2505=17260:1:7:0;2522=24453:4:3:0;2563=17258:1:5:1;2578=23145:15:1:1;2681=17260:1:7:0,23110:3:3:0;2727=17258:1:5:1,23099:3:1:1;2728=23099:3:1:1;2729=23099:3:1:0,24605:2:2:0;2734=23109:3:2:0,24452:4:2:0",
    ";2850=23099:3:1:0;2926=23109:3:2:0;2931=23148:15:3:0;2958=17253:1:1:0;2959=17253:1:1:0;2960=17255:1:2:1,!2;2966=7371:8:1:0;2971=24423:16:1:1;3099=7371:8:1:1;3100=7371:8:1:1;3106=16827:5:1:0;3108=16828:5:2:0;3110=17253:1:1:1;3124=16827:5:1:0;3127=16828:5:2:1,24640:9:1:1;3225=7371:8:1:0",
    ";3246=1265899:14:1:1;3247=25008:19:2:0;3249=25008:19:2:1;3252=24640:9:1:0;3255=1265065:11:1:1;3281=16827:5:1:0;3461=17255:1:2:0;3581=17260:1:7:0;3630=25008:19:2:0;3631=25008:19:2:0;3653=17256:1:3:0,26064:10:1:0;3809=16829:5:3:1;3810=16830:5:4:1;3812=16829:5:3:0;3819=1265843:12:1:1;3823=17256:1:3:1",
    ";3825=17257:1:4:1,24605:2:2:1;4006=17256:1:3:0;4118=25009:19:3:0;4119=25009:19:3:1;4127=1265038:17:1:1;4140=16830:5:4:1,24583:9:2:1;4143=17258:1:5:0;4158=24577:16:2:1;4341=17258:1:5:0;4343=16831:5:5:0;4344=17258:1:5:0;4345=17259:1:6:0;4347=23145:15:1:0,25010:19:4:0;4348=23145:15:1:0,25010:19:4:0;4396=17258:1:5:0;4400=17259:1:6:0",
    ";4411=17258:1:5:0;4425=23145:15:1:0;4511=26178:8:3:0;4538=23145:15:1:0;4662=23099:3:1:0;4688=23099:3:1:0;4693=23145:15:1:0;4694=24577:16:2:0;4696=16830:5:4:0,24583:9:2:0;4697=16831:5:5:1,24583:9:2:1;4823=16830:5:4:0;4824=17256:1:3:0,26064:10:1:0;4861=23145:15:1:0,24577:16:2:0;5053=17256:1:3:0;5262=26187:7:2:0;5268=16832:5:6:0",
    ";5274=3010:5:7:1;5286=17259:1:6:1,23109:3:2:1,24603:2:3:1;5287=24605:2:2:0;5307=23147:15:2:0,25010:19:4:0;5308=23147:15:2:0,25010:19:4:0;5349=23147:15:2:0,25011:19:5:0;5352=16832:5:6:0;5422=16832:5:6:1,24586:9:3:1;5424=24586:9:3:0;5425=23109:3:2:1;5426=23109:3:2:0;5427=23109:3:2:0;5428=23147:15:2:1,24577:16:2:1;5429=23147:15:2:0;5432=17260:1:7:0,26064:10:1:0;5708=23148:15:3:0,25011:19:5:0",
    ";5823=16828:5:2:0,24640:9:1:0;5937=16831:5:5:0,24583:9:2:0;5992=26201:8:5:0;6516=26188:7:3:0;6585=17260:1:7:0;7055=23110:3:3:0;7097=23147:15:2:0,24578:16:3:0;7099=3010:5:7:0,23148:15:3:0;7432=23110:3:3:0,24453:4:3:0;7433=23110:3:3:0;7445=3009:5:8:1;7455=23148:15:3:1,1265057:18:4:1,!5;7456=3009:5:8:1,1265058:18:5:1,!15,!16;8207=23147:15:2:0;8208=23109:3:2:0;8213=17260:1:7:0,26064:10:1:0",
    ";8277=17260:1:7:0;8299=23148:15:3:0;8300=23110:3:3:0;8301=3010:5:7:0,24586:9:3:0;8303=23110:3:3:0,26201:8:5:0;8600=23148:15:3:0;8602=24579:16:4:0;8762=17259:1:6:0;8958=3010:5:7:0;8959=17259:1:6:0,24603:2:3:0;8961=17260:1:7:0;9622=26188:7:3:0;9695=3010:5:7:0,24586:9:3:0;9696=17261:1:8:0,23110:3:3:0,24597:2:4:0;10200=23110:3:3:0;10644=24604:2:1:0",
    ";11735=24586:9:3:0;11736=24587:9:4:0;11737=24587:9:4:0;13599=17255:1:2:0;14223=17257:1:4:0,26064:10:1:0;14233=17259:1:6:0;14266=17256:1:3:0;14279=17256:1:3:0;14343=3010:5:7:0,23148:15:3:0;14344=3010:5:7:0;14476=24587:9:4:0;16117=27685:8:6:0;",
})

local beastSkillCache = {}

function beastMod:LookupBeastSkills(npcId)
    npcId = tonumber(npcId)
    if not npcId then return nil end
    local cached = beastSkillCache[npcId]
    if cached ~= nil then return cached or nil end
    local body = BEAST_PACKED:match(";" .. tostring(npcId) .. "=([^;]+);")
    if not body then
        beastSkillCache[npcId] = false
        return nil
    end
    local out = {}
    for entry in body:gmatch("[^,]+") do
        if entry:sub(1, 1) ~= "!" then
            local _, skIdx, rank, flag = entry:match("^(%d+):(%d+):(%d+):(%d+)$")
            local skName = skIdx and BEAST_SKILL_NAMES[tonumber(skIdx)]
            if skName then
                out[#out + 1] = {
                    name = skName,
                    rank = tonumber(rank) or 1,
                    verified = (tonumber(flag) or 0) >= 1,
                }
            end
        end
    end
    if #out == 0 then
        beastSkillCache[npcId] = false
        return nil
    end
    beastSkillCache[npcId] = out
    return out
end

local function AppendBeastSkillsToTooltip(tooltip)
    if not (beastMod._active and IsHunterPlayer()) then return end
    if not (tooltip and tooltip.GetUnit and tooltip.AddLine) then return end
    local okU, _, unit = pcall(tooltip.GetUnit, tooltip)
    if not okU or F.IsSecret(unit) or type(unit) ~= "string" then return end
    if _G.UnitIsPlayer then
        local okP, isP = pcall(_G.UnitIsPlayer, unit)
        if okP and not F.IsSecret(isP) and isP == true then return end
    end
    if not _G.UnitGUID then return end
    local okG, rawGuid = pcall(_G.UnitGUID, unit)
    local guid = okG and F.PlainString(rawGuid, nil) or nil
    if not guid then return end
    local npcStr = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    local npcId = tonumber(npcStr)
    if not npcId then return end
    local skills = beastMod:LookupBeastSkills(npcId)
    if not skills then return end
    local db = beastMod:GetDB()
    local parts = {}
    for _, sk in ipairs(skills) do
        local tag = (db.showSourceTag == true and sk.verified) and "（已验）" or ""
        parts[#parts + 1] = string_format("%s %d级%s", sk.name, sk.rank, tag)
    end
    pcall(tooltip.AddLine, tooltip, "驯服可学：" .. table_concat(parts, "、"), 0.37, 0.88, 0.65, true)
end

local beastTipHooked = false

function beastMod:OnEnable()
    if beastTipHooked then return end
    beastTipHooked = true
    local TDP = _G.TooltipDataProcessor
    local EnumTDT = _G.Enum and _G.Enum.TooltipDataType
    if TDP and type(TDP.AddTooltipPostCall) == "function" and EnumTDT and EnumTDT.Unit then
        pcall(TDP.AddTooltipPostCall, EnumTDT.Unit, function(tooltip)
            AppendBeastSkillsToTooltip(tooltip)
        end)
    elseif _G.GameTooltip and _G.GameTooltip.HookScript then
        _G.GameTooltip:HookScript("OnTooltipSetUnit", AppendBeastSkillsToTooltip)
    end
end

function beastMod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "实测验证标记",
        tooltip = "在经实测确认可学的技能旁显示“已验”标记。",
        getValue = function() return db.showSourceTag == true end,
        setValue = function(v) db.showSourceTag = v == true end,
    })
    y = y - h
    return y
end
