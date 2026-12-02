----------------------------------------------------------------------
--  kkowoUI — Core/OptionsProxy.lua
--  极轻量配置入口代理（常驻）：
--    • 启动时向 EllesmereUI 注册 6 个顶层侧边栏菜单（23 页，全部模块覆盖，见 F.OPTION_GROUPS）
--    • 真正点击菜单页或输入 /kk 时按需加载 kkowoUI_Options (LoadOnDemand: 1)
--    • /kk 是唯一斜杠命令；/kk keys 时按需加载 kkowoUI_KeybindBoard (LoadOnDemand: 1)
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

-- 设置面板目录（C 批重构：总控 + 5 大类）
--   pageMap 里的 "模块键" 渲染该模块设置；"模块键:分片" 渲染模块的某一分片；
--   "@名字" 渲染跨模块的汇总设置（F.OptionPageBuilders[名字]，见 kkowoUI_Options/Options.lua）
F.OPTION_GROUPS = {
    {
        key   = "ControlHub",
        title = "总控",
        desc  = "快捷入口、综合体检、兼容修复、一键瘦身与诊断工具。",
        pages = { "快捷入口", "体检与守卫", "兼容修复", "瘦身与高级" },
        pageMap = {
            ["兼容修复"] = { "euiRuntimeFixes" },
        },
        isHub = true,
    },
    {
        key   = "UnitFrames",
        title = "单位框体",
        desc  = "双翼血蓝条、目标长舱与施法条、宠物与目标的目标、低血预警与光环栏。",
        pages = { "双翼与目标", "预警与光环" },
        pageMap = {
            ["双翼与目标"] = { "coreHUD" },
            ["预警与光环"] = { "lowHealthAlert", "auraBarSkin" },
        },
    },
    {
        key   = "CombatHUD",
        title = "战斗 HUD",
        desc  = "施法与挥砍、动作条与标记、姓名板、战斗提醒与职业专属。",
        pages = { "施法与挥砍", "动作条与标记", "姓名板", "战斗提醒", "职业专属" },
        pageMap = {
            ["施法与挥砍"]   = { "castbarMotion", "swingTimerMotion" },
            ["动作条与标记"] = { "actionBarMotion", "cdPresets", "markBar" },
            ["姓名板"]       = { "nameplateMotion" },
            ["战斗提醒"]     = { "combatAlert", "buffReminder", "weaponProcs" },
            ["职业专属"]     = { "soulstoneAlert", "spellSounds", "modernChrome:audio", "hunterAmmoAlert", "hunterBeastTooltip", "classEmote" },
        },
    },
    {
        key   = "QuestMap",
        title = "地图与任务",
        desc  = "自动任务、任务条、经验声望与爆本追踪、大地图导航与采集提醒。",
        pages = { "任务与经验", "大地图与导航", "采集提醒" },
        pageMap = {
            ["任务与经验"]   = { "questAuto", "questBar", "questXP", "xpBar", "instanceTracker" },
            ["大地图与导航"] = { "zoneLabels", "waypointAutoTrack", "groundPin", "polestarNav", "modernChrome:map", "worldNames" },
            ["采集提醒"]     = { "nodeReminder" },
        },
    },
    {
        key   = "DailyQoL",
        title = "日常 QoL",
        desc  = "聊天与社交、背包与拾取、角色与装备、窗口拖动与键位图。",
        pages = { "聊天与社交", "背包与拾取", "角色与装备", "窗口与键位" },
        pageMap = {
            ["聊天与社交"] = { "chatBar", "chatBubbles", "socialTools" },
            ["背包与拾取"] = { "bagUtility", "lootToast", "auctionSkin" },
            ["角色与装备"] = { "modernChrome:character", "gearList", "durability", "mountSpeedSwap" },
            ["窗口与键位"] = { "extraFrameMover", "keybindBoard" },
        },
    },
    {
        key   = "Appearance",
        title = "外观与动效",
        desc  = "主题与圆角、统一淡隐、提示框、系统栏与统计、扩展插件美化与性能。",
        pages = { "主题与圆角", "统一淡隐", "提示框", "系统栏与统计", "插件美化与性能" },
        pageMap = {
            ["主题与圆角"]     = { "modernChrome:theme", "motionFX" },
            ["统一淡隐"]       = { "immersiveHUD", "@combatFade" },
            ["提示框"]         = { "tooltipStyle" },
            ["系统栏与统计"]   = { "systemBar", "damageMeterSkin" },
            ["插件美化与性能"] = { "companionSkin", "perfAutoTier", "nameplateSmart" },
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
-- 统一插件/模块配置与 EllesmereUI 只读/安全访问代理层（Phase 4 统一收口）
--   • 集中封装 EUI _ModuleNS / 真实 profile.addons.<Addon> 路径、掷点条、资源条、
--     伴生插件探测与 BugGrabber 计数，消除各模块散落硬编码与误写根表风险。
-- ---------------------------------------------------------------------------
function F.IsModuleActive(key)
    local m = F.Modules and F.Modules.Get and F.Modules.Get(key)
    if not m then return false end
    if m.IsEnabled then return m:IsEnabled() == true end
    return m._active == true
end

local COMPANION_CANDIDATES = {
    openmap        = { "OpenMap-kkowo", "OpenMap" },
    foreverfishing = { "ForeverFishing-kkowo", "ForeverFishing" },
    scales         = { "Scales-kkowo", "Scales_kkowo", "Scales" },
    littlewigs     = { "LittleWigs_Classic", "LittleWigs_Forever" },
    tooltip        = { "kkowoUI_Tooltip", "PrettyTooltip" },
    sao            = { "SpellActivationOverlay-kkowo", "SpellActivationOverlay" },
}

function F.ResolveCompanionAddon(kind)
    local list = COMPANION_CANDIDATES[kind]
    if not list then return nil end
    for i = 1, #list do
        if F.IsAddOnLoaded and F.IsAddOnLoaded(list[i]) then
            return list[i]
        end
    end
    return nil
end

function F.HasCompanionAddon(kind)
    return F.ResolveCompanionAddon(kind) ~= nil
end

function F.GetBugCount()
    local bg = _G.BugGrabber
    if type(bg) ~= "table" or type(bg.GetDB) ~= "function" then
        return nil
    end
    local okDB, db = pcall(bg.GetDB, bg)
    if not (okDB and type(db) == "table") then return nil end
    local curSid = nil
    if type(bg.GetSessionId) == "function" then
        local okS, sid = pcall(bg.GetSessionId, bg)
        if okS and not F.IsSecret(sid) and type(sid) == "number" then
            curSid = sid
        end
    end
    if not curSid and type(_G.BugGrabberDB) == "table" then
        local s = F.PlainNumber(_G.BugGrabberDB.session, nil)
        if s then curSid = s end
    end
    local count = 0
    for _, err in ipairs(db) do
        if type(err) == "table" and (not curSid or err.session == curSid) then
            count = count + 1
        end
    end
    return count
end

local EUIProxy = {}
F.EUI = EUIProxy

function EUIProxy.Get()
    local e = _G.EllesmereUI
    return type(e) == "table" and e or nil
end

function EUIProxy.GetDB()
    local edb = _G.EllesmereUIDB
    return type(edb) == "table" and edb or nil
end

function EUIProxy.GetModuleNS(addonName)
    local e = EUIProxy.Get()
    local reg = e and e._ModuleNS
    return type(reg) == "table" and reg[addonName] or nil
end

function EUIProxy.GetActiveProfileName()
    local edb = _G.EllesmereUIDB
    if type(edb) ~= "table" then return "Default" end
    return F.PlainString(edb.activeProfile, nil) or "Default"
end

function EUIProxy.GetAddonProfile(addonName, subKey, create)
    local edb = _G.EllesmereUIDB
    if type(edb) ~= "table" then return nil end
    local profName = EUIProxy.GetActiveProfileName()
    local profiles = edb.profiles
    if type(profiles) ~= "table" then
        if not create then return nil end
        profiles = {}
        edb.profiles = profiles
    end
    local profData = profiles[profName]
    if type(profData) ~= "table" then
        if not create then return nil end
        profData = {}
        profiles[profName] = profData
    end
    local addons = profData.addons
    if type(addons) ~= "table" then
        if not create then return nil end
        addons = {}
        profData.addons = addons
    end
    local slice = addons[addonName]
    if type(slice) ~= "table" then
        if not create then return nil end
        slice = {}
        addons[addonName] = slice
    end
    if subKey == nil then
        return slice
    end
    local sub = slice[subKey]
    if type(sub) ~= "table" then
        if not create then return nil end
        sub = {}
        slice[subKey] = sub
    end
    return sub
end

function EUIProxy.GetFeatureCfg(apiKey, addonName, subKey, create)
    local e = EUIProxy.Get()
    local api = (e and apiKey) and e[apiKey] or nil
    if type(api) == "table" and type(api.Cfg) == "function" then
        local ok, cfg = pcall(api.Cfg)
        if ok and type(cfg) == "table" then
            return cfg, api
        end
    end
    local cfg = addonName and EUIProxy.GetAddonProfile(addonName, subKey, create) or nil
    return cfg, (type(api) == "table" and api or nil)
end

function EUIProxy.GetLootRollsApi()
    local e = EUIProxy.Get()
    local api = e and e._LootRolls
    return type(api) == "table" and api or nil
end

function EUIProxy.GetLootRollsProfile(create)
    return EUIProxy.GetFeatureCfg("_LootRolls", "EllesmereUIQoL", "lootRolls", create)
end

function EUIProxy.IsLootRollsEnabled()
    local api = EUIProxy.GetLootRollsApi()
    if api and type(api.Get) == "function" then
        local ok, v = pcall(api.Get, "enabled")
        if ok and (not F.IsSecret(v)) and v ~= nil then
            return v == true
        end
    end
    local lr = EUIProxy.GetLootRollsProfile(false)
    return type(lr) == "table" and lr.enabled == true
end

function EUIProxy.IsLootRollsInUse()
    local api = EUIProxy.GetLootRollsApi()
    if api and type(api.InUse) == "function" then
        local ok, v = pcall(api.InUse)
        if ok and (not F.IsSecret(v)) then
            return v == true
        end
    end
    return nil
end

function EUIProxy.GetResourceBarsProfile()
    local aceDB = _G._ERB_AceDB
    local applyFn = _G._ERB_Apply
    if type(aceDB) == "table" and type(aceDB.profile) == "table" then
        return aceDB.profile, applyFn
    end
    local rbNS = EUIProxy.GetModuleNS("EllesmereUIResourceBars")
    local ERB = rbNS and rbNS.ERB
    if ERB and ERB.db and type(ERB.db.profile) == "table" then
        return ERB.db.profile, function() if ERB.ApplyAll then ERB:ApplyAll() end end
    end
    local raw = _G.EllesmereUIResourceBarsDB
    if type(raw) == "table" and type(raw.profiles) == "table" then
        local prof = raw.profiles[EUIProxy.GetActiveProfileName()] or raw.profiles.Default
        if type(prof) == "table" then
            return prof, applyFn
        end
    end
    return nil, nil
end

function EUIProxy.RefreshPage(force)
    local e = EUIProxy.Get()
    if e and type(e.RefreshPage) == "function" then
        if force ~= nil then
            pcall(e.RefreshPage, e, force)
        else
            pcall(e.RefreshPage, e)
        end
    end
end

function EUIProxy.ShowConfirm(opts)
    local e = EUIProxy.Get()
    if e and type(e.ShowConfirmPopup) == "function" then
        local ok = pcall(e.ShowConfirmPopup, opts)
        return ok
    end
    return false
end

-- ---------------------------------------------------------------------------
-- 跨插件无损虚拟接管（只覆写 EUI 面板呈现层，绝不篡改 EllesmereUIDB 存档）
--   • 被 kkowoUI / ForeverFishing 接管的 EUI 开关在 EUI 面板中显示为关闭且置灰，
--     悬停提示接管来源；一旦关闭 kkowoUI 对应模块（或勾选保留 EUI 原生框体），
--     EUI 面板自动恢复原开关状态与可编辑性。
--   • 绝不禁用 EUI 施法条宿主（kkowoUI 复用其施法引擎）或 EUI 掷点条（ModernChrome 仅做轻量外观美化）。
-- ---------------------------------------------------------------------------
local IsModActive = F.IsModuleActive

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
    return F.HasCompanionAddon("foreverfishing")
end

local function IsOpenMapLoaded()
    return F.HasCompanionAddon("openmap")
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
            -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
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
            -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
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
        -- kk-allow-override: 包装 EllesmereUI 自身的 Lua API（非暴雪安全代码，不产生污染），停用时还原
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

-- /kk 唯一入口（按需加载 kkowoUI_Options）；旧别名 /kkowoui、/fui、/foreverui 已移除
_G.SLASH_KKOWOUI1 = "/kk"
_G.SlashCmdList.KKOWOUI = function(msg)
    local raw = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd = (raw:match("^(%S+)") or ""):lower()
    local rest = raw:match("^%S+%s*(.*)$") or ""
    -- 原独立命令全部收进 /kk 子命令（不必加载设置面板即可使用）：
    --   /kk keys（原 /kkkeys）· /kk test（原 /kktest）· /kk zlmap（原 /zlmap）· /kk tip（原 /ptip）
    if cmd == "test" then
        local TH = F.TestHarness
        if TH and type(TH.HandleSlash) == "function" then TH.HandleSlash(rest) end
        return
    end
    if cmd == "zlmap" or cmd == "zl" then
        local zl = F.Modules and F.Modules.Get and F.Modules.Get("zoneLabels")
        if zl and type(zl.HandleSlash) == "function" then
            zl:HandleSlash(rest)
        else
            F.Print("未加载「地图等级与航线」（kkowoUI_QoL），无法调整区域标签。")
        end
        return
    end
    if cmd == "tip" or cmd == "ptip" then
        if type(F.TooltipSlash) == "function" then
            F.TooltipSlash(rest)
        else
            F.Print("提示框引擎未加载（kkowoUI_Tooltip 未启用，或已让位给独立的 PrettyTooltip）。")
        end
        return
    end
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
