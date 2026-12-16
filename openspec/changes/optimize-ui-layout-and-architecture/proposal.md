# Proposal

## Why

随着单聊、群聊、BOT、服务端工作区、运行时管理与能力配置等功能陆续上线（目前共 96 个 Dart 文件、约 3.14 万行代码），客户端在**交互布局体验**与**内部代码结构**上积累了显著的工程债：

- **交互与布局层面**：四个侧边抽屉在宽屏/平板/横屏下均硬编码 100% 屏宽；群聊错误横幅仍使用 `MaterialBanner` 而非统一的 `ErrorNotice`；断线重连仅依赖 2px 高的细线作为点击热区；`ConversationDrawer` 在群聊 Tab 下禁用本地搜索、非默认筛选缺乏清晰提示、底部需手动点击加载更多且使用无同步状态的 `DefaultTabController`；`ChatComposer` 工具栏在窄屏/大字号下固定宽度易挤压，欢迎页快捷提示词点击后未聚焦输入区；多个能力/配置/工作区页面存在未走 `context.tr(...)` 的裸中文。
- **代码结构层面**：`AppController`（2,897 行）、`ManagementScreen`（2,261 行，首屏一次并发 14 个接口）、`person_screens.dart`（1,753 行）、`StudioApi`（1,388 行，45 个方法返回弱类型 `Map<String, dynamic>`）与 `ChatComposer`（1,115 行）形成职责过载；存在全局单 `ChangeNotifier` 粗粒度扇出、热路径无效重建（`ComposerContextInfo` 监听输入、`GroupChatScreen` 按键全页重绘、`PersonScreen.build()` 内每次创建临时 `ChatTimeline()` 归约）、`ChatComposer._phase` 依赖本地化显示文案做逻辑分支、弹窗 `TextEditingController` 同步提前释放隐患，以及三端聊天各自维护 `pushReplacement`/`removeRoute` 路由胶水等问题。

现在需要按 **P0（稳定性与细节修补）→ P1（大文件拆分与懒加载）→ P2（核心状态/API/壳层演进）** 的顺序系统性推进改造，在不破坏既有服务端协议契约与 68 组测试断言的前提下，全面提升客户端可用性与可维护性。

## What Changes

- **P0 — 状态安全、无效重建清理与本地化闭环**：
  - 将 `ChatComposer._phase` 从本地化显示字符串改为强类型 `ComposerPhase` 枚举，仅在渲染层映射展示文案。
  - 移除 `ComposerContextInfo` 无用的 `input` 监听，使 `GroupChatScreen` 提及状态局部化/仅变化时更新，并将 `PersonScreen.build()` 的展示行归约结果缓存到 `PersonController`。
  - 抽象通用 `TextPromptDialog`，接管弹窗输入框 `TextEditingController` 生命周期，消除 `ConversationDrawer` 提前 `dispose()` 与 `ProfileScreen` 延迟 `300ms` 的脆弱做法。
  - 补全 `lib/ui/` 中遗漏的 `context.tr(...)` 包裹与 `lib/l10n_catalog.dart` 英文映射，集中管理服务端兼容版本常量，并新增静态本地化校验单测防止回退。
- **P0 — 交互布局一致性与抽屉/输入栏打磨**：
  - 引入响应式抽屉宽度计算（紧凑屏 `< 600dp` 保持全宽，中大屏 `>= 600dp` 上限 `420dp`）并应用于 `ConversationDrawer`、`WorkspaceDrawer`、`GroupWorkspaceDrawer` 与 `_PersonActivityDrawer`。
  - 扩展 `ErrorNotice` 支持可选操作按钮，替换群聊中的 `MaterialBanner`；在断线时提供满足 `>= 48dp` 触控热区的可点击重连提示条。
  - 优化 `ConversationDrawer`：改为显式 `TabController`，群聊 Tab 启用本地关键词过滤并保持搜索区高度与 `TabBar` 垂直位置稳定，为置顶/归档/分类筛选增加高亮提示与菜单勾选态，单聊列表支持触底自动分页加载。
  - 优化 `ChatComposer` 窄屏/大字号工具栏空间分配（取消思考深度按钮写死的 `width: 64`）、强化模型协议切换显式交互入口，并在点击欢迎页快捷提示词后展开并聚焦输入框。
- **P1 — 超大页面与输入组件模块化拆分**：
  - 将 `ManagementScreen` 按 4 个 Tab 拆分为独立模块（`lib/ui/management/`）并改为按 Tab 懒加载（进入页面仅请求当前 Tab 数据，切换时按需加载并缓存）。
  - 将 `lib/ui/person_screens.dart` 按页面职责拆入 `lib/ui/person/` 目录，保留 `person_screens.dart` 导出兼容既有引用。
  - 为 `ChatComposer` 抽离 `ComposerAdapter` 协议接口与语音/附件子模块，消除单聊/群聊/BOT 三端硬编码条件分支。
- **P2 — 核心状态层、API 层与三端壳层架构演进**：
  - 拆分 `StudioApi` 为核心请求客户端与分域 API 模块，并为工作区文件条目、管理端统计/日志/性能、能力条目等高频接口补齐强类型 DTO 模型。
  - 将 `AppController` 按业务域拆分为组合式子控制器（认证/服务器、会话列表与组织、Agent/模型目录、工作区、活跃会话），保留对外兼容的 Facade 接口并使高频 UI 组件按域细粒度订阅。
  - 抽象统一的三端聊天导航壳层 `ChatShell`（统一管理单聊、群聊、BOT 激活目标与共享左右抽屉），消除各页面重复的 `pushReplacement`/`removeRoute` 胶水逻辑，并为宽屏自适应布局奠定基础。

## Capabilities

### New Capabilities
- `app-architecture-modularity`: 规范客户端在状态机类型安全、弹窗资源生命周期、热路径渲染性能、大型页面/控制器/API 分域模块化、强类型 DTO 及统一聊天壳层导航上的结构约束。

### Modified Capabilities
- `mobile-ui-consistency`: 补充响应式抽屉宽度上限、统一带操作按钮的 `ErrorNotice`、可点击断线重连提示、会话抽屉群聊本地搜索/筛选态指示/自动分页、输入栏窄屏适配与欢迎提示聚焦，以及完整双语覆盖与自动化校验要求。

## Impact

- **UI 与组件层**：`lib/ui/theme.dart`、`lib/ui/home_screen.dart`、`lib/ui/group_chat_screen.dart`、`lib/ui/profile_screen.dart`、`lib/ui/management_screen.dart`（拆分为 `lib/ui/management/*`）、`lib/ui/person_screens.dart`（拆分为 `lib/ui/person/*`）、`lib/ui/agent_capabilities_screen.dart`、`lib/ui/agent_configuration_screen.dart`、`lib/ui/runtime_manager_screen.dart`、`lib/ui/hermes_channel_screen.dart`、`lib/ui/session_tasks_screen.dart`、`lib/ui/chat_shell.dart`（新增），以及 `lib/ui/widgets/` 下 `chat_composer.dart`、`conversation_drawer.dart`、`workspace_drawer.dart`、`composer_context_info.dart`、`chat_reading_view.dart`、`model_sheet.dart`、`text_prompt_dialog.dart`（新增）等。
- **状态与数据层**：`lib/state/app_controller.dart` 及其拆分子控制器、`lib/state/person_controller.dart`、`lib/data/studio_api.dart` 及分域 API/DTO、`lib/data/studio_protocol.dart`、`lib/l10n_catalog.dart`。
- **测试层**：补充 `test/l10n_audit_test.dart` 及对应组件/单元测试，并确保全部既有 68 个测试文件与 `flutter analyze` 持续通过。
