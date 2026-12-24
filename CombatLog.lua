-- CHCombatAlert 战斗事件监听与解析模块
-- 适配 WoW Forever (16001) 客户端限制：
-- 1. 不使用受限的 COMBAT_LOG_EVENT_UNFILTERED
-- 2. 兼容 secret value（秘密值）：绝不对伤害/治疗数值做 >0 比较、算术或字符串拼接，直接交给 FontString:SetText 渲染

local _, ns = ...

local eventFrame = CreateFrame("Frame", "CHCombatAlert_CombatLogFrame")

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
local SPELL_MATCH_WINDOW = 1.00 -- 瞬发/有前摇技能匹配窗口（秒）
local SWING_MATCH_WINDOW = 1.40 -- 玩家平砍匹配窗口（秒，兼容熊形态等事件延迟）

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
local function EmitCombatWord(track, code, xOffset, fontScale)
    local label = ACTION_LABELS[code]
    if not label then return end
    local now = GetTime()
    local key = (track or "alerts") .. ":" .. label
    if key == lastAlertKey and (now - lastAlertTime) < 0.60 then
        return
    end
    lastAlertKey = key
    lastAlertTime = now
    ns:AddMessage({
        track     = track or "outgoing",
        text      = label,
        color     = GetActionColor(code),
        fontScale = fontScale or 1.05,
        fontFlags = (track == "incoming") and "THICKOUTLINE" or nil,
        box       = true,
        xOffset   = xOffset or 0,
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
local function GetDamageColor(damageType, isCrit, isPet)
    if isCrit then
        return ns.Colors.crit
    end
    if isPet then
        return ns.Colors.pet
    end
    if not ns:IsSecret(damageType) and type(damageType) == "number" then
        if ns.db.showSchoolColors and ns.Colors.schools[damageType] then
            return ns.Colors.schools[damageType]
        end
        if damageType > 1 then
            return ns.Colors.spell
        end
    end
    return ns.Colors.physical
end

-- 判断法术名是否为治疗类技能（防止队友加血时误套用玩家自己的攻击技能图标）
local HEAL_KEYWORDS = {
    "治疗", "愈合", "回春", "恢复", "圣光", "圣疗", "宁静", "滋养", "绽放",
    "祷言", "狂暴回复", "快速", "强效", "联结", "苦修", "生命", "野性成长",
    "复苏", "波", "链", "涌", "吸收", "护盾", "吸血", "汲取", "食", "药水",
    "绷带", "Heal", "Rejuv", "Regrowth", "Renew", "Flash", "Prayer",
    "Tranquility", "Frenzied", "Lifebloom", "Nourish", "Mending", "Bandage", "Potion",
}

local function IsHealingSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(HEAL_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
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

-- 安全布尔调用（防止 16001 客户端中 UnitCanAttack / UnitIsUnit 返回 secret boolean 导致静默报错中断）
local function SafeUnitCheck(fn, ...)
    if not fn then return nil end
    local ok, res = pcall(fn, ...)
    if not ok or ns:IsSecret(res) then
        return nil
    end
    return res == true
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
                -- 第一道铁门：自己既不在战斗中，也没有刚发起任何攻击/技能/平砍/宠物攻击时，
                -- 直接丢弃！彻底杜绝路过/骑马看别人打怪时弹出路人的伤害！
                local inCombat = SafeUnitCheck(UnitAffectingCombat, "player")
                local hasOwnSpell = (lastPlayerSpellId and (now - lastPlayerSpellTime) <= SPELL_MATCH_WINDOW)
                local hasOwnBurst = (lastSpellBurstId and (now - lastSpellBurstTime) <= AOE_BURST_WINDOW)
                local hasAoEPass  = (now - lastAoEPassTime) <= 0.20
                local hasOwnSwing = (swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW)
                local hasOwnPet   = (ns.db.showPetDamage and lastPetSpellId and (now - lastPetSpellTime) <= SPELL_MATCH_WINDOW)
                local hasOwnAction = hasOwnSpell or hasOwnBurst or hasAoEPass or hasOwnSwing or hasOwnPet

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

                -- 第二道铁门：开启“尽量过滤队友伤害”时，仅放行与自己技能/AoE/平砍/宠物匹配的伤害
                if ns.db.filterOthers then
                    local isOpener = ((now - lastCombatStartTime) <= 2.5) or ((now - lastTargetChangeTime) <= 1.5)
                    if not hasOwnAction and not (inCombat == true and isOpener) then
                        return
                    end
                end

                -- 非 AoE 爆发波次下增加极短 0.06s 节奏间隔，避免密集叠成一团
                local isBurstWave = hasOwnSpell or hasOwnBurst or hasAoEPass
                if not isBurstWave and (now - lastOutgoingEmit) < 0.06 then
                    return
                end
                lastOutgoingEmit = now

                -- 用统一 unitKey（target 与指向它的 nameplateN 视为同一只怪）防止重复贴图标
                local unitKey = (isTargetUnit or isTargetPlate) and "TARGET" or unitTarget
                local tankingTarget = (isTargetUnit or isTargetPlate) and SafeUnitCheck(UnitIsUnit, "targettarget", "player")
                local matchedSpell = hasOwnSpell
                local matchedBurst = hasOwnBurst and (not burstHitUnits[unitKey])
                local matchedSwing = hasOwnSwing
                local matchedPet   = hasOwnPet

                local icon, isPet, fontScale, iconScale = ns:GetAutoAttackIcon(), false, 1.0, 1.0
                if matchedSpell then
                    icon = ns:GetSpellIcon(lastPlayerSpellId) or icon
                    -- 仅群体 AoE 技能（如挥击/顺劈/奥爆/旋风斩/奉献）才开启多目标图标共享窗口；
                    -- 单体技能（如重击/割伤/槌击）只匹配 1 次，绝不串到旁边的怪头上！
                    if IsAoESpell(lastPlayerSpellId) then
                        lastSpellBurstId = lastPlayerSpellId
                        lastSpellBurstTime = now
                        burstHitUnits = { [unitKey] = true }
                    end
                    lastAoEPassTime = now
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
                    -- 即使未命中白名单，0.20s 同瞬间的副目标伤害也正常放行显示（使用武器图标，不串贴单体技能图标）
                    icon = ns:GetAutoAttackIcon()
                    burstHitUnits[unitKey] = true
                elseif tankingTarget == true and (not ns:IsSecret(damageType) and damageType == 1) then
                    icon = ns:GetAutoAttackIcon()
                    fontScale = 0.82
                    iconScale = 0.85
                elseif ns.db.filterOthers then
                    -- 严格过滤模式下，同一个怪已经消费过本波技能图标后的额外杂音直接丢弃
                    return
                else
                    icon = ResolveOutgoingIcon(false)
                    if icon == ns:GetAutoAttackIcon() then
                        fontScale = 0.82
                        iconScale = 0.85
                    end
                end

                ns:AddMessage({
                    track        = "outgoing",
                    text         = ns:FormatNumber(amount),
                    isSecret     = isAmtSecret,
                    color        = GetDamageColor(damageType, isCrit, isPet),
                    icon         = icon,
                    isCrit       = isCrit,
                    fontScale    = fontScale,
                    iconScale    = iconScale,
                    plateUnit    = isPlate and unitTarget or nil,
                    isMainTarget = (isTargetUnit or isTargetPlate) and true or false,
                })
            elseif (flag == "ABSORB" or flag == "BLOCK" or flag == "RESIST") and ns.db.showMisses then
                EmitCombatWord("outgoing", flag, GetActionOffset(flag), 0.92)
            end
        elseif ns.db.showMisses and (isTargetUnit or isTargetPlate) then
            local label = ACTION_LABELS[action]
            if label then
                EmitCombatWord("outgoing", action, GetActionOffset(action), 0.92)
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
    elseif event == "UNIT_AURA" then
        if arg1 == "player" then
            ScanPlayerHoTs()
        end
    elseif event == "UNIT_COMBAT" then
        OnUnitCombat(arg1, arg2, arg3, arg4, arg5)
    elseif event == "UNIT_SPELLCAST_SENT" then
        -- 提前记录玩家发起的技能（arg1=unit, arg2=target, arg3=castGUID, arg4=spellId）
        local unit, spellId = arg1, arg4
        if not ns:IsSecret(unit) and unit == "player" and not ns:IsSecret(spellId) and spellId then
            if IsHealingSpell(spellId) then
                lastHealSpellId = spellId
                lastHealSpellTime = GetTime()
            else
                lastPlayerSpellId = spellId
                lastPlayerSpellTime = GetTime()
            end
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellId = arg1, arg2, arg3
        if not ns:IsSecret(unit) and not ns:IsSecret(spellId) and spellId then
            if unit == "player" then
                if IsHealingSpell(spellId) then
                    lastHealSpellId = spellId
                    lastHealSpellTime = GetTime()
                else
                    lastPlayerSpellId = spellId
                    lastPlayerSpellTime = GetTime()
                end
                if ns.TrackSpellCooldown then
                    ns:TrackSpellCooldown(spellId)
                end
            elseif unit == "pet" then
                lastPetSpellId = spellId
                lastPetSpellTime = GetTime()
            end
        end
    elseif event == "PLAYER_SWING" then
        lastSwingTime = GetTime()
        swingAvailable = true
    elseif event == "COMBAT_TEXT_UPDATE" then
        OnCombatTextUpdate(arg1)
    end
end)
