# 更新日志 (Changelog)

## v2.10.1 (2027-01-01)

### 修复连击点数因职业判定截断未显示
- **修复（[ComboPoints.lua](file:///E:/aiwow/CHCombatAlert/ComboPoints.lua)）**：
  - 修复 `UnitClass and UnitClass("player") or nil, nil` 多返回值被 Lua 截断导致 `classToken` 为 `nil`、整个模块未注册事件的 bug；
  - 新增注册经典服原生 `UNIT_COMBO_POINTS` 事件双保险；
  - 右侧锚点间距由 `10px` 调整为 `28px`，避开怪物血条右侧的等级圆框。

## v2.10.0 (2027-01-01)

### 新增：盗贼 / 德鲁伊猎豹形态目标血条旁连击点数
- **新增（[ComboPoints.lua](file:///E:/aiwow/CHCombatAlert/ComboPoints.lua)）**：
  - 仅对 **盗贼** 与 **德鲁伊猎豹形态** 激活（切回熊/人/旅行形态自动隐藏，其他职业零开销）；
  - 纯事件驱动（零常驻 `OnUpdate`），直连当前敌对目标血条 `healthBar` 右侧显眼处；
  - 5 颗渐亮高对比度能量点（金黄 → 炽橙 → 5 星满星赤红）+ 右侧大号数字（满星放大高亮），无 `Backdrop` 方框，100% 遵守 Secret Value 沙箱安全规范。
- **配置（[Config.lua](file:///E:/aiwow/CHCombatAlert/Config.lua)、[Options.lua](file:///E:/aiwow/CHCombatAlert/Options.lua)）**：新增 **`血条旁连击点数(贼/猫)`** 开关（默认开启）。

## v2.9.35 (2026-12-31)

### 修复恶魔耐力 / 邪甲术等回血被误标为生命虹吸图标
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 将 **`恶魔耐力`、`邪甲术`、`魔甲术`** 补齐进 `HOT_KEYWORDS` 与 `GetHoTTickInterval`，优先显示真实 Buff 图标；
  - 收紧 `PickActiveLeechIcon` 同帧校验：非引导吸血期间，必须刚刚（`≤ 0.25s`）触发过吸血 DoT 伤害（`ST.lastLeechDamageAt`）才允许贴上生命虹吸图标，杜绝被动回血错配。

## v2.9.34 (2026-12-31)

### 调大非主要目标（副目标 AoE）字体大小
- **优化（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：将副目标伤害缩放由 `0.72x / 0.64x` 提升至 **`0.90x / 0.86x`**（约比主目标小一号字体，如 `42px → 38px`、`46px → 41px`），图标比例由 `0.88x` 同步提升至 `0.94x`，并更新设置面板实时预览舞台，AoE 群伤更清晰大气。

## v2.9.33 (2026-12-31)

### 微调暴击数字停留时间
- **优化（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：收紧暴击延长幅度为仅比普通数字稍晚一点消失（普通暴击 `×1.08`，`sticky` 暴击 `×1.12`，淡出起点 `0.69`），保留清晰可读感的同时更加轻盈干脆；「最后一击」停留与标签保持不变。

## v2.9.32 (2026-12-31)

### 暴击停留时间微延 + 击杀【最后一击】延长停留与标签提示
- **优化（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：
  - 所有暴击风格统一延长停留时间（普通暴击 `×1.20`，`sticky` 暴击 `×1.28`），并延后淡出起点至 `0.72`；
  - 新增 `ns:PromoteItemToKillingBlow(item)` 与对象池复用的 `item.killTag` 无框金黄色文字层（零触摸 Secret Value），可将击杀那一击延长停留至约 `×1.45`（且至少再停留 `1.65s`），淡出起点延至 `0.78`，并在伤害数字正上方显示醒目的 **`最后一击`**。
- **联动（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 注册原生 `PARTY_KILL` 事件（非 CLEU）并在 `UNIT_COMBAT` 结算目标死亡时兜底，精准识别玩家本人或宠物完成的最后一击并触发热升级，不抢队友击杀。

## v2.9.31 (2026-12-31)

### 修复奴役恶魔 / 宠物引导 AoE（火焰之雨等）伤害漏显
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 此前仅监听了 `unit == "pet"` 的单次 `UNIT_SPELLCAST_SUCCEEDED`（且命中 1 次即清空 `ST.lastPetSpellId`），未监听宠物引导通道，导致奴役恶魔（如厄运之槌 **荒野吸魔者**）施放 **火焰之雨 / 地狱烈焰 / 暴风雪** 时只有首跳或完全漏显；
  - 新增 `ST.beginPetChannelState` 独立宠物引导/群体广播通道（三入口：`CHANNEL_START`、`SUCCEEDED` 互补、`OnUnitCombat` 内 `0.25s` 节流的 `UnitChannelInfo("pet")` 实时兜底），按法术系别与单目标冷却放行宠物全部多目标引导伤害，并与玩家自身引导完全隔离互不顶掉。

## v2.9.30 (2026-12-31)

### 修复术士【末日灾祸 / 厄运诅咒】伤害不显示
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 修复 `EnsureTargetDotsMap` 外层容器 `knownDotTargets[guid].expiresAt` 固定为 `34.0s` 导致 **末日灾祸 / 厄运诅咒** 还未等到 `60s` 触发就被提前回收的 bug，现同步保活 `70.0s`；
  - 修复 `GetBaseTickPeriod` 未识别 `末日 / 厄运 / Doom` 导致其按普通 `3.0s` DoT 周期错误提前抢占暗影槽位的问题，现独立配置固定 `60.0s` 周期（`firstDelay=45.0s`, `tickPeriod=55.0s`, `duration=70.0s`）。

## v2.9.29 (2026-12-30)

### 彻底根治地狱烈焰及全部引导类 AoE 漏显问题
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 将 `IsHelpfulOrPassiveOnly` 移到已知引导/DoT 白名单之后，彻底防止 **地狱烈焰 / 神圣新星** 等带自身或治疗标记的群体伤害技能被误判成无伤害；
  - `GuessSpellSchool` 补齐 `"焰"` 与 `"Hellfire"` 映射到火焰系 (`4`)；
  - 新增统一 `ST.beginChannelState` 三入口激活机制：`UNIT_SPELLCAST_CHANNEL_START`（已知 AoE 引导免疫 `IsSelfTargetedNonAoECast` / `IsHelpfulOrPassiveOnly` 误拦）、`UNIT_SPELLCAST_SUCCEEDED` 互补激活、以及 `OnUnitCombat` 内 `0.20s` 节流的 `UnitChannelInfo("player")` 实时兜底，确保 **地狱烈焰 / 火焰之雨 / 暴风雪 / 飓风 / 精神灼烧 / 乱射** 在任何目标状态下均全姓名板正常显示伤害。

## v2.9.28 (2026-12-30)

### 修复引导类 AoE 副目标伤害不显示（火焰之雨 / 暴风雪 / 飓风等）
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 此前 `UNIT_SPELLCAST_CHANNEL_START` 仅在当前主目标 `target` 上注册了引导槽位，导致 **火焰之雨 / 暴风雪 / 飓风 / 地狱烈焰 / 精神灼烧 / 乱射** 等引导类 AoE 只能显示 1 只主目标的伤害，其余副目标全部漏显；
  - 新增 `ST.isChannelingAoE` + `ST.channelSchool` + `ST.channelAoEUnits` 全姓名板引导 AoE 广播通道，严格按法术系别与单目标节拍冷却放行所有受击怪物的引导跳字，且在未选中目标/选着自己放地面 AoE 时同样正常显示。

## v2.9.27 (2026-12-30)

### 紧急修复：移除战斗中受限距离 API，恢复副本近战伤害正常显示
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 移除 `v2.9.26` 引入的 `CheckInteractDistance("target", 3)`（现代客户端战斗/副本环境下会误返回 `false` 导致平砍全部被拦截）以及跨形态误报 `false` 的 `IsSpellInRange(6807)` 检测；
  - 改为仅采信 `6603` 自动攻击距离的明确 `false/0` 返回值；在组队且距离未知、目标未打自己时，仅要求客户端当前点亮 `IsCurrentSpell(6603)` 自动攻击框——既不误杀正常近战伤害，又防止残留 `isAutoAttacking` 误弹远处队友平砍。

## v2.9.26 (2026-12-28)

### 修复远程/站远未平砍时误弹出队友平砍伤害
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 加固 `IsPlayerMeleeSwingActive` 多重近战距离硬校验：在 `6603` 自动攻击判定之外，新增 `CheckInteractDistance("target", 3)`（~9.9 码）与本职业真实近战技能距离校验；
  - 修复 `C_Spell.IsSpellInRange(6603, "target")` 返回 `nil` 时被误判为“在近战范围内”的问题；
  - 组队/团本中若全部距离 API 未能明确确认在近战范围内且目标并未在打自己，则保守拦截，彻底杜绝站在 20 码外把团本队友物理伤害误显示成 `[平砍剑]`。

## v2.9.25 (2026-12-28)

### 修复组队战斗中免疫提示图标错配与双连弹
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 新增 **物理直伤命中互斥**：当某技能（如熊 T【槌击】）在 `1.50s` 内刚刚正常造成过伤害，禁止后续不明 `IMMUNE` 事件再借用该技能图标；
  - 新增 **组队 Secret 系别防张冠李戴**：组队/团本中遇到 `damageType` 为 Secret 未知的 `IMMUNE` 时，不再强行贴上玩家自己的物理主直伤技能图标（避免队友技能被免疫时误显示成 `[槌击] 免疫！`）；
  - 将同目标/同技能 `IMMUNE` 去重窗口由 `1.15s`/`1.25s` 延长至 `2.00s`，杜绝双连弹刷屏。

## v2.9.24 (2026-12-28)

### 全部 4 种轨迹风格 + 副目标 AoE 统一升级为蝴蝶双翼绝对镜像对称
- **优化（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：无论玩家选择 **`fountain`（喷泉弧线）/ `split`（左右分流）/ `burst`（烟花散射）/ `classic`（经典直上）** 哪一种轨迹，以及 **副目标 AoE**，现全部统一采用 **左翼 `RIGHT`（数字 `[图标]`） ↔ 右翼 `LEFT`（`[图标]` 数字）** 严格交替对称排版，并各自保留独特弧度与爆发节奏，任何模式下对称轴均 100% 居中钉死在怪物血条正中央！

## v2.9.23 (2026-12-28)

### 蝴蝶双翼绝对镜像排版：零虚宽、零估算误差、100% 轴对称
- **彻底解决左翼 `0` 与右翼 `220` 间距不对称及虚宽空洞（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：
  - **左翼 (`RIGHT @ -14px`)**：图标最右缘钉死在 `-14px`，数字右对齐紧贴图标**左侧**（如 `0 [槌击]`）；
  - **右翼 (`LEFT @ +14px`)**：图标最左缘钉死在 `+14px`，数字左对齐紧贴图标**右侧**（如 `[撕咬] 220`）；
  - 100% 遵守 Secret Value 沙箱规范（绝无控件反向锚定到含秘密值的 `FontString`），彻底摆脱数字位数和宽度估算误差，双翼图标如蝴蝶般精准对称在怪物血条正中央！

## v2.9.22 (2026-12-28)

### 修复 `[图标]` 与数字间的空洞，收紧镜像对称间距至黄金 `±14px`
- **修复图标与数字隔开过大（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：`LayoutItem` 此前让 `item.text` 保持 `SetJustifyH("CENTER")`，导致 1 位/短数字（如 `0`）与左侧图标之间出现明显空洞；现改为带图标时左对齐紧贴 `iconBorder` 右侧 `gap`，图标与数字严丝合缝。
- **收紧对称间距（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：`gapFromCenter` 从 `38` 收紧至 **`14`**、`arcAmp` 收紧至 **`8~12`**，左右对称中心保持钉死在怪物血条正中央，同时不再拉得过宽。

## v2.9.21 (2026-12-28)

### 彻底重构喷泉对称算法：`RIGHT @ -38px` ↔ `LEFT @ +38px` 绝对镜像对称
- **根因**：此前虽然交替了左右通道，但 `item` 使用 `CENTER` 对齐且内含左偏的 `[图标][数字]` 结构，受 Secret 数字宽度估算误差影响，左侧 `0` 与右侧 `315` 的视觉中心依然不对称。
- **终极修复（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：
  - 左槽使用 **`RIGHT` 对齐钉死在 `x = -38px`**，整块向左延伸并向左划弧；
  - 右槽使用 **`LEFT` 对齐钉死在 `x = +38px`**，整块向右延伸并向右划弧；
  - 彻底摆脱数字位数、字号大小与估算宽度影响，中间留出笔直对称的 `76px` 走廊，正对怪物血条正中央！

## v2.9.20 (2026-12-28)

### 彻底移除 `spawnBase` 跨缩放锚点，让伤害 100% 以怪物血条正中央为对称轴
- **实锤根因**：`item.spawnBase`（父级 `UIParent`, `scale=0.71`）与 `plateFrame`（父级 `WorldFrame`, `scale=1.0`）存在跨缩放锚定偏差，导致即使切换至 `healthBar` 且开启严格左右交替，整个对称轴仍被整体拉偏约 `100~150px` 到怪物左侧！
- **修复（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：彻底移除 `spawnBase` 中间层，所有飘字直接锚定到 `plateFrame.UnitFrame.healthBar` 的 `"TOP"`（高大 BOSS 仍由已精确归一化的 `ceilingHolder` 封顶），`x = 0` 数学上 100% 钉死在怪物血条正中央，左 `-52`、右 `+52` 绝对对称！

## v2.9.19 (2026-12-28)

### 修复姓名板锚点整体偏左：直连真实血条 `UnitFrame.healthBar` 中心
- **根因**：此前伤害直接锚定在姓名板外层容器 `plateFrame` 上；在无限服 (`16001`) 姓名板布局下，外层容器水平中心比实际可见血条偏左约 `70px`，导致左右交替始终偏在怪物血条左边。
- **修复（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：优先锚定至真正居中可见的 **`plateFrame.UnitFrame.healthBar`**（次选 `HealthBarsContainer` / `UnitFrame`，兜底 `plateFrame`），并同步收敛交替间距为 **`±52 / ±92`**，让“左一个、右一个”精准围绕怪物血条正中央对称绽放！

## v2.9.18 (2026-12-28)

### 输出伤害改为全类型严格“左一个、右一个”交替喷泉分布
- **优化（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：此前 `CRIT_LANES` 与 `OUTGOING_LANES` 默认优先从中心 `0` 槽位弹出，视觉上容易扎堆偏左。现将暴击、直伤、平砍与 DoT **统一接入 `fountainSideToggle`**，严格按 **左 (`-58/-102`) ↔ 右 (`+58/+102`)** 交替向外划出对称弧线，真正实现“左一个、右一个”均衡饱满的视觉体验！

## v2.9.17 (2026-12-28)

### 修正 Secret 伤害居中偏左并实现严格左右对称平均分布
- **修正 Secret Value 数字宽度估算偏大导致视觉整体偏左（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：将 `ApplyItemText` 对加密伤害数字的估算宽度从 `4.5` 字符收紧为更贴合真实数字的 `2.8`，消除左侧图标被虚宽推左的视觉偏差。
- **喷泉轨道改为严格左右对称 + 左右交替分布（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：`OUTGOING_LANES = { 0, 56, -56, 108, -108 }`、`CRIT_LANES = { 0, 56, -56 }`，持续流/平砍（`isStream`）引入 `fountainSideToggle` 严格左右交替弹出，告别伤害一直挤在怪物血条左边。

## v2.9.16 (2026-12-28)

### 彻底移除导致暴击图标及首位数字被切掉（如 `07`）的 `zeroBar/clipFrame` 裁剪层
- **实锤根因**：用户验证 `enableFloatingCombatText = 0` 与 `floatingCombatTextCombatDamage_v2 = 0` 后，截图正上方仍出现被从左垂直切掉图标与首位数字的金色暴击数字 **`07`**（原为 `x07`）。真凶正是 `zeroBar` (`StatusBar`) + `clipFrame` (`SetClipsChildren`) 在暴击 `SetScale` 弹性缩放动画中裁掉了左侧图标及部分数字！
- **修复（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：彻底移除 `zeroBar` 与 `clipFrame`，恢复 `iconBorder`、`icon`、`text` 直接挂载在 `item` 上原生无裁剪渲染，100% 保证每一发暴击与普通伤害的图标及完整数字锐利显示！

## v2.9.15 (2026-12-28)

### 视觉布局升级：伤害通道居中偏右 + 特殊效果文字统一移至右侧 + 强化暴雪原版关闭
- **特殊效果文字统一放在右侧（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua) / [Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：
  - 玩家自身特殊效果（`< 躲闪 >` / `< 未命中 >` / `< 招架 >` / `< 格挡 >` / `< 吸收 >` / `< 抵抗 >`）统一移至角色右侧空白区（左对齐），彻底不再压住左侧头像框与中间技能监控图标；
  - 对敌特殊效果（`未命中！` / `抵抗！` / `免疫！` / `躲闪` / `招架` / `格挡`）统一放在怪物血条右侧（左对齐），不遮挡中心伤害数字。
- **修正输出伤害整体偏左问题（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：
  - 微调 `OUTGOING_LANES` / `CRIT_LANES` / `STREAM_LANES` 通道中心向右平衡，伤害数字均匀分布在怪物血条正上方黄金视觉中心。
- **强化关闭暴雪原生浮动战斗文字（[Blizzard.lua](file:///E:/aiwow/CHCombatAlert/Blizzard.lua)）**：
  - 补全 `DodgeParryMiss`、`CombatDamageAllSpells`、`Auras` 等 CVar，并在 `PLAYER_ENTERING_WORLD` 后延迟 `1.0s` 二次确认关闭，防止整合包/其他插件登录后重新打开导致无图标黄字漏出。

## v2.9.14 (2026-12-27)

### 彻底关闭暴雪漏网无图标黄字/双份治疗 & 根治 `[重击] 免疫！` 双连弹
- **补全暴雪原生浮动战斗文字隐藏 CVar（[Blizzard.lua](file:///E:/aiwow/CHCombatAlert/Blizzard.lua)）**：
  - 截图中 `404` / `18` / `853`（无图标、无边框、暗黄色）及头像左侧重叠的双份 `1,101` 治疗数字系暴雪原生浮动战斗文字漏关；现已补全 `_v2` 与旧版治疗吸收、法术机制、战斗状态及响应式文字 CVar。
- **根治 `[重击] 免疫！` 双连弹（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 将 `outgoing` 的 `IMMUNE` 去重窗口延长至 `1.15s`，并新增 `ST.lastWordSpellId` 技能级 `1.25s` 去重保护（不增加任何 upvalue，保持 `37/60`），防止同一技能（如 `重击` 1 分钟 CD）因客户端双发或子效果镜像而连弹两次 `[重击] 免疫！`。

## v2.9.13 (2026-12-27)

### 彻底修复伤害数字偶尔不带图标（空白/透明贴图）的问题
- **根因**：
  1. `Config.lua` 的 `ns:GetSpellIcon()` 未清洗 `0`、`""`、`false` 或 `Secret Value` 返回值（Lua 中 `0` 与 `""` 均为真值，导致 `or icon` 兜底失效，传入 `SetTexture` 后画出空白透明无图标数字）；
  2. `Engine.lua` 的 `hasIcon` 仅判断 `opts.icon ~= nil`；
  3. `CombatLog.lua` 的 `SOLO_FALLBACK` 单人零漏显兜底此前传了 `icon = nil`。
- **修复**：
  - 新增 `ns:IsValidIcon(tex)`（[Config.lua](file:///E:/aiwow/CHCombatAlert/Config.lua)），`GetSpellIcon` 与 `Engine.lua` 均严格校验合法正整数纹理 ID 或非空路径；
  - `CombatLog.lua` 的 `SOLO_FALLBACK` 与 `outgoing` 终极兜底统一回退为合法默认攻击图标，确保每笔打怪伤害都清晰带图标（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua) / [Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）。

## v2.9.12 (2026-12-27)

### 恢复并加固硬件级 `StatusBar + SetClipsChildren` 零值裁剪门，彻底消灭 `[槌击] 0`
- **复盘**：`v2.9.7` 误以为 `zeroBar/clipFrame` 导致伤害全无而将其移除；后于 `v2.9.9` 实锤真正导致伤害全无的是 `CombatLog.lua` 突破 Lua 5.1 的 `60 upvalue` 上限。移除裁剪门后，无限服服务端上报的底层为 `0` 的 Secret Value 空伤害（如 `[槌击] 0`）重新显现。
- **修复（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：重新启用并加固为固定 `360x140` 居中 `StatusBar` 硬件零值裁剪门，当无减免后缀的 Secret Value 底层为 `0` 时填充宽度为 `0px`，在 GPU 层彻底隐身；`>= 1` 满宽无损显示。

## v2.9.11 (2026-12-27)

### 上调默认字号预设：均衡 `42px` / 大字 `46px`
- **均衡 (`balanced`) 预设**：字号从 `36px` 上调至 **`42px`**，行距同步调为 **`50`**；默认 `fontSize` 同步为 `42`。
- **大字 (`large`) 预设**：字号从 `42px` 上调至 **`46px`**，行距同步调为 **`55`**。
- **`DB_VERSION` 升至 `24`**：老用户升级后若当前使用均衡/大字预设将自动平滑更新至新字号（保留已自定义的轨道坐标与整体缩放倍率）。

## v2.9.10 (2026-12-27)

### 修复熊T【槌击】排队等待挥刀期间被空 `0` 伤害提前抢占弹出 `[槌击] 0`
- **根因**：此前 `PollQueuedNextMeleeSpell` 在 `IsCurrentSpell(槌击)` 仍点亮黄框（尚未挥刀）时就提前开启了 `3.60s` 的消费窗；等待挥刀期间副本中一旦出现任何物理空 `0` 伤害事件，就会立刻抢走槌击图标弹出 `[槌击] 0`。
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：新增 `ST.queuedNextMeleeLit` 状态锁——黄框仍点亮时只锁定不消费；仅当 `IsCurrentSpell` 从 `true` 熄灭为 `false`（真正挥刀结算那一帧）时才开放 `0.14s` 消费窗接住真实槌击伤害（`upvalue` 仍保持 `37/60`）。

## v2.9.9 (2026-12-27)

### 彻底根治 `CombatLog.lua` 触发 Lua 5.1 60 个 `upvalue` 上限导致整个战斗模块无法加载的致命 Bug
- **根因（通过游戏内 `CombatLogFrame: false` 实锤定位）**：
  - `v2.9.0` ~ `v2.9.5` 持续为 `CombatLog.lua` 新增功能状态后，`OnUnitCombat` 函数引用的外部 `local` 变量（upvalue）达到 **63 个**，突破了 WoW Lua 5.1 虚拟机 **`limit is 60`** 的硬性编译上限。
  - 导致整个 `CombatLog.lua` 在客户端加载阶段直接编译失败（`CHCombatAlert_CombatLogFrame == nil`），所有打怪伤害、DoT、平砍与 `/chct debug` 日志均无法触发（而独立在 `Engine.lua` 中的 `/chct test` 演示正常）。
- **彻底根治（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 将 27 个战斗运行时状态变量统一收拢进模块级状态表 `local ST = { ... }`，`OnUnitCombat` 的 upvalue 数量从 **63 暴降至 37**（预留 23 个安全余量），`eventFrame:OnEvent` 从 **50 降至 30**。
  - 新增全仓 **Lua 5.1 硬性静态门禁检查**（顶层 `local <= 180`，单函数 `upvalue <= 50`），永久杜绝此类真机编译上限故障。

## v2.9.8 (2026-12-27)

### 加固跨单位去重 Secret 比较并增强诊断可见性
- **修复潜在 Secret Value 比较异常（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：`lastTargetHitDmgType == damageType` 跨单位镜像去重前增加 `ns:IsSecret` 安全判定，且仅保存非 Secret 的 `damageType`。
- **增强 `/chct debug` 诊断覆盖（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：对 `UNIT_COMBAT` 增加异常捕获打印 `[CHCT-ERR]`，并输出 `RAW_CAST_OK` 与 Secret 参数提示，便于一键定位真机过滤/事件异常。

## v2.9.7 (2026-12-27)

### 紧急修复：彻底解决所有伤害数字与受击数字被隐身不显示的问题
- **根因**：`v2.9.1` 引入的 `zeroBar` (`StatusBar`) + `clipFrame` (`SetClipsChildren`) 硬件裁剪门在无限服 (`16001`) 真机副本战斗中，对所有带 `rawAmount` 的 Secret Value 伤害（输出与自身受击）错误产生了 `0px` 裁剪宽度，导致所有伤害数字与图标被整块裁空隐形，只剩下绕过裁剪门的 `未命中` 文字可见。
- **修复（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：彻底移除 `zeroBar` / `clipFrame` 裁剪层，恢复 `iconBorder`、`icon`、`text` 直接挂载在 `item` 上渲染，确保 **100% 每一笔输出与受击伤害立刻恢复正常高清显示**（`v2.9.1` 的 `CURRENT_SPELL_CAST_CHANGED` 实时槌击排队锁定与同帧热升级、以及 `v2.9.6` 的零闭包性能优化全部保留）。

## v2.9.6 (2026-12-27)

### 团本性能优化：零闭包渲染循环、按职业裁剪轮询与光环节流
- **`Engine.lua` 渲染热路径零闭包 / 零临时表池化（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：
  - 将 `OnUpdate` 中每帧创建的 `pcall(function() ... end)`、`table.sort(function() ... end)` 与 `frameStates` 子表全部改为模块级复用池（`reusableFrameStates` / `frameStatePool`）和命名局部函数，大幅降低 144Hz 团本高并发跳字时的 Lua GC 抖动。
- **按职业精准裁剪 `IsCurrentSpell` 排队轮询（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 德鲁伊仅扫槌击、战士仅扫英勇/顺劈、猎人仅扫猛禽；术士/法师/牧师等法系及无此类技能的职业直接 **0 循环秒退**，不再每次 `UNIT_COMBAT` 空扫 29 个技能 ID。
- **`UNIT_AURA` 同帧 `0.06s` 合并节流（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua) / [Alerts.lua](file:///E:/aiwow/CHCombatAlert/Alerts.lua)）**：
  - `ScanPlayerHoTs` 与 `CheckPlayerProcAuras` 增加轻量同帧合并节流，避免团本多 Buff 同帧变化时重复全表扫描。
- **战斗信息流窗口隐藏时零后台开销（[Feed.lua](file:///E:/aiwow/CHCombatAlert/Feed.lua)）**：
  - `AddFeedEntry` 在信息流窗口未打开时跳过 `date()`、`string.format`、`RGBToHex` 与历史表数组搬移，仅在窗口打开时全量记录刷新。

## v2.9.5 (2026-12-27)

### 方案 A 落地：智能单人零漏显 + 被动反伤光环识别 + AoE 副目标异常提示
- **智能单人零漏显兜底（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 当玩家**未组队/团队**、处于**战斗中**且**目标正在攻击自己或宠物**时，任何未被主动技能/DoT/平砍匹配的真实伤害（如饰品特效、武器触发、无限服自定义新技能、额外攻击）自动兜底放行显示（不再因 `noAction / slotCooling` 漏显）；
  - 组队/团本或野外有陌生人抢同一只怪时，依然严格执行过滤保护，绝不混入路人/队友伤害。
- **被动反伤与护盾光环精准识别（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 缓存扫描 `荆棘术 / 闪电之盾 / 惩罚光环 / 火焰之盾 / 献祭光环 / 冰甲术 / 霜甲术 / 熔岩护甲 / 盾刺` 等反伤增益光环；玩家受到打击后的 `0.35s` 内收到对应属性系别反伤时，自动贴出该光环的**真实图标**显示（组队与团本同样生效）。
- **补全 AoE 副目标异常文字提示（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 在群体技能波次内或单人独占战斗中，副目标血条上的 `未命中！ / 抵抗！ / 免疫！` 也能正常显示，且不干扰/不误消费主目标的单体技能队列。

## v2.9.4 (2026-12-27)

### 代码体检加固与性能/内存优化
- **脱战自动清理过期追踪缓存（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：在 `PLAYER_REGEN_ENABLED` 脱战时主动清理已过期的 `knownDotTargets`、`recentSentTargets` 与 `burstHitUnits`，避免长时间副本/刷怪后内存累积和无意义全表遍历。
- **加固全模块光环安全遍历（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua) / [Alerts.lua](file:///E:/aiwow/CHCombatAlert/Alerts.lua)）**：`ScanPlayerHoTs`、`MatchActiveMeleeProcIcon`、`UnitHasAppliedSpellDebuff`、`CheckPlayerProcAuras` 改为仅在 `GetAuraDataByIndex` 真实返回 `nil` 时结束扫描，单条光环偶发异常不会提前中断导致漏检。
- **补齐斩杀音效开关与逻辑（[Config.lua](file:///E:/aiwow/CHCombatAlert/Config.lua) / [Alerts.lua](file:///E:/aiwow/CHCombatAlert/Alerts.lua)）**：补齐 `alert.executeSound` 配置项（默认 `false` 不打扰）并在触发斩杀阶段时接入 `ns:PlayAlertSound("execute")`；精简 `EmitCombatSummary` 重复判断。
- **加固小地图按钮拖动防空保护（[Minimap.lua](file:///E:/aiwow/CHCombatAlert/Minimap.lua)）**：增加 `GetCenter / GetCursorPosition / GetEffectiveScale` 的 `nil` 与 `Secret` 防护，防止其他插件临时重锚定 `Minimap` 报错。
- **优化零值裁剪门布局开销（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：引入 `item._zeroClipActive` 状态标记，消除非 Secret 普通条目出生与回收时不必要的 `ClearAllPoints / SetPoint` 重排。

## v2.9.3 (2026-12-27)

### 修复熊T【重击 (Bash)】已打晕怪物仍弹出“[重击] 未命中！”的问题
- **根因**：`v2.9.2` 的 `UnitHasAppliedSpellDebuff` 仅覆盖了 `IMMUNE / RESIST`，未覆盖 `MISS`；当 `重击` 已成功挂上昏迷 Debuff 后，紧随其后的平砍未命中或子效果/队友物理未命中仍会误贴上 `[重击] 未命中！`。
- **修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - 将 `MISS` 纳入非 DoT 控制技能的已生效 Debuff 核验：当 `lastAnySpellCastId`（如 `重击`）已经在目标身上挂上光环时，立即清空不再误贴技能图标；若为本人平砍未命中则回退为无技能图标的纯 `未命中！`，若为子效果或队友未命中则直接静默过滤。
  - 限定仅对非 DoT/引导技能启用该抑制，避免影响已有 DoT 覆盖刷新时的真实未命中/抵抗提示。

## v2.9.2 (2026-12-27)

### 修复熊T【重击 (Bash)】已打晕怪物却仍弹出“免疫！”的问题
- **双重根因定位**：
  1. **魔兽底层双子效果机制**：德鲁伊 `重击 (Bash)` 在底层同时包含**子效果 1（昏迷 Stun）**与**子效果 2（打断施法 Interrupt Cast）**。对副本中“吃昏迷但免疫打断”的怪物释放重击时，怪物会被成功拍晕，但服务端会针对第 2 个打断子效果同帧返回一条 `IMMUNE`。
  2. **插件物理系别通配与窗口偏宽**：此前 `GuessSpellSchool` 对 `重击` 等物理技能返回 `nil`（通配任意魔法系别），且 `lastAnySpellCastId` 保留了给远程弹道准备的 `1.20s` 窗口，导致拍晕怪后 1.2 秒内队友打在怪身上的冰霜/暗影/自然等魔法免疫被误贴上 `[重击] 免疫！`。
- **四重精准修复（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  - **目标光环生效核验（`UnitHasAppliedSpellDebuff`）**：触发 `IMMUNE / RESIST` 时若检测到目标身上已经成功挂上了同名/同 ID 的减益（如怪物已被 `重击` 拍晕），自动静默过滤次级子效果产生的冗余 `免疫！`；对真正免疫昏迷的 BOSS 则正常醒目弹出 `[重击] 免疫！`。
  - **补全 `GuessSpellSchool` 全职业物理系别 (`1`)**：彻底阻断物理技能认领队友的魔法免疫。
  - **动态弹道匹配窗口（`GetSpellMissMatchWindow`）**：无飞行弹道的近战/即时技能从 `1.20s` 收紧至 `0.28s`（远程飞行弹道保持 `1.25s`）。
  - **收紧普通平砍免疫认领条件**：普通平砍仅认领明确物理系 (`damageType == 1`) 动作且绝不认领 `RESIST`，防止加密系别下误放行队友魔法免疫。

## v2.9.1 (2026-12-27)

### 彻底根治熊T `[槌击] 0` 幽灵伤害与真槌击误贴平砍图标 Bug
- **根因定位**：
  1. **On-Next-Swing 技能同帧时序倒置**：`槌击 / 英勇打击 / 顺劈斩 / 猛禽一击` 在按键排队时触发的是 `CURRENT_SPELL_CAST_CHANGED`（点亮 `IsCurrentSpell`），而 `UNIT_SPELLCAST_SUCCEEDED` 直到**挥刀命中的那一帧**才触发，且在网络包中经常**晚于同帧的 `UNIT_COMBAT`（如 `399`）到达**。导致真槌击 `399` 先被当成普通平砍贴上了剑图标，而同帧后到的 `SUCCEEDED` 却把已挥完的“幽灵槌击”塞入队列挂留 3.2 秒，随后吸走了场上的 `0` 伤害空事件弹出 `[槌击] 0`。
  2. **`LuaCurveObject:Evaluate` 沙箱限制**：在 WoW Forever (`16001`) 战斗受限环境中，`curve:Evaluate(secretAmount)` 不接受 Secret Number 输入（`pcall` 失败回退为 `alpha = 1`），导致此前的 0 值曲线未能隐藏 Secret `0`。
- **双重根治方案**：
  - **实时排队锁定 + 同帧热回填升级（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：新增监听 `CURRENT_SPELL_CAST_CHANGED` 与 `IsCurrentSpell` 实时锁定排队中的 `槌击 / 英勇打击 / 顺劈斩 / 猛禽一击`；即使 `UNIT_COMBAT` 早于 `SUCCEEDED` 到达也能直接贴上 `[槌击]` 图标（或通过 `UpgradeItemToDirectSkill` 将数毫秒前刚发出的平砍瞬间热升级为 `[槌击]`），并彻底拦截事后幽灵入队。
  - **C++ 硬件级 `StatusBar + SetClipsChildren` 零值裁剪门（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：采用经 `16001` 真机验证的原生 `StatusBar(0..1):SetValue(secretAmount)` + `SetClipsChildren(true)` 硬件裁剪容器，当 Secret Value 底层为 `0`（且无吸收/格挡后缀）时裁剪宽度为 `0px`，在 GPU 层 100% 物理裁空隐藏任何 `0` 伤害与图标；`>= 1` 的伤害 100% 满宽无损显示。

## v2.9.0 (2026-12-27)

### 深度防漏显/错显重构 & GPU 丝滑缩放视觉引擎 3.0
- **修复 6 大实战伤害漏显与锚点错位隐患（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：
  1. **修复近战职业（非抗怪/打背/双持）平砍与近战躲闪/招架漏显示**：移除魔兽客户端不存在的伪事件 `PLAYER_SWING`，改用原生 `PLAYER_ENTER_COMBAT` / `PLAYER_LEAVE_COMBAT` + `IsCurrentSpell(6603)` + `UnitAttackSpeed` 主副手攻速配额器；既 100% 显示猫德/盗贼/狂暴战/惩戒骑自身平砍与近战躲闪/招架，又在熊T正面抗怪时通过攻速冷却精准过滤近战队友白字刷屏（`槌击/英勇打击` 命中同步推进主手冷却）。
  2. **修复双持双段技能第 2 段伤害被吞**：`毁伤 / 风暴打击 / 旋风斩 / 奇美拉射击 / 湮没 / 冰霜打击` 等多段直伤赋予双段快速配额，主副手两段伤害完整显示。
  3. **新增近战伴生触发附伤支持（`0.15s` 同帧门）**：精准识别并显示圣骑士**圣印神圣附伤**（自动匹配身上激活的圣印图标）、萨满**火舌/冰封/风怒武器附伤**、盗贼**速效/致伤药膏自然伤害**。
  4. **新增天赋自动刷新 DoT 联动续期**：术士 `暗影箭/鬼影缠身/折磨/吸取生命` 自动续期 `腐蚀术`、暗牧 `精神鞭笞/震爆` 续期 `暗言术：痛`、猎人 `奇美拉` 续期 `毒蛇钉刺`、猫德 `凶猛撕咬` 续期 `割裂`、萨满 `熔岩爆裂` 续期 `烈焰震击`，彻底解决 BOSS 战 34 秒后永久腐蚀术等断跳漏显。
  5. **支持 `@mouseover` / `@focus` 鼠标指向宏多目标挂 DoT** & **宠物近战平砍节拍配额显示**。
  6. **修复主目标 `"target"` 事件漏传姓名板锚点**：`unitTarget == "target"` 现统一传递 `plateUnit = "target"`，彻底消除伤害数字在“怪物血条上方”与“屏幕固定中心”之间随机乱跳的现象。
- **视觉渲染美学 3.0 升级（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua) / [Config.lua](file:///E:/aiwow/CHCombatAlert/Config.lua)）**：
  - **GPU `SetScale` 连续浮点弹簧缩放**：出生时按峰值清晰度一次性完成字体光栅化，飞行全程由 GPU 矩阵连续缩放并自动补偿局部锚点坐标，彻底消除 `SetFont` 整数像素台阶跳动，144Hz 丝滑且大幅降低团本 CPU 开销。
  - **图标本系微光暗边 & 暴击同步高光闪烁**：普通技能图标外框融入本系属性微光，暴击时图标边框与文字同步触发亮白金高光脉冲后沉淀为属性亮边。
  - **减免后缀色阶微排版 & 护盾 `0 (吸收)` 保留**：`(格挡 42)` / `(抵抗)` / `(吸收)` 自动采用柔和浅银灰尾注突出核心伤害数字；`C_CurveUtil` `0` 值隐身仅作用于无减免后缀的纯空 `0` 事件，完整保留护盾完全吸收反馈。
  - **高通透奇幻色板精调 + `1.35px` 立体浮雕阴影 + 指数阻尼柔和防追尾托举**。

## v2.8.12 (2026-12-26)

### 全仓 8 模块全面健康审计与加固
- **修复下一次近战替换技能（`槌击 / 英勇打击 / 顺劈斩`）未限定物理伤害**：在 `TryConsumeDirectSpell` 中新增 `nextMeleeMismatch` 校验，排队期间即使队友打出魔法伤害也绝不会误抢 `槌击` 图标（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）。
- **加固战斗信息流（`Feed.lua`）战报与秘密值渲染**：支持 `opts.format` + `opts.args` 完整记录脱战总伤与 DPS 战报，并对 `SetFormattedText` 增加 `pcall` 安全保护（[Feed.lua](file:///E:/aiwow/CHCombatAlert/Feed.lua)）。
- **全仓静态健康校验通过**：8 个 `.lua` 模块全部实现 **0 语法错误、0 前向引用、0 未初始化字体 `SetText`、0 违规 Secret Value 比较**。

## v2.8.11 (2026-12-26)

### 彻底隐藏 Secret Value `0` 伤害（解决熊T经常弹出 `[槌击] 0`）
- **原因**：WoW Forever (`16001`) 战斗中 `UNIT_COMBAT` 的 `amount` 为加密 Secret Value（无法在 Lua 中判断是否 `== 0`）；当熊T `槌击` 等下一次近战技能排队时，遇到未命中/吸收/空事件上报的 `0` 数值会直接弹出 `[槌击] 0`，并提前抢走图标导致紧接着的真实伤害降级成平砍剑图标。
- **修复**：
  - **接入 WoW 12.x 官方 `C_CurveUtil` 原生 Step 曲线（[Engine.lua](file:///E:/aiwow/CHCombatAlert/Engine.lua)）**：在 C++ 渲染层直接对 `amount == 0` 的 Secret Value 输出 `alpha = 0`（连同图标一起隐身，`amount >= 1` 正常显示），100% 合规零报错。
  - **延长下一次近战替换技能排队窗口（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）**：`槌击 / 英勇打击 / 顺劈斩` 独立使用 `3.20s` 匹配窗口，适配慢速武器挥击节奏。

## v2.8.10 (2026-12-26)

### 修复副本内队友触发的“免疫！/未命中！”被误判为自己并乱贴技能图标的 Bug
- **根因**：此前 `lastAnySpellCastId` 在 `2.0s` 窗口内触发 `IMMUNE / MISS / RESIST` 后既未消费清空、也未校验 `damageType` 属性系别，且物理平砍 `hasOwnSwing` 会无条件放行魔法免疫，导致副本中队友连续打出的 `免疫！` / `未命中！` 全被误当成自己并硬贴上上一个按的技能图标。
- **修复**（[CombatLog.lua](file:///E:/aiwow/CHCombatAlert/CombatLog.lua)）：
  - **一次性消费 + 收紧窗口至 `1.20s`**：每次触发 `MISS / RESIST / IMMUNE / EVADE / REFLECT` 匹配后立即清空 `lastAnySpellCastId` 并移除对应在途直伤队列项，绝不连续吞入队友后续事件。
  - **严格按 `damageType` 属性系别匹配**：魔法免疫/抵抗不再被物理平砍 `hasOwnSwing` 误放行；平砍触发的未命中/物理免疫不再乱贴法术技能图标；法术系别明确冲突时直接拦截丢弃。

## v2.8.9 (2026-12-26)

### 伤害文字合并显示格挡/部分抵抗具体数值 & 受击伤害按属性系别变色
- **被打伤害（`incoming`）支持按伤害属性类型自动变换颜色**：
  - 开启法术系别配色时，自身受到的魔法伤害自动显示对应属性色（神圣浅金、火焰亮橙、自然翠绿、冰霜冰蓝、暗影星云紫、奥术幻粉紫），物理受击保持警示绯红并保留 `-` 前缀与 `OUTLINE` 锐利描边。
- **伤害文字合并显示被格挡 / 部分抵抗 / 吸收具体数值（兼容 Secret Value）**：
  - **玩家自身受击**：部分格挡、部分抵抗、部分吸收不再与数字拆开各飘各的，而是同一行清晰显示为 `-123 (格挡 35)`（无面板格挡值时为 `-123 (格挡)`）、`-123 (抵抗)`、`-123 (吸收)`，并通过 `SetFormattedText` 原生兼容战斗秘密值（完全格挡/完全抵抗且非秘密值 0 时仍简洁显示 `< 格挡 >` / `< 抵抗 >`）。
  - **对敌输出伤害**：攻击怪物时发生格挡/部分抵抗/部分吸收，同样直接在数字后附加 `(格挡)` / `(抵抗)` / `(吸收)` 后缀显示。

## v2.8.8 (2026-12-26)

### 全面审计修复全职业技能分类误判、系别错配与子串误杀
- **彻底修复宽泛黑名单子串误杀真实伤害技能**：
  - 将 `狂暴`、`疾跑`、`闪避`、`潜行`、`冲锋`、`拦截`、`援护`、`浩劫` 等 28 个无伤短词迁移至 **精确全名表 `EXACT_NON_DAMAGE_NAMES`**，杜绝子串误杀其他含这些字的真伤害技能。
  - **修复狂暴战头号主力伤害技能 `嗜血` 被误杀**：移除子串黑名单中的 `嗜血`（与萨满嗜血 Buff 同名），改由原生友善标记 + 官方说明语义自动精确区分“战士伤害嗜血 vs 萨满增益嗜血”。
  - 移除 `盾击`、`拳击`、`横扫攻击`、`灼热图腾`、`迅捷`、`毒药`、`光环` 等存在误杀风险的词条；移除 `TRAVEL_SPELL_KEYWORDS` 中冲突的 `震荡射击`。
- **修复法术系别推测（`GuessSpellSchool`）重大误判**：
  - **修复德鲁伊 `星火术` 被 `"火"` 字错判为火焰系 (`4`)**，现精准识别为 **奥术 (`64`)**。
  - **修复圣骑士 `愤怒之锤` 被 `"愤怒"` 错判为自然系 (`8`)**，补齐 `驱邪术`、`审判`、`神圣震击`、`神圣风暴` 为 **神圣 (`2`)**。
  - 将 `暗影烈焰`、`阳炎术` 等混合或跨版本浮动系别技能设为通配 `nil`，防止因系别偏差丢弃真实伤害。
- **修复“主动造成伤害 + 附带增伤效果”复合句被误抛**：在 `InspectSpellDamageProfile` 中若同一分句明确包含“造成...伤害 / 武器伤害”，优先判定为真实伤害技能。

## v2.8.7 (2026-12-25)

### 紧急修复 `v2.8.0` 语义过滤器误杀 DoT 导致部分 DoT 不跳字的 Bug & 收紧飘字距离
- **彻底修复 `InspectSpellDamageProfile` 误杀已知 DoT（如 `腐蚀术`、`痛苦灾祸`）的问题**：
  - 根因：`v2.8.0` 新增的技能说明文本语义过滤器把**所有技能**都拿去抠中文句式与修饰词，导致说明中包含“伤害随时间增加/提高”或分句换行不同的 DoT 被误判为 `hasDamage = false` 并永久缓存跳过，连 DoT 槽位都没注册。
  - 修复：**改为“已知真伤害 DoT / 引导技能 100% 优先放行，仅对未知技能做说明语义过滤”**，既保证所有术士/牧师/德鲁伊等职业 DoT 稳稳跳出，又继续 100% 拦截无伤害诅咒、饰品、咆哮、坐骑与未知辅助技能。
- **收紧伤害数字飘出距离，紧贴怪物血条更聚拢清晰**：
  - 横向通道收敛为 `OUTGOING_LANES = { 0, -42, 42, -82, 82 }`、`STREAM_LANES = { -82, -29, 29, 82 }` 并温和限制大字号缩放系数（上限 `1.16x`），大幅收紧外抛弧线幅度。
  - 主目标姓名板起始偏移从 `34px` 收紧至 **`24px`**（副目标 `18px`）；飘字上升高度收紧至紧凑 **`114px`** / 均衡 **`126px`** / 大字 **`138px`**（`DB_VERSION = 23` 自动平滑收敛）。

## v2.8.6 (2026-12-25)

### 新增“最高弹出位置”智能封顶保护（彻底解决高大 BOSS 血条贴顶导致飘字飞出屏幕）
- **修复 `WorldFrame` (姓名板 768p) 与 `UIParent` (UI 缩放 1080p+) 跨缩放坐标系换算偏差**：
  - 统一乘以各自的 `GetEffectiveScale()` 计算真实物理屏幕归一化高度比例 `0.0 ~ 1.0`。
  - 当敌对目标血条高度超过设定的 **【最高弹出位置】**（默认 **`62%` 屏幕高度**，可在 `45% ~ 85%` 自由调节）时，不再从血条上方弹出，而是统一从设定的最高弹出位置线（水平自动对齐该目标）正常向上弹出并完整展示五通道防重叠动画！
- **C++ 硬件级高净空隐形钳制基座（`spawnBase`）双保险**：
  - 配备高度等于屏幕顶部保留净空且开启 `SetClampedToScreen(true)` 的隐形基座与条目屏幕边界保护，即使在受限战斗中姓名板坐标为 Secret Value 或飞行中途压低视角，C++ 渲染层也会自动将弹出起点按在最高弹出位置线以下，绝不切字或飞出屏幕。
- **支持设置面板滑块调节 + 解锁轨道可视化拖动标尺线**：
  - `/chct` 第一页新增 **“最高弹出位置 (45%~85% 屏高)”** 与 **“飘字上升高度”** 滑块；点击“解锁拖动轨道”时屏幕同步显示金色【最高弹出位置上限】横线，支持直接上下拖动、滚轮 1% 微调或右键重置。

## v2.8.5 (2026-12-25)

### 新增“★ 整体大小缩放”总进度条（50% ~ 200% 一键等比缩放）
- **设置面板顶部新增【★ 整体大小缩放】总滑块**（紧邻右上角实时动态预览窗）：
  - 支持 **`50% ~ 200%`（`0.50x ~ 2.00x`）** 无级拉大拉小，实时显示当前百分比与等效 `px` 字号。
  - **全要素黄金等比联动**：拖动一根总进度条即可同步等比缩放**所有文字字号、法术图标尺寸、行间防重叠留白、横向五通道宽度、滚动漂移高度与姓名板起始高度**。
  - **实时动态预览即拉即变**：拖动总滑块时，右侧预览窗中正在飘动的数字与图标当场实时丝滑放大/缩小，所见即所得；同时支持命令 `/chct scale 120` 快捷调节。

## v2.8.4 (2026-12-25)

### 字号饱满度明显升级 & `/reload` 实时生效状态提示
- **消除小步微调体感不明显的问题，大幅提升各层级饱满度（`DB_VERSION = 22` 自动迁移）**：
  - **均衡（默认）**：`fontSize = 36`（`lineSpacing = 43`, `scrollHeight = 178`）。
  - **大字**：`fontSize = 42`（`lineSpacing = 50`, `scrollHeight = 198`）。
  - **紧凑**：`fontSize = 30`（`lineSpacing = 36`, `scrollHeight = 156`）。
  - **提升持续技能与普攻字号系数**：引导技能从 `0.88x` 提升至 `0.94x`，周期 DoT 从 `0.84x` 提升至 `0.90x`，平砍从 `0.75x` 提升至 `0.80x`，肉眼观感明显变大且主次依然分明。
- **扩展设置面板滑块上限 & 加载状态回显**：基础字号滑块上限扩至 `56 px`（行间距扩至 `64 px`）；登录或 `/reload` 后聊天框直接打印当前生效版本号、预设名称与实际 `px` 字号，一眼确认更新生效。

## v2.8.3 (2026-12-25)

### 字号整体再扩大 2 号
- **三档预设与默认字号统一上调 +2 px（`DB_VERSION = 21` 自动平滑迁移）**：
  - **均衡（默认）**：`fontSize` 从 `32` 扩大至 **`34`**（`lineSpacing = 41`, `scrollHeight = 172`）。
  - **紧凑**：`fontSize` 从 `27` 扩大至 **`29`**（`lineSpacing = 35`, `scrollHeight = 152`）。
  - **大字**：`fontSize` 从 `37` 扩大至 **`39`**（`lineSpacing = 47`, `scrollHeight = 192`）。
- 五通道水平间距自动随 `34 / 32` 比例同步撑宽，保持 60FPS 高并发 0 帧重叠。

## v2.8.2 (2026-12-25)

### 极简无框视觉升级：彻底移除所有浮动文字外框
- **全面移除所有浮动战斗文字与提醒上的矩形画框（`Backdrop`）**：
  - 彻底解决中文/动态缩放/Secret 战报文字宽度超出外框（“框照不全”）的穿模问题，战斗画面通透极简。
  - **无框高辨识度排版**：玩家自身受击闪避/免伤状态改用清爽战术尖括弧（如 `< 躲闪 >`、`< 未命中 >`、`< 吸收 >`）+ 专属防御配色 + `OUTLINE` 锐利描边，一眼区分自身防御状态且不遮挡技能监控。
  - 远程未命中/抵抗（`[技能图标] 抵抗！`）、被动 Buff 触发、技能就绪、斩杀阶段与首领战报统一采用纯净无框 `OUTLINE` 锐利文字 + 图标高亮展示。
  - 优化设置面板右上角“实时预览”小窗自适应缩放比例，确保 `32px/37px` 预设下预览文字完整居中不被边缘裁切。

## v2.8.1 (2026-12-25)

### 尺寸预设梯度上调：原“大字”升级为默认“均衡”
- **整体上调三档预设字号梯度（`DB_VERSION = 20` 自动平滑迁移）**：
  - **均衡（默认）**：升级为原“大字”参数（`fontSize = 32`, `critScale = 1.50`, `iconScale = 0.88`, `lineSpacing = 39`, `scrollHeight = 166`），远程视角下饱满醒目且主次层次清晰。
  - **紧凑**：顺延上调至 `fontSize = 27`（`critScale = 1.45`, `iconScale = 0.85`）。
  - **大字**：顺延上调至 `fontSize = 37`（`critScale = 1.55`, `iconScale = 0.90`），适配 2K/4K 大屏远距视角。
- **宽翼五通道间距随字号动态比例缩放**：`PickLeastCrowdedLane` 与 `GetExtraLineGap` 自动按当前 `fontSize / 32` 比例伸缩通道间距与呼吸留白，确保 32px/37px 大字号下同样保持 100% 零重叠。

## v2.8.0 (2026-12-25)

### 视觉美学与空间防重叠引擎 2.0 全面重构 & 四重无伤害技能过滤引擎
- **四重联防“无伤害技能零误弹”引擎（彻底解决不带伤害技能出现在伤害弹出里的 Bug）**：
  - **分句级官方技能说明语义鉴别器（`InspectSpellDamageProfile`，带永久缓存）**：通过 `C_Spell.GetSpellDescription` / 隐藏 `GameTooltip` 自动解析技能说明，精准剥离“伤害提高/伤害降低/吸收伤害/受到伤害可能打断/反伤光环”等非主动施害修饰分句，自动识破并拦截全职业无伤害诅咒、咆哮、精灵之火、破甲、冲锋、饰品爆发、药水、种族天赋、坐骑及宠物嘲讽（如虚空行者嘲讽“折磨”），同时自动区分“纯周期 DoT”与“直伤+DoT”。
  - **自施法目标瞬秒拦截 & 原生友善/被动校验**：记录 `UNIT_SPELLCAST_SENT` 目标名与 `IsHelpfulSpell` / `IsPassiveSpell` 标记，凡对玩家自身释放的增益/护盾/饰品/消耗品一律拒绝进入伤害队列。
  - **全职业无伤害黑名单扩充 + 抵抗/未命中即刻出队**：扩充 `诅咒增幅`、`防护暗影结界`、`吸取法力`、`精灵之火`、`挫志咆哮`、各类圣印、图腾、推进器等百余词条；修复在途直伤法术发生未命中/抵抗/免疫时未从队列移除导致 0.5s 后借用其他伤害假弹的漏洞。
- **消除四重连乘尺寸失控，建立“五级黄金视觉金字塔”**：
  - 移除 `outgoing` 轨道 `1.15x` 与主目标 `1.18x` 隐藏连乘放大器，回归诚实像素基准（默认均衡 `fontSize = 27`, `critScale = 1.45`, `iconScale = 0.85`）。
  - **暴击图标尺寸解耦**：暴击数字放大至 `~39px`（配入场亮白高光脉冲），但图标克制封顶在 `~25px` 精致比例（不再膨胀为 80px 巨型方块遮挡画面）。
  - **五级清晰层次**：L1 暴击 (`1.45x`) > L2 主动直伤 (`1.00x`) > L3 引导跳字 (`0.88x`) > L4 周期 DoT (`0.84x`) > L5 普通攻击 (`0.75x`) / 副目标 AoE (`0.72x`)。
- **双阶段零重叠物理引擎（宽翼五通道分流 + 出生级联推开 + `OnUpdate` 实时帧间防追尾）**：
  - 修复主目标 `nameplate1` 误入副目标窄缝的缺陷，主目标 100% 启用宽翼五通道空间：暴击/直伤优先抢占正上方 C 位（`0, ±48`），持续 DoT / 引导 / 平砍分流至四翼宽距通道（`-96, -34, +34, +96`，相邻间距大于条目宽度，横向天然零交叉）。
  - 主目标姓名板起始高度提升至 `34px`（越过血条上方 Debuff 倒计时行）；`alerts` 状态与脱战 DPS 战报上移至天际线 `Y = 238` 并改为 `42px` 短程微浮 HUD，彻底告别战报横穿怪物头顶伤害数字。
  - 新增 `GetVisualCenterX` 右对齐真实几何中心换算、联动设置面板 `lineSpacing` 滑块，并在 `OnUpdate` 每帧执行实时丝滑防追尾排斥（慢速微浮 `sticky` 暴击与连续 DoT 全程零追尾、零重影）。
- **吸血回血真实图标匹配 & 现代高通透奇幻调色板**：`吸取生命` / `生命虹吸` / `噬灵瘟疫` 回血自动匹配真实暗影吸血图标（告别违和的默认绿叶图标）；提亮暗影紫等系别在深色地表下的通透度，`DB_VERSION = 19` 老存档自动平滑迁移。

## v2.7.5 (2026-12-25)

### 紧急根治修复：移除未初始化字体的 `glowText` 导致 `ReleaseItem` 抛错卡死滚动的 Bug
- **真正根因**：`AcquireItem` 创建的辅助 `glowText` 在非暴击条目上未调用过 `SetFont`；当第一条非暴击文字播放完毕进入 `ReleaseItem` 调用 `glowText:SetText("")` 时，魔兽引擎每帧抛出 `FontString:SetText(): Font not set` 错误，中断了 `table.remove` 导致所有文字卡在原地叠加！
- **修复**：
  - 彻底回归最稳健的**单 `FontString` 架构**（彻底删除 `glowText` 辅助控件，并对 `item.text` 预初始化默认字体）；
  - 暴击效果采用 `1.60x` 大字号 + 高光笔芯微提亮 + 高饱和同属性色柔光 `Shadow`（零背景框、零重影、零报错）；
  - `ReleaseItem` 回收路径同样包裹 `pcall`，确保 `table.remove` 100% 必执行。
- 同步 `Config.lua` 内 `ns.version` 为 `2.7.5`。

## v2.7.4 (2026-12-25)

### 紧急修复：`v2.7.3` 暴击发光锚定 Secret Region 导致报错与伤害重叠
- **根因**：WoW Forever (`16001`) 中装有 Secret Value 的 `FontString` (`item.text`) 属于受保护 Region，不能作为其他控件 `SetPoint` 的相对锚点；`v2.7.3` 将 `glowText` 锚定到了 `item.text` 上，导致暴击缩放时 `OnUpdate` 抛错中断、后续伤害停在原地重叠。
- **修复**：
  - `glowText` 与右侧模式下的 `iconBorder` 全部改为直接锚定到非 Secret 的父容器 `item` 或 `iconBorder` 上，彻底消除 Secret Anchor 违规。
  - `OnUpdate` 新增单条目异常安全隔离保护（`pcall` + 自动回收），确保任何极端情况都不会卡死动画循环。
- 同步 `Config.lua` 内 `ns.version` 为 `2.7.4`。

## v2.7.3 (2026-12-25)

### 暴击纯字形自发光升级（彻底移除半透明背景框 + 放大暴击字号）
- **彻底移除半透明矩形光晕贴图（`textGlow` / `iconGlow`）**：暴击数字和图标周围不再有任何半透明方框背景，画面干净通透。
- **全新纯字形四象限柔和自发光（`glowText`）**：使用底层无描边同文字形 + 多象限同色柔光阴影叠加，100% 顺着数字笔画边缘散发原属性色辉光（无黑边、无矩形框），并同步支持 Secret Value 实时战斗数字。
- **默认暴击放大倍率提升至 `1.60x`**（原 `1.42x`，紧凑 `1.45x` / 大字 `1.70x`，`DB_VERSION = 18` 平滑迁移生效），暴击弹出更震撼醒目。
- 同步 `Config.lua` 内 `ns.version` 为 `2.7.3`。

## v2.7.2 (2026-12-25)

### 暴击配色细节优化
- **普通攻击/物理暴击改为金黄色，属性攻击暴击保持原属性色不变**：
  - 无属性普通物理攻击（`damageType == 1` 及宠物攻击）暴击时，变为醒目的金黄色（`ns.Colors.crit`）并带金色发光光晕，打击感更强。
  - 带元素/魔法属性的攻击（`damageType > 1`：暗影、火焰、冰霜、自然、奥术、神圣）开启法术系别配色时，暴击保持各自原属性颜色不变，叠加同属性色发光光晕。
- **同步升级设置面板实时预览与实景演示**：预览小窗与测试演示同步展示“普通攻击金黄暴击 + 属性法术原色发光暴击”。
- 同步 `Config.lua` 内 `ns.version` 为 `2.7.2`。

## v2.7.1 (2026-12-25)

### 多同系 DoT 图标精准对号入座 & 受击 `-0` 修复
- **彻底解决“腐蚀术/折磨的 355 暴击被张冠李戴贴上生命虹吸图标”的问题**：
  - **PLL 锁相环相位时钟匹配**：基于每个 DoT 真实物理跳字周期（`basePeriod * hasteMult`）与上次真实命中点，精准计算本次伤害到达时刻与各技能预期网格点的相位偏差 `phaseErr`，严丝合缝匹配真实跳字的那一个技能。
  - **生命虹吸/吸取生命同帧回血双生联动**：实时联动玩家自身的非直接施法 `HEAL` 事件（`lastSelfLeechHealTime`），伴随回血的那一跳精准锁定 `生命虹吸`；玩家不满血且无回血时自动降低虹吸匹配权重。
  - **暴击防误贴生命虹吸**：收到暴击跳字（`isCrit == true`）时，优先匹配可暴击槽位（如 `腐蚀术` / `折磨` / `无常`，并赋予 `0.30s` 急速波动提前容差），杜绝高额暴击误贴生命虹吸图标。
- **修复玩家受击完全吸收时弹出红色 `-0` 的 Bug**：当 `flag == "ABSORB" / "RESIST"` 且 `amount` 为 Secret Value（`0`）时，优先弹出醒目的 `吸收` / `抵抗` 徽章，不再误显示 `-0`。
- 同步 `Config.lua` 内 `ns.version` 为 `2.7.1`。

## v2.7.0 (2026-12-25)

### 核心引擎重构：每技能独立跳字槽位调度器（彻底解决引导技能与多 DoT 并发显示）
- **根除“读折磨时只显示折磨、所有 DoT 不显示”及“多 DoT 相近跳字被节流误吞（如 `0.40<0.80`）”**：
  - 废除旧版一刀切固定 `minInterval` 节流与 `isChannelHit` 分支遗漏 `ownDebuffCount/debuffDotIcon` 导致死锁在引导图标的缺陷。
  - 全新设计 **每技能独立跳字槽位调度器（Per-Spell Tick Quota Scheduler）**：怪身上的每一个 DoT（腐蚀术、痛苦灾祸、生命虹吸、献祭等）与读条引导技能（折磨、吸取生命、精神鞭笞等）都拥有各自独立的 `nextReadyAt` 冷却槽位，并动态接入玩家实时法术急速（`UnitSpellHaste`）。
  - **防饿死公平调度**：引导折磨与多个 DoT 并存时，低频 DoT 享有防饿死优先权，所有真实跳字（哪怕同帧 `0.00s` 或间隔 `0.15s~0.40s` 连续到达）均能 100% 独立跳出并展示各自真实的法术图标，同时在 40 人团本集火下严格按各槽位周期配额限流，绝不疯跳！
- **引导技能精准生命周期管理**：
  - 引导技能（`折磨` 等）不再在 `UNIT_SPELLCAST_SUCCEEDED` 误入直伤队列，也不再残留 34 秒污染后续图标；`CHANNEL_STOP` 触发时保留 `0.18s` 尾跳宽限期（接住 6/6 最后一跳）后立即销毁引导槽位。
- **直伤飞行队列（`pendingDirectSpells`）与多技能防顶掉**：
  - 支持最多 3 个飞行中直伤法术排队（如 `暗影箭`/`烧尽` 飞行中接瞬发技能不再互相覆盖），补全 `烧尽`、`混乱之箭`、`霜火之箭` 等弹道保护，并从 `DOT_KEYWORDS` 剔除 `暗影灼烧` 等纯瞬发直伤。
- **切目标无缝恢复与排版防重叠**：
  - `activeTargetDots` 与 `knownDotTargets[guid].dots` 共享同一表引用，切换目标再切回时无缝恢复剩余 DoT 槽位；`Engine.lua` 横向碰撞间距 `spacingX` 提升至 `108px`，多跳并发弹出更清晰不叠字。
- 同步 `Config.lua` 内 `ns.version` 为 `2.7.0`。

## v2.6.9 (2026-12-25)

### 彻底封堵路人毒药 / 异系伤害泄漏！
- **根因（通过 `/chct debug` 实锤定位）**：WoW Forever (`16001`) 的 `C_UnitAuras` 在部分环境下会泄漏其他玩家的 Debuff（截图里 `debuff=true, known=false, dt=8, icon=132204` 将路人盗贼的致命毒药 `199` 误放了出来）。
- **彻底不再依赖不可靠的 `C_UnitAuras`**：DoT 判定与图标严格只信任服务器 `UNIT_SPELLCAST_SUCCEEDED` / `CHANNEL_START` 确认的本人记录（`knownDotTargets` / `activeTargetDots` / `isChannelHit`）。
- **新增 `knownSchools` 本人 DoT 法术系别过滤**：只放行与本人已施加 DoT 相同属性系别的跳字（例如术士只上了暗影 DoT `dt=32`，路人盗贼毒药 `dt=8`、法师冰箭 `dt=16`、战士平砍 `dt=1` 全部拦截）。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.9`。

## v2.6.8 (2026-12-25)

### 视觉升级：暴击保留属性伤害原色 + 属性同色发光光晕
- **暴击不再强制替换字体颜色**：开启法术系别配色时，暴击伤害保持原属性色（暗影紫、火焰橙、冰霜蓝、自然绿、神圣金、奥术粉紫、物理白），一眼区分暴击属于哪个系别。
- **新增暴击同色发光光晕特效**：暴击数字与图标均叠加暴雪原生 `ADD` 混合模式柔光光晕（`textGlow` + `iconGlow`）、同色亮边框与同色微光阴影，无需额外 `FontString`，100% 兼容 Secret Value。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.8`。

## v2.6.7 (2026-12-25)

### 致命 Bug 根治：修复 `SafeUnitCheck` 作用域顺序导致 DoT 记录全部中断！
- **根因（通过 `/chct debug` 实锤 `tDot=0 gDot=0` 定位）**：`local function SafeUnitCheck` 原先定义在 `CombatLog.lua` 第 835 行，而 `RecordDoTSpell` 在第 549 行就调用了它；在 Lua 5.1 中导致每次施放 DoT 都在该行抛出 `attempt to call global 'SafeUnitCheck' (a nil value)`，`activeTargetDots` 与 `knownDotTargets` 从未写入成功过！
- **修复**：将 `local function SafeUnitCheck` 移至文件顶部（`SafeGetUnitName` 之后），所有 DoT 追踪（腐蚀术 / 痛苦灾祸 / 生命虹吸 / 献祭 / 暗言术：痛 / 月火等）与冷却追踪即刻 100% 恢复正常！
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.7`。

## v2.6.6 (2026-12-25)

### 远程弹道法术防误匹配修复
- **彻底修复“暗影箭还在飞，DoT 跳出 100 多被误贴成暗影箭”的问题**：
  - 新增 `TRAVEL_SPELL_KEYWORDS`（暗影箭、火球术、寒冰箭、灵魂之火、闪电箭等），刚施放后 `0.28s` 内若怪身上有活跃 DoT，到达的伤害优先按 DoT 显示，不再抢走并消费弹道技能图标。
  - 新增 `GuessSpellSchool` 法术系别一致性校验：例如刚放完火焰系 `献祭` 时跳出的暗影系 DoT（`dt=32`）不会再抢走火焰技能图标。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.6`。

## v2.6.5 (2026-12-25)

### 细节补全与持续时间修复
- **补全无限服术士技能真实译名 `痛苦灾祸`（ID `11713`）**：加入 `PURE_DOT_KEYWORDS`，不再在施放瞬间误判为直接伤害。
- **延长 DoT 追踪有效期至 `34.0s`**：完整覆盖 `痛苦灾祸` / `生命虹吸` / `腐蚀术` 等 24~30 秒的完整持续时间，避免最后几跳提前过期丢失。
- **增强 `/chct debug` 日志**：在 `DROP(noAction)` 中增加 `tDot` / `gDot` 数量显示，便于精准核对。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.5`。

## v2.6.4 (2026-12-25)

### 关键修复：兼容 WoW Forever (16001) `UnitGUID` / `Aura` 受限，彻底恢复术士 DoT 跳字
- **根因（通过 `/chct debug` 实锤定位）**：战斗中 `nameplate` 单位的 `UNIT_COMBAT` 暗影伤害（`dt=32`）正常到达，但 `UnitGUID` 与 `C_UnitAuras` 在受限环境下返回空/Secret，导致 `debuff=false` 与 `known=false` 全部被丢弃。
- **新增 `activeTargetDots`（绑定当前目标的实时 DoT 映射）**：
  - 服务器确认成功施放伤害性 DoT 时，同步登记至 `activeTargetDots`（切换目标立即清空，绝不串怪）；
  - 当 `UnitGUID` 不可读时，只要 `unit` 是当前目标或指向它的 `nameplateN`，即可 100% 精准识别并按真实周期（纯 DoT `2.2s` 首跳延迟）与各 DoT 图标轮换显示！
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.4`。

## v2.6.3 (2026-12-25)

### 诊断与兼容性增强
- **增加 `/chct debug` 实时诊断开关**（默认关闭，零性能开销）：开启后在聊天框输出 `CAST_OK`、`EMIT`、`DROP(noAction / throttle)` 与 `damageType` / `UnitGUID` / `Aura` 状态，方便快速定位受限环境下的 DoT 显示异常。
- **`InspectUnitOwnDebuff` 增加 `HARMFUL` 回退扫描**：若 `HARMFUL|PLAYER` 在部分单位返回空，自动回退读取 `HARMFUL` 并检查 `sourceUnit == "player"` / `isFromPlayerOrPlayerPet`。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.3`。

## v2.6.2 (2026-12-25)

### 关键修复：彻底消除术士单刷误出“大白剑平砍”及引导期间吞掉 DoT 图标
- **修复单体技能错误开启 `lastAoEPassTime` 导致紧随其后的 DoT 被贴成大白剑图标**：以前只要施放任意单体技能（暗影箭/折磨/献祭等），都会把 `lastAoEPassTime = now` 打开 `0.20s`，导致紧接着到达的 DoT 跳字（如生命虹吸/腐蚀术）被劫持进 `hasAoEPass` 分支强贴武器白剑图标。现严格限制仅真正的 AoE 技能才开启 `lastAoEPassTime`。
- **引导法术时屏蔽残留平砍**：正在引导法术（`isChannelingDmg`）时，忽略残留 `swingAvailable` 及 `tankingTarget` 物理白字兜底，避免远程法系读条/引导时出现大白剑图标。
- **修复引导 `折磨` 时吞掉其他 DoT 与图标的问题**：
  - 引导技能与多个 DoT 并存时，节流间隔由 `0.90s` 放宽至 **`0.45s`**（多 DoT 动态分档：`4+ 个 0.60s` / `3 个 0.80s` / `2 个 1.15s` / `1 个 1.80s`）。
  - 引导与 DoT 并存时不再死压显示引导技能图标，改为优先按“最久未显示”轮换展示各 DoT 的真实图标。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.2`。

## v2.6.1 (2026-12-25)

### 远程技能“未命中 / 抵抗 / 免疫”醒目度全面增强
- **修复纯 DoT 与辅助诅咒被抵抗/未命中时漏报的问题**：新增 `lastAnySpellCastId`（不参与伤害放行，零假伤害），确保 `腐蚀术`、`痛苦诅咒`、`元素诅咒`、`恐惧` 等被 `抵抗` 或 `未命中` 时都能第一时间弹出提醒。
- **大幅提升警示视觉醒目度**：
  - `未命中！` / `抵抗！` / `免疫！` / `闪避！` / `反射！` 统一放大至 **`1.18x`**、强制 **`THICKOUTLINE` 粗描边**、加亮边框与 **`1.85s`** 停留时间，并附上对应的**真实法术图标**居中醒目显示。
  - 优化高对比度配色：`未命中` 改为醒目珊瑚红，`抵抗` 改为电光紫（不再与冰霜蓝混淆），`免疫` 改为电光洋红。
- 同步 `Config.lua` 内 `ns.version` 为 `2.6.1`。

## v2.6.0 (2026-12-25)

### 远程与 DoT 职业体验全面升级
- **区分纯 DoT 与直接伤害技能，彻底修复“一释放就跳伤害”**：
  - 新增 `PURE_DOT_KEYWORDS`（腐蚀术、痛苦诅咒、生命虹吸、痛苦无常、厄运诅咒、暗言术：痛、吸血鬼之触、噬灵瘟疫、虫群、割裂、绞喉、撕裂、毒蛇钉刺、黑箭等）。
  - 纯 DoT 施放瞬间**不再写入 `lastPlayerSpellId`**，避免按下技能瞬间误弹队友伤害；而是设置首跳延迟 `firstTickAt`（约 `2.2s` 后才允许第 1 跳），真实还原 DoT 节奏。
- **修复 DoT 节拍错乱与队友物理白字冒充法术 DoT**：
  - `CheckKnownDotTarget` 改为只读检查，仅在真正放行输出那一刻才调用 `MarkKnownDotTicked` 更新 `lastTickAt`，不再因被节流丢弃而打乱跳字周期。
  - 当目标上的本人 DoT 均为法术系（或处于法术引导中）时，自动过滤队友的物理白字平砍（`damageType == 1`），不再抢占 DoT 节流冷却。
- **默认字体与图标整体放大（兼顾近战与远程）**：
  - 默认（均衡）预设升级为：`fontSize = 36`（原 `30`）、`iconScale = 1.08`（原 `0.95`）、`critScale = 1.42`、`lineSpacing = 42`、`scrollHeight = 168`、`duration = 1.36`，并同步放大紧凑/大字预设。
  - DoT 跳字比例由 `0.88 / 0.90` 提升至 **`0.95 / 1.00`**，远程职业视觉更清晰饱满。
  - `DB_VERSION` 升至 `17`，老存档自动平滑升级新默认尺寸。
  - 远程弹道匹配窗口 `SPELL_MATCH_WINDOW` 放宽至 `1.80s`。

## v2.5.11 (2026-12-24)

### 核心增强：UnitGUID 精确绑定 DoT 目标，彻底解决后续跳字丢失
- **新增 `knownDotTargets`（按 `UnitGUID` 精确绑定）**：当服务器确认玩家成功施放伤害性 DoT 时，将该目标的 `UnitGUID` 与对应的真实 DoT 图标记录 `20s`；即使战斗中 `C_UnitAuras` 返回空值或 Secret Value，也能精准放行**这一只怪**的后续每一跳 DoT，且绝不串到其他没上 DoT 的怪、也不受元素诅咒或不在视野失败施法的影响。
- **与 `InspectUnitOwnDebuff` 双轨协同**：优先读取目标身上实时 Aura，读取不到时自动回退至 `UnitGUID` 精确记录，并继续按该怪身上的本人 DoT 数量智能节流（`1.95s / 1.35s / 0.95s`）。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.11`。

## v2.5.10 (2026-12-24)

### 重要修复：过滤队友近战的未命中/躲闪/招架/格挡提示
- **修复敌对目标上的特殊反馈未做来源过滤的问题**：以前只要怪是当前目标，全团近战/远程打出的 `未命中`、`躲闪`、`招架`、`格挡`、`偏斜`、`抵抗`、`吸收`、`免疫` 都会无条件弹出（例如术士站在远处也会看到别人近战的躲闪/未命中）。
- **按自身动作严格区分**：
  - 近战专属动作（`躲闪`、`招架`、`格挡`、`偏斜`）：仅玩家本人刚发起平砍（`PLAYER_SWING`）时显示，显示后自动消费防重复。
  - 通用动作（`未命中`、`抵抗`、`吸收`、`免疫`、`反射`、`闪避`）：仅玩家本人刚成功施法、刚发起平砍或正在引导伤害技能时显示。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.10`。

## v2.5.9 (2026-12-24)

### 关键修复：兼容战斗中 Secret Aura 字段，恢复 DoT 正常显示
- **修复 `InspectUnitOwnDebuff` 在 Secret Value 环境下误吞真 DoT 的问题**：WoW Forever (`16001`) 战斗中 `C_UnitAuras.GetAuraDataByIndex(unit, i, "HARMFUL|PLAYER")` 返回的 `spellId` 与 `name` 可能为 Secret Value，导致上一版的严格名字校验把所有真实 DoT 都误判为 `false`。
- **双保险识别**：
  - 当 `spellId`/`name` 可读时，严格过滤 `元素诅咒` 等无伤害 Debuff，仅放行伤害性 DoT；
  - 当 `spellId`/`name` 为 Secret Value 时，结合服务器确认成功施放过伤害性 DoT 的 `lastDmgDotCastTime` 状态放行（只挂辅助诅咒或施法失败时不会触发假伤害）。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.9`。

## v2.5.8 (2026-12-24)

### 引导与 DoT 技能补全修复
- **补全“折磨”及全职业持续/引导伤害关键词**：将 `折磨`（`Torment`）、`鬼影缠身`、`暗影烈焰`、`厄运` 等加入 `DOT_KEYWORDS` 与 `CHANNEL_KEYWORDS`。
- **新增精确引导状态监听（`UNIT_SPELLCAST_CHANNEL_START / STOP`）**：当服务器确认玩家正在引导伤害技能时，`isChannelingDmg` 为 `true`，精准放行当前目标上的每一跳引导伤害并贴上真实技能图标；引导停止后立刻清零，不会误放队友伤害。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.8`。

## v2.5.7 (2026-12-24)

### 重要修复：彻底根治“不在视野/未出手”及“无伤害技能”假伤害显示
- **不再在 `UNIT_SPELLCAST_SENT` 记录攻击技能**：仅在服务器确认施法成功的 **`UNIT_SPELLCAST_SUCCEEDED`** 中记录，并新增 `UNIT_SPELLCAST_FAILED` / `UNIT_SPELLCAST_INTERRUPTED` 清理，彻底解决“目标不在视野中 / 超出距离 / 施法失败”却误弹队友伤害的问题。
- **新增无伤害技能精准黑名单（`NON_DAMAGE_KEYWORDS`）**：过滤 `元素诅咒`、`暗影诅咒`、`鲁莽诅咒`、`虚弱诅咒`、`语言诅咒`、`疲劳诅咒`、`恐惧`、`生命分流`、`猎人印记`、`嘲讽`、`变形术`、各类祝福/护盾/姿态/Buff/驱散等无伤害技能（精准保留伤害技能 `痛苦诅咒`、`厄运诅咒`），不再误弹假伤害数字。
- **严格校验目标上的本人伤害性 DoT**：`InspectUnitOwnDebuff` 仅计入真正的伤害性 DoT（不再把元素诅咒等辅助 Debuff 当成 DoT），并移除全局 `lastDotCastTime` 与无动作 `isOpener` 的误放行逻辑。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.7`。

## v2.5.6 (2026-12-24)

### 显示体验优化
- **略微延长 DoT 跳字停留时间**：DoT 后续跳字标记 `isDot = true`，持续时间在默认基础上乘以 `1.28x`（如默认 `1.32s` → 约 `1.69s`），配合低频 DoT 节奏更从容清晰，不影响瞬发技能与普通攻击速度。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.6`。

## v2.5.5 (2026-12-24)

### 优化与修复：多人混战场景 DoT 节奏节流
- **按“单只怪 × 本人 DoT 数量”智能节流**：解决多人/团队集火同一只怪时，队友伤害触发 `UNIT_COMBAT` 导致挂有 DoT 的目标疯跳且混入大量他人伤害的问题。
  - 单 DoT：每 `1.95s` 最多放行 1 跳
  - 双 DoT：每 `1.35s` 最多放行 1 跳
  - 三 DoT 及以上：每 `0.95s` 最多放行 1 跳
  - 引导技能（吸取生命/灵魂、精神鞭笞、暴风雪、奉献等）期间：每 `0.90s` 最多放行 1 跳
- **收紧无 Debuff 目标的误放行**：旁边没有玩家本人 Debuff 的怪，不再因为队友法术伤害被误贴 DoT 图标并弹出；严格过滤模式下关闭了无匹配的 `isSpellDmg` 兜底放行。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.5`。

## v2.5.4 (2026-12-24)

### 重要修复：全职业 DoT / 引导伤害与误判问题
- **彻底修复全职业 DoT 后续跳字被过滤丢失的问题**：新增全职业活跃 DoT/引导技能追踪（`activeDots`）及敌方姓名板本人 Debuff 扫描（`InspectUnitOwnDebuff`）。术士（腐蚀术、痛苦诅咒、献祭、生命虹吸、吸取生命/灵魂、暗影灼烧、无常等）、牧师（暗言术：痛、吸血鬼之触、噬灵瘟疫、精神鞭笞等）、德鲁伊（月火、虫群、割裂、斜掠等）、猎人（毒蛇钉刺）、盗贼（割裂、绞喉、毒药）、战士（撕裂）、法师（点燃、活体炸弹、暴风雪）、萨满（烈焰震击）、圣骑士（奉献）、死亡骑士（疫病）的每一跳后续伤害都会正常显示并优先匹配真实 DoT 图标。
- **修复治疗关键词误判伤害技能的问题**：排除 `吸取生命`、`生命虹吸`、`吸血鬼之触`、`闪电链`、`震荡波`、`冲击波` 等，并将过于宽泛的 `"生命"`、`"吸血"`、`"波"`、`"链"`、`"涌"` 精确化，防止被错误归类为治疗技能导致图标与归属错乱。
- **放宽远程弹道匹配窗口并减少同帧误吞**：`SPELL_MATCH_WINDOW` 提升至 `1.60s`，支持远程飞行时间更长的法术/射击；多目标 DoT 同帧跳字不再被 `0.06s` 节流丢弃（调整为 `0.02s`）。
- **区分 DoT 与普通攻击尺寸**：DoT 后续跳字使用 `fontScale = 0.90` / `iconScale = 0.92`，不会再误按平砍图标缩小为 `0.82`。
- 同步 `Config.lua` 内 `ns.version` 为 `2.5.4`。

## v2.5.3 (2026-12-24)

### 玩家受击与特殊状态视觉区分
- **修正自身受击/防御特殊文字的轨道归属**：玩家自己被攻击时产生的 `未命中`、`躲闪`、`招架`、`格挡`、`吸收`、`抵抗`、`免疫` 现在正确显示在玩家左侧 **`incoming` 受击轨道**，不再混入怪头顶的输出轨道。
- **专属字体与描边区分**：即使全局使用“无描边”，玩家受击伤害数字依然强制使用 **`OUTLINE` 细描边**（暴击受击及特殊状态徽章强制 **`THICKOUTLINE` 粗描边**），并配合暗红阴影 `(0.35, 0, 0)`，与玩家打怪的输出文字一眼区分。
- **专属暗红底框徽章**：玩家自身受击/防御特殊效果框采用暗红底色 + 100% 亮色边框，辨识度更高。
- **同步更新实景演示**：测试演示新增玩家受击侧 `未命中` 徽章示例，直观对比输出与受击。

## v2.5.2 (2026-12-24)

### 默认配置优化
- **默认暴击特效改为悬停醒目（`sticky`）**：暴击数字在黄金阅读区悬停更久，醒目易读。
- **默认描边改为无描边（`NONE`）**：画面更干净柔和，减少重边框干扰。
- **保持默认开启法术系别配色（`showSchoolColors = true`）**：火焰橙、冰霜蓝、自然绿、暗影紫、神圣金一眼区分。
- **默认数字格式改为缩写（`2.4K / 万`）**：大数字显示更紧凑清爽。
- **平滑配置迁移（`DB_VERSION = 16`）**：老版本升级时自动切换为新默认风格，同时保留已调整的轨道位置、字号与速度等偏好。

## v2.5.1 (2026-12-24)

### 视觉与区分度优化
- **调小普通攻击字体与图标**：为普通攻击（本人平砍、扛怪物理白字及默认武器图标兜底）单独应用 `fontScale = 0.82`、`iconScale = 0.85`，使字体和图标都比技能伤害明显小一圈，战斗信息层次更清晰。
- **渲染引擎支持独立图标缩放**：`Engine:AddMessage` 新增支持 `opts.iconScale` 参数。
- **同步更新实景演示**：测试演示中的物理普通攻击（`1184`）同步使用缩小后的字号与图标比例，所见即所得。

## v2.5.0 (2026-12-23)

### 核心特性与视觉升级
- **4 种动感运动轨迹**：内置 `喷泉弧线`（5 槽位扇形 + 丝滑连续渐进加速）、`左右分流`、`烟花散射`、`经典直上`，支持一键切换与 2D 空间防重叠碰撞推开。
- **3 种暴击强调特效**：支持 `弹性炸裂`（三段弹簧缩放）、`震动冲击`（ClassicFCT 风格高频衰减微震）、`悬停醒目`（MSBT 风格黄金阅读区悬停），暴击法术图标自动亮金边框高亮。
- **主次目标双维分层**：主目标保持 `100%` 实心与 `1.18x` 大图标；多目标 AoE 副目标自动锚定到各自姓名板上方，缩小并支持独立调节副目标不透明度。
- **原生适配 WoW Forever (`16001`) 受限环境**：
  - 零 `COMBAT_LOG_EVENT_UNFILTERED` 违规调用，无禁用弹窗。
  - 基于单 `FontString:SetFormattedText` 与暴雪原生 C 接口（`BreakUpLargeNumbers` / `AbbreviateLargeNumbers`），支持对受保护的实时战斗 Secret Value 直接格式化（原始 / 千分位 / 缩写）与无错位前缀渲染。
  - 自动替换暴雪原生浮动战斗文字 CVar，脱战安全修改并支持随时无损恢复。

### 实战提醒与战斗信息流
- **全方位实战提醒**：
  - 全职业经典被动触发 Buff 监控（节能施法、暗影冥思/夜幕、炽热连击、寒冰指、飞弹速射、自然赐福、日/月蚀、血腥猛击、漩涡武器、血涌、猝死、剑盾猛攻、圣光灌注、战争艺术、荷枪实弹等）。
  - 受控（CC）警告框、长 CD 技能冷却就绪提醒、打断提醒、低血量/低蓝量预警、目标 `≤20%` 斩杀阶段提醒、目标击杀反馈。
  - 接入 `C_DamageMeter`，脱战自动播报包含时长、总伤害与秒伤（DPS）的战斗小结。
- **战斗信息流（Combat Feed）**：每行携带真实法术小图标、原生渲染实时战斗真实伤害/治疗数字，标题栏实时展示战斗计时、总伤与 DPS，支持滚轮历史回翻。
- **收益信息轨道**：支持经验值、金币（金/银/铜自动格式化）、荣誉、声望、技能等级提升、物品拾取提示。

### 交互体验（UX）优化
- **内嵌实时动态预览舞台**：在 `/chct` 设置面板右上角实时循环跳字预览，修改字号、轨迹、暴击特效、描边、配色即改即看。
- **实景演示智能避让**：点击“屏幕实景演示”时设置窗口自动半透明避让 `1.85` 秒，不遮挡屏幕中央跳字。
- **像素级轨道调节**：解锁 6 条独立轨道后，支持左键自由拖动、鼠标滚轮 `2px` 微调坐标、右键一键水平居中 (`X=0`)、Shift+右键重置坐标，以及小地图快捷按钮。
