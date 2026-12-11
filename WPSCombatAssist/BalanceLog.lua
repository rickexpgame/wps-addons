-- WPS 战斗助手 · 平衡德下一步提示的战斗记录（常开、轻量；/wpsca log on|off|clear）
-- 只在客户端战斗日志开着时记：副本、团本、地下堡里快照插件会自动开，野外、木桩要自己 /combatlog。
-- 核对时拿同一时间的战斗日志当真实情况（星能、月蝕、化身、觸及寰宇、DoT、目标血量），见 tools/balance_review.py。
--
-- 每场战斗（WPSCombatAssistDB.balanceLog.fights[i]）：
--   wall/t0/at：开打时的系统时间（秒）、GetTime()、本地时间；zone/itype/diff：地点；guid：自己；rv：规则版本；
--   apMax/recharge/maxCh/holdHP：星能上限、月蝕一层回复秒数、层数上限、「快死了」血量线；boss：打过首领；
--   ak：点了憑空點火（星殞術延长 DoT，核对工具倒推 DoT 剩余要用）。
--   h：提示或局面变了就记一条（否则每秒一条），字段用 | 分隔：
--     1 时间（距 t0 秒） 2 四档推荐「技能:类别」逗号分隔（目标血量够） 3 同上但目标快死了（两套不同时才有）
--     4 屏幕用哪套 normal/hold/curve/hide 5 星能来源 read/curve/usable 6 月蝕剩余 7 化身剩余 8 月蝕层数
--     9 下一层还要几秒 10 觸及寰宇 1/0/- 11 月火術剩余 12 日炎術剩余 13 几只怪 14 本次月蝕已强化发数
--     15 读到的开关（位，见 FLAGS；另 256 血量低于线、512 血量不低——都没有 = 血量保密，1024 目标在射程外）
--     16 目标（g 里第几个，0 = 读不到；插件读到的 GUID 和战斗日志里的不是一套，核对工具按施法目标配对）
--     17 预读：正在读星火術时分档先加的星能（0 / 12）
--     18 射程内别的怪（当前目标以外）月火術没有或快掉了的几只，- = 认不出谁是谁
--     19 换过几次目标（1.6.1 起；副本里目标 GUID 保密时，核对工具靠它判断 Tab 之后打的是不是同一只）
--   c：自己每次施法「时间|技能编号|换过几次目标」，用来和战斗日志对时间、配目标。g：目标 GUID 表。
-- 一条约 100 字节；最多留 FIGHTS 场（首领战优先），每场最多 MAX_ROWS 条；太短（施法不到 3 次）的不留。重载或登出时写进存档。

local WDA = _G.WPSCombatAssist
local B = WDA and WDA.balance
if not B then return end

local FIGHTS, KEEP_BOSS, MAX_ROWS, MIN_CASTS = 24, 12, 4000, 3
local BEAT = 1.0
local MERGE = 6          -- 脱战不到 6 秒又打（木桩常一两秒就脱战）：算同一场
-- 第 15 列的位 1、2、4…128：有目标、月蝕冷却好了、伊露恩之怒好了、化身好了且目标值得、星湧術能放、星殞術能放、首领、单只非首领
local FLAGS = { "hasTarget", "eclRaw", "furyReady", "incReady", "usableSS", "usableSF", "boss", "holdable" }

local db, U
local cur                -- 正在记的这场
local skip = false       -- 这次开打时战斗日志没开：整场不记
local endedAt, endedZone, lastAt = -100, nil, -100
local prev, gi = {}, {}  -- 上一条的离散项；目标 GUID → g 里的序号（只在内存里）
local NONE = {}

local function Logging()
    local ok, on = pcall(C_ChatInfo and C_ChatInfo.IsLoggingCombat)
    return ok and on == true
end

local function Bosses(fights)
    local n = 0
    for _, f in ipairs(fights) do
        if f.boss then n = n + 1 end
    end
    return n
end

-- 太短的不留；超出场数时先丢最早的非首领战，首领战超过 KEEP_BOSS 场才丢首领战
local function Prune()
    local fights = db.balanceLog.fights
    for i = #fights, 1, -1 do
        local f = fights[i]
        if f ~= cur and f.dur and #f.c < MIN_CASTS then table.remove(fights, i) end
    end
    while #fights > FIGHTS do
        local drop
        local bosses = Bosses(fights)
        for i, f in ipairs(fights) do
            if f ~= cur and (not f.boss or bosses > KEEP_BOSS) then drop = i break end
        end
        if not drop then break end
        table.remove(fights, drop)
    end
end

local function Start(now)
    local ok, name, itype, _, diff = pcall(GetInstanceInfo)
    local zone = ok and U.Plain(name) or "?"
    local fights = db.balanceLog.fights
    local last = fights[#fights]
    lastAt = -100
    for k in pairs(gi) do gi[k] = nil end
    if last and last.dur and now - endedAt < MERGE and endedZone == zone and now > last.t0 then
        cur = last                                   -- 接着上一场记
        cur.dur = nil
        for i, g in ipairs(cur.g) do gi[g] = i end
        return
    end
    cur = {
        v = 1, rv = B.RULES, at = date and date("%Y-%m-%d %H:%M:%S") or "?", wall = time and time() or 0, t0 = now,
        zone = zone, itype = ok and U.Plain(itype) or "none", diff = ok and U.Plain(diff) or 0,
        guid = U.Plain(U.SafeCall(UnitGUID, "player")), apMax = B.C.apMax, recharge = B.T.recharge,
        maxCh = B.T.maxCharges, holdHP = B.HOLD_HP, ak = B.HasKindling(), h = {}, c = {}, g = {},
    }
    fights[#fights + 1] = cur
    Prune()
end

local buf = {}
local function Key(set)
    for b = 1, #set do buf[b] = tostring(set[b].spell or "-") .. ":" .. tostring(set[b].kind or "-") end
    return table.concat(buf, ",", 1, #set)
end

local function TargetIndex()
    local g = U.SafeCall(UnitGUID, "target")
    if g == nil or U.IsSecret(g) or type(g) ~= "string" then return 0 end
    if not gi[g] then
        cur.g[#cur.g + 1] = g
        gi[g] = #cur.g
    end
    return gi[g]
end

local function Flags(C)
    local f = 0
    for i, k in ipairs(FLAGS) do
        if C[k] then f = f + 2 ^ (i - 1) end
    end
    if C.low ~= nil then f = f + (C.low and 256 or 512) end
    return C.far and f + 1024 or f
end

-- 第 i 个离散项和上一条不一样：记下这次的，返回 1（否则 0）
local function Diff(i, v)
    if prev[i] == v then return 0 end
    prev[i] = v
    return 1
end

local function Num1(v) return v and string.format("%.1f", v) or "-" end

function B.Log(now, combat)
    if not (combat and db and db.balanceLogOn ~= false) or skip then return end
    if not cur then
        if not Logging() then
            skip = true
            return
        end
        Start(now)
    end
    local C, T = B.C, B.T
    if not C.built then return end
    if not cur.boss and (C.boss or U.Plain(U.SafeCall(IsEncounterInProgress)) == true) then cur.boss = true end
    local tg, flags, split = TargetIndex(), Flags(C), C.split and true or false
    local n = Diff(1, B.showing) + Diff(2, T.src.ap) + Diff(3, tg) + Diff(4, flags) + Diff(5, C.enemies)
        + Diff(6, C.proc) + Diff(7, C.shift) + Diff(8, C.mfOther) + Diff("ts", T.targetSerial)
    for b = 1, #B.dec do
        local d, h = B.dec[b], split and B.decHold[b] or NONE
        n = n + Diff(b * 4 + 5, d.spell) + Diff(b * 4 + 6, d.kind) + Diff(b * 4 + 7, h.spell) + Diff(b * 4 + 8, h.kind)
    end
    if (n == 0 and now - lastAt < BEAT) or #cur.h >= MAX_ROWS then return end
    lastAt = now
    local key = B.DotKey()
    cur.h[#cur.h + 1] = string.format("%.2f|%s|%s|%s|%s|%.1f|%.1f|%s|%s|%s|%s|%s|%d|%d|%d|%d|%d|%s|%d",
        now - cur.t0, Key(B.dec), split and Key(B.decHold) or "", B.showing or "-", T.src.ap or "-",
        C.eclRemain or 0, C.incRemain or 0, tostring(C.charges or "-"), Num1(C.nextCharge),
        C.proc == true and "1" or (C.proc == false and "0" or "-"),
        Num1(B.DotRemain(8921, key, now)), Num1(B.DotRemain(93402, key, now)),
        C.enemies or 0, C.emp or 0, flags, tg, C.shift or 0, C.mfOther and tostring(C.mfOther) or "-", T.targetSerial)
end

function B.LogCast(id, now)
    if cur and #cur.c < MAX_ROWS then cur.c[#cur.c + 1] = string.format("%.2f|%d|%d", now - cur.t0, id, B.T.targetSerial) end
end

function B.LogEnd(now)
    skip = false
    if not cur then return end
    cur.dur = math.floor((now - cur.t0) * 100 + 0.5) / 100
    endedAt, endedZone, cur = now, cur.zone, nil
    Prune()
end

-- /wpsca log on|off|clear；返回给玩家看的一句话
function B:SetLog(mode)
    if not db then return "还没加载完。" end
    if mode == "off" then
        db.balanceLogOn = false
        if cur then B.LogEnd(GetTime()) end
        return "平衡德战斗记录：关。"
    elseif mode == "clear" then
        db.balanceLog.fights, cur = {}, nil
        return "平衡德战斗记录：已清空。"
    end
    db.balanceLogOn = true
    return "平衡德战斗记录：开（战斗日志开着时自动记；野外、木桩先 /combatlog）。"
end

function B.LogStatus()
    if not (db and db.balanceLog) then return nil end
    local fights = db.balanceLog.fights
    return string.format("  战斗记录：%s；已留 %d 场（首领战 %d）；战斗日志现在%s",
        db.balanceLogOn ~= false and "开" or "关", #fights, Bosses(fights), Logging() and "开着" or "没开（不记）")
end

function B.LogSetup(database, util)
    db, U = database, util
    if type(db.balanceLog) ~= "table" or type(db.balanceLog.fights) ~= "table" then db.balanceLog = { fights = {} } end
    -- 上次没正常结束的（重载、掉线）：按最后一条记录收尾
    for _, f in ipairs(db.balanceLog.fights) do
        if not f.dur then
            local row = f.h[#f.h]
            f.dur, f.cut = row and tonumber(row:match("^([^|]+)")) or 0, true
        end
    end
    cur, skip = nil, false
end
