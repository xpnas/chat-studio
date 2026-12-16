# Design

## Context

当前客户端采用纯 Flutter `ChangeNotifier` + `ValueNotifier` 架构，无重型状态管理或路由库依赖，已覆盖 68 组测试断言（包含跨设备同步、三端阅读锚点保位、群聊与 BOT 实时协议契约、UI 一致性审计等）。详见 [proposal.md](./proposal.md) 的背景说明。

设计必须在以下约束下推进：
1. **保持既有协议与测试契约兼容**：例如 `test/group_navigation_parity_test.dart` 断言 `390px` 宽手机屏下工作区抽屉宽度为 `390`；`test/ui_consistency_audit_test.dart` 断言 `ConversationDrawer` 保留 `ValueKey('conversation-search:$_historyTab')` 且四 Tab 切换时 `TabBar` 垂直 Y 坐标偏差 `<= 0.5px`；大量集成测试直接构造 `AppController(...)`、`HomeScreen(...)`、`GroupChatScreen(...)`、`PersonScreen(...)` 与 `ManagementScreen(...)`。
2. **分阶段渐进演进**：按 P0 → P1 → P2 顺序实施，每个阶段结束均保持 `flutter analyze` 零问题与全量 `flutter test` 通过。

## Goals / Non-Goals

**Goals:**
- 消除布局与交互缺陷（响应式抽屉上限、统一 `ErrorNotice`、可点击重连条、群聊本地过滤/筛选态提示/触底分页、窄屏工具栏、欢迎页聚焦、完整双语及静态审计）。
- 消除状态与生命周期隐患（`ComposerPhase` 枚举化、热路径无用监听/重算、`TextPromptDialog` 生命周期托管）。
- 解耦超大页面与核心状态/网络层（`ManagementScreen` 按 Tab 拆分与懒加载、`person/` 拆分、`ChatComposer` 适配器化、`StudioApi` 分域与强类型 DTO、`AppController` 分域子控制器、`ChatShell` 统一壳层）。

**Non-Goals:**
- 不引入第三方状态管理或路由框架（如 Riverpod/Bloc/GoRouter），沿用轻量原生 `ChangeNotifier` / `ValueNotifier` 与标准 `Navigator`。
- 不改变任何服务端 HTTP/Socket.IO 协议格式或接口路径。
- 不做全局目录强迁移（如把 96 个文件全量搬迁成新 feature 树），只对高耦合大文件按模块做增量拆分与 barrel 重导出。

## Decisions

### D1. 响应式抽屉与统一错误/断线反馈
- **决策**：在 `lib/ui/theme.dart` 提供 `double responsiveDrawerWidth(BuildContext context)`：当 `MediaQuery.sizeOf(context).width < 600` 时返回视口全宽，否则返回 `420.0`（平板/折叠屏展开/横屏保留背景遮罩）。应用于 `ConversationDrawer`、`WorkspaceDrawer`、`GroupWorkspaceDrawer` 与 `_PersonActivityDrawer`。
- **理由**：同时满足手机单手抽屉沉浸感（并兼容 `390dp` 既有断言）与平板/横屏的视觉空间层级。
- **错误与断线条**：为 `ErrorNotice` 增加可选 `String? actionLabel` 与 `VoidCallback? onAction`，替换 `GroupChatScreen` 中的 `MaterialBanner`。同时在 `chat_reading_view.dart` 中保留 `ChatConnectionLine`（`2px` 状态线），并在断开连接时于 `notices` 区提供标准可点击提示条 `ChatReconnectBanner`（最小高度 `48dp`）。

### D2. `ChatComposer` 枚举状态机、`ComposerAdapter` 与窄屏布局
- **决策**：
  - 定义 `enum ComposerPhase { idle, picking, preparingVoice, recording, transcribing, cancelingVoice, uploading }`，彻底移除 `_phase == context.tr(...)` 字符串比对，仅在状态条渲染处映射中文/英文文本。
  - 抽象 `abstract interface class ComposerAdapter`（封装 `working`、`connected`、`canConfigure`、`canCompose`、`canSubmit(text)`、`hasPendingInteraction`、`modelLabel(context)`、`send(text, attachments)`、`stop()`、`openModelPicker(context)` 等），提供 `SingleChatComposerAdapter`、`GroupChatComposerAdapter`、`PersonChatComposerAdapter` 三个轻量实现，同时保留 `ChatComposer` 原有可选参数（`group`、`person`）作为兼容工厂包装。
  - 将录音计时/音量流控制与附件校验/上传逻辑提取到独立 helper/controller（`lib/ui/widgets/composer_media_controller.dart`）。
  - 工具栏取消 `reasoning-button` 写死的 `width: 64`，改用 `ConstrainedBox(maxWidth: 110)` + `Flexible` 配合 `TextOverflow.ellipsis`，避免窄屏与大字号硬裁切；`ModelSheet` 为可覆盖 API 协议的当前模型在尾部增加显式 `IconButton`（`Icons.tune_rounded`，`tooltip: context.tr('切换 API 协议')`）并保留原有点击高亮行触发方式；欢迎页 `ActionChip` 点击时通过 `FocusNode` / `expandReadingComposer()` 聚焦输入框。
- **替代方案**：在 `ChatComposer` 内部继续用 `if (person != null) ... else if (group != null)` —— 会随功能增加持续膨胀，已不可持续。

### D3. `TextPromptDialog` 与 `ConversationDrawer` 交互改进
- **决策**：
  - 新增 `lib/ui/widgets/text_prompt_dialog.dart`（`StatefulWidget`），内部创建并在 `State.dispose()` 释放 `TextEditingController`，统一替换 `ConversationDrawer`（重命名、新建分类）与 `ProfileScreen`（修改用户名/密码）中的手写弹窗 controller 管理。
  - `ConversationDrawer` 引入 `SingleTickerProviderStateMixin` 与显式 `TabController(length: 4, vsync: this, initialIndex: widget.initialTab)`，避免 `DefaultTabController` 在外部更新时失步；Tab 1（群聊）启用顶部搜索框并按 `_groupQuery` 实时本地过滤 `_groupRooms`，保持搜索框组件树高度与 `TabBar` 位置不变。
  - 当 `_historyFilter != 'all'`（如 `pinned` / `archived` / `category`）时展示统一筛选提示条（含清除按钮），并在筛选 `PopupMenuButton` 中用勾选图标标示当前选中项；单聊会话列表通过 `NotificationListener<ScrollNotification>` 在接近底部（`extentAfter < 200`）时自动触发 `refreshSessions(more: true)`。

### D4. 热路径性能与重建范围收敛
- **决策**：
  - `ComposerContextInfo` 移除外层无意义的 `ValueListenableBuilder(valueListenable: widget.input)`，仅监听控制器上下文用量/会话变化（进一步配合 D6 细分通知）。
  - `GroupChatScreen._inputChanged` 仅在 `(nextStart, nextEnd, nextQuery)` 与当前状态不同时更新本地 `ValueNotifier<_MentionState?>`，并将 `@` 提及面板包裹在局部 `ValueListenableBuilder` 中，避免普通输入触发整页与消息列表重绘。
  - `PersonController` 缓存归约后的展示行列表 `_displayRows`（由消息/流式/协作变更版本号驱动懒更新），`PersonScreen.build()` 直接消费缓存结果，不再在 `build()` 中实例化临时 `ChatTimeline`。

### D5. `ManagementScreen` 懒加载分拆 & `person_screens.dart` 分拆
- **决策**：
  - 拆分 `lib/ui/management_screen.dart` 为 `lib/ui/management/` 下的 `management_state.dart`（共享刷新/错误提示封装）与 4 个 Tab 模块（`runtime_agents_tab.dart`、`models_tab.dart`、`diagnostics_tab.dart`、`settings_tab.dart`）。
  - 放弃 `initState` 中一次性 `Future.wait` 14 个接口的做法，改为：仅加载初始激活 Tab（默认 Tab 0）所需接口；监听 `TabController.index` 首次切换到 Tab 1/2/3 时触发该 Tab 专属加载函数并标记 `_loadedTabs[index] = true`，显式刷新按钮或下拉刷新支持强制重载当前 Tab。
  - 拆分 `lib/ui/person_screens.dart` 到 `lib/ui/person/`（`person_list_screen.dart`、`person_screen.dart`、`person_activity_drawer.dart`、`person_flow_screen.dart`、`person_task_screen.dart`、`person_flow_form.dart`），在 `lib/ui/person_screens.dart` 中使用 `export` 保留全量符号兼容。

### D6. `StudioApi` 强类型 DTO 与 `AppController` 分域分解
- **决策**：
  - **数据层**：将 `StudioApi` 中通用 HTTP 请求、重试、401 钩子、multipart 上传进度抽为 `lib/data/studio_http_client.dart`，业务接口按域拆至 `lib/data/api/` 扩展/组合模块（`session_api.dart`、`workspace_api.dart`、`management_api.dart`、`capabilities_api.dart`、`group_api.dart`），并保留 `StudioApi` 作为统一聚合入口，确保已有调用方平滑无感兼容。同步新增强类型不可变模型（`WorkspaceEntry`、`WorkspaceFileContent`、`UsageSummary`、`LogFileEntry`、`LogEntry`、`RuntimePerformance`、`CapabilityItem` 等），将字段兼容逻辑（如 `mime` vs `mimeType`、`content` vs `text`）收口到 `fromJson`。
  - **状态层**：将 `AppController` 内聚逻辑拆出为 5 个子 `ChangeNotifier`：
    1. `AuthSessionStore`（多服务器、账号、Profile、凭据与连接生命周期）
    2. `AgentCatalogStore`（Agent 列表、模式、模型目录、原生模型发现、能力）
    3. `ConversationListStore`（会话分页、搜索、置顶/归档/分类、任务角标）
    4. `WorkspaceStore`（工作区目录、文件列表、预览与保存）
    5. `ActiveChatStore`（当前单聊时间线、流式接收、发送队列、审批/澄清交互、阅读窗口）
  - `AppController` 组合持有上述 Store 并继续暴露原有公开 getter/method（Facade 模式），同时暴露子 Store 引用（如 `c.conversationsStore`、`c.workspaceStore`、`c.activeChatStore`、`c.catalogStore`、`c.authStore`），使 `ConversationDrawer`、`WorkspaceDrawer`、`ComposerContextInfo`、`HomeScreen` 可按子域 `ListenableBuilder` 订阅，消除单一全局通知扇出。

### D7. 统一三端聊天壳层 `ChatShell`
- **决策**：
  - 定义 `sealed class ChatTarget`（`SingleChatTarget(sessionId)`、`GroupChatTarget(room)`、`BotChatTarget(sessionId)`），新增 `lib/ui/chat_shell.dart` 作为已登录后的默认主入口（或由 `HomeScreen` 委托协调），集中管理：
    - 当前激活聊天目标切换（在抽屉点击单聊、群聊、BOT 或新建对话时直接切换目标，而非 `pushReplacement`/`pop` 累加路由栈）；
    - 账号/Profile 变更或退出时统一复位目标，不再需要各页监听器手写 `removeRoute`；
    - 保留 `GroupChatScreen` 和 `PersonScreen` 可独立构造/深链推入的能力，确保既有页面级 Widget 测试继续零改动通过；
    - 在宽屏（`>= 960dp`）下预留左右侧栏常驻或并排展示的扩展位，紧凑屏沿用抽屉交互。

### D8. 静态本地化审计测试
- **决策**：
  - 提取统一协议版本常量 `StudioProtocol.compatibleStudioVersion`（替换 `profile_screen.dart` 散落的硬编码版本号）。
  - 补全 `agent_capabilities_screen.dart`、`workspace_drawer.dart`、`runtime_manager_screen.dart`、`hermes_channel_screen.dart`、`session_tasks_screen.dart`、`agent_configuration_screen.dart` 等文件的 `context.tr(...)` 包裹及 `lib/l10n_catalog.dart` 英文翻译。
  - 新增 `test/l10n_audit_test.dart`，在单测中扫描 `lib/ui/**/*.dart`：
    1. 提取所有静态字符串参数形式的 `context.tr('...')` 与 `context.l10n.format('...', ...)`，断言全部存在于 `appEnglishCatalog`；
    2. 扫描 UI 文件中未包裹 `context.tr`/`l10n.format` 且非注释/非纯调试断言的中文字符串字面量，确保零遗漏（对少数协议内部中文常量如仅用于调试或允许例外通过白名单显式声明）。

## Risks / Trade-offs

- **Risk 1: `AppController` 与 `StudioApi` 拆分面较大，可能破坏 68 组现有测试对内部状态字段的直接读写（例如 `h.controller.sessionId = 'existing-1'` 或 `h.controller.error = ...`）**
  - → **Mitigation**: 保持 `AppController` 门面上的所有现有公开字段、getter、setter 与方法签名 100% 兼容，内部将读写透明转发到对应子 Store，先让全部既有测试零修改通过，再逐步让新组件直接订阅子 Store。
- **Risk 2: `ManagementScreen` 改为按 Tab 懒加载后，依赖进入页面即加载全部数据的测试可能受影响**
  - → **Mitigation**: 核对现有测试（如 `test/management_settings_test.dart` 会点击 `'设置'` Tab 并 `pumpAndSettle()`），确保切换 Tab 时立即同步触发对应 Tab 加载并展示 `CircularProgressIndicator` 直到完成；首屏（Tab 0）依旧加载 `codingAgents`、`codingAgentUpdatePolicies`、`agentAvailability`、`hermesConfig` 等 Tab 0 依赖项。
- **Risk 3: `ChatShell` 统一路由切换与既有页面直接 `Navigator.push` 测试路径不一致**
  - → **Mitigation**: 将 `HomeScreen` / `GroupChatScreen` / `PersonScreen` 的核心内容封装为可复用主体视图（或支持传入统一切换回调 `onSelectTarget`），独立路由入口保留原样以兼容直接推栈打开的测试场景。
- **Risk 4: 静态 l10n 扫描测试误报非 UI 文案（如正则或日志/注释）**
  - → **Mitigation**: 在 `test/l10n_audit_test.dart` 中基于 Dart 字符串字面量词法解析（而非粗糙整行正则），过滤 `//`、`///` 注释、`Key(...)`、`assert(...)`、非 UI 层字段，仅校验 UI 文案并持续调优到零误报。

## Migration Plan

1. **Phase 1 & 2（P0）**：完成状态安全、重建清理、弹窗生命周期、响应式抽屉、统一 `ErrorNotice`/重连条、抽屉/输入栏交互与完整 l10n 审计；运行 `flutter analyze` + `flutter test` 验证。
2. **Phase 3（P1）**：完成 `ManagementScreen` 拆分与懒加载、`person_screens.dart` 拆分、`ChatComposer` 适配器重构；运行 `flutter analyze` + `flutter test` 验证。
3. **Phase 4（P2）**：依次推进 `StudioApi` DTO/分域化、`AppController` 子控制器拆分、`ChatShell` 统一壳层；每完成一个子步骤即运行相关测试与全量验证。
4. **Rollback**：三个阶段互相对齐独立提交边界；若 P2 某模块改造遇到兼容性回归，可基于门面兼容层快速回退对应子步骤而不影响 P0/P1 已交付优化。
