-- WPS 队伍框：装等（0.4.0；0.4.2 按用户要求：首次 2 秒一人，之后一小时重读，或你自己观察时顺便更新；
-- 0.4.3 加目标框：选中的玩家在游戏自带目标框的等级和名字上方显示装等小数字）
-- 自己：GetAverageItemLevel() 的「已装备」装等，随时可读。
-- 别人：只能靠「观察」——脱战时一次观察一个人（NotifyInspect → INSPECT_READY →
-- C_PaperDollInfo.GetInspectItemLevel），按 GUID 缓存；战斗中不观察，显示最后一次读到的数。
-- 队友和目标共用一条队列：两次观察至少隔 2 秒，读过的人一小时内不再观察。
-- 不碰用户自己打开的观察窗口；也不调 ClearInspectPlayer，免得打断别的插件或观察窗口。
local _, ns = ...
local isSecret = ns.isSecret

local IL = { cache = {} }   -- guid -> { v = 装等, at = 读到时 GetTime(), fails/failAt = 连续失败 }
ns.ilvl = IL

local PARTY = { "party1", "party2", "party3", "party4" }
-- 读取频率（用户 11-29 定）：进队每人读一次、两人之间隔 2 秒；之后一小时重读一次。
-- 换装备不触发重读；你自己打开别人的观察面板时，结果顺便记下（INSPECT_READY）。
-- 读不到就 30 秒起翻倍、最长 10 分钟再试。
local REFRESH = 3600    -- 多久重读一次
local TIMEOUT = 4       -- 观察请求几秒没回就算这次失败
local GAP = 2           -- 两次观察之间至少隔几秒（服务器对观察有频率限制）
local RETRY = 30        -- 第一次失败（距离太远、没回应）后多久再试这个人
local RETRY_MAX = 600   -- 连续失败时每次翻倍，最长隔这么久
local KEEP_DAYS = 3     -- 存档里的旧装等保留几天（重载后先显示，再按需重查）
local CACHE_MAX = 300   -- 内存里最多记多少人：主城里点过的路人超过这个数就清掉（队友、当前目标留着）

local pending, nextAt, lastRead = nil, 0, nil
local idleUntil = 0          -- 全队都读到时，下次有事要做的时间：之前每秒检查只比较一次时间
local partyGuid, guidDirty, guidPartial = {}, true, false   -- guid -> 单位，换队时重建
local cacheSize = 0

local function plain(fn, ...)
    if not fn then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or isSecret(v) then return nil end
    return v
end

local function now() return GetTime and GetTime() or 0 end

local function PlayerLevel()
    if not GetAverageItemLevel then return nil end
    local ok, _, equipped = pcall(GetAverageItemLevel)
    if ok and type(equipped) == "number" and not isSecret(equipped) and equipped > 0 then
        return math.floor(equipped)   -- 和人物面板一样取整数部分
    end
    return nil
end

-- 存档：重载后先显示上次读到的数（大秘境里如果观察不了，也不至于全空）。只存队友，路人只记在内存里
local function Store()
    local db = ns.db
    if not db then return nil end
    db.ilvlCache = db.ilvlCache or {}
    return db.ilvlCache
end

local function RebuildGuids()
    for k in pairs(partyGuid) do partyGuid[k] = nil end
    guidPartial = false
    for _, unit in ipairs(PARTY) do
        local g = plain(UnitGUID, unit)
        if g then
            partyGuid[g] = unit
        elseif plain(UnitExists, unit) ~= false then
            guidPartial = true          -- 读不到是谁：这次不能只靠表判断
        end
    end
    guidDirty = false
end

-- 这个 GUID 是哪个队友（不是队友就 nil）。别的插件观察路人时，大多一查表就结束。
local function UnitForGuid(guid)
    if guidDirty then RebuildGuids() end
    local unit = partyGuid[guid]
    if unit and plain(UnitGUID, unit) == guid then return unit end
    if unit or guidPartial then
        RebuildGuids()                  -- 表过期或不全：重查一遍
        unit = partyGuid[guid]
        if unit and plain(UnitGUID, unit) == guid then return unit end
    end
    return nil
end

-- 缓存满了：只留队友、存过档的人、当前目标和正要记的这个人
local function Trim(keep)
    RebuildGuids()
    local st = Store()
    local tg = plain(UnitGUID, "target")
    local n = 0
    for g in pairs(IL.cache) do
        if g == keep or g == tg or partyGuid[g] or (st and st[g]) then
            n = n + 1
        else
            IL.cache[g] = nil
        end
    end
    cacheSize = n
end

local function Put(guid, c)
    if IL.cache[guid] == nil then
        cacheSize = cacheSize + 1
        if cacheSize > CACHE_MAX then Trim(guid) end
    end
    IL.cache[guid] = c
end

local function Remember(guid, v, party)
    Put(guid, { v = v, at = now() })   -- 新表：清掉失败次数
    local st = Store()
    if st and (party or st[guid]) then st[guid] = { v = v, t = time and time() or 0 } end
end

function IL:LoadStore()
    local st = Store()
    if not st then return end
    local t = time and time() or 0
    for guid, e in pairs(st) do
        if type(e) ~= "table" or type(e.v) ~= "number" or (t - (e.t or 0)) > KEEP_DAYS * 86400 then
            st[guid] = nil
        elseif not self.cache[guid] then
            -- 按存档里真实的读取时间算：刚读过的不会因为重载再读一遍
            local age = math.max(0, t - (e.t or 0))
            Put(guid, { v = e.v, at = now() - age })
        end
    end
end

-- 返回 装等（可能为 nil）, 能否判断（战斗中 GUID 保密时为 false：调用方决定保持还是隐藏）
function IL:Value(unit)
    if unit == "player" or plain(UnitIsUnit, unit, "player") then
        return PlayerLevel(), true
    end
    local guid = plain(UnitGUID, unit)
    if not guid then
        if plain(UnitExists, unit) == false then return nil, true end
        return nil, false
    end
    local c = self.cache[guid]
    return c and c.v or nil, true
end

local function RetryDelay(c)
    local d = RETRY * 2 ^ math.max(0, (c.fails or 1) - 1)
    return math.min(d, RETRY_MAX)
end

local function Failed(guid)
    local c = IL.cache[guid] or {}
    c.fails = (c.fails or 0) + 1
    c.failAt = now()
    Put(guid, c)
end

-- 这个人什么时候该读（<= 现在就是该读了）
local function DueAt(guid, t)
    local c = IL.cache[guid]
    if c and c.failAt and t - c.failAt < RetryDelay(c) then return c.failAt + RetryDelay(c) end
    if not c or not c.v then return t end
    return (c.at or 0) + REFRESH
end

local function InspectWindowOpen()
    local f = _G.InspectFrame
    return f and plain(f.IsShown, f) == true
end

local function Inspectable(unit)
    return plain(UnitIsConnected, unit) and plain(CanInspect, unit) and plain(UnitIsVisible, unit)
end

-- 选中的是别的玩家：返回他的 GUID（自己、NPC、读不到时为 nil）
local function TargetPlayerGuid()
    if not plain(UnitIsPlayer, "target") or plain(UnitIsUnit, "target", "player") then return nil end
    return plain(UnitGUID, "target")
end

-- 一次检查里的两个结论：最早什么时候又有人该读、有没有该读却读不了的人
local soonest, blocked = math.huge, false

-- 该读且能读就发观察请求（返回 true）；不该读就记下什么时候该读
local function Try(unit, guid, t)
    local due = DueAt(guid, t)
    if due > t then
        if due < soonest then soonest = due end
    elseif Inspectable(unit) then
        pending = { guid = guid, unit = unit, at = t }
        nextAt = t + GAP
        pcall(NotifyInspect, unit)
        return true
    else
        blocked = true                  -- 该读但现在读不了（离得远、离线）：每秒再看
    end
end

-- 每秒跑一次：有需要、条件合适时观察下一个人（先目标——你正看着它，再队友）
function IL:Pump()
    local t = now()
    if pending then
        if t - pending.at < TIMEOUT then return end
        Failed(pending.guid)
        pending = nil
        idleUntil = 0
    end
    if t < idleUntil or t < nextAt or not NotifyInspect then return end
    if InCombatLockdown() or InspectWindowOpen() then return end
    if ns.db and ns.db.ilvl == false then return end
    soonest, blocked = math.huge, false
    local tg = TargetPlayerGuid()
    if tg and Try("target", tg, t) then return end
    for _, unit in ipairs(PARTY) do
        local guid = plain(UnitGUID, unit)
        if guid then
            if Try(unit, guid, t) then return end
        elseif plain(UnitExists, unit) ~= false then
            blocked = true              -- 有人但读不到是谁：每秒再看
        end
    end
    idleUntil = blocked and 0 or soonest
end

-- 换队、进出副本、开关装等后，重新检查一遍
function IL:Wake()
    idleUntil = 0
    guidDirty = true
end

-- 观察结果到了。别人（或用户自己）观察队友、目标时也顺便记下。
function IL:OnInspectReady(guid)
    if type(guid) ~= "string" or isSecret(guid) then return end
    local mine = pending and pending.guid == guid   -- 我们发的请求；否则是你自己（或别的插件）观察的
    local sent = mine and pending.unit
    if mine then pending = nil end
    local unit = UnitForGuid(guid)
    local party = unit ~= nil
    if not unit then
        local tg = IL.targetGuid
        if tg == nil and plain(UnitIsPlayer, "target") then tg = TargetPlayerGuid() end   -- 换目标时读不到（战斗中）：现在再读
        if tg == guid then
            unit = "target"
        elseif sent and plain(UnitGUID, sent) == guid then
            unit = sent
        end
    end
    if not unit or not (C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel) then return end
    local v = plain(C_PaperDollInfo.GetInspectItemLevel, unit)
    if type(v) == "number" and v > 0 then
        Remember(guid, math.floor(v), party)
        lastRead = date and date("%H:%M") or nil
        if ns.UpdateItemLevels then ns:UpdateItemLevels(not party and "target" or nil) end
    elseif mine then
        Failed(guid)   -- 物品资料还没到客户端时会是 0：稍后再试（别人观察读到 0 不算我们失败）
    end
end

-- ------------------------------------------------------------
-- 目标框装等：游戏自带目标框的等级和名字上方，和队伍框同样的小白字
-- ------------------------------------------------------------
local targetFS, targetText, targetShown = nil, "", false

local function TargetString()
    if targetFS then return targetFS end
    local content = _G.TargetFrame and _G.TargetFrame.TargetFrameContent
    local main = content and content.TargetFrameContentMain
    local anchor = main and (main.LevelText or main.Name)
    if not (anchor and main.CreateFontString) then return nil end   -- 目标框换成了别的插件：不显示
    local fs = main:CreateFontString(nil, "OVERLAY")
    if not fs:SetFont(ns.ILVL_FONT or "Fonts\\ARHei.ttf", ns.SIZE.ilvl, "") and GameFontNormalSmall then
        fs:SetFontObject(GameFontNormalSmall)
    end
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 0.85)
    fs:SetJustifyH("LEFT")
    local c = ns.COLORS.ilvl
    fs:SetTextColor(c[1], c[2], c[3], c[4])
    fs:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
    fs:Hide()
    targetFS = fs
    IL.targetText = fs
    return fs
end

-- 选中目标、读到装等、自己换装备时刷新。读不到是谁（战斗中保密）时隐藏：可能已经换了人
function IL:UpdateTarget()
    local fs = TargetString()
    if not fs then return end
    local v
    if not (ns.db and ns.db.ilvl == false) and plain(UnitIsPlayer, "target") then
        local value, readable = self:Value("target")
        if readable then v = value end
    end
    local text = v and tostring(v) or ""
    if text ~= targetText then fs:SetText(text); targetText = text end
    local show = v ~= nil
    if show ~= targetShown then
        if show then fs:Show() else fs:Hide() end
        targetShown = show
    end
end

function IL:Hint()
    if ns.db and ns.db.ilvl == false then return "装等：已关闭（/wpsp ilvl on 打开）" end
    local total, known = 0, 0
    for _, unit in ipairs(PARTY) do
        if plain(UnitExists, unit) then
            total = total + 1
            local v = self:Value(unit)
            if v then known = known + 1 end
        end
    end
    local me = PlayerLevel()
    local target = ""
    if plain(UnitIsPlayer, "target") then
        local v = self:Value("target")
        target = "；目标 " .. (v and tostring(v) or "还没读到")
    end
    return ("装等：自己 %s；队友 %d/%d 已读到%s%s%s"):format(me and tostring(me) or "读不到", known, total,
        target, lastRead and ("（最近一次 " .. lastRead .. "）") or "",
        pending and "，正在观察一人" or "")
end

-- 事件
local f = CreateFrame("Frame")
IL.frame = f
local handlers = {}
IL.handlers = handlers

function handlers.INSPECT_READY(guid) IL:OnInspectReady(guid) end
-- 自己换装备：只刷自己那一条（和选中自己时的目标框）。换队、进出副本时整队的刷新由 Frames.lua 的 UpdateAll 做（含装等），这里只叫醒观察
local function refreshMine() if ns.UpdateItemLevels then ns:UpdateItemLevels("player") end end
handlers.PLAYER_EQUIPMENT_CHANGED = refreshMine
handlers.PLAYER_AVG_ITEM_LEVEL_UPDATE = refreshMine
function handlers.GROUP_ROSTER_UPDATE() IL:Wake() end
handlers.PLAYER_ENTERING_WORLD = handlers.GROUP_ROSTER_UPDATE
-- 换目标：先显示缓存里的数，没有或过期就在下一次检查（1 秒内）排队观察
function handlers.PLAYER_TARGET_CHANGED()
    IL.targetGuid = TargetPlayerGuid()   -- 记下是谁：别人观察路人时比一下字符串就结束
    idleUntil = 0
    IL:UpdateTarget()
end

f:SetScript("OnEvent", function(_, event, ...)
    local h = handlers[event]
    if h then h(...) end
end)
for e in pairs(handlers) do pcall(f.RegisterEvent, f, e) end

-- 每秒检查一次：用计时器（每秒进插件 1 次），不用每帧 OnUpdate
if C_Timer and C_Timer.NewTicker then
    IL.ticker = ns.SafeTicker(1, function() IL:Pump() end)
else
    local acc = 0
    f:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + elapsed
        if acc < 1 then return end
        acc = 0
        IL:Pump()
    end)
end
