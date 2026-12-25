-- CHCombatAlert 配置文件与预设定义 (v2.5.0)
-- 融合 NameplateSCT / ClassicFCT / MSBT / Parrot / ForeverCombatText 优点：
-- 支持 4 种运动轨迹、3 种暴击特效、主次目标缩放与透明度分层、原生 Secret Value 数字格式化、多维实战提醒

local ADDON_NAME, ns = ...
ns.addonName = ADDON_NAME
ns.version = "2.7.5"
ns.DB_VERSION = 18

-- 默认颜色表（RGBA）
ns.Colors = {
    physical   = { 1.00, 1.00, 1.00, 1.00 }, -- 物理白字（如 1184）
    crit       = { 1.00, 0.82, 0.12, 1.00 }, -- 暴击金黄（如 2412）
    spell      = { 1.00, 0.90, 0.35, 1.00 }, -- 法术黄字
    pet        = { 0.82, 0.82, 0.86, 0.95 }, -- 宠物浅灰白（如 504）
    incoming   = { 0.96, 0.27, 0.24, 1.00 }, -- 受到伤害红字（如 -238）
    heal       = { 0.28, 0.92, 0.35, 1.00 }, -- 受到治疗绿字（如 +75）
    healCrit   = { 0.45, 1.00, 0.50, 1.00 }, -- 暴击治疗亮绿
    miss       = { 1.00, 0.44, 0.38, 1.00 }, -- 未命中醒目珊瑚红（远程/混战清晰显眼）
    dodge      = { 0.35, 0.86, 1.00, 1.00 }, -- 躲闪亮青蓝
    parry      = { 1.00, 0.86, 0.28, 1.00 }, -- 招架亮金黄
    block      = { 1.00, 0.65, 0.22, 1.00 }, -- 格挡亮橙黄
    immune     = { 0.96, 0.46, 1.00, 1.00 }, -- 免疫电光洋红
    resist     = { 0.94, 0.50, 1.00, 1.00 }, -- 抵抗醒目电光紫（不再与冰霜蓝混淆）
    interrupt  = { 0.38, 0.88, 1.00, 1.00 }, -- 打断亮青
    absorb     = { 0.92, 0.62, 1.00, 1.00 }, -- 吸收亮粉紫
    combat     = { 1.00, 0.68, 0.22, 1.00 }, -- 进/出战斗橙金
    lowHealth  = { 1.00, 0.22, 0.22, 1.00 }, -- 低血量红警告
    lowMana    = { 0.30, 0.65, 1.00, 1.00 }, -- 低蓝量蓝警告
    cc         = { 1.00, 0.38, 0.22, 1.00 }, -- 受控警告橙红
    proc       = { 1.00, 0.85, 0.25, 1.00 }, -- 触发金黄
    ready      = { 0.45, 0.96, 0.78, 1.00 }, -- 技能就绪青绿
    execute    = { 1.00, 0.28, 0.32, 1.00 }, -- 斩杀阶段猩红金
    kill       = { 1.00, 0.76, 0.18, 1.00 }, -- 击杀反馈亮金
    summary    = { 0.88, 0.90, 0.98, 1.00 }, -- 战斗小结浅银
    gainXP     = { 0.68, 0.55, 1.00, 1.00 }, -- 经验淡紫
    gainHonor  = { 1.00, 0.76, 0.20, 1.00 }, -- 荣誉金色
    gainRep    = { 0.45, 0.86, 1.00, 1.00 }, -- 声望天蓝
    gainMoney  = { 1.00, 0.84, 0.15, 1.00 }, -- 金币亮黄
    gainLoot   = { 0.92, 0.92, 0.96, 1.00 }, -- 拾取白色
    gainSkill  = { 0.35, 0.78, 1.00, 1.00 }, -- 技能提升蓝色
    schools = {
        [1]  = { 1.00, 1.00, 1.00, 1.00 }, -- 物理
        [2]  = { 1.00, 0.92, 0.48, 1.00 }, -- 神圣
        [4]  = { 1.00, 0.48, 0.18, 1.00 }, -- 火焰
        [8]  = { 0.38, 0.92, 0.38, 1.00 }, -- 自然
        [16] = { 0.45, 0.82, 1.00, 1.00 }, -- 冰霜
        [32] = { 0.68, 0.48, 1.00, 1.00 }, -- 暗影
        [64] = { 1.00, 0.65, 0.95, 1.00 }, -- 奥术
    },
}

-- 6 条独立滚动轨道
ns.TrackDefs = {
    {
        key   = "outgoing",
        label = "输出伤害轨道",
        desc  = "血条正上方动感浮出（主目标与特殊反馈）",
        color = { 1.00, 0.82, 0.12 },
        dir   = "UP",
        align = "CENTER",
        scale = 1.15,
    },
    {
        key   = "incoming",
        label = "受到伤害轨道",
        desc  = "角色左侧靠右下坠",
        color = { 0.96, 0.27, 0.24 },
        dir   = "DOWN",
        align = "RIGHT",
        scale = 1.00,
    },
    {
        key   = "heal",
        label = "受到治疗轨道",
        desc  = "角色左侧靠右上浮",
        color = { 0.28, 0.92, 0.35 },
        dir   = "UP",
        align = "RIGHT",
        scale = 0.94,
    },
    {
        key   = "alerts",
        label = "提醒状态轨道",
        desc  = "上方居中状态提示（进出战斗/技能就绪/打断）",
        color = { 0.72, 0.78, 0.95 },
        dir   = "UP",
        align = "CENTER",
        scale = 0.95,
    },
    {
        key   = "gain",
        label = "收益信息轨道",
        desc  = "右下方靠右堆叠（经验/金币/声望/荣誉）",
        color = { 0.68, 0.55, 1.00 },
        dir   = "UP",
        align = "RIGHT",
        scale = 0.68,
    },
    {
        key   = "cc",
        label = "受控与触发框",
        desc  = "顶部醒目金框提醒（受控/技能触发/低血量）",
        color = { 1.00, 0.45, 0.22 },
        dir   = "UP",
        align = "CENTER",
        scale = 0.85,
    },
}

-- 运动轨迹选项说明
ns.MotionStyles = {
    { key = "fountain", label = "喷泉弧线", desc = "5 槽位扇形错落 + 丝滑渐进加速外抛（默认推荐）" },
    { key = "split",    label = "左右分流", desc = "向目标两侧对称划出优雅弧线，完全不挡目标中心" },
    { key = "burst",    label = "烟花散射", desc = "多角度放射弹出后缓停消散，AoE 打击感极强" },
    { key = "classic",  label = "经典直上", desc = "ClassicFCT 风格，微距错落平稳上浮，克制清爽" },
}

-- 暴击强调风格说明
ns.CritStyles = {
    { key = "pop",    label = "弹性炸裂", desc = "三段式弹簧放大回弹，清晰干脆" },
    { key = "shake",  label = "震动冲击", desc = "ClassicFCT 招牌：放大弹出瞬间伴随高频微幅打击震动" },
    { key = "sticky", label = "悬停醒目", desc = "MSBT 招牌：暴击在黄金阅读区悬停更久，醒目易读（默认推荐）" },
}

-- 内置三种预设：紧凑 / 均衡 / 大字
ns.Presets = {
    compact = {
        name = "紧凑",
        desc = "字号适中、节奏轻快，适合小屏幕或高密度团战",
        settings = {
            fontSize     = 28,
            critScale    = 1.45,
            iconScale    = 1.00,
            lineSpacing  = 32,
            scrollSpeed  = 1.00,
            duration     = 1.22,
            scrollHeight = 128,
            maxLines     = 10,
            tracks = {
                outgoing = { x =    0, y = 125 },
                incoming = { x = -140, y = -20 },
                heal     = { x = -140, y =  45 },
                alerts   = { x =    0, y = 155 },
                gain     = { x =  280, y = -180 },
                cc       = { x =    0, y = 265 },
            },
        },
    },
    balanced = {
        name = "均衡",
        desc = "近战远程兼顾，字体图标清晰饱满，主次分明",
        settings = {
            fontSize     = 36,
            critScale    = 1.60,
            iconScale    = 1.08,
            lineSpacing  = 42,
            scrollSpeed  = 0.98,
            duration     = 1.36,
            scrollHeight = 168,
            maxLines     = 8,
            tracks = {
                outgoing = { x =    0, y = 140 },
                incoming = { x = -150, y = -20 },
                heal     = { x = -150, y =  50 },
                alerts   = { x =    0, y = 175 },
                gain     = { x =  300, y = -200 },
                cc       = { x =    0, y = 285 },
            },
        },
    },
    large = {
        name = "大字",
        desc = "字号更大、暴击弹出更醒目，远程团战视觉冲击力强",
        settings = {
            fontSize     = 42,
            critScale    = 1.70,
            iconScale    = 1.12,
            lineSpacing  = 48,
            scrollSpeed  = 0.92,
            duration     = 1.50,
            scrollHeight = 185,
            maxLines     = 7,
            tracks = {
                outgoing = { x =    0, y = 155 },
                incoming = { x = -165, y = -15 },
                heal     = { x = -165, y =  60 },
                alerts   = { x =    0, y = 190 },
                gain     = { x =  320, y = -210 },
                cc       = { x =    0, y = 305 },
            },
        },
    },
}

-- 默认全局配置
ns.Defaults = {
    dbVersion        = ns.DB_VERSION,
    enabled          = true,
    replaceBlizzard  = true,
    blizzardSaved    = {},
    preset           = "balanced",

    -- 外观与动画（v2.5 增强）
    motionStyle      = "fountain", -- "fountain" | "split" | "burst" | "classic"
    critStyle        = "sticky",   -- "pop" | "shake" | "sticky"
    critMark         = false,      -- 暴击数字后附加 "!" 感叹号
    iconSide         = "LEFT",     -- "LEFT" | "RIGHT"
    outlineMode      = "NONE",     -- "OUTLINE" | "THICKOUTLINE" | "NONE"
    offTargetAlpha   = 0.78,       -- 副目标透明度（突出当前主目标）
    plateAnchor      = true,       -- 副目标 AoE 直接锚定到对应怪物姓名板上方

    showIcons        = true,
    showPetDamage    = true,
    filterOthers     = true,
    showSchoolColors = true,       -- 默认开启法术系别配色（火焰橙/冰霜蓝/自然绿/暗影紫/神圣金，视觉质感大幅提升！）
    showOverheal     = false,
    showMisses       = true,
    showAbsorbs      = true,
    numberFormat     = "short",    -- "plain" | "comma" | "short"
    useOutline       = false,
    fontFace         = STANDARD_TEXT_FONT,
    alpha            = 1.0,
    fontSize         = 36,
    critScale        = 1.60,
    iconScale        = 1.08,
    lineSpacing      = 42,
    scrollSpeed      = 0.98,
    duration         = 1.36,
    scrollHeight     = 168,
    maxLines         = 8,

    -- 提醒功能（v2.5 新增被动 Buff 触发、斩杀阶段、目标击杀、DPS 战报）
    alert = {
        all            = true,
        combat         = true,  -- 进入/离开战斗
        summary        = true,  -- 战斗结束时长 + DPS 战报小结
        interrupts     = true,  -- 打断提醒
        cc             = true,  -- 受控提醒
        ccSound        = true,  -- 受控提示音
        procs          = true,  -- 技能发光与被动 Buff 触发（节能施法/夜幕/乱舞等）
        procSound      = false, -- 触发提示音
        ready          = true,  -- 长 CD 技能就绪提醒
        readyMin       = 20,    -- 最小冷却阈值（秒）
        execute        = true,  -- 目标 <= 20% 血量斩杀阶段提醒
        kills          = false, -- 目标击杀提示
        lowHealth      = true,  -- 低血量警告
        lowHealthPct   = 30,    -- 低血量阈值 (%)
        lowHealthSound = true,  -- 低血量提示音
        lowMana        = false, -- 低蓝量警告（法系）
        lowManaPct     = 20,    -- 低蓝量阈值 (%)
    },

    -- 收益信息
    gain = {
        honor = true,
        xp    = true,
        rep   = true,
        money = true,
        skill = true,
        loot  = false,
    },

    -- 战斗信息流（v2.5 带真实图标 + Secret 伤害渲染 + 实时 DPS 栏）
    feed = {
        show     = false,
        locked   = false,
        showTime = true,
        showDPS  = true,
        maxRows  = 80,
        width    = 310,
        height   = 236,
        opacity  = 0.86,
        x        = 345,
        y        = 40,
    },

    -- 小地图按钮
    minimap = {
        show  = true,
        angle = 225,
    },

    tracks = {
        outgoing = { x =    0, y = 140 },
        incoming = { x = -150, y = -20 },
        heal     = { x = -150, y =  50 },
        alerts   = { x =    0, y = 175 },
        gain     = { x =  300, y = -200 },
        cc       = { x =    0, y = 285 },
    },
}

local function DeepCopy(src)
    if type(src) ~= "table" then return src end
    local dst = {}
    for k, v in pairs(src) do
        dst[k] = DeepCopy(v)
    end
    return dst
end
ns.DeepCopy = DeepCopy

local function ApplyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then
                target[k] = {}
            end
            ApplyDefaults(target[k], v)
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

function ns:InitDB()
    if type(CHCombatAlert_DB) ~= "table" then
        CHCombatAlert_DB = {}
    end
    local prevVersion = CHCombatAlert_DB.dbVersion or 1
    ApplyDefaults(CHCombatAlert_DB, ns.Defaults)
    ns.db = CHCombatAlert_DB

    -- 平滑迁移：保留用户已调好的轨道位置与速度，升级至新默认视觉风格
    if prevVersion < ns.DB_VERSION then
        ns.db.dbVersion = ns.DB_VERSION
        if prevVersion < 14 then
            ns:ApplyPreset(ns.db.preset or "balanced")
        end
        if prevVersion < 16 then
            ns.db.critStyle = "sticky"
            ns.db.outlineMode = "NONE"
            ns.db.useOutline = false
            ns.db.showSchoolColors = true
            ns.db.numberFormat = "short"
        end
        if prevVersion < 17 then
            -- 兼顾远程职业（术士/法师/暗牧/猎人），默认字号与图标比例整体放大
            ns.db.fontSize = 36
            ns.db.critScale = 1.60
            ns.db.iconScale = 1.08
            ns.db.lineSpacing = 42
            ns.db.duration = 1.36
            ns.db.scrollHeight = 168
        elseif prevVersion < 18 then
            -- 默认进一步放大暴击字号倍率（配合纯字形无背景框外发光）
            ns.db.critScale = 1.60
        end
        if ns.db.outlineMode == nil then
            ns.db.outlineMode = ns.db.useOutline and "OUTLINE" or "NONE"
        end
    end
end

function ns:GetFontFlags()
    if not ns.db then return "" end
    local mode = ns.db.outlineMode
    if mode == "THICKOUTLINE" then
        return "THICKOUTLINE"
    elseif mode == "NONE" or ns.db.useOutline == false then
        return ""
    end
    return "OUTLINE"
end

function ns:GetTrackDefaultPos(trackKey)
    local presetKey = (ns.db and ns.db.preset) or "balanced"
    local preset = ns.Presets[presetKey] or ns.Presets.balanced
    local pos = preset.settings.tracks[trackKey] or ns.Defaults.tracks[trackKey]
    if pos then
        return pos.x, pos.y
    end
    return 0, 0
end

function ns:ApplyPreset(presetKey)
    local preset = ns.Presets[presetKey]
    if not preset then return false end
    ns.db.preset = presetKey
    for k, v in pairs(preset.settings) do
        if k == "tracks" then
            for trackKey, pos in pairs(v) do
                ns.db.tracks[trackKey] = ns.db.tracks[trackKey] or {}
                ns.db.tracks[trackKey].x = pos.x
                ns.db.tracks[trackKey].y = pos.y
            end
        else
            ns.db[k] = v
        end
    end
    if ns.UpdateTrackPositions then
        ns:UpdateTrackPositions()
    end
    return true
end

function ns:ResetDB()
    local saved = ns.db and ns.db.blizzardSaved or {}
    CHCombatAlert_DB = DeepCopy(ns.Defaults)
    CHCombatAlert_DB.blizzardSaved = saved
    ns.db = CHCombatAlert_DB
    if ns.UpdateTrackPositions then
        ns:UpdateTrackPositions()
    end
    if ns.ApplyBlizzardSCT then
        ns:ApplyBlizzardSCT(true)
    end
    if ns.UpdateFeedAppearance then
        ns:UpdateFeedAppearance()
    end
    if ns.UpdateMinimapButton then
        ns:UpdateMinimapButton()
    end
end

-- 检测是否为暴雪 Secret Value（受保护值，不能在 Lua 中做比较/算术/直接字符串拼接）
function ns:IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

-- 数字千分位格式化（普通 Lua 数字用）
local function FormatComma(n)
    local s = tostring(math.floor(n + 0.5))
    local left, num, right = s:match("^([^%d]*%d)(%d*)(.-)$")
    if not left then return s end
    return left .. (num:reverse():gsub("(%d%d%d)", "%1,"):reverse()) .. right
end

-- 数字格式化：同时兼容普通数字与 WoW 12.x / Forever (16001) 的 Secret Value！
-- 对于 Secret Value，调用暴雪 C 级原生函数 BreakUpLargeNumbers / AbbreviateLargeNumbers 安全转换
function ns:FormatNumber(num)
    if num == nil then return "0" end
    local fmt = (ns.db and ns.db.numberFormat) or "short"

    if ns:IsSecret(num) then
        if fmt == "comma" and BreakUpLargeNumbers then
            local ok, res = pcall(BreakUpLargeNumbers, num)
            if ok and res ~= nil then return res end
        elseif fmt == "short" and AbbreviateLargeNumbers then
            local ok, res = pcall(AbbreviateLargeNumbers, num)
            if ok and res ~= nil then return res end
        end
        return num
    end

    if type(num) ~= "number" then
        return tostring(num)
    end

    if fmt == "short" then
        if num >= 100000000 then
            return string.format("%.1f亿", num / 100000000)
        elseif num >= 10000 then
            return string.format("%.1f万", num / 10000)
        end
        return tostring(math.floor(num + 0.5))
    elseif fmt == "comma" then
        return FormatComma(num)
    end
    return tostring(math.floor(num + 0.5))
end

-- DPS 专用格式化（始终不保留小数，兼容 Secret Value）
function ns:FormatDPS(num)
    if num == nil then return "0" end
    if ns:IsSecret(num) then
        return num
    end
    if type(num) ~= "number" then
        return tostring(num)
    end
    local rounded = math.floor(num + 0.5)
    local fmt = (ns.db and ns.db.numberFormat) or "short"
    if fmt == "comma" then
        return FormatComma(rounded)
    end
    return tostring(rounded)
end

-- 金币格式化
function ns:FormatMoney(copper)
    if not copper or copper <= 0 then return "0铜" end
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then table.insert(parts, g .. "金") end
    if s > 0 then table.insert(parts, s .. "银") end
    if c > 0 or #parts == 0 then table.insert(parts, c .. "铜") end
    return table.concat(parts, "")
end

-- 兼容新旧客户端的法术图标与名称获取
function ns:GetSpellIcon(spellId)
    if not spellId or ns:IsSecret(spellId) then return nil end
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, tex = pcall(C_Spell.GetSpellTexture, spellId)
        if ok then return tex end
    elseif GetSpellTexture then
        local ok, tex = pcall(GetSpellTexture, spellId)
        if ok then return tex end
    end
    return nil
end

function ns:GetSpellName(spellId)
    if not spellId or ns:IsSecret(spellId) then return nil end
    if C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, spellId)
        if ok then return name end
    elseif GetSpellInfo then
        local ok, name = pcall(GetSpellInfo, spellId)
        if ok then return name end
    end
    return nil
end

function ns:GetAutoAttackIcon()
    return "Interface\\Icons\\INV_Sword_04"
end

-- 读取 C_DamageMeter 当前战斗本地玩家的总伤与 DPS（WoW Forever 16001 原生支持）
function ns:GetPlayerMeterStats()
    if not (C_DamageMeter and C_DamageMeter.GetCombatSessionFromType and Enum and Enum.DamageMeterSessionType and Enum.DamageMeterType) then
        return nil, nil
    end
    if C_DamageMeter.IsDamageMeterAvailable then
        local okAvail, avail = pcall(C_DamageMeter.IsDamageMeterAvailable)
        if not okAvail or ns:IsSecret(avail) or not avail then
            return nil, nil
        end
    end
    local ok, session = pcall(
        C_DamageMeter.GetCombatSessionFromType,
        Enum.DamageMeterSessionType.Current,
        Enum.DamageMeterType.DamageDone
    )
    if not ok or type(session) ~= "table" or ns:IsSecret(session) then
        return nil, nil
    end
    local sources = session.combatSources
    if type(sources) ~= "table" or ns:IsSecret(sources) then
        return nil, nil
    end
    for _, src in ipairs(sources) do
        if type(src) == "table" and not ns:IsSecret(src) then
            local isMe = src.isLocalPlayer
            if not ns:IsSecret(isMe) and isMe == true then
                return src.totalAmount, src.amountPerSecond
            end
        end
    end
    return nil, nil
end

function ns:PlayAlertSound(kind)
    if not PlaySound or not SOUNDKIT then return end
    if kind == "cc" then
        pcall(PlaySound, SOUNDKIT.RAID_WARNING or 8959, "Master")
    elseif kind == "lowHealth" then
        pcall(PlaySound, SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST or 846, "Master")
    elseif kind == "proc" then
        pcall(PlaySound, SOUNDKIT.UI_BONUS_LOOT_ROLL_START or 31579, "Master")
    elseif kind == "execute" then
        pcall(PlaySound, SOUNDKIT.UI_RAID_BOSS_WHISPER_WARNING or 37666, "Master")
    end
end

function ns:Print(msg)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cFFFFD100[CH 战斗文字]|r " .. tostring(msg))
    end
end
