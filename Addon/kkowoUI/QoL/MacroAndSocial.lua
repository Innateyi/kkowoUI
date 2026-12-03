----------------------------------------------------------------------
--  kkowoUI — QoL/MacroAndSocial.lua
--  合并三项高频日常小工具（零重复 DaylightUI 原生功能）：
--    1) 宏编辑器放大排版 + 低级法术扫描 & 一键升满级 + 常用模板（含猎人假死收宠）
--    2) 玩家右键菜单扩展（复制无限服双段姓氏全名 + 邀请加入公会）
--    3) 可选任务多选奖励自动选卖店最贵项（补 DaylightUI_QoL/Quests.lua 仅处理 n<=1 的空白；
--       按住 Shift / 战斗中 / 含本职业可用装备时自动停手保护）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_max, pcall, select, setmetatable, tonumber, tostring, type =
    ipairs, math.floor, math.max, pcall, select, setmetatable, tonumber, tostring, type
local string_format = string.format
local table_concat = table.concat
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GameTooltip = _G.GameTooltip

local mod = F.RegisterModule("macroAndSocial", {
    title = "宏助手、右键与任务选赏",
    desc = "放大宏界面并一键升级低级法术宏、右键复制无限服全名/邀公会，以及任务多选奖励自动挑最贵卖店项。",
    group = "qol",
    order = 35,
    defaults = {
        enabled = true,
        enlargeMacro = true,
        macroTools = true,
        contextMenu = true,
        autoPickBestReward = false, -- 默认关闭，开启后在多选奖励无本职业可用装时自动挑卖店最贵项
    },
})

----------------------------------------------------------------------
--  1. 宏编辑器放大 + 低级法术宏扫描升级 + 快捷模板栏
----------------------------------------------------------------------
local macroEnlarged = setmetatable({}, { __mode = "k" })
local macroUIHooked = false
local macroHelperHooked = false
local macroHelperBar = nil

local function LayoutMacroFrameNow()
    local mf = _G.MacroFrame
    if not (mod._active and mod:GetDB().enlargeMacro and mf and mf:IsShown()) then return end
    local selBtn = _G.MacroFrameSelectedMacroButton
    local nameFS = _G.MacroFrameSelectedMacroName
    local editBtn = _G.MacroEditButton
    local label = _G.MacroFrameEnterMacroText
    local tb = _G.MacroFrameTextBackground
    local sf = _G.MacroFrameScrollFrame
    local body = _G.MacroFrameText
    local limit = _G.MacroFrameCharLimitText
    if not selBtn then return end

    if nameFS then
        nameFS:ClearAllPoints()
        nameFS:SetPoint("TOPLEFT", selBtn, "TOPRIGHT", 10, 1)
        nameFS:SetWidth(230)
        nameFS:SetHeight(18)
        nameFS:SetJustifyH("LEFT")
        if nameFS.SetWordWrap then nameFS:SetWordWrap(false) end
    end
    if editBtn then
        editBtn:ClearAllPoints()
        editBtn:SetPoint("BOTTOMLEFT", selBtn, "BOTTOMRIGHT", 10, 0)
    end
    if label then
        label:ClearAllPoints()
        label:SetPoint("TOPLEFT", selBtn, "BOTTOMLEFT", 0, -6)
        label:SetHeight(20)
    end
    if tb and label then
        local mfL = F.PlainNumber(mf:GetLeft(), nil)
        local selL = F.PlainNumber(selBtn:GetLeft(), nil)
        local dx = (mfL and selL) and math_floor(mfL + 8 - selL + 0.5) or -6
        tb:ClearAllPoints()
        tb:SetPoint("TOPLEFT", label, "BOTTOMLEFT", dx, -5)
        tb:SetPoint("BOTTOMRIGHT", mf, "BOTTOMRIGHT", -10, 58)
        if sf then
            sf:ClearAllPoints()
            sf:SetPoint("TOPLEFT", tb, "TOPLEFT", 8, -6)
            sf:SetPoint("BOTTOMRIGHT", tb, "BOTTOMRIGHT", -26, 6)
        end
        if body then
            local w = (F.PlainNumber(tb:GetWidth(), 0) or 0) - 38
            if w > 200 then body:SetWidth(w) end
            if body.SetTextInsets then pcall(body.SetTextInsets, body, 2, 2, 5, 3) end
        end
        if limit then
            limit:ClearAllPoints()
            limit:SetPoint("TOP", tb, "BOTTOM", 0, -6)
        end
    end
end

local function EnlargeMacroFrame()
    if not (mod._active and mod:GetDB().enlargeMacro) then return end
    local mf = _G.MacroFrame
    if not mf then return end
    if not macroUIHooked and mf.HookScript then
        macroUIHooked = true
        mf:HookScript("OnShow", function()
            F.RunOutOfCombat("kkowoUI_MacroLayout", LayoutMacroFrameNow)
            C_Timer.After(0, function() F.RunOutOfCombat("kkowoUI_MacroLayout", LayoutMacroFrameNow) end)
        end)
    end
    if macroEnlarged[mf] then return end
    F.RunOutOfCombat("kkowoUI_EnlargeMacro", function()
        if not (mod._active and mod:GetDB().enlargeMacro and mf) or macroEnlarged[mf] then return end
        macroEnlarged[mf] = true
        mf:SetSize(480, 560)
        if _G.MacroFrameText then _G.MacroFrameText:SetWidth(420) end
        if _G.MacroFrameScrollFrame then
            _G.MacroFrameScrollFrame:SetWidth(430)
            _G.MacroFrameScrollFrame:SetHeight(165)
        end
        if mf:IsShown() then LayoutMacroFrameNow() end
    end)
end

local function ExtractRankNumber(subText)
    local clean = F.PlainString(subText, nil)
    if not clean or clean == "" then return nil end
    local num = clean:match("(%d+)")
    return num and tonumber(num) or nil
end

local function BuildHighestSpellRanks()
    local ranks = {}
    local sb = _G.C_SpellBook
    local playerBank = (_G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Player) or 0
    if sb and type(sb.GetNumSpellBookSkillLines) == "function" and type(sb.GetSpellBookSkillLineInfo) == "function" then
        local numLines = F.PlainNumber(sb.GetNumSpellBookSkillLines(), 0) or 0
        for line = 1, numLines do
            local okL, li = pcall(sb.GetSpellBookSkillLineInfo, line)
            if okL and type(li) == "table" and not li.offSpecID then
                local offset = F.PlainNumber(li.itemIndexOffset, 0) or 0
                local count = F.PlainNumber(li.numSpellBookItems, 0) or 0
                for slot = offset + 1, offset + count do
                    local okI, info = pcall(sb.GetSpellBookItemInfo, slot, playerBank)
                    if okI and type(info) == "table" and not info.isPassive then
                        local name = F.PlainString(info.name, nil)
                        local sub = F.PlainString(info.subName, nil)
                        if not sub and info.spellID and _G.C_Spell and _G.C_Spell.GetSpellSubtext then
                            local okS, s = pcall(_G.C_Spell.GetSpellSubtext, info.spellID)
                            if okS then sub = F.PlainString(s, nil) end
                        end
                        local r = ExtractRankNumber(sub)
                        if name and r and (not ranks[name] or r > ranks[name].rank) then
                            ranks[name] = { rank = r, subText = sub }
                        end
                    end
                end
            end
        end
        return ranks
    end
    if type(_G.GetSpellBookItemName) == "function" then
        local bookType = _G.BOOKTYPE_SPELL or "spell"
        for slot = 1, 200 do
            local okN, name, sub = pcall(_G.GetSpellBookItemName, slot, bookType)
            if not okN or not name then break end
            local cname = F.PlainString(name, nil)
            local r = ExtractRankNumber(sub)
            if cname and r and (not ranks[cname] or r > ranks[cname].rank) then
                ranks[cname] = { rank = r, subText = F.PlainString(sub, nil) }
            end
        end
    end
    return ranks
end

local function ScanSingleMacroBody(body, highestRanks)
    if type(body) ~= "string" or body == "" then return nil, nil end
    local findings = nil
    local changed = false
    local newBody = body:gsub("([^\r\n]+)", function(line)
        local head, cmd, args = line:match("^(%s*(/[%a\128-\255]+)%s+)(.+)$")
        if not head or not cmd or not args then return line end
        local lc = cmd:lower()
        if lc ~= "/cast" and lc ~= "/use" and lc ~= "/castsequence"
            and cmd ~= "/施放" and cmd ~= "/使用" and cmd ~= "/连续施放" then
            return line
        end
        local updated = args:gsub("([^%];,/%(%)\r\n]+)(%([%s]*[Rr][Aa][Nn][Kk]%s*(%d+)%s*%))", function(rawSpell, rankTag, rStr)
            local spell = rawSpell:match("^%s*(.-)%s*$")
            local curRank = tonumber(rStr)
            local top = spell and highestRanks[spell]
            if top and curRank and curRank < top.rank then
                findings = findings or {}
                findings[#findings + 1] = { spell = spell, cur = curRank, max = top.rank }
                changed = true
                local lead = rawSpell:match("^(%s*)") or ""
                return lead .. spell .. "(Rank " .. tostring(top.rank) .. ")"
            end
            return rawSpell .. rankTag
        end)
        updated = updated:gsub("([^%];,/%(%)\r\n]+)(%(等级%s*(%d+)%s*%))", function(rawSpell, rankTag, rStr)
            local spell = rawSpell:match("^%s*(.-)%s*$")
            local curRank = tonumber(rStr)
            local top = spell and highestRanks[spell]
            if top and curRank and curRank < top.rank then
                findings = findings or {}
                findings[#findings + 1] = { spell = spell, cur = curRank, max = top.rank }
                changed = true
                local lead = rawSpell:match("^(%s*)") or ""
                return lead .. spell .. "(等级 " .. tostring(top.rank) .. ")"
            end
            return rawSpell .. rankTag
        end)
        return head .. updated
    end)
    if not changed then return nil, nil end
    return findings, newBody
end

local function ScanLowRankMacros(customRanks)
    local highestRanks = customRanks or BuildHighestSpellRanks()
    local results = {}
    if type(_G.GetNumMacros) ~= "function" or type(_G.GetMacroInfo) ~= "function" then return results end
    local okN, numAcc, numChar = pcall(_G.GetNumMacros)
    if not okN then return results end
    numAcc = F.PlainNumber(numAcc, 0) or 0
    numChar = F.PlainNumber(numChar, 0) or 0
    local maxAcc = F.PlainNumber(_G.MAX_ACCOUNT_MACROS, 120) or 120

    local function checkRange(first, last, scope)
        for idx = first, last do
            local okM, mName, _, mBody = pcall(_G.GetMacroInfo, idx)
            if okM then
                local cname = F.PlainString(mName, nil)
                local cbody = F.PlainString(mBody, nil)
                if cname and cbody then
                    local found, newBody = ScanSingleMacroBody(cbody, highestRanks)
                    if found and #found > 0 then
                        results[#results + 1] = {
                            index = idx, scope = scope, name = cname, findings = found, newBody = newBody,
                        }
                    end
                end
            end
        end
    end
    checkRange(1, numAcc, "通用")
    checkRange(maxAcc + 1, maxAcc + numChar, "角色")
    return results
end

local function UpgradeLowRankMacros(customRanks)
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("|cffe0a24b战斗中无法修改宏，请脱战后再试。|r")
        return 0, 0
    end
    local list = ScanLowRankMacros(customRanks)
    if #list == 0 then
        F.Print("|cff5fd3a6宏体检完成：未发现低等级法术宏。|r")
        return 0, 0
    end
    local upgraded, skipped = 0, 0
    for _, item in ipairs(list) do
        if type(item.newBody) == "string" and #item.newBody <= 255 and type(_G.EditMacro) == "function" then
            if pcall(_G.EditMacro, item.index, nil, nil, item.newBody) then
                upgraded = upgraded + 1
            else
                skipped = skipped + 1
            end
        else
            skipped = skipped + 1
        end
    end
    if upgraded > 0 then
        F.Print(string_format("|cff5fd3a6已将 %d 个宏中的低级技能升至当前满级|r%s。",
            upgraded, skipped > 0 and string_format("（跳过 %d 个超长/受限宏）", skipped) or ""))
    end
    return upgraded, skipped
end

mod.ScanLowRankMacros = ScanLowRankMacros
mod.UpgradeLowRankMacros = UpgradeLowRankMacros

local function InsertMacroTemplate(snippet)
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("|cffe0a24b战斗中无法编辑宏。|r")
        return
    end
    local eb = _G.MacroFrameText
    if not (eb and eb.GetText and eb.SetText) then
        F.Print("请先在宏界面选中一个宏再插入模板。")
        return
    end
    local cur = F.PlainString(eb:GetText(), "") or ""
    local nextText = (cur == "" and snippet) or (cur .. "\n" .. snippet)
    if #nextText > 255 then
        F.Print("|cffe0a24b插入后超过 255 字符上限，已取消。|r")
        return
    end
    pcall(eb.SetText, eb, nextText)
    if eb.SetFocus then pcall(eb.SetFocus, eb) end
end

local function RefreshMacroHelperBar()
    if not macroHelperBar then return end
    local mf = _G.MacroFrame
    if mod._active and mod:GetDB().macroTools ~= false and mf and mf:IsShown() then
        local w = F.PlainNumber(mf:GetWidth(), 480) or 480
        macroHelperBar:SetWidth(math_max(360, w))
        macroHelperBar:Show()
    else
        macroHelperBar:Hide()
    end
end

local function EnsureMacroHelperBar()
    local mf = _G.MacroFrame
    if not mf then return end
    if not macroHelperBar then
        macroHelperBar = CreateFrame("Frame", "kkowoUI_MacroHelperBar", mf)
        macroHelperBar:SetSize(480, 58)
        macroHelperBar:SetPoint("TOPLEFT", mf, "BOTTOMLEFT", 0, -4)
        F.SkinFrame(macroHelperBar, { rounded = true })

        local function makeBtn(text, w, x, y, tip, onClick)
            local b = F.CreateButton(macroHelperBar, text, 22)
            b:SetWidth(w)
            b:SetPoint("TOPLEFT", macroHelperBar, "TOPLEFT", x, y)
            b:SetScript("OnClick", onClick)
            if tip then
                b:SetScript("OnEnter", function(self)
                    if GameTooltip then
                        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                        GameTooltip:AddLine(text, 1, 1, 1)
                        GameTooltip:AddLine(tip, 0.72, 0.84, 0.78, true)
                        GameTooltip:Show()
                    end
                end)
                b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
            end
            return b
        end

        makeBtn("扫描低级宏", 88, 8, -6, "扫描全部通用/角色宏中写死了低等级技能的条目。", function()
            local list = ScanLowRankMacros()
            if #list == 0 then
                F.Print("|cff5fd3a6宏体检：所有显式等级法术宏均为当前满级。|r")
                return
            end
            F.Print(string_format("|cffffb84d宏体检发现 %d 个包含低级法术的宏：|r", #list))
            for _, item in ipairs(list) do
                local parts = {}
                for _, f in ipairs(item.findings) do
                    parts[#parts + 1] = string_format("%s(%d->%d)", f.spell, f.cur, f.max)
                end
                _G.print(string_format("  - [%s] %s：%s", item.scope, item.name, table_concat(parts, "、")))
            end
        end)
        makeBtn("一键升满级", 88, 102, -6, "脱战后将低等级法术宏批量升至当前满级。", function()
            UpgradeLowRankMacros()
        end)

        local isHunter = F.GetPlayerClass() == "HUNTER"
        local tpls = {
            { "指向友方", 84, "#showtooltip\n/cast [@mouseover,help,nodead][help,nodead][@player] ", "鼠标指向治疗/驱散模板" },
            { "焦点打断", 84, "#showtooltip\n/cast [@focus,harm,nodead][harm,nodead] ", "优先打断焦点，无焦点打断目标" },
            { "停手瞬发", 84, "#showtooltip\n/stopcasting\n/cast ", "打断当前读条并立刻施法" },
            isHunter
                and { "假死收宠", 84, "#showtooltip 假死\n/stopcasting\n/petpassive\n/cast 假死", "猎人停手收宠并假死脱战" }
                or  { "下马取消", 84, "/dismount [mounted]\n/cancelaura 保护祝福", "快速下马并取消保护祝福" },
        }
        local tx = 8
        for _, t in ipairs(tpls) do
            makeBtn(t[1], t[2], tx, -31, t[4], function() InsertMacroTemplate(t[3]) end)
            tx = tx + t[2] + 6
        end
        macroHelperBar:Hide()
    end

    if not macroHelperHooked and mf.HookScript then
        macroHelperHooked = true
        mf:HookScript("OnShow", RefreshMacroHelperBar)
        mf:HookScript("OnHide", function() if macroHelperBar then macroHelperBar:Hide() end end)
    end
    RefreshMacroHelperBar()
end

----------------------------------------------------------------------
--  2. 右键菜单：复制无限服双段姓氏全名 + 邀请加入公会
----------------------------------------------------------------------
local copyBoxFrame = nil
local menuHooked = false

local function ShowCopyDialog(text)
    if not copyBoxFrame then
        copyBoxFrame = CreateFrame("Frame", "kkowoUI_CopyBox", _G.UIParent)
        copyBoxFrame:SetSize(296, 78)
        copyBoxFrame:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 120)
        copyBoxFrame:SetFrameStrata("FULLSCREEN_DIALOG")
        copyBoxFrame:SetFrameLevel(260)
        copyBoxFrame:SetToplevel(true)
        copyBoxFrame:SetClampedToScreen(true)
        copyBoxFrame:EnableMouse(true)
        copyBoxFrame:SetMovable(true)
        copyBoxFrame:RegisterForDrag("LeftButton")
        copyBoxFrame:SetScript("OnDragStart", copyBoxFrame.StartMoving)
        copyBoxFrame:SetScript("OnDragStop", copyBoxFrame.StopMovingOrSizing)
        F.SkinFrame(copyBoxFrame, { rounded = true })
        F.RegisterEscapeClose(copyBoxFrame)

        local title = F.CreateText(copyBoxFrame, "small", "LEFT")
        title:SetPoint("TOPLEFT", 12, -10)
        title:SetText("按 Ctrl+C 复制（ESC 关闭）")

        local closeBtn = F.CreateCloseButton(copyBoxFrame, function() copyBoxFrame:Hide() end, 20)
        closeBtn:SetPoint("TOPRIGHT", -8, -7)

        local api = F.API()
        local eb = nil
        if api and type(api.Input) == "function" then
            local okI, made = pcall(api.Input, copyBoxFrame, { height = 26 })
            if okI and (type(made) == "table" or type(made) == "userdata") and type(made.SetText) == "function" then
                eb = made
            end
        end
        if eb then
            eb:SetWidth(272)
        else
            eb = CreateFrame("EditBox", nil, copyBoxFrame)
            eb:SetSize(272, 26)
            F.ApplyInputFont(eb, 13, "")
            if eb.SetTextInsets then pcall(eb.SetTextInsets, eb, 6, 6, 0, 0) end
        end
        eb:SetPoint("BOTTOM", 0, 12)
        eb:SetAutoFocus(true)
        eb:SetScript("OnEscapePressed", function() eb:ClearFocus(); copyBoxFrame:Hide() end)
        eb:SetScript("OnEnterPressed", function() eb:ClearFocus(); copyBoxFrame:Hide() end)
        copyBoxFrame:SetScript("OnHide", function(self)
            self:StopMovingOrSizing()
            if eb.ClearFocus then eb:ClearFocus() end
        end)
        copyBoxFrame.editBox = eb
        copyBoxFrame:Hide()
    end
    copyBoxFrame:Show()
    copyBoxFrame:Raise()
    copyBoxFrame.editBox:SetText(text or "")
    copyBoxFrame.editBox:HighlightText()
    copyBoxFrame.editBox:SetFocus()
end

local function ResolveForeverFullName(contextData, unit, fallbackName)
    if _G.UnitPopupSharedUtil and type(_G.UnitPopupSharedUtil.GetFullPlayerName) == "function" then
        local okU, ufull = pcall(_G.UnitPopupSharedUtil.GetFullPlayerName, contextData)
        local s = okU and F.PlainString(ufull, nil) or nil
        if s and s ~= "" then return s end
    end
    if unit and type(_G.UnitName) == "function" then
        local okN, n1, n2 = pcall(_G.UnitName, unit)
        n1 = okN and F.PlainString(n1, nil) or nil
        n2 = okN and F.PlainString(n2, nil) or nil
        if n1 and n1 ~= "" then
            return (n2 and n2 ~= "") and (n1 .. " " .. n2) or n1
        end
    end
    return fallbackName
end

local function HookContextMenus()
    if menuHooked or not (_G.Menu and _G.Menu.ModifyMenu) then return end
    menuHooked = true
    local tags = {
        "MENU_UNIT_PLAYER",
        "MENU_UNIT_FRIEND",
        "MENU_UNIT_PARTY",
        "MENU_UNIT_RAID_PLAYER",
        "MENU_UNIT_COMMUNITIES_GUILD_MEMBER",
        "MENU_UNIT_TARGET",
    }
    for _, tag in ipairs(tags) do
        pcall(_G.Menu.ModifyMenu, tag, function(_, rootDescription, contextData)
            if not (mod._active and mod:GetDB().contextMenu ~= false) then return end
            if type(contextData) ~= "table" then return end
            local name = F.PlainString(contextData.name, nil)
            if not name or name == "" then return end
            local unit = F.PlainString(contextData.unit, nil)
            local full = ResolveForeverFullName(contextData, unit, name)

            rootDescription:CreateDivider()
            rootDescription:CreateButton("复制名字：" .. full, function()
                ShowCopyDialog(full)
            end)

            local inviteFn = (_G.C_GuildInfo and _G.C_GuildInfo.Invite) or _G.GuildInvite
            local showInvite = inviteFn and _G.CanGuildInvite and _G.CanGuildInvite()
                and tag ~= "MENU_UNIT_PLAYER" and tag ~= "MENU_UNIT_COMMUNITIES_GUILD_MEMBER"
            if showInvite and unit and _G.UnitExists then
                local okE, exists = pcall(_G.UnitExists, unit)
                if okE and not F.IsSecret(exists) and exists then
                    local okP, isPlayer = pcall(_G.UnitIsPlayer, unit)
                    local okS, isSelf = pcall(_G.UnitIsUnit, unit, "player")
                    local okF, isFriend = pcall(_G.UnitIsFriend, "player", unit)
                    if not okP or F.IsSecret(isPlayer) or not isPlayer then showInvite = false end
                    if okS and not F.IsSecret(isSelf) and isSelf then showInvite = false end
                    if not okF or F.IsSecret(isFriend) or not isFriend then showInvite = false end
                end
            end
            if showInvite then
                rootDescription:CreateButton("邀请加入公会", function() pcall(inviteFn, full) end)
            end
        end)
    end
end

----------------------------------------------------------------------
--  3. 任务多选奖励自动选卖店最贵项（补 DaylightUI_QoL/Quests.lua 空白）
----------------------------------------------------------------------
local function GetItemInfoCompat(link)
    if _G.C_Item and _G.C_Item.GetItemInfo then return _G.C_Item.GetItemInfo(link) end
    if _G.GetItemInfo then return _G.GetItemInfo(link) end
end

local function HasUsableEquipReward(n)
    local isUsable = _G.IsUsableItem or (_G.C_Item and _G.C_Item.IsUsableItem)
    local playerLvl = (_G.UnitLevel and F.PlainNumber(_G.UnitLevel("player"), 1)) or 1
    for i = 1, n do
        local okL, rawLink = pcall(_G.GetQuestItemLink or function() return nil end, "choice", i)
        local link = okL and F.PlainString(rawLink, nil) or nil
        if not link then return true end
        local okI, itemName, _, _, _, minLevel, _, _, _, equipLoc = pcall(GetItemInfoCompat, link)
        itemName = okI and F.PlainString(itemName, nil) or nil
        minLevel = okI and F.PlainNumber(minLevel, nil) or nil
        equipLoc = okI and F.PlainString(equipLoc, nil) or nil
        if not itemName then return true end
        if equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG" then
            if minLevel and minLevel > playerLvl then return true end
            if not isUsable then return true end
            local okU, usable = pcall(isUsable, link)
            if not okU or F.IsSecret(usable) or usable then return true end
        end
    end
    return false
end

local function IsRXPRewardRecommendOn()
    local ls = _G.LibStub
    if type(ls) == "function" or (type(ls) == "table" and type(ls.GetLibrary) == "function") then
        local okA, aceAddon = pcall(ls, "AceAddon-3.0", true)
        if okA and type(aceAddon) == "table" and type(aceAddon.GetAddon) == "function" then
            local okR, rxp = pcall(aceAddon.GetAddon, aceAddon, "RXPGuides", true)
            local prof = okR and type(rxp) == "table" and type(rxp.settings) == "table" and rxp.settings.profile
            if type(prof) == "table" then
                if prof.enableQuestChoiceRecommendation == true
                    or prof.enableQuestChoiceGoldRecommendation == true
                    or prof.enableQuestRewardAutomation == true
                    or prof.enableQuestChoiceAutomation == true then
                    return true
                end
                if prof.enableQuestChoiceRecommendation == false
                    and prof.enableQuestChoiceGoldRecommendation ~= true
                    and prof.enableQuestRewardAutomation ~= true
                    and prof.enableQuestChoiceAutomation ~= true then
                    return false
                end
            end
        end
    end
    local sv = _G.RXPSettings
    if type(sv) == "table" and type(sv.profiles) == "table" then
        local pkey = type(sv.profileKeys) == "table" and sv.profileKeys[F.GetCharKey()] or "Default"
        local prof = sv.profiles[pkey] or sv.profiles.Default
        if type(prof) == "table" then
            if prof.enableQuestChoiceRecommendation == true
                or prof.enableQuestChoiceGoldRecommendation == true
                or prof.enableQuestRewardAutomation == true
                or prof.enableQuestChoiceAutomation == true then
                return true
            end
            if prof.enableQuestChoiceRecommendation == false
                and prof.enableQuestChoiceGoldRecommendation ~= true
                and prof.enableQuestRewardAutomation ~= true
                and prof.enableQuestChoiceAutomation ~= true then
                return false
            end
        end
    end
    -- RXPGuides 默认启用任务奖励推荐
    return true
end

local function PickBestVendorReward()
    if not (mod._active and mod:GetDB().autoPickBestReward == true) then return nil end
    if F.IsPluginActive and F.IsPluginActive("RXPGuides", IsRXPRewardRecommendOn) then return nil end
    if (_G.IsShiftKeyDown and _G.IsShiftKeyDown()) or (_G.InCombatLockdown and _G.InCombatLockdown()) then
        return nil
    end
    local n = _G.GetNumQuestChoices and F.PlainNumber(_G.GetNumQuestChoices(), 0) or 0
    if n <= 1 or type(_G.GetQuestReward) ~= "function" then return nil end
    if HasUsableEquipReward(n) then return nil end

    local best, bestPrice = nil, -1
    for i = 1, n do
        local okL, rawLink = pcall(_G.GetQuestItemLink or function() return nil end, "choice", i)
        local link = okL and F.PlainString(rawLink, nil) or nil
        if not link then return nil end
        local okI, price = pcall(function() return select(11, GetItemInfoCompat(link)) end)
        price = okI and F.PlainNumber(price, nil) or nil
        if not price then return nil end
        if price > bestPrice then best, bestPrice = i, price end
    end
    if best then
        pcall(_G.GetQuestReward, best)
    end
    return best
end

mod.ShowCopyDialog = ShowCopyDialog
mod.PickBestVendorReward = PickBestVendorReward

function mod:OnEnable()
    HookContextMenus()
    EnlargeMacroFrame()
    EnsureMacroHelperBar()

    self:RegisterEvent("ADDON_LOADED", function(_, _, name)
        if name == "Blizzard_MacroUI" then
            EnlargeMacroFrame()
            EnsureMacroHelperBar()
        end
    end)
    self:RegisterEvent("QUEST_COMPLETE", function()
        C_Timer.After(0.05, PickBestVendorReward)
    end)
end

function mod:OnDisable()
    if macroHelperBar then macroHelperBar:Hide() end
    if copyBoxFrame then copyBoxFrame:Hide() end
end
