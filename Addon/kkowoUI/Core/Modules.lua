----------------------------------------------------------------------
--  kkowoUI — Core/Modules.lua
--  统一模块注册、生命周期、自动事件注销与第三方冲突自动让位
----------------------------------------------------------------------
local _, F = ...

local _G = _G
local ipairs, pairs, pcall, type = ipairs, pairs, pcall, type
local table_sort = table.sort
local CreateFrame = CreateFrame

local Modules = {}
F.Modules = Modules

local registry = {}
local orderList = {}
local modulesBooted = false

-- 12.x（含无限服 16001）客户端禁止插件注册战斗日志：一旦注册，客户端立刻抛
-- ADDON_ACTION_FORBIDDEN（BugSack 显示「插件 'kkowoUI' 尝试调用保护功能 'UNKNOWN()'」），
-- 而且 12.x 分支本来也不给这个事件数据（BigWigs 的 isModern、SAO 的 AURASTACKS.MODERN
-- 都直接跳过 CLEU）。集中列成红线，任何模块（现在或以后）都不可能再把它注册回去。
local BLOCKED_EVENTS = {
    COMBAT_LOG_EVENT_UNFILTERED = "12.x 客户端禁止插件注册战斗日志",
}

function Modules.IsBooted()
    return modulesBooted
end

-- 供模块在注册前先问一句（例如 WeaponProcs 的 CLEU 通路），客户端将来放开时无需改模块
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
        -- 红线事件：绝不调用 frame:RegisterEvent（那就是实机 BugSack 里那条保护调用），
        -- 只记一笔拒绝原因，/kk 诊断或测试可直接读。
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
            if fn then
                fn(self, ev, ...)
            end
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
            if fn then
                fn(self, ev, ...)
            end
        end)
    end
    self._handlers[event] = handler
    if unit2 then
        pcall(self._eventFrame.RegisterUnitEvent, self._eventFrame, event, unit1, unit2)
    else
        pcall(self._eventFrame.RegisterUnitEvent, self._eventFrame, event, unit1)
    end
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
    if self._active then
        return
    end
    if self.masterKey then
        local master = registry[self.masterKey]
        if master and not master:IsEnabled() then
            return
        end
    end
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
            F.Print("|cffff5555模块「" .. self.title .. "」启动失败（可 /reload 重试）：|r" .. tostring(err))
        end
    end
end

function ModuleProto:Disable()
    if not self._active then
        return
    end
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
    if was ~= db.enabled and _G.kkowoUI and _G.kkowoUI.FieldLog then
        _G.kkowoUI.FieldLog.Note("module", tostring(self.key or "?"), { enabled = db.enabled })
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
    mod.group = mod.group or "utility"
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
        if a.group ~= b.group then
            return a.group < b.group
        end
        if a.order ~= b.order then
            return a.order < b.order
        end
        return a.key < b.key
    end)
    return orderList
end

function F.NotifyModulesTheme()
    for _, mod in ipairs(orderList) do
        if mod._active and mod.OnThemeChanged then
            pcall(mod.OnThemeChanged, mod)
        end
    end
end

-- 启动引导：PLAYER_LOGIN 时统一初始化存档并启用已开启模块
local bootFrame = CreateFrame("Frame")
bootFrame:RegisterEvent("ADDON_LOADED")
bootFrame:RegisterEvent("PLAYER_LOGIN")
bootFrame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == F.NAME then
        F.DB.Init()
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGIN" then
        self:UnregisterEvent("PLAYER_LOGIN")
        if not F.db then
            F.DB.Init()
        end
        -- 存档结构迁移必须在任何模块启用前完成
        if F.DB.RunMigrations then F.DB.RunMigrations() end
        modulesBooted = true
        -- 若检测到旧版哈兰德同时启用，给出一次友好提示，避免双重生效
        if F.IsAddOnLoaded("EUI_Haalandtool") then
            F.Print("|cffffcc00检测到 EUI_Haalandtool 仍在启用，建议在插件列表停用以防重复。|r")
        end
        for _, mod in ipairs(Modules.All()) do
            if mod:IsEnabled() then
                mod:Enable()
            end
        end
        if F.Mover and F.Mover.FlushRegistration then
            F.Mover.FlushRegistration()
        end
    end
end)
