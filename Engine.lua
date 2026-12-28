-- CHCombatAlert 滚动动画与轨道管理引擎 (v2.9.15)
-- 特性：
-- 1. SetFormattedText 单 FontString 原生渲染 Secret Value 前缀/后缀，严丝合缝零错位
-- 2. 4 种轨迹风格（喷泉弧线 / 左右分流 / 烟花散射 / 经典直上）+ 数学一致的 2D 防碰撞推开
-- 3. 3 种暴击特效（弹性炸裂 / 震动冲击 / 悬停醒目）+ 暴击金色图标边框高亮
-- 4. 主次目标尺寸与透明度双维分层 + 副目标姓名板锚定
-- 5. 解锁轨道支持滚轮 2px 像素微调、右键一键水平居中(X=0)、Shift+右键重置坐标
-- 6. 内置设置面板实时动态预览舞台（Live Preview Stage）驱动器

local _, ns = ...

local Engine = {}
ns.Engine = Engine

local ICON_GAP = 5
-- 整体伤害通道微向右平衡（避免左侧图标占位导致视觉整体偏左），紧贴怪物血条正上方黄金中心区
local OUTGOING_LANES = { 10, -24, 46, -58, 84 }
local CRIT_LANES     = { 10, -24, 44 }
local STREAM_LANES   = { -48, -6, 36, 78 }
local streamSeedIdx  = 0
local splitSideToggle = 1

local tracks = {}
local trackDefMap = {}
local activeItems = {}
local itemPool = {}
local isUnlocked = false
local ceilingHolder   = nil -- 最高弹出位置全局基准锚点（血条高于上限时统一从此高度线向上弹出）
local ceilingGuide    = nil -- 解锁轨道时显示的可拖动“最高弹出位置上限”标尺线
local ceilingDragging = false
local lastCeilingY    = nil

-- C++ 硬件级 StatusBar + SetClipsChildren 零伤害裁剪门（真机兼容 WoW Forever 16001 Secret Value）
-- 注：v2.9.7 曾误以为该裁剪门导致伤害不显示而移除，事后实锤 19:22 伤害全无的真凶是 CombatLog.lua 突破 60 upvalue 编译失败！
-- 现重新启用并加固为固定尺寸居中 StatusBar(360x140)，当 rawAmount == 0（Secret 0）时填充宽度为 0px 裁空隐藏；>= 1 时满宽无损显示！
local function ApplyZeroHideClip(item, rawAmount, hasMitigationSuffix)
    local bar = item.zeroBar
    local clip = item.clipFrame
    if not clip then return end

    if (not hasMitigationSuffix) and (not item.isWord) and rawAmount ~= nil and ns:IsSecret(rawAmount) and bar then
        bar:ClearAllPoints()
        bar:SetSize(360, 140)
        bar:SetPoint("CENTER", item, "CENTER", 0, 0)
        bar:SetMinMaxValues(0, 1)
        bar:Show()
        local barTex = bar.GetStatusBarTexture and bar:GetStatusBarTexture() or nil
        local okVal = barTex and pcall(bar.SetValue, bar, rawAmount)
        if okVal then
            pcall(clip.SetClipsChildren, clip, true)
            clip:ClearAllPoints()
            clip:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
            clip:SetPoint("BOTTOMRIGHT", barTex, "BOTTOMRIGHT", 0, 0)
            item._zeroClipActive = true
            return
        end
    end

    if item._zeroClipActive then
        if bar then bar:Hide() end
        pcall(clip.SetClipsChildren, clip, false)
        clip:ClearAllPoints()
        clip:SetAllPoints(item)
        item._zeroClipActive = false
    end
end

local animFrame = CreateFrame("Frame", "CHCombatAlert_AnimFrame", UIParent)
animFrame:Hide()

local function UnpackColor(c)
    if not c then return 1, 1, 1, 1 end
    return c[1] or 1, c[2] or 1, c[3] or 1, c[4] or 1
end

-- 创建单条轨道锚点框（支持拖动、右键居中、Shift+右键重置、滚轮微调）
local function CreateTrackFrame(def)
    local frame = CreateFrame("Frame", "CHCombatAlert_Track_" .. def.key, UIParent, "BackdropTemplate")
    frame:SetSize(172, 50)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(false)
    frame:EnableMouseWheel(false)
    frame:RegisterForDrag("LeftButton")

    frame:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
        insets   = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    local r, g, b = def.color[1], def.color[2], def.color[3]
    frame:SetBackdropColor(0.06, 0.06, 0.10, 0.88)
    frame:SetBackdropBorderColor(r, g, b, 0.95)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOP", frame, "TOP", 0, -7)
    title:SetText(def.label .. (def.dir == "DOWN" and " ↓" or " ↑"))
    title:SetTextColor(r, g, b, 1)
    frame.title = title

    local coordText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    coordText:SetPoint("BOTTOM", frame, "BOTTOM", 0, 7)
    coordText:SetText("X: 0  Y: 0")
    frame.coordText = coordText

    local holder = CreateFrame("Frame", nil, UIParent)
    holder:SetSize(1, 1)
    holder:SetPoint("CENTER", frame, "CENTER", 0, 0)
    frame.holder = holder

    local function SaveAndApplyPos(nx, ny)
        ns.db.tracks[def.key] = ns.db.tracks[def.key] or {}
        ns.db.tracks[def.key].x = nx
        ns.db.tracks[def.key].y = ny
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", UIParent, "CENTER", nx, ny)
        frame.coordText:SetText(string.format("X: %d  Y: %d", nx, ny))
        if ns.OnTrackMoved then
            ns:OnTrackMoved(def.key, nx, ny)
        end
    end

    frame:SetScript("OnDragStart", function(self)
        if not isUnlocked then return end
        self:StartMoving()
    end)

    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local cx, cy = self:GetCenter()
        local ux, uy = UIParent:GetCenter()
        if cx and cy and ux and uy then
            local x = math.floor((cx - ux) + 0.5)
            local y = math.floor((cy - uy) + 0.5)
            SaveAndApplyPos(x, y)
        end
    end)

    -- 右键一键水平居中(X=0)，Shift+右键恢复默认位置
    frame:SetScript("OnMouseUp", function(_, button)
        if not isUnlocked then return end
        if button == "RightButton" then
            if IsShiftKeyDown and IsShiftKeyDown() then
                local dx, dy = ns:GetTrackDefaultPos(def.key)
                SaveAndApplyPos(dx, dy)
                ns:Print("已重置【" .. def.label .. "】到预设坐标 (" .. dx .. ", " .. dy .. ")。")
            else
                local curY = (ns.db.tracks[def.key] and ns.db.tracks[def.key].y) or 0
                SaveAndApplyPos(0, curY)
                ns:Print("已将【" .. def.label .. "】水平居中 (X = 0)。")
            end
        end
    end)

    -- 滚轮微调 Y（按住 Shift 微调 X），每次 2px
    frame:SetScript("OnMouseWheel", function(_, delta)
        if not isUnlocked then return end
        local pos = ns.db.tracks[def.key] or { x = 0, y = 0 }
        local step = (delta > 0) and 2 or -2
        if IsShiftKeyDown and IsShiftKeyDown() then
            SaveAndApplyPos((pos.x or 0) + step, pos.y or 0)
        else
            SaveAndApplyPos(pos.x or 0, (pos.y or 0) + step)
        end
    end)

    frame:SetScript("OnEnter", function(self)
        if not isUnlocked then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(def.label, r, g, b)
        if def.desc then
            GameTooltip:AddLine(def.desc, 0.85, 0.85, 0.90, true)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("左键拖动：自由调整位置", 1, 0.92, 0.60)
        GameTooltip:AddLine("鼠标滚轮：上下微调 Y 坐标 (Shift+滚轮微调 X)", 1, 0.92, 0.60)
        GameTooltip:AddLine("右键点击：一键水平居中 (X = 0)", 0.60, 0.95, 1.00)
        GameTooltip:AddLine("Shift+右键：重置为当前预设坐标", 0.75, 0.75, 0.82)
        GameTooltip:Show()
    end)

    frame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    frame:Hide()
    return frame
end

-- 创建“最高弹出位置上限”全局锚点与解锁可视化拖动标尺线
local function EnsureCeilingFrames()
    if not ceilingHolder then
        ceilingHolder = CreateFrame("Frame", "CHCombatAlert_CeilingHolder", UIParent)
        ceilingHolder:SetSize(2, 2)
    end
    if not ceilingGuide then
        local g = CreateFrame("Frame", "CHCombatAlert_CeilingGuide", UIParent, "BackdropTemplate")
        g:SetSize(440, 24)
        g:SetFrameStrata("DIALOG")
        g:SetClampedToScreen(true)
        g:SetMovable(true)
        g:EnableMouse(false)
        g:EnableMouseWheel(false)
        g:RegisterForDrag("LeftButton")
        g:SetBackdrop({
            bgFile   = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        g:SetBackdropColor(0.10, 0.08, 0.02, 0.86)
        g:SetBackdropBorderColor(1.00, 0.78, 0.16, 0.95)

        local leftLine = g:CreateTexture(nil, "ARTWORK")
        leftLine:SetSize(130, 1)
        leftLine:SetPoint("RIGHT", g, "LEFT", -4, 0)
        leftLine:SetColorTexture(1.00, 0.78, 0.16, 0.75)

        local rightLine = g:CreateTexture(nil, "ARTWORK")
        rightLine:SetSize(130, 1)
        rightLine:SetPoint("LEFT", g, "RIGHT", 4, 0)
        rightLine:SetColorTexture(1.00, 0.78, 0.16, 0.75)

        local txt = g:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        txt:SetPoint("CENTER", g, "CENTER", 0, 0)
        txt:SetTextColor(1.00, 0.86, 0.28, 1)
        g.label = txt

        local function ApplyPct(pct)
            pct = math.max(45, math.min(85, math.floor(pct + 0.5)))
            if ns.db then ns.db.maxPopupPct = pct end
            ns:UpdateCeilingPosition()
            if ns.RefreshOptions then ns:RefreshOptions() end
        end

        g:SetScript("OnDragStart", function(self)
            if not isUnlocked then return end
            ceilingDragging = true
            self:StartMoving()
        end)
        g:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            ceilingDragging = false
            local _, cy = self:GetCenter()
            local uiH = (UIParent.GetHeight and UIParent:GetHeight()) or (UIParent.GetTop and UIParent:GetTop()) or 768
            if cy and uiH and not ns:IsSecret(cy) and not ns:IsSecret(uiH) and uiH > 0 then
                ApplyPct((cy / uiH) * 100)
            else
                ns:UpdateCeilingPosition()
            end
        end)
        g:SetScript("OnMouseWheel", function(_, delta)
            if not isUnlocked then return end
            local cur = (ns.db and ns.db.maxPopupPct) or 62
            ApplyPct(cur + ((delta > 0) and 1 or -1))
        end)
        g:SetScript("OnMouseUp", function(_, btn)
            if not isUnlocked then return end
            if btn == "RightButton" then
                ApplyPct(62)
                ns:Print("已将【最高弹出位置上限】重置为默认 62% 屏幕高度。")
            end
        end)
        g:SetScript("OnEnter", function(self)
            if not isUnlocked then return end
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("最高弹出位置上限线", 1, 0.84, 0.18)
            GameTooltip:AddLine("当高大怪物/BOSS 的血条接近屏幕顶端（超过此线高度）时，\n伤害数字将不再从血条上方飘出屏幕，而是固定从此高度线向上弹出！", 0.90, 0.90, 0.95, true)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("左键上下拖动：自由调节最高弹出高度 (45% ~ 85%)", 1, 0.92, 0.60)
            GameTooltip:AddLine("鼠标滚轮：1% 精细微调高度", 1, 0.92, 0.60)
            GameTooltip:AddLine("右键点击：恢复默认黄金高度 (62%)", 0.60, 0.95, 1.00)
            GameTooltip:Show()
        end)
        g:SetScript("OnLeave", function() GameTooltip:Hide() end)
        g:Hide()
        ceilingGuide = g
    end
end

function ns:UpdateCeilingPosition()
    EnsureCeilingFrames()
    local pct = math.max(45, math.min(85, (ns.db and ns.db.maxPopupPct) or 62))
    local uiH = (UIParent.GetHeight and UIParent:GetHeight()) or (UIParent.GetTop and UIParent:GetTop()) or 768
    if ns:IsSecret(uiH) or type(uiH) ~= "number" or uiH <= 0 then uiH = 768 end
    local yFromBottom = math.floor(uiH * (pct / 100.0) + 0.5)
    if lastCeilingY ~= yFromBottom then
        lastCeilingY = yFromBottom
        ceilingHolder:ClearAllPoints()
        ceilingHolder:SetPoint("CENTER", UIParent, "BOTTOM", 0, yFromBottom)
    end
    if ceilingGuide and not ceilingDragging then
        ceilingGuide:ClearAllPoints()
        ceilingGuide:SetPoint("CENTER", UIParent, "BOTTOM", 0, yFromBottom)
        ceilingGuide.label:SetText(string.format("▼ 最高弹出位置上限 (%d%%) · 高于此线的血条将从此处弹出 ▼", pct))
    end
end

function ns:InitTracks()
    for _, def in ipairs(ns.TrackDefs) do
        trackDefMap[def.key] = def
        if not tracks[def.key] then
            tracks[def.key] = CreateTrackFrame(def)
            activeItems[def.key] = {}
        end
    end
    EnsureCeilingFrames()
    ns:UpdateTrackPositions()
end

function ns:UpdateTrackPositions()
    if not ns.db or not ns.db.tracks then return end
    for _, def in ipairs(ns.TrackDefs) do
        local frame = tracks[def.key]
        local pos = ns.db.tracks[def.key]
        if frame and pos then
            frame:ClearAllPoints()
            frame:SetPoint("CENTER", UIParent, "CENTER", pos.x or 0, pos.y or 0)
            frame.coordText:SetText(string.format("X: %d  Y: %d", pos.x or 0, pos.y or 0))
        end
    end
    ns:UpdateCeilingPosition()
end

function ns:SetTracksUnlocked(unlocked)
    isUnlocked = unlocked and true or false
    for _, def in ipairs(ns.TrackDefs) do
        local frame = tracks[def.key]
        if frame then
            frame:EnableMouse(isUnlocked)
            frame:EnableMouseWheel(isUnlocked)
            if isUnlocked then
                frame:Show()
            else
                frame:Hide()
            end
        end
    end
    EnsureCeilingFrames()
    ns:UpdateCeilingPosition()
    if ceilingGuide then
        ceilingGuide:EnableMouse(isUnlocked)
        ceilingGuide:EnableMouseWheel(isUnlocked)
        if isUnlocked then ceilingGuide:Show() else ceilingGuide:Hide() end
    end
    if ns.OnLockStateChanged then
        ns:OnLockStateChanged(isUnlocked)
    end
end

function ns:AreTracksUnlocked()
    return isUnlocked
end

-- 从对象池获取文字条目（纯净无外框轻量 Frame + 配备 C++ 屏幕顶边净空钳制隐形基座 spawnBase）
local function AcquireItem(parentFrame)
    local actualParent = parentFrame or UIParent
    local clampScreen = (actualParent == UIParent)
    local item = table.remove(itemPool)
    if item then
        item:SetParent(actualParent)
        item:SetClampedToScreen(clampScreen)
        item:Show()
        return item
    end

    item = CreateFrame("Frame", nil, actualParent)
    item:SetFrameStrata("HIGH")
    item:SetSize(220, 48)
    item:SetClampedToScreen(clampScreen)

    -- 隐形高净空钳制基座：高度设为屏幕顶部保留净空，开启 SetClampedToScreen(true)，
    -- 即使姓名板坐标在受限战斗中为 Secret Value，C++ 渲染层也会自动将高于上限线的出生点压回最高弹出高度线！
    local spawnBase = CreateFrame("Frame", nil, UIParent)
    spawnBase:SetSize(16, 220)
    spawnBase:SetClampedToScreen(true)
    spawnBase:Hide()
    item.spawnBase = spawnBase

    -- 隐形 Secret 0 硬件裁剪进度条与裁剪承载层（固定 360x140 居中防首帧 0px）
    local zeroBar = CreateFrame("StatusBar", nil, item)
    zeroBar:SetSize(360, 140)
    zeroBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
    zeroBar:SetStatusBarColor(0, 0, 0, 0)
    zeroBar:SetAlpha(0)
    zeroBar:SetMinMaxValues(0, 1)
    zeroBar:Hide()
    item.zeroBar = zeroBar

    local clipFrame = CreateFrame("Frame", nil, item)
    clipFrame:SetAllPoints(item)
    pcall(clipFrame.SetClipsChildren, clipFrame, false)
    if clipFrame.SetRoundLayoutToNearestPixel then
        pcall(clipFrame.SetRoundLayoutToNearestPixel, clipFrame, true)
    end
    item.clipFrame = clipFrame
    item._zeroClipActive = false

    local iconBorder = clipFrame:CreateTexture(nil, "BORDER")
    iconBorder:SetColorTexture(0.05, 0.05, 0.08, 0.92)
    item.iconBorder = iconBorder

    local icon = clipFrame:CreateTexture(nil, "ARTWORK")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    item.icon = icon

    local text = clipFrame:CreateFontString(nil, "OVERLAY")
    text:SetFont(STANDARD_TEXT_FONT, 24, "")
    text:SetJustifyH("CENTER")
    text:SetJustifyV("MIDDLE")
    item.text = text

    return item
end

local function ReleaseItem(item)
    item:Hide()
    item:ClearAllPoints()
    item:SetParent(UIParent)
    if item.SetScale then item:SetScale(1.0) end
    if item.spawnBase then
        item.spawnBase:Hide()
        item.spawnBase:ClearAllPoints()
    end
    if item._zeroClipActive then
        if item.zeroBar then
            item.zeroBar:Hide()
            item.zeroBar:ClearAllPoints()
        end
        if item.clipFrame then
            pcall(item.clipFrame.SetClipsChildren, item.clipFrame, false)
            item.clipFrame:ClearAllPoints()
            item.clipFrame:SetAllPoints(item)
        end
        item._zeroClipActive = false
    end
    item.icon:SetTexture(nil)
    item.text:SetText("")
    item.text:SetAlpha(1)
    item.icon:SetAlpha(1)
    item.iconBorder:SetAlpha(1)
    item.isSecret = false
    item.isWord = false
    item.isStream = false
    item.animScale = 1.0
    item.fontFlags = nil
    item.lastFontSize = nil
    item.staticFont = false
    item.anchorFrame = nil
    item.useSpawnBase = false
    item.anchorOffsetY = 0
    item.anchorTopFallback = false
    item.alphaMult = 1.0
    item.totalWidth = 80
    item.visualHeight = 28
    item.baseR, item.baseG, item.baseB, item.baseA = 1, 1, 1, 1
    item.motionMode = "fountain"
    item.critStyle = "sticky"
    table.insert(itemPool, item)
end

local function HasAnyActive()
    for _, list in pairs(activeItems) do
        if #list > 0 then return true end
    end
    return false
end

-- 统一运动轨迹求值函数：保证 OnUpdate 渲染与 AddMessage 2D 碰撞检测 100% 数学一致！
local function EvalTrajectory(item, progress)
    local easedY
    local arcX = 0

    if item.trackKey == "alerts" or item.trackKey == "gain" or item.trackKey == "cc" then
        -- 独立提示与收益轨道：平稳线性缓出
        easedY = 1 - ((1 - progress) * (1 - progress))
    elseif item.isCrit and item.critStyle == "sticky" and item.trackKey == "outgoing" then
        -- 悬停醒目暴击 2.0：前 12% 干脆弹升至 26% 黄金阅读位（迅速脱离底部出生口，绝不堵住后续 DoT！），
        -- 12%~58% 优雅微浮悬停展示，后 42% 丝滑加速上升消散
        if progress < 0.12 then
            local t = progress / 0.12
            easedY = (1 - (1 - t) * (1 - t)) * 0.26
        elseif progress < 0.58 then
            local t = (progress - 0.12) / 0.46
            easedY = 0.26 + t * 0.14
        else
            local t = (progress - 0.58) / 0.42
            easedY = 0.40 + (t * t) * 0.60
        end
        arcX = (0.30 * progress + 0.70 * progress * progress) * item.arcAmp * item.arcDir
    elseif item.motionMode == "burst" then
        -- 烟花散射：前段爆发冲出，后段高空缓停消散
        local inv = 1 - progress
        local burstEase = 1 - (inv * inv * inv)
        easedY = burstEase
        arcX = burstEase * item.arcAmp * item.arcDir
    elseif item.motionMode == "split" then
        -- 左右分流：向两侧划出圆润正弦弧线，中间完全留空
        easedY = 0.34 * progress + 0.66 * (progress ^ 2.0)
        arcX = math.sin(progress * math.pi * 0.62) * item.arcAmp * item.arcDir
    elseif item.motionMode == "classic" then
        -- 经典直上：平稳柔和上升，几乎无横向漂移
        easedY = 0.48 * progress + 0.52 * (progress * progress)
        arcX = progress * item.arcAmp * item.arcDir
    else
        -- 默认喷泉弧线（fountain）：初速度轻快不滞留，全程丝滑外抛（incoming/heal 徽章与数字同速不追尾！）
        easedY = 0.36 * progress + 0.64 * (progress ^ 2.1)
        arcX = (0.25 * progress + 0.75 * progress * progress) * item.arcAmp * item.arcDir
    end

    -- ClassicFCT 风格暴击微幅震动冲击（前 16% 高频衰减抖动）
    local shakeX, shakeY = 0, 0
    if item.isCrit and item.critStyle == "shake" and progress < 0.16 then
        local decay = 1 - (progress / 0.16)
        local amp = 4.2 * decay
        shakeX = math.cos(progress * 135) * amp
        shakeY = math.sin(progress * 170) * (amp * 0.55)
    end

    local heightMult = item.isCrit and 1.12 or 1.00
    local curY = item.extraOffset + (easedY * item.scrollHeight * heightMult * item.dirSign) + shakeY
    local curX = item.xOffset + arcX + shakeX
    return curX, curY
end

-- 根据当前字号与宽度重新布局条目内部元素
-- 黄金设计准则：暴击字号显著放大以突出主角数字，但图标尺寸解耦克制（仅微放大至 1.12x 封顶），彻底告别遮挡画面的巨型图标！
local function LayoutItem(item, curFontSize)
    local iconScale = ((ns.db and ns.db.iconScale) or 0.85) * (item.iconBoost or 1.0)
    local iconRefFont = curFontSize
    if item.isCrit and item.baseFontSize and item.baseFontSize > 0 then
        iconRefFont = math.min(curFontSize, item.baseFontSize * 1.12)
    end
    local iconSize = math.max(12, math.floor(iconRefFont * iconScale + 0.5))
    local gap = math.max(4, math.floor(curFontSize * 0.16 + 0.5))
    local hasIcon = item.hasIcon
    local textWidth = item.textWidthBase * (curFontSize / item.baseFontSize)
    local iconSide = (ns.db and ns.db.iconSide) or "LEFT"

    item.icon:ClearAllPoints()
    item.iconBorder:ClearAllPoints()
    item.text:ClearAllPoints()

    local anchor = "CENTER"
    local totalWidth = (hasIcon and (iconSize + gap) or 0) + textWidth
    local frameW = math.max(30, totalWidth + 4)
    local frameH = math.max(18, curFontSize + 4)
    item.totalWidth = frameW
    item.visualHeight = frameH
    item:SetSize(frameW, frameH)

    local startX
    if item.align == "RIGHT" then
        anchor = "RIGHT"
        startX = -totalWidth
    elseif item.align == "LEFT" then
        anchor = "LEFT"
        startX = 0
    else
        anchor = "CENTER"
        startX = -totalWidth / 2
    end

    if hasIcon then
        local outer = iconSize
        local inner = math.max(8, iconSize - 2)
        item.iconBorder:SetSize(outer, outer)
        item.icon:SetSize(inner, inner)

        if iconSide == "RIGHT" then
            item.text:SetPoint("LEFT", item, anchor, startX, 0)
            item.iconBorder:SetPoint("LEFT", item, anchor, startX + textWidth + gap, 0)
            item.icon:SetPoint("CENTER", item.iconBorder, "CENTER", 0, 0)
        else
            item.iconBorder:SetPoint("LEFT", item, anchor, startX, 0)
            item.icon:SetPoint("CENTER", item.iconBorder, "CENTER", 0, 0)
            item.text:SetPoint("LEFT", item.iconBorder, "RIGHT", gap, 0)
        end
    else
        item.text:SetPoint(anchor, item, anchor, 0, 0)
    end
end

-- 计算单个条目当前帧的 GPU 硬件级平滑弹性缩放、高光脉冲与余弦柔和淡出
-- 核心视觉升级：字体在出生时按峰值清晰度一次性光栅化，动画全程通过 GPU SetScale 连续浮点缩放，144Hz 丝滑零台阶抖动！
local function StepItemVisuals(item, progress, baseAlpha)
    local animScale = 1.0
    if not item.staticFont then
        if item.isCrit then
            if progress < 0.065 then
                local t = progress / 0.065
                local easeOut = 1 - (1 - t) * (1 - t)
                animScale = 0.58 + (1.16 - 0.58) * easeOut
            elseif progress < 0.17 then
                local t = (progress - 0.065) / 0.105
                local smooth = 0.5 * (1.0 - math.cos(t * math.pi))
                animScale = 1.16 - 0.16 * smooth
            else
                animScale = 1.00
            end
            -- 暴击入场前 20% 亮白高光笔芯脉冲（连同图标亮边同步闪现），平滑融回纯正饱满属性原色
            if item.baseR then
                if progress < 0.20 then
                    local flash = ((1.0 - progress / 0.20) ^ 1.3) * 0.48
                    local cr = item.baseR + (1.0 - item.baseR) * (0.08 + flash)
                    local cg = item.baseG + (1.0 - item.baseG) * (0.08 + flash)
                    local cb = item.baseB + (1.0 - item.baseB) * (0.08 + flash)
                    item.text:SetTextColor(cr, cg, cb, item.baseA or 1.0)
                    if item.hasIcon then
                        item.iconBorder:SetColorTexture(cr, cg, cb, 1.0)
                    end
                elseif not item.flashDone then
                    item.flashDone = true
                    local cr = item.baseR + (1.0 - item.baseR) * 0.06
                    local cg = item.baseG + (1.0 - item.baseG) * 0.06
                    local cb = item.baseB + (1.0 - item.baseB) * 0.06
                    item.text:SetTextColor(cr, cg, cb, item.baseA or 1.0)
                    if item.hasIcon then
                        item.iconBorder:SetColorTexture(item.baseR, item.baseG, item.baseB, 0.98)
                    end
                end
            end
        elseif item.isStream then
            -- 持续 DoT / 引导 / 平砍流：温润轻巧浮现，与主动直伤形成优雅动静对比
            if progress < 0.08 then
                local t = progress / 0.08
                animScale = 0.90 + 0.10 * (1 - (1 - t) * (1 - t))
            else
                animScale = 1.00
            end
        else
            -- 主动直伤与治疗：清脆微弹性切入
            if progress < 0.065 then
                local t = progress / 0.065
                animScale = 0.82 + 0.24 * (1 - (1 - t) * (1 - t))
            elseif progress < 0.14 then
                local t = (progress - 0.065) / 0.075
                animScale = 1.06 - 0.06 * (0.5 * (1.0 - math.cos(t * math.pi)))
            else
                animScale = 1.00
            end
        end
    end

    item.animScale = animScale
    if item.SetScale then
        item:SetScale(animScale)
    end

    local fadeStart = (item.isCrit and item.critStyle == "sticky") and 0.72 or 0.66
    local alpha = 1.0
    if progress < 0.055 then
        alpha = progress / 0.055
    elseif progress > fadeStart then
        local t = (progress - fadeStart) / (1.0 - fadeStart)
        -- 余弦曲线柔化淡出，像轻烟般自然消散
        alpha = 0.5 * (1.0 + math.cos(math.min(1.0, t) * math.pi))
    end
    local finalAlpha = alpha * baseAlpha * (item.alphaMult or 1.0)
    item:SetAlpha(math.max(0, math.min(1, finalAlpha)))
end

-- 根据对齐方式换算条目的真实水平几何中心 X（解决右对齐 incoming/heal/gain 轨道不同宽度条目的包围盒偏移！）
local function GetVisualCenterX(align, curX, width)
    local w = width or 72
    if align == "RIGHT" then
        return curX - w * 0.5
    elseif align == "LEFT" then
        return curX + w * 0.5
    end
    return curX
end

-- 统一换算姓名板在全屏物理空间中的归一化高度 (0.0 屏幕底 ~ 1.0 屏幕顶) 与相对于 UIParent 中心的水平偏移 relX
-- 核心修复：NamePlate 父级为 WorldFrame (恒定 768p / scale=1.0)，而 UIParent 受系统 UI 缩放影响 (1080+ / scale=0.71)，
-- 必须分别乘以各自的 GetEffectiveScale() 统一到物理像素再比较，彻底解决血条贴顶却无法触发上限保护的 Bug！
local function GetPlateNormalizedPos(plateFrame)
    if not (plateFrame and plateFrame.GetTop and UIParent and UIParent.GetTop) then
        return nil, 0
    end
    local okU, uiTop = pcall(UIParent.GetTop, UIParent)
    local okP, pTop  = pcall(plateFrame.GetTop, plateFrame)
    if not (okU and okP and uiTop and pTop) then
        return nil, 0
    end
    if ns:IsSecret(uiTop) or ns:IsSecret(pTop) or type(uiTop) ~= "number" or type(pTop) ~= "number" then
        return nil, 0
    end
    local uiScale = 1.0
    if UIParent.GetEffectiveScale then
        local okUS, s = pcall(UIParent.GetEffectiveScale, UIParent)
        if okUS and s and not ns:IsSecret(s) and type(s) == "number" and s > 0 then uiScale = s end
    end
    local pScale = 1.0
    if plateFrame.GetEffectiveScale then
        local okPS, s = pcall(plateFrame.GetEffectiveScale, plateFrame)
        if okPS and s and not ns:IsSecret(s) and type(s) == "number" and s > 0 then pScale = s end
    end

    local screenPhysH = uiTop * uiScale
    if screenPhysH <= 0 then return nil, 0 end
    local normTop = (pTop * pScale) / screenPhysH

    local relX = 0
    if plateFrame.GetCenter then
        local okPC, pCX = pcall(plateFrame.GetCenter, plateFrame)
        if okPC and pCX and not ns:IsSecret(pCX) and type(pCX) == "number" then
            local uiW = (UIParent.GetWidth and UIParent:GetWidth()) or 1365
            if ns:IsSecret(uiW) or type(uiW) ~= "number" or uiW <= 0 then uiW = 1365 end
            local plateUIX = (pCX * pScale) / uiScale
            local halfW = uiW * 0.5
            relX = plateUIX - halfW
            local maxHalf = math.max(120, halfW - 135)
            if relX > maxHalf then relX = maxHalf end
            if relX < -maxHalf then relX = -maxHalf end
        end
    end
    return normTop, relX
end

local function GetExtraLineGap()
    local gs = (ns.db and ns.db.globalScale) or 1.00
    local ls = (ns.db and ns.db.lineSpacing) or 43
    local fs = (ns.db and ns.db.fontSize) or 36
    return math.max(3, (ls - fs + 1) * gs)
end

-- 预分配复用容器与命名热路径函数（消除 OnUpdate 每帧创建大量闭包与临时表引发的团本 GC 抖动！）
local reusableFrameStates = {}
local frameStatePool = {}

local function CompareFrameStates(a, b)
    local dirA = a.item.dirSign or 1
    local ya = a.curY * dirA
    local yb = b.curY * dirA
    if math.abs(ya - yb) > 0.5 then
        return ya < yb
    end
    return a.progress < b.progress
end

local function StepSingleItem(item, progress, baseAlpha, holder, st)
    StepItemVisuals(item, progress, baseAlpha)
    local curX, curY = EvalTrajectory(item, progress)

    local targetHolder = item.anchorFrame or holder
    local anchorPoint = (item.anchorFrame and item.anchorFrame ~= ceilingHolder) and "TOP" or "CENTER"
    if item.anchorFrame and item.anchorFrame ~= ceilingHolder and item.anchorFrame.IsShown and not item.anchorFrame:IsShown() then
        targetHolder = holder
        anchorPoint = "CENTER"
        item.useSpawnBase = false
    end

    local sc = item.animScale or 1.0
    local w = (item.totalWidth or 76) * sc
    local h = (item.visualHeight or 26) * sc
    st.item         = item
    st.targetHolder = targetHolder
    st.anchorPoint  = anchorPoint
    st.curX         = curX
    st.curY         = curY
    st.centerX      = GetVisualCenterX(item.align, curX, w)
    st.w            = w
    st.h            = h
    st.progress     = progress
end

local function ApplySingleItemAnchor(item, st, holder)
    local invScale = 1.0 / math.max(0.25, item.animScale or 1.0)
    if item.useSpawnBase and item.spawnBase and st.targetHolder and st.targetHolder ~= holder and st.targetHolder ~= ceilingHolder then
        item:ClearAllPoints()
        item:SetPoint(item.align, item.spawnBase, "BOTTOM", st.curX * invScale, st.curY * invScale)
    elseif st.targetHolder then
        local drawY = st.curY + (item.anchorOffsetY or 0)
        if st.targetHolder == ceilingHolder and item.ceilingMaxRise and drawY > item.ceilingMaxRise then
            drawY = item.ceilingMaxRise
        end
        item:ClearAllPoints()
        item:SetPoint(item.align, st.targetHolder, st.anchorPoint, st.curX * invScale, drawY * invScale)
    end
end

local function OnUpdate(_, elapsed)
    local speed = (ns.db and ns.db.scrollSpeed) or 1.0
    local dt = elapsed * speed
    local baseAlpha = (ns.db and ns.db.alpha) or 1.0
    local extraGapY = GetExtraLineGap()

    for trackKey, list in pairs(activeItems) do
        local track = tracks[trackKey]
        local holder = track and track.holder
        local stateCount = 0
        local i = 1
        while i <= #list do
            local item = list[i]
            item.elapsed = item.elapsed + dt
            local progress = item.elapsed / item.duration

            if progress >= 1.0 then
                pcall(ReleaseItem, item)
                table.remove(list, i)
            else
                stateCount = stateCount + 1
                local st = frameStatePool[stateCount]
                if not st then
                    st = {}
                    frameStatePool[stateCount] = st
                end
                local okStep = pcall(StepSingleItem, item, progress, baseAlpha, holder, st)
                if okStep then
                    reusableFrameStates[stateCount] = st
                    i = i + 1
                else
                    stateCount = stateCount - 1
                    -- 单条目异常安全隔离回收，绝不卡死后续滚动动画导致数字原地重叠！
                    pcall(ReleaseItem, item)
                    table.remove(list, i)
                end
            end
        end

        for tIdx = #reusableFrameStates, stateCount + 1, -1 do
            reusableFrameStates[tIdx] = nil
        end

        -- 第二阶段：实时帧间丝滑防追尾排斥（Dynamic Frame Separation）
        -- 解决不同运动曲线（如慢速微浮的 sticky 暴击 vs 连续上升的 DoT/引导）在半空中追尾交叉造成的任何重叠！
        if stateCount > 1 then
            table.sort(reusableFrameStates, CompareFrameStates)

            for aIdx = 2, stateCount do
                local hi = reusableFrameStates[aIdx]
                if hi.progress < 0.88 then
                    local dir = hi.item.dirSign or 1
                    for bIdx = 1, aIdx - 1 do
                        local lo = reusableFrameStates[bIdx]
                        if lo.targetHolder and hi.targetHolder == lo.targetHolder
                            and hi.item.anchorTopFallback == lo.item.anchorTopFallback
                            and lo.progress < 0.88
                        then
                            local minGapX = (hi.w + lo.w) * 0.46 + 4
                            local minGapY = (hi.h + lo.h) * 0.50 + extraGapY
                            if math.abs(hi.centerX - lo.centerX) < minGapX then
                                local spanY = (hi.curY - lo.curY) * dir
                                if spanY > -minGapY and spanY < minGapY then
                                    local push = (minGapY - spanY) * dir
                                    local curExtra = hi.item.extraOffset or 0
                                    local maxExtra = math.max(56, (hi.item.scrollHeight or 126) * 0.72)
                                    hi.curY = hi.curY + push
                                    -- 帧率无关的阻尼平滑记忆，让上方旧数字像水珠一样被温柔托举，消除生硬跳帧
                                    local absorb = math.min(0.85, 1.0 - math.exp(-dt * 24))
                                    if math.abs(curExtra + push * absorb) <= maxExtra then
                                        hi.item.extraOffset = curExtra + push * absorb
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        -- 第三阶段：统一提交最终像素锚点（换算 GPU SetScale 局部坐标补偿，确保缩放动画期间轨迹中心 100% 零偏移！）
        for sIdx = 1, stateCount do
            local st = reusableFrameStates[sIdx]
            pcall(ApplySingleItemAnchor, st.item, st, holder)
        end
    end

    if not HasAnyActive() then
        animFrame:Hide()
    end
end

animFrame:SetScript("OnUpdate", OnUpdate)

-- 估算 UTF-8 字符串视觉等效半角字符数（1 个汉字约等于 1.85 个半角数字宽）
local function EstimateVisualUnits(str)
    if type(str) ~= "string" or str == "" then return 4 end
    local ascii = 0
    local nonAsciiBytes = 0
    for i = 1, #str do
        if str:byte(i) < 128 then
            ascii = ascii + 1
        else
            nonAsciiBytes = nonAsciiBytes + 1
        end
    end
    return ascii + (nonAsciiBytes / 3) * 1.85
end

-- 构造单 FontString 渲染文本（对 Secret Value 使用 SetFormattedText 原生组合前缀/后缀，后缀采用浅银灰色阶微排版突出核心伤害数字）
local function ApplyItemText(fontString, opts, isSecret)
    local prefix = (type(opts.prefix) == "string") and opts.prefix or ""
    local rawSuffix = (type(opts.suffix) == "string") and opts.suffix or ""
    local displaySuffix = rawSuffix
    if rawSuffix ~= "" and not rawSuffix:find("|c", 1, true) then
        displaySuffix = "|cFFD6DCE8" .. rawSuffix .. "|r"
    end
    if opts.isCrit and ns.db and ns.db.critMark and not opts.isWord then
        rawSuffix = rawSuffix .. "!"
        displaySuffix = displaySuffix .. "!"
    end

    if opts.format and opts.args then
        fontString:SetFormattedText(opts.format, unpack(opts.args))
        return EstimateVisualUnits(opts.format) + 4
    elseif isSecret then
        if prefix ~= "" or displaySuffix ~= "" then
            fontString:SetFormattedText(prefix .. "%s" .. displaySuffix, opts.text)
        else
            fontString:SetText(opts.text)
        end
        return EstimateVisualUnits(prefix) + EstimateVisualUnits(rawSuffix) + 4.5
    else
        local full = prefix .. tostring(opts.text) .. displaySuffix
        fontString:SetText(full)
        return EstimateVisualUnits(prefix .. tostring(opts.text) .. rawSuffix)
    end
end

-- 智能最少占用通道挑选器：按当前等效字号温和伸缩通道宽度，确保大字号下也紧密聚拢在目标上方不飞远！
local function PickLeastCrowdedLane(laneList, activeList, anchorFrame, preferOrder)
    local effFont = (ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or ((ns.db and ns.db.fontSize) or 36)
    local laneScale = math.max(0.65, math.min(1.16, effFont / 34))
    local crowdSpanX = 62 * laneScale
    local crowdSpanY = 82 * laneScale
    local bestLane = laneList[1] * laneScale
    local bestPenalty = 1e9
    local n = #laneList
    local offsetSeed = 0
    if not preferOrder then
        streamSeedIdx = (streamSeedIdx + 1) % n
        offsetSeed = streamSeedIdx
    end

    for k = 1, n do
        local idx = ((k + offsetSeed - 1) % n) + 1
        local lx = math.floor(laneList[idx] * laneScale + 0.5)
        -- 若要求优先 C 位，给靠后的备选通道加极微小秩序偏置，确保空闲时必选第 1 通道（中心 0）
        local penalty = preferOrder and ((k - 1) * 1.5) or 0
        if activeList then
            for i = 1, #activeList do
                local it = activeList[i]
                if it.anchorFrame == anchorFrame then
                    local p = math.min(0.99, it.elapsed / math.max(0.1, it.duration))
                    if p < 0.72 then
                        local px, py = EvalTrajectory(it, p)
                        local dx = math.abs(px - lx)
                        local dy = math.abs(py)
                        if dx < crowdSpanX and dy < crowdSpanY then
                            penalty = penalty + (crowdSpanX - dx) * ((crowdSpanY - dy) / crowdSpanY) * 1.6
                        end
                    end
                end
            end
        end
        if penalty < bestPenalty then
            bestPenalty = penalty
            bestLane = lx
        end
    end
    return bestLane
end

-- 根据当前 motionStyle 与战斗语义（暴击/直伤/持续流/副目标）计算初始坐标与抛射幅度
local function ComputeInitialTrajectory(trackKey, opts, motionMode, activeList, anchorFrame)
    local startX = opts.xOffset or 0
    local startY = opts.yOffset or 0
    local arcDir = 0
    local arcAmp = 0

    if trackKey == "outgoing" and (opts.isMainTarget == false) and opts.plateUnit and (ns.db.plateAnchor ~= false) and not opts.isWord then
        -- 仅【副目标 AoE】使用紧凑扇形（避免串到旁边另一只怪血条上）；主目标 100% 启用完整轨迹空间！
        local subLanes = { 0, -24, 24 }
        local lx = PickLeastCrowdedLane(subLanes, activeList, anchorFrame, true)
        startX = lx + math.random(-2, 2)
        startY = startY + math.random(0, 4)
        arcDir = (startX < 0) and -1 or ((startX > 0) and 1 or ((math.random(0, 1) == 0) and -1 or 1))
        arcAmp = math.random(3, 7)
    elseif trackKey == "outgoing" and not opts.isWord then
        if motionMode == "split" then
            splitSideToggle = -splitSideToggle
            arcDir = splitSideToggle
            startX = startX + arcDir * (opts.isCrit and 20 or math.random(28, 42))
            startY = startY + (opts.isCrit and 6 or math.random(0, 4))
            arcAmp = opts.isCrit and 18 or math.random(14, 24)
        elseif motionMode == "burst" then
            local pool = opts.isCrit and CRIT_LANES or OUTGOING_LANES
            local baseSlotX = PickLeastCrowdedLane(pool, activeList, anchorFrame, opts.isCrit)
            startX = startX + baseSlotX * 0.65 + math.random(-2, 2)
            startY = startY + (opts.isCrit and 6 or math.random(0, 4))
            arcDir = (baseSlotX < 0) and -1 or ((baseSlotX > 0) and 1 or ((math.random(0, 1) == 0) and -1 or 1))
            arcAmp = opts.isCrit and math.random(18, 28) or math.random(14, 24)
        elseif motionMode == "classic" then
            local classicLanes = { 0, -26, 26 }
            startX = startX + PickLeastCrowdedLane(classicLanes, activeList, anchorFrame, true) + math.random(-2, 2)
            startY = startY + (opts.isCrit and 6 or 0)
            arcDir = (startX < 0) and -1 or 1
            arcAmp = math.random(1, 4)
        else
            -- fountain 默认紧凑五通道智能分流：
            -- 暴击与直伤紧贴血条正上方 C 位 (0, ±36)；DoT/引导/平砍分流至四翼 (-66, -24, +24, +66) 并配轻盈微弧，既不重叠又绝不飘远！
            local pool
            local preferCenter = false
            if opts.isCrit then
                pool = CRIT_LANES
                preferCenter = true
            elseif opts.isStream then
                pool = STREAM_LANES
                preferCenter = false
            else
                pool = OUTGOING_LANES
                preferCenter = true
            end
            local baseSlotX = PickLeastCrowdedLane(pool, activeList, anchorFrame, preferCenter)
            startX = startX + baseSlotX + math.random(-2, 2)
            startY = startY + (opts.isCrit and 6 or math.random(0, 3))
            arcDir = (baseSlotX < 0) and -1 or ((baseSlotX > 0) and 1 or 0)
            if math.abs(baseSlotX) >= 56 then
                arcAmp = math.random(4, 8)
            elseif math.abs(baseSlotX) >= 20 then
                arcAmp = math.random(2, 6)
            else
                arcAmp = opts.isCrit and 0 or math.random(0, 3)
            end
        end
    elseif trackKey == "outgoing" and opts.isWord then
        arcDir = (startX < 0) and -1 or ((startX > 0) and 1 or 0)
        arcAmp = (startX == 0) and 0 or 8
    elseif trackKey == "incoming" then
        arcDir = -1
        arcAmp = 10
    elseif trackKey == "heal" then
        arcDir = -1
        arcAmp = 10
    end

    return startX, startY, arcDir, arcAmp
end

-- 自底向上级联防碰撞推开（Cascading Anti-Overlap Solver）：
-- 基于真实对齐几何中心与像素宽高检测同列重叠，并按当前垂直顺序逐级连锁推开！
local function ResolveAnchorCollisions(list, anchorFrame, align, newX, newY, newW, newH, dirSign)
    local extraGapY = GetExtraLineGap()
    local sameAnchor = {}
    for i = 1, #list do
        local prev = list[i]
        if prev.anchorFrame == anchorFrame then
            local p = math.min(0.99, prev.elapsed / math.max(0.1, prev.duration))
            local px, py = EvalTrajectory(prev, p)
            local pw = prev.totalWidth or 80
            local ph = prev.visualHeight or 26
            table.insert(sameAnchor, {
                item    = prev,
                centerX = GetVisualCenterX(prev.align, px, pw),
                y       = py,
                w       = pw,
                h       = ph,
            })
        end
    end
    if #sameAnchor == 0 then return end

    -- 按运动方向从近（出生口）到远排序，逐层向上/向下连锁推开
    table.sort(sameAnchor, function(a, b)
        return (a.y * dirSign) < (b.y * dirSign)
    end)

    -- 虚拟放入刚出生的新条目作为第 0 层障碍基座
    local placed = {
        { centerX = GetVisualCenterX(align, newX, newW), y = newY, w = newW, h = newH }
    }

    for idx = 1, #sameAnchor do
        local cur = sameAnchor[idx]
        for j = 1, #placed do
            local base = placed[j]
            local minGapX = (cur.w + base.w) * 0.48 + 5
            local minGapY = (cur.h + base.h) * 0.50 + extraGapY
            if math.abs(cur.centerX - base.centerX) < minGapX then
                local deltaY = (cur.y - base.y) * dirSign
                if deltaY > -minGapY and deltaY < minGapY then
                    local neededY = base.y + (minGapY * dirSign)
                    local push = neededY - cur.y
                    cur.y = neededY
                    cur.item.extraOffset = cur.item.extraOffset + push
                end
            end
        end
        table.insert(placed, cur)
    end
end

-- 在指定轨道显示一条滚动战斗文字
function ns:AddMessage(opts)
    if not ns.db then ns:InitDB() end
    if not next(tracks) then ns:InitTracks() end
    if not ns.db.enabled then return end
    if not opts or (opts.text == nil and opts.format == nil) then return end

    local trackKey = opts.track or "outgoing"
    local track = tracks[trackKey]
    local def = trackDefMap[trackKey]
    if not track then
        trackKey = "outgoing"
        track = tracks[trackKey]
        def = trackDefMap[trackKey]
    end
    if not track or not def then return end

    local list = activeItems[trackKey]
    local maxLines = ns.db.maxLines or 8
    while #list >= maxLines do
        local oldest = table.remove(list, 1)
        ReleaseItem(oldest)
    end

    local isWord = (opts.isWord == true) or (opts.box == true)
    local motionMode = (trackKey == "outgoing" and not isWord) and (ns.db.motionStyle or "fountain") or "fountain"
    local critStyle = ns.db.critStyle or "sticky"
    local dirSign = (def.dir == "DOWN") and -1 or 1
    -- 特殊状态文字（< 躲闪 > / < 未命中 > / 免疫！/ 抵抗！等）统一居右左对齐，彻底避开左侧头像与正中技能监控区！
    local itemAlign = (opts.alignOverride) or def.align or "CENTER"

    local gs = (ns.db and ns.db.globalScale) or 1.00
    local effFontSize = (ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or ((ns.db and ns.db.fontSize) or 36)
    local motionScale = 0.50 + 0.50 * gs
    local plateLiftScale = math.max(0.80, math.min(1.22, 0.65 + 0.35 * gs))
    local plateLift = math.floor(((opts.isMainTarget == false) and 18 or 24) * plateLiftScale + 0.5)

    -- 只有在同一锚点空间（未单独挂到不同姓名板上）时做 2D 防碰撞推开，与 EvalTrajectory 完全一致
    local usePlate = (trackKey == "outgoing" and opts.plateUnit and (ns.db.plateAnchor ~= false) and C_NamePlate and C_NamePlate.GetNamePlateForUnit)
    local plateFrame = nil
    if usePlate then
        local ok, pf = pcall(C_NamePlate.GetNamePlateForUnit, opts.plateUnit)
        if ok and pf and not ns:IsSecret(pf) then
            plateFrame = pf
        end
    end

    -- 【最高弹出位置判断】：
    -- 1. 通过 GetEffectiveScale 精确归一化比较血条高度与设定的 maxPopupPct（默认 68% 屏幕高度）；
    -- 2. 一旦敌对血条超过最高弹出位置（如高大 BOSS 血条贴近屏幕顶边），直接切换至设定的最高弹出高度线 ceilingHolder 向上弹出！
    local uiH = (UIParent.GetHeight and UIParent:GetHeight()) or (UIParent.GetTop and UIParent:GetTop()) or 768
    if ns:IsSecret(uiH) or type(uiH) ~= "number" or uiH <= 0 then uiH = 768 end
    local maxPct = math.max(45, math.min(85, (ns.db and ns.db.maxPopupPct) or 62))
    local maxNormY = maxPct / 100.0
    local ceilingHeadroom = math.max(90, uiH * (1.0 - maxNormY))
    local cappedToCeiling = false
    local ceilingRelX = 0

    if plateFrame then
        EnsureCeilingFrames()
        ns:UpdateCeilingPosition()
        local normTop, relX = GetPlateNormalizedPos(plateFrame)
        if normTop ~= nil then
            local idealSpawnNorm = normTop + (plateLift / math.max(400, uiH))
            if idealSpawnNorm > maxNormY then
                cappedToCeiling = true
                ceilingRelX = relX
                plateFrame = ceilingHolder
                plateLift = 0
            end
        end
    end

    local trajOpts = opts
    if (isWord and not opts.isWord) or cappedToCeiling then
        trajOpts = {}
        for k, v in pairs(opts) do trajOpts[k] = v end
        if isWord then trajOpts.isWord = true end
        if cappedToCeiling then
            trajOpts.xOffset = (opts.xOffset or 0) + ceilingRelX
        end
    end
    local startX, startY, arcDir, arcAmp = ComputeInitialTrajectory(trackKey, trajOpts, motionMode, list, plateFrame)

    -- 主次目标双维分层：去除主目标 1.18x 冗余图标膨胀；次目标缩小(0.72x/0.64x)+柔和半透明+轻快消散
    local densityScale = 1.0
    local densityDurMult = 1.0
    local iconBoost = 1.0
    local alphaMult = opts.alphaMult or 1.0
    if trackKey == "outgoing" and not isWord then
        if opts.isMainTarget == false then
            local activeCount = #list
            if activeCount >= 6 then
                densityScale = 0.64
                densityDurMult = 0.62
            else
                densityScale = 0.72
                densityDurMult = 0.74
            end
            iconBoost = 0.88
            alphaMult = alphaMult * (ns.db.offTargetAlpha or 0.78)
        else
            iconBoost = 1.00
        end
    end

    if opts.iconScale then
        iconBoost = iconBoost * opts.iconScale
    end

    if opts.isCrit and critStyle == "sticky" then
        densityDurMult = densityDurMult * 1.18
    end
    if opts.isDot then
        -- DoT 跳字频率较低，略微延长停留时间以便阅读
        densityDurMult = densityDurMult * 1.22
    end

    local item = AcquireItem(UIParent)
    item.trackKey = trackKey
    item.elapsed = 0
    item.duration = opts.duration or ((ns.db.duration or 1.38) * densityDurMult)
    local defaultScrollH = (ns.db.scrollHeight or 126) * motionScale
    if trackKey == "alerts" then
        defaultScrollH = 44 * motionScale
    elseif trackKey == "cc" then
        defaultScrollH = 36 * motionScale
    elseif trackKey == "gain" then
        defaultScrollH = math.min(defaultScrollH, 104 * motionScale)
    end
    item.scrollHeight = opts.scrollHeight or defaultScrollH
    if cappedToCeiling then
        -- 触发最高弹出位置封顶时，上升高度自动适配上方剩余净空，确保连续多发级联推开也 100% 完整留在屏幕内！
        item.scrollHeight = math.min(item.scrollHeight, math.max(72, ceilingHeadroom * 0.44))
        item.ceilingMaxRise = math.max(96, ceilingHeadroom - 12)
    else
        item.ceilingMaxRise = nil
    end
    item.dirSign = dirSign
    item.align = itemAlign
    item.isCrit = opts.isCrit and true or false
    item.critScale = ns.db.critScale or 1.50
    item.critStyle = critStyle
    item.motionMode = motionMode
    item.iconBoost = iconBoost
    item.alphaMult = alphaMult
    item.baseFontSize = effFontSize * (def.scale or 1.0) * (opts.fontScale or 1.0) * densityScale
    item.extraOffset = startY
    item.xOffset = startX
    item.isSecret = (opts.isSecret == true) or ns:IsSecret(opts.text)
    item.isWord = isWord
    item.isStream = (opts.isStream == true)
    item.animScale = 1.0
    item.arcDir = arcDir
    item.arcAmp = arcAmp
    item.staticFont = (trackKey == "alerts" or trackKey == "gain" or isWord) and not item.isCrit
    item.flashDone = false

    local flags = opts.fontFlags
    if not flags then
        if trackKey == "incoming" or trackKey == "cc" or trackKey == "alerts" or isWord then
            -- 自身受击/闪避状态与顶部核心提醒：统一精致 OUTLINE 锐利描边，无外框依然刀锋般醒目清晰！
            flags = "OUTLINE"
        else
            flags = ns:GetFontFlags()
        end
    end
    item.fontFlags = flags
    local r, g, b, a = UnpackColor(opts.color)
    item.baseR, item.baseG, item.baseB, item.baseA = r, g, b, a

    -- 一次性按稳定态峰值清晰字号完成字体光栅化，飞行全程由 GPU SetScale 驱动连续丝滑缩放！
    local renderFontSize = item.isCrit and math.max(12, item.baseFontSize * item.critScale) or math.max(11, item.baseFontSize)
    item.lastFontSize = renderFontSize
    local face = ns.db.fontFace or STANDARD_TEXT_FONT
    item.text:SetFont(face, renderFontSize, flags)
    local estUnits = ApplyItemText(item.text, opts, item.isSecret)
    local hasMitigationSuffix = (type(opts.suffix) == "string" and opts.suffix ~= "")
    ApplyZeroHideClip(item, opts.rawAmount, hasMitigationSuffix)

    if trackKey == "incoming" then
        item.text:SetTextColor(r, g, b, a)
        item.text:SetShadowOffset(1.4, -1.4)
        item.text:SetShadowColor(0.18, 0.01, 0.02, 0.96)
    elseif item.isCrit then
        -- 暴击与高优触发：沉稳本系微光深邃投影 + 入场亮白高光笔芯脉冲，暗景有氛围、亮景雪地刀锋锐利
        local initR = r + (1.0 - r) * 0.50
        local initG = g + (1.0 - g) * 0.50
        local initB = b + (1.0 - b) * 0.50
        item.text:SetTextColor(initR, initG, initB, a)
        item.text:SetShadowOffset(1.5, -1.5)
        item.text:SetShadowColor(r * 0.22, g * 0.22, b * 0.22, 0.96)
    else
        item.text:SetTextColor(r, g, b, a)
        item.text:SetShadowOffset(1.35, -1.35)
        item.text:SetShadowColor(0.02, 0.02, 0.04, 0.96)
    end

    -- 计算稳定态基准文字宽度（LayoutItem 内乘以 curFontSize/baseFontSize，此处存回 baseFontSize 等效宽）
    local fontRatio = renderFontSize / math.max(1, item.baseFontSize)
    local minEstW = item.baseFontSize * math.max(1.6, estUnits * 0.54)
    if item.isSecret or (opts.format ~= nil) then
        item.textWidthBase = minEstW
    else
        local w = item.text:GetStringWidth()
        if w and not ns:IsSecret(w) and w > 0 then
            item.textWidthBase = math.max(w / fontRatio, minEstW * 0.85)
        else
            item.textWidthBase = minEstW
        end
    end

    local validIcon = (ns.IsValidIcon and ns:IsValidIcon(opts.icon)) or (not ns.IsValidIcon and opts.icon ~= nil and opts.icon ~= false and opts.icon ~= 0 and opts.icon ~= "")
    local hasIcon = (ns.db.showIcons and validIcon)
    item.hasIcon = hasIcon
    if hasIcon then
        item.icon:SetTexture(opts.icon)
        item.icon:Show()
        if item.isCrit then
            item.iconBorder:SetColorTexture(1.0, 0.96, 0.86, 1.00)
        else
            -- 普通图标采用深曜石混入本系微光细边，精致立体且与右侧属性色数字遥相呼应
            item.iconBorder:SetColorTexture(0.06 + r * 0.26, 0.06 + g * 0.26, 0.09 + b * 0.26, 0.94)
        end
        item.iconBorder:Show()
    else
        item.icon:Hide()
        item.iconBorder:Hide()
    end

    LayoutItem(item, renderFontSize)
    local initAnimScale = (not item.staticFont) and (item.isCrit and 0.58 or (item.isStream and 0.90 or 0.82)) or 1.0
    item.animScale = initAnimScale
    if item.SetScale then item:SetScale(initAnimScale) end

    -- 在测量出真实稳定态像素宽高后执行自底向上级联防碰撞推开（彻底解决重叠！）
    local estPeakW = item.isCrit and (item.totalWidth * 1.12) or item.totalWidth
    local estPeakH = item.isCrit and (item.visualHeight * 1.14) or item.visualHeight
    ResolveAnchorCollisions(list, plateFrame, item.align, startX, startY, estPeakW, estPeakH, dirSign)

    item.anchorFrame = plateFrame
    item.anchorOffsetY = (plateFrame and plateFrame ~= ceilingHolder) and plateLift or 0
    item.anchorTopFallback = false
    item.useSpawnBase = false

    local initScaleInv = 1.0 / math.max(0.25, item.animScale or 1.0)
    if plateFrame and plateFrame ~= ceilingHolder and item.spawnBase then
        -- C++ 原生顶边净空硬件双保险：
        -- 将隐形 spawnBase 的高度设为屏幕顶部保留高度 (1 - maxNormY) * uiH 并开启 SetClampedToScreen(true)，
        -- 即使战斗中姓名板坐标为 Secret Value 或镜头中途下压导致血条冲顶，C++ 布局引擎也会自动将出生点钉死在最高弹出高度线！
        local headroomH = math.max(80, math.floor(uiH * (1.0 - maxNormY) + 0.5))
        item.spawnBase:SetSize(16, headroomH)
        item.spawnBase:ClearAllPoints()
        item.spawnBase:SetPoint("BOTTOM", plateFrame, "TOP", 0, plateLift)
        item.spawnBase:Show()
        item.useSpawnBase = true
        item:SetPoint(item.align, item.spawnBase, "BOTTOM", startX * initScaleInv, startY * initScaleInv)
    else
        local anchorTarget = plateFrame or track.holder
        local anchorPoint = (plateFrame and plateFrame ~= ceilingHolder) and "TOP" or "CENTER"
        item:SetPoint(item.align, anchorTarget, anchorPoint, startX * initScaleInv, (startY + item.anchorOffsetY) * initScaleInv)
    end
    item:SetAlpha(alphaMult)
    table.insert(list, item)

    if ns.AddFeedEntry and not opts.skipFeed then
        ns:AddFeedEntry(opts)
    end

    if not animFrame:IsShown() then
        animFrame:Show()
    end
    return item
end

-- 同帧技能图标热回填：当 On-Next-Swing 技能（如槌击/英勇打击）的 UNIT_COMBAT 早于 UNIT_SPELLCAST_SUCCEEDED 几毫秒到达时，
-- 将刚刚以普通平砍发出的伤害条目无感升级为真实技能图标与直伤字号！
function ns:UpgradeItemToDirectSkill(item, newIcon)
    if not item or not item:IsShown() or not newIcon then return false end
    local effFontSize = (ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or ((ns.db and ns.db.fontSize) or 36)
    local def = trackDefMap[item.trackKey or "outgoing"]
    local oldBase = item.baseFontSize or effFontSize
    local newBase = effFontSize * ((def and def.scale) or 1.0)
    if oldBase > 0 and math.abs(newBase - oldBase) > 0.5 then
        local ratio = newBase / oldBase
        item.baseFontSize = newBase
        item.textWidthBase = (item.textWidthBase or (oldBase * 2.0)) * ratio
    end
    item.isStream = false
    item.iconBoost = 1.00
    item.alphaMult = 1.00
    local renderFontSize = item.isCrit and math.max(12, item.baseFontSize * (item.critScale or 1.50)) or math.max(11, item.baseFontSize)
    item.lastFontSize = renderFontSize
    item.text:SetFont(ns.db.fontFace or STANDARD_TEXT_FONT, renderFontSize, item.fontFlags or ns:GetFontFlags())
    if ns.db and ns.db.showIcons then
        item.hasIcon = true
        item.icon:SetTexture(newIcon)
        item.icon:Show()
        item.iconBorder:Show()
    end
    LayoutItem(item, renderFontSize)
    return true
end

function ns:ClearAllMessages()
    for _, list in pairs(activeItems) do
        while #list > 0 do
            local item = table.remove(list)
            ReleaseItem(item)
        end
    end
    animFrame:Hide()
end

-- =========================================================================
-- 设置面板内嵌【实时动态预览舞台（Live Preview Stage）】
-- 打开设置面板时自动循环演示当前参数效果，拖动滑块/切换轨迹所见即所得！
-- =========================================================================
local previewItems = {}
local previewTimer = 0
local previewStep = 0

local PREVIEW_SAMPLES = {
    { num = 2412, school   = 4,          icon = "Interface\\Icons\\Spell_Fire_FireBall02",   isCrit = true  },
    { num = 1184, colorKey = "physical", icon = "Interface\\Icons\\INV_Sword_04",            isCrit = false, isAuto = true },
    { num = 1680, colorKey = "physical", icon = "Interface\\Icons\\INV_Sword_04",            isCrit = true,  isAuto = true },
    { num = 685,  school   = 16,         icon = "Interface\\Icons\\Spell_Frost_FrostBolt02", isCrit = false },
    { num = 1950, school   = 32,         icon = "Interface\\Icons\\Spell_Shadow_ShadowBolt", isCrit = true  },
    { num = 504,  colorKey = "pet",      icon = "Interface\\Icons\\Ability_Druid_Swipe",     isCrit = false, off = true },
}

function ns:AttachLivePreview(stageFrame)
    if not stageFrame then return end

    local function ClearPreview()
        while #previewItems > 0 do
            local it = table.remove(previewItems)
            ReleaseItem(it)
        end
    end

    local function SpawnOneSample()
        if not ns.db then return end
        previewStep = (previewStep % #PREVIEW_SAMPLES) + 1
        local s = PREVIEW_SAMPLES[previewStep]

        local motionMode = ns.db.motionStyle or "fountain"
        local critStyle = ns.db.critStyle or "sticky"
        local color
        if s.school and s.school > 1 and ns.db.showSchoolColors and ns.Colors.schools[s.school] then
            -- 带属性攻击暴击保持原属性色不变
            color = ns.Colors.schools[s.school]
        elseif s.isCrit then
            -- 普通攻击/物理暴击（或关闭系别配色时）显示金黄色
            color = ns.Colors.crit
        elseif s.school then
            color = ns.Colors.spell
        else
            color = ns.Colors[s.colorKey or "physical"]
        end

        local effFont = (ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or ((ns.db and ns.db.fontSize) or 36)
        local scaleMult = 0.50 -- 实时映射全局缩放到 196x112 预览舞台（从 50% 到 200% 均可直观看到大小变化）
        if s.isAuto then scaleMult = scaleMult * 0.80 end
        if s.off then scaleMult = scaleMult * 0.74 end

        local item = AcquireItem(stageFrame)
        item.trackKey = "outgoing"
        item.elapsed = 0
        item.duration = math.min(1.50, (ns.db.duration or 1.38) * (s.isCrit and critStyle == "sticky" and 1.15 or 0.95))
        item.scrollHeight = 44
        item.dirSign = 1
        item.align = "CENTER"
        item.isCrit = s.isCrit
        item.critScale = math.min(1.46, ns.db.critScale or 1.50)
        item.critStyle = critStyle
        item.motionMode = motionMode
        item.iconBoost = s.off and 0.88 or (s.isAuto and 0.84 or 1.00)
        item.alphaMult = s.off and (ns.db.offTargetAlpha or 0.78) or 1.0
        item.previewUnitScale = scaleMult
        item.baseFontSize = math.max(9, math.min(32, effFont * scaleMult))
        item.isSecret = false
        item.lastFontSize = item.baseFontSize
        item.staticFont = false
        item.flashDone = false

        local sx, sy, adir, aamp = ComputeInitialTrajectory("outgoing", { isCrit = s.isCrit, isStream = s.isAuto }, motionMode, previewItems, nil)
        item.xOffset = sx * 0.30
        item.extraOffset = -24 + sy * 0.30
        item.arcDir = adir
        item.arcAmp = aamp * 0.32

        local flags = ns:GetFontFlags()
        local face = ns.db.fontFace or STANDARD_TEXT_FONT
        local r, g, b, a = UnpackColor(color)
        item.baseR, item.baseG, item.baseB, item.baseA = r, g, b, a
        item.isStream = s.isAuto and true or false
        local renderSz = item.isCrit and (item.baseFontSize * item.critScale) or item.baseFontSize
        item.lastFontSize = renderSz
        item.text:SetFont(face, renderSz, flags)
        local formatted = ns:FormatNumber(s.num)
        local pOpts = { text = formatted, isCrit = s.isCrit }
        ApplyItemText(item.text, pOpts, false)
        if item.isCrit then
            item.text:SetTextColor(r + (1.0 - r) * 0.48, g + (1.0 - g) * 0.48, b + (1.0 - b) * 0.48, a)
            item.text:SetShadowOffset(1.4, -1.4)
            item.text:SetShadowColor(r * 0.22, g * 0.22, b * 0.22, 0.95)
        else
            item.text:SetTextColor(r, g, b, a)
            item.text:SetShadowOffset(1.2, -1.2)
            item.text:SetShadowColor(0.02, 0.02, 0.04, 0.95)
        end

        local w = item.text:GetStringWidth()
        local ratio = renderSz / math.max(1, item.baseFontSize)
        item.textWidthBase = (w and w > 0) and (w / ratio) or (item.baseFontSize * 2.0)

        item.hasIcon = (ns.db.showIcons and s.icon ~= nil)
        if item.hasIcon then
            item.icon:SetTexture(s.icon)
            item.icon:Show()
            if item.isCrit then
                item.iconBorder:SetColorTexture(1.0, 0.96, 0.86, 1.00)
            else
                item.iconBorder:SetColorTexture(0.06 + r * 0.26, 0.06 + g * 0.26, 0.09 + b * 0.26, 0.94)
            end
            item.iconBorder:Show()
        else
            item.icon:Hide()
            item.iconBorder:Hide()
        end

        LayoutItem(item, renderSz)
        item:SetPoint("CENTER", stageFrame, "CENTER", item.xOffset, item.extraOffset)
        table.insert(previewItems, item)
    end

    stageFrame:SetScript("OnShow", function()
        previewTimer = 0.55
    end)

    stageFrame:SetScript("OnHide", function()
        ClearPreview()
    end)

    stageFrame:SetScript("OnUpdate", function(self, elapsed)
        previewTimer = previewTimer + elapsed
        if previewTimer >= 0.52 then
            previewTimer = 0
            SpawnOneSample()
        end

        local speed = (ns.db and ns.db.scrollSpeed) or 1.0
        local dt = elapsed * speed
        local i = 1
        while i <= #previewItems do
            local it = previewItems[i]
            it.elapsed = it.elapsed + dt
            local p = it.elapsed / it.duration
            if p >= 1.0 then
                ReleaseItem(it)
                table.remove(previewItems, i)
            else
                local effNow = (ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or 36
                if it.previewUnitScale then
                    local targetBase = math.max(9, math.min(32, effNow * it.previewUnitScale))
                    if math.abs(targetBase - it.baseFontSize) >= 0.3 then
                        local ratio = targetBase / math.max(1, it.baseFontSize)
                        it.baseFontSize = targetBase
                        it.textWidthBase = (it.textWidthBase or 24) * ratio
                        local rSz = it.isCrit and (targetBase * it.critScale) or targetBase
                        it.lastFontSize = rSz
                        it.text:SetFont(ns.db.fontFace or STANDARD_TEXT_FONT, rSz, ns:GetFontFlags())
                        LayoutItem(it, rSz)
                    end
                end
                local cx, cy = EvalTrajectory(it, p)
                StepItemVisuals(it, p, 1.0)
                local invS = 1.0 / math.max(0.25, it.animScale or 1.0)
                it:ClearAllPoints()
                it:SetPoint("CENTER", self, "CENTER", cx * invS, cy * invS)
                i = i + 1
            end
        end
    end)
end

-- 屏幕实景演示测试模式
function ns:RunTestDemo()
    if not ns.db then ns:InitDB() end
    if not next(tracks) then ns:InitTracks() end
    if not ns.db.enabled then
        ns:Print("插件当前已禁用，请先勾选“启用插件”后再测试。")
        return
    end

    ns:Print("正在播放屏幕实景演示（暴击 2412 / 物理 1184 / 冰霜 685 / 受击 -238 / 治疗 +305 / 触发与收益）...")

    local swordIcon  = ns:GetAutoAttackIcon()
    local fireIcon   = "Interface\\Icons\\Spell_Fire_FireBall02"
    local frostIcon  = "Interface\\Icons\\Spell_Frost_FrostBolt02"
    local healIcon   = "Interface\\Icons\\Spell_Nature_Rejuvenation"
    local shadowIcon = "Interface\\Icons\\Spell_Shadow_ShadowBolt"

    local fireCritColor = (ns.db.showSchoolColors and ns.Colors.schools[4]) or ns.Colors.crit
    ns:AddMessage({
        track        = "outgoing",
        text         = ns:FormatNumber(2412),
        color        = fireCritColor,
        icon         = fireIcon,
        isCrit       = true,
        isMainTarget = true,
    })

    C_Timer.After(0.22, function()
        ns:AddMessage({
            track        = "outgoing",
            text         = ns:FormatNumber(1680),
            color        = ns.Colors.crit,
            icon         = swordIcon,
            isCrit       = true,
            fontScale    = 0.82,
            iconScale    = 0.85,
            isMainTarget = true,
        })
    end)

    C_Timer.After(0.42, function()
        local c = ns.db.showSchoolColors and ns.Colors.schools[16] or ns.Colors.spell
        ns:AddMessage({
            track        = "outgoing",
            text         = ns:FormatNumber(685),
            color        = c,
            icon         = frostIcon,
            isMainTarget = false,
        })
    end)

    C_Timer.After(0.16, function()
        ns:AddMessage({
            track  = "incoming",
            prefix = "-",
            text   = ns:FormatNumber(238),
            color  = ns.Colors.incoming,
            icon   = shadowIcon,
        })
    end)

    C_Timer.After(0.34, function()
        ns:AddMessage({
            track  = "heal",
            prefix = "+",
            text   = ns:FormatNumber(305),
            color  = ns.Colors.heal,
            icon   = healIcon,
        })
    end)

    C_Timer.After(0.56, function()
        ns:AddMessage({
            track     = "outgoing",
            text      = "躲闪",
            color     = ns.Colors.dodge,
            fontScale = 0.88,
            isWord    = true,
            xOffset   = -88,
        })
    end)

    C_Timer.After(0.68, function()
        ns:AddMessage({
            track     = "incoming",
            text      = "< 未命中 >",
            color     = ns.Colors.miss,
            fontScale = 0.88,
            isWord    = true,
            xOffset   = 0,
        })
    end)

    C_Timer.After(0.48, function()
        ns:AddMessage({
            track     = "cc",
            text      = "节能施法 触发！",
            color     = ns.Colors.proc,
            icon      = "Interface\\Icons\\Spell_Shadow_ManaBurn",
            isCrit    = true,
            isWord    = true,
            fontScale = 0.92,
        })
    end)

    C_Timer.After(0.75, function()
        ns:AddMessage({
            track     = "gain",
            prefix    = "+",
            text      = ns:FormatNumber(1280) .. " 经验",
            color     = ns.Colors.gainXP,
            fontScale = 0.95,
        })
    end)

    C_Timer.After(1.05, function()
        ns:AddMessage({
            track     = "gain",
            prefix    = "+",
            text      = "2金15银",
            color     = ns.Colors.gainMoney,
            fontScale = 0.95,
        })
    end)
end
