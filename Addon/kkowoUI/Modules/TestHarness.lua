----------------------------------------------------------------------
--  kkowoUI — Modules/TestHarness.lua
--  游戏内验收测试框架（集成 DaylightUI /dui test 与 /kk test）
----------------------------------------------------------------------
local _, F = ...
if not F then return end

local _G = _G
local ipairs, math_abs, pairs, pcall, tostring, type = ipairs, math.abs, pairs, pcall, tostring, type
local string_format = string.format
local table_concat = table.concat
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown

local TH = {}
F.TestHarness = TH

local state = {
    activeMode = nil,
    banner = nil,
    lastReport = nil,
}

local function EnsureBanner()
    if state.banner then return state.banner end
    local f = CreateFrame("Frame", "kkowoUI_TestBanner", _G.UIParent)
    f:SetSize(360, 28)
    f:SetPoint("TOP", _G.UIParent, "TOP", 0, -110)
    f:SetFrameStrata("DIALOG")
    F.SkinFrame(f, { window = false })
    local txt = F.CreateText(f, "small", "CENTER")
    txt:SetPoint("LEFT", f, "LEFT", 10, 0)
    txt:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    f._text = txt
    f:Hide()
    state.banner = f
    return f
end

local function ShowBanner(text)
    local b = EnsureBanner()
    b._text:SetText(text)
    b:Show()
end

function TH.Reset(silent)
    state.activeMode = nil
    if state.banner then state.banner:Hide() end
    local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")
    if wp and type(wp.SetPreview) == "function" then pcall(wp.SetPreview, wp, false) end
    local ss = F.Modules and F.Modules.Get and F.Modules.Get("soulstoneAlert")
    if ss and type(ss.DismissPreview) == "function" then pcall(ss.DismissPreview, ss) end
    if not silent then
        F.Print("|cff5fd3a6[/kk test reset]|r 已清理全部测试预览。")
    end
    return true
end

function TH.RunUI()
    if InCombatLockdown and InCombatLockdown() then
        F.Print("|cffe0a24b[/kk test ui]|r 战斗中不可执行，已排入脱战队列。")
        F.RunOutOfCombat("kktest_ui", TH.RunUI)
        return false
    end
    TH.Reset(true)
    state.activeMode = "ui"
    local shown = {}
    local wp = F.Modules and F.Modules.Get and F.Modules.Get("weaponProcs")
    if wp and type(wp.SetPreview) == "function" then
        pcall(wp.SetPreview, wp, true)
        shown[#shown + 1] = "武器触发"
    end
    local ss = F.Modules and F.Modules.Get and F.Modules.Get("soulstoneAlert")
    if ss and type(ss.ShowPreview) == "function" then
        pcall(ss.ShowPreview, ss)
        shown[#shown + 1] = "灵魂石提醒"
    end
    ShowBanner("|cff5fd3a6/kk test ui|r 预览中 — 输入 /kk test reset 恢复")
    F.Print("|cff5fd3a6[/kk test ui]|r 已触发预览：" .. (#shown > 0 and table_concat(shown, " · ") or "核心横幅"))
    state.lastReport = { mode = "ui", count = #shown }
    return true
end

function TH.RunEdge()
    TH.Reset(true)
    state.activeMode = "edge"
    local pass, fail = 0, 0
    local notes = {}
    local function chk(name, cond, detail)
        if cond then
            pass = pass + 1
        else
            fail = fail + 1
            notes[#notes + 1] = name .. "(" .. tostring(detail or "FAIL") .. ")"
        end
    end

    -- 1) 0 / nil / NaN / inf 数值边界
    local zero = F.PlainNumber(0, -1)
    local nilFb = F.PlainNumber(nil, 42)
    local nanFb = F.PlainNumber(0 / 0, 7)
    local infFb = F.PlainNumber(math.huge, 9)
    local hexClamp = F.RGBToHex(1.5, -0.2, 0.5)
    chk("数值边界守卫", zero == 0 and nilFb == 42 and nanFb == 7 and infFb == 9 and hexClamp == "ff0080")

    -- 2) 12.x 保密值守卫与禁读框体守卫
    chk("保密值与禁读框体守卫",
        F.IsSecret(nil) == false and F.IsForbiddenFrame(nil) == true and F.SafeIsShown(nil) == false)

    -- 3) zhCN 运行时兜底词条校验（PR-1 合入上游后仅保留轻量兜底表）
    local lf = F.LocaleFix and F.LocaleFix.GetStats() or { totalEntries = 0 }
    chk("zhCN词条加载", lf.totalEntries >= 10, lf.totalEntries)

    -- 4) DaylightUI 公开 API 绑定
    local api = F.API()
    chk("DaylightUI API v1", api ~= nil and api.major == 1)

    local summary = string_format("边界校验 %d/%d 通过%s", pass, pass + fail,
        #notes > 0 and ("；失败项：" .. table_concat(notes, "、")) or "（全部绿灯）")
    ShowBanner("|cff5fd3a6/kk test edge|r " .. summary)
    F.Print("|cff5fd3a6[/kk test edge]|r " .. summary)
    state.lastReport = { mode = "edge", pass = pass, fail = fail, notes = notes }
    return fail == 0
end

function TH.GetLastReport()
    return state.lastReport
end

-- 融入 DaylightUI /dui test 测试面板
if F.me and type(F.me.RegisterTestPart) == "function" then
    pcall(F.me.RegisterTestPart, "kkowo_preview", "kkowoUI 扩展预览", function() return true end)
    if type(F.me.On) == "function" then
        pcall(F.me.On, "TestModeChanged", function()
            local dui = F.DUI()
            local on = dui and type(dui.TestPartShown) == "function"
                and dui.TestPartShown("plugin.kkowoUI.kkowo_preview") == true
            if on then
                TH.RunUI()
            elseif state.activeMode == "ui" then
                TH.Reset(true)
            end
        end)
    end
end

local combatGuard = CreateFrame("Frame")
combatGuard:RegisterEvent("PLAYER_REGEN_DISABLED")
combatGuard:SetScript("OnEvent", function()
    if state.activeMode ~= nil then
        TH.Reset(true)
    end
end)

function TH.HandleSlash(msg)
    local raw = F.PlainString(msg, "") or ""
    raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
    local cmd = (raw:match("^(%S+)") or ""):lower()
    if cmd == "ui" then
        return TH.RunUI()
    elseif cmd == "edge" then
        return TH.RunEdge()
    elseif cmd == "reset" or cmd == "off" then
        return TH.Reset(false)
    else
        F.Print("用法：/kk test [ui | edge | reset]（也支持直接通过 /dui test 触发预览）")
        return false
    end
end
