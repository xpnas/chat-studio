# Tasks

## 1. Phase 1 (P0): 状态安全、无效重建清理与本地化闭环

- [x] 1.1 将 `lib/ui/widgets/chat_composer.dart` 中的 `_phase` 替换为强类型枚举 `ComposerPhase`（消除 `context.tr(...)` 字符串状态比对），仅在状态提示渲染处映射展示文案，并通过测试验证切后台/英文模式下录音取消与上传态行为正常。
- [x] 1.2 消除热路径无效重建与重复计算：移除 `lib/ui/widgets/composer_context_info.dart` 中无用的 `widget.input` `ValueListenableBuilder`；收敛 `lib/ui/group_chat_screen.dart` 的 `_inputChanged` 仅在提及状态 `(mentionStart, mentionEnd, mentionQuery)` 变化时刷新局部 `ValueNotifier`；在 `lib/state/person_controller.dart` 缓存归约后的展示行列表供 `PersonScreen.build()` 直接读取；编写并运行组件测试验证普通按键不触发无关重建且 BOT 消息渲染一致。
- [x] 1.3 新增可复用有状态弹窗 `lib/ui/widgets/text_prompt_dialog.dart`，在内部 `State.dispose()` 自动释放 `TextEditingController`；替换 `lib/ui/widgets/conversation_drawer.dart`（重命名、新建分类）与 `lib/ui/profile_screen.dart`（修改凭据）中的手写释放与 `300ms` 延迟逻辑，并通过弹窗打开/确认/取消动画测试验证无 `disposed` 异常。
- [x] 1.4 在 `lib/data/studio_protocol.dart` 集中定义兼容版本常量替换 `lib/ui/profile_screen.dart` 硬编码文本；补全 `agent_capabilities_screen.dart`、`workspace_drawer.dart`、`runtime_manager_screen.dart`、`hermes_channel_screen.dart`、`session_tasks_screen.dart`、`agent_configuration_screen.dart` 等文件遗漏的 `context.tr(...)` 包裹及 `lib/l10n_catalog.dart` 英文词条；新增 `test/l10n_audit_test.dart` 扫描静态翻译键覆盖率与裸中文文本并验证通过。

## 2. Phase 2 (P0): 交互布局一致性与抽屉/输入栏打磨

- [x] 2.1 在 `lib/ui/theme.dart` 抽离 `responsiveDrawerWidth(BuildContext context)`（`< 600dp` 全宽、`>= 600dp` 上限 `420dp`）并应用至 `ConversationDrawer`、`WorkspaceDrawer`、`GroupWorkspaceDrawer` 与 `_PersonActivityDrawer`；扩展 `ErrorNotice` 支持可选操作按钮并替换 `GroupChatScreen` 中的 `MaterialBanner`；编写组件测试验证 `390dp` 全宽、`900dp` 限宽及群聊 `ErrorNotice` 重试按钮。
- [x] 2.2 在单聊、群聊、BOT 断线时于通知区展示最小高度 `>= 48dp` 的可点击重连提示条；修改 `HomeScreen` 欢迎页快捷提示词 `ActionChip` 点击后展开并聚焦输入栏；优化 `ChatComposer` 窄屏/大字号工具栏（移除 `reasoning-button` 固定 `width: 64` 防止溢出/裁切）并在 `ModelSheet` 为可覆盖协议的已选模型增加显式切换图标按钮；编写组件测试验证 `360dp` 英文大字体无溢出、点击重连条及欢迎提示聚焦。
- [x] 2.3 优化 `lib/ui/widgets/conversation_drawer.dart`：引入显式 `TabController` 保持 Tab 状态受控；在群聊 Tab 启用顶部搜索框实时本地过滤 `_groupRooms` 且维持 `TabBar` 垂直坐标不变；为置顶/归档/分类非默认筛选添加显式指示条与菜单勾选态；单聊列表滚动接近底部时自动加载下一页（失败时显示重试）；编写并运行抽屉交互测试验证通过。

## 3. Phase 3 (P1): 超大页面与输入组件模块化拆分

- [x] 3.1 将 `lib/ui/management_screen.dart` 按 4 个 Tab 拆分为 `lib/ui/management/` 下的独立模块（`runtime_agents_tab.dart`、`models_tab.dart`、`diagnostics_tab.dart`、`settings_tab.dart` 及共享加载状态），改为按 Tab 懒加载（进入页面仅请求激活 Tab 0 接口，切换 Tab 时按需加载并缓存），并更新/新增测试验证首屏请求数减少且既有 `management_settings_test.dart` 与 `hermes_channels_test.dart` 全部通过。
- [x] 3.2 将 `lib/ui/person_screens.dart` 拆分为 `lib/ui/person/` 独立文件（列表、对话、活动抽屉、协作详情、任务详情、发起表单），在 `lib/ui/person_screens.dart` 保留 `export` 兼容既有导入路径，运行 BOT 相关全部测试与 `flutter analyze` 验证通过。
- [x] 3.3 为 `lib/ui/widgets/chat_composer.dart` 抽离 `ComposerAdapter` 协议接口（及单聊/群聊/BOT 三个适配器实现），并将录音与附件上传状态管理拆入独立辅助控制器 `lib/ui/widgets/composer_media_controller.dart`，保留 `ChatComposer` 现有构造兼容并验证三端输入与媒体测试全量通过。

## 4. Phase 4 (P2): 核心状态层、API 层与三端壳层架构演进

- [x] 4.1 拆分 `lib/data/studio_api.dart` 为核心 HTTP/上传客户端与分域 API 模块，并为工作区文件条目/内容、管理端用量/日志/性能、能力列表等高频接口补充强类型不可变 DTO 模型（兼容字段解析收口到 `fromJson`），编写 DTO 解析单元测试并确保全部接口测试通过。
- [x] 4.2 将 `lib/state/app_controller.dart` 按领域拆分为 `AuthSessionStore`、`AgentCatalogStore`、`ConversationListStore`、`WorkspaceStore`、`ActiveChatStore` 组合式子控制器，在 `AppController` 保留 100% 兼容对外 Facade API，并让 `ConversationDrawer`、`WorkspaceDrawer`、`ComposerContextInfo` 等按子域订阅通知；通过单测验证流式消息期间无关子域不触发冗余刷新且全量状态契约测试通过。
- [x] 4.3 新增统一聊天导航壳层 `lib/ui/chat_shell.dart`（基于 `ChatTarget` 管理单聊、群聊、BOT 切换与左右抽屉协调），消除 `GroupChatScreen` 与 `PersonScreen` 重复的 `pushReplacement`/`removeRoute` 导航胶水并保留独立页面构造兼容；编写集成/组件测试验证三端平滑切换与宽屏自适应布局正常。

## 5. 全量集成验证

- [x] 5.1 运行完整静态检查与全量测试套件（`& "E:\code\toolchains\flutter\bin\flutter.bat" analyze` 与 `& "E:\code\toolchains\flutter\bin\flutter.bat" test`），确认 0 analysis issues 且全部既有与新增测试 100% 通过。
- [x] 5.2 运行 `openspec validate "optimize-ui-layout-and-architecture" --strict` 确认变更与任务状态一致性。

## Workflow follow-up

- 待所有实现任务与验证通过后，按需执行 `/openspec-archive-change optimize-ui-layout-and-architecture` 将 delta specs 合并到 `openspec/specs/` 并归档本次变更。
