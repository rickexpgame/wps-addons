-- WPS 队伍框：画面与事件
local _, ns = ...
local S, C = ns.SIZE, ns.COLORS
local isSecret = ns.isSecret
local WHITE = "Interface\\Buttons\\WHITE8X8"

ns.buttons = {}
local root

-- ------------------------------------------------------------
-- 小工具
-- ------------------------------------------------------------
local function makeEdge(parent, frameLevelBoost)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetAllPoints()
    holder:SetFrameLevel(parent:GetFrameLevel() + (frameLevelBoost or 35))
    local sides = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "BOTTOM2", "LEFT", "RIGHT" }) do
        local t = holder:CreateTexture(nil, "OVERLAY", nil, 7)
        t:SetTexture(WHITE)
        sides[side] = t
    end
    sides.TOP:SetPoint("TOPLEFT"); sides.TOP:SetPoint("TOPRIGHT"); sides.TOP:SetHeight(1)
    sides.BOTTOM:SetPoint("BOTTOMLEFT"); sides.BOTTOM:SetPoint("BOTTOMRIGHT"); sides.BOTTOM:SetHeight(1)
    sides.LEFT:SetPoint("TOPLEFT"); sides.LEFT:SetPoint("BOTTOMLEFT"); sides.LEFT:SetWidth(1)
    sides.RIGHT:SetPoint("TOPRIGHT"); sides.RIGHT:SetPoint("BOTTOMRIGHT"); sides.RIGHT:SetWidth(1)
    sides.BOTTOM2:SetHeight(1)   -- 下边线右半段：装等数字处断开时才用（见 placeItemLevel）
    sides.BOTTOM2:Hide()
    holder.sides = sides
    function holder:SetColor(r, g, b, a)
        for _, t in pairs(self.sides) do t:SetVertexColor(r, g, b, a or 1) end
    end
    return holder
end

-- 安全按钮属性：值没变就不重设（重设会触发安全模板的属性回调）
local function setAttr(f, k, v)
    if f:GetAttribute(k) ~= v then f:SetAttribute(k, v) end
end

local function setFont(fs, size, flags)
    local obj = ns.FontObject(size, flags)
    if obj then
        fs:SetFontObject(obj)
    elseif not fs:SetFont(ns.ClientFont(), size, flags or "") and GameFontNormal then
        fs:SetFontObject(GameFontNormal)
    end
end

-- ------------------------------------------------------------
-- 增减益：交给原生 AuraContainer，插件只给过滤条件和样式，读不到具体数据
-- ------------------------------------------------------------
local function auraLayout(size, spacing)
    return { elementWidth = size, elementHeight = size,
             elementSpacing = spacing, lineSpacing = spacing, groupSpacing = 0,
             elementSpacingX = spacing, elementSpacingY = spacing, gapX = 0 }
end

local function setFlow(c, point, growH)
    if c.SetFlowLayoutAnchorPoint then c:SetFlowLayoutAnchorPoint(point) end
    if c.SetFlowLayoutGrowthDirection and AnchorUtil and AnchorUtil.FlowDirection then
        local h, v = AnchorUtil.FlowDirection[growH], AnchorUtil.FlowDirection.Down
        if h ~= nil and v ~= nil then pcall(c.SetFlowLayoutGrowthDirection, c, h, v) end
    end
    if c.SetFlowLayoutAxis and AnchorUtil and AnchorUtil.FlowLayoutAxis then
        pcall(c.SetFlowLayoutAxis, c, AnchorUtil.FlowLayoutAxis.Horizontal)
    end
end

local function dispelOptions()
    local map = {}
    for k, v in pairs(ns.DISPEL_COLORS) do map[k] = CreateColor(v[1], v[2], v[3], 1) end
    local style = Enum and Enum.CustomAuraButtonDispelTypeTextureStyle
        and Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset
    return { style = style, customDispelColorMap = map }
end

local function addDispelTexture(frame, texture)
    if frame.AddDispelTypeTexture then
        frame:AddDispelTypeTexture(texture, dispelOptions())
    elseif frame.SetAuraBorder then
        frame:SetAuraBorder(texture, dispelOptions())
    end
end

-- 驱散冷却：显示在两列驱散格顶上的「列头」小图标上（自然化／灼焚之焰），
-- 冷却中变暗带数字。0.2.3 把转圈挂在减益图标上，那些图标框归暴雪原生容器管，
-- 战斗中对插件是禁止访问的，每次冷却变化都报错（11-24 22:28–22:31 约 950 次，
-- 用户随后所有插件被停用）。列头是自己建的框，且所有调用都包在 pcall 里，不会再往外抛错。
ns.dispelHeads = {}
local function noteCooldownError(err)
    if not ns.lastCooldownError then ns.lastCooldownError = tostring(err) end
end

function ns:UpdateDispelCooldown(k)
    local head = self.dispelHeads[k]
    if not head then return end
    local cell = self.dispelCells and self.dispelCells[k]
    if not cell and self.healCol == k and self.healCell and self.healCell.cooldown then
        cell = self.healCell   -- 治疗格那一列（如鐵樹皮術）也显示冷却
    end
    local cd = head.cd
    local shown = false
    if cell and not head.demo and C_Spell and C_Spell.GetSpellCooldownDuration then
        local ok, dur = pcall(C_Spell.GetSpellCooldownDuration, cell.id, true)   -- true：不算公共冷却
        if ok and dur then
            local ok2, err = pcall(cd.SetCooldownFromDurationObject, cd, dur, true)
            if ok2 then shown = true else noteCooldownError(err) end
        elseif not ok then
            noteCooldownError(dur)
        end
    end
    if not shown and not head.demo then
        local ok, err = pcall(cd.Clear, cd)
        if not ok then noteCooldownError(err) end
    end
end

function ns:UpdateDispelCooldowns()
    for k = 1, self.DISPEL_CELLS do self:UpdateDispelCooldown(k) end
end

-- 治疗格：紧跟在驱散列后面（脱战时调用）
function ns:ApplyHealCells(class, dispelCount, heal)
    if heal == nil then heal = self:HealCell(class) end
    local col = heal and (dispelCount + 1) or nil
    if col and col > self.MAX_COLUMNS then heal, col = nil, nil end
    self.healCell, self.healCol = heal, col
    for _, b in ipairs(self.buttons) do
        local h = b.heal
        if heal then
            h:ClearAllPoints()
            h:SetPoint("LEFT", b, "RIGHT", 2 + (col - 1) * self.CELL_WIDTH, 0)
            -- 有「死了改放」时用宏（宏里写死这一格的单位，换单位时要重套）
            local macro = self:HealMacro(heal, b.unit)
            setAttr(h, "type", macro and "macro" or "spell")
            setAttr(h, "spell", (not macro) and heal.name or nil)
            setAttr(h, "macrotext", macro)
            self:UpdateHealIcon(b)
            h:Show()
        else
            setAttr(h, "type", nil)
            setAttr(h, "spell", nil)
            setAttr(h, "macrotext", nil)
            h:Hide()
        end
    end
end

-- 治疗格图标：队友死了且这一格会放復生时换成復生图标（只换贴图，战斗中也可以）
function ns:UpdateHealIcon(b, dead)
    local heal = self.healCell
    if not (heal and b.heal) then return end
    if dead == nil then dead = b.wasDead end
    local tex = (dead and heal.deadTex) or heal.tex
    b.heal.icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
end

-- 列头图标（只在脱战时换图标、显隐）
function ns:ApplyDispelHeads()
    for k, head in ipairs(self.dispelHeads) do
        local cell = self.dispelCells and self.dispelCells[k]
        local tex
        if cell and C_Spell and C_Spell.GetSpellTexture then
            local ok, t = pcall(C_Spell.GetSpellTexture, cell.id)
            if ok and not isSecret(t) then tex = t end
        end
        if not cell and self.healCol == k and self.healCell then
            -- 治疗格那一列的列头：标出是哪个技能；有冷却的（鐵樹皮術）由 UpdateDispelCooldown 画倒数
            head.icon:SetTexture(self.healCell.tex or "Interface\\Icons\\INV_Misc_QuestionMark")
            head:Show()
        elseif cell then
            head.icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
            head:Show()
        else
            head:Hide()
        end
    end
end

-- 预览：第一列演示「冷却中」（只用普通数字，脱战时才会调用）
function ns:DemoDispelCooldown(on)
    local head = self.dispelHeads[1]
    if not head then return end
    head.demo = on and true or nil
    if on then
        pcall(head.cd.SetCooldown, head.cd, GetTime() - 2, 8)
    else
        self:UpdateDispelCooldown(1)
    end
end

local function iconInit(size, isHot)
    return function(frame)
        local ok, err = pcall(function()
            frame:SetSize(size, size)
            if frame.SetMouseClickEnabled then frame:SetMouseClickEnabled(false) end
            if frame.SetMouseMotionEnabled then frame:SetMouseMotionEnabled(false) end
            if frame.wpsReady then return end
            frame.wpsReady = true
            local border = frame:CreateTexture(nil, "BACKGROUND")
            border:SetTexture(WHITE)
            if isHot then
                border:SetPoint("TOPLEFT", -1, 1); border:SetPoint("BOTTOMRIGHT", 1, -1)
                border:SetVertexColor(0, 0, 0, 1)
            else
                -- 减益：2 像素粗边框，颜色 = 驱散类型（魔法蓝、毒绿、诅咒紫……）
                border:SetPoint("TOPLEFT", -2, 2); border:SetPoint("BOTTOMRIGHT", 2, -2)
                addDispelTexture(frame, border)
            end
            local icon = frame:CreateTexture(nil, "ARTWORK")
            icon:SetAllPoints(frame)
            icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            frame:SetIcon(icon)
            -- 注意：这里的框属于暴雪原生容器，战斗中插件碰不到，只在建框时设置一次，事后不要再去改
            if frame.SetDurationCooldown then
                local cd = CreateFrame("Cooldown", nil, frame, "CooldownFrameTemplate")
                cd:SetAllPoints(frame)
                cd:SetReverse(true)
                cd:SetDrawEdge(false)
                if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(isHot) end
                frame:SetDurationCooldown(cd)
            end
            if frame.SetApplicationCount then
                local count = frame:CreateFontString(nil, "OVERLAY")
                setFont(count, isHot and 10 or 12, "OUTLINE")
                count:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 1, -1)
                frame:SetApplicationCount(count, {})
            end
        end)
        if not ok then ns.lastAuraError = tostring(err) end
    end
end

-- 驱散格：每格宽 = 图标 + 两侧边框 + 间隔；点击区和图标按同一个宽度排
local CELL = S.debuff + 6
ns.CELL_WIDTH = CELL

-- 只放这一格技能能驱的类型；没有技能的格子给空表（什么都不显示）
local function cellFilters(cell)
    local types = {}
    if cell then for t in pairs(cell.types) do types[t] = true end end
    return { includeDispelTypes = types }
end

-- 学会/换掉驱散技能后（脱战）更新已建好的格子
function ns:ApplyCellFilters(b)
    if not b.auras or b.auraSig == self.dispelSig then return end
    for k = 1, self.DISPEL_CELLS do
        local c = b.auras["dispel" .. k]
        local cell = self.dispelCells and self.dispelCells[k]
        if c then
            if c.SetAuraGroupCandidateFilters then
                local ok, err = pcall(c.SetAuraGroupCandidateFilters, c, "wpsDispel", cellFilters(cell))
                if not ok then self.lastAuraError = tostring(err) end
            end
            pcall(c.SetEnabled, c, cell ~= nil)
            c:SetShown(cell ~= nil)
        end
    end
    b.auraSig = self.dispelSig
end

local function newContainer(b, levelBoost)
    local c = CreateFrame("AuraContainer", nil, b, "CustomAuraContainerTemplate")
    c:Hide()
    c:SetFrameLevel(b:GetFrameLevel() + levelBoost)
    if c.SetMouseClickEnabled then pcall(c.SetMouseClickEnabled, c, false) end
    if c.SetMouseMotionEnabled then pcall(c.SetMouseMotionEnabled, c, false) end
    return c
end

-- 只能脱战时建（战斗中新建 AuraContainer 会直接报错）
function ns:BuildAuras(b)
    if b.auras or b.auraFailed then return end
    if InCombatLockdown() then self.pendingAuras = true; return end
    local auras = {}
    local ok, err = pcall(function()
        -- 自己的持续治疗：条内右侧，从右往左，最多 S.hotMax 个
        local hot = newContainer(b, 20)
        hot:SetPoint("RIGHT", b, "RIGHT", -3, 0)
        setFlow(hot, "RIGHT", "Left")
        hot:SetUnit(b.unit)
        -- 有白名单的职业（德鲁伊）：只显示自己主动施放的那几个，见 Core.lua HOT_SPELLS。
        -- 没有白名单：RAID_IN_COMBAT＋PLAYER＋HELPFUL = 你施放的持续治疗（Blizzard AuraUtil 注释原话的用法），
        -- 最长 60 秒，长时间团队增益不显示
        local hotIDs = ns.HOT_SPELLS[ns:PlayerClass()]
        hot:AddAuraGroup("wpsHots", hotIDs and "HELPFUL|PLAYER" or "HELPFUL|PLAYER|RAID_IN_COMBAT", {
            maxFrameCount = S.hotMax,
            layout = auraLayout(S.hot, 2),
            candidateFilters = hotIDs and { includeSpellIDs = hotIDs } or { maxDuration = 60 },
            initializeFrame = iconInit(S.hot, true),
        })
        hot:SetEnabled(true)
        hot:Show()
        auras.hot = hot

        -- 你能驱散的减益：条外右侧，按驱散技能分两格，每格一个大图标。
        -- 一次驱散会清掉同类全部减益，所以每格只要显示「有没有」。
        for k = 1, ns.DISPEL_CELLS do
            local cell = ns.dispelCells and ns.dispelCells[k]
            local c = newContainer(b, 20)
            c:SetPoint("LEFT", b, "RIGHT", 5 + (k - 1) * CELL, 0)
            setFlow(c, "LEFT", "Right")
            c:SetUnit(b.unit)
            c:AddAuraGroup("wpsDispel", "HARMFUL|RAID", {
                maxFrameCount = 1,
                sortMethod = AuraContainerSortMethod and AuraContainerSortMethod.UnitFrameDebuff,
                layout = auraLayout(S.debuff, 4),
                candidateFilters = cellFilters(cell),
                initializeFrame = iconInit(S.debuff, false),
            })
            c:SetEnabled(cell ~= nil)
            c:SetShown(cell ~= nil)
            auras["dispel" .. k] = c
        end
        b.auraSig = ns.dispelSig

        -- 有可驱散减益时，整条血换成驱散类型的颜色
        local tint = newContainer(b, 3)
        tint:SetPoint("TOPLEFT", b.hp, "TOPLEFT")
        tint:SetUnit(b.unit)
        tint:AddAuraGroup("wpsTint", "HARMFUL|RAID", {
            maxFrameCount = 1,
            sortMethod = AuraContainerSortMethod and AuraContainerSortMethod.UnitFrameDebuff,
            initializeFrame = function(frame)
                pcall(function()
                    frame:SetSize(1, 1)
                    if frame.SetMouseClickEnabled then frame:SetMouseClickEnabled(false) end
                    if frame.SetMouseMotionEnabled then frame:SetMouseMotionEnabled(false) end
                    if frame.wpsReady then return end
                    frame.wpsReady = true
                    local t = frame:CreateTexture(nil, "ARTWORK")
                    t:SetAllPoints(b.hp:GetStatusBarTexture())
                    t:SetTexture(WHITE)
                    addDispelTexture(frame, t)
                end)
            end,
        })
        tint:SetEnabled(true)
        tint:Show()
        auras.tint = tint
    end)
    if ok then
        b.auras = auras
    else
        b.auraFailed = true
        ns.lastAuraError = tostring(err)
        for _, c in pairs(auras) do pcall(c.Hide, c) end
    end
end

local ROLE_X, ROLE_SIZE = 6, 13
local ILVL_FONT = "Fonts\\ARHei.ttf"
ns.ILVL_FONT = ILVL_FONT   -- 目标框装等（ItemLevel.lua）用同一个字体
local ILVL_PAD = 3      -- 边线在数字两边各让开几像素
local ILVL_Y = 0        -- 数字竖向中心压在下边线上

-- 下边线（深色底边＋细边线）按 [g0, g1) 断开；g0 为 nil 时整条
local function splitBottom(b, left, right, g0, g1)
    left:ClearAllPoints()
    left:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
    if g0 then
        left:SetPoint("BOTTOMRIGHT", b, "BOTTOMLEFT", g0, 0)
        right:ClearAllPoints()
        right:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", g1, 0)
        right:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
        right:Show()
    else
        left:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
        right:Hide()
    end
end

-- 装等数字：左边和名字第一个字对齐，竖向中心压在框的下边线上，数字后面的边线断开。
-- 位置没变就不重排（战斗中也可能被名字刷新调用到）。
local function placeItemLevel(b)
    local fs = b.ilvl
    if not fs then return end
    local x = (b.nameX or 8) + 1
    local shown = b.ilvlShown and true or false   -- 显隐只在 UpdateItemLevel 里改，记在 b.ilvlShown
    local w = 0
    if shown then
        local ok, sw = pcall(fs.GetStringWidth, fs)
        w = (ok and type(sw) == "number" and not isSecret(sw)) and sw or 16
    end
    if b.ilvlPlaced and b.ilvlPlacedShown == shown and b.ilvlPlacedX == x and b.ilvlPlacedW == w then return end
    b.ilvlPlaced, b.ilvlPlacedShown, b.ilvlPlacedX, b.ilvlPlacedW = true, shown, x, w
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", b, "BOTTOMLEFT", x, ILVL_Y)
    local g0, g1
    if shown then g0, g1 = x - ILVL_PAD, x + w + ILVL_PAD end
    if b.edge then splitBottom(b, b.edge.sides.BOTTOM, b.edge.sides.BOTTOM2, g0, g1) end
    if b.bgBottomL then splitBottom(b, b.bgBottomL, b.bgBottomR, g0, g1) end
end

-- 名字左端接在职责图标（或条左边）后，右端停在持续治疗区左侧 4 像素，
-- 放满 S.hotMax 个图标也不会压到；放不下的名字由游戏截断。
local function anchorName(b, leftTo, x)
    b.name:ClearAllPoints()
    if leftTo == b then
        b.name:SetPoint("LEFT", b, "LEFT", x, 0)
        b.nameX = x
    else
        b.name:SetPoint("LEFT", leftTo, "RIGHT", x, 0)
        b.nameX = ROLE_X + ROLE_SIZE + x   -- 职责图标：左 6、宽 13
    end
    b.name:SetPoint("RIGHT", b, "RIGHT", -(3 + S.hotMax * S.hot + (S.hotMax - 1) * 2 + 4), 0)
end

-- ------------------------------------------------------------
-- 单个队友条
-- ------------------------------------------------------------
-- 单位事件 → 处理函数。0.4.2 起每条队友条自己登记（RegisterUnitEvent），
-- 以前用 RegisterEvent 收全部单位：副本里每只怪血量一变都要进插件判断一次再丢掉。
ns.UNIT_EVENTS = {
    UNIT_HEALTH = "UpdateHealthValue",     -- 只读当前血量
    UNIT_MAXHEALTH = "UpdateHealth",       -- 上限变了：上限＋当前
    UNIT_CONNECTION = "UpdateConnection",
    UNIT_FLAGS = "UpdateStatus",
    UNIT_NAME_UPDATE = "UpdateName",
    UNIT_IN_RANGE_UPDATE = "UpdateRange",
}

function ns.OnUnitEvent(frame, event, unit)
    local b = frame.button
    if unit ~= b.unit then return end      -- 客户端不支持按单位登记时的后备过滤
    local fn = ns.UNIT_EVENTS[event]
    if fn then ns[fn](ns, b) end
end

function ns:RegisterUnitEvents(b)
    local ev = b.unitEvents
    if not ev then return end
    for e in pairs(self.UNIT_EVENTS) do
        local ok, registered = false, nil
        if ev.RegisterUnitEvent then ok, registered = pcall(ev.RegisterUnitEvent, ev, e, b.unit) end
        -- 登记失败（报错或返回 false）就收全部单位，由 OnUnitEvent 自己过滤
        if not ok or registered == false then pcall(ev.RegisterEvent, ev, e) end
    end
end

local function createButton(i, unit)
    local b = CreateFrame("Button", "WPSPartyUnit" .. i, root, "SecureActionButtonTemplate")
    b:SetSize(S.width, S.height)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("unit", unit)
    b.unit = unit
    b.index = i

    -- 底色分两块：上面整块＋最下面 1 像素的深色边。深色边拆成左右两段，装等数字处可以断开
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetPoint("TOPLEFT")
    b.bg:SetPoint("BOTTOMRIGHT", 0, 1)
    b.bg:SetColorTexture(C.missing[1], C.missing[2], C.missing[3], C.missing[4])
    b.bgBottomL = b:CreateTexture(nil, "BACKGROUND")
    b.bgBottomR = b:CreateTexture(nil, "BACKGROUND")
    for _, t in ipairs({ b.bgBottomL, b.bgBottomR }) do
        t:SetHeight(1)
        t:SetColorTexture(C.missing[1], C.missing[2], C.missing[3], C.missing[4])
    end

    local hp = CreateFrame("StatusBar", nil, b)
    hp:SetPoint("TOPLEFT", 1, -1)
    hp:SetPoint("BOTTOMRIGHT", -1, 1)
    hp:SetStatusBarTexture(WHITE)
    hp:SetStatusBarColor(C.fill[1], C.fill[2], C.fill[3])
    hp:SetMinMaxValues(0, 1)
    hp:SetValue(1)
    b.hp = hp
    -- 很淡的竖向渐变，让条子有一点质感
    local sheen = hp:CreateTexture(nil, "ARTWORK", nil, 3)
    sheen:SetAllPoints(hp:GetStatusBarTexture())
    sheen:SetTexture(WHITE)
    if sheen.SetGradient and CreateColor then
        sheen:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.22), CreateColor(1, 1, 1, 0.10))
    else
        sheen:SetVertexColor(1, 1, 1, 0.05)
    end
    -- 顶部 1 像素高光，条子更有层次
    local hl = hp:CreateTexture(nil, "ARTWORK", nil, 4)
    hl:SetTexture(WHITE)
    hl:SetPoint("TOPLEFT"); hl:SetPoint("TOPRIGHT"); hl:SetHeight(1)
    hl:SetVertexColor(1, 1, 1, 0.12)

    -- 预览用假图标层：第一次 /wpsp test 时才建（见 buildPreview），平时不占这 16 个图层

    b.edge = makeEdge(b, 35)
    b.edge:SetColor(C.edge[1], C.edge[2], C.edge[3], C.edge[4])

    -- 文字放在增减益图标上层
    local top = CreateFrame("Frame", nil, b)
    top:SetAllPoints()
    top:SetFrameLevel(b:GetFrameLevel() + 30)
    b.role = top:CreateTexture(nil, "OVERLAY")
    b.role:SetSize(ROLE_SIZE, ROLE_SIZE)
    b.role:SetPoint("LEFT", b, "LEFT", ROLE_X, 0)
    b.role:Hide()
    b.name = top:CreateFontString(nil, "OVERLAY")
    setFont(b.name, S.name)
    b.name:SetShadowOffset(1, -1)
    b.name:SetShadowColor(0, 0, 0, 1)
    b.name:SetJustifyH("LEFT")
    if b.name.SetWordWrap then b.name:SetWordWrap(false) end
    anchorName(b, b, 8)
    -- 装等：压在下边线上，左边和名字第一个字对齐；放在边线（+35）之上，边线在数字处断开
    local over = CreateFrame("Frame", nil, b)
    over:SetAllPoints()
    over:SetFrameLevel(b:GetFrameLevel() + 36)
    b.ilvl = over:CreateFontString(nil, "OVERLAY")
    if not b.ilvl:SetFont(ILVL_FONT, S.ilvl, "") then setFont(b.ilvl, S.ilvl) end   -- 黑体数字干净，不用游戏的衬线体
    b.ilvl:SetShadowOffset(1, -1)
    b.ilvl:SetShadowColor(0, 0, 0, 0.85)
    b.ilvl:SetJustifyH("LEFT")
    b.ilvl:SetTextColor(C.ilvl[1], C.ilvl[2], C.ilvl[3], C.ilvl[4])
    b.ilvl:Hide()
    b.ilvlShown = false
    placeItemLevel(b)
    b.status = top:CreateFontString(nil, "OVERLAY")
    setFont(b.status, S.status)
    b.status:SetShadowOffset(1, -1)
    b.status:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    b.status:SetTextColor(C.status[1], C.status[2], C.status[3])

    -- 点驱散格 = 放这一格的驱散（左右键都一样），一格一个安全按钮
    b.dispels = {}
    for k = 1, ns.DISPEL_CELLS do
        local d = CreateFrame("Button", ("WPSPartyDispel%d_%d"):format(i, k), b, "SecureActionButtonTemplate")
        d:SetPoint("LEFT", b, "RIGHT", 2 + (k - 1) * CELL, 0)
        d:SetSize(CELL, S.debuff + 6)
        d:SetFrameLevel(b:GetFrameLevel() + 40)
        d:RegisterForClicks("AnyUp", "AnyDown")
        d:SetAttribute("unit", unit)
        b.dispels[k] = d
    end

    -- 治疗格（德鲁伊：野性癒合／恢復鐵樹皮術）：常驻的技能图标，平时半透明，鼠标指上去变亮；位置在 ApplyBindings 里按驱散列数排
    local h = CreateFrame("Button", "WPSPartyHeal" .. i, b, "SecureActionButtonTemplate")
    h:SetSize(CELL, S.debuff + 6)
    h:SetFrameLevel(b:GetFrameLevel() + 40)
    h:RegisterForClicks("AnyUp", "AnyDown")
    h:SetAttribute("unit", unit)
    local hEdge = h:CreateTexture(nil, "BACKGROUND")
    hEdge:SetSize(S.debuff + 2, S.debuff + 2)
    hEdge:SetPoint("CENTER")
    hEdge:SetColorTexture(0, 0, 0, 0.85)
    h.icon = h:CreateTexture(nil, "ARTWORK")
    h.icon:SetSize(S.debuff, S.debuff)
    h.icon:SetPoint("CENTER")
    h.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    h.icon:SetAlpha(0.55)
    h:SetScript("OnEnter", function(self) self.icon:SetAlpha(1) end)
    h:SetScript("OnLeave", function(self) self.icon:SetAlpha(0.55) end)
    h:Hide()
    b.heal = h

    b:SetScript("OnEnter", function(self)
        if GameTooltip_SetDefaultAnchor then GameTooltip_SetDefaultAnchor(GameTooltip, self) end
        pcall(GameTooltip.SetUnit, GameTooltip, self.unit)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- 单位事件：每条一个小框，只登记自己的单位（见 ns.UNIT_EVENTS）
    local ev = CreateFrame("Frame", nil, b)
    ev.button = b
    ev:SetScript("OnEvent", ns.OnUnitEvent)
    b.unitEvents = ev
    ns:RegisterUnitEvents(b)

    if RegisterUnitWatch then RegisterUnitWatch(b) end
    return b
end

-- ------------------------------------------------------------
-- 更新
-- ------------------------------------------------------------
-- 死亡状态变了才刷新名字颜色和状态字
local function checkDead(self, b)
    local ok, dead = pcall(UnitIsDeadOrGhost, b.unit)
    if ok and not isSecret(dead) and (dead and true or false) ~= (b.wasDead or false) then
        self:UpdateStatus(b)
    end
end

function ns:UpdateHealth(b)
    local unit = b.unit
    local fake = self.testMode and self.PREVIEW[b.index]
    if fake then
        b.hp:SetMinMaxValues(0, 1)
        b.hp:SetValue(fake.hp)
        return
    end
    local okMax, maxHP = pcall(UnitHealthMax, unit)
    local okHP, hp = pcall(UnitHealth, unit)
    if okMax and maxHP ~= nil then b.hp:SetMinMaxValues(0, maxHP) end
    if okHP and hp ~= nil then b.hp:SetValue(hp) end
    checkDead(self, b)
end

-- UNIT_HEALTH：上限没变（变了会有 UNIT_MAXHEALTH），只读当前血量（和暴雪自带团队框同样做法）
function ns:UpdateHealthValue(b)
    if self.testMode and self.PREVIEW[b.index] then return self:UpdateHealth(b) end
    local ok, hp = pcall(UnitHealth, b.unit)
    if ok and hp ~= nil then b.hp:SetValue(hp) end
    checkDead(self, b)
end

-- 掉线／重连：血量上限也可能变了，整条血和状态都刷新
function ns:UpdateConnection(b)
    self:UpdateHealth(b)
    self:UpdateStatus(b)
end

local function plainBool(fn, unit)
    if not fn then return nil end
    local ok, v = pcall(fn, unit)
    if not ok or isSecret(v) then return nil end
    return v
end

-- full：整条刷新时传 true；平时（UNIT_FLAGS 很频繁）只有离线/死亡变了才刷新名字、颜色、图标
function ns:UpdateStatus(b, full)
    local unit = b.unit
    local dead = plainBool(UnitIsDeadOrGhost, unit)
    local connected = plainBool(UnitIsConnected, unit)
    local text = (connected == false and "离线") or (dead and "死亡") or ""
    if b.statusText ~= text then
        b.status:SetText(text)
        b.statusText = text
    end
    local dimmed = (connected == false) or dead or false
    local wasDead = dead and true or false
    local changed = (b.dimmed ~= dimmed) or (b.wasDead ~= wasDead)
    b.dimmed = dimmed
    b.wasDead = wasDead
    if changed or full or not b.statusDone then
        b.statusDone = true
        self:UpdateHealIcon(b)
        self:UpdateName(b)
    end
end

local ROLE_ATLAS = { TANK = "roleicon-tiny-tank", HEALER = "roleicon-tiny-healer" }
-- 预览用的假队友（/wpsp test）：含「‧」名字，用来检查字体
local ICON = "Interface\\Icons\\"
ns.PREVIEW = {
    { name = "蓋瑞克船長",        class = "PALADIN", role = "TANK",    hp = 1.00, ilvl = 321,
      hots = { ICON .. "Spell_Nature_Rejuvenation", ICON .. "Spell_Druid_IronBark",
               ICON .. "Spell_Nature_ResistNature", ICON .. "INV_Misc_Herb_Felblossom",
               ICON .. "Ability_Druid_Flourish" } },
    { name = "艾薇娜‧晨風",       class = "PRIEST",  role = "HEALER",  hp = 0.86, ilvl = 318 },
    { name = "秀嘉‧嚴斧",         class = "SHAMAN",  role = "DAMAGER", hp = 0.42, ilvl = 309,
      debuffs = { { icon = ICON .. "Spell_Shadow_ShadowWordPain", type = "Magic" } } },
    { name = "美芮迪‧漢茲威爾",   class = "MAGE",    role = "DAMAGER", hp = 1.00, ilvl = 326 },
    { name = "奧斯汀‧哈克斯沃",   class = "HUNTER",  role = "DAMAGER", hp = 0.68, ilvl = 296,
      hots = { ICON .. "Spell_Nature_Rejuvenation" },
      debuffs = { { icon = ICON .. "Spell_Nature_CorrosiveBreath", type = "Poison" },
                  { icon = ICON .. "Ability_Rogue_Rupture", type = "Bleed" } } },
}

-- 某个驱散类型落在第几格（没学驱散时按自然化/灼焚之焰的默认分法）
function ns:CellForType(t)
    for k, cell in ipairs(self.dispelCells or {}) do
        if cell.types[t] then return k end
    end
    if #(self.dispelCells or {}) == 0 then return (t == "Magic" or t == "Poison") and 1 or 2 end
    return nil
end

-- 预览用假图标层（普通框，不影响点击）：只在预览时用，第一次预览才建
local function buildPreview(b)
    local fake = CreateFrame("Frame", nil, b)
    fake:SetAllPoints()
    fake:SetFrameLevel(b:GetFrameLevel() + 25)
    fake:Hide()
    fake.tint = fake:CreateTexture(nil, "ARTWORK")
    fake.tint:SetAllPoints(b.hp:GetStatusBarTexture())
    fake.tint:SetTexture(WHITE)
    fake.hots = {}
    for k = 1, S.hotMax do
        local border = fake:CreateTexture(nil, "BORDER")
        border:SetSize(S.hot + 2, S.hot + 2)
        border:SetPoint("RIGHT", b, "RIGHT", -2 - (k - 1) * (S.hot + 2), 0)
        border:SetColorTexture(0, 0, 0, 1)
        local t = fake:CreateTexture(nil, "OVERLAY")
        t:SetSize(S.hot, S.hot)
        t:SetPoint("CENTER", border, "CENTER")
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        t.border = border
        fake.hots[k] = t
    end
    -- 假驱散格：和真格子同一位置
    fake.cells = {}
    for k = 1, ns.DISPEL_CELLS do
        local border = fake:CreateTexture(nil, "BORDER")
        border:SetSize(S.debuff + 4, S.debuff + 4)
        border:SetPoint("LEFT", b, "RIGHT", 3 + (k - 1) * CELL, 0)
        border:SetTexture(WHITE)
        local t = fake:CreateTexture(nil, "OVERLAY")
        t:SetSize(S.debuff, S.debuff)
        t:SetPoint("CENTER", border, "CENTER")
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        t.border = border
        fake.cells[k] = t
    end
    b.fake = fake
    return fake
end

-- 预览专用的假图标：只在 /wpsp test 时显示，让人看到有增减益时的样子
function ns:UpdatePreview(b)
    local fake = b.fake
    local data = self.testMode and self.PREVIEW[b.index]
    if not data then
        if fake and fake.on ~= false then fake:Hide(); fake.on = false end
        return
    end
    fake = fake or buildPreview(b)
    fake.on = true
    for k, t in ipairs(fake.hots) do
        local icon = data.hots and data.hots[k]
        t:SetShown(icon ~= nil)
        t.border:SetShown(icon ~= nil)
        if icon then t:SetTexture(icon) end
    end
    local byCell = {}
    for _, d in ipairs(data.debuffs or {}) do
        local k = self:CellForType(d.type)
        if k and not byCell[k] then byCell[k] = d end
    end
    for k, t in ipairs(fake.cells) do
        local d = byCell[k]
        local col = d and self.DISPEL_COLORS[d.type]
        t:SetShown(d ~= nil)
        t.border:SetShown(d ~= nil)
        if d then
            t:SetTexture(d.icon)
            t.border:SetVertexColor(col[1], col[2], col[3], 1)
        end
    end
    local first = data.debuffs and data.debuffs[1]
    fake.tint:SetShown(first ~= nil)
    if first then
        local col = self.DISPEL_COLORS[first.type]
        fake.tint:SetVertexColor(col[1], col[2], col[3], 1)
    end
    fake:Show()
end

function ns:UpdateName(b)
    local unit = b.unit
    local fake = self.testMode and self.PREVIEW[b.index]
    local okN, name = pcall(UnitName, unit)
    if fake then okN, name = true, fake.name end
    -- 黑体没有「‧」(U+2027)，能读时换成「·」；保密值不能改，直接交给 SetText 显示
    if okN and type(name) == "string" and not isSecret(name) then
        name = name:gsub("\226\128\167", "\194\183")
    end
    if okN then
        local v = name or ""
        if isSecret(v) or b.nameText ~= v then
            b.name:SetText(v)
            b.nameText = (not isSecret(v)) and v or nil   -- 保密值不能比较：下次照设
        end
    end
    -- 名字白色；血条用职业色压暗（白字在任何职业色上都清楚）
    local fr, fg, fb = C.fill[1], C.fill[2], C.fill[3]
    local okC, _, class = pcall(UnitClass, unit)
    if fake then okC, class = true, fake.class end
    if okC and class and not isSecret(class) then
        local col = (C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(class))
            or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class])
        if col then fr, fg, fb = col.r * C.classDim, col.g * C.classDim, col.b * C.classDim end
    end
    local dim = b.dimmed and true or false
    if dim then fr, fg, fb = C.dead[1] * 0.5, C.dead[2] * 0.5, C.dead[3] * 0.5 end
    if b.nameDim ~= dim then
        if dim then
            b.name:SetTextColor(C.dead[1], C.dead[2], C.dead[3])
        else
            b.name:SetTextColor(C.name[1], C.name[2], C.name[3])
        end
        b.nameDim = dim
    end
    if b.barR ~= fr or b.barG ~= fg or b.barB ~= fb then
        b.hp:SetStatusBarColor(fr, fg, fb)
        b.barR, b.barG, b.barB = fr, fg, fb
    end

    local okR, role = pcall(UnitGroupRolesAssigned, unit)
    if fake then okR, role = true, fake.role end
    local atlas = (okR and not isSecret(role) and b.role.SetAtlas and ROLE_ATLAS[role]) or false
    if b.roleAtlas ~= atlas then
        b.roleAtlas = atlas
        if atlas then
            b.role:SetAtlas(atlas)
            b.role:Show()
            anchorName(b, b.role, 3)
        else
            b.role:Hide()
            anchorName(b, b, 8)
        end
    end
    self:UpdateItemLevel(b)
end

-- 装等：预览用假数字；自己直接读；队友读观察缓存（ItemLevel.lua）。
-- 战斗中读不到是谁（保密）时保持原样，不清掉。
function ns:UpdateItemLevel(b)
    local fs = b.ilvl
    if not fs then return end
    local value, readable
    local fake = self.testMode and self.PREVIEW[b.index]
    if self.db and self.db.ilvl == false then
        value, readable = nil, true
    elseif fake then
        value, readable = fake.ilvl, true
    elseif self.ilvl then
        value, readable = self.ilvl:Value(b.unit)
    end
    if not readable then return end
    if value then
        local text = tostring(value)
        if b.ilvlText ~= text then fs:SetText(text); b.ilvlText = text end
        local alpha = b.dimmed and 0.45 or 1
        if b.ilvlAlpha ~= alpha then fs:SetAlpha(alpha); b.ilvlAlpha = alpha end
        if not b.ilvlShown then fs:Show(); b.ilvlShown = true end
    elseif b.ilvlShown or b.ilvlText ~= "" then
        fs:SetText("")
        b.ilvlText = ""
        fs:Hide()
        b.ilvlShown = false
    end
    placeItemLevel(b)
end

-- unit：只刷新这个单位的条（自己换装备时只刷「player」，读到路人时只刷「target」）；不给就全刷。
-- 目标框上的装等也在这里一起刷（选中的可能就是自己）
function ns:UpdateItemLevels(unit)
    if unit ~= "target" then
        for _, b in ipairs(self.buttons or {}) do
            if not unit or b.unit == unit then self:UpdateItemLevel(b) end
        end
    end
    if self.ilvl and self.ilvl.UpdateTarget then self.ilvl:UpdateTarget() end
end

local function setRangeAlpha(b, a)
    if b.rangeAlpha ~= a then
        b:SetAlpha(a)
        b.rangeAlpha = a
    end
end

function ns:UpdateRange(b)
    if b.unit == "player" then setRangeAlpha(b, 1); return end
    local ok, inRange, checked = pcall(UnitInRange, b.unit)
    if not ok then setRangeAlpha(b, 1); return end
    if not isSecret(checked) and not checked then setRangeAlpha(b, 1); return end
    if isSecret(inRange) and b.SetAlphaFromBoolean then
        b:SetAlphaFromBoolean(inRange, 1, 0.4)
        b.rangeAlpha = nil                   -- 保密值看不到结果：下次照设
    elseif not isSecret(inRange) then
        setRangeAlpha(b, inRange and 1 or 0.4)
    end
end

function ns:UpdateTarget(b)
    local ok, same = pcall(UnitIsUnit, b.unit, "target")
    local on = (ok and not isSecret(same) and same) and true or false
    if b.edgeOn == on then return end
    b.edgeOn = on
    local c = on and C.target or C.edge
    b.edge:SetColor(c[1], c[2], c[3], c[4])
end

function ns:UpdateButton(b)
    self:UpdateHealth(b)
    self:UpdateStatus(b, true)
    self:UpdateRange(b)
    self:UpdateTarget(b)
    self:UpdatePreview(b)
end

function ns:UpdateAll()
    for _, b in ipairs(self.buttons) do self:UpdateButton(b) end
end

-- 所有可能绑定的属性名（建一次）
local BIND_KEYS = {}
for _, mod in ipairs({ "", "shift-", "ctrl-", "alt-" }) do
    for button = 1, 5 do
        BIND_KEYS[#BIND_KEYS + 1] = mod .. "type" .. button
        BIND_KEYS[#BIND_KEYS + 1] = mod .. "spell" .. button
    end
end

-- 这个职业的绑定会用到哪些技能（按固定顺序，建一次）
local bindSpellLists = {}
local function bindSpells(class)
    local list = bindSpellLists[class]
    if list then return list end
    list = {}
    local function add(id) if id then list[#list + 1] = id end end
    for _, b in ipairs(ns.BINDINGS[class] or ns.BINDINGS.DEFAULT) do add(b.spell); add(b.alt) end
    for _, id in ipairs(ns.DISPELS[class] or {}) do
        add(id)
        for _, talent in pairs(ns.DISPEL_TALENTS[id] or {}) do add(talent) end
    end
    for _, e in ipairs(ns.HEAL_CELLS[class] or {}) do add(e.id); add(e.dead) end
    bindSpellLists[class] = list
    return list
end

-- 每个技能「学会且读得到名字」记一位，合成一个数；不产生新字符串、新表
function ns:BindingInputs(class)
    local mask = 0
    for _, id in ipairs(bindSpells(class)) do
        mask = mask * 2 + ((self:Known(id) and self:SpellName(id)) and 1 or 0)
    end
    return mask
end

-- 点击施法与驱散按钮属性（只在脱战时改）
-- force：/wpsp dispeltest 恢复时等，属性被别处改过，要整套重设
function ns:ApplyBindings(force)
    if InCombatLockdown() then self.pendingBindings = true; return false end
    self.pendingBindings = false
    local class = self:PlayerClass()
    local spec = self:PlayerSpecID()
    local mask = self:BindingInputs(class)
    if not force and self.bindApplied and self.bindClass == class and self.bindSpec == spec and self.bindMask == mask then
        return true
    end
    local attrs = self:BindingAttributes(class)
    local cells = self:DispelCells(class)
    local sig = {}
    -- 连同类型一起记：同一个驱散技能学会天赋后多驱一种（牧师強化驅淨術），格子也要重设
    for _, c in ipairs(cells) do sig[#sig + 1] = c.id .. ":" .. table.concat(c.list, "/") end
    self.dispelCells, self.dispelSig = cells, table.concat(sig, ",")
    for _, b in ipairs(self.buttons) do
        for _, k in ipairs(BIND_KEYS) do setAttr(b, k, attrs[k]) end
        -- 不带键位后缀的 type/spell：左、右、中键点这一格都放同一个技能
        for k, d in ipairs(b.dispels) do
            local cell = cells[k]
            setAttr(d, "type", cell and "spell" or nil)
            setAttr(d, "spell", cell and cell.name or nil)
            d:SetShown(cell ~= nil)
        end
        self:ApplyCellFilters(b)
    end
    self:ApplyHealCells(class, #cells)
    self:ApplyDispelHeads()
    self.bindings = attrs
    self.dispelTest = false
    self:UpdateDispelCooldowns()
    self.bindApplied, self.bindClass, self.bindSpec, self.bindMask = true, class, spec, mask
    return true
end

-- 按职责排位置（只在脱战时改）
function ns:Layout()
    if InCombatLockdown() then self.pendingLayout = true; return false end
    self.pendingLayout = false
    local order = self.testMode and self.UNITS or self:SortedUnits()
    local same = self.order and #self.order == #order
    if same then
        for i, u in ipairs(order) do if self.order[i] ~= u then same = false; break end end
    end
    if same then return true end
    local byUnit = {}
    for _, b in ipairs(self.buttons) do byUnit[b.realUnit or b.unit] = b end
    local prev
    for _, unit in ipairs(order) do
        local b = byUnit[unit]
        b:ClearAllPoints()
        if prev then
            b:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -S.gap)
        else
            b:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
        end
        prev = b
    end
    self.order = order
    return true
end

-- 布局：两块屏幕共用一份，按屏幕比例存（11-22 用户要求：一边调整，另一边按比例跟着变）。
-- 没有就是 nil，用默认比例。0.2.1 的「每块屏幕各存一份」会迁移成一份。
function ns:CurrentLayout()
    local db = self.db
    if not db then return nil end
    if db.layout == nil and type(db.layouts) == "table" then
        db.layout = db.layouts[self.DisplayKey()] or select(2, next(db.layouts))
    end
    db.layouts = nil
    return db.layout
end

function ns:GetScale()
    local L = self:CurrentLayout()
    return (L and L.scale) or (self.db and self.db.scale) or self.DEFAULTS.scale
end

-- 按比例摆放：左上角 = 屏幕宽 × fx、高 × fy（换屏幕不会跑出边缘）
function ns:ApplyPosition()
    if InCombatLockdown() then self.pendingPosition = true; return false end
    self.pendingPosition = false
    local L = self:CurrentLayout()
    local scale = self:GetScale()
    local fx = (L and L.fx) or self.DEFAULT_LAYOUT.fx
    local fy = (L and L.fy) or self.DEFAULT_LAYOUT.fy
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    root:SetScale(scale)
    root:ClearAllPoints()
    root:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", fx * W / scale, fy * H / scale)
    self.appliedKey = self.DisplayKey()
    -- 速记框贴着队伍框时，队伍框位置变了要让它重新选边
    local tips = _G.WPSDungeonTipsAPI
    if tips and tips.db and tips.Refresh then pcall(tips.Refresh, tips) end
    return true
end

-- 记下位置（屏幕比例）和缩放（拖动后、改缩放后调用）
function ns:SaveLayout(scale)
    local s = root:GetScale()
    local left, top = root:GetLeft(), root:GetTop()
    local W, H = UIParent:GetWidth(), UIParent:GetHeight()
    local L = self:CurrentLayout() or {}
    if left and top and W > 0 and H > 0 then
        L.fx, L.fy = left * s / W, top * s / H
    else
        L.fx = L.fx or self.DEFAULT_LAYOUT.fx
        L.fy = L.fy or self.DEFAULT_LAYOUT.fy
    end
    L.scale = scale or s
    self.db.layout = L
    return L
end

function ns:SetScale(v)
    if InCombatLockdown() then return false end
    v = math.max(0.6, math.min(1.6, v))
    self:SaveLayout(v)
    self:ApplyPosition()
    return true
end

function ns:ResetPosition()
    if InCombatLockdown() then return false end
    self.db.layout = nil
    self:ApplyPosition()
    return true
end

-- ------------------------------------------------------------
-- 整体框（可拖动）
-- ------------------------------------------------------------
function ns:CreateFrames()
    if root then return end
    root = CreateFrame("Frame", "WPSPartyFrame", UIParent)
    root:SetSize(S.width, (S.height + S.gap) * #self.UNITS)
    root:SetMovable(true)
    root:SetClampedToScreen(true)
    self.root = root

    local handle = CreateFrame("Frame", nil, root)
    handle:SetPoint("BOTTOMLEFT", root, "TOPLEFT", 0, 4)
    handle:SetSize(S.width, 18)
    handle:EnableMouse(true)
    handle:RegisterForDrag("LeftButton")
    handle.bg = handle:CreateTexture(nil, "BACKGROUND")
    handle.bg:SetAllPoints()
    handle.bg:SetColorTexture(0.1, 0.45, 0.8, 0.85)
    handle.text = handle:CreateFontString(nil, "OVERLAY")
    setFont(handle.text, 12)
    handle.text:SetPoint("CENTER")
    handle.text:SetText("拖这里移动　/wpsp lock 锁定")
    handle:SetScript("OnDragStart", function() root:StartMoving() end)
    handle:SetScript("OnDragStop", function()
        root:StopMovingOrSizing()
        ns:SaveLayout()
        ns:ApplyPosition()
    end)
    handle:Hide()
    self.handle = handle

    for i, unit in ipairs(self.UNITS) do
        self.buttons[i] = createButton(i, unit)
    end

    -- 两列驱散格顶上的列头：哪一列放哪个驱散，冷却中变暗带数字
    local HEAD = 22
    for k = 1, self.DISPEL_CELLS do
        local head = CreateFrame("Frame", "WPSPartyDispelHead" .. k, root)
        head:SetSize(HEAD, HEAD)
        head:SetPoint("BOTTOM", root, "TOPLEFT", S.width + 5 + S.debuff / 2 + (k - 1) * CELL, 4)
        local edge = head:CreateTexture(nil, "BACKGROUND")
        edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1)
        edge:SetColorTexture(0, 0, 0, 0.9)
        head.icon = head:CreateTexture(nil, "ARTWORK")
        head.icon:SetAllPoints()
        head.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local cd = CreateFrame("Cooldown", nil, head, "CooldownFrameTemplate")
        cd:SetAllPoints()
        cd:SetDrawEdge(false)
        if cd.SetDrawBling then cd:SetDrawBling(false) end
        if cd.SetSwipeColor then cd:SetSwipeColor(0, 0, 0, 0.75) end
        if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(false) end
        if cd.GetCountdownFontString then
            local ok, fs = pcall(cd.GetCountdownFontString, cd)
            if ok and fs then setFont(fs, 12, "OUTLINE") end
        end
        head.cd = cd
        head:Hide()
        self.dispelHeads[k] = head
    end
end

-- 预览：5 条都指向自己，显示假队友名字和血量；只在脱战时切换
function ns:SetTestMode(on)
    if InCombatLockdown() then return false end
    self.testMode = on and true or false
    for _, b in ipairs(self.buttons) do
        b.realUnit = b.realUnit or b.unit
        local unit = on and "player" or b.realUnit
        b.unit = unit
        self:RegisterUnitEvents(b)
        b:SetAttribute("unit", unit)
        for _, d in ipairs(b.dispels) do d:SetAttribute("unit", unit) end
        b.heal:SetAttribute("unit", unit)
        if b.auras then
            for _, c in pairs(b.auras) do pcall(c.SetUnit, c, unit) end
        end
        if on then
            if UnregisterUnitWatch then UnregisterUnitWatch(b) end
            b:Show()
        elseif RegisterUnitWatch then
            RegisterUnitWatch(b)
        end
    end
    self:ApplyHealCells(self:PlayerClass(), #(self.dispelCells or {}))   -- 宏里写着单位，换单位要重套
    self:RebuildUnitMap()
    self:Layout()
    self:UpdateAll()
    self:DemoDispelCooldown(self.testMode)
    self:UpdateCompanion()
    return true
end

function ns:SetLocked(locked)
    self.db.locked = locked
    if locked then self.handle:Hide() else self.handle:Show() end
end

-- ------------------------------------------------------------
-- 事件
-- ------------------------------------------------------------
local byUnit = {}
function ns:RebuildUnitMap()
    for k in pairs(byUnit) do byUnit[k] = nil end
    for _, b in ipairs(self.buttons) do
        if not byUnit[b.unit] then byUnit[b.unit] = b end
    end
end
-- 地下堡：优先使用原队友按钮。客户端偶尔撤掉伙伴的队友位；其他单位
-- 可能随时换人，只用来显示血量，不能临时把治疗、驱散按钮绑到它们上面。
local function isDelve()
    if C_DelvesUI and C_DelvesUI.HasActiveDelve then
        local ok, active = pcall(C_DelvesUI.HasActiveDelve)
        if ok and not isSecret(active) and active then return true end
    end
    if not GetInstanceInfo then return false end
    local ok, _, _, difficulty = pcall(GetInstanceInfo)
    return ok and not isSecret(difficulty) and difficulty == 208
end

local function valeera(unit)
    if not plainBool(UnitExists, unit) then return false end
    local ok, guid = pcall(UnitGUID, unit)
    if ok and not isSecret(guid) and type(guid) == "string" then
        -- 幻日廣場还有同名的 249057，日志确认伙伴为 248567。
        return guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-248567%-") ~= nil
    end
    local player = plainBool(UnitIsPlayer, unit)
    if player then return false end
    if player == nil then return nil end
    local friendly, friend = pcall(UnitIsFriend, "player", unit)
    if not friendly or isSecret(friend) then return nil end
    if not friend then return false end
    local named, name = pcall(UnitName, unit)
    if not named or isSecret(name) then return nil end
    return name == "瓦麗拉‧桑古納爾" or name == "瓦莉拉·萨古纳尔" or name == "Valeera Sanguinar"
end

local function createCompanionBar()
    local bar = CreateFrame("StatusBar", "WPSPartyCompanion", root)
    bar:SetSize(S.width, S.height)
    bar:SetStatusBarTexture(WHITE)
    bar:SetStatusBarColor(0.46, 0.39, 0.17)
    bar:EnableMouse(false)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(unpack(C.missing))
    local label = bar:CreateFontString(nil, "OVERLAY")
    setFont(label, S.name, "OUTLINE")
    label:SetPoint("LEFT", 8, 0)
    label:SetText("瓦丽拉")
    local hint = bar:CreateFontString(nil, "OVERLAY")
    setFont(hint, S.status, "OUTLINE")
    hint:SetPoint("RIGHT", -8, 0)
    hint:SetText("伙伴 · 仅血量")
    bar:Hide()
    return bar
end

local candidates = { "pet", "target", "targettarget", "boss1target",
    "party1target", "party2target", "party3target", "party4target", "mouseover" }

function ns:UpdateCompanion()
    local bar = self.companion
    if not bar then return end
    if not self.inDelve or self.testMode then
        bar:Hide()
        return
    end
    local unit, last = nil, 1
    for i, token in ipairs(self.order or self.UNITS) do
        local b = byUnit[token]
        if b:IsShown() and plainBool(UnitExists, token) then last = i end
        if token ~= "player" then
            local match = valeera(token)
            if match or (match == nil and token == self.companionParty) then
                self.companionParty = token
                if not b:IsShown() and not InCombatLockdown() and RegisterUnitWatch and not b.rearmed then
                    b.rearmed = true
                    if UnregisterUnitWatch then UnregisterUnitWatch(b) end
                    RegisterUnitWatch(b)
                    self:UpdateButton(b)
                end
                if b:IsShown() then
                    b.rearmed = nil
                    self.companionSource = token
                    bar:Hide()
                    return
                end
                if match then unit = token end
            else
                if token == self.companionParty then self.companionParty = nil end
                b.rearmed = nil
            end
        end
    end
    -- 专注目标由玩家设置。进战后若身份暂时保密，保留已确认的关联直到专注变更。
    if not unit then
        local focus = valeera("focus")
        if focus ~= nil then self.companionFocus = focus end
        if self.companionFocus then unit = "focus" end
    end
    if not unit and self.companionPlate then
        if valeera(self.companionPlate) == false then self.companionPlate = nil end
        unit = self.companionPlate
    end
    if not unit then
        for _, token in ipairs(candidates) do
            if valeera(token) then unit = token; break end
        end
    end
    self.companionSource = nil
    if not unit then bar:Hide(); return end
    local okMax, maximum = pcall(UnitHealthMax, unit)
    local okHP, value = pcall(UnitHealth, unit)
    if not okMax or not okHP or (not isSecret(maximum) and (not maximum or maximum <= 0))
        or (not isSecret(value) and value == nil) then bar:Hide(); return end
    if bar.row ~= last then
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -last * (S.height + S.gap))
        bar.row = last
    end
    bar:SetMinMaxValues(0, maximum)
    bar:SetValue(value)
    bar:Show()
    self.companionSource = unit
end

function ns:CheckDelve(reset)
    local active = isDelve()
    if reset or active ~= self.inDelve then
        self.inDelve, self.companionPlate, self.companionParty, self.companionSource = active, nil, nil, nil
        self.companionFocus = nil
        if active then
            for i = 1, 40 do
                local unit = "nameplate" .. i
                if valeera(unit) then self.companionPlate = unit; break end
            end
        end
    end
    self:UpdateCompanion()
end

local events = CreateFrame("Frame")
ns.events = events

local function refreshAllOutOfCombat()
    if ns.appliedKey ~= ns.DisplayKey() then ns:ApplyPosition() end
    ns:HideBlizzardParty()
    ns:ApplyBindings()
    ns:Layout()
    for _, b in ipairs(ns.buttons) do ns:BuildAuras(b) end
    ns:UpdateAll()
end

local handlers = {}
ns.handlers = handlers

function handlers.ADDON_LOADED(name)
    if name ~= "WPSParty" then return end
    WPSPartyDB = WPSPartyDB or {}
    for k, v in pairs(ns.DEFAULTS) do
        if WPSPartyDB[k] == nil then WPSPartyDB[k] = v end
    end
    ns.db = WPSPartyDB
    if ns.ilvl then ns.ilvl:LoadStore() end   -- 上次读到的队友装等（ItemLevel.lua）
    if (WPSPartyDB.v or 1) < ns.DB_VERSION then
        if WPSPartyDB.scale == 1 then WPSPartyDB.scale = ns.DEFAULTS.scale end   -- 0.1.1 起默认放大
        WPSPartyDB.v = ns.DB_VERSION
    end
    ns:CreateFrames()
    ns.companion = createCompanionBar()
    ns:RebuildUnitMap()
    ns:ApplyPosition()
    ns:SetLocked(ns.db.locked)
end

function handlers.PLAYER_ENTERING_WORLD()
    refreshAllOutOfCombat()
    ns:ApplyFriendlyPlates()
    ns:CheckDelve(true)
end
-- 进出副本一般都有读图（会触发上面的事件）；少数无缝进出的地方靠这个补
function handlers.ZONE_CHANGED_NEW_AREA()
    ns:ApplyFriendlyPlates()
    ns:CheckDelve(true)
end
function handlers.ACTIVE_DELVE_DATA_UPDATE() ns:CheckDelve() end
function handlers.PLAYER_FOCUS_CHANGED()
    ns.companionFocus = nil
    if ns.inDelve then ns:UpdateCompanion() end
end
function handlers.GROUP_ROSTER_UPDATE()
    refreshAllOutOfCombat()
    if ns.inDelve then ns:UpdateCompanion() end
end
function handlers.NAME_PLATE_UNIT_ADDED(unit)
    if not ns.inDelve or isSecret(unit) or type(unit) ~= "string" then return end
    if unit == ns.companionPlate then ns.companionPlate = nil end
    if valeera(unit) then ns.companionPlate = unit end
end
function handlers.NAME_PLATE_UNIT_REMOVED(unit)
    if ns.inDelve and not isSecret(unit) and unit == ns.companionPlate then
        ns.companionPlate = nil
        ns:UpdateCompanion()
    end
end
handlers.PLAYER_ROLES_ASSIGNED = refreshAllOutOfCombat

function handlers.PLAYER_REGEN_ENABLED()
    if ns.pendingPosition then ns:ApplyPosition() end
    if ns.pendingPlates then ns:ApplyFriendlyPlates() end
    if ns.pendingHide or ns.pendingBindings or ns.pendingLayout or ns.pendingAuras then
        ns.pendingAuras = false
        refreshAllOutOfCombat()
    end
    if ns.inDelve then ns:UpdateCompanion() end
end

-- 换显示器、改窗口大小或改游戏 UI 缩放：按新屏幕重新摆放
function handlers.DISPLAY_SIZE_CHANGED() ns:ApplyPosition() end
handlers.UI_SCALE_CHANGED = handlers.DISPLAY_SIZE_CHANGED

function handlers.SPELLS_CHANGED() ns:ApplyBindings() end
handlers.PLAYER_SPECIALIZATION_CHANGED = handlers.SPELLS_CHANGED

-- 驱散进冷却/冷却结束：刷新列头上的暗色转圈（战斗中也能刷，只是把时长对象交给 Cooldown）。
-- 11.1.5 起事件带技能编号；不是驱散/治疗格的技能（每次施法、公共冷却都会来）直接跳过。
-- 编号为空＝客户端要求全部刷新；读不到（保密）也照刷。
local COOLDOWN_WATCH = {}
for id in pairs(ns.DISPEL_TYPES) do COOLDOWN_WATCH[id] = true end
for _, list in pairs(ns.HEAL_CELLS) do
    for _, e in ipairs(list) do COOLDOWN_WATCH[e.id] = true; if e.dead then COOLDOWN_WATCH[e.dead] = true end end
end
ns.COOLDOWN_WATCH = COOLDOWN_WATCH
local function watched(id)
    return type(id) ~= "number" or isSecret(id) or COOLDOWN_WATCH[id]
end
function handlers.SPELL_UPDATE_COOLDOWN(spellID, baseSpellID)
    if spellID ~= nil and not watched(spellID) and (baseSpellID == nil or not watched(baseSpellID)) then return end
    ns:UpdateDispelCooldowns()
end

local function forUnit(fn)
    return function(unit)
        if not unit or not byUnit[unit] then return end
        for _, b in ipairs(ns.buttons) do
            if b.unit == unit then fn(ns, b) end
        end
    end
end
for e, fn in pairs(ns.UNIT_EVENTS) do handlers[e] = forUnit(ns[fn]) end
function handlers.PLAYER_TARGET_CHANGED()
    for _, b in ipairs(ns.buttons) do ns:UpdateTarget(b) end
end

events:SetScript("OnEvent", function(_, event, ...)
    local h = handlers[event]
    if h then h(...) end
end)
-- 单位事件由各条自己登记（ns.UNIT_EVENTS）；handlers 里的同名函数留给命令和测试直接调用
for e in pairs(handlers) do
    if not ns.UNIT_EVENTS[e] then pcall(events.RegisterEvent, events, e) end
end

-- 距离事件不一定每次都来，补一个半秒的轻量刷新。
-- 用计时器而不是每帧 OnUpdate：每秒只进插件 2 次，而不是每帧一次。
function ns:RangeTick()
    if self.inDelve then self:UpdateCompanion() end
    for _, b in ipairs(self.buttons) do
        if b:IsShown() then self:UpdateRange(b) end
    end
end
if C_Timer and C_Timer.NewTicker then
    ns.rangeTicker = ns.SafeTicker(0.5, function() ns:RangeTick() end)
else
    local elapsedAcc = 0
    events:SetScript("OnUpdate", function(_, elapsed)
        elapsedAcc = elapsedAcc + elapsed
        if elapsedAcc < 0.5 then return end
        elapsedAcc = 0
        ns:RangeTick()
    end)
end

-- ------------------------------------------------------------
-- 命令
-- ------------------------------------------------------------
SLASH_WPSPARTY1 = "/wpsp"
SlashCmdList.WPSPARTY = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    if cmd == "unlock" or cmd == "move" then
        ns:SetLocked(false)
        ns.say("拖动蓝色标题条移动，完成后输入 /wpsp lock")
    elseif cmd == "lock" then
        ns:SetLocked(true)
        ns.say("位置已锁定")
    elseif cmd == "scale" and tonumber(arg) then
        if not ns:SetScale(tonumber(arg)) then ns.say("战斗中不能缩放，脱战后再试"); return end
        ns.say(("缩放 %.2f"):format(ns:GetScale()))
    elseif cmd == "reset" then
        if not ns:ResetPosition() then ns.say("战斗中不能重置，脱战后再试"); return end
        ns.say("位置和缩放已复位")
    elseif cmd == "test" or cmd == "preview" then
        if not ns:SetTestMode(not ns.testMode) then ns.say("战斗中不能预览"); return end
        ns.say(ns.testMode and "预览中：5 个假队友（都是你自己的点击和增减益）。再输入 /wpsp test 结束"
            or "预览结束")
    elseif cmd == "dispeltest" then
        -- 诊断：驱散区改成「选中」，点它能选中队友就说明点击送到了按钮；再输入一次恢复
        if InCombatLockdown() then ns.say("战斗中不能切换"); return end
        ns.dispelTest = not ns.dispelTest
        if ns.dispelTest then
            for _, b in ipairs(ns.buttons) do
                for _, d in ipairs(b.dispels) do
                    d:SetAttribute("type", "target")
                    d:Show()
                end
            end
            ns.say("驱散区临时改为「选中」，测完再输入 /wpsp dispeltest")
        else
            ns:ApplyBindings(true)
            ns.say("驱散区已恢复")
        end
    elseif cmd == "plates" then
        local on = not ns.db.friendlyPlates
        if arg == "on" then on = true elseif arg == "off" then on = false end
        if not ns:SetFriendlyPlates(on) then ns.say("战斗中不能切换，脱战后再试"); return end
        ns.say(ns:FriendlyPlatesHint())
    elseif cmd == "ilvl" then
        local on = ns.db.ilvl == false
        if arg == "on" then on = true elseif arg == "off" then on = false end
        ns.db.ilvl = on
        if ns.ilvl and ns.ilvl.Wake then ns.ilvl:Wake() end
        ns:UpdateItemLevels()
        ns.say(on and "装等：显示（队伍框名字正下方；选中玩家时在目标框等级上方）" or "装等：不显示")
    elseif cmd == "perf" then
        ns.say(ns:PerfHint())
    elseif cmd == "status" then
        ns.say(("%s 增减益显示：%s；冷却显示：%s"):format(ns:DispelHint(),
            ns.lastAuraError and ("出错 " .. ns.lastAuraError) or "正常",
            ns.lastCooldownError and ("出错 " .. ns.lastCooldownError) or "正常"))
        ns.say(ns:FriendlyPlatesHint())
        if ns.inDelve then
            ns.say("地下堡伙伴 " .. (ns.companionSource or "未识别到可读取的单位")
                .. (ns.companion:IsShown() and "（仅血量）" or ""))
        end
        if ns.ilvl then ns.say(ns.ilvl:Hint()) end
        -- 驱散技能冷却：用来核实点图标是否真的施放了（战斗中读不到就不报）
        local list = {}
        for _, cell in ipairs(ns.dispelCells or {}) do list[#list + 1] = cell end
        if ns.healCell and ns.healCell.cooldown then list[#list + 1] = ns.healCell end
        for _, cell in ipairs(list) do
            local ok, cd = pcall(C_Spell.GetSpellCooldown, cell.id)
            if ok and type(cd) == "table" and not isSecret(cd.startTime) and not isSecret(cd.duration) then
                local left = (cd.startTime or 0) > 0 and (cd.startTime + cd.duration - GetTime()) or 0
                ns.say(("%s 冷却剩余 %.0f 秒"):format(cell.name, math.max(0, left)))
            end
        end
    else
        ns.say("/wpsp test 预览｜unlock 移动｜lock 锁定｜scale 1.2 缩放｜reset 复位｜plates 友方血条开关｜ilvl 装等开关｜status 状态｜perf 耗时")
    end
end
