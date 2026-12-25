-- CHCombatAlert 滚动动画与轨道管理引擎 (v2.5.0)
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

local ICON_GAP = 4
local OUTGOING_SLOTS = { -58, -26, 0, 26, 58 }
local lastSlotIndex = 3
local splitSideToggle = 1

local tracks = {}
local trackDefMap = {}
local activeItems = {}
local itemPool = {}
local isUnlocked = false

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

function ns:InitTracks()
    for _, def in ipairs(ns.TrackDefs) do
        trackDefMap[def.key] = def
        if not tracks[def.key] then
            tracks[def.key] = CreateTrackFrame(def)
            activeItems[def.key] = {}
        end
    end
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
    if ns.OnLockStateChanged then
        ns:OnLockStateChanged(isUnlocked)
    end
end

function ns:AreTracksUnlocked()
    return isUnlocked
end

-- 从对象池获取文字条目
local function AcquireItem(parentFrame)
    local item = table.remove(itemPool)
    if item then
        item:SetParent(parentFrame or UIParent)
        item:Show()
        return item
    end

    item = CreateFrame("Frame", nil, parentFrame or UIParent, "BackdropTemplate")
    item:SetFrameStrata("HIGH")
    item:SetSize(220, 48)
    item:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
        insets   = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    item:SetBackdropColor(0, 0, 0, 0)
    item:SetBackdropBorderColor(0, 0, 0, 0)

    local iconBorder = item:CreateTexture(nil, "BORDER")
    iconBorder:SetColorTexture(0.05, 0.05, 0.08, 0.92)
    item.iconBorder = iconBorder

    local icon = item:CreateTexture(nil, "ARTWORK")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    item.icon = icon

    -- 纯字形柔光层（无任何矩形背景贴图，100% 顺着数字笔画 360° 散发同色辉光）
    local glowText = item:CreateFontString(nil, "ARTWORK")
    glowText:SetJustifyH("CENTER")
    glowText:SetJustifyV("MIDDLE")
    glowText:Hide()
    item.glowText = glowText

    local text = item:CreateFontString(nil, "OVERLAY")
    text:SetJustifyH("CENTER")
    text:SetJustifyV("MIDDLE")
    item.text = text

    return item
end

local function ReleaseItem(item)
    item:Hide()
    item:ClearAllPoints()
    item:SetParent(UIParent)
    item:SetBackdropColor(0, 0, 0, 0)
    item:SetBackdropBorderColor(0, 0, 0, 0)
    item.icon:SetTexture(nil)
    if item.glowText then
        item.glowText:SetText("")
        item.glowText:Hide()
    end
    item.text:SetText("")
    item.hasGlyphGlow = false
    item.isSecret = false
    item.hasBox = false
    item.fontFlags = nil
    item.lastFontSize = nil
    item.staticFont = false
    item.anchorFrame = nil
    item.anchorOffsetY = 0
    item.anchorTopFallback = false
    item.alphaMult = 1.0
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

    if item.staticFont then
        easedY = progress
    elseif item.isCrit and item.critStyle == "sticky" then
        -- 悬停醒目暴击：前 55% 仅微移 14% 高度，方便阅读，后 45% 加速离开
        if progress < 0.55 then
            easedY = (progress / 0.55) * 0.14
        else
            local t = (progress - 0.55) / 0.45
            easedY = 0.14 + (t * t) * 0.86
        end
    elseif item.motionMode == "burst" then
        -- 烟花散射：前段爆发冲出，后段高空缓停消散
        local inv = 1 - progress
        local burstEase = 1 - (inv * inv * inv)
        easedY = burstEase
        arcX = burstEase * item.arcAmp * item.arcDir
    elseif item.motionMode == "split" then
        -- 左右分流：向两侧划出圆润正弦弧线，中间完全留空
        easedY = 0.30 * progress + 0.70 * (progress ^ 2.2)
        arcX = math.sin(progress * math.pi * 0.65) * item.arcAmp * item.arcDir
    elseif item.motionMode == "classic" then
        -- 经典直上：平稳柔和上升，几乎无横向漂移
        easedY = 0.45 * progress + 0.55 * (progress * progress)
        arcX = progress * item.arcAmp * item.arcDir
    else
        -- 默认喷泉弧线（fountain）：初速度柔和慢稳，全程平滑渐进加速外抛
        easedY = 0.22 * progress + 0.78 * (progress ^ 3.2)
        arcX = (progress * progress) * item.arcAmp * item.arcDir
    end

    -- ClassicFCT 风格暴击微幅震动冲击（前 18% 高频衰减抖动）
    local shakeX, shakeY = 0, 0
    if item.isCrit and item.critStyle == "shake" and progress < 0.18 then
        local decay = 1 - (progress / 0.18)
        local amp = 5.5 * decay
        shakeX = math.cos(progress * 135) * amp
        shakeY = math.sin(progress * 170) * (amp * 0.55)
    end

    local heightMult = item.isCrit and 1.15 or 1.00
    local curY = item.extraOffset + (easedY * item.scrollHeight * heightMult * item.dirSign) + shakeY
    local curX = item.xOffset + arcX + shakeX
    return curX, curY
end

-- 根据当前字号与宽度重新布局条目内部元素（支持图标在左或右，以及暴击金色图标边框）
local function LayoutItem(item, curFontSize)
    local iconScale = ((ns.db and ns.db.iconScale) or 0.95) * (item.iconBoost or 1.0)
    local iconSize = math.floor(curFontSize * iconScale + 0.5)
    local hasIcon = item.hasIcon
    local textWidth = item.textWidthBase * (curFontSize / item.baseFontSize)
    local iconSide = (ns.db and ns.db.iconSide) or "LEFT"

    item.icon:ClearAllPoints()
    item.iconBorder:ClearAllPoints()
    item.text:ClearAllPoints()
    if item.glowText then
        item.glowText:ClearAllPoints()
    end

    local anchor = "CENTER"
    local totalWidth = (hasIcon and (iconSize + ICON_GAP) or 0) + textWidth
    local boxPadX = item.hasBox and 11 or 0
    local boxPadY = item.hasBox and 6 or 0
    item:SetSize(math.max(40, totalWidth + boxPadX * 2), math.max(28, curFontSize + boxPadY * 2))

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

    -- 重要：WoW Forever (16001) 中含有 Secret Value 的 FontString (item.text) 是受保护 Region，
    -- 严禁任何其他控件 SetPoint(..., item.text, ...) 以它为锚点，否则会在 OnUpdate 抛错卡死动画！
    -- 因此 glowText 与 iconBorder 全部直接锚定到安全的 item 或 iconBorder 上！
    if hasIcon then
        local outer = iconSize
        local inner = math.max(8, iconSize - 2)
        item.iconBorder:SetSize(outer, outer)
        item.icon:SetSize(inner, inner)

        if iconSide == "RIGHT" then
            item.text:SetPoint("LEFT", item, anchor, startX, 0)
            if item.glowText and item.hasGlyphGlow then
                item.glowText:SetPoint("LEFT", item, anchor, startX - 1.5, -1.5)
            end
            item.iconBorder:SetPoint("LEFT", item, anchor, startX + textWidth + ICON_GAP, 0)
            item.icon:SetPoint("CENTER", item.iconBorder, "CENTER", 0, 0)
        else
            item.iconBorder:SetPoint("LEFT", item, anchor, startX, 0)
            item.icon:SetPoint("CENTER", item.iconBorder, "CENTER", 0, 0)
            item.text:SetPoint("LEFT", item.iconBorder, "RIGHT", ICON_GAP, 0)
            if item.glowText and item.hasGlyphGlow then
                item.glowText:SetPoint("LEFT", item.iconBorder, "RIGHT", ICON_GAP - 1.5, -1.5)
            end
        end
    else
        item.text:SetPoint(anchor, item, anchor, 0, 0)
        if item.glowText and item.hasGlyphGlow then
            item.glowText:SetPoint(anchor, item, anchor, -1.5, -1.5)
        end
    end
end

-- 计算单个条目当前帧的字体大小与透明度
local function StepItemVisuals(item, progress, baseAlpha)
    if not item.staticFont then
        local fontSize = item.baseFontSize
        if item.isCrit then
            local peak = item.critScale or 1.38
            if progress < 0.08 then
                local t = progress / 0.08
                fontSize = item.baseFontSize * (0.65 + (peak * 1.28 - 0.65) * t)
            elseif progress < 0.18 then
                local t = (progress - 0.08) / 0.10
                fontSize = item.baseFontSize * (peak * 1.28 - (peak * 0.32) * t)
            elseif progress < 0.25 then
                local t = (progress - 0.18) / 0.07
                fontSize = item.baseFontSize * (peak * 0.96 + (peak * 0.04) * t)
            else
                fontSize = item.baseFontSize * peak
            end
        else
            if progress < 0.09 then
                local t = progress / 0.09
                fontSize = item.baseFontSize * (0.72 + 0.48 * t)
            elseif progress < 0.19 then
                local t = (progress - 0.09) / 0.10
                fontSize = item.baseFontSize * (1.20 - 0.20 * t)
            else
                fontSize = item.baseFontSize
            end
        end

        local curFontSize = math.max(11, fontSize)
        if not item.lastFontSize or math.abs(curFontSize - item.lastFontSize) >= 0.4 then
            local flags = item.fontFlags or ns:GetFontFlags()
            local face = ns.db.fontFace or STANDARD_TEXT_FONT
            item.text:SetFont(face, curFontSize, flags)
            if item.glowText and item.hasGlyphGlow then
                item.glowText:SetFont(face, curFontSize, "")
            end
            item.lastFontSize = curFontSize
            LayoutItem(item, curFontSize)
        end
    end

    local fadeStart = (item.isCrit and item.critStyle == "sticky") and 0.74 or 0.68
    local alpha = 1.0
    if progress < 0.05 then
        alpha = progress / 0.05
    elseif progress > fadeStart then
        alpha = (1.0 - progress) / (1.0 - fadeStart)
    end
    local finalAlpha = alpha * baseAlpha * (item.alphaMult or 1.0)
    item:SetAlpha(math.max(0, math.min(1, finalAlpha)))
end

local function OnUpdate(_, elapsed)
    local speed = (ns.db and ns.db.scrollSpeed) or 1.0
    local dt = elapsed * speed
    local baseAlpha = (ns.db and ns.db.alpha) or 1.0

    for trackKey, list in pairs(activeItems) do
        local track = tracks[trackKey]
        local holder = track and track.holder
        local i = 1
        while i <= #list do
            local item = list[i]
            item.elapsed = item.elapsed + dt
            local progress = item.elapsed / item.duration

            if progress >= 1.0 then
                ReleaseItem(item)
                table.remove(list, i)
            else
                local okStep = pcall(function()
                    local curX, curY = EvalTrajectory(item, progress)
                    StepItemVisuals(item, progress, baseAlpha)

                    local targetHolder = item.anchorFrame or holder
                    if item.anchorTopFallback then
                        -- 顶部血条回落模式：锚定到屏幕顶端靠下位置，保证始终在视角内清晰可见
                        item:ClearAllPoints()
                        item:SetPoint("TOP", UIParent, "TOP", curX, curY + (item.anchorOffsetY or -92))
                    elseif targetHolder then
                        local anchorPoint = item.anchorFrame and "TOP" or "CENTER"
                        if item.anchorFrame and item.anchorFrame.IsShown and not item.anchorFrame:IsShown() then
                            targetHolder = holder
                            anchorPoint = "CENTER"
                        end
                        local drawY = curY + (item.anchorOffsetY or 0)
                        -- 兜底顶边钳制：确保任何视角下数字都不会飞出屏幕最顶端
                        if UIParent.GetTop and targetHolder.GetTop then
                            local okU, uiTop = pcall(UIParent.GetTop, UIParent)
                            local okT, tRef = pcall(function()
                                return (anchorPoint == "TOP") and targetHolder:GetTop() or select(2, targetHolder:GetCenter())
                            end)
                            if okU and okT and uiTop and tRef and not ns:IsSecret(uiTop) and not ns:IsSecret(tRef) then
                                local maxDrawY = (uiTop - tRef) - 38
                                if drawY > maxDrawY then
                                    drawY = maxDrawY
                                end
                            end
                        end
                        item:ClearAllPoints()
                        item:SetPoint(item.align, targetHolder, anchorPoint, curX, drawY)
                    end
                end)

                if okStep then
                    i = i + 1
                else
                    -- 单条目异常安全隔离回收，绝不卡死后续滚动动画导致数字原地重叠！
                    ReleaseItem(item)
                    table.remove(list, i)
                end
            end
        end
    end

    if not HasAnyActive() then
        animFrame:Hide()
    end
end

animFrame:SetScript("OnUpdate", OnUpdate)

-- 构造单 FontString 渲染文本（对 Secret Value 使用 SetFormattedText 原生组合前缀/后缀，零错位零报错）
local function ApplyItemText(fontString, opts, isSecret)
    local prefix = (type(opts.prefix) == "string") and opts.prefix or ""
    local suffix = (type(opts.suffix) == "string") and opts.suffix or ""
    if opts.isCrit and ns.db and ns.db.critMark and not opts.box then
        suffix = suffix .. "!"
    end

    if opts.format and opts.args then
        fontString:SetFormattedText(opts.format, unpack(opts.args))
        return #prefix + #suffix + 4
    elseif isSecret then
        if prefix ~= "" or suffix ~= "" then
            fontString:SetFormattedText(prefix .. "%s" .. suffix, opts.text)
        else
            fontString:SetText(opts.text)
        end
        return #prefix + #suffix + 4
    else
        local full = prefix .. tostring(opts.text) .. suffix
        fontString:SetText(full)
        return #full
    end
end

-- 根据当前 motionStyle 计算初始坐标与抛射幅度
local function ComputeInitialTrajectory(trackKey, opts, motionMode)
    local startX = opts.xOffset or 0
    local startY = 0
    local arcDir = 0
    local arcAmp = 0

    if trackKey == "outgoing" and opts.plateUnit and (ns.db.plateAnchor ~= false) and not opts.box then
        -- 锚定到具体副目标姓名板头顶时紧凑弹跳
        startX = math.random(-14, 14)
        startY = math.random(0, 8)
        arcDir = (startX < 0) and -1 or 1
        arcAmp = math.random(8, 16)
    elseif trackKey == "outgoing" and not opts.box then
        if motionMode == "split" then
            splitSideToggle = -splitSideToggle
            arcDir = splitSideToggle
            startX = startX + arcDir * math.random(36, 52)
            startY = math.random(-6, 8)
            arcAmp = opts.isCrit and math.random(44, 62) or math.random(32, 48)
        elseif motionMode == "burst" then
            local nextIdx = math.random(1, #OUTGOING_SLOTS - 1)
            if nextIdx >= lastSlotIndex then nextIdx = nextIdx + 1 end
            lastSlotIndex = nextIdx
            local baseSlotX = OUTGOING_SLOTS[nextIdx]
            startX = startX + baseSlotX * 0.65 + math.random(-8, 8)
            startY = math.random(-4, 12)
            arcDir = (baseSlotX < 0) and -1 or ((baseSlotX > 0) and 1 or ((math.random(0, 1) == 0) and -1 or 1))
            arcAmp = opts.isCrit and math.random(46, 72) or math.random(32, 58)
        elseif motionMode == "classic" then
            startX = startX + math.random(-16, 16)
            startY = math.random(-4, 6)
            arcDir = (startX < 0) and -1 or 1
            arcAmp = math.random(4, 10)
        else
            -- fountain 默认 5 槽位扇形
            local nextIdx = math.random(1, #OUTGOING_SLOTS - 1)
            if nextIdx >= lastSlotIndex then nextIdx = nextIdx + 1 end
            lastSlotIndex = nextIdx
            local baseSlotX = OUTGOING_SLOTS[nextIdx]
            startX = startX + baseSlotX * 1.15 + math.random(-8, 8)
            startY = startY + math.random(-6, 8)
            arcDir = (baseSlotX < 0) and -1 or ((baseSlotX > 0) and 1 or ((math.random(0, 1) == 0) and -1 or 1))
            arcAmp = opts.isCrit and math.random(22, 34) or math.random(18, 30)
        end
    elseif trackKey == "outgoing" and opts.box then
        arcDir = (startX < 0) and -1 or ((startX > 0) and 1 or 0)
        arcAmp = 14
    elseif trackKey == "incoming" then
        arcDir = -1
        arcAmp = math.random(12, 22)
    elseif trackKey == "heal" then
        arcDir = (math.random(0, 1) == 0) and -1 or 1
        arcAmp = math.random(10, 18)
    end

    return startX, startY, arcDir, arcAmp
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

    local motionMode = (trackKey == "outgoing" and not opts.box) and (ns.db.motionStyle or "fountain") or "fountain"
    local critStyle = ns.db.critStyle or "sticky"
    local dirSign = (def.dir == "DOWN") and -1 or 1
    local spacingY = (ns.db.lineSpacing or 36) * (opts.isCrit and 1.15 or 1.0)
    local spacingX = 108

    local startX, startY, arcDir, arcAmp = ComputeInitialTrajectory(trackKey, opts, motionMode)

    -- 只有在同一锚点空间（未单独挂到不同姓名板上）时做 2D 防碰撞推开，与 EvalTrajectory 完全一致
    local usePlate = (trackKey == "outgoing" and opts.plateUnit and (ns.db.plateAnchor ~= false) and C_NamePlate and C_NamePlate.GetNamePlateForUnit)
    local plateFrame = nil
    if usePlate then
        local ok, pf = pcall(C_NamePlate.GetNamePlateForUnit, opts.plateUnit)
        if ok and pf and not ns:IsSecret(pf) then
            plateFrame = pf
        end
    end

    for i = #list, 1, -1 do
        local prev = list[i]
        if prev.anchorFrame == plateFrame then
            local p = prev.elapsed / prev.duration
            local prevX, prevY = EvalTrajectory(prev, p)
            if math.abs(prevX - startX) < spacingX and math.abs(prevY - startY) < spacingY then
                local push = (spacingY - math.abs(prevY - startY)) * dirSign
                prev.extraOffset = prev.extraOffset + push
            end
        end
    end

    -- 主次目标双维分层：主目标图标更大(1.18x)+100%实心；次目标缩小(0.66x/0.58x)+柔和半透明+更快消失
    local densityScale = 1.0
    local densityDurMult = 1.0
    local iconBoost = 1.0
    local alphaMult = 1.0
    if trackKey == "outgoing" and not opts.box then
        if opts.isMainTarget == false then
            local activeCount = #list
            if activeCount >= 6 then
                densityScale = 0.58
                densityDurMult = 0.55
            else
                densityScale = 0.66
                densityDurMult = 0.68
            end
            iconBoost = 0.88
            alphaMult = ns.db.offTargetAlpha or 0.78
        else
            iconBoost = 1.18
        end
    end

    if opts.iconScale then
        iconBoost = iconBoost * opts.iconScale
    end

    if opts.isCrit and critStyle == "sticky" then
        densityDurMult = densityDurMult * 1.22
    end
    if opts.isDot then
        -- DoT 跳字频率较低，略微延长停留时间以便阅读
        densityDurMult = densityDurMult * 1.28
    end

    local item = AcquireItem(UIParent)
    item.elapsed = 0
    item.duration = opts.duration or ((ns.db.duration or 1.32) * densityDurMult)
    item.scrollHeight = opts.scrollHeight or (ns.db.scrollHeight or 150)
    item.dirSign = dirSign
    item.align = def.align or "CENTER"
    item.isCrit = opts.isCrit and true or false
    item.critScale = ns.db.critScale or 1.38
    item.critStyle = critStyle
    item.motionMode = motionMode
    item.iconBoost = iconBoost
    item.alphaMult = alphaMult
    item.baseFontSize = (ns.db.fontSize or 30) * (def.scale or 1.0) * (opts.fontScale or 1.0) * densityScale
    item.extraOffset = startY
    item.xOffset = startX
    item.isSecret = (opts.isSecret == true) or ns:IsSecret(opts.text)
    item.arcDir = arcDir
    item.arcAmp = arcAmp
    item.lastFontSize = item.baseFontSize
    item.staticFont = (trackKey == "alerts" or trackKey == "gain" or opts.box == true) and not opts.isCrit

    local flags = opts.fontFlags
    if not flags then
        if trackKey == "incoming" then
            -- 玩家自身受击与防御/未命中特殊状态：强制描边，与默认无描边的打怪输出明显区分
            if opts.box or opts.isCrit then
                flags = "THICKOUTLINE"
            else
                flags = "OUTLINE"
            end
        else
            flags = ns:GetFontFlags()
        end
    end
    item.fontFlags = flags
    local r, g, b, a = UnpackColor(opts.color)

    local face = ns.db.fontFace or STANDARD_TEXT_FONT
    item.text:SetFont(face, item.baseFontSize, flags)
    local estChars = ApplyItemText(item.text, opts, item.isSecret)

    local useGlyphGlow = (item.isCrit and not opts.box and trackKey ~= "incoming")
    item.hasGlyphGlow = useGlyphGlow

    if trackKey == "incoming" then
        item.text:SetTextColor(r, g, b, a)
        item.text:SetShadowOffset(2.0, -2.0)
        item.text:SetShadowColor(0.35, 0.00, 0.00, 0.96)
        if item.glowText then item.glowText:Hide() end
    elseif useGlyphGlow then
        -- 暴击：零背景框，笔芯微微提亮通透度（保留原属性色相），配合底层无描边同文四象限辉光散发纯粹字形外发光！
        local coreR = r + (1.0 - r) * 0.14
        local coreG = g + (1.0 - g) * 0.14
        local coreB = b + (1.0 - b) * 0.14
        local glowR = math.min(1.0, r * 1.12 + 0.06)
        local glowG = math.min(1.0, g * 1.12 + 0.06)
        local glowB = math.min(1.0, b * 1.12 + 0.06)
        item.text:SetTextColor(coreR, coreG, coreB, a)
        item.text:SetShadowOffset(1.6, -1.6)
        item.text:SetShadowColor(glowR, glowG, glowB, 0.55)
        if item.glowText then
            item.glowText:SetFont(face, item.baseFontSize, "")
            ApplyItemText(item.glowText, opts, item.isSecret)
            item.glowText:SetTextColor(glowR, glowG, glowB, 0.45)
            item.glowText:SetShadowOffset(3.0, 3.0)
            item.glowText:SetShadowColor(glowR, glowG, glowB, 0.45)
            item.glowText:Show()
        end
    else
        item.text:SetTextColor(r, g, b, a)
        item.text:SetShadowOffset(1.5, -1.5)
        item.text:SetShadowColor(0, 0, 0, 0.92)
        if item.glowText then item.glowText:Hide() end
    end

    -- 计算文字宽度（Secret Value 安全估算，非 Secret 精确读取）
    if item.isSecret or (opts.format ~= nil) then
        item.textWidthBase = item.baseFontSize * math.max(1.8, estChars * 0.54)
    else
        local w = item.text:GetStringWidth()
        if w and not ns:IsSecret(w) and w > 0 then
            item.textWidthBase = w
        else
            item.textWidthBase = item.baseFontSize * 2.0
        end
    end

    local hasIcon = (ns.db.showIcons and opts.icon ~= nil)
    item.hasIcon = hasIcon
    if hasIcon then
        item.icon:SetTexture(opts.icon)
        item.icon:Show()
        -- 暴击图标仅保留紧贴边缘的 1px 属性同色亮细边，不加任何外围半透明方框
        if item.isCrit then
            item.iconBorder:SetColorTexture(r, g, b, 1.00)
        else
            item.iconBorder:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        end
        item.iconBorder:Show()
    else
        item.icon:Hide()
        item.iconBorder:Hide()
    end

    item.hasBox = opts.box and true or false
    if item.hasBox then
        if trackKey == "incoming" then
            -- 玩家自身被攻击/防御特殊徽章：暗红底色 + 100% 亮色边框，一眼区分于打怪输出
            item:SetBackdropColor(math.max(0.20, r * 0.24), g * 0.06, b * 0.08, 0.92)
            item:SetBackdropBorderColor(r, g, b, 1.00)
        else
            item:SetBackdropColor(0.05, 0.04, 0.03, 0.88)
            item:SetBackdropBorderColor(r, g, b, 0.95)
        end
    else
        item:SetBackdropColor(0, 0, 0, 0)
        item:SetBackdropBorderColor(0, 0, 0, 0)
    end

    LayoutItem(item, item.baseFontSize)

    item.anchorFrame = plateFrame
    item.anchorOffsetY = plateFrame and 26 or 0
    item.anchorTopFallback = false

    -- 顶部边界智能保护：当怪物血条贴近屏幕最顶端（距顶边 < 145px）时，
    -- 不再在血条上方弹出（避免飞出屏幕看不见），改为在屏幕顶端靠下一点的位置向下弹出！
    if plateFrame and UIParent.GetTop and plateFrame.GetTop then
        local okU, uiTop = pcall(UIParent.GetTop, UIParent)
        local okP, pTop = pcall(plateFrame.GetTop, plateFrame)
        if okU and okP and uiTop and pTop and not ns:IsSecret(uiTop) and not ns:IsSecret(pTop) then
            if pTop > (uiTop - 145) then
                local okCX, uiCX = pcall(UIParent.GetCenter, UIParent)
                local okPX, pCX = pcall(plateFrame.GetCenter, plateFrame)
                local relX = 0
                if okCX and okPX and uiCX and pCX and not ns:IsSecret(uiCX) and not ns:IsSecret(pCX) then
                    relX = pCX - uiCX
                end
                local maxHalfW = ((UIParent:GetWidth() or 1280) * 0.5) - 100
                if relX > maxHalfW then relX = maxHalfW end
                if relX < -maxHalfW then relX = -maxHalfW end

                item.anchorFrame = nil
                item.anchorTopFallback = true
                item.xOffset = relX + math.random(-18, 18)
                item.extraOffset = 0
                item.anchorOffsetY = -92
                item.dirSign = -1 -- 改为从顶端靠下向视角内侧轻盈浮出
                item.scrollHeight = math.min(item.scrollHeight, 95)

                startX = item.xOffset
                startY = item.extraOffset
            end
        end
    end

    if item.anchorTopFallback then
        item:SetPoint("TOP", UIParent, "TOP", startX, startY + item.anchorOffsetY)
    else
        local anchorTarget = plateFrame or track.holder
        local anchorPoint = plateFrame and "TOP" or "CENTER"
        item:SetPoint(item.align, anchorTarget, anchorPoint, startX, startY + item.anchorOffsetY)
    end
    item:SetAlpha(alphaMult)
    table.insert(list, item)

    if ns.AddFeedEntry and not opts.skipFeed then
        ns:AddFeedEntry(opts)
    end

    if not animFrame:IsShown() then
        animFrame:Show()
    end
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

        local scaleMult = 0.72 -- 适配预览小窗比例
        if s.isAuto then scaleMult = scaleMult * 0.82 end
        if s.off then scaleMult = scaleMult * 0.72 end

        local item = AcquireItem(stageFrame)
        item.elapsed = 0
        item.duration = math.min(1.55, (ns.db.duration or 1.32) * (s.isCrit and critStyle == "sticky" and 1.15 or 0.95))
        item.scrollHeight = 56
        item.dirSign = 1
        item.align = "CENTER"
        item.isCrit = s.isCrit
        item.critScale = ns.db.critScale or 1.38
        item.critStyle = critStyle
        item.motionMode = motionMode
        item.iconBoost = s.off and 0.88 or 1.12
        item.alphaMult = s.off and (ns.db.offTargetAlpha or 0.78) or 1.0
        item.baseFontSize = math.max(13, (ns.db.fontSize or 30) * scaleMult)
        item.isSecret = false
        item.lastFontSize = item.baseFontSize
        item.staticFont = false

        local sx, sy, adir, aamp = ComputeInitialTrajectory("outgoing", {}, motionMode)
        item.xOffset = sx * 0.52
        item.extraOffset = -24 + sy * 0.4
        item.arcDir = adir
        item.arcAmp = aamp * 0.48

        local flags = ns:GetFontFlags()
        local face = ns.db.fontFace or STANDARD_TEXT_FONT
        local r, g, b, a = UnpackColor(color)
        item.text:SetFont(face, item.baseFontSize, flags)
        local formatted = ns:FormatNumber(s.num)
        local pOpts = { text = formatted, isCrit = s.isCrit }
        ApplyItemText(item.text, pOpts, false)
        item.hasGlyphGlow = s.isCrit and true or false
        if item.isCrit then
            local coreR = r + (1.0 - r) * 0.14
            local coreG = g + (1.0 - g) * 0.14
            local coreB = b + (1.0 - b) * 0.14
            local glowR = math.min(1.0, r * 1.12 + 0.06)
            local glowG = math.min(1.0, g * 1.12 + 0.06)
            local glowB = math.min(1.0, b * 1.12 + 0.06)
            item.text:SetTextColor(coreR, coreG, coreB, a)
            item.text:SetShadowOffset(1.4, -1.4)
            item.text:SetShadowColor(glowR, glowG, glowB, 0.55)
            if item.glowText then
                item.glowText:SetFont(face, item.baseFontSize, "")
                ApplyItemText(item.glowText, pOpts, false)
                item.glowText:SetTextColor(glowR, glowG, glowB, 0.45)
                item.glowText:SetShadowOffset(2.6, 2.6)
                item.glowText:SetShadowColor(glowR, glowG, glowB, 0.45)
                item.glowText:Show()
            end
        else
            item.text:SetTextColor(r, g, b, a)
            item.text:SetShadowOffset(1, -1)
            item.text:SetShadowColor(0, 0, 0, 0.90)
            if item.glowText then item.glowText:Hide() end
        end

        local w = item.text:GetStringWidth()
        item.textWidthBase = (w and w > 0) and w or (item.baseFontSize * 2.0)

        item.hasIcon = (ns.db.showIcons and s.icon ~= nil)
        if item.hasIcon then
            item.icon:SetTexture(s.icon)
            item.icon:Show()
            if item.isCrit then
                item.iconBorder:SetColorTexture(r, g, b, 1.00)
            else
                item.iconBorder:SetColorTexture(0.05, 0.05, 0.08, 0.92)
            end
            item.iconBorder:Show()
        else
            item.icon:Hide()
            item.iconBorder:Hide()
        end

        LayoutItem(item, item.baseFontSize)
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
                local cx, cy = EvalTrajectory(it, p)
                StepItemVisuals(it, p, 1.0)
                it:ClearAllPoints()
                it:SetPoint("CENTER", self, "CENTER", cx, cy)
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
            fontScale = 0.92,
            box       = true,
            xOffset   = -88,
        })
    end)

    C_Timer.After(0.68, function()
        ns:AddMessage({
            track     = "incoming",
            text      = "未命中",
            color     = ns.Colors.miss,
            fontScale = 0.98,
            box       = true,
            xOffset   = -18,
        })
    end)

    C_Timer.After(0.48, function()
        ns:AddMessage({
            track     = "cc",
            text      = "节能施法 触发！",
            color     = ns.Colors.proc,
            icon      = "Interface\\Icons\\Spell_Shadow_ManaBurn",
            isCrit    = true,
            box       = true,
            fontScale = 0.96,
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
