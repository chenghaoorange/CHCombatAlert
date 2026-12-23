-- CHCombatAlert 提醒与收益模块 (v2.5.0)
-- 功能覆盖：
-- 1. 进入/离开战斗 + 接入 C_DamageMeter 的脱战总伤/DPS 战报小结
-- 2. 受控(CC)警告、动作条发光触发 + 全职业经典被动 Buff 触发监控（节能施法/夜幕/炽热连击/漩涡武器等）
-- 3. 长 CD 技能冷却就绪提醒、目标 <=20% 斩杀线提醒、目标击杀反馈、低血量/低蓝量预警
-- 4. 经验、金币、荣誉、声望、技能提升、物品拾取收益提示

local _, ns = ...

local alertFrame = CreateFrame("Frame", "CHCombatAlert_AlertFrame")

local combatStartTime = nil
local lastXP, lastXPMax
local lastMoney
local lowHealthWarned = false
local lowManaWarned = false
local trackedCooldowns = {} -- [spellId] = { start, duration, name, icon }
local lastCCSignature = ""
local lastCCTime = 0
local lastCombatStateText = ""
local lastCombatStateTime = 0

-- 经典全职业核心被动触发 Buff 关键字（中英文双语，UNIT_AURA 新获得时触发金框提示）
local PROC_BUFF_KEYWORDS = {
    "节能施法", "Clearcasting",
    "暗影冥思", "Shadow Trance",
    "炽热连击", "法术连击", "Hot Streak",
    "寒冰指", "Fingers of Frost",
    "飞弹速射", "Missile Barrage",
    "自然赐福", "Nature's Grace",
    "日蚀", "月蚀", "Eclipse",
    "血腥猛击", "Gore",
    "漩涡武器", "Maelstrom Weapon",
    "能量涌动", "Power Surge",
    "血涌", "猛击!", "Blood Surge",
    "猝死", "Sudden Death",
    "剑盾猛攻", "Sword and Board",
    "圣光灌注", "Infusion of Light",
    "战争艺术", "Art of War",
    "圣光涌动", "Surge of Light",
    "荷枪实弹", "Lock and Load",
}

local activeProcAuras = {}   -- 当前挂在身上的触发 Buff
local lastProcFireAt = {}    -- [name] = timestamp 防刷屏冷却
local executeWarnedKey = nil -- 当前已提醒过斩杀线的目标标识
local targetWasAlive = false -- 用于判断当前交战目标是否刚刚被击杀

local function EmitCombatState(text, color, fontScale)
    local now = GetTime()
    if text == lastCombatStateText and (now - lastCombatStateTime) < 0.8 then
        return
    end
    lastCombatStateText = text
    lastCombatStateTime = now
    ns:AddMessage({
        track     = "alerts",
        text      = text,
        color     = color,
        fontScale = fontScale or 0.95,
    })
end

local function AlertEnabled(subKey)
    if not ns.db or not ns.db.enabled then return false end
    local a = ns.db.alert
    if not a or not a.all then return false end
    if subKey == nil then return true end
    return a[subKey] == true
end

local function GainEnabled(subKey)
    if not ns.db or not ns.db.enabled then return false end
    local g = ns.db.gain
    if not g then return false end
    return g[subKey] == true
end

local function IsProcBuffName(name)
    if not name or ns:IsSecret(name) or type(name) ~= "string" then return false end
    for _, kw in ipairs(PROC_BUFF_KEYWORDS) do
        if name:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- 扫描玩家被动触发 Buff（仅在从无到有新获得时提醒一次）
local function CheckPlayerProcAuras()
    if not AlertEnabled("procs") then return end
    local seen = {}
    local now = GetTime()

    for i = 1, 40 do
        local name, icon
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if ok and type(aura) == "table" then
                name = aura.name
                icon = aura.icon
            else
                break
            end
        elseif UnitBuff then
            local bName, bIcon = UnitBuff("player", i)
            if not bName then break end
            name, icon = bName, bIcon
        else
            break
        end

        if name and not ns:IsSecret(name) and IsProcBuffName(name) then
            seen[name] = true
            if not activeProcAuras[name] then
                activeProcAuras[name] = true
                local prevAt = lastProcFireAt[name] or 0
                if (now - prevAt) >= 2.2 then
                    lastProcFireAt[name] = now
                    local safeIcon = (icon and not ns:IsSecret(icon)) and icon or nil
                    ns:AddMessage({
                        track     = "cc",
                        text      = name .. " 触发！",
                        color     = ns.Colors.proc,
                        icon      = safeIcon,
                        isCrit    = true,
                        box       = true,
                        fontScale = 0.96,
                    })
                    if ns.db.alert.procSound then
                        ns:PlayAlertSound("proc")
                    end
                end
            end
        end
    end

    for k in pairs(activeProcAuras) do
        if not seen[k] then
            activeProcAuras[k] = nil
        end
    end
end

-- 兼容不同魔兽版本的法术冷却查询
local function SafeGetSpellCooldown(spellId)
    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, info = pcall(C_Spell.GetSpellCooldown, spellId)
        if ok and type(info) == "table" then
            if ns:IsSecret(info.startTime) or ns:IsSecret(info.duration) then
                return nil, nil
            end
            return info.startTime, info.duration
        end
    elseif GetSpellCooldown then
        local ok, start, duration = pcall(GetSpellCooldown, spellId)
        if ok and not ns:IsSecret(start) and not ns:IsSecret(duration) then
            return start, duration
        end
    end
    return nil, nil
end

-- 记住玩家施放过的法术，用于检测长 CD 技能何时冷却完成
function ns:TrackSpellCooldown(spellId)
    if not AlertEnabled("ready") then return end
    if not spellId or ns:IsSecret(spellId) or type(spellId) ~= "number" then return end
    local minCD = (ns.db.alert.readyMin or 20)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.1, function()
            if not AlertEnabled("ready") then return end
            local start, duration = SafeGetSpellCooldown(spellId)
            if start and duration and start > 0 and duration >= minCD then
                trackedCooldowns[spellId] = {
                    start    = start,
                    duration = duration,
                    name     = ns:GetSpellName(spellId) or ("法术#" .. spellId),
                    icon     = ns:GetSpellIcon(spellId),
                }
            end
        end)
    end
end

local function CheckCooldownsReady()
    if not AlertEnabled("ready") then return end
    local now = GetTime()
    for spellId, info in pairs(trackedCooldowns) do
        local start, duration = SafeGetSpellCooldown(spellId)
        local remaining = (info.start + info.duration) - now
        if remaining <= 0.15 or (start == 0 and duration == 0) then
            trackedCooldowns[spellId] = nil
            ns:AddMessage({
                track     = "alerts",
                text      = info.name .. " 就绪！",
                color     = ns.Colors.ready,
                icon      = info.icon,
                fontScale = 0.94,
                box       = true,
            })
        end
    end
end

-- 受控 (Loss of Control) 检查
local function CheckLossOfControl()
    if not AlertEnabled("cc") then return end
    if not (C_LossOfControl and C_LossOfControl.GetActiveLossOfControlData) then return end

    local ok, data = pcall(C_LossOfControl.GetActiveLossOfControlData, 1)
    if not ok or type(data) ~= "table" then return end

    local label = data.displayText
    if not label or ns:IsSecret(label) or label == "" then
        label = "受到控制"
    end
    local icon = (not ns:IsSecret(data.iconTexture)) and data.iconTexture or nil
    local sig = tostring(label) .. tostring(icon or "")
    local now = GetTime()
    if sig == lastCCSignature and (now - lastCCTime) < 1.2 then
        return
    end
    lastCCSignature = sig
    lastCCTime = now

    ns:AddMessage({
        track     = "cc",
        text      = label .. "！",
        color     = ns.Colors.cc,
        icon      = icon,
        isCrit    = true,
        box       = true,
        fontScale = 1.05,
    })

    if ns.db.alert.ccSound then
        ns:PlayAlertSound("cc")
    end
end

-- 低血量 / 低蓝量检查
local function CheckLowHealth()
    if not AlertEnabled("lowHealth") then return end
    if not (UnitHealth and UnitHealthMax) then return end
    local hp = UnitHealth("player")
    local maxHp = UnitHealthMax("player")
    if ns:IsSecret(hp) or ns:IsSecret(maxHp) then return end
    if not maxHp or maxHp <= 0 then return end

    local pct = (hp / maxHp) * 100
    local thresh = ns.db.alert.lowHealthPct or 30
    if pct > 0 and pct <= thresh and not lowHealthWarned then
        lowHealthWarned = true
        ns:AddMessage({
            track     = "cc",
            text      = string.format("血量过低！(%d%%)", math.floor(pct + 0.5)),
            color     = ns.Colors.lowHealth,
            isCrit    = true,
            box       = true,
            fontScale = 1.02,
        })
        if ns.db.alert.lowHealthSound then
            ns:PlayAlertSound("lowHealth")
        end
    elseif pct > (thresh + 8) then
        lowHealthWarned = false
    end
end

local function CheckLowMana()
    if not AlertEnabled("lowMana") then return end
    if not (UnitPower and UnitPowerMax and UnitPowerType) then return end
    local pType = UnitPowerType("player")
    if ns:IsSecret(pType) or pType ~= 0 then return end
    local mp = UnitPower("player", 0)
    local maxMp = UnitPowerMax("player", 0)
    if ns:IsSecret(mp) or ns:IsSecret(maxMp) then return end
    if not maxMp or maxMp <= 0 then return end

    local pct = (mp / maxMp) * 100
    local thresh = ns.db.alert.lowManaPct or 20
    if pct <= thresh and not lowManaWarned then
        lowManaWarned = true
        ns:AddMessage({
            track     = "alerts",
            text      = string.format("法力过低 (%d%%)", math.floor(pct + 0.5)),
            color     = ns.Colors.lowMana,
            fontScale = 0.90,
        })
    elseif pct > (thresh + 10) then
        lowManaWarned = false
    end
end

-- 目标 <= 20% 斩杀阶段提醒 & 目标击杀反馈（全 Secret 防护）
local function CheckTargetExecuteAndKill(onTargetChanged)
    if not ns.db or not ns.db.enabled then return end
    if not UnitExists then return end
    local okEx, exists = pcall(UnitExists, "target")
    if not okEx or ns:IsSecret(exists) or not exists then
        targetWasAlive = false
        if onTargetChanged then executeWarnedKey = nil end
        return
    end

    local okAtk, canAtk = pcall(UnitCanAttack, "player", "target")
    if not okAtk or ns:IsSecret(canAtk) or not canAtk then
        targetWasAlive = false
        return
    end

    local okDead, isDead = pcall(UnitIsDead, "target")
    if okDead and not ns:IsSecret(isDead) then
        if onTargetChanged then
            targetWasAlive = not isDead
            executeWarnedKey = nil
        elseif targetWasAlive and isDead then
            targetWasAlive = false
            if combatStartTime and AlertEnabled("kills") then
                ns:AddMessage({
                    track     = "outgoing",
                    text      = "★ 击杀！",
                    color     = ns.Colors.kill,
                    fontScale = 0.96,
                    box       = true,
                    xOffset   = 0,
                })
            end
            return
        else
            targetWasAlive = not isDead
        end
    end

    if not combatStartTime or not AlertEnabled("execute") then return end
    if not (UnitHealth and UnitHealthMax) then return end

    local hp = UnitHealth("target")
    local maxHp = UnitHealthMax("target")
    if ns:IsSecret(hp) or ns:IsSecret(maxHp) then return end
    if not maxHp or maxHp <= 0 or not hp or hp <= 0 then return end

    local pct = (hp / maxHp) * 100
    if pct <= 20 then
        local guid = UnitGUID and UnitGUID("target")
        local targetKey = (guid and not ns:IsSecret(guid)) and guid or "CURRENT_TARGET"
        if executeWarnedKey ~= targetKey then
            executeWarnedKey = targetKey
            ns:AddMessage({
                track     = "alerts",
                text      = "★ 斩杀阶段！",
                color     = ns.Colors.execute,
                fontScale = 1.02,
                box       = true,
            })
        end
    end
end

-- 脱战战报小结（接入 C_DamageMeter 总伤与 DPS，自动兼容 Secret Value 渲染）
local function EmitCombatSummary(elapsed)
    if not AlertEnabled("summary") or elapsed < 2.5 then return end

    local total, dps = ns:GetPlayerMeterStats()
    if total ~= nil and dps ~= nil then
        local fmtTotal = ns:FormatNumber(total)
        local fmtDps = ns:FormatNumber(dps)
        if ns:IsSecret(fmtTotal) or ns:IsSecret(fmtDps) then
            local fmtStr = string.format("战斗小结 · %.1f秒 · 总伤 %%s (%%s/s)", elapsed)
            ns:AddMessage({
                track     = "alerts",
                format    = fmtStr,
                args      = { fmtTotal, fmtDps },
                text      = string.format("战斗小结 · %.1f秒", elapsed),
                color     = ns.Colors.summary,
                fontScale = 0.84,
            })
            return
        else
            ns:AddMessage({
                track     = "alerts",
                text      = string.format("战斗小结 · %.1f秒 · 总伤 %s (%s/s)", elapsed, tostring(fmtTotal), tostring(fmtDps)),
                color     = ns.Colors.summary,
                fontScale = 0.84,
            })
            return
        end
    end

    ns:AddMessage({
        track     = "alerts",
        text      = string.format("战斗小结 · %.1f 秒", elapsed),
        color     = ns.Colors.summary,
        fontScale = 0.85,
    })
end

local EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED",
    "PLAYER_TARGET_CHANGED",
    "LOSS_OF_CONTROL_ADDED",
    "LOSS_OF_CONTROL_UPDATE",
    "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW",
    "SPELL_UPDATE_COOLDOWN",
    "UNIT_AURA",
    "UNIT_HEALTH",
    "UNIT_POWER_UPDATE",
    "PLAYER_XP_UPDATE",
    "PLAYER_MONEY",
    "CHAT_MSG_COMBAT_HONOR_GAIN",
    "CHAT_MSG_COMBAT_FACTION_CHANGE",
    "CHAT_MSG_SKILL",
    "CHAT_MSG_LOOT",
}

for _, ev in ipairs(EVENTS) do
    pcall(alertFrame.RegisterEvent, alertFrame, ev)
end

alertFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_ENTERING_WORLD" then
        if UnitXP then lastXP = UnitXP("player") end
        if UnitXPMax then lastXPMax = UnitXPMax("player") end
        if GetMoney then lastMoney = GetMoney() end

    elseif event == "PLAYER_REGEN_DISABLED" then
        combatStartTime = GetTime()
        executeWarnedKey = nil
        CheckTargetExecuteAndKill(true)
        if AlertEnabled("combat") then
            EmitCombatState("+ 进入战斗", ns.Colors.combat, 0.95)
        end

    elseif event == "PLAYER_REGEN_ENABLED" then
        local elapsed = combatStartTime and (GetTime() - combatStartTime) or 0
        combatStartTime = nil
        lowHealthWarned = false
        lowManaWarned = false
        executeWarnedKey = nil
        if AlertEnabled("combat") then
            EmitCombatState("- 离开战斗", ns.Colors.miss, 0.95)
        end
        EmitCombatSummary(elapsed)

    elseif event == "PLAYER_TARGET_CHANGED" then
        CheckTargetExecuteAndKill(true)

    elseif event == "LOSS_OF_CONTROL_ADDED" or event == "LOSS_OF_CONTROL_UPDATE" then
        CheckLossOfControl()

    elseif event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW" then
        if AlertEnabled("procs") and arg1 and not ns:IsSecret(arg1) then
            local name = ns:GetSpellName(arg1) or "技能触发"
            local now = GetTime()
            if (now - (lastProcFireAt[name] or 0)) >= 1.5 then
                lastProcFireAt[name] = now
                local icon = ns:GetSpellIcon(arg1)
                ns:AddMessage({
                    track     = "cc",
                    text      = name .. "！",
                    color     = ns.Colors.proc,
                    icon      = icon,
                    isCrit    = true,
                    box       = true,
                    fontScale = 0.96,
                })
                if ns.db.alert.procSound then
                    ns:PlayAlertSound("proc")
                end
            end
        end

    elseif event == "UNIT_AURA" then
        if arg1 == "player" then
            CheckPlayerProcAuras()
        end

    elseif event == "SPELL_UPDATE_COOLDOWN" then
        CheckCooldownsReady()

    elseif event == "UNIT_HEALTH" then
        if arg1 == "player" then
            CheckLowHealth()
        elseif arg1 == "target" then
            CheckTargetExecuteAndKill(false)
        end

    elseif event == "UNIT_POWER_UPDATE" then
        if arg1 == "player" then
            CheckLowMana()
        end

    elseif event == "PLAYER_XP_UPDATE" then
        if UnitXP and UnitXPMax then
            local xp = UnitXP("player")
            local xpMax = UnitXPMax("player")
            if lastXP and lastXPMax and not ns:IsSecret(xp) and not ns:IsSecret(lastXP) then
                local gained = (xp >= lastXP) and (xp - lastXP) or ((lastXPMax - lastXP) + xp)
                if gained > 0 and GainEnabled("xp") then
                    ns:AddMessage({
                        track     = "gain",
                        prefix    = "+",
                        text      = ns:FormatNumber(gained) .. " 经验",
                        color     = ns.Colors.gainXP,
                        fontScale = 0.95,
                    })
                end
            end
            lastXP = xp
            lastXPMax = xpMax
        end

    elseif event == "PLAYER_MONEY" then
        if GetMoney then
            local money = GetMoney()
            if lastMoney and not ns:IsSecret(money) and not ns:IsSecret(lastMoney) then
                local diff = money - lastMoney
                if diff > 0 and GainEnabled("money") then
                    ns:AddMessage({
                        track     = "gain",
                        prefix    = "+",
                        text      = ns:FormatMoney(diff),
                        color     = ns.Colors.gainMoney,
                        fontScale = 0.95,
                    })
                end
            end
            lastMoney = money
        end

    elseif event == "CHAT_MSG_COMBAT_HONOR_GAIN" then
        if GainEnabled("honor") and arg1 and not ns:IsSecret(arg1) then
            local short = tostring(arg1):gsub("%.", "")
            ns:AddMessage({
                track     = "gain",
                text      = short,
                color     = ns.Colors.gainHonor,
                fontScale = 0.88,
            })
        end

    elseif event == "CHAT_MSG_COMBAT_FACTION_CHANGE" then
        if GainEnabled("rep") and arg1 and not ns:IsSecret(arg1) then
            local short = tostring(arg1):gsub("%.", "")
            ns:AddMessage({
                track     = "gain",
                text      = short,
                color     = ns.Colors.gainRep,
                fontScale = 0.86,
            })
        end

    elseif event == "CHAT_MSG_SKILL" then
        if GainEnabled("skill") and arg1 and not ns:IsSecret(arg1) then
            local short = tostring(arg1):gsub("%.", "")
            ns:AddMessage({
                track     = "gain",
                text      = short,
                color     = ns.Colors.gainSkill,
                fontScale = 0.88,
            })
        end

    elseif event == "CHAT_MSG_LOOT" then
        if GainEnabled("loot") and arg1 and not ns:IsSecret(arg1) then
            local link = tostring(arg1):match("(|c%x+|Hitem:.-|h.-|h|r)")
            if link then
                ns:AddMessage({
                    track     = "gain",
                    prefix    = "+",
                    text      = link,
                    color     = ns.Colors.gainLoot,
                    fontScale = 0.88,
                })
            end
        end
    end
end)
