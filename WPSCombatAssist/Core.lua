-- WPS Combat Assist（WPS 战斗助手）：全职业版，各职业各专精的技能编号见 Data.lua
-- 1) 大招 / 保命 时机提示：每个专精自己的爆发技能和保命技能，按钮可点可绑键（平衡德：化身 / 月蝕）。
-- 2) 专注目标助手（治疗专精；德鲁伊全专精）：可驱散减益大图标、低血量警示、点击/按键对专注目标加血、驱散。
-- 3) 缺持续伤害：每只怪姓名板右边一排，缺哪个亮红框。
-- 4) 驱散敌人增益：动作条上方一排小格，狂暴／有可驱魔法增益的怪各亮一格（带层数），点一下对那只放驱散，不用先选中。
--
-- 12.x 的 Secret Values 规则：战斗中血量、光环对插件是保密值，不能拿来做 if 判断。
-- 这里只走客户端允许的路线：
--   * 冷却：C_Spell.GetSpellCooldown().isActive / isOnGCD 标注为 NeverSecret，可直接判断。
--   * 血量：UnitHealthPercent(unit, false, curve) 把保密百分比交给曲线，结果只喂给 SetAlpha。
--   * 可驱散减益：交给暴雪的 CustomAuraContainerTemplate，由客户端自己判断并画图标。
-- 所以「血量低」「有可驱散减益」只决定图标亮不亮，插件代码本身读不到这两个事实。

local ADDON_NAME, ns = ...
local WDA = {}
_G.WPSCombatAssist = WDA
local DATA = (ns and ns.DATA) or {}
WDA.DATA = DATA
local playerClass = "DEFAULT"   -- PLAYER_LOGIN 时读

local function ClassData() return DATA[playerClass] or {} end
WDA.ClassData = ClassData

-- 本职业各专精编号，从小到大（读不到专精时按这个顺序找学会的技能）
local function SortedSpecIDs()
    local ids = {}
    for specID in pairs(ClassData().specs or {}) do ids[#ids + 1] = specID end
    table.sort(ids)
    return ids
end
local SURVIVAL_BUFF_SECONDS = 6
local TICK = 0.1

local DEFAULTS = {
    siThreshold = 0.5,     -- 自身血量低于此比例时提示保命技能
    focusLow = 0.5,        -- 专注目标血量低于此比例时亮红框
    cdMode = "elite",      -- boss / elite / always
    sound = true,          -- 化身提示出现时响一声
    cueDim = 0.3,          -- 两个技能按钮平时的亮度（0–1）
    cuePoint = { "BOTTOM", "BOTTOM", 0, 360 }, -- 找不到形态栏时的位置；拖动过则存拖到的位置
    cueAnchor = "auto",    -- auto = 贴在驱散一排（形态栏右边或动作条上方）的正上方；custom = 用 cuePoint
    focusAnchor = "auto",  -- auto = 专注目标名字正上方；custom = 用 focusPoint
    focusBuffs = false,    -- 原生专注框体是否显示增益（默认只看减益）
    focusPoint = { "CENTER", "CENTER", 260, -60 },
    bleeds = true,         -- 每只怪姓名板上缺持续伤害提示
    purge = true,          -- 驱散敌人增益一排（安撫、寧神射擊、淨魔術……）
    plateStats = {},       -- 副本里见过的敌方姓名板编号（用来定格数）
}

-- 要维持的持续伤害：把本职业各专精的 dots 摊平成一张表（每项带 spec），姓名板上每格一个。
-- hasCooldown：有冷却的（野性狂上加狂），冷却中缺它不算「缺」。
-- requires／unless：学会／没学会某个天赋时才要维持（如术士点了枯萎就不用腐蝕術）。
local BLEEDS = {}
local stripGen = 0        -- 每新建一排姓名板格子就加一（UpdateBleedCooldowns 据此判断要不要再走一遍）
local bleedCooling = {}   -- 第 i 个持续伤害：true 冷却中 / false 好了 / nil 没有冷却（只建一次，反复用）
local function BuildClassDots()
    for i = #BLEEDS, 1, -1 do BLEEDS[i] = nil end
    for k in pairs(bleedCooling) do bleedCooling[k] = nil end
    stripGen = stripGen + 1
    local specs = ClassData().specs or {}
    for _, specID in ipairs(SortedSpecIDs()) do
        for _, d in ipairs(specs[specID].dots or {}) do
            BLEEDS[#BLEEDS + 1] = { cast = d.cast, aura = d.aura, spec = specID, hasCooldown = d.hasCooldown,
                requires = d.requires, unless = d.unless }
        end
    end
end
WDA.BLEEDS = BLEEDS

local db
local state = {
    test = false,
    moving = false,
    lastSurvival = -100,
    burstID = nil,
    pendingSecure = false,
    dispelFilter = nil,
    dispelError = nil,
    healthCurveOK = nil,
}

------------------------------------------------------------------------
-- 小工具
------------------------------------------------------------------------
local function Say(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff战斗助手|r " .. msg)
end

local function IsSecret(v)
    return v ~= nil and issecretvalue ~= nil and issecretvalue(v) == true
end

local function Plain(v)
    if IsSecret(v) then return nil end
    return v
end

local function SafeCall(fn, ...)
    if not fn then return nil end
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    return nil
end

-- 1.0.2 省资源：每 0.1 秒刷新一次时，大多数透明度／文字／颜色和上次一样，重设是白做。
-- 记住上次设的值（存在框体的 wda* 字段上），没变就不调用。所有对这些框体的设置都走这里，记录才不会过时。
-- 只给普通数字用（db 里的亮度、0/1）；可能是保密值的透明度走 SetHealthAlpha。
local function SetAlphaCached(f, a)
    if f.wdaAlpha ~= a then
        f:SetAlpha(a)
        f.wdaAlpha = a
    end
end

-- 血量曲线给的透明度战斗中是保密值：不能比较，照设，并清掉记录（下次普通值也一定会重设）
local function SetHealthAlpha(f, a)
    if IsSecret(a) then
        f.wdaAlpha = nil
        pcall(f.SetAlpha, f, a)
    elseif f.wdaAlpha ~= a then
        if pcall(f.SetAlpha, f, a) then f.wdaAlpha = a else f.wdaAlpha = nil end
    end
end

-- 文字同理；保密值不能比较，照设（做法同 WPSParty 的名字）
local function SetTextCached(fs, text)
    if IsSecret(text) then
        fs.wdaText = nil
        fs:SetText(text)
    elseif fs.wdaText ~= text then
        fs:SetText(text)
        fs.wdaText = text
    end
end

local function SetShownCached(f, shown)
    if f.wdaShown ~= shown then
        if shown then f:Show() else f:Hide() end
        f.wdaShown = shown
    end
end

local function CopyDefaults(src, dst)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            CopyDefaults(v, dst[k])
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

local function Known(spellID)
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local r = SafeCall(C_SpellBook.IsSpellKnown, spellID)
        if Plain(r) == true then return true end
    end
    if IsPlayerSpell then
        local r = SafeCall(IsPlayerSpell, spellID)
        if Plain(r) == true then return true end
    end
    return false
end

-- true = 可用（含只在公共冷却中），false = 冷却中，nil = 读不到
local function IsReady(spellID)
    if not (C_Spell and C_Spell.GetSpellCooldown) then return nil end
    local cd = SafeCall(C_Spell.GetSpellCooldown, spellID)
    if type(cd) ~= "table" then return nil end
    local active, onGCD = Plain(cd.isActive), Plain(cd.isOnGCD)
    if active == nil then return nil end
    return (active == false) or (onGCD == true)
end
WDA.IsReady = IsReady

local function SpellIcon(spellID)
    if C_Spell and C_Spell.GetSpellTexture then
        local tex = SafeCall(C_Spell.GetSpellTexture, spellID)
        if tex then return tex end
    end
    return 134400
end

local function InCombat()
    return InCombatLockdown() or Plain(UnitAffectingCombat("player")) == true
end

-- 目标是不是首领：首领战里（有首领框）、首领怪、骷髅级、世界首领
local function TargetIsBoss()
    if Plain(UnitExists("boss1")) then return true end
    if Plain(SafeCall(UnitIsBossMob, "target")) == true then return true end
    if Plain(SafeCall(UnitLevel, "target")) == -1 then return true end
    return Plain(SafeCall(UnitClassification, "target")) == "worldboss"
end

-- 目标是否值得开化身：首领战、首领怪、精英/稀有（按 cdMode）
local function TargetWorthy()
    if not Plain(UnitExists("target")) then return false end
    if Plain(UnitIsDeadOrGhost("target")) then return false end
    if not Plain(UnitCanAttack("player", "target")) then return false end
    local mode = db.cdMode
    if mode == "always" then return true end
    if TargetIsBoss() then return true end
    if mode ~= "elite" then return false end
    local class = Plain(SafeCall(UnitClassification, "target"))
    if class == "elite" or class == "rareelite" or class == "rare" then
        return true
    end
    -- 钓起爆炸性特哈比魚召出的擲彈手大師柏蒂，沿用精英爆发时机。
    local guid = Plain(SafeCall(UnitGUID, "target"))
    return type(guid) == "string" and guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-270222%-") ~= nil
end
WDA.TargetWorthy = TargetWorthy

------------------------------------------------------------------------
-- 保密血量 → 透明度
------------------------------------------------------------------------
local curves = {}
-- 1.0.2：每次刷新都要拿曲线，以前每次都 string.format 拼一个键。按阈值数字直接记一份，
-- 第一次仍按三位小数的键找（同一个键还是同一条曲线），以后不再拼字符串。
local curveByValue = {}
local function HealthCurve(threshold)
    local c = curveByValue[threshold]
    if c ~= nil then return c or nil end
    local key = string.format("%.3f", threshold)
    c = curves[key]
    if c == nil then
        if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and Enum and Enum.LuaCurveType and CreateColor) then
            c = false
        else
            c = C_CurveUtil.CreateColorCurve() or false
            if c then
                c:SetType(Enum.LuaCurveType.Step)
                -- 横轴是 0–1 的血量比例；低于阈值透明度 1，阈值以上透明度 0
                c:AddPoint(0, CreateColor(1, 1, 1, 1))
                c:AddPoint(threshold, CreateColor(1, 1, 1, 0))
            end
        end
        curves[key] = c
    end
    if threshold == threshold then curveByValue[threshold] = c end   -- NaN 不能当键
    return c or nil
end

-- 取颜色的 a 用固定函数（以前每次新建一个闭包交给 pcall）
local function ColorAlpha(color) return color.a end

-- 保密血量 → 透明度（可能是保密值，只能交给 SetAlpha）。读不到返回 false。
local function HealthAlpha(unit, threshold)
    local curve = HealthCurve(threshold)
    if not curve or not UnitHealthPercent then
        state.healthCurveOK = false
        return false
    end
    local ok, color = pcall(UnitHealthPercent, unit, false, curve)
    if not ok or color == nil then
        state.healthCurveOK = false
        return false
    end
    local okA, alpha = pcall(ColorAlpha, color)
    if not okA or alpha == nil then
        state.healthCurveOK = false
        return false
    end
    state.healthCurveOK = true
    return true, alpha
end

local function ApplyHealthAlpha(frame, unit, threshold)
    local ok, alpha = HealthAlpha(unit, threshold)
    if not ok then return false end
    SetHealthAlpha(frame, alpha)
    return true
end
WDA.ApplyHealthAlpha = ApplyHealthAlpha

------------------------------------------------------------------------
-- 外观小部件
------------------------------------------------------------------------
local function AddPulse(texture, low, period)
    local ag = texture:CreateAnimationGroup()
    ag:SetLooping("BOUNCE")
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(1)
    a:SetToAlpha(low or 0.25)
    a:SetDuration(period or 0.45)
    return ag
end

local function SavePoint(frame, key)
    local point, _, relPoint, x, y = frame:GetPoint(1)
    if point then db[key] = { point, relPoint, x, y } end
end

local function ApplyPoint(frame, p)
    frame:ClearAllPoints()
    frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

-- 移动模式用的独立拖动把手：放在最上层，不会被按钮或图标盖住。
-- 右端有「完成」按钮：拖好点一下就锁定（11-28：设置面板解锁时面板会让开，不用再回去找锁定）
local function MakeDragHandle(target, label, onStop)
    local h = CreateFrame("Frame", nil, target)
    h:SetSize(200, 22)
    h:SetPoint("BOTTOMLEFT", target, "TOPLEFT", 0, 6)
    h:SetFrameStrata("DIALOG")
    h:EnableMouse(true)
    h:RegisterForDrag("LeftButton")
    local bg = h:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0.45, 0.9, 0.9)
    local text = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", 6, 0)
    text:SetText(label)
    local done = CreateFrame("Button", nil, h)
    done:SetSize(44, 18)
    done:SetPoint("RIGHT", -2, 0)
    local dbg = done:CreateTexture(nil, "BACKGROUND")
    dbg:SetAllPoints()
    dbg:SetColorTexture(0, 0, 0, 0.55)
    local dtext = done:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    dtext:SetPoint("CENTER")
    dtext:SetText("完成")
    done:SetScript("OnClick", function() WDA:SetMoving(false) end)
    h.done = done
    -- 标题条按文字加宽，「完成」不压字（11-28 实机：「拖动这里：专注目标助手」最后一个字被盖住）
    local w = text:GetStringWidth()
    if type(w) == "number" and w > 0 then h:SetWidth(math.max(200, math.ceil(w) + 6 + 8 + 44 + 2)) end
    h:SetScript("OnDragStart", function()
        if not InCombatLockdown() then target:StartMoving() end
    end)
    h:SetScript("OnDragStop", function()
        target:StopMovingOrSizing()
        onStop(target)
    end)
    h:Hide()
    return h
end

------------------------------------------------------------------------
-- 技能提示按钮
-- 能施法的安全按钮在战斗中不能由插件显示/隐藏，所以：进战斗就常驻（状态驱动），
-- 插件只改两层的透明度——底层常亮 db.cueDim（可以点、看得见，不会误点到看不见的按钮），
-- 提示层（亮图标 + 闪光 + 文字）在时机合适时才显示。
------------------------------------------------------------------------
local hotkeyButtons = {}

-- 1.0.2：技能名一局里不会变（平衡德每次刷新都要读日蝕／月蝕的名字），读到过就记住；读不到的下次照读
local spellNames = {}
local spellNameMisses = 0   -- 读不到名字的次数（SpellSetChanged 用：读不到过就照旧整套重排）
local function SpellName(spellID)
    local cached = spellID ~= nil and spellNames[spellID]
    if cached then return cached end
    if C_Spell and C_Spell.GetSpellName then
        local n = SafeCall(C_Spell.GetSpellName, spellID)
        if type(n) == "string" and n ~= "" then
            if not IsSecret(n) then spellNames[spellID] = n end
            return n
        end
    end
    if spellID ~= nil then spellNameMisses = spellNameMisses + 1 end
    return nil
end

-- 已经清空的冷却转圈不用再清（每次冷却事件都会把没在冷却的按钮清一遍）；设过时长后记录作废
local function ClearCooldown(cd)
    if not cd.wdaClear then
        cd:Clear()
        cd.wdaClear = true
    end
end

local function SetCooldownFor(cd, spellID)
    if not (cd and spellID and C_Spell and C_Spell.GetSpellCooldownDuration and cd.SetCooldownFromDurationObject) then
        return
    end
    local dur = SafeCall(C_Spell.GetSpellCooldownDuration, spellID)
    if not dur then
        ClearCooldown(cd)
        return
    end
    if Plain(SafeCall(dur.IsZero, dur)) == true then
        ClearCooldown(cd)
    else
        cd.wdaClear = nil
        pcall(cd.SetCooldownFromDurationObject, cd, dur)
    end
end

local function CreateCue(parent, name, spellID, r, g, b)
    local btn = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
    btn:SetSize(56, 56)
    btn:RegisterForClicks("AnyUp", "AnyDown")
    btn.spellID = spellID

    -- 底层：常驻、半透明
    local base = CreateFrame("Frame", nil, btn)
    base:SetAllPoints()
    local baseIcon = base:CreateTexture(nil, "ARTWORK")
    baseIcon:SetAllPoints()
    baseIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    baseIcon:SetTexture(SpellIcon(spellID))
    local baseBorder = base:CreateTexture(nil, "BACKGROUND")
    baseBorder:SetPoint("TOPLEFT", -2, 2)
    baseBorder:SetPoint("BOTTOMRIGHT", 2, -2)
    baseBorder:SetColorTexture(0, 0, 0, 0.8)

    -- 提示层：时机合适才亮。外面再包一层 hold：平衡德目标快死了（单只、非首领、血量 <30%）时压暗，
    -- 血量保密时这层的透明度由客户端按血量曲线给（和里面星能门槛的透明度相乘）
    local hold = CreateFrame("Frame", nil, btn)
    hold:SetAllPoints()
    local hl = CreateFrame("Frame", nil, hold)
    hl:SetAllPoints()
    local glow = hl:CreateTexture(nil, "BACKGROUND")
    glow:SetPoint("TOPLEFT", -7, 7)
    glow:SetPoint("BOTTOMRIGHT", 7, -7)
    glow:SetColorTexture(r, g, b, 0.95)
    AddPulse(glow):Play()
    local icon = hl:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:SetTexture(SpellIcon(spellID))
    local text = hl:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    text:SetPoint("TOP", btn, "BOTTOM", 0, -9)
    text:SetTextColor(r, g, b)
    hl:SetAlpha(0)

    local cd = CreateFrame("Cooldown", nil, btn, "CooldownFrameTemplate")
    cd:SetAllPoints()
    cd:SetFrameLevel(hl:GetFrameLevel() + 2)

    local hotkey = cd:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmallGray")
    hotkey:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -3, -3)
    btn.hotkey = hotkey

    btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetSpellByID(self.spellID)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", GameTooltip_Hide)
    hotkeyButtons[#hotkeyButtons + 1] = btn

    return { button = btn, base = base, baseIcon = baseIcon, hold = hold, hl = hl, icon = icon, text = text, cooldown = cd }
end

local function ApplyCueVisibility()
    if not WDA.burstCue then return end
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    for _, cue in ipairs({ WDA.burstCue, WDA.siCue }) do
        if state.test or state.moving then
            UnregisterStateDriver(cue.button, "visibility")
            cue.button:Show()
        else
            RegisterStateDriver(cue.button, "visibility", "[combat] show; hide")
        end
    end
end

local function BuildCues()
    local anchor = CreateFrame("Frame", "WPSCombatAssistCues", UIParent)
    anchor:SetSize(230, 60) -- 两个提示的文字各自居中，间距要够「猛虎之怒 → 化身」这么长
    anchor:SetFrameStrata("HIGH")
    ApplyPoint(anchor, db.cuePoint)   -- 先放着，ApplyCuePosition 会按 cueAnchor 重新定位
    anchor:SetMovable(true)
    anchor:SetClampedToScreen(true)
    anchor.handle = MakeDragHandle(anchor, "拖动这里：大招按钮", function(self)
        SavePoint(self, "cuePoint")
        db.cueAnchor = "custom"
    end)
    local bg = anchor:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0.6, 1, 0.25)
    bg:Hide()
    anchor.moveBG = bg

    WDA.cueAnchor = anchor
    WDA.burstCue = CreateCue(anchor, "WPSCombatAssistBurst", nil, 1.0, 0.55, 0.1)
    WDA.burstCue.button:SetPoint("LEFT", anchor, "LEFT", 6, 0)
    WDA.siCue = CreateCue(anchor, "WPSCombatAssistSurvival", nil, 1.0, 0.15, 0.15)
    WDA.siCue.button:SetPoint("RIGHT", anchor, "RIGHT", -6, 0)
    -- 两个按钮放什么（各专精的大招、保命技能；平衡德右侧是蝕星蔽月）由 RefreshBurstSpell / RefreshSideSpell 按专精设定
    ApplyCueVisibility()
end

-- 当前专精的数据；专精读不到时返回 nil
local function SpecData(spec)
    local specs = ClassData().specs or {}
    return specs[spec or state.specID]
end
WDA.SpecData = SpecData

-- 专精读不到时：把各专精的同类列表按专精编号顺序接起来
local function SpecLists(field)
    local sd = SpecData(state.specID)
    if sd then return { sd[field] or {} } end
    local lists = {}
    for _, id in ipairs(SortedSpecIDs()) do lists[#lists + 1] = ClassData().specs[id][field] or {} end
    return lists
end

local function FirstKnownEntry(field)
    for _, list in ipairs(SpecLists(field)) do
        for _, e in ipairs(list) do
            if Known(e.id) then return e end
        end
    end
    return nil
end

-- 右侧按钮：平衡德放蝕星蔽月（安全属性写本体日蝕，游戏按当前模式放日蝕或月蝕），其余放本专精的保命技能
local function EclipseNow()
    local base = state.sideID
    if base and C_Spell and C_Spell.GetOverrideSpell then
        local o = Plain(SafeCall(C_Spell.GetOverrideSpell, base))
        if type(o) == "number" and o > 0 then return o end
    end
    return base
end

local function UpdateSideLook()
    local cue = WDA.siCue
    if not cue then return end
    local id, label = state.sideID, state.sideLabel or ""
    if state.sideKind == "eclipse" then
        id = EclipseNow()
        label = SpellName(id) or label
    end
    if cue.shownID ~= id then
        cue.shownID = id
        cue.icon:SetTexture(SpellIcon(id))
        cue.baseIcon:SetTexture(SpellIcon(id))
    end
    SetTextCached(cue.text, label)   -- 平衡德每次刷新都会走到这里
end

local function RefreshSideSpell()
    local sd = SpecData(state.specID)
    local side = sd and sd.side
    local eclipse
    if side and side.kind == "eclipse" then
        eclipse = (Known(side.base) and side.base) or (Known(side.alt) and side.alt) or nil
    end
    state.sideKind = eclipse and "eclipse" or "survival"
    if eclipse then
        state.sideID, state.sideLabel = eclipse, nil
    else
        local e = FirstKnownEntry("defensive")
        state.sideID = e and e.id or nil
        state.sideLabel = e and (e.label or SpellName(e.id)) or "保命"
    end
    local cue = WDA.siCue
    if not cue then return end
    cue.button.spellID = state.sideID
    UpdateSideLook()
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    if state.sideID then
        cue.button:SetAttribute("type", "spell")
        cue.button:SetAttribute("spell", state.sideID)
    else
        cue.button:SetAttribute("type", nil)
    end
end

-- 一键爆发宏：pre（如野性的猛虎之怒，不占公共冷却）在前，再放大招；pre 没好时清掉「尚未就绪」红字
local function BurstMacro(entry)
    local burst = entry and SpellName(entry.id)
    if not burst then return nil end
    local pre = entry.pre and Known(entry.pre) and SpellName(entry.pre)
    if pre then
        return "/cast " .. pre .. "\n/cast " .. burst .. "\n/run UIErrorsFrame:Clear()"
    end
    return "/cast " .. burst
end
WDA.BurstMacro = BurstMacro

local function CurrentSpecID()
    if not (GetSpecialization and GetSpecializationInfo) then return nil end
    local index = Plain(SafeCall(GetSpecialization))
    if not index then return nil end
    return Plain(SafeCall(GetSpecializationInfo, index))
end
WDA.CurrentSpecID = CurrentSpecID

local function BurstLabel(e)
    return e and (e.label or SpellName(e.id)) or "大招"
end

local function PickBurst()
    state.specID = CurrentSpecID()
    return FirstKnownEntry("burst")
end

-- 大招按钮的图标：图标没变就不重设（技能没变时变形触发的 SPELLS_CHANGED 也会走这里核对一次）
local function UpdateBurstIcon()
    local cue = WDA.burstCue
    if not cue then return end
    local tex = SpellIcon(state.burstID)
    if cue.iconTex ~= tex then
        cue.iconTex = tex
        cue.icon:SetTexture(tex)
        cue.baseIcon:SetTexture(tex)
    end
end

local RebuildCooldownWatch   -- 冷却事件过滤表，见「事件与刷新」

local function RefreshBurstSpell()
    state.burst = PickBurst()
    state.burstID = state.burst and state.burst.id or nil
    RefreshSideSpell()   -- 专精刚由 PickBurst 读出
    RebuildCooldownWatch()
    local cue = WDA.burstCue
    if not cue then return end
    local id = state.burstID
    UpdateBurstIcon()
    cue.button.spellID = id
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    local macro = state.burst and BurstMacro(state.burst)
    if macro then
        cue.button:SetAttribute("type", "macro")
        cue.button:SetAttribute("macrotext", macro)
    else
        cue.button:SetAttribute("type", nil)
    end
end

-- 1.0.3：当前专精的大招技能 ID（没学会是 nil）。钓鱼插件按大招键前用它看冷却，
-- 和 WDA.TargetWorthy 一起决定这场要不要开化身
function WDA.BurstSpellID() return state.burstID end

local function UpdateCueCooldowns()
    if not WDA.burstCue then return end
    SetCooldownFor(WDA.burstCue.cooldown, state.burstID)
    SetCooldownFor(WDA.siCue.cooldown, state.sideID)
end

-- combat：本次刷新开始时读一次的「是否战斗中」（1.0.2：大招、保命两处以前各读一次）；不给就现读
local burstWasLit = false
-- 「下一步」模块（Balance.lua 平衡德、Shadow.lua 暗牧）的方法：模块不在或没有这个方法时什么都不做。
-- 1.8.0：建框体、换专精、姓名板、换目标、刷新这些每个模块都要收到；其余的只交给当前专精对上的那个
local NEXT_MODS = { "balance", "shadow" }
local NEXT_ALL = { Setup = true, OnSpec = true, OnPlate = true, OnTarget = true, OnCombatEnd = true,
    Update = true, SetMoving = true, ResetPosition = true, StatusLines = true }
local function NextModule()
    for _, k in ipairs(NEXT_MODS) do
        local m = WDA[k]
        if m and m.Active and m:Active() then return m end
    end
    return nil
end
WDA.NextModule = NextModule
local function Bal(method, ...)
    if NEXT_ALL[method] then
        for _, k in ipairs(NEXT_MODS) do
            local m = WDA[k]
            if m and m[method] then m[method](m, ...) end
        end
        return nil
    end
    local m = NextModule()
    if m and m[method] then return m[method](m, ...) end
    return nil
end

local function UpdateBurstCue(combat)
    local cue = WDA.burstCue
    if not cue then return end
    if combat == nil then combat = InCombat() end
    SetAlphaCached(cue.base, state.burstID and db.cueDim or 0)
    local lit = false
    local id = state.burstID
    if id and combat and TargetWorthy() then
        lit = IsReady(id) ~= false
    end
    -- 1.1.0 平衡：化身还要星能 ≥85、不在月蝕里（星能保密时由平衡模块按曲线设透明度）
    local gate
    if lit and not state.test and not state.moving then gate = Bal("BurstGate") end
    if gate == false then lit, gate = false, nil end
    if state.test or state.moving then lit = true end
    if lit then
        local e = state.burst
        local name = BurstLabel(e)
        local pre = e and e.pre and Known(e.pre) and IsReady(e.pre) == true
        local preName = pre and (e.preLabel or SpellName(e.pre) or "") or false
        -- 提示字只在技能名或「先开哪个」变了时才重新拼（以前每次刷新都拼一遍再 SetText）
        if cue.textName ~= name or cue.textPre ~= preName then
            cue.textName, cue.textPre = name, preName
            cue.textStr = preName and (preName .. " → " .. name) or ("开" .. name)
        end
        SetTextCached(cue.text, cue.textStr)
    end
    if gate then
        Bal("SetGateAlpha", cue.hl, gate)
        -- 星能读得到且没到门槛：先不算亮（到了再响）；读不到时照旧按「技能好了」响
        if Bal("GateOpen", gate) == false then lit = false end
    else
        SetAlphaCached(cue.hl, lit and 1 or 0)
    end
    -- 平衡：目标快死了压暗（血量保密时按曲线）；其它专精这层一直是 1
    if not (lit and not state.test and not state.moving and Bal("SetHoldAlpha", cue.hold)) then
        SetAlphaCached(cue.hold, 1)
    end
    if lit and not burstWasLit and db.sound and not state.test and not state.moving then
        PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master")
    end
    burstWasLit = lit
end

local function UpdateSurvivalCue(combat)
    local cue = WDA.siCue
    if not cue then return end
    if combat == nil then combat = InCombat() end
    if state.sideKind == "eclipse" then
        -- 平衡：蝕星蔽月好了才可能亮（不看目标级别）；图标和字跟着日蝕／月蝕变。
        -- 1.1.0：还要「两层快满」或「不在月蝕、化身里且星能 ≥85（有免费觸及寰宇时 ≥72）」，门槛由平衡模块给
        UpdateSideLook()
        SetAlphaCached(cue.base, db.cueDim)
        if state.test or state.moving then
            SetAlphaCached(cue.hl, 1)
            return
        end
        local lit = combat and IsReady(state.sideID) ~= false
        local gate
        if lit then gate = Bal("EclipseGate") end
        if gate == false then lit, gate = false, nil end
        if gate then Bal("SetGateAlpha", cue.hl, gate) else SetAlphaCached(cue.hl, lit and 1 or 0) end
        return
    end
    local id = state.sideID
    local known = id and Known(id) or false
    SetAlphaCached(cue.base, known and db.cueDim or 0)
    if state.test or state.moving then
        SetAlphaCached(cue.hl, 1)
        return
    end
    local available = known and combat
        and IsReady(id) ~= false
        and (GetTime() - state.lastSurvival) > SURVIVAL_BUFF_SECONDS
    if not available or not ApplyHealthAlpha(cue.hl, "player", db.siThreshold) then
        SetAlphaCached(cue.hl, 0) -- 读不到血量就不乱提示
    end
end

------------------------------------------------------------------------
-- 专注目标助手（安全按钮，只在脱战时改布局）
------------------------------------------------------------------------
local focusButtons = {}

local function UpdateHotkeys()
    for _, b in ipairs(hotkeyButtons) do
        local key = GetBindingKey("CLICK " .. b:GetName() .. ":LeftButton")
        b.hotkey:SetText(key and GetBindingText(key, true) or "")
    end
    for _, b in ipairs(focusButtons) do
        local key = GetBindingKey("CLICK " .. b:GetName() .. ":LeftButton")
        b.hotkey:SetText(key and GetBindingText(key, true) or "")
    end
end

local function UpdateButtonCooldown(b)
    SetCooldownFor(b.cooldown, b.spellID)
end

local BEAR_FORM_ID = 5
local function InBearForm()
    return GetShapeshiftFormID and Plain(GetShapeshiftFormID()) == BEAR_FORM_ID
end

-- 图标颜色只有三种：灰（熊形态／不可用）、红（够不着）、原色。颜色没变就不重设（1.0.2）
local function TintIcon(b, kind, r, g, bl)
    if b.wdaTint ~= kind then
        b.icon:SetVertexColor(r, g, bl)
        b.wdaTint = kind
    end
end

local function UpdateButtonUsable(b)
    if b.blockInBear and InBearForm() then
        TintIcon(b, "gray", 0.4, 0.4, 0.4)
        return
    end
    local usable = Plain(SafeCall(C_Spell and C_Spell.IsSpellUsable, b.spellID))
    local inRange = Plain(SafeCall(C_Spell and C_Spell.IsSpellInRange, b.spellID, "focus"))
    if inRange == false then
        TintIcon(b, "range", 1, 0.25, 0.25)
    elseif usable == false then
        TintIcon(b, "gray", 0.4, 0.4, 0.4)
    else
        TintIcon(b, "normal", 1, 1, 1)
    end
end

local function MakeFocusButton(parent, name, def)
    local spellID = def.ids[1]
    local label = def.label
    local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
    b:SetSize(36, 36)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("type", "spell")
    b:SetAttribute("spell", spellID)
    b:SetAttribute("unit", "focus")
    b.spellID = spellID
    b.def = def

    local border = b:CreateTexture(nil, "BACKGROUND")
    border:SetPoint("TOPLEFT", -2, 2)
    border:SetPoint("BOTTOMRIGHT", 2, -2)
    border:SetColorTexture(0, 0, 0, 0.85)

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:SetTexture(SpellIcon(spellID))
    b.icon = icon

    local cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
    cd:SetAllPoints()
    b.cooldown = cd

    local hotkey = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmallGray")
    hotkey:SetPoint("TOPRIGHT", -2, -2)
    b.hotkey = hotkey

    local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
    text:SetPoint("BOTTOM", b, "BOTTOM", 0, 2)
    text:SetText(label)

    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetSpellByID(self.spellID)
        GameTooltip:AddLine("对专注目标施放", 0.4, 0.8, 1)
        if self.blockInBear then
            GameTooltip:AddLine("熊形态下不施放（没有瞬发触发，读条会掉熊）", 1, 0.5, 0.3, true)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    focusButtons[#focusButtons + 1] = b
    return b
end

local function BuildDispelContainer(host, anchorButton)
    local function TryCreate()
        return pcall(CreateFrame, "AuraContainer", "WPSCombatAssistDispel", host, "CustomAuraContainerTemplate")
    end
    local ok, cont = TryCreate()
    if (not ok or not cont) and C_AddOns and C_AddOns.LoadAddOn then
        pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
        ok, cont = TryCreate()
    end
    if not ok or not cont then
        state.dispelError = "客户端不支持自定义光环容器"
        return nil
    end
    cont:SetPoint("LEFT", anchorButton, "RIGHT", 12, 0)
    cont:SetFrameLevel(host:GetFrameLevel() + 10)
    pcall(cont.EnableMouse, cont, false)
    pcall(cont.SetUnit, cont, "focus")

    local function Init(button)
        button:SetSize(36, 36)
        local glow = button:CreateTexture(nil, "BACKGROUND")
        glow:SetPoint("TOPLEFT", -6, 6)
        glow:SetPoint("BOTTOMRIGHT", 6, -6)
        glow:SetColorTexture(0.1, 1, 0.3, 0.9)
        local pulse = AddPulse(glow, 0.15, 0.35)
        pulse:Play() -- 引擎驱动的循环动画，按钮隐藏时自然不可见

        local icon = button:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        pcall(button.SetIcon, button, icon)

        local border = button:CreateTexture(nil, "OVERLAY")
        border:SetPoint("TOPLEFT", -3, 3)
        border:SetPoint("BOTTOMRIGHT", 3, -3)
        pcall(button.AddDispelTypeTexture, button, border, {})

        local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cd:SetAllPoints()
        cd:SetReverse(true)
        pcall(button.SetDurationCooldown, button, cd)

        local count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        count:SetPoint("BOTTOMRIGHT", -1, 1)
        pcall(button.SetApplicationCount, button, count)

        local label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetPoint("BOTTOM", button, "TOP", 0, 7)
        label:SetText("可驱散")
        label:SetTextColor(0.3, 1, 0.4)
    end

    local options = { maxFrameCount = 2, initializeFrame = Init, layout = { elementSpacing = 14 } }
    -- HARMFUL|RAID：只要「我」能驱散的减益（德鲁伊野性是毒、诅咒）
    if pcall(cont.AddAuraGroup, cont, "wdaDispel", "HARMFUL|RAID", options) then
        state.dispelFilter = "HARMFUL|RAID"
    elseif pcall(cont.AddAuraGroup, cont, "wdaDispel", "HARMFUL|RAID_PLAYER_DISPELLABLE", options) then
        state.dispelFilter = "HARMFUL|RAID_PLAYER_DISPELLABLE"
    else
        state.dispelError = "光环容器拒绝了驱散过滤条件"
        return nil
    end
    return cont
end

local function PositionFocusHost()
    local host = WDA.focusHost
    if not host or InCombatLockdown() then return end
    host:ClearAllPoints()
    if db.focusAnchor == "auto" and FocusFrame then
        -- 专注目标名字正上方：玩家框体连击点与专注框体之间的空隙，不挡专注施法条和动作条
        local bars = WDA.focusBars
        if bars then
            host:SetPoint("BOTTOMLEFT", bars, "TOPLEFT", -2, 22)
        else
            host:SetPoint("BOTTOMLEFT", FocusFrame, "TOPLEFT", 10, 0)
        end
    else
        ApplyPoint(host, db.focusPoint)
    end
end

-- 专注按钮的定义：职业通用的（德鲁伊：野性也要癒合）＋各治疗专精自己的；同一组技能只建一个按钮。
-- def = { ids = {按顺序取第一个学会的}, label = 按钮上的短字, classLevel = true 或 specs = {[专精]=true},
--         dispel = true（驱散按钮，可驱散减益图标贴在它右边）, bearBlock = { spec =, unless = } }
local function FocusDefs()
    local defs, byKey = {}, {}
    local function add(def, specID)
        local key = table.concat(def.ids, ",") .. "|" .. (def.label or "")
        local d = byKey[key]
        if not d then
            d = { ids = def.ids, label = def.label, dispel = def.dispel, bearBlock = def.bearBlock, specs = {} }
            byKey[key] = d
            defs[#defs + 1] = d
        end
        if specID then d.specs[specID] = true else d.classLevel = true end
    end
    for _, def in ipairs(ClassData().focus or {}) do add(def, nil) end
    local specs = ClassData().specs or {}
    for _, specID in ipairs(SortedSpecIDs()) do
        for _, def in ipairs(specs[specID].focus or {}) do add(def, specID) end
    end
    -- 加血在前、驱散在后（两个治疗专精共用的驱散按钮不会夹在中间）
    local heals, dispels = {}, {}
    for _, d in ipairs(defs) do
        if d.dispel then dispels[#dispels + 1] = d else heals[#heals + 1] = d end
    end
    for _, d in ipairs(dispels) do heals[#heals + 1] = d end
    return heals
end
WDA.FocusDefs = FocusDefs

local function FirstKnownID(ids)
    for _, id in ipairs(ids or {}) do
        if Known(id) then return id end
    end
    return nil
end

-- 按钮图标：没变就不重设（技能没变时的 SPELLS_CHANGED 也走这里核对）
local function UpdateFocusIcon(b)
    local tex = SpellIcon(b.spellID)
    if b.iconTex ~= tex then
        b.iconTex = tex
        b.icon:SetTexture(tex)
    end
end

-- 熊形态保护（德鲁伊守护）：没有掠食迅捷；没点塞纳留斯之梦时，熊形态按癒合只会读条并掉熊，所以熊形态下不施放。
local function ConfigureFocusButton(b)
    local def = b.def
    local id = FirstKnownID(def.ids)
    b.spellID = id or def.ids[1]
    UpdateFocusIcon(b)
    local name = id and SpellName(id)
    local bb = def.bearBlock
    local block = bb and state.specID == bb.spec and not Known(bb.unless) and name ~= nil or false
    b.blockInBear = block
    if block then
        b:SetAttribute("type", "macro")
        b:SetAttribute("macrotext", "/cast [@focus,help,noform:1] " .. name)
    else
        b:SetAttribute("type", "spell")
        b:SetAttribute("spell", b.spellID)
        b:SetAttribute("macrotext", nil)
    end
    return id ~= nil
end

local function FocusDefApplies(def)
    if def.classLevel then return true end
    if state.specID then return def.specs[state.specID] == true end
    return false   -- 读不到专精：只放职业通用的
end

local function LayoutFocusButtons()
    if not WDA.focusHost then return end
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    state.specID = CurrentSpecID()
    local x, shown = 0, 0
    for _, b in ipairs(focusButtons) do
        local want = FocusDefApplies(b.def) and ConfigureFocusButton(b)
        b:SetShown(want and true or false)
        if want then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", WDA.focusHost, "TOPLEFT", x, 0)
            x = x + 40
            shown = shown + 1
        end
    end
    state.focusCount = shown
    WDA.focusHost:SetWidth(math.max(x - 4, 36))
end

local function ApplyFocusVisibility()
    local host = WDA.focusHost
    if not host then return end
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    if (state.focusCount or 0) == 0 then
        UnregisterStateDriver(host, "visibility")
        host:Hide()   -- 这个专精没有专注按钮（非治疗专精）
    elseif state.test or state.moving then
        UnregisterStateDriver(host, "visibility")
        host:Show()
    else
        RegisterStateDriver(host, "visibility", "[@focus,exists,help] show; hide")
    end
end

local function FindFocusBars()
    local function Child(parent, key)
        local v = type(parent) == "table" and parent[key] or nil
        return type(v) == "table" and v or nil
    end
    return Child(Child(Child(FocusFrame, "TargetFrameContent"), "TargetFrameContentMain"), "HealthBarsContainer")
end

-- 原生专注框体只显示减益：调用暴雪光环容器开放给插件的 SetMaxBuffs（安全委托执行）。
-- 暴雪在专注目标变化时会按默认值重设，所以挂在 ConfigureAuraContainer 之后再设一次。
local function ApplyFocusBuffs()
    if not (FocusFrame and FocusFrame.GetAuraContainer) then return end
    local ok, cont = pcall(FocusFrame.GetAuraContainer, FocusFrame)
    if not ok or type(cont) ~= "table" or not cont.SetMaxBuffs then return end
    local defaults = TargetFrameAuraContainerDefaults
    local n = db.focusBuffs and (defaults and defaults.MaxBuffs or 32) or 0
    state.focusBuffsOK = pcall(cont.SetMaxBuffs, cont, n)
end
WDA.ApplyFocusBuffs = ApplyFocusBuffs

local function HookFocusBuffs()
    if state.focusBuffsHooked or not (FocusFrame and FocusFrame.ConfigureAuraContainer) then return end
    hooksecurefunc(FocusFrame, "ConfigureAuraContainer", ApplyFocusBuffs)
    state.focusBuffsHooked = true
    ApplyFocusBuffs()
end

local function BuildFocusHelper()
    if #FocusDefs() == 0 then
        state.noFocus = true   -- 这个职业没有专注按钮
        return
    end
    WDA.focusBars = FindFocusBars()
    local host = CreateFrame("Frame", "WPSCombatAssistFocus", UIParent, "SecureHandlerStateTemplate")
    host:SetSize(116, 36)
    host:SetFrameStrata("HIGH") -- 不被动作条（MEDIUM）盖住
    host:SetMovable(true)
    host:SetClampedToScreen(true)
    host.handle = MakeDragHandle(host, "拖动这里：专注目标助手", function(self)
        db.focusAnchor = "custom"
        SavePoint(self, "focusPoint")
    end)
    -- 驱散图标在按钮上方，把手再往上放，避免挡住
    host.handle:ClearAllPoints()
    host.handle:SetPoint("BOTTOMLEFT", host, "TOPLEFT", 0, 26)
    WDA.focusHost = host

    local moveBG = host:CreateTexture(nil, "BACKGROUND")
    moveBG:SetPoint("TOPLEFT", -4, 4)
    moveBG:SetPoint("BOTTOMRIGHT", 96, -4)
    moveBG:SetColorTexture(0, 0.6, 1, 0.25)
    moveBG:Hide()
    host.moveBG = moveBG

    local dispelButton
    for i, def in ipairs(FocusDefs()) do
        local b = MakeFocusButton(host, "WPSCombatAssistFocus" .. i, def)
        if def.dispel and not dispelButton then dispelButton = b end
    end
    dispelButton = dispelButton or focusButtons[#focusButtons]

    -- 低血量：两处一起亮，透明度都由保密血量曲线决定
    -- 1) 专注目标框体血条/能量条外圈的红框（不接鼠标，不挡点击）
    local low = CreateFrame("Frame", "WPSCombatAssistFocusLow", UIParent)
    low:SetFrameStrata("HIGH")
    local bars = WDA.focusBars
    if bars then
        low:SetPoint("TOPLEFT", bars, "TOPLEFT", -5, 5)
        low:SetPoint("BOTTOMRIGHT", bars, "BOTTOMRIGHT", 5, -15) -- 连能量条一起框住
    elseif FocusFrame then
        low:SetPoint("TOPLEFT", FocusFrame, "TOPLEFT", 0, 0)
        low:SetPoint("BOTTOMRIGHT", FocusFrame, "BOTTOMRIGHT", 0, 0)
    else
        low:SetAllPoints(host)
    end
    local edges = {}
    for i = 1, 4 do
        local t = low:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(1, 0.1, 0.1, 1)
        edges[i] = t
    end
    edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(3)
    edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(3)
    edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(3)
    edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(3)
    local lowFill = low:CreateTexture(nil, "BACKGROUND")
    lowFill:SetAllPoints()
    lowFill:SetColorTexture(1, 0, 0, 0.18)
    local lowPulse = AddPulse(lowFill, 0.2, 0.3)
    lowPulse:Play()
    low:SetAlpha(0)
    low:Hide()
    WDA.focusLow = low

    -- 2) 加血按钮后面的红底，眼睛看按钮时也能看到
    local lowBack = CreateFrame("Frame", nil, host)
    lowBack:SetPoint("TOPLEFT", host, "TOPLEFT", -5, 5)
    lowBack:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 5, -5)
    lowBack:SetFrameLevel(host:GetFrameLevel())
    local backTex = lowBack:CreateTexture(nil, "BACKGROUND")
    backTex:SetAllPoints()
    backTex:SetColorTexture(1, 0.05, 0.05, 0.8)
    local backPulse = AddPulse(backTex, 0.3, 0.3)
    backPulse:Play()
    lowBack:SetAlpha(0)
    WDA.focusLowBack = lowBack

    if dispelButton then WDA.dispel = BuildDispelContainer(host, dispelButton) end

    PositionFocusHost()
    LayoutFocusButtons()
    ApplyFocusVisibility()
    UpdateHotkeys()
end

-- 红框和红底用同一个透明度：1.0.2 起只读一次保密血量（以前同样的参数读两次），再分别设上
local function UpdateFocusHealth()
    local low, back = WDA.focusLow, WDA.focusLowBack
    if not low then return end
    if state.test or state.moving then
        SetShownCached(low, true)
        SetAlphaCached(low, 1)
        SetAlphaCached(back, 1)
        return
    end
    if not Plain(UnitExists("focus")) or not WDA.focusHost:IsShown() then
        SetShownCached(low, false)
        return
    end
    SetShownCached(low, true)
    local ok, alpha = HealthAlpha("focus", db.focusLow)
    if not ok then
        SetAlphaCached(low, 0)
        SetAlphaCached(back, 0)
        return
    end
    SetHealthAlpha(low, alpha)
    SetHealthAlpha(back, alpha)
end

local function UpdateFocusButtons()
    if not WDA.focusHost or not WDA.focusHost:IsShown() then return end
    for _, b in ipairs(focusButtons) do
        if b:IsShown() then UpdateButtonUsable(b) end
    end
end

local function UpdateFocusCooldowns()
    for _, b in ipairs(focusButtons) do UpdateButtonCooldown(b) end
end

local function RefreshDispel()
    if WDA.dispel then pcall(WDA.dispel.UpdateAllAuras, WDA.dispel) end
end

------------------------------------------------------------------------
-- 野性：每只怪缺哪个流血（11-25 用户：流血是按目标的，每只怪不一样）
-- 平衡：每只怪缺月火術还是日炎術（11-26 用户：逻辑相通）
-- 每个敌方姓名板血条右边一排小图标：掃擊、撕扯、狂上加狂（只列学会的）。
--   缺：灰图标＋红框；有：暴雪容器盖上亮图标（带剩余时间转圈）。
--   狂上加狂有冷却：冷却中只是暗掉，不亮红框。
-- 战斗中插件读不到敌人身上的光环，交给暴雪的自定义光环容器：unit 是这个姓名板的编号
-- （nameplate1…），只放「我上的、这个法术编号」的减益（敌对单位允许按编号筛选）。
-- 容器只能脱战时建：登录/切到野性时先建好前 PLATE_POOL 个编号，更大的编号脱战时补建。
-- 姓名板编号换了一只怪时（NAME_PLATE_UNIT_ADDED），要通知容器整体重读。
------------------------------------------------------------------------
local PLATE_SLOT, PLATE_GAP, PLATE_POOL, PLATE_MAX = 18, 3, 20, 40
local DEMO_SLOT, DEMO_GAP = 36, 12
local plateStrips = {}   -- "nameplate3" → 这一排
WDA.plateStrips = plateStrips

local function BuildBleedSlot(parent, info, unit, size)
    local big = size >= 30
    local pad = big and 2 or 1
    local slot = CreateFrame("Frame", nil, parent)
    slot:SetSize(size, size)
    slot.info = info

    local edge = slot:CreateTexture(nil, "BACKGROUND")
    edge:SetPoint("TOPLEFT", -pad, pad)
    edge:SetPoint("BOTTOMRIGHT", pad, -pad)
    edge:SetColorTexture(0.9, 0.12, 0.12, 0.95)
    local icon = slot:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:SetTexture(SpellIcon(info.cast))
    if icon.SetDesaturated then icon:SetDesaturated(true) end
    icon:SetVertexColor(0.55, 0.55, 0.55)
    slot.edge, slot.icon = edge, icon
    if big then
        local miss = slot:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        miss:SetPoint("CENTER", 0, 0)
        miss:SetText("缺")
        miss:SetTextColor(1, 0.3, 0.3)
        local name = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        name:SetPoint("TOP", slot, "BOTTOM", 0, -5)
        name:SetText(SpellName(info.cast) or "")
        slot.miss, slot.name = miss, name
    end
    slot.unit, slot.size = unit, size   -- 示例格没有 unit：只有底层
    return slot
end

-- 光环容器等到这一格第一次要显示时才建（脱战时）：别的专精的格子不占资源
local function EnsureBleedContainer(slot)
    if slot.container or slot.containerFailed or not slot.unit then return end
    local info, unit, size = slot.info, slot.unit, slot.size
    local big = size >= 30
    local pad = big and 2 or 1
    slot.containerFailed = true
    local ok, cont = pcall(CreateFrame, "AuraContainer", nil, slot, "CustomAuraContainerTemplate")
    if not ok or not cont then
        state.bleedError = "客户端不支持自定义光环容器"
        return
    end
    cont:SetPoint("LEFT", slot, "LEFT", 0, 0)
    cont:SetFrameLevel(slot:GetFrameLevel() + 5)
    pcall(cont.EnableMouse, cont, false)
    if cont.SetFlowLayoutAnchorPoint then pcall(cont.SetFlowLayoutAnchorPoint, cont, "LEFT") end
    pcall(cont.SetUnit, cont, unit)

    -- 这些图标框归暴雪容器管：只在这里设置一次，之后（尤其战斗中）不要再碰
    local function Init(button)
        button:SetSize(size, size)
        if button.SetMouseClickEnabled then pcall(button.SetMouseClickEnabled, button, false) end
        if button.SetMouseMotionEnabled then pcall(button.SetMouseMotionEnabled, button, false) end
        if button.wdaReady then return end
        button.wdaReady = true
        local border = button:CreateTexture(nil, "BACKGROUND")
        border:SetPoint("TOPLEFT", -pad, pad)
        border:SetPoint("BOTTOMRIGHT", pad, -pad)
        border:SetColorTexture(0, 0, 0, 0.95)
        local tex = button:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints()
        tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        pcall(button.SetIcon, button, tex)
        local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cd:SetAllPoints()
        cd:SetReverse(true)
        cd:SetDrawEdge(false)
        -- 姓名板上的图标太小，秒数字会比图标还大：只留转圈
        if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(not big) end
        pcall(button.SetDurationCooldown, button, cd)
        if unit == "target" then
            local active = cd:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            active:SetPoint("TOP", button, "TOP", 0, -3)
            active:SetText("已挂")
            active:SetTextColor(0.45, 1, 0.6)
        end
    end

    local options = {
        maxFrameCount = 1,
        initializeFrame = Init,
        candidateFilters = { includeSpellIDs = { [info.aura] = true } },
        layout = { elementWidth = size, elementHeight = size, elementSpacing = 0 },
    }
    if not pcall(cont.AddAuraGroup, cont, "wdaBleed", "HARMFUL|PLAYER", options) then
        state.bleedError = "光环容器拒绝了流血过滤条件"
        return
    end
    if cont.SetEnabled then pcall(cont.SetEnabled, cont, true) end
    cont:Show()
    slot.container = cont
    slot.containerFailed = nil
end

local function NewStrip(parent, unit, size)
    local strip = CreateFrame("Frame", nil, parent)
    strip:SetSize(size, size)
    strip.slots = {}
    for i, info in ipairs(BLEEDS) do
        strip.slots[i] = BuildBleedSlot(strip, info, unit, size)
    end
    stripGen = stripGen + 1   -- 新的格子还没按冷却涂过：下次刷新要走一遍（见 UpdateBleedCooldowns）
    return strip
end

-- 有要维持的持续伤害的专精才显示；读不到专精时，学会了哪个专精的持续伤害就当哪个
local function DotSpec()
    local spec = CurrentSpecID()
    if spec then
        local sd = SpecData(spec)
        return (sd and sd.dots and #sd.dots > 0) and spec or nil
    end
    local specs = ClassData().specs or {}
    for _, id in ipairs(SortedSpecIDs()) do
        for _, d in ipairs(specs[id].dots or {}) do
            if Known(d.cast) then return id end
        end
    end
    return nil
end

local function SlotWanted(info, spec)
    return info.spec == spec and Known(info.cast)
        and (not info.requires or Known(info.requires))
        and (not info.unless or not Known(info.unless))
end

-- 只排当前专精学会了的，从左往右（脱战时调用）
local function LayoutStrip(strip, size, gap, centered)
    local shown = {}
    local spec = DotSpec()
    for _, slot in ipairs(strip.slots) do
        local known = SlotWanted(slot.info, spec) and true or false
        if known then EnsureBleedContainer(slot) end
        -- 不显示的格子把容器停掉，不让它继续跟着光环刷新
        if slot.container and slot.container.SetEnabled then pcall(slot.container.SetEnabled, slot.container, known) end
        slot:SetShown(known)
        if known then shown[#shown + 1] = slot end
    end
    local width = math.max(size, #shown * size + math.max(0, #shown - 1) * gap)
    strip:SetWidth(width)
    for i, slot in ipairs(shown) do
        slot:ClearAllPoints()
        if centered then
            slot:SetPoint("TOPLEFT", strip, "TOP", -width / 2 + (i - 1) * (size + gap), 0)
        else
            slot:SetPoint("LEFT", strip, "LEFT", (i - 1) * (size + gap), 0)
        end
    end
    return #shown
end

local function BuildPlateStrip(unit)
    if plateStrips[unit] then return plateStrips[unit] end
    if InCombatLockdown() then return nil end
    local strip = NewStrip(UIParent, unit, PLATE_SLOT)
    strip:SetFrameStrata("LOW")
    strip:Hide()
    LayoutStrip(strip, PLATE_SLOT, PLATE_GAP)
    plateStrips[unit] = strip
    if state.plateProtected == nil then
        -- 如果暴雪的容器把这一排变成了受保护框，战斗中就不能挪动/显示它，下面会改成只在脱战时贴
        state.plateProtected = Plain(SafeCall(strip.IsProtected, strip)) == true
    end
    return strip
end

-- 示例（/wpsdruid test）：化身提示下面放一排大的，告诉用户姓名板上会是什么样
local function BuildBleedDemo()
    if WDA.bleedDemo or InCombatLockdown() then return end
    local demo = NewStrip(UIParent, nil, DEMO_SLOT)
    demo:SetHeight(DEMO_SLOT + 20)
    demo:SetFrameStrata("HIGH")
    if WDA.cueAnchor then
        demo:SetPoint("BOTTOM", WDA.cueAnchor, "TOP", 0, 14)   -- 大招按钮贴到动作条上方后，示例放在它上面
    else
        demo:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 290)
    end
    local label = demo:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("BOTTOM", demo, "TOP", 0, 6)
    label:SetText("示例：每只怪的姓名板血条右边会有这样一排小图标，红框＝缺")
    demo.label = label
    demo:Hide()
    WDA.bleedDemo = demo
end

local function PlateBar(plate)
    local uf = plate.UnitFrame
    return uf and (uf.HealthBarsContainer or uf.healthBar) or nil
end

local function AttachStrip(unit)
    if not state.bleedActive or type(unit) ~= "string" then return end
    if state.plateProtected and InCombatLockdown() then return end
    local strip = plateStrips[unit] or BuildPlateStrip(unit)
    if not strip then return end
    if Plain(SafeCall(UnitCanAttack, "player", unit)) == false then
        strip:Hide()
        return
    end
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and SafeCall(C_NamePlate.GetNamePlateForUnit, unit)
    if not plate then
        strip:Hide()   -- 拿不到（例如受保护的姓名板）就不显示
        return
    end
    local bar = SafeCall(PlateBar, plate)
    strip:ClearAllPoints()
    if bar then
        strip:SetPoint("LEFT", bar, "RIGHT", 4, 0)
    else
        strip:SetPoint("LEFT", plate, "CENTER", 40, 0)
    end
    for _, slot in ipairs(strip.slots) do
        if slot.container then pcall(slot.container.UpdateAllAuras, slot.container) end
    end
    strip:Show()
end

local function DetachStrip(unit)
    local strip = plateStrips[unit]
    if not strip then return end
    if state.plateProtected and InCombatLockdown() then return end
    strip:Hide()
    strip:ClearAllPoints()
end

-- 有冷却的流血（狂上加狂）：冷却中 → 暗掉、灰框、示例里不写「缺」；好了 → 红框。
-- 只改自己建的纹理，战斗中也安全；IsReady 用的是不保密的 isActive/isOnGCD。
local function PaintCooldownSlot(slot, cooling)
    if cooling then
        slot.edge:SetColorTexture(0.3, 0.3, 0.33, 0.9)
        slot:SetAlpha(0.45)
    else
        slot.edge:SetColorTexture(0.9, 0.12, 0.12, 0.95)
        slot:SetAlpha(1)
    end
    if slot.miss then slot.miss:SetShown(not cooling) end
end

-- 1.0.2：以前每次刷新都新建一张表、一个闭包，再把 20 多排姓名板的每一格走一遍。
-- 现在表和函数只建一次；走完一遍后，每格的 wasCooling 都等于这次的结果（只有这里改它），
-- 所以只要各格「冷却中」的结果和上次走的时候一样、期间也没有新建排（NewStrip 会让 stripGen 加一），
-- 再走一遍什么都不会改，就跳过。
local bleedPaintedGen = -1   -- 上次走的时候的 stripGen
local function PaintStrip(strip)
    for i, slot in ipairs(strip.slots) do
        local c = bleedCooling[i]
        if c ~= nil and slot.wasCooling ~= c then
            slot.wasCooling = c
            PaintCooldownSlot(slot, c)
        end
    end
end

local function UpdateBleedCooldowns()
    local same = bleedPaintedGen == stripGen
    for i, info in ipairs(BLEEDS) do
        if info.hasCooldown then
            local c = IsReady(info.cast) == false
            if bleedCooling[i] ~= c then
                bleedCooling[i] = c
                same = false
            end
        end
    end
    if same then return end
    bleedPaintedGen = stripGen
    for _, strip in pairs(plateStrips) do PaintStrip(strip) end
    if WDA.bleedDemo then PaintStrip(WDA.bleedDemo) end
end

local function ForEachPlateUnit(fn)
    for i = 1, PLATE_MAX do
        local unit = "nameplate" .. i
        if Plain(SafeCall(UnitExists, unit)) then fn(unit) end
    end
end

-- 脱战时：按专精和开关决定开不开；开就建好编号池、重排、把现有姓名板都贴上
local function ApplyBleedVisibility()
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    BuildBleedDemo()
    local spec = DotSpec()
    local active = (db.bleeds and spec) and true or false
    local sig = {}
    for _, info in ipairs(BLEEDS) do sig[#sig + 1] = SlotWanted(info, spec) and "1" or "0" end
    sig = table.concat(sig)
    local demo = WDA.bleedDemo
    -- 德鲁伊变形也会触发 SPELLS_CHANGED：没变化就别把所有姓名板上的排拆了重贴（会闪）
    if active == state.bleedActive and sig == state.bleedSig then
        if demo then demo:SetShown((state.test and state.bleedActive) and true or false) end
        return
    end
    state.bleedActive, state.bleedSig = active, sig
    if active then
        for i = 1, PLATE_POOL do BuildPlateStrip("nameplate" .. i) end
    end
    state.bleedCount = 0
    for _, strip in pairs(plateStrips) do
        state.bleedCount = LayoutStrip(strip, PLATE_SLOT, PLATE_GAP)
        strip:Hide()
    end
    if active then ForEachPlateUnit(AttachStrip) end
    if demo then
        LayoutStrip(demo, DEMO_SLOT, DEMO_GAP, true)
        demo:SetShown((state.test and active) and true or false)   -- 恢復/守护没有要维持的，不显示空示例
    end
end

------------------------------------------------------------------------
-- 驱散敌人增益：一排小格，每格固定对应一个姓名板编号（nameplate1…）
-- 11-28 用户（德鲁伊安撫）：同时要安撫的怪不多，要每只狂暴的怪一个按钮并显示层数，不用先选中；
-- 怪叠在一起时用鼠标指向分不清是哪只。全职业版：用本职业的驱散技能（安撫、寧神射擊、淨魔術、法術竊取……）。
-- 每格 = 安全按钮（宏 /cast [@nameplateN,harm,nodead] 技能：只对这一格的怪放，不换目标）
--      + 暴雪原生光环容器（这只怪身上能驱的增益；图标、层数、剩余时间都由客户端自己画）。
-- 战斗中插件读不到谁身上有，也不能挪施法按钮：亮的格子在自己的位置上，不往左挤；空格看不见但点得到。
-- 过滤：RAID_PLAYER_DISPELLABLE（暴雪 AuraUtil 注释：队伍能驱散的光环，含敌人身上的狂暴），再按本职业能驱的类型筛：
--   能驱狂暴：排除不能驱的命名类型（狂暴在暴雪的驱散类型表里没有名字，排除后留下）；
--   只能驱魔法：只要 Magic（狂暴没有类型名，不会混进来）。
-- 位置：有形态栏贴在它右边；没有就放在最上面一排动作条的正上方。进战斗才显示（状态驱动）。
------------------------------------------------------------------------
local PURGE_SLOTS, PURGE_SIZE, PURGE_GAP = 12, 28, 4
local PURGE_FILTER = "HELPFUL|RAID_PLAYER_DISPELLABLE"
local PURGE_CLICK_LIFT = 20   -- 安全按钮高出图标格的层数：容器 +5、图标 +6 起、示例 +8，都在它下面
local NAMED_DISPEL_TYPES = { "Magic", "Curse", "Disease", "Poison", "Bleed" }
local PURGE_DEMO = { [2] = "3", [5] = "" } -- 示例：第 2 格 3 层，第 5 格 1 层
local PURGE_DEMO_ICON = { Enrage = "Interface\\Icons\\Ability_Druid_ChallangingRoar", Magic = "Interface\\Icons\\Spell_Holy_DispelMagic" }
WDA.PURGE_SLOTS = PURGE_SLOTS

-- 本职业所有驱散技能能驱的类型（建容器时定过滤）
local function PurgeTypes()
    local t = {}
    for _, e in ipairs(ClassData().purge or {}) do
        for k, v in pairs(e.types or {}) do
            if v then t[k] = true end
        end
    end
    return t
end

local function PurgeFilters(types)
    if types.Enrage then
        local ex = {}
        for _, k in ipairs(NAMED_DISPEL_TYPES) do
            if not types[k] then ex[k] = true end
        end
        return { excludeDispelTypes = ex }
    end
    local inc = {}
    for _, k in ipairs(NAMED_DISPEL_TYPES) do
        if types[k] then inc[k] = true end
    end
    return { includeDispelTypes = inc }
end
WDA.PurgeFilters = PurgeFilters

local function PurgeColor(types)
    if types.Enrage then return { 1.0, 0.45, 0.05 } end   -- 狂暴：橙
    return { 0.25, 0.6, 1.0 }                             -- 魔法：蓝
end

local function PurgeWhat(types)
    if types.Enrage and types.Magic then return "狂暴或有魔法增益的怪" end
    if types.Enrage then return "狂暴的怪" end
    return "有魔法增益的怪"
end

-- 当前专精第一个学会的驱散技能
local function PurgeEntry()
    for _, e in ipairs(ClassData().purge or {}) do
        if (not e.specs or (state.specID and e.specs[state.specID])) and Known(e.id)
            and (not e.requires or Known(e.requires)) then   -- requires：要先学会的天赋（如武僧穴位攻擊）
            return e
        end
    end
    return nil
end

local function PurgeMacro(unit, name)
    return string.format("/cast [@%s,harm,nodead] %s", unit, name)
end

local function BuildPurgeContainer(slot)
    local ok, cont = pcall(CreateFrame, "AuraContainer", nil, slot.vis, "CustomAuraContainerTemplate")
    if not ok or not cont then
        state.purgeError = "客户端不支持自定义光环容器"
        return
    end
    cont:SetPoint("LEFT", slot.vis, "LEFT", 0, 0)
    cont:SetFrameLevel(slot.vis:GetFrameLevel() + 5)
    pcall(cont.EnableMouse, cont, false)
    if cont.SetFlowLayoutAnchorPoint then pcall(cont.SetFlowLayoutAnchorPoint, cont, "LEFT") end
    pcall(cont.SetUnit, cont, slot.unit)
    local size = PURGE_SIZE
    local types = PurgeTypes()
    local color = PurgeColor(types)

    -- 图标框归暴雪容器管：只在这里设置一次，之后（尤其战斗中）不要再碰
    local function Init(button)
        button:SetSize(size, size)
        if button.SetMouseClickEnabled then pcall(button.SetMouseClickEnabled, button, false) end
        if button.SetMouseMotionEnabled then pcall(button.SetMouseMotionEnabled, button, false) end
        if button.wdaReady then return end
        button.wdaReady = true
        local border = button:CreateTexture(nil, "BACKGROUND")
        border:SetPoint("TOPLEFT", -2, 2)
        border:SetPoint("BOTTOMRIGHT", 2, -2)
        border:SetColorTexture(color[1], color[2], color[3], 1)
        local tex = button:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints()
        tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        pcall(button.SetIcon, button, tex)
        local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cd:SetAllPoints()
        cd:SetReverse(true)
        cd:SetDrawEdge(false)
        if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end   -- 格子小：只留转圈，数字让给层数
        pcall(button.SetDurationCooldown, button, cd)
        local count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 2, -2)
        pcall(button.SetApplicationCount, button, count, {})
    end

    local options = {
        maxFrameCount = 1,
        initializeFrame = Init,
        candidateFilters = PurgeFilters(types),
        layout = { elementWidth = size, elementHeight = size, elementSpacing = 0 },
    }
    if not pcall(cont.AddAuraGroup, cont, "wdaPurge", PURGE_FILTER, options) then
        state.purgeError = "光环容器拒绝了驱散过滤条件"
        return
    end
    if cont.SetEnabled then pcall(cont.SetEnabled, cont, true) end
    cont:Show()
    slot.container = cont
end

-- 示例图标（/wpsca test）：自己建的普通纹理，和真格子同一位置
local function BuildPurgeDemo(slot, stacks)
    local types = PurgeTypes()
    local color = PurgeColor(types)
    local d = CreateFrame("Frame", nil, slot.vis)
    d:SetAllPoints()
    d:SetFrameLevel(slot.vis:GetFrameLevel() + 8)
    local border = d:CreateTexture(nil, "BACKGROUND")
    border:SetPoint("TOPLEFT", -2, 2)
    border:SetPoint("BOTTOMRIGHT", 2, -2)
    border:SetColorTexture(color[1], color[2], color[3], 1)
    local icon = d:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:SetTexture(types.Enrage and PURGE_DEMO_ICON.Enrage or PURGE_DEMO_ICON.Magic)
    local count = d:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    count:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", 2, -2)
    count:SetText(stacks)
    d:Hide()
    return d
end

local function SetPurgeLabel(strip, name)
    strip.label:SetText("← " .. PurgeWhat(PurgeTypes()) .. "亮在这排，数字是层数，点一下就对那只放" .. name)
end

local function BuildPurgeStrip(entry)
    if WDA.purge or InCombatLockdown() then return end
    local name = entry and SpellName(entry.id)
    if not name then return end
    local width = PURGE_SLOTS * PURGE_SIZE + (PURGE_SLOTS - 1) * PURGE_GAP
    local strip = CreateFrame("Frame", "WPSCombatAssistPurge", UIParent)
    strip:SetSize(width, PURGE_SIZE)
    strip:SetFrameStrata("MEDIUM")
    strip:Hide()
    -- 看得见的东西都挂在 vis 下面（普通框，不收鼠标）：冷却中整排变暗只改它，不碰安全按钮
    local vis = CreateFrame("Frame", nil, strip)
    vis:SetAllPoints()
    strip.vis = vis
    local label = vis:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", strip, "LEFT", 5 * (PURGE_SIZE + PURGE_GAP) + 4, 0)   -- 示例只占第 2、5 格，文字放第 6 格起
    label:SetJustifyH("LEFT")
    label:Hide()
    strip.label = label
    SetPurgeLabel(strip, name)
    strip.slots = {}
    for i = 1, PURGE_SLOTS do
        local unit = "nameplate" .. i
        local x = (i - 1) * (PURGE_SIZE + PURGE_GAP)
        local btn = CreateFrame("Button", "WPSCombatAssistPurge" .. i, strip, "SecureActionButtonTemplate")
        btn:SetSize(PURGE_SIZE, PURGE_SIZE)
        btn:SetPoint("LEFT", strip, "LEFT", x, 0)
        btn:RegisterForClicks("AnyUp", "AnyDown")
        btn:SetAttribute("type", "macro")
        btn:SetAttribute("macrotext", PurgeMacro(unit, name))
        local sv = CreateFrame("Frame", nil, vis)
        sv:SetSize(PURGE_SIZE, PURGE_SIZE)
        sv:SetPoint("LEFT", strip, "LEFT", x, 0)
        local slot = { button = btn, vis = sv, unit = unit, index = i }
        BuildPurgeContainer(slot)
        if PURGE_DEMO[i] then slot.demo = BuildPurgeDemo(slot, PURGE_DEMO[i]) end
        -- 11-28 实测：点亮起的图标不施放。暴雪的光环图标本身是收鼠标的按钮（有鼠标提示），
        -- 叠在安全按钮上面会把点击吃掉；战斗中插件又改不动它的鼠标设置。
        -- 所以安全按钮（没有任何贴图，看不见）放到所有图标的上面，点哪格都由它接住。
        btn:SetFrameLevel(sv:GetFrameLevel() + PURGE_CLICK_LIFT)
        btn:HookScript("OnClick", function(_, _, down)
            if down == false then return end   -- 按下、抬起各触发一次，只记按下
            state.purgeClicks = (state.purgeClicks or 0) + 1
            state.purgeLastClick = {
                slot = i,
                clock = date and date("%H:%M:%S") or "?",
                unit = Plain(SafeCall(UnitExists, unit)),
            }
        end)
        strip.slots[i] = slot
    end
    strip.spellID = entry.id
    WDA.purge = strip
end

-- 贴在形态栏最右边那个显示中的按钮右侧（脱战时）；找不到形态栏就放屏幕下方
local function PurgeAnchor()
    local bar = _G.StanceBar
    if not (bar and Plain(SafeCall(bar.IsShown, bar))) then return nil end
    local best, bestRight
    local list = type(bar.actionButtons) == "table" and bar.actionButtons or {}
    if #list == 0 then
        for i = 1, 10 do list[#list + 1] = _G["StanceButton" .. i] end
    end
    for _, b in ipairs(list) do
        if b and Plain(SafeCall(b.IsShown, b)) then
            local r = Plain(SafeCall(b.GetRight, b))
            if r and (not bestRight or r > bestRight) then best, bestRight = b, r end
        end
    end
    return best or bar
end

-- 没有形态栏的职业：最上面那排显示中的底部动作条
local function TopActionBar()
    local best, bestTop
    for _, name in ipairs({ "MultiBarBottomRight", "MultiBarBottomLeft", "MainActionBar", "MainMenuBar" }) do
        local f = _G[name]
        if f and Plain(SafeCall(f.IsShown, f)) then
            local t = Plain(SafeCall(f.GetTop, f))
            if not best or (t and (not bestTop or t > bestTop)) then best, bestTop = f, t end
        end
    end
    return best
end

local function PositionPurge()
    local strip = WDA.purge
    if not strip or InCombatLockdown() then return end
    strip:ClearAllPoints()
    local a = PurgeAnchor()
    local bar = not a and TopActionBar()
    if a then
        strip:SetPoint("LEFT", a, "RIGHT", 10, 0)
        state.purgeAnchor = "形态栏右边"
    elseif bar then
        strip:SetPoint("BOTTOM", bar, "TOP", 0, 8)
        state.purgeAnchor = "动作条正上方"
    else
        strip:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 190)
        state.purgeAnchor = "屏幕下方（没找到动作条）"
    end
end

-- 大招／保命按钮的位置：默认贴在驱散一排正上方，按钮下的提示字和这一排之间留 4 像素。
-- 11-28 用户（德鲁伊）：这两个框往下，贴在狂暴（安撫）条上面，不用摆在屏幕中间。拖动过就用拖到的位置。
local CUE_LIFT = 30   -- 按钮底边距这一排顶边：2（按钮离框底）+ 9（提示字离按钮）+ 约 18（字高）+ 留空
local function ApplyCuePosition()
    local anchor = WDA.cueAnchor
    if not anchor then return end
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    if db.cueAnchor == "custom" then
        ApplyPoint(anchor, db.cuePoint)
        state.cuePlace = "自定位置"
        return
    end
    anchor:ClearAllPoints()
    local strip = WDA.purge
    local stance = PurgeAnchor()
    local bar = not stance and TopActionBar()
    if strip and state.purgeActive then
        anchor:SetPoint("BOTTOM", strip, "TOP", 0, CUE_LIFT)
        state.cuePlace = "驱散一排正上方"
    elseif stance then
        local width = PURGE_SLOTS * PURGE_SIZE + (PURGE_SLOTS - 1) * PURGE_GAP
        anchor:SetPoint("BOTTOM", stance, "TOPRIGHT", 10 + width / 2, CUE_LIFT)
        state.cuePlace = "形态栏右上方"
    elseif bar then
        anchor:SetPoint("BOTTOM", bar, "TOP", 0, 8 + PURGE_SIZE / 2 + CUE_LIFT)
        state.cuePlace = "动作条上方"
    else
        ApplyPoint(anchor, DEFAULTS.cuePoint)
        state.cuePlace = "屏幕下方（没找到动作条）"
    end
end
WDA.ApplyCuePosition = ApplyCuePosition

local function ApplyPurgeVisibility()
    if InCombatLockdown() then
        state.pendingSecure = true
        return
    end
    state.specID = CurrentSpecID()
    local entry = PurgeEntry()
    local want = (db.purge and entry and SpellName(entry.id)) and true or false
    if want then BuildPurgeStrip(entry) end
    local strip = WDA.purge
    -- 换专精后驱散技能变了：重写每格的宏（脱战时）
    if want and strip and strip.spellID ~= entry.id then
        local name = SpellName(entry.id)
        for _, slot in ipairs(strip.slots) do slot.button:SetAttribute("macrotext", PurgeMacro(slot.unit, name)) end
        strip.spellID = entry.id
        SetPurgeLabel(strip, name)
    end
    state.purgeActive = (want and strip) and true or false
    RebuildCooldownWatch()   -- 驱散技能可能换了
    if not strip then
        ApplyCuePosition()
        return
    end
    PositionPurge()
    local demo = (want and state.test) and true or false
    for _, slot in ipairs(strip.slots) do
        if slot.container and slot.container.SetEnabled then pcall(slot.container.SetEnabled, slot.container, want) end
        if slot.demo then slot.demo:SetShown(demo) end
    end
    strip.label:SetShown(demo)
    if not want then
        UnregisterStateDriver(strip, "visibility")
        strip:Hide()
    elseif state.test then
        UnregisterStateDriver(strip, "visibility")
        strip:Show()
    else
        RegisterStateDriver(strip, "visibility", "[combat] show; hide")
    end
    ApplyCuePosition()
end

-- 驱散技能冷却中：整排变暗（IsReady 用不保密的 isActive/isOnGCD；只改普通框 vis 的透明度）
local function UpdatePurgeCooldown()
    local strip = WDA.purge
    if not (strip and state.purgeActive and strip.spellID) then return end
    local cooling = IsReady(strip.spellID) == false
    if strip.cooling ~= cooling then
        strip.cooling = cooling
        strip.vis:SetAlpha(cooling and 0.35 or 1)
    end
end

-- 姓名板编号换了一只怪：通知这一格的容器整体重读；副本里顺便记下敌方编号最大到几（定格数用）
local function PurgePlateChanged(unit, added)
    if type(unit) ~= "string" then return end
    local idx = tonumber(unit:match("^nameplate(%d+)$"))
    if not idx then return end
    if added and IsInInstance and Plain(SafeCall(IsInInstance)) == true
        and Plain(SafeCall(UnitCanAttack, "player", unit)) ~= false then   -- 战斗中读不到时也算
        local st = db.plateStats
        if not st.since then st.since = date and date("%Y-%m-%d %H:%M") or "?" end
        st.seen = (st.seen or 0) + 1
        if idx > (st.maxIndex or 0) then st.maxIndex = idx end
        if idx > PURGE_SLOTS then st.over = (st.over or 0) + 1 end
    end
    local slot = WDA.purge and WDA.purge.slots[idx]
    if slot and slot.container then pcall(slot.container.UpdateAllAuras, slot.container) end
end

------------------------------------------------------------------------
-- 事件与刷新
-- 1.0.2 省资源（11-29 用户：城里站着不动插件也一直占用，要降一半以上，功能不变）：
--   * 0.1 秒一次的整套刷新改用 C_Timer 计时器，不再每帧进一次插件（没有 C_Timer 时退回每帧 OnUpdate）。
--   * 事件不再各自立刻整套刷新（一次施法会来好几次冷却事件，战斗中每秒十几二十次）：
--     只记下要刷哪几块，下一帧合并刷一次，而且只刷和这个事件有关的那几块；
--     其余的（如专注按钮够不够得着）本来就没有专门的事件，照旧由 0.1 秒的定时刷新负责。
--   * 冷却事件按技能编号过滤，见 cdWatch。
-- 动安全属性的仍然只在脱战时做（这些刷新只改透明度、文字、颜色和自己建的纹理）。
------------------------------------------------------------------------
local driver = CreateFrame("Frame")
local elapsed = 0

local function Tick()
    local combat = InCombat()
    Bal("Update", combat)   -- 平衡：先算局面，下面两个按钮的星能门槛要用
    UpdateBleedCooldowns()
    UpdatePurgeCooldown()
    UpdateBurstCue(combat)
    UpdateSurvivalCue(combat)
    UpdateFocusHealth()
    UpdateFocusButtons()
end
WDA.Tick = Tick

-- 冷却事件过滤表：亮不亮要看冷却的技能（大招和先开的技能、右侧按钮及日蝕／月蝕、驱散一排、有冷却的持续伤害）。
-- 11.1.5 起 SPELL_UPDATE_COOLDOWN 带（技能编号, 基础编号, ...）；编号为空＝要求全部刷新；保密或不是数字也照刷。
-- 按钮上的冷却转圈不过滤：它的时长含公共冷却（GetSpellCooldownDuration 没传 ignoreGCD），
-- 放任何技能触发的公共冷却都要画上，所以每次冷却事件照刷（合并成每帧最多一次）。
-- 专注按钮除了转圈不看冷却，所以不在表里。
local cdWatch = {}
WDA.cdWatch = cdWatch
local function WatchSpell(id)
    if type(id) == "number" and not IsSecret(id) then cdWatch[id] = true end
end
RebuildCooldownWatch = function()
    for k in pairs(cdWatch) do cdWatch[k] = nil end
    WatchSpell(state.burstID)
    if state.burst then WatchSpell(state.burst.pre) end
    WatchSpell(state.sideID)
    local sd = SpecData(state.specID)
    if sd and sd.side then
        WatchSpell(sd.side.base)
        WatchSpell(sd.side.alt)
    end
    for _, info in ipairs(BLEEDS) do
        if info.hasCooldown then WatchSpell(info.cast) end
    end
    if WDA.purge then WatchSpell(WDA.purge.spellID) end
end

local function WatchedID(id)
    return type(id) ~= "number" or IsSecret(id) or cdWatch[id] == true
end

local function CooldownEventMatters(spellID, baseSpellID)
    if spellID == nil then return true end
    return WatchedID(spellID) or (baseSpellID ~= nil and WatchedID(baseSpellID))
end
WDA.CooldownEventMatters = CooldownEventMatters

-- 事件只记下要刷哪几块（pend），下一帧合并刷一次：
--   all：整套（同 Tick）；cd：看冷却亮不亮的几块；burst：大招（目标变了）；si：保命（自己血量、施法）；
--   focusHP：专注目标红框；focusCD / cueCD：专注按钮 / 两个大按钮的冷却转圈。
local pend = { all = false, cd = false, burst = false, si = false, focusHP = false, focusCD = false, cueCD = false }
local flushQueued, timerMode = false, false

local function ClearParts()
    pend.all, pend.cd, pend.burst, pend.si, pend.focusHP = false, false, false, false, false
end

local function Flush()
    flushQueued = false
    if not db then return end
    if pend.focusCD then pend.focusCD = false; UpdateFocusCooldowns() end
    if pend.cueCD then pend.cueCD = false; UpdateCueCooldowns() end
    if pend.all then
        ClearParts()
        Tick()
        return
    end
    local cd, burst, si, hp = pend.cd, pend.burst, pend.si, pend.focusHP
    ClearParts()
    local combat = (cd or burst or si) and InCombat()
    if cd or burst then Bal("Update", combat) end   -- 冷却、目标变了：平衡的下一步跟着换（自己血量变化不用）
    if cd then
        UpdateBleedCooldowns()
        UpdatePurgeCooldown()
    end
    if cd or burst then UpdateBurstCue(combat) end
    if cd or si then UpdateSurvivalCue(combat) end
    if hp then UpdateFocusHealth() end
end
WDA.Flush = Flush

local function Queue(part)
    pend[part] = true
    if flushQueued then return end
    flushQueued = true
    if timerMode then C_Timer.After(0, Flush) end   -- 没有计时器时由每帧的 OnUpdate 来刷
end

-- 0.1 秒一次的定时刷新：整套刷新，已经包含在内的待刷标记一并清掉（冷却转圈不在 Tick 里，留给 Flush）
local function RunTick()
    ClearParts()
    Tick()
end

-- 学会的技能和专精都没变，就不用把按钮、宏、姓名板格子、驱散一排整套重排
-- （德鲁伊每次变形都会来 SPELLS_CHANGED；战斗中整套重排还会记下「脱战后再重设一遍」）。
-- snapIDs：重排时会查「学没学会」的全部编号：大招和先开的技能、保命、蝕星蔽月、持续伤害及其天赋条件、专注按钮、驱散。
local snapIDs, snapKnown = {}, {}
local snapSpec, snapValid, snapMisses = nil, false, 0
local function BuildSpellSnapshotIDs()
    for i = #snapIDs, 1, -1 do snapIDs[i] = nil end
    for k in pairs(snapKnown) do snapKnown[k] = nil end
    snapValid = false
    local seen = {}
    local function add(id)
        if type(id) == "number" and not seen[id] then
            seen[id] = true
            snapIDs[#snapIDs + 1] = id
        end
    end
    local function addFocus(list)
        for _, def in ipairs(list or {}) do
            for _, id in ipairs(def.ids or {}) do add(id) end
            if def.bearBlock then add(def.bearBlock.unless) end
        end
    end
    local cd = ClassData()
    addFocus(cd.focus)
    for _, e in ipairs(cd.purge or {}) do add(e.id); add(e.requires) end
    for _, specID in ipairs(SortedSpecIDs()) do
        local sd = cd.specs[specID]
        for _, e in ipairs(sd.burst or {}) do add(e.id); add(e.pre) end
        for _, e in ipairs(sd.defensive or {}) do add(e.id) end
        if sd.side then add(sd.side.base); add(sd.side.alt) end
        for _, d in ipairs(sd.dots or {}) do add(d.cast); add(d.requires); add(d.unless) end
        addFocus(sd.focus)
    end
end

-- 记下现在的专精和每个编号学没学会，返回和上次比有没有变（第一次算变）。
-- 期间读不到过技能名（spellNameMisses 变了）也算变：照旧整套重排，等名字读到再补上宏和驱散一排。
local function SpellSetChanged()
    local changed = not snapValid or snapMisses ~= spellNameMisses
    snapMisses = spellNameMisses
    local spec = CurrentSpecID()
    if spec ~= snapSpec then
        changed = true
        snapSpec = spec
    end
    for i, id in ipairs(snapIDs) do
        local k = Known(id)
        if snapKnown[i] ~= k then
            changed = true
            snapKnown[i] = k
        end
    end
    snapValid = true
    return changed
end

-- 技能没变时：只核对图标和位置（以前整套重排时顺带做的；位置和安全按钮一样只在脱战时动）
local function RefreshSpellIcons()
    UpdateBurstIcon()
    if InCombatLockdown() then return end
    for _, b in ipairs(focusButtons) do
        if FocusDefApplies(b.def) then UpdateFocusIcon(b) end
    end
    PositionPurge()
    ApplyCuePosition()
end

local function FlushSecure()
    if InCombatLockdown() then return end
    if not WDA.burstCue then BuildCues() end
    RefreshBurstSpell()
    ApplyCueVisibility()
    UpdateHotkeys()
    if not WDA.focusHost then BuildFocusHelper() end
    state.pendingSecure = false
    PositionFocusHost()
    LayoutFocusButtons()
    ApplyFocusVisibility()
    ApplyBleedVisibility()
    ApplyPurgeVisibility()
    SpellSetChanged()   -- 记下这次重排时的技能
end

-- 给平衡模块（Balance.lua）用的小工具
local U = {
    Known = Known, IsReady = IsReady, SpellName = SpellName, SpellIcon = SpellIcon,
    IsSecret = IsSecret, Plain = Plain, SafeCall = SafeCall, ColorAlpha = ColorAlpha,
    SetAlphaCached = SetAlphaCached, SetHealthAlpha = SetHealthAlpha,
    SetTextCached = SetTextCached, SetShownCached = SetShownCached,
    MakeDragHandle = MakeDragHandle, SavePoint = SavePoint, ApplyPoint = ApplyPoint,
    InCombat = InCombat, TargetWorthy = TargetWorthy, TargetIsBoss = TargetIsBoss, CurrentSpecID = CurrentSpecID,
    Say = Say, state = state,
}
WDA.U = U
U.EnsureBleedContainer = EnsureBleedContainer

local function Setup()
    WPSCombatAssistDB = WPSCombatAssistDB or {}
    db = WPSCombatAssistDB
    db.layoutVersion = db.layoutVersion or 1   -- 布局改版时按这个号迁移一次
    CopyDefaults(DEFAULTS, db)
    WDA.db = db
    Bal("Setup", db, U)   -- 平衡的下一步提示：普通框体，战斗中登录也能建

    if InCombatLockdown() then
        state.pendingSecure = true
    else
        BuildCues()
        RefreshBurstSpell()
        BuildFocusHelper()
        UpdateCueCooldowns()
        ApplyBleedVisibility()
        ApplyPurgeVisibility()   -- 里面会调用 ApplyCuePosition
        SpellSetChanged()        -- 记下这次排布时的技能（战斗中登录时等脱战排好再记）
    end

    HookFocusBuffs()

    driver:RegisterEvent("PLAYER_REGEN_ENABLED")
    driver:RegisterEvent("PLAYER_REGEN_DISABLED")
    driver:RegisterEvent("PLAYER_TARGET_CHANGED")
    driver:RegisterEvent("PLAYER_FOCUS_CHANGED")
    driver:RegisterEvent("SPELL_UPDATE_COOLDOWN")
    driver:RegisterEvent("SPELLS_CHANGED")
    driver:RegisterEvent("TRAIT_CONFIG_UPDATED")
    driver:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
    driver:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
    driver:RegisterEvent("UPDATE_BINDINGS")
    driver:RegisterEvent("NAME_PLATE_UNIT_ADDED")
    driver:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
    driver:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")
    driver:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    driver:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
    driver:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
    driver:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
    driver:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
    driver:RegisterUnitEvent("UNIT_HEALTH", "player", "focus")
    driver:RegisterUnitEvent("UNIT_MAXHEALTH", "focus")
    if C_Timer and C_Timer.NewTicker and C_Timer.After then
        -- 计时器：每秒进插件 10 次，不再每帧一次（做法同 WPSParty 0.4.2）
        timerMode = true
        -- 出错也不能让计时器停掉（暴雪的计时器回调报错后可能不再排下一次；以前每帧的 OnUpdate 不会停），错误照常报出
        WDA.ticker = C_Timer.NewTicker(TICK, function()
            local ok, err = pcall(RunTick)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end)
    else
        driver:SetScript("OnUpdate", function(_, dt)
            elapsed = elapsed + dt
            if elapsed >= TICK then
                elapsed = 0
                RunTick()
            end
            if flushQueued then Flush() end
        end)
    end
    Tick()
end

driver:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "PLAYER_LOGIN" then
        local _, class = UnitClass("player")
        playerClass = Plain(class) or "DEFAULT"
        WDA.playerClass = playerClass
        BuildClassDots()
        BuildSpellSnapshotIDs()
        Setup()
        return
    end
    if not db then return end
    -- 以前每个事件最后都立刻整套 Tick；1.0.2 起改成 Queue：下一帧合并刷一次，只刷有关的几块
    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        local unit = Plain(arg1)
        if unit == "player" then
            Queue("si")          -- 自己的血量只影响保命按钮
        elseif unit == "focus" then
            Queue("focusHP")     -- 专注目标的血量只影响红框
        else
            Queue("si")
            Queue("focusHP")
        end
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        Queue("focusCD")
        Queue("cueCD")
        if CooldownEventMatters(arg1, arg2) then Queue("cd") end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local spellID = Plain(arg3)
        if spellID and spellID == state.sideID then state.lastSurvival = GetTime() end
        Bal("OnCast", arg3)      -- 平衡：记下月蝕、化身、DoT 的施放时间，马上换下一步（保密时只记一笔）
        Queue("si")              -- 保命的 6 秒锁定；平衡德的日蝕／月蝕图标
        if NextModule() then Queue("burst") end   -- 化身／虛無形態按钮的门槛跟着变
    elseif event == "UNIT_SPELLCAST_START" then
        Bal("OnCastStart", arg2, arg3)  -- 平衡：读星火術时按读完后的星能提示下一步
        return
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
        Bal("OnCastStop", arg2, event)
        return
    elseif event == "PLAYER_TARGET_CHANGED" then
        Bal("OnTarget")
        Queue("burst")           -- 目标只影响大招按钮（值不值得开）；平衡的下一步也跟着刷新
    elseif event == "PLAYER_REGEN_ENABLED" then
        if state.pendingSecure then FlushSecure() end
        Bal("OnCombatEnd")
        Queue("all")
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        AttachStrip(arg1)
        PurgePlateChanged(arg1, true)
        Bal("OnPlate", arg1, true)
        return
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        DetachStrip(arg1)
        PurgePlateChanged(arg1, false)
        Bal("OnPlate", arg1, false)
        return
    elseif event == "PLAYER_FOCUS_CHANGED" then
        RefreshDispel()
        Queue("focusCD")
        Queue("all")
    elseif event == "SPELLS_CHANGED" or event == "TRAIT_CONFIG_UPDATED"
        or event == "PLAYER_SPECIALIZATION_CHANGED" or event == "ACTIVE_TALENT_GROUP_CHANGED" then
        Bal("OnSpec")
        if not SpellSetChanged() and event == "SPELLS_CHANGED" then
            -- 变形之类：学会的技能和专精都没变，不重排（以前每次变形都整套重排；战斗中还会记下脱战再来一遍）
            RefreshSpellIcons()
        else
            RefreshBurstSpell()
            if WDA.focusHost then
                LayoutFocusButtons()
                ApplyFocusVisibility()   -- 换到没有专注按钮的专精要藏起来
            end
            ApplyBleedVisibility()
            ApplyPurgeVisibility()
        end
        Queue("all")
    elseif event == "UPDATE_BINDINGS" then
        UpdateHotkeys()
        Queue("all")
    elseif event == "UPDATE_SHAPESHIFT_FORMS" then
        PositionPurge()   -- 战斗中不挪；形态数量只会在脱战换专精/天赋时变
        ApplyCuePosition()
        Queue("all")
    else
        Queue("all")      -- PLAYER_REGEN_DISABLED
    end
end)
driver:RegisterEvent("PLAYER_LOGIN")

------------------------------------------------------------------------
-- 按键绑定显示名
------------------------------------------------------------------------
BINDING_HEADER_WPSCOMBATASSIST = "WPS 战斗助手"
_G["BINDING_NAME_CLICK WPSCombatAssistBurst:LeftButton"] = "大招（本专精的爆发技能；野性先开猛虎之怒）"
_G["BINDING_NAME_CLICK WPSCombatAssistSurvival:LeftButton"] = "保命（本专精的保命技能；平衡德为月蝕／日蝕）"
for i = 1, 6 do
    _G["BINDING_NAME_CLICK WPSCombatAssistFocus" .. i .. ":LeftButton"] = "专注目标：第 " .. i .. " 个按钮"
end

------------------------------------------------------------------------
-- 命令
------------------------------------------------------------------------
local function SetMoving(on)
    if InCombatLockdown() then
        Say("战斗中不能移动框体，请脱战后再试。")
        return
    end
    state.moving = on
    if WDA.cueAnchor then
        WDA.cueAnchor.moveBG:SetShown(on)
        WDA.cueAnchor.handle:SetShown(on)
        ApplyCueVisibility()
    end
    if WDA.focusHost then
        WDA.focusHost.moveBG:SetShown(on)
        WDA.focusHost.handle:SetShown(on)
        ApplyFocusVisibility()
    end
    Bal("SetMoving", on)
    ApplyBleedVisibility()
    Tick()
    Say(on and "已解锁：按住蓝色标题条「拖动这里」拖到想要的位置，拖好点标题条右边的「完成」。"
        .. (NextModule() and NextModule():PanelOn() and "下一步提示可以在标题条上滚动鼠标滚轮调大小。" or "")
        or "已锁定位置。")
end

-- 设置面板（WPS 设置）用的接口：返回 false 表示战斗中做不了
function WDA:SetMoving(on)
    if InCombatLockdown() then return false end
    SetMoving(on and true or false)
    return true
end
function WDA:IsMoving() return state.moving and true or false end
function WDA:SetTest(on)
    if InCombatLockdown() then return false end
    state.test = on and true or false
    ApplyCueVisibility()
    ApplyFocusVisibility()
    ApplyBleedVisibility()
    ApplyPurgeVisibility()
    Tick()
    return true
end
function WDA:IsTest() return state.test and true or false end
function WDA:ResetPosition()
    if InCombatLockdown() then return false end
    db.cuePoint = { unpack(DEFAULTS.cuePoint) }
    db.cueAnchor = "auto"
    db.focusAnchor = "auto"
    ApplyCuePosition()
    PositionFocusHost()
    Bal("ResetPosition")
    return true
end
-- 下一步提示开关（设置面板用）；返回 false 表示本职业没有
function WDA:SetNext(on)
    if not db or not (self.balance or self.shadow) then return false end
    for _, k in ipairs(NEXT_MODS) do
        if self[k] then self[k]:SetEnabled(on) end
    end
    return true
end
function WDA:IsNext() return db ~= nil and db.next ~= false end
function WDA:HasNext() return NextModule() ~= nil end
function WDA:SetPurge(on)
    if InCombatLockdown() then return false end
    db.purge = on and true or false
    ApplyPurgeVisibility()
    return true
end

local function Percent(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end

local function Status()
    local sd = SpecData(state.specID)
    local burst = state.burst and (BurstLabel(state.burst) .. (sd and sd.name and ("（" .. sd.name .. "）") or "")) or "未学会"
    Say(string.format("爆发技能：%s；时机：%s；音效：%s；位置：%s", burst, db.cdMode, db.sound and "开" or "关",
        state.cuePlace or "?"))
    if state.sideKind == "eclipse" then
        local now = EclipseNow()
        Say(string.format("右侧按钮：蝕星蔽月，现在是%s；冷却好了就亮", SpellName(now) or "?"))
    else
        Say(string.format("保命技能：%s；自身血量低于 %s 时提示",
            state.sideID and (state.sideLabel or "?") or "未学会", Percent(db.siThreshold)))
    end
    Say(string.format("专注助手：%s；血量低于 %s 亮红框；驱散过滤：%s；专注框体增益：%s",
        state.noFocus and "本职业没有" or (WDA.focusHost and string.format("已建立，本专精 %d 个按钮", state.focusCount or 0) or "待脱战建立"),
        Percent(db.focusLow),
        state.dispelFilter or (state.dispelError or "未建立"),
        db.focusBuffs and "显示" or (state.focusBuffsOK == false and "隐藏失败" or "隐藏")))
    local built = 0
    for _ in pairs(plateStrips) do built = built + 1 end
    local bleedInfo = state.bleedError
    if not bleedInfo then
        if state.bleedActive then
            bleedInfo = string.format("姓名板右边显示 %d 个持续伤害（已建 %d 个姓名板位置%s；要打开敌方姓名板）",
                state.bleedCount or 0, built, state.plateProtected and "，受保护：只在脱战时贴" or "")
        else
            bleedInfo = "本专精没有要维持的持续伤害，或已关闭"
        end
    end
    Say(string.format("缺持续伤害提示：%s；%s", db.bleeds and "开" or "关", bleedInfo))
    local st = db.plateStats or {}
    local purgeInfo = state.purgeError
        or (state.purgeActive and string.format("%s（%s），%d 格，进战斗显示",
            SpellName(WDA.purge.spellID) or "?", state.purgeAnchor or "?", PURGE_SLOTS))
        or (PurgeEntry() and "已关闭" or "本专精没有驱散敌人增益的技能")
    Say(string.format("驱散一排：%s；%s", db.purge and "开" or "关", purgeInfo))
    if state.purgeActive then
        local c = state.purgeLastClick
        if c then
            Say(string.format("驱散格收到点击 %d 次；最近一次：第 %d 格 %s（%s）", state.purgeClicks or 0, c.slot, c.clock,
                c.unit == true and "那格当时有怪" or (c.unit == false and "那格当时没有怪" or "读不到那格有没有怪")))
        else
            Say("驱散格还没收到过点击（本次登录／重载以来）")
        end
    end
    if st.seen then
        Say(string.format("副本里见过的敌方姓名板编号最大 %d（共 %d 次，超出 %d 格的 %d 次；%s 起）",
            st.maxIndex or 0, st.seen, PURGE_SLOTS, st.over or 0, st.since or "?"))
    end
    if state.healthCurveOK == false then
        Say("|cffff5555警告：血量曲线接口不可用，保命提示与低血量红框不会亮。|r")
    end
    local lines = {}
    Bal("StatusLines", lines)
    for _, l in ipairs(lines) do Say(l) end
end

SLASH_WPSCOMBATASSIST1 = "/wpsca"
SLASH_WPSCOMBATASSIST2 = "/wpsdruid"   -- 德鲁伊版时的旧命令
SlashCmdList.WPSCOMBATASSIST = function(msg)
    if not db then
        Say("还没加载完，请稍后再试。")
        return
    end
    local cmd, rest = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    if cmd == "test" then
        if InCombatLockdown() then Say("请脱战后再测试。") return end
        WDA:SetTest(not state.test)
        Say(state.test and "测试显示已开启：所有提示都会亮。再输入 /wpsca test 关闭。" or "测试显示已关闭。")
    elseif cmd == "move" then
        SetMoving(not state.moving)
    elseif cmd == "reset" then
        if InCombatLockdown() then Say("请脱战后再重置。") return end
        WDA:ResetPosition()
        Say("位置已重置：加血按钮回到专注目标名字上方，大招按钮回到驱散一排上方。")
    elseif cmd == "si" or cmd == "focuslow" then
        local n = tonumber(rest)
        if not n or n < 5 or n > 95 then
            Say("用法：/wpsca " .. cmd .. " 40（5–95 之间的百分比）")
            return
        end
        if cmd == "si" then db.siThreshold = n / 100 else db.focusLow = n / 100 end
        Status()
    elseif cmd == "cd" then
        if rest == "boss" or rest == "elite" or rest == "always" then
            db.cdMode = rest
            Status()
        else
            Say("用法：/wpsca cd boss（只对首领）| elite（首领+精英/稀有）| always（战斗中有敌对目标就提示）")
        end
    elseif cmd == "focusbuffs" then
        db.focusBuffs = (rest == "on")
        ApplyFocusBuffs()
        Say(db.focusBuffs and "专注目标框体恢复显示增益。" or "专注目标框体只显示减益。")
    elseif cmd == "dim" then
        local n = tonumber(rest)
        if not n or n < 0 or n > 100 then
            Say("用法：/wpsca dim 30（0–100，两个技能按钮平时的亮度；0 = 平时看不见但仍可点，容易误点）")
            return
        end
        db.cueDim = n / 100
        Tick()
        Say(string.format("技能按钮平时亮度：%d%%", n))
    elseif cmd == "bleed" then
        if InCombatLockdown() then Say("请脱战后再切换。") return end
        db.bleeds = (rest ~= "off")
        ApplyBleedVisibility()
        Status()
    elseif cmd == "purge" or cmd == "soothe" then
        if InCombatLockdown() then Say("请脱战后再切换。") return end
        WDA:SetPurge(rest ~= "off")
        Status()
    elseif cmd == "sound" then
        db.sound = (rest ~= "off")
        Status()
    elseif cmd == "next" then
        if not (WDA.balance or WDA.shadow) then Say("没有加载下一步提示模块（Balance.lua／Shadow.lua）。") return end
        local on
        if rest == "on" then on = true elseif rest == "off" then on = false else on = db.next == false end
        WDA:SetNext(on)
        Say(on and "下一步提示：开（平衡德、暗牧战斗中显示；/wpsca move 解锁拖动）。" or "下一步提示：关。")
    elseif cmd == "pretend" then   -- 调试：战斗中假装星能、增益、充能、怪的编号都读不到，走备用推算（重载后自动关）
        if not WDA.balance then Say("没有加载平衡模块（Balance.lua）。") return end
        WDA.balance.pretend = rest == "on"
        Say(rest == "on" and "调试：战斗中假装什么都读不到。/wpsca pretend off 关。" or "调试：已关，照常读取。")
    elseif cmd == "log" then
        if not (WDA.balance and WDA.balance.SetLog) then Say("没有加载平衡战斗记录（BalanceLog.lua）。") return end
        if rest ~= "on" and rest ~= "off" and rest ~= "clear" then
            Say("用法：/wpsca log on（战斗日志开着时自动记，默认开）| off（不记）| clear（清空已记的）")
            return
        end
        Say(WDA.balance:SetLog(rest))
    else
        Status()
        Say("命令：test 测试显示｜move 移动｜reset 重置位置｜si 50｜focuslow 50｜cd boss/elite/always｜sound on/off｜focusbuffs on/off｜dim 30｜bleed on/off 缺持续伤害｜purge on/off 驱散一排｜next on/off 平衡／暗影下一步提示｜log on/off/clear 平衡战斗记录")
        Say("按键：Esc → 选项 → 按键绑定 → 插件 → WPS 战斗助手")
    end
end
