-- WPS 设置：自绘控件（与 WPS 队伍框同一套视觉：近黑底、淡白细边、蓝色强调）
local _, ns = ...
local W = {}
ns.W = W

local WHITE = "Interface\\Buttons\\WHITE8X8"
W.WHITE = WHITE
W.COLORS = {
    panel  = { 0.055, 0.06, 0.075, 0.96 },
    edge   = { 1, 1, 1, 0.10 },
    raised = { 1, 1, 1, 0.06 },
    hover  = { 1, 1, 1, 0.12 },
    accent = { 0.24, 0.56, 1.00 },
    text   = { 0.95, 0.95, 0.96 },
    dim    = { 0.62, 0.64, 0.68 },
}
local C = W.COLORS

-- 字体：和队伍框一样的字体家族（简体 ARHei＋繁体 blei00d），队伍框没装时自己建
local FAMILY_FILES = {
    { "roman", "Fonts\\FRIZQT__.TTF" },
    { "korean", "Fonts\\2002.TTF" },
    { "simplifiedchinese", "Fonts\\ARHei.ttf" },   -- 黑体：与繁体 blei00d 同为无衬线，整体一致
    { "traditionalchinese", "Fonts\\ARHei.ttf" },   -- 0.2.0：简繁都用同一黑体，整体粗细一致（游戏按整行选成员，混用会一行粗一行细）
    { "russian", "Fonts\\FRIZQT___CYR.TTF" },
}
local families = {}
function W.Font(size, flags)
    local api = _G.WPSPartyAPI
    if api and api.FontObject then
        local obj = api.FontObject(size, flags)
        if obj then return obj end
    end
    flags = flags or ""
    local key = size .. "|" .. flags
    if families[key] ~= nil then return families[key] or nil end
    local obj
    if CreateFontFamily then
        local members = {}
        for _, m in ipairs(FAMILY_FILES) do
            members[#members + 1] = { alphabet = m[1], file = m[2], height = size, flags = flags }
        end
        local ok, fam = pcall(CreateFontFamily, ("WPSSetFont%d%s"):format(size, (flags:gsub("%W", ""))), members)
        if ok and fam then obj = fam end
    end
    families[key] = obj or false
    return obj
end

function W.Text(parent, size, color, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    local obj = W.Font(size)
    if obj then fs:SetFontObject(obj) elseif GameFontNormal then fs:SetFontObject(GameFontNormal) end
    local c = color or C.text
    fs:SetTextColor(c[1], c[2], c[3])
    fs:SetJustifyH("LEFT")
    return fs
end

local function fill(tex, c)
    tex:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
end

function W.Edge(frame, c)
    c = c or C.edge
    local t = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local tex = frame:CreateTexture(nil, "BORDER")
        fill(tex, c)
        t[side] = tex
    end
    t.TOP:SetPoint("TOPLEFT"); t.TOP:SetPoint("TOPRIGHT"); t.TOP:SetHeight(1)
    t.BOTTOM:SetPoint("BOTTOMLEFT"); t.BOTTOM:SetPoint("BOTTOMRIGHT"); t.BOTTOM:SetHeight(1)
    t.LEFT:SetPoint("TOPLEFT"); t.LEFT:SetPoint("BOTTOMLEFT"); t.LEFT:SetWidth(1)
    t.RIGHT:SetPoint("TOPRIGHT"); t.RIGHT:SetPoint("BOTTOMRIGHT"); t.RIGHT:SetWidth(1)
    return t
end

-- 扁平按钮；SetActive(true) 时用强调色（开关、分段选择用）
function W.Button(parent, label, width, height, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, height or 24)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    fill(b.bg, C.raised)
    W.Edge(b)
    b.text = W.Text(b, 13)
    b.text:SetPoint("CENTER")
    b.text:SetJustifyH("CENTER")
    b.text:SetText(label)
    b.active = false
    function b:SetActive(on)
        self.active = on and true or false
        if self.active then
            fill(self.bg, { C.accent[1], C.accent[2], C.accent[3], 0.85 })
        else
            fill(self.bg, C.raised)
        end
    end
    function b:SetLabel(text) self.text:SetText(text) end
    b:SetScript("OnEnter", function(self) if not self.active then fill(self.bg, C.hover) end end)
    b:SetScript("OnLeave", function(self) self:SetActive(self.active) end)
    b:SetScript("OnClick", function(self, ...) if onClick then onClick(self, ...) end end)
    return b
end

-- 复选框：整行可点
function W.Check(parent, label, get, set)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(200, 22)
    local box = CreateFrame("Frame", nil, row)
    box:SetSize(16, 16)
    box:SetPoint("LEFT")
    box.bg = box:CreateTexture(nil, "BACKGROUND")
    box.bg:SetAllPoints()
    fill(box.bg, C.raised)
    W.Edge(box, { 1, 1, 1, 0.25 })
    box.mark = box:CreateTexture(nil, "ARTWORK")
    box.mark:SetPoint("TOPLEFT", 3, -3)
    box.mark:SetPoint("BOTTOMRIGHT", -3, 3)
    fill(box.mark, C.accent)
    row.box = box
    row.text = W.Text(row, 13)
    row.text:SetPoint("LEFT", box, "RIGHT", 8, 0)
    row.text:SetText(label)
    row:SetWidth(24 + (row.text.GetStringWidth and row.text:GetStringWidth() or 120) + 8)
    function row:Refresh()
        self.box.mark:SetShown(get() and true or false)
    end
    row:SetScript("OnClick", function(self)
        set(not get())
        self:Refresh()
    end)
    row:Refresh()
    return row
end

-- 分段选择：options = { {value, label}, ... }
function W.Segmented(parent, options, width, get, set)
    local holder = CreateFrame("Frame", nil, parent)
    local each = math.floor((width - (#options - 1) * 4) / #options)
    holder:SetSize(width, 24)
    holder.buttons = {}
    for i, o in ipairs(options) do
        local b = W.Button(holder, o[2], each, 24, function()
            set(o[1])
            holder:Refresh()
        end)
        b:SetPoint("LEFT", (i - 1) * (each + 4), 0)
        b.value = o[1]
        holder.buttons[i] = b
    end
    function holder:Refresh()
        local v = get()
        for _, b in ipairs(self.buttons) do b:SetActive(b.value == v) end
    end
    holder:Refresh()
    return holder
end

-- 滑块：标签在左上，数值在右上，下面是轨道
function W.Slider(parent, label, minV, maxV, step, width, get, set, fmt)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(width, 38)
    holder.label = W.Text(holder, 13)
    holder.label:SetPoint("TOPLEFT")
    holder.label:SetText(label)
    holder.value = W.Text(holder, 13, C.dim)
    holder.value:SetPoint("TOPRIGHT")
    holder.value:SetJustifyH("RIGHT")

    local s = CreateFrame("Slider", nil, holder)
    s:SetOrientation("HORIZONTAL")
    s:SetPoint("BOTTOMLEFT", 0, 4)
    s:SetPoint("BOTTOMRIGHT", 0, 4)
    s:SetHeight(14)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    s:EnableMouse(true)
    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("LEFT"); track:SetPoint("RIGHT"); track:SetHeight(4)
    fill(track, { 1, 1, 1, 0.14 })
    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetSize(10, 16)
    fill(thumb, C.text)
    s:SetThumbTexture(thumb)
    local bar = s:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("LEFT", track, "LEFT")
    bar:SetHeight(4)
    fill(bar, C.accent)
    holder.slider, holder.bar = s, bar

    local function show(v)
        holder.value:SetText(fmt and fmt(v) or tostring(v))
        local frac = (v - minV) / (maxV - minV)
        bar:SetWidth(math.max(1, frac * (width - 10) + 5))   -- 停在滑块中间（滑块宽 10）
    end
    holder.updating = false
    s:SetScript("OnValueChanged", function(_, v, userInput)
        v = math.floor(v / step + 0.5) * step
        show(v)
        if holder.updating then return end
        if userInput == false then return end
        set(v)
    end)
    function holder:Refresh()
        local v = get() or minV
        self.updating = true
        s:SetValue(v)
        self.updating = false
        show(v)
    end
    holder:Refresh()
    return holder
end

function W.Section(parent, title, width)
    local h = CreateFrame("Frame", nil, parent)
    h:SetSize(width, 26)
    h.text = W.Text(h, 15, C.accent)
    h.text:SetPoint("LEFT")
    h.text:SetText(title)
    local line = h:CreateTexture(nil, "ARTWORK")
    line:SetPoint("LEFT", h.text, "RIGHT", 10, 0)
    line:SetPoint("RIGHT")
    line:SetHeight(1)
    fill(line, C.edge)
    return h
end
