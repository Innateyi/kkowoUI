----------------------------------------------------------------------
--  kkowoUI_KeybindBoard — KeybindBoard.lua (LoD)
--  可视化实体键盘拖拽绑键器（/kk keys 或 /dui keys 打开）
--  基于 DaylightUI.API（Skin / Text / Tab / Close / Accent / CardColors）
--    • 60% / 75% / 87键(TKL) / 全尺寸 4 套实体键盘布局
--    • 常规 / Shift / Ctrl / Alt / S+C / S+A 6 组修饰键页签 + 鼠标滚轮/侧键
--    • 底部 6 条动作条槽位参考条，支持法术书/宏/物品/宠物/动作槽直接拖拽绑键
--    • 悬停原生提示，右键一键解绑，战斗中自动锁定并显示警示条（0 Taint）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, pairs, pcall, select, tostring, tonumber, type =
    ipairs, math.floor, pairs, pcall, select, tostring, tonumber, type
local table_concat = table.concat
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local GameTooltip = _G.GameTooltip

local mod = F.RegisterModule("keybindBoard", {
    title = "可视化键位图",
    desc = "打开实体键盘布局拖拽绑定技能，右键解绑，战斗中自动锁定。",
    group = "qol",
    order = 45,
    defaults = {
        enabled = true,
        layout = "75",
        actionBar = 1,
    },
})

local boardFrame = nil
local currentModPrefix = ""
local keyButtons = {}
local slotButtons = {}
local modTabButtons = {}
local layoutTabButtons = {}
local barTabButtons = {}
local combatBanner = nil
local inCombat = false
local pendingSlotCmd = nil

local function IsCombatLocked()
    return inCombat or ((InCombatLockdown and InCombatLockdown()) == true)
end

local MOD_TABS = {
    { prefix = "",            label = "常规" },
    { prefix = "SHIFT-",      label = "Shift" },
    { prefix = "CTRL-",       label = "Ctrl" },
    { prefix = "ALT-",        label = "Alt" },
    { prefix = "SHIFT-CTRL-", label = "S+C" },
    { prefix = "SHIFT-ALT-",  label = "S+A" },
}

local LAYOUT_TABS = {
    { id = "60",   label = "60%" },
    { id = "75",   label = "75%" },
    { id = "tkl",  label = "87键" },
    { id = "full", label = "全尺寸" },
}

local BAR_SPECS = {
    { id = 1, label = "主动作条",    startSlot = 1,   cmdPrefix = "ACTIONBUTTON" },
    { id = 2, label = "左下动作条",  startSlot = 61,  cmdPrefix = "MULTIACTIONBAR1BUTTON" },
    { id = 3, label = "右下动作条",  startSlot = 49,  cmdPrefix = "MULTIACTIONBAR2BUTTON" },
    { id = 4, label = "右侧动作条1", startSlot = 25,  cmdPrefix = "MULTIACTIONBAR3BUTTON" },
    { id = 5, label = "右侧动作条2", startSlot = 37,  cmdPrefix = "MULTIACTIONBAR4BUTTON" },
    { id = 6, label = "动作条6",     startSlot = 145, cmdPrefix = "MULTIACTIONBAR5BUTTON" },
}

local ROW_FUNC = {
    { key = "F1",  label = "F1",  w = 1 }, { key = "F2",  label = "F2",  w = 1 },
    { key = "F3",  label = "F3",  w = 1 }, { key = "F4",  label = "F4",  w = 1 },
    { key = "F5",  label = "F5",  w = 1 }, { key = "F6",  label = "F6",  w = 1 },
    { key = "F7",  label = "F7",  w = 1 }, { key = "F8",  label = "F8",  w = 1 },
    { key = "F9",  label = "F9",  w = 1 }, { key = "F10", label = "F10", w = 1 },
    { key = "F11", label = "F11", w = 1 }, { key = "F12", label = "F12", w = 1 },
}

local KEY_ROWS = {
    {
        { key = "`", label = "~", w = 1 }, { key = "1", label = "1", w = 1 },
        { key = "2", label = "2", w = 1 }, { key = "3", label = "3", w = 1 },
        { key = "4", label = "4", w = 1 }, { key = "5", label = "5", w = 1 },
        { key = "6", label = "6", w = 1 }, { key = "7", label = "7", w = 1 },
        { key = "8", label = "8", w = 1 }, { key = "9", label = "9", w = 1 },
        { key = "0", label = "0", w = 1 }, { key = "-", label = "-", w = 1 },
        { key = "=", label = "=", w = 1 }, { key = "BACKSPACE", label = "退格", w = 1.6 },
    },
    {
        { key = "TAB", label = "Tab", w = 1.4 }, { key = "Q", label = "Q", w = 1 },
        { key = "W", label = "W", w = 1 }, { key = "E", label = "E", w = 1 },
        { key = "R", label = "R", w = 1 }, { key = "T", label = "T", w = 1 },
        { key = "Y", label = "Y", w = 1 }, { key = "U", label = "U", w = 1 },
        { key = "I", label = "I", w = 1 }, { key = "O", label = "O", w = 1 },
        { key = "P", label = "P", w = 1 }, { key = "[", label = "[", w = 1 },
        { key = "]", label = "]", w = 1 }, { key = "\\", label = "\\", w = 1.2 },
    },
    {
        { key = "CAPSLOCK", label = "大写", w = 1.7 }, { key = "A", label = "A", w = 1 },
        { key = "S", label = "S", w = 1 }, { key = "D", label = "D", w = 1 },
        { key = "F", label = "F", w = 1 }, { key = "G", label = "G", w = 1 },
        { key = "H", label = "H", w = 1 }, { key = "J", label = "J", w = 1 },
        { key = "K", label = "K", w = 1 }, { key = "L", label = "L", w = 1 },
        { key = ";", label = ";", w = 1 }, { key = "'", label = "'", w = 1 },
        { key = "ENTER", label = "回车", w = 1.9 },
    },
    {
        { key = "Z", label = "Z", w = 1, offsetX = 1.2 },
        { key = "X", label = "X", w = 1 }, { key = "C", label = "C", w = 1 },
        { key = "V", label = "V", w = 1 }, { key = "B", label = "B", w = 1 },
        { key = "N", label = "N", w = 1 }, { key = "M", label = "M", w = 1 },
        { key = ",", label = ",", w = 1 }, { key = ".", label = ".", w = 1 },
        { key = "/", label = "/", w = 1 },
    },
}

local MOUSE_KEYS = {
    { key = "MOUSEWHEELUP",   label = "滚轮上", w = 1.6 },
    { key = "MOUSEWHEELDOWN", label = "滚轮下", w = 1.6 },
    { key = "BUTTON3",        label = "中键",   w = 1.4 },
    { key = "BUTTON4",        label = "侧键4",  w = 1.5 },
    { key = "BUTTON5",        label = "侧键5",  w = 1.5 },
    { key = "SPACE",          label = "空格",   w = 2.6 },
}

local NAV_KEYS = {
    { key = "INSERT",   label = "插入", col = 0, row = 0 },
    { key = "HOME",     label = "行首", col = 1, row = 0 },
    { key = "PAGEUP",   label = "上页", col = 2, row = 0 },
    { key = "DELETE",   label = "删除", col = 0, row = 1 },
    { key = "END",      label = "行尾", col = 1, row = 1 },
    { key = "PAGEDOWN", label = "下页", col = 2, row = 1 },
    { key = "UP",       label = "上",   col = 1, row = 2.6 },
    { key = "LEFT",     label = "左",   col = 0, row = 3.6 },
    { key = "DOWN",     label = "下",   col = 1, row = 3.6 },
    { key = "RIGHT",    label = "右",   col = 2, row = 3.6 },
}

local NUMPAD_KEYS = {
    { key = "NUMPAD7", label = "小7" }, { key = "NUMPAD8", label = "小8" }, { key = "NUMPAD9", label = "小9" },
    { key = "NUMPAD4", label = "小4" }, { key = "NUMPAD5", label = "小5" }, { key = "NUMPAD6", label = "小6" },
    { key = "NUMPAD1", label = "小1" }, { key = "NUMPAD2", label = "小2" }, { key = "NUMPAD3", label = "小3" },
    { key = "NUMPAD0", label = "小0" }, { key = "NUMPADDECIMAL", label = "小." }, { key = "NUMPADPLUS", label = "小+" },
}

local KEY_TOKEN_ZH = {
    BACKSPACE = "退格", TAB = "Tab", CAPSLOCK = "大写锁定", ENTER = "回车", SPACE = "空格",
    MOUSEWHEELUP = "滚轮上", MOUSEWHEELDOWN = "滚轮下",
    BUTTON3 = "鼠标中键", BUTTON4 = "鼠标侧键4", BUTTON5 = "鼠标侧键5",
    INSERT = "插入", HOME = "行首", PAGEUP = "上页",
    DELETE = "删除", END = "行尾", PAGEDOWN = "下页",
    UP = "方向上", DOWN = "方向下", LEFT = "方向左", RIGHT = "方向右",
    NUMPAD0 = "小键盘0", NUMPAD1 = "小键盘1", NUMPAD2 = "小键盘2", NUMPAD3 = "小键盘3",
    NUMPAD4 = "小键盘4", NUMPAD5 = "小键盘5", NUMPAD6 = "小键盘6", NUMPAD7 = "小键盘7",
    NUMPAD8 = "小键盘8", NUMPAD9 = "小键盘9", NUMPADDECIMAL = "小键盘.", NUMPADPLUS = "小键盘+",
}

local function FormatKeyZh(fullKey)
    if type(fullKey) ~= "string" or fullKey == "" then return "" end
    local rest = fullKey
    local mods = {}
    if rest:find("SHIFT%-") then mods[#mods + 1] = "Shift"; rest = rest:gsub("SHIFT%-", "", 1) end
    if rest:find("CTRL%-") then mods[#mods + 1] = "Ctrl"; rest = rest:gsub("CTRL%-", "", 1) end
    if rest:find("ALT%-") then mods[#mods + 1] = "Alt"; rest = rest:gsub("ALT%-", "", 1) end
    local base = KEY_TOKEN_ZH[rest] or rest
    if #mods > 0 then
        return table_concat(mods, "+") .. "+" .. base
    end
    return base
end

local CMD_FRIENDLY_ZH = {}
local CMD_TO_SLOT = {}
for _, b in ipairs(BAR_SPECS) do
    for i = 1, 12 do
        CMD_FRIENDLY_ZH[b.cmdPrefix .. i] = b.label .. " 第 " .. tostring(i) .. " 格"
        CMD_TO_SLOT[b.cmdPrefix .. i] = b.startSlot + i - 1
    end
end

local function SaveCurrentBindings()
    if IsCombatLocked() then return end
    if _G.SaveBindings and _G.GetCurrentBindingSet then
        pcall(_G.SaveBindings, _G.GetCurrentBindingSet())
    end
end

local function ResolveBindingInfo(cmd)
    cmd = F.PlainString(cmd, nil)
    if not cmd or cmd == "" then return nil, nil, nil end
    local slot = CMD_TO_SLOT[cmd]
    if slot and _G.GetActionTexture then
        local okT, tex = pcall(_G.GetActionTexture, slot)
        if not okT or F.IsSecret(tex) then tex = nil end
        local kind, id
        if _G.GetActionInfo then
            local okA, k, i = pcall(_G.GetActionInfo, slot)
            if okA and not F.IsSecret(k) and not F.IsSecret(i) then
                kind, id = k, i
            end
        end
        return tex, "action", slot, kind, id
    end
    local petIdx = cmd:match("^BONUSACTIONBUTTON(%d+)$")
    if petIdx and _G.GetPetActionInfo then
        local idx = tonumber(petIdx)
        if idx then
            local ok, _, tex = pcall(_G.GetPetActionInfo, idx)
            if ok and not F.IsSecret(tex) and tex then
                return tex, "petaction", idx
            end
        end
    end
    local spellName = cmd:match("^SPELL (.+)$")
    if spellName then
        local tex
        if _G.C_Spell and _G.C_Spell.GetSpellTexture then
            local ok, t = pcall(_G.C_Spell.GetSpellTexture, spellName)
            if ok and not F.IsSecret(t) then tex = t end
        elseif _G.GetSpellTexture then
            local ok, t = pcall(_G.GetSpellTexture, spellName)
            if ok and not F.IsSecret(t) then tex = t end
        end
        return tex, "spell", spellName
    end
    local macroName = cmd:match("^MACRO (.+)$")
    if macroName and _G.GetMacroInfo then
        local ok, _, tex = pcall(_G.GetMacroInfo, macroName)
        if not ok or F.IsSecret(tex) then tex = nil end
        return tex or 134400, "macro", macroName
    end
    local itemName = cmd:match("^ITEM (.+)$")
    if itemName then
        local tex
        if _G.C_Item and _G.C_Item.GetItemIconByID then
            local ok, t = pcall(_G.C_Item.GetItemIconByID, itemName)
            if ok and not F.IsSecret(t) then tex = t end
        end
        return tex or 134400, "item", itemName
    end
    return nil, "command", cmd
end

local function GetKeyFriendlyLabel(cmd)
    cmd = F.PlainString(cmd, nil)
    if not cmd or cmd == "" then return "未绑定" end
    if CMD_FRIENDLY_ZH[cmd] then return CMD_FRIENDLY_ZH[cmd] end
    local petIdx = cmd:match("^BONUSACTIONBUTTON(%d+)$")
    if petIdx then return "宠物栏 第 " .. petIdx .. " 格" end
    local sp = cmd:match("^SPELL (.+)$")
    if sp then return "法术：" .. sp end
    local mc = cmd:match("^MACRO (.+)$")
    if mc then return "宏：" .. mc end
    local it = cmd:match("^ITEM (.+)$")
    if it then return "物品：" .. it end
    local gName = _G["BINDING_NAME_" .. cmd]
    if type(gName) == "string" and gName ~= "" then return gName end
    return cmd
end

local function CreateEdgeBorder(parent)
    local edges = {}
    local t = parent:CreateTexture(nil, "BORDER", nil, 1)
    t:SetPoint("TOPLEFT", 0, 0); t:SetPoint("TOPRIGHT", 0, 0); t:SetHeight(1)
    local b = parent:CreateTexture(nil, "BORDER", nil, 1)
    b:SetPoint("BOTTOMLEFT", 0, 0); b:SetPoint("BOTTOMRIGHT", 0, 0); b:SetHeight(1)
    local l = parent:CreateTexture(nil, "BORDER", nil, 1)
    l:SetPoint("TOPLEFT", 0, 0); l:SetPoint("BOTTOMLEFT", 0, 0); l:SetWidth(1)
    local r = parent:CreateTexture(nil, "BORDER", nil, 1)
    r:SetPoint("TOPRIGHT", 0, 0); r:SetPoint("BOTTOMRIGHT", 0, 0); r:SetWidth(1)
    edges[1], edges[2], edges[3], edges[4] = t, b, l, r
    parent._edges = edges
end

local function PaintEdgeBorder(frame, r, g, b, a)
    if not frame or not frame._edges then return end
    for i = 1, 4 do
        frame._edges[i]:SetColorTexture(r, g, b, a or 0.9)
    end
end

local RefreshAllKeys

local function HandleDropOnKey(btn)
    if IsCombatLocked() then
        F.Print("|cffff5555战斗中已锁定键位修改，脱战后再拖放绑定。|r")
        return
    end
    local cursorType, a1, a2, a3
    if _G.GetCursorInfo then
        local okC, ct, p1, p2, p3 = pcall(_G.GetCursorInfo)
        if okC then
            cursorType = F.PlainString(ct, nil)
            a1 = (not F.IsSecret(p1)) and p1 or nil
            a2 = (not F.IsSecret(p2)) and p2 or nil
            a3 = (not F.IsSecret(p3)) and p3 or nil
        end
    end
    if not cursorType then return end

    local fullKey = currentModPrefix .. btn._baseKey
    local bound = false

    if cursorType == "spell" then
        local spellID = a3
        if (not spellID) and _G.C_SpellBook and _G.C_SpellBook.GetSpellBookItemInfo then
            local bank = (a2 == "pet" and _G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Pet)
                or (_G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Player)
            local ok, info = pcall(_G.C_SpellBook.GetSpellBookItemInfo, a1, bank)
            if ok and type(info) == "table" then spellID = info.actionID or info.spellID end
        elseif (not spellID) and _G.GetSpellBookItemInfo then
            local ok, _, id = pcall(_G.GetSpellBookItemInfo, a1, a2 or "spell")
            if ok then spellID = id end
        end
        local spellName
        if spellID and _G.C_Spell and _G.C_Spell.GetSpellName then
            local ok, nm = pcall(_G.C_Spell.GetSpellName, spellID)
            if ok then spellName = F.PlainString(nm, nil) end
        elseif spellID and _G.GetSpellInfo then
            local ok, nm = pcall(_G.GetSpellInfo, spellID)
            if ok then spellName = F.PlainString(nm, nil) end
        end
        if spellName and _G.SetBindingSpell then
            local ok, res = pcall(_G.SetBindingSpell, fullKey, spellName)
            bound = (ok and res ~= false)
        end
    elseif cursorType == "macro" then
        local mName
        if _G.GetMacroInfo and a1 then
            local okM, nm = pcall(_G.GetMacroInfo, a1)
            if okM then mName = F.PlainString(nm, nil) end
        end
        if mName and _G.SetBindingMacro then
            local ok, res = pcall(_G.SetBindingMacro, fullKey, mName)
            bound = (ok and res ~= false)
        end
    elseif cursorType == "item" then
        local itemName
        if a1 and _G.C_Item and _G.C_Item.GetItemNameByID then
            local ok, nm = pcall(_G.C_Item.GetItemNameByID, a1)
            if ok then itemName = F.PlainString(nm, nil) end
        end
        if not itemName and a1 and _G.C_Item and _G.C_Item.GetItemInfo then
            local ok, nm = pcall(_G.C_Item.GetItemInfo, a1)
            if ok then itemName = F.PlainString(nm, nil) end
        end
        if not itemName and type(a2) == "string" then
            itemName = a2:match("%[(.-)%]") or a2
        end
        if itemName and itemName ~= "" and _G.SetBindingItem then
            local ok, res = pcall(_G.SetBindingItem, fullKey, itemName)
            bound = (ok and res ~= false)
        end
    elseif cursorType == "petaction" then
        if _G.SetBinding and a1 then
            local ok, res = pcall(_G.SetBinding, fullKey, "BONUSACTIONBUTTON" .. tostring(a1))
            bound = (ok and res ~= false)
        end
    end

    if bound then
        if _G.ClearCursor then pcall(_G.ClearCursor) end
        SaveCurrentBindings()
        RefreshAllKeys()
        F.Print("已绑定按键 |cff52d669" .. FormatKeyZh(fullKey) .. "|r。")
    end
end

local function BindSlotToKey(slotCmd, btn)
    if IsCombatLocked() then return end
    local fullKey = currentModPrefix .. btn._baseKey
    if _G.SetBinding then
        local ok, res = pcall(_G.SetBinding, fullKey, slotCmd)
        if ok and res ~= false then
            SaveCurrentBindings()
            RefreshAllKeys()
            F.Print("已将 |cff52d669" .. FormatKeyZh(fullKey) .. "|r 绑定至" .. GetKeyFriendlyLabel(slotCmd) .. "。")
        end
    end
end

local function PaintTabState(tab, active)
    if type(tab.Pick) == "function" then
        pcall(tab.Pick, active == true)
        return
    end
    local ar, ag, ab = F.GetAccent()
    local cc = F.GetCardColors()
    if active then
        if tab._bg then tab._bg:SetColorTexture(ar * 0.28 + 0.06, ag * 0.28 + 0.06, ab * 0.28 + 0.08, 0.96) end
        PaintEdgeBorder(tab, ar, ag, ab, 0.95)
        if tab._label then tab._label:SetTextColor(1, 1, 1, 1) end
    else
        local ctl = cc.control or { 0.12, 0.13, 0.16, 0.92 }
        local edge = cc.cardEdge or { 0.22, 0.24, 0.28, 0.85 }
        if tab._bg then tab._bg:SetColorTexture(ctl[1], ctl[2], ctl[3], ctl[4] or 0.92) end
        PaintEdgeBorder(tab, edge[1], edge[2], edge[3], edge[4] or 0.85)
        if tab._label then tab._label:SetTextColor(0.76, 0.80, 0.86, 1) end
    end
end

local function MakeSelectableTab(parent, anchorPoint, x, y, w, h, text)
    local api = F.API()
    if api and type(api.Tab) == "function" then
        local ok, tb = pcall(api.Tab, parent, text)
        if ok and tb then
            tb:SetSize(w, h)
            tb:SetPoint(anchorPoint, parent, anchorPoint, x, y)
            return tb
        end
    end
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b:SetPoint(anchorPoint, parent, anchorPoint, x, y)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    b._bg = bg
    CreateEdgeBorder(b)
    local lbl = F.CreateText(b, "small", "CENTER")
    lbl:SetPoint("CENTER")
    lbl:SetText(text)
    b._label = lbl
    return b
end

local function CreateKeyButton(parent, baseKey, label, w, h)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b._baseKey = baseKey
    b._shortLabel = label
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local cc = F.GetCardColors()
    local card = cc.card or { 0.10, 0.11, 0.14, 0.92 }
    local bg = b:CreateTexture(nil, "BACKGROUND", nil, -4)
    bg:SetAllPoints()
    bg:SetColorTexture(card[1], card[2], card[3], card[4] or 0.92)
    b._bg = bg
    CreateEdgeBorder(b)

    local icon = b:CreateTexture(nil, "ARTWORK", nil, 1)
    icon:SetPoint("TOPLEFT", b, "TOPLEFT", 2, -2)
    icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 2)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:Hide()
    b._icon = icon

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.10)

    local lbl = F.CreateText(b, "tiny", "LEFT")
    lbl:SetPoint("TOPLEFT", b, "TOPLEFT", 3, -2)
    lbl:SetText(label)
    b._label = lbl

    local sub = F.CreateText(b, "tiny", "RIGHT")
    sub:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 2)
    sub:SetWidth(w - 4)
    if sub.SetWordWrap then sub:SetWordWrap(false) end
    if sub.SetMaxLines then sub:SetMaxLines(1) end
    b._sub = sub

    b:SetScript("OnReceiveDrag", function(self)
        HandleDropOnKey(self)
    end)

    b:SetScript("OnClick", function(self, mouseBtn)
        if IsCombatLocked() then
            F.Print("|cffff5555战斗中已锁定键位编辑，脱战后可继续调整。|r")
            return
        end
        if mouseBtn == "RightButton" then
            local fullKey = currentModPrefix .. self._baseKey
            if _G.SetBinding then
                local ok, res = pcall(_G.SetBinding, fullKey)
                if ok and res ~= false then
                    SaveCurrentBindings()
                    RefreshAllKeys()
                    F.Print("已解绑按键 |cffe05263" .. FormatKeyZh(fullKey) .. "|r。")
                end
            end
            return
        end
        local hasCursor = false
        if _G.GetCursorInfo then
            local okC, ct = pcall(_G.GetCursorInfo)
            hasCursor = okC and type(ct) ~= "nil"
        end
        if hasCursor then
            HandleDropOnKey(self)
        elseif pendingSlotCmd then
            local cmd = pendingSlotCmd
            pendingSlotCmd = nil
            BindSlotToKey(cmd, self)
        end
    end)

    b:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        local fullKey = currentModPrefix .. self._baseKey
        local fullKeyZh = FormatKeyZh(fullKey)
        local cmd = nil
        if _G.GetBindingAction then
            local okA, rawA = pcall(_G.GetBindingAction, fullKey, true)
            if okA then cmd = F.PlainString(rawA, nil) end
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT", 6, 0)
        if cmd and cmd ~= "" then
            local _, kind, target = ResolveBindingInfo(cmd)
            if kind == "action" and GameTooltip.SetAction then
                pcall(GameTooltip.SetAction, GameTooltip, target)
                GameTooltip:AddLine(" ")
            elseif kind == "spell" and GameTooltip.SetSpellByID and _G.C_Spell and _G.C_Spell.GetSpellIDForSpellIdentifier then
                local ok, sid = pcall(_G.C_Spell.GetSpellIDForSpellIdentifier, target)
                if ok and sid then pcall(GameTooltip.SetSpellByID, GameTooltip, sid); GameTooltip:AddLine(" ") end
            else
                GameTooltip:SetText(GetKeyFriendlyLabel(cmd), 1, 1, 1)
            end
            GameTooltip:AddDoubleLine("按键", fullKeyZh, 0.78, 0.70, 0.58, 0.36, 0.84, 0.52)
            GameTooltip:AddDoubleLine("当前绑定", GetKeyFriendlyLabel(cmd), 0.78, 0.70, 0.58, 0.92, 0.94, 0.98)
            GameTooltip:AddLine("拖入法术/宏/物品覆盖 · 右键一键解绑", 0.65, 0.68, 0.75)
        else
            GameTooltip:SetText("按键：" .. fullKeyZh, 1, 1, 1)
            GameTooltip:AddLine("当前未绑定", 0.65, 0.68, 0.75)
            GameTooltip:AddLine("直接从法术书、宏或下方动作条拖放至此完成绑键", 0.36, 0.84, 0.52)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    return b
end

local function RebuildKeyboardGrid()
    if not boardFrame then return end
    for _, b in ipairs(keyButtons) do b:Hide() end
    local poolIdx = 0
    local function Acquire(baseKey, label, w, h)
        poolIdx = poolIdx + 1
        local b = keyButtons[poolIdx]
        if not b then
            b = CreateKeyButton(boardFrame._keyArea, baseKey, label, w, h)
            keyButtons[poolIdx] = b
        else
            b._baseKey = baseKey
            b._shortLabel = label
            b:SetSize(w, h)
            b._label:SetText(label)
            b._sub:SetWidth(w - 4)
        end
        b:Show()
        return b
    end

    local db = mod:GetDB()
    local layout = db.layout or "75"
    local unit = 42
    local gap = 4
    local y = 0

    if layout ~= "60" then
        for i, spec in ipairs(ROW_FUNC) do
            local b = Acquire(spec.key, spec.label, unit, 32)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", boardFrame._keyArea, "TOPLEFT", (i - 1) * (unit + gap), -y)
        end
        y = y + 38
    end

    for _, row in ipairs(KEY_ROWS) do
        local x = 0
        for _, spec in ipairs(row) do
            if spec.offsetX then x = x + spec.offsetX * (unit + gap) end
            local bw = math_floor(spec.w * unit + (spec.w - 1) * gap)
            local b = Acquire(spec.key, spec.label, bw, unit)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", boardFrame._keyArea, "TOPLEFT", x, -y)
            x = x + bw + gap
        end
        y = y + unit + gap
    end

    y = y + 4
    local mx = 0
    for _, spec in ipairs(MOUSE_KEYS) do
        local bw = math_floor(spec.w * unit + (spec.w - 1) * gap)
        local b = Acquire(spec.key, spec.label, bw, 34)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", boardFrame._keyArea, "TOPLEFT", mx, -y)
        mx = mx + bw + gap
    end

    local rightBaseX = 14.8 * (unit + gap) + 10
    if layout == "tkl" or layout == "full" then
        for _, spec in ipairs(NAV_KEYS) do
            local b = Acquire(spec.key, spec.label, unit, unit)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", boardFrame._keyArea, "TOPLEFT", rightBaseX + spec.col * (unit + gap), -(38 + spec.row * (unit + gap)))
        end
    end
    if layout == "full" then
        local npX = rightBaseX + 3 * (unit + gap) + 12
        local npY = 38
        for idx, spec in ipairs(NUMPAD_KEYS) do
            local col = (idx - 1) % 3
            local row = math_floor((idx - 1) / 3)
            local b = Acquire(spec.key, spec.label, unit, unit)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", boardFrame._keyArea, "TOPLEFT", npX + col * (unit + gap), -(npY + row * (unit + gap)))
        end
        boardFrame:SetSize(1034, 476)
    elseif layout == "tkl" then
        boardFrame:SetSize(884, 476)
    elseif layout == "60" then
        boardFrame:SetSize(716, 438)
    else
        boardFrame:SetSize(716, 476)
    end
    F.SkinFrame(boardFrame, { window = true })
end

RefreshAllKeys = function()
    if not (boardFrame and boardFrame:IsShown()) then return end
    local ar, ag, ab = F.GetAccent()
    local cc = F.GetCardColors()
    local edge = cc.cardEdge or { 0.22, 0.24, 0.28, 0.85 }
    local locked = IsCombatLocked()
    if combatBanner then combatBanner:SetShown(locked) end
    if boardFrame._keyArea then
        boardFrame._keyArea:ClearAllPoints()
        boardFrame._keyArea:SetPoint("TOPLEFT", boardFrame, "TOPLEFT", 18, locked and -94 or -76)
        boardFrame._keyArea:SetPoint("BOTTOMRIGHT", boardFrame, "BOTTOMRIGHT", -18, 92)
    end

    for _, t in ipairs(modTabButtons) do PaintTabState(t, t._prefix == currentModPrefix) end
    local curLayout = mod:GetDB().layout or "75"
    for _, t in ipairs(layoutTabButtons) do PaintTabState(t, t._layout == curLayout) end
    local curBar = mod:GetDB().actionBar or 1
    for _, t in ipairs(barTabButtons) do PaintTabState(t, t._barId == curBar) end

    for _, b in ipairs(keyButtons) do
        if b:IsShown() then
            local fullKey = currentModPrefix .. b._baseKey
            local okB, rawCmd = pcall(_G.GetBindingAction or function() return nil end, fullKey, true)
            local cmd = okB and F.PlainString(rawCmd, nil) or nil
            if cmd and cmd ~= "" then
                local tex = ResolveBindingInfo(cmd)
                if tex then
                    b._icon:SetTexture(tex)
                    b._icon:Show()
                    b._sub:SetText("")
                    PaintEdgeBorder(b, ar * 0.9, ag * 0.9, ab * 0.9, 0.95)
                else
                    b._icon:Hide()
                    b._sub:SetText(GetKeyFriendlyLabel(cmd))
                    PaintEdgeBorder(b, 0.36, 0.40, 0.48, 0.88)
                end
            else
                b._icon:Hide()
                b._sub:SetText("")
                PaintEdgeBorder(b, edge[1], edge[2], edge[3], 0.72)
            end
        end
    end

    local spec = BAR_SPECS[curBar] or BAR_SPECS[1]
    for i = 1, 12 do
        local sb = slotButtons[i]
        if sb then
            local slot = spec.startSlot + i - 1
            local cmd = spec.cmdPrefix .. i
            sb._slot = slot
            sb._cmd = cmd
            local okT, rawTex = pcall(_G.GetActionTexture or function() return nil end, slot)
            local tex = (okT and not F.IsSecret(rawTex)) and rawTex or nil
            if tex then
                sb._icon:SetTexture(tex)
                sb._icon:Show()
            else
                sb._icon:Hide()
            end
            local okK, rawKey = pcall(_G.GetBindingKey or function() return nil end, cmd)
            local keyStr = okK and F.PlainString(rawKey, nil) or nil
            sb._keyFS:SetText(keyStr and keyStr:gsub("SHIFT%-", "S"):gsub("CTRL%-", "C"):gsub("ALT%-", "A") or "")
            local isSel = (pendingSlotCmd == cmd)
            PaintEdgeBorder(sb, isSel and ar or edge[1], isSel and ag or edge[2], isSel and ab or edge[3], isSel and 1 or 0.85)
        end
    end
end

local function BuildBoard()
    if boardFrame then return end
    local f = CreateFrame("Frame", "kkowoUI_KeybindBoard", _G.UIParent)
    f:SetSize(716, 476)
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 20)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(140)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    f:HookScript("OnHide", function(self) self:StopMovingOrSizing() end)
    F.RegisterEscapeClose(f)
    F.SkinFrame(f, { window = true })

    local title = F.CreateText(f, "head", "LEFT")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -14)
    title:SetText("kkowoUI 可视化键位图  |cff9aa3b2（拖放技能/宏至按键 · 右键解绑 · ESC 关闭）|r")

    local closeBtn = F.CreateCloseButton(f, function() f:Hide() end, 22)
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)

    for i, mt in ipairs(MOD_TABS) do
        local tb = MakeSelectableTab(f, "TOPLEFT", 18 + (i - 1) * 62, -44, 58, 22, mt.label)
        tb._prefix = mt.prefix
        tb:SetScript("OnClick", function()
            currentModPrefix = mt.prefix
            RefreshAllKeys()
        end)
        modTabButtons[i] = tb
    end

    local numLayouts = #LAYOUT_TABS
    for i, lt in ipairs(LAYOUT_TABS) do
        local rightOffset = -18 - (numLayouts - i) * 60
        local tb = MakeSelectableTab(f, "TOPRIGHT", rightOffset, -44, 56, 22, lt.label)
        tb._layout = lt.id
        tb:SetScript("OnClick", function()
            mod:GetDB().layout = lt.id
            RebuildKeyboardGrid()
            RefreshAllKeys()
        end)
        layoutTabButtons[i] = tb
    end

    combatBanner = CreateFrame("Frame", nil, f)
    combatBanner:SetFrameLevel(f:GetFrameLevel() + 20)
    combatBanner:SetHeight(20)
    combatBanner:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -70)
    combatBanner:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -70)
    local cbBg = combatBanner:CreateTexture(nil, "BACKGROUND")
    cbBg:SetAllPoints()
    cbBg:SetColorTexture(0.75, 0.14, 0.18, 0.90)
    local cbFS = F.CreateText(combatBanner, "small", "CENTER")
    cbFS:SetPoint("CENTER")
    cbFS:SetText("战斗中已锁定键位编辑（防止界面污染），脱战后自动恢复")
    combatBanner:Hide()

    local keyArea = CreateFrame("Frame", nil, f)
    keyArea:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -76)
    keyArea:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -18, 92)
    f._keyArea = keyArea

    local barStrip = CreateFrame("Frame", nil, f)
    barStrip:SetHeight(70)
    barStrip:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 18, 12)
    barStrip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -18, 12)

    local barHint = F.CreateText(barStrip, "tiny", "RIGHT")
    barHint:SetPoint("TOPRIGHT", barStrip, "TOPRIGHT", 0, -4)
    barHint:SetText("点选动作槽后再点键盘按键即可关联")

    for i, spec in ipairs(BAR_SPECS) do
        local bt = MakeSelectableTab(barStrip, "TOPLEFT", (i - 1) * 78, 0, 74, 20, spec.label)
        bt._barId = spec.id
        bt:SetScript("OnClick", function()
            mod:GetDB().actionBar = spec.id
            RefreshAllKeys()
        end)
        barTabButtons[i] = bt
    end

    local cc = F.GetCardColors()
    local card = cc.card or { 0.08, 0.09, 0.12, 0.92 }
    for i = 1, 12 do
        local sb = CreateFrame("Button", nil, barStrip)
        sb:SetSize(38, 38)
        sb:SetPoint("BOTTOMLEFT", barStrip, "BOTTOMLEFT", (i - 1) * 42, 2)
        local bg = sb:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(card[1], card[2], card[3], card[4] or 0.92)
        CreateEdgeBorder(sb)

        local ic = sb:CreateTexture(nil, "ARTWORK")
        ic:SetPoint("TOPLEFT", sb, "TOPLEFT", 2, -2)
        ic:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", -2, 2)
        ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        sb._icon = ic

        local kfs = F.CreateText(sb, "tiny", "RIGHT")
        kfs:SetPoint("TOPRIGHT", sb, "TOPRIGHT", -2, -2)
        sb._keyFS = kfs

        local idxFS = F.CreateText(sb, "tiny", "LEFT")
        idxFS:SetPoint("BOTTOMLEFT", sb, "BOTTOMLEFT", 3, 2)
        idxFS:SetText(tostring(i))

        sb:SetScript("OnClick", function(self)
            if IsCombatLocked() then return end
            local hasCursor = false
            if _G.GetCursorInfo then
                local okC, ct = pcall(_G.GetCursorInfo)
                hasCursor = okC and type(ct) ~= "nil"
            end
            if hasCursor and _G.PlaceAction and self._slot then
                pcall(_G.PlaceAction, self._slot)
                RefreshAllKeys()
                return
            end
            pendingSlotCmd = (pendingSlotCmd == self._cmd) and nil or self._cmd
            if pendingSlotCmd then
                F.Print("已选中" .. GetKeyFriendlyLabel(pendingSlotCmd) .. "：请点击上方键盘任意键完成绑定。")
            end
            RefreshAllKeys()
        end)
        sb:SetScript("OnReceiveDrag", function(self)
            if IsCombatLocked() then return end
            if _G.PlaceAction and self._slot then
                pcall(_G.PlaceAction, self._slot)
                RefreshAllKeys()
            end
        end)
        sb:SetScript("OnEnter", function(self)
            if not (GameTooltip and self._slot) then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP", 0, 4)
            local hasAct = false
            if _G.HasAction then
                local okH, h = pcall(_G.HasAction, self._slot)
                hasAct = okH and not F.IsSecret(h) and h == true
            end
            if hasAct and GameTooltip.SetAction then
                pcall(GameTooltip.SetAction, GameTooltip, self._slot)
                GameTooltip:AddLine(" ")
            else
                GameTooltip:SetText(GetKeyFriendlyLabel(self._cmd), 1, 1, 1)
            end
            GameTooltip:AddLine("左键选中后点上方键盘绑键 · 也可直接拖入技能", 0.36, 0.84, 0.52)
            GameTooltip:Show()
        end)
        sb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        slotButtons[i] = sb
    end

    f:Hide()
    boardFrame = f
end

function mod:ToggleBoard()
    if not self._active then
        F.Print("键位图已关闭，请在 /dui > 插件 > kkowoUI 中启用。")
        return
    end
    BuildBoard()
    if boardFrame:IsShown() then
        boardFrame:Hide()
    else
        pendingSlotCmd = nil
        RebuildKeyboardGrid()
        boardFrame:Show()
        boardFrame:Raise()
        RefreshAllKeys()
    end
end

function mod:OnEnable()
    inCombat = (InCombatLockdown and InCombatLockdown()) == true
    self:RegisterEvent("UPDATE_BINDINGS", RefreshAllKeys)
    self:RegisterEvent("ACTIONBAR_SLOT_CHANGED", RefreshAllKeys)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        inCombat = true
        if boardFrame and boardFrame.StopMovingOrSizing then
            pcall(boardFrame.StopMovingOrSizing, boardFrame)
        end
        RefreshAllKeys()
    end)
    self:RegisterEvent("PLAYER_REGEN_ENABLED", function()
        inCombat = false
        RefreshAllKeys()
    end)
end

function mod:OnDisable()
    inCombat = false
    pendingSlotCmd = nil
    if boardFrame then boardFrame:Hide() end
end

function mod:OnThemeChanged()
    if boardFrame then
        F.SkinFrame(boardFrame, { window = true })
        RefreshAllKeys()
    end
end

if F.Modules and F.Modules.IsBooted and F.Modules.IsBooted() and mod:IsEnabled() then
    mod:Enable()
end
