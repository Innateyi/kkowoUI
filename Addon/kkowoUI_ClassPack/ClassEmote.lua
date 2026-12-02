----------------------------------------------------------------------
--  kkowoUI_ClassPack — ClassEmote.lua
--  趣味职业表情喊话（9 职业定制文案 + 喝水回蓝/复活/招牌技能 + /kk emote 宏与编辑器）
--    • 100% 12.x 保密值与 InChatMessagingLockdown 安全
--    • 副本内自动发 /e 橙色表情；野外组队自动切换小队/团队；单人不刷屏
----------------------------------------------------------------------
local _G = _G
local F = _G.kkowoUI
if not F then return end

local ipairs, math_floor, math_random, pcall, tostring, type =
    ipairs, math.floor, math.random, pcall, tostring, type
local string_byte, string_format = string.byte, string.format
local table_concat = table.concat
local CreateFrame = _G.CreateFrame

local mod = F.RegisterModule("classEmote", {
    title = "职业表情喊话",
    desc = "按职业发送坐下喝水、复活、传送门与招牌技能表情喊话。",
    group = "class",
    order = 30,
    defaults = {
        enabled = true,
        channelMode = "smart",   -- "smart" | "instance_emote" | "emote_only"
        enableDrink = true,
        drinkManaMax = 85,
        enableUtility = true,
        enableCombat = true,
        cooldown = 20,
        customLines = {},
        macros = {},
    },
})

local DRINK_SPELL_IDS = {
    [430] = true, [431] = true, [432] = true,
    [1133] = true, [1135] = true, [1137] = true,
    [22734] = true, [25696] = true, [26261] = true,
    [26402] = true, [26473] = true, [27089] = true,
    [29007] = true, [43182] = true, [43183] = true,
    [46755] = true, [57073] = true, [61830] = true,
    [167152] = true, [192002] = true, [274914] = true,
}

local CLASS_PRESETS = {
    PRIEST = {
        drink = {
            "一位法力仅剩{mana}的疲惫医师开始回蓝，看起来对队友的死活并不关心",
            "法力只剩{mana}了，默默坐下喝水——现在谁掉血谁自己负责",
            "蓝条见底（{mana}），圣光暂时打烊，请各位施主自求多福",
        },
        utility = {
            "正在施放【{spell}】拉起 {target}，下次站火里记得交挂号费",
            "叹了口气开始吟唱【{spell}】，把 {target} 从天使姐姐手里抢回来",
        },
        combat = {
            "释放了【{spell}】，圣光保佑大家别乱引怪！",
        },
        spells = {
            ["能量灌注"] = { "把【能量灌注】塞进了 {target} 怀里，快打输出别浪费！" },
            ["暗影魔"]   = { "放出了加班狗【暗影魔】，替疲惫的牧师咬回几口蓝" },
            ["渐隐术"]   = { "发动【渐隐术】瞬间降低存在感：别看我，看坦克！" },
            ["心灵尖啸"] = { "忍不住尖叫出【心灵尖啸】，周围的怪被吓得四散奔逃" },
        },
    },
    PALADIN = {
        drink = {
            "一位法力仅剩{mana}的圣光骑士蹲下来喝水，圣光说今天先歇会儿",
            "蓝量仅剩{mana}，正在给圣光电池充电，请坦克手下留情",
        },
        utility = {
            "高举双手对 {target} 施放【{spell}】，圣光叫你起来继续搬砖！",
        },
        combat = {
            "高喊一声为了圣光，施放了【{spell}】！",
        },
        spells = {
            ["圣疗术"]   = { "掏出全部家底对 {target} 拍下【圣疗术】，这条命算圣光借你的！" },
            ["保护祝福"] = { "给 {target} 套上了【保护祝福】，物理怪现在拿你毫无办法" },
            ["保护之手"] = { "给 {target} 套上了【保护之手】，物理怪现在拿你毫无办法" },
            ["圣盾术"]   = { "撑起无敌金身【圣盾术】，优雅地原地看戏几秒" },
            ["自由祝福"] = { "给 {target} 挂上【自由祝福】，快跑，别回头！" },
        },
    },
    DRUID = {
        drink = {
            "一位法力仅剩{mana}的大自然打工仔蹲地喝水，回春术暂时缺货",
            "蓝条仅剩{mana}，正在原地光合作用回蓝，请勿打扰",
        },
        utility = {
            "呼唤翡翠梦境对 {target} 施放【{spell}】，大自然不允许你现在躺平",
        },
        combat = {
            "借着自然之力施放了【{spell}】！",
        },
        spells = {
            ["激活"] = { "给 {target} 塞了一管【激活】，蓝条满血复活！" },
            ["复生"] = { "紧急对 {target} 拍下战复【复生】，快爬起来干活！" },
            ["宁静"] = { "展开双臂吟唱【宁静】，全体站好接受大自然洗礼" },
        },
    },
    SHAMAN = {
        drink = {
            "一位法力仅剩{mana}的元素萨满坐下喝水，图腾都在替主人叹气",
            "蓝量只剩{mana}，元素们拒绝免费加班，先喝两口水",
        },
        utility = {
            "呼唤先祖对 {target} 施放【{spell}】，醒醒，工资还没结呢",
        },
        combat = {
            "引动四方元素施放了【{spell}】！",
        },
        spells = {
            ["嗜血"]         = { "拉响了【嗜血】号角！全员红眼爆发，冲啊！" },
            ["英勇"]         = { "拉响了【英勇】号角！全员红眼爆发，冲啊！" },
            ["法力之潮图腾"] = { "插下了【法力之潮图腾】，法系兄弟快过来蹭蓝！" },
        },
    },
    MAGE = {
        drink = {
            "一位法力仅剩{mana}的移动饮水机正在给自己续杯，喝完这口再轰",
            "蓝量仅剩{mana}，正在猛灌自己搓的矿泉水，别开怪！",
        },
        utility = {
            "挥动法杖施放【{spell}】，要蹭车的抓紧，过时不候！",
        },
        combat = {
            "念动奥术咒语施放了【{spell}】！",
        },
        spells = {
            ["变形术"]   = { "把 {target} 变成了可爱的绵羊【变形术】，手滑破羊自觉罚款！" },
            ["唤醒"]     = { "原地旋转【唤醒】吸蓝，请勿打断大型充电现场" },
            ["寒冰屏障"] = { "把自己冻进了【寒冰屏障】，变成了一块安静的冰雕" },
        },
    },
    WARLOCK = {
        drink = {
            "一位法力仅剩{mana}的术士放弃了分流自残，老老实实坐下喝水",
            "蓝量仅剩{mana}，为了不把治疗气哭，决定体面地喝口水",
        },
        utility = {
            "正在进行黑暗仪式【{spell}】，大家快帮忙点一下！",
        },
        combat = {
            "低声念出暗影咒文施放了【{spell}】！",
        },
        spells = {
            ["召唤仪式"]   = { "架起了【召唤仪式】，速来两位壮丁点门拉人！" },
            ["灵魂之井"]   = { "摆出了【灵魂之井】，绿糖管够，吃完记得给好评" },
            ["制造灵魂石"] = { "搓出了一块散发微光的灵魂石，准备给队友上保险" },
            ["放逐术"]     = { "将 {target} 塞进了异次元【放逐术】，先让它冷静一会" },
        },
    },
    HUNTER = {
        drink = {
            "一位法力仅剩{mana}的猎人蹲下来喝水，宠物在一旁无聊地抠脚",
            "蓝条只剩{mana}，先喝口水再继续给怪修脚",
        },
        utility = {
            "吹响口哨施放【{spell}】，呼唤忠实伙伴归队",
        },
        combat = {
            "拉满弓弦施放了【{spell}】！",
        },
        spells = {
            ["假死"]     = { "演技爆发，一个标准【假死】原地躺平，怪们居然信以为真" },
            ["误导"]     = { "把仇恨礼盒精准打包送给了 {target}，请查收【误导】" },
            ["宁神射击"] = { "一发精准的【宁神射击】给 {target} 降了降火气" },
        },
    },
    WARRIOR = {
        drink = {
            "默默蹲下来喝了口水，虽然没有蓝条但气氛不能输",
        },
        utility = {
            "发出一声震耳欲聋的【{spell}】，振奋全队士气！",
        },
        combat = {
            "怒吼着施放了【{spell}】！",
        },
        spells = {
            ["破釜沉舟"] = { "咬牙拍下【破釜沉舟】强行续命，治疗快看我一眼！" },
            ["盾墙"]     = { "举起大盾开启【盾墙】，现在就算天塌下来也能顶住" },
            ["嘲讽"]     = { "冲着 {target} 大喊一声【嘲讽】：有本事冲我来！" },
            ["挑战怒吼"] = { "发动【挑战怒吼】把全场仇恨都揽到了自己怀里！" },
        },
    },
    ROGUE = {
        drink = {
            "躲在阴影角落里喝了口水，假装自己是个优雅的法系",
        },
        utility = {
            "鬼鬼祟祟地施放了【{spell}】",
        },
        combat = {
            "从阴影中闪现施放了【{spell}】！",
        },
        spells = {
            ["嫁祸诀窍"] = { "顺手把【嫁祸诀窍】塞给 {target}，锅你背，伤害我来打" },
            ["消失"]     = { "扔出一把烟雾弹【消失】得无影无踪，剩下的交给兄弟们了" },
            ["闷棍"]     = { "悄悄给 {target} 敲了一记【闷棍】，大家先别碰它！" },
            ["脚踢"]     = { "干脆利落一记【脚踢】打断了 {target} 的读条！" },
        },
    },
}

local FALLBACK_PRESET = {
    drink = { "法力仅剩{mana}，正在坐下回蓝，请稍等片刻" },
    utility = { "正在施放【{spell}】" },
    combat = { "施放了【{spell}】" },
    spells = {},
}

local UTILITY_PATTERNS = {
    "复活术", "救赎", "先祖之魂", "复生",
    "灵魂石", "召唤仪式", "灵魂之井",
    "传送门：", "传送门:", "造餐术", "造水术", "造食术",
    "Resurrection", "Redemption", "Ancestral Spirit", "Rebirth",
    "Ritual of Summoning", "Ritual of Souls", "Portal:",
}

local DEFAULT_MACROS = {
    ["1"] = "法力仅剩{mana}，先原地回口蓝，各位请稳住！",
    ["2"] = "正在对 {target} 施放关键支援，请留意走位！",
    ["3"] = "已经准备就绪，随时可以开怪！",
}

local EDIT_CATEGORIES = {
    { key = "drink",   label = "坐下喝水回蓝" },
    { key = "utility", label = "复活与团队功能" },
    { key = "combat",  label = "招牌技能兜底文案" },
    { key = "macro1",  label = "快捷宏 1" },
    { key = "macro2",  label = "快捷宏 2" },
    { key = "macro3",  label = "快捷宏 3" },
}

local wasDrinking = false
local lastSentAt = {}
local lastLineIdx = {}
local editorFrame = nil
local lastSentTargetBySpell = {}

local function CutUTF8Bytes(s, maxBytes)
    if type(s) ~= "string" then return "" end
    if #s <= maxBytes then return s end
    local pos, lastGood = 1, 0
    local len = #s
    while pos <= len do
        local b = string_byte(s, pos)
        local step = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
        if pos + step - 1 > maxBytes then break end
        lastGood = pos + step - 1
        pos = pos + step
    end
    return s:sub(1, lastGood)
end

local function Trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function GetClassPreset()
    local cls = F.GetPlayerClass()
    return CLASS_PRESETS[cls] or FALLBACK_PRESET, cls
end

local function GetManaPct()
    if not (_G.UnitPowerType and _G.UnitPower and _G.UnitPowerMax) then return nil end
    local pType = F.PlainNumber(_G.UnitPowerType("player"), nil)
    if pType ~= 0 then return nil end
    local cur = F.PlainNumber(_G.UnitPower("player", 0), nil)
    local max = F.PlainNumber(_G.UnitPowerMax("player", 0), nil)
    if not (cur and max and max > 0) then return nil end
    local pct = math_floor((cur / max) * 100 + 0.5)
    if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
    return pct
end

local function SplitLines(raw)
    local out = {}
    if type(raw) ~= "string" or raw == "" then return out end
    for line in (raw:gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do
        local t = Trim(line)
        if t ~= "" then out[#out + 1] = t end
    end
    return out
end

local function GetCategoryLines(catKey)
    local db = mod:GetDB()
    local preset, cls = GetClassPreset()
    if catKey == "macro1" or catKey == "macro2" or catKey == "macro3" then
        local idx = catKey:sub(6)
        local custom = type(db.macros) == "table" and db.macros[idx]
        if type(custom) == "string" and Trim(custom) ~= "" then
            return SplitLines(custom)
        end
        return { DEFAULT_MACROS[idx] or DEFAULT_MACROS["1"] }
    end
    local clsMap = type(db.customLines) == "table" and db.customLines[cls]
    local custom = type(clsMap) == "table" and clsMap[catKey]
    if type(custom) == "string" and Trim(custom) ~= "" then
        local parsed = SplitLines(custom)
        if #parsed > 0 then return parsed end
    end
    return preset[catKey] or FALLBACK_PRESET[catKey] or {}
end

local function PickRandomLine(key, list)
    if type(list) ~= "table" or #list == 0 then return nil end
    if #list == 1 then return list[1] end
    local prev = lastLineIdx[key]
    local idx = math_random(1, #list)
    if idx == prev then idx = (idx % #list) + 1 end
    lastLineIdx[key] = idx
    return list[idx]
end

local function FormatTemplate(tpl, ctx)
    if type(tpl) ~= "string" or tpl == "" then return "" end
    local mp = (ctx and ctx.mana) or GetManaPct()
    local manaStr = mp and (tostring(mp) .. "%") or "少量"
    local tgt = (ctx and ctx.target and ctx.target ~= "") and ctx.target or nil
    if not tgt and _G.UnitExists then
        local okE, exists = pcall(_G.UnitExists, "target")
        if okE and not F.IsSecret(exists) and exists then
            local okN, rawN = pcall(_G.UnitName, "target")
            local tn = okN and F.PlainString(rawN, nil) or nil
            if tn and tn ~= "" then tgt = tn end
        end
    end
    tgt = tgt or "目标"
    local sp = (ctx and ctx.spell and ctx.spell ~= "") and ctx.spell or "技能"
    local out = tpl
    out = out:gsub("{mana}", (manaStr:gsub("%%", "%%%%")))
    out = out:gsub("{target}", (tgt:gsub("%%", "%%%%")))
    out = out:gsub("{spell}", (sp:gsub("%%", "%%%%")))
    return CutUTF8Bytes(Trim(out), 240)
end

local function SafeBoolCall(fn, ...)
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn, ...)
    return ok and not F.IsSecret(v) and v == true
end

local function IsInCombatInstance()
    if type(_G.GetInstanceInfo) ~= "function" then return false end
    local ok, _, iType = pcall(_G.GetInstanceInfo)
    iType = ok and F.PlainString(iType, nil) or nil
    return iType == "party" or iType == "raid" or iType == "scenario" or iType == "arena" or iType == "pvp"
end

local function ResolveGroupChannel()
    if not SafeBoolCall(_G.IsInGroup) then return nil end
    local instCat = _G.LE_PARTY_CATEGORY_INSTANCE
    if instCat and SafeBoolCall(_G.IsInGroup, instCat) then
        return "INSTANCE_CHAT"
    elseif SafeBoolCall(_G.IsInRaid) then
        return "RAID"
    end
    return "PARTY"
end

local function SendEmoteMessage(text, isManual)
    if type(text) ~= "string" or text == "" then return false end
    local ci = _G.C_ChatInfo
    if ci and ci.InChatMessagingLockdown then
        local okL, locked = pcall(ci.InChatMessagingLockdown)
        if okL and not F.IsSecret(locked) and locked == true then return false end
    end
    local sendFn = (ci and ci.SendChatMessage) or _G.SendChatMessage
    if not sendFn then return false end

    local db = mod:GetDB()
    local mode = db.channelMode or "smart"
    local inInst = IsInCombatInstance()
    local grpChan = ResolveGroupChannel()
    local targetChan = nil

    if isManual then
        targetChan = "EMOTE"
    elseif mode == "instance_emote" or mode == "emote_only" then
        if inInst then targetChan = "EMOTE" end
    else
        if inInst then
            targetChan = "EMOTE"
        elseif grpChan then
            targetChan = grpChan
        end
    end

    if not targetChan then return false end
    local ok = pcall(sendFn, text, targetChan)
    return ok == true
end

local function PreviewLocalEmote(text)
    if type(text) ~= "string" or text == "" then return end
    local first, second
    local nameFn = _G.UnitNameUnmodified or _G.UnitName
    if nameFn then first, second = nameFn("player") end
    first = F.PlainString(first, "你")
    second = F.PlainString(second, nil)
    local fullName = (second and second ~= "") and (first .. " " .. second) or first
    local cls = F.GetPlayerClass()
    local c = _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[cls]
    local hex = (c and F.RGBToHex) and F.RGBToHex(c.r, c.g, c.b) or "ffffff"
    local cf = _G.DEFAULT_CHAT_FRAME
    if cf and cf.AddMessage then
        cf:AddMessage(string_format("|cff%s%s|r |cffff8040%s|r", hex, fullName, text))
    end
end

local function IsOnCooldown(cdKey)
    local now = _G.GetTime and _G.GetTime() or 0
    local cd = mod:GetDB().cooldown or 20
    return lastSentAt[cdKey] ~= nil and (now - lastSentAt[cdKey]) < cd
end

local function MarkCooldown(cdKey)
    lastSentAt[cdKey] = _G.GetTime and _G.GetTime() or 0
end

local function IsPlayerDrinkingNow()
    local CA = _G.C_UnitAuras
    if not (CA and CA.GetBuffDataByIndex) then return false end
    for i = 1, 40 do
        local ok, aura = pcall(CA.GetBuffDataByIndex, "player", i)
        if not ok or type(aura) == "nil" then break end
        if not F.IsSecret(aura) and type(aura) == "table" then
            local sid = F.PlainNumber(aura.spellId, nil)
            if sid and DRINK_SPELL_IDS[sid] then return true end
            local name = F.PlainString(aura.name, nil)
            if name and (name:find("喝水", 1, true) or name:find("饮水", 1, true)
                or name:find("Drink", 1, true) or name:find("Refreshment", 1, true)) then
                return true
            end
        end
    end
    return false
end

local function OnPlayerAuraChanged()
    if not mod._active then return end
    local db = mod:GetDB()
    if db.enableDrink == false then wasDrinking = false; return end
    if (_G.InCombatLockdown and _G.InCombatLockdown()) or SafeBoolCall(_G.UnitAffectingCombat, "player") then
        wasDrinking = false
        return
    end
    local drinking = IsPlayerDrinkingNow()
    if drinking and not wasDrinking then
        wasDrinking = true
        local pct = GetManaPct()
        local maxPct = db.drinkManaMax or 85
        if pct and pct <= maxPct and pct < 100 then
            if not IsOnCooldown("drink") then
                local lines = GetCategoryLines("drink")
                local tpl = PickRandomLine("drink", lines)
                if tpl and SendEmoteMessage(FormatTemplate(tpl, { mana = pct }), false) then
                    MarkCooldown("drink")
                end
            end
        end
    elseif not drinking then
        wasDrinking = false
    end
end

local function ResolveSpellName(spellID)
    if not spellID then return nil end
    if _G.C_Spell and _G.C_Spell.GetSpellInfo then
        local ok, info = pcall(_G.C_Spell.GetSpellInfo, spellID)
        if ok and type(info) == "table" then return F.PlainString(info.name, nil) end
    elseif _G.GetSpellInfo then
        local ok, name = pcall(_G.GetSpellInfo, spellID)
        if ok then return F.PlainString(name, nil) end
    end
    return nil
end

local function IsUtilitySpell(spellName)
    if type(spellName) ~= "string" or spellName == "" then return false end
    for _, pat in ipairs(UTILITY_PATTERNS) do
        if spellName:find(pat, 1, true) then return true end
    end
    return false
end

local function RememberSentTarget(_, _, unit, targetName, _, spellID)
    if not mod._active or unit ~= "player" then return end
    local sid = F.PlainNumber(spellID, nil)
    if not sid then return end
    local cleanTarget = F.PlainString(targetName, nil)
    if cleanTarget and cleanTarget ~= "" then
        if cleanTarget:find("-", 1, true) then
            cleanTarget = cleanTarget:match("^([^%-]+)") or cleanTarget
        end
        lastSentTargetBySpell[sid] = cleanTarget
    end
end

local function HandlePlayerSpellConfirmed(_, event, unit, _, spellID)
    if not mod._active or unit ~= "player" then return end
    local sid = F.PlainNumber(spellID, nil)
    if not sid then return end
    local spellName = ResolveSpellName(sid)
    if not spellName or spellName == "" then return end

    local isUtil = IsUtilitySpell(spellName)
    if event == "UNIT_SPELLCAST_START" and not isUtil then return end

    local db = mod:GetDB()
    local preset = GetClassPreset()
    local cleanTarget = lastSentTargetBySpell[sid]
    lastSentTargetBySpell[sid] = nil
    if (not cleanTarget or cleanTarget == "") and _G.UnitExists then
        local okE, ex = pcall(_G.UnitExists, "target")
        if okE and not F.IsSecret(ex) and ex == true and _G.UnitName then
            local okN, tn = pcall(_G.UnitName, "target")
            cleanTarget = okN and F.PlainString(tn, nil) or nil
        end
    end

    local spellMap = preset.spells
    if type(spellMap) == "table" and spellMap[spellName] then
        if (isUtil and db.enableUtility ~= false) or (not isUtil and db.enableCombat ~= false) then
            if not IsOnCooldown("spell:" .. spellName) then
                local tpl = PickRandomLine("spell:" .. spellName, spellMap[spellName])
                if tpl and SendEmoteMessage(FormatTemplate(tpl, { target = cleanTarget, spell = spellName }), false) then
                    MarkCooldown("spell:" .. spellName)
                end
            end
        end
        return
    end

    if db.enableUtility ~= false and isUtil then
        if not IsOnCooldown("utility:" .. spellName) then
            local tpl = PickRandomLine("utility", GetCategoryLines("utility"))
            if tpl and SendEmoteMessage(FormatTemplate(tpl, { target = cleanTarget, spell = spellName }), false) then
                MarkCooldown("utility:" .. spellName)
            end
        end
    end
end

local function OpenTextEditor(catKey)
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        F.Print("|cffe0a24b战斗中无法编辑表情文案，脱战后再试。|r")
        return
    end
    catKey = catKey or "drink"
    if not editorFrame then
        local f = CreateFrame("Frame", "kkowoUI_EmoteEditor", _G.UIParent)
        f:SetSize(460, 260)
        f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 80)
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetFrameLevel(260)
        f:SetToplevel(true)
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        f:Hide()
        F.SkinFrame(f, { window = true })

        local title = F.CreateText(f, "head", "LEFT")
        title:SetPoint("TOPLEFT", 14, -12)
        f._title = title

        local hint = F.CreateText(f, "tiny", "LEFT")
        hint:SetPoint("TOPLEFT", 14, -32)
        hint:SetText("每行一条随机文案，支持占位符：{mana} 法力% · {target} 目标 · {spell} 技能名")

        local closeBtn = F.CreateCloseButton(f, function() f:Hide() end, 22)
        closeBtn:SetPoint("TOPRIGHT", -10, -9)

        local boxHost = CreateFrame("Frame", nil, f)
        boxHost:SetPoint("TOPLEFT", 14, -52)
        boxHost:SetPoint("BOTTOMRIGHT", -14, 46)
        F.SkinFrame(boxHost, { bgAlpha = 0.72 })

        local sf = CreateFrame("ScrollFrame", nil, boxHost, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 6, -6)
        sf:SetPoint("BOTTOMRIGHT", -24, 6)

        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true)
        eb:SetAutoFocus(false)
        eb:SetSize(396, 150)
        eb:SetMaxLetters(1200)
        if eb.SetFont then pcall(eb.SetFont, eb, F.GetFont(), 12, "") end
        if eb.SetTextColor then eb:SetTextColor(0.96, 0.97, 0.99, 1) end
        if eb.SetTextInsets then eb:SetTextInsets(2, 2, 3, 2) end
        eb:SetScript("OnEscapePressed", function()
            eb:ClearFocus()
            f:Hide()
        end)
        sf:SetScrollChild(eb)
        boxHost:EnableMouse(true)
        boxHost:SetScript("OnMouseDown", function() eb:SetFocus() end)
        f:SetScript("OnHide", function()
            pcall(f.StopMovingOrSizing, f)
            if eb.ClearFocus then eb:ClearFocus() end
        end)
        f._eb = eb

        F.RegisterEscapeClose(f)

        local saveBtn = F.CreateButton(f, "保存文案", 26)
        saveBtn:SetSize(96, 26)
        saveBtn:SetPoint("BOTTOMRIGHT", -14, 12)
        saveBtn:SetScript("OnClick", function()
            local key = f._catKey
            if not key then return end
            local txt = Trim(eb:GetText() or "")
            local db = mod:GetDB()
            local preset, cls = GetClassPreset()
            if key == "macro1" or key == "macro2" or key == "macro3" then
                db.macros = type(db.macros) == "table" and db.macros or {}
                local defText = Trim(DEFAULT_MACROS[key:sub(6)] or "")
                db.macros[key:sub(6)] = (txt ~= "" and txt ~= defText) and txt or nil
            else
                db.customLines = type(db.customLines) == "table" and db.customLines or {}
                db.customLines[cls] = type(db.customLines[cls]) == "table" and db.customLines[cls] or {}
                local defList = preset[key] or FALLBACK_PRESET[key] or {}
                local defText = Trim(table_concat(defList, "\n"))
                db.customLines[cls][key] = (txt ~= "" and txt ~= defText) and txt or nil
            end
            F.Print("已保存自定义表情文案，留空时恢复职业默认。")
            f:Hide()
        end)

        local prevBtn = F.CreateButton(f, "本地预览", 26)
        prevBtn:SetSize(96, 26)
        prevBtn:SetPoint("RIGHT", saveBtn, "LEFT", -8, 0)
        prevBtn:SetScript("OnClick", function()
            local lines = SplitLines(eb:GetText() or "")
            local tpl = lines[1] or FALLBACK_PRESET.drink[1]
            PreviewLocalEmote(FormatTemplate(tpl, { mana = GetManaPct() or 31, spell = "复活术" }))
        end)

        local resetBtn = F.CreateButton(f, "恢复职业默认", 26)
        resetBtn:SetSize(110, 26)
        resetBtn:SetPoint("BOTTOMLEFT", 14, 12)
        resetBtn:SetScript("OnClick", function()
            local key = f._catKey
            if not key then return end
            local preset = GetClassPreset()
            if key == "macro1" or key == "macro2" or key == "macro3" then
                eb:SetText(DEFAULT_MACROS[key:sub(6)] or "")
            else
                local def = preset[key] or FALLBACK_PRESET[key] or {}
                eb:SetText(table_concat(def, "\n"))
            end
        end)

        editorFrame = f
    end

    local catLabel = catKey
    for _, c in ipairs(EDIT_CATEGORIES) do
        if c.key == catKey then catLabel = c.label; break end
    end
    editorFrame._catKey = catKey
    editorFrame._title:SetText("编辑表情文案 — " .. catLabel)
    editorFrame._eb:SetText(table_concat(GetCategoryLines(catKey), "\n"))
    editorFrame:Show()
    editorFrame:Raise()
    editorFrame._eb:SetFocus()
end

function mod:FormatTemplate(tpl, ctx)
    return FormatTemplate(tpl, ctx)
end

function mod:GetPresets()
    return CLASS_PRESETS
end

function mod:OpenEditor(catKey)
    OpenTextEditor(catKey)
end

function mod:TriggerCommand(arg)
    local raw = Trim(arg or "")
    local low = raw:lower()
    if low == "preview" or low == "test" then
        local lines = GetCategoryLines("drink")
        local tpl = PickRandomLine("preview", lines) or FALLBACK_PRESET.drink[1]
        PreviewLocalEmote(FormatTemplate(tpl, { mana = GetManaPct() or 31 }))
        F.Print("以上为本地预览；宏用法：/kk emote drink 或 /kk emote 1，编辑文案：/kk emote edit。")
        return
    end
    if low:sub(1, 4) == "edit" then
        local cat = Trim(low:sub(5))
        if cat == "" then cat = "drink" end
        OpenTextEditor(cat)
        return
    end

    local catKey = nil
    if low == "" or low == "drink" or low == "mana" or low == "回蓝" or low == "喝水" then
        catKey = "drink"
    elseif low == "utility" or low == "res" or low == "辅助" or low == "复活" then
        catKey = "utility"
    elseif low == "combat" or low == "skill" or low == "技能" then
        catKey = "combat"
    elseif low == "1" or low == "2" or low == "3" then
        catKey = "macro" .. low
    end

    local msg
    if catKey then
        local lines = GetCategoryLines(catKey)
        local tpl = PickRandomLine("cmd:" .. catKey, lines)
        if not tpl then
            F.Print("该分类暂无文案，可用 /kk emote edit " .. catKey .. " 添加。")
            return
        end
        msg = FormatTemplate(tpl, { mana = GetManaPct() })
    else
        msg = FormatTemplate(raw, { mana = GetManaPct() })
    end
    if msg ~= "" then
        SendEmoteMessage(msg, true)
    end
end

function mod:OnEnable()
    wasDrinking = false
    self:RegisterUnitEvent("UNIT_AURA", "player", OnPlayerAuraChanged)
    self:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player", RememberSentTarget)
    self:RegisterUnitEvent("UNIT_SPELLCAST_START", "player", HandlePlayerSpellConfirmed)
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", HandlePlayerSpellConfirmed)
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function() wasDrinking = false end)
    self:RegisterEvent("PLAYER_REGEN_DISABLED", function()
        if editorFrame then
            if editorFrame._eb and editorFrame._eb.ClearFocus then
                pcall(editorFrame._eb.ClearFocus, editorFrame._eb)
            end
            if editorFrame.StopMovingOrSizing then pcall(editorFrame.StopMovingOrSizing, editorFrame) end
            if editorFrame.Hide then pcall(editorFrame.Hide, editorFrame) end
        end
    end)
end

function mod:OnDisable()
    wasDrinking = false
    if editorFrame then editorFrame:Hide() end
end
