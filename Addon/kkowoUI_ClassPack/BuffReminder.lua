----------------------------------------------------------------------
--  kkowoUI — Modules/BuffReminder.lua
--  无限服脱战/进本前个人常驻 Buff 与消耗品缺失自检条（Phase 3 · F3）：
--    • 填补 EllesmereUIQoL_RaidBuffCheck 在无限服（IS_FOREVER）被禁用的空白
--    • 脱战检测自身职业常驻 Buff、猎人/术士宠物、盗贼毒药与副本内进食充分
--    • 进战瞬间隐藏、坐骑/死亡/飞行中静默、0 CLEU、0 闲置 OnUpdate、12.1 机密安全
--    • 严格接入 F.Mover 解锁协议（解锁期展示预览行，停用自动注销）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, type = ipairs, pairs, pcall, type
local math_floor = math.floor
local CreateFrame = CreateFrame
local C_Timer = _G.C_Timer

local mod = F.RegisterModule("buffReminder", {
    title = "脱战增益提醒",
    desc = "脱战检测缺失的职业常驻增益、宠物与副本进食，进战自动隐藏。",
    group = "combat",
    order = 18,
    defaults = {
        enabled = true,
        checkClassBuff = true,
        checkPet = true,
        checkPoison = true,
        checkFoodInInstance = true,
        inInstanceOnly = false,
        iconSize = 34,
    },
})

local MOVER_KEY = "kkowoUI_BuffReminder"
local ICON_GAP = 6
local MAX_SLOTS = 6

-- 各职业无限服核心常驻 Buff（名称与经典法术 ID 双保险，任一命中即视为已覆盖）
local CLASS_CHECKS = {
    HUNTER = {
        {
            id = "aspect",
            label = "缺守护",
            icon = 136076, -- Spell_Nature_RavenForm (雄鹰守护)
            names = { "雄鹰守护", "灵猴守护", "猎豹守护", "豹群守护", "野性守护", "蝰蛇守护", "龙鹰守护", "野兽守护", "Aspect of" },
            ids = { 13165, 14318, 14319, 14320, 14321, 14322, 25296, 13163, 5118, 13159, 20043, 20190, 34074, 13161 },
        },
        {
            id = "pet",
            kind = "pet",
            label = "未召宠",
            icon = 132161, -- Ability_Hunter_BeastCall
        },
    },
    MAGE = {
        {
            id = "int",
            label = "缺智力",
            icon = 135932, -- Spell_Holy_MagicalSentry
            names = { "奥术智慧", "奥术光辉", "Arcane Intellect", "Arcane Brilliance" },
            ids = { 1459, 1460, 1461, 10156, 10157, 23028 },
        },
        {
            id = "armor",
            label = "缺护甲",
            icon = 135843, -- Spell_Frost_FrostArmor02
            names = { "霜甲术", "冰甲术", "魔甲术", "熔岩护甲", "Frost Armor", "Ice Armor", "Mage Armor", "Molten Armor" },
            ids = { 168, 7300, 7301, 7302, 7320, 10219, 10220, 6117, 22782, 22783 },
        },
    },
    PRIEST = {
        {
            id = "fort",
            label = "缺韧",
            icon = 135987, -- Spell_Holy_WordFortitude
            names = { "真言术：韧", "坚韧祷言", "Power Word: Fortitude", "Prayer of Fortitude" },
            ids = { 1243, 1244, 1245, 2791, 10937, 10938, 21562, 21564 },
        },
        {
            id = "innerfire",
            label = "缺心火",
            icon = 135926, -- Spell_Holy_InnerFire
            names = { "心灵之火", "Inner Fire" },
            ids = { 588, 7128, 602, 1006, 10951, 10952 },
        },
    },
    WARLOCK = {
        {
            id = "demonarmor",
            label = "缺魔甲",
            icon = 136185, -- Spell_Shadow_RagingScream
            names = { "恶魔皮肤", "魔甲术", "邪甲术", "Demon Skin", "Demon Armor", "Fel Armor" },
            ids = { 687, 696, 706, 1086, 11733, 11734, 11735 },
        },
        {
            id = "pet",
            kind = "pet",
            label = "未召宠",
            icon = 136218, -- Spell_Shadow_SummonImp
        },
    },
    DRUID = {
        {
            id = "motw",
            label = "缺爪子",
            icon = 136078, -- Spell_Nature_Regeneration
            names = { "野性印记", "野性赐福", "Mark of the Wild", "Gift of the Wild" },
            ids = { 1126, 5232, 6756, 5234, 8907, 9884, 9885, 21849, 21850 },
        },
        {
            id = "thorns",
            label = "缺荆棘",
            icon = 136104, -- Spell_Nature_Thorns
            names = { "荆棘术", "Thorns" },
            ids = { 467, 782, 1075, 8914, 9756, 9910 },
        },
    },
    SHAMAN = {
        {
            id = "shield",
            label = "缺护盾",
            icon = 136051, -- Spell_Nature_LightningShield
            names = { "闪电之盾", "水之护盾", "Lightning Shield", "Water Shield" },
            ids = { 324, 325, 905, 945, 8134, 10431, 10432 },
        },
    },
    PALADIN = {
        {
            id = "aura",
            label = "缺光环",
            icon = 135893, -- Spell_Holy_DevotionAura
            names = { "光环", "Aura" },
            ids = { 465, 10290, 643, 10291, 1032, 10292, 10293, 7294, 10298, 10299, 10300, 10301, 19746, 19876, 19888, 19891, 20218 },
        },
    },
    WARRIOR = {
        {
            id = "shout",
            label = "缺怒吼",
            icon = 132333, -- Ability_Warrior_BattleShout
            instanceOnly = true,
            names = { "战斗怒吼", "命令怒吼", "Battle Shout", "Commanding Shout" },
            ids = { 6673, 5242, 6192, 11549, 11550, 11551, 25289 },
        },
    },
    ROGUE = {
        {
            id = "poison",
            kind = "poison",
            label = "缺毒药",
            icon = 132273, -- Ability_Poisons
        },
    },
}

local FOOD_CHECK = {
    id = "food",
    label = "缺进食",
    icon = 134062, -- INV_Misc_Food_15
    names = { "进食充分", "Well Fed" },
    ids = { 19705, 19706, 19708, 19709, 19710, 19711, 24799, 25694 },
}

local barFrame = nil
local slots = {}
local scratchMissing = {}
local pendingTimer = nil

local function IsInTrackedInstance()
    if type(_G.IsInInstance) ~= "function" then return false end
    local ok, inInst, instType = pcall(_G.IsInInstance)
    if not ok or F.IsSecret(inInst) or inInst ~= true then return false end
    local cleanType = F.PlainString(instType, "none")
    return cleanType == "party" or cleanType == "raid"
end

local function ShouldSuppressNow()
    if _G.InCombatLockdown and _G.InCombatLockdown() then return true end
    if _G.UnitIsDeadOrGhost then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "player")
        if okD and not F.IsSecret(dead) and dead == true then return true end
    end
    if _G.UnitOnTaxi then
        local okT, taxi = pcall(_G.UnitOnTaxi, "player")
        if okT and not F.IsSecret(taxi) and taxi == true then return true end
    end
    if _G.IsMounted then
        local okM, mnt = pcall(_G.IsMounted)
        if okM and not F.IsSecret(mnt) and mnt == true then return true end
    end
    if _G.UnitInVehicle then
        local okV, veh = pcall(_G.UnitInVehicle, "player")
        if okV and not F.IsSecret(veh) and veh == true then return true end
    end
    return false
end

-- 脱战扫描玩家全部有益光环；若遇到 12.1 机密值返回 sawSecret=true 以防误报
local function ScanPlayerHelpfulAuras()
    local ids = {}
    local names = {}
    local sawSecret = false
    local ca = _G.C_UnitAuras
    if ca and type(ca.GetAuraDataByIndex) == "function" then
        for i = 1, 40 do
            local ok, aura = pcall(ca.GetAuraDataByIndex, "player", i, "HELPFUL")
            if not ok then
                sawSecret = true
                break
            end
            if type(aura) == "nil" then break end
            if F.IsSecret(aura) then
                sawSecret = true
                break
            end
            local rawSid = aura.spellId
            local sid = F.PlainNumber(rawSid, nil)
            local sname = F.PlainString(aura.name, nil)
            if sid then ids[sid] = true end
            if sname then names[#names + 1] = sname end
            if type(rawSid) ~= "nil" and not sid then sawSecret = true end
        end
    elseif type(_G.UnitBuff) == "function" then
        for i = 1, 40 do
            local ok, name, _, _, _, _, _, _, _, _, sid = pcall(_G.UnitBuff, "player", i)
            if not ok or type(name) == "nil" then break end
            local sname = F.PlainString(name, nil)
            local nsid = F.PlainNumber(sid, nil)
            if nsid then ids[nsid] = true end
            if sname then names[#names + 1] = sname end
            if type(name) ~= "nil" and not sname then sawSecret = true end
        end
    end
    return ids, names, sawSecret
end

local function AuraMatchesCheck(check, ids, names)
    if check.ids then
        for i = 1, #check.ids do
            if ids[check.ids[i]] then return true end
        end
    end
    if check.names then
        for i = 1, #names do
            local aName = names[i]
            for j = 1, #check.names do
                if aName:find(check.names[j], 1, true) then
                    return true
                end
            end
        end
    end
    return false
end

local function HasPetPresent()
    if type(_G.UnitExists) ~= "function" then return true end
    local okE, ex = pcall(_G.UnitExists, "pet")
    if not okE or F.IsSecret(ex) then return true end
    if ex ~= true then return false end
    if type(_G.UnitIsDeadOrGhost) == "function" then
        local okD, dead = pcall(_G.UnitIsDeadOrGhost, "pet")
        if okD and not F.IsSecret(dead) and dead == true then return false end
    end
    return true
end

local function HasMainHandEnchant()
    if type(_G.GetWeaponEnchantInfo) ~= "function" then return true end
    local ok, hasMain = pcall(_G.GetWeaponEnchantInfo)
    if not ok or F.IsSecret(hasMain) then return true end
    return hasMain == true
end

local function EnsureSlot(i)
    if slots[i] then return slots[i] end
    local ST = F.StyleTokens
    local M = F.Motion
    local btn = CreateFrame("Frame", nil, barFrame)
    btn:SetSize(34, 34)
    local rad = 6

    local bg = btn:CreateTexture(nil, "BACKGROUND", nil, -6)
    bg:SetAllPoints()
    bg:SetColorTexture(0.04, 0.045, 0.062, 0.90)
    btn._bg = bg

    local tex = btn:CreateTexture(nil, "ARTWORK")
    tex:SetPoint("TOPLEFT", 2, -2)
    tex:SetPoint("BOTTOMRIGHT", -2, 2)
    tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn._tex = tex

    -- 暖琥珀轻脉冲提示边（脱战柔和呼吸，进战或解锁立即静默）
    local edge = btn:CreateTexture(nil, "OVERLAY", nil, 3)
    edge:SetAllPoints()
    edge:SetColorTexture(0.94, 0.75, 0.34, 0.22)
    edge:SetBlendMode("ADD")
    btn._edge = edge

    if ST then
        ST.SetHostIconMode(btn, true)
        ST.MaskTexture(btn, bg, rad)
        ST.MaskIcon(btn, tex, rad, { keepIfLoaded = true })
        ST.MaskTexture(btn, edge, rad)
        ST.ApplyRoundedBorder(btn, rad, 0.94, 0.75, 0.34, 0.92, 5)
    else
        F.Theme.StylePanel(btn, 0.88, 0.8)
    end

    if M and M.EnsurePulseAlpha then
        local ag = M.EnsurePulseAlpha(edge, 0.06, 0.24, 1.8)
        btn._pulseAG = ag
        if M.RegisterLoopAnim then
            M.RegisterLoopAnim(ag, function()
                return mod._active == true and btn:IsVisible() and not M.IsUnlockQuiet()
                    and not (_G.InCombatLockdown and _G.InCombatLockdown())
                    and ST and ST.GetFXIntensity and ST.GetFXIntensity() ~= "off"
            end)
        end
    end

    local lbl = btn:CreateFontString(nil, "OVERLAY")
    if ST and ST.ApplyText then
        ST.ApplyText(lbl, 10, 0.98, 0.86, 0.52, 1)
    else
        F.Theme.ApplyFont(lbl, 10, "", 0.98, 0.86, 0.52, 1)
    end
    lbl:SetPoint("TOP", btn, "BOTTOM", 0, -4)
    lbl:SetJustifyH("CENTER")
    lbl:SetWordWrap(false)
    btn._lbl = lbl

    slots[i] = btn
    return btn
end

local function EnsureBar()
    if barFrame then return barFrame end
    local f = CreateFrame("Frame", MOVER_KEY, _G.UIParent)
    f:SetSize(120, 52)
    f:SetFrameStrata("MEDIUM")
    f:EnableMouse(false)
    f:Hide()
    if F.Motion and F.Motion.AttachPanelFade then
        F.Motion.AttachPanelFade(f, { dy = -3, duration = 0.16 })
    end
    barFrame = f
    if F.Mover and F.Mover.Register then
        F.Mover.Register({
            key = MOVER_KEY,
            label = "脱战增益提醒",
            frame = f,
            order = 32,
            defaultPoint = "CENTER",
            defaultRelPoint = "CENTER",
            defaultX = 0,
            defaultY = -110,
            isHidden = function() return not mod._active end,
        })
    else
        f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -110)
    end
    return f
end

local function RenderMissing(list)
    local f = EnsureBar()
    local db = mod:GetDB()
    local ST = F.StyleTokens
    local M = F.Motion
    local sz = math_floor(F.PlainNumber(db.iconSize, 34) or 34)
    if sz < 24 then sz = 24 elseif sz > 48 then sz = 48 end

    local n = #list
    if n == 0 then
        for i = 1, #slots do
            if slots[i]._pulseAG and slots[i]._pulseAG:IsPlaying() then slots[i]._pulseAG:Stop() end
        end
        f:Hide()
        return
    end
    if n > MAX_SLOTS then n = MAX_SLOTS end
    local totalW = n * sz + (n - 1) * ICON_GAP
    f:SetSize(totalW, sz + 18)

    local wantPulse = not (M and M.IsUnlockQuiet and M.IsUnlockQuiet())
        and not (_G.InCombatLockdown and _G.InCombatLockdown())
        and (not ST or not ST.GetFXIntensity or ST.GetFXIntensity() ~= "off")

    for i = 1, #slots do
        if slots[i]._pulseAG and slots[i]._pulseAG:IsPlaying() then slots[i]._pulseAG:Stop() end
        slots[i]:Hide()
    end
    for i = 1, n do
        local item = list[i]
        local slot = EnsureSlot(i)
        slot:SetSize(sz, sz)
        slot:ClearAllPoints()
        slot:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * (sz + ICON_GAP), 0)
        slot._tex:SetTexture(item.icon or 134400)
        slot._lbl:SetText(item.label or "缺增益")
        slot:Show()
        if slot._pulseAG then
            if wantPulse then
                slot._pulseAG:Play()
            else
                slot._edge:SetAlpha(0.14)
            end
        end
    end
    f:Show()
end

local function RefreshNow()
    if not mod._active then
        if barFrame then barFrame:Hide() end
        return
    end
    local unlocked = F.Mover and F.Mover.IsUnlocked and F.Mover.IsUnlocked()
    if unlocked then
        RenderMissing({
            { icon = 136076, label = "缺守护" },
            { icon = 134062, label = "缺进食" },
        })
        return
    end
    if ShouldSuppressNow() then
        if barFrame then barFrame:Hide() end
        return
    end

    local db = mod:GetDB()
    local inInst = IsInTrackedInstance()
    if db.inInstanceOnly == true and not inInst then
        if barFrame then barFrame:Hide() end
        return
    end

    local ids, names, sawSecret = ScanPlayerHelpfulAuras()
    if sawSecret then
        if barFrame then barFrame:Hide() end
        return
    end

    for i = #scratchMissing, 1, -1 do scratchMissing[i] = nil end
    local cls = F.GetPlayerClass and F.GetPlayerClass() or nil
    local checks = cls and CLASS_CHECKS[cls] or nil
    if checks then
        for i = 1, #checks do
            local ck = checks[i]
            local skip = (ck.instanceOnly and not inInst)
            if not skip then
                if ck.kind == "pet" then
                    if db.checkPet ~= false and not HasPetPresent() then
                        scratchMissing[#scratchMissing + 1] = ck
                    end
                elseif ck.kind == "poison" then
                    if db.checkPoison ~= false and not HasMainHandEnchant() then
                        scratchMissing[#scratchMissing + 1] = ck
                    end
                else
                    if db.checkClassBuff ~= false and not AuraMatchesCheck(ck, ids, names) then
                        scratchMissing[#scratchMissing + 1] = ck
                    end
                end
            end
        end
    end

    if db.checkFoodInInstance ~= false and inInst then
        if not AuraMatchesCheck(FOOD_CHECK, ids, names) then
            scratchMissing[#scratchMissing + 1] = FOOD_CHECK
        end
    end

    RenderMissing(scratchMissing)
end

local function ScheduleRefresh()
    if pendingTimer then return end
    if C_Timer and C_Timer.After then
        pendingTimer = true
        C_Timer.After(0.25, function()
            pendingTimer = nil
            RefreshNow()
        end)
    else
        RefreshNow()
    end
end

function mod:OnEnable()
    EnsureBar()
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback(MOVER_KEY, function() RefreshNow() end)
    end
    self:RegisterEvent("PLAYER_ENTERING_WORLD", ScheduleRefresh)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        if barFrame then barFrame:Hide() end
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", ScheduleRefresh)
    self:RegisterEvent("PLAYER_DEAD", function()
        if barFrame then barFrame:Hide() end
    end)
    self:RegisterEvent("PLAYER_ALIVE", ScheduleRefresh)
    self:RegisterEvent("PLAYER_UNGHOST", ScheduleRefresh)
    self:RegisterEvent("PLAYER_CONTROL_LOST", ScheduleRefresh)
    self:RegisterEvent("PLAYER_CONTROL_GAINED", ScheduleRefresh)
    self:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED", ScheduleRefresh)
    self:RegisterEvent("WEAPON_ENCHANT_CHANGED", ScheduleRefresh)
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_PET", "player", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_ENTERED_VEHICLE", "player", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_EXITED_VEHICLE", "player", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_HEALTH", "pet", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_FLAGS", "pet", ScheduleRefresh)
    self:RegisterUnitEvent("UNIT_AURA", "player", ScheduleRefresh)
    ScheduleRefresh()
end

function mod:OnRefresh()
    RefreshNow()
end

function mod:OnDisable()
    pendingTimer = nil
    if F.Mover and F.Mover.RegisterUnlockCallback then
        F.Mover.RegisterUnlockCallback(MOVER_KEY, nil)
    end
    if barFrame then barFrame:Hide() end
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "仅副本内提示",
        tooltip = "开启后只在五人本或团本内脱战提醒，野外与主城保持静默。",
        getValue = function() return db.inInstanceOnly == true end,
        setValue = function(v) db.inInstanceOnly = v == true; RefreshNow() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "职业常驻增益",
        tooltip = "脱战检查本职业守护/护甲/智力/韧/爪子/光环等核心常驻增益。",
        getValue = function() return db.checkClassBuff ~= false end,
        setValue = function(v) db.checkClassBuff = v == true; RefreshNow() end,
    }, {
        type = "toggle",
        text = "宠物与毒药提醒",
        tooltip = "猎人/术士未召宠或宠物阵亡，及盗贼主手缺毒药时提醒。",
        getValue = function() return db.checkPet ~= false and db.checkPoison ~= false end,
        setValue = function(v) db.checkPet = v == true; db.checkPoison = v == true; RefreshNow() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "副本缺进食提醒",
        tooltip = "进入五人本或团本后，脱战缺少「进食充分」时提示。",
        getValue = function() return db.checkFoodInInstance ~= false end,
        setValue = function(v) db.checkFoodInInstance = v == true; RefreshNow() end,
    }, {
        type = "slider",
        text = "图标大小",
        min = 24, max = 48, step = 2,
        getValue = function() return F.PlainNumber(db.iconSize, 34) or 34 end,
        setValue = function(v) db.iconSize = math_floor(v + 0.5); RefreshNow() end,
    })
    y = y - h
    return y
end
