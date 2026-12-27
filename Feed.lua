-- CHCombatAlert 战斗信息流窗口 (Combat Feed v2.5.0)
-- 全面升级：
-- 1. 自定义行渲染（每行带真实法术小图标 + SetFormattedText 原生渲染 Secret 伤害/治疗真实数字！）
-- 2. 顶部集成 C_DamageMeter 实时战斗计时 + 总伤 + 秒伤 (DPS) 状态栏
-- 3. 支持鼠标滚轮回翻 100 条历史记录、一键清空、暗黑金边主题

local _, ns = ...

local feedFrame
local meterText
local rowWidgets = {}
local history = {}
local scrollOffset = 0 -- 0 表示停在最新底部，>0 表示向上回翻了多少行

local ROW_HEIGHT = 17
local MAX_VISIBLE_ROWS = 20

local TRACK_TAGS = {
    outgoing = { tag = "输出", hex = "FFD120" },
    incoming = { tag = "受击", hex = "F5453E" },
    heal     = { tag = "治疗", hex = "47EB59" },
    alerts   = { tag = "提醒", hex = "A8C8FF" },
    gain     = { tag = "收益", hex = "C79CFF" },
    cc       = { tag = "警告", hex = "FF6E3A" },
}

local function RGBToHex(c)
    if not c then return "FFFFFF" end
    local r = math.floor((c[1] or 1) * 255 + 0.5)
    local g = math.floor((c[2] or 1) * 255 + 0.5)
    local b = math.floor((c[3] or 1) * 255 + 0.5)
    return string.format("%02X%02X%02X", r, g, b)
end

local function VisibleRowCount()
    if not feedFrame then return 10 end
    local h = feedFrame:GetHeight() or 236
    return math.max(5, math.min(MAX_VISIBLE_ROWS, math.floor((h - 34) / ROW_HEIGHT)))
end

local function RefreshFeedRows()
    if not feedFrame or not feedFrame:IsShown() then return end
    local visCount = VisibleRowCount()
    local total = #history
    local maxOffset = math.max(0, total - visCount)
    if scrollOffset > maxOffset then scrollOffset = maxOffset end
    if scrollOffset < 0 then scrollOffset = 0 end

    local startIndex = math.max(1, total - visCount - scrollOffset + 1)

    for i = 1, MAX_VISIBLE_ROWS do
        local row = rowWidgets[i]
        if row then
            if i <= visCount then
                local entry = history[startIndex + i - 1]
                if entry then
                    if entry.icon then
                        row.icon:SetTexture(entry.icon)
                        row.icon:Show()
                        row.text:SetPoint("LEFT", row, "LEFT", 18, 0)
                    else
                        row.icon:Hide()
                        row.text:SetPoint("LEFT", row, "LEFT", 2, 0)
                    end

                    if entry.args then
                        pcall(row.text.SetFormattedText, row.text, entry.fmt, unpack(entry.args))
                    elseif entry.isSecret then
                        pcall(row.text.SetFormattedText, row.text, entry.fmt, entry.secretVal)
                    else
                        row.text:SetText(entry.plainText)
                    end
                    row:Show()
                else
                    row:Hide()
                end
            else
                row:Hide()
            end
        end
    end
end

-- 刷新标题栏实时战斗计时与 DPS
local combatStartAt = nil
local meterAcc = 0

local function UpdateMeterHeader()
    if not meterText or not ns.db or not ns.db.feed then return end
    if not ns.db.feed.showDPS then
        meterText:SetText("")
        return
    end
    local total, dps = ns:GetPlayerMeterStats()
    if total == nil and dps == nil then
        if combatStartAt then
            local sec = math.max(0, GetTime() - combatStartAt)
            meterText:SetText(string.format("|cFF99A8B8%d:%02d|r", math.floor(sec / 60), math.floor(sec % 60)))
        else
            meterText:SetText("")
        end
        return
    end

    local fmtTotal = ns:FormatNumber(total)
    local fmtDps = ns:FormatDPS(dps)
    local isTotalSec = ns:IsSecret(fmtTotal)
    local isDpsSec = ns:IsSecret(fmtDps)
    local prefix = ""
    if combatStartAt then
        local sec = math.max(0, GetTime() - combatStartAt)
        prefix = string.format("|cFF99A8B8%d:%02d|r · ", math.floor(sec / 60), math.floor(sec % 60))
    end
    if isTotalSec or isDpsSec then
        local totalPh = isTotalSec and "%s" or tostring(fmtTotal)
        local dpsPh = isDpsSec and "%.0f" or tostring(fmtDps)
        if isTotalSec and isDpsSec then
            meterText:SetFormattedText(prefix .. "|cFFFFD100" .. totalPh .. "|r (|cFF55E0FF" .. dpsPh .. "/s|r)", fmtTotal, fmtDps)
        elseif isTotalSec then
            meterText:SetFormattedText(prefix .. "|cFFFFD100" .. totalPh .. "|r (|cFF55E0FF" .. dpsPh .. "/s|r)", fmtTotal)
        else
            meterText:SetFormattedText(prefix .. "|cFFFFD100" .. totalPh .. "|r (|cFF55E0FF" .. dpsPh .. "/s|r)", fmtDps)
        end
    else
        meterText:SetText(prefix .. "|cFFFFD100" .. tostring(fmtTotal) .. "|r (|cFF55E0FF" .. tostring(fmtDps) .. "/s|r)")
    end
end

function ns:InitFeed()
    if feedFrame then return end

    feedFrame = CreateFrame("Frame", "CHCombatAlert_FeedFrame", UIParent, "BackdropTemplate")
    feedFrame:SetSize(310, 236)
    feedFrame:SetPoint("CENTER", UIParent, "CENTER", 345, 40)
    feedFrame:SetFrameStrata("LOW")
    feedFrame:SetClampedToScreen(true)
    feedFrame:SetMovable(true)
    feedFrame:EnableMouse(true)
    feedFrame:EnableMouseWheel(true)
    feedFrame:RegisterForDrag("LeftButton")
    feedFrame:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
        insets   = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    feedFrame:SetBackdropColor(0.06, 0.06, 0.09, 0.86)
    feedFrame:SetBackdropBorderColor(0.85, 0.70, 0.22, 0.72)

    feedFrame:SetScript("OnDragStart", function(self)
        if ns.db and ns.db.feed and ns.db.feed.locked then return end
        self:StartMoving()
    end)
    feedFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local cx, cy = self:GetCenter()
        local ux, uy = UIParent:GetCenter()
        if cx and cy and ux and uy and ns.db and ns.db.feed then
            ns.db.feed.x = math.floor((cx - ux) + 0.5)
            ns.db.feed.y = math.floor((cy - uy) + 0.5)
        end
    end)

    feedFrame:SetScript("OnMouseWheel", function(_, delta)
        if delta > 0 then
            scrollOffset = scrollOffset + 2
        else
            scrollOffset = math.max(0, scrollOffset - 2)
        end
        RefreshFeedRows()
    end)

    -- 标题栏
    local header = CreateFrame("Frame", nil, feedFrame)
    header:SetHeight(24)
    header:SetPoint("TOPLEFT", feedFrame, "TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", feedFrame, "TOPRIGHT", -1, -1)

    local headerBg = header:CreateTexture(nil, "BACKGROUND")
    headerBg:SetAllPoints()
    headerBg:SetColorTexture(0.12, 0.12, 0.16, 0.92)

    local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("LEFT", header, "LEFT", 8, 0)
    title:SetText("|cFFFFD100战斗信息流|r")

    local closeBtn = CreateFrame("Button", nil, header)
    closeBtn:SetSize(18, 18)
    closeBtn:SetPoint("RIGHT", header, "RIGHT", -4, 0)
    closeBtn:SetNormalFontObject("GameFontHighlightSmall")
    closeBtn:SetText("×")
    closeBtn:SetScript("OnClick", function()
        if ns.db and ns.db.feed then
            ns.db.feed.show = false
        end
        ns:UpdateFeedAppearance()
        if ns.RefreshOptions then ns:RefreshOptions() end
    end)

    local clearBtn = CreateFrame("Button", nil, header)
    clearBtn:SetSize(34, 18)
    clearBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)
    clearBtn:SetNormalFontObject("GameFontHighlightSmall")
    clearBtn:SetText("清空")
    clearBtn:SetScript("OnClick", function()
        history = {}
        scrollOffset = 0
        RefreshFeedRows()
    end)

    meterText = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    meterText:SetPoint("RIGHT", clearBtn, "LEFT", -6, 0)
    meterText:SetJustifyH("RIGHT")

    -- 创建可视行池
    for i = 1, MAX_VISIBLE_ROWS do
        local row = CreateFrame("Frame", nil, feedFrame)
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", feedFrame, "TOPLEFT", 8, -28 - (i - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", feedFrame, "TOPRIGHT", -8, -28 - (i - 1) * ROW_HEIGHT)

        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(14, 14)
        icon:SetPoint("LEFT", row, "LEFT", 0, 0)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.icon = icon

        local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("LEFT", row, "LEFT", 18, 0)
        text:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        text:SetJustifyH("LEFT")
        text:SetWordWrap(false)
        row.text = text

        row:Hide()
        rowWidgets[i] = row
    end

    -- 监听进出战斗与 DPS 更新刷新头部统计
    feedFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
    feedFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    pcall(feedFrame.RegisterEvent, feedFrame, "DAMAGE_METER_COMBAT_SESSION_UPDATED")

    feedFrame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_REGEN_DISABLED" then
            combatStartAt = GetTime()
            UpdateMeterHeader()
        elseif event == "PLAYER_REGEN_ENABLED" then
            UpdateMeterHeader()
            combatStartAt = nil
        elseif event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
            UpdateMeterHeader()
        end
    end)

    feedFrame:SetScript("OnUpdate", function(_, elapsed)
        if not combatStartAt then return end
        meterAcc = meterAcc + elapsed
        if meterAcc >= 0.5 then
            meterAcc = 0
            UpdateMeterHeader()
        end
    end)

    feedFrame:Hide()
    ns:UpdateFeedAppearance()
end

function ns:UpdateFeedAppearance()
    if not feedFrame or not ns.db or not ns.db.feed then return end
    local cfg = ns.db.feed
    feedFrame:SetSize(cfg.width or 310, cfg.height or 236)
    feedFrame:ClearAllPoints()
    feedFrame:SetPoint("CENTER", UIParent, "CENTER", cfg.x or 345, cfg.y or 40)
    feedFrame:SetBackdropColor(0.06, 0.06, 0.09, cfg.opacity or 0.86)
    if ns.db.enabled and cfg.show then
        feedFrame:Show()
        UpdateMeterHeader()
        RefreshFeedRows()
    else
        feedFrame:Hide()
    end
end

function ns:ToggleFeed()
    if not ns.db then ns:InitDB() end
    ns.db.feed.show = not ns.db.feed.show
    if not feedFrame then ns:InitFeed() end
    ns:UpdateFeedAppearance()
    if ns.RefreshOptions then ns:RefreshOptions() end
end

-- 向战斗信息流记录一条消息（支持携带法术图标与原生渲染 Secret 伤害/治疗真实数值！）
-- 窗口隐藏时直接跳过字符串格式化与历史表维护，实现零隐藏后台开销！
function ns:AddFeedEntry(opts)
    if not ns.db or not ns.db.feed then return end
    if not (feedFrame and feedFrame:IsShown()) then return end
    if not opts or opts.text == nil then return end

    local isSecret = (opts.isSecret == true) or ns:IsSecret(opts.text)
    local tagInfo = TRACK_TAGS[opts.track] or TRACK_TAGS.alerts
    local timePrefix = ""
    if ns.db.feed.showTime and date then
        timePrefix = "|cFF777788" .. date("%H:%M:%S") .. "|r "
    end
    local tagStr = string.format("|cFF%s[%s]|r ", tagInfo.hex, tagInfo.tag)
    local bodyHex = RGBToHex(opts.color)
    local prefix = (type(opts.prefix) == "string") and opts.prefix or ""
    local suffix = (type(opts.suffix) == "string") and opts.suffix or ""
    local critMark = opts.isCrit and " |cFFFFD100★暴击|r" or ""

    local entry = {
        icon = opts.icon,
        isSecret = isSecret,
    }

    if opts.format and opts.args then
        entry.fmt = timePrefix .. tagStr .. "|cFF" .. bodyHex .. opts.format .. "|r" .. critMark
        entry.args = opts.args
    elseif isSecret then
        entry.fmt = timePrefix .. tagStr .. "|cFF" .. bodyHex .. prefix .. "%s" .. suffix .. "|r" .. critMark
        entry.secretVal = opts.text
    else
        entry.plainText = timePrefix .. tagStr .. "|cFF" .. bodyHex .. prefix .. tostring(opts.text) .. suffix .. "|r" .. critMark
    end

    table.insert(history, entry)
    local maxRows = (ns.db.feed.maxRows or 80)
    while #history > maxRows do
        table.remove(history, 1)
    end

    if feedFrame and feedFrame:IsShown() then
        RefreshFeedRows()
    end
end
