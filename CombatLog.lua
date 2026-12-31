-- CHCombatAlert 战斗事件监听与解析模块
-- 适配 WoW Forever (16001) 客户端限制：
-- 1. 不使用受限的 COMBAT_LOG_EVENT_UNFILTERED
-- 2. 兼容 secret value（秘密值）：绝不对伤害/治疗数值做 >0 比较、算术或字符串拼接，直接交给 FontString:SetText 渲染

local _, ns = ...

local ST = {
    burstHitUnits             = {},
    channelSpellId            = nil,
    isChannelingDmg           = false,
    isChannelingAoE           = false,
    channelSchool             = nil,
    channelAoECd              = 0.60,
    channelAoEUnits           = {},
    lastChannelPollAt         = 0,
    lastAnySpellCastId        = nil,
    lastAnySpellCastTime      = 0,
    lastAoEPassTime           = 0,
    lastConfirmedMeleeAt      = 0,
    lastConsumedNextMeleeAt   = 0,
    lastEmittedSwingAt        = 0,
    lastEmittedSwingItem      = nil,
    lastHealSpellId           = nil,
    lastHealSpellTime         = 0,
    lastOutgoingEmit          = 0,
    lastPetSpellId            = nil,
    lastPetSpellTime          = 0,
    petChannelSpellId         = nil,
    petChannelSchool          = nil,
    petChannelCd              = 0.65,
    petChannelUnits           = {},
    lastPetChannelPollAt      = 0,
    lastPlayerHitTakenAt      = 0,
    lastSelfLeechHealTime     = 0,
    lastLeechDamageAt         = 0,
    lastSpellBurstId          = nil,
    lastSpellBurstTime        = 0,
    lastTargetHitCrit         = nil,
    lastTargetHitDmgType      = nil,
    lastTargetHitTime         = 0,
    lastTargetHitUnit         = "",
    meleeProcQuotaLeft        = 0,
    nextMainSwingReadyAt      = 0,
    queuedNextMeleeGraceUntil = 0,
    queuedNextMeleeId         = nil,
    queuedNextMeleeLit        = false,
    lastWordSpellId           = nil,
    lastWordSpellAt           = 0,
    lastDirectHitSpellId      = nil,
    lastDirectHitSpellAt      = 0,
    recentHitByGuid           = {},
    lastHitItem               = nil,
    lastHitAt                 = 0,
    lastKillGuid              = nil,
    lastKillAt                = 0,
}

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

-- 记录玩家最近施放的【直伤攻击技能队列】与【治疗技能】
local pendingDirectSpells = {}   -- FIFO 队列：{ spellId, castAt, expiresAt, minTravel, school, isAoE }
local recentSentTargets   = {}   -- 记录 UNIT_SPELLCAST_SENT 的施法目标名：{ [spellId] = { target, time } }，用于瞬秒拦截对自身释放的增益/饰品/药水！
local spellProfileCache   = {}   -- 法术伤害语义缓存：{ [spellId] = { hasDamage, isPeriodic, isPureDot } }
local scanTooltip         = nil  -- 延迟创建的隐藏法术说明扫描器
local nextPetSwingReadyAt = 0    -- 宠物近战平砍独立节拍配额计时器
local lastSwingTime = 0
local swingAvailable = false     -- 兼容单次挥击标记
local isAutoAttacking = false    -- 原生 PLAYER_ENTER_COMBAT / PLAYER_LEAVE_COMBAT 实时追踪玩家近战自动攻击开关！
local nextOffSwingReadyAt  = 0   -- 双持副手自动攻击冷却就绪时刻
local lastTargetChangeTime = 0
local lastCombatStartTime = 0
local AOE_BURST_WINDOW = 0.50   -- 同一波 AoE 伤害在 0.50s 内到达时，每只怪各复用 1 次该技能图标
local SPELL_MATCH_WINDOW = 2.00 -- 瞬发/有前摇/远程飞行弹道技能匹配窗口（秒，兼容 36 码暗影箭/火球/灵魂之火）
local SWING_MATCH_WINDOW = 1.40 -- 玩家平砍匹配窗口（秒，兼容熊形态等事件延迟）
local NEXT_MELEE_POST_WINDOW = 0.45 -- On-Next-Swing 技能挥出触发 SUCCEEDED 后的紧凑同帧结算窗（绝不挂留 3 秒误吸后续 0 伤害！）
local DOT_ACTIVE_WINDOW  = 34.0 -- 活跃 DoT 槽位跟踪有效期（秒，完整覆盖痛苦灾祸/生命虹吸/腐蚀术等 24-30s 持续时间）
local knownDotTargets    = {}   -- 按 UnitGUID 精确记录每只怪身上的【每技能独立跳字槽位】：{ expiresAt, dots = { [spellId] = slot } }
local activeTargetDots   = {}   -- 当前目标（target / 对应 nameplate）的实时槽位表（有 GUID 时与 knownDotTargets[guid].dots 共享同一引用！）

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

-- 根据施法目标名字精确查找对应单位 GUID（支持 @mouseover / @focus / target / nameplateN，确保鼠标指向宏挂多目标 DoT 100% 不漏显！）
local function ResolveUnitGuidByTargetName(targetName)
    if not targetName or targetName == "" then
        return SafeGetUnitGUID("target")
    end
    local candidates = { "mouseover", "target", "focus" }
    for _, u in ipairs(candidates) do
        if SafeGetUnitName(u) == targetName and SafeUnitCheck(UnitCanAttack, "player", u) ~= false then
            local g = SafeGetUnitGUID(u)
            if g then return g end
        end
    end
    for idx = 1, 20 do
        local np = "nameplate" .. idx
        if SafeGetUnitName(np) == targetName and SafeUnitCheck(UnitCanAttack, "player", np) ~= false then
            local g = SafeGetUnitGUID(np)
            if g then return g end
        end
    end
    return SafeGetUnitGUID("target")
end

-- 安全读取玩家当前主手与副手武器攻速（双持时 offSpeed > 0，单手/双手/变形时 offSpeed == nil）
local function SafeGetPlayerSwingSpeeds()
    if UnitAttackSpeed then
        local ok, mh, oh = pcall(UnitAttackSpeed, "player")
        if ok and mh and (not ns:IsSecret(mh)) and type(mh) == "number" and mh > 0.2 and mh < 10 then
            local validOh = (oh and (not ns:IsSecret(oh)) and type(oh) == "number" and oh > 0.2 and oh < 10) and oh or nil
            return mh, validOh
        end
    end
    return 2.0, nil
end

-- 判断玩家当前是否开启了近战自动攻击且处于近战可命中状态
local function IsPlayerMeleeSwingActive(now)
    if swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW then
        return true
    end

    local cur6603 = false
    if IsCurrentSpell then
        local ok, cur = pcall(IsCurrentSpell, 6603)
        if ok and (not ns:IsSecret(cur)) and cur == true then
            cur6603 = true
        end
    end

    local autoOn = isAutoAttacking or cur6603
    if not autoOn then return false end

    -- 检测自动攻击距离（仅在 API 明确返回 false/0 时拦截，绝不使用战斗中受限的 CheckInteractDistance！）
    local sawConfirmedInRange = false
    if C_Spell and C_Spell.IsSpellInRange then
        local ok, inRange = pcall(C_Spell.IsSpellInRange, 6603, "target")
        if ok and (not ns:IsSecret(inRange)) then
            if inRange == false then
                return false
            elseif inRange == true then
                sawConfirmedInRange = true
            end
        end
    elseif IsSpellInRange then
        local ok, inRange = pcall(IsSpellInRange, "攻击", "target")
        if ok and (not ns:IsSecret(inRange)) then
            if inRange == 0 then
                return false
            elseif inRange == 1 then
                sawConfirmedInRange = true
            end
        end
    end

    -- 组队/团本且距离 API 未能确认（返回 nil/Secret）时：
    -- 若目标并非正在打自己，要求客户端当前确实点亮了 IsCurrentSpell(6603) 自动攻击框，
    -- 既彻底避免因残留 isAutoAttacking 误弹远处队友的平砍，又绝不误杀正常近战伤害！
    if not sawConfirmedInRange and not cur6603 then
        local inGroup = (IsInGroup and SafeUnitCheck(IsInGroup) == true) or (IsInRaid and SafeUnitCheck(IsInRaid) == true)
        if inGroup and SafeUnitCheck(UnitIsUnit, "targettarget", "player") ~= true then
            return false
        end
    end

    return true
end

-- 检查或消费玩家一次真实的近战平砍配额（支持主副手双持独立节拍，彻底解决猫德/盗贼/狂暴战/惩戒骑不抗怪时白字平砍全漏显，以及熊T抗怪时误放行队友白字的问题！）
local function CheckPlayerAutoSwingReady(now)
    if ST.isChannelingDmg then return false end
    if swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW then
        return true
    end
    if not IsPlayerMeleeSwingActive(now) then return false end
    local _, ohSpeed = SafeGetPlayerSwingSpeeds()
    if now >= ST.nextMainSwingReadyAt then return true end
    if ohSpeed and now >= nextOffSwingReadyAt then return true end
    return false
end

local function ConsumePlayerAutoSwing(now)
    if swingAvailable and (now - lastSwingTime) <= SWING_MATCH_WINDOW then
        swingAvailable = false
    end
    local mhSpeed, ohSpeed = SafeGetPlayerSwingSpeeds()
    local mhCd = math.max(0.45, mhSpeed * 0.72)
    if now >= ST.nextMainSwingReadyAt or (not ohSpeed) then
        ST.nextMainSwingReadyAt = now + mhCd
    elseif ohSpeed and now >= nextOffSwingReadyAt then
        nextOffSwingReadyAt = now + math.max(0.40, ohSpeed * 0.70)
    end
    ST.lastConfirmedMeleeAt = now
    ST.meleeProcQuotaLeft = 2
end

-- 扫描玩家身上激活的圣印/武器附伤光环图标（用于圣骑士圣印神圣附伤、萨满火舌/冰封/风怒、盗贼速效药膏伴生显示真实图标！）
local function MatchActiveMeleeProcIcon(damageType)
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) and not UnitBuff then
        return nil
    end
    for i = 1, 40 do
        local name, icon
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if ok and aura == nil then
                break
            elseif ok and type(aura) == "table" then
                name, icon = aura.name, aura.icon
            end
        elseif UnitBuff then
            name, icon = UnitBuff("player", i)
            if not name then break end
        end
        if name and not ns:IsSecret(name) and type(name) == "string" then
            local safeIcon = (icon and not ns:IsSecret(icon)) and icon or nil
            if damageType == 2 and (name:find("圣印", 1, true) or name:find("Seal of", 1, true)) then
                return safeIcon
            elseif damageType == 4 and (name:find("火舌", 1, true) or name:find("Flametongue", 1, true) or name:find("火焰石", 1, true)) then
                return safeIcon
            elseif damageType == 16 and (name:find("冰封", 1, true) or name:find("Frostbrand", 1, true)) then
                return safeIcon
            end
        end
    end
    return nil
end

-- 尝试匹配玩家近战挥击同帧（0.15s 内）触发的武器附伤（圣骑士圣印神圣伤害、萨满火舌/冰封/风怒、盗贼速效毒药自然伤害）
local function TryConsumeMeleeProcCompanion(damageType, isDmgTypeKnown, now)
    if ST.meleeProcQuotaLeft <= 0 or (now - ST.lastConfirmedMeleeAt) > 0.15 then
        return false, nil
    end
    if not isDmgTypeKnown then return false, nil end
    local procIcon = MatchActiveMeleeProcIcon(damageType)
    if procIcon then
        ST.meleeProcQuotaLeft = ST.meleeProcQuotaLeft - 1
        return true, procIcon
    end
    -- 盗贼速效/致伤药膏（自然 8）或萨满风怒武器同帧连击（物理 1）
    if UnitClass then
        local ok, _, cls = pcall(UnitClass, "player")
        if ok and not ns:IsSecret(cls) then
            if cls == "ROGUE" and damageType == 8 then
                ST.meleeProcQuotaLeft = ST.meleeProcQuotaLeft - 1
                return true, "Interface\\Icons\\Ability_Poisons"
            elseif cls == "SHAMAN" and (damageType == 1 or damageType == 4 or damageType == 16) then
                ST.meleeProcQuotaLeft = ST.meleeProcQuotaLeft - 1
                return true, ns:GetAutoAttackIcon()
            elseif cls == "PALADIN" and damageType == 2 then
                ST.meleeProcQuotaLeft = ST.meleeProcQuotaLeft - 1
                return true, "Interface\\Icons\\Ability_ThunderBolt"
            end
        end
    end
    return false, nil
end

-- 检查并消费宠物近战平砍配额（解决兽王猎/恶魔术/邪DK 开启宠物伤害时宝宝平砍被过滤的问题）
local function TryConsumePetAutoSwing(unitTarget, isPhysicalDmg, now)
    if not (ns.db and ns.db.showPetDamage and isPhysicalDmg) then return false end
    if now < nextPetSwingReadyAt then return false end
    if not UnitExists or SafeUnitCheck(UnitExists, "pet") ~= true then return false end
    if UnitIsDead and SafeUnitCheck(UnitIsDead, "pet") == true then return false end
    if SafeUnitCheck(UnitIsUnit, "pettarget", unitTarget) ~= true then return false end
    local pSpeed = 2.0
    if UnitAttackSpeed then
        local ok, ps = pcall(UnitAttackSpeed, "pet")
        if ok and ps and (not ns:IsSecret(ps)) and type(ps) == "number" and ps > 0.3 and ps < 8 then
            pSpeed = ps
        end
    end
    nextPetSwingReadyAt = now + math.max(0.75, pSpeed * 0.72)
    return true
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

-- 不同特殊效果统一放在目标血条右侧（清爽整齐不压中间伤害数字，也不再左右乱跳）
local function GetActionOffset(code)
    if code == "DODGE" then return 92 end
    if code == "PARRY" then return 92 end
    if code == "BLOCK" then return 92 end
    if code == "MISS"  then return 92 end
    if code == "RESIST" then return 92 end
    if code == "ABSORB" then return 92 end
    if code == "IMMUNE" then return 92 end
    return 92
end

-- 玩家自身防御/未命中特殊文字（< 躲闪 > / < 未命中 > 等）统一放在人物右侧空白区，避开左侧头像与正中技能监控区！
local function GetIncomingActionOffset(_)
    return 410
end

-- 活跃 HoT 光环追踪表：[spellId/name] = { icon, tickInterval, lastTickAt, name }
local activeHoTs = {}
-- 活跃被动反伤 / 护盾光环缓存（随 ScanPlayerHoTs 同步维护，零战斗循环开销！）
local activeReflectAuras = {} -- [school] = { icon, name, lastFiredAt }

local REFLECT_AURA_RULES = {
    { kw = "荆棘术",         en = "Thorns",             school = 8  }, -- 德鲁伊荆棘术（自然）
    { kw = "闪电之盾",       en = "Lightning Shield",   school = 8  }, -- 萨满闪电之盾（自然）
    { kw = "惩罚光环",       en = "Retribution Aura",   school = 2  }, -- 圣骑士惩罚光环（神圣）
    { kw = "火焰之盾",       en = "Fire Shield",        school = 4  }, -- 小鬼/道具火焰之盾（火焰）
    { kw = "火焰反射",       en = "Flame Reflector",    school = 4  },
    { kw = "献祭光环",       en = "Immolation Aura",    school = 4  },
    { kw = "冰甲术",         en = "Ice Armor",          school = 16 },
    { kw = "霜甲术",         en = "Frost Armor",        school = 16 },
    { kw = "熔岩护甲",       en = "Molten Armor",       school = 4  },
    { kw = "尖刺",           en = "Spike",              school = 1  }, -- 盾刺（物理）
}

local function MatchReflectRule(name)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return nil end
    for i = 1, #REFLECT_AURA_RULES do
        local rule = REFLECT_AURA_RULES[i]
        if name:find(rule.kw, 1, true) or name:find(rule.en, 1, true) then
            return rule
        end
    end
    return nil
end

-- 当玩家刚受到伤害后的 0.35s 内，检查是否可匹配身上激活的反伤光环（解决荆棘术/惩罚光环/盾刺/闪电之盾漏显）
local function TryConsumeReflectAura(damageType, isDmgTypeKnown, now)
    if (now - ST.lastPlayerHitTakenAt) > 0.35 then return false, nil end
    if not isDmgTypeKnown then return false, nil end
    local info = activeReflectAuras[damageType]
    if info and (now - (info.lastFiredAt or 0)) >= 0.25 then
        info.lastFiredAt = now
        return true, info.icon
    end
    return false, nil
end

-- 智能单人零漏显判定：仅在玩家【未组队/团队】且【战斗中】且【目标正在打玩家本人或宠物】时开启兜底放行，
-- 彻底解决单刷时未知饰品特效、武器触发、新技能、额外攻击被误拦截，同时绝不混入野外路人或副本队友伤害！
local function IsSoloExclusiveTarget(unitTarget, isSameTarget, inCombat)
    if inCombat ~= true then return false end
    local inGroup = false
    if IsInGroup then
        local okG, g = pcall(IsInGroup)
        if okG and not ns:IsSecret(g) and g == true then inGroup = true end
    end
    if not inGroup and IsInRaid then
        local okR, r = pcall(IsInRaid)
        if okR and not ns:IsSecret(r) and r == true then inGroup = true end
    end
    if inGroup then return false end

    if isSameTarget then
        local tToMe = SafeUnitCheck(UnitIsUnit, "targettarget", "player")
        local tToPet = SafeUnitCheck(UnitIsUnit, "targettarget", "pet")
        if tToMe == true or tToPet == true then
            return true
        end
        return false
    end
    local unitTargetToken = unitTarget .. "target"
    if SafeUnitCheck(UnitIsUnit, unitTargetToken, "player") == true
        or SafeUnitCheck(UnitIsUnit, unitTargetToken, "pet") == true
    then
        return true
    end
    return false
end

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
    elseif name:find("恶魔耐力", 1, true) or name:find("Fel Stamina", 1, true) then
        return 4.0
    elseif name:find("邪甲术", 1, true) or name:find("魔甲术", 1, true) or name:find("Fel Armor", 1, true) or name:find("Demon Armor", 1, true) then
        return 5.0
    end
    return 3.0
end

local HOT_KEYWORDS = {
    "回春", "愈合", "恢复", "生命绽放", "野性成长", "狂暴回复", "宁静",
    "恶魔耐力", "邪甲术", "魔甲术",
    "Rejuv", "Regrowth", "Renew", "Lifebloom", "Wild Growth", "Frenzied", "Tranquility",
    "Fel Stamina", "Fel Armor", "Demon Armor",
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

-- 扫描玩家身上的增益光环，更新活跃 HoT 列表与被动反伤光环缓存（带 0.06s 合并节流，减轻团本 UNIT_AURA 风暴开销）
local lastHoTScanAt = 0
local function ScanPlayerHoTs(force)
    local now = GetTime()
    if (not force) and (now - lastHoTScanAt) < 0.06 then
        return
    end
    lastHoTScanAt = now
    local seen = {}
    local seenReflect = {}

    for i = 1, 40 do
        local name, icon, spellId
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if ok and aura == nil then
                break
            elseif ok and type(aura) == "table" then
                name = aura.name
                icon = aura.icon
                spellId = aura.spellId
            end
        elseif UnitBuff then
            local bName, bIcon, _, _, _, _, _, _, _, bSpellId = UnitBuff("player", i)
            if not bName then break end
            name, icon, spellId = bName, bIcon, bSpellId
        else
            break
        end

        if name and not ns:IsSecret(name) then
            local safeIcon = (icon and not ns:IsSecret(icon)) and icon or nil
            if IsHoTName(name) then
                local key = (spellId and not ns:IsSecret(spellId)) and spellId or name
                seen[key] = true
                local existing = activeHoTs[key]
                if existing then
                    existing.icon = safeIcon or existing.icon
                else
                    activeHoTs[key] = {
                        name         = name,
                        icon         = safeIcon,
                        tickInterval = GetHoTTickInterval(name),
                        lastTickAt   = now,
                    }
                end
            end
            local reflRule = MatchReflectRule(name)
            if reflRule then
                local sc = reflRule.school
                seenReflect[sc] = true
                local existingRefl = activeReflectAuras[sc]
                if existingRefl then
                    existingRefl.icon = safeIcon or existingRefl.icon
                else
                    activeReflectAuras[sc] = {
                        name        = name,
                        icon        = safeIcon,
                        lastFiredAt = 0,
                    }
                end
            end
        end
    end

    -- 清除已消失的 HoT 与反伤光环
    for k in pairs(activeHoTs) do
        if not seen[k] then
            activeHoTs[k] = nil
        end
    end
    for sc in pairs(activeReflectAuras) do
        if not seenReflect[sc] then
            activeReflectAuras[sc] = nil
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
    local dedupWin = (track == "outgoing" and code == "IMMUNE") and 2.00 or 0.60
    if key == lastAlertKey and (now - lastAlertTime) < dedupWin then
        return
    end
    lastAlertKey = key
    lastAlertTime = now

    local isHighAlert = (track == "outgoing" and (code == "MISS" or code == "RESIST" or code == "IMMUNE" or code == "EVADE" or code == "REFLECT"))
    local text
    local alignOverride = nil
    local finalXOffset = xOffset or 0
    if track == "incoming" then
        -- 玩家自身闪避/未命中/吸收：统一放在右侧左对齐，彻底避开左侧头像与中间 WA 技能监控区！
        text = "< " .. label .. " >"
        alignOverride = "LEFT"
        finalXOffset = 410
    else
        text = isHighAlert and (label .. "！") or label
        -- 对敌特殊效果文字统一放在目标血条右侧左对齐，不再压住中间或偏左的伤害数字
        alignOverride = "LEFT"
        finalXOffset = 88
    end
    local finalScale = fontScale or (isHighAlert and 0.98 or 0.88)

    ns:AddMessage({
        track         = track or "outgoing",
        text          = text,
        color         = GetActionColor(code),
        icon          = icon,
        fontScale     = finalScale,
        fontFlags     = "OUTLINE",
        isWord        = true,
        isCrit        = false,
        duration      = isHighAlert and 1.55 or nil,
        plateUnit     = extraOpts and extraOpts.plateUnit or nil,
        isMainTarget  = (extraOpts and extraOpts.isMainTarget ~= nil) and extraOpts.isMainTarget or true,
        xOffset       = finalXOffset,
        yOffset       = isHighAlert and 12 or 0,
        alignOverride = alignOverride,
    })
end

local function EmitAlertOnce(label, color, fontScale, _, xOffset)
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
        fontScale = fontScale or 1.08,
        fontFlags = "OUTLINE",
        isWord    = true,
        xOffset   = xOffset or 0,
    })
end

-- 安全的法术图标兜底解析（仅用于未开启 filterOthers 时的回退）
local function ResolveOutgoingIcon(isPet)
    local now = GetTime()
    if isPet and ST.lastPetSpellId and (now - ST.lastPetSpellTime) <= SPELL_MATCH_WINDOW then
        local icon = ns:GetSpellIcon(ST.lastPetSpellId)
        ST.lastPetSpellId = nil
        return icon
    end
    for i = 1, #pendingDirectSpells do
        local entry = pendingDirectSpells[i]
        if now <= entry.expiresAt then
            table.remove(pendingDirectSpells, i)
            return ns:GetSpellIcon(entry.spellId) or ns:GetAutoAttackIcon()
        end
    end
    return ns:GetAutoAttackIcon()
end

-- 根据伤害系别选择颜色：
-- 1. 普通攻击 / 物理无属性伤害（damageType == 1）暴击时：显示醒目的金黄色（ns.Colors.crit）+ 金色光晕
-- 2. 其他带属性的攻击（damageType > 1：暗影/火焰/冰霜/自然/奥术/神圣）开启法术系别配色时：暴击保持原属性颜色不变 + 同属性色发光光晕！
local function GetDamageColor(damageType, isCrit, isPet)
    if isPet then
        return isCrit and ns.Colors.crit or ns.Colors.pet
    end
    if not ns:IsSecret(damageType) and type(damageType) == "number" then
        if damageType > 1 and ns.db.showSchoolColors and ns.Colors.schools[damageType] then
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
    "复苏", "治疗波", "治疗链", "治疗之涌", "激流", "圣盾", "治疗石", "药水", "绷带", "食物",
    "Heal", "Rejuv", "Regrowth", "Renew", "Flash", "Prayer", "Riptide",
    "Tranquility", "Frenzied", "Lifebloom", "Nourish", "Mending", "Healthstone", "Bandage", "Potion",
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

-- 全职业 DoT / 持续引导伤害技能关键字（精准词条，绝不用“圣印/吸取法力/痛苦压制”等无直伤 Buff 泛词）
local DOT_KEYWORDS = {
    -- 术士
    "折磨", "腐蚀", "痛苦诅咒", "痛苦灾祸", "痛楚", "痛苦无常", "献祭", "虹吸", "吸取生命", "吸取灵魂", "地狱烈焰", "火焰之雨", "暗影烈焰", "厄运", "末日",
    "Torment", "Corruption", "Agony", "Bane of Agony", "Immolate", "Siphon", "Unstable Affliction", "Drain Life", "Drain Soul", "Hellfire", "Rain of Fire", "Seed of Corruption", "Shadowflame", "Doom",
    -- 牧师
    "暗言术：痛", "暗言术:痛", "吸血鬼之触", "噬灵瘟疫", "精神鞭笞", "精神灼烧", "神圣之火", "苦修",
    "Shadow Word: Pain", "Vampiric Touch", "Devouring Plague", "Mind Flay", "Mind Sear", "Holy Fire", "Penance",
    -- 德鲁伊
    "月火", "虫群", "阳炎", "割裂", "斜掠", "痛击", "飓风", "星辰坠落", "割伤", "野性蘑菇", "纠缠根须",
    "Moonfire", "Insect Swarm", "Sunfire", "Rip", "Rake", "Thrash", "Hurricane", "Starfall", "Lacerate", "Entangling Roots",
    -- 猎人
    "毒蛇钉刺", "黑箭", "爆炸射击", "爆炸陷阱", "献祭陷阱", "乱射",
    "Serpent Sting", "Black Arrow", "Explosive Shot", "Explosive Trap", "Immolation Trap", "Volley",
    -- 盗贼
    "绞喉", "致命药膏", "流血", "割裂",
    "Garrote", "Rupture", "Deadly Poison",
    -- 战士
    "撕裂", "重伤",
    "Rend", "Deep Wounds",
    -- 法师
    "点燃", "活体炸弹", "炎爆术", "暴风雪", "烈焰风暴", "奥术飞弹", "霜火之箭",
    "Ignite", "Living Bomb", "Pyroblast", "Blizzard", "Flamestrike", "Arcane Missiles", "Frostfire Bolt",
    -- 萨满
    "烈焰震击", "地震", "熔岩图腾",
    "Flame Shock", "Earthquake", "Magma Totem",
    -- 圣骑士 / 死亡骑士
    "奉献", "谴责", "冰霜疫病", "血之疫病", "枯萎凋零",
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

-- 真正的读条引导伤害技能（已剔除无伤害的“吸取法力/生命通道”，CHANNEL_STOP 时自动销毁槽位）
local CHANNEL_KEYWORDS = {
    "折磨", "吸取生命", "吸取灵魂", "地狱烈焰", "火焰之雨",
    "精神鞭笞", "精神灼烧", "苦修", "暴风雪", "奥术飞弹", "飓风", "乱射",
    "Torment", "Drain Life", "Drain Soul", "Hellfire", "Rain of Fire",
    "Mind Flay", "Mind Sear", "Penance", "Blizzard", "Arcane Missiles", "Hurricane", "Volley",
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

local function IsChannelSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    return IsChannelSpellName(ns:GetSpellName(spellId))
end

-- 无伤害纯工具 / 诅咒 / 控制 / Buff / 饰品 / 消耗品 / 坐骑（第 1 道精确过滤字典）
-- 原则：
-- 1. 绝不使用宽泛短词（如“狂暴/迅捷/嗜血/毒药/光环/灼热图腾/盾击/拳击”），避免误杀战士“嗜血”、武器技能或自定义真伤害技能！
-- 2. 精准区分同名异义技能（如萨满增益“嗜血”vs 战士伤害“嗜血”、蓝胖子嘲讽“折磨”vs 术士引导“折磨”），交由官方说明语义判定！
local EXACT_NON_DAMAGE_NAMES = {
    ["狂暴"] = true, ["疾跑"] = true, ["闪避"] = true, ["消失"] = true, ["潜行"] = true,
    ["激怒"] = true, ["激活"] = true, ["低吼"] = true, ["嘲讽"] = true, ["鲁莽"] = true,
    ["闪现"] = true, ["唤醒"] = true, ["沉默"] = true, ["恐惧"] = true, ["放逐"] = true,
    ["诱惑"] = true, ["感知"] = true, ["假死"] = true, ["威慑"] = true, ["逃脱"] = true,
    ["误导"] = true, ["妖术"] = true, ["风剪"] = true, ["开锁"] = true, ["扰乱"] = true,
    ["偷袭"] = true, ["肾击"] = true, ["重击"] = true, ["冷血"] = true, ["冲动"] = true, ["佯攻"] = true,
    ["切割"] = true, ["浩劫"] = true, ["援护"] = true, ["冲锋"] = true, ["拦截"] = true,
    ["伺机待发"] = true, ["预谋"] = true, ["暗影步"] = true, ["英勇"] = true,
    ["Berserking"] = true, ["Sprint"] = true, ["Evasion"] = true, ["Vanish"] = true,
    ["Stealth"] = true, ["Enrage"] = true, ["Innervate"] = true, ["Growl"] = true,
    ["Taunt"] = true, ["Recklessness"] = true, ["Blink"] = true, ["Evocation"] = true,
    ["Silence"] = true, ["Fear"] = true, ["Banish"] = true, ["Feign Death"] = true,
    ["Deterrence"] = true, ["Disengage"] = true, ["Misdirection"] = true, ["Hex"] = true,
    ["Wind Shear"] = true, ["Distract"] = true, ["Cheap Shot"] = true, ["Kidney Shot"] = true, ["Bash"] = true,
    ["Cold Blood"] = true, ["Adrenaline Rush"] = true, ["Feint"] = true, ["Slice and Dice"] = true,
    ["Preparation"] = true, ["Premeditation"] = true, ["Shadowstep"] = true, ["Havoc"] = true,
    ["Charge"] = true, ["Intercept"] = true, ["Intervene"] = true, ["Heroism"] = true,
}

local NON_DAMAGE_KEYWORDS = {
    -- 术士全系无伤害诅咒、结界、增幅、宠物契约与工具（含无限服灾祸变体）
    "元素诅咒", "元素灾祸", "暗影诅咒", "暗影灾祸", "鲁莽诅咒", "鲁莽灾祸",
    "虚弱诅咒", "虚弱灾祸", "语言诅咒", "语言灾祸", "疲劳诅咒", "疲劳灾祸",
    "诅咒增幅", "恶魔牺牲", "恶魔支配", "灵魂链接", "恶魔优雅", "恶魔法阵", "恶魔传送门",
    "防护暗影结界", "暗影防护", "防护火焰结界", "防护冰霜结界", "吸取法力", "生命通道",
    "解除诅咒", "驱散诅咒", "恐惧嚎叫", "奴役恶魔", "生命分流", "黑暗契约",
    "魔甲术", "邪甲术", "恶魔皮肤", "侦测隐形", "魔息术", "治疗石", "灵魂石", "火焰石", "法术石",
    "灵魂碎裂", "基尔罗格", "召唤", "不灭决心", "黑暗再生", "灵魂收割",
    "Curse of the Elements", "Curse of Shadow", "Curse of Recklessness",
    "Curse of Weakness", "Curse of Tongues", "Curse of Exhaustion",
    "Amplify Curse", "Demonic Sacrifice", "Fel Domination", "Soul Link", "Shadow Ward",
    "Drain Mana", "Health Funnel", "Howl of Terror", "Remove Curse",
    "Enslave Demon", "Life Tap", "Dark Pact", "Demonic Grace", "Demonic Circle",
    -- 德鲁伊 / 战士 / 圣骑士 / DK 无伤害技能（咆哮、精灵之火、破甲、圣印、树皮、祝福等）
    "精灵之火", "挫志咆哮", "挑战咆哮", "狂奔怒吼", "野性冲锋", "树皮术",
    "猛虎之怒", "急奔", "生存本能", "自然之握", "休眠", "安抚动物",
    "盾墙", "破釜沉舟", "狂暴之怒", "血性狂暴", "战斗怒吼", "命令怒吼",
    "挫志怒吼", "挑战怒吼", "刺耳怒吼", "破胆怒吼", "破甲攻击",
    "死亡之愿", "反击风暴", "盾牌格挡", "法术反射", "缴械",
    "圣印", "圣佑术", "圣盾术", "神恩术", "神圣恳求", "复仇之怒", "忏悔", "正义之怒",
    "保护祝福", "自由祝福", "牺牲祝福", "拯救祝福", "王者祝福", "力量祝福", "智慧祝福", "庇护祝福", "野性印记",
    "寒冬号角", "冰封之韧", "反魔法护罩", "白骨之盾", "心灵冰冻", "绞袭", "活力分流",
    -- 法师 / 牧师 / 盗贼 / 猎人 / 萨满 无伤害辅助、控场、爆发增益与无伤害图腾
    "变形术", "法术反制", "法术偷取", "气定神闲", "奥术强化", "冰冷血脉",
    "寒冰屏障", "寒冰护体", "法力护盾", "防护火焰", "防护冰霜", "魔法抑制", "魔法增效", "缓落", "隐形术", "镜像",
    "真言术：韧", "真言术:韧", "真言术：盾", "真言术:盾", "心灵之火", "渐隐", "心灵专注",
    "能量灌注", "痛苦压制", "消散", "吸血鬼的拥抱", "心灵尖啸", "精神控制", "束缚亡灵",
    "闷棍", "致盲", "嫁祸诀窍", "拆卸", "斗篷",
    "猎人印记", "急速射击", "狂野怒火", "震荡射击",
    "冰冻陷阱", "冰霜陷阱", "毒蛇陷阱", "恐吓野兽", "野兽之眼", "鹰眼术", "照明弹", "追踪",
    "元素掌握", "自然迅捷", "萨满之怒", "幽魂之狼",
    "水之护盾", "大地之盾", "火舌武器", "风怒武器", "石化武器", "冰封武器", "大地生命武器",
    "战栗图腾", "净化图腾", "清毒图腾", "大地之力图腾", "风怒图腾", "空气之怒图腾", "石肤图腾",
    "治疗之泉", "法力之泉", "法力之潮", "根基图腾", "火元素图腾", "土元素图腾",
    -- 种族天赋、饰品主动爆发、药水合剂、工程道具、专业与坐骑
    "亡灵意志", "血性狂怒", "石像形态", "逃命专家", "影遁", "奥术洪流", "战争践踏",
    "短暂强力", "短暂能量", "不稳定的力量", "思维加速", "生命护符", "战斗徽章", "饰品",
    "火箭靴", "降落伞", "隐形装置", "药水", "药剂", "合剂", "茶", "法力宝石",
    "磨刀石", "平衡石", "巫师之油", "法力之油", "速效药膏", "麻痹药膏", "减速药膏", "致伤药膏",
    "驱散魔法", "净化术", "清洁术", "消毒术", "水下呼吸", "复活", "复生", "起死回生",
    "传送", "炉石", "附魔", "草药", "采矿", "剥皮", "钓鱼", "烹饪", "急救",
    "坐骑", "骑乘", "缰绳", "哨子", "形态", "姿态", "变身",
    "Faerie Fire", "Demoralizing Roar", "Challenging Roar", "Barkskin",
    "Tiger's Fury", "Dash", "Sunder Armor", "Bloodrage",
    "Death Wish", "Disarm", "Counterspell", "Spellsteal",
    "Presence of Mind", "Arcane Power", "Icy Veins", "Pain Suppression", "Power Infusion",
    "Polymorph", "Sap", "Blind", "Ice Block", "Ice Barrier", "Mana Shield", "Dispel",
    "Cleanse", "Hunter's Mark", "Rapid Fire", "Bestial Wrath", "Concussive Shot",
    "Freezing Trap", "Frost Trap", "Will of the Forsaken", "Blood Fury", "Stoneform",
    "Escape Artist", "Shadowmeld", "Arcane Torrent", "War Stomp", "Shield Wall", "Last Stand",
}

-- 仅针对技能说明可能只写“向敌人射击/投掷”而未出现“伤害”二字的基础远程武器动作保底白名单
local WEAPON_SHOOT_KEYWORDS = {
    "射击", "自动射击", "投掷",
    "Shoot", "Auto Shot", "Throw",
}

local function IsNonDamageByKeyword(name)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    if EXACT_NON_DAMAGE_NAMES[name] then
        return true
    end
    for _, kw in ipairs(NON_DAMAGE_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 检查客户端原生法术友善/被动标记（纯增益 Buff 或被动技能绝不可能对怪物造成直接伤害）
local function IsHelpfulOrPassiveOnly(spellId, spellName)
    if C_Spell and C_Spell.IsSpellPassive then
        local ok, pas = pcall(C_Spell.IsSpellPassive, spellId)
        if ok and not ns:IsSecret(pas) and pas == true then return true end
    elseif IsPassiveSpell then
        local ok, pas = pcall(IsPassiveSpell, spellId)
        if ok and not ns:IsSecret(pas) and pas then return true end
    end

    local helpful, harmful = nil, nil
    if C_Spell and C_Spell.IsSpellHelpful then
        local ok1, h1 = pcall(C_Spell.IsSpellHelpful, spellId)
        if ok1 and not ns:IsSecret(h1) then helpful = (h1 == true) end
    elseif IsHelpfulSpell and spellName then
        local ok1, h1 = pcall(IsHelpfulSpell, spellName)
        if ok1 and not ns:IsSecret(h1) then helpful = (h1 and true or false) end
    end
    if C_Spell and C_Spell.IsSpellHarmful then
        local ok2, h2 = pcall(C_Spell.IsSpellHarmful, spellId)
        if ok2 and not ns:IsSecret(h2) then harmful = (h2 == true) end
    elseif IsHarmfulSpell and spellName then
        local ok2, h2 = pcall(IsHarmfulSpell, spellName)
        if ok2 and not ns:IsSecret(h2) then harmful = (h2 and true or false) end
    end
    if helpful == true and harmful == false then
        return true
    end
    return false
end

-- 提取法术官方说明文本（优先 C_Spell.GetSpellDescription，兜底隐藏 GameTooltip 扫描）
local function ReadSpellDescriptionText(spellId)
    if C_Spell and C_Spell.GetSpellDescription then
        local ok, desc = pcall(C_Spell.GetSpellDescription, spellId)
        if ok and desc and not ns:IsSecret(desc) and type(desc) == "string" and #desc >= 6 then
            return desc
        end
    elseif GetSpellDescription then
        local ok, desc = pcall(GetSpellDescription, spellId)
        if ok and desc and not ns:IsSecret(desc) and type(desc) == "string" and #desc >= 6 then
            return desc
        end
    end

    if CreateFrame and WorldFrame then
        if not scanTooltip then
            local okTip, tip = pcall(CreateFrame, "GameTooltip", "CHCombatAlert_ScanTooltip", nil, "GameTooltipTemplate")
            if okTip and tip then
                pcall(tip.SetOwner, tip, WorldFrame, "ANCHOR_NONE")
                scanTooltip = tip
            end
        end
        if scanTooltip and scanTooltip.SetSpellByID then
            pcall(scanTooltip.SetOwner, scanTooltip, WorldFrame, "ANCHOR_NONE")
            pcall(scanTooltip.ClearLines, scanTooltip)
            local okSet = pcall(scanTooltip.SetSpellByID, scanTooltip, spellId)
            if okSet and scanTooltip.NumLines then
                local okNum, n = pcall(scanTooltip.NumLines, scanTooltip)
                if okNum and type(n) == "number" and n >= 2 then
                    local parts = {}
                    for idx = 2, math.min(n, 10) do
                        local leftFS = _G["CHCombatAlert_ScanTooltipTextLeft" .. idx]
                        if leftFS and leftFS.GetText then
                            local okTxt, txt = pcall(leftFS.GetText, leftFS)
                            if okTxt and txt and not ns:IsSecret(txt) and type(txt) == "string" and txt ~= "" then
                                table.insert(parts, txt)
                            end
                        end
                    end
                    local joined = table.concat(parts, "。")
                    if #joined >= 6 then
                        return joined
                    end
                end
            end
        end
    end
    return nil
end

-- 分句级法术说明语义分析器（永久缓存）：
-- 自动识破一切“提高法术伤害/降低受到的伤害/吸收伤害/受到伤害可能打断/反伤光环/坐骑/饰品/无伤诅咒”，
-- 同时精准识别主动直伤、混合直伤+DoT 与纯周期 DoT！
local function InspectSpellDamageProfile(spellId, isPetSpell)
    if not spellId or ns:IsSecret(spellId) then
        return { hasDamage = false, isPeriodic = false, isPureDot = false }
    end
    local cacheKey = isPetSpell and ("pet:" .. tostring(spellId)) or spellId
    local cached = spellProfileCache[cacheKey]
    if cached then
        return cached
    end

    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then
        return { hasDamage = false, isPeriodic = false, isPureDot = false }
    end

    -- 1. 命中纯无伤害黑名单 -> 直接永久缓存为无伤害！
    if IsNonDamageByKeyword(name) then
        local prof = { hasDamage = false, isPeriodic = false, isPureDot = false }
        spellProfileCache[cacheKey] = prof
        return prof
    end

    -- 2. 【核心防误杀铁律】玩家已知真伤害 DoT / 引导技能（且未命中无伤害黑名单）100% 优先放行！
    -- 绝不让 IsHelpfulOrPassiveOnly 把地狱烈焰/神圣新星等带自身效果或治疗效果的群体伤害技能误判成无伤害！
    -- 注意：宠物技能不套用玩家引导白名单，避免蓝胖子 0 伤害嘲讽“折磨”与玩家术士引导“折磨”重名混淆！
    local isKnownChannel = (not isPetSpell) and IsChannelSpellName(name)
    local isKnownDot     = (not isPetSpell) and IsDoTOrChannelSpell(spellId)
    local isWeaponShoot  = false
    for _, kw in ipairs(WEAPON_SHOOT_KEYWORDS) do
        if name == kw then
            isWeaponShoot = true
            break
        end
    end
    if isKnownChannel or isKnownDot then
        local isKnownPure = (not isKnownChannel) and (name:find("腐蚀", 1, true) or name:find("痛苦", 1, true)
            or name:find("痛楚", 1, true) or name:find("灾祸", 1, true) or name:find("虹吸", 1, true)
            or name:find("无常", 1, true) or name:find("厄运", 1, true) or name:find("末日", 1, true)
            or name:find("暗言术", 1, true) or name:find("吸血鬼之触", 1, true) or name:find("噬灵瘟疫", 1, true)
            or name:find("虫群", 1, true) or name:find("割裂", 1, true) or name:find("绞喉", 1, true)
            or name:find("撕裂", 1, true) or name:find("毒蛇钉刺", 1, true) or name:find("黑箭", 1, true)
            or name:find("活体炸弹", 1, true) or name:find("冰霜疫病", 1, true) or name:find("血之疫病", 1, true)
            or name:find("Corruption", 1, true) or name:find("Agony", 1, true) or name:find("Bane", 1, true)
            or name:find("Siphon", 1, true) or name:find("Unstable Affliction", 1, true)
            or name:find("Shadow Word: Pain", 1, true) or name:find("Vampiric Touch", 1, true)
            or name:find("Devouring Plague", 1, true) or name:find("Insect Swarm", 1, true)
            or name:find("Rupture", 1, true) or name:find("Garrote", 1, true) or name:find("Rend", 1, true)
            or name:find("Serpent Sting", 1, true) or name:find("Black Arrow", 1, true))
        local isHybrid = name:find("献祭", 1, true) or name:find("月火", 1, true) or name:find("阳炎", 1, true)
            or name:find("烈焰震击", 1, true) or name:find("神圣之火", 1, true) or name:find("斜掠", 1, true)
            or name:find("痛击", 1, true) or name:find("割伤", 1, true) or name:find("爆炸射击", 1, true)
            or name:find("炎爆术", 1, true) or name:find("霜火之箭", 1, true)
            or name:find("Immolate", 1, true) or name:find("Moonfire", 1, true) or name:find("Sunfire", 1, true)
            or name:find("Flame Shock", 1, true) or name:find("Holy Fire", 1, true) or name:find("Rake", 1, true)
        local prof = {
            hasDamage  = true,
            isPeriodic = true,
            isPureDot  = (not isKnownChannel) and (not isHybrid) and (isKnownPure and true or false),
        }
        spellProfileCache[cacheKey] = prof
        return prof
    end

    -- 2.5 纯友善/被动法术检查（放在已知引导/DoT 白名单之后，零误杀！）
    if IsHelpfulOrPassiveOnly(spellId, name) then
        local prof = { hasDamage = false, isPeriodic = false, isPureDot = false }
        spellProfileCache[cacheKey] = prof
        return prof
    end

    -- 3. 未知技能：读取技能说明文本进行分句级主动施害检验（过滤无伤害诅咒、饰品、坐骑、符文、咆哮等）
    local rawDesc = ReadSpellDescriptionText(spellId)
    if rawDesc then
        local clean = rawDesc:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local normalized = clean
            :gsub("，", "\n")
            :gsub("。", "\n")
            :gsub("；", "\n")
            :gsub("！", "\n")
            :gsub("[,;%.!\r]+", "\n")
        local directClauses = 0
        local periodicClauses = 0

        for clause in normalized:gmatch("[^\n]+") do
            local lc = clause:lower()
            local explicitActiveDmg =
                (clause:find("造成", 1, true) ~= nil and (clause:find("伤害", 1, true) ~= nil or clause:find("%d+%s*点") ~= nil))
                or (clause:find("武器伤害", 1, true) ~= nil)
                or (lc:find("deals? ") ~= nil and lc:find("damage") ~= nil)
                or (lc:find("inflicts? ") ~= nil and lc:find("damage") ~= nil)

            -- 判定该分句是否为纯“增伤/减伤/吸收/受击打断/反伤附魔”修饰分句（若同句明确写了“造成XX伤害”则绝不丢弃！）
            local isModifierClause = (not explicitActiveDmg) and (
                clause:find("伤害提高", 1, true) or clause:find("伤害增加", 1, true) or clause:find("伤害加成", 1, true)
                or clause:find("伤害和治疗", 1, true) or clause:find("提高.-伤害") or clause:find("增加.-伤害")
                or clause:find("伤害降低", 1, true) or clause:find("伤害减少", 1, true)
                or clause:find("降低.-伤害") or clause:find("减少.-伤害") or clause:find("免受", 1, true)
                or clause:find("吸收.-伤害") or clause:find("打断", 1, true) or clause:find("唤醒", 1, true)
                or clause:find("解除.-效果") or clause:find("打破", 1, true) or clause:find("分担.-伤害")
                or clause:find("受到.-伤害") or clause:find("承受.-伤害")
                or clause:find("攻击它的敌人", 1, true) or clause:find("攻击你的敌人", 1, true)
                or clause:find("对攻击者", 1, true) or clause:find("每次近战攻击", 1, true)
                or clause:find("近战攻击有几率", 1, true) or clause:find("普通攻击有几率", 1, true)
                or lc:find("increases? .-damage") or lc:find("damage increased") or lc:find("damage and healing")
                or lc:find("reduces? .-damage") or lc:find("absorbs? .-damage") or lc:find("damage taken")
                or lc:find("break .-effect") or lc:find("interrupt") or lc:find("attackers? ")
            )

            if not isModifierClause then
                local dealsDmg = explicitActiveDmg
                    or ((clause:find("吸取", 1, true) or clause:find("转移", 1, true) or clause:find("夺取", 1, true))
                        and clause:find("生命", 1, true) and not clause:find("宠物", 1, true))
                    or (lc:find("causes? ") and lc:find("damage"))
                    or ((lc:find("drains? ") or lc:find("transfers? ")) and lc:find("health") and not lc:find("pet"))

                if dealsDmg then
                    local isPeriodic =
                        (clause:find("每%s*%d*%.?%d*%s*秒") ~= nil)
                        or (clause:find("在%s*%d+.-秒内") ~= nil)
                        or (clause:find("持续%s*%d+.-秒") ~= nil and not clause:find("立即", 1, true))
                        or (lc:find("over %d+") ~= nil)
                        or (lc:find("every %d+") ~= nil)
                    if isPeriodic then
                        periodicClauses = periodicClauses + 1
                    else
                        directClauses = directClauses + 1
                    end
                end
            end
        end

        local hasDmg = isWeaponShoot or (directClauses > 0) or (periodicClauses > 0)
        local prof = {
            hasDamage  = hasDmg,
            isPeriodic = (periodicClauses > 0),
            isPureDot  = (periodicClauses > 0 and directClauses == 0),
        }
        spellProfileCache[cacheKey] = prof
        return prof
    end

    -- 3. 若说明文本暂未加载完成，不写死缓存，仅凭关键字与友善检查安全判定
    return {
        hasDamage  = true,
        isPeriodic = isKnownDot,
        isPureDot  = false,
    }
end

local function IsNonDamageSpell(spellId, isPetSpell)
    if not spellId or ns:IsSecret(spellId) then return true end
    local prof = InspectSpellDamageProfile(spellId, isPetSpell)
    return not prof.hasDamage
end

-- 判断刚刚发出的施法是否明确以玩家本人为目标（如饰品爆发、药水、自身护盾/增益，排除唯一自残伤敌引导“地狱烈焰”）
local function IsSelfTargetedNonAoECast(spellId, now)
    local sent = recentSentTargets[spellId]
    if not sent or (now - sent.time) > 2.0 then return false end
    if not sent.target or sent.target == "" then return false end
    local myName = SafeGetUnitName("player")
    if myName and sent.target == myName then
        local sName = ns:GetSpellName(spellId)
        if sName and not ns:IsSecret(sName) and type(sName) == "string" then
            if sName:find("地狱烈焰", 1, true) or sName:find("Hellfire", 1, true) then
                return false
            end
        end
        return true
    end
    return false
end

-- 纯 DoT 技能（释放瞬间【没有直接伤害】，必须等首跳时间到达后才开始第一跳！）
-- 绝不把它们塞进 pendingDirectSpells，彻底杜绝“一释放腐蚀/痛苦就立刻误弹队友伤害”的假跳字！
local PURE_DOT_KEYWORDS = {
    -- 术士（含无限服真实译名“痛苦灾祸/末日灾祸/腐蚀之种”）
    "腐蚀术", "腐蚀之种", "痛苦诅咒", "痛苦灾祸", "痛楚", "生命虹吸", "痛苦无常", "厄运诅咒", "厄运灾祸", "末日灾祸",
    "Corruption", "Seed of Corruption", "Curse of Agony", "Bane of Agony", "Agony", "Siphon Life", "Unstable Affliction", "Curse of Doom", "Bane of Doom",
    -- 牧师
    "暗言术：痛", "暗言术:痛", "吸血鬼之触", "噬灵瘟疫",
    "Shadow Word: Pain", "Vampiric Touch", "Devouring Plague",
    -- 德鲁伊 / 盗贼 / 战士 / 猎人 / 法师 / DK
    "虫群", "纠缠根须", "割裂", "绞喉", "撕裂", "毒蛇钉刺", "黑箭", "活体炸弹", "冰霜疫病", "血之疫病",
    "Insect Swarm", "Entangling Roots", "Rupture", "Garrote", "Rend", "Serpent Sting", "Black Arrow", "Living Bomb", "Frost Fever", "Blood Plague",
}

-- 物理系 DoT（战士撕裂、盗贼割裂/绞喉、德鲁伊割裂/割伤/斜掠），允许物理 damageType == 1 触发
local PHYSICAL_DOT_KEYWORDS = {
    "撕裂", "重伤", "割裂", "绞喉", "斜掠", "割伤", "痛击", "流血",
    "Rend", "Deep Wounds", "Rupture", "Garrote", "Rake", "Lacerate", "Thrash",
}

-- 高频地面持续 AoE（约 1 秒 1 跳，非读条引导）
local FAST_GROUND_DOT_KEYWORDS = {
    "奉献", "枯萎凋零", "烈焰风暴", "爆炸陷阱", "献祭陷阱", "地震", "星辰坠落", "熔岩图腾", "爆炸射击",
    "Consecration", "Death and Decay", "Flamestrike", "Explosive Trap", "Immolation Trap", "Earthquake", "Starfall", "Magma Totem", "Explosive Shot",
}

-- 2 秒基础周期 DoT（其余标准 DoT 默认 3 秒基础周期）
local TWO_SEC_DOT_KEYWORDS = {
    "痛苦灾祸", "痛苦诅咒", "痛楚", "无常", "噬灵瘟疫", "割裂", "绞喉", "毒药", "致命药膏", "活体炸弹", "点燃",
    "Agony", "Unstable Affliction", "Devouring Plague", "Rupture", "Garrote", "Deadly Poison", "Living Bomb", "Ignite",
}

-- 吸血双生型 DoT / 引导技能（每一跳伤害同时会在玩家自身触发一次 HEAL 事件！）
local LEECH_DOT_KEYWORDS = {
    "生命虹吸", "吸取生命", "噬灵瘟疫",
    "Siphon Life", "Drain Life", "Devouring Plague",
}

-- 默认不暴击（或极低基数）的 DoT：当收到高额暴击（isCrit == true）且存在其他可暴击同系技能（如腐蚀术/折磨/无常）时，绝不张冠李戴贴给它！
local NON_CRIT_DOT_KEYWORDS = {
    "生命虹吸",
    "Siphon Life",
}

local function IsPlayerMissingHealth()
    if not UnitHealth or not UnitHealthMax then return nil end
    local ok1, hp = pcall(UnitHealth, "player")
    local ok2, maxHp = pcall(UnitHealthMax, "player")
    if ok1 and ok2 and hp and maxHp and (not ns:IsSecret(hp)) and (not ns:IsSecret(maxHp)) and type(hp) == "number" and type(maxHp) == "number" and maxHp > 0 then
        return hp < (maxHp - 5)
    end
    return nil
end

local function MatchKeywords(name, list)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(list) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 有飞行弹道的远程直伤技能（出手后 0.25s 内到达的伤害基本都是怪身上原有的 DoT 跳字，绝不能抢走弹道技能图标！）
-- 已移除无伤害的“震荡射击”，防止与黑名单冲突
local TRAVEL_SPELL_KEYWORDS = {
    "暗影箭", "烧尽", "混乱之箭", "鬼影缠身", "灵魂之火", "死亡缠绕",
    "火球术", "寒冰箭", "霜火之箭", "炎爆术", "冰枪术",
    "闪电箭", "闪电链", "熔岩爆裂",
    "瞄准射击", "奥术射击", "稳固射击", "奇美拉射击", "杀戮射击", "多重射击",
    "Shadow Bolt", "Incinerate", "Chaos Bolt", "Haunt", "Soul Fire", "Death Coil",
    "Fireball", "Frostbolt", "Frostfire Bolt", "Pyroblast", "Ice Lance",
    "Lightning Bolt", "Chain Lightning", "Lava Burst",
    "Aimed Shot", "Arcane Shot", "Steady Shot", "Chimera Shot", "Kill Shot", "Multi-Shot",
}

-- 法术系别推测（用于精准分流不同系别的直伤与 DoT 槽位，如火焰献祭 vs 暗影腐蚀/折磨 vs 自然毒药）
-- 严格按特例优先级顺序判定，避免“星火术”误判成火焰、“愤怒之锤”误判成自然！
local function GuessSpellSchool(spellId)
    if not spellId or ns:IsSecret(spellId) then return nil end
    local name = ns:GetSpellName(spellId)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return nil end
    -- 多系混合或各版本属性不固定的技能返回 nil（不硬卡单一系别，100% 不漏显）
    if name:find("霜火", 1, true) or name:find("Frostfire", 1, true)
        or name:find("混乱之箭", 1, true) or name:find("Chaos Bolt", 1, true)
        or name:find("暗影烈焰", 1, true) or name:find("Shadowflame", 1, true)
        or name:find("阳炎", 1, true) or name:find("Sunfire", 1, true)
    then
        return nil
    -- 优先特例：德鲁伊“星火术”是奥术(64)，不能被后面的“火”误判为火焰(4)
    elseif name:find("星火", 1, true) or name:find("Starfire", 1, true) then
        return 64 -- 奥术
    -- 优先特例：圣骑士“愤怒之锤/驱邪术/审判/神圣震击/神圣风暴/神圣愤怒”是神圣(2)，不能被“愤怒”误判为自然(8)
    elseif name:find("愤怒之锤", 1, true) or name:find("驱邪", 1, true) or name:find("审判", 1, true)
        or name:find("神圣", 1, true) or name:find("圣光", 1, true) or name:find("惩击", 1, true)
        or name:find("奉献", 1, true) or name:find("谴责", 1, true) or name:find("苦修", 1, true)
        or name:find("Hammer of Wrath", 1, true) or name:find("Exorcism", 1, true)
        or name:find("Judgement", 1, true) or name:find("Judgment", 1, true)
        or name:find("Holy", 1, true) or name:find("Consecration", 1, true)
    then
        return 2 -- 神圣
    elseif name:find("暗影", 1, true) or name:find("腐蚀", 1, true) or name:find("痛苦", 1, true) or name:find("灾祸", 1, true) or name:find("虹吸", 1, true) or name:find("折磨", 1, true) or name:find("吸取", 1, true) or name:find("无常", 1, true) or name:find("鬼影", 1, true) or name:find("厄运", 1, true) or name:find("末日", 1, true) or name:find("死亡缠绕", 1, true) or name:find("暗言术", 1, true) or name:find("吸血鬼", 1, true) or name:find("噬灵", 1, true) or name:find("精神鞭笞", 1, true) or name:find("精神灼烧", 1, true) or name:find("心灵震爆", 1, true) or name:find("血之疫病", 1, true) or name:find("枯萎凋零", 1, true) or name:find("黑箭", 1, true) or name:find("Shadow", 1, true) or name:find("Agony", 1, true) or name:find("Corruption", 1, true) or name:find("Torment", 1, true) then
        return 32 -- 暗影
    elseif name:find("火", 1, true) or name:find("炎", 1, true) or name:find("焰", 1, true) or name:find("烧尽", 1, true) or name:find("灼热", 1, true) or name:find("献祭", 1, true) or name:find("燃烧", 1, true) or name:find("点燃", 1, true) or name:find("熔岩", 1, true) or name:find("爆炸", 1, true) or name:find("Fire", 1, true) or name:find("Hellfire", 1, true) or name:find("Immolate", 1, true) or name:find("Incinerate", 1, true) then
        return 4 -- 火焰
    elseif name:find("冰", 1, true) or name:find("寒", 1, true) or name:find("霜", 1, true) or name:find("暴风雪", 1, true) or name:find("Frost", 1, true) or name:find("Blizzard", 1, true) then
        return 16 -- 冰霜
    elseif name:find("自然", 1, true) or name:find("闪电", 1, true) or name:find("虫群", 1, true) or name:find("飓风", 1, true) or name:find("毒", 1, true) or name:find("药膏", 1, true) or name:find("地震", 1, true) or name:find("愤怒", 1, true) or name:find("Poison", 1, true) or name:find("Nature", 1, true) or name:find("Serpent", 1, true) then
        return 8 -- 自然
    elseif name:find("奥术", 1, true) or name:find("魔爆", 1, true) or name:find("月火", 1, true) or name:find("星", 1, true) or name:find("Arcane", 1, true) or name:find("Moonfire", 1, true) or name:find("Star", 1, true) then
        return 64 -- 奥术
    elseif name:find("重击", 1, true) or name:find("槌击", 1, true) or name:find("锤击", 1, true)
        or name:find("横扫", 1, true) or name:find("挥击", 1, true) or name:find("割伤", 1, true)
        or name:find("原始撕咬", 1, true) or name:find("爪击", 1, true) or name:find("撕碎", 1, true)
        or name:find("斜掠", 1, true) or name:find("割裂", 1, true) or name:find("凶猛撕咬", 1, true)
        or name:find("痛击", 1, true) or name:find("突袭", 1, true) or name:find("野性冲锋", 1, true)
        or name:find("低吼", 1, true) or name:find("挫志", 1, true) or name:find("挑战咆哮", 1, true)
        or name:find("英勇打击", 1, true) or name:find("顺劈", 1, true) or name:find("致死打击", 1, true)
        or name:find("旋风斩", 1, true) or name:find("嗜血", 1, true) or name:find("破甲", 1, true)
        or name:find("盾牌猛击", 1, true) or name:find("复仇", 1, true) or name:find("压制", 1, true)
        or name:find("斩杀", 1, true) or name:find("断筋", 1, true) or name:find("冲锋", 1, true)
        or name:find("拦截", 1, true) or name:find("拳击", 1, true) or name:find("嘲讽", 1, true)
        or name:find("邪恶攻击", 1, true) or name:find("背刺", 1, true) or name:find("剔骨", 1, true)
        or name:find("肾击", 1, true) or name:find("偷袭", 1, true) or name:find("脚踢", 1, true)
        or name:find("毁伤", 1, true) or name:find("刀扇", 1, true) or name:find("绞喉", 1, true)
        or name:find("凿击", 1, true) or name:find("瞄准射击", 1, true) or name:find("多重射击", 1, true)
        or name:find("稳固射击", 1, true) or name:find("猛禽一击", 1, true) or name:find("摔绊", 1, true)
        or name:find("Bash", 1, true) or name:find("Maul", 1, true) or name:find("Swipe", 1, true)
        or name:find("Lacerate", 1, true) or name:find("Primal Bite", 1, true) or name:find("Shred", 1, true)
        or name:find("Rake", 1, true) or name:find("Rip", 1, true) or name:find("Ferocious Bite", 1, true)
        or name:find("Growl", 1, true) or name:find("Heroic Strike", 1, true) or name:find("Cleave", 1, true)
        or name:find("Mortal Strike", 1, true) or name:find("Whirlwind", 1, true) or name:find("Sunder", 1, true)
        or name:find("Pummel", 1, true) or name:find("Kick", 1, true) or name:find("Kidney Shot", 1, true)
        or name:find("Cheap Shot", 1, true) or name:find("Mutilate", 1, true) or name:find("Raptor Strike", 1, true)
    then
        return 1 -- 物理（防止重击等物理控制技能返回 nil 通配认领队友的冰霜/暗影/自然等魔法免疫！）
    end
    return nil
end

local function IsTravelSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    return MatchKeywords(ns:GetSpellName(spellId), TRAVEL_SPELL_KEYWORDS)
end

-- 根据法术是否有远程飞行弹道返回精确的未命中/抵抗/免疫匹配窗口：
-- 远程弹道技能保留 1.25s 飞行时间；近战瞬发技能（如重击/低吼/脚踢）同帧结算，收紧至 0.28s 防止拍晕怪后吸走队友免疫！
local function GetSpellMissMatchWindow(spellId)
    if spellId and IsTravelSpell(spellId) then
        return 1.25
    end
    return 0.28
end

-- 检查目标身上是否已经成功挂上了该技能的 Debuff（解决熊德【重击 Bash】双子效果：
-- 子效果1“昏迷”已成功把怪打晕，但子效果2“打断施法”对免疫打断怪同帧报出冗余 IMMUNE 的假免疫提示！）
local function UnitHasAppliedSpellDebuff(unit, isSameTarget, spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    local targetSpellName = ns:GetSpellName(spellId)
    if ns:IsSecret(targetSpellName) or type(targetSpellName) ~= "string" or targetSpellName == "" then
        targetSpellName = nil
    end

    local function CheckUnit(u)
        if not u then return false end
        if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) and not UnitDebuff then
            return false
        end
        for i = 1, 40 do
            local aName, aSpellId
            if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
                local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, u, i, "HARMFUL")
                if ok and aura == nil then
                    break
                elseif ok and type(aura) == "table" then
                    aName, aSpellId = aura.name, aura.spellId
                end
            elseif UnitDebuff then
                local n, _, _, _, _, _, _, _, _, sid = UnitDebuff(u, i)
                if not n then break end
                aName, aSpellId = n, sid
            end
            if aSpellId and (not ns:IsSecret(aSpellId)) and aSpellId == spellId then
                return true
            end
            if targetSpellName and aName and (not ns:IsSecret(aName)) and aName == targetSpellName then
                return true
            end
        end
        return false
    end

    if CheckUnit(unit) then return true end
    if isSameTarget and unit ~= "target" and CheckUnit("target") then return true end
    return false
end

-- 下一次近战替换型技能（槌击 / 英勇打击 / 顺劈斩 / 猛禽一击）：
-- 核心机制：按键排队时点亮 IsCurrentSpell 并触发 CURRENT_SPELL_CAST_CHANGED，真正挥刀命中那一帧才触发 UNIT_COMBAT 与 UNIT_SPELLCAST_SUCCEEDED！
local NEXT_MELEE_KEYWORDS = {
    "槌击", "锤击", "英勇打击", "顺劈斩", "猛禽一击",
    "Maul", "Heroic Strike", "Cleave", "Raptor Strike",
}

local NEXT_MELEE_SPELL_IDS = {
    -- 熊德：槌击 (Maul Rank 1~7)
    6807, 6808, 6809, 8972, 9745, 9880, 9881,
    -- 战士：英勇打击 (Heroic Strike Rank 1~9) & 顺劈斩 (Cleave Rank 1~5)
    78, 284, 285, 1608, 11564, 11565, 11566, 11567, 25286,
    845, 7369, 11608, 11609, 20569,
    -- 猎人：猛禽一击 (Raptor Strike Rank 1~8)
    2973, 14260, 14261, 14262, 14263, 14264, 14265, 14266,
}
local knownNextMeleeSet = {}
for _, sid in ipairs(NEXT_MELEE_SPELL_IDS) do
    knownNextMeleeSet[sid] = true
end

local NEXT_MELEE_BY_CLASS = {
    DRUID   = { 6807, 6808, 6809, 8972, 9745, 9880, 9881 }, -- 槌击
    WARRIOR = { 78, 284, 285, 1608, 11564, 11565, 11566, 11567, 25286, 845, 7369, 11608, 11609, 20569 }, -- 英勇打击/顺劈斩
    HUNTER  = { 2973, 14260, 14261, 14262, 14263, 14264, 14265, 14266 }, -- 猛禽一击
}
local classNextMeleeIds = nil
local function GetClassNextMeleeIds()
    if classNextMeleeIds ~= nil then return classNextMeleeIds end
    if UnitClass then
        local ok, _, cls = pcall(UnitClass, "player")
        if ok and cls and not ns:IsSecret(cls) and type(cls) == "string" then
            local src = NEXT_MELEE_BY_CLASS[cls]
            if src then
                classNextMeleeIds = {}
                for i = 1, #src do classNextMeleeIds[i] = src[i] end
            else
                -- 法系/无 On-Next-Swing 技能职业：直接空表零循环秒退！
                classNextMeleeIds = {}
            end
            return classNextMeleeIds
        end
    end
    return NEXT_MELEE_SPELL_IDS
end
ST.getClassNextMeleeIds = GetClassNextMeleeIds

local function RegisterKnownNextMeleeId(spellId)
    if spellId and not ns:IsSecret(spellId) and type(spellId) == "number" and not knownNextMeleeSet[spellId] then
        knownNextMeleeSet[spellId] = true
        table.insert(NEXT_MELEE_SPELL_IDS, spellId)
        local list = GetClassNextMeleeIds()
        if list ~= NEXT_MELEE_SPELL_IDS then
            table.insert(list, spellId)
        end
    end
end

local function IsNextMeleeSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    if knownNextMeleeSet[spellId] then return true end
    return MatchKeywords(ns:GetSpellName(spellId), NEXT_MELEE_KEYWORDS)
end

-- 实时扫描当前是否有正在排队点亮的 On-Next-Swing 技能（仅扫本职业 ID，法系职业 0 开销！）
-- 核心防幽灵 0 机制：当 IsCurrentSpell(sid) 仍然亮着黄框时，说明技能【尚未挥出】，只锁定不消费；
-- 只有当它从 true 熄灭为 false（真正挥刀结算那一帧）时，才打开 0.14s 消费窗接住真实的槌击/英勇伤害！
local function PollQueuedNextMeleeSpell(now)
    if not IsCurrentSpell then return end
    local ids = GetClassNextMeleeIds()
    local n = #ids
    if n == 0 then return end
    for i = 1, n do
        local sid = ids[i]
        local ok, cur = pcall(IsCurrentSpell, sid)
        if ok and (not ns:IsSecret(cur)) and cur == true then
            ST.queuedNextMeleeId = sid
            ST.queuedNextMeleeLit = true
            ST.queuedNextMeleeGraceUntil = 0
            return
        end
    end
    -- 若刚才点亮排队的技能刚刚熄灭（挥刀结算瞬间），开放 0.14s 紧凑消费窗接住同帧真实物理伤害！
    if ST.queuedNextMeleeId and ST.queuedNextMeleeLit then
        ST.queuedNextMeleeLit = false
        ST.queuedNextMeleeGraceUntil = now + 0.14
    elseif ST.queuedNextMeleeId and now > ST.queuedNextMeleeGraceUntil then
        ST.queuedNextMeleeId = nil
        ST.queuedNextMeleeGraceUntil = 0
    end
end

local function TryConsumeQueuedNextMelee(isSameTarget, isPhysicalDmg, now)
    PollQueuedNextMeleeSpell(now)
    if not (isSameTarget and isPhysicalDmg and ST.queuedNextMeleeId and (not ST.queuedNextMeleeLit)) then
        return nil
    end
    if now <= ST.queuedNextMeleeGraceUntil then
        local sid = ST.queuedNextMeleeId
        ST.queuedNextMeleeId = nil
        ST.queuedNextMeleeLit = false
        ST.queuedNextMeleeGraceUntil = 0
        ST.lastConsumedNextMeleeAt = now
        return sid
    end
    ST.queuedNextMeleeId = nil
    ST.queuedNextMeleeLit = false
    ST.queuedNextMeleeGraceUntil = 0
    return nil
end

-- 单次按键会同时触发主副手或双段结算的直伤技能（赋予 2 次快速命中配额，防止副手第 2 段伤害被吞掉！）
local MULTI_HIT_DIRECT_KEYWORDS = {
    "毁伤", "风暴打击", "旋风斩", "湮没", "冰霜打击", "暗影打击", "心脏打击", "奇美拉射击",
    "Mutilate", "Stormstrike", "Whirlwind", "Obliterate", "Frost Strike", "Chimera Shot",
}

local function IsMultiHitDirectSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    return MatchKeywords(ns:GetSpellName(spellId), MULTI_HIT_DIRECT_KEYWORDS)
end

local function IsPureDoTSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return false end
    if MatchKeywords(ns:GetSpellName(spellId), PURE_DOT_KEYWORDS) then
        return true
    end
    local prof = InspectSpellDamageProfile(spellId)
    return prof.isPureDot == true
end

-- 安全读取玩家当前法术急速倍率（如 17.3% 急速 -> 1 / 1.173 ≈ 0.852，使槽位冷却自动贴合玩家真实急速！）
local function GetPlayerHasteMult()
    local fn = UnitSpellHaste or GetHaste
    if fn then
        local ok, h = pcall(fn, "player")
        if ok and h and not ns:IsSecret(h) and type(h) == "number" and h > -40 and h < 300 then
            return 1.0 / math.max(0.55, 1.0 + h / 100.0)
        end
    end
    return 1.0
end

-- 计算某 DoT / 引导技能的基础跳字周期（秒）
local function GetBaseTickPeriod(name, isChannel)
    if isChannel then
        if name and not ns:IsSecret(name) and type(name) == "string" then
            if name:find("奥术飞弹", 1, true) or name:find("Arcane Missiles", 1, true) or name:find("苦修", 1, true) or name:find("Penance", 1, true) then
                return 0.45
            end
        end
        return 1.00
    end
    if MatchKeywords(name, FAST_GROUND_DOT_KEYWORDS) then
        return 1.00
    end
    if MatchKeywords(name, TWO_SEC_DOT_KEYWORDS) then
        return 2.00
    end
    if name and not ns:IsSecret(name) and type(name) == "string"
        and (name:find("厄运", 1, true) or name:find("末日", 1, true) or name:find("Doom", 1, true))
    then
        return 60.00
    end
    return 3.00
end

-- AoE 群体技能关键字白名单：只有群体技能才开启多目标图标共享窗口，
-- 单体技能（如重击、槌击、割伤、撕碎等）绝对不会串到其他怪头上！
local AOE_KEYWORDS = {
    -- 德鲁伊
    "挥击", "痛击", "横扫", "飓风", "星辰坠落", "台风", "野性蘑菇",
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
    "火焰之雨", "地狱烈焰", "腐蚀之种", "暗影之怒", "暗影烈焰", "Rain of Fire", "Hellfire", "Seed of Corruption", "Shadowfury", "Shadowflame",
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

local function BeginChannelState(spellId, now)
    if not spellId or ns:IsSecret(spellId) then return end
    ST.isChannelingDmg = true
    ST.channelSpellId = spellId
    ST.lastAnySpellCastId = spellId
    ST.lastAnySpellCastTime = now
    if IsAoESpell(spellId) then
        local chName = ns:GetSpellName(spellId)
        local chBase = GetBaseTickPeriod(chName, true)
        ST.isChannelingAoE = true
        ST.channelSchool = GuessSpellSchool(spellId)
        ST.channelAoECd = math.max(0.45, chBase * GetPlayerHasteMult() * 0.65)
        ST.channelAoEUnits = {}
        Dbg(string.format("CH_AOE_ON id=%s name=%s school=%s cd=%.2f",
            tostring(spellId),
            ns:IsSecret(chName) and "SECRET" or tostring(chName),
            tostring(ST.channelSchool),
            ST.channelAoECd))
    else
        ST.isChannelingAoE = false
        ST.channelSchool = nil
        ST.channelAoEUnits = {}
    end
end
ST.beginChannelState = BeginChannelState

-- 宠物引导/群体技能状态管理（如术士奴役恶魔/地狱火/末日守卫施放的【火焰之雨】/【地狱烈焰】/【暴风雪】）
local function BeginPetChannelState(spellId, now)
    if not spellId or ns:IsSecret(spellId) then return end
    if IsNonDamageSpell(spellId, true) and not IsAoESpell(spellId) then return end
    local chName = ns:GetSpellName(spellId)
    local chBase = GetBaseTickPeriod(chName, true)
    ST.petChannelSpellId = spellId
    ST.petChannelSchool = GuessSpellSchool(spellId)
    ST.petChannelCd = math.max(0.45, chBase * 0.65)
    ST.petChannelUnits = {}
    Dbg(string.format("PET_CH_ON id=%s name=%s school=%s cd=%.2f",
        tostring(spellId),
        ns:IsSecret(chName) and "SECRET" or tostring(chName),
        tostring(ST.petChannelSchool),
        ST.petChannelCd))
end
ST.beginPetChannelState = BeginPetChannelState

-- 将直伤攻击技能压入飞行等待队列（最多保留 3 条，防止暗影箭在空中飞时接瞬发技能互相顶掉！）
local function PushDirectSpell(spellId)
    if not spellId or ns:IsSecret(spellId) then return end
    local now = GetTime()
    for i = #pendingDirectSpells, 1, -1 do
        if now > pendingDirectSpells[i].expiresAt then
            table.remove(pendingDirectSpells, i)
        end
    end
    while #pendingDirectSpells >= 3 do
        table.remove(pendingDirectSpells, 1)
    end
    local isNextMelee = IsNextMeleeSpell(spellId)
    local isMultiHit  = IsMultiHitDirectSpell(spellId)
    table.insert(pendingDirectSpells, {
        spellId     = spellId,
        castAt      = now,
        expiresAt   = now + (isNextMelee and NEXT_MELEE_POST_WINDOW or SPELL_MATCH_WINDOW),
        minTravel   = IsTravelSpell(spellId) and 0.25 or 0.0,
        school      = GuessSpellSchool(spellId),
        isAoE       = IsAoESpell(spellId),
        isNextMelee = isNextMelee,
        hitsLeft    = isMultiHit and 2 or 1,
    })
end

local function HasAnyPendingDirectSpell(now)
    for i = #pendingDirectSpells, 1, -1 do
        if now > pendingDirectSpells[i].expiresAt then
            table.remove(pendingDirectSpells, i)
        else
            return true
        end
    end
    return false
end

local function CancelPendingDirectSpell(spellId)
    if not spellId then return end
    for i = #pendingDirectSpells, 1, -1 do
        if pendingDirectSpells[i].spellId == spellId then
            table.remove(pendingDirectSpells, i)
            return
        end
    end
end

-- 获取或创建指定敌对目标（优先使用 SENT 锁定的目标 GUID，兼容 @mouseover/@focus 指向宏！）的独立技能跳字槽位表
local function EnsureTargetDotsMap(now, explicitGuid, minDuration)
    local targetGuid = explicitGuid
    if not targetGuid then
        if SafeUnitCheck(UnitCanAttack, "player", "target") == false then
            return nil
        end
        targetGuid = SafeGetUnitGUID("target")
    end
    local keepDur = math.max(DOT_ACTIVE_WINDOW, minDuration or DOT_ACTIVE_WINDOW)
    if targetGuid then
        local entry = knownDotTargets[targetGuid]
        if not entry then
            entry = { expiresAt = now + keepDur, dots = {} }
            knownDotTargets[targetGuid] = entry
        else
            entry.expiresAt = math.max(entry.expiresAt, now + keepDur)
        end
        if targetGuid == SafeGetUnitGUID("target") then
            activeTargetDots = entry.dots
        end
        return entry.dots
    end
    return activeTargetDots
end

-- 天赋自动刷新 DoT 联动续期（如术士暗影箭/鬼影缠身/折磨/吸取生命自动刷新“腐蚀术”、暗牧鞭笞刷新“痛”、猎人奇美拉刷新“毒蛇钉刺”、猫德撕咬刷新“割裂”）
-- 彻底解决 BOSS 战 34 秒后因无尽痛苦等自动刷新天赋不发腐蚀术施法事件导致的断跳漏显！
local function RefreshLinkedDotsOnCast(spellId, targetGuid, now)
    if not spellId or ns:IsSecret(spellId) then return end
    local castName = ns:GetSpellName(spellId)
    if not castName or ns:IsSecret(castName) or type(castName) ~= "string" then return end

    local dotsMap = (targetGuid and knownDotTargets[targetGuid] and knownDotTargets[targetGuid].dots) or activeTargetDots
    if not dotsMap or not next(dotsMap) then return end

    local refreshRule = nil
    if castName:find("暗影箭", 1, true) or castName:find("鬼影缠身", 1, true) or castName:find("吸取生命", 1, true)
        or castName:find("吸取灵魂", 1, true) or castName:find("折磨", 1, true) or castName:find("暗影灼烧", 1, true)
        or castName:find("Shadow Bolt", 1, true) or castName:find("Haunt", 1, true) or castName:find("Drain", 1, true)
    then
        refreshRule = function(dName) return dName:find("腐蚀", 1, true) or dName:find("Corruption", 1, true) end
    elseif castName:find("精神鞭笞", 1, true) or castName:find("心灵震爆", 1, true) or castName:find("苦修", 1, true)
        or castName:find("Mind Flay", 1, true) or castName:find("Mind Blast", 1, true)
    then
        refreshRule = function(dName) return dName:find("痛", 1, true) or dName:find("Pain", 1, true) end
    elseif castName:find("奇美拉", 1, true) or castName:find("稳固射击", 1, true) or castName:find("Chimera", 1, true) then
        refreshRule = function(dName) return dName:find("毒蛇钉刺", 1, true) or dName:find("Serpent Sting", 1, true) end
    elseif castName:find("凶猛撕咬", 1, true) or castName:find("撕碎", 1, true) or castName:find("Ferocious Bite", 1, true) then
        refreshRule = function(dName) return dName:find("割裂", 1, true) or dName:find("Rip", 1, true) end
    elseif castName:find("熔岩爆裂", 1, true) or castName:find("Lava Burst", 1, true) then
        refreshRule = function(dName) return dName:find("烈焰震击", 1, true) or dName:find("Flame Shock", 1, true) end
    end

    if not refreshRule then return end
    for _, slot in pairs(dotsMap) do
        if slot.name and now <= slot.expiresAt and refreshRule(slot.name) then
            slot.expiresAt = math.max(slot.expiresAt, now + 24.0)
            if targetGuid and knownDotTargets[targetGuid] then
                knownDotTargets[targetGuid].expiresAt = math.max(knownDotTargets[targetGuid].expiresAt, now + 24.0)
            end
        end
    end
end

-- 注册/刷新玩家本人施放的【每技能独立跳字槽位】（DoT 或 读条引导技能）
local function RegisterDotOrChannelSlot(spellId, forceChannel, explicitGuid)
    if not spellId or ns:IsSecret(spellId) then return end
    if IsNonDamageSpell(spellId) then return end
    local name = ns:GetSpellName(spellId)
    local isChannel = (forceChannel == true) or IsChannelSpellName(name)
    if not isChannel and not IsDoTOrChannelSpell(spellId) then return end

    local isDoomSpell = (not isChannel) and name and not ns:IsSecret(name) and type(name) == "string"
        and (name:find("厄运", 1, true) or name:find("末日", 1, true) or name:find("Doom", 1, true))
    local dotsMap = EnsureTargetDotsMap(GetTime(), explicitGuid, isDoomSpell and 70.0 or nil)
    if not dotsMap then return end

    local now = GetTime()
    local icon = ns:GetSpellIcon(spellId)
    local validIcon = (icon and not ns:IsSecret(icon)) and icon or nil
    local isPureDot = (not isChannel) and MatchKeywords(name, PURE_DOT_KEYWORDS)
    local isPhysicalDot = MatchKeywords(name, PHYSICAL_DOT_KEYWORDS)
    local isLeech = MatchKeywords(name, LEECH_DOT_KEYWORDS)
    local unlikelyCrit = MatchKeywords(name, NON_CRIT_DOT_KEYWORDS)
    local dotSchool = isPhysicalDot and 1 or GuessSpellSchool(spellId)
    local hasteMult = GetPlayerHasteMult()
    local basePeriod = GetBaseTickPeriod(name, isChannel)
    local truePeriod = isDoomSpell and 60.0 or math.max(0.30, basePeriod * hasteMult)

    -- 每个技能槽位独立的冷却周期（预留约 28%~34% 容差，保证急速与网络抖动下 100% 不漏真跳，同时团本严格限频！）
    local tickPeriod
    local firstDelay
    local duration
    if isChannel then
        tickPeriod = math.max(0.22, truePeriod * 0.66)
        firstDelay = 0.18
        duration   = 12.0
    elseif isDoomSpell then
        -- 末日灾祸/厄运诅咒为 60s 长延时单跳爆裂技能：外层容器与槽位同时保活 70s，绝不在第 34s 被提前回收！
        tickPeriod = 55.0
        firstDelay = 45.0
        duration   = 70.0
    else
        tickPeriod = math.max(0.45, truePeriod * 0.72)
        if isPureDot then
            firstDelay = math.max(0.85, truePeriod * 0.58)
        else
            firstDelay = math.max(1.10, truePeriod * 0.62)
        end
        duration = DOT_ACTIVE_WINDOW
    end

    local existing = dotsMap[spellId]
    if existing and now <= existing.expiresAt then
        -- 提前补 DoT（Pandemic 刷新）或 CHANNEL_START + SUCCEEDED 双事件同达：
        existing.icon         = validIcon or existing.icon
        existing.isChannel    = isChannel
        existing.truePeriod   = truePeriod
        existing.tickPeriod   = tickPeriod
        existing.expiresAt    = now + duration
        existing.school       = dotSchool or existing.school
        existing.isPhysical   = isPhysicalDot
        existing.isLeech      = isLeech
        existing.unlikelyCrit = unlikelyCrit
        if isChannel and (now - existing.appliedAt) < 0.25 then
            -- 同一次引导的 START 与 SUCCEEDED 同时触发，保持首次时间不动
        else
            existing.firstTickAt = math.min(existing.firstTickAt, now + firstDelay)
            existing.nextReadyAt = math.min(existing.nextReadyAt, now + firstDelay)
        end
    else
        dotsMap[spellId] = {
            spellId        = spellId,
            name           = (name and not ns:IsSecret(name)) and name or tostring(spellId),
            icon           = validIcon,
            school         = dotSchool,
            isPhysical     = isPhysicalDot,
            isChannel      = isChannel,
            isLeech        = isLeech,
            unlikelyCrit   = unlikelyCrit,
            truePeriod     = truePeriod,
            tickPeriod     = tickPeriod,
            appliedAt      = now,
            anchorAt       = now,
            lastTrueTickAt = nil,
            firstTickAt    = now + firstDelay,
            nextReadyAt    = now + firstDelay,
            lastShownAt    = now - basePeriod,
            expiresAt      = now + duration,
        }
    end

    Dbg(string.format("SLOT_REG name=%s ch=%s pure=%s period=%.2fs first=%.2fs school=%s",
        (name and not ns:IsSecret(name)) and name or tostring(spellId),
        tostring(isChannel), tostring(isPureDot), tickPeriod, firstDelay, tostring(dotSchool)))
end

-- 当读条引导结束/打断（CHANNEL_STOP）时，保留 0.18s 极短尾跳宽限期接住最后一跳（如折磨 6/6），随后立即销毁引导槽位！
local function StopAllChannelSlots()
    local now = GetTime()
    local graceExpire = now + 0.18
    for _, slot in pairs(activeTargetDots) do
        if slot.isChannel and slot.expiresAt > graceExpire then
            slot.expiresAt = graceExpire
        end
    end
    for _, entry in pairs(knownDotTargets) do
        if entry and entry.dots then
            for _, slot in pairs(entry.dots) do
                if slot.isChannel and slot.expiresAt > graceExpire then
                    slot.expiresAt = graceExpire
                end
            end
        end
    end
end

-- 查找指定单位挂载的技能槽位表
local function GetUnitDotsMap(unit, isSameAsTarget, now)
    local guid = SafeGetUnitGUID(unit)
    if guid then
        local entry = knownDotTargets[guid]
        if entry then
            if now > entry.expiresAt then
                knownDotTargets[guid] = nil
            else
                return entry.dots
            end
        end
    end
    if isSameAsTarget then
        return activeTargetDots
    end
    return nil
end

-- 检查槽位系别是否与本次 UNIT_COMBAT 的 damageType 兼容
local function IsSlotSchoolMatch(slot, damageType, isDmgTypeKnown, isPhysicalDmg)
    if isPhysicalDmg then
        return slot.isPhysical == true
    end
    if slot.isPhysical and isDmgTypeKnown and damageType > 1 then
        return false
    end
    if isDmgTypeKnown and slot.school ~= nil then
        return slot.school == damageType
    end
    return true
end

-- 只读检查某单位是否有任意与本次伤害系别匹配的【已就绪】DoT/引导槽位，以及总活跃槽位数
local function InspectUnitDotSlots(unit, isSameAsTarget, damageType, isDmgTypeKnown, isPhysicalDmg, isCrit, now)
    local dotsMap = GetUnitDotsMap(unit, isSameAsTarget, now)
    if not dotsMap then return false, false, 0 end
    local totalActive = 0
    local anyCompatible = false
    local anyReady = false
    for sid, slot in pairs(dotsMap) do
        if now > slot.expiresAt then
            dotsMap[sid] = nil
        else
            totalActive = totalActive + 1
            if IsSlotSchoolMatch(slot, damageType, isDmgTypeKnown, isPhysicalDmg) then
                anyCompatible = true
                -- 若本次是暴击（isCrit），对非虹吸的可暴击槽位放宽 0.30s 急速波动容差，防止真暴击因微提前被生命虹吸捡漏！
                local critSlack = (isCrit and not slot.unlikelyCrit) and 0.30 or 0.0
                if now >= slot.firstTickAt and (now + critSlack) >= slot.nextReadyAt then
                    anyReady = true
                end
            end
        end
    end
    return anyReady, anyCompatible, totalActive
end

-- 从当前活跃吸血技能（吸取生命引导 / 生命虹吸 / 噬灵瘟疫）中匹配真实吸血回血图标，告别违和的默认绿叶图标！
local function PickActiveLeechIcon(now)
    if ST.isChannelingDmg and ST.channelSpellId then
        local cname = ns:GetSpellName(ST.channelSpellId)
        if MatchKeywords(cname, LEECH_DOT_KEYWORDS) then
            return ns:GetSpellIcon(ST.channelSpellId)
        end
    end
    -- 仅当刚刚（<= 0.25s）真实触发了吸血 DoT 伤害跳字时，才把本次回血贴上生命虹吸/噬灵瘟疫图标！
    -- 彻底杜绝【恶魔耐力】/【邪甲术】等被动回血在生命虹吸挂着期间被误贴成生命虹吸图标！
    if (now - (ST.lastLeechDamageAt or 0)) > 0.25 then
        return nil
    end
    local bestIcon = nil
    local bestScore = -999
    local function ScanMap(dotsMap)
        if not dotsMap then return end
        for _, slot in pairs(dotsMap) do
            if slot.isLeech and slot.icon and now <= slot.expiresAt then
                local tp = slot.truePeriod or 2.5
                local anchor = slot.lastTrueTickAt or slot.anchorAt or slot.appliedAt or now
                local steps = math.max(1, math.floor((now - anchor) / tp + 0.5))
                local expectedAt = anchor + steps * tp
                local err = math.abs(now - expectedAt)
                local score = 2.0 - err
                if score > bestScore then
                    bestScore = score
                    bestIcon = slot.icon
                end
            end
        end
    end
    ScanMap(activeTargetDots)
    if not bestIcon then
        for _, entry in pairs(knownDotTargets) do
            if entry and now <= entry.expiresAt then
                ScanMap(entry.dots)
            end
        end
    end
    return bestIcon
end

-- 消费一个与本次伤害最精准对号入座的【独立技能槽位】
-- 融合：1. PLL 锁相环理论跳字相位匹配  2. 生命虹吸/吸取生命同帧回血双生联动  3. 暴击防误贴生命虹吸  4. 防饿死公平调度
local function ConsumeReadyDotSlot(unit, isSameAsTarget, damageType, isDmgTypeKnown, isPhysicalDmg, isCrit, now)
    local dotsMap = GetUnitDotsMap(unit, isSameAsTarget, now)
    if not dotsMap then return nil end

    local recentLeechHeal = ((now - ST.lastSelfLeechHealTime) <= 0.10)
    local missingHp = nil
    local bestSlot = nil
    local bestScore = -999

    for sid, slot in pairs(dotsMap) do
        if now > slot.expiresAt then
            dotsMap[sid] = nil
        elseif IsSlotSchoolMatch(slot, damageType, isDmgTypeKnown, isPhysicalDmg) then
            local critSlack = (isCrit and not slot.unlikelyCrit) and 0.30 or 0.0
            if now >= slot.firstTickAt and (now + critSlack) >= slot.nextReadyAt then
                -- 1. PLL 锁相环精确相位分（离该技能真实物理跳字时刻 expectedAt 越严丝合缝，得分越高，最高 +2.5 分）
                local tp = slot.truePeriod or 2.5
                local expectedAt
                if slot.lastTrueTickAt then
                    local steps = math.max(1, math.floor((now - slot.lastTrueTickAt) / tp + 0.5))
                    expectedAt = slot.lastTrueTickAt + steps * tp
                else
                    local anchor = slot.anchorAt or slot.appliedAt or now
                    local steps = math.max(1, math.floor((now - anchor) / tp + 0.5))
                    expectedAt = anchor + steps * tp
                end
                local phaseErr = math.abs(now - expectedAt)
                local phaseScore = math.max(0, 2.5 - (phaseErr / math.max(0.30, tp * 0.50)) * 2.5)

                -- 2. 吸血双生帧联动分（生命虹吸/吸取生命每一跳伤害伴随同帧自身 HEAL）
                local leechScore = 0
                if slot.isLeech then
                    if recentLeechHeal then
                        leechScore = 3.2
                    else
                        if missingHp == nil then missingHp = IsPlayerMissingHealth() end
                        if missingHp == true then
                            -- 玩家当前不满血却没有触发同帧回血，说明这一跳大概率不是生命虹吸！
                            leechScore = -1.4
                        end
                    end
                end

                -- 3. 暴击防张冠李戴权重（杜绝腐蚀术/折磨的 355 暴击被误贴上生命虹吸图标！）
                local critScore = 0
                if isCrit then
                    if slot.unlikelyCrit then
                        critScore = -4.0
                    else
                        critScore = 1.2
                    end
                end

                -- 4. 普通 DoT 防饿死权重 + 等待权重
                local starveBonus = (not slot.isChannel) and 0.40 or 0.0
                local overdueRatio = math.max(0, (now - slot.nextReadyAt)) / math.max(0.25, slot.tickPeriod)
                local waitBonus = math.min(1.2, (now - (slot.lastShownAt or 0)) * 0.12)

                local score = phaseScore + leechScore + critScore + starveBonus + overdueRatio * 0.5 + waitBonus
                if score > bestScore then
                    bestScore = score
                    bestSlot = slot
                end
            end
        end
    end

    if bestSlot then
        bestSlot.lastShownAt = now
        bestSlot.lastTrueTickAt = now
        bestSlot.nextReadyAt = now + bestSlot.tickPeriod
        if bestSlot.isLeech then
            ST.lastLeechDamageAt = now
            if recentLeechHeal then
                ST.lastSelfLeechHealTime = 0 -- 消费本次双生回血信号
            end
        end
        return bestSlot
    end
    return nil
end

-- 尝试从直伤队列匹配并消费一条直接伤害技能（含弹道飞行保护 + 法术系别校验 + 下一次近战技能物理限定 + 双持双段技能支持）
local function TryConsumeDirectSpell(damageType, isDmgTypeKnown, hasReadyDotSlot, now)
    for i = 1, #pendingDirectSpells do
        local entry = pendingDirectSpells[i]
        if now <= entry.expiresAt then
            local schoolMismatch = (entry.school ~= nil and isDmgTypeKnown and entry.school ~= damageType)
            local nextMeleeMismatch = (entry.isNextMelee == true and isDmgTypeKnown and damageType > 1)
            local isTravelPending = ((now - entry.castAt) < entry.minTravel) and hasReadyDotSlot
            if (not schoolMismatch) and (not nextMeleeMismatch) and (not isTravelPending) then
                if (entry.hitsLeft or 1) > 1 then
                    entry.hitsLeft = entry.hitsLeft - 1
                    entry.expiresAt = math.min(entry.expiresAt, now + 0.28)
                else
                    table.remove(pendingDirectSpells, i)
                end
                return entry
            end
        end
    end
    return nil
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

local function GetIncomingDamageColor(damageType)
    if ns.db and ns.db.showSchoolColors and (not ns:IsSecret(damageType)) and type(damageType) == "number" then
        if damageType > 1 and ns.Colors.schools[damageType] then
            return ns.Colors.schools[damageType]
        end
    end
    return ns.Colors.incoming
end

-- 根据受击/输出事件 descriptor 生成紧凑的附加后缀（如 " (格挡 35)" / " (抵抗)" / " (吸收)"）
local function GetCombatMitigationSuffix(flag, isPlayerIncoming)
    if flag == "BLOCK" then
        if isPlayerIncoming and GetShieldBlock then
            local ok, sb = pcall(GetShieldBlock)
            if ok and sb and not ns:IsSecret(sb) and type(sb) == "number" and sb > 0 then
                return string.format(" (格挡 %d)", math.floor(sb + 0.5))
            end
        end
        return " (格挡)"
    elseif flag == "RESIST" then
        return " (抵抗)"
    elseif flag == "ABSORB" then
        return " (吸收)"
    end
    return ""
end

-- 处理 UNIT_COMBAT 事件
-- 参数: unitTarget, action, descriptor, amount, damageType
local function OnUnitCombat(unitTarget, action, descriptor, amount, damageType)
    if not ns.db or not ns.db.enabled then return end
    if ns:IsSecret(unitTarget) or type(unitTarget) ~= "string" then
        Dbg("UNIT_COMBAT secret/non-str unitTarget")
        return
    end
    if ns:IsSecret(action) or type(action) ~= "string" then
        Dbg("UNIT_COMBAT secret/non-str action unit=" .. unitTarget)
        return
    end

    local isCrit = IsCriticalDescriptor(descriptor)
    local isAmtSecret = ns:IsSecret(amount)
    local flag = (not ns:IsSecret(descriptor) and type(descriptor) == "string") and descriptor or ""

    -- 1. 玩家自身受到的伤害 / 治疗 / 状态提示（按伤害属性类型变换颜色 + 合并显示格挡/部分抵抗具体数值）
    if unitTarget == "player" then
        if action == "WOUND" then
            ST.lastPlayerHitTakenAt = GetTime()
            local inColor = GetIncomingDamageColor(damageType)
            if flag == "BLOCK" then
                if ShouldShowAmount(amount) then
                    local suf = ns.db.showMisses and GetCombatMitigationSuffix("BLOCK", true) or ""
                    ns:AddMessage({
                        track     = "incoming",
                        prefix    = "-",
                        text      = ns:FormatNumber(amount),
                        rawAmount = amount,
                        suffix    = suf,
                        isSecret  = isAmtSecret,
                        color     = inColor,
                        isCrit    = isCrit,
                    })
                elseif ns.db.showMisses then
                    local blockText = "< 格挡 >"
                    if GetShieldBlock then
                        local ok, sb = pcall(GetShieldBlock)
                        if ok and sb and not ns:IsSecret(sb) and type(sb) == "number" and sb > 0 then
                            blockText = string.format("< 格挡 %d >", math.floor(sb + 0.5))
                        end
                    end
                    ns:AddMessage({
                        track     = "incoming",
                        text      = blockText,
                        color     = ns.Colors.block,
                        fontScale = 0.88,
                        fontFlags = "OUTLINE",
                        isWord    = true,
                        xOffset   = 0,
                    })
                end
            elseif flag == "RESIST" then
                -- 部分抵抗：同一行清晰显示具体受击数值 + " (抵抗)"（兼容 Secret Value）；完全抵抗(非 Secret 且为 0)仅显示 < 抵抗 >
                if ShouldShowAmount(amount) then
                    local suf = ns.db.showMisses and GetCombatMitigationSuffix("RESIST", true) or ""
                    ns:AddMessage({
                        track     = "incoming",
                        prefix    = "-",
                        text      = ns:FormatNumber(amount),
                        rawAmount = amount,
                        suffix    = suf,
                        isSecret  = isAmtSecret,
                        color     = inColor,
                        isCrit    = isCrit,
                    })
                elseif ns.db.showMisses then
                    EmitCombatWord("incoming", "RESIST", GetIncomingActionOffset("RESIST"), 0.88)
                end
            elseif flag == "ABSORB" then
                if (not isAmtSecret) and type(amount) == "number" and amount > 0 then
                    local suf = (ns.db.showMisses and ns.db.showAbsorbs) and GetCombatMitigationSuffix("ABSORB", true) or ""
                    ns:AddMessage({
                        track    = "incoming",
                        prefix   = "-",
                        text     = ns:FormatNumber(amount),
                        suffix   = suf,
                        isSecret = false,
                        color    = inColor,
                        isCrit   = isCrit,
                    })
                elseif ns.db.showMisses and ns.db.showAbsorbs then
                    EmitCombatWord("incoming", "ABSORB", GetIncomingActionOffset("ABSORB"), 0.88)
                end
            elseif ShouldShowAmount(amount) then
                ns:AddMessage({
                    track     = "incoming",
                    prefix    = "-",
                    text      = ns:FormatNumber(amount),
                    rawAmount = amount,
                    isSecret  = isAmtSecret,
                    color     = inColor,
                    isCrit    = isCrit,
                })
            end
        elseif action == "HEAL" then
            if ShouldShowAmount(amount) then
                local healIcon = nil
                local now = GetTime()
                -- 记录自身非直接施法的吸血回血时间戳，供同帧生命虹吸/吸取生命精准对号入座！
                if not (ST.lastHealSpellId and (now - ST.lastHealSpellTime) <= 0.8) then
                    ST.lastSelfLeechHealTime = now
                end
                -- 1. 优先匹配刚刚直接施放的治疗技能/治疗石/药水（一次性消费，防止下一跳也套用同一个图标）
                if ST.lastHealSpellId and (now - ST.lastHealSpellTime) <= 0.8 then
                    healIcon = ns:GetSpellIcon(ST.lastHealSpellId)
                    ST.lastHealSpellId = nil
                else
                    -- 2. 匹配玩家身上的活跃 HoT 光环（回春/愈合/恢复等）或活跃吸血技能（吸取生命/生命虹吸/噬灵瘟疫）真实图标；
                    -- 未知零散被动回血（如魔甲术）保持纯数字无假图标，清爽不违和！
                    healIcon = PickBestHoTIcon() or PickActiveLeechIcon(now)
                end
                ns:AddMessage({
                    track     = "heal",
                    prefix    = "+",
                    text      = ns:FormatNumber(amount),
                    isSecret  = isAmtSecret,
                    color     = isCrit and ns.Colors.healCrit or ns.Colors.heal,
                    isCrit    = isCrit,
                    icon      = healIcon,
                    iconScale = 0.88,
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
                EmitCombatWord("incoming", action, GetIncomingActionOffset(action), 0.88)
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
                -- 第一道铁门：自己既不在战斗中，也没有刚发起任何攻击/技能/平砍/宠物/活跃槽位时，
                -- 直接丢弃！彻底杜绝路过/骑马看别人打怪时弹出路人的伤害！
                local inCombat = SafeUnitCheck(UnitAffectingCombat, "player")
                local isSameTarget = (isTargetUnit or isTargetPlate)
                local isDmgTypeKnown = (not ns:IsSecret(damageType) and type(damageType) == "number")
                local isPhysicalDmg  = isDmgTypeKnown and (damageType == 1)
                local isSpellDmg     = isDmgTypeKnown and (damageType > 1)

                PollQueuedNextMeleeSpell(now)
                local hasQueuedNextMelee = (isSameTarget and isPhysicalDmg and ST.queuedNextMeleeId ~= nil and (not ST.queuedNextMeleeLit) and now <= ST.queuedNextMeleeGraceUntil)
                local hasPendingDirect = HasAnyPendingDirectSpell(now) or hasQueuedNextMelee
                local hasOwnBurst      = (ST.lastSpellBurstId and (now - ST.lastSpellBurstTime) <= AOE_BURST_WINDOW)
                local hasAoEPass       = (now - ST.lastAoEPassTime) <= 0.20
                -- 物理平砍：基于真实 PLAYER_ENTER_COMBAT + 主副手攻速配额器（仅能匹配当前目标物理伤害，且引导法术期间不触发）
                local hasOwnSwing      = (isSameTarget and (not isSpellDmg) and CheckPlayerAutoSwingReady(now))
                local hasOwnPet        = (ns.db.showPetDamage and ((ST.lastPetSpellId and (now - ST.lastPetSpellTime) <= SPELL_MATCH_WINDOW) or isPhysicalDmg))
                local hasReadyDotSlot, hasCompatibleDotSlot, totalActiveSlots = InspectUnitDotSlots(unitTarget, isSameTarget, damageType, isDmgTypeKnown, isPhysicalDmg, isCrit, now)
                local hasMeleeProc     = (isSameTarget and ST.meleeProcQuotaLeft > 0 and (now - ST.lastConfirmedMeleeAt) <= 0.15)

                -- 终极兜底：若事件漏发或顺序倒置导致 ST.isChannelingAoE 尚未置位，低频查询暴雪引擎 UnitChannelInfo("player")
                if (not ST.isChannelingAoE) and UnitChannelInfo and (now - ST.lastChannelPollAt) >= 0.20 then
                    ST.lastChannelPollAt = now
                    local okCh, chName, _, _, _, _, _, _, chSpellId = pcall(UnitChannelInfo, "player")
                    if okCh and chName and (not ns:IsSecret(chName)) and type(chName) == "string" then
                        local chSid = (chSpellId and not ns:IsSecret(chSpellId) and type(chSpellId) == "number") and chSpellId or nil
                        if chSid and IsAoESpell(chSid) and ST.beginChannelState then
                            ST.beginChannelState(chSid, now)
                        end
                    end
                end
                local unitKey = isSameTarget and "TARGET" or unitTarget
                local hasChannelAoE = (ST.isChannelingAoE and ST.channelSpellId
                    and ((not isDmgTypeKnown) or (ST.channelSchool == nil) or (ST.channelSchool == damageType))
                    and ((not ST.channelAoEUnits[unitKey]) or now >= ST.channelAoEUnits[unitKey]))
                -- 宠物引导/群体技能实时兜底（如奴役恶魔放火焰之雨时漏发 CHANNEL_START）
                if ns.db.showPetDamage and (not ST.petChannelSpellId) and UnitChannelInfo and (now - ST.lastPetChannelPollAt) >= 0.25 then
                    ST.lastPetChannelPollAt = now
                    local okPCh, pChName, _, _, _, _, _, _, pChSid = pcall(UnitChannelInfo, "pet")
                    if okPCh and pChName and (not ns:IsSecret(pChName)) and type(pChName) == "string" then
                        local validSid = (pChSid and not ns:IsSecret(pChSid) and type(pChSid) == "number") and pChSid or nil
                        if validSid and (IsAoESpell(validSid) or IsChannelSpellName(pChName)) and ST.beginPetChannelState then
                            ST.beginPetChannelState(validSid, now)
                        end
                    end
                end
                local hasPetChannel = (ns.db.showPetDamage and ST.petChannelSpellId
                    and ((not isDmgTypeKnown) or (ST.petChannelSchool == nil) or (ST.petChannelSchool == damageType))
                    and ((not ST.petChannelUnits[unitKey]) or now >= ST.petChannelUnits[unitKey]))
                local hasAnyCandidate = hasPendingDirect or hasOwnBurst or hasAoEPass or hasOwnSwing or hasOwnPet or hasReadyDotSlot or hasMeleeProc or hasChannelAoE or hasPetChannel

                if inCombat == false and not hasAnyCandidate then
                    return
                end

                -- 仅对“target 与指向同一只怪的 nameplateN 传来的同系同暴击镜像事件”做 0.035s 跨单位去重，
                -- 绝不误杀同帧到达的不同系别跳字，也绝不让被丢弃的路人伤害污染去重器！
                if isSameTarget then
                    local sameDmgType = (not ns:IsSecret(ST.lastTargetHitDmgType)) and (not ns:IsSecret(damageType)) and (ST.lastTargetHitDmgType == damageType)
                    if ST.lastTargetHitUnit ~= unitTarget
                        and (now - ST.lastTargetHitTime) < 0.035
                        and sameDmgType
                        and ST.lastTargetHitCrit == isCrit
                    then
                        return
                    end
                end

                -- 用统一 unitKey（target 与指向它的 nameplateN 视为同一只怪）
                local tankingTarget = isSameTarget and SafeUnitCheck(UnitIsUnit, "targettarget", "player")
                local matchedBurst = hasOwnBurst and (not ST.burstHitUnits[unitKey])

                local icon, isPet, fontScale, iconScale, isDotTick, isStream, alphaMult = ns:GetAutoAttackIcon(), false, 1.0, 1.0, false, false, 1.0
                local matchTag = "FALLBACK"
                local isPlainSwingEmit = false

                -- 0. 优先匹配实时排队点亮的 On-Next-Swing 技能（槌击/英勇打击/顺劈斩/猛禽一击，解决 UNIT_COMBAT 早于 SUCCEEDED 导致真槌击变成平砍剑、事后弹出 0 的问题！）
                local queuedMeleeSid = TryConsumeQueuedNextMelee(isSameTarget, isPhysicalDmg, now)
                local directEntry = (not queuedMeleeSid and hasPendingDirect) and TryConsumeDirectSpell(damageType, isDmgTypeKnown, hasReadyDotSlot, now) or nil
                if queuedMeleeSid then
                    icon = ns:GetSpellIcon(queuedMeleeSid) or icon
                    ST.lastDirectHitSpellId = queuedMeleeSid
                    ST.lastDirectHitSpellAt = now
                    ConsumePlayerAutoSwing(now)
                    if IsAoESpell(queuedMeleeSid) then
                        ST.lastSpellBurstId = queuedMeleeSid
                        ST.lastSpellBurstTime = now
                        ST.lastAoEPassTime = now
                        ST.burstHitUnits = { [unitKey] = true }
                    end
                    matchTag = "QUEUED_MELEE:" .. tostring(queuedMeleeSid)
                elseif directEntry then
                    -- 1. 匹配直伤技能队列（含弹道最小飞行延迟保护 + 法术系别校验，绝不让刚跳的 DoT 抢走飞行中的暗影箭！）
                    icon = ns:GetSpellIcon(directEntry.spellId) or icon
                    if not IsDoTOrChannelSpell(directEntry.spellId) then
                        ST.lastDirectHitSpellId = directEntry.spellId
                        ST.lastDirectHitSpellAt = now
                    end
                    if directEntry.isNextMelee then
                        ST.lastConsumedNextMeleeAt = now
                        ConsumePlayerAutoSwing(now)
                    elseif isPhysicalDmg then
                        ST.lastConfirmedMeleeAt = now
                        ST.meleeProcQuotaLeft = 2
                    end
                    if directEntry.isAoE then
                        ST.lastSpellBurstId = directEntry.spellId
                        ST.lastSpellBurstTime = now
                        ST.lastAoEPassTime = now
                        ST.burstHitUnits = { [unitKey] = true }
                    end
                    matchTag = "DIRECT:" .. tostring(directEntry.spellId)
                elseif matchedBurst then
                    -- 2. 同波 AoE 的第 2、3... 只不同怪各贴 1 次该技能图标
                    icon = ns:GetSpellIcon(ST.lastSpellBurstId) or icon
                    ST.burstHitUnits[unitKey] = true
                    matchTag = "AOE_BURST"
                else
                    -- 3. 每技能独立跳字槽位调度器（DoT + 读条引导技能如折磨）：
                    -- 五级黄金视觉层次：引导(0.94x)与 DoT(0.90x)饱满清晰不显小，同时略小于主动直伤(1.00x)并走四翼通道！
                    local dotSlot = hasReadyDotSlot and ConsumeReadyDotSlot(unitTarget, isSameTarget, damageType, isDmgTypeKnown, isPhysicalDmg, isCrit, now) or nil
                    local matchedProc, procIcon = false, nil
                    if not dotSlot and isSameTarget then
                        matchedProc, procIcon = TryConsumeMeleeProcCompanion(damageType, isDmgTypeKnown, now)
                    end

                    if dotSlot then
                        icon = dotSlot.icon or icon
                        isStream = true
                        if dotSlot.isChannel then
                            fontScale = 0.94
                            iconScale = 0.94
                            alphaMult = isCrit and 1.00 or 0.96
                            isDotTick = false
                            if ST.isChannelingAoE then
                                ST.channelAoEUnits[unitKey] = now + ST.channelAoECd
                            end
                            matchTag = "CH_SLOT:" .. tostring(dotSlot.name)
                        else
                            fontScale = 0.90
                            iconScale = 0.92
                            alphaMult = isCrit and 1.00 or 0.95
                            isDotTick = true
                            matchTag = "DOT_SLOT:" .. tostring(dotSlot.name)
                        end
                    elseif hasChannelAoE then
                        -- 3.2 引导类 AoE 副目标全姓名板广播（火焰之雨 / 暴风雪 / 飓风 / 地狱烈焰 / 精神灼烧 / 乱射等）：
                        -- 严格受 channelSchool 法术系别与单目标节拍冷却约束，解决只显示主目标 1 只怪、其余副目标全部漏显的问题！
                        icon = ns:GetSpellIcon(ST.channelSpellId) or icon
                        ST.channelAoEUnits[unitKey] = now + ST.channelAoECd
                        isStream = true
                        fontScale = 0.88
                        iconScale = 0.90
                        alphaMult = isCrit and 1.00 or 0.95
                        matchTag = "CH_AOE"
                    elseif matchedProc then
                        -- 3.5 玩家近战命中同帧伴生的圣印/火舌/冰封/风怒/速效毒药触发伤害
                        icon = procIcon or ns:GetAutoAttackIcon()
                        isStream = true
                        fontScale = 0.86
                        iconScale = 0.88
                        alphaMult = isCrit and 1.00 or 0.94
                        matchTag = "MELEE_PROC"
                    elseif hasOwnSwing then
                        -- 4. 玩家本人物理平砍（支持全近战职业打背/双持节拍配额，0.80x 清晰克制）
                        icon = ns:GetAutoAttackIcon()
                        ConsumePlayerAutoSwing(now)
                        isStream = true
                        isPlainSwingEmit = isSameTarget
                        fontScale = 0.80
                        iconScale = 0.84
                        alphaMult = isCrit and 1.00 or 0.92
                        matchTag = "SWING"
                    elseif ns.db.showPetDamage and ST.lastPetSpellId and (now - ST.lastPetSpellTime) <= SPELL_MATCH_WINDOW then
                        -- 5. 宠物主动技能伤害
                        icon = ns:GetSpellIcon(ST.lastPetSpellId) or icon
                        ST.lastPetSpellId = nil
                        isPet = true
                        isStream = true
                        fontScale = 0.82
                        iconScale = 0.86
                        alphaMult = 0.92
                        matchTag = "PET_SPELL"
                    elseif hasPetChannel then
                        -- 5.5 宠物/奴役恶魔引导与群体技能持续跳字（如荒野吸魔者/地狱火放的火焰之雨！）
                        icon = ns:GetSpellIcon(ST.petChannelSpellId) or icon
                        ST.petChannelUnits[unitKey] = now + ST.petChannelCd
                        isPet = true
                        isStream = true
                        fontScale = 0.82
                        iconScale = 0.86
                        alphaMult = 0.92
                        matchTag = "PET_CH"
                    elseif hasAoEPass and (not ST.burstHitUnits[unitKey]) then
                        -- 6. AoE 同帧副目标兜底
                        icon = (ST.lastSpellBurstId and ns:GetSpellIcon(ST.lastSpellBurstId)) or ns:GetAutoAttackIcon()
                        ST.burstHitUnits[unitKey] = true
                        matchTag = "AOE_PASS"
                    elseif tankingTarget == true and isPhysicalDmg and (not ST.isChannelingDmg) and (now >= ST.nextMainSwingReadyAt) then
                        -- 7. 近战/熊T 贴脸抗怪时的物理普攻兜底（同样受攻速冷却配额约束，彻底拦截近战队友白字刷屏！）
                        icon = ns:GetAutoAttackIcon()
                        ConsumePlayerAutoSwing(now)
                        isStream = true
                        isPlainSwingEmit = isSameTarget
                        fontScale = 0.80
                        iconScale = 0.84
                        alphaMult = isCrit and 1.00 or 0.92
                        matchTag = "TANK_MELEE"
                    elseif TryConsumePetAutoSwing(unitTarget, isPhysicalDmg, now) then
                        -- 8. 宠物近战平砍（按宠物攻速节拍配额精准放行）
                        icon = "Interface\\Icons\\Ability_Druid_Rake"
                        isPet = true
                        isStream = true
                        fontScale = 0.78
                        iconScale = 0.82
                        alphaMult = 0.90
                        matchTag = "PET_SWING"
                    else
                        -- 8.5 被动反伤 / 护盾光环匹配（荆棘术 / 闪电之盾 / 惩罚光环 / 火焰之盾 / 盾刺等）
                        local matchedRefl, reflIcon = TryConsumeReflectAura(damageType, isDmgTypeKnown, now)
                        if matchedRefl then
                            icon = reflIcon or ns:GetAutoAttackIcon()
                            isStream = true
                            fontScale = 0.82
                            iconScale = 0.86
                            alphaMult = 0.92
                            matchTag = "REFLECT_AURA"
                        elseif IsSoloExclusiveTarget(unitTarget, isSameTarget, inCombat) then
                            -- 8.8 【方案 A · 智能单人零漏显兜底】：单刷且目标正在打自己/宠物时，
                            -- 任何未知饰品特效/武器触发/新技能/额外攻击全部放行显示，并附带默认攻击图标避免空白无图标数字！
                            icon = ns:GetAutoAttackIcon()
                            isStream = true
                            fontScale = 0.86
                            iconScale = 0.84
                            alphaMult = 0.94
                            matchTag = "SOLO_FALLBACK"
                        elseif ns.db.filterOthers then
                            -- 组队/团本或有其他玩家抢怪的严格过滤模式下：精准拦截队友/路人伤害！
                            Dbg(string.format("DROP(%s) unit=%s dt=%s slots=%d compat=%s ch=%s",
                                hasCompatibleDotSlot and "slotCooling" or "noAction",
                                tostring(unitTarget),
                                ns:IsSecret(damageType) and "SECRET" or tostring(damageType),
                                totalActiveSlots,
                                tostring(hasCompatibleDotSlot),
                                tostring(ST.isChannelingDmg)))
                            return
                        else
                            if (now - ST.lastOutgoingEmit) < 0.04 then
                                return
                            end
                            icon = ResolveOutgoingIcon(false)
                            if not isSpellDmg and icon == ns:GetAutoAttackIcon() then
                                isStream = true
                                fontScale = 0.75
                                iconScale = 0.82
                            end
                        end
                    end
                end

                -- 仅在确认放行本人伤害时更新跨单位镜像去重戳
                if isSameTarget then
                    ST.lastTargetHitTime = now
                    ST.lastTargetHitUnit = unitTarget
                    ST.lastTargetHitDmgType = (not ns:IsSecret(damageType)) and damageType or nil
                    ST.lastTargetHitCrit = isCrit
                end
                ST.lastOutgoingEmit = now

                local outSuffix = ""
                if ns.db.showMisses and (flag == "BLOCK" or flag == "RESIST" or (flag == "ABSORB" and ns.db.showAbsorbs)) then
                    outSuffix = GetCombatMitigationSuffix(flag, false)
                end

                -- 终极图标有效性兜底：绝不向 outgoing 伤害传递 0 / "" / false / Secret 等无效贴图（杜绝无图标空白数字！）
                if not (ns.IsValidIcon and ns:IsValidIcon(icon)) then
                    icon = ns:GetAutoAttackIcon()
                end

                local emittedItem = ns:AddMessage({
                    track        = "outgoing",
                    text         = ns:FormatNumber(amount),
                    rawAmount    = amount,
                    suffix       = outSuffix,
                    isSecret     = isAmtSecret,
                    color        = GetDamageColor(damageType, isCrit, isPet),
                    icon         = icon,
                    isCrit       = isCrit,
                    fontScale    = fontScale,
                    iconScale    = iconScale,
                    alphaMult    = alphaMult,
                    isDot        = isDotTick,
                    isStream     = isStream,
                    plateUnit    = (isPlate and unitTarget) or (isTargetUnit and "target") or nil,
                    isMainTarget = isSameTarget and true or false,
                })
                if isPlainSwingEmit and emittedItem then
                    ST.lastEmittedSwingItem = emittedItem
                    ST.lastEmittedSwingAt = now
                end
                if emittedItem then
                    local hitGuid = SafeGetUnitGUID(unitTarget)
                    ST.lastHitItem = emittedItem
                    ST.lastHitAt = now
                    if hitGuid then
                        ST.recentHitByGuid[hitGuid] = { item = emittedItem, at = now }
                        if SafeUnitCheck(UnitIsDead, unitTarget) == true
                            and not (ST.lastKillGuid == hitGuid and (now - ST.lastKillAt) < 1.50)
                            and ns.PromoteItemToKillingBlow
                        then
                            ST.lastKillGuid = hitGuid
                            ST.lastKillAt = now
                            ns:PromoteItemToKillingBlow(emittedItem)
                        end
                    end
                end
                Dbg(string.format("EMIT[%s] unit=%s dt=%s icon=%s crit=%s slots=%d",
                    matchTag,
                    tostring(unitTarget),
                    ns:IsSecret(damageType) and "SECRET" or tostring(damageType),
                    tostring(icon),
                    tostring(isCrit),
                    totalActiveSlots))
            elseif (flag == "ABSORB" or flag == "BLOCK" or flag == "RESIST") and ns.db.showMisses then
                local isDmgTypeKnown = (not ns:IsSecret(damageType) and type(damageType) == "number")
                local isPhysicalDmg  = isDmgTypeKnown and (damageType == 1)
                local hasOwnSpell    = HasAnyPendingDirectSpell(now)
                local anyWindow      = GetSpellMissMatchWindow(ST.lastAnySpellCastId)
                local hasAnySpell    = (ST.lastAnySpellCastId and (now - ST.lastAnySpellCastTime) <= anyWindow)
                local hasOwnSwing    = (isPhysicalDmg and CheckPlayerAutoSwingReady(now))
                local allowFlag = false
                local matchedSpellId = nil
                local fromSwing = false

                if flag == "BLOCK" then
                    if hasOwnSwing then allowFlag = true; fromSwing = true end
                else
                    if hasOwnSpell then
                        local topId = pendingDirectSpells[1] and pendingDirectSpells[1].spellId or nil
                        local topSchool = topId and GuessSpellSchool(topId) or nil
                        if (not isDmgTypeKnown) or (topSchool == nil) or (topSchool == damageType) then
                            allowFlag = true; matchedSpellId = topId
                        end
                    end
                    if (not allowFlag) and hasAnySpell then
                        local anySchool = GuessSpellSchool(ST.lastAnySpellCastId)
                        if (not isDmgTypeKnown) or (anySchool == nil) or (anySchool == damageType) then
                            allowFlag = true; matchedSpellId = ST.lastAnySpellCastId
                        end
                    end
                    if (not allowFlag) and ST.isChannelingDmg and ST.channelSpellId then
                        local chSchool = GuessSpellSchool(ST.channelSpellId)
                        if (not isDmgTypeKnown) or (chSchool == nil) or (chSchool == damageType) then
                            allowFlag = true; matchedSpellId = ST.channelSpellId
                        end
                    end
                    if (not allowFlag) and flag ~= "RESIST" and hasOwnSwing then
                        allowFlag = true; fromSwing = true
                    end
                end

                if not ns.db.filterOthers or allowFlag then
                    if fromSwing and hasOwnSwing then ConsumePlayerAutoSwing(now) end
                    if matchedSpellId then
                        if matchedSpellId == ST.lastAnySpellCastId then ST.lastAnySpellCastId = nil end
                        if flag ~= "BLOCK" then CancelPendingDirectSpell(matchedSpellId) end
                    end
                    local wordIcon = (not fromSwing and matchedSpellId and ns:GetSpellIcon(matchedSpellId)) or nil
                    local isProminent = (flag == "RESIST")
                    EmitCombatWord(
                        "outgoing",
                        flag,
                        isProminent and 0 or GetActionOffset(flag),
                        isProminent and 0.98 or 0.88,
                        isProminent and wordIcon or nil,
                        { plateUnit = (isPlate and unitTarget) or (isTargetUnit and "target") or nil, isMainTarget = (isTargetUnit or isTargetPlate) and true or false }
                    )
                end
            end
        elseif ns.db.showMisses and (isTargetUnit or isPlate) then
            local label = ACTION_LABELS[action]
            if label then
                local isSameTarget   = (isTargetUnit or isTargetPlate)
                local inCombat       = SafeUnitCheck(UnitAffectingCombat, "player")
                local isDmgTypeKnown = (not ns:IsSecret(damageType) and type(damageType) == "number")
                local isPhysicalDmg  = isDmgTypeKnown and (damageType == 1)
                local isSpellDmg     = isDmgTypeKnown and (damageType > 1)
                local hasOwnSpell    = HasAnyPendingDirectSpell(now)
                local hasOwnBurst    = (ST.lastSpellBurstId and (now - ST.lastSpellBurstTime) <= AOE_BURST_WINDOW)
                local anyWindow      = GetSpellMissMatchWindow(ST.lastAnySpellCastId)
                local hasAnySpell    = (ST.lastAnySpellCastId and (now - ST.lastAnySpellCastTime) <= anyWindow)
                local hasOwnSwing    = ((not isSpellDmg) and CheckPlayerAutoSwingReady(now))
                -- 副目标（非当前 target）：仅在 AoE 技能波次内或单人独占战斗下才放行异常提示，且不误消费主目标单体队列！
                if not isSameTarget then
                    local allowOffTarget = hasOwnBurst or IsSoloExclusiveTarget(unitTarget, false, inCombat)
                    if allowOffTarget then
                        local wordIcon = (hasOwnBurst and ST.lastSpellBurstId and ns:GetSpellIcon(ST.lastSpellBurstId)) or nil
                        local isProminent = (action == "MISS" or action == "RESIST" or action == "IMMUNE" or action == "EVADE" or action == "REFLECT")
                        EmitCombatWord(
                            "outgoing",
                            action,
                            isProminent and 0 or GetActionOffset(action),
                            isProminent and 0.90 or 0.80,
                            wordIcon,
                            { plateUnit = isPlate and unitTarget or nil, isMainTarget = false }
                        )
                    end
                    return
                end
                -- 物理近战专属动作（躲闪/招架/格挡/偏斜）：仅玩家本人刚发起平砍时才显示，
                -- 彻底过滤团本/队伍里其他近战玩家打出的躲闪/招架/格挡！
                local isMeleeWord = (action == "DODGE" or action == "PARRY" or action == "BLOCK" or action == "DEFLECT")
                local allowWord = false
                local matchedSpellId = nil
                local fromSwing = false

                if isMeleeWord then
                    if hasOwnSwing then
                        allowWord = true
                        fromSwing = true
                    end
                else
                    -- 法术/通用动作（MISS/RESIST/IMMUNE/EVADE/REFLECT）：
                    -- 严格校验属性系别 + 动态弹道窗口 + 一次性消费，绝不把队伍里弹出的“免疫！/未命中！”贴上自己刚才按的技能图标！
                    if hasOwnSpell then
                        local topId = pendingDirectSpells[1] and pendingDirectSpells[1].spellId or nil
                        local topSchool = topId and GuessSpellSchool(topId) or nil
                        if (not isDmgTypeKnown) or (topSchool == nil) or (topSchool == damageType) then
                            allowWord = true; matchedSpellId = topId
                        end
                    end
                    if (not allowWord) and hasAnySpell then
                        local anySchool = GuessSpellSchool(ST.lastAnySpellCastId)
                        if (not isDmgTypeKnown) or (anySchool == nil) or (anySchool == damageType) then
                            -- 若该非 DoT 控制/瞬发技能（如【重击 Bash】）已在目标身上生效挂上 Debuff，
                            -- 则清空它，避免把随后到达的平砍未命中或队友未命中误贴上【重击】图标！
                            if (action == "IMMUNE" or action == "RESIST" or action == "MISS")
                                and (not IsDoTOrChannelSpell(ST.lastAnySpellCastId))
                                and UnitHasAppliedSpellDebuff(unitTarget, isSameTarget, ST.lastAnySpellCastId)
                            then
                                Dbg("CLEAR_APPLIED_SPELL_ON_" .. tostring(action) .. " spellId=" .. tostring(ST.lastAnySpellCastId))
                                ST.lastAnySpellCastId = nil
                                hasAnySpell = false
                            else
                                allowWord = true; matchedSpellId = ST.lastAnySpellCastId
                            end
                        end
                    end
                    if (not allowWord) and ST.isChannelingDmg and ST.channelSpellId then
                        local chSchool = GuessSpellSchool(ST.channelSpellId)
                        if (not isDmgTypeKnown) or (chSchool == nil) or (chSchool == damageType) then
                            allowWord = true; matchedSpellId = ST.channelSpellId
                        end
                    end
                    if (not allowWord) and action ~= "RESIST" and isPhysicalDmg and hasOwnSwing then
                        allowWord = true
                        fromSwing = true
                    end
                end

                if not ns.db.filterOthers or allowWord then
                    if fromSwing and hasOwnSwing then ConsumePlayerAutoSwing(now) end
                    if matchedSpellId then
                        if matchedSpellId == ST.lastAnySpellCastId then ST.lastAnySpellCastId = nil end
                        CancelPendingDirectSpell(matchedSpellId)
                        -- 同一非 DoT 控制技能（如【重击 Bash】）1.25s 内（IMMUNE 为 2.00s）只允许触发 1 次提示；
                        -- 若该技能 1.50s 内刚刚已经实际打出了伤害（如槌击打出 96），绝不允许再被后续不明 IMMUNE 借用图标！
                        -- 组队且伤害系别为 Secret 未知时，也不将不明来源的 IMMUNE 强行贴上物理主直伤技能图标（杜绝把队友免疫误贴到槌击上）。
                        if (action == "IMMUNE" or action == "RESIST" or action == "MISS") and (not IsDoTOrChannelSpell(matchedSpellId)) then
                            local wordDedupWin = (action == "IMMUNE") and 2.00 or 1.25
                            if ST.lastWordSpellId == matchedSpellId and (now - ST.lastWordSpellAt) < wordDedupWin then
                                Dbg("DEDUP_WORD_SPELL spellId=" .. tostring(matchedSpellId))
                                return
                            end
                            if action == "IMMUNE" and ST.lastDirectHitSpellId == matchedSpellId and (now - ST.lastDirectHitSpellAt) < 1.50 then
                                Dbg("SUPPRESS_IMMUNE_AFTER_HIT spellId=" .. tostring(matchedSpellId))
                                return
                            end
                            if action == "IMMUNE" and (not isDmgTypeKnown) and GuessSpellSchool(matchedSpellId) == 1 then
                                local inGroup = (IsInGroup and SafeUnitCheck(IsInGroup) == true) or (IsInRaid and SafeUnitCheck(IsInRaid) == true)
                                if inGroup then
                                    Dbg("SUPPRESS_GROUP_SECRET_PHYSICAL_IMMUNE spellId=" .. tostring(matchedSpellId))
                                    return
                                end
                            end
                            if UnitHasAppliedSpellDebuff(unitTarget, isSameTarget, matchedSpellId) then
                                Dbg("SUPPRESS_SUBEFFECT_" .. tostring(action) .. " spellId=" .. tostring(matchedSpellId))
                                return
                            end
                            ST.lastWordSpellId = matchedSpellId
                            ST.lastWordSpellAt = now
                        end
                    end
                    local wordIcon = (not isMeleeWord and not fromSwing and matchedSpellId and ns:GetSpellIcon(matchedSpellId)) or nil
                    local isProminent = (action == "MISS" or action == "RESIST" or action == "IMMUNE" or action == "EVADE" or action == "REFLECT")
                    EmitCombatWord(
                        "outgoing",
                        action,
                        isProminent and 0 or GetActionOffset(action),
                        isProminent and 0.98 or 0.88,
                        wordIcon,
                        { plateUnit = (isPlate and unitTarget) or (isTargetUnit and "target") or nil, isMainTarget = isSameTarget and true or false }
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
SafeRegisterEvent(eventFrame, "PLAYER_REGEN_ENABLED")
SafeRegisterEvent(eventFrame, "PLAYER_ENTER_COMBAT")
SafeRegisterEvent(eventFrame, "PLAYER_LEAVE_COMBAT")
SafeRegisterEvent(eventFrame, "PLAYER_TARGET_CHANGED")
SafeRegisterEvent(eventFrame, "UNIT_COMBAT")
SafeRegisterEvent(eventFrame, "UNIT_AURA")
SafeRegisterEvent(eventFrame, "CURRENT_SPELL_CAST_CHANGED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_SENT")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_SUCCEEDED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_FAILED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_INTERRUPTED")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_CHANNEL_START")
SafeRegisterEvent(eventFrame, "UNIT_SPELLCAST_CHANNEL_STOP")
SafeRegisterEvent(eventFrame, "COMBAT_TEXT_UPDATE")
SafeRegisterEvent(eventFrame, "PARTY_KILL")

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
        if not ns._loadedBannerShown then
            ns._loadedBannerShown = true
            local pKey = (ns.db and ns.db.preset) or "balanced"
            local pName = (ns.Presets and ns.Presets[pKey] and ns.Presets[pKey].name) or pKey
            local effSize = math.floor(((ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or 36) + 0.5)
            local gsPct = math.floor((((ns.db and ns.db.globalScale) or 1.0) * 100) + 0.5)
            ns:Print(string.format("已加载 v%s（预设：%s · 缩放：%d%% · 等效字号：%dpx），输入 |cFFFFD100/chct|r 可自由拉动整体大小。", ns.version, pName, gsPct, effSize))
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        if ns.ApplyBlizzardSCT then
            ns:ApplyBlizzardSCT(true)
        end
        ScanPlayerHoTs()
        if not ns._loadedBannerShown then
            ns._loadedBannerShown = true
            local pKey = (ns.db and ns.db.preset) or "balanced"
            local pName = (ns.Presets and ns.Presets[pKey] and ns.Presets[pKey].name) or pKey
            local effSize = math.floor(((ns.GetEffectiveFontSize and ns:GetEffectiveFontSize()) or 36) + 0.5)
            local gsPct = math.floor((((ns.db and ns.db.globalScale) or 1.0) * 100) + 0.5)
            ns:Print(string.format("已加载 v%s（预设：%s · 缩放：%d%% · 等效字号：%dpx），输入 |cFFFFD100/chct|r 可自由拉动整体大小。", ns.version, pName, gsPct, effSize))
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        lastCombatStartTime = GetTime()
    elseif event == "PLAYER_REGEN_ENABLED" then
        local now = GetTime()
        isAutoAttacking = false
        ST.meleeProcQuotaLeft = 0
        ST.queuedNextMeleeId = nil
        ST.queuedNextMeleeGraceUntil = 0
        ST.lastDirectHitSpellId = nil
        ST.lastDirectHitSpellAt = 0
        ST.isChannelingAoE = false
        ST.channelSchool = nil
        ST.channelAoEUnits = {}
        ST.petChannelSpellId = nil
        ST.petChannelSchool = nil
        ST.petChannelUnits = {}
        ST.recentHitByGuid = {}
        ST.lastHitItem = nil
        ST.lastHitAt = 0
        ST.burstHitUnits = {}
        -- 脱战自动清理已过期的怪物 DoT 追踪表与施法目标缓存，避免长时间副本/刷怪内存累积与全表遍历开销
        for guid, entry in pairs(knownDotTargets) do
            if not entry or now > (entry.expiresAt or 0) then
                knownDotTargets[guid] = nil
            end
        end
        for sid, info in pairs(recentSentTargets) do
            if not info or (now - (info.time or 0)) > 5.0 then
                recentSentTargets[sid] = nil
            end
        end
    elseif event == "CURRENT_SPELL_CAST_CHANGED" then
        PollQueuedNextMeleeSpell(GetTime())
    elseif event == "PLAYER_ENTER_COMBAT" then
        -- 魔兽原生近战自动攻击开启事件（解决此前误监听不存在的 PLAYER_SWING 导致非抗怪近战职业平砍与躲闪/招架漏显的问题！）
        isAutoAttacking = true
    elseif event == "PLAYER_LEAVE_COMBAT" then
        isAutoAttacking = false
    elseif event == "PLAYER_TARGET_CHANGED" then
        lastTargetChangeTime = GetTime()
        -- 若切回一个之前上过 DoT 且未过期的目标，直接恢复它的槽位表引用；否则指向新空表（绝不串怪！）
        local newGuid = SafeGetUnitGUID("target")
        local now = GetTime()
        if newGuid and knownDotTargets[newGuid] and now <= knownDotTargets[newGuid].expiresAt then
            activeTargetDots = knownDotTargets[newGuid].dots
        else
            activeTargetDots = {}
        end
    elseif event == "UNIT_AURA" then
        if arg1 == "player" then
            ScanPlayerHoTs()
        end
    elseif event == "UNIT_COMBAT" then
        local okUC, errUC = pcall(OnUnitCombat, arg1, arg2, arg3, arg4, arg5)
        if not okUC and ns.debugLog then
            print("|cFFFF4444[CHCT-ERR]|r UNIT_COMBAT: " .. tostring(errUC))
        end
    elseif event == "UNIT_SPELLCAST_SENT" then
        -- 记录施法目标名与精确目标 GUID（兼容 @mouseover/@focus 指向宏多目标 DoT，且瞬秒拦截对自身释放的增益/饰品/药水）
        local unit, targetName, _, spellId = arg1, arg2, arg3, arg4
        if not ns:IsSecret(unit) and unit == "player" and not ns:IsSecret(spellId) and spellId then
            local now = GetTime()
            if not ns:IsSecret(targetName) and type(targetName) == "string" then
                local resolvedGuid = nil
                local myName = SafeGetUnitName("player")
                if targetName ~= "" and targetName ~= myName then
                    resolvedGuid = ResolveUnitGuidByTargetName(targetName)
                end
                recentSentTargets[spellId] = { target = targetName, guid = resolvedGuid, time = now }
            else
                recentSentTargets[spellId] = nil
            end
            if IsHealingSpell(spellId) then
                ST.lastHealSpellId = spellId
                ST.lastHealSpellTime = now
            end
        end
    elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        local unit, _, spellId = arg1, arg2, arg3
        if not ns:IsSecret(unit) and unit == "player" then
            if not ns:IsSecret(spellId) and spellId then
                CancelPendingDirectSpell(spellId)
            end
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        local unit, _, spellId = arg1, arg2, arg3
        if not ns:IsSecret(unit) and not ns:IsSecret(spellId) and spellId then
            local now = GetTime()
            if unit == "player" then
                local isAoECh = IsAoESpell(spellId)
                if not IsHealingSpell(spellId) and (isAoECh or not IsSelfTargetedNonAoECast(spellId, now)) and (isAoECh or not IsNonDamageSpell(spellId)) then
                    local sentInfo = recentSentTargets[spellId]
                    local explicitGuid = (sentInfo and (now - sentInfo.time) <= 2.0 and sentInfo.guid) or nil
                    ST.beginChannelState(spellId, now)
                    -- 引导暗影技能（如折磨/吸取生命/精神鞭笞）同步续期永久腐蚀术/暗言术：痛！
                    RefreshLinkedDotsOnCast(spellId, explicitGuid, now)
                    RegisterDotOrChannelSlot(spellId, true, explicitGuid)
                end
            elseif unit == "pet" and ns.db and ns.db.showPetDamage then
                ST.beginPetChannelState(spellId, now)
            end
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        local unit = arg1
        if not ns:IsSecret(unit) then
            if unit == "player" then
                ST.isChannelingDmg = false
                ST.channelSpellId = nil
                ST.isChannelingAoE = false
                ST.channelSchool = nil
                ST.channelAoEUnits = {}
                -- 保留 0.18s 接住尾跳（如折磨 6/6），随后立即销毁所有引导槽位，绝不残留污染后续 DoT！
                StopAllChannelSlots()
            elseif unit == "pet" then
                ST.petChannelSpellId = nil
                ST.petChannelSchool = nil
                ST.petChannelUnits = {}
            end
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellId = arg1, arg2, arg3
        if ns.debugLog and (not ns:IsSecret(unit)) and unit == "player" then
            Dbg("RAW_CAST_OK sid=" .. (ns:IsSecret(spellId) and "SECRET" or tostring(spellId)))
        end
        if not ns:IsSecret(unit) and not ns:IsSecret(spellId) and spellId then
            if unit == "player" then
                if IsHealingSpell(spellId) then
                    ST.lastHealSpellId = spellId
                    ST.lastHealSpellTime = GetTime()
                else
                    local now = GetTime()
                    local isSelfCast = IsSelfTargetedNonAoECast(spellId, now)
                    -- 记录所有非对自身施放的玩家法术（含纯 DoT、元素诅咒、恐惧），仅用于精准放行与展示“未命中！/抵抗！/免疫！”
                    if not isSelfCast then
                        ST.lastAnySpellCastId = spellId
                        ST.lastAnySpellCastTime = now
                    end
                    local prof = (not isSelfCast) and InspectSpellDamageProfile(spellId) or nil
                    if prof and prof.hasDamage then
                        local sName = ns:GetSpellName(spellId)
                        local isCh = (ST.isChannelingDmg and ST.channelSpellId == spellId) or IsChannelSpell(spellId)
                        local isPure = (not isCh) and (prof.isPureDot or IsPureDoTSpell(spellId))
                        local isDot = isCh or prof.isPeriodic or IsDoTOrChannelSpell(spellId)
                        local sentInfo = recentSentTargets[spellId]
                        local explicitGuid = (sentInfo and (now - sentInfo.time) <= 2.0 and sentInfo.guid) or SafeGetUnitGUID("target")
                        Dbg(string.format("CAST_OK id=%s name=%s ch=%s dot=%s pure=%s guid=%s",
                            tostring(spellId),
                            ns:IsSecret(sName) and "SECRET" or tostring(sName),
                            tostring(isCh),
                            tostring(isDot),
                            tostring(isPure),
                            explicitGuid and "OK" or "NIL"))

                        -- 触发无尽痛苦/精神鞭笞/奇美拉射击/凶猛撕咬等天赋自动刷新已有 DoT 续期
                        RefreshLinkedDotsOnCast(spellId, explicitGuid, now)

                        if isCh then
                            -- 读条引导技能（如折磨/吸取生命/精神鞭笞/地狱烈焰/火焰之雨/暴风雪/飓风）：绝不进直伤队列，只走独立引导/AoE 槽位！
                            if (not ST.isChannelingAoE) and IsAoESpell(spellId) then
                                ST.beginChannelState(spellId, now)
                            end
                            RegisterDotOrChannelSlot(spellId, true, explicitGuid)
                        elseif isPure then
                            -- 纯 DoT（腐蚀术/痛苦灾祸/生命虹吸/痛等）：释放瞬间无直伤，只建独立 DoT 槽位！
                            RegisterDotOrChannelSlot(spellId, false, explicitGuid)
                        elseif IsNextMeleeSpell(spellId) then
                            -- On-Next-Swing 技能（槌击/英勇打击/顺劈斩/猛禽一击）挥刀结算时刻触发 SUCCEEDED：
                            -- 1. 若同帧早几毫秒的 UNIT_COMBAT 已通过排队检测消费过，直接跳过，绝不二次塞入队列变成幽灵 [槌击] 0！
                            -- 2. 若同帧早几毫秒的 UNIT_COMBAT 刚当成普通平砍发出，瞬间将其图标与字号热升级为槌击！
                            -- 3. 若 SUCCEEDED 早于 UNIT_COMBAT 到达，仅开启 0.45s 紧凑同帧窗接住紧随其后的那一刀！
                            RegisterKnownNextMeleeId(spellId)
                            ST.queuedNextMeleeId = nil
                            ST.queuedNextMeleeGraceUntil = 0
                            if (now - ST.lastConsumedNextMeleeAt) <= 0.25 then
                                Dbg("NEXT_MELEE_ALREADY_CONSUMED id=" .. tostring(spellId))
                            elseif ST.lastEmittedSwingItem and (now - ST.lastEmittedSwingAt) <= 0.14
                                and ns.UpgradeItemToDirectSkill
                                and ns:UpgradeItemToDirectSkill(ST.lastEmittedSwingItem, ns:GetSpellIcon(spellId))
                            then
                                ST.lastEmittedSwingItem = nil
                                ST.lastConsumedNextMeleeAt = now
                                if IsAoESpell(spellId) then
                                    ST.lastSpellBurstId = spellId
                                    ST.lastSpellBurstTime = now
                                    ST.lastAoEPassTime = now
                                    ST.burstHitUnits = { TARGET = true }
                                end
                                Dbg("NEXT_MELEE_RETRO_UPGRADED id=" .. tostring(spellId))
                            else
                                PushDirectSpell(spellId)
                            end
                        else
                            -- 直伤技能（暗影箭/烧尽等）或混合型 DoT（献祭/月火等：1 次直伤 + 后续独立 DoT 槽位）
                            PushDirectSpell(spellId)
                            if isDot then
                                RegisterDotOrChannelSlot(spellId, false, explicitGuid)
                            end
                        end
                    else
                        Dbg(string.format("SKIP_NON_DMG id=%s name=%s selfCast=%s",
                            tostring(spellId),
                            tostring(ns:GetSpellName(spellId)),
                            tostring(isSelfCast)))
                    end
                end
                if ns.TrackSpellCooldown then
                    ns:TrackSpellCooldown(spellId)
                end
            elseif unit == "pet" then
                if not IsNonDamageSpell(spellId, true) or IsAoESpell(spellId) then
                    local now = GetTime()
                    ST.lastPetSpellId = spellId
                    ST.lastPetSpellTime = now
                    if ns.db and ns.db.showPetDamage and (IsAoESpell(spellId) or IsChannelSpell(spellId)) then
                        ST.beginPetChannelState(spellId, now)
                    end
                end
            end
        end
    elseif event == "PLAYER_SWING" then
        lastSwingTime = GetTime()
        swingAvailable = true
    elseif event == "COMBAT_TEXT_UPDATE" then
        OnCombatTextUpdate(arg1)
    elseif event == "PARTY_KILL" then
        -- 玩家本人或宠物完成击杀：将该目标最后一击伤害延长停留并显示“最后一击”！
        local attackerGuid, targetGuid = arg1, arg2
        if not ns:IsSecret(attackerGuid) and not ns:IsSecret(targetGuid) and targetGuid then
            local myGuid = SafeGetUnitGUID("player")
            local petGuid = SafeGetUnitGUID("pet")
            if (myGuid and attackerGuid == myGuid) or (petGuid and attackerGuid == petGuid) then
                local now = GetTime()
                if not (ST.lastKillGuid == targetGuid and (now - ST.lastKillAt) < 1.50) then
                    local rec = ST.recentHitByGuid[targetGuid]
                    local killItem = (rec and (now - rec.at) <= 0.90 and rec.item) or ((ST.lastHitItem and (now - ST.lastHitAt) <= 0.55) and ST.lastHitItem or nil)
                    if killItem and ns.PromoteItemToKillingBlow and ns:PromoteItemToKillingBlow(killItem) then
                        ST.lastKillGuid = targetGuid
                        ST.lastKillAt = now
                        ST.recentHitByGuid[targetGuid] = nil
                    end
                end
            end
        end
    end
end)
