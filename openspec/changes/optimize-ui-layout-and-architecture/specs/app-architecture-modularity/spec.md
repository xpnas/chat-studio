# Spec Delta: app-architecture-modularity

## Purpose

规范客户端在输入状态机类型安全、弹窗控制器生命周期、热路径渲染性能、超大页面与核心状态/API 分域拆分、强类型数据模型以及三端统一聊天壳层导航上的架构质量约束。

## ADDED Requirements

### Requirement: 输入状态机使用强类型枚举且抽象三端协议适配器
`ChatComposer` 的内部操作状态 SHALL 使用强类型枚举 `ComposerPhase` 表达，禁止使用本地化显示文本作为条件判断依据；`ChatComposer` 与单聊、群聊、BOT 三端状态控制器的交互 SHALL 通过统一的适配器接口解耦，不再在组件内散落三端分支判断。

#### Scenario: 语言切换期间中止语音录音
- **WHEN** 用户正在录音或准备录音且应用切入后台或语言设置变化
- **THEN** `ChatComposer` 基于枚举状态准确执行取消录音并重置为空闲态，不受文案文本差异影响

#### Scenario: 三端聊天复用输入栏适配器
- **WHEN** 单聊、群聊或 BOT 页面挂载 `ChatComposer`
- **THEN** 各自通过对应的适配器提供发送、停止、模型选择与待处理交互状态，组件内部不直接分支判断三种控制器类型

### Requirement: 带输入框的模态弹窗统一托管控制器生命周期
所有包含单行文本输入的模态弹窗（包括重命名对话、创建分类、修改用户名/密码等）SHALL 通过独立的有状态弹窗组件在自身的 `State.dispose()` 中释放 `TextEditingController`，禁止在 `showDialog` 返回后同步调用 `dispose()` 或依赖固定毫秒延迟释放。

#### Scenario: 重命名或创建分类弹窗关闭后无资源报错
- **WHEN** 用户打开重命名对话或创建分类弹窗并点击确认或取消关闭弹窗
- **THEN** 退场动画期间与结束后均不触发 `TextEditingController was used after being disposed` 异常

### Requirement: 热路径消除无效重建与 build 内重计算
客户端聊天与输入高频组件 SHALL 避免无意义监听和在 `build()` 中执行重归约：`ComposerContextInfo` 不得监听文本输入逐字变更；`GroupChatScreen` 仅在 `@` 提及匹配状态实际改变时刷新提及面板；`PersonScreen` 展示行归约结果 SHALL 由控制器缓存，而非每次 `build()` 新建临时 `ChatTimeline` 计算。

#### Scenario: 用户在单聊输入文字时不重建上下文用量栏
- **WHEN** 用户在已有单聊会话的输入框中连续键入字符
- **THEN** `ComposerContextInfo` 不因普通文本输入触发额外重建

#### Scenario: 群聊普通输入不触发消息列表全量重绘
- **WHEN** 用户在群聊输入不含 `@` 提及变化的新字符
- **THEN** `GroupChatScreen` 消息列表不因输入内容变化而全量 `setState` 重建

#### Scenario: BOT 对话构建时复用缓存时间线行
- **WHEN** `PersonScreen` 在滚动或局部刷新期间触发 `build()`
- **THEN** 直接读取 `PersonController` 缓存的归约展示行，仅在消息或流式内容变更时重新计算

### Requirement: 管理后台与 BOT 页面按模块拆分并支持按需懒加载
`ManagementScreen` 的四个管理标签页 SHALL 拆分为独立子模块且采用按 Tab 懒加载策略：进入页面仅请求当前激活 Tab 所需接口，切换到其他 Tab 时再按需加载并缓存；`person_screens.dart` 中的列表、对话、活动抽屉、协作详情、任务详情与发起表单 SHALL 拆分为独立文件并保持原有导出兼容。

#### Scenario: 打开管理后台首屏不触发全量 14 接口并发
- **WHEN** 用户进入 `ManagementScreen` 默认首屏（Runtime/Agents Tab）
- **THEN** 客户端仅请求当前 Tab 必需的接口，不提前并发请求日志、用量或全局设置接口

#### Scenario: 切换到管理后台其他 Tab 时按需加载
- **WHEN** 用户首次点击切换到“模型”“诊断”或“设置” Tab
- **THEN** 对应 Tab 触发一次数据加载并展示结果，再次切换回已加载 Tab 时保留缓存不重复请求（支持手动刷新）

### Requirement: 核心状态层与 API 层分域解耦并提供强类型数据模型
`StudioApi` SHALL 拆分为底层 HTTP/鉴权核心客户端与分域 API 模块，工作区文件条目、文件内容、管理端用量/日志/性能及能力记录等高频响应 SHALL 解析为强类型不可变数据模型；`AppController` SHALL 将认证、会话列表、Agent 目录、工作区与活跃会话拆分为独立子控制器组合协同，对外保留兼容的门面接口并支持组件按域细粒度订阅。

#### Scenario: 工作区与管理端接口返回强类型模型
- **WHEN** 客户端读取工作区目录列表或管理端运行时统计
- **THEN** 数据层将响应映射为强类型模型并在 `fromJson` 内统一字段兼容逻辑，UI 层不直接读取裸 `Map` 字段名

#### Scenario: 仅刷新单聊流式内容时不触发无关订阅者重建
- **WHEN** 当前单聊正在流式输出新 token 片段
- **THEN** 仅订阅活跃会话或工作区状态的对应局部组件响应刷新，不因单全局通知扇出导致无关子域重复处理

### Requirement: 三端聊天共用统一导航壳层
客户端 SHALL 提供统一的 `ChatShell` 容器管理单聊、群聊与 BOT 三种激活会话目标及共享左右抽屉协调逻辑，消除各聊天页重复的 `Navigator.pushReplacement` 与 `removeRoute` 路由清理代码，并支持在宽屏视口下扩展自适应导航布局。

#### Scenario: 在三端聊天类型之间切换会话
- **WHEN** 用户在左侧抽屉中从单聊切换到群聊或 BOT（或反向切换），或退出到新单聊
- **THEN** 由统一壳层平滑切换当前激活会话目标并正确更新右侧抽屉上下文，不依赖多层路由栈堆叠与手动 `removeRoute` 清理
