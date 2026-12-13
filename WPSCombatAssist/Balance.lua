-- WPS 战斗助手 · 平衡德「下一步」提示：屏幕上一个大图标显示现在该按哪个技能，下面一条星能条（36、85 两道刻度）。
-- 插件不能替玩家按键（战斗中施放技能是受保护动作），只亮图标；另给大招（化身）、右侧（月蝕）两个按钮加星能门槛。
--
-- 人怎么打，这里就怎么问（Next，只此一份；核对工具 tools/balance_review.py 把战斗日志代进同一个函数）：
--   补：DoT 掉了就补 → 开：大招好了就开 → 进：进月蝕 → 白给：免费的先用 → 花：星能够就花 → 攒：读星火術
-- 每个问题的答案只有三种来路（12.x 战斗中很多数值对插件保密），每项这次用了哪种记在 WPSCombatAssistDB.balanceSeen：
--   读：游戏肯说的直接读——冷却好没好、能不能放、按钮发不发光、射程、怪在不在打、自己放了什么。
--   记：不肯说的按自己按过的键记账——月蝕、化身还剩几秒，月蝕层数，每只怪身上的月火術、日炎術。
--   摆：记账也没用的（星能、目标血量）——每种可能各算一遍、各摆一层图标，交给游戏按真实数值挑一层亮（阶梯曲线）。

local WDA = _G.WPSCombatAssist
if not WDA then return end
local B = {}
WDA.balance = B
local U, db

local SPEC, POWER = 102, 8                     -- 平衡、星能
local FONT = "Fonts\\ARHei.ttf"                -- 简体、繁体都能显示（见 setup.md 字体结论）
local SP = { starfire = 194153, starsurge = 78674, starfall = 191034, moonfire = 8921, sunfire = 93402,
    fury = 202770, inc = 102560, eclSolar = 1233346, eclLunar = 1233272 }
local AURA_LUNAR, AURA_SOLAR, AURA_PROC = 48518, 48517, 450360   -- 蝕星蔽月（月蝕）、（日蝕）、觸及寰宇
-- 憑空點火：星殞術使作用中的月火術、日炎術延长 3 秒，延长后最多剩 28 秒（12-04 战斗日志：不是累计封顶，和 SimC 一样）
local KINDLING, KINDLING_ADD, KINDLING_CAP = 327541, 3, 28
local ECL_DUR, INC_DUR = 15, 20
local DOTS, DOT_DUR = { 8921, 93402 }, { [8921] = 22, [93402] = 18 }   -- 月火術 22 秒（专精被动 +4）、日炎術 18 秒
local MF_REFRESH = DOT_DUR[8921] * 0.3         -- 别的怪月火術剩不到这么多（30%）算快掉了：换目标去补
local NOT_READY_HOLD = 0.5                     -- 月蝕「冷却中」连着这么久才当成没层
local LO = { 0, 36, 72, 85 }                   -- 星能 4 档的下限：<36、36–71、72–84、≥85
local NB = #LO
-- 正在读星火術：按读完后的星能定档（每发 +12）。游戏允许读完前约 0.4 秒就按下一个技能，不预读的话提示来不及跳档
-- （2026-12-04 假人：4 次星能溢出都是这样）
local SF_GAIN = 12
local SHIFTS = { 0, SF_GAIN }
local CAP_SOON = 2.5                           -- 差一层满、这几秒内就回来：算「两层快满」
local DOT_SOON, DOT_SOON_OUT = 3, 5            -- DoT 剩不到几秒就补：月蝕、化身里 3 秒（够读完一发星火術再补），蝕外 5 秒
local MULTI, SPREAD = 2, 3                     -- 2 只起算多目标；3 只以上才换目标铺月火術（SimC：2 只 0～−0.2%，3 只 +3～5%）
-- 目标快死了：单只、不是首领、血量低于这个比例时，伊露恩之怒、化身先留着给下一波
-- （12-02～12-04 约 800 只小怪：掉到 30% 以下后一半 2.4 秒内死；伊露恩之怒的光束跟着目标，单只死了光束就停）
B.HOLD_HP = 0.30
B.RULES = "1.7.1"                              -- 规则版本：记进战斗记录，核对工具按它选同一版规则（旧版在 tools/balance_rules/）
local ENEMY_SCAN = 0.25
local ICON, BAR_H = 64, 7
local HIDE_FORMS = { [1] = true, [3] = true, [5] = true }   -- 猎豹、旅行、熊形态时不出图标
local DUMMY = {                                -- 銀月城鷹翼廣場不报战斗状态的训练假人（怪物编号；核对工具的 DUMMY_NPC 要一致）
    [243166] = true, [243168] = true, [243205] = true, [243206] = true, [243207] = true, [243208] = true, [243211] = true,
}
-- 每一步的颜色（与流程图网页同一套）和图标下的一句话
local KIND = {
    dotnew   = { 0.42, 0.64, 0.94, "缺了再补" },
    dotmaybe = { 0.42, 0.64, 0.94, "可能已挂 · 先看" },
    dot      = { 0.42, 0.64, 0.94, "预计快到期" },
    dotpre   = { 0.42, 0.64, 0.94, "化身前补" },
    fury     = { 0.24, 0.76, 0.73, "好了就按" },
    inc      = { 0.88, 0.66, 0.29, "星能 85+" },
    ecl      = { 0.66, 0.55, 0.96, "星能 85+" },
    ecl72    = { 0.66, 0.55, 0.96, "有免费 · 72+" },
    cap      = { 0.94, 0.58, 0.31, "两层快满" },
    proc     = { 0.92, 0.47, 0.72, "免费" },
    spend    = { 0.55, 0.58, 0.95, "花星能" },
    overcap  = { 0.94, 0.58, 0.31, "快溢出" },
    pool     = { 0.88, 0.66, 0.29, "留给化身" },
    spread   = { 1.00, 0.86, 0.30, "Tab 换目标" },
    far      = { 1.00, 0.86, 0.30, "太远 · Tab 或走近" },
    fill     = { 0.36, 0.78, 0.52, "攒星能" },
}

-- 记：按自己施放记下的账
local T = {
    eclEnd = 0, incEnd = 0, eclCastAt = -100,
    emp = 0,                                   -- 这次月蝕里已放的星湧術／星殞術（前 3 发 +20%）
    charges = 2, maxCharges = 2, recharge = 29, rechargeStart = nil,
    dots = {},                                 -- 怪 → { [技能] = { exp = 到期 } }
    twin = {}, twinN = 0,                      -- 月火術顺带挂到旁边的那一份（不知道在谁身上）：{ k = dots 里的键, cands = 可能是哪几只 }
    targetSerial = 0,
    enemies = 0, enemiesAt = -100, near = {},  -- 上次数怪：几只、哪几只
    mfOther = nil,                             -- 其中（当前目标以外）月火術没有或快掉了的几只；认不出谁是谁 = nil
    sfCasting = false, sfGUID = nil, sfUntil = 0,   -- 正在读星火術、这发的编号、最晚到几时
    src = {},                                  -- 各项数据这次用的来路
}
local plates = {}                              -- 现有的姓名板单位
local C = { apMax = 100, shift = 0, dot = {}, dotKnown = {} }   -- 局面：每次刷新算一遍
local dec, decHold = {}, {}                    -- 每档星能下该按什么；decHold = 目标快死了时
for b = 1, NB do dec[b], decHold[b] = {}, {} end
B.T, B.C, B.dec, B.decHold = T, C, dec, decHold
B.pretend = false                              -- 调试（/wpsca pretend on）：战斗中假装什么都读不到，走「记」和「摆」

------------------------------------------------------------------------
-- 读
------------------------------------------------------------------------
local function Yes(fn, ...) return U.Plain(U.SafeCall(fn, ...)) == true end    -- 游戏明说「是」（保密、出错都不算）
local function No(fn, ...) return U.Plain(U.SafeCall(fn, ...)) == false end    -- 游戏明说「不是」

local function Num(v)
    if v == nil or U.IsSecret(v) or type(v) ~= "number" then return nil end
    return v
end

local known = {}                               -- 学没学会：技能、天赋、专精变了才重查（B:OnSpec）
local function Known(id)
    if known[id] == nil then known[id] = U.Known(id) and true or false end
    return known[id]
end
function B.HasKindling() return Known(KINDLING) end

local function BandOf(ap)
    for b = NB, 2, -1 do
        if ap >= LO[b] then return b end
    end
    return 1
end

local function EclID()
    local o = U.Plain(U.SafeCall(C_Spell and C_Spell.GetOverrideSpell, SP.eclSolar))
    return type(o) == "number" and o > 0 and o or SP.eclLunar
end

-- 自己身上的增益还剩几秒：0 = 没有；nil = 现在对插件保密（这时 nil 不代表没有，不能信）
local function AuraRemain(id, now)
    if B.pretend and C.combat then return nil end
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
    if B.pretend and C.combat then return nil end
    local g = U.SafeCall(UnitGUID, unit)
    if g ~= nil and not U.IsSecret(g) and type(g) == "string" then return g end
    return nil
end

local function TargetLive()
    return Yes(UnitExists, "target") and Yes(UnitCanAttack, "player", "target") and not Yes(UnitIsDeadOrGhost, "target")
end

-- 目标血量低于 HOLD_HP：true / false；nil = 血量保密（战斗中一般如此），两种都算、交给曲线在屏幕上分
local function TargetLow()
    if B.pretend and C.combat then return nil end
    local hp, mx = Num(U.SafeCall(UnitHealth, "target")), Num(U.SafeCall(UnitHealthMax, "target"))
    if hp and mx and mx > 0 then return hp / mx < B.HOLD_HP end
    return nil
end

------------------------------------------------------------------------
-- 记：月蝕层数。能读就读，读不到按施放记录推算
------------------------------------------------------------------------
local function ChargeAdvance(now)
    while T.rechargeStart and T.charges < T.maxCharges and now >= T.rechargeStart + T.recharge do
        T.charges = T.charges + 1
        T.rechargeStart = (T.charges < T.maxCharges) and (T.rechargeStart + T.recharge) or nil
    end
    if T.charges >= T.maxCharges then T.rechargeStart = nil end
end

local function ChargeSync(now, id, noRead)
    local info = not noRead and U.SafeCall(C_Spell and C_Spell.GetSpellCharges, id)
    local cur, mx = nil, nil
    if type(info) == "table" and not U.IsSecret(info) then cur, mx = Num(info.currentCharges), Num(info.maxCharges) end
    if cur and mx and mx > 0 then
        local du, st = Num(info.cooldownDuration), Num(info.cooldownStartTime)
        T.charges, T.maxCharges, T.src.charges = cur, mx, "read"
        if du and du > 0 then T.recharge = du end
        T.rechargeStart = cur < mx and ((st and st > 0) and st or (T.rechargeStart or now)) or nil
        return
    end
    T.src.charges = "model"
    ChargeAdvance(now)
    -- 「冷却中」不保密：冷却中 = 一层都没有（刚按完的 1 秒个别锁定除外）。要连着 0.5 秒都是冷却中才算：
    -- 12-04 諸王之眠化身快结束时闪过 0.1 秒「冷却中」，两层被清成 0、回来只补 1 层，之后一直少算一层
    local ready = nil
    if now - T.eclCastAt > 1.5 then ready = U.IsReady(id) end
    if ready == false then
        T.notReadySince = T.notReadySince or now
        if T.charges > 0 and now - T.notReadySince >= NOT_READY_HOLD then
            T.charges = 0
            T.rechargeStart = T.rechargeStart or T.notReadySince
        end
    else
        T.notReadySince = nil
        if ready == true and T.charges == 0 then
            T.charges = 1
            T.rechargeStart = (T.maxCharges > 1) and now or nil
        end
    end
end

------------------------------------------------------------------------
-- 记：每只怪身上的月火術／日炎術（怪身上的减益战斗中保密，按自己对它施放的时间推算）
-- 认怪：GUID 读得到用 GUID。副本、大秘境里怪的 GUID 一律保密（12-04 諸王之眠 16 场 95% 以上读不到），这时按姓名板认：
-- 目标是场上哪块姓名板，就用那块的编号（怪死了或走远，姓名板收回，记录跟着清）。当前选中另外保留同一份计时，直到真正切换目标
------------------------------------------------------------------------
local function SamePlate(unit, plate)
    local same = U.Plain(U.SafeCall(UnitIsUnit, unit, plate))
    if same ~= nil then return same == true end
    local GetPlate = C_NamePlate and C_NamePlate.GetNamePlateForUnit
    local a, b = U.SafeCall(GetPlate, unit), U.SafeCall(GetPlate, plate)
    if a == nil or b == nil or U.IsSecret(a) or U.IsSecret(b) then return false end
    local ok, eq = pcall(rawequal, a, b)
    return ok and eq == true
end

local function LinkDots(alias, key)
    local current, matched = T.dots[alias], T.dots[key]
    if current ~= matched then
        if current and matched then
            for id, d in pairs(matched) do
                if not current[id] or current[id].exp < d.exp then current[id] = d end
            end
        end
        T.dots[key], T.dots[alias] = current or matched, current or matched
    end
end

-- 进战前按 GUID 记的溅射，进战后仍可凭原姓名板找回。编号收回即断开。
local plateKeys = {}
local function PlateKey(unit, guid)
    local key = guid or "plate:" .. unit
    local old = plateKeys[unit]
    if old ~= key then
        if old and (not guid or old:sub(1, 6) == "plate:") then LinkDots(old, key) end
        plateKeys[unit] = key
    end
    return key
end

-- 目标的身份和姓名板用同一套（认得出目标是哪块姓名板就跟那块走），数「别的怪」时才对得上
local function DotKey()
    -- 同一次选中始终持有这张表。姓名板回收只断开编号，重新认出后接回；
    -- 切到原先吃到溅射的目标时也要保留那份计时。
    if T.tgPlate == nil then
        T.tgPlate = false
        for plate in pairs(plates) do
            if SamePlate("target", plate) then
                T.tgPlate = plate
                break
            end
        end
    end
    local plate = T.tgPlate or nil
    local key = plate and PlateKey(plate, GUIDOf(plate)) or GUIDOf("target")
    T.src.guid = not key and "serial" or (key:sub(1, 6) == "plate:" and "plate" or "read")
    local serial = T.targetSerial
    key = key or serial
    LinkDots(serial, key)
    return key
end

local function DotRemain(id, key, now)
    local d = T.dots[key] and T.dots[key][id]
    return d and (d.exp - now) or nil
end
B.DotKey, B.DotRemain = DotKey, DotRemain

-- 这只怪身上的月火術没有，或快掉了
local function Lacks(key, now)
    local r = DotRemain(SP.moonfire, key, now)
    return r == nil or r < MF_REFRESH
end

local function PutDot(key, id, now)
    local e = T.dots[key] or {}
    T.dots[key] = e
    local dur, left = DOT_DUR[id], math.max(0, (e[id] and e[id].exp or now) - now)
    e[id] = { exp = now + math.min(dur * 1.3, dur + left) }   -- 剩 30% 以内补不浪费：新时长 = 剩余 + 一整段，最多 1.3 倍
end

-- 能核实来源、到期时间时用自己的实际减益校准；保密、空值、同队德鲁伊的效果都不算证据。
local DOT_AURA = { [8921] = 164812, [93402] = 164815 }
local function SyncTargetDots(key, now)
    local get = C_UnitAuras and C_UnitAuras.GetUnitAuraBySpellID
    local secret = C_Secrets and C_Secrets.ShouldSpellAuraBeSecret
    if not get or not secret or B.pretend or now < (T.dotCheckAt or 0) then return end
    T.dotCheckAt = now + 0.5
    for id, aura in pairs(DOT_AURA) do
        if U.Plain(U.SafeCall(secret, aura)) == false then
            local a = U.Plain(U.SafeCall(get, "target", aura))
            if type(a) == "table" and U.Plain(a.sourceUnit) == "player" then
                local exp = Num(a.expirationTime)
                if exp and exp > now then
                    local e = T.dots[key] or {}
                    T.dots[key], T.dots[T.targetSerial] = e, e
                    if not e[id] or e[id].exp ~= exp then e[id] = { exp = exp } end
                end
            end
        end
    end
end

local function ApplyDot(id, now)
    local key = DotKey()
    PutDot(key, id, now)
    T.dots[T.targetSerial] = T.dots[key]
    T.dotCheckAt = now + 0.5  -- 等本次施法的光环更新，别立刻读回旧时长
    if id == SP.sunfire then
        -- 日炎術打目标周围 8 码：上次数到的怪都当挂上了（插件不知道怪和怪的距离；成群的怪一般都在 8 码内）
        for _, g in ipairs(T.near) do
            if T.dots[g] ~= T.dots[key] then PutDot(g, id, now) end
        end
    elseif #T.near >= 2 then
        -- 月火術每发顺带挂一只：优先挂目标 15 码内没挂（或快掉了）的（12-04 假人 41 发、諸王之眠 73 发：新挂上的 31 只里 30 只是没挂的）。
        -- 没挂的只有一只 → 就是它（17 次里 13 次对）；两只以上 → 记一份「在这几只中某只身上」的月火術：
        -- 数缺月火时顶掉一只，换到其中一只时提示「可能已有」
        local cands, n, one = {}, 0, nil
        for _, g in ipairs(T.near) do
            if g ~= key and Lacks(g, now) then cands[g], n, one = true, n + 1, g end
        end
        if n == 1 then
            PutDot(one, id, now)
        elseif n >= 2 then
            T.twinN = T.twinN + 1
            T.twin[#T.twin + 1] = { k = "twin" .. T.twinN, cands = cands }
            PutDot("twin" .. T.twinN, id, now)
        end
    end
end

-- 几只怪：开着姓名板、在战斗中、在星湧術射程内的敌人。训练假人不报战斗状态（12-04 鷹翼廣場实测）：自己在战斗中、
-- 目标是假人时，射程内和目标同一种的假人算在打。顺便数别的怪里月火術没有或快掉了的几只（T.mfOther）
local function NpcID(guid)
    local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    return id and tonumber(id)
end
local function IsDummy(guid) return DUMMY[NpcID(guid) or 0] == true end
B.IsDummy = IsDummy

local function CountEnemies(now)
    if now - T.enemiesAt < ENEMY_SCAN then return T.enemies end
    T.enemiesAt = now
    -- 姓名板已出现、目标映射可能晚一拍。短暂重试，避免找不到时整场反复遍历。
    if T.tgPlate == false and (T.plateRetries or 0) < 2 then
        T.tgPlate, T.plateRetries = nil, (T.plateRetries or 0) + 1
    end
    local near, here, n, miss, byPlate = T.near, {}, 0, 0, false
    for i = #near, 1, -1 do near[i] = nil end
    local hasTarget = Yes(UnitExists, "target")
    local tk = hasTarget and DotKey() or nil
    local tg = GUIDOf("target")
    local pack = C.combat and tg and IsDummy(tg) and NpcID(tg) or nil      -- 打假人时：和目标同种的假人
    for unit in pairs(plates) do
        local g = GUIDOf(unit)
        if Yes(UnitCanAttack, "player", unit) and not No(C_Spell and C_Spell.IsSpellInRange, SP.starsurge, unit)
            and (Yes(UnitAffectingCombat, unit) or (pack and g and NpcID(g) == pack)) then
            local key = PlateKey(unit, g)
            n, byPlate = n + 1, byPlate or g == nil
            near[n], here[key] = key, true
            if key ~= tk and Lacks(key, now) then miss = miss + 1 end
        end
    end
    -- 顺带的那份：候选里（还在场、当前目标以外）还有没挂的，才顶掉一只——候选都挂上了，它就在其中某只身上，已经数过
    for i = #T.twin, 1, -1 do
        local w = T.twin[i]
        local r = DotRemain(SP.moonfire, w.k, now)
        if not r or r <= 0 then
            T.dots[w.k] = nil
            table.remove(T.twin, i)
        elseif r >= MF_REFRESH then
            for g in pairs(w.cands) do
                if here[g] and g ~= tk and Lacks(g, now) then
                    miss = miss - 1
                    break
                end
            end
        end
    end
    T.enemies = n
    -- 姓名板按编号认、目标却认不出是哪块时，数不准「别的怪」（目标自己可能被算进去）：不提示换目标
    local sure = not hasTarget or (type(tk) == "string" and (not byPlate or tk:sub(1, 6) == "plate:"))
    T.mfOther = sure and math.max(0, miss) or nil
    T.src.plate = n == 0 and T.src.plate or (byPlate and "plate" or "read")
    return n
end

------------------------------------------------------------------------
-- 局面：由原始项（读到的或记的）算出规则要问的那些「是/否」。核对工具用同一个函数，把战斗日志里的真实情况代进来
------------------------------------------------------------------------
local function Derive(c)
    c.inInc = c.incRemain > 0
    c.inWindow = c.eclRemain > 0 or c.inInc
    c.eclReady = c.eclRaw and not c.inInc          -- 化身里月蝕按钮放不了（12-04 假人连按 38 次没放出来；游戏照样说能放）
    c.capping = c.eclReady and c.charges ~= nil and (c.charges >= c.maxCharges
        or (c.charges == c.maxCharges - 1 and c.nextCharge ~= nil and c.nextCharge < CAP_SOON)) or false
    c.multi = c.enemies >= MULTI
    -- 化身能开的时机：不在化身里，且月蝕快完了（<3 秒）或月蝕里强化的 3 发已用完（再留着月蝕也没加成了）
    c.incOpen = not c.inInc and (c.eclRemain < 3 or c.emp >= 3)
    -- 目标快死了（单只、非首领、血量 <30%）：伊露恩之怒、化身先留着
    c.holdable = c.hasTarget and not c.multi and not c.boss
    c.hold = c.holdable and c.low == true
    -- DoT：月蝕、化身里剩不到 3 秒、蝕外剩不到 5 秒就补；化身前剩不到 10 秒先补好
    c.dotNeed, c.dotNew, c.dotPre = nil, false, nil
    if c.hasTarget then
        for _, id in ipairs(DOTS) do
            if c.dotKnown[id] then
                local r = c.dot[id]
                if not c.dotNeed and (r == nil or r < (c.inWindow and DOT_SOON or DOT_SOON_OUT)) then
                    c.dotNeed, c.dotNew = id, (r == nil or r <= 0)
                end
                if not c.dotPre and (r == nil or r < 10) then c.dotPre = id end
            end
        end
    end
    -- 3 只以上、月蝕和化身外：别的怪身上月火術没有或快掉了 → 换目标补
    c.spread = c.hasTarget and c.dotKnown[8921] and c.enemies >= SPREAD and not c.inWindow
        and c.mfOther ~= nil and c.mfOther > 0 or false
    return c
end
B.Derive = Derive

local function Build(now, combat)
    local src = T.src
    C.combat, C.hasTarget = combat, TargetLive()
    -- 星能（可能保密）；读条中的星火術读完会回的星能，分档时先加上
    C.apRaw = U.SafeCall(UnitPower, "player", POWER)
    C.ap = not B.pretend and Num(C.apRaw) or nil
    local mx = Num(U.SafeCall(UnitPowerMax, "player", POWER))
    if mx and mx > 0 then C.apMax = mx end
    C.shift = (T.sfCasting and now < T.sfUntil) and SF_GAIN or 0
    local usable, glowing = C_Spell and C_Spell.IsSpellUsable, C_SpellActivationOverlay and C_SpellActivationOverlay.IsSpellOverlayed
    C.usableSS = Yes(usable, SP.starsurge)
    C.knownSF = Known(SP.starfall)
    C.usableSF = C.knownSF and Yes(usable, SP.starfall)
    -- 目标在星湧術射程外（Tab 常会选到远处的怪）：什么都放不出去，提示改成换目标或走近
    C.far = C.hasTarget and No(C_Spell and C_Spell.IsSpellInRange, SP.starsurge, "target")

    -- 月蝕（没点月之召喚的话日蝕也算）、化身：读得到增益就读，读不到按施放时间
    local lunar, solar, inc = AuraRemain(AURA_LUNAR, now), AuraRemain(AURA_SOLAR, now), AuraRemain(SP.inc, now)
    local read = lunar ~= nil and solar ~= nil
    C.eclRemain, src.ecl = read and math.max(lunar, solar) or math.max(0, T.eclEnd - now), read and "aura" or "cast"
    C.incRemain, src.inc = inc or math.max(0, T.incEnd - now), inc and "aura" or "cast"
    -- 觸及寰宇（下一发免费）：增益、按钮发光都读不到时留 nil，由 Proc 按「星能不够却能放」推断
    local proc, glow = AuraRemain(AURA_PROC, now), Yes(glowing, SP.starsurge) or Yes(glowing, SP.starfall)
    if proc ~= nil then
        C.proc, src.proc = proc > 0 or glow, "aura"
    else
        C.proc, src.proc = glow or nil, glow and "glow" or "infer"
    end

    -- 冷却（好没好不保密）
    C.eclID = EclID()
    C.knownEcl = Known(SP.eclSolar) or Known(SP.eclLunar)
    C.eclRaw = C.knownEcl and U.IsReady(C.eclID) ~= false
    ChargeSync(now, C.eclID, B.pretend)
    C.charges, C.maxCharges = T.charges, T.maxCharges
    C.nextCharge = T.rechargeStart and (T.rechargeStart + T.recharge - now) or nil
    C.furyReady = Known(SP.fury) and U.IsReady(SP.fury) ~= false
    C.incReady = Known(SP.inc) and U.IsReady(SP.inc) ~= false and U.TargetWorthy()
    C.emp = T.emp
    C.enemies = CountEnemies(now)
    C.mfOther = T.mfOther
    C.boss = C.hasTarget and U.TargetIsBoss() or false
    C.low = nil                                    -- 只有单只、非首领时才用得上
    if C.hasTarget and not C.boss and C.enemies < MULTI then C.low = TargetLow() end
    local key = C.hasTarget and DotKey()
    if key then SyncTargetDots(key, now) end
    for _, id in ipairs(DOTS) do
        C.dotKnown[id] = Known(id)
        C.dot[id] = key and DotRemain(id, key, now) or nil
    end
    -- 目标自己名下没有月火術，但它是某份顺带月火術的候选之一：可能已经挂着
    C.mfMaybe = false
    if key and C.dot[SP.moonfire] == nil then
        for _, w in ipairs(T.twin) do
            local r = DotRemain(SP.moonfire, w.k, now)
            if r and r >= MF_REFRESH and w.cands[key] then C.mfMaybe = true end
        end
    end
    Derive(C)
    C.built = true
end

------------------------------------------------------------------------
-- 规则：从上往下问，第一个「是」就按它。b = 星能在第几档
------------------------------------------------------------------------
local function Proc(b, c)
    if c.proc ~= nil then return c.proc end
    return b == 1 and c.usableSS          -- 星能不到 36 还能放星湧術：身上有免费的觸及寰宇
end

-- 花星能：2 只以上全换星殞術（45 星能）
local function SpendSpell(b, c)
    if c.multi and c.knownSF then return (b >= 3 or c.usableSF) and SP.starfall or nil end
    return b >= 2 and SP.starsurge or nil
end

local function Next(b, c)
    -- 没有计时不等于没挂，顺带月火術的候选另作提示。
    if c.dotNeed then
        if not c.dotNew then return c.dotNeed, "dot" end
        return c.dotNeed, (c.dotNeed == SP.moonfire and c.mfMaybe) and "dotmaybe" or "dotnew"
    end
    -- 铺：3 只以上、月蝕和化身外，别的怪月火術没有或快掉了，Tab 换个没挂的再放（SimC：3 只 +3～5%、5 只 +7～9%）。
    --     星能 ≥85 先不换：Tab 找怪要几秒，期间星能溢出（12-04 假人实测）
    if c.spread and b < 4 then return SP.moonfire, "spread" end
    -- 开：伊露恩之怒好了就按（目标快死了先留着：光束跟着目标，单只死了光束就停）
    if c.furyReady and not c.hold then return SP.fury, "fury" end
    -- 开：化身——星能 ≥85、不在化身里、月蝕快完了或强化的 3 发已用完；DoT 先补好；目标快死了也先留着
    if c.incReady and not c.hold and b >= 4 and c.incOpen then
        if c.dotPre then return c.dotPre, "dotpre" end
        return SP.inc, "inc"
    end
    -- 进：月蝕——两层快满；或不在月蝕里且星能 ≥85（有免费的觸及寰宇时 ≥72）
    if c.eclReady then
        if c.capping then return c.eclID, "cap" end
        if not c.inWindow then
            if b >= 4 then return c.eclID, "ecl" end
            if b >= 3 and Proc(b, c) then return c.eclID, "ecl72" end
        end
    end
    -- 白给：觸及寰宇——化身外放星殞術，化身里放星湧術；2 只以上一律星殞術
    if Proc(b, c) then
        if (c.multi or not c.inInc) and c.knownSF then return SP.starfall, "proc" end
        return SP.starsurge, "proc"
    end
    if c.inWindow then
        -- 留：月蝕里强化的 3 发用完、化身现在就能开，不再花，攒到 85 开化身
        --     （SimC 2026-12-04：单体 90 秒 +3%、4 只怪 +9%；见 research/2026-12-04-balance-next/simc-compare.md）
        if c.incReady and not c.hold and not c.inInc and c.emp >= 3 then return SP.starfire, "pool" end
        -- 花：月蝕、化身里星能 ≥36 就花；普通月蝕最后 5 秒、前 3 发 +20% 已用完时 ≥72 才花
        local need = (not c.inInc and c.eclRemain < 5 and c.emp >= 3) and 3 or 2
        local s = b >= need and SpendSpell(b, c)
        if s then return s, "spend" end
    elseif b >= 4 then
        -- 别溢出：蝕外星能 ≥85，再读一发星火術就溢出，花掉一发
        local s = SpendSpell(b, c)
        if s then return s, "overcap" end
    end
    -- 攒：星火術
    return SP.starfire, "fill"
end

local function Decide(b, c)
    if not c.hasTarget then return nil, nil end
    local s, k = Next(b, c)
    -- 目标太远：图标照旧（换到射程内的怪后多半就是它），框和字改成「太远 · Tab 或走近」
    return s, c.far and "far" or k
end
B.Decide = Decide

-- 摆：4 档星能各算一遍 → dec；目标可能快死时（单只、非首领）再按「快死了」算一遍 → decHold。
-- C.split = 两套不一样（屏幕上按目标血量选一套，见 Paint）
local function DecideAll()
    local hold = C.hold
    C.hold, C.split = false, false
    for b = 1, NB do dec[b].spell, dec[b].kind = Decide(b, C) end
    if C.holdable then
        C.hold = true
        for b = 1, NB do
            local h = decHold[b]
            h.spell, h.kind = Decide(b, C)
            if h.spell ~= dec[b].spell or h.kind ~= dec[b].kind then C.split = true end
        end
    end
    C.hold = hold
end

------------------------------------------------------------------------
-- 摆：让游戏按保密的数值（星能、目标血量）和阶梯曲线定透明度
------------------------------------------------------------------------
-- 阶梯曲线：points = { {横轴 0–1, 透明度}, ... }
local function StepCurve(points)
    if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and Enum and Enum.LuaCurveType and CreateColor) then return nil end
    local c = C_CurveUtil.CreateColorCurve()
    if not c then return nil end
    c:SetType(Enum.LuaCurveType.Step)
    for _, p in ipairs(points) do c:AddPoint(p[1], CreateColor(1, 1, 1, p[2])) end
    return c
end

-- 按曲线设透明度（拿到的可能仍是保密值，只能原样交给 SetAlpha）；不行返回 false
local function CurveAlpha(f, fn, ...)
    local ok, color = pcall(fn, ...)
    if not ok or color == nil then return false end
    local okA, a = pcall(U.ColorAlpha, color)
    if not okA or a == nil then return false end
    U.SetHealthAlpha(f, a)
    return true
end

-- bandCurves[预读][档]：星能正好在这一档；geCurves[预读][档]：到了这一档。预读 = 读条中的星火術会回的星能（0 或 12），
-- 门槛整体往下挪这么多（星能保密，不能自己加，只能挪曲线）
local bandCurves, geCurves, curveMax = {}, {}, nil
local function Curves(max)
    if curveMax == max then return true end
    if curveMax == false then return false end
    curveMax = false
    if not UnitPowerPercent then return false end
    for _, shift in ipairs(SHIFTS) do
        local bc, gc = {}, {}
        for b = 1, NB do
            -- 星能是整数：85 → 0.845，84 落在下面一档
            local ge = b == 1 and { { 0, 1 } } or { { 0, 0 }, { (LO[b] - shift - 0.5) / max, 1 } }
            local band = { unpack(ge) }
            if b < NB then band[#band + 1] = { (LO[b + 1] - shift - 0.5) / max, 0 } end
            bc[b], gc[b] = StepCurve(band), StepCurve(ge)
            if not (bc[b] and gc[b]) then return false end
        end
        bandCurves[shift], geCurves[shift] = bc, gc
    end
    curveMax = max
    return true
end

local function PowerAlpha(f, curves, b)
    return Curves(C.apMax or 100) and CurveAlpha(f, UnitPowerPercent, "player", POWER, false, curves[C.shift][b])
end

-- 读不到星能也没有曲线：只知道星湧術能不能放（≥36）
local function GuessBand() return C.usableSS and 2 or 1 end

-- 目标血量：above = 血量 ≥ HOLD_HP 时亮，below = 低于时亮
local holdCurves, holdAt = {}, nil
local function HoldAlpha(f, which)
    if holdAt ~= B.HOLD_HP then
        holdAt = B.HOLD_HP
        holdCurves.above = StepCurve({ { 0, 0 }, { holdAt, 1 } })
        holdCurves.below = StepCurve({ { 0, 1 }, { holdAt, 0 } })
    end
    if not (holdCurves.above and holdCurves.below and UnitHealthPercent) then return false end
    return CurveAlpha(f, UnitHealthPercent, "target", false, holdCurves[which])
end

------------------------------------------------------------------------
-- 提示区：两组图标（groups[1] 平常，groups[2] 目标快死了、大招先留着），每组 4 层对应 4 档星能。
-- 组的透明度看目标血量，层的透明度看星能，相乘后只有一层看得见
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

-- note：图标下那句话换成别的（目标快死了、大招先留着时用）
local function PaintLayer(L, spell, kind, note)
    if L.spell == spell and L.kind == kind and L.note == note then return end
    L.spell, L.kind, L.note = spell, kind, note
    if not spell then return end
    local k = KIND[kind] or KIND.fill
    L.icon:SetTexture(U.SpellIcon(spell))
    L.edge:SetColorTexture(k[1], k[2], k[3], 0.95)
    L.name:SetText(U.SpellName(spell) or "")
    L.name:SetTextColor(1, 1, 1)
    L.why:SetText(note or k[4])
    L.why:SetTextColor(k[1], k[2], k[3])
end

local function PlaceTicks(p)
    local mx = C.apMax or 100
    if p.tickMax == mx then return end
    p.tickMax = mx
    p.bar:SetMinMaxValues(0, mx)
    p.tick36:SetPoint("CENTER", p.bar, "LEFT", ICON * math.min(1, 36 / mx), 0)
    p.tick85:SetPoint("CENTER", p.bar, "LEFT", ICON * math.min(1, 85 / mx), 0)
end

local function BuildPanel()
    local p = CreateFrame("Frame", "WPSCombatAssistNext", UIParent)
    B.panel = p
    p:SetSize(ICON + 40, 4 + ICON + 5 + BAR_H + 5 + 15 + 2 + 13 + 4)
    p:SetFrameStrata("HIGH")
    p:SetMovable(true)
    p:SetClampedToScreen(true)
    p:EnableMouse(false)          -- 不挡鼠标：在屏幕中间，不能影响点怪
    p:Hide()
    p.moveBG = Tex(p, "BACKGROUND", nil, nil, 0, 0.6, 1, 0.25)
    p.moveBG:SetAllPoints()
    p.moveBG:Hide()
    p.groups, p.layers, p.layersHold = {}, {}, {}
    for g = 1, 2 do
        p.groups[g] = CreateFrame("Frame", nil, p)
        p.groups[g]:SetAllPoints()
        p.groups[g]:SetAlpha(g == 1 and 1 or 0)
    end
    for b = 1, NB do p.layers[b], p.layersHold[b] = NewLayer(p, p.groups[1]), NewLayer(p, p.groups[2]) end

    -- 战斗中 Lua 可能读不到减益。让原生容器直接在提示图标上画自己已挂的 DoT 与倒计时。
    p.dotOverlays = {}
    if WDA.playerClass == "DRUID" and not InCombatLockdown() then
        for id, aura in pairs(DOT_AURA) do
            local slot = CreateFrame("Frame", nil, p)
            slot:SetSize(ICON, ICON)
            slot:SetPoint("TOP", p, "TOP", 0, -4)
            slot.unit, slot.size, slot.info = "target", ICON, { aura = aura }
            U.EnsureBleedContainer(slot)
            U.SetAlphaCached(slot, 0)
            p.dotOverlays[id] = slot
        end
    end

    -- 星能条：只是显示，数值可能是保密值（StatusBar 收得下）
    local bar = CreateFrame("StatusBar", nil, p)
    bar:SetSize(ICON, BAR_H)
    bar:SetPoint("TOP", p, "TOP", 0, -(4 + ICON + 5))
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    bar:SetStatusBarColor(0.62, 0.52, 1.0)
    bar:SetMinMaxValues(0, 100)
    local bbg = Tex(bar, "BACKGROUND", nil, nil, 0, 0, 0, 0.75)
    bbg:SetPoint("TOPLEFT", -1, 1)
    bbg:SetPoint("BOTTOMRIGHT", 1, -1)
    local top = CreateFrame("Frame", nil, bar)
    top:SetAllPoints()
    top:SetFrameLevel(bar:GetFrameLevel() + 2)
    p.bar = bar
    p.tick36 = Tex(top, "OVERLAY", 1, BAR_H + 2, 1, 1, 1, 0.55)
    p.tick85 = Tex(top, "OVERLAY", 2, BAR_H + 6, 1, 0.82, 0.3, 1)
    PlaceTicks(p)
    -- 星能数字：图标右下角
    local num = CreateFrame("Frame", nil, p)
    num:SetAllPoints()
    num:SetFrameLevel(p:GetFrameLevel() + 20)
    p.apText = Text(num, 15)
    p.apText:SetPoint("BOTTOMRIGHT", p, "TOP", ICON / 2 - 3, -(4 + ICON - 3))

    p.handle = U.MakeDragHandle(p, "拖动这里：下一步提示（滚轮调大小）", function(self) U.SavePoint(self, "nextPoint") end)
    p.handle:ClearAllPoints()
    p.handle:SetPoint("BOTTOM", p, "TOP", 0, 6)
    p.handle:EnableMouseWheel(true)
    p.handle:SetScript("OnMouseWheel", function(_, delta) B:Nudge(delta) end)
end

local function ApplyPlace()
    B.panel:SetScale(db.nextScale or 1)
    U.ApplyPoint(B.panel, db.nextPoint)
end

-- 滚轮调大小，保持中心不动（锚点偏移量按自身缩放计）
function B:Nudge(delta)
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
    local v = C.apRaw
    if v == nil then return end
    pcall(p.bar.SetValue, p.bar, v)
    if C.ap then
        U.SetTextCached(p.apText, tostring(C.ap))
    else
        -- 保密的数字只能交给客户端排字；排不了就不显示
        p.apText.wdaText = nil
        if not pcall(p.apText.SetFormattedText, p.apText, "%d", v) then U.SetTextCached(p.apText, "") end
    end
end

local function AllSame(d)
    for b = 2, NB do
        if d[b].spell ~= d[1].spell or d[b].kind ~= d[1].kind then return false end
    end
    return true
end

-- 一组 4 层：星能读得到（或 4 档都一样）就直接定哪层亮；读不到交给曲线；曲线也不行就按星湧術能不能放估
local function PaintSet(L, d, notes)
    for b = 1, NB do PaintLayer(L[b], d[b].spell, d[b].kind, notes and notes[b] or nil) end
    local band = C.ap and BandOf(C.ap + C.shift) or (AllSame(d) and 1)
    if not band then
        for b = 1, NB do
            if not PowerAlpha(L[b], bandCurves, b) then
                band, T.src.ap = GuessBand(), "usable"
                break
            end
        end
    end
    if band then
        for b = 1, NB do U.SetAlphaCached(L[b], b == band and 1 or 0) end
    end
end

local HOLD_NOTE = "快死了 · 大招留着"
local holdNotes = {}
-- 屏幕上用哪组：B.showing = "normal" / "hold" / "curve"（按血量曲线）/ "hide"，战斗记录要记
local function Paint()
    local p = B.panel
    local G = p.groups
    local showing = "normal"
    if not C.hasTarget or not dec[1].spell or HIDE_FORMS[U.Plain(U.SafeCall(GetShapeshiftFormID)) or 0] then
        showing = "hide"
    elseif C.split and C.low ~= nil then
        showing = C.low and "hold" or "normal"
    elseif C.split and HoldAlpha(G[1], "above") and HoldAlpha(G[2], "below") then
        showing = "curve"                             -- 血量曲线用不了的话照平常提示
    end
    B.showing = showing
    -- dotNeed 的优先级高于星能和血量分档。Tab、距离、化身准备等提示不能被遮挡。
    for id, slot in pairs(p.dotOverlays) do
        U.SetAlphaCached(slot, showing ~= "hide" and not C.far and C.dotNeed == id and 1 or 0)
    end
    if showing ~= "curve" then
        U.SetAlphaCached(G[1], showing == "normal" and 1 or 0)
        U.SetAlphaCached(G[2], showing == "hold" and 1 or 0)
    end
    if showing == "normal" or showing == "curve" then PaintSet(p.layers, dec) end
    if showing == "hold" or showing == "curve" then
        for b = 1, NB do
            holdNotes[b] = (decHold[b].spell ~= dec[b].spell or decHold[b].kind ~= dec[b].kind) and HOLD_NOTE or false
        end
        PaintSet(p.layersHold, decHold, holdNotes)
    end
    SetBarValue(p)
end

-- 解锁移动、测试显示时的样子
local function PaintDemo()
    local p = B.panel
    for _, slot in pairs(p.dotOverlays) do U.SetAlphaCached(slot, 0) end
    U.SetAlphaCached(p.groups[1], 1)
    U.SetAlphaCached(p.groups[2], 0)
    PaintLayer(p.layers[1], SP.starsurge, "spend")
    for b = 1, NB do U.SetAlphaCached(p.layers[b], b == 1 and 1 or 0) end
    PlaceTicks(p)
    p.bar:SetValue(72)
    U.SetTextCached(p.apText, "72")
end

-- 每种数据这次用的来路，按场合记一份（变了才写）
local SRC_NAME = {
    read = "直接读", curve = "曲线", usable = "按能否施放估", aura = "增益", cast = "按施法推算", model = "按施法推算",
    glow = "按钮发光", infer = "按能否施放推断", plate = "按姓名板", serial = "按换目标次数", secret = "保密",
}
local PLACES = { "野外", "副本", "首领战", "大秘境" }
local DELVE = 208                               -- 地下堡的难度编号（战斗日志 ZONE_CHANGE 里是 208）
local diagAt = -100
-- 诊断（1.6.1，只记数、不影响推荐）：12-06 地下堡 13 场插件数的怪常比日志少 1～3 只、选着目标也常数成 0，
-- 12-04 大秘境没这么严重，数怪的条件 1.4.1 起没变。查是哪项检查在地下堡读不到：
-- 战斗中每秒一次，把每块姓名板四项检查的结果拼成一串计数——E 存在、A 能打、R 星湧術射程内、C 在战斗中，
-- 各记 y 是／n 不是／s 保密／x 没给值／e 出错（数怪只认 A=y、R≠n、C=y）。当前目标那块另记一份。
-- 存 WPSCombatAssistDB.balancePlates[地点]，地点比 balanceSeen 多分出「地下堡」。
local function Tri(fn, ...)
    if not fn then return "x" end
    local ok, v = pcall(fn, ...)
    if not ok then return "e" end
    if v == nil then return "x" end
    if U.IsSecret(v) then return "s" end
    return v and "y" or "n"
end

local function Tally(t, k)
    t[k] = (t[k] or 0) + 1
end

local function PlateDiag(where)
    local ok, _, _, diff = pcall(GetInstanceInfo)
    if where == PLACES[2] and ok and U.Plain(diff) == DELVE then where = "地下堡" end
    local all = db.balancePlates
    if type(all) ~= "table" or all.rv ~= B.RULES then
        all = { rv = B.RULES, since = date and date("%Y-%m-%d %H:%M") or "?" }
        db.balancePlates = all
    end
    local d = all[where]
    if not d then
        d = { scans = 0, plates = 0, zero = 0, noPlate = 0, combos = {}, target = {} }
        all[where] = d
    end
    d.scans = d.scans + 1
    if C.hasTarget and C.enemies == 0 then d.zero = d.zero + 1 end
    if C.hasTarget and not T.tgPlate then d.noPlate = d.noPlate + 1 end      -- 目标对不上任何一块姓名板
    local inRange = C_Spell and C_Spell.IsSpellInRange
    for unit in pairs(plates) do
        local combo = "E" .. Tri(UnitExists, unit) .. " A" .. Tri(UnitCanAttack, "player", unit)
            .. " R" .. Tri(inRange, SP.starsurge, unit) .. " C" .. Tri(UnitAffectingCombat, unit)
        d.plates = d.plates + 1
        Tally(d.combos, combo)
        if unit == T.tgPlate then Tally(d.target, combo) end
    end
end

local function Diag(now)
    if now - diagAt < 1 then return end
    diagAt = now
    local where = Yes(C_ChallengeMode and C_ChallengeMode.IsChallengeModeActive) and PLACES[4]
        or Yes(IsEncounterInProgress) and PLACES[3] or Yes(IsInInstance) and PLACES[2] or PLACES[1]
    db.balanceSeen = db.balanceSeen or {}
    local rec = db.balanceSeen[where] or {}
    db.balanceSeen[where] = rec
    local changed = false
    for k, v in pairs(T.src) do
        if rec[k] ~= v then rec[k], changed = v, true end
    end
    if changed and date then rec.at = date("%Y-%m-%d %H:%M") end
    if C.combat then PlateDiag(where) end
end

function B:Active() return self.spec == SPEC and db ~= nil end
function B:PanelOn() return self:Active() and db.next ~= false end

function B:Update(combat)
    if not db then return end
    local p = self.panel
    local demo = (U.state.test or U.state.moving) and self:PanelOn()
    -- 战斗中，或选中了能打的目标（打木桩时常常一两秒就脱战，提示不能跟着闪）
    local live = self:Active() and (combat or TargetLive())
    if p then U.SetShownCached(p, (demo or (live and self:PanelOn())) and true or false) end
    if not live then
        C.built = false
        if demo and p then PaintDemo() end
        -- 脱战时充能一般读得到：每秒校正一次，开打时的层数就是准的
        local now = self:Active() and GetTime()
        if now and now - (self.syncAt or -100) >= 1 then
            self.syncAt = now
            ChargeSync(now, EclID())
        end
        return
    end
    local now = GetTime()
    Build(now, combat)
    T.src.ap = C.ap and "read" or (Curves(C.apMax or 100) and "curve" or "usable")   -- 曲线临时失败时 PaintSet 会改成 usable
    DecideAll()
    if p and not demo and self:PanelOn() then Paint() end
    if demo and p then PaintDemo() end
    Diag(now)
    if B.Log then B.Log(now, combat) end
end

------------------------------------------------------------------------
-- 大招（化身）、右侧（月蝕）按钮的星能门槛
-- 返回：nil = 不管（不是平衡或没在战斗）；false = 不亮；数字 = 星能到第几档才亮（1 = 不看星能）
------------------------------------------------------------------------
function B:BurstGate()
    if not (self:Active() and C.built) then return nil end
    return C.incOpen and not C.hold and 4
end

-- 大招按钮外层（Core 的 cue.hold）：目标可能快死了、血量又保密时，按血量曲线压暗；
-- 读得到血量时由 BurstGate 直接决定。返回 true = 已设好
function B:SetHoldAlpha(f)
    if not (self:Active() and C.built) then return false end
    if not (C.holdable and C.low == nil and HoldAlpha(f, "above")) then U.SetAlphaCached(f, 1) end
    return true
end

function B:EclipseGate()
    if not (self:Active() and C.built) then return nil end
    if C.capping then return 1 end
    if C.inWindow then return false end
    return C.proc == true and 3 or 4
end

-- 门槛开没开：true / false / nil（星能保密，插件不知道）
function B:GateOpen(minBand)
    if minBand <= 1 then return true end
    if C.ap then return BandOf(C.ap + C.shift) >= minBand end
    return nil
end

function B:SetGateAlpha(f, minBand)
    local open = self:GateOpen(minBand)
    if open == nil then
        if PowerAlpha(f, geCurves, minBand) then return end
        open = GuessBand() >= minBand
    end
    U.SetAlphaCached(f, open and 1 or 0)
end

------------------------------------------------------------------------
-- 事件（Core 转过来）
------------------------------------------------------------------------
function B:Refresh()
    if self:Active() then self:Update(U.InCombat()) end
end

function B:OnCast(id)
    if U.IsSecret(id) then
        T.src.cast = "secret"      -- 连自己放了什么都保密：月蝕、化身、DoT 只能靠增益（读不到就不准）
        return
    end
    if type(id) ~= "number" then return end
    T.src.cast = "read"
    local now = GetTime()
    if B.LogCast then B.LogCast(id, now) end
    if id == SP.eclLunar or id == SP.eclSolar then
        ChargeAdvance(now)
        if T.charges >= T.maxCharges then T.rechargeStart = now end
        if T.charges > 0 then
            T.charges = T.charges - 1
        else
            T.rechargeStart = T.rechargeStart or now
        end
        T.eclEnd, T.eclCastAt, T.emp = now + ECL_DUR, now, 0
    elseif id == SP.inc then
        T.incEnd, T.emp = now + INC_DUR, 0
    elseif id == SP.starsurge or id == SP.starfall then
        if C.inWindow or now < T.eclEnd or now < T.incEnd then T.emp = T.emp + 1 end
        if id == SP.starfall and Known(KINDLING) then
            -- 同一目标可由选中序号、姓名板、GUID 同时指向，每次只延长一次。
            local extended = {}
            for _, e in pairs(T.dots) do
                for _, d in pairs(e) do
                    if not extended[d] then
                        extended[d] = true
                        local left = d.exp - now
                        if left > 0 then d.exp = now + math.min(left + KINDLING_ADD, KINDLING_CAP) end
                    end
                end
            end
        end
    elseif DOT_DUR[id] then
        ApplyDot(id, now)
    elseif id == SP.starfire then
        T.sfCasting = false        -- 读完了：星能已经加上，不再预读
    else
        return
    end
    self:Refresh()
end

-- 自己开始读条／读条停了：只管星火術，见 SF_GAIN
function B:OnCastStart(guid, id)
    if U.IsSecret(id) or id ~= SP.starfire then return end
    T.sfCasting, T.sfGUID = true, U.Plain(guid)
    T.sfUntil = GetTime() + 3          -- 星火術读条最长约 2.3 秒：漏了停止事件也不会一直预读
    self:Refresh()
end

-- 只认这一发：读条中按别的键（「另外一個動作正在進行中」）也会发 FAILED，不能当成读条停了。
-- 编号读不到时只认 STOP（读完、打断、失败，读条结束都会发）
function B:OnCastStop(guid, event)
    if not T.sfCasting then return end
    local g = U.Plain(guid)
    if T.sfGUID and g then
        if g ~= T.sfGUID then return end
    elseif event ~= "UNIT_SPELLCAST_STOP" then
        return
    end
    T.sfCasting = false
    self:Refresh()
end

function B:OnTarget()
    T.dots[T.targetSerial], T.dotCheckAt = nil, nil
    T.targetSerial = T.targetSerial + 1
    T.tgPlate, T.enemiesAt, T.plateRetries = nil, -100, 0
    if self:Active() and TargetLive() then
        DotKey()
        for _, slot in pairs(self.panel.dotOverlays) do
            if slot.container then pcall(slot.container.UpdateAllAuras, slot.container) end
        end
    end
end

-- 姓名板出现或收回：这个编号换了一只怪（或没了），按编号记的月火術、日炎術作废
function B:OnPlate(unit, added)
    if type(unit) ~= "string" then return end
    plates[unit] = added and true or nil
    plateKeys[unit] = nil
    local key = "plate:" .. unit
    T.dots[key] = nil
    for i = #T.near, 1, -1 do
        if T.near[i] == key then table.remove(T.near, i) end
    end
    for _, w in ipairs(T.twin) do w.cands[key] = nil end
    T.tgPlate, T.enemiesAt, T.plateRetries = nil, -100, 0
end

-- 脱战：清掉过期的 DoT 记录
function B:OnCombatEnd()
    local now = GetTime()
    for key, e in pairs(T.dots) do
        local live = false
        for _, d in pairs(e) do live = live or d.exp > now end
        if not live then T.dots[key] = nil end
    end
    for i = #T.twin, 1, -1 do
        if not T.dots[T.twin[i].k] then table.remove(T.twin, i) end
    end
    if B.LogEnd then B.LogEnd(now) end
    C.built = false
end

function B:OnSpec()
    self.spec = U.CurrentSpecID()
    for k in pairs(known) do known[k] = nil end
end

function B:SetMoving(on)
    local p = self.panel
    if not p then return end
    p.moveBG:SetShown(on and self:PanelOn() or false)
    p.handle:SetShown(on and self:PanelOn() or false)
end

B.DEFAULT_POINT = { "CENTER", "CENTER", 0, -150 }
function B:ResetPosition()
    db.nextPoint, db.nextScale = { unpack(B.DEFAULT_POINT) }, 1
    ApplyPlace()
end

function B:SetEnabled(on)
    db.next = on and true or false
    self:SetMoving(U.state.moving)
    self:Update(U.InCombat())
end

function B:StatusLines(out)
    if not self:Active() then return end
    out[#out + 1] = string.format("下一步提示（平衡）：%s；大小 %d%%；%s", db.next ~= false and "开" or "关",
        math.floor((db.nextScale or 1) * 100 + 0.5), "/wpsca move 解锁拖动，/wpsca next 开关")
    if self.pretend then out[#out + 1] = "  调试：战斗中假装什么都读不到（/wpsca pretend off 关）" end
    out[#out + 1] = B.LogStatus and B.LogStatus()
    for _, where in ipairs(PLACES) do
        local r = db.balanceSeen and db.balanceSeen[where]
        if r then
            out[#out + 1] = string.format("  %s（%s）：星能 %s｜月蝕 %s｜化身 %s｜觸及寰宇 %s｜月蝕层数 %s｜目标 %s｜自己施法 %s",
                where, r.at or "?", SRC_NAME[r.ap] or "?", SRC_NAME[r.ecl] or "?", SRC_NAME[r.inc] or "?",
                SRC_NAME[r.proc] or "?", SRC_NAME[r.charges] or "?", SRC_NAME[r.guid] or "?", SRC_NAME[r.cast] or "?")
        end
    end
end

function B:Setup(database, util)
    db, U = database, util
    if db.next == nil then db.next = true end
    if type(db.nextPoint) ~= "table" then db.nextPoint = { unpack(B.DEFAULT_POINT) } end
    db.nextScale = db.nextScale or 1
    self.spec = U.CurrentSpecID()
    for i = 1, 40 do
        if Yes(UnitExists, "nameplate" .. i) then plates["nameplate" .. i] = true end
    end
    if C_Secrets and C_Secrets.GetPowerTypeSecrecy then
        db.balanceSeen = db.balanceSeen or {}
        db.balanceSeen.powerSecrecy = U.Plain(U.SafeCall(C_Secrets.GetPowerTypeSecrecy, POWER))
    end
    if not self.panel then BuildPanel() end
    ApplyPlace()
    if B.LogSetup then B.LogSetup(db, U) end
end
