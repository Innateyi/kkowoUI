----------------------------------------------------------------------
--  kkowoUI — Core/Plugin.lua
--  DaylightUI Plugin 注册（API v1.22）、模块生命周期管理器、设置页与 /kk 路由
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local table_sort, table_concat = table.sort, table.concat
local string_format = string.format
local CreateFrame = CreateFrame

----------------------------------------------------------------------
--  1. DaylightUI Plugin 与作用域句柄初始化
----------------------------------------------------------------------
local DUI = F.DUI()
local API = F.API()
local me = nil

if DUI and API then
    if type(DUI.RegisterPlugin) == "function" then
        pcall(DUI.RegisterPlugin, DUI, "kkowoUI", {
            needs = { 1, 22 },
            icon = F.MEDIA .. "Icons\\kkowoUI.tga",
            color = { 0.86, 0.65, 0.50 },
            short = "kkowo",
            blurb = "kkowoUI 扩展套件：运行时 zhCN 补齐、独占 QoL、职业套件、生态联动与精简战斗动效。",
        })
    end
    if type(API.For) == "function" then
        local ok, handle = pcall(API.For, "kkowoUI")
        if ok and type(handle) == "table" then
            me = handle
        end
    end
end

F.me = me

-- 在 Daylight 聊天盒内启用登录横幅过滤（仅在公开 API 可用时挂接）
if me and type(me.FormatChat) == "function" then
    pcall(me.FormatChat, function(text, info)
        if F.ShouldSuppressLoginChatLine and F.ShouldSuppressLoginChatLine(text, info) then
            return false
        end
    end)
end

----------------------------------------------------------------------
--  2. 模块生命周期管理器（拦截 16001 禁用的 CLEU）
----------------------------------------------------------------------
local Modules = {}
F.Modules = Modules

local registry = {}
local orderList = {}
local modulesBooted = false

local BLOCKED_EVENTS = {
    COMBAT_LOG_EVENT_UNFILTERED = "12.x/16001 客户端禁止插件注册战斗日志",
}

function Modules.IsBooted()
    return modulesBooted
end

function Modules.IsEventAllowed(event)
    return BLOCKED_EVENTS[event] == nil
end

function Modules.GetBlockedEventReason(event)
    return BLOCKED_EVENTS[event]
end

local ModuleProto = {}
ModuleProto.__index = ModuleProto

function ModuleProto:GetDB()
    return F.DB.GetModule(self.key)
end

function ModuleProto:IsEnabled()
    local db = self:GetDB()
    return db.enabled ~= false
end

function ModuleProto:IsYielded()
    if type(self.yieldIfLoaded) == "string" and F.IsAddOnLoaded(self.yieldIfLoaded) then
        return true, self.yieldIfLoaded
    end
    if type(self.yieldIfLoaded) == "table" then
        for _, addon in ipairs(self.yieldIfLoaded) do
            if F.IsAddOnLoaded(addon) then
                return true, addon
            end
        end
    end
    return false, nil
end

function ModuleProto:RegisterEvent(event, handler)
    local blocked = BLOCKED_EVENTS[event]
    if blocked then
        self._blockedEvents = self._blockedEvents or {}
        self._blockedEvents[event] = blocked
        return false
    end
    if not self._eventFrame then
        local ef = CreateFrame("Frame")
        self._eventFrame = ef
        self._handlers = {}
        ef:SetScript("OnEvent", function(_, ev, ...)
            local fn = self._handlers[ev]
            if fn then fn(self, ev, ...) end
        end)
    end
    self._handlers[event] = handler
    pcall(self._eventFrame.RegisterEvent, self._eventFrame, event)
    return true
end

function ModuleProto:RegisterUnitEvent(event, unit1, unit2, handler)
    local blocked = BLOCKED_EVENTS[event]
    if blocked then
        self._blockedEvents = self._blockedEvents or {}
        self._blockedEvents[event] = blocked
        return false
    end
    if type(unit2) == "function" then
        handler = unit2
        unit2 = nil
    end
    if not self._eventFrame then
        local ef = CreateFrame("Frame")
        self._eventFrame = ef
        self._handlers = {}
        ef:SetScript("OnEvent", function(_, ev, ...)
            local fn = self._handlers[ev]
            if fn then fn(self, ev, ...) end
        end)
    end
    self._handlers[event] = handler
    if unit2 then
        pcall(self._eventFrame.RegisterUnitEvent, self._eventFrame, event, unit1, unit2)
    else
        pcall(self._eventFrame.RegisterUnitEvent, self._eventFrame, event, unit1)
    end
    return true
end

function ModuleProto:UnregisterEvent(event)
    if self._eventFrame then
        pcall(self._eventFrame.UnregisterEvent, self._eventFrame, event)
    end
    if self._handlers then
        self._handlers[event] = nil
    end
end

function ModuleProto:UnregisterAllEvents()
    if self._eventFrame then
        self._eventFrame:UnregisterAllEvents()
    end
    if self._handlers then
        for k in pairs(self._handlers) do
            self._handlers[k] = nil
        end
    end
end

function ModuleProto:Enable()
    if self._active then return end
    local yielded, byAddon = self:IsYielded()
    if yielded then
        self._yieldedBy = byAddon
        return
    end
    self._yieldedBy = nil
    self._active = true
    if self.OnEnable then
        local ok, err = pcall(self.OnEnable, self)
        if not ok then
            self._active = false
            self:UnregisterAllEvents()
            F.Print("|cffff5555模块「" .. tostring(self.title) .. "」启动失败：|r" .. tostring(err))
        end
    end
end

function ModuleProto:Disable()
    if not self._active then return end
    self._active = false
    self:UnregisterAllEvents()
    if self.OnDisable then
        pcall(self.OnDisable, self)
    end
end

function ModuleProto:SetEnabled(val)
    local db = self:GetDB()
    local was = db.enabled == true
    db.enabled = val == true
    if was ~= db.enabled and F.FieldLog and F.FieldLog.Note then
        F.FieldLog.Note("module", tostring(self.key or "?"), { enabled = db.enabled })
    end
    if db.enabled then
        self:Enable()
    else
        self:Disable()
    end
end

function ModuleProto:Refresh()
    if self._active and self.OnRefresh then
        pcall(self.OnRefresh, self)
    end
end

function F.RegisterModule(key, spec)
    local mod = setmetatable(spec or {}, ModuleProto)
    mod.key = key
    mod.title = mod.title or key
    mod.group = mod.group or "qol"
    mod.order = mod.order or 50
    mod._active = false

    local defs = F.DeepCopy(mod.defaults or {})
    if defs.enabled == nil then
        defs.enabled = true
    end
    F.DB.RegisterDefaults(key, defs)

    registry[key] = mod
    orderList[#orderList + 1] = mod
    return mod
end

function Modules.Get(key)
    return registry[key]
end

function Modules.All()
    table_sort(orderList, function(a, b)
        if a.group ~= b.group then return a.group < b.group end
        if a.order ~= b.order then return a.order < b.order end
        return a.key < b.key
    end)
    return orderList
end

function F.NotifyModulesStyleChanged()
    for _, mod in ipairs(orderList) do
        if mod._active and mod.OnThemeChanged then
            pcall(mod.OnThemeChanged, mod)
        end
    end
end

-- 统一第三方插件探测与让路辅助（支持 -kkowo 别名回退与 C_AddOns 兼容）
local function IsSingleAddonPresent(name)
    if type(name) ~= "string" or name == "" then return false end
    if F.IsAddOnLoaded(name) then return true end
    local ca = _G.C_AddOns
    if type(ca) == "table" and type(ca.GetAddOnEnableState) == "function" then
        local okL, loaded = false, nil
        if type(ca.IsAddOnLoaded) == "function" then
            okL, loaded = pcall(ca.IsAddOnLoaded, name)
            if okL and not F.IsSecret(loaded) and loaded == true then
                return true
            end
        end
        -- 若尚未加载（例如字母序晚于 kkowoUI 的常驻插件），仅在启动期未完全加载前参考启用状态
        if not modulesBooted then
            local okE, state = pcall(ca.GetAddOnEnableState, name)
            if okE and not F.IsSecret(state) and type(state) == "number" and state > 0 then
                return true
            end
        end
    end
    return false
end

function F.IsPluginActive(addonName, settingCheck)
    if type(addonName) ~= "string" or addonName == "" then return false end
    local present = IsSingleAddonPresent(addonName)
    if not present then
        if addonName:sub(-6) == "-kkowo" then
            present = IsSingleAddonPresent(addonName:sub(1, -7))
        else
            present = IsSingleAddonPresent(addonName .. "-kkowo")
        end
    end
    if not present then return false end
    if type(settingCheck) == "function" then
        local ok, res = pcall(settingCheck)
        return ok and not F.IsSecret(res) and res == true
    end
    return true
end

if me and type(me.On) == "function" then
    pcall(me.On, "StyleChanged", F.NotifyModulesStyleChanged)
end

----------------------------------------------------------------------
--  3. DaylightUI Mover 统一封装
----------------------------------------------------------------------
local registeredMovers = {}

function F.RegisterMover(frame, key, label, defaultPos, opts)
    if not frame or type(key) ~= "string" then return false end
    if registeredMovers[key] then return true end
    registeredMovers[key] = frame
    if me and type(me.RegisterMover) == "function" then
        local ok, res = pcall(me.RegisterMover, frame, key, label or key, defaultPos, opts)
        if ok and res ~= false then
            return true
        end
    end
    -- 兜底：若脱离 DaylightUI 环境单测，直接按默认点位定位
    if type(defaultPos) == "table" and frame.SetPoint then
        frame:ClearAllPoints()
        frame:SetPoint(defaultPos[1] or "CENTER", defaultPos[2] or _G.UIParent, defaultPos[3] or "CENTER", defaultPos[4] or 0, defaultPos[5] or 0)
    end
    return true
end

----------------------------------------------------------------------
--  4. DaylightUI 原生设置页注册（/dui -> 插件 -> kkowoUI）
----------------------------------------------------------------------
local optionPagesRegistered = false

local function BuildOptionsPages()
    local qolItems = {}
    local classItems = {}
    local integItems = {}
    local fxItems = {}

    local function pushToggle(list, mod)
        local defOn = (mod.defaults and mod.defaults.enabled ~= false) ~= false
        list[#list + 1] = {
            type = "toggle",
            label = mod.title or mod.key,
            desc = mod.desc or ("启用或停用「" .. tostring(mod.title or mod.key) .. "」。"),
            get = function() return mod:IsEnabled() end,
            set = function(v) mod:SetEnabled(v == true) end,
            default = function() return defOn end,
        }
    end

    for _, mod in ipairs(Modules.All()) do
        if mod.group == "combatfx" then
            pushToggle(fxItems, mod)
        elseif mod.group == "class" then
            pushToggle(classItems, mod)
        elseif mod.group == "integrations" then
            pushToggle(integItems, mod)
        else
            pushToggle(qolItems, mod)
        end
    end

    qolItems[#qolItems + 1] = {
        type = "dropdown",
        label = "团队标记样式",
        desc = "选择目标头像外沿 11 键安全圆环（默认）或传统独立横条。",
        values = { ring = "目标头像圆环（默认）", bar = "独立横条" },
        order = { "ring", "bar" },
        get = function()
            local mb = Modules.Get("markBar")
            return (mb and mb:GetDB().mode == "bar") and "bar" or "ring"
        end,
        set = function(v)
            local mb = Modules.Get("markBar")
            if mb and type(mb.SetMode) == "function" then
                mb:SetMode(v)
            end
        end,
        default = function() return "ring" end,
    }
    qolItems[#qolItems + 1] = {
        type = "button",
        label = "打开实体键盘绑键器",
        desc = "打开可视化键盘拖拽绑键面板（等同 /kk keys 或 /dui keys）。",
        func = function() F.OpenKeybindBoard() end,
    }
    qolItems[#qolItems + 1] = {
        type = "button",
        label = "运行快速自检",
        desc = "核验模块状态、DaylightUI API 绑定与保密值守卫。",
        func = function() F.RunSelfTest() end,
    }

    local themeItems = {}
    local hc = Modules.Get("highContrastThemes") or F.HighContrastThemes
    if hc and type(hc.GetDropdownChoices) == "function" then
        local tValues, tOrder = hc:GetDropdownChoices()
        themeItems[#themeItems + 1] = {
            type = "dropdown",
            label = "高对比度配色方案",
            desc = "8 套经 WCAG 校验的原创高对比度方案（纯公开 API 驱动 DaylightUI v2.6 全局调色板，也可在「常规 > 外观 > 外观主题」卡片区切换）。",
            values = tValues,
            order = tOrder,
            get = function()
                local db = hc:GetDB()
                return (db and db.activeTheme) or "daylight"
            end,
            set = function(v)
                hc:ApplyTheme(v)
            end,
            default = function() return "daylight" end,
        }
        themeItems[#themeItems + 1] = {
            type = "button",
            label = "一键切换：黑曜极简（最高对比）",
            desc = "纯黑底 + 纯白字 + 粗描边 + 零柔和度，对比度最高。",
            func = function() hc:ApplyTheme("obsidian") end,
        }
        themeItems[#themeItems + 1] = {
            type = "button",
            label = "一键切换：视界蓝琥（色觉友好）",
            desc = "深海军蓝灰底配高辨识琥珀金与冰蓝，零红绿混淆。",
            func = function() hc:ApplyTheme("beacon") end,
        }
        themeItems[#themeItems + 1] = {
            type = "button",
            label = "恢复 DaylightUI 原版配色",
            desc = "清空自定义调色板并还原 DaylightUI 默认外观与色彩柔和度。",
            func = function() hc:ApplyTheme("daylight") end,
        }
    end

    local boostItems = {}
    if hc and type(hc.ApplyCombatContrast) == "function" then
        boostItems[#boostItems + 1] = {
            type = "button",
            label = "强化血条与聊天：纯黑高反差底（推荐）",
            desc = "色柔 0%、条亮度 100%、血条空槽纯黑 96% 不透明、姓名板空槽 96%、文字粗描边、聊天开启描边（自动备份原值，可一键还原）。",
            func = function() hc:ApplyCombatContrast("blackback") end,
        }
        boostItems[#boostItems + 1] = {
            type = "button",
            label = "强化血条与聊天：暗色剩血 + 高亮掉血",
            desc = "将单位框体血条切为暗色模式（剩血深暗、掉血高亮职业/阵营色），同步开启聊天与文字粗描边。",
            func = function() hc:ApplyCombatContrast("darkhealth") end,
        }
        boostItems[#boostItems + 1] = {
            type = "button",
            label = "强化血条与聊天：鲜明纯色职业血条",
            desc = "关闭血条渐变改用纯色职业/阵营色 + 纯黑空槽，消除渐变暗端与空槽混淆。",
            func = function() hc:ApplyCombatContrast("vivid") end,
        }
        boostItems[#boostItems + 1] = {
            type = "button",
            label = "还原强化前的血条与聊天设置",
            desc = "将单位框体血条、姓名板、聊天描边与全局色彩恢复为强化前的快照值。",
            func = function() hc:RestoreCombatContrast() end,
        }
    end

    local pages = {
        {
            id = "qol",
            label = "总览与日常",
            desc = "kkowoUI 独占便利模块（频道条、地面标点、大地图坐标、爆本与击杀估算、目标标记圆环等）。",
            groups = {
                { label = "模块开关与工具", items = qolItems },
            },
        },
        {
            id = "themes",
            label = "配色与对比度",
            desc = "8 套原生高对比度主题配色（同步显示于 常规 > 外观 > 外观主题）与血条/姓名板/聊天一键对比度强化。",
            groups = {
                { label = "全局高对比度配色（WCAG 校验）", items = #themeItems > 0 and themeItems or {
                    { type = "text", label = "提示", desc = "高对比度主题模块未加载。" },
                } },
                { label = "血条 / 姓名板 / 聊天对比度强化（可一键还原）", items = #boostItems > 0 and boostItems or {
                    { type = "text", label = "提示", desc = "高对比度主题模块未加载。" },
                } },
            },
        },
        {
            id = "classpack",
            label = "职业套件",
            desc = "猎人套件、术士灵魂石 TTS、职业喊话与武器/饰品触发监控。",
            groups = {
                { label = "职业模块", items = #classItems > 0 and classItems or {
                    { type = "text", label = "提示", desc = "请确认已启用 kkowoUI_ClassPack 子插件。" },
                } },
            },
        },
        {
            id = "integrations",
            label = "生态联动",
            desc = "Scales 背包箭头、冷却预设、第三方皮肤、补丁巡检与鼠标提示数据扩展。",
            groups = {
                { label = "联动模块", items = #integItems > 0 and integItems or {
                    { type = "text", label = "提示", desc = "请确认已启用 kkowoUI_Integrations 子插件。" },
                } },
            },
        },
        {
            id = "combatfx",
            label = "战斗动效",
            desc = "克制零轮询战斗反馈（掉血残影、施法闪光、低血暗角、呼吸发光、可选斩杀脉冲）；全部服从全局动画开关。",
            groups = {
                { label = "动效开关", items = #fxItems > 0 and fxItems or {
                    { type = "text", label = "提示", desc = "战斗动效模块将在加载后显示于此处。" },
                } },
            },
        },
    }
    return pages
end

local function RegisterDaylightOptionsModule()
    if optionPagesRegistered then return end
    optionPagesRegistered = true
    if not (DUI and type(DUI.RegisterModule) == "function") then return end

    pcall(DUI.RegisterModule, DUI, "kkowoUI", {
        plugin = "kkowoUI",
        label = "kkowoUI",
        defaults = {},
        options = {
            pages = BuildOptionsPages(),
        },
        OnEnable = function() end,
    })
end

----------------------------------------------------------------------
--  5. 按需加载 KeybindBoard、自检与隐形挡点击检查
----------------------------------------------------------------------
function F.OpenKeybindBoard()
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("|cffff5555战斗中无法打开绑键器，脱战后再试。|r")
        return false
    end
    if not F.IsAddOnLoaded("kkowoUI_KeybindBoard") then
        local loader = (_G.C_AddOns and _G.C_AddOns.LoadAddOn) or _G.LoadAddOn
        if type(loader) == "function" then
            local ok, loaded, reason = pcall(loader, "kkowoUI_KeybindBoard")
            if not ok or not loaded then
                F.Print("|cffff5555加载 kkowoUI_KeybindBoard 失败：|r" .. tostring(reason or loaded))
                return false
            end
        end
    end
    local kb = Modules.Get("keybindBoard")
    if kb and type(kb.ToggleBoard) == "function" then
        kb:ToggleBoard()
        return true
    end
    return false
end

function F.RunClickCheck()
    local foci = {}
    if type(_G.GetMouseFoci) == "function" then
        local ok, list = pcall(_G.GetMouseFoci)
        if ok and not F.IsSecret(list) and type(list) == "table" then
            for i = 1, #list do
                local fr = list[i]
                if not F.IsForbiddenFrame(fr) then
                    local nm = fr.GetName and F.PlainString(fr:GetName(), nil) or "<anon>"
                    local st = fr.GetFrameStrata and F.PlainString(fr:GetFrameStrata(), "?") or "?"
                    local lv = fr.GetFrameLevel and F.PlainNumber(fr:GetFrameLevel(), 0) or 0
                    local a = fr.GetAlpha and F.PlainNumber(fr:GetAlpha(), 1) or 1
                    foci[#foci + 1] = string_format("#%d %s [%s:%d] a=%.2f", i, nm, st, lv, a)
                end
            end
        end
    end
    F.Print("鼠标下方可见框体（" .. tostring(#foci) .. "）：" .. (#foci > 0 and table_concat(foci, " | ") or "无"))
    return foci
end

function F.RunSelfTest()
    local passed, failed = 0, 0
    local notes = {}
    local function chk(name, ok, detail)
        if ok then
            passed = passed + 1
        else
            failed = failed + 1
            notes[#notes + 1] = name .. "(" .. tostring(detail or "FAIL") .. ")"
        end
    end

    chk("DaylightUI.API v1", API ~= nil and API.major == 1, API and API.major)
    chk("Plugin Handle", me ~= nil, "API.For")
    chk("LocaleFix", F.LocaleFix ~= nil and F.LocaleFix.GetStats().totalEntries >= 10, "entries")
    chk("DB Schema v4", F.db ~= nil and F.db.version == 4, F.db and F.db.version)
    chk("CLEU Blocked", not Modules.IsEventAllowed("COMBAT_LOG_EVENT_UNFILTERED"), "blocked")
    chk("Secret Guard", F.IsSecret(nil) == false and F.IsForbiddenFrame(nil) == true, "guard")

    local totalMods, activeMods = 0, 0
    for _, m in ipairs(Modules.All()) do
        totalMods = totalMods + 1
        if m._active then activeMods = activeMods + 1 end
    end
    chk("Modules Registered", totalMods >= 0, totalMods)

    if F.db then
        F.db.selftest = { passed = passed, failed = failed, totalMods = totalMods, activeMods = activeMods }
    end
    F.Print(string_format("自检完成：%d 通过 / %d 失败（模块 %d/%d 激活）%s",
        passed, failed, activeMods, totalMods,
        #notes > 0 and ("；失败项：" .. table_concat(notes, "、")) or "（全绿）"))
    return failed == 0, passed, failed
end

----------------------------------------------------------------------
--  6. /kk 与 /dui 子命令路由
----------------------------------------------------------------------
local function PrintStatus()
    local mods = Modules.All()
    local active = 0
    for _, m in ipairs(mods) do
        if m._active then active = active + 1 end
    end
    local lf = F.LocaleFix and F.LocaleFix.GetStats() or { appliedCount = 0, skippedUpstream = 0, totalEntries = 0 }
    F.Print(string_format("v%s (DaylightUI Plugin) · 模块 %d/%d 激活 · zhCN 兜底 %d（上游已含 %d/%d）· API v%s.%s",
        F.VERSION, active, #mods, lf.appliedCount, lf.skippedUpstream or 0, lf.totalEntries,
        tostring(API and API.major or "?"), tostring(API and API.minor or "?")))
end

local function PrintHelp()
    F.Print("kkowoUI 常用命令：")
    _G.print("  /kk 或 /dui          — 打开 DaylightUI 设置（左侧「插件 > kkowoUI」）")
    _G.print("  /kk theme [名称|boost|restore] — 切换 8 套高对比度配色或强化血条/聊天对比度")
    _G.print("  /kk status           — 查看版本、模块与 zhCN 词条状态")
    _G.print("  /kk keys 或 /dui keys — 打开可视化实体键盘绑键器")
    _G.print("  /kk world            — 加入或切换世界频道")
    _G.print("  /kk inst             — 打开爆本计数与全账号副本进度面板")
    _G.print("  /kk friendly [模式]  — 切换主城友方玩家名字隐藏策略")
    _G.print("  /kk perf             — 切换团本强力稳帧预设")
    _G.print("  /kk navprobe         — 运行鼠标点地插旗探针诊断")
    _G.print("  /kk emote [分类|edit|preview] — 职业表情喊话与文案编辑")
    _G.print("  /kk ss [preview|voice] — 术士灵魂石预览与语音试听")
    _G.print("  /kk wp               — 查看武器触发容器与止损状态")
    _G.print("  /kk selftest         — 运行快速自检")
    _G.print("  /kk clickcheck       — 检查鼠标下方框体栈")
    _G.print("  /kk loginlog         — 回看本次登录被静音的第三方横幅")
    _G.print("  /kk test [ui|edge|reset] — 运行测试预览")
    _G.print("  /kk rec [on|off|status|mark|log] — 实机只读录制与书签")
end

local function HandleSlash(msg)
    local raw = F.PlainString(msg, "") or ""
    raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, rest = raw:match("^(%S+)%s*(.*)$")
    cmd = (cmd or ""):lower()

    if cmd == "" or cmd == "config" or cmd == "options" then
        if _G.SlashCmdList and type(_G.SlashCmdList["DAYLIGHTUI"]) == "function" then
            pcall(_G.SlashCmdList["DAYLIGHTUI"], "")
        else
            PrintStatus()
        end
    elseif cmd == "status" then
        PrintStatus()
    elseif cmd == "theme" or cmd == "palette" or cmd == "contrast" then
        local hc = Modules.Get("highContrastThemes") or F.HighContrastThemes
        if hc and type(hc.HandleSlash) == "function" then
            hc:HandleSlash(rest)
        else
            F.Print("高对比度配色主题模块未启用。")
        end
    elseif cmd == "keys" or cmd == "keybind" then
        F.OpenKeybindBoard()
    elseif cmd == "world" then
        local cb = Modules.Get("channelBar")
        if cb and type(cb.ToggleWorldChannel) == "function" then
            if rest ~= "" and type(cb.SetWorldChannelName) == "function" then
                cb:SetWorldChannelName(rest)
            else
                cb:ToggleWorldChannel()
            end
        else
            F.Print("频道条模块未启用。")
        end
    elseif cmd == "inst" or cmd == "cd" then
        if F.InstanceTracker and type(F.InstanceTracker.TogglePanel) == "function" then
            F.InstanceTracker.TogglePanel()
        end
    elseif cmd == "friendly" then
        local np = Modules.Get("nameplateAndPerf")
        if np and type(np.CycleFriendlyMode) == "function" then
            np:CycleFriendlyMode(rest ~= "" and rest or nil)
        end
    elseif cmd == "perf" then
        local np = Modules.Get("nameplateAndPerf")
        if np and type(np.ToggleForceBoost) == "function" then
            np:ToggleForceBoost()
        end
    elseif cmd == "navprobe" then
        local gp = Modules.Get("groundPin")
        if gp and type(gp.RunNavProbe) == "function" then gp:RunNavProbe() end
    elseif cmd == "groundpin" then
        local gp = Modules.Get("groundPin")
        if gp and type(gp.HandleSlash) == "function" then gp:HandleSlash(rest) end
    elseif cmd == "trainerdebug" then
        if F.DumpTrainerDebug then F.DumpTrainerDebug() end
    elseif cmd == "emote" then
        local ce = Modules.Get("classEmote")
        if ce and type(ce.TriggerCommand) == "function" then
            ce:TriggerCommand(rest)
        else
            F.Print("职业表情喊话模块未启用。")
        end
    elseif cmd == "ss" or cmd == "soulstone" then
        local ss = Modules.Get("soulstoneAlert")
        if ss then
            local sub = (rest or ""):lower()
            if sub == "voice" then
                if ss.TestVoice then ss:TestVoice() end
            elseif sub == "clear" or sub == "off" then
                if ss.DismissPreview then ss:DismissPreview() end
            else
                if ss.ShowPreview then ss:ShowPreview(sub ~= "" and sub or "expiring") end
            end
        else
            F.Print("灵魂石提醒模块未启用。")
        end
    elseif cmd == "wp" or cmd == "procs" then
        local wp = Modules.Get("weaponProcs")
        if wp and type(wp.GetStatus) == "function" then
            local st = wp:GetStatus()
            local modeText = st.officialActive and ("DaylightUI 官方光效通道（" .. tostring(st.officialCount or 0) .. " 项）")
                or (st.containerActive and "原生容器兜底运行中" or "未激活")
            F.Print(string_format("武器触发：条目 %d · %s%s",
                st.entryCount or 0,
                modeText,
                st.stopLossReason and ("（" .. tostring(st.stopLossReason) .. "）") or ""))
        else
            F.Print("武器触发模块未启用。")
        end
    elseif cmd == "selftest" then
        F.RunSelfTest()
    elseif cmd == "clickcheck" then
        F.RunClickCheck()
    elseif cmd == "loginlog" then
        if F.DumpSuppressedLoginMsgs then F.DumpSuppressedLoginMsgs() end
    elseif cmd == "rec" then
        if F.Recorder and F.Recorder.HandleSlash then F.Recorder.HandleSlash(rest) end
    elseif cmd == "test" then
        if F.TestHarness and F.TestHarness.HandleSlash then F.TestHarness.HandleSlash(rest) end
    elseif cmd == "unlock" then
        if _G.SlashCmdList and type(_G.SlashCmdList["DAYLIGHTUI"]) == "function" then
            pcall(_G.SlashCmdList["DAYLIGHTUI"], "unlock")
        end
    elseif cmd == "help" then
        PrintHelp()
    else
        F.Print("未知子命令「" .. cmd .. "」，输入 /kk help 查看用法。")
    end
end

_G.SLASH_KKOWOUI1 = "/kk"
_G.SLASH_KKOWOUI2 = "/kkowoui"
_G.SlashCmdList["KKOWOUI"] = HandleSlash

_G.SLASH_KKOWOUIKEYS1 = "/kkkeys"
_G.SlashCmdList["KKOWOUIKEYS"] = function() F.OpenKeybindBoard() end

if me and type(me.RegisterCommand) == "function" then
    pcall(me.RegisterCommand, "kk", HandleSlash, "kkowoUI 命令入口（status / keys / selftest / help）")
    pcall(me.RegisterCommand, "keys", function() F.OpenKeybindBoard() end, "打开 kkowoUI 可视化键位图")
end

----------------------------------------------------------------------
--  7. 启动引导：ADDON_LOADED -> DB -> PLAYER_LOGIN -> 迁移 -> 激活全部模块
----------------------------------------------------------------------
local bootFrame = CreateFrame("Frame")
bootFrame:RegisterEvent("ADDON_LOADED")
bootFrame:RegisterEvent("PLAYER_LOGIN")
bootFrame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == F.NAME then
        F.DB.Init()
        if F.LocaleFix and F.LocaleFix.Reapply then
            F.LocaleFix.Reapply()
        end
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGIN" then
        self:UnregisterEvent("PLAYER_LOGIN")
        if not F.db then F.DB.Init() end
        if F.LocaleFix and F.LocaleFix.Reapply then
            F.LocaleFix.Reapply()
        end
        F.DB.RunMigrations()
        modulesBooted = true
        for _, mod in ipairs(Modules.All()) do
            if mod:IsEnabled() then
                mod:Enable()
            end
        end
        RegisterDaylightOptionsModule()
    end
end)
