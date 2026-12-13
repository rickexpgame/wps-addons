-- WPS 设置：设置面板
local _, ns = ...
local W = ns.W
local C = W.COLORS

local WIDTH, PAD = 460, 18
local INNER = WIDTH - PAD * 2
local panel

local function P() return _G.WPSPartyAPI end
local function T() return _G.WPSDungeonTipsAPI end
-- 战斗助手（全职业版 WPSCombatAssist；旧的德鲁伊助手也认）：建好 db 才显示这一节
local function D()
    for _, name in ipairs({ "WPSCombatAssist", "WPSDruidAssist" }) do
        local d = _G[name]
        if d and d.db then return d end
    end
    return nil
end
local function purgeOn(d) if d.db.purge ~= nil then return d.db.purge end return d.db.soothe end
local function setPurge(d, v) local f = d.SetPurge or d.SetSoothe; return f and f(d, v) end
local function inCombat() return InCombatLockdown and InCombatLockdown() end
local function say(msg) print("|cff66ccff[WPS 设置]|r " .. msg) end

local widgets = {}
local function track(w) widgets[#widgets + 1] = w; return w end

-- ------------------------------------------------------------
-- 队伍框
-- ------------------------------------------------------------
local function partyDB() local p = P(); return p and p.db end

local function buildParty(parent, y)
    local sec = W.Section(parent, "队伍框", INNER)
    sec:SetPoint("TOPLEFT", PAD, y)
    y = y - 34
    if not P() then
        local t = W.Text(parent, 13, C.dim)
        t:SetPoint("TOPLEFT", PAD, y)
        t:SetText("没有加载 WPS 队伍框")
        return y - 26
    end
    local bw = math.floor((INNER - 8) / 3)
    local unlock = track(W.Button(parent, "解锁移动", bw, 26, function()
        if inCombat() then say("战斗中不能移动，脱战后再试"); return end
        local db = partyDB()
        P():SetLocked(not db.locked)
        panel:Refresh()
    end))
    unlock:SetPoint("TOPLEFT", PAD, y)
    function unlock:Refresh()
        local db = partyDB()
        local unlocked = db and not db.locked
        self:SetActive(unlocked)
        self:SetLabel(unlocked and "锁定位置" or "解锁移动")
    end
    local preview = track(W.Button(parent, "预览假队友", bw, 26, function()
        if not P():SetTestMode(not P().testMode) then say("战斗中不能预览") end
        panel:Refresh()
    end))
    preview:SetPoint("LEFT", unlock, "RIGHT", 4, 0)
    function preview:Refresh()
        self:SetActive(P().testMode)
        self:SetLabel(P().testMode and "结束预览" or "预览假队友")
    end
    local reset = W.Button(parent, "位置复位", bw, 26, function()
        if inCombat() then say("战斗中不能复位"); return end
        if P().ResetPosition then P():ResetPosition() else P():ApplyPosition() end
        panel:Refresh()
    end)
    reset:SetPoint("LEFT", preview, "RIGHT", 4, 0)
    y = y - 40
    local scale = track(W.Slider(parent, "缩放", 0.6, 1.6, 0.05, INNER,
        function()
            if P().GetScale then return P():GetScale() end
            local db = partyDB(); return db and db.scale or 1
        end,
        function(v)
            if inCombat() then return end
            if P().SetScale then P():SetScale(v) else partyDB().scale = v; P():ApplyPosition() end
        end,
        function(v) return ("%d%%"):format(math.floor(v * 100 + 0.5)) end))
    scale:SetPoint("TOPLEFT", PAD, y)
    y = y - 46
    -- 11-25：友方玩家血条只在地下城、团本、地下堡显示（主城野外不显示）
    if P().SetFriendlyPlates then
        local plates = track(W.Check(parent, "友方玩家血条只在副本里显示",
            function() local db = partyDB(); return db and db.friendlyPlates end,
            function(v)
                if inCombat() or not P():SetFriendlyPlates(v) then say("战斗中不能切换，脱战后再试") end
            end))
        plates:SetPoint("TOPLEFT", PAD, y)
        y = y - 32
    end
    local hint = track(W.Text(parent, 12, C.dim))
    hint:SetPoint("TOPLEFT", PAD, y)
    hint:SetWidth(INNER)
    if hint.SetSpacing then hint:SetSpacing(2) end
    -- 驱散说明跟着学会的技能变（11-24 起驱散区按技能分两格）
    function hint:Refresh()
        local p = P()
        local dispel = (p and p.DispelHint and p:DispelHint()) or "点减益图标即驱散。"
        local clicks = (p and p.BindingHint and p:BindingHint()) or ""
        self:SetText("位置按屏幕比例保存，两块显示器共用。" .. clicks .. "\n" .. dispel)
    end
    hint:Refresh()
    return y - 76
end

-- ------------------------------------------------------------
-- 地城速记
-- ------------------------------------------------------------
local function tipsDB() local t = T(); return t and t.db end
local function tipsRefresh() if T() and T().Refresh then T():Refresh() end end

local function buildTips(parent, y)
    local sec = W.Section(parent, "地城速记", INNER)
    sec:SetPoint("TOPLEFT", PAD, y)
    y = y - 34
    if not T() then
        local t = W.Text(parent, 13, C.dim)
        t:SetPoint("TOPLEFT", PAD, y)
        t:SetText("没有加载 WPS 地城速记")
        return y - 26
    end
    local shown = track(W.Check(parent, "显示速记框",
        function() return tipsDB().shown end,
        function(v) tipsDB().shown = v; tipsRefresh() end))
    shown:SetPoint("TOPLEFT", PAD, y)
    local dock = track(W.Check(parent, "贴着队伍框（自动选边）",
        function() return tipsDB().dock == "party" end,
        function(v)
            if v and not _G.WPSPartyFrame then say("没有队伍框可贴"); return end
            tipsDB().dock = v and "party" or nil
            tipsRefresh()
        end))
    dock:SetPoint("TOPLEFT", PAD + INNER / 2, y)
    y = y - 32

    local label = W.Text(parent, 13)
    label:SetPoint("TOPLEFT", PAD, y - 5)
    label:SetText("内容")
    local mode = track(W.Segmented(parent, { { "simple", "极简：下一波" }, { "full", "详细：分页" } }, INNER - 60,
        function() return tipsDB().full and "full" or "simple" end,
        function(v)
            tipsDB().full = (v == "full")
            if T().ScheduleScan then T():ScheduleScan() end
            tipsRefresh()
        end))
    mode:SetPoint("TOPLEFT", PAD + 60, y)
    y = y - 32

    local rlabel = W.Text(parent, 13)
    rlabel:SetPoint("TOPLEFT", PAD, y - 5)
    rlabel:SetText("职责")
    local role = track(W.Segmented(parent,
        { { "auto", "按专精" }, { "tank", "坦克" }, { "healer", "治疗" }, { "dps", "输出" } }, INNER - 60,
        function() return tipsDB().role or "auto" end,
        function(v) tipsDB().role = v; tipsRefresh() end))
    role:SetPoint("TOPLEFT", PAD + 60, y)
    y = y - 40

    local size = track(W.Slider(parent, "字号", 9, 24, 1, INNER,
        function() return tipsDB().fontSize end,
        function(v) tipsDB().fontSize = v; tipsRefresh() end))
    size:SetPoint("TOPLEFT", PAD, y)
    y = y - 46
    local width = track(W.Slider(parent, "宽度", 220, 700, 10, INNER,
        function() return tipsDB().width end,
        function(v) tipsDB().width = v; tipsRefresh() end))
    width:SetPoint("TOPLEFT", PAD, y)
    y = y - 46
    local alpha = track(W.Slider(parent, "背景不透明度", 0, 1, 0.05, INNER,
        function() return tipsDB().alpha end,
        function(v) tipsDB().alpha = v; tipsRefresh() end,
        function(v) return ("%d%%"):format(math.floor(v * 100 + 0.5)) end))
    alpha:SetPoint("TOPLEFT", PAD, y)
    y = y - 50

    -- 预览某个本
    local list = T().list or {}
    panel.tipsIndex = panel.tipsIndex or 1
    local function current() return list[panel.tipsIndex] end
    local prev = W.Button(parent, "<", 26, 26, function()
        panel.tipsIndex = (panel.tipsIndex - 2) % math.max(1, #list) + 1
        panel:Refresh()
    end)
    prev:SetPoint("TOPLEFT", PAD, y)
    local name = W.Text(parent, 13)
    name:SetPoint("LEFT", prev, "RIGHT", 8, 0)
    name:SetWidth(150)
    name:SetJustifyH("CENTER")
    local nextB = W.Button(parent, ">", 26, 26, function()
        panel.tipsIndex = panel.tipsIndex % math.max(1, #list) + 1
        panel:Refresh()
    end)
    nextB:SetPoint("LEFT", name, "RIGHT", 8, 0)
    local nameHolder = track({})
    function nameHolder:Refresh()
        local d = current()
        name:SetText(d and (T().DungeonName and T():DungeonName(d) or d.zh or d.en) or "（没有数据）")
    end
    local bw = math.floor((INNER - 26 * 2 - 150 - 8 * 3 - 4) / 2)
    local go = track(W.Button(parent, "预览", bw, 26, function()
        local d = current()
        if d then T():Preview(d); tipsRefresh() end
        panel:Refresh()
    end))
    go:SetPoint("LEFT", nextB, "RIGHT", 8, 0)
    function go:Refresh() self:SetActive(T().state and T().state.preview) end
    local stop = W.Button(parent, "结束预览", bw, 26, function()
        T():Preview(nil)
        tipsRefresh()
        panel:Refresh()
    end)
    stop:SetPoint("LEFT", go, "RIGHT", 4, 0)
    y = y - 36

    local bw2 = math.floor((INNER - 4) / 2)
    local unlock = track(W.Button(parent, "解锁移动", bw2, 26, function()
        local db = tipsDB()
        db.locked = not db.locked
        if not db.locked and db.dock then say("贴靠时拖动会取消贴靠") end
        tipsRefresh()
        panel:Refresh()
    end))
    unlock:SetPoint("TOPLEFT", PAD, y)
    function unlock:Refresh()
        local unlocked = not tipsDB().locked
        self:SetActive(unlocked)
        self:SetLabel(unlocked and "锁定位置" or "解锁移动（拖标题栏）")
    end
    local reset = W.Button(parent, "位置复位", bw2, 26, function()
        SlashCmdList.WPSDUNGEONTIPS("reset")
        panel:Refresh()
    end)
    reset:SetPoint("LEFT", unlock, "RIGHT", 4, 0)
    return y - 40
end

-- ------------------------------------------------------------
-- 战斗助手（11-28 用户：设置面板里要能解锁拖动这些技能提示）
-- ------------------------------------------------------------
local function buildDruid(parent, y)
    if not D() then return y end
    local sec = W.Section(parent, "战斗助手", INNER)
    sec:SetPoint("TOPLEFT", PAD, y)
    y = y - 34
    local bw = math.floor((INNER - 8) / 3)
    -- 12-04：平衡德的下一步提示也跟着一起解锁，按钮改叫「提示位置」
    local unlock = track(W.Button(parent, "解锁提示位置", bw, 26, function()
        local d = D()
        local on = not d:IsMoving()
        if not d:SetMoving(on) then say("战斗中不能移动，脱战后再试"); return end
        if on then
            -- 大招按钮就在面板正下方：面板先让开，拖好点蓝色标题条右边的「完成」
            panel:Hide()
            say("拖动蓝色标题条移动提示；拖好点标题条右边的「完成」。")
            return
        end
        panel:Refresh()
    end))
    unlock:SetPoint("TOPLEFT", PAD, y)
    function unlock:Refresh()
        local moving = D():IsMoving()
        self:SetActive(moving)
        self:SetLabel(moving and "锁定提示位置" or "解锁提示位置")
    end
    local preview = track(W.Button(parent, "预览提示", bw, 26, function()
        if not D():SetTest(not D():IsTest()) then say("战斗中不能预览") end
        panel:Refresh()
    end))
    preview:SetPoint("LEFT", unlock, "RIGHT", 4, 0)
    function preview:Refresh()
        local on = D():IsTest()
        self:SetActive(on)
        self:SetLabel(on and "关闭提示预览" or "预览提示")
    end
    local reset = W.Button(parent, "复位提示位置", bw, 26, function()
        if not D():ResetPosition() then say("战斗中不能复位"); return end
        panel:Refresh()
    end)
    reset:SetPoint("LEFT", preview, "RIGHT", 4, 0)
    y = y - 38
    local soothe = track(W.Check(parent, "显示驱散敌人增益一排（安撫、寧神射擊、淨魔術……）",
        function() return purgeOn(D()) end,
        function(v) if not setPurge(D(), v) then say("战斗中不能切换，脱战后再试") end end))
    soothe:SetPoint("TOPLEFT", PAD, y)
    y = y - 30
    local d0 = D()
    if d0.SetNext and (d0.playerClass == "DRUID" or d0.playerClass == "PRIEST") then
        local nextChk = track(W.Check(parent, d0.playerClass == "PRIEST" and "暗影：屏幕中间显示下一步该按哪个技能（含瘋狂值条）"
            or "平衡：屏幕中间显示下一步该按哪个技能（含星能条）",
            function() return D():IsNext() end,
            function(v) D():SetNext(v) end))
        nextChk:SetPoint("TOPLEFT", PAD, y)
        y = y - 30
    end
    local hint = W.Text(parent, 12, C.dim)
    hint:SetPoint("TOPLEFT", PAD, y)
    hint:SetWidth(INNER)
    if hint.SetSpacing then hint:SetSpacing(2) end
    hint:SetText("大招／保命按钮默认贴在驱散一排上方，平衡德、暗牧的下一步提示在屏幕中间偏下。解锁后面板会先关掉，按住蓝色标题条拖动（专注目标加血按钮也一起解锁；下一步提示可在标题条上滚动滚轮调大小），拖好点标题条右边的「完成」；复位回到默认位置。")
    return y - 62
end

-- ------------------------------------------------------------
-- 面板
-- ------------------------------------------------------------
function ns:CreatePanel()
    if panel then return panel end
    panel = CreateFrame("Frame", "WPSSettingsFrame", UIParent)
    panel:SetSize(WIDTH, 100)
    panel:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    panel:SetFrameStrata("DIALOG")
    panel:SetMovable(true)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:Hide()
    panel.bg = panel:CreateTexture(nil, "BACKGROUND")
    panel.bg:SetAllPoints()
    panel.bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
    W.Edge(panel)

    -- 标题栏（可拖动）
    local head = CreateFrame("Frame", nil, panel)
    head:SetPoint("TOPLEFT"); head:SetPoint("TOPRIGHT"); head:SetHeight(44)
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function() panel:StartMoving() end)
    head:SetScript("OnDragStop", function() panel:StopMovingOrSizing() end)
    head.bg = head:CreateTexture(nil, "BACKGROUND", nil, 1)
    head.bg:SetAllPoints()
    head.bg:SetColorTexture(1, 1, 1, 0.04)
    local title = W.Text(head, 17)
    title:SetPoint("LEFT", PAD, 2)
    title:SetText("WPS 设置")
    local sub = W.Text(head, 12, C.dim)
    sub:SetPoint("LEFT", title, "RIGHT", 10, -1)
    sub:SetText(D() and "队伍框 · 地城速记 · 战斗助手" or "队伍框 · 地城速记")
    local close = W.Button(head, "×", 26, 26, function() panel:Hide() end)
    close:SetPoint("RIGHT", -10, 0)
    panel.close = close

    local y = -60
    y = buildParty(panel, y)
    y = buildTips(panel, y)
    y = buildDruid(panel, y)

    -- 底部：小地图按钮
    local foot = track(W.Check(panel, "显示小地图按钮",
        function() return not (WPSSettingsDB and WPSSettingsDB.hideMinimap) end,
        function(v)
            WPSSettingsDB.hideMinimap = not v
            if ns.UpdateMinimapButton then ns:UpdateMinimapButton() end
        end))
    foot:SetPoint("TOPLEFT", PAD, y + 4)
    local tip = W.Text(panel, 12, C.dim)
    tip:SetPoint("LEFT", foot, "RIGHT", 14, 0)
    tip:SetText("也可输入 /wps 打开")
    panel:SetHeight(-y + 30)

    function panel:Refresh()
        for _, w in ipairs(widgets) do
            if w.Refresh then w:Refresh() end
        end
    end
    panel:SetScript("OnShow", function(self) self:Refresh() end)
    if UISpecialFrames then table.insert(UISpecialFrames, "WPSSettingsFrame") end   -- Esc 关闭
    ns.panel = panel
    return panel
end

function ns:TogglePanel()
    local p = self:CreatePanel()
    if p:IsShown() then p:Hide() else p:Show() end
end
