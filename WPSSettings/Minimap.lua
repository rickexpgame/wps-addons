-- WPS 设置：小地图按钮、/wps、游戏「选项 → 插件」入口
local _, ns = ...
local W = ns.W

local ICON = "Interface\\Icons\\INV_Misc_Gear_01"
local DEFAULT_ANGLE = 210
local button

local function db() return WPSSettingsDB end

function ns:PlaceMinimapButton()
    if not button then return end
    local angle = math.rad(db().angle or DEFAULT_ANGLE)
    local radius = (Minimap:GetWidth() / 2) + 6
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

function ns:UpdateMinimapButton()
    if not button then return end
    if db().hideMinimap then button:Hide() else button:Show() end
end

function ns:CreateMinimapButton()
    if button or not Minimap then return button end
    button = CreateFrame("Button", "WPSSettingsMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("AnyUp")
    button:RegisterForDrag("LeftButton")
    -- 和一般插件的小地图按钮同样的圆框
    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetPoint("TOPLEFT", 7, -5)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetTexture(ICON)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetPoint("TOPLEFT", 7, -6)
    button.icon = icon
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    button:SetScript("OnClick", function() ns:TogglePanel() end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("WPS 设置")
        GameTooltip:AddLine("点击：打开／关闭设置", 1, 1, 1)
        GameTooltip:AddLine("拖动：沿小地图边缘移动", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            cx, cy = cx / scale, cy / scale
            local atan2 = math.atan2 or math.atan
            db().angle = math.deg(atan2(cy - my, cx - mx))
            ns:PlaceMinimapButton()
        end)
    end)
    button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    ns.minimapButton = button
    ns:PlaceMinimapButton()
    ns:UpdateMinimapButton()
    return button
end

-- 游戏「选项 → 插件」里也放一个入口
function ns:RegisterBlizzardSettings()
    if self.settingsCategory or not (Settings and Settings.RegisterCanvasLayoutCategory) then return end
    local canvas = CreateFrame("Frame")
    local title = W.Text(canvas, 17)
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("WPS 设置")
    local desc = W.Text(canvas, 13, W.COLORS.dim)
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    desc:SetText("队伍框和地城速记的设置在独立面板里。")
    local open = W.Button(canvas, "打开 WPS 设置", 160, 28, function()
        if SettingsPanel and SettingsPanel.Hide then pcall(SettingsPanel.Hide, SettingsPanel) end
        ns:TogglePanel()
    end)
    open:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -14)
    local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, canvas, "WPS 设置")
    if ok and cat then
        pcall(Settings.RegisterAddOnCategory, cat)
        self.settingsCategory = cat
    end
end

SLASH_WPSSETTINGS1 = "/wps"
SlashCmdList.WPSSETTINGS = function() ns:TogglePanel() end

local events = CreateFrame("Frame")
ns.events = events
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == "WPSSettings" then
        WPSSettingsDB = WPSSettingsDB or {}
        if WPSSettingsDB.angle == nil then WPSSettingsDB.angle = DEFAULT_ANGLE end
    elseif event == "PLAYER_LOGIN" then
        WPSSettingsDB = WPSSettingsDB or {}
        ns:CreateMinimapButton()
        pcall(ns.RegisterBlizzardSettings, ns)
    end
end)
