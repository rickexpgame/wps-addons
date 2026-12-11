-- WPS 队伍框：设置、点击施法、隐藏游戏自带队伍框
-- 12.x 规则：战斗中读不到增减益和多数单位数据；显示只走客户端允许的方式
-- （StatusBar/SetText/SetAlphaFromBoolean 接受保密值，增减益交给原生 AuraContainer）。
local _, ns = ...

-- 计时器回调：出错也不让计时器停掉（暴雪的计时器回调报错后可能不再排下一次），错误照常报出（0.4.3）
function ns.SafeTicker(interval, fn)
    return C_Timer.NewTicker(interval, function()
        local ok, err = pcall(fn)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end)
end

ns.UNITS = { "player", "party1", "party2", "party3", "party4" }

-- 给「WPS 设置」面板用的公开接口
_G.WPSPartyAPI = ns

ns.DEFAULTS = {
    point = { "RIGHT", "CENTER", -250, -30 },
    scale = 1.2,
    locked = true,
    friendlyPlates = true,   -- 友方玩家血条只在副本里显示（见下）
    ilvl = true,             -- 名字下方、压在框下边线上的装等（0.4.0）
}
ns.DB_VERSION = 2

-- 换显示器自适配：位置按「屏幕比例」存，两块屏幕共用一份；大小随屏幕高度（与游戏 UI 缩放一致）。
-- 默认：队伍框左上角在屏幕左起 23%、下起 57.5%（Studio Display 上调好的位置）。
-- DisplayKey 只用来发现「换了屏幕」并重新摆放。
ns.DEFAULT_LAYOUT = { fx = 0.23, fy = 0.575 }
function ns.DisplayKey()
    if GetPhysicalScreenSize then
        local ok, w, h = pcall(GetPhysicalScreenSize)
        if ok and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
            return ("%dx%d"):format(w, h)
        end
    end
    local w, h = GetScreenWidth and GetScreenWidth() or 0, GetScreenHeight and GetScreenHeight() or 0
    return ("%dx%d"):format(math.floor(w + 0.5), math.floor(h + 0.5))
end

-- 字体：自己建一个「字体家族」，成员和游戏 SystemFont_Med1 一样：
-- 简体字走 ARHei（0.1.9 前用楷体 ARKai_T），繁体字和「‧」走 blei00d；游戏按整行选成员
-- （头像框里繁简混排的名字能显示就是靠这个）。只给一个字体文件会丢掉互补，出现方块。
local FAMILY_FILES = {
    { "roman", "Fonts\\FRIZQT__.TTF" },
    { "korean", "Fonts\\2002.TTF" },
    { "simplifiedchinese", "Fonts\\ARHei.ttf" },   -- 黑体：与繁体 blei00d 同为无衬线，整体一致
    { "traditionalchinese", "Fonts\\ARHei.ttf" },   -- 0.2.0：简繁都用同一黑体，整体粗细一致（游戏按整行选成员，混用会一行粗一行细）
    { "russian", "Fonts\\FRIZQT___CYR.TTF" },
}
local fontFamilies = {}
function ns.FontObject(size, flags)
    flags = flags or ""
    local key = size .. "|" .. flags
    if fontFamilies[key] ~= nil then return fontFamilies[key] or nil end
    local obj
    if CreateFontFamily then
        local members = {}
        for _, m in ipairs(FAMILY_FILES) do
            members[#members + 1] = { alphabet = m[1], file = m[2], height = size, flags = flags }
        end
        local name = ("WPSPartyFont%d%s"):format(size, (flags:gsub("%W", "")))
        local ok, fam = pcall(CreateFontFamily, name, members)
        if ok and fam then obj = fam end
    end
    fontFamilies[key] = obj or false
    return obj
end

-- 后备：建不了字体家族时，借用游戏字体对象的字体文件。
-- 不能用 STANDARD_TEXT_FONT：繁体客户端的这个字体缺简体字（11-21 21:5x 截图「章□□子」）。
function ns.ClientFont()
    for _, obj in ipairs({ GameFontNormal or false, ChatFontNormal or false, GameFontHighlight or false }) do
        if obj and obj.GetFont then
            local ok, path = pcall(obj.GetFont, obj)
            if ok and type(path) == "string" and path ~= "" then return path end
        end
    end
    return "Fonts\\ARKai_T.ttf"
end

ns.SIZE = {
    width = 224, height = 38, gap = 4,
    hot = 22,       -- 自己的持续治疗图标
    hotMax = 5,     -- 条内最多显示几个持续治疗（0.3.2 起 3→5，恢復德常超过 3 个）
    debuff = 30,    -- 可驱散减益图标
    name = 15, status = 12,
    ilvl = 9,       -- 装等字号：约名字的六成（0.4.0，11-29 用户选定「压在下边线上」）
}

-- 0.1.6 视觉：职业色血条（压暗 28%，白字清楚）＋近黑掉血底＋细淡边＋顶部高光
ns.COLORS = {
    fill     = { 0.30, 0.34, 0.40 },         -- 读不到职业时的血条色
    missing  = { 0.055, 0.06, 0.075, 0.9 },  -- 掉的血：近黑底
    edge     = { 1, 1, 1, 0.08 },            -- 平时：很淡的细边
    target   = { 1, 1, 1, 0.95 },            -- 当前选中：亮白边
    dead     = { 0.45, 0.45, 0.48 },
    name     = { 0.97, 0.97, 0.97 },
    status   = { 1, 0.42, 0.42 },
    ilvl     = { 1, 1, 1, 0.82 },            -- 装等：白字八成不透明，不抢名字
    classDim = 0.72,
}

-- 驱散类型颜色（边框和条上的染色）
ns.DISPEL_COLORS = {
    Magic   = { 0.25, 0.60, 1.00 },
    Curse   = { 0.70, 0.30, 1.00 },
    Disease = { 0.85, 0.60, 0.15 },
    Poison  = { 0.20, 0.80, 0.25 },
    Bleed   = { 0.95, 0.20, 0.20 },
}

-- 右键癒合只在这些专精用（野性有掠食者之速可以瞬发，恢復本来就是治疗）。
-- 11-25 用户：守護（坦克）专精癒合不能瞬发，右侧癒合格和右键癒合都不要。
-- 右侧治疗格按专精另配，见 HEAL_CELLS。
local HEAL_SPECS_DRUID = { [103] = true, [105] = true }
-- 牧师：戒律 256、神圣 257 是治疗；暗影 258 右键留给菜单
local HEAL_SPECS_PRIEST = { [256] = true, [257] = true }

-- 点击施法（按职业）。spell 写技能 ID，运行时换成客户端名称；没学会的不绑定。
-- specs：只在这些专精绑定；不符合时改用 fallback。
-- 唤魔师：11-21 用户要求左键改为选中，逆轉挪到中键；其余沿用 HealBot 里设好的键。
ns.BINDINGS = {
    EVOKER = {
        { mod = "",       button = 1, action = "target" },                   -- 左键 选中
        { mod = "",       button = 3, spell = 366155 },                      -- 中键 逆轉
        { mod = "",       button = 2, spell = 360995 },                      -- 右键 翠綠之擁
        { mod = "shift-", button = 1, spell = 364343 },                      -- Shift+左 回音
        { mod = "shift-", button = 2, spell = 360823 },                      -- Shift+右 自然化
        { mod = "ctrl-",  button = 1, action = "target" },                   -- Ctrl+左 选中
    },
    -- 11-25 用户（野性）要求队友点击能放癒合：右键癒合，驱散挪到 Shift+右（和唤魔师同一套：右键治疗、Shift+右驱散）；
    -- 右侧驱散格照样能点
    DRUID = {
        { mod = "",       button = 1, action = "target" },                   -- 左键 选中
        { mod = "",       button = 2, spell = 8936, specs = HEAL_SPECS_DRUID, fallback = "togglemenu" }, -- 右键 癒合（守護/平衡：菜单）
        { mod = "shift-", button = 2, spell = 88423, alt = 2782 },           -- Shift+右 驱散（自然之癒／解除腐化）
        { mod = "ctrl-",  button = 1, action = "target" },
    },
    -- 牧师（三系）：右键快速治療（暗影：菜单），中键真言術：盾（三系都能套），
    -- Shift+左 神圣放聖言術：寧、戒律放懺悟（取学会的那个，暗影不绑），Shift+右 驱散（驅淨術／暗影的驅淨疾病）
    PRIEST = {
        { mod = "",       button = 1, action = "target" },                   -- 左键 选中
        { mod = "",       button = 2, spell = 2061, specs = HEAL_SPECS_PRIEST, fallback = "togglemenu" }, -- 右键 快速治療
        { mod = "",       button = 3, spell = 17 },                          -- 中键 真言術：盾
        { mod = "shift-", button = 1, spell = 2050, alt = 47540, specs = HEAL_SPECS_PRIEST }, -- Shift+左 聖言術：寧／懺悟
        { mod = "shift-", button = 2, spell = 527, alt = 213634 },           -- Shift+右 驅淨術／驅淨疾病
        { mod = "ctrl-",  button = 1, action = "target" },
    },
    DEFAULT = {
        { mod = "",       button = 1, action = "target" },
        { mod = "",       button = 2, action = "togglemenu" },
        { mod = "ctrl-",  button = 1, action = "target" },
    },
}

-- 驱散区按技能分格：每格只显示这个技能能驱的类型，点这一格（任何键）就放这个技能。
-- 11-24 +9 复盘：原来左键固定自然化、右键灼焚之焰，流血显示出来却被左键放成自然化，驱不掉。
ns.DISPEL_TYPES = {
    [360823] = { "Magic", "Poison" },                       -- 自然化（護存）
    [365585] = { "Poison" },                                -- 驅毒（破滅/增輝；11-24 游戏内核实名字与说明）
    [374251] = { "Bleed", "Curse", "Disease", "Poison" },   -- 灼焚之焰
    [88423]  = { "Magic", "Curse", "Poison" },              -- 自然之癒（恢復）
    [2782]   = { "Curse", "Poison" },                       -- 解除腐化
    [527]    = { "Magic", "Disease" },                      -- 驅淨術（戒律/神圣）：疾病要点強化驅淨術，见 DISPEL_TALENTS
    [213634] = { "Disease" },                               -- 驅淨疾病（暗影）
}
-- 某些类型要学会天赋才驱得掉：{ [技能] = { [类型] = 天赋编号 } }；没学会就不显示这种减益，免得点了驱不掉
ns.DISPEL_TALENTS = {
    [527] = { Disease = 390632 },                           -- 強化驅淨術
}
-- 排在前面的技能先占类型（毒几个都能驱，归冷却短的自然化／驅毒）
ns.DISPELS = {
    EVOKER = { 360823, 365585, 374251 },
    DRUID  = { 88423, 2782 },
    PRIEST = { 527, 213634 },
}
ns.DISPEL_CELLS = 2
-- 驱散格右边再加一列「治疗格」：每个队友一格，常驻显示技能图标，点一下就对这个队友施放。
-- 11-25 用户（野性德鲁伊）：癒合要能看见、跟解除腐化并列，而不只是藏在右键里。
-- 11-25 用户（恢復）：癒合已经绑了快捷键，治疗格改放不常用但要快的鐵樹皮術；
-- 队友死了同一格放復生（宏条件 [dead] 在点击时判断，战斗中也有效）。
-- 按顺序取第一个符合当前专精的；specs：只在这些专精显示。
-- dead：目标死了改放这个技能；cooldown：列头显示冷却倒数。
ns.HEAL_CELLS = {
    DRUID = {
        { id = 8936, specs = { [103] = true } },                                   -- 野性：癒合（掠食者之速瞬发）
        { id = 102342, specs = { [105] = true }, dead = 20484, cooldown = true },  -- 恢復：鐵樹皮術／復生
    },
    -- 牧师：戒律痛苦鎮壓、神圣守護聖靈、暗影注入能量（给队友开爆发）；队友死了放復活術（脱战才放得出来）
    PRIEST = {
        { id = 33206, specs = { [256] = true }, dead = 2006, cooldown = true },    -- 戒律：痛苦鎮壓
        { id = 47788, specs = { [257] = true }, dead = 2006, cooldown = true },    -- 神圣：守護聖靈
        { id = 10060, specs = { [258] = true }, dead = 2006, cooldown = true },    -- 暗影：注入能量
    },
}
-- 条内持续治疗图标：用途是提示「自己能放的还缺哪个」，所以只列自己主动施放的（按法术编号白名单）。
-- 11-28 用户：回春術（萌芽生長）是被动挂上的，左右不了，不用显示。战斗日志 14:55:30 一次回春術施放
-- 同时给三名队友挂上萌芽生長（155777），证实不是逐个手动施放；生命綻放、奧紋洞察等被动/触发增益也不列。
-- 下列编号取自 11-26～11-28 恢復专精战斗日志里自己对队友施放并挂上的增益。
-- 暴雪 AuraContainerUtil：对自己和队友的增益按编号筛选总是允许。没有白名单的职业沿用旧条件。
ns.HOT_SPELLS = {
    DRUID = {
        [774]    = true,   -- 回春術
        [8936]   = true,   -- 癒合
        [33763]  = true,   -- 生命之花
        [48438]  = true,   -- 野性痊癒
        [102342] = true,   -- 鐵樹皮術
    },
    -- 牧师：自己主动给队友套的；戒律最要紧的是看谁身上缺贖罪（194384）
    PRIEST = {
        [17]     = true,   -- 真言術：盾
        [139]    = true,   -- 恢復
        [41635]  = true,   -- 癒合禱言（队友身上的增益编号）
        [194384] = true,   -- 贖罪
        [33206]  = true,   -- 痛苦鎮壓
        [47788]  = true,   -- 守護聖靈
        [10060]  = true,   -- 注入能量
    },
}
ns.MAX_COLUMNS = 2   -- 速记框贴靠时只给队伍框右侧留了两格的位置
ns.DISPEL_TYPE_NAMES = { Magic = "魔法", Poison = "毒", Bleed = "流血", Curse = "诅咒", Disease = "疾病" }

local function isSecret(v)
    return issecretvalue and issecretvalue(v) or false
end
ns.isSecret = isSecret

function ns:Known(id)
    if not id then return false end
    if IsPlayerSpell then
        local ok, v = pcall(IsPlayerSpell, id)
        if ok and v and not isSecret(v) then return true end
    end
    return false
end

function ns:SpellName(id)
    if not (id and C_Spell and C_Spell.GetSpellName) then return nil end
    local ok, name = pcall(C_Spell.GetSpellName, id)
    if ok and type(name) == "string" and not isSecret(name) and name ~= "" then return name end
    return nil
end

function ns:PlayerClass()
    local _, class = UnitClass("player")
    if isSecret(class) then return "DEFAULT" end
    return class or "DEFAULT"
end

-- specs 为空＝所有专精；专精读不到时按不符合处理
function ns:SpecAllowed(specs)
    if not specs then return true end
    local spec = self:PlayerSpecID()
    return (spec and specs[spec]) and true or false
end

-- 这条点击实际要放的技能 ID；没学会、专精不符合就 nil
function ns:BindingSpell(b)
    if not b.spell or not self:SpecAllowed(b.specs) then return nil end
    local id = b.spell
    if not self:Known(id) and b.alt and self:Known(b.alt) then id = b.alt end
    return self:Known(id) and id or nil
end

-- 返回 { [属性名] = 值 }，只在脱战时套用到安全按钮上
function ns:BindingAttributes(class)
    local list = self.BINDINGS[class] or self.BINDINGS.DEFAULT
    local attrs = {}
    for _, b in ipairs(list) do
        local suffix = b.mod .. "%s" .. b.button
        local id = self:BindingSpell(b)
        local name = id and self:SpellName(id)
        if name then
            attrs[suffix:format("type")] = "spell"
            attrs[suffix:format("spell")] = name
        else
            local action = b.action or b.fallback
            if action then attrs[suffix:format("type")] = action end
        end
    end
    return attrs
end

-- 最多两格：{ id, name, types = { Magic = true }, list = { "Magic", ... } }；
-- 前一格已经占了的类型，后一格不再重复
function ns:DispelCells(class)
    local cells, covered = {}, {}
    for _, id in ipairs(self.DISPELS[class] or {}) do
        if #cells >= self.DISPEL_CELLS then break end
        local name = self:Known(id) and self:SpellName(id)
        if name then
            local types, list = {}, {}
            local need = self.DISPEL_TALENTS[id]
            for _, t in ipairs(self.DISPEL_TYPES[id] or {}) do
                if need and need[t] and not self:Known(need[t]) then
                    -- 没学会这项天赋：这种类型不归这一格
                elseif not covered[t] then
                    covered[t] = true
                    types[t] = true
                    list[#list + 1] = t
                end
            end
            if #list > 0 then cells[#cells + 1] = { id = id, name = name, types = types, list = list } end
        end
    end
    return cells
end

-- 当前专精 ID（102 平衡、103 野性、104 守護、105 恢復…）；读不到就 nil
function ns:PlayerSpecID()
    if not (GetSpecialization and GetSpecializationInfo) then return nil end
    local ok, index = pcall(GetSpecialization)
    if not ok or isSecret(index) or not index then return nil end
    local ok2, id = pcall(GetSpecializationInfo, index)
    if ok2 and not isSecret(id) and id then return id end
    return nil
end

local function spellTexture(id)
    if not (C_Spell and C_Spell.GetSpellTexture) then return nil end
    local ok, t = pcall(C_Spell.GetSpellTexture, id)
    if ok and not isSecret(t) then return t end
    return nil
end

-- 治疗格：{ id, name, tex, cooldown, deadName, deadTex }；
-- 没学会、职业没有或当前专精不该显示就返回 nil（专精读不到也先不显示）
function ns:HealCell(class)
    local list = self.HEAL_CELLS[class or self:PlayerClass()]
    if not list then return nil end
    for _, entry in ipairs(list) do
        if self:SpecAllowed(entry.specs) then
            local name = self:Known(entry.id) and self:SpellName(entry.id)
            if not name then return nil end
            local cell = { id = entry.id, name = name, tex = spellTexture(entry.id), cooldown = entry.cooldown }
            local deadName = entry.dead and self:Known(entry.dead) and self:SpellName(entry.dead)
            if deadName then cell.deadName, cell.deadTex = deadName, spellTexture(entry.dead) end
            return cell
        end
    end
    return nil
end

-- 带「死了改放」的治疗格用宏：点下去时由游戏判断目标死活
function ns:HealMacro(cell, unit)
    if not (cell and cell.deadName and unit) then return nil end
    return ("/cast [@%s,dead] %s; [@%s] %s"):format(unit, cell.deadName, unit, cell.name)
end

-- ------------------------------------------------------------
-- 友方玩家血条：只在地下城、团本、地下堡里显示
-- 11-25 用户：主城野外满屏别人的血条没用，副本里才需要看队友的。
-- 游戏没有「只在副本显示」的选项，这里按进出副本切换 nameplateShowFriendlyPlayers；
-- 副本里的友方玩家基本就是队友。战斗中不改，脱战再补。
-- ------------------------------------------------------------
ns.PLATE_CVAR = "nameplateShowFriendlyPlayers"
ns.PLATE_INSTANCES = { party = true, raid = true, scenario = true }   -- 地下城、团本、地下堡/事件

local function getPlateCVar()
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    if not get then return nil end
    local ok, v = pcall(get, ns.PLATE_CVAR)
    if ok and not isSecret(v) then return v end
    return nil
end

local function setPlateCVar(v)
    local set = (C_CVar and C_CVar.SetCVar) or SetCVar
    if not set then return false end
    local ok = pcall(set, ns.PLATE_CVAR, v)
    return ok
end

-- true＝该显示，false＝该关，nil＝读不到
function ns:FriendlyPlatesWanted()
    if not IsInInstance then return nil end
    local ok, inInstance, kind = pcall(IsInInstance)
    if not ok or isSecret(inInstance) or isSecret(kind) then return nil end
    return (inInstance and self.PLATE_INSTANCES[kind]) and true or false
end

function ns:ApplyFriendlyPlates()
    local db = self.db
    if not (db and db.friendlyPlates) then return false end
    if InCombatLockdown() then self.pendingPlates = true; return false end
    self.pendingPlates = false
    local want = self:FriendlyPlatesWanted()
    if want == nil then return false end
    local cur = getPlateCVar()
    if db.friendlyPlatesOrig == nil and cur ~= nil then db.friendlyPlatesOrig = cur end   -- 关掉功能时还原
    local v = want and "1" or "0"
    if cur ~= v then setPlateCVar(v) end
    self.platesWanted = want
    return true
end

-- 设置面板／命令：打开就立刻按当前位置套用；关掉就还原成接管前的设置
function ns:SetFriendlyPlates(on)
    if InCombatLockdown() then return false end
    local db = self.db
    db.friendlyPlates = on and true or false
    if on then
        self:ApplyFriendlyPlates()
    else
        self.pendingPlates = false
        if db.friendlyPlatesOrig ~= nil then setPlateCVar(db.friendlyPlatesOrig) end
        db.friendlyPlatesOrig = nil
    end
    return true
end

function ns:FriendlyPlatesHint()
    if not (self.db and self.db.friendlyPlates) then return "友方血条：不自动切换（按游戏设置）" end
    local cur = getPlateCVar()
    return ("友方血条：只在地下城、团本、地下堡显示（现在%s）"):format(cur == "1" and "显示" or "隐藏")
end

-- 设置面板用：当前职业实际生效的点击（没学会的技能不列）
local BUTTON_NAMES = { [1] = "左键", [2] = "右键", [3] = "中键", [4] = "侧键4", [5] = "侧键5" }
local MOD_NAMES = { [""] = "", ["shift-"] = "Shift+", ["ctrl-"] = "Ctrl+", ["alt-"] = "Alt+" }
function ns:BindingHint(class)
    class = class or self:PlayerClass()
    local parts = {}
    for _, b in ipairs(self.BINDINGS[class] or self.BINDINGS.DEFAULT) do
        local what
        local id = self:BindingSpell(b)
        local action = b.action or (not id and b.fallback) or nil
        if id then
            what = self:SpellName(id)
        elseif action == "target" and b.mod == "" then
            what = "选中"
        elseif action == "togglemenu" then
            what = "菜单"
        end
        if what then parts[#parts + 1] = (MOD_NAMES[b.mod] or b.mod) .. (BUTTON_NAMES[b.button] or "") .. what end
    end
    local heal = self:HealCell(class)
    if heal then
        parts[#parts + 1] = ("右侧「%s」格点一下放%s"):format(heal.name, heal.name)
            .. (heal.deadName and ("（队友死了放%s）"):format(heal.deadName) or "")
    end
    return "点击：" .. table.concat(parts, "，") .. "。"
end

-- 设置面板用的一句话说明
function ns:DispelHint()
    local cells = self.dispelCells or {}
    if #cells == 0 then return "没有学会驱散技能，右侧不显示减益。" end
    local parts = {}
    for i, c in ipairs(cells) do
        local names = {}
        for _, t in ipairs(c.list) do names[#names + 1] = self.DISPEL_TYPE_NAMES[t] or t end
        local where = #cells > 1 and (i == 1 and "第一格" or "第二格") or "点图标"
        parts[#parts + 1] = ("%s放%s（%s）"):format(where, c.name, table.concat(names, "、"))
    end
    return "右侧减益：" .. table.concat(parts, "，") .. "；两列顶上的小图标变暗带数字＝还在冷却。"
end

-- 职责排序：坦克、治疗、输出；读不到（保密）就按原顺序
local ROLE_ORDER = { TANK = 1, HEALER = 2, DAMAGER = 3 }
function ns:SortedUnits()
    local list = {}
    for i, unit in ipairs(self.UNITS) do
        local exists = UnitExists(unit)
        local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
        if isSecret(exists) then exists = true end
        if isSecret(role) then role = nil end
        list[#list + 1] = { unit = unit, index = i, exists = exists and true or false,
                            order = ROLE_ORDER[role] or 4 }
    end
    table.sort(list, function(a, b)
        if a.exists ~= b.exists then return a.exists end
        if a.order ~= b.order then return a.order < b.order end
        return a.index < b.index
    end)
    local out = {}
    for i, e in ipairs(list) do out[i] = e.unit end
    return out
end

-- 隐藏游戏自带的队伍框：脱战时把它们挂到一个隐藏框下（不删、不改设置）
local hiddenParent = CreateFrame("Frame")
hiddenParent:Hide()
ns.hiddenParent = hiddenParent
function ns:HideBlizzardParty()
    if InCombatLockdown() then
        self.pendingHide = true
        return false
    end
    self.pendingHide = false
    for _, f in ipairs({ PartyFrame, CompactPartyFrame }) do
        if f and f.SetParent and f:GetParent() ~= hiddenParent then
            f:SetParent(hiddenParent)
        end
    end
    return true
end

-- 游戏自带的插件耗时统计（11.0.7 起，常开，毫秒；重载后从零算）
function ns:PerfHint()
    local P = C_AddOnProfiler
    local M = Enum and Enum.AddOnProfilerMetric
    if not (P and P.GetAddOnMetric and M) then return "耗时：这个客户端读不到插件耗时统计" end
    local function get(fn, ...)
        if not fn then return nil end
        local ok, v = pcall(fn, ...)
        if ok and type(v) == "number" and not isSecret(v) then return v end
        return nil
    end
    local recent = get(P.GetAddOnMetric, "WPSParty", M.RecentAverageTime)
    local session = get(P.GetAddOnMetric, "WPSParty", M.SessionAverageTime)
    local peak = get(P.GetAddOnMetric, "WPSParty", M.PeakTime)
    local all = get(P.GetOverallMetric, M.SessionAverageTime)
    if not (recent or session) then return "耗时：读不到" end
    local share = (all and all > 0 and session) and ("，占全部插件 %.0f%%"):format(session / all * 100) or ""
    return ("耗时：每帧平均 %.4f 毫秒（最近 60 帧）／%.4f 毫秒（本次重载后）%s；最慢一帧 %.2f 毫秒"):format(
        recent or 0, session or 0, share, peak or 0)
end

function ns.say(msg)
    print("|cff66ccff[WPS 队伍框]|r " .. msg)
end
