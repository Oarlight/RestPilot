# RestPilot Engineering Lessons

## L1. 系统离开原因不得在活跃休息阶段丢失
- **规则**：`ScheduleEngine` 在 `.resting` 阶段遇到锁屏/睡眠/Idle 时，必须将系统离开原因保留在 `pauseReasons` 中（仅豁免 `.resting` 的墙钟 `tick`，不豁免后续 `.working` 阶段）。当休息在离开期间自然到点结束时，需继承未解除的系统离开原因和 `awayStartedAt` 进入暂停态工作，避免在锁屏背后开启新工作周期或响铃。
- **原因**：`beginWork` 默认执行 `resetPauseState()`；若休息阶段未保留系统离开原因，Mac 保持唤醒时后台 `tick` 越过休息截止后会抹除离开状态，导致解锁时丢失 5 分钟/30 分钟离开结算并在锁屏后继续弹出下一轮休息。
- **证据**：2026-12-01 `feat/experience-redesign` 异构 Review 发现，`ScheduleEngineTests.screenLockDuringRestStaysPausedWhenTickPassesDeadlineAndSettlesOnUnlock` 与 `lockPlusSleepDuringRestWaitsUntilBothClear` 回归守卫。
- **Seen**：1

## L2. 状态转换路径必须维护单一轮次推进与幂等边界
- **规则**：① 任何把 `.working` 提前转为 `.snoozed` 的快捷入口（如 15 秒轻预告点延后）必须和 `beginBreak(.scheduled)` 一样推进一次 `advanceCadence`；② 全屏动作型提交（如喝水一键选杯）必须携带 `sessionID` 校验当前会话，防止淡出动画期间重复记账；③ 错峰/防连弹间距必须按当前 `workMinutes` 自适应上限，防止极短工作周期把独立提醒永久饿死。
- **原因**：多入口进入同一状态机或固定时间窗口遇到极端配置容易产生轮次漏算、重复记账和提醒饥饿。
- **证据**：2026-12-01 `feat/experience-redesign` 异构 Review 发现，`snoozingDuringPreBreakNoticeAdvancesCadenceOnce`、`habitOverlaySessionIDPreventsDoubleLogging`、`shortWorkCyclesDoNotStarveWaterReminders` 回归守卫。
- **Seen**：1

## L3. 全屏动态选项列表必须具备横向溢出保护
- **规则**：用户可任意增删的选项列表（如自定义水杯）在全屏界面展示时，禁止使用无保护的单行 `HStack`，须有横向 `ScrollView`（或折行）兜底，并在窄屏（1024pt）下加布局边界测试守卫。项宽固定时，直接用"项数 × 项宽 + 间距"与容器宽度比较来决定是否滚动，不用 `ViewThatFits`；只有项宽由内容决定时才用 `ViewThatFits`。
- **原因**：默认 3 项在 1728pt 屏上正常会掩盖 10+ 项在 1024pt 屏上的左右裁切。`ViewThatFits` 在整行宽度恰好等于容器宽度时会因亚像素取整误判为放不下，退到滚动视图，把最后一项截掉一截。
- **证据**：2026-12-01 `feat/experience-redesign` 异构 Review 发现，`manyWaterCupsStayWithinNarrowDisplayBounds` 回归守卫；2026-12-07 `feat/rest-overlay-redesign` 喝水页 3 张卡片恰好填满 46u 面板时第 3 张被截，改为宽度直接比较后修复。
- **Seen**：2
