-- CHCombatAlert 暴雪原生浮动战斗文字替换模块
-- 参考 ForeverCombatText 的 Blizzard.lua，自动关闭并可随时无损恢复暴雪原生战斗文字

local _, ns = ...

-- WoW Forever (16001) 及经典/正式服通用 CVar 列表（补齐所有可能漏出无图标黄字/绿字的伤害与治疗 CVar）
local TARGET_CVARS = {
    "enableFloatingCombatText",
    "floatingCombatTextCombatDamage_v2",
    "floatingCombatTextCombatLogPeriodicSpells_v2",
    "floatingCombatTextPetMeleeDamage_v2",
    "floatingCombatTextPetSpellDamage_v2",
    "floatingCombatTextCombatHealing_v2",
    "floatingCombatTextCombatHealingAbsorbTarget_v2",
    "floatingCombatTextCombatHealingAbsorbSelf_v2",
    -- 兼容旧版客户端不带 _v2 的名称
    "floatingCombatTextCombatDamage",
    "floatingCombatTextCombatLogPeriodicSpells",
    "floatingCombatTextPetMeleeDamage",
    "floatingCombatTextPetSpellDamage",
    "floatingCombatTextCombatHealing",
    "floatingCombatTextCombatHealingAbsorbTarget",
    "floatingCombatTextCombatHealingAbsorbSelf",
    "floatingCombatTextSpellMechanics",
    "floatingCombatTextSpellMechanicsOther",
    "floatingCombatTextCombatState",
    "floatingCombatTextReactives",
    "floatingCombatTextDodgeParryMiss",
    "floatingCombatTextCombatDamageAllSpells",
    "floatingCombatTextLowManaHealth",
    "floatingCombatTextEnergyGains",
    "floatingCombatTextHonorGains",
    "floatingCombatTextRepChanges",
    "floatingCombatTextComboPoints",
    "floatingCombatTextAuras",
}

local waiting = false
local waitFrame = CreateFrame("Frame", "CHCombatAlert_BlizzardFrame")

local function GetCVarValue(name)
    if C_CVar and C_CVar.GetCVar then
        return C_CVar.GetCVar(name)
    elseif GetCVar then
        return GetCVar(name)
    end
    return nil
end

local function SetCVarValue(name, val)
    if C_CVar and C_CVar.SetCVar then
        local ok = pcall(C_CVar.SetCVar, name, val)
        return ok
    elseif SetCVar then
        local ok = pcall(SetCVar, name, val)
        return ok
    end
    return false
end

local function QueueForOutOfCombat()
    if waiting then return end
    waiting = true
    waitFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
end

-- 应用暴雪浮动战斗文字设置
-- replace = true: 关闭暴雪原生文字（并保存原值）
-- replace = false: 恢复用户原有的暴雪原生文字设置
function ns:ApplyBlizzardSCT(silent)
    if not ns.db then return end
    if InCombatLockdown and InCombatLockdown() then
        QueueForOutOfCombat()
        if not silent then
            ns:Print("战斗中无法修改暴雪浮动战斗文字设置，脱战后将自动生效。")
        end
        return
    end

    ns.db.blizzardSaved = ns.db.blizzardSaved or {}
    local shouldHide = (ns.db.enabled ~= false) and (ns.db.replaceBlizzard == true)
    local changed = 0

    for _, name in ipairs(TARGET_CVARS) do
        local cur = GetCVarValue(name)
        if cur ~= nil then
            if shouldHide then
                if cur ~= "0" then
                    if ns.db.blizzardSaved[name] == nil then
                        ns.db.blizzardSaved[name] = cur
                    end
                    if SetCVarValue(name, "0") then
                        changed = changed + 1
                    end
                end
            else
                local saved = ns.db.blizzardSaved[name]
                if saved ~= nil and saved ~= cur then
                    if SetCVarValue(name, saved) then
                        changed = changed + 1
                    end
                    ns.db.blizzardSaved[name] = nil
                end
            end
        end
    end

    if not silent and changed > 0 then
        if shouldHide then
            ns:Print("已自动关闭暴雪原生浮动战斗文字。")
        else
            ns:Print("已恢复暴雪原生浮动战斗文字。")
        end
    end
end

waitFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
waitFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_REGEN_ENABLED" then
        waiting = false
        self:UnregisterEvent("PLAYER_REGEN_ENABLED")
        ns:ApplyBlizzardSCT(true)
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- 延迟 1 秒二次确认关闭暴雪原生战斗文字，防止整合包/其他插件在登录后把它改回 1
        if C_Timer and C_Timer.After then
            C_Timer.After(1.0, function()
                if ns.ApplyBlizzardSCT then
                    ns:ApplyBlizzardSCT(true)
                end
            end)
        end
    end
end)
