----------------------------------------------------------------------
--  kkowoUI — Core/OptionsProxy.lua
--  极轻量配置入口代理（常驻）：
--    • 启动时向 EllesmereUI 注册 6 个顶层侧边栏菜单（24 页，44 模块全覆盖）
--    • 真正点击菜单页或输入 /kk 时按需加载 kkowoUI_Options (LoadOnDemand: 1)
--    • 输入 /kkkeys 时按需加载 kkowoUI_KeybindBoard (LoadOnDemand: 1)
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local ipairs, pairs, pcall, tostring, type = ipairs, pairs, pcall, tostring, type
local CreateFrame = CreateFrame

local function LoadLoD(addonName)
    if F.IsAddOnLoaded(addonName) then
        return true
    end
    local loader = (_G.C_AddOns and _G.C_AddOns.LoadAddOn) or _G.LoadAddOn
    if type(loader) ~= "function" then
        return false
    end
    local ok, loaded, reason = pcall(loader, addonName)
    if ok and loaded then
        return true
    end
    F.Print("|cffff5555无法加载 " .. addonName .. "：|r" .. tostring(reason or loaded or "未知原因") .. "，请在插件列表确认已启用。")
    return false
end

function F.EnsureOptionsLoaded()
    if type(F._OptionsUI) == "table" then
        return F._OptionsUI
    end
    if LoadLoD("kkowoUI_Options") and type(F._OptionsUI) == "table" then
        return F._OptionsUI
    end
    return nil
end

function F.EnsureKeybindBoardLoaded()
    local kb = F.Modules.Get("keybindBoard")
    if kb then return kb end
    if LoadLoD("kkowoUI_KeybindBoard") then
        return F.Modules.Get("keybindBoard")
    end
    return nil
end

F.OPTION_GROUPS = {
    {
        key   = "ControlHub",
        title = "总控",
        desc  = "快捷入口、综合体检、一键瘦身与诊断工具。",
        pages = { "快捷入口", "体检与守卫", "瘦身与高级" },
        isHub = true,
    },
    {
        key   = "Appearance",
        title = "界面外观",
        desc  = "主题圆角、提示框、系统栏、伤害统计、人物拍卖与窗口沉浸。",
        pages = { "主题与圆角", "提示框", "系统栏与统计", "人物与拍卖", "窗口与沉浸" },
        pageMap = {
            ["主题与圆角"]   = { "modernChrome:theme", "motionFX", "auraBarSkin" },
            ["提示框"]       = { "tooltipStyle" },
            ["系统栏与统计"] = { "systemBar", "damageMeterSkin" },
            ["人物与拍卖"]   = { "modernChrome:character", "gearList", "auctionSkin" },
            ["窗口与沉浸"]   = { "immersiveHUD", "perfAutoTier", "extraFrameMover", "keybindBoard" },
        },
    },
    {
        key   = "CombatHUD",
        title = "战斗 HUD",
        desc  = "双翼与目标、施法与挥砍、动作条、姓名板、标记与冷却预设。",
        pages = { "双翼与目标", "施法与挥砍", "动作条与提醒", "姓名板", "标记与标记条" },
        pageMap = {
            ["双翼与目标"]   = { "coreHUD", "lowHealthAlert" },
            ["施法与挥砍"]   = { "castbarMotion", "swingTimerMotion" },
            ["动作条与提醒"] = { "actionBarMotion", "combatAlert", "cdPresets", "buffReminder" },
            ["姓名板"]       = { "nameplateMotion", "nameplateSmart", "euiRuntimeFixes" },
            ["标记与标记条"] = { "markBar" },
        },
    },
    {
        key   = "QuestMap",
        title = "任务与地图",
        desc  = "自动任务、任务条、经验与声望、大地图、导航与采集提醒。",
        pages = { "自动任务与任务条", "经验与声望", "大地图与导航", "采集提醒" },
        pageMap = {
            ["自动任务与任务条"] = { "questAuto", "questBar", "questXP" },
            ["经验与声望"]       = { "xpBar" },
            ["大地图与导航"]     = { "zoneLabels", "waypointAutoTrack", "groundPin", "polestarNav", "modernChrome:map", "worldNames" },
            ["采集提醒"]         = { "nodeReminder" },
        },
    },
    {
        key   = "ChatSocial",
        title = "聊天与社交",
        desc  = "聊天条、气泡、社交与邮件、拾取播报、耐久与坐骑。",
        pages = { "聊天条", "气泡与社交", "拾取与耐久" },
        pageMap = {
            ["聊天条"]     = { "chatBar" },
            ["气泡与社交"] = { "chatBubbles", "socialTools" },
            ["拾取与耐久"] = { "bagUtility", "lootToast", "durability", "instanceTracker", "mountSpeedSwap" },
        },
    },
    {
        key   = "ClassPack",
        title = "职业专属",
        desc  = "术士灵魂石、猎人工具与音效、武器特效与职业表情喊话。",
        pages = { "灵魂石", "猎人专属", "武器特效", "职业表情" },
        pageMap = {
            ["灵魂石"]   = { "soulstoneAlert" },
            ["猎人专属"] = { "spellSounds", "modernChrome:audio", "hunterAmmoAlert", "hunterBeastTooltip" },
            ["武器特效"] = { "weaponProcs" },
            ["职业表情"] = { "classEmote" },
        },
    },
}

local function RegisterWithEUI()
    local EUI = _G.EllesmereUI
    if not (EUI and EUI.RegisterPlugin) then
        return
    end
    local pluginModules = {}
    for _, g in ipairs(F.OPTION_GROUPS) do
        local groupSpec = g
        pluginModules[#pluginModules + 1] = {
            key = groupSpec.key,
            title = groupSpec.title,
            description = groupSpec.desc,
            pages = groupSpec.pages,
            buildPage = function(pageName, parent, yOffset)
                local ui = F.EnsureOptionsLoaded()
                if ui and type(ui.BuildGroupPage) == "function" then
                    return ui.BuildGroupPage(groupSpec, pageName, parent, yOffset)
                end
                return 0
            end,
        }
    end
    EUI.RegisterPlugin(F.NAME, {
        label = "kkowoUI",
        position = "top",
        modules = pluginModules,
    })
end

RegisterWithEUI()

-- ---------------------------------------------------------------------------
-- 跨插件无损虚拟接管（只覆写 EUI 面板呈现层，绝不篡改 EllesmereUIDB 存档）
--   • 被 kkowoUI / ForeverFishing 接管的 EUI 开关在 EUI 面板中显示为关闭且置灰，
--     悬停提示接管来源；一旦关闭 kkowoUI 对应模块（或勾选保留 EUI 原生框体），
--     EUI 面板自动恢复原开关状态与可编辑性。
--   • 绝不禁用 EUI 施法条宿主（kkowoUI 复用其施法引擎）或 EUI 掷点条（ModernChrome 仅做轻量外观美化）。
-- ---------------------------------------------------------------------------
local function IsModActive(key)
    local m = F.Modules and F.Modules.Get and F.Modules.Get(key)
    if not m then return false end
    if m.IsEnabled then return m:IsEnabled() == true end
    return m._active == true
end

local function IsCoreHUDTakingOver()
    if not IsModActive("coreHUD") then return false end
    local m = F.Modules.Get("coreHUD")
    local db = m and m.GetDB and m:GetDB()
    return not (db and db.keepOriginalEUI == true)
end

local function IsDurabilityTakingOverStats()
    if not IsModActive("durability") then return false end
    local m = F.Modules.Get("durability")
    local db = m and m.GetDB and m:GetDB()
    return not (db and db.unifiedPanel == false)
end

local CORE_HUD_TIP = "已由 kkowoUI「核心双翼」接管，关闭或开启「保留原头像」后恢复。"

local function IsForeverFishingLoaded()
    return F.IsAddOnLoaded and (F.IsAddOnLoaded("ForeverFishing-kkowo") == true or F.IsAddOnLoaded("ForeverFishing") == true)
end

local function IsOpenMapLoaded()
    return F.IsAddOnLoaded and (F.IsAddOnLoaded("OpenMap-kkowo") == true or F.IsAddOnLoaded("OpenMap") == true)
end

local EUI_TAKEOVER_RULES = {
    ["Enable Pet Frame"] = {
        isActive = IsCoreHUDTakingOver,
        tip = CORE_HUD_TIP,
    },
    ["Enable Target of Target"] = {
        isActive = IsCoreHUDTakingOver,
        tip = CORE_HUD_TIP,
    },
    ["Reskin Tooltip"] = {
        isActive = function() return IsModActive("tooltipStyle") end,
        tip = "已由 kkowoUI「提示框样式」接管，关闭后恢复。",
    },
    ["Reskin Timer Bars"] = {
        isActive = function() return IsModActive("modernChrome") end,
        tip = "已由 kkowoUI「外观与界面统一」接管，关闭后恢复。",
    },
    ["Enable Chat Bubbles Customization"] = {
        isActive = function() return IsModActive("chatBubbles") end,
        tip = "已由 kkowoUI「聊天气泡」接管，关闭后恢复。",
    },
    ["Hide Chat Bubbles in Instances"] = {
        isActive = function() return IsModActive("chatBubbles") end,
        tip = "已由 kkowoUI「聊天气泡」接管，关闭后恢复。",
    },
    ["Secondary Stat Display"] = {
        isActive = IsDurabilityTakingOverStats,
        tip = "已由 kkowoUI「属性与耐久」接管，关闭后恢复。",
    },
    ["XP Bar Style"] = {
        isActive = function() return IsModActive("xpBar") end,
        tip = "已由 kkowoUI「经验与声望条」接管，关闭后恢复。",
    },
    ["Use Blizzard's Rep Bars"] = {
        isActive = function() return IsModActive("xpBar") end,
        tip = "已由 kkowoUI「经验与声望条」接管，关闭后恢复。",
    },
    ["Reveal Unexplored Areas"] = {
        isActive = IsOpenMapLoaded,
        tip = "已由 OpenMap 无缝大地图接管，停用该插件后恢复。",
    },
    ["Show Map Markers"] = {
        isActive = IsOpenMapLoaded,
        tip = "已由 OpenMap 航线与标记接管，停用该插件后恢复。",
    },
    ["Show Zone Levels"] = {
        isActive = function() return IsModActive("zoneLabels") end,
        tip = "已由 kkowoUI「地图等级与航线」接管，关闭后恢复。",
    },
    ["Double-Click to Cast"] = {
        isActive = IsForeverFishingLoaded,
        tip = "已由 ForeverFishing 接管，停用该插件后恢复。",
    },
    ["Fishing Sounds"] = {
        isActive = IsForeverFishingLoaded,
        tip = "已由 ForeverFishing 接管，停用该插件后恢复。",
    },
}

function F.GetEUIVirtualTakeover(cfgText)
    if type(cfgText) ~= "string" then return nil end
    local rule = EUI_TAKEOVER_RULES[cfgText]
    if not rule then return nil end
    return rule.isActive(), rule.tip
end

local function WrapEUISlotForTakeover(cfg)
    if type(cfg) ~= "table" or type(cfg.text) ~= "string" then return cfg end
    local rule = EUI_TAKEOVER_RULES[cfg.text]
    if not rule then return cfg end
    local copy = {}
    for k, v in pairs(cfg) do copy[k] = v end
    local origDisabled = cfg.disabled
    local origDisabledTip = cfg.disabledTooltip
    local origGet = cfg.getValue
    local origSet = cfg.setValue
    copy.disabled = function()
        if rule.isActive() then return true end
        if type(origDisabled) == "function" then return origDisabled() == true end
        return origDisabled == true
    end
    copy.disabledTooltip = function()
        if rule.isActive() then return rule.tip end
        if type(origDisabledTip) == "function" then return origDisabledTip() end
        return origDisabledTip
    end
    copy.rawTooltip = true
    if cfg.type == "toggle" then
        copy.getValue = function()
            if rule.isActive() then return false end
            if type(origGet) == "function" then return origGet() end
            return false
        end
    end
    if type(origSet) == "function" then
        copy.setValue = function(v)
            if rule.isActive() then return end
            return origSet(v)
        end
    end
    return copy
end

local function IsPlayerOrTargetUFStore(getStoreFn)
    if type(getStoreFn) ~= "function" then return false end
    local ok, store = pcall(getStoreFn)
    if not (ok and type(store) == "table") then return false end
    local ufDB = _G.EllesmereUIUnitFramesDB
    if type(ufDB) == "table" and type(ufDB.profiles) == "table" then
        for _, prof in pairs(ufDB.profiles) do
            if type(prof) == "table" and (prof.player == store or prof.target == store) then
                return true
            end
        end
    end
    local EUI = _G.EllesmereUI
    local ufNS = EUI and EUI._ModuleNS and EUI._ModuleNS.EllesmereUIUnitFrames
    local prof = ufNS and ufNS.db and ufNS.db.profile
    if type(prof) == "table" and (prof.player == store or prof.target == store) then
        return true
    end
    return false
end

local euiOverrideHookedW = nil
local euiVisRowHooked = false

function F.InstallEUIVirtualOverride()
    local EUI = _G.EllesmereUI
    if type(EUI) ~= "table" then return false end
    local W = EUI.Widgets
    if type(W) == "table" and euiOverrideHookedW ~= W then
        euiOverrideHookedW = W
        if type(W.DualRow) == "function" then
            local origDual = W.DualRow
            W.DualRow = function(self, parent, yOffset, leftCfg, rightCfg, ...)
                if not F._buildingKkowoOptionsPage then
                    leftCfg = WrapEUISlotForTakeover(leftCfg)
                    rightCfg = WrapEUISlotForTakeover(rightCfg)
                end
                return origDual(self, parent, yOffset, leftCfg, rightCfg, ...)
            end
        end
        if type(W.TripleRow) == "function" then
            local origTriple = W.TripleRow
            W.TripleRow = function(self, parent, yOffset, leftCfg, midCfg, rightCfg, ...)
                if not F._buildingKkowoOptionsPage then
                    leftCfg = WrapEUISlotForTakeover(leftCfg)
                    midCfg = WrapEUISlotForTakeover(midCfg)
                    rightCfg = WrapEUISlotForTakeover(rightCfg)
                end
                return origTriple(self, parent, yOffset, leftCfg, midCfg, rightCfg, ...)
            end
        end
    end
    if not euiVisRowHooked and type(EUI.BuildVisibilityRow) == "function" then
        euiVisRowHooked = true
        local origVis = EUI.BuildVisibilityRow
        EUI.BuildVisibilityRow = function(wArg, parent, y, opts, rightCfg, ...)
            if not F._buildingKkowoOptionsPage and type(opts) == "table"
                and opts.legacyKey == "barVisibility"
                and IsPlayerOrTargetUFStore(opts.getStore) then
                local copy = {}
                for k, v in pairs(opts) do copy[k] = v end
                local origDis = opts.disabledFn
                local origTip = opts.disabledTooltip
                copy.disabledFn = function()
                    if IsCoreHUDTakingOver() then return true end
                    if type(origDis) == "function" then return origDis() == true end
                    return origDis == true
                end
                copy.disabledTooltip = function()
                    if IsCoreHUDTakingOver() then return CORE_HUD_TIP end
                    if type(origTip) == "function" then return origTip() end
                    return origTip
                end
                copy.rawTooltip = true
                opts = copy
            end
            return origVis(wArg, parent, y, opts, rightCfg, ...)
        end
    end
    return euiOverrideHookedW ~= nil
end

F.InstallEUIVirtualOverride()
local euiOverrideWatch = CreateFrame("Frame")
euiOverrideWatch:RegisterEvent("ADDON_LOADED")
euiOverrideWatch:RegisterEvent("PLAYER_LOGIN")
euiOverrideWatch:SetScript("OnEvent", function(_, event, addonName)
    if event == "PLAYER_LOGIN" or addonName == "EllesmereUIOptions" or addonName == "EllesmereUI" then
        F.InstallEUIVirtualOverride()
    end
end)

-- /kk, /kkowoui, /fui, /foreverui 统一入口（按需加载 kkowoUI_Options）
_G.SLASH_KKOWOUI1 = "/kk"
_G.SLASH_KKOWOUI2 = "/kkowoui"
_G.SLASH_KKOWOUI3 = "/fui"
_G.SLASH_KKOWOUI4 = "/foreverui"
_G.SlashCmdList.KKOWOUI = function(msg)
    local raw = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd = (raw:match("^(%S+)") or ""):lower()
    if cmd == "keys" or cmd == "keybind" then
        local kb = F.EnsureKeybindBoardLoaded()
        if kb and kb.ToggleBoard then kb:ToggleBoard() end
        return
    end
    if cmd == "fade" then
        local im = F.Modules and F.Modules.Get and F.Modules.Get("immersiveHUD")
        if im and im.PrintFadeWhy then
            im:PrintFadeWhy()
            return
        end
    end
    if cmd == "rec" or cmd == "record" then
        if F.Recorder and type(F.Recorder.HandleSlash) == "function" then
            local _, rest = raw:match("^(%S+)%s*(.*)$")
            F.Recorder.HandleSlash(rest)
            return
        end
    end
    if cmd == "motion" then
        if F.MotionDemo and type(F.MotionDemo.HandleSlash) == "function" then
            local _, rest = raw:match("^(%S+)%s*(.*)$")
            F.MotionDemo.HandleSlash(rest)
            return
        end
    end
    if cmd == "" then
        local EUI = _G.EllesmereUI
        if EUI and EUI.OpenPlugin then
            pcall(EUI.OpenPlugin, F.NAME)
            return
        end
    end
    local ui = F.EnsureOptionsLoaded()
    if ui and type(ui.HandleSlash) == "function" then
        ui.HandleSlash(msg)
    end
end

-- /kkkeys 快捷入口（按需加载 kkowoUI_KeybindBoard）
_G.SLASH_KKOWOKEYS1 = "/kkkeys"
_G.SlashCmdList.KKOWOKEYS = function()
    local kb = F.EnsureKeybindBoardLoaded()
    if kb and kb.ToggleBoard then
        kb:ToggleBoard()
    end
end
