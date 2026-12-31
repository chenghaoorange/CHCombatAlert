-- CHCombatAlert 全中文多标签设置面板与斜杠命令 (v2.5.0)
-- 吸收 NameplateSCT / ClassicFCT / MSBT 交互体验：
-- 1. 面板内嵌【实时动态预览舞台（Live Preview）】，调整轨迹、暴击特效、字号、描边即改即看
-- 2. 点击“屏幕实景演示”时设置窗口自动半透明避让 1.8 秒，绝不遮挡屏幕中央跳字
-- 3. 四大清晰标签页：外观与动效 | 提醒功能 | 收益与分层 | 战斗信息流

local _, ns = ...

local panel
local tabButtons = {}
local tabPages = {}
local activeTab = 1
local controls = {}

-- 提前注册唯一统一斜杠命令 /chct
SLASH_CHCT1 = "/chct"
SlashCmdList["CHCT"] = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "lock" or msg == "unlock" or msg == "move" then
        local unlocked = not ns:AreTracksUnlocked()
        ns:SetTracksUnlocked(unlocked)
        if ns.RefreshOptions then ns:RefreshOptions() end
        ns:Print(unlocked and "已解锁轨道：拖动调整位置，滚轮微调2px，右键一键水平居中。" or "已锁定轨道位置。")
    elseif msg == "test" then
        ns:RunTestDemo()
    elseif msg == "feed" then
        if ns.ToggleFeed then ns:ToggleFeed() end
    elseif msg == "reset" then
        ns:ResetDB()
        if ns.RefreshOptions then ns:RefreshOptions() end
        ns:Print("已恢复默认设置。")
    elseif msg == "debug" then
        ns.debugLog = not ns.debugLog
        ns:Print(ns.debugLog and "已开启战斗事件诊断日志（打怪时查看聊天框）。再次输入 /chct debug 关闭。" or "已关闭战斗事件诊断日志。")
    elseif msg == "compact" or msg == "balanced" or msg == "large" then
        ns:ApplyPreset(msg)
        if ns.RefreshOptions then ns:RefreshOptions() end
        ns:RunTestDemo()
    elseif msg:match("^scale%s+([%d%.]+)%%?$") then
        local num = tonumber(msg:match("^scale%s+([%d%.]+)%%?$"))
        if num and ns.db then
            local gs = (num > 3.0) and (num / 100.0) or num
            gs = math.max(0.50, math.min(2.00, math.floor(gs * 20 + 0.5) / 20))
            ns.db.globalScale = gs
            if ns.RefreshOptions then ns:RefreshOptions() end
            ns:Print(string.format("已将整体大小缩放设为 %d%%（等效字号 %dpx）。", math.floor(gs * 100 + 0.5), math.floor(ns:GetEffectiveFontSize() + 0.5)))
            ns:RunTestDemo()
        end
    else
        ns:ToggleOptions()
    end
end

local function GetDBPath(path)
    local t = ns.db
    if not t then return nil end
    local parts = {}
    for p in path:gmatch("[^%.]+") do table.insert(parts, p) end
    for i = 1, #parts - 1 do
        if type(t[parts[i]]) ~= "table" then return nil end
        t = t[parts[i]]
    end
    return t[parts[#parts]]
end

local function SetDBPath(path, val)
    if not ns.db then return end
    local t = ns.db
    local parts = {}
    for p in path:gmatch("[^%.]+") do table.insert(parts, p) end
    for i = 1, #parts - 1 do
        if type(t[parts[i]]) ~= "table" then t[parts[i]] = {} end
        t = t[parts[i]]
    end
    t[parts[#parts]] = val
end

local function CreateCheck(parent, label, path, x, y, onChange)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    cb:SetSize(23, 23)
    local text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", cb, "RIGHT", 3, 0)
    text:SetText(label)
    cb:SetScript("OnClick", function(self)
        local checked = self:GetChecked() and true or false
        SetDBPath(path, checked)
        if onChange then onChange(checked) end
    end)
    controls["check:" .. path] = cb
    return cb
end

local function CreateSlider(parent, label, path, minVal, maxVal, step, x, y, width, fmt, onChange)
    local slider = CreateFrame("Slider", nil, parent, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    slider:SetWidth(width or 210)
    slider:SetMinMaxValues(minVal, maxVal)
    slider:SetValueStep(step)
    slider:SetObeyStepOnDrag(true)

    local title = slider:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("BOTTOMLEFT", slider, "TOPLEFT", 0, 4)
    title:SetText(label)

    local valText = slider:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    valText:SetPoint("BOTTOMRIGHT", slider, "TOPRIGHT", 0, 4)

    if slider.Low then slider.Low:SetText("") end
    if slider.High then slider.High:SetText("") end
    if slider.Text then slider.Text:SetText("") end

    slider:SetScript("OnValueChanged", function(_, value)
        if step >= 1 then
            value = math.floor(value + 0.5)
        else
            value = math.floor(value * 100 + 0.5) / 100
        end
        SetDBPath(path, value)
        valText:SetText(fmt and fmt(value) or tostring(value))
        if onChange then onChange(value) end
    end)

    slider.valText = valText
    slider.fmt = fmt
    controls["slider:" .. path] = slider
    return slider
end

local function CreateStyledButton(parent, text, width, height, onClick, tooltipTitle, tooltipDesc)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(width, height)
    btn:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    btn:SetBackdropColor(0.13, 0.13, 0.18, 0.95)
    btn:SetBackdropBorderColor(0.36, 0.36, 0.44, 0.9)

    local label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("CENTER")
    label:SetText(text)
    btn.label = label

    btn:SetScript("OnEnter", function(self)
        self:SetBackdropColor(0.22, 0.22, 0.29, 0.98)
        if tooltipTitle then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(tooltipTitle, 1, 0.82, 0.12)
            if tooltipDesc then
                GameTooltip:AddLine(tooltipDesc, 0.9, 0.9, 0.95, true)
            end
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetBackdropColor(0.13, 0.13, 0.18, 0.95)
        if tooltipTitle then GameTooltip:Hide() end
    end)
    btn:SetScript("OnClick", onClick)
    return btn
end

local function HighlightGroup(btnMap, activeKey)
    if not btnMap then return end
    for k, btn in pairs(btnMap) do
        if k == activeKey then
            btn:SetBackdropBorderColor(1.00, 0.82, 0.12, 1.0)
            btn.label:SetTextColor(1.00, 0.82, 0.12)
        else
            btn:SetBackdropBorderColor(0.34, 0.34, 0.42, 0.85)
            btn.label:SetTextColor(0.88, 0.88, 0.92)
        end
    end
end

local function SelectTab(idx)
    activeTab = idx
    for i, page in ipairs(tabPages) do
        if i == idx then
            page:Show()
            tabButtons[i]:SetBackdropBorderColor(1.00, 0.82, 0.12, 1.0)
            tabButtons[i].label:SetTextColor(1.00, 0.82, 0.12)
        else
            page:Hide()
            tabButtons[i]:SetBackdropBorderColor(0.32, 0.32, 0.40, 0.85)
            tabButtons[i].label:SetTextColor(0.82, 0.82, 0.88)
        end
    end
end

function ns:RefreshOptions()
    if not panel or not ns.db then return end
    for id, ctrl in pairs(controls) do
        if id:sub(1, 6) == "check:" then
            local path = id:sub(7)
            ctrl:SetChecked(GetDBPath(path) and true or false)
        elseif id:sub(1, 7) == "slider:" then
            local path = id:sub(8)
            local val = GetDBPath(path) or 0
            ctrl:SetValue(val)
            if ctrl.valText then
                ctrl.valText:SetText(ctrl.fmt and ctrl.fmt(val) or tostring(val))
            end
        end
    end

    HighlightGroup(panel.presetButtons, ns.db.preset)
    HighlightGroup(panel.motionButtons, ns.db.motionStyle or "fountain")
    HighlightGroup(panel.critButtons,   ns.db.critStyle or "sticky")
    HighlightGroup(panel.outlineButtons, ns.db.outlineMode or "NONE")
    HighlightGroup(panel.iconSideButtons, ns.db.iconSide or "LEFT")
    HighlightGroup(panel.fmtButtons,    ns.db.numberFormat or "short")

    if panel.lockBtn then
        panel.lockBtn:SetText(ns:AreTracksUnlocked() and "锁定轨道位置" or "解锁拖动轨道")
    end
end

function ns:InitOptions()
    if panel then return end

    panel = CreateFrame("Frame", "CHCombatAlert_OptionsFrame", UIParent, "BackdropTemplate")
    panel:SetSize(536, 638)
    panel:SetPoint("CENTER", UIParent, "CENTER", -180, 10)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:Hide()

    panel:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
        insets   = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    panel:SetBackdropColor(0.07, 0.07, 0.10, 0.96)
    panel:SetBackdropBorderColor(0.88, 0.72, 0.20, 0.88)

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -14)
    title:SetText("|cFFFFD100CH 战斗文字|r  |cFF9999A8v" .. ns.version .. "|r")

    local subTitle = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subTitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
    subTitle:SetTextColor(0.70, 0.72, 0.80)
    subTitle:SetText("多轨迹动效 · 实时预览 · 职业触发与斩杀提醒 · 带图标与DPS信息流")

    local closeBtn = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -6, -6)
    closeBtn:SetScript("OnClick", function() panel:Hide() end)

    -- 4 个主标签页
    local tabNames = { "外观与动效", "提醒功能", "收益与分层", "战斗信息流" }
    for i, name in ipairs(tabNames) do
        local tb = CreateStyledButton(panel, name, 120, 26, function() SelectTab(i) end)
        tb:SetPoint("TOPLEFT", panel, "TOPLEFT", 16 + (i - 1) * 128, -54)
        tabButtons[i] = tb

        local page = CreateFrame("Frame", nil, panel)
        page:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -88)
        page:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -16, 62)
        page:Hide()
        tabPages[i] = page
    end

    -- ==================== 第 1 页：外观与动效 ====================
    local p1 = tabPages[1]

    -- 右上角：实时动态预览舞台（Live Preview Stage）
    local previewStage = CreateFrame("Frame", nil, p1, "BackdropTemplate")
    previewStage:SetSize(196, 110)
    previewStage:SetPoint("TOPRIGHT", p1, "TOPRIGHT", -2, -2)
    if previewStage.SetClipsChildren then
        pcall(previewStage.SetClipsChildren, previewStage, true)
    end
    previewStage:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    previewStage:SetBackdropColor(0.03, 0.03, 0.05, 0.95)
    previewStage:SetBackdropBorderColor(0.85, 0.68, 0.18, 0.65)

    local pvLabel = previewStage:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pvLabel:SetPoint("TOPLEFT", previewStage, "TOPLEFT", 7, -5)
    pvLabel:SetText("|cFFFFD100实时预览|r")
    pvLabel:SetAlpha(0.75)

    local barBg = previewStage:CreateTexture(nil, "BACKGROUND")
    barBg:SetSize(84, 7)
    barBg:SetPoint("BOTTOM", previewStage, "BOTTOM", 0, 14)
    barBg:SetColorTexture(0.78, 0.18, 0.16, 0.75)

    if ns.AttachLivePreview then
        ns:AttachLivePreview(previewStage)
    end

    -- 左上角：3 种尺寸预设 + ★ 整体大小缩放总进度条（紧邻右侧实时预览，边拉边看！）
    local ph = p1:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ph:SetPoint("TOPLEFT", 4, -4)
    ph:SetText("尺寸预设")

    panel.presetButtons = {}
    for idx, key in ipairs({ "compact", "balanced", "large" }) do
        local info = ns.Presets[key]
        local btn = CreateStyledButton(p1, info.name, 94, 24, function()
            ns:ApplyPreset(key)
            ns:RefreshOptions()
            ns:Print(string.format("已应用预设：【%s】（字号 %dpx · 整体缩放 100%%）", info.name, ns.db.fontSize or 42))
        end, "预设：" .. info.name, info.desc)
        btn:SetPoint("TOPLEFT", 4 + (idx - 1) * 100, -22)
        panel.presetButtons[key] = btn
    end

    local function FormatGlobalScale(v)
        local eff = math.floor(((ns.db and ns.db.fontSize) or 42) * (v or 1.0) + 0.5)
        return string.format("|cFFFFD100%d%%|r (%dpx)", math.floor((v or 1.0) * 100 + 0.5), eff)
    end

    local gsSlider = CreateSlider(
        p1,
        "|cFFFFD100★ 整体大小缩放|r（字号/图标/间距）",
        "globalScale",
        0.50, 2.00, 0.05,
        6, -74, 286,
        FormatGlobalScale
    )

    -- 运动轨迹 4 选 1（预览窗正下方，单排 4 列全宽对称展开）
    local mh = p1:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    mh:SetPoint("TOPLEFT", 4, -120)
    mh:SetText("运动轨迹")

    panel.motionButtons = {}
    for idx, m in ipairs(ns.MotionStyles) do
        local btn = CreateStyledButton(p1, m.label, 118, 23, function()
            ns.db.motionStyle = m.key
            ns:RefreshOptions()
        end, m.label, m.desc)
        btn:SetPoint("TOPLEFT", 4 + (idx - 1) * 126, -137)
        panel.motionButtons[m.key] = btn
    end

    -- 暴击特效 3 选 1 + 描边与图标位置
    local ch = p1:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ch:SetPoint("TOPLEFT", 4, -168)
    ch:SetText("暴击特效与图标描边")

    panel.critButtons = {}
    for idx, c in ipairs(ns.CritStyles) do
        local btn = CreateStyledButton(p1, c.label, 86, 23, function()
            ns.db.critStyle = c.key
            ns:RefreshOptions()
        end, c.label, c.desc)
        btn:SetPoint("TOPLEFT", 4 + (idx - 1) * 91, -185)
        panel.critButtons[c.key] = btn
    end

    panel.outlineButtons = {}
    local outlines = {
        { key = "OUTLINE",      label = "细描边" },
        { key = "THICKOUTLINE", label = "粗描边" },
        { key = "NONE",         label = "无描边" },
    }
    for idx, o in ipairs(outlines) do
        local btn = CreateStyledButton(p1, o.label, 68, 23, function()
            ns.db.outlineMode = o.key
            ns.db.useOutline = (o.key ~= "NONE")
            ns:RefreshOptions()
        end)
        btn:SetPoint("TOPLEFT", 286 + (idx - 1) * 72, -185)
        panel.outlineButtons[o.key] = btn
    end

    -- 核心开关区（3 列整齐排布）
    CreateCheck(p1, "启用插件",         "enabled",          4,   -216, function() if ns.ApplyBlizzardSCT then ns:ApplyBlizzardSCT(false) end end)
    CreateCheck(p1, "替换暴雪浮动文字", "replaceBlizzard",  174, -216, function() if ns.ApplyBlizzardSCT then ns:ApplyBlizzardSCT(false) end end)
    CreateCheck(p1, "显示法术图标",     "showIcons",        348, -216)

    CreateCheck(p1, "法术系别配色",     "showSchoolColors", 4,   -241)
    CreateCheck(p1, "尽量过滤队友伤害", "filterOthers",     174, -241)
    CreateCheck(p1, "副目标锚定姓名板", "plateAnchor",      348, -241)

    CreateCheck(p1, "未命中/躲闪/招架", "showMisses",       4,   -266)
    CreateCheck(p1, "暴击附加感叹号(!)", "critMark",        174, -266)
    CreateCheck(p1, "显示小地图按钮",   "minimap.show",     348, -266, function() if ns.UpdateMinimapButton then ns:UpdateMinimapButton() end end)

    CreateCheck(p1, "血条旁连击点数(贼/猫)", "showComboPoints", 4, -290, function() if ns.UpdateComboPoints then ns:UpdateComboPoints() end end)

    -- 6 个精细分项滑块
    CreateSlider(p1, "基础字号",   "fontSize",    16,  56,  1,    8,   -312, 224, function(v) return v .. " px" end, function()
        if gsSlider and gsSlider.valText then
            gsSlider.valText:SetText(FormatGlobalScale((ns.db and ns.db.globalScale) or 1.0))
        end
    end)
    CreateSlider(p1, "暴击放大",   "critScale",   1.1, 1.9, 0.05, 268, -312, 224, function(v) return string.format("%.2fx", v) end)

    CreateSlider(p1, "图标比例",   "iconScale",   0.6, 1.3, 0.05, 8,   -358, 224, function(v) return string.format("%.2fx", v) end)
    CreateSlider(p1, "行间防重叠", "lineSpacing", 20,  64,  1,    268, -358, 224, function(v) return v .. " px" end)

    CreateSlider(p1, "滚动速度",   "scrollSpeed", 0.5, 2.0, 0.05, 8,   -404, 224, function(v) return string.format("%.2fx", v) end)
    CreateSlider(p1, "停留时长",   "duration",    0.8, 3.0, 0.05, 268, -404, 224, function(v) return string.format("%.2f 秒", v) end)

    CreateSlider(p1, "最高弹出位置", "maxPopupPct",  45,  85,  1,    8,   -450, 224, function(v) return v .. "% 屏高" end, function()
        if ns.UpdateCeilingPosition then ns:UpdateCeilingPosition() end
    end)
    CreateSlider(p1, "飘字上升高度", "scrollHeight", 90,  260, 4,    268, -450, 224, function(v) return v .. " px" end)

    -- ==================== 第 2 页：提醒功能 ====================
    local p2 = tabPages[2]
    local aHeader = p2:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    aHeader:SetPoint("TOPLEFT", 4, -4)
    aHeader:SetText("实战状态与触发提醒（支持全职业核心被动 Buff 监控）")

    CreateCheck(p2, "开启提醒总开关",       "alert.all",            4,   -30)
    CreateCheck(p2, "进入 / 离开战斗",      "alert.combat",         176, -30)
    CreateCheck(p2, "脱战时长+DPS小结",     "alert.summary",        346, -30)

    CreateCheck(p2, "打断成功提醒",         "alert.interrupts",     4,   -60)
    CreateCheck(p2, "受控警告 (CC)",        "alert.cc",             176, -60)
    CreateCheck(p2, "受控提示音",           "alert.ccSound",        346, -60)

    CreateCheck(p2, "技能与Buff触发(Proc)", "alert.procs",          4,   -90)
    CreateCheck(p2, "触发提示音",           "alert.procSound",      176, -90)
    CreateCheck(p2, "长CD技能就绪提醒",     "alert.ready",          346, -90)

    CreateCheck(p2, "低血量警告",           "alert.lowHealth",      4,   -120)
    CreateCheck(p2, "低血量提示音",         "alert.lowHealthSound", 176, -120)
    CreateCheck(p2, "低蓝量警告 (法系)",    "alert.lowMana",        346, -120)

    CreateCheck(p2, "目标斩杀线提醒(≤20%)", "alert.execute",        4,   -150)
    CreateCheck(p2, "目标击杀反馈",         "alert.kills",          176, -150)
    CreateCheck(p2, "显示宠物伤害",         "showPetDamage",        346, -150)

    CreateSlider(p2, "技能就绪最小 CD", "alert.readyMin",     5,  120, 5, 8,   -206, 224, function(v) return v .. " 秒" end)
    CreateSlider(p2, "低血量警告阈值",  "alert.lowHealthPct", 10, 60,  5, 268, -206, 224, function(v) return v .. "%" end)
    CreateSlider(p2, "低蓝量警告阈值",  "alert.lowManaPct",   5,  50,  5, 8,   -258, 224, function(v) return v .. "%" end)

    local aTip = p2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    aTip:SetPoint("TOPLEFT", 8, -304)
    aTip:SetTextColor(0.68, 0.70, 0.78)
    aTip:SetJustifyH("LEFT")
    aTip:SetText("提示：\n• 被动触发已内置节能施法、夜幕、炽热连击、寒冰指、漩涡武器、自然赐福、血涌等监控。\n• 解锁轨道后，可在轨道框上使用【鼠标滚轮】2px微调，或【右键】一键水平居中(X=0)。")

    -- ==================== 第 3 页：收益与分层 ====================
    local p3 = tabPages[3]
    local gHeader = p3:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    gHeader:SetPoint("TOPLEFT", 4, -4)
    gHeader:SetText("收益信息提示（显示在右下方【收益信息轨道】）")

    CreateCheck(p3, "经验值获取",   "gain.xp",    4,   -30)
    CreateCheck(p3, "金币收入",     "gain.money", 176, -30)
    CreateCheck(p3, "荣誉击杀收益", "gain.honor", 346, -30)

    CreateCheck(p3, "声望变化",     "gain.rep",   4,   -60)
    CreateCheck(p3, "技能等级提升", "gain.skill", 176, -60)
    CreateCheck(p3, "物品拾取提示", "gain.loot",  346, -60)

    local fHeader = p3:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fHeader:SetPoint("TOPLEFT", 4, -104)
    fHeader:SetText("数字格式与图标位置（原生支持实时战斗 Secret 数值格式化）")

    panel.fmtButtons = {}
    local fmts = {
        { key = "plain", label = "原始 (2412)" },
        { key = "comma", label = "千分位 (2,412)" },
        { key = "short", label = "缩写 (2.4K / 万)" },
    }
    for idx, info in ipairs(fmts) do
        local btn = CreateStyledButton(p3, info.label, 154, 28, function()
            ns.db.numberFormat = info.key
            ns:RefreshOptions()
        end)
        btn:SetPoint("TOPLEFT", 4 + (idx - 1) * 166, -128)
        panel.fmtButtons[info.key] = btn
    end

    panel.iconSideButtons = {}
    local sides = {
        { key = "LEFT",  label = "法术图标在左侧" },
        { key = "RIGHT", label = "法术图标在右侧" },
    }
    for idx, s in ipairs(sides) do
        local btn = CreateStyledButton(p3, s.label, 154, 28, function()
            ns.db.iconSide = s.key
            ns:RefreshOptions()
        end)
        btn:SetPoint("TOPLEFT", 4 + (idx - 1) * 166, -168)
        panel.iconSideButtons[s.key] = btn
    end

    CreateSlider(p3, "总体不透明度",   "alpha",          0.3, 1.0, 0.05, 8,   -234, 224, function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end)
    CreateSlider(p3, "副目标不透明度", "offTargetAlpha", 0.3, 1.0, 0.05, 268, -234, 224, function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end)

    local fTip = p3:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fTip:SetPoint("TOPLEFT", 8, -284)
    fTip:SetTextColor(0.68, 0.70, 0.78)
    fTip:SetText("说明：主目标始终保持 100% 饱满清晰与大图标；降低副目标不透明度可在多目标 AoE 时\n进一步突出你的当前主目标，画面更干净。")

    -- ==================== 第 4 页：战斗信息流 ====================
    local p4 = tabPages[4]
    local cHeader = p4:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    cHeader:SetPoint("TOPLEFT", 4, -4)
    cHeader:SetText("战斗信息流窗口（自带法术小图标、真实伤害数字与实时 DPS 状态栏）")

    CreateCheck(p4, "显示战斗信息流", "feed.show",     4,   -30, function() if ns.UpdateFeedAppearance then ns:UpdateFeedAppearance() end end)
    CreateCheck(p4, "锁定窗口拖动",   "feed.locked",   176, -30)
    CreateCheck(p4, "显示时间戳",     "feed.showTime", 346, -30)
    CreateCheck(p4, "显示实时总伤/DPS", "feed.showDPS", 4,  -60, function() if ns.UpdateFeedAppearance then ns:UpdateFeedAppearance() end end)

    CreateSlider(p4, "窗口宽度",   "feed.width",   240, 480, 10,   8,   -116, 224, function(v) return v .. " px" end, function() if ns.UpdateFeedAppearance then ns:UpdateFeedAppearance() end end)
    CreateSlider(p4, "窗口高度",   "feed.height",  150, 400, 10,   268, -116, 224, function(v) return v .. " px" end, function() if ns.UpdateFeedAppearance then ns:UpdateFeedAppearance() end end)
    CreateSlider(p4, "背景透明度", "feed.opacity", 0.2, 1.0, 0.05, 8,   -168, 224, function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end, function() if ns.UpdateFeedAppearance then ns:UpdateFeedAppearance() end end)

    local openFeedBtn = CreateFrame("Button", nil, p4, "UIPanelButtonTemplate")
    openFeedBtn:SetSize(172, 28)
    openFeedBtn:SetPoint("TOPLEFT", 8, -218)
    openFeedBtn:SetText("切换显示战斗信息流")
    openFeedBtn:SetScript("OnClick", function()
        if ns.ToggleFeed then ns:ToggleFeed() end
    end)

    -- ==================== 底部全局操作栏 ====================
    local lockBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    lockBtn:SetSize(154, 26)
    lockBtn:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 18, 24)
    lockBtn:SetText("解锁拖动轨道")
    lockBtn:SetScript("OnClick", function()
        local unlocked = not ns:AreTracksUnlocked()
        ns:SetTracksUnlocked(unlocked)
        ns:RefreshOptions()
        ns:Print(unlocked and "已解锁轨道：左键拖动，滚轮微调2px，右键水平居中(X=0)，Shift+右键重置。" or "已锁定轨道位置。")
    end)
    panel.lockBtn = lockBtn

    local fadeBackTimer = 0
    local testBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    testBtn:SetSize(154, 26)
    testBtn:SetPoint("LEFT", lockBtn, "RIGHT", 19, 0)
    testBtn:SetText("屏幕实景演示")
    testBtn:SetScript("OnClick", function()
        ns:RunTestDemo()
        -- 贴心交互：实景演示时面板自动临时半透明避让 1.8 秒，不挡屏幕中央效果！
        panel:SetAlpha(0.22)
        fadeBackTimer = fadeBackTimer + 1
        local token = fadeBackTimer
        if C_Timer and C_Timer.After then
            C_Timer.After(1.85, function()
                if panel and fadeBackTimer == token then
                    panel:SetAlpha(1.0)
                end
            end)
        end
    end)

    local resetBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    resetBtn:SetSize(154, 26)
    resetBtn:SetPoint("LEFT", testBtn, "RIGHT", 19, 0)
    resetBtn:SetText("恢复默认设置")
    resetBtn:SetScript("OnClick", function()
        ns:ResetDB()
        ns:RefreshOptions()
        ns:Print("已恢复默认设置。")
    end)

    local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    footer:SetPoint("BOTTOM", panel, "BOTTOM", 0, 7)
    footer:SetTextColor(0.60, 0.62, 0.70)
    footer:SetText("命令：/chct 设置  ·  /chct lock 解锁轨道  ·  /chct test 实景演示  ·  /chct feed 信息流")

    table.insert(UISpecialFrames, "CHCombatAlert_OptionsFrame")
    SelectTab(1)

    pcall(function()
        if Settings and Settings.RegisterCanvasLayoutCategory then
            local stub = CreateFrame("Frame")
            local tip = stub:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
            tip:SetPoint("TOPLEFT", 16, -16)
            tip:SetText("|cFFFFD100CH 战斗文字 / CH Combat Text (CHCT) v" .. ns.version .. "|r")
            local openBtn = CreateFrame("Button", nil, stub, "UIPanelButtonTemplate")
            openBtn:SetSize(180, 32)
            openBtn:SetPoint("TOPLEFT", tip, "BOTTOMLEFT", 0, -16)
            openBtn:SetText("打开设置面板 (/chct)")
            openBtn:SetScript("OnClick", function() ns:ToggleOptions() end)
            local category = Settings.RegisterCanvasLayoutCategory(stub, "CH 战斗文字 (CHCT)")
            Settings.RegisterAddOnCategory(category)
        elseif InterfaceOptions_AddCategory then
            local stub = CreateFrame("Frame")
            stub.name = "CH 战斗文字 (CHCT)"
            local openBtn = CreateFrame("Button", nil, stub, "UIPanelButtonTemplate")
            openBtn:SetSize(180, 32)
            openBtn:SetPoint("TOPLEFT", 16, -24)
            openBtn:SetText("打开设置面板 (/chct)")
            openBtn:SetScript("OnClick", function() ns:ToggleOptions() end)
            InterfaceOptions_AddCategory(stub)
        end
    end)
end

function ns:ToggleOptions()
    if not panel then ns:InitOptions() end
    if panel:IsShown() then
        panel:Hide()
    else
        panel:SetAlpha(1.0)
        ns:RefreshOptions()
        panel:Show()
    end
end

function ns:OnLockStateChanged()
    if panel and panel:IsShown() then
        ns:RefreshOptions()
    end
end
