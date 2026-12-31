-- CHCombatAlert 目标血条旁连击点数显示模块 (v2.10.0)
-- 特性：
-- 1. 仅对【盗贼】或【德鲁伊猎豹形态】激活，其他职业与非猫形态零性能开销
-- 2. 事件驱动（无常驻 OnUpdate 轮询），切目标 / 攒星 / 终结技 / 变形 / 姓名板进出视野瞬间响应
-- 3. 直连目标姓名板 healthBar 右侧显眼处，5 颗渐亮高对比度能量点 + 右侧大号数字（满星 5 点赤红高亮）
-- 4. 无方形 Backdrop 边框，100% 遵守 Secret Value 沙箱安全规范

local _, ns = ...

local cpFrame = nil
local dotFrames = {}
local countText = nil
local MAX_DOTS = 5

local isRogue = false
local isDruid = false
local classToken = nil
if UnitClass then
    local _, ct = UnitClass("player")
    if not ns:IsSecret(ct) then
        classToken = ct
    end
end
if classToken == "ROGUE" then
    isRogue = true
elseif classToken == "DRUID" then
    isDruid = true
end

-- 颜色阶梯：1-2 星金黄 / 3-4 星炽橙 / 5 星赤红高亮
local DOT_COLORS = {
    [1] = { 1.00, 0.86, 0.22, 1.00 },
    [2] = { 1.00, 0.78, 0.16, 1.00 },
    [3] = { 1.00, 0.58, 0.12, 1.00 },
    [4] = { 1.00, 0.40, 0.10, 1.00 },
    [5] = { 1.00, 0.20, 0.18, 1.00 },
}

local function SafeBool(fn, ...)
    if not fn then return nil end
    local ok, res = pcall(fn, ...)
    if not ok or ns:IsSecret(res) then return nil end
    return res == true
end

-- 判断德鲁伊当前是否处于【猎豹形态】（兼容 16001 / 怀旧服 / 正式服各种 API）
local function IsDruidCatForm()
    if not isDruid then return false end
    if GetShapeshiftFormID then
        local ok, fid = pcall(GetShapeshiftFormID)
        if ok and (not ns:IsSecret(fid)) and fid == 1 then -- CAT_FORM = 1
            return true
        end
    end
    if GetShapeshiftForm and GetShapeshiftFormInfo then
        local ok, idx = pcall(GetShapeshiftForm)
        if ok and (not ns:IsSecret(idx)) and type(idx) == "number" and idx > 0 then
            local ok2, icon, _, _, spellId = pcall(GetShapeshiftFormInfo, idx)
            if ok2 and (not ns:IsSecret(icon)) then
                if type(icon) == "string" and (icon:find("CatForm", 1, true) or icon:find("Cat", 1, true)) then
                    return true
                end
                if icon == 132115 then -- Ability_Druid_CatForm
                    return true
                end
            end
            if ok2 and spellId and (not ns:IsSecret(spellId)) and spellId == 768 then -- 猎豹形态
                return true
            end
            -- 怀旧服兜底：形态名称匹配
            local name = spellId and ns.GetSpellName and ns:GetSpellName(spellId) or nil
            if name and (not ns:IsSecret(name)) and type(name) == "string" then
                if name:find("猎豹", 1, true) or name:find("Cat", 1, true) then
                    return true
                end
            end
        end
    end
    return false
end

local function IsComboActive()
    if isRogue then return true end
    if isDruid then return IsDruidCatForm() end
    return false
end

-- 安全读取当前目标的连击点数（优先 GetComboPoints，兜底 UnitPower("player", 4)）
local function GetSafeComboPoints()
    if GetComboPoints then
        local ok, cp = pcall(GetComboPoints, "player", "target")
        if ok and (not ns:IsSecret(cp)) and type(cp) == "number" then
            return cp
        end
    end
    if UnitPower then
        local ok, cp = pcall(UnitPower, "player", 4) -- Enum.PowerType.ComboPoints = 4
        if ok and (not ns:IsSecret(cp)) and type(cp) == "number" then
            return cp
        end
    end
    return 0
end

-- 获取当前敌对目标的姓名板血条框架（直连 healthBar，与伤害数字同一锚点体系）
local function GetTargetHealthBarFrame()
    if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then return nil end
    local ok, pf = pcall(C_NamePlate.GetNamePlateForUnit, "target")
    if not ok or not pf or ns:IsSecret(pf) then return nil end
    local uf = pf.UnitFrame
    if uf and not ns:IsSecret(uf) then
        if uf.healthBar and not ns:IsSecret(uf.healthBar) then
            return uf.healthBar
        elseif uf.HealthBarsContainer and not ns:IsSecret(uf.HealthBarsContainer) then
            return uf.HealthBarsContainer
        end
        return uf
    end
    return pf
end

local function EnsureComboFrame()
    if cpFrame then return cpFrame end
    cpFrame = CreateFrame("Frame", "CHCombatAlert_ComboFrame", UIParent)
    cpFrame:SetFrameStrata("HIGH")
    cpFrame:SetSize(94, 22)
    cpFrame:Hide()

    local dotSize = 11
    local gap = 3
    for i = 1, MAX_DOTS do
        local bg = cpFrame:CreateTexture(nil, "BACKGROUND")
        bg:SetSize(dotSize + 2, dotSize + 2)
        bg:SetPoint("LEFT", cpFrame, "LEFT", (i - 1) * (dotSize + gap), 0)
        bg:SetColorTexture(0.04, 0.04, 0.06, 0.88)

        local fill = cpFrame:CreateTexture(nil, "ARTWORK")
        fill:SetSize(dotSize, dotSize)
        fill:SetPoint("CENTER", bg, "CENTER", 0, 0)
        fill:SetColorTexture(0.22, 0.22, 0.26, 0.55)

        dotFrames[i] = { bg = bg, fill = fill }
    end

    countText = cpFrame:CreateFontString(nil, "OVERLAY")
    countText:SetFont((ns.db and ns.db.fontFace) or STANDARD_TEXT_FONT, 20, "OUTLINE")
    countText:SetPoint("LEFT", dotFrames[MAX_DOTS].bg, "RIGHT", 6, 0)
    countText:SetJustifyH("LEFT")
    countText:SetJustifyV("MIDDLE")
    countText:SetText("")

    return cpFrame
end

function ns:UpdateComboPoints()
    if not cpFrame and not (isRogue or isDruid) then return end
    local frame = EnsureComboFrame()

    if not ns.db or not ns.db.enabled or ns.db.showComboPoints == false then
        frame:Hide()
        return
    end
    if not IsComboActive() then
        frame:Hide()
        return
    end
    if SafeBool(UnitExists, "target") ~= true
        or SafeBool(UnitCanAttack, "player", "target") == false
        or SafeBool(UnitIsDead, "target") == true
    then
        frame:Hide()
        return
    end

    local cp = GetSafeComboPoints()
    if not cp or cp <= 0 then
        frame:Hide()
        return
    end

    local bar = GetTargetHealthBarFrame()
    if not bar then
        frame:Hide()
        return
    end

    local gs = (ns.db.globalScale or 1.0)
    local scale = math.max(0.75, math.min(1.50, gs))
    if frame.SetScale then
        frame:SetScale(scale)
    end

    local activeIdx = math.min(MAX_DOTS, math.max(1, cp))
    local col = DOT_COLORS[activeIdx] or DOT_COLORS[5]
    for i = 1, MAX_DOTS do
        local d = dotFrames[i]
        if i <= cp then
            local dc = DOT_COLORS[i] or col
            d.fill:SetColorTexture(dc[1], dc[2], dc[3], 1.00)
            d.bg:SetColorTexture(0.05, 0.05, 0.08, 0.96)
        else
            d.fill:SetColorTexture(0.20, 0.20, 0.24, 0.45)
            d.bg:SetColorTexture(0.04, 0.04, 0.06, 0.72)
        end
    end

    local fontSize = (cp >= 5) and 24 or 19
    countText:SetFont((ns.db and ns.db.fontFace) or STANDARD_TEXT_FONT, fontSize, "OUTLINE")
    countText:SetTextColor(col[1], col[2], col[3], 1.00)
    countText:SetText(tostring(cp))

    frame:ClearAllPoints()
    -- 向右留出 28px 间距，避开怪物血条右侧的等级圆框（如 [55]），清爽显眼不遮挡！
    frame:SetPoint("LEFT", bar, "RIGHT", 28, 0)
    frame:Show()
end

-- 仅盗贼与德鲁伊注册事件，其他职业零后台开销
if isRogue or isDruid then
    local evFrame = CreateFrame("Frame", "CHCombatAlert_ComboEventFrame")
    local function SafeReg(ev)
        pcall(evFrame.RegisterEvent, evFrame, ev)
    end
    SafeReg("PLAYER_LOGIN")
    SafeReg("PLAYER_ENTERING_WORLD")
    SafeReg("PLAYER_TARGET_CHANGED")
    SafeReg("PLAYER_REGEN_ENABLED")
    SafeReg("UNIT_POWER_UPDATE")
    SafeReg("UNIT_POWER_FREQUENT")
    SafeReg("UNIT_COMBO_POINTS")
    SafeReg("NAME_PLATE_UNIT_ADDED")
    SafeReg("NAME_PLATE_UNIT_REMOVED")
    if isDruid then
        SafeReg("UPDATE_SHAPESHIFT_FORM")
    end

    evFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" or event == "UNIT_COMBO_POINTS" then
            if ns:IsSecret(arg1) or arg1 ~= "player" then return end
        end
        ns:UpdateComboPoints()
    end)
end
