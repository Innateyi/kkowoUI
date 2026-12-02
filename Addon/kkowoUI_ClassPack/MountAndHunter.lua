----------------------------------------------------------------------
--  kkowoUI_ClassPack — MountAndHunter.lua
--  上马提速换装 + 猎人三件套（弹药提醒 / 野兽技能提示 / 宠物快乐度与安全喂食菜单）
--    • mountSpeedSwap     ：脱战上马自动换胡萝卜/马鞭/秘银马刺鞋/骑术手套，下马还原
--    • hunterAmmoAlert    ：猎人弹药低量温和提醒（弹药格 + 背包统计）
--    • hunterBeastTooltip ：接入 DaylightUI me.AddTooltipLines("unit", ...) 兼容 Rich/Simple
--    • hunterPetFeed      ：挂靠在 DaylightUI 宠物框旁的快乐度按钮 + 安全喂食网格菜单
--                           （SecureActionButtonTemplate + useOnKeyDown=false + [combat] hide）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_max, math_min, pairs, pcall, tonumber, tostring, type =
    ipairs, math.floor, math.max, math.min, pairs, pcall, tonumber, tostring, type
local string_format = string.format
local table_concat, table_sort = table.concat, table.sort
local CreateFrame = _G.CreateFrame
local C_Timer = _G.C_Timer
local GetTime = _G.GetTime
local InCombatLockdown = _G.InCombatLockdown

local function IsHunterPlayer()
    return F.GetPlayerClass() == "HUNTER"
end

local function UnitExistsSafe(unit)
    if type(_G.UnitExists) ~= "function" then return false end
    local ok, ex = pcall(_G.UnitExists, unit)
    return ok and not F.IsSecret(ex) and ex == true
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
        swapToast = true,
        announce = false,
    },
})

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
local mountUnlockHandle = nil

local function GetItemIconSafe(itemID)
    if not itemID then return nil end
    if _G.C_Item and _G.C_Item.GetItemIconByID then
        local ok, ic = pcall(_G.C_Item.GetItemIconByID, itemID)
        if ok and not F.IsSecret(ic) and ic then return ic end
    end
    if _G.GetItemIcon then
        local ok, ic = pcall(_G.GetItemIcon, itemID)
        if ok and not F.IsSecret(ic) and ic then return ic end
    end
    return nil
end

local function ShowMountSwapToast(itemIDs, label)
    if not (itemIDs and #itemIDs > 0) then return nil end
    if F.IsUnlocked() then return nil end
    if not mountToastFrame then
        local f = CreateFrame("Frame", "kkowoUI_MountSwapToast", _G.UIParent)
        f:SetSize(156, 30)
        f:SetPoint("RIGHT", _G.UIParent, "CENTER", 270, -40)
        f:SetFrameStrata("MEDIUM")
        f:SetFrameLevel(30)
        f:EnableMouse(false)
        F.SkinFrame(f, { bgAlpha = 0.86 })
        f._icons = {}
        for i = 1, 3 do
            local ic = f:CreateTexture(nil, "ARTWORK")
            ic:SetSize(20, 20)
            ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            ic:Hide()
            f._icons[i] = ic
        end
        local txt = F.CreateText(f, "small", "LEFT")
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
    F.SkinFrame(mountToastFrame, { bgAlpha = 0.86 })
    mountToastFrame:SetAlpha(1)
    mountToastFrame:Show()
    local api = F.API()
    if api and type(api.Fade) == "function" and F.MotionOn() then
        mountToastFrame:SetAlpha(0)
        pcall(api.Fade, mountToastFrame, 1, "FAST")
    end
    mountToastGen = mountToastGen + 1
    local gen = mountToastGen
    if C_Timer and C_Timer.After then
        C_Timer.After(1.5, function()
            if mountToastGen == gen and mountToastFrame and mountToastFrame:IsShown() then
                if api and type(api.Fade) == "function" and F.MotionOn() then
                    pcall(api.Fade, mountToastFrame, 0, "NORMAL")
                    C_Timer.After(0.25, function()
                        if mountToastGen == gen and mountToastFrame then
                            mountToastFrame:Hide()
                        end
                    end)
                else
                    mountToastFrame:Hide()
                end
            end
        end)
    end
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
        if C_Timer and C_Timer.After then
            C_Timer.After(0.5, function()
                if mountMod._active then mountMod:SyncMountGear() end
            end)
        end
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
    if F.me and type(F.me.On) == "function" then
        mountUnlockHandle = F.me.On("UnlockChanged", function()
            if F.IsUnlocked() and mountToastFrame then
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
    if mountUnlockHandle then
        local api = F.API()
        if api and api.Off then pcall(api.Off, mountUnlockHandle) end
        mountUnlockHandle = nil
    end
    RestoreNormalGearNow()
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
        if C_Timer and C_Timer.After then
            C_Timer.After(2.0, function()
                if ammoMod._active then ammoMod:CheckAmmo(false) end
            end)
        end
    end)
end

-- ===========================================================================
-- 3) 猎人野兽可学技能提示（hunterBeastTooltip，走 DaylightUI me.AddTooltipLines）
--    开放数据源自 cMaNGOS classic-db (GPL-3.0) / pfQuest (MIT) / 无限服驯服记录
-- ===========================================================================
local beastMod = F.RegisterModule("hunterBeastTooltip", {
    title = "野兽技能提示",
    desc = "仅猎人生效：指向可驯服野兽时在 DaylightUI 提示卡中显示可学的宠物技能。",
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
local beastTipHandle = nil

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

local function AppendBeastLines(lines, data)
    if not (beastMod._active and IsHunterPlayer()) then return end
    local unit = type(data) == "table" and F.PlainString(data.unit, nil) or nil
    if not unit or unit == "" then return end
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
    local col = { 0.37, 0.88, 0.65 }
    if lines and type(lines.Row) == "function" then
        lines.Row("驯服可学", table_concat(parts, "、"), col)
    elseif lines and type(lines.Line) == "function" then
        lines.Line("驯服可学", table_concat(parts, "、"), col)
    end
end

function beastMod:OnEnable()
    if beastTipHandle then return end
    if F.me and type(F.me.AddTooltipLines) == "function" then
        beastTipHandle = F.me.AddTooltipLines("unit", AppendBeastLines)
    end
end

function beastMod:OnDisable()
    if beastTipHandle then
        local api = F.API()
        if api and api.Off then pcall(api.Off, beastTipHandle) end
        beastTipHandle = nil
    end
end

-- ===========================================================================
-- 4) 猎人宠物快乐度按钮与安全喂食菜单（hunterPetFeed，原 CoreHUD 独占功能嫁接）
--    • 仅猎人生效；紧邻 DaylightUI 宠物框（API.GetUnitFrame("pet")），也支持 Mover 自由微调
--    • 喂食菜单采用 SecureActionButtonTemplate（useOnKeyDown=false + [combat] hide）
--    • 严禁在战斗中打开/重排/修改安全按钮属性，100% 零 taint
-- ===========================================================================
local feedMod = F.RegisterModule("hunterPetFeed", {
    title = "猎人宠物安全喂食",
    desc = "在 DaylightUI 宠物框旁显示快乐度图标，脱战点击弹出安全喂食菜单。",
    group = "class",
    order = 85,
    defaults = {
        enabled = true,
        buttonSize = 26,
        dockToPetFrame = true,
    },
})

local FEED_PET_SPELL_ID = 6991
local ICON_HAPPY   = F.MEDIA .. "Icons\\PetHappy.tga"
local ICON_NEUTRAL = F.MEDIA .. "Icons\\PetNeutral.tga"
local ICON_MAD     = F.MEDIA .. "Icons\\PetMad.tga"

local petFeedAnchor = nil
local petFeedBtn = nil
local petFeedMenu = nil
local petFeedButtons = {}
local petFeedCloseFrame = nil
local petPaintHandle = nil
local petPlacedHandle = nil
local petStyleHandle = nil

local function GetPetHappinessInfoSafe()
    local fn = (_G.C_PetInfo and _G.C_PetInfo.GetPetHappiness) or _G.GetPetHappiness
    if type(fn) ~= "function" then return nil end
    local ok, h, dmg, rate = pcall(fn)
    if not ok then return nil end
    return F.PlainNumber(h, nil), F.PlainNumber(dmg, nil), F.PlainNumber(rate, nil)
end

local function PetHappinessAccent(happy)
    if happy == 3 then
        return 0.36, 0.90, 0.56
    elseif happy == 2 then
        return 0.98, 0.80, 0.32
    elseif happy == 1 then
        return 0.96, 0.34, 0.38
    end
    return F.GetAccent()
end

local function PetHappinessTexture(happy)
    if happy == 3 then return ICON_HAPPY end
    if happy == 1 then return ICON_MAD end
    return ICON_NEUTRAL
end

local function BuildPetHappinessTooltipLines()
    local happy, dmgPct, loyaltyRate = GetPetHappinessInfoSafe()
    if not happy then return nil, nil end
    local lines = {}
    local stateText = (happy == 3 and (_G.PET_HAPPINESS3 or "开心"))
        or (happy == 2 and (_G.PET_HAPPINESS2 or "满足"))
        or (_G.PET_HAPPINESS1 or "不开心")
    lines[#lines + 1] = stateText
    if dmgPct then
        lines[#lines + 1] = string_format("宠物造成 %d%% 伤害", dmgPct)
    end
    local loyaltyFn = (_G.C_PetInfo and _G.C_PetInfo.GetPetLoyalty) or _G.GetPetLoyalty
    local loyalty = nil
    if type(loyaltyFn) == "function" then
        local okL, rawL = pcall(loyaltyFn)
        if okL then loyalty = F.PlainString(rawL, nil) end
    end
    if loyalty and loyalty ~= "" then
        lines[#lines + 1] = loyalty
    end
    if loyaltyRate and loyaltyRate ~= 0 then
        lines[#lines + 1] = loyaltyRate > 0 and (_G.GAINING_LOYALTY or "忠诚度正在上升") or (_G.LOSING_LOYALTY or "忠诚度正在下降")
    end
    local dietFn = (_G.C_PetInfo and _G.C_PetInfo.GetPetFoodTypes) or _G.GetPetFoodTypes
    if type(dietFn) == "function" then
        local ok, r1, r2, r3, r4, r5, r6 = pcall(dietFn)
        if ok then
            local foods = {}
            if type(r1) == "table" then
                for _, v in ipairs(r1) do
                    local s = F.PlainString(v, nil)
                    if s and s ~= "" then foods[#foods + 1] = s end
                end
            else
                for _, v in ipairs({ r1, r2, r3, r4, r5, r6 }) do
                    local s = F.PlainString(v, nil)
                    if s and s ~= "" then foods[#foods + 1] = s end
                end
            end
            if #foods > 0 then
                local delim = F.PlainString(_G.PET_FOOD_DELIMIT, "、") or "、"
                lines[#lines + 1] = "食物：" .. table_concat(foods, delim)
            end
        end
    end
    lines[#lines + 1] = "左键点击喂养宠物"
    return lines, happy
end

local function ScanPetEdibleFoods()
    local foods = {}
    local byID = {}
    local CCont = _G.C_Container
    local canEat = _G.C_PetInfo and _G.C_PetInfo.CanPetEatItem
    if not (CCont and CCont.GetContainerNumSlots and CCont.GetContainerItemInfo and canEat) then
        return foods
    end
    local maxBag = _G.NUM_BAG_SLOTS or 4
    for bag = 0, maxBag do
        local okS, rawSlots = pcall(CCont.GetContainerNumSlots, bag)
        local slots = okS and F.PlainNumber(rawSlots, 0) or 0
        for slot = 1, slots do
            local ok, info = pcall(CCont.GetContainerItemInfo, bag, slot)
            if ok and type(info) == "table" and not F.IsSecret(info) then
                local itemID = F.PlainNumber(info.itemID, nil)
                if itemID then
                    local okEat, edible = pcall(canEat, itemID)
                    if okEat and not F.IsSecret(edible) and edible == true then
                        local cnt = F.PlainNumber(info.stackCount, 1) or 1
                        local existing = byID[itemID]
                        if existing then
                            existing.count = existing.count + cnt
                        else
                            local entry = {
                                bag = bag,
                                slot = slot,
                                itemID = itemID,
                                icon = (not F.IsSecret(info.iconFileID) and info.iconFileID) or 134400,
                                quality = F.PlainNumber(info.quality, 1) or 1,
                                count = cnt,
                            }
                            byID[itemID] = entry
                            foods[#foods + 1] = entry
                        end
                    end
                end
            end
        end
    end
    table_sort(foods, function(a, b)
        if a.quality ~= b.quality then return a.quality > b.quality end
        return a.itemID < b.itemID
    end)
    return foods
end

local function HidePetFeedMenu()
    if not (petFeedMenu and petFeedMenu:IsShown()) then
        if petFeedCloseFrame then
            petFeedCloseFrame:UnregisterAllEvents()
        end
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_PetFeedHide", function()
            if petFeedMenu then petFeedMenu:Hide() end
            if petFeedCloseFrame then petFeedCloseFrame:UnregisterAllEvents() end
        end)
        return
    end
    if petFeedCloseFrame then
        petFeedCloseFrame:UnregisterAllEvents()
    end
    petFeedMenu:Hide()
end

local function EnsurePetFeedMenu()
    if petFeedMenu then return petFeedMenu end
    local m = CreateFrame("Frame", "kkowoUI_PetFeedMenu", _G.UIParent)
    m:SetFrameStrata("DIALOG")
    m:SetFrameLevel(80)
    m:SetClampedToScreen(true)
    m:EnableMouse(true)
    F.SkinFrame(m, { window = true })

    local title = F.CreateText(m, "small", "LEFT")
    title:SetPoint("TOPLEFT", m, "TOPLEFT", 10, -7)
    title:SetText("喂养宠物")
    m._title = title

    local emptyFS = F.CreateText(m, "tiny", "CENTER")
    emptyFS:SetPoint("CENTER", m, "CENTER", 0, -9)
    emptyFS:SetText("背包中没有宠物可吃的食物")
    emptyFS:Hide()
    m._emptyFS = emptyFS

    m:SetScript("OnHide", function()
        if petFeedCloseFrame then
            petFeedCloseFrame:UnregisterAllEvents()
        end
    end)

    if not petFeedCloseFrame then
        petFeedCloseFrame = CreateFrame("Frame")
        petFeedCloseFrame:SetScript("OnEvent", function(_, ev)
            if ev == "GLOBAL_MOUSE_DOWN" then
                if petFeedMenu and petFeedMenu:IsShown() then
                    local okOM, om = pcall(petFeedMenu.IsMouseOver, petFeedMenu)
                    local overMenu = okOM and not F.IsSecret(om) and om == true
                    local overBtn = false
                    if petFeedBtn and petFeedBtn.IsMouseOver then
                        local okOB, ob = pcall(petFeedBtn.IsMouseOver, petFeedBtn)
                        overBtn = okOB and not F.IsSecret(ob) and ob == true
                    end
                    if not overMenu and not overBtn then
                        HidePetFeedMenu()
                    end
                end
            elseif ev == "PLAYER_REGEN_DISABLED" or ev == "UNIT_PET" then
                HidePetFeedMenu()
            elseif ev == "BAG_UPDATE_DELAYED" then
                if petFeedMenu and petFeedMenu:IsShown() and not (InCombatLockdown and InCombatLockdown()) then
                    if petFeedMenu._rebuildFn then petFeedMenu._rebuildFn() end
                end
            end
        end)
    end

    m:Hide()
    if type(_G.RegisterStateDriver) == "function" then
        pcall(_G.RegisterStateDriver, m, "visibility", "[combat] hide")
    end
    petFeedMenu = m
    return m
end

local function AcquirePetFeedButton(index)
    local btn = petFeedButtons[index]
    if btn then return btn end
    local ok, b = pcall(CreateFrame, "Button", "kkowoUI_PetFeedBtn" .. index, petFeedMenu, "SecureActionButtonTemplate")
    if not (ok and b) then return nil end
    btn = b
    btn:SetSize(32, 32)
    btn:RegisterForClicks("LeftButtonUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("type", "spell")
    btn:SetAttribute("spell", FEED_PET_SPELL_ID)

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.06, 0.07, 0.09, 0.92)

    local border = btn:CreateTexture(nil, "BORDER")
    border:SetPoint("TOPLEFT", -1, 1)
    border:SetPoint("BOTTOMRIGHT", 1, -1)
    border:SetColorTexture(0.32, 0.34, 0.40, 0.88)
    btn._border = border

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn._icon = icon

    local cnt = F.CreateText(btn, "tiny", "RIGHT")
    cnt:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
    btn._count = cnt

    btn:HookScript("PostClick", function()
        HidePetFeedMenu()
    end)
    btn:SetScript("OnEnter", function(self)
        local ar, ag, ab = F.GetAccent()
        self._border:SetColorTexture(ar, ag, ab, 0.96)
        if _G.GameTooltip and self._bag ~= nil and self._slot ~= nil then
            _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT", 6, 0)
            pcall(_G.GameTooltip.SetBagItem, _G.GameTooltip, self._bag, self._slot)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        self._border:SetColorTexture(self._qr or 0.32, self._qg or 0.34, self._qb or 0.40, 0.88)
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    petFeedButtons[index] = btn
    return btn
end

local function TogglePetFeedMenu(anchor)
    if not (feedMod._active and IsHunterPlayer() and UnitExistsSafe("pet")) then return false end
    if InCombatLockdown and InCombatLockdown() then
        if _G.UIErrorsFrame and _G.UIErrorsFrame.AddMessage then
            pcall(_G.UIErrorsFrame.AddMessage, _G.UIErrorsFrame, "战斗中无法打开喂食菜单。", 1, 0.30, 0.34)
        else
            F.Print("战斗中无法打开喂食菜单，请脱战后重试。")
        end
        return false
    end
    if petFeedMenu and petFeedMenu:IsShown() then
        HidePetFeedMenu()
        return true
    end

    if _G.GameTooltip then _G.GameTooltip:Hide() end
    local menu = EnsurePetFeedMenu()
    local function populateMenu()
        if InCombatLockdown and InCombatLockdown() then return end
        local foods = ScanPetEdibleFoods()
        local pad = 8
        local headerH = 26
        local btnSz = 32
        local gap = 5
        local cols = 5
        local getQualColor = (_G.C_Item and _G.C_Item.GetItemQualityColor) or _G.GetItemQualityColor

        if #foods == 0 then
            for _, b in ipairs(petFeedButtons) do b:Hide() end
            menu._emptyFS:Show()
            menu:SetSize(188, 56)
        else
            menu._emptyFS:Hide()
            local usedCols = math_min(cols, #foods)
            local rows = math_floor((#foods - 1) / cols) + 1
            local totalW = math_max(118, pad * 2 + usedCols * btnSz + (usedCols - 1) * gap)
            local totalH = headerH + pad + rows * btnSz + (rows - 1) * gap
            menu:SetSize(totalW, totalH)

            for i, food in ipairs(foods) do
                local btn = AcquirePetFeedButton(i)
                if btn then
                    local rIdx = math_floor((i - 1) / cols)
                    local cIdx = (i - 1) % cols
                    btn:ClearAllPoints()
                    btn:SetPoint("TOPLEFT", menu, "TOPLEFT", pad + cIdx * (btnSz + gap), -(headerH + rIdx * (btnSz + gap)))
                    btn._bag = food.bag
                    btn._slot = food.slot
                    btn:SetAttribute("type", "spell")
                    btn:SetAttribute("spell", FEED_PET_SPELL_ID)
                    btn:SetAttribute("target-bag", food.bag)
                    btn:SetAttribute("target-slot", food.slot)
                    btn._icon:SetTexture(food.icon)
                    btn._count:SetText(food.count > 1 and tostring(food.count) or "")
                    local qr, qg, qb = 0.32, 0.34, 0.40
                    if getQualColor then
                        local okQ, r, g, bCol = pcall(getQualColor, food.quality or 1)
                        if okQ and not F.IsSecret(r) and type(r) == "number" then
                            qr, qg, qb = r, g, bCol
                        end
                    end
                    btn._qr, btn._qg, btn._qb = qr, qg, qb
                    btn._border:SetColorTexture(qr, qg, qb, 0.88)
                    btn:Show()
                end
            end
            for i = #foods + 1, #petFeedButtons do
                petFeedButtons[i]:Hide()
            end
        end
        F.SkinFrame(menu, { window = true })
    end

    menu._rebuildFn = populateMenu
    populateMenu()

    menu:ClearAllPoints()
    local targetAnchor = anchor or petFeedBtn
    if targetAnchor and targetAnchor.GetCenter then
        local okC, cx, cy = pcall(targetAnchor.GetCenter, targetAnchor)
        cx = okC and F.PlainNumber(cx, nil) or nil
        cy = okC and F.PlainNumber(cy, nil) or nil
        if cx and cy then
            menu:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", math_floor(cx - 12), math_floor(cy + 18))
        else
            menu:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -80)
        end
    else
        menu:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -80)
    end

    menu:Show()
    if petFeedCloseFrame then
        petFeedCloseFrame:RegisterEvent("GLOBAL_MOUSE_DOWN")
        petFeedCloseFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
        petFeedCloseFrame:RegisterEvent("UNIT_PET")
        petFeedCloseFrame:RegisterEvent("BAG_UPDATE_DELAYED")
    end
    return true
end

local function PositionPetFeedAnchor()
    if not petFeedAnchor then return end
    if InCombatLockdown and InCombatLockdown() then
        F.RunOutOfCombat("kkowoUI_PetFeedAnchor", PositionPetFeedAnchor)
        return
    end
    local db = feedMod:GetDB()
    if db.dockToPetFrame == false then return end
    local api = F.API()
    local petUF = api and type(api.GetUnitFrame) == "function" and api.GetUnitFrame("pet") or nil
    if petUF and not F.IsForbiddenFrame(petUF) then
        petFeedAnchor:ClearAllPoints()
        petFeedAnchor:SetPoint("RIGHT", petUF, "LEFT", -6, 0)
    end
end

local function UpdatePetFeedButtonVisual()
    if not (petFeedAnchor and petFeedBtn) then return end
    local show = feedMod._active and IsHunterPlayer() and UnitExistsSafe("pet")
    if not show then
        petFeedAnchor:Hide()
        HidePetFeedMenu()
        return
    end
    local sz = F.PlainNumber(feedMod:GetDB().buttonSize, 26) or 26
    petFeedAnchor:SetSize(sz, sz)
    petFeedBtn:SetSize(sz, sz)
    local happy = GetPetHappinessInfoSafe()
    local r, g, b = PetHappinessAccent(happy)
    petFeedBtn._icon:SetTexture(PetHappinessTexture(happy))
    petFeedBtn._ring:SetColorTexture(r, g, b, 0.85)
    petFeedAnchor:Show()
end

local function EnsurePetFeedWidget()
    if petFeedAnchor then return end
    local sz = F.PlainNumber(feedMod:GetDB().buttonSize, 26) or 26
    local holder = CreateFrame("Frame", "kkowoUI_HunterPetFeed", _G.UIParent)
    holder:SetSize(sz, sz)
    holder:SetPoint("CENTER", _G.UIParent, "CENTER", -220, -140)
    holder:SetFrameStrata("MEDIUM")
    holder:SetFrameLevel(32)
    holder:Hide()

    local btn = CreateFrame("Button", "kkowoUI_HunterPetFeedBtn", holder)
    btn:SetAllPoints()
    btn:RegisterForClicks("LeftButtonUp")
    F.SkinFrame(btn, { bgAlpha = 0.88 })

    local ring = btn:CreateTexture(nil, "BORDER")
    ring:SetPoint("TOPLEFT", 1, -1)
    ring:SetPoint("BOTTOMRIGHT", -1, 1)
    ring:SetColorTexture(0.36, 0.90, 0.56, 0.85)
    btn._ring = ring

    local inner = btn:CreateTexture(nil, "ARTWORK", nil, 0)
    inner:SetPoint("TOPLEFT", 2, -2)
    inner:SetPoint("BOTTOMRIGHT", -2, 2)
    inner:SetColorTexture(0.06, 0.07, 0.09, 0.94)

    local icon = btn:CreateTexture(nil, "ARTWORK", nil, 1)
    icon:SetPoint("TOPLEFT", 3, -3)
    icon:SetPoint("BOTTOMRIGHT", -3, 3)
    icon:SetTexture(ICON_HAPPY)
    icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    btn._icon = icon

    btn:SetScript("OnClick", function(self)
        TogglePetFeedMenu(self)
    end)
    btn:SetScript("OnEnter", function(self)
        local lines, happy = BuildPetHappinessTooltipLines()
        if not (lines and _G.GameTooltip) then return end
        local r, g, b = PetHappinessAccent(happy)
        _G.GameTooltip:SetOwner(self, "ANCHOR_TOP", 0, 6)
        for i, line in ipairs(lines) do
            if i == 1 then
                _G.GameTooltip:AddLine(line, r, g, b)
            elseif line == "左键点击喂养宠物" then
                _G.GameTooltip:AddLine(line, 0.37, 0.88, 0.62)
            else
                _G.GameTooltip:AddLine(line, 0.86, 0.88, 0.92)
            end
        end
        _G.GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    F.RegisterMover(holder, "HunterPetFeed", "猎人宠物喂食按钮", { "CENTER", _G.UIParent, "CENTER", -220, -140 })

    petFeedAnchor = holder
    petFeedBtn = btn
end

function feedMod:ToggleMenu()
    return TogglePetFeedMenu(petFeedBtn)
end

function feedMod:GetMenu()
    return petFeedMenu
end

function feedMod:GetButtons()
    return petFeedButtons
end

function feedMod:OnEnable()
    if not IsHunterPlayer() then return end
    EnsurePetFeedWidget()
    PositionPetFeedAnchor()
    UpdatePetFeedButtonVisual()

    self:RegisterEvent("UNIT_PET", function(_, _, unit)
        if unit == nil or unit == "player" then
            PositionPetFeedAnchor()
            UpdatePetFeedButtonVisual()
        end
    end)
    self:RegisterEvent("UNIT_HAPPINESS", UpdatePetFeedButtonVisual)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        PositionPetFeedAnchor()
        UpdatePetFeedButtonVisual()
    end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", HidePetFeedMenu)

    if F.me then
        if type(F.me.Paint) == "function" then
            petPaintHandle = F.me.Paint("unit", function(_, _, unit)
                if unit == "pet" then
                    PositionPetFeedAnchor()
                    UpdatePetFeedButtonVisual()
                end
            end)
        end
        if type(F.me.On) == "function" then
            petPlacedHandle = F.me.On("FramePlaced", function(key)
                if key == "unitframes.pet" then
                    PositionPetFeedAnchor()
                end
            end)
            petStyleHandle = F.me.On("StyleChanged", function()
                if petFeedBtn then F.SkinFrame(petFeedBtn, { bgAlpha = 0.88 }) end
                if petFeedMenu then
                    F.RunOutOfCombat("kkowoUI_PetFeedStyle", function()
                        if petFeedMenu then F.SkinFrame(petFeedMenu, { window = true }) end
                    end)
                end
            end)
        end
    end
end

function feedMod:OnDisable()
    HidePetFeedMenu()
    if petFeedAnchor then petFeedAnchor:Hide() end
    local api = F.API()
    if api and api.Off then
        if petPaintHandle then pcall(api.Off, petPaintHandle); petPaintHandle = nil end
        if petPlacedHandle then pcall(api.Off, petPlacedHandle); petPlacedHandle = nil end
        if petStyleHandle then pcall(api.Off, petStyleHandle); petStyleHandle = nil end
    end
end
