----------------------------------------------------------------------
--  kkowoUI — CombatFX/GlowStyles.lua
--  通过公开 API me.AddGlowStyle 注册「kkowo 呼吸描边」发光样式：
--    • 自动进入 DaylightUI 全局主按钮、目标姓名板外框与冷却管理器发光下拉菜单
--    • 键名："kkowoUI:kkowo_breath"；不做任何 CDM overlay
----------------------------------------------------------------------
local _, F = ...

local math_pi, math_sin, pcall = math.pi, math.sin, pcall

local mod = F.RegisterModule("fxGlowStyles", {
    title = "kkowo 呼吸发光样式",
    desc = "向 DaylightUI 注册「kkowo 柔和呼吸」发光样式，可在按钮、姓名板与冷却管理器中选用。",
    group = "combatfx",
    order = 40,
    defaults = {
        enabled = true,
    },
})

local registered = false

local function RegisterGlowStyle()
    if registered then return true end
    if not (F.me and type(F.me.AddGlowStyle) == "function") then return false end
    local ok, res = pcall(F.me.AddGlowStyle, "kkowo_breath", {
        label = "kkowo 柔和呼吸",
        lap = 2.4,
        draw = function(g, at, lo, hi, size)
            -- 柔和正弦呼吸：四条边框同步起伏 + 对角两点缓慢流动微光
            local wave = 0.5 - 0.5 * math_sin((at or 0) * 2 * math_pi - math_pi * 0.5)
            local aEdge = 0.22 + 0.58 * wave
            for side = 1, 4 do
                g:Edge(side, 0, 1, aEdge, aEdge * 0.85, lo, hi)
            end
            local lead = at or 0
            local opp = (lead + 0.5) % 1
            local lightSz = (size or 18) * (0.85 + 0.30 * wave)
            g:Light(lead, lightSz, hi, 0.72)
            g:Light(opp, lightSz * 0.85, lo, 0.55)
        end,
    })
    if ok and res ~= false then
        registered = true
        return true
    end
    return false
end

function mod:OnEnable()
    RegisterGlowStyle()
end
