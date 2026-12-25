-- CHCombatAlert 战斗事件监听与解析模块
-- 适配 WoW Forever (16001) 客户端限制：
-- 1. 不使用受限的 COMBAT_LOG_EVENT_UNFILTERED
-- 2. 兼容 secret value（秘密值）：绝不对伤害/治疗数值做 >0 比较、算术或字符串拼接，直接交给 FontString:SetText 渲染

local _, ns = ...

local eventFrame = CreateFrame("Frame", "CHCombatAlert_CombatLogFrame")

local function Dbg(msg)
    if ns.debugLog then
        print("|cFF55CCFF[CHCT-DBG]|r " .. tostring(msg))
    end
end

-- 魔兽世界国服官方标准译名表（严格区分 DODGE 躲闪 与 EVADE 闪避）
local ACTION_LABELS = {
    MISS    = "未命中",
    DODGE   = "躲闪",   -- 正常物理闪避（玩家/怪物躲闪）
    EVADE   = "闪避",   -- 怪物脱战/卡地形无敌的特殊闪避
    PARRY   = "招架",
    BLOCK   = "格挡",
    DEFLECT = "偏斜",
    IMMUNE  = "免疫",
    RESIST  = "抵抗",
    ABSORB  = "吸收",
    REFLECT = "反射",
}

-- 记录玩家最近施放的【攻击技能】与【治疗技能】（分开记录、一次性消费）
local lastPlayerSpellId = nil
local lastPlayerSpellTime = 0
local lastAnySpellCastId = nil   -- 包含纯 DoT 与元素诅咒/恐惧等所有敌对法术，仅用于准确识别并显示“未命中/抵抗/免疫！”与对应技能图标
local lastAnySpellCastTime = 0
local lastHealSpellId = nil
local lastHealSpellTime = 0
local lastPetSpellId = nil
local lastPetSpellTime = 0
local lastSwingTime = 0
local swingAvailable = false -- 标记是否有一次尚未消费的“玩家本人平砍”
local lastTargetChangeTime = 0
local lastCombatStartTime = 0
local lastTargetHitTime = 0 -- 仅用于当前 target 与指向它的 nameplateN 之间的 0.04s 去重
local lastTargetHitUnit = ""
local lastSpellBurstId = nil    -- 仅 AoE 技能开启图标共享，防止单体技能（如重击）在多只怪上重复贴图标
local lastSpellBurstTime = 0
local lastAoEPassTime = 0       -- 极短 0.20s 同帧多目标放行窗（避免任何群体技能漏掉第 2、3 只怪）
local burstHitUnits = {}        -- 记录本波 AoE 已经消费过该技能图标的单位，防止同一只怪重复贴出多个相同图标！
local lastOutgoingEmit = 0      -- 防止密集同帧涌入过多数字堆成一团
local AOE_BURST_WINDOW = 0.40   -- 同一波 AoE 伤害在 0.40s 内到达时，每只怪各复用 1 次该技能图标
local SPELL_MATCH_WINDOW = 1.80 -- 瞬发/有前摇/远程飞行弹道技能匹配窗口（秒，兼容 36 码暗影箭/火球/灵魂之火）
local SWING_MATCH_WINDOW = 1.40 -- 玩家平砍匹配窗口（秒，兼容熊形态等事件延迟）
local DOT_ACTIVE_WINDOW  = 34.0 -- 活跃 DoT 图标轮换与跟踪有效期（秒，完整覆盖痛苦灾祸/生命虹吸/腐蚀术等 24-30s 持续时间）
local lastChannelCastTime = 0   -- 最近一次施放引导/高频 AoE DoT 技能的时间
local lastDmgDotCastTime  = 0   -- 最近一次【服务器确认成功】施放伤害性 DoT 技能的时间（兼容战斗中 aura.name/spellId 为 secret value）
local isChannelingDmg     = false -- 是否正在引导伤害技能（服务器 CHANNEL_START 确认，STOP 立即清零）
local channelSpellId      = nil
local activeDots         = {}   -- 玩家最近施放的 DoT / 引导技能：[key] = { name, icon, appliedAt, expiresAt, lastTickAt }
local lastDotEmitPerUnit = {}   -- 每个单位最近一次放行 DoT 跳字的时间，防止多人集火时 DoT 疯跳
local knownDotTargets    = {}   -- 按 UnitGUID / unitName 精确记录【确实成功吃过本人伤害性 DoT】的怪物
local activeTargetDots   = {}   -- 绑定当前目标（target / 对应 nameplate）的实时 DoT（兼容 UnitGUID 在 16001 中为 secret/nil！）

local function SafeGetUnitGUID(unit)
    if not unit or not UnitGUID then return nil end
    local ok, g = pcall(UnitGUID, unit)
    if ok and g and not ns:IsSecret(g) and type(g) == "string" and g ~= "" then
        return g
    end
    return nil
end

local function SafeGetUnitName(unit)
    if not unit or not UnitName then return nil end
    local ok, n = pcall(UnitName, unit)
    if ok and n and not ns:IsSecret(n) and type(n) == "string" and n ~= "" then
        return n
    end
    return nil
end

-- 安全布尔调用（防止 16001 客户端中 UnitCanAttack / UnitIsUnit 返回 secret boolean 导致静默报错中断）
-- 必须定义在文件顶部，供 RecordDoTSpell 等函数安全调用！
local function SafeUnitCheck(fn, ...)
    if not fn then return nil end
    local ok, res = pcall(fn, ...)
    if not ok or ns:IsSecret(res) then
        return nil
    end
    return res == true
end

-- 根据未命中/防御动作返回醒目配色
local function GetActionColor(code)
    if code == "DODGE" or code == "EVADE" then return ns.Colors.dodge end
    if code == "PARRY" then return ns.Colors.parry end
    if code == "BLOCK" then return ns.Colors.block end
    if code == "IMMUNE" then return ns.Colors.immune end
    if code == "ABSORB" then return ns.Colors.absorb end
    if code == "RESIST" then return ns.Colors.resist end
    return ns.Colors.miss
end

-- 不同特殊效果的紧凑横向偏移（围绕血条上方伤害文字稍微错开，避免与中心数字重叠）
local function GetActionOffset(code)
    if code == "DODGE" then return -92 end    -- 躲闪：偏左
    if code == "PARRY" then return 92 end     -- 招架：偏右
    if code == "BLOCK" then return -84 end    -- 格挡：偏左
    if code == "MISS"  then return 92 end     -- 未命中：偏右
    if code == "RESIST" then return -80 end   -- 抵抗：偏左
    if code == "ABSORB" then return 80 end    -- 吸收：偏右
    if code == "IMMUNE" then return 88 end    -- 免疫：偏右（避免压住正中的伤害数字）
    return 0                                  -- 闪避/打断：正上方居中
end

-- 玩家自身被打击/防御特殊效果横向错开偏移（位于玩家左侧 incoming 轨道）
local function GetIncomingActionOffset(code)
    if code == "DODGE" then return -24 end
    if code == "PARRY" then return -12 end
    if code == "BLOCK" then return -58 end
    if code == "MISS"  then return -16 end
    if code == "RESIST" then return -28 end
    if code == "ABSORB" then return -8 end
    if code == "IMMUNE" then return -16 end
    return 0
end

-- 活跃 HoT 光环追踪表：[spellId/name] = { icon, tickInterval, lastTickAt, name }
local activeHoTs = {}

-- 常见 HoT 跳字周期（秒）
local function GetHoTTickInterval(name)
    if not name or type(name) ~= "string" then return 3.0 end
    if name:find("愈合", 1, true) or name:find("Regrowth", 1, true) then
        return 3.0
    elseif name:find("回春", 1, true) or name:find("Rejuv", 1, true) then
        return 3.0
    elseif name:find("恢复", 1, true) or name:find("Renew", 1, true) then
        return 3.0
    elseif name:find("生命绽放", 1, true) or name:find("Lifebloom", 1, true) then
        return 1.0
    elseif name:find("野性成长", 1, true) or name:find("Wild Growth", 1, true) then
        return 1.0
    end
    return 3.0
end

local HOT_KEYWORDS = {
    "回春", "愈合", "恢复", "生命绽放", "野性成长", "狂暴回复", "宁静",
    "Rejuv", "Regrowth", "Renew", "Lifebloom", "Wild Growth", "Frenzied", "Tranquility",
}

local function IsHoTName(name)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(HOT_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 扫描玩家身上的增益光环，更新活跃 HoT 列表
local function ScanPlayerHoTs()
    local seen = {}
    local now = GetTime()

    for i = 1, 40 do
        local name, icon, spellId
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if ok and type(aura) == "table" then
                name = aura.name
                icon = aura.icon
                spellId = aura.spellId
            else
                break
            end
        elseif UnitBuff then
            local bName, bIcon, _, _, _, _, _, _, _, bSpellId = UnitBuff("player", i)
            if not bName then break end
            name, icon, spellId = bName, bIcon, bSpellId
        else
            break
        end

        if name and not ns:IsSecret(name) and IsHoTName(name) then
            local key = (spellId and not ns:IsSecret(spellId)) and spellId or name
            seen[key] = true
            local existing = activeHoTs[key]
            if existing then
                existing.icon = (icon and not ns:IsSecret(icon)) and icon or existing.icon
            else
                activeHoTs[key] = {
                    name         = name,
                    icon         = (icon and not ns:IsSecret(icon)) and icon or nil,
                    tickInterval = GetHoTTickInterval(name),
                    lastTickAt   = now,
                }
            end
        end
    end

    -- 清除已消失的 HoT
    for k in pairs(activeHoTs) do
        if not seen[k] then
            activeHoTs[k] = nil
        end
    end
end

-- 从玩家身上的活跃 HoT 中挑选最可能产生本次跳字的技能图标（并更新其上次跳字时间）
local function PickBestHoTIcon()
    local now = GetTime()
    local bestKey, bestInfo, bestScore = nil, nil, -999
    for key, info in pairs(activeHoTs) do
        if info.icon then
            local elapsed = now - (info.lastTickAt or 0)
            -- 越接近或超过该 HoT 的跳字周期，得分越高
            local score = elapsed / (info.tickInterval or 3.0)
            if score > bestScore then
                bestScore = score
                bestKey = key
                bestInfo = info
            end
        end
    end
    if bestInfo and bestKey then
        activeHoTs[bestKey].lastTickAt = now
        return bestInfo.icon
    end
    return nil
end

-- 提醒去重（防止 UNIT_COMBAT 与 COMBAT_TEXT_UPDATE 延迟重复触发同一条提示）
local lastAlertKey = ""
local lastAlertTime = 0

-- 通用防御/未命中文字发出函数
-- track: "incoming"（我防住了怪） 或 "outgoing"（怪防住了我，跟伤害同高度浮出）
local function EmitCombatWord(track, code, xOffset, fontScale, icon, extraOpts)
    local label = ACTION_LABELS[code]
    if not label then return end
    local now = GetTime()
    local key = (track or "alerts") .. ":" .. label
    if key == lastAlertKey and (now - lastAlertTime) < 0.55 then
        return
    end
    lastAlertKey = key
    lastAlertTime = now

    local isHighAlert = (track == "outgoing" and (code == "MISS" or code == "RESIST" or code == "IMMUNE" or code == "EVADE" or code == "REFLECT"))
    local text = isHighAlert and (label .. "！") or label
    local finalScale = fontScale or (isHighAlert and 1.18 or 1.05)
    local finalFlags = (track == "incoming" or isHighAlert) and "THICKOUTLINE" or nil

    ns:AddMessage({
        track        = track or "outgoing",
        text         = text,
        color        = GetActionColor(code),
        icon         = icon,
        fontScale    = finalScale,
        fontFlags    = finalFlags,
        box          = true,
        isCrit       = isHighAlert and true or false,
        duration     = isHighAlert and 1.85 or nil,
        plateUnit    = extraOpts and extraOpts.plateUnit or nil,
        isMainTarget = (extraOpts and extraOpts.isMainTarget ~= nil) and extraOpts.isMainTarget or true,
        xOffset      = xOffset or 0,
    })
end

local function EmitAlertOnce(label, color, fontScale, useBox, xOffset)
    if not label then return end
    local now = GetTime()
    local key = "alerts:" .. label
    if key == lastAlertKey and (now - lastAlertTime) < 0.60 then
        return
    end
    lastAlertKey = key
    lastAlertTime = now
    ns:AddMessage({
        track     = "alerts",
        text      = label,
        color     = color,
        fontScale = fontScale or 1.15,
        box       = (useBox ~= false),
        xOffset   = xOffset or 0,
    })
end

-- 安全的法术图标解析（命中后立即消费，确保 1 次施法只对应 1 条技能图标）
local function ResolveOutgoingIcon(isPet)
    local now = GetTime()
    if isPet and lastPetSpellId and (now - lastPetSpellTime) <= SPELL_MATCH_WINDOW then
        local icon = ns:GetSpellIcon(lastPetSpellId)
        lastPetSpellId = nil
        return icon
    end
    if lastPlayerSpellId and (now - lastPlayerSpellTime) <= SPELL_MATCH_WINDOW then
        if lastSwingTime > lastPlayerSpellTime and (now - lastSwingTime) <= 0.20 then
            return ns:GetAutoAttackIcon()
        end
        local icon = ns:GetSpellIcon(lastPlayerSpellId)
        lastPlayerSpellId = nil -- 消费掉，避免下一条平砍/DoT 也复用这个技能图标
        return icon
    end
    return ns:GetAutoAttackIcon()
end

-- 根据伤害系别选择颜色
-- 开启法术系别配色时，暴击不再强制替换成金黄色，而是保留原属性颜色 + 发光光晕特效！
local function GetDamageColor(damageType, isCrit, isPet)
    if isPet then
        return ns.Colors.pet
    end
    if not ns:IsSecret(damageType) and type(damageType) == "number" then
        if ns.db.showSchoolColors and ns.Colors.schools[damageType] then
            return ns.Colors.schools[damageType]
        end
        if isCrit then
            return ns.Colors.crit
        end
        if damageType > 1 then
            return ns.Colors.spell
        end
    end
    if isCrit then
        return ns.Colors.crit
    end
    return ns.Colors.physical
end

-- 判断法术名是否为治疗类技能（防止队友加血时误套用玩家自己的攻击技能图标）
-- 注意：先排除名字容易撞词的伤害/DoT/引导技能（如“吸取生命”“生命虹吸”“吸血鬼之触”“闪电链”“震荡波”等）
local DAMAGE_OVERRIDE_KEYWORDS = {
    "吸取生命", "生命虹吸", "吸取灵魂", "吸取法力", "生命分流",
    "吸血鬼之触", "闪电链", "震荡波", "冲击波", "暗影之怒", "灵魂火",
    "Drain Life", "Siphon Life", "Drain Soul", "Drain Mana", "Life Tap",
    "Vampiric Touch", "Chain Lightning", "Shockwave", "Blast Wave",
}

local HEAL_KEYWORDS = {
    "治疗", "愈合", "回春", "恢复", "圣光", "圣疗", "宁静", "滋养", "绽放",
    "祷言", "狂暴回复", "快速治疗", "强效治疗", "联结治疗", "苦修", "野性成长",
    "复苏", "治疗波", "治疗链", "治疗之涌", "激流", "圣盾", "药水", "绷带", "食物",
    "Heal", "Rejuv", "Regrowth", "Renew", "Flash", "Prayer", "Riptide",
    "Tranquility", "Frenzied", "Lifebloom", "Nourish", "Mending", "Bandage", "Potion",
}

local function IsHealingSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(DAMAGE_OVERRIDE_KEYWORDS) do
        if name:find(kw, 1, true) then
            return false
        end
    end
    for _, kw in ipairs(HEAL_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 全职业 DoT / 持续引导伤害技能关键字（防止后续跳字被 filterOthers 误吞）
local DOT_KEYWORDS = {
    -- 术士
    "折磨", "腐蚀", "痛苦", "痛楚", "献祭", "虹吸", "暗影灼烧", "无常", "吸取", "地狱烈焰", "火焰之雨", "燃尽", "鬼影缠身", "暗影烈焰", "厄运",
    "Torment", "Corruption", "Agony", "Immolate", "Siphon", "Unstable Affliction", "Drain", "Hellfire", "Rain of Fire", "Shadowburn", "Seed", "Haunt", "Shadowflame", "Doom",
    -- 牧师
    "暗言术：痛", "暗言术:痛", "吸血鬼之触", "噬灵瘟疫", "精神鞭笞", "精神灼烧", "神圣之火",
    "Shadow Word: Pain", "Vampiric Touch", "Devouring Plague", "Mind Flay", "Mind Sear", "Holy Fire",
    -- 德鲁伊
    "月火", "虫群", "阳炎", "割裂", "斜掠", "痛击", "飓风", "星辰坠落", "割伤",
    "Moonfire", "Insect Swarm", "Sunfire", "Rip", "Rake", "Thrash", "Hurricane", "Starfall", "Lacerate",
    -- 猎人
    "毒蛇钉刺", "黑箭", "爆炸陷阱", "献祭陷阱", "乱射",
    "Serpent Sting", "Black Arrow", "Explosive Trap", "Immolation Trap", "Volley",
    -- 盗贼
    "绞喉", "毒药", "致命药膏", "流血", "割裂", "毒伤",
    "Garrote", "Rupture", "Deadly Poison",
    -- 战士
    "撕裂", "重伤",
    "Rend", "Deep Wounds",
    -- 法师
    "点燃", "活体炸弹", "燃烧", "暴风雪", "烈焰风暴", "奥术飞弹",
    "Ignite", "Living Bomb", "Combustion", "Blizzard", "Flamestrike", "Arcane Missiles",
    -- 萨满
    "烈焰震击", "地震", "熔岩图腾",
    "Flame Shock", "Earthquake", "Magma Totem",
    -- 圣骑士 / 死亡骑士
    "奉献", "冰霜疫病", "血之疫病", "枯萎凋零",
    "Consecration", "Frost Fever", "Blood Plague", "Death and Decay",
}

local function IsDoTOrChannelSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(DOT_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

local CHANNEL_KEYWORDS = {
    "折磨", "吸取生命", "吸取灵魂", "吸取法力", "地狱烈焰", "火焰之雨",
    "精神鞭笞", "精神灼烧", "暴风雪", "奥术飞弹", "飓风", "乱射", "奉献", "枯萎凋零",
    "Torment", "Drain Life", "Drain Soul", "Drain Mana", "Hellfire", "Rain of Fire",
    "Mind Flay", "Mind Sear", "Blizzard", "Arcane Missiles", "Hurricane", "Volley", "Consecration", "Death and Decay",
}

local function IsChannelSpellName(name)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(CHANNEL_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 无伤害纯工具 / 诅咒 / 控制 / Buff 技能黑名单（绝不触发伤害数字或误贴图标！）
-- 注意：精准写出“元素诅咒/虚弱诅咒”等，绝不误伤伤害技能“痛苦诅咒/厄运诅咒”！
local NON_DAMAGE_KEYWORDS = {
    -- 术士无伤害诅咒与工具
    "元素诅咒", "暗影诅咒", "鲁莽诅咒", "虚弱诅咒", "语言诅咒", "疲劳诅咒",
    "解除诅咒", "驱散诅咒", "恐惧", "放逐", "奴役恶魔", "生命分流", "黑暗契约",
    "魔甲术", "邪甲术", "恶魔皮肤", "侦测隐形", "魔息术", "治疗石", "灵魂石",
    "灵魂碎裂", "召唤", "暗影防护", "感知",
    "Curse of the Elements", "Curse of Shadow", "Curse of Recklessness",
    "Curse of Weakness", "Curse of Tongues", "Curse of Exhaustion",
    "Remove Curse", "Fear", "Banish", "Enslave Demon", "Life Tap", "Dark Pact",
    -- 通用无伤害辅助 / Buff / 控场 / 姿态 / 减伤 / 驱散 / 猎人印记等
    "嘲讽", "低吼", "盾墙", "破釜沉舟", "狂暴之怒", "战斗怒吼", "命令怒吼",
    "挫志怒吼", "挑战怒吼", "盾牌格挡", "法术反射", "变形术", "闷棍", "致盲",
    "闪现", "唤醒", "寒冰屏障", "寒冰护体", "法力护盾", "魔法抑制", "魔法增效",
    "驱散", "净化", "清洁", "消毒", "圣盾", "保护祝福", "自由祝福", "牺牲祝福",
    "拯救祝福", "王者祝福", "力量祝福", "智慧祝福", "庇护祝福", "野性印记",
    "真言术：韧", "真言术:韧", "真言术：盾", "真言术:盾", "心灵之火", "渐隐",
    "心灵尖啸", "沉默", "精神控制", "猎人印记", "假死", "威慑", "逃脱",
    "守护", "水下呼吸", "追踪", "潜行", "消失", "疾跑", "闪避",
    "战栗图腾", "净化图腾", "大地之力图腾", "风怒图腾", "治疗之泉", "法力之泉", "根基图腾",
    "复活", "复生", "起死回生", "传送门", "炉石", "制造", "附魔", "采集",
    "形态", "姿态", "变身", "光环",
    "Taunt", "Growl", "Shield Wall", "Last Stand", "Polymorph", "Sap", "Blind",
    "Blink", "Evocation", "Ice Block", "Ice Barrier", "Mana Shield", "Dispel",
    "Cleanse", "Hunter's Mark", "Feign Death", "Stealth", "Vanish", "Sprint", "Evasion",
}

local function IsNonDamageSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(NON_DAMAGE_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 纯 DoT 技能（释放瞬间【没有直接伤害】，必须等 ~2-3 秒后才开始第一跳！）
-- 绝不把它们塞进 lastPlayerSpellId，彻底杜绝“一释放腐蚀/痛苦就立刻误弹队友伤害”的假跳字！
local PURE_DOT_KEYWORDS = {
    -- 术士（含无限服真实译名“痛苦灾祸”）
    "腐蚀术", "痛苦诅咒", "痛苦灾祸", "痛楚", "生命虹吸", "痛苦无常", "厄运诅咒",
    "Corruption", "Curse of Agony", "Bane of Agony", "Agony", "Siphon Life", "Unstable Affliction", "Curse of Doom", "Bane of Doom",
    -- 牧师
    "暗言术：痛", "暗言术:痛", "吸血鬼之触", "噬灵瘟疫",
    "Shadow Word: Pain", "Vampiric Touch", "Devouring Plague",
    -- 德鲁伊 / 盗贼 / 战士 / 猎人
    "虫群", "割裂", "绞喉", "撕裂", "毒蛇钉刺", "黑箭",
    "Insect Swarm", "Rupture", "Garrote", "Rend", "Serpent Sting", "Black Arrow",
}

-- 物理系 DoT（战士撕裂、盗贼割裂/绞喉、德鲁伊割裂/割伤/斜掠），允许物理 damageType == 1 触发
local PHYSICAL_DOT_KEYWORDS = {
    "撕裂", "重伤", "割裂", "绞喉", "斜掠", "割伤", "痛击",
    "Rend", "Deep Wounds", "Rupture", "Garrote", "Rake", "Lacerate", "Thrash",
}

local function MatchKeywords(name, list)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(list) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 有飞行弹道的远程直伤技能（出手后 0.28s 内到达的伤害基本都是怪身上原有的 DoT 跳字，绝不能抢走弹道技能图标！）
local TRAVEL_SPELL_KEYWORDS = {
    "暗影箭", "火球术", "寒冰箭", "灵魂之火", "燃烧", "闪电箭", "闪电链", "熔岩爆裂",
    "瞄准射击", "奥术射击", "震荡射击", "多重射击", "死亡缠绕",
    "Shadow Bolt", "Fireball", "Frostbolt", "Soul Fire", "Lightning Bolt", "Chain Lightning",
    "Lava Burst", "Aimed Shot", "Arcane Shot", "Concussive Shot", "Multi-Shot", "Death Coil",
}

-- 简易法术系别推测（用于防止异系 DoT 抢走直伤技能图标，如暗影 DoT 抢走献祭的火焰图标）
local function GuessSpellSchool(spellId)
    if not spellId or ns:IsSecret(spellId) then return nil end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return nil end
    if name:find("火", 1, true) or name:find("炎", 1, true) or name:find("献祭", 1, true) or name:find("燃烧", 1, true) or name:find("熔岩", 1, true) or name:find("Fire", 1, true) or name:find("Immolate", 1, true) then
        return 4 -- 火焰
    elseif name:find("暗影", 1, true) or name:find("腐蚀", 1, true) or name:find("痛苦", 1, true) or name:find("虹吸", 1, true) or name:find("折磨", 1, true) or name:find("吸取", 1, true) or name:find("暗言术", 1, true) or name:find("吸血鬼", 1, true) or name:find("Shadow", 1, true) then
        return 32 -- 暗影
    elseif name:find("冰", 1, true) or name:find("寒", 1, true) or name:find("霜", 1, true) or name:find("Frost", 1, true) then
        return 16 -- 冰霜
    elseif name:find("自然", 1, true) or name:find("闪电", 1, true) or name:find("虫群", 1, true) or name:find("飓风", 1, true) or name:find("Poison", 1, true) or name:find("Nature", 1, true) then
        return 8 -- 自然
    elseif name:find("奥术", 1, true) or name:find("魔爆", 1, true) or name:find("月火", 1, true) or name:find("星", 1, true) or name:find("Arcane", 1, true) then
        return 64 -- 奥术
    elseif name:find("神圣", 1, true) or name:find("圣光", 1, true) or name:find("惩击", 1, true) or name:find("奉献", 1, true) or name:find("Holy", 1, true) then
        return 2 -- 神圣
    end
    return nil
end

local function IsTravelSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    return MatchKeywords(ns:GetSpellName(spellId), TRAVEL_SPELL_KEYWORDS)
end

local function IsPureDoTSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    return MatchKeywords(ns:GetSpellName(spellId), PURE_DOT_KEYWORDS)
end

-- 记录玩家施放的 DoT / 引导技能
local function RecordDoTSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return end
    if IsNonDamageSpell(spellId) then return end
    if not IsDoTOrChannelSpell(spellId) then return end
    local now = GetTime()
    local name = ns:GetSpellName(spellId)
    local icon = ns:GetSpellIcon(spellId)
    local isPureDot = MatchKeywords(name, PURE_DOT_KEYWORDS)
    local isPhysicalDot = MatchKeywords(name, PHYSICAL_DOT_KEYWORDS)
    local isChannel = IsChannelSpellName(name)
    local dotSchool = GuessSpellSchool(spellId)
    -- 纯 DoT 释放后需等待约 2.2s 才会出现第一跳（避免释放瞬间误弹队友伤害）；
    -- 引导技能 / 混合型 DoT 允许更快进入跳字窗口
    local firstTickDelay = isPureDot and 2.2 or (isChannel and 0.45 or 1.8)

    lastDmgDotCastTime = now
    if isChannel then
        lastChannelCastTime = now
    end
    activeDots[spellId] = {
        name          = name,
        icon          = (icon and not ns:IsSecret(icon)) and icon or nil,
        appliedAt     = now,
        expiresAt     = now + DOT_ACTIVE_WINDOW,
        lastTickAt    = now,
        isPhysicalDot = isPhysicalDot,
        school        = dotSchool,
    }
    -- 双轨精确绑定当前敌对目标（100% 来自玩家本人服务器确认成功的施法，绝不泄漏路人毒药/DoT！）
    if SafeUnitCheck(UnitCanAttack, "player", "target") ~= false then
        local dotInfo = {
            icon          = (icon and not ns:IsSecret(icon)) and icon or nil,
            lastTickAt    = now,
            firstTickAt   = now + firstTickDelay,
            expiresAt     = now + DOT_ACTIVE_WINDOW,
            isPhysicalDot = isPhysicalDot,
            school        = dotSchool,
        }
        -- 1. 绑定当前目标（切目标时自动清空，绝不串到新目标！）
        activeTargetDots[spellId] = dotInfo

        -- 2. 绑定 UnitGUID（如果可读，用于切目标后的多线 DoT）
        local targetGuid = SafeGetUnitGUID("target")
        if targetGuid then
            local entry = knownDotTargets[targetGuid]
            if not entry then
                entry = { expiresAt = now + DOT_ACTIVE_WINDOW, dots = {} }
                knownDotTargets[targetGuid] = entry
            end
            entry.expiresAt = now + DOT_ACTIVE_WINDOW
            entry.dots[spellId] = {
                icon          = dotInfo.icon,
                lastTickAt    = now,
                firstTickAt   = now + firstTickDelay,
                expiresAt     = now + DOT_ACTIVE_WINDOW,
                isPhysicalDot = isPhysicalDot,
                school        = dotSchool,
            }
        end
    end
end

-- 从一个 dots 字典里只读查询已过首跳延迟的 DoT 信息
local function QueryDotMap(dotsMap, now)
    local count, readyCount = 0, 0
    local hasPhysicalDot = false
    local schools = {}
    local hasAnySchool = false
    local bestSpellId, bestElapsed, bestIcon = nil, -1, nil
    for sid, dinfo in pairs(dotsMap) do
        if dinfo.expiresAt and now > dinfo.expiresAt then
            dotsMap[sid] = nil
        else
            count = count + 1
            if dinfo.isPhysicalDot then
                hasPhysicalDot = true
            end
            if dinfo.school then
                schools[dinfo.school] = true
                hasAnySchool = true
            end
            if not dinfo.firstTickAt or now >= dinfo.firstTickAt then
                readyCount = readyCount + 1
                local el = now - (dinfo.lastTickAt or 0)
                if el > bestElapsed then
                    bestElapsed = el
                    bestSpellId = sid
                    bestIcon = dinfo.icon
                end
            end
        end
    end
    return (readyCount > 0), bestIcon, count, hasPhysicalDot, bestSpellId, (hasAnySchool and schools or nil)
end

-- 只读查询某只怪是否在我们精确记录的 DoT 中且已过首次跳字延迟
-- 返回: matched (bool), icon, count, hasPhysicalDot (bool), chosenSpellId, guid, useTargetMap (bool), schools
local function CheckKnownDotTarget(unit, isSameAsTarget)
    local now = GetTime()
    local guid = SafeGetUnitGUID(unit)
    if guid then
        local entry = knownDotTargets[guid]
        if entry then
            if now > entry.expiresAt then
                knownDotTargets[guid] = nil
            else
                local ok, ic, cnt, hPhys, sid, sch = QueryDotMap(entry.dots, now)
                if ok or cnt > 0 then
                    return ok, ic, cnt, hPhys, sid, guid, false, sch
                end
            end
        end
    end
    -- 回退：即使 UnitGUID 在 16001 战斗中返回 Secret / nil，只要是当前目标（或指向它的 nameplate），
    -- 直接检查绑定在当前目标上的 activeTargetDots！
    if isSameAsTarget then
        local ok, ic, cnt, hPhys, sid, sch = QueryDotMap(activeTargetDots, now)
        if ok or cnt > 0 then
            return ok, ic, cnt, hPhys, sid, guid, true, sch
        end
    end
    return false, nil, 0, false, nil, guid, false, nil
end

-- 仅在真正放行输出 DoT 跳字那一刻，才更新该 DoT 的 lastTickAt，避免被节流丢弃时打乱节拍！
local function MarkKnownDotTicked(guid, spellId, now, useTargetMap)
    if not spellId then return end
    if useTargetMap and activeTargetDots[spellId] then
        activeTargetDots[spellId].lastTickAt = now
        return
    end
    if not guid then return end
    local entry = knownDotTargets[guid]
    if entry and entry.dots and entry.dots[spellId] then
        entry.dots[spellId].lastTickAt = now
    end
end

-- 检查目标/姓名板单位身上是否存在由“玩家本人”施加的【伤害性 DoT】减益光环
-- （排除元素诅咒/虚弱诅咒/猎人印记等无伤害 Debuff，避免因挂了辅助诅咒而误放队友伤害！）
-- 返回: hasOwnDmgDot (bool), bestIcon (string/number or nil), count (number)
local function InspectUnitOwnDebuff(unit)
    if not unit or ns:IsSecret(unit) then return false, nil, 0 end
    local now = GetTime()
    local found = false
    local count = 0
    local bestIcon = nil
    local bestKey = nil
    local bestElapsed = -1

    for i = 1, 24 do
        local name, icon, spellId, isMine
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HARMFUL|PLAYER")
            if ok and type(aura) == "table" then
                name = aura.name
                icon = aura.icon
                spellId = aura.spellId
                isMine = true
            else
                -- 回退：部分 16001 单位可能不认 HARMFUL|PLAYER，尝试 HARMFUL 并手动检查 sourceUnit
                local ok2, aura2 = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HARMFUL")
                if ok2 and type(aura2) == "table" then
                    local src = aura2.sourceUnit
                    local fromPlayer = (aura2.isFromPlayerOrPlayerPet == true)
                    if (src and not ns:IsSecret(src) and src == "player") or (not ns:IsSecret(fromPlayer) and fromPlayer) then
                        name = aura2.name
                        icon = aura2.icon
                        spellId = aura2.spellId
                        isMine = true
                    end
                else
                    break
                end
            end
        elseif UnitDebuff then
            local dName, dIcon, _, _, _, _, caster, _, _, dSpellId = UnitDebuff(unit, i)
            if not dName then break end
            if caster and not ns:IsSecret(caster) and caster == "player" then
                name, icon, spellId, isMine = dName, dIcon, dSpellId, true
            end
        else
            break
        end

        if isMine then
            -- 严格校验：能读到非 secret 的 spellId/name 时，排除元素诅咒等无伤害 Debuff；
            -- 若战斗中 aura.spellId 与 aura.name 均为 Secret Value（WoW Forever 16001 受限机制），
            -- 则结合“最近确实成功施放过伤害性 DoT（lastDmgDotCastTime）”作为双保险放行，
            -- 既不会因秘密值把真 DoT 全吞掉，也不会把只上了元素诅咒或不在视野的目标误放！
            local isDamageDot = false
            local hasReadableId = (spellId and not ns:IsSecret(spellId))
            local hasReadableName = (name and not ns:IsSecret(name) and type(name) == "string")

            if hasReadableId then
                if not IsNonDamageSpell(spellId) and IsDoTOrChannelSpell(spellId) then
                    isDamageDot = true
                end
            elseif hasReadableName then
                local isNonDmg = false
                for _, kw in ipairs(NON_DAMAGE_KEYWORDS) do
                    if name:find(kw, 1, true) then
                        isNonDmg = true
                        break
                    end
                end
                if not isNonDmg then
                    for _, kw in ipairs(DOT_KEYWORDS) do
                        if name:find(kw, 1, true) then
                            isDamageDot = true
                            break
                        end
                    end
                end
            elseif (now - lastDmgDotCastTime) <= DOT_ACTIVE_WINDOW then
                isDamageDot = true
            end

            if isDamageDot then
                found = true
                count = count + 1
                local key = hasReadableId and spellId or (hasReadableName and name or nil)
                local validIcon = (icon and not ns:IsSecret(icon)) and icon or nil
                if key and activeDots[key] then
                    local elapsed = now - (activeDots[key].lastTickAt or 0)
                    if elapsed > bestElapsed then
                        bestElapsed = elapsed
                        bestKey = key
                        bestIcon = validIcon or activeDots[key].icon
                    end
                elseif not bestIcon and validIcon then
                    bestIcon = validIcon
                end
            end
        end
    end

    if bestKey and activeDots[bestKey] then
        activeDots[bestKey].lastTickAt = now
    end
    return found, bestIcon, count
end

-- 从本地活跃 DoT 表里按最近未跳字时间挑选兜底图标（并清理过期记录）
local function PickBestActiveDotIcon()
    local now = GetTime()
    local bestKey, bestInfo, bestScore = nil, nil, -1
    for key, info in pairs(activeDots) do
        if info.expiresAt and now > info.expiresAt then
            activeDots[key] = nil
        elseif info.icon then
            local score = now - (info.lastTickAt or info.appliedAt or 0)
            if score > bestScore then
                bestScore = score
                bestKey = key
                bestInfo = info
            end
        end
    end
    if bestInfo and bestKey then
        activeDots[bestKey].lastTickAt = now
        return bestInfo.icon
    end
    return nil
end

-- AoE 群体技能关键字白名单：只有群体技能才开启多目标图标共享窗口，
-- 单体技能（如重击、槌击、割伤、撕碎等）绝对不会串到其他怪头上！
local AOE_KEYWORDS = {
    -- 德鲁伊
    "挥击", "痛击", "横扫", "飓风", "星辰坠落", "台风", "野性蘑菇", "挫志",
    "Swipe", "Thrash", "Hurricane", "Starfall", "Typhoon",
    -- 战士
    "顺劈", "旋风斩", "雷霆", "震荡波", "剑刃风暴",
    "Cleave", "Whirlwind", "Thunder", "Shockwave", "Bladestorm",
    -- 圣骑士
    "奉献", "神圣风暴", "神圣愤怒", "Consecration", "Divine Storm", "Holy Wrath",
    -- 法师
    "魔爆", "奥术爆炸", "暴风雪", "烈焰风暴", "冰锥", "冲击波", "龙息", "冰霜新星", "活体炸弹",
    "Arcane Explosion", "Blizzard", "Flamestrike", "Cone of Cold", "Blast Wave", "Frost Nova",
    -- 术士
    "火焰之雨", "地狱烈焰", "腐蚀之种", "暗影之怒", "Rain of Fire", "Hellfire", "Seed of Corruption", "Shadowfury",
    -- 猎人
    "多重射击", "乱射", "爆炸陷阱", "献祭陷阱", "Multi-Shot", "Volley", "Explosive Trap",
    -- 萨满
    "闪电链", "火焰新星", "熔岩", "地震", "Chain Lightning", "Fire Nova", "Magma",
    -- 牧师
    "精神灼烧", "神圣新星", "Mind Sear", "Holy Nova",
    -- 盗贼
    "刀扇", "剑刃乱舞", "Fan of Knives", "Blade Flurry",
    -- 死亡骑士
    "枯萎凋零", "血液沸腾", "凛风冲击", "Death and Decay", "Blood Boil", "Howling Blast",
}

local function IsAoESpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(AOE_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 判断是否为暴击（secret string 跳过）
local function IsCriticalDescriptor(descriptor)
    if ns:IsSecret(descriptor) or type(descriptor) ~= "string" then
        return false
    end
    return descriptor:find("CRIT") ~= nil
end

-- 安全判断数值是否值得显示：
-- 如果 amount 是 secret value，无法做 > 0 判断，直接返回 true 交给暴雪渲染层处理
local function ShouldShowAmount(amount)
    if amount == nil then return false end
    if ns:IsSecret(amount) then return true end
    return type(amount) == "number" and amount > 0
end

-- 处理 UNIT_COMBAT 事件
-- 参数: unitTarget, action, descriptor, amount, damageType
local function OnUnitCombat(unitTarget, action, descriptor, amount, damageType)
    if not ns.db or not ns.db.enabled then return end
    if ns:IsSecret(unitTarget) or type(unitTarget) ~= "string" then return end
    if ns:IsSecret(action) or type(action) ~= "string" then return end

    local isCrit = IsCriticalDescriptor(descriptor)
    local isAmtSecret = ns:IsSecret(amount)
    local flag = (not ns:IsSecret(descriptor) and type(descriptor) == "string") and descriptor or ""

    -- 1. 玩家自身受到的伤害 / 治疗 / 状态提示
    if unitTarget == "player" then
        if action == "WOUND" then
            if flag == "BLOCK" then
                -- 部分格挡/完全格挡：同时显示【格挡】和【实际伤害值】
                -- 注：WoW Forever (16001) 受限 API 无法直接读取单次真实格挡抵消值，
                -- 若玩家有非秘密值的面板格挡值（GetShieldBlock），附带显示供参考
                local blockText = "格挡"
                if unitTarget == "player" and GetShieldBlock then
                    local ok, sb = pcall(GetShieldBlock)
                    if ok and sb and not ns:IsSecret(sb) and type(sb) == "number" and sb > 0 then
                        blockText = string.format("格挡(%d)", math.floor(sb + 0.5))
                    end
                end
                if ns.db.showMisses then
                    ns:AddMessage({
                        track     = "incoming",
                        text      = blockText,
                        color     = ns.Colors.block,
                        fontScale = 0.96,
                        fontFlags = "THICKOUTLINE",
                        box       = true,
                        xOffset   = GetIncomingActionOffset("BLOCK"),
                    })
                end
                if ShouldShowAmount(amount) then
                    ns:AddMessage({
                        track    = "incoming",
                        prefix   = "-",
                        text     = ns:FormatNumber(amount),
                        isSecret = isAmtSecret,
                        color    = ns.Colors.incoming,
                        isCrit   = isCrit,
                    })
                end
            elseif ShouldShowAmount(amount) then
                ns:AddMessage({
                    track    = "incoming",
                    prefix   = "-",
                    text     = ns:FormatNumber(amount),
                    isSecret = isAmtSecret,
                    color    = ns.Colors.incoming,
                    isCrit   = isCrit,
                })
            elseif (flag == "ABSORB" or flag == "RESIST") and ns.db.showMisses then
                if flag == "ABSORB" and not ns.db.showAbsorbs then return end
                EmitCombatWord("incoming", flag, GetIncomingActionOffset(flag), 0.98)
            end
        elseif action == "HEAL" then
            if ShouldShowAmount(amount) then
                local healIcon = "Interface\\Icons\\Spell_Nature_HealingTouch"
                local now = GetTime()
                -- 1. 优先匹配刚刚直接施放的治疗技能（一次性消费，防止下一跳也套用同一个图标）
                if lastHealSpellId and (now - lastHealSpellTime) <= 0.8 then
                    healIcon = ns:GetSpellIcon(lastHealSpellId) or healIcon
                    lastHealSpellId = nil
                else
                    -- 2. 否则按跳字周期从玩家身上的活跃 HoT 光环（回春/愈合/恢复等）中匹配真实图标
                    local hotIcon = PickBestHoTIcon()
                    if hotIcon then
                        healIcon = hotIcon
                    end
                end
                ns:AddMessage({
                    track    = "heal",
                    prefix   = "+",
                    text     = ns:FormatNumber(amount),
                    isSecret = isAmtSecret,
                    color    = isCrit and ns.Colors.healCrit or ns.Colors.heal,
                    isCrit   = isCrit,
                    icon     = healIcon,
                })
            end
        elseif action == "ENERGIZE" then
            if ShouldShowAmount(amount) then
                ns:AddMessage({
                    track     = "heal",
                    prefix    = "+",
                    text      = ns:FormatNumber(amount),
                    isSecret  = isAmtSecret,
                    color     = ns.Colors.lowMana,
                    fontScale = 0.78,
                })
            end
        elseif ns.db.showMisses then
            local label = ACTION_LABELS[action]
            if label then
                if action == "ABSORB" and not ns.db.showAbsorbs then return end
                EmitCombatWord("incoming", action, GetIncomingActionOffset(action), 0.98)
            end
        end
        return
    end

    -- 2. 忽略宠物自身受击
    if unitTarget == "pet" then
        return
    end

    -- 3. 敌对目标与所有敌对姓名板（target + nameplateN）的伤害全量放行（对标系统自带逻辑，不漏任何 AoE 伤害）
    local isPlate = (unitTarget:match("^nameplate%d+$") ~= nil)
    local isTargetUnit = (unitTarget == "target")
    local isTargetPlate = isPlate and (SafeUnitCheck(UnitIsUnit, unitTarget, "target") == true)
    local now = GetTime()

    if isTargetUnit or isPlate then
        local canAttack = SafeUnitCheck(UnitCanAttack, "player", unitTarget)
        if canAttack == false then
            return
        end

        if action == "WOUND" then
            if ShouldShowAmount(amount) then
                -- 第一道铁门：自己既不在战斗中，也没有刚发起任何攻击/技能/平砍/宠物/DoT时，
                -- 直接丢弃！彻底杜绝路过/骑马看别人打怪时弹出路人的伤害！
                local inCombat = SafeUnitCheck(UnitAffectingCombat, "player")
                local hasOwnSpell = (lastPlayerSpellId and (now - lastPlayerSpellTime) <= SPELL_MATCH_WINDOW)
                local hasOwnBurst = (lastSpellBurstId and (now - lastSpellBurstTime) <= AOE_BURST_WINDOW)
                local hasAoEPass  = (now - lastAoEPassTime) <= 0.20
                local hasOwnSwing = (swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW)
                local hasOwnPet   = (ns.db.showPetDamage and lastPetSpellId and (now - lastPetSpellTime) <= SPELL_MATCH_WINDOW)
                local isSameTarget = (isTargetUnit or isTargetPlate)
                local hasKnownDot, knownDotIcon, knownDotCount, knownHasPhysDot, knownSpellId, knownGuid, useTargetMap, knownSchools = CheckKnownDotTarget(unitTarget, isSameTarget)
                local hasOwnDebuff, debuffDotIcon, ownDebuffCount = false, nil, 0
                local isChannelWindow  = isChannelingDmg or ((now - lastChannelCastTime) <= 7.0)
                local isChannelHit     = isChannelingDmg and (isTargetUnit or isTargetPlate)
                local isDmgTypeKnown   = (not ns:IsSecret(damageType) and type(damageType) == "number")
                local isPhysicalDmg    = isDmgTypeKnown and (damageType == 1)
                local isSpellDmg       = isDmgTypeKnown and (damageType > 1)

                -- 彻底不再信任 16001 的 C_UnitAuras 过滤（实锤会泄漏路人盗贼毒药 icon=132204, dt=8）！
                -- 只信任 100% 来自玩家本人 UNIT_SPELLCAST_SUCCEEDED / CHANNEL_START 的 knownDotTargets + activeTargetDots + isChannelHit！
                local hasOwnDot = false
                if isChannelHit then
                    local chSchool = channelSpellId and GuessSpellSchool(channelSpellId) or nil
                    if (not isPhysicalDmg) and (not chSchool or not isDmgTypeKnown or damageType == chSchool or (knownSchools and knownSchools[damageType])) then
                        hasOwnDot = true
                    end
                elseif hasKnownDot then
                    -- 按本人已施加 DoT 的法术系别集合（knownSchools）精确过滤：
                    -- 例如术士只上了暗影 DoT（dt=32），路人盗贼毒药（dt=8）、法师冰箭（dt=16）、战士平砍（dt=1）全部拦截！
                    local schoolAllowed = (not knownSchools) or (not isDmgTypeKnown) or (knownSchools[damageType] == true) or (knownHasPhysDot and isPhysicalDmg)
                    if schoolAllowed and (knownHasPhysDot or not isPhysicalDmg) then
                        hasOwnDot = true
                        debuffDotIcon = knownDotIcon
                        ownDebuffCount = knownDotCount
                    end
                end
                local hasOwnAction = hasOwnSpell or hasOwnBurst or hasAoEPass or hasOwnSwing or hasOwnPet or hasOwnDot

                if inCombat == false and not hasOwnAction then
                    return
                end

                -- 仅对“target 与指向同一只怪的 nameplateN”做 0.04s 跨单位去重，
                -- 不同怪（nameplate1/2/3/4...）全部保留，绝不漏掉自己 AoE / DoT 伤害！
                if isTargetUnit or isTargetPlate then
                    if lastTargetHitUnit ~= unitTarget and (now - lastTargetHitTime) < 0.04 then
                        return
                    end
                    lastTargetHitTime = now
                    lastTargetHitUnit = unitTarget
                end

                -- 第二道铁门：开启“尽量过滤队友伤害”时，仅放行真正匹配自己成功施法/AoE/平砍/宠物/本人伤害性 DoT 的伤害
                -- （彻底移除无动作的 isOpener 放行，避免不在视野/未出手时满屏弹出队友伤害！）
                if ns.db.filterOthers then
                    if not hasOwnAction then
                        local tCnt, gCnt = 0, 0
                        for _ in pairs(activeTargetDots) do tCnt = tCnt + 1 end
                        if knownGuid and knownDotTargets[knownGuid] then
                            for _ in pairs(knownDotTargets[knownGuid].dots) do gCnt = gCnt + 1 end
                        end
                        Dbg(string.format("DROP(noAction) unit=%s dt=%s amtSec=%s spell=%s debuff=%s(%d) known=%s tDot=%d gDot=%d ch=%s",
                            tostring(unitTarget),
                            ns:IsSecret(damageType) and "SECRET" or tostring(damageType),
                            tostring(isAmtSecret),
                            tostring(hasOwnSpell),
                            tostring(hasOwnDebuff), ownDebuffCount,
                            tostring(hasKnownDot), tCnt, gCnt,
                            tostring(isChannelHit)))
                        return
                    end
                end

                -- 非 AoE 爆发波次下保留极短节奏间隔
                local isBurstWave = hasOwnSpell or hasOwnBurst or hasAoEPass
                if not isBurstWave and (now - lastOutgoingEmit) < 0.04 then
                    return
                end

                -- 用统一 unitKey（target 与指向它的 nameplateN 视为同一只怪）防止重复贴图标
                local unitKey = (isTargetUnit or isTargetPlate) and "TARGET" or unitTarget
                local tankingTarget = (isTargetUnit or isTargetPlate) and SafeUnitCheck(UnitIsUnit, "targettarget", "player")
                -- 防 DoT 抢消费弹道技能（如暗影箭还在飞时跳出 100 多 DoT 被误贴成暗影箭）+ 法术系别一致性校验
                local spellElapsed = hasOwnSpell and (now - lastPlayerSpellTime) or 999
                local isTravelPending = hasOwnSpell and IsTravelSpell(lastPlayerSpellId) and (spellElapsed < 0.28)
                local expectedSchool = hasOwnSpell and GuessSpellSchool(lastPlayerSpellId) or nil
                local schoolMismatch = (expectedSchool ~= nil and isDmgTypeKnown and damageType ~= expectedSchool)
                -- 若弹道技能刚出手 < 0.28s 且怪身上有 DoT，或当前伤害系别与待匹配技能不符，则让位给 DoT 分支！
                local matchedSpell = hasOwnSpell and (not schoolMismatch) and (not (isTravelPending and hasOwnDot))
                local matchedBurst = hasOwnBurst and (not burstHitUnits[unitKey])
                -- 正在引导法术时（如折磨/吸取生命/精神鞭笞）人物不可能平砍，忽略残留 swingAvailable
                local matchedSwing = hasOwnSwing and (not isChannelingDmg)
                local matchedPet   = hasOwnPet

                local icon, isPet, fontScale, iconScale, isDotTick = ns:GetAutoAttackIcon(), false, 1.0, 1.0, false
                if matchedSpell then
                    icon = ns:GetSpellIcon(lastPlayerSpellId) or icon
                    -- 仅群体 AoE 技能（如挥击/顺劈/奥爆/旋风斩/奉献）才开启多目标图标共享与 hasAoEPass 窗口！
                    -- 单体技能（如暗影箭/折磨/献祭/重击/割伤）绝不开启 hasAoEPass，防止紧随其后的 DoT 被劫持贴成大白剑！
                    if IsAoESpell(lastPlayerSpellId) then
                        lastSpellBurstId = lastPlayerSpellId
                        lastSpellBurstTime = now
                        lastAoEPassTime = now
                        burstHitUnits = { [unitKey] = true }
                    end
                    lastPlayerSpellId = nil
                elseif matchedBurst then
                    -- 同波 AoE 的第 2、3... 只不同怪各贴 1 次该技能图标
                    icon = ns:GetSpellIcon(lastSpellBurstId) or icon
                    burstHitUnits[unitKey] = true
                elseif matchedSwing then
                    icon = ns:GetAutoAttackIcon()
                    swingAvailable = false
                    fontScale = 0.82
                    iconScale = 0.85
                elseif matchedPet then
                    icon = ns:GetSpellIcon(lastPetSpellId) or icon
                    lastPetSpellId = nil
                    isPet = true
                    fontScale = 0.86
                elseif hasAoEPass and (not burstHitUnits[unitKey]) then
                    -- 仅在真正的 AoE 窗口内放行副目标，优先使用 AoE 技能图标而不是白剑
                    icon = (lastSpellBurstId and ns:GetSpellIcon(lastSpellBurstId)) or ns:GetAutoAttackIcon()
                    burstHitUnits[unitKey] = true
                elseif hasOwnDot then
                    -- 按“每只怪 × 挂了几个本人 DoT（含引导）”智能跳字节流：
                    -- 既防止团本几十人集火时疯跳，又保证单人术士挂 4 个 DoT + 引导折磨时不吞跳字！
                    local totalDots = ownDebuffCount + (isChannelHit and 1 or 0)
                    local minInterval
                    if isChannelHit and ownDebuffCount >= 1 then
                        minInterval = 0.45
                    elseif isChannelHit then
                        minInterval = 0.80
                    elseif totalDots >= 4 then
                        minInterval = 0.60
                    elseif totalDots == 3 then
                        minInterval = 0.80
                    elseif totalDots == 2 then
                        minInterval = 1.15
                    else
                        minInterval = 1.80
                    end
                    local lastDotT = lastDotEmitPerUnit[unitKey] or 0
                    if (now - lastDotT) < minInterval then
                        Dbg(string.format("DROP(throttle %.2f<%.2f) unit=%s totalDots=%d", now - lastDotT, minInterval, unitKey, totalDots))
                        return
                    end
                    lastDotEmitPerUnit[unitKey] = now
                    MarkKnownDotTicked(knownGuid, knownSpellId, now, useTargetMap)

                    -- 智能轮换图标：当引导技能与多个 DoT 同时存在时，不再死压成引导技能图标，
                    -- 按“最久未显示”轮换展示折磨、腐蚀术、痛苦诅咒、献祭、生命虹吸等各自的真实图标！
                    local chIcon = (isChannelHit and channelSpellId) and ns:GetSpellIcon(channelSpellId) or nil
                    if isChannelHit and ownDebuffCount >= 1 then
                        icon = debuffDotIcon or PickBestActiveDotIcon() or chIcon or icon
                    else
                        icon = chIcon or debuffDotIcon or PickBestActiveDotIcon() or icon
                    end
                    -- 适当放大 DoT 字体与图标，兼顾远程职业（术士/暗牧/法师）的远距离清晰度
                    fontScale = 0.95
                    iconScale = 1.00
                    isDotTick = true
                elseif tankingTarget == true and (not ns:IsSecret(damageType) and damageType == 1) and (not isChannelingDmg) then
                    icon = ns:GetAutoAttackIcon()
                    fontScale = 0.82
                    iconScale = 0.85
                elseif ns.db.filterOthers then
                    -- 严格过滤模式下，没有匹配到任何自己技能/DoT/平砍的杂音直接丢弃
                    return
                else
                    icon = ResolveOutgoingIcon(false)
                    if not isSpellDmg and icon == ns:GetAutoAttackIcon() then
                        fontScale = 0.82
                        iconScale = 0.85
                    end
                end
                lastOutgoingEmit = now

                ns:AddMessage({
                    track        = "outgoing",
                    text         = ns:FormatNumber(amount),
                    isSecret     = isAmtSecret,
                    color        = GetDamageColor(damageType, isCrit, isPet),
                    icon         = icon,
                    isCrit       = isCrit,
                    fontScale    = fontScale,
                    iconScale    = iconScale,
                    isDot        = isDotTick,
                    plateUnit    = isPlate and unitTarget or nil,
                    isMainTarget = (isTargetUnit or isTargetPlate) and true or false,
                })
                Dbg(string.format("EMIT unit=%s dt=%s icon=%s dot=%s crit=%s spell=%s debuff=%s known=%s ch=%s",
                    tostring(unitTarget),
                    ns:IsSecret(damageType) and "SECRET" or tostring(damageType),
                    tostring(icon),
                    tostring(isDotTick),
                    tostring(isCrit),
                    tostring(matchedSpell),
                    tostring(hasOwnDebuff),
                    tostring(hasKnownDot),
                    tostring(isChannelHit)))
            elseif (flag == "ABSORB" or flag == "BLOCK" or flag == "RESIST") and ns.db.showMisses then
                local hasOwnSpell = (lastPlayerSpellId and (now - lastPlayerSpellTime) <= SPELL_MATCH_WINDOW)
                local hasAnySpell = (lastAnySpellCastId and (now - lastAnySpellCastTime) <= SPELL_MATCH_WINDOW)
                local hasOwnSwing = (swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW)
                local allowFlag = false
                if flag == "BLOCK" then
                    allowFlag = hasOwnSwing and true or false
                else
                    allowFlag = (hasOwnSpell or hasAnySpell or hasOwnSwing or isChannelingDmg) and true or false
                end
                if not ns.db.filterOthers or allowFlag then
                    if flag == "BLOCK" and hasOwnSwing then swingAvailable = false end
                    local wordIcon = (lastAnySpellCastId and (now - lastAnySpellCastTime) <= SPELL_MATCH_WINDOW and ns:GetSpellIcon(lastAnySpellCastId))
                        or (lastPlayerSpellId and ns:GetSpellIcon(lastPlayerSpellId))
                        or (isChannelingDmg and channelSpellId and ns:GetSpellIcon(channelSpellId))
                        or nil
                    local isProminent = (flag == "RESIST")
                    EmitCombatWord(
                        "outgoing",
                        flag,
                        isProminent and 0 or GetActionOffset(flag),
                        isProminent and 1.18 or 0.96,
                        isProminent and wordIcon or nil,
                        { plateUnit = isPlate and unitTarget or nil, isMainTarget = (isTargetUnit or isTargetPlate) and true or false }
                    )
                end
            end
        elseif ns.db.showMisses and (isTargetUnit or isTargetPlate) then
            local label = ACTION_LABELS[action]
            if label then
                local hasOwnSpell = (lastPlayerSpellId and (now - lastPlayerSpellTime) <= SPELL_MATCH_WINDOW)
                local hasAnySpell = (lastAnySpellCastId and (now - lastAnySpellCastTime) <= SPELL_MATCH_WINDOW)
                local hasOwnSwing = (swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW)
                -- 物理近战专属动作（躲闪/招架/格挡/偏斜）：仅玩家本人刚发起平砍时才显示，
                -- 彻底过滤团本/队伍里其他近战玩家打出的躲闪/招架/格挡！
                local isMeleeWord = (action == "DODGE" or action == "PARRY" or action == "BLOCK" or action == "DEFLECT")
                local allowWord = isMeleeWord and hasOwnSwing or (hasOwnSpell or hasAnySpell or hasOwnSwing or isChannelingDmg)
                if not ns.db.filterOthers or allowWord then
                    if isMeleeWord and hasOwnSwing then swingAvailable = false end
                    local wordIcon = (not isMeleeWord) and (
                        (lastAnySpellCastId and (now - lastAnySpellCastTime) <= SPELL_MATCH_WINDOW and ns:GetSpellIcon(lastAnySpellCastId))
                        or (lastPlayerSpellId and ns:GetSpellIcon(lastPlayerSpellId))
                        or (isChannelingDmg and channelSpellId and ns:GetSpellIcon(channelSpellId))
                    ) or nil
                    local isProminent = (action == "MISS" or action == "RESIST" or action == "IMMUNE" or action == "EVADE" or action == "REFLECT")
                    EmitCombatWord(
                        "outgoing",
                        action,
                        isProminent and 0 or GetActionOffset(action),
                        isProminent and 1.18 or 0.96,
                        wordIcon,
                        { plateUnit = isPlate and unitTarget or nil, isMainTarget = (isTargetUnit or isTargetPlate) and true or false }
                    )
                end
            end
        end
    end
end

-- 处理 COMBAT_TEXT_UPDATE 事件（仅用于打断等独立事件；防御/躲闪已由 UNIT_COMBAT 精确处理，避免重复出现两条）
local function OnCombatTextUpdate(eventType)
    if not ns.db or not ns.db.enabled then return end
    if ns:IsSecret(eventType) or type(eventType) ~= "string" then return end

    if eventType == "INTERRUPT" and ns.db.alert and ns.db.alert.all and ns.db.alert.interrupts then
        EmitAlertOnce("打断！", ns.Colors.interrupt, 1.18, true, 0)
    end
end

-- 安全注册事件
local function SafeRegisterEvent(frame, eventName)
    pcall(frame.RegisterEvent, frame, eventName)
end

SafeRegisterEvent(eventFrame, "ADDON_LOADED")
SafeRegisterEvent(eventFrame, "PLAYER_LOGIN")
SafeRegisterEvent(eventFrame, "PLAYER_ENTERING_WORLD")
SafeRegisterEvent(eventFrame, "PLAYER_REGEN_DISABLED")
SafeRegisterEvent(eventFrame, "PLAYER_TARGET_CHANGED")
SafeRegisterEvent(eventFrame, "UNIT_COMBAT")
SafeRegisterEvent(eventFrame, "UNIT_AURA")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_SENT")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_SUCCEEDED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_FAILED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_INTERRUPTED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_CHANNEL_START")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_CHANNEL_STOP")
SafeRegisterEvent(eventFrame, "COMBAT_TEXT_UPDATE")
SafeRegisterEvent(eventFrame, "PLAYER_SWING")

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4, arg5)
    if event == "ADDON_LOADED" and arg1 == ns.addonName then
        ns:InitDB()
        ns:InitTracks()
        if ns.InitFeed then ns:InitFeed() end
        if ns.InitMinimapButton then ns:InitMinimapButton() end
        if ns.InitOptions then ns:InitOptions() end
    elseif event == "PLAYER_LOGIN" then
        if ns.ApplyBlizzardSCT then
            ns:ApplyBlizzardSCT(true)
        end
        ScanPlayerHoTs()
        ns:Print("已加载 v" .. ns.version .. "，输入 |cFFFFD100/chct|r 打开实时预览设置面板。")
    elseif event == "PLAYER_ENTERING_WORLD" then
        if ns.ApplyBlizzardSCT then
            ns:ApplyBlizzardSCT(true)
        end
        ScanPlayerHoTs()
    elseif event == "PLAYER_REGEN_DISABLED" then
        lastCombatStartTime = GetTime()
    elseif event == "PLAYER_TARGET_CHANGED" then
        lastTargetChangeTime = GetTime()
        activeTargetDots = {}
    elseif event == "UNIT_AURA" then
        if arg1 == "player" then
            ScanPlayerHoTs()
        end
    elseif event == "UNIT_COMBAT" then
        OnUnitCombat(arg1, arg2, arg3, arg4, arg5)
    elseif event == "UNIT_SPELLCAST_SENT" then
        -- 不再在 UNIT_SPELLCAST_SENT（客户端发起请求）时写入伤害技能！
        -- 因为“目标不在视野中 / 超出距离 / 被打断”也会触发 SENT，导致把队友伤害误当成自己的技能显示！
        -- 仅对治疗技能做轻量记录，攻击技能严格等服务器确认 UNIT_SPELLCAST_SUCCEEDED。
        local unit, spellId = arg1, arg4
        if not ns:IsSecret(unit) and unit == "player" and not ns:IsSecret(spellId) and spellId then
            if IsHealingSpell(spellId) then
                lastHealSpellId = spellId
                lastHealSpellTime = GetTime()
            end
        end
    elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        local unit, _, spellId = arg1, arg2, arg3
        if not ns:IsSecret(unit) and unit == "player" then
            if not ns:IsSecret(spellId) and spellId and spellId == lastPlayerSpellId then
                lastPlayerSpellId = nil
                lastPlayerSpellTime = 0
            end
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        local unit, _, spellId = arg1, arg2, arg3
        if not ns:IsSecret(unit) and unit == "player" and not ns:IsSecret(spellId) and spellId then
            if not IsHealingSpell(spellId) and not IsNonDamageSpell(spellId) then
                isChannelingDmg = true
                channelSpellId = spellId
                lastChannelCastTime = GetTime()
                RecordDoTSpell(spellId)
            end
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        local unit = arg1
        if not ns:IsSecret(unit) and unit == "player" then
            isChannelingDmg = false
            channelSpellId = nil
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellId = arg1, arg2, arg3
        if not ns:IsSecret(unit) and not ns:IsSecret(spellId) and spellId then
            if unit == "player" then
                if IsHealingSpell(spellId) then
                    lastHealSpellId = spellId
                    lastHealSpellTime = GetTime()
                else
                    -- 记录所有非治疗玩家法术（含纯 DoT、元素诅咒、恐惧），仅用于精准放行与展示“未命中！/抵抗！/免疫！”
                    lastAnySpellCastId = spellId
                    lastAnySpellCastTime = GetTime()
                    if not IsNonDamageSpell(spellId) then
                        local sName = ns:GetSpellName(spellId)
                        local isPure = IsPureDoTSpell(spellId)
                        local isDot = IsDoTOrChannelSpell(spellId)
                        local tGuid = SafeGetUnitGUID("target")
                        Dbg(string.format("CAST_OK id=%s name=%s dot=%s pure=%s guid=%s",
                            tostring(spellId),
                            ns:IsSecret(sName) and "SECRET" or tostring(sName),
                            tostring(isDot),
                            tostring(isPure),
                            tGuid and "OK" or "NIL"))
                        if isPure then
                            -- 纯 DoT（腐蚀术/痛苦诅咒/生命虹吸/痛/毒蛇钉刺等）释放瞬间没有直接伤害！
                            -- 不写入 lastPlayerSpellId，只登记进 RecordDoTSpell 等待首跳时间到达后才开始显示。
                            RecordDoTSpell(spellId)
                        else
                            lastPlayerSpellId = spellId
                            lastPlayerSpellTime = GetTime()
                            RecordDoTSpell(spellId)
                        end
                    end
                end
                if ns.TrackSpellCooldown then
                    ns:TrackSpellCooldown(spellId)
                end
            elseif unit == "pet" then
                if not IsNonDamageSpell(spellId) then
                    lastPetSpellId = spellId
                    lastPetSpellTime = GetTime()
                end
            end
        end
    elseif event == "PLAYER_SWING" then
        lastSwingTime = GetTime()
        swingAvailable = true
    elseif event == "COMBAT_TEXT_UPDATE" then
        OnCombatTextUpdate(arg1)
    end
end)
