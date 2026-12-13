-- WPS 战斗助手 · 暗影牧师「下一步」提示（1.8.0）：屏幕中间一个大图标显示现在该按哪个技能，下面一条瘋狂值条。
-- 和平衡德那套（Balance.lua）同一个思路：插件不能替玩家按键，只亮图标；12.x 战斗中很多数值对插件保密，
-- 每个判断只用三种来路——读（游戏肯说的：冷却、能不能放、按钮发光、技能被替换成什么）、
-- 记（按自己施放记账：每只怪身上的吸血之觸、暗言術：瘋、暗言術：痛，虛無形態还剩几秒，觸手猛擊的层数）、
-- 摆（瘋狂值、目标血量保密时：每种可能各算一遍、各摆一层图标，交给游戏按真实数值挑一层亮）。
--
-- 优先级照 SimulationCraft 至暗之夜分支的暗牧默认动作表（ActionPriorityLists/default/priest_shadow.simc，
-- 2026-09-27 生成；职业模块 2026-12-07）简化，技能数据照 wago.tools 12.1.7.71401：
--   补：目标没有吸血之觸 → 觸手猛擊（有层数，顺带给 6 只怪上吸血之觸）或吸血之觸
--   开：吸血之觸挂着、目标值得开 → 虛無形態（目标快死了先留着）
--   铺：3 只以上、觸手猛擊有层数、上一发已过 12 秒 → 觸手猛擊
--   花：暗言術：瘋——目标身上的瘋快掉了（≤1.5 秒）、心智吞噬者免费、虛無形態里、瘋狂值快满
--       （虛無形態 25 秒内要好时攒到差 5 点才花，留给大招里花）
--   觸手猛擊：吸血之觸剩不到 30%（6.3 秒），或两层快满
--   虛無洪流 → 暗言術：痛（点了喚來夢魘才手动上）→ 虛無衝擊／心靈震爆 → 精神鞭笞：瘋狂
--   → 觸手猛擊（点了虛無幻靈或催狂觸手：好了就用）→ 吸血之觸快掉了 → 暗言術：死（斩杀线）
--   → 虛無箭雨 → 精神鞭笞
--   走位时（GetUnitSpeed > 0）：要读条／引导的（吸血之觸、虛無形態、輝環、心靈震爆、各种鞭笞、虛無洪流）
--   换成瞬发：瘋 → 觸手猛擊 → 虛無箭雨 → 暗言術：死 → 暗言術：痛
local WDA = _G.WPSCombatAssist
if not WDA then return end
local S = {}
WDA.shadow = S
local U, db

local SPEC, POWER = 258, 13                    -- 暗影、瘋狂值（Enum.PowerType.Insanity）
local FONT = "Fonts\\ARHei.ttf"
local SP = {
    vt = 34914, swp = 589, swm = 335467, slam = 1227280, vf = 228260, volley = 1242173, torrent = 263165,
    mb = 8092, vblast = 450215, flay = 15407, mfi = 391403, swd = 32379, halo = 120644,
}
local TAL = {
    nightmare = 1279350,     -- 喚來夢魘：暗言術：痛要自己上
    misery = 238558,         -- 悲慘：吸血之觸顺带暗言術：痛，痛 +5 秒
    distorted = 409044,      -- 扭曲的現實：瘋改成 12 秒
    maddening = 1279353,     -- 催狂觸手：觸手猛擊顺带一份瘋
    apparitions = 1264096,   -- 虛無幻靈（巔峰天赋）
    deathspeaker = 392507,   -- 死語者：斩杀线 20% → 35%
    ancient = 1231346,       -- 遠古瘋狂：虛無形態里每发瘋延长 1.5 秒，最多 5 次
}
local AURA_VF = 194249
local VF_DUR, VF_CD, VF_SOON, VF_EXT, VF_EXT_MAX = 20, 120, 25, 1.5, 5
local VT_DUR, VT_REFRESH = 21, 21 * 0.3
local SWP_DUR, SWP_MISERY = 16, 5
local SWM_DUR, SWM_DR_DUR, SWM_SOON = 6, 12, 1.5
local SLAM_RECHARGE, SLAM_SPREAD, SLAM_CAP_SOON = 15, 12, 3
local MULTI = 3
local GCD = 1.5
local ENEMY_SCAN = 0.25
local ICON, BAR_H = 64, 7
-- 瘋狂值三档（max 一般 100）：b1 离满还多；b2 差 35 以内（快溢出）；b3 差 5 以内
local DEF = { 35, 5 }
local NB = 3
S.LOW_HP, S.LOW_HP_DS = 0.20, 0.35
S.RULES = "1.8.0"

local KIND = {
    dotnew  = { 0.42, 0.64, 0.94, "缺了再补" },
    dot     = { 0.42, 0.64, 0.94, "快到期" },
    vf      = { 0.88, 0.66, 0.29, "开大" },
    cd      = { 0.88, 0.66, 0.29, "好了就按" },
    spread  = { 1.00, 0.86, 0.30, "铺吸血之觸" },
    keep    = { 0.66, 0.55, 0.96, "瘋快掉了" },
    swmnew  = { 0.66, 0.55, 0.96, "上瘋" },
    proc    = { 0.92, 0.47, 0.72, "免费" },
    spend   = { 0.55, 0.58, 0.95, "大招里花" },
    rift    = { 0.55, 0.58, 0.95, "裂隙里花" },
    move    = { 1.00, 0.86, 0.30, "走位 · 瞬发" },
    overcap = { 0.94, 0.58, 0.31, "快溢出" },
    slam    = { 0.24, 0.76, 0.73, "补吸血 · 有层数" },
    slamcap = { 0.94, 0.58, 0.31, "两层快满" },
    torrent = { 0.24, 0.76, 0.73, "好了就按" },
    blast   = { 0.36, 0.78, 0.52, "好了就按" },
    mfi     = { 0.92, 0.47, 0.72, "触发了" },
    exec    = { 0.95, 0.35, 0.35, "斩杀" },
    volley  = { 0.66, 0.55, 0.96, "还有箭雨" },
    fill    = { 0.36, 0.78, 0.52, "攒瘋狂值" },
    far     = { 1.00, 0.86, 0.30, "太远 · Tab 或走近" },
}
S.KIND = KIND

local T = {
    dots = {},                    -- 怪 → { [技能] = 到期时间 }
    targetSerial = 0,
    vfEnd = 0, vfCastAt = -1000, vfExt = 0,
    slamAt = -100,
    charges = 2, maxCharges = 2, rechargeStart = nil, notReadySince = nil, slamCastAt = -100,
    enemies = 0, enemiesAt = -100,
    src = {},
}
local plates = {}
local C = {}
local dec, decLow = {}, {}
for b = 1, NB do dec[b], decLow[b] = {}, {} end
S.T, S.C, S.dec, S.decLow, S.SP = T, C, dec, decLow, SP

------------------------------------------------------------------------
-- 读
------------------------------------------------------------------------
local function Yes(fn, ...) return U.Plain(U.SafeCall(fn, ...)) == true end
local function No(fn, ...) return U.Plain(U.SafeCall(fn, ...)) == false end
local function Num(v)
    if v == nil or U.IsSecret(v) or type(v) ~= "number" then return nil end
    return v
end

local known = {}
local function Known(id)
    if known[id] == nil then known[id] = U.Known(id) and true or false end
    return known[id]
end

local function Override(id)
    local o = U.Plain(U.SafeCall(C_Spell and C_Spell.GetOverrideSpell, id))
    return type(o) == "number" and o > 0 and o or id
end

local function AuraRemain(id, now)
    if not (C_Secrets and C_Secrets.ShouldSpellAuraBeSecret and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID) then
        return nil
    end
    if U.SafeCall(C_Secrets.ShouldSpellAuraBeSecret, id) ~= false then return nil end
    local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
    if not ok then return nil end
    if a == nil then return 0 end
    local exp = not U.IsSecret(a) and type(a) == "table" and Num(a.expirationTime)
    if not exp then return nil end
    return exp == 0 and 999 or math.max(0, exp - now)
end

local function GUIDOf(unit)
    local g = U.SafeCall(UnitGUID, unit)
    if g ~= nil and not U.IsSecret(g) and type(g) == "string" then return g end
    return nil
end

local function TargetLive()
    return Yes(UnitExists, "target") and Yes(UnitCanAttack, "player", "target") and not Yes(UnitIsDeadOrGhost, "target")
end

local function LowLine()
    return Known(TAL.deathspeaker) and S.LOW_HP_DS or S.LOW_HP
end

-- 目标血量低于斩杀线：true / false；nil = 保密
local function TargetLow()
    local hp, mx = Num(U.SafeCall(UnitHealth, "target")), Num(U.SafeCall(UnitHealthMax, "target"))
    if hp and mx and mx > 0 then return hp / mx < LowLine() end
    return nil
end

-- 技能冷却还剩几秒：读不到 = nil
local function CDRemain(id, now)
    local cd = U.SafeCall(C_Spell and C_Spell.GetSpellCooldown, id)
    if type(cd) ~= "table" or U.IsSecret(cd) then return nil end
    local st, du = Num(cd.startTime), Num(cd.duration)
    if not (st and du) then return nil end
    if du <= GCD then return 0 end
    return math.max(0, st + du - now)
end

------------------------------------------------------------------------
-- 记：觸手猛擊层数（2 层，15 秒一层）。能读就读，读不到按施放推算，「冷却中」不保密用来校正
------------------------------------------------------------------------
local function ChargeAdvance(now)
    while T.rechargeStart and T.charges < T.maxCharges and now >= T.rechargeStart + SLAM_RECHARGE do
        T.charges = T.charges + 1
        T.rechargeStart = (T.charges < T.maxCharges) and (T.rechargeStart + SLAM_RECHARGE) or nil
    end
    if T.charges >= T.maxCharges then T.rechargeStart = nil end
end

local function ChargeSync(now)
    local info = U.SafeCall(C_Spell and C_Spell.GetSpellCharges, SP.slam)
    local cur, mx
    if type(info) == "table" and not U.IsSecret(info) then cur, mx = Num(info.currentCharges), Num(info.maxCharges) end
    if cur and mx and mx > 0 then
        local st = Num(info.cooldownStartTime)
        T.charges, T.maxCharges, T.src.charges = cur, mx, "read"
        T.rechargeStart = cur < mx and ((st and st > 0) and st or (T.rechargeStart or now)) or nil
        return
    end
    T.src.charges = "model"
    ChargeAdvance(now)
    local ready = nil
    if now - T.slamCastAt > 1.5 then ready = U.IsReady(SP.slam) end
    if ready == false then
        T.notReadySince = T.notReadySince or now
        if T.charges > 0 and now - T.notReadySince >= 0.5 then
            T.charges = 0
            T.rechargeStart = T.rechargeStart or T.notReadySince
        end
    else
        T.notReadySince = nil
        if ready == true and T.charges == 0 then
            T.charges = 1
            T.rechargeStart = now
        end
    end
end

------------------------------------------------------------------------
-- 记：每只怪身上的 DoT。认怪：GUID 读得到用 GUID，读不到按姓名板编号，都不行按「第几次换目标」
------------------------------------------------------------------------
local function SamePlate(unit, plate)
    local same = U.Plain(U.SafeCall(UnitIsUnit, unit, plate))
    return same == true
end

local function DotKey()
    local g = GUIDOf("target")
    if g then T.src.guid = "read" return g end
    if T.tgPlate == nil then
        T.tgPlate = false
        for plate in pairs(plates) do
            if SamePlate("target", plate) then T.tgPlate = plate break end
        end
    end
    if T.tgPlate then T.src.guid = "plate" return "plate:" .. T.tgPlate end
    T.src.guid = "serial"
    return T.targetSerial
end
S.DotKey = DotKey

local function DotRemain(key, id, now)
    local e = T.dots[key]
    local exp = e and e[id]
    return exp and (exp - now) or nil
end

local function PutDot(key, id, dur, now)
    local e = T.dots[key] or {}
    T.dots[key] = e
    local left = math.max(0, (e[id] or now) - now)
    e[id] = now + math.min(dur * 1.3, dur + left)   -- 剩 30% 以内补不浪费
end

local function SwmDur() return Known(TAL.distorted) and SWM_DR_DUR or SWM_DUR end
local function SwpDur() return SWP_DUR + (Known(TAL.misery) and SWP_MISERY or 0) end

------------------------------------------------------------------------
-- 几只怪：开着姓名板、在战斗中、在吸血之觸射程内的敌人
------------------------------------------------------------------------
local function CountEnemies(now)
    if now - T.enemiesAt < ENEMY_SCAN then return T.enemies end
    T.enemiesAt = now
    local n = 0
    local inRange = C_Spell and C_Spell.IsSpellInRange
    for unit in pairs(plates) do
        if Yes(UnitCanAttack, "player", unit) and not No(inRange, SP.vt, unit) and Yes(UnitAffectingCombat, unit) then
            n = n + 1
        end
    end
    T.enemies = n
    return n
end

------------------------------------------------------------------------
-- 局面
------------------------------------------------------------------------
local function Derive(c)
    c.vtNew = c.hasTarget and c.knownVT and (c.vt == nil or c.vt <= 0) or false
    c.vtLow = c.hasTarget and c.knownVT and (c.vt == nil or c.vt < VT_REFRESH) or false
    c.swmLow = c.swm == nil or c.swm <= SWM_SOON
    c.multi = c.enemies >= MULTI
    c.slamCapping = c.slamReady and c.charges ~= nil and (c.charges >= c.maxCharges
        or (c.charges == c.maxCharges - 1 and c.nextCharge ~= nil and c.nextCharge < SLAM_CAP_SOON)) or false
    c.holdable = c.hasTarget and not c.multi and not c.boss
    return c
end
S.Derive = Derive

local function Build(now, combat)
    C.combat, C.hasTarget = combat, TargetLive()
    C.ipRaw = U.SafeCall(UnitPower, "player", POWER)
    C.ip = Num(C.ipRaw)
    local mx = Num(U.SafeCall(UnitPowerMax, "player", POWER))
    if mx and mx > 0 then C.ipMax = mx end
    C.ipMax = C.ipMax or 100
    C.far = C.hasTarget and No(C_Spell and C_Spell.IsSpellInRange, SP.vt, "target")
    local usable, glowing = C_Spell and C_Spell.IsSpellUsable, C_SpellActivationOverlay and C_SpellActivationOverlay.IsSpellOverlayed

    -- 虛無形態：读得到增益就读，读不到按施放时间（遠古瘋狂：每发瘋 +1.5 秒，最多 5 次）
    local vf = AuraRemain(AURA_VF, now)
    C.vfRemain, T.src.vf = vf or math.max(0, T.vfEnd - now), vf and "aura" or "cast"
    C.inVF = C.vfRemain > 0
    C.knownVF = Known(SP.vf)
    C.volleyID = Override(SP.vf)
    C.volley = C.volleyID == SP.volley and not No(usable, SP.volley)     -- 按钮变成虛無箭雨＝还有次数
    C.vfReady = C.knownVF and not C.inVF and not C.volley and U.IsReady(SP.vf) ~= false and U.TargetWorthy()
    local cdr = CDRemain(SP.vf, now)
    if cdr == nil then cdr = math.max(0, T.vfCastAt + VF_CD - now) end
    C.vfSoon = C.knownVF and not C.inVF and cdr < VF_SOON

    C.knownSlam = Known(SP.slam)
    if C.knownSlam then ChargeSync(now) end
    C.charges, C.maxCharges = T.charges, T.maxCharges
    C.nextCharge = T.rechargeStart and (T.rechargeStart + SLAM_RECHARGE - now) or nil
    C.slamReady = C.knownSlam and (C.charges or 0) > 0 and U.IsReady(SP.slam) ~= false
    C.slamStale = now - T.slamAt > SLAM_SPREAD
    C.slamAlways = Known(TAL.apparitions) or Known(TAL.maddening)

    C.swmUsable = Known(SP.swm) and Yes(usable, SP.swm)
    C.devourer = Known(SP.swm) and Yes(glowing, SP.swm)
    C.torrentReady = Known(SP.torrent) and U.IsReady(SP.torrent) ~= false
    C.haloReady = Known(SP.halo) and U.IsReady(SP.halo) ~= false and U.TargetWorthy()
    C.mbID = Override(SP.mb)
    C.mbReady = (Known(SP.mb) or C.mbID ~= SP.mb) and U.IsReady(C.mbID) ~= false
    C.mbInstant = Yes(glowing, C.mbID)                        -- 幽暗洞察：心靈震爆瞬发
    C.rift = C.mbID == SP.vblast                              -- 混亂裂隙开着（心靈震爆变成虛無衝擊）
    C.mfi = Override(SP.flay) == SP.mfi
    local speed = Num(U.SafeCall(GetUnitSpeed, "player"))
    C.moving = speed ~= nil and speed > 0
    C.swdReady = Known(SP.swd) and U.IsReady(SP.swd) ~= false
    C.nightmare = Known(TAL.nightmare)
    C.misery = Known(TAL.misery)
    C.knownVT = Known(SP.vt)

    C.enemies = CountEnemies(now)
    C.boss = C.hasTarget and U.TargetIsBoss() or false
    C.low = C.hasTarget and TargetLow() or nil
    local key = C.hasTarget and DotKey()
    C.vt = key and DotRemain(key, SP.vt, now) or nil
    C.swm = key and DotRemain(key, SP.swm, now) or nil
    C.swp = key and DotRemain(key, SP.swp, now) or nil
    Derive(C)
    C.built = true
end

------------------------------------------------------------------------
-- 规则：从上往下问，第一个「是」就按它。b = 瘋狂值在第几档；c.low = 目标在斩杀线下
------------------------------------------------------------------------
local function Next(b, c)
    local hold = c.low and c.holdable
    -- 喚來夢魘没有悲慘：先手动上暗言術：痛再开大、放虛無洪流（SimC dots_up：痛的数量 ≥ 吸血之觸）
    local painFirst = c.nightmare and not c.misery and c.swp == nil
    -- 补：目标没有吸血之觸
    if c.vtNew then
        if c.slamReady then return SP.slam, "dotnew" end
        return SP.vt, "dotnew"
    end
    -- 开：虛無形態（会先打一发虛無箭雨，之后按钮变成箭雨，能再放 3 次）；輝環（执政官）跟着开
    if c.vfReady and not hold and not painFirst then return SP.vf, "vf" end
    if c.haloReady and not hold then return SP.halo, "cd" end
    -- 铺：3 只以上，觸手猛擊给附近 6 只上吸血之觸
    if c.multi and c.slamReady and c.slamStale then return SP.slam, "spread" end
    -- 花：暗言術：瘋
    if c.devourer then return SP.swm, "proc" end            -- 心智吞噬者：免费，按钮发光
    if c.swmUsable then
        if c.swmLow then return SP.swm, c.swm == nil and "swmnew" or "keep" end
        if c.inVF then return SP.swm, "spend" end
        if c.rift and not c.vfSoon then return SP.swm, "rift" end
        if b >= 3 or (b >= 2 and not c.vfSoon) then return SP.swm, "overcap" end
    end
    -- 觸手猛擊：吸血之觸快掉了，或两层快满
    if c.slamReady and (c.vtLow or c.slamCapping) then return SP.slam, c.vtLow and "slam" or "slamcap" end
    if c.torrentReady and not painFirst then return SP.torrent, "torrent" end
    if c.nightmare and (c.swp == nil or c.swp < SWP_DUR * 0.3) then return SP.swp, c.swp == nil and "dotnew" or "dot" end
    if c.mbReady then return c.mbID, "blast" end
    if c.mfi then return SP.mfi, "mfi" end
    if c.slamReady and c.slamAlways then return SP.slam, "cd" end
    if c.vtLow then return SP.vt, "dot" end
    if c.low and c.swdReady then return SP.swd, "exec" end
    if c.volley then return SP.volley, "volley" end
    return SP.flay, "fill"
end

-- 走位：要读条／引导的换成瞬发（SimC 移动时：觸手猛擊 → 暗言術：死 → 暗言術：痛）
local function MoveNext(b, c)
    if c.swmUsable and (c.swmLow or c.inVF or b >= 2) then return SP.swm, "move" end
    if c.slamReady then return SP.slam, "move" end
    if c.volley then return SP.volley, "move" end
    if c.swdReady then return SP.swd, "move" end
    if c.swmUsable then return SP.swm, "move" end
    return SP.swp, "move"
end

local function Decide(b, c)
    if not c.hasTarget then return nil, nil end
    local s, k = Next(b, c)
    if c.moving then
        local cast = s == SP.vt or s == SP.vf or s == SP.halo or s == SP.flay or s == SP.mfi or s == SP.torrent
            or ((s == SP.mb or s == SP.vblast) and not c.mbInstant)
        if cast then s, k = MoveNext(b, c) end
    end
    return s, c.far and "far" or k
end
S.Decide = Decide

-- 摆：3 档瘋狂值各算一遍；斩杀线上下各一套（目标血量读得到就只算对的那套）
local function DecideAll()
    local low = C.low
    C.split = false
    C.low = low == true
    for b = 1, NB do dec[b].spell, dec[b].kind = Decide(b, C) end
    if low == nil and C.hasTarget then
        C.low = true
        for b = 1, NB do
            local h = decLow[b]
            h.spell, h.kind = Decide(b, C)
            if h.spell ~= dec[b].spell or h.kind ~= dec[b].kind then C.split = true end
        end
        -- dec 是斩杀线上的
        C.low = false
        for b = 1, NB do dec[b].spell, dec[b].kind = Decide(b, C) end
    end
    C.low = low
end

------------------------------------------------------------------------
-- 摆：阶梯曲线
------------------------------------------------------------------------
local function StepCurve(points)
    if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and Enum and Enum.LuaCurveType and CreateColor) then return nil end
    local c = C_CurveUtil.CreateColorCurve()
    if not c then return nil end
    c:SetType(Enum.LuaCurveType.Step)
    for _, p in ipairs(points) do c:AddPoint(p[1], CreateColor(1, 1, 1, p[2])) end
    return c
end

local function CurveAlpha(f, fn, ...)
    local ok, color = pcall(fn, ...)
    if not ok or color == nil then return false end
    local okA, a = pcall(U.ColorAlpha, color)
    if not okA or a == nil then return false end
    U.SetHealthAlpha(f, a)
    return true
end

local function Lo(b, max)
    if b == 1 then return 0 end
    return max - DEF[b - 1]
end

local function BandOf(ip, max)
    for b = NB, 2, -1 do
        if ip >= Lo(b, max) then return b end
    end
    return 1
end
S.BandOf = BandOf

local bandCurves, curveMax = {}, nil
local function Curves(max)
    if curveMax == max then return true end
    if curveMax == false then return false end
    curveMax = false
    if not UnitPowerPercent then return false end
    for b = 1, NB do
        local pts = b == 1 and { { 0, 1 } } or { { 0, 0 }, { (Lo(b, max) - 0.5) / max, 1 } }
        if b < NB then pts[#pts + 1] = { (Lo(b + 1, max) - 0.5) / max, 0 } end
        bandCurves[b] = StepCurve(pts)
        if not bandCurves[b] then return false end
    end
    curveMax = max
    return true
end

local lowCurves, lowAt = {}, nil
local function LowAlpha(f, which)
    local line = LowLine()
    if lowAt ~= line then
        lowAt = line
        lowCurves.above = StepCurve({ { 0, 0 }, { line, 1 } })
        lowCurves.below = StepCurve({ { 0, 1 }, { line, 0 } })
    end
    if not (lowCurves.above and lowCurves.below and UnitHealthPercent) then return false end
    return CurveAlpha(f, UnitHealthPercent, "target", false, lowCurves[which])
end

------------------------------------------------------------------------
-- 提示区：两组（斩杀线上／下）× 3 层（瘋狂值三档）
------------------------------------------------------------------------
local function Text(parent, size)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    if not pcall(fs.SetFont, fs, FONT, size, "OUTLINE") then fs:SetFontObject("GameFontNormal") end
    return fs
end

local function Tex(parent, layer, w, h, r, g, b, a)
    local t = parent:CreateTexture(nil, layer)
    if w then t:SetSize(w, h) end
    t:SetColorTexture(r, g, b, a)
    return t
end

local function NewLayer(p, group)
    local L = CreateFrame("Frame", nil, group)
    L:SetAllPoints()
    L:SetAlpha(0)
    L.edge = Tex(L, "BACKGROUND", ICON + 6, ICON + 6, 0, 0, 0, 0.85)
    L.edge:SetPoint("TOP", p, "TOP", 0, -1)
    L.icon = L:CreateTexture(nil, "ARTWORK")
    L.icon:SetSize(ICON, ICON)
    L.icon:SetPoint("TOP", p, "TOP", 0, -4)
    L.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    L.name, L.why = Text(L, 15), Text(L, 12)
    L.name:SetPoint("TOP", p, "TOP", 0, -(4 + ICON + 5 + BAR_H + 5))
    L.why:SetPoint("TOP", L.name, "BOTTOM", 0, -2)
    return L
end

local function PaintLayer(L, spell, kind)
    if L.spell == spell and L.kind == kind then return end
    L.spell, L.kind = spell, kind
    if not spell then return end
    local k = KIND[kind] or KIND.fill
    L.icon:SetTexture(U.SpellIcon(spell))
    L.edge:SetColorTexture(k[1], k[2], k[3], 0.95)
    L.name:SetText(U.SpellName(spell) or "")
    L.name:SetTextColor(1, 1, 1)
    L.why:SetText(k[4])
    L.why:SetTextColor(k[1], k[2], k[3])
end

local function PlaceTicks(p)
    local mx = C.ipMax or 100
    if p.tickMax == mx then return end
    p.tickMax = mx
    p.bar:SetMinMaxValues(0, mx)
    p.tickCap:SetPoint("CENTER", p.bar, "LEFT", ICON * math.max(0, (mx - DEF[1]) / mx), 0)
end

local function BuildPanel()
    local p = CreateFrame("Frame", "WPSCombatAssistShadowNext", UIParent)
    S.panel = p
    p:SetSize(ICON + 40, 4 + ICON + 5 + BAR_H + 5 + 15 + 2 + 13 + 4)
    p:SetFrameStrata("HIGH")
    p:SetMovable(true)
    p:SetClampedToScreen(true)
    p:EnableMouse(false)
    p:Hide()
    p.moveBG = Tex(p, "BACKGROUND", nil, nil, 0, 0.6, 1, 0.25)
    p.moveBG:SetAllPoints()
    p.moveBG:Hide()
    p.groups, p.layers, p.layersLow = {}, {}, {}
    for g = 1, 2 do
        p.groups[g] = CreateFrame("Frame", nil, p)
        p.groups[g]:SetAllPoints()
        p.groups[g]:SetAlpha(g == 1 and 1 or 0)
    end
    for b = 1, NB do p.layers[b], p.layersLow[b] = NewLayer(p, p.groups[1]), NewLayer(p, p.groups[2]) end

    local bar = CreateFrame("StatusBar", nil, p)
    bar:SetSize(ICON, BAR_H)
    bar:SetPoint("TOP", p, "TOP", 0, -(4 + ICON + 5))
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    bar:SetStatusBarColor(0.62, 0.36, 0.95)
    bar:SetMinMaxValues(0, 100)
    local bbg = Tex(bar, "BACKGROUND", nil, nil, 0, 0, 0, 0.75)
    bbg:SetPoint("TOPLEFT", -1, 1)
    bbg:SetPoint("BOTTOMRIGHT", 1, -1)
    local top = CreateFrame("Frame", nil, bar)
    top:SetAllPoints()
    top:SetFrameLevel(bar:GetFrameLevel() + 2)
    p.bar = bar
    p.tickCap = Tex(top, "OVERLAY", 2, BAR_H + 6, 1, 0.82, 0.3, 1)
    PlaceTicks(p)
    local num = CreateFrame("Frame", nil, p)
    num:SetAllPoints()
    num:SetFrameLevel(p:GetFrameLevel() + 20)
    p.ipText = Text(num, 15)
    p.ipText:SetPoint("BOTTOMRIGHT", p, "TOP", ICON / 2 - 3, -(4 + ICON - 3))

    p.handle = U.MakeDragHandle(p, "拖动这里：下一步提示（滚轮调大小）", function(self) U.SavePoint(self, "nextPoint") end)
    p.handle:ClearAllPoints()
    p.handle:SetPoint("BOTTOM", p, "TOP", 0, 6)
    p.handle:EnableMouseWheel(true)
    p.handle:SetScript("OnMouseWheel", function(_, delta) S:Nudge(delta) end)
end

local function ApplyPlace()
    if not S.panel then return end
    S.panel:SetScale(db.nextScale or 1)
    U.ApplyPoint(S.panel, db.nextPoint)
end

function S:Nudge(delta)
    local p = self.panel
    if not (p and U.state.moving) then return end
    local s = (db.nextScale or 1) + (delta > 0 and 0.1 or -0.1)
    s = math.floor(math.max(0.6, math.min(2.0, s)) * 10 + 0.5) / 10
    local es, cx, cy = p:GetEffectiveScale(), p:GetCenter()
    p:SetScale(s)
    db.nextScale = s
    local ux, uy = UIParent:GetCenter()
    local pes = UIParent:GetEffectiveScale()
    if not (cx and ux and es and pes) then return end
    local x, y = (cx * es - ux * pes) / p:GetEffectiveScale(), (cy * es - uy * pes) / p:GetEffectiveScale()
    p:ClearAllPoints()
    p:SetPoint("CENTER", UIParent, "CENTER", x, y)
    db.nextPoint = { "CENTER", "CENTER", x, y }
end

------------------------------------------------------------------------
-- 刷新
------------------------------------------------------------------------
local function SetBarValue(p)
    PlaceTicks(p)
    local v = C.ipRaw
    if v == nil then return end
    pcall(p.bar.SetValue, p.bar, v)
    if C.ip then
        U.SetTextCached(p.ipText, tostring(C.ip))
    else
        p.ipText.wdaText = nil
        if not pcall(p.ipText.SetFormattedText, p.ipText, "%d", v) then U.SetTextCached(p.ipText, "") end
    end
end

local function AllSame(d)
    for b = 2, NB do
        if d[b].spell ~= d[1].spell or d[b].kind ~= d[1].kind then return false end
    end
    return true
end

-- 瘋狂值读不到也没有曲线：能放瘋就当差 35 以内（宁可提示花，不溢出）
local function GuessBand() return C.swmUsable and 2 or 1 end

local function PaintSet(L, d)
    for b = 1, NB do PaintLayer(L[b], d[b].spell, d[b].kind) end
    local band = C.ip and BandOf(C.ip, C.ipMax) or (AllSame(d) and 1)
    if not band then
        for b = 1, NB do
            if not (Curves(C.ipMax) and CurveAlpha(L[b], UnitPowerPercent, "player", POWER, false, bandCurves[b])) then
                band, T.src.ip = GuessBand(), "usable"
                break
            end
        end
    end
    if band then
        for b = 1, NB do U.SetAlphaCached(L[b], b == band and 1 or 0) end
    end
end

local function Paint()
    local p = S.panel
    local G = p.groups
    local showing = "normal"
    if not C.hasTarget or not dec[1].spell then
        showing = "hide"
    elseif C.low == true then
        showing = "low"
    elseif C.split and LowAlpha(G[1], "above") and LowAlpha(G[2], "below") then
        showing = "curve"
    end
    S.showing = showing
    if showing ~= "curve" then
        U.SetAlphaCached(G[1], showing == "normal" and 1 or 0)
        U.SetAlphaCached(G[2], showing == "low" and 1 or 0)
    end
    if showing == "normal" or showing == "curve" then PaintSet(p.layers, dec) end
    if showing == "low" then PaintSet(p.layersLow, dec) end
    if showing == "curve" then PaintSet(p.layersLow, decLow) end
    SetBarValue(p)
end

local function PaintDemo()
    local p = S.panel
    U.SetAlphaCached(p.groups[1], 1)
    U.SetAlphaCached(p.groups[2], 0)
    PaintLayer(p.layers[1], SP.swm, "keep")
    for b = 1, NB do U.SetAlphaCached(p.layers[b], b == 1 and 1 or 0) end
    PlaceTicks(p)
    p.bar:SetValue(60)
    U.SetTextCached(p.ipText, "60")
end

function S:Active() return self.spec == SPEC and db ~= nil end
function S:PanelOn() return self:Active() and db.next ~= false end

function S:Update(combat)
    if not db then return end
    if self:Active() and not self.panel then
        BuildPanel()
        ApplyPlace()
        self:SetMoving(U.state.moving)
    end
    local p = self.panel
    local demo = (U.state.test or U.state.moving) and self:PanelOn()
    local live = self:Active() and (combat or TargetLive())
    if p then U.SetShownCached(p, (demo or (live and self:PanelOn())) and true or false) end
    if not live then
        C.built = false
        if demo and p then PaintDemo() end
        return
    end
    local now = GetTime()
    Build(now, combat)
    T.src.ip = C.ip and "read" or (Curves(C.ipMax) and "curve" or "usable")
    DecideAll()
    if p and not demo and self:PanelOn() then Paint() end
    if demo and p then PaintDemo() end
end

-- 大招按钮（虛無形態）：吸血之觸还没挂上时先别亮
function S:BurstGate()
    if not (self:Active() and C.built) then return nil end
    if C.vtNew then return false end
    return nil
end

------------------------------------------------------------------------
-- 事件（Core 转过来）
------------------------------------------------------------------------
function S:Refresh()
    if self:Active() then self:Update(U.InCombat()) end
end

function S:OnCast(id)
    if not self:Active() then return end
    if U.IsSecret(id) then T.src.cast = "secret" return end
    if type(id) ~= "number" then return end
    T.src.cast = "read"
    local now = GetTime()
    local hasTarget = TargetLive()
    local key = hasTarget and DotKey()
    if id == SP.vt then
        if key then
            PutDot(key, SP.vt, VT_DUR, now)
            if Known(TAL.misery) then PutDot(key, SP.swp, SwpDur(), now) end
        end
    elseif id == SP.swp then
        if key then PutDot(key, SP.swp, SwpDur(), now) end
    elseif id == SP.swm then
        if key then
            -- 补的时候剩下的伤害并进新的一段：按到期时间算，剩余 + 一整段
            local e = T.dots[key] or {}
            T.dots[key] = e
            e[SP.swm] = math.max(now, e[SP.swm] or now) + SwmDur()
        end
        if now < T.vfEnd and Known(TAL.ancient) and T.vfExt < VF_EXT_MAX then
            T.vfEnd, T.vfExt = T.vfEnd + VF_EXT, T.vfExt + 1
        end
    elseif id == SP.slam then
        T.slamAt, T.slamCastAt = now, now
        ChargeAdvance(now)
        if T.charges >= T.maxCharges then T.rechargeStart = now end
        if T.charges > 0 then T.charges = T.charges - 1 else T.rechargeStart = T.rechargeStart or now end
        if key then
            PutDot(key, SP.vt, VT_DUR, now)
            if Known(TAL.misery) then PutDot(key, SP.swp, SwpDur(), now) end
            if Known(TAL.maddening) then
                local e = T.dots[key]
                e[SP.swm] = math.max(now, e[SP.swm] or now) + SwmDur()
            end
        end
    elseif id == SP.vf then
        T.vfEnd, T.vfCastAt, T.vfExt = now + VF_DUR, now, 0
    else
        return
    end
    self:Refresh()
end

function S:OnTarget()
    T.dots[T.targetSerial] = nil
    T.targetSerial = T.targetSerial + 1
    T.tgPlate, T.enemiesAt = nil, -100
end

function S:OnPlate(unit, added)
    if type(unit) ~= "string" then return end
    plates[unit] = added and true or nil
    T.dots["plate:" .. unit] = nil
    T.tgPlate, T.enemiesAt = nil, -100
end

function S:OnCombatEnd()
    local now = GetTime()
    for key, e in pairs(T.dots) do
        local live = false
        for _, exp in pairs(e) do live = live or exp > now end
        if not live then T.dots[key] = nil end
    end
    C.built = false
end

function S:OnSpec()
    self.spec = U.CurrentSpecID()
    for k in pairs(known) do known[k] = nil end
    curveMax = nil
end

function S:SetMoving(on)
    local p = self.panel
    if not p then return end
    p.moveBG:SetShown(on and self:PanelOn() or false)
    p.handle:SetShown(on and self:PanelOn() or false)
end

function S:ResetPosition()
    db.nextPoint, db.nextScale = { "CENTER", "CENTER", 0, -150 }, 1
    ApplyPlace()
end

function S:SetEnabled(on)
    db.next = on and true or false
    self:SetMoving(U.state.moving)
    self:Update(U.InCombat())
end

local SRC_NAME = { read = "直接读", curve = "曲线", usable = "按能否施放估", aura = "增益", cast = "按施法推算",
    model = "按施法推算", plate = "按姓名板", serial = "按换目标次数", secret = "保密" }
function S:StatusLines(out)
    if not self:Active() then return end
    out[#out + 1] = string.format("下一步提示（暗影）：%s；大小 %d%%；%s", db.next ~= false and "开" or "关",
        math.floor((db.nextScale or 1) * 100 + 0.5), "/wpsca move 解锁拖动，/wpsca next 开关")
    local s = T.src
    out[#out + 1] = string.format("  这次：瘋狂值 %s｜虛無形態 %s｜觸手猛擊层数 %s｜目标 %s｜自己施法 %s",
        SRC_NAME[s.ip] or "?", SRC_NAME[s.vf] or "?", SRC_NAME[s.charges] or "?", SRC_NAME[s.guid] or "?",
        SRC_NAME[s.cast] or "?")
end

function S:Setup(database, util)
    db, U = database, util
    if db.next == nil then db.next = true end
    if type(db.nextPoint) ~= "table" then db.nextPoint = { "CENTER", "CENTER", 0, -150 } end
    db.nextScale = db.nextScale or 1
    self.spec = U.CurrentSpecID()
    for i = 1, 40 do
        if Yes(UnitExists, "nameplate" .. i) then plates["nameplate" .. i] = true end
    end
    if self:Active() and not self.panel then
        BuildPanel()
        ApplyPlace()
    end
end
