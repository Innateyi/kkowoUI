----------------------------------------------------------------------
--  kkowoUI — Core/Init.lua
--  基础命名空间、DaylightUI API 桥接、12.x 保密值守卫、脱战队列与通用工具
----------------------------------------------------------------------
local ADDON_NAME, F = ...

local _G = _G
local type, tostring, tonumber = type, tostring, tonumber
local pairs, ipairs, pcall, xpcall, select = pairs, ipairs, pcall, xpcall, select
local math_floor, math_abs, math_huge = math.floor, math.abs, math.huge
local string_format = string.format
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local GetTime = GetTime
local C_Timer = C_Timer

_G.kkowoUI = F
F.NAME = ADDON_NAME
F.VERSION = "3.0.0"
do
    local ca = _G.C_AddOns
    local hasMedia = (ca and ca.DoesAddOnExist and select(2, pcall(ca.DoesAddOnExist, "kkowoUI_Media")) == true)
        or (ca and ca.IsAddOnLoaded and select(2, pcall(ca.IsAddOnLoaded, "kkowoUI_Media")) == true)
    F.MEDIA = hasMedia and "Interface\\AddOns\\kkowoUI_Media\\Media\\"
        or ("Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\")
end
F.PREFIX = "|cffdca77fkkowoUI:|r "

----------------------------------------------------------------------
--  DaylightUI 公开 API 安全访问器（仅调用 API.md 公开契约）
----------------------------------------------------------------------
function F.DUI()
    local d = _G.DaylightUI
    return type(d) == "table" and d or nil
end

function F.API()
    local d = F.DUI()
    local a = d and d.API
    if type(a) == "table" and a.major == 1 then
        return a
    end
    return nil
end

function F.GetAccent()
    local api = F.API()
    if api and type(api.Accent) == "function" then
        local ok, r, g, b = pcall(api.Accent)
        if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
            return r, g, b
        end
    end
    return 0.86, 0.65, 0.50
end

function F.GetColors()
    local api = F.API()
    if api and type(api.Colors) == "function" then
        local ok, c = pcall(api.Colors)
        if ok and type(c) == "table" then
            return c
        end
    end
    return {
        TITLE  = { 0.96, 0.96, 0.98 },
        VALUE  = { 1.00, 1.00, 1.00 },
        TEXT   = { 0.86, 0.88, 0.92 },
        LABEL  = { 0.78, 0.70, 0.58 },
        OFF    = { 0.50, 0.52, 0.56 },
        GOOD   = { 0.36, 0.84, 0.52 },
        WARN   = { 0.96, 0.78, 0.32 },
        BAD    = { 0.92, 0.34, 0.36 },
        DAMAGE = { 0.95, 0.42, 0.32 },
        MONEY  = { 1.00, 0.82, 0.25 },
    }
end

function F.GetCardColors()
    local api = F.API()
    if api and type(api.CardColors) == "function" then
        local ok, c = pcall(api.CardColors)
        if ok and type(c) == "table" then
            return c
        end
    end
    return {
        window       = { 0.07, 0.08, 0.10, 0.94 },
        sidebar      = { 0.05, 0.06, 0.08, 0.96 },
        list         = { 0.06, 0.07, 0.09, 0.92 },
        stage        = { 0.08, 0.09, 0.11, 0.94 },
        card         = { 0.10, 0.11, 0.14, 0.90 },
        cardEdge     = { 0.22, 0.24, 0.28, 0.85 },
        cardLit      = { 0.16, 0.18, 0.22, 0.95 },
        line         = { 0.25, 0.27, 0.32, 0.55 },
        control      = { 0.12, 0.13, 0.16, 0.92 },
        controlHover = { 0.18, 0.20, 0.24, 0.96 },
        track        = { 0.05, 0.06, 0.08, 0.85 },
    }
end

function F.GetFont()
    local api = F.API()
    if api and type(api.Font) == "function" then
        local ok, f = pcall(api.Font)
        if ok and type(f) == "string" and f ~= "" then
            return f
        end
    end
    return "Fonts\\ARKai_T.ttf"
end

function F.MotionOn()
    local api = F.API()
    if api and type(api.MotionOn) == "function" then
        local ok, on = pcall(api.MotionOn)
        if ok and type(on) == "boolean" then
            return on
        end
    end
    return true
end

function F.IsUnlocked()
    local api = F.API()
    if api and type(api.IsUnlocked) == "function" then
        local ok, u = pcall(api.IsUnlocked)
        if ok and type(u) == "boolean" then
            return u
        end
    end
    return false
end

function F.SkinFrame(frame, opts)
    local api = F.API()
    if api and type(api.Skin) == "function" then
        pcall(api.Skin, frame, opts)
        return true
    end
    return false
end

function F.CreateText(parent, size, justify)
    local api = F.API()
    if api and type(api.Text) == "function" then
        local ok, fs = pcall(api.Text, parent, size or "body", justify)
        if ok and fs then
            return fs
        end
    end
    local fs = parent:CreateFontString(nil, "OVERLAY")
    local szMap = { tiny = 10, small = 12, body = 13, head = 15, title = 18 }
    pcall(fs.SetFont, fs, F.GetFont(), szMap[size] or 13, "")
    if justify and fs.SetJustifyH then
        pcall(fs.SetJustifyH, fs, justify)
    end
    return fs
end

function F.CreateButton(parent, label, height)
    local api = F.API()
    if api and type(api.Button) == "function" then
        local ok, btn = pcall(api.Button, parent, label or "", height or 24)
        if ok and btn then
            return btn
        end
    end
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(80, height or 24)
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.12, 0.13, 0.16, 0.92)
    local fs = F.CreateText(btn, "small", "CENTER")
    fs:SetPoint("CENTER")
    fs:SetText(label or "")
    btn._fallbackText = fs
    return btn
end

function F.CreateCloseButton(parent, onClick, size)
    local api = F.API()
    if api and type(api.Close) == "function" then
        local ok, btn = pcall(api.Close, parent, onClick, size)
        if ok and btn then
            return btn
        end
    end
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(size or 22, size or 22)
    local fs = F.CreateText(btn, "body", "CENTER")
    fs:SetPoint("CENTER")
    fs:SetText("×")
    if type(onClick) == "function" then
        btn:SetScript("OnClick", onClick)
    end
    return btn
end

function F.RegisterEscapeClose(frame)
    if not frame or type(frame.GetName) ~= "function" then
        return
    end
    local name = frame:GetName()
    if type(name) ~= "string" or name == "" then
        return
    end
    local list = _G.UISpecialFrames
    if type(list) ~= "table" then
        return
    end
    for i = 1, #list do
        if list[i] == name then
            return
        end
    end
    list[#list + 1] = name
end

----------------------------------------------------------------------
--  12.x 保密值与禁读框体守卫
----------------------------------------------------------------------
local rawIsSecret = _G.issecretvalue
local rawIsSecretTable = _G.issecrettable

function F.IsSecret(v)
    local fnVal = rawIsSecret or _G.issecretvalue
    if fnVal ~= nil and fnVal(v) then
        return true
    end
    if type(v) == "table" then
        local fnTbl = rawIsSecretTable or _G.issecrettable
        if fnTbl ~= nil and fnTbl(v) then
            return true
        end
    end
    return false
end

function F.IsForbiddenFrame(obj)
    local t = type(obj)
    if t ~= "table" and t ~= "userdata" then return true end
    if F.IsSecret(obj) then return true end
    if obj.IsForbidden then
        local ok, forb = pcall(obj.IsForbidden, obj)
        if not ok or F.IsSecret(forb) or forb == true then
            return true
        end
    end
    return false
end

function F.SafeIsShown(obj)
    if F.IsForbiddenFrame(obj) or type(obj.IsShown) ~= "function" then
        return false
    end
    local ok, shown = pcall(obj.IsShown, obj)
    return ok and (not F.IsSecret(shown)) and shown == true
end

function F.PlainNumber(v, fallback)
    if type(v) ~= "number" or F.IsSecret(v) or v ~= v or v == math_huge or v == -math_huge then
        return fallback
    end
    return v
end

function F.PlainString(v, fallback)
    if type(v) ~= "string" or F.IsSecret(v) then
        return fallback
    end
    return v
end

function F.UnitIsCasting(unit, channel)
    local fn = channel and _G.UnitChannelInfo or _G.UnitCastingInfo
    if type(fn) ~= "function" then
        return false
    end
    local ok, name = pcall(fn, unit or "player")
    return ok and type(name) ~= "nil"
end

function F.SafeCall(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    return pcall(fn, ...)
end

function F.IsAddOnLoaded(name)
    local fn = (_G.C_AddOns and _G.C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
    if type(fn) ~= "function" then
        return false
    end
    local ok, loaded = pcall(fn, name)
    if not ok or F.IsSecret(loaded) then
        return false
    end
    return loaded == true
end

function F.Print(msg)
    _G.print(F.PREFIX .. tostring(msg))
end

local printedOnce = {}
function F.PrintOnce(key, msg)
    if printedOnce[key] then
        return
    end
    printedOnce[key] = true
    F.Print(msg or key)
end

----------------------------------------------------------------------
--  脱战延迟执行队列（全套件唯一一条，按入队顺序执行）
----------------------------------------------------------------------
local oocOrder = {}
local oocFns = {}
local oocFrame = CreateFrame("Frame")

local function ReportDeferredError(err)
    local handler = _G.geterrorhandler and _G.geterrorhandler()
    if type(handler) == "function" then
        handler(err)
    end
    return err
end

oocFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
oocFrame:SetScript("OnEvent", function()
    if InCombatLockdown and InCombatLockdown() then
        return
    end
    local n = #oocOrder
    if n == 0 then return end
    local fns = {}
    for i = 1, n do
        local k = oocOrder[i]
        fns[i] = oocFns[k]
        oocOrder[i] = nil
        oocFns[k] = nil
    end
    for i = 1, n do
        local fn = fns[i]
        if fn then
            xpcall(fn, ReportDeferredError)
        end
    end
end)

function F.RunOutOfCombat(key, fn)
    if type(fn) ~= "function" then
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        if key == nil then key = fn end
        if oocFns[key] == nil then
            oocOrder[#oocOrder + 1] = key
        end
        oocFns[key] = fn
    else
        fn()
    end
end

function F.GetOutOfCombatQueue()
    local out = {}
    for i = 1, #oocOrder do out[i] = oocOrder[i] end
    return out
end

-- 受限态检测（Boss/PvP 间隙客户端光环仍可能锁定，超越 InCombatLockdown）
function F.IsRestricted()
    if InCombatLockdown and InCombatLockdown() then
        return true
    end
    local cr = _G.C_RestrictedActions
    if type(cr) == "table" and type(cr.IsAddOnRestrictionActive) == "function" then
        local ok, r = pcall(cr.IsAddOnRestrictionActive)
        if ok and not F.IsSecret(r) and r == true then
            return true
        end
    end
    local cs = _G.C_Secrets
    if type(cs) == "table" and type(cs.ShouldAurasBeSecret) == "function" then
        local ok, s = pcall(cs.ShouldAurasBeSecret)
        if ok and not F.IsSecret(s) and s == true then
            return true
        end
    end
    return false
end

function F.Debounce(interval, fn)
    local pending = false
    local function run()
        pending = false
        fn()
    end
    return function()
        if pending then return end
        pending = true
        C_Timer.After(interval, run)
    end
end

function F.Throttle(interval, fn)
    local last = 0
    return function(...)
        local now = GetTime()
        if now - last < interval then return end
        last = now
        fn(...)
    end
end

function F.GetPlayerClass()
    local _, classToken = _G.UnitClass("player")
    return F.PlainString(classToken, "UNKNOWN") or "UNKNOWN"
end

-- 兼容无限服双段姓氏（UnitName 第二返回值可能为姓氏而非服务器）
function F.GetCharKey()
    local name, realm = _G.UnitFullName("player")
    name = F.PlainString(name, nil)
    realm = F.PlainString(realm, nil)
    if not realm or realm == "" then
        realm = F.PlainString(_G.GetRealmName and _G.GetRealmName(), nil) or "Unknown"
    end
    return (name and name ~= "" and name or "Unknown") .. "-" .. realm
end

function F.FormatShortNumber(n)
    n = F.PlainNumber(n, 0)
    local absN = math_abs(n)
    if absN >= 1e8 then
        return string_format("%.2f亿", n / 1e8)
    elseif absN >= 1e4 then
        return string_format("%.1f万", n / 1e4)
    elseif absN >= 1e3 then
        return string_format("%.1fk", n / 1e3)
    end
    return tostring(math_floor(n + 0.5))
end

function F.FormatMoney(copper)
    copper = F.PlainNumber(copper, 0)
    if copper <= 0 then
        return "|cffb873330铜|r"
    end
    local g = math_floor(copper / 10000)
    local s = math_floor((copper % 10000) / 100)
    local c = math_floor(copper % 100)
    if g > 0 then
        return string_format("|cffffd100%d金|r |cffc7c7cf%02d银|r", g, s)
    elseif s > 0 then
        return string_format("|cffc7c7cf%d银|r |cffeda55f%02d铜|r", s, c)
    end
    return string_format("|cffeda55f%d铜|r", c)
end

-- 通过 DaylightUI.AuctionPrices 公开 API（1.15）查询拍卖行参考价
function F.GetAuctionPrice(itemLinkOrID)
    local dui = F.DUI()
    local ap = dui and dui.AuctionPrices
    if type(ap) ~= "table" or type(ap.Item) ~= "function" then
        return nil
    end
    local itemID = nil
    if type(itemLinkOrID) == "number" then
        itemID = itemLinkOrID
    elseif type(itemLinkOrID) == "string" then
        itemID = tonumber(itemLinkOrID:match("item:(%d+)"))
    end
    if not itemID then return nil end
    local ok, price = pcall(ap.Item, itemID)
    if ok and type(price) == "number" and price > 0 then
        return price
    end
    return nil
end

function F.DeepCopy(src)
    if type(src) ~= "table" then return src end
    local out = {}
    for k, v in pairs(src) do
        out[k] = F.DeepCopy(v)
    end
    return out
end

function F.MergeDefaults(target, defaults)
    if type(target) ~= "table" then target = {} end
    for k, v in pairs(defaults) do
        if target[k] == nil then
            target[k] = F.DeepCopy(v)
        elseif type(v) == "table" and type(target[k]) == "table" then
            F.MergeDefaults(target[k], v)
        end
    end
    return target
end

function F.RGBToHex(r, g, b)
    r = F.PlainNumber(r, 1)
    g = F.PlainNumber(g, 1)
    b = F.PlainNumber(b, 1)
    if r < 0 then r = 0 elseif r > 1 then r = 1 end
    if g < 0 then g = 0 elseif g > 1 then g = 1 end
    if b < 0 then b = 0 elseif b > 1 then b = 1 end
    return string_format("%02x%02x%02x", math_floor(r * 255 + 0.5), math_floor(g * 255 + 0.5), math_floor(b * 255 + 0.5))
end

----------------------------------------------------------------------
--  战斗伤害字体与 LSM 注册（由 DaylightUI 原生 DamageText + LSM 接管）
----------------------------------------------------------------------
F.DAMAGE_FONTS = {
    youshe = {
        smName = "kkowoUI 战伤·优设标题黑",
        path = F.MEDIA .. "Fonts\\YouSheBiaoTiHei.ttf",
    },
    smiley = {
        smName = "kkowoUI 战伤·得意黑",
        path = F.MEDIA .. "Fonts\\SmileySans.ttf",
    },
}

local function ResolveBlizzDefaultDamageFont()
    local cur = _G.DAMAGE_TEXT_FONT
    local lc = type(cur) == "string" and cur:lower() or ""
    if lc ~= "" and not lc:find("kkowoui", 1, true) and not lc:find("foreverui", 1, true) then
        return cur
    end
    local loc = _G.GetLocale and _G.GetLocale() or ""
    if loc == "zhCN" then
        return "Fonts\\ARKai_C.ttf"
    elseif loc == "zhTW" then
        return "Fonts\\bKAI00M.ttf"
    elseif loc == "koKR" then
        return "Fonts\\2002B.TTF"
    end
    return "Fonts\\FRIZQT__.TTF"
end

F._DEFAULT_DAMAGE_FONT = ResolveBlizzDefaultDamageFont()

do
    local LSM = _G.LibStub and _G.LibStub("LibSharedMedia-3.0", true)
    if LSM and LSM.Register then
        for _, spec in pairs(F.DAMAGE_FONTS) do
            pcall(LSM.Register, LSM, "font", spec.smName, spec.path, 255)
        end
        pcall(LSM.Register, LSM, "statusbar", "MerfinMain", F.MEDIA .. "Textures\\MerfinMain.tga")
    end

    local probeFS = nil
    local function IsFontAssetReady(path)
        if type(path) ~= "string" or path == "" then return false end
        if not probeFS and _G.UIParent then
            probeFS = _G.UIParent:CreateFontString(nil, "BACKGROUND")
            probeFS:Hide()
        end
        if not probeFS then return true end
        local ok, applied = pcall(probeFS.SetFont, probeFS, path, 16, "")
        return ok and applied ~= false
    end

    function F.ApplyDamageFont(presetKey)
        local key = presetKey or "youshe"
        if key == "default" or key == "off" then
            if F._DEFAULT_DAMAGE_FONT then
                _G.DAMAGE_TEXT_FONT = F._DEFAULT_DAMAGE_FONT
                if _G.CombatTextFont and _G.CombatTextFont.SetFont then
                    pcall(_G.CombatTextFont.SetFont, _G.CombatTextFont, F._DEFAULT_DAMAGE_FONT, 64, "")
                end
            end
            return true, true
        end
        local spec = F.DAMAGE_FONTS[key] or F.DAMAGE_FONTS.youshe
        if not IsFontAssetReady(spec.path) then
            return false, false
        end
        _G.DAMAGE_TEXT_FONT = spec.path
        if _G.CombatTextFont and _G.CombatTextFont.SetFont then
            pcall(_G.CombatTextFont.SetFont, _G.CombatTextFont, spec.path, 64, "")
        end
        return true, true
    end
end

----------------------------------------------------------------------
--  登录聊天横幅静音（零框体 hooksecurefunc 污染；支持 /kk loginlog 回看）
----------------------------------------------------------------------
do
    local suppressed = {}
    local suppressedSet = {}
    local MAX_LOG = 60
    local WINDOW_SEC = 25
    local active = true
    local enteredAt = nil
    local sweeping = false

    local KEEP_LINK_PATTERNS = {
        "|hplayer:", "|hbnplayer:", "|hchannel:", "|hclubticket:",
        "|hbuggrabber:", "|hitem:", "|hspell:", "|hquest:", "|hachievement:",
    }

    local KEEP_KEYWORDS = {
        "kkowoui", "daylight", "buggrabber", "bugsack",
        "bug in your soup", "there's a bug", "lua error", "error:",
        "taint", "stack", "报错", "错误", "异常", "失败", "捕获", "污染", "警告",
    }

    local ADDON_BANNER_KEYWORDS = {
        "polestar", "极星", "questie", "bigwigs", "littlewigs",
        "dungeonsforever", "无限副本手册", "gtfo", "scales", "openmap",
        "foreverfishing", "汉化已启用", "已过期", "out of date", "out-of-date",
        "已加载", "加载成功", "加载完成", " loaded", "type /", "for options",
        "for help", "输入 /",
    }

    local function IsLoginQuietEnabled()
        local sv = _G.kkowoUIDB or _G.KkowoUIDB
        local cb = type(sv) == "table" and type(sv.modules) == "table" and sv.modules.channelBar
        if type(cb) == "table" and cb.loginQuiet == false then
            return false
        end
        return true
    end

    local function StripEscapes(s)
        local out = s:gsub("|c%x%x%x%x%x%x%x%x", "")
        out = out:gsub("|cn[^:]+:", "")
        out = out:gsub("|r", "")
        out = out:gsub("|T.-|t", "")
        out = out:gsub("|A.-|a", "")
        out = out:gsub("^%s+", ""):gsub("%s+$", "")
        return out
    end

    local function RecordSuppressed(clean)
        if clean == "" or suppressedSet[clean] or #suppressed >= MAX_LOG then return end
        suppressedSet[clean] = true
        suppressed[#suppressed + 1] = clean
    end

    local function ShouldSuppressLine(msg, _, _, _, lineID, _, _, event)
        local plain = F.PlainString(msg, nil)
        if not plain or plain == "" then return false end
        if (F.PlainNumber(lineID, 0) or 0) > 0 then return false end
        local evPlain = F.PlainString(event, nil)
        if evPlain and evPlain:sub(1, 9) == "CHAT_MSG_" then return false end
        local rawLower = plain:lower()
        for i = 1, #KEEP_LINK_PATTERNS do
            if rawLower:find(KEEP_LINK_PATTERNS[i], 1, true) then return false end
        end
        local clean = StripEscapes(plain)
        if clean == "" then return false end
        local low = clean:lower()
        for i = 1, #KEEP_KEYWORDS do
            if low:find(KEEP_KEYWORDS[i], 1, true) then return false end
        end
        for i = 1, #ADDON_BANNER_KEYWORDS do
            if low:find(ADDON_BANNER_KEYWORDS[i], 1, true) then
                RecordSuppressed(clean)
                return true
            end
        end
        return false
    end

    function F.ShouldSuppressLoginChatLine(text, info)
        if not active or not IsLoginQuietEnabled() then return false end
        if enteredAt and (GetTime() - enteredAt) > WINDOW_SEC then
            active = false
            return false
        end
        if type(info) == "table" and type(info.event) == "string" and info.event:sub(1, 9) == "CHAT_MSG_" then
            return false
        end
        return ShouldSuppressLine(text)
    end

    local function SweepNow()
        if sweeping or not active or not IsLoginQuietEnabled() then return end
        if enteredAt and (GetTime() - enteredAt) > WINDOW_SEC then
            active = false
            return
        end
        sweeping = true
        local cf = _G.ChatFrame1
        if cf and cf.RemoveMessagesByPredicate then
            pcall(cf.RemoveMessagesByPredicate, cf, ShouldSuppressLine)
        end
        sweeping = false
    end

    function F.SweepLoginChatBanners()
        SweepNow()
    end

    function F.DumpSuppressedLoginMsgs()
        if #suppressed == 0 then
            F.Print("本次登录未隐藏任何插件提示。")
            return
        end
        F.Print("本次登录隐藏 " .. tostring(#suppressed) .. " 条插件提示：")
        for i = 1, #suppressed do
            _G.print("  |cff888888" .. tostring(i) .. ".|r " .. suppressed[i])
        end
    end

    local qf = CreateFrame("Frame")
    qf:RegisterEvent("PLAYER_LOGIN")
    qf:RegisterEvent("PLAYER_ENTERING_WORLD")
    qf:SetScript("OnEvent", function(self, event)
        if not IsLoginQuietEnabled() then
            active = false
            self:UnregisterAllEvents()
            return
        end
        if event == "PLAYER_LOGIN" then
            SweepNow()
        elseif event == "PLAYER_ENTERING_WORLD" then
            self:UnregisterEvent("PLAYER_ENTERING_WORLD")
            self:UnregisterEvent("PLAYER_LOGIN")
            enteredAt = GetTime()
            for _, delay in ipairs({ 0.2, 1.0, 3.0, 8.0, 16.0 }) do
                C_Timer.After(delay, SweepNow)
            end
            C_Timer.After(WINDOW_SEC + 0.5, function()
                active = false
            end)
        end
    end)
end
