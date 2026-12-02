----------------------------------------------------------------------
--  kkowoUI_Options — Options.lua (LoadOnDemand: 1)
--  EUI 统一设置面板渲染 + 折叠高级区 + /kk 全部子命令 + 一键瘦身向导
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_abs, pairs, pcall, setmetatable, tostring, type = ipairs, math.abs, pairs, pcall, setmetatable, tostring, type

local UI = {}
F._OptionsUI = UI

-- 折叠区展开状态（按会话保存在内存中）
local expandedSections = {}

local function IsSearchPrebuild()
    local EUI = _G.EllesmereUI
    if EUI and type(EUI.IsSearchPrebuild) == "function" then
        local ok, v = pcall(EUI.IsSearchPrebuild)
        return ok and v == true
    end
    return false
end

-- 统一可折叠「高级」区（支持自定义标题与按钮，搜索预构建时自动展开以便 EUI 全局搜索收录）
function F.BuildCollapsibleSection(sectionId, label, W, parent, y, builderFn, blank)
    local EUI = _G.EllesmereUI
    local isOpen = expandedSections[sectionId] == true
    local prebuild = IsSearchPrebuild()
    local _, h
    if not prebuild then
        _, h = W:DualRow(parent, y, {
            type = "labeledButton",
            text = label or "高级选项",
            buttonText = isOpen and "收起" or "展开",
            width = 110,
            _kkKeepInteractive = true,
            onClick = function()
                expandedSections[sectionId] = not isOpen
                if EUI and EUI.RefreshPage then
                    pcall(EUI.RefreshPage, EUI, true)
                end
            end,
        }, blank)
        y = y - h
    end
    if (isOpen or prebuild) and type(builderFn) == "function" then
        y = builderFn(W, parent, y, blank)
    end
    return y
end

function F.BuildAdvancedSection(sectionId, W, parent, y, builderFn, blank)
    return F.BuildCollapsibleSection("adv:" .. tostring(sectionId), "高级选项", W, parent, y, builderFn, blank)
end

-- 模块总开关关闭时自动将所有子级控件置灰并锁定，同时保留子级圆点原记忆位置（不强制清零）
local function WrapChildSlot(cfg, mod, enableSlot, modOffTip)
    if type(cfg) ~= "table" or cfg == enableSlot or cfg._kkKeepInteractive then
        return cfg
    end
    local t = cfg.type
    if t == "spacer" or (t == "label" and (not cfg.text or cfg.text == "")) then
        return cfg
    end
    local copy = {}
    for k, v in pairs(cfg) do copy[k] = v end
    local origDisabled = cfg.disabled
    local origDisabledTip = cfg.disabledTooltip
    copy.disabled = function()
        if not mod:IsEnabled() then return true end
        if type(origDisabled) == "function" then return origDisabled() == true end
        return origDisabled == true
    end
    copy.disabledTooltip = function()
        if not mod:IsEnabled() then return modOffTip end
        if type(origDisabledTip) == "function" then return origDisabledTip() end
        return origDisabledTip
    end
    copy.rawTooltip = true
    return copy
end

local function MakeScopedW(W, mod, enableSlot)
    local modOffTip = "需先开启「" .. tostring(mod.title or mod.key) .. "」总开关。"
    local proxy = {}
    function proxy:DualRow(parent, yOffset, leftCfg, rightCfg, ...)
        return W:DualRow(
            parent, yOffset,
            WrapChildSlot(leftCfg, mod, enableSlot, modOffTip),
            WrapChildSlot(rightCfg, mod, enableSlot, modOffTip),
            ...
        )
    end
    function proxy:TripleRow(parent, yOffset, leftCfg, midCfg, rightCfg, ...)
        return W:TripleRow(
            parent, yOffset,
            WrapChildSlot(leftCfg, mod, enableSlot, modOffTip),
            WrapChildSlot(midCfg, mod, enableSlot, modOffTip),
            WrapChildSlot(rightCfg, mod, enableSlot, modOffTip),
            ...
        )
    end
    local function ApplyWideButtonGuard(frame, btn, fn)
        local wrappedFn = function(...)
            if not mod:IsEnabled() then return end
            if type(fn) == "function" then return fn(...) end
        end
        local function sync()
            local off = not mod:IsEnabled()
            if btn and btn.SetAlpha then btn:SetAlpha(off and 0.35 or 1) end
            if btn and btn.EnableMouse then btn:EnableMouse(true) end
            if btn and btn.SetMotionScriptsWhileDisabled then pcall(btn.SetMotionScriptsWhileDisabled, btn, true) end
            if btn and btn.SetEnabled then pcall(btn.SetEnabled, btn, not off) end
        end
        if btn and btn.SetScript then
            btn:SetScript("OnClick", wrappedFn)
            btn:HookScript("OnEnter", function(self)
                if not mod:IsEnabled() then
                    local EUI = _G.EllesmereUI
                    if EUI and type(EUI.ShowWidgetTooltip) == "function" then
                        pcall(EUI.ShowWidgetTooltip, self, modOffTip, { raw = true })
                    end
                end
            end)
            btn:HookScript("OnLeave", function()
                local EUI = _G.EllesmereUI
                if EUI and type(EUI.HideWidgetTooltip) == "function" then
                    pcall(EUI.HideWidgetTooltip)
                end
            end)
        end
        local EUI = _G.EllesmereUI
        if EUI and type(EUI.RegisterWidgetRefresh) == "function" then
            pcall(EUI.RegisterWidgetRefresh, sync)
        end
        sync()
        return frame
    end

    if type(W.WideButton) == "function" then
        -- EUI 实际签名：W:WideButton(parent, text, yOffset, onClick, btnWidth)
        function proxy:WideButton(parent, text, yOffset, onClick, btnWidth)
            local safeClick = function(...)
                if not mod:IsEnabled() then return end
                if type(onClick) == "function" then return onClick(...) end
            end
            local frame, h = W:WideButton(parent, text, yOffset, safeClick, btnWidth)
            if frame and frame.GetChildren then
                local kids = { frame:GetChildren() }
                for _, ch in ipairs(kids) do
                    if ch and ch.IsObjectType then
                        local okT, isBtn = pcall(ch.IsObjectType, ch, "Button")
                        if okT and (not F.IsSecret(isBtn)) and isBtn then
                            ApplyWideButtonGuard(frame, ch, onClick)
                        end
                    end
                end
            end
            return frame, h
        end
    end
    if type(W.WideDualButton) == "function" then
        -- EUI 实际签名：W:WideDualButton(parent, text1, text2, yOffset, onClick1, onClick2, btnWidth)
        function proxy:WideDualButton(parent, text1, text2, yOffset, onClick1, onClick2, btnWidth)
            local safe1 = function(...)
                if not mod:IsEnabled() then return end
                if type(onClick1) == "function" then return onClick1(...) end
            end
            local safe2 = function(...)
                if not mod:IsEnabled() then return end
                if type(onClick2) == "function" then return onClick2(...) end
            end
            local frame, h = W:WideDualButton(parent, text1, text2, yOffset, safe1, safe2, btnWidth)
            if frame and frame.GetChildren then
                local kids = { frame:GetChildren() }
                local idx = 0
                for _, ch in ipairs(kids) do
                    if ch and ch.IsObjectType then
                        local okT, isBtn = pcall(ch.IsObjectType, ch, "Button")
                        if okT and (not F.IsSecret(isBtn)) and isBtn then
                            idx = idx + 1
                            -- 显式分支：onClick1 为空时 `idx == 1 and onClick1 or onClick2` 会把第二个动作错挂到第一个按钮
                            local clickFn
                            if idx == 1 then clickFn = onClick1 else clickFn = onClick2 end
                            ApplyWideButtonGuard(frame, ch, clickFn)
                        end
                    end
                end
            end
            return frame, h
        end
    end
    return setmetatable(proxy, {
        __index = function(_, key)
            local v = W[key]
            if type(v) == "function" then
                return function(_, ...)
                    return v(W, ...)
                end
            end
            return v
        end,
    })
end

local function BuildModuleSection(modSpec, W, parent, y)
    local EUI = _G.EllesmereUI
    local blank = (EUI and EUI.BlankRowCfg and EUI.BlankRowCfg()) or nil

    -- 支持切片写法 "modernChrome:character"
    local modKey, slice = modSpec:match("^([^:]+):(.+)$")
    if not modKey then
        modKey = modSpec
    end

    local mod = F.Modules.Get(modKey)
    if not mod and modKey == "keybindBoard" and F.EnsureKeybindBoardLoaded then
        mod = F.EnsureKeybindBoardLoaded()
    end
    if not mod then return y end

    local yielded, byAddon = mod:IsYielded()
    local headerTitle = mod.title
    if slice and type(mod.GetSliceTitle) == "function" then
        headerTitle = mod:GetSliceTitle(slice) or headerTitle
    end

    local _, h = W:SectionHeader(parent, headerTitle, y)
    y = y - h

    local enableSlot = {
        type = "toggle",
        text = "启用",
        tooltip = mod.desc or ("开启或关闭「" .. mod.title .. "」。"),
        disabled = function() return yielded end,
        disabledTooltip = yielded and ("已让位给 " .. tostring(byAddon) .. "，停用该插件后生效。") or nil,
        getValue = function() return mod:IsEnabled() end,
        setValue = function(v)
            mod:SetEnabled(v)
            if EUI and EUI.RefreshPage then
                pcall(EUI.RefreshPage, EUI)
            end
        end,
    }

    local scopedW = MakeScopedW(W, mod, enableSlot)
    if slice and type(mod.BuildOptionsSection) == "function" then
        y = mod:BuildOptionsSection(slice, scopedW, parent, y, enableSlot, blank)
    elseif mod.BuildOptions then
        y = mod:BuildOptions(scopedW, parent, y, enableSlot, blank)
    else
        _, h = W:DualRow(parent, y, enableSlot, blank)
        y = y - h
    end

    _, h = W:Spacer(parent, y, 10)
    y = y - h
    return y
end

function UI.BuildGroupPage(groupSpec, pageName, parent, yOffset)
    if F.InstallEUIVirtualOverride then F.InstallEUIVirtualOverride() end
    local EUI = _G.EllesmereUI
    local W = EUI and EUI.Widgets
    if not W then return 0 end
    local y = yOffset or 0
    local blank = (EUI and EUI.BlankRowCfg and EUI.BlankRowCfg()) or nil

    F._buildingKkowoOptionsPage = true
    local ok, ret = pcall(function()
        local hubMapped = groupSpec.pageMap and groupSpec.pageMap[pageName]
        if groupSpec.isHub and not hubMapped then
            local hub = F.Modules.Get("controlHub")
            if hub then
                if pageName == "体检与守卫" and hub.BuildHealthPage then
                    y = hub:BuildHealthPage(W, parent, y, blank)
                elseif pageName == "瘦身与高级" and hub.BuildSlimAndAdvancedPage then
                    y = hub:BuildSlimAndAdvancedPage(W, parent, y, blank)
                elseif hub.BuildLauncherPage then
                    y = hub:BuildLauncherPage(W, parent, y, blank)
                end
            end
            return math_abs(y) + 20
        end

        local keys = groupSpec.pageMap and groupSpec.pageMap[pageName] or {}
        for _, modSpec in ipairs(keys) do
            local builderName = modSpec:match("^@(.+)$")
            if builderName then
                local fn = F.OptionPageBuilders[builderName]
                if fn then y = fn(W, parent, y, blank) end
            else
                y = BuildModuleSection(modSpec, W, parent, y)
            end
        end
        return math_abs(y) + 20
    end)
    F._buildingKkowoOptionsPage = false
    if not ok then
        _G.error(ret, 0)
    end
    return ret
end

local function PrintStatus()
    F.Print("v" .. tostring(F.VERSION) .. " 模块状态：")
    for _, mod in ipairs(F.Modules.All()) do
        local yielded, byAddon = mod:IsYielded()
        local state
        if yielded then
            state = "|cffaaaaaa让位给 " .. tostring(byAddon) .. "|r"
        elseif mod._active then
            state = "|cff5fd3a6已启用|r"
        else
            state = "|cff888888已关闭|r"
        end
        _G.print("  • " .. mod.title .. " (" .. mod.key .. "): " .. state)
    end
end

local SLIM_LIST = {
    "QFXSystemBar", "QFXSystemBar_Config", "QFXSystemBar_InfoBar",
    "QFXSystemBar_Locale", "QFXSystemBar_MeetingStone",
    "EllesmereUIDataBars", "YaMedia",
    "BlizzMove", "Leatrix_Maps", "WaypointUI",
    "VamoosesSlipstream", "VamoosesSlipstream_kkowo", "PrettyTooltip",
    "TalentsForever", "ArcAuras", "ArcAuras_Finds", "ArcAuras_LFG", "ArcUI",
    "EllesmereUIAuraBuffReminders", "EllesmereUIQuickdraw", "EllesmereUIMythicTimer",
    "EllesmereUIFriends", "EllesmereUIGroupFinder", "Polestar_Arcade",
    "GlowingBars", "MiniMarkers", "163UI_Info", "QuestieTrace", "BlizzMove_Debug",
}

-- 供离线测试校验子控件置灰/按钮动作包装
UI.MakeScopedW = MakeScopedW

----------------------------------------------------------------------
--  跨模块汇总设置（pageMap 里以 "@名字" 引用）
----------------------------------------------------------------------
F.OptionPageBuilders = F.OptionPageBuilders or {}

-- 统一淡隐页下半部分：战斗中淡出（一个透明度 + 各条单独勾选），原先散在 5 个模块页与主题高级区
local COMBAT_FADE_TARGETS = {
    { key = "chatBar",   text = "聊天条",     tip = "进入战斗后淡出聊天条。" },
    { key = "markBar",   text = "快捷标记条", tip = "进入战斗后淡出标记条，鼠标移上去立刻清晰。" },
    { key = "questBar",  text = "任务快捷条", tip = "进入战斗后淡出任务快捷按钮，鼠标移上去立刻清晰。" },
    { key = "systemBar", text = "系统栏",     tip = "进入战斗后淡出系统栏。" },
    { key = "xpBar",     text = "经验声望条", tip = "进入战斗后淡出经验与声望条。" },
}
UI.COMBAT_FADE_TARGETS = COMBAT_FADE_TARGETS

local function CombatFadeSlot(spec)
    if not spec then return nil end
    local function getMod() return F.Modules.Get(spec.key) end
    return {
        type = "toggle",
        text = spec.text,
        tooltip = spec.tip,
        disabled = function()
            local m = getMod()
            return not (m and m:IsEnabled())
        end,
        disabledTooltip = function()
            local m = getMod()
            return "需先开启「" .. tostring(m and m.title or spec.text) .. "」。"
        end,
        getValue = function()
            local m = getMod()
            return m ~= nil and m:GetDB().combatFade == true
        end,
        setValue = function(v)
            local m = getMod()
            if not m then return end
            if type(m.SetCombatFade) == "function" then
                m:SetCombatFade(v)
            else
                m:GetDB().combatFade = v == true
                m:Refresh()
            end
        end,
    }
end

F.OptionPageBuilders.combatFade = function(W, parent, y, blank)
    local _, h = W:SectionHeader(parent, "战斗中淡出", y)
    y = y - h
    local themeDB = (F.DB and F.DB.GetTheme and F.DB.GetTheme()) or { combatFadeAlpha = 0.18 }
    _, h = W:DualRow(parent, y, {
        type = "slider",
        text = "淡出透明度",
        tooltip = "下面勾选的条在进入战斗后淡到这个透明度。",
        min = 0.0, max = 0.6, step = 0.05,
        getValue = function() return themeDB.combatFadeAlpha or 0.18 end,
        setValue = function(v)
            themeDB.combatFadeAlpha = v
            if F.NotifyModulesTheme then F.NotifyModulesTheme() end
        end,
    }, blank)
    y = y - h
    local i = 1
    while i <= #COMBAT_FADE_TARGETS do
        local left = CombatFadeSlot(COMBAT_FADE_TARGETS[i])
        local right = CombatFadeSlot(COMBAT_FADE_TARGETS[i + 1]) or blank
        _, h = W:DualRow(parent, y, left, right)
        y = y - h
        i = i + 2
    end
    return y
end

UI.SLIM_GROUPS = {
    {
        title = "已接管旧插件",
        items = "QFXSystemBar×5、EUI DataBars、YaMedia、BlizzMove、Leatrix_Maps、WaypointUI、VamoosesSlipstream、PrettyTooltip、ArcAuras",
    },
    {
        title = "闲置与无效目录",
        items = "TalentsForever、ArcUI、163UI_Info、QuestieTrace、BlizzMove_Debug、Polestar_Arcade、EUI Quickdraw/MythicTimer/BuffReminders/Friends/GroupFinder",
    },
    {
        title = "保留核心插件",
        items = "kkowoUI 9 目录、EUI 核心、北极星指南、任务助手、无限副本手册、装备评分(Scales-kkowo)、首领警报、拍卖助手、站位警报、报错口袋、OpenMap-kkowo、ForeverFishing-kkowo（独立可选）",
    },
}

local function ApplyInGameSlim()
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("战斗中无法停用插件，请脱战后再试。")
        return
    end
    local disable = (_G.C_AddOns and _G.C_AddOns.DisableAddOn) or _G.DisableAddOn
    local getState = _G.C_AddOns and _G.C_AddOns.GetAddOnEnableState
    local existsFn = _G.C_AddOns and _G.C_AddOns.DoesAddOnExist
    local saveFn = _G.C_AddOns and _G.C_AddOns.SaveAddOns
    if not disable then
        F.Print("|cffe05263当前无法在游戏内停用插件，请退出游戏后运行瘦身脚本。|r")
        return
    end
    local guid = _G.UnitGUID and F.PlainString(_G.UnitGUID("player"), nil) or nil
    local backup = {}
    local count = 0
    for _, name in ipairs(SLIM_LIST) do
        local exists = true
        if existsFn then
            local okEx, ex = pcall(existsFn, name)
            if not (okEx and ex) then exists = false end
        end
        local wasEnabled = false
        if exists then
            if getState then
                local ok, st = pcall(getState, name, guid)
                if ok and type(st) == "number" and st > 0 then wasEnabled = true end
            else
                wasEnabled = true
            end
        end
        if wasEnabled then
            backup[#backup + 1] = name
            F.SetAddOnEnabledSafely(name, false)
            count = count + 1
        end
    end
    if #backup > 0 then
        if F.charDB then F.charDB.slimBackup = backup
        elseif F.db then F.db.slimBackup = backup end
    end
    if saveFn then pcall(saveFn) end
    F.Print("已停用 " .. tostring(count) .. " 个旧插件，即将重载（/kk restore 可还原）。")
    if _G.ReloadUI then _G.ReloadUI() end
end

local function RestoreInGameSlim()
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("战斗中无法还原插件，请脱战后再试。")
        return
    end
    local enable = (_G.C_AddOns and _G.C_AddOns.EnableAddOn) or _G.EnableAddOn
    local saveFn = _G.C_AddOns and _G.C_AddOns.SaveAddOns
    local charBak = F.charDB and type(F.charDB.slimBackup) == "table" and #F.charDB.slimBackup > 0 and F.charDB.slimBackup or nil
    local accBak = F.db and type(F.db.slimBackup) == "table" and #F.db.slimBackup > 0 and F.db.slimBackup or nil
    local list = charBak or accBak or SLIM_LIST
    if not enable then return end
    if F.db then F.db.autoDisableDeadAddons = false end
    local seen = {}
    local count = 0
    for _, name in ipairs(list) do
        if not seen[name] then
            seen[name] = true
            F.SetAddOnEnabledSafely(name, true)
            count = count + 1
        end
    end
    -- 同步还原被无效插件守卫（Guard.lua）自动停用的插件（P45-08）
    local dgBak = F.charDB and type(F.charDB.deadGuardDisabled) == "table" and F.charDB.deadGuardDisabled or nil
    if dgBak then
        for _, name in ipairs(dgBak) do
            if not seen[name] then
                seen[name] = true
                F.SetAddOnEnabledSafely(name, true)
                count = count + 1
            end
        end
        F.charDB.deadGuardDisabled = nil
    end
    if saveFn then pcall(saveFn) end
    F.Print("已重新启用 " .. tostring(count) .. " 个插件，即将重载界面。")
    if _G.ReloadUI then _G.ReloadUI() end
end

if _G.StaticPopupDialogs then
    _G.StaticPopupDialogs["KKOWOUI_SLIM_CONFIRM"] = {
        text = "|cffdca77fkkowoUI 一键瘦身|r\n将停用已整合的重叠与闲置旧插件并重载界面，核心插件全部保留。\n完整名单见「总控 → 瘦身与高级」，随时可输入 /kk restore 还原。",
        button1 = "确认瘦身并重载",
        button2 = "取消",
        OnAccept = ApplyInGameSlim,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local function PrintHelp(showAll)
    F.Print("常用命令（/kk help all 查看调试命令）：")
    _G.print("  /kk — 打开设置面板")
    _G.print("  /kk keys — 打开键位图")
    _G.print("  /kk tip — 打开提示框样式编辑器（tip options 打开设置页）")
    _G.print("  /kk inst — 打开爆本进度追踪面板")
    _G.print("  /kk unlock — 切换界面拖动解锁")
    _G.print("  /kk doctor — 输出综合体检报告")
    _G.print("  /kk status — 查看各模块开关状态")
    _G.print("  /kk loginlog — 查看本次登录隐藏的插件提示")
    _G.print("  /kk kw <词> — 设置聊天关键词提醒（clear 清空）")
    _G.print("  /kk slim / restore — 一键停用或还原旧重叠插件")
    _G.print("  /kk zlmap <地图编号> <x> <y> — 微调大地图区域标签位置（reset 全部重置）")
    if showAll then
        _G.print("  /kk harvest [stop|reset] — 采集官方译名与系统设置")
        _G.print("  /kk probe — 开关聊天与标记逐帧探针")
        _G.print("  /kk markcal — 查看头顶标记 1:1 同步说明")
        _G.print("  /kk auraskin — 只读排查小地图左侧增益与减益圆角遮罩状态")
        _G.print("  /kk selftest — 运行自动化回归自检")
        _G.print("  /kk test [ui|orb|qol|unlock|scene|edge|reset] — 游戏内预览与验收框架")
        _G.print("  /kk clickcheck [kk|blizz|eui] — 只读排查隐形挡点击框体（战斗中可用）")
        _G.print("  /kk fade why — 只读排查脱战淡隐各条件读数与阻挡原因（战斗中可用）")
        _G.print("  /kk rec [on|off|status|clear|mark <备注>] — 单次副本实机录制器（只读·战斗中可用）")
        _G.print("  /kk motion demo — 打开脱战新旧条形动效对比演示面板")
        _G.print("  /kk navprobe — 地面导航光柱探针（测延迟/高度/试解并写入存档）")
        _G.print("  /kk groundpin debug on|off — 开关地面点地插旗求解日志")
        _G.print("  /kk nav / beam / friendly / hud / perf / toast / ss / wp — 模块测试命令")
    end
end

function UI.HandleSlash(msg)
    local raw = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, rest = raw:match("^(%S+)%s*(.*)$")
    cmd = (cmd or ""):lower()
    if cmd == "help" or cmd == "?" then
        PrintHelp((rest or ""):lower() == "all")
    elseif cmd == "harvest" then
        if F._Diagnostics and F._Diagnostics.StartHarvest then F._Diagnostics.StartHarvest(rest) end
    elseif cmd == "probe" then
        if F._Diagnostics and F._Diagnostics.ToggleProbe then F._Diagnostics.ToggleProbe() end
    elseif cmd == "markcal" then
        if F._Diagnostics and F._Diagnostics.OpenMarkCalibrator then F._Diagnostics.OpenMarkCalibrator() end
    elseif cmd == "auraskin" then
        local asMod = F.Modules.Get("auraBarSkin")
        if asMod and asMod.DumpDiagnostics then
            asMod:DumpDiagnostics()
        else
            F.Print("未加载增益栏美化模块。")
        end
    elseif cmd == "selftest" then
        if F._Diagnostics and F._Diagnostics.RunSelfTest then F._Diagnostics.RunSelfTest() end
    elseif cmd == "clickcheck" or cmd == "cc" then
        if F._Diagnostics and F._Diagnostics.ClickCheck then F._Diagnostics.ClickCheck(rest) end
    elseif cmd == "fade" then
        if F._Diagnostics and F._Diagnostics.FadeWhy then
            F._Diagnostics.FadeWhy(rest)
        else
            local im = F.Modules.Get("immersiveHUD")
            if im and im.PrintFadeWhy then im:PrintFadeWhy() end
        end
    elseif cmd == "rec" or cmd == "record" then
        if F.Recorder and F.Recorder.HandleSlash then
            F.Recorder.HandleSlash(rest)
        end
    elseif cmd == "motion" then
        if F.MotionDemo and F.MotionDemo.HandleSlash then
            F.MotionDemo.HandleSlash(rest)
        end
    elseif cmd == "status" or cmd == "check" then
        PrintStatus()
    elseif cmd == "loginlog" or cmd == "quiet" then
        if F.DumpSuppressedLoginMsgs then F.DumpSuppressedLoginMsgs() end
    elseif cmd == "nav" then
        local wa = F.Modules.Get("waypointAutoTrack")
        if (rest or ""):lower() == "preview" then
            if wa and wa.ShowBeamPreview then wa:ShowBeamPreview() end
        elseif wa and wa.DumpDiagnostics then
            wa:DumpDiagnostics()
        end
    elseif cmd == "navprobe" then
        local gp = F.Modules.Get("groundPin")
        if gp and gp.RunNavProbe then
            gp:RunNavProbe()
        else
            F.Print("未加载鼠标点地插旗模块。")
        end
    elseif cmd == "groundpin" or cmd == "gp" then
        local gp = F.Modules.Get("groundPin")
        if gp and gp.HandleSlash then
            gp:HandleSlash(rest)
        else
            F.Print("未加载鼠标点地插旗模块。")
        end
    elseif cmd == "beam" then
        local wa = F.Modules.Get("waypointAutoTrack")
        if (rest or ""):lower() == "diag" then
            if wa and wa.DumpDiagnostics then wa:DumpDiagnostics() end
        elseif wa and wa.ShowBeamPreview then
            wa:ShowBeamPreview()
        end
    elseif cmd == "doctor" or cmd == "health" or cmd == "hub" then
        local hub = F.Modules.Get("controlHub")
        if hub and hub.PrintHealthReport then hub:PrintHealthReport() end
    elseif cmd == "kw" then
        local cb = F.Modules.Get("chatBar")
        if cb then
            local db = cb:GetDB()
            if rest and rest ~= "" then
                if rest == "clear" or rest == "off" then
                    db.keywords = ""
                    db.keywordAlert = false
                    F.Print("已清空并关闭聊天关键词提醒。")
                else
                    db.keywords = rest
                    db.keywordAlert = true
                    F.Print("已开启聊天关键词提醒：" .. rest)
                end
                if cb.RefreshKeywordWatch then cb:RefreshKeywordWatch() end
            else
                local kw = type(db.keywords) == "string" and db.keywords or ""
                F.Print("当前关键词：" .. (kw ~= "" and kw or "（空）") .. "；用法：/kk kw 黑龙,通灵 或 /kk kw clear")
            end
        end
    elseif cmd == "world" then
        local cb = F.Modules.Get("chatBar")
        if cb and cb.SetWorldChannelName then
            if rest and rest ~= "" then
                cb:SetWorldChannelName(rest == "reset" and "" or rest)
            else
                local cur = cb:GetDB().worldChannelName
                F.Print("当前世界频道：" .. ((type(cur) == "string" and cur ~= "") and cur or "大脚世界频道")
                    .. "；用法：/kk world 频道名 或 /kk world reset")
            end
        end
    elseif cmd == "slim" then
        if _G.StaticPopup_Show then
            _G.StaticPopup_Show("KKOWOUI_SLIM_CONFIRM")
        else
            ApplyInGameSlim()
        end
    elseif cmd == "restore" then
        RestoreInGameSlim()
    elseif cmd == "deadguard" then
        local arg = (rest or ""):lower()
        if arg == "off" then
            if F.db then F.db.autoDisableDeadAddons = false end
            F.Print("已关闭无效插件自动停用。")
        elseif arg == "arc on" or arg == "arc off" then
            if F.db then F.db.cdmReplacesArc = (arg == "arc on") end
            if arg == "arc on" then
                F.Print("已选择用 EUI 冷却管理器替代 ArcAuras，守卫开启时将自动停用。")
                if F.db and F.db.autoDisableDeadAddons ~= false and F.DisableDeadAddons then F.DisableDeadAddons(true) end
            else
                F.Print("不再自动停用 ArcAuras，同时开启时会提示二选一。")
            end
        else
            if F.db then F.db.autoDisableDeadAddons = true end
            F.Print("已开启无效旧插件自动停用。")
            if F.DisableDeadAddons then F.DisableDeadAddons(true) end
        end
    elseif cmd == "unifybars" then
        local mc = F.Modules.Get("modernChrome")
        if mc and mc.UnifyResourceBarsNow then mc:UnifyResourceBarsNow() end
    elseif cmd == "restorebars" then
        local mc = F.Modules.Get("modernChrome")
        if mc and mc.RestoreResourceBarsNow then mc:RestoreResourceBarsNow() end
    elseif cmd == "friendly" or cmd == "city" then
        local np = F.Modules.Get("nameplateSmart")
        if np and np.CycleFriendlyMode then
            np:CycleFriendlyMode(rest ~= "" and rest:lower() or nil)
        end
    elseif cmd == "hud" or cmd == "immerse" then
        local im = F.Modules.Get("immersiveHUD")
        if im and im.ToggleImmersive then im:ToggleImmersive() end
    elseif cmd == "perf" or cmd == "boost" then
        local pf = F.Modules.Get("perfAutoTier")
        if pf and pf.ToggleForceBoost then pf:ToggleForceBoost() end
    elseif cmd == "toast" then
        local lt = F.Modules.Get("lootToast")
        if lt and lt.ShowPreview then lt:ShowPreview() end
    elseif cmd == "ss" or cmd == "soulstone" then
        local ss = F.Modules.Get("soulstoneAlert")
        if ss then
            local sub = (rest or ""):lower()
            if sub == "voice" or sub == "tts" then
                if ss.TestVoice then ss:TestVoice() end
            elseif sub == "normal" or sub == "expired" or sub == "expiring" then
                if ss.ShowPreview then ss:ShowPreview(sub) end
            elseif sub == "clear" or sub == "stop" or sub == "off" then
                if ss.DismissPreview then ss:DismissPreview() end
            else
                if ss.ShowPreview then ss:ShowPreview("expiring") end
            end
        end
    elseif cmd == "emote" or cmd == "rp" then
        local ce = F.Modules.Get("classEmote")
        if ce and ce.TriggerCommand then
            ce:TriggerCommand(rest)
        end
    elseif cmd == "trainerdebug" then
        if F.DumpTrainerDebug then F.DumpTrainerDebug() end
    elseif cmd == "wp" or cmd == "proc" then
        local wp = F.Modules.Get("weaponProcs")
        local sub = type(rest) == "string" and rest:match("^%s*(%S+)") or nil
        if sub == "debug" or sub == "diag" then
            if wp and wp.DumpDiagnostics then wp:DumpDiagnostics() end
        elseif wp and wp.TogglePreview then
            wp:TogglePreview()
        end
    elseif cmd == "inst" or cmd == "cd" then
        if F.InstanceTracker and type(F.InstanceTracker.TogglePanel) == "function" then
            F.InstanceTracker.TogglePanel()
        else
            F.Print("副本进度与爆本计时模块尚未启用。")
        end
    elseif cmd == "keys" or cmd == "keybind" then
        local kb = F.EnsureKeybindBoardLoaded and F.EnsureKeybindBoardLoaded() or F.Modules.Get("keybindBoard")
        if kb and kb.ToggleBoard then kb:ToggleBoard() end
    elseif cmd == "unlock" then
        if _G.InCombatLockdown and _G.InCombatLockdown() then
            F.Print("|cffe0a24b战斗中无法切换界面自由拖动，请脱战后再试。|r")
            return
        end
        local EUI = _G.EllesmereUI
        if EUI and EUI.ToggleUnlockMode then
            pcall(EUI.ToggleUnlockMode, EUI)
        else
            F.Print("请按住 Shift+左键拖动框体，或在 EUI 开启解锁模式。")
        end
    else
        local EUI = _G.EllesmereUI
        if EUI and EUI.OpenPlugin then
            EUI.OpenPlugin(F.NAME)
        else
            PrintStatus()
        end
    end
end
