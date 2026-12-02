----------------------------------------------------------------------
--  kkowoUI — Modules/SocialTools.lua
--  安全右键菜单增强（复制名字/快捷密语/公会邀请）+ 邮件小号/常用联系人抽屉
--  • 仅使用暴雪官方 Menu.ModifyMenu（不篡改 UnitPopupMenus）
--  • 绝不自动代发密语
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end
local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local table_sort = table.sort
local CreateFrame = CreateFrame

local mod = F.RegisterModule("socialTools", {
    title = "社交与邮件工具",
    desc = "右键玩家增加复制名字与公会邀请，收件箱一键安全收取，寄信页列出小号联系人。",
    group = "social",
    order = 20,
    defaults = {
        enabled = true,
        contextMenu = true,
        mailContacts = true,
        mailInboxTools = true,
        alts = {},
        favorites = {},
        v2CleanedLegacyFavs = false,
    },
})


local function GetPlayerMailName()
    local fn = _G.UnitNameUnmodified or _G.UnitName
    local ok, first, second = pcall(fn, "player")
    if not ok then return nil end
    first = F.PlainString(first, nil)
    second = F.PlainString(second, nil)
    if not first or first == "" then return nil end
    -- 无限服（16001）角色带姓氏：UnitName 第 2 返回值为姓氏，寄信必须填「名 姓」
    local EUI = _G.EllesmereUI
    if second and second ~= "" and EUI and EUI.IS_FOREVER then
        if type(EUI.WithSurname) == "function" then
            local joined = F.PlainString(EUI.WithSurname(first, second, true), nil)
            if joined and joined ~= "" then return joined end
        end
        local suffix = " " .. second
        if first:sub(-#suffix) == suffix then
            return first
        end
        return first .. suffix
    end
    return first
end

local function GetMailRealmKey(fallback)
    local EUI = _G.EllesmereUI
    if EUI and EUI.IS_FOREVER and type(EUI.RealmGroupName) == "function" then
        local ok, grp = pcall(EUI.RealmGroupName)
        grp = ok and F.PlainString(grp, nil) or nil
        if grp and grp ~= "" then return grp end
    end
    local rlm = _G.GetRealmName and F.PlainString(_G.GetRealmName(), nil) or nil
    if rlm and rlm ~= "" then return rlm end
    return fallback or ""
end

local function GetPlayerFactionKey()
    if _G.UnitFactionGroup then
        local ok, fac = pcall(_G.UnitFactionGroup, "player")
        fac = ok and F.PlainString(fac, nil) or nil
        if fac and fac ~= "" then return fac end
    end
    return "Neutral"
end

local copyBoxFrame = nil
local mailDrawer = nil
local mailRows = {}
local menuHooked = false

-- ---------------------------------------------------------------------------
-- 收件箱一键安全收取（F2：全部 / 只收金币 / 只收拍卖；自动跳过 COD 与包满停手）
-- ---------------------------------------------------------------------------
local inboxBar = nil
local inboxBarHooked = false
local inboxBusy = false
local inboxMode = nil
local inboxGen = 0
local inboxTaken = 0
local inboxLastKey = nil
local inboxSameCount = 0
local inboxStatusFS = nil
local inboxBtns = {}

local function GetFreeGeneralBagSlots()
    local C = _G.C_Container
    if not (C and type(C.GetContainerNumFreeSlots) == "function") then
        return 1
    end
    local total = 0
    for bag = 0, 4 do
        local ok, free, bagType = pcall(C.GetContainerNumFreeSlots, bag)
        if ok then
            local f = F.PlainNumber(free, 0) or 0
            local bt = F.PlainNumber(bagType, 0) or 0
            if bt == 0 and f > 0 then
                total = total + f
            end
        end
    end
    return total
end

local function IsAuctionHouseMail(index, sender)
    if type(_G.GetInboxInvoiceInfo) == "function" then
        local ok, invoiceType = pcall(_G.GetInboxInvoiceInfo, index)
        if ok then
            local inv = F.PlainString(invoiceType, nil)
            if inv and inv ~= "" then
                return true
            end
        end
    end
    local cleanSender = F.PlainString(sender, nil)
    if cleanSender and cleanSender ~= "" then
        if cleanSender:find("拍卖行", 1, true) or cleanSender:find("Auction House", 1, true) then
            return true
        end
    end
    return false
end

local function UpdateInboxBarStatus(text)
    if inboxStatusFS then
        inboxStatusFS:SetText(text or "自动跳过付费邮件")
    end
    for _, b in ipairs(inboxBtns) do
        if b and b._label then
            if inboxBusy and b._mode == inboxMode then
                b._label:SetText("停止")
            else
                b._label:SetText(b._origText)
            end
        end
    end
end

local function StopInboxTake(reason)
    local wasBusy = inboxBusy
    inboxBusy = false
    inboxMode = nil
    inboxGen = inboxGen + 1
    inboxLastKey = nil
    inboxSameCount = 0
    UpdateInboxBarStatus(reason or "自动跳过付费邮件")
    if wasBusy and reason and reason ~= "" then
        F.Print(reason)
    end
end

local function FindNextTakeableMail(mode)
    if type(_G.GetInboxNumItems) ~= "function" or type(_G.GetInboxHeaderInfo) ~= "function" then
        return nil, nil, 0, false
    end
    local okN, rawNum = pcall(_G.GetInboxNumItems)
    local num = okN and (F.PlainNumber(rawNum, 0) or 0) or 0
    if num <= 0 then
        return nil, nil, 0, false
    end
    local skippedCOD = 0
    local blockedByBag = false
    local freeSlots = nil

    for i = 1, num do
        local okH, _, _, sender, _, money, cod, _, hasItem = pcall(_G.GetInboxHeaderInfo, i)
        if okH then
            local codAmt = F.PlainNumber(cod, 0) or 0
            local moneyAmt = F.PlainNumber(money, 0) or 0
            local itemCnt = F.PlainNumber(hasItem, 0) or 0
            if codAmt > 0 then
                skippedCOD = skippedCOD + 1
            elseif mode ~= "ah" or IsAuctionHouseMail(i, sender) then
                if moneyAmt > 0 then
                    return i, "money", skippedCOD, blockedByBag, moneyAmt
                elseif mode ~= "gold" and itemCnt > 0 then
                    if freeSlots == nil then
                        freeSlots = GetFreeGeneralBagSlots()
                    end
                    if freeSlots > 0 then
                        return i, "item", skippedCOD, blockedByBag, itemCnt
                    else
                        blockedByBag = true
                    end
                end
            end
        end
    end
    return nil, nil, skippedCOD, blockedByBag, 0
end

local function TakeMailItemSafely(index)
    if type(_G.AutoLootMailItem) == "function" then
        local ok = pcall(_G.AutoLootMailItem, index)
        if ok then return true end
    end
    if type(_G.TakeInboxItem) == "function" then
        local maxAtt = _G.ATTACHMENTS_MAX_RECEIVE or 12
        for att = 1, maxAtt do
            local has = true
            if type(_G.GetInboxItem) == "function" then
                local okI, itemName = pcall(_G.GetInboxItem, index, att)
                has = okI and F.PlainString(itemName, nil) ~= nil
            end
            if has then
                pcall(_G.TakeInboxItem, index, att)
                return true
            end
        end
    end
    return false
end

local StepInboxTake
StepInboxTake = function(gen)
    if not inboxBusy or gen ~= inboxGen then return end
    if not mod._active then
        StopInboxTake(nil)
        return
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        StopInboxTake("进入战斗，已暂停收件箱一键收取。")
        return
    end
    if _G.MailFrame and not F.SafeIsShown(_G.MailFrame) then
        StopInboxTake(nil)
        return
    end

    local idx, action, skippedCOD, blockedByBag, remAmt = FindNextTakeableMail(inboxMode)
    if not idx then
        local summary
        if inboxTaken > 0 then
            summary = "邮件收取完成（处理 " .. tostring(inboxTaken) .. " 次）"
        else
            summary = "没有可安全收取的邮件"
        end
        if skippedCOD > 0 then
            summary = summary .. "，已安全跳过 " .. tostring(skippedCOD) .. " 封付费邮件"
        end
        if blockedByBag then
            summary = summary .. "，背包已满已跳过附件"
        end
        StopInboxTake(summary .. "。")
        return
    end

    local key = tostring(idx) .. ":" .. tostring(action) .. ":" .. tostring(remAmt or 0)
    if key == inboxLastKey then
        inboxSameCount = inboxSameCount + 1
        if inboxSameCount > 3 then
            StopInboxTake("邮件收取受阻（可能唯一物品已拥有或网络延迟），已安全停止。")
            return
        end
    else
        inboxLastKey = key
        inboxSameCount = 1
    end

    if action == "money" then
        if type(_G.TakeInboxMoney) == "function" then
            pcall(_G.TakeInboxMoney, idx)
            inboxTaken = inboxTaken + 1
        end
    elseif action == "item" then
        if TakeMailItemSafely(idx) then
            inboxTaken = inboxTaken + 1
        end
    end

    UpdateInboxBarStatus("收取中…已处理 " .. tostring(inboxTaken))
    if _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(0.28, function()
            StepInboxTake(gen)
        end)
    end
end

local function StartInboxTake(mode)
    if not (mod._active and mod:GetDB().mailInboxTools ~= false) then return false end
    if inboxBusy then
        StopInboxTake("已手动停止收取邮件。")
        return false
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("战斗中无法自动收取邮件。")
        return false
    end
    inboxBusy = true
    inboxMode = mode or "all"
    inboxGen = inboxGen + 1
    inboxTaken = 0
    inboxLastKey = nil
    inboxSameCount = 0
    UpdateInboxBarStatus("开始收取…")
    StepInboxTake(inboxGen)
    return true
end

mod.StartInboxTake = StartInboxTake
mod.StopInboxTake = StopInboxTake
mod.FindNextTakeableMail = FindNextTakeableMail
mod.IsInboxBusy = function() return inboxBusy end

local function RefreshInboxBar()
    if not inboxBar then return end
    local db = mod:GetDB()
    local show = mod._active and db.mailInboxTools ~= false
        and F.SafeIsShown(_G.MailFrame)
        and not F.SafeIsShown(_G.SendMailFrame)
    if show then
        inboxBar:Show()
    else
        inboxBar:Hide()
    end
end

local function EnsureInboxBar()
    if not _G.MailFrame then return end
    if not inboxBar then
        inboxBar = CreateFrame("Frame", "kkowoUI_MailInboxBar", _G.MailFrame)
        inboxBar:SetSize(336, 34)
        inboxBar:SetClampedToScreen(true)
        inboxBar:SetPoint("TOPLEFT", _G.MailFrame, "BOTTOMLEFT", 0, -4)
        F.Theme.StyleRoundedPanel(inboxBar, { alpha = 0.92, borderAlpha = 0.86, radius = 7 })

        local defs = {
            { mode = "all",  text = "全部收取", tip = "一键收取所有金币与附件，自动跳过付费邮件并在包满时停手。" },
            { mode = "gold", text = "只收金币", tip = "仅收取邮件中的金币，不取物品附件，自动跳过付费邮件。" },
            { mode = "ah",   text = "只收拍卖", tip = "仅收取拍卖行退回、售出与购得邮件，自动跳过付费邮件。" },
        }
        local x = 8
        for i, d in ipairs(defs) do
            local b = CreateFrame("Button", nil, inboxBar)
            b:SetSize(72, 22)
            b:SetPoint("LEFT", inboxBar, "LEFT", x, 0)
            F.Theme.StyleButton(b, 11)
            local lbl = b:CreateFontString(nil, "OVERLAY")
            F.Theme.ApplyFont(lbl, 11, "", 0.95, 0.96, 0.98, 1)
            lbl:SetPoint("CENTER", 0, 0)
            lbl:SetText(d.text)
            b._label = lbl
            b._origText = d.text
            b._mode = d.mode
            b:SetScript("OnClick", function(self)
                StartInboxTake(self._mode)
            end)
            b:SetScript("OnEnter", function(self)
                if _G.GameTooltip then
                    _G.GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                    _G.GameTooltip:AddLine(d.text, 1, 1, 1)
                    _G.GameTooltip:AddLine(d.tip, 0.72, 0.84, 0.78, true)
                    _G.GameTooltip:AddLine("收取中再次点击任意按钮可立即停止。", 0.65, 0.70, 0.78)
                    _G.GameTooltip:Show()
                end
            end)
            b:SetScript("OnLeave", function()
                if _G.GameTooltip then _G.GameTooltip:Hide() end
            end)
            inboxBtns[i] = b
            x = x + 76
        end

        inboxStatusFS = inboxBar:CreateFontString(nil, "OVERLAY")
        F.Theme.ApplyFont(inboxStatusFS, 10, "", 0.66, 0.74, 0.80, 1)
        inboxStatusFS:SetPoint("LEFT", inboxBar, "LEFT", x + 2, 0)
        inboxStatusFS:SetPoint("RIGHT", inboxBar, "RIGHT", -8, 0)
        inboxStatusFS:SetJustifyH("RIGHT")
        inboxStatusFS:SetWordWrap(false)
        inboxStatusFS:SetText("自动跳过付费邮件")
        inboxBar:Hide()
    end

    if not inboxBarHooked then
        inboxBarHooked = true
        if _G.InboxFrame and _G.InboxFrame.HookScript then
            _G.InboxFrame:HookScript("OnShow", RefreshInboxBar)
            _G.InboxFrame:HookScript("OnHide", RefreshInboxBar)
        end
        if _G.SendMailFrame and _G.SendMailFrame.HookScript then
            _G.SendMailFrame:HookScript("OnShow", RefreshInboxBar)
            _G.SendMailFrame:HookScript("OnHide", RefreshInboxBar)
        end
        if _G.MailFrame.HookScript then
            _G.MailFrame:HookScript("OnHide", function()
                StopInboxTake(nil)
                if inboxBar then inboxBar:Hide() end
            end)
        end
    end
end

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
        copyBoxFrame:Hide()
        F.Theme.StyleRoundedPanel(copyBoxFrame, { alpha = 0.94, borderAlpha = 0.90, radius = 8, accentBorder = true })

        local title = copyBoxFrame:CreateFontString(nil, "OVERLAY")
        F.Theme.ApplyFont(title, 12, "", 0.95, 0.95, 0.96, 1)
        title:SetPoint("TOPLEFT", 12, -10)
        title:SetText("按 Ctrl+C 复制（ESC 关闭）")

        local closeBtn = CreateFrame("Button", nil, copyBoxFrame)
        closeBtn:SetSize(20, 20)
        closeBtn:SetPoint("TOPRIGHT", -8, -7)
        F.Theme.StyleGlassSurface(closeBtn, {
            accent = { 0.93, 0.36, 0.43 },
            bgAlpha = 0.78,
            borderAlpha = 0.62,
            restAura = 0.04,
            hoverAura = 0.34,
            borderTintMix = 0.10,
        })
        local cxIcon = closeBtn:CreateTexture(nil, "OVERLAY", nil, 4)
        cxIcon:SetSize(10, 10)
        cxIcon:SetPoint("CENTER", closeBtn, "CENTER", 0, 0)
        cxIcon:SetTexture(F.Theme.ICONS .. "Close.tga")
        cxIcon:SetTexCoord(0, 1, 0, 1)
        cxIcon:SetVertexColor(0.80, 0.84, 0.90, 0.92)
        closeBtn:SetScript("OnEnter", function(self)
            F.Theme.SetGlassState(self, true, false)
            cxIcon:SetVertexColor(1.0, 0.88, 0.90, 1.0)
        end)
        closeBtn:SetScript("OnLeave", function(self)
            F.Theme.SetGlassState(self, false, false)
            cxIcon:SetVertexColor(0.80, 0.84, 0.90, 0.92)
        end)
        closeBtn:SetScript("OnClick", function() copyBoxFrame:Hide() end)

        local eb = CreateFrame("EditBox", nil, copyBoxFrame)
        eb:SetSize(272, 26)
        eb:SetPoint("BOTTOM", 0, 12)
        eb:SetAutoFocus(true)
        F.Theme.StyleRoundedPanel(eb, { alpha = 0.96, borderAlpha = 0.65, radius = 5, fade = false })
        F.Theme.ApplyFont(eb, 13, "", 1, 1, 1, 1)
        eb:SetTextInsets(6, 6, 0, 0)
        eb:SetScript("OnEscapePressed", function()
            eb:ClearFocus()
            copyBoxFrame:Hide()
        end)
        eb:SetScript("OnEnterPressed", function()
            eb:ClearFocus()
            copyBoxFrame:Hide()
        end)
        copyBoxFrame:SetScript("OnHide", function(self)
            self:StopMovingOrSizing()
            if eb.ClearFocus then eb:ClearFocus() end
        end)
        copyBoxFrame.editBox = eb

        F.Theme.RegisterEscapeClose(copyBoxFrame, function()
            if eb.ClearFocus then eb:ClearFocus() end
            copyBoxFrame:Hide()
        end)
    end
    copyBoxFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    copyBoxFrame:SetFrameLevel(260)
    copyBoxFrame:Show()
    copyBoxFrame:Raise()
    copyBoxFrame.editBox:SetText(text or "")
    copyBoxFrame.editBox:HighlightText()
    copyBoxFrame.editBox:SetFocus()
end

local function HookContextMenus()
    if menuHooked or not (_G.Menu and _G.Menu.ModifyMenu) then
        return
    end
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
            if not (mod._active and mod:GetDB().contextMenu) then
                return
            end
            if type(contextData) ~= "table" then
                return
            end
            local name = F.PlainString(contextData.name, nil)
            if not name or name == "" then
                return
            end
            local unit = F.PlainString(contextData.unit, nil)
            local EUI = _G.EllesmereUI
            local full
            if EUI and EUI.IS_FOREVER then
                if _G.UnitPopupSharedUtil and type(_G.UnitPopupSharedUtil.GetFullPlayerName) == "function" then
                    local okU, ufull = pcall(_G.UnitPopupSharedUtil.GetFullPlayerName, contextData)
                    full = okU and F.PlainString(ufull, nil) or nil
                end
                if (not full or full == "") and unit and _G.UnitName then
                    local okN, n1, n2 = pcall(_G.UnitName, unit)
                    n1 = okN and F.PlainString(n1, nil) or nil
                    n2 = okN and F.PlainString(n2, nil) or nil
                    if n1 and n1 ~= "" then
                        if n2 and n2 ~= "" then
                            full = (type(EUI.WithSurname) == "function" and F.PlainString(EUI.WithSurname(n1, n2, true), nil))
                                or (n1 .. " " .. n2)
                        else
                            full = n1
                        end
                    end
                end
                if not full or full == "" then full = name end
            else
                local realm = F.PlainString(contextData.server, nil)
                full = (realm and realm ~= "") and (name .. "-" .. realm) or name
            end
            rootDescription:CreateDivider()
            rootDescription:CreateButton("复制名字：" .. full, function()
                ShowCopyDialog(full)
            end)
            -- 公会邀请：12.x 起 GuildInvite 迁到 C_GuildInfo.Invite；自己、敌对玩家、已是公会成员、NPC/怪物目标不显示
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
                rootDescription:CreateButton("邀请加入公会", function()
                    pcall(inviteFn, full)
                end)
            end
        end)
    end
end

local function RecordCurrentAlt()
    local db = mod:GetDB()
    local name = GetPlayerMailName()
    local realm = GetMailRealmKey("")
    if not realm or realm == "" then
        return
    end
    -- 清理早期在登录瞬间 GetRealmName 为空时写入的脏键
    if db.alts[""] then
        db.alts[""] = nil
    end
    local faction = GetPlayerFactionKey()
    local class = F.GetPlayerClass()
    if name and name ~= "" then
        db.alts[realm] = db.alts[realm] or {}
        db.alts[realm][faction] = db.alts[realm][faction] or {}
        db.alts[realm][faction][name] = class
        -- 无限服如果之前只记录了无姓氏的半个名字，顺手清掉以免重复
        local firstOnly = F.PlainString(_G.UnitName("player"), nil)
        if firstOnly and firstOnly ~= name and db.alts[realm][faction][firstOnly] then
            db.alts[realm][faction][firstOnly] = nil
        end
    end
end

local function RefreshMailDrawer()
    if not mailDrawer then
        return
    end
    local db = mod:GetDB()
    if not (mod._active and db.mailContacts and F.SafeIsShown(_G.SendMailFrame)) then
        mailDrawer:Hide()
        return
    end

    local realm = GetMailRealmKey("Default")
    local faction = GetPlayerFactionKey()
    local selfName = GetPlayerMailName()

    local list = {}
    local seen = {}
    local alts = db.alts[realm] and db.alts[realm][faction]
    if type(alts) == "table" then
        for n, cls in pairs(alts) do
            if type(n) == "string" and n ~= selfName then
                list[#list + 1] = { name = n, class = cls, tag = "小号", kind = "alt" }
                seen[n] = true
            end
        end
    end
    for n, cls in pairs(db.favorites or {}) do
        if type(n) == "string" and not seen[n] then
            list[#list + 1] = { name = n, class = cls, tag = "常用", kind = "fav" }
        end
    end
    table_sort(list, function(a, b) return a.name < b.name end)

    for _, r in ipairs(mailRows) do r:Hide() end
    if #list == 0 then
        -- 没有小号/常用收件人时不显示空框
        mailDrawer:Hide()
        return
    end

    -- EUI BlizzardSkin 自带的「小号/好友/公会」收件人列表（EllesmereUIMailAltList）同样贴在邮箱右侧：
    -- 它显示时本抽屉改为接在它下方，避免两块面板完全重叠
    mailDrawer:ClearAllPoints()
    local euiList = _G.EllesmereUIMailAltList
    if F.SafeIsShown(euiList) then
        mailDrawer:SetPoint("TOPLEFT", euiList, "BOTTOMLEFT", 0, -6)
    else
        mailDrawer:SetPoint("TOPLEFT", _G.MailFrame, "TOPRIGHT", 6, 0)
    end

    local y = -30
    for i, item in ipairs(list) do
        if i > 12 then break end
        local row = mailRows[i]
        if not row then
            row = CreateFrame("Button", nil, mailDrawer)
            row:SetSize(148, 20)
            row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            F.Theme.StyleButton(row, 11)
            local lbl = row:CreateFontString(nil, "OVERLAY")
            F.Theme.ApplyFont(lbl, 11, "", 0.92, 0.93, 0.95, 1)
            lbl:SetPoint("LEFT", 6, 0)
            lbl:SetPoint("RIGHT", -6, 0)
            lbl:SetJustifyH("LEFT")
            lbl:SetWordWrap(false)
            row.lbl = lbl
            mailRows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", mailDrawer, "TOPLEFT", 8, y)
        local c = _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[item.class]
        if c then
            row.lbl:SetTextColor(c.r, c.g, c.b, 1)
        else
            row.lbl:SetTextColor(0.92, 0.93, 0.95, 1)
        end
        row.lbl:SetText(item.name)
        row._recipient = item.name
        row._kind = item.kind
        if not row._clickSet then
            row._clickSet = true
            row:SetScript("OnClick", function(self, btn)
                if btn == "RightButton" and self._recipient then
                    local sdb = mod:GetDB()
                    if self._kind == "fav" and type(sdb.favorites) == "table" then
                        sdb.favorites[self._recipient] = nil
                    elseif self._kind == "alt" then
                        local rlm = GetMailRealmKey("Default")
                        local fac = GetPlayerFactionKey()
                        if sdb.alts and sdb.alts[rlm] and sdb.alts[rlm][fac] then
                            sdb.alts[rlm][fac][self._recipient] = nil
                        end
                    end
                    F.Print("已从快捷收件人移除：" .. self._recipient)
                    RefreshMailDrawer()
                    return
                end
                if _G.SendMailNameEditBox and self._recipient then
                    _G.SendMailNameEditBox:SetText(self._recipient)
                end
            end)
            row:SetScript("OnEnter", function(self)
                if _G.GameTooltip and self._recipient then
                    _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    _G.GameTooltip:AddLine(self._recipient, 1, 1, 1)
                    _G.GameTooltip:AddLine("左键：填入收件人", 0.37, 0.83, 0.65)
                    _G.GameTooltip:AddLine("右键：从列表移除", 0.85, 0.45, 0.45)
                    _G.GameTooltip:Show()
                end
            end)
            row:SetScript("OnLeave", function()
                if _G.GameTooltip then _G.GameTooltip:Hide() end
            end)
        end
        row:Show()
        y = y - 22
    end

    mailDrawer:SetHeight(math.max(66, math.abs(y) + 12))
    mailDrawer:Show()
end

local function EnsureMailDrawer()
    if mailDrawer or not _G.MailFrame then
        return
    end
    mailDrawer = CreateFrame("Frame", "kkowoUI_MailContacts", _G.MailFrame)
    mailDrawer:SetSize(164, 180)
    mailDrawer:SetClampedToScreen(true)
    mailDrawer:SetPoint("TOPLEFT", _G.MailFrame, "TOPRIGHT", 6, 0)
    F.Theme.StyleRoundedPanel(mailDrawer, { alpha = 0.92, borderAlpha = 0.84, radius = 7 })

    local hdr = mailDrawer:CreateFontString(nil, "OVERLAY")
    F.Theme.ApplyFont(hdr, 12, "", 0.95, 0.95, 0.96, 1)
    hdr:SetPoint("TOPLEFT", 10, -8)
    hdr:SetText("快捷收件人")

    if _G.SendMailFrame then
        -- EUI 的收件人列表也在 SendMailFrame:OnShow 里显示：本抽屉晚一帧定位，才能读到它的可见状态
        _G.SendMailFrame:HookScript("OnShow", function()
            RefreshMailDrawer()
            _G.C_Timer.After(0, RefreshMailDrawer)
        end)
        _G.SendMailFrame:HookScript("OnHide", function() if mailDrawer then mailDrawer:Hide() end end)
    end
    mailDrawer:Hide()
end

function mod:OnEnable()
    local db = self:GetDB()
    -- 一次性清理：favorites 唯一来源是旧版从哈兰德整合包存档迁移来的原作者联系人（kkowoUI 本身从不写入 favorites），
    -- 整表清空即可，不必在公开仓库里硬编码他人的角色名
    if not db.v2CleanedLegacyFavs then
        db.v2CleanedLegacyFavs = true
        db.favorites = {}
    end
    RecordCurrentAlt()
    HookContextMenus()
    EnsureMailDrawer()
    EnsureInboxBar()
    self:RegisterEvent("PLAYER_ENTERING_WORLD", RecordCurrentAlt)
    self:RegisterEvent("MAIL_SHOW", function()
        EnsureMailDrawer()
        EnsureInboxBar()
        RefreshMailDrawer()
        RefreshInboxBar()
    end)
    self:RegisterEvent("MAIL_CLOSED", function()
        StopInboxTake(nil)
        if inboxBar then inboxBar:Hide() end
    end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        if inboxBusy then
            StopInboxTake("进入战斗，已暂停收件箱一键收取。")
        end
    end)
    self:RegisterEvent("UI_ERROR_MESSAGE", function(_, _, _, msg)
        if not inboxBusy then return end
        local cleanMsg = F.PlainString(msg, nil)
        if cleanMsg and (cleanMsg == _G.ERR_INV_FULL or cleanMsg == _G.ERR_ITEM_MAX_COUNT) then
            StopInboxTake("背包已满或唯一物品达上限，已安全停止收取。")
        end
    end)
end

function mod:OnDisable()
    StopInboxTake(nil)
    if inboxBar then inboxBar:Hide() end
    if mailDrawer then mailDrawer:Hide() end
    if copyBoxFrame then copyBoxFrame:Hide() end
end

function mod:BuildOptions(W, parent, y, enableSlot, blank)
    local db = self:GetDB()
    local _, h
    _, h = W:DualRow(parent, y, enableSlot, {
        type = "toggle",
        text = "右键扩展",
        tooltip = "在玩家右键菜单中增加复制名字与公会邀请。",
        getValue = function() return db.contextMenu ~= false end,
        setValue = function(v) db.contextMenu = v == true end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "toggle",
        text = "收件箱一键收",
        tooltip = "邮箱底部一键收全部、金币或拍卖，跳过付费邮件，包满停手。",
        getValue = function() return db.mailInboxTools ~= false end,
        setValue = function(v)
            db.mailInboxTools = v == true
            if not v then StopInboxTake(nil) end
            RefreshInboxBar()
        end,
    }, {
        type = "toggle",
        text = "寄信联系人",
        tooltip = "寄信时在右侧列出同服小号与常用收件人，左键填入右键移除。",
        getValue = function() return db.mailContacts ~= false end,
        setValue = function(v) db.mailContacts = v == true; RefreshMailDrawer() end,
    })
    y = y - h

    _, h = W:DualRow(parent, y, {
        type = "button",
        text = "清空联系人",
        noCapture = true,
        tooltip = "清空常用收藏联系人，不影响已记录的同服小号。",
        onClick = function()
            db.favorites = {}
            RefreshMailDrawer()
            F.Print("已清空快捷收件人中的常用收藏列表。")
        end,
    }, blank)
    y = y - h
    return y
end
