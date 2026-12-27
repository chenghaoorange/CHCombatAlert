-- CHCombatAlert 小地图快捷按钮
-- 左键：打开设置面板  |  右键：解锁/锁定轨道拖动  |  Shift+左键：显示/隐藏战斗信息流

local _, ns = ...

local btn

local function UpdatePosition()
    if not btn or not ns.db or not ns.db.minimap then return end
    local angle = math.rad(ns.db.minimap.angle or 225)
    local radius = 80
    local x = math.cos(angle) * radius
    local y = math.sin(angle) * radius
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function ns:InitMinimapButton()
    if btn or not Minimap then return end

    btn = CreateFrame("Button", "CHCombatAlert_MinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetPoint("CENTER", 0, 1)
    bg:SetColorTexture(0.08, 0.08, 0.11, 0.92)

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER", 0, 1)
    icon:SetTexture("Interface\\Icons\\Spell_Fire_FireBall02")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            if not Minimap or not Minimap.GetCenter or not GetCursorPosition then return end
            local mx, my = Minimap:GetCenter()
            local px, py = GetCursorPosition()
            local scale = (Minimap.GetEffectiveScale and Minimap:GetEffectiveScale()) or 1
            if not (mx and my and px and py and scale and scale > 0) then return end
            if ns:IsSecret(mx) or ns:IsSecret(my) or ns:IsSecret(px) or ns:IsSecret(py) or ns:IsSecret(scale) then return end
            px, py = px / scale, py / scale
            local angle = math.deg(math.atan2(py - my, px - mx))
            if ns.db and ns.db.minimap then
                ns.db.minimap.angle = angle
            end
            UpdatePosition()
        end)
    end)

    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    btn:SetScript("OnClick", function(_, mouseBtn)
        if mouseBtn == "RightButton" then
            local unlocked = not ns:AreTracksUnlocked()
            ns:SetTracksUnlocked(unlocked)
            if ns.RefreshOptions then ns:RefreshOptions() end
            ns:Print(unlocked and "已解锁轨道，直接拖动屏幕上的彩色方框即可调整位置。" or "已锁定轨道位置。")
        elseif IsShiftKeyDown and IsShiftKeyDown() then
            if ns.ToggleFeed then ns:ToggleFeed() end
        else
            if ns.ToggleOptions then ns:ToggleOptions() end
        end
    end)

    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("|cFFFFD100CH 战斗文字|r v" .. ns.version)
        GameTooltip:AddLine("左键：打开中文设置面板", 1, 1, 1)
        GameTooltip:AddLine("右键：解锁 / 锁定轨道拖动", 1, 1, 1)
        GameTooltip:AddLine("Shift + 左键：显示 / 隐藏战斗信息流", 1, 1, 1)
        GameTooltip:AddLine("拖动：移动小地图按钮位置", 0.72, 0.72, 0.78)
        GameTooltip:Show()
    end)

    btn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    ns:UpdateMinimapButton()
end

function ns:UpdateMinimapButton()
    if not btn or not ns.db or not ns.db.minimap then return end
    UpdatePosition()
    if ns.db.minimap.show then
        btn:Show()
    else
        btn:Hide()
    end
end
