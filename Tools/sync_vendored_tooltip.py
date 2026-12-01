# -*- coding: utf-8 -*-
r"""
kkowoUI — MIT 合规 PrettyTooltip 同步器（生成 Addon\kkowoUI_Tooltip）
上游仓库：https://github.com/FallenShard/PrettyTooltip (MIT License)

用法：
  python -I Tools/sync_vendored_tooltip.py                   # 从当前游戏目录 AddOns\PrettyTooltip 同步
  python -I Tools/sync_vendored_tooltip.py --src <路径或zip>  # 从指定解压目录或 GitHub Release zip 同步

设计原则：
  1. 完整保留上游 MIT LICENSE（原样复制至根目录与 Vendor/）并生成 ATTRIBUTION.md 注明来源、版本与改动清单；
  2. 跳过与无限服（16001/camelot）无关的 Retail/ 目录，保持极简纯净；
  3. 仅在 Vendor/ 中做少量可自动复现的极小适配（见 ART_PATCHES：动态贴图路径、双开让位、CJK 排版修正、战斗隐藏与中文化补丁）；
  4. Bridge\Compat.lua 负责检测独立版 PrettyTooltip 防双钩冲突，SavedVariables 沿用 PrettyTooltipDB 零迁移损耗。
"""
import argparse
import datetime
import os
import re
import shutil
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
DEFAULT_SRC = os.path.join(WOW_ROOT, 'Interface', 'AddOns', 'PrettyTooltip')
DST_ROOT = os.path.join(ROOT, 'Addon', 'kkowoUI_Tooltip')
BACKUP_ROOT = os.environ.get('WOW_BACKUP_ROOT', os.path.normpath(os.path.join(ROOT, '..', 'backups')))

SKIP_DIRS = {'Retail', '.git', '.github', '__pycache__'}
SKIP_FILES = {'addon_strategy.txt', 'dd_author.toc'}

COMPAT_LUA = '''----------------------------------------------------------------------
--  kkowoUI_Tooltip — Bridge/Compat.lua
--  MIT 合规内嵌 PrettyTooltip 引擎桥接层：
--    1) 动态计算本插件目录的 Vendor\\art\\ 贴图路径，兼容改名与打包
--    2) 若玩家目录里仍误开独立版 PrettyTooltip，自动让位避免双重 Hook
----------------------------------------------------------------------
local addonName, ns = ...
local _G = _G

ns._addonName = addonName
ns._artPath = "Interface\\\\AddOns\\\\" .. addonName .. "\\\\Vendor\\\\art\\\\"

local function IsSecret(v)
    return type(_G.issecretvalue) == "function" and _G.issecretvalue(v) == true
end

local function IsStandaloneActive()
    local ca = _G.C_AddOns
    local isLoaded = (ca and ca.IsAddOnLoaded) or _G.IsAddOnLoaded
    if type(isLoaded) == "function" then
        local ok, loaded = pcall(isLoaded, "PrettyTooltip")
        if ok and not IsSecret(loaded) and loaded == true then
            return true
        end
    end
    local getState = (ca and ca.GetAddOnEnableState) or _G.GetAddOnEnableState
    if type(getState) == "function" then
        local guid = nil
        if type(_G.UnitGUID) == "function" then
            local okG, g = pcall(_G.UnitGUID, "player")
            if okG and not IsSecret(g) and type(g) == "string" and g ~= "" then
                guid = g
            end
        end
        local ok, state
        if guid then
            ok, state = pcall(getState, "PrettyTooltip", guid)
            if ok and not IsSecret(state) and type(state) == "number" and state > 0 then
                return true
            end
        end
        ok, state = pcall(getState, "PrettyTooltip")
        if ok and not IsSecret(state) and type(state) == "number" and state > 0 then
            return true
        end
    end
    return false
end

if IsStandaloneActive() then
    ns._yielded = true
end
'''

ART_PATCHES = [
    (
        'Data/Stats.lua',
        'stats.MARKER = "|TInterface\\\\AddOns\\\\PrettyTooltip\\\\art\\\\stat-marker:9:9:0:-2|t"',
        'stats.MARKER = "|T" .. (ns._artPath or "Interface\\\\AddOns\\\\kkowoUI_Tooltip\\\\Vendor\\\\art\\\\") .. "stat-marker:9:9:0:-2|t"',
    ),
    (
        'Panel/Layout.lua',
        'local ART = "Interface\\\\AddOns\\\\PrettyTooltip\\\\art\\\\"',
        'local ART = ns._artPath or "Interface\\\\AddOns\\\\kkowoUI_Tooltip\\\\Vendor\\\\art\\\\"',
    ),
    (
        'Tooltips/Item.lua',
        'local ART = "Interface\\\\AddOns\\\\PrettyTooltip\\\\art\\\\"',
        'local ART = ns._artPath or "Interface\\\\AddOns\\\\kkowoUI_Tooltip\\\\Vendor\\\\art\\\\"',
    ),
    (
        'Tooltips/Unit.lua',
        'local ART = "Interface\\\\AddOns\\\\PrettyTooltip\\\\art\\\\"',
        'local ART = ns._artPath or "Interface\\\\AddOns\\\\kkowoUI_Tooltip\\\\Vendor\\\\art\\\\"',
    ),
    (
        'PrettyTooltip.lua',
        'function ns.start()\n    if started then return end',
        'function ns.start()\n    if ns._yielded or started then return end',
    ),
    (
        'Panel/Layout.lua',
        '    font:SetText(content)\n    font:Show()\n    return math.max(size + 2, font:GetStringHeight() or 0)\nend',
        '    font:SetText(content)\n    font:Show()\n    local numLines = font.GetNumLines and font:GetNumLines() or 1\n    return math.max(size + 2, numLines * (size + 3), font:GetStringHeight() or 0)\nend',
    ),
    (
        'Panel/Layout.lua',
        '''    local width = textWidth(font, text)
    if texturesCounted then return width end
    local _, textures = text:gsub("|T", "")
    return width + textures * (size + 2)
end

local function measureStyled(panel, text, style)
    if style.caps then text = capitalize(text) end
    return measure(panel, text, style.size, style.font, style.flags)
end

local function rowWidth(panel, row, style)
    if row.blank then return 0 end
    style = asStyle(style, panel)
    local width = measureStyled(panel, row.left, style)
    if row.right and row.right ~= "" then
        -- The 2 matches the slack drawRow gives the right column.
        return width + COLUMN_GAP + measureStyled(panel, row.right, style) + 2
    end
    return width
end

local function headerInsets(indent, panel)
    if ns.option("iconRight", panel and panel.tooltipType) then return 0, indent end
    return indent, 0
end

local function drawRow(panel, row, y, style, color, indent, gap, rightIndent)
    style = asStyle(style, panel)
    local left = row.left
    local right = row.right
    local leftColor = row.color or color
    indent, gap, rightIndent = indent or 0, rowGap(gap or 3, panel), rightIndent or 0
    -- What the row leaves under its letters, its line's leading and the gap:
    -- a divider or rule after it counts this in (Panel/Render.lua).
    local lineHeight = math.floor(style.size * 1.15 + .5)
    panel.rowTail = lineHeight - style.size + gap
    -- A blank row, as another addon's between its sections: one empty line.
    if row.blank then return y + lineHeight + gap end
    local w = panel.width - 2 * pad(panel) - indent - rightIndent
    if right and right ~= "" then
        local rightWidth = math.min(measureStyled(panel, right, style) + 2,
            math.max(w * .5, w - measureStyled(panel, left, style) - COLUMN_GAP))
        local leftHeight = styledAt(panel, left, pad(panel) + indent, y,
            w - rightWidth - COLUMN_GAP, style, leftColor)
        local rightHeight = styledAt(panel, right, panel.width - pad(panel) - rightIndent - rightWidth, y,
            rightWidth, style, row.rightColor or leftColor, "RIGHT")
        return y + math.max(leftHeight, rightHeight) + gap
    end
    return y + styledAt(panel, left, pad(panel) + indent, y, w, style, leftColor) + gap
end''',
        '''    local width = textWidth(font, text)
    if texturesCounted then
        if text:find("|T", 1, true) then return width + 4 end
        return width
    end
    local _, textures = text:gsub("|T", "")
    return width + textures * (size + 2)
end

local function measureStyled(panel, text, style)
    if style.caps then text = capitalize(text) end
    return measure(panel, text, style.size, style.font, style.flags)
end

local function rowWidth(panel, row, style)
    if row.blank then return 0 end
    style = asStyle(style, panel)
    local width = measureStyled(panel, row.left, style)
    if row.right and row.right ~= "" then
        -- Left & right columns each keep 4px slack so CJK + inline |T| icons never wrap the last character.
        return width + 4 + COLUMN_GAP + measureStyled(panel, row.right, style) + 4
    end
    return width + 2
end

local function headerInsets(indent, panel)
    if ns.option("iconRight", panel and panel.tooltipType) then return 0, indent end
    return indent, 0
end

local function drawRow(panel, row, y, style, color, indent, gap, rightIndent)
    style = asStyle(style, panel)
    local left = row.left
    local right = row.right
    local leftColor = row.color or color
    indent, gap, rightIndent = indent or 0, rowGap(gap or 3, panel), rightIndent or 0
    -- What the row leaves under its letters, its line's leading and the gap:
    -- a divider or rule after it counts this in (Panel/Render.lua).
    local lineHeight = math.floor(style.size * 1.15 + .5)
    panel.rowTail = lineHeight - style.size + gap
    -- A blank row, as another addon's between its sections: one empty line.
    if row.blank then return y + lineHeight + gap end
    local w = panel.width - 2 * pad(panel) - indent - rightIndent
    if right and right ~= "" then
        local leftNeed = measureStyled(panel, left, style) + 4
        local rightNeed = measureStyled(panel, right, style) + 4
        local avail = math.max(32, w - COLUMN_GAP)
        local rightWidth
        if leftNeed + rightNeed <= avail then
            rightWidth = rightNeed
        else
            rightWidth = math.min(rightNeed, math.max(avail * .5, avail - leftNeed))
        end
        local leftWidth = math.max(16, avail - rightWidth)
        local leftHeight = styledAt(panel, left, pad(panel) + indent, y,
            leftWidth, style, leftColor)
        local rightHeight = styledAt(panel, right, panel.width - pad(panel) - rightIndent - rightWidth, y,
            rightWidth, style, row.rightColor or leftColor, "RIGHT")
        return y + math.max(leftHeight, rightHeight) + gap
    end
    return y + styledAt(panel, left, pad(panel) + indent, y, w, style, leftColor) + gap
end''',
    ),
    (
        'Panel/Render.lua',
        '''local ticker = CreateFrame("Frame")
local elapsedSince = 0
local updateLive = ui.probe("live update", function()
    for panel, update in pairs(live) do
        if panel:IsShown() then update() else live[panel] = nil end
    end
end)
ticker:SetScript("OnUpdate", function(_, elapsed)
    elapsedSince = elapsedSince + elapsed
    if elapsedSince < .1 then return end
    elapsedSince = 0
    if next(live) then updateLive() end
end)

local function setLive(panel, update)
    live[panel] = update
end''',
        '''local ticker = CreateFrame("Frame")
ticker:Hide()
local elapsedSince = 0
local updateLive = ui.probe("live update", function()
    for panel, update in pairs(live) do
        if panel:IsShown() then update() else live[panel] = nil end
    end
    if next(live) == nil then ticker:Hide() end
end)
ticker:SetScript("OnUpdate", function(_, elapsed)
    elapsedSince = elapsedSince + elapsed
    if elapsedSince < .1 then return end
    elapsedSince = 0
    if next(live) then updateLive() else ticker:Hide() end
end)

local function setLive(panel, update)
    live[panel] = update
    if update then
        ticker:Show()
    elseif next(live) == nil then
        ticker:Hide()
    end
end''',
    ),
    (
        'Integration/Hooks.lua',
        '''        panel.hooked = true
        panel:SetScript("OnUpdate", probe("panel update", function(self, elapsed)
            if not util.canModify(tooltip) then native.cancelFade(self); self:Hide(); return end
            if native.updateFade(tooltip, self, elapsed) then return end
            local alpha = util.number((util.call(tooltip.GetAlpha, tooltip)))
            if self.nativeAlpha and not alpha then
                self.nativeAlpha = nil
                restoreNative(tooltip)
                return
            end
            if self.nativeAlpha and alpha ~= 0 then
                tooltip:SetAlpha(0)
            end
            self.elapsed = (self.elapsed or 0) + elapsed
            if self.elapsed < .25 then return end
            self.elapsed = 0
            -- Lines added, or rewritten in place, as the talent window does
            -- after the game fills the tooltip.
            local function changed()
                return not self.comparisonPending and not self.restorePending and not self.contentPending
                    and tooltip:IsShown() and self.data and (tooltip:NumLines() ~= self.lineCount
                    or (self.fingerprint and self.fingerprint ~= fingerprint(tooltip, self.data)))
            end
            if changed() then
                C_Timer.After(0, probe("timer content check", function()
                    if showsDataType(tooltip, self) and changed() then update(tooltip, self.data) end
                end))
            end
        end))''',
        '''        local function panelContentChanged(p)
            return not p.comparisonPending and not p.restorePending and not p.contentPending
                and tooltip:IsShown() and p.data and (tooltip:NumLines() ~= p.lineCount
                or (p.fingerprint and p.fingerprint ~= fingerprint(tooltip, p.data)))
        end
        local function deferredContentCheck()
            if showsDataType(tooltip, panel) and panelContentChanged(panel) then update(tooltip, panel.data) end
        end
        local deferredContentCheckProbed = probe("timer content check", deferredContentCheck)
        panel.hooked = true
        panel:SetScript("OnUpdate", probe("panel update", function(self, elapsed)
            if not util.canModify(tooltip) then native.cancelFade(self); self:Hide(); return end
            if native.updateFade(tooltip, self, elapsed) then return end
            local alpha = util.number((util.call(tooltip.GetAlpha, tooltip)))
            if self.nativeAlpha and not alpha then
                self.nativeAlpha = nil
                restoreNative(tooltip)
                return
            end
            if self.nativeAlpha and alpha ~= 0 then
                tooltip:SetAlpha(0)
            end
            self.elapsed = (self.elapsed or 0) + elapsed
            if self.elapsed < .25 then return end
            self.elapsed = 0
            -- Lines added, or rewritten in place, as the talent window does
            -- after the game fills the tooltip.
            if panelContentChanged(self) then
                C_Timer.After(0, deferredContentCheckProbed)
            end
        end))''',
    ),
    (
        'Panel/Layout.lua',
        'if not ns.Locale.supported or not (TooltipDataProcessor and Enum and Enum.TooltipDataType) then',
        'if ns._yielded or not ns.Locale.supported or not (TooltipDataProcessor and Enum and Enum.TooltipDataType) then',
    ),
    (
        'Panel/Layout.lua',
        '''    panel.host = host
    panels[tooltip] = panel''',
        '''    panel.host = host
    -- 战斗中隐藏提示（kkowoUI 提示框设置）：对 PrettyTooltip 的主卡片同样生效，
    -- 与原生 GameTooltip 的 hideInCombat 行为保持一致，而不是只隐藏原生提示。
    if panel.HookScript then
        panel:HookScript("OnShow", function(self)
            local ui = ns.ui
            if ui and ui.hideInCombat and _G.InCombatLockdown and _G.InCombatLockdown() then
                self:Hide()
            end
        end)
    end
    panels[tooltip] = panel''',
    ),
    (
        'Integration/Hooks.lua',
        '''local function update(tooltip, data, model)
    if not util.canModify(tooltip) or native.isParked(tooltip) then return end''',
        '''local function update(tooltip, data, model)
    if not util.canModify(tooltip) or native.isParked(tooltip) then return end
    if ui.hideInCombat and _G.InCombatLockdown and _G.InCombatLockdown() then
        restoreNative(tooltip)
        if tooltip.Hide then pcall(tooltip.Hide, tooltip) end
        return
    end''',
    ),
    (
        'Core/Settings.lua',
        '    { label = "Mail", editor = "mail", restyle = "mailPanels", types = {} },',
        '    { label = "Mailbox", editor = "mail", restyle = "mailPanels", types = {} },',
    ),
    (
        'UI/Samples.lua',
        '''    { key = "mail", label = "Mail", dataType = "mail", model = "mailModel", first = "mailTitle", noun = "mail",
        noLookup = true, samples = { { label = "Attachments", fields = {
            attachments = {
                { link = "|cffffffffCooked Crab Claw|r", count = 9, icon = { item = 2682 },
                    prices = { { left = "Vendor", right = { money = 25 } }, { left = "Auction", right = { money = 97 } } } },
                { link = "|cff1eff00Pyrite|r", count = 5, icon = { item = 249391 },
                    prices = { { left = "Vendor", right = { money = 100 } }, { left = "Auction", right = { money = 109 } } } },
            }, totals = { { left = "Total: 14 items", right = { money = 1418 } } },
        } } } },''',
        '''    { key = "mail", label = "Mailbox", dataType = "mail", model = "mailModel", first = "mailTitle", noun = "mail",
        noLookup = true, samples = { { label = "Attachments", fields = {
            attachments = {
                { link = "|cffffffff" .. L["Cooked Crab Claw"] .. "|r", count = 9, icon = { item = 2682 },
                    prices = { { left = L["Vendor"], right = { money = 25 } }, { left = L["Auction"], right = { money = 97 } } } },
                { link = "|cff1eff00" .. L["Pyrite"] .. "|r", count = 5, icon = { item = 249391 },
                    prices = { { left = L["Vendor"], right = { money = 100 } }, { left = L["Auction"], right = { money = 109 } } } },
            }, totals = { { left = L["Total: 14 items"], right = { money = 1418 } } },
        } } } },''',
    ),
    (
        'UI/Options.lua',
        '''    page.name = "PrettyTooltip"
    -- Created hidden, or the settings window never fires OnShow on first open.
    page:Hide()
    local pageTitle = page:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    pageTitle:SetPoint("TOPLEFT", 16, -16)
    pageTitle:SetText("PrettyTooltip")''',
        '''    page.name = L["PrettyTooltip"]
    -- Created hidden, or the settings window never fires OnShow on first open.
    page:Hide()
    local pageTitle = page:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    pageTitle:SetPoint("TOPLEFT", 16, -16)
    pageTitle:SetText(L["PrettyTooltip"])''',
    ),
    (
        'UI/Commands.lua',
        'print("PrettyTooltip: Pretty panels use frame anchors. Select Blizzard layout in the options to use Blizzard tooltips.")',
        'print(ns.L["PrettyTooltip: Pretty panels use frame anchors. Select Blizzard layout in the options to use Blizzard tooltips."])',
    ),
]


def extract_src(src_path):
    """返回 (src_dir, temp_dir_or_none)。支持目录或 zip 包。"""
    if os.path.isdir(src_path):
        return src_path, None
    if os.path.isfile(src_path) and src_path.lower().endswith('.zip'):
        tmp = tempfile.mkdtemp(prefix='kkowo_ptip_')
        with zipfile.ZipFile(src_path, 'r') as z:
            for member in z.infolist():
                norm = os.path.normpath(member.filename)
                if norm.startswith('..') or os.path.isabs(norm):
                    raise ValueError(f'不安全的 zip 路径: {member.filename}')
            z.extractall(tmp)
        cand = os.path.join(tmp, 'PrettyTooltip')
        if os.path.isdir(cand):
            return cand, tmp
        for ent in os.listdir(tmp):
            p = os.path.join(tmp, ent)
            if os.path.isdir(p) and os.path.isfile(os.path.join(p, 'PrettyTooltip.lua')):
                return p, tmp
        shutil.rmtree(tmp, ignore_errors=True)
        raise SystemExit(f'压缩包内找不到 PrettyTooltip 目录：{src_path}')
    raise SystemExit(f'找不到 PrettyTooltip 源路径：{src_path}')


def parse_camelot_toc(toc_path):
    raw = open(toc_path, encoding='utf-8').read().replace('\r\n', '\n')
    ver_m = re.search(r'^## Version:\s*(\S+)', raw, re.M)
    version = ver_m.group(1) if ver_m else '1.5.0'
    files = []
    for ln in raw.split('\n'):
        s = ln.strip()
        if not s or s.startswith('#'):
            continue
        files.append(s)
    return version, files


def build_toc(version, vendor_files):
    lines = [
        '## Interface: 16001',
        '## AllowLoadGameType: camelot',
        '## Title: |cffdca77fkkowoUI|r 悬浮提示引擎',
        f'## Notes: kkowoUI 现代悬浮提示引擎（基于 MIT 协议整合 PrettyTooltip v{version}，保留原作者署名与 /ptip 样式编辑器）',
        '## Author: FallenShard (PrettyTooltip, MIT) & Mei (kkowoUI Integration)',
        f'## Version: {version}-kkowo',
        '## X-License: MIT',
        '## X-Upstream: https://github.com/FallenShard/PrettyTooltip',
        r'## IconTexture: Interface\AddOns\kkowoUI_Media\Media\Icons\kkowoUI',
        '## SavedVariables: PrettyTooltipDB, PrettyTooltipCaptures',
        '## OptionalDeps: kkowoUI, PrettyTooltip, Questie, Auctionator, DialogueUI, EllesmereUI, LibSharedMedia-3.0',
        '',
        r'Bridge\Compat.lua',
        '',
    ]
    locale_inserted = False
    for entry in vendor_files:
        # 仅保留核心 Locale/English 与 zhCN，过滤其余 8 个外语本地化文件
        low = entry.replace('/', '\\').lower()
        if low.startswith('locale\\') and not any(k in low for k in ('locale.lua', 'english.lua', 'zhcn.lua')):
            continue
        lines.append('Vendor\\' + entry)
        if low.startswith('locale\\zhcn.lua'):
            lines.append(r'Bridge\TooltipLocaleZh.lua')
            locale_inserted = True
    lines.append('')
    if not locale_inserted:
        lines.append(r'Bridge\TooltipLocaleZh.lua')
    lines.append(r'Bridge\TooltipStyle.lua')
    return '\r\n'.join(lines) + '\r\n'


def build_attribution(version):
    return f"""# Third-Party Attribution — kkowoUI_Tooltip

`kkowoUI_Tooltip` vendors **PrettyTooltip v{version}** (WoW Forever / Camelot edition) under the terms of the **MIT License**.

- **Upstream Project**: PrettyTooltip (`https://github.com/FallenShard/PrettyTooltip`)
- **Upstream Author**: Copyright (c) 2026 FallenShard
- **License**: MIT License (full text preserved verbatim in [LICENSE](LICENSE) and [Vendor/LICENSE](Vendor/LICENSE))

## Minimal Integration Adaptations
To avoid addon folder conflicts with NetEase DD while keeping upstream updates easy to merge, {len(ART_PATCHES)} automated adaptations in `Vendor/` are applied by `Tools/sync_vendored_tooltip.py`:
1. `Vendor/Data/Stats.lua`, `Vendor/Panel/Layout.lua`, `Vendor/Tooltips/Item.lua`, `Vendor/Tooltips/Unit.lua`: resolve `art\\` via `ns._artPath` instead of a hardcoded `Interface\\AddOns\\PrettyTooltip\\art\\` path.
2. `Vendor/PrettyTooltip.lua` and `Vendor/Panel/Layout.lua`: respect `ns._yielded` set by `Bridge/Compat.lua` if a standalone `PrettyTooltip` addon is loaded or enabled.
3. `Vendor/Panel/Layout.lua` and `Vendor/Integration/Hooks.lua`: CJK multi-line height floor (`GetNumLines`), 4px column slack for inline `|T|` icons, idle `OnUpdate` ticker sleep, and `hideInCombat` early exit.
4. `Vendor/Core/Settings.lua`, `Vendor/UI/Samples.lua`, `Vendor/UI/Options.lua`, `Vendor/UI/Commands.lua`: disambiguate `Mail` (armor) vs `Mailbox` (mail panel) and route hardcoded UI strings through `ns.L`.
5. Retail-only files under upstream `Retail/` are omitted (not loaded on WoW Forever `16001/camelot`).
"""


def main():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    ap = argparse.ArgumentParser(description='MIT 合规同步 PrettyTooltip 至 Addon/kkowoUI_Tooltip')
    ap.add_argument('--src', default=DEFAULT_SRC, help='PrettyTooltip 源码目录或 Release zip')
    args = ap.parse_args()

    src_dir, tmp_dir = extract_src(args.src)
    parent_dir = os.path.dirname(os.path.abspath(DST_ROOT))
    os.makedirs(parent_dir, exist_ok=True)
    stage_dir = tempfile.mkdtemp(prefix='_kkowo_tooltip_stage_', dir=parent_dir)
    try:
        toc_path = os.path.join(src_dir, 'PrettyTooltip_Camelot.toc')
        if not os.path.isfile(toc_path):
            raise SystemExit(f'源目录缺少 PrettyTooltip_Camelot.toc：{src_dir}')
        lic_path = os.path.join(src_dir, 'LICENSE')
        if not os.path.isfile(lic_path):
            raise SystemExit(f'源目录缺少 LICENSE（MIT 合规必须保留）：{src_dir}')

        version, vendor_files = parse_camelot_toc(toc_path)

        vendor_dst = os.path.join(stage_dir, 'Vendor')
        bridge_dst = os.path.join(stage_dir, 'Bridge')
        os.makedirs(vendor_dst, exist_ok=True)
        os.makedirs(bridge_dst, exist_ok=True)

        # 保留现有 Bridge/ 下的全部自研文件（TooltipStyle.lua、TooltipLocaleZh.lua 等），绝不丢失（P45-09）
        old_bridge = os.path.join(DST_ROOT, 'Bridge')
        if os.path.isdir(old_bridge):
            for fn in sorted(os.listdir(old_bridge)):
                src_b = os.path.join(old_bridge, fn)
                if os.path.isfile(src_b) and fn != 'Compat.lua':
                    shutil.copy2(src_b, os.path.join(bridge_dst, fn))

        # 复制除 Retail / *.toc / DD 元数据外的全部原版文件到暂存目录
        copied = 0
        for root_dp, dirs, files in os.walk(src_dir):
            dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
            rel_dir = os.path.relpath(root_dp, src_dir)
            out_dir = vendor_dst if rel_dir == '.' else os.path.join(vendor_dst, rel_dir)
            os.makedirs(out_dir, exist_ok=True)
            for fn in files:
                if fn in SKIP_FILES or fn.endswith('.toc'):
                    continue
                shutil.copy2(os.path.join(root_dp, fn), os.path.join(out_dir, fn))
                copied += 1

        # 根目录保留原版 MIT LICENSE 与 ATTRIBUTION.md
        shutil.copy2(lic_path, os.path.join(stage_dir, 'LICENSE'))
        open(os.path.join(stage_dir, 'ATTRIBUTION.md'), 'w', encoding='utf-8', newline='\n').write(build_attribution(version))
        open(os.path.join(bridge_dst, 'Compat.lua'), 'w', encoding='utf-8', newline='\n').write(COMPAT_LUA)
        open(os.path.join(stage_dir, 'kkowoUI_Tooltip.toc'), 'w', encoding='utf-8', newline='').write(build_toc(version, vendor_files))

        # 在暂存目录内应用全部极小适配：任一锚点失败时 DST_ROOT 纹丝不动（原子化）
        for rel, old, new in ART_PATCHES:
            p = os.path.join(vendor_dst, *rel.split('/'))
            raw_b = open(p, 'rb').read()
            has_bom = raw_b.startswith(b'\xef\xbb\xbf')
            raw = raw_b.decode('utf-8-sig')
            crlf = '\r\n' in raw
            norm = raw.replace('\r\n', '\n')
            cnt = norm.count(old)
            if cnt != 1:
                raise SystemExit(f'适配锚点异常：{rel} 匹配数={cnt}')
            norm = norm.replace(old, new, 1)
            out = norm.replace('\n', '\r\n') if crlf else norm
            data = (b'\xef\xbb\xbf' if has_bom else b'') + out.encode('utf-8')
            open(p, 'wb').write(data)

        # 全部校验通过后：将旧 DST_ROOT 整夹移入 backups（绝不 rmtree 删除），再移入暂存目录
        if os.path.isdir(DST_ROOT):
            ts = datetime.datetime.now().strftime('%Y%m%d_%H%M%S')
            os.makedirs(BACKUP_ROOT, exist_ok=True)
            bk_dst = os.path.join(BACKUP_ROOT, f'kkowoUI_Tooltip_before_sync_{ts}')
            shutil.move(DST_ROOT, bk_dst)
            print(f'[BACKUP] 已将旧目录移入备份：{bk_dst}')
        shutil.move(stage_dir, DST_ROOT)
        stage_dir = None

        print(f'[OK] 已生成 MIT 合规 Addon/kkowoUI_Tooltip（上游 PrettyTooltip v{version}，{copied} 个原版文件 + Bridge + LICENSE + ATTRIBUTION.md）')
        return 0
    finally:
        if stage_dir and os.path.isdir(stage_dir):
            shutil.rmtree(stage_dir, ignore_errors=True)
        if tmp_dir:
            shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())
