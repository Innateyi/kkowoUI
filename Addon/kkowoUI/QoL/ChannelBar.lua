----------------------------------------------------------------------
--  kkowoUI — QoL/ChannelBar.lua
--  精简频道切换条（DaylightUI Plugin）：
--    • 9 枚高频按钮：世(右键加入/离开世界频道) / 综(右键交) / 会(右键官) / 团(右键警) / 队 / 密(右键密目标) / 喊 / 说 / 骰
--    • 自动跟踪当前活跃聊天输入框（ChatEdit_GetActiveWindow / ChatEdit_GetLastActiveWindow / ChatFrame1..10EditBox）并高亮当前频道
--    • 锚定 API.GetFrame("chat") 并注册 DaylightUI Mover（支持 /dui unlock 自由调整），绝不触碰 ChatFrame1 锚点链
--    • 密语提示音与 Daylight 风格关键词提醒已由 DaylightUI_Chat 原生接管，本模块不重复播音；
--      仅在 Classic 风格或用户显式开启时提供可选关键词兜底提醒（默认关闭）
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, pairs, pcall, tonumber, tostring, type = ipairs, pairs, pcall, tonumber, tostring, type
local math_floor, math_max = math.floor, math.max
local string_format = string.format
local CreateFrame = CreateFrame
local C_Timer = C_Timer
local GetTime = GetTime
local GameTooltip = _G.GameTooltip

local mod = F.RegisterModule("channelBar", {
    title = "频道切换条",
    desc = "精简频道快捷条（含世界频道一键加入/离开与活跃频道高亮），贴合 DaylightUI 聊天框。",
    group = "qol",
    order = 10,
    defaults = {
        enabled = true,
        dockMode = "top",             -- "top" = 聊天框上方横条 | "left" = 聊天框左侧竖条 | "free" = 自由拖动
        worldChannelName = "大脚世界频道",
        tintChannelText = true,
        showActiveChannel = true,
        loginQuiet = true,
        keywordAlert = false,         -- DaylightUI_Chat 在 Daylight 风格下已内置关键词提醒，此处默认关闭仅作 Classic 兜底
        keywords = "",
    },
})

local DEFAULT_WORLD_CHANNEL = "大脚世界频道"
local BTN_W_HORIZ, BTN_H_HORIZ = 22, 20
local BTN_W_VERT, BTN_H_VERT = 22, 20
local BTN_GAP = 2
local PAD_X, PAD_Y = 4, 3

local barFrame = nil
local chanButtons = {}
local chanByKey = {}
local lastEditBox = nil
local activeChannelKey = nil
local registryHooked = false
local editBoxHooked = {}
local lastKeywordAt = 0
local cachedKwSrc = nil
local cachedKwList = {}

----------------------------------------------------------------------
--  1. 频道编号解析与持久化切换（12.x 零污染）
----------------------------------------------------------------------
local function GetPrimaryEditBox()
    local choose = (_G.ChatFrameUtil and _G.ChatFrameUtil.ChooseBoxForSend) or _G.ChatEdit_ChooseBoxForSend
    local eb = nil
    if type(choose) == "function" then
        local ok, box = pcall(choose)
        if ok and box then eb = box end
    end
    if not eb then
        local cf = _G.SELECTED_DOCK_FRAME or _G.ChatFrame1
        eb = (cf and cf.editBox) or _G.ChatFrame1EditBox
    end
    local targetFrame = (eb and eb.chatFrame) or _G.SELECTED_DOCK_FRAME or _G.ChatFrame1
    return eb, targetFrame
end

local function OpenChatPrefix(prefix)
    if not prefix then return end
    local _, targetFrame = GetPrimaryEditBox()
    if _G.ChatFrameUtil and _G.ChatFrameUtil.OpenChat then
        pcall(_G.ChatFrameUtil.OpenChat, prefix, targetFrame)
    elseif _G.ChatFrame_OpenChat then
        pcall(_G.ChatFrame_OpenChat, prefix, targetFrame)
    end
end

local function IsChatMessagingLocked()
    local ci = _G.C_ChatInfo
    if not (ci and ci.InChatMessagingLockdown) then return false end
    local ok, locked = pcall(ci.InChatMessagingLockdown)
    return ok and (not F.IsSecret(locked)) and locked == true
end

local function SwitchChatChannel(chatType, opts)
    opts = opts or {}
    if not chatType or IsChatMessagingLocked() then
        if opts.prefix then OpenChatPrefix(opts.prefix) end
        return
    end
    local eb = GetPrimaryEditBox()
    if not eb then
        if opts.prefix then OpenChatPrefix(opts.prefix) end
        return
    end
    lastEditBox = eb

    local prevText = ""
    if eb.HasFocus and eb:HasFocus() and eb.GetText then
        local okT, txt = pcall(eb.GetText, eb)
        txt = okT and F.PlainString(txt, "") or ""
        if not txt:find("^/") then
            prevText = txt
        end
    end

    local activate = (_G.ChatFrameUtil and _G.ChatFrameUtil.ActivateChat) or _G.ChatEdit_ActivateChat
    if type(activate) == "function" then
        pcall(activate, eb)
    else
        pcall(eb.Show, eb)
        pcall(eb.SetFocus, eb)
    end

    if opts.channelID then
        if eb.SetChannelTarget then
            pcall(eb.SetChannelTarget, eb, opts.channelID)
        elseif eb.SetAttribute then
            pcall(eb.SetAttribute, eb, "channelTarget", opts.channelID)
        end
    end
    if opts.tellTarget then
        if eb.SetTellTarget then
            pcall(eb.SetTellTarget, eb, opts.tellTarget)
        elseif eb.SetAttribute then
            pcall(eb.SetAttribute, eb, "tellTarget", opts.tellTarget)
        end
    end
    if eb.SetChatType then
        pcall(eb.SetChatType, eb, chatType)
    elseif eb.SetAttribute then
        pcall(eb.SetAttribute, eb, "chatType", chatType)
    end
    if opts.sticky ~= false then
        if eb.SetStickyType then
            pcall(eb.SetStickyType, eb, chatType)
        elseif eb.SetAttribute then
            pcall(eb.SetAttribute, eb, "stickyType", chatType)
        end
    end

    if eb.UpdateHeader then
        pcall(eb.UpdateHeader, eb)
    elseif _G.ChatEdit_UpdateHeader then
        pcall(_G.ChatEdit_UpdateHeader, eb)
    end
    if eb.SetText then
        pcall(eb.SetText, eb, prevText)
    end
end

local function OpenReplyWhisper()
    local _, targetFrame = GetPrimaryEditBox()
    if _G.ChatFrameUtil and _G.ChatFrameUtil.ReplyTell then
        local ok = pcall(_G.ChatFrameUtil.ReplyTell, targetFrame)
        if ok then return end
    elseif _G.ChatEdit_ReplyTell then
        local ok = pcall(_G.ChatEdit_ReplyTell, targetFrame)
        if ok then return end
    end
    OpenChatPrefix("/r ")
end

local function FindChannelID(exactName, keywords)
    if exactName and _G.GetChannelName then
        local ok, id = pcall(_G.GetChannelName, exactName)
        local n = ok and F.PlainNumber(id, 0) or 0
        if n > 0 then return n, exactName end
    end
    if _G.GetChannelList then
        local ok, list = pcall(function() return { _G.GetChannelList() } end)
        if ok and type(list) == "table" then
            for i = 1, #list, 3 do
                local id = F.PlainNumber(list[i], 0) or 0
                local name = F.PlainString(list[i + 1], nil)
                if id > 0 and name then
                    local low = name:lower()
                    if exactName and low == exactName:lower() then
                        return id, name
                    end
                    if keywords then
                        for _, kw in ipairs(keywords) do
                            if low:find(kw, 1, true) then
                                return id, name
                            end
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

local function GetWorldChannelName()
    local n = mod:GetDB().worldChannelName
    if type(n) == "string" then
        n = n:gsub("^%s+", ""):gsub("%s+$", "")
        if n ~= "" then return n end
    end
    return DEFAULT_WORLD_CHANNEL
end

local function ValidateWorldChannelName(raw)
    if type(raw) ~= "string" then return nil, "频道名无效" end
    local n = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if n == "" then return DEFAULT_WORLD_CHANNEL end
    if n:find("%s") then return nil, "频道名不能包含空格" end
    if n:match("^%d+$") then return nil, "频道名不能是纯数字" end
    if #n > 31 then return nil, "频道名过长" end
    return n
end

local function FindWorldChannel()
    return FindChannelID(GetWorldChannelName(), { "世界", "world", "大脚", "组队", "lookingforgroup" })
end

local function FindExactWorldChannel()
    local name = GetWorldChannelName()
    if type(_G.GetChannelName) ~= "function" then return nil, name end
    local ok, id = pcall(_G.GetChannelName, name)
    local n = ok and F.PlainNumber(id, 0) or 0
    if n > 0 then return n, name end
    return nil, name
end

local function ToggleWorldChannel()
    local id, name = FindExactWorldChannel()
    if id and id > 0 then
        local ok = false
        if type(_G.LeaveChannelByName) == "function" then
            ok = pcall(_G.LeaveChannelByName, name)
        elseif _G.C_ChatInfo and type(_G.C_ChatInfo.LeaveChannelByName) == "function" then
            ok = pcall(_G.C_ChatInfo.LeaveChannelByName, name)
        end
        if ok then
            F.Print("已离开频道：|cffe6b450" .. name .. "|r")
        else
            OpenChatPrefix("/leave " .. tostring(id) .. " ")
        end
    else
        local ok = false
        if type(_G.JoinChannelByName) == "function" then
            ok = pcall(_G.JoinChannelByName, name)
        elseif _G.C_ChatInfo and type(_G.C_ChatInfo.JoinChannelByName) == "function" then
            ok = pcall(_G.C_ChatInfo.JoinChannelByName, name)
        end
        if ok then
            F.Print("已尝试加入 |cff5fd3a6" .. name .. "|r，稍等 1 秒后左键「世」即可发言。")
        else
            OpenChatPrefix("/join " .. name)
        end
    end
end

function mod:ToggleWorldChannel()
    ToggleWorldChannel()
end

function mod:SetWorldChannelName(raw)
    local n, err = ValidateWorldChannelName(raw)
    if not n then
        F.Print("|cffe05263" .. err .. "，未修改。|r当前世界频道：" .. GetWorldChannelName())
        return false
    end
    self:GetDB().worldChannelName = n
    F.Print("世界频道已设为 |cff5fd3a6" .. n .. "|r；右键「世」即可加入或离开。")
    return true
end

----------------------------------------------------------------------
--  2. 9 枚精简频道按钮定义
----------------------------------------------------------------------
local function BuildWhisperTargetName()
    if type(_G.UnitExists) ~= "function" then return nil end
    local okE, exists = pcall(_G.UnitExists, "target")
    if not (okE and not F.IsSecret(exists) and exists == true) then return nil end
    if type(_G.UnitIsPlayer) ~= "function" then return nil end
    local okP, isPlayer = pcall(_G.UnitIsPlayer, "target")
    if not (okP and not F.IsSecret(isPlayer) and isPlayer == true) then return nil end
    local okF, isFriend = pcall(_G.UnitIsFriend or function() return false end, "player", "target")
    local okS, isSelf = pcall(_G.UnitIsUnit or function() return false end, "player", "target")
    if not (okF and not F.IsSecret(isFriend) and isFriend == true) then return nil end
    if okS and not F.IsSecret(isSelf) and isSelf == true then return nil end

    if type(_G.UnitName) ~= "function" then return nil end
    local okN, first, second = pcall(_G.UnitName, "target")
    first = okN and F.PlainString(first, nil) or nil
    second = okN and F.PlainString(second, nil) or nil
    if not first or first == "" then return nil end
    if second and second ~= "" then
        return first .. " " .. second
    end
    return first
end

local CHANNELS = {
    {
        key = "WORLD",
        label = "世",
        tip = "左键：世界频道发言（切换并记住）\n右键：一键加入或离开世界频道",
        color = { 0.97, 0.85, 0.44 },
        left = function()
            local id = FindWorldChannel()
            if id and id > 0 then
                SwitchChatChannel("CHANNEL", { channelID = id, sticky = true, prefix = "/" .. tostring(id) .. " " })
            else
                F.Print("当前未加入世界频道，|cff5fd3a6右键「世」|r 可一键加入「" .. GetWorldChannelName() .. "」。")
            end
        end,
        right = ToggleWorldChannel,
    },
    {
        key = "GENERAL",
        label = "综",
        tip = "左键：综合频道 (/1)\n右键：交易频道 (/2)",
        color = { 0.92, 0.80, 0.60 },
        left = function()
            local id = FindChannelID("综合", { "综合", "general" }) or 1
            SwitchChatChannel("CHANNEL", { channelID = id, sticky = true, prefix = "/" .. tostring(id) .. " " })
        end,
        right = function()
            local id = FindChannelID("交易", { "交易", "trade" }) or 2
            SwitchChatChannel("CHANNEL", { channelID = id, sticky = true, prefix = "/" .. tostring(id) .. " " })
        end,
    },
    {
        key = "GUILD",
        label = "会",
        tip = "左键：公会 (/g)\n右键：官员 (/o)",
        color = { 0.42, 0.89, 0.54 },
        left = function() SwitchChatChannel("GUILD", { sticky = true, prefix = "/g " }) end,
        right = function() SwitchChatChannel("OFFICER", { sticky = true, prefix = "/o " }) end,
    },
    {
        key = "RAID",
        label = "团",
        tip = "左键：团队 / 副本频道\n右键：团队警报 (/rw)",
        color = { 0.99, 0.65, 0.34 },
        left = function()
            if _G.IsInGroup and _G.LE_PARTY_CATEGORY_INSTANCE and _G.IsInGroup(_G.LE_PARTY_CATEGORY_INSTANCE) then
                SwitchChatChannel("INSTANCE_CHAT", { sticky = true, prefix = "/i " })
            else
                SwitchChatChannel("RAID", { sticky = true, prefix = "/ra " })
            end
        end,
        right = function() SwitchChatChannel("RAID_WARNING", { sticky = false, prefix = "/rw " }) end,
    },
    {
        key = "PARTY",
        label = "队",
        tip = "小队频道 (/p)",
        color = { 0.64, 0.78, 1.00 },
        left = function() SwitchChatChannel("PARTY", { sticky = true, prefix = "/p " }) end,
    },
    {
        key = "WHISPER",
        label = "密",
        tip = "左键：回复最后密语 (/r)\n右键：密语当前友方玩家目标",
        color = { 0.96, 0.58, 0.90 },
        left = OpenReplyWhisper,
        right = function()
            local full = BuildWhisperTargetName()
            if full then
                SwitchChatChannel("WHISPER", { tellTarget = full, sticky = false, prefix = "/w " .. full .. " " })
            else
                OpenReplyWhisper()
            end
        end,
    },
    {
        key = "YELL",
        label = "喊",
        tip = "大喊 (/y)",
        color = { 0.96, 0.46, 0.46 },
        left = function() SwitchChatChannel("YELL", { sticky = false, prefix = "/y " }) end,
    },
    {
        key = "SAY",
        label = "说",
        tip = "说 (/s)",
        color = { 0.94, 0.94, 0.97 },
        left = function() SwitchChatChannel("SAY", { sticky = true, prefix = "/s " }) end,
    },
    {
        key = "ROLL",
        label = "骰",
        tip = "掷骰子 (/roll 1-100)",
        color = { 0.74, 0.88, 0.97 },
        left = function()
            if type(_G.RandomRoll) == "function" then
                pcall(_G.RandomRoll, 1, 100)
            end
        end,
    },
}

----------------------------------------------------------------------
--  3. 活跃频道探测（读当前激活或最近使用的聊天输入框）
----------------------------------------------------------------------
local function GetActiveEditBox()
    local getActive = (_G.ChatFrameUtil and _G.ChatFrameUtil.GetActiveWindow) or _G.ChatEdit_GetActiveWindow
    if type(getActive) == "function" then
        local ok, box = pcall(getActive)
        if ok and box and not F.IsForbiddenFrame(box) then
            lastEditBox = box
            return box, true
        end
    end
    for i = 1, 10 do
        local eb = _G["ChatFrame" .. i .. "EditBox"]
        if eb and eb.HasFocus and eb:HasFocus() then
            lastEditBox = eb
            return eb, true
        end
    end
    local getLast = (_G.ChatFrameUtil and _G.ChatFrameUtil.GetLastActiveWindow) or _G.ChatEdit_GetLastActiveWindow
    if type(getLast) == "function" then
        local ok, box = pcall(getLast)
        if ok and box and not F.IsForbiddenFrame(box) then
            return box, false
        end
    end
    if lastEditBox then return lastEditBox, false end
    local eb = GetPrimaryEditBox()
    return eb or _G.ChatFrame1EditBox, false
end

local function DetectActiveChannelKey()
    local eb, focused = GetActiveEditBox()
    if not eb then return nil end

    local chatType = nil
    if focused then
        if eb.GetChatType then
            local ok, v = pcall(eb.GetChatType, eb)
            chatType = ok and F.PlainString(v, nil) or nil
        elseif eb.GetAttribute then
            local ok, v = pcall(eb.GetAttribute, eb, "chatType")
            chatType = ok and F.PlainString(v, nil) or nil
        end
    end
    if not chatType then
        if eb.GetStickyType then
            local ok, v = pcall(eb.GetStickyType, eb)
            chatType = ok and F.PlainString(v, nil) or nil
        elseif eb.GetAttribute then
            local ok, v = pcall(eb.GetAttribute, eb, "stickyType")
            chatType = ok and F.PlainString(v, nil) or nil
        end
    end
    if not chatType and eb.GetAttribute then
        local ok, v = pcall(eb.GetAttribute, eb, "chatType")
        chatType = ok and F.PlainString(v, nil) or nil
    end
    if not chatType then return nil end

    if chatType == "SAY" then return "SAY"
    elseif chatType == "YELL" then return "YELL"
    elseif chatType == "PARTY" or chatType == "PARTY_LEADER" then return "PARTY"
    elseif chatType == "RAID" or chatType == "RAID_LEADER" or chatType == "RAID_WARNING"
        or chatType == "INSTANCE_CHAT" or chatType == "INSTANCE_CHAT_LEADER" then
        return "RAID"
    elseif chatType == "GUILD" or chatType == "OFFICER" then return "GUILD"
    elseif chatType == "WHISPER" or chatType == "BN_WHISPER" then return "WHISPER"
    elseif chatType == "CHANNEL" then
        local cid = 0
        local okC, target
        if eb.GetChannelTarget then
            okC, target = pcall(eb.GetChannelTarget, eb)
        elseif eb.GetAttribute then
            okC, target = pcall(eb.GetAttribute, eb, "channelTarget")
        end
        if okC then
            cid = F.PlainNumber(target, nil) or tonumber(F.PlainString(target, "")) or 0
        end
        if cid > 0 then
            local genId = FindChannelID("综合", { "综合", "general" })
            local trdId = FindChannelID("交易", { "交易", "trade" })
            if (genId and cid == genId) or (trdId and cid == trdId) then
                return "GENERAL"
            end
            local wrdId = FindWorldChannel()
            if wrdId and cid == wrdId then
                return "WORLD"
            end
        end
    end
    return nil
end

mod.DetectActiveChannelKey = DetectActiveChannelKey
mod.FindWorldChannel = FindWorldChannel

----------------------------------------------------------------------
--  4. 渲染与停靠（贴合 API.GetFrame("chat") + DaylightUI Mover）
----------------------------------------------------------------------
local function PaintButton(btn)
    local ch = btn._ch
    local db = mod:GetDB()
    local isAct = db.showActiveChannel ~= false and activeChannelKey ~= nil and ch.key == activeChannelKey
    local hovered = btn._hovered == true
    local r, g, b = ch.color[1], ch.color[2], ch.color[3]
    local ar, ag, ab = F.GetAccent()

    if btn._bg then
        if hovered then
            btn._bg:SetColorTexture(r, g, b, 0.24)
        elseif isAct then
            btn._bg:SetColorTexture(ar, ag, ab, 0.22)
        else
            btn._bg:SetColorTexture(1, 1, 1, 0.04)
        end
    end
    if btn._ind then
        if isAct then
            btn._ind:SetColorTexture(ar, ag, ab, 0.95)
            btn._ind:Show()
        elseif hovered then
            btn._ind:SetColorTexture(r, g, b, 0.75)
            btn._ind:Show()
        else
            btn._ind:Hide()
        end
    end
    if btn._lbl then
        if db.tintChannelText ~= false then
            btn._lbl:SetTextColor(r, g, b, (hovered or isAct) and 1.0 or 0.90)
        else
            btn._lbl:SetTextColor(0.92, 0.94, 0.96, (hovered or isAct) and 1.0 or 0.86)
        end
    end
end

local function RefreshActiveHighlight()
    activeChannelKey = DetectActiveChannelKey()
    for _, btn in ipairs(chanButtons) do
        PaintButton(btn)
    end
end

local function GetChatAnchorFrame()
    local api = F.API()
    if api and type(api.GetFrame) == "function" then
        local ok, fr = pcall(api.GetFrame, "chat")
        if ok and fr and not F.IsForbiddenFrame(fr) then
            return fr
        end
    end
    return nil
end

local function LayoutBar()
    if not barFrame then return end
    local db = mod:GetDB()
    local mode = db.dockMode or "top"
    local vert = (mode == "left")
    local n = #chanButtons

    if vert then
        local w = BTN_W_VERT + PAD_X * 2
        local h = n * BTN_H_VERT + (n - 1) * BTN_GAP + PAD_Y * 2
        barFrame:SetSize(w, h)
        for i, btn in ipairs(chanButtons) do
            btn:SetSize(BTN_W_VERT, BTN_H_VERT)
            btn:ClearAllPoints()
            btn:SetPoint("TOP", barFrame, "TOP", 0, -(PAD_Y + (i - 1) * (BTN_H_VERT + BTN_GAP)))
            if btn._ind then
                btn._ind:ClearAllPoints()
                btn._ind:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, -2)
                btn._ind:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 0, 2)
                btn._ind:SetWidth(2)
            end
        end
    else
        local w = n * BTN_W_HORIZ + (n - 1) * BTN_GAP + PAD_X * 2
        local h = BTN_H_HORIZ + PAD_Y * 2
        barFrame:SetSize(w, h)
        for i, btn in ipairs(chanButtons) do
            btn:SetSize(BTN_W_HORIZ, BTN_H_HORIZ)
            btn:ClearAllPoints()
            btn:SetPoint("LEFT", barFrame, "LEFT", PAD_X + (i - 1) * (BTN_W_HORIZ + BTN_GAP), 0)
            if btn._ind then
                btn._ind:ClearAllPoints()
                btn._ind:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 2, 0)
                btn._ind:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 0)
                btn._ind:SetHeight(2)
            end
        end
    end

    F.SkinFrame(barFrame, { rounded = true })

    -- 非 free 模式且未在 Mover 解锁中时，贴靠 DaylightUI 聊天框
    if mode ~= "free" and not F.IsUnlocked() then
        local chatFr = GetChatAnchorFrame()
        if chatFr then
            barFrame:ClearAllPoints()
            if vert then
                barFrame:SetPoint("BOTTOMRIGHT", chatFr, "BOTTOMLEFT", -4, 0)
            else
                barFrame:SetPoint("BOTTOMLEFT", chatFr, "TOPLEFT", 0, 4)
            end
        end
    end

    RefreshActiveHighlight()
end

local function CreateBar()
    if barFrame then return barFrame end
    barFrame = CreateFrame("Frame", "kkowoUI_ChannelBar", _G.UIParent)
    barFrame:SetFrameStrata("LOW")
    barFrame:SetFrameLevel(20)
    barFrame:SetClampedToScreen(true)
    barFrame:EnableMouse(true)

    for i, ch in ipairs(CHANNELS) do
        local btn = CreateFrame("Button", nil, barFrame)
        btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        btn._ch = ch

        local bg = btn:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        btn._bg = bg

        local ind = btn:CreateTexture(nil, "OVERLAY")
        ind:Hide()
        btn._ind = ind

        local lbl = F.CreateText(btn, "small", "CENTER")
        lbl:SetPoint("CENTER", 0, 0)
        lbl:SetText(ch.label)
        btn._lbl = lbl

        btn:SetScript("OnClick", function(_, mouseBtn)
            if mouseBtn == "RightButton" and ch.right then
                ch.right()
            elseif ch.left then
                ch.left()
            end
            C_Timer.After(0, RefreshActiveHighlight)
        end)
        btn:SetScript("OnEnter", function(self)
            self._hovered = true
            PaintButton(self)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_TOP", 0, 4)
                GameTooltip:AddLine(ch.label .. "频道", ch.color[1], ch.color[2], ch.color[3])
                GameTooltip:AddLine(ch.tip, 0.84, 0.88, 0.92, true)
                GameTooltip:Show()
            end
        end)
        btn:SetScript("OnLeave", function(self)
            self._hovered = false
            PaintButton(self)
            if GameTooltip then GameTooltip:Hide() end
        end)

        chanButtons[i] = btn
        chanByKey[ch.key] = btn
    end

    F.RegisterMover(barFrame, "ChannelBar", "频道切换条", { "BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", 24, 240 })
    return barFrame
end

local function HookEditBoxesOnce()
    for i = 1, 10 do
        local eb = _G["ChatFrame" .. i .. "EditBox"]
        if eb and not editBoxHooked[eb] and eb.HookScript then
            editBoxHooked[eb] = true
            eb:HookScript("OnEditFocusGained", function(self)
                lastEditBox = self
                if mod._active then RefreshActiveHighlight() end
            end)
            eb:HookScript("OnEditFocusLost", function()
                if mod._active then C_Timer.After(0, RefreshActiveHighlight) end
            end)
            eb:HookScript("OnShow", function(self)
                lastEditBox = self
                if mod._active then RefreshActiveHighlight() end
            end)
        end
    end
    if not registryHooked and _G.EventRegistry and _G.EventRegistry.RegisterCallback then
        registryHooked = true
        pcall(_G.EventRegistry.RegisterCallback, _G.EventRegistry, "ChatFrameEditBox.OnFocusGained", function(_, eb)
            if eb then lastEditBox = eb end
            if mod._active then RefreshActiveHighlight() end
        end, "kkowoUI_ChannelBar")
    end
end

----------------------------------------------------------------------
--  5. 可选关键词兜底提醒（默认关闭；Daylight 风格已由 DaylightUI_Chat 原生覆盖）
----------------------------------------------------------------------
local function GetKeywords()
    local src = mod:GetDB().keywords or ""
    if src == cachedKwSrc then return cachedKwList end
    cachedKwSrc = src
    cachedKwList = {}
    for w in src:gmatch("[^,%s;，；]+") do
        if #w >= 2 then
            cachedKwList[#cachedKwList + 1] = w:lower()
        end
    end
    return cachedKwList
end

local function OnChatMessage(_, _, msg)
    if not (mod._active and mod:GetDB().keywordAlert == true) then return end
    local kws = GetKeywords()
    if #kws == 0 then return end
    local plain = F.PlainString(msg, nil)
    if not plain or plain == "" then return end
    local now = GetTime()
    if (now - lastKeywordAt) < 4 then return end
    local low = plain:lower()
    for _, kw in ipairs(kws) do
        if low:find(kw, 1, true) then
            lastKeywordAt = now
            if type(_G.PlaySound) == "function" then
                local kit = _G.SOUNDKIT and (_G.SOUNDKIT.TELL_MESSAGE or _G.SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 3081
                pcall(_G.PlaySound, kit, "Master")
            end
            return
        end
    end
end

function mod:OnEnable()
    CreateBar()
    HookEditBoxesOnce()
    LayoutBar()
    barFrame:Show()

    self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        HookEditBoxesOnce()
        LayoutBar()
        C_Timer.After(0.5, LayoutBar)
    end)
    self:RegisterEvent("CHANNEL_UI_UPDATE", RefreshActiveHighlight)
    self:RegisterEvent("CHAT_MSG_CHANNEL", OnChatMessage)
    self:RegisterEvent("CHAT_MSG_SAY", OnChatMessage)
    self:RegisterEvent("CHAT_MSG_YELL", OnChatMessage)
    self:RegisterEvent("CHAT_MSG_GUILD", OnChatMessage)
    self:RegisterEvent("CHAT_MSG_PARTY", OnChatMessage)
    self:RegisterEvent("CHAT_MSG_RAID", OnChatMessage)
end

function mod:OnDisable()
    if barFrame then barFrame:Hide() end
end

function mod:OnThemeChanged()
    LayoutBar()
end

function mod:OnRefresh()
    LayoutBar()
end
