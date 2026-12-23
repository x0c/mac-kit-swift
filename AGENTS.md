<!-- managed:inherited-agents:start -->
<!-- source: ~/Codes/SharedPlatform/AGENTS.md -->
# SharedPlatform

跨产品共享平台组件与统一标准入口。所有跨产品基础能力以本目录文档和组件代码为权威，产品仓不得另起一套等价标准。

Shared engineering standards: [Go](~/Codes/_standards/go.md) · [existing Java maintenance](~/Codes/_standards/java.md).

## 迁移执行约束

- 跨产品能力只保留一套权威实现；允许破坏性迁移，不为旧实现保留平行标准或长期兼容层。具体口径见 [共享组件统一标准](~/Codes/SharedPlatform/docs/UNIFIED_COMPONENT_STANDARDS.md)。
- 公共组件架构定稿后直接进入代码迁移，文档只同步已经实现或明确约束的事实，不能用持续补设计文档代替实现。
- 每次下游迁移必须同时删除本地重复实现，完成测试、发布和真实部署验证；不能只接入依赖后保留两套代码路径。

## 版本管理

每个组件是独立私有仓库（`Max/<组件名>`），本目录根文件与 `docs/` 由 `Max/shared-platform` 管理，组件目录在根仓 `.gitignore` 中排除。远端统一为 `ssh://git@forgejo.caozc.top:2222/Max/<组件名>.git`；新增组件必须同时建私有远端并首次推送，不允许游离于版本管理之外的工作副本。`go-authkit`、`go-events`、`go-dedup`、`go-objectstore` 仍是公开仓库，切换为私有需要先给全部消费方配置 `GOPRIVATE` 与凭据，属待定决定，不得单方面改可见性。

## 文档导航

- [docs/SHARED_MODULE_MIGRATION_PLAN.md](~/Codes/SharedPlatform/docs/SHARED_MODULE_MIGRATION_PLAN.md)：当前共享模块迁移执行计划；剩余消费者、优先级、未提交工作保护、CI/部署阻塞、分步验收证据与明确不做的范围。开始下一轮迁移或评估“还有什么没做”前必读。
- [docs/UNIFIED_COMPONENT_STANDARDS.md](~/Codes/SharedPlatform/docs/UNIFIED_COMPONENT_STANDARDS.md)：新增、评审或迁移任一跨产品公共组件，或排查共享模块 CI / Docker 构建前必读；统一配置、鉴权、健康检查、错误、重试、发布和迁移口径。
- [docs/GO_EVENTS_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/GO_EVENTS_ARCHITECTURE.md): Materialized events, Kafka/Avro/Schema Registry boundaries, product-owned consumer commits, downstream completion evidence, and replay verification.
- [docs/GO_DEDUP_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/GO_DEDUP_ARCHITECTURE.md)：新增、评审或迁移文本/图像去重指纹、本地整理 CLI 前必读。
- [docs/GO_LLMCLIENT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/GO_LLMCLIENT_ARCHITECTURE.md)：Go 网关客户端的 Chat、System One、传输与错误边界，以及私有依赖的镜像构建交付。
- [docs/GO_SERVICEKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/GO_SERVICEKIT_ARCHITECTURE.md): Go service configuration, health checks, shutdown, worker lifetime, persistent-work progress checks, and basic PostgreSQL connections.
- [docs/GO_SRE_ENTERPRISE_DESIGN.md](~/Codes/SharedPlatform/docs/GO_SRE_ENTERPRISE_DESIGN.md)：Go 后端舰队企业级 SRE 与 `go-servicekit` 演进设计（`obs` 统一结构化日志/OTel/Prometheus RED/内网 `pprof`、`resilience` 熔断与过载保护、`retry` 指数退避+Jitter、`healthz` `/livez`+`/readyz` 拆分、`pgpool` 指标与 `statement_timeout`）；改造或接入 Go 服务可观测性与防雪崩能力前必读。
- [docs/GO_OBJECTSTORE_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/GO_OBJECTSTORE_ARCHITECTURE.md)：新增、评审或迁移 Go 对象存储、S3 兼容后端、流式读写与签名能力前必读；产品键布局、授权、媒体派生和 GC 留在产品侧。
- [docs/PUSHCENTER_GO_SDK_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/PUSHCENTER_GO_SDK_ARCHITECTURE.md)：新增、评审或迁移后端服务调用 PushCenter 前必读。
- [docs/WEB_UI_KIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/WEB_UI_KIT_ARCHITECTURE.md)：新增、评审或迁移后台/控制台 Web UI 到共享设计系统（GitHub Release 公开分发 `@x0c/ui` / `@x0c/tokens` 与 Forgejo 私有 `@caozc/brand` 及运行时 `theme.css`）前必读。
- [docs/BILLING_PLATFORM_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/BILLING_PLATFORM_ARCHITECTURE.md)：多应用内购、账本、权益引擎（`BillingCenter`）与跨 Apple 客户端 SDK（`billing-kit-swift`）架构设计。
- [docs/SWIFT_AGENTKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_AGENTKIT_ARCHITECTURE.md)：新增、评审或迁移与 `go-agentloop` 对齐的跨 Apple 平台流式 Agent Loop SDK 与开放 SwiftUI 对话壳层（`agent-kit-swift`）前必读。
- [docs/AGENTLOOP_TOOLSET_DESIGN_GUIDE.md](~/Codes/SharedPlatform/docs/AGENTLOOP_TOOLSET_DESIGN_GUIDE.md)：接入 go-agentloop / agent-kit-swift 设计业务工具集前必读；最小权限、极简正交收敛、只读探索+结构化提案与模型易用性规范。
- [docs/SWIFT_STREAM_MARKDOWN_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_STREAM_MARKDOWN_ARCHITECTURE.md)：新增、评审或迁移零依赖流式 Markdown 解析与 TextKit 1 渲染包（`stream-markdown-swift`）前必读；与商业编辑引擎 `markdown-kit-swift` 形成两档唯二真源。
- [docs/SWIFT_APPLE_UI_KIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_APPLE_UI_KIT_ARCHITECTURE.md)：Apple 开放式 SwiftUI 主题令牌与复合 UI 壳层（`apple-ui-kit-swift`，含 `AppleUITheme` + `AppleUIChrome`）架构边界；新增或迁移跨应用设置页/Paywall/反馈壳层前必读。
- [docs/SWIFT_CLIENTKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_CLIENTKIT_ARCHITECTURE.md)：新增、评审或迁移 Apple 客户端登录、Bearer 请求、单飞刷新、网络状态、离线写队列基础设施前必读。
- [docs/SWIFT_CONFIGKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_CONFIGKIT_ARCHITECTURE.md)：新增、评审或迁移跨 Apple 应用远程配置、Ed25519 防篡改/防回滚与版本门控前必读。
- [docs/SWIFT_DIAGNOSTICKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_DIAGNOSTICKIT_ARCHITECTURE.md)：新增、评审或迁移分层诊断日志（双槽环形磁盘日志 + 脱敏导出）与双代 `MetricKit` 收集/上报前必读。
- [../_standards/workspace-docs/swift-docs/offline-first-sync.md](~/Codes/_standards/workspace-docs/swift-docs/offline-first-sync.md)：给共享客户端包增补离线队列能力、或评估下游应用是否该接入队列骨架前必读。**关键裁定**：当前骨架只有「顺序重放 + 失败即抛」，接入前必须先补失败分级、退避与终态判定，否则下游接入即能力倒退。
- [docs/SWIFT_LOCATIONKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_LOCATIONKIT_ARCHITECTURE.md)：新增、评审或迁移 Apple 客户端位置变化检测、圆形地理围栏、授权阶梯、坐标转换、历史轨迹聚类、柔性日期解析前必读。
- [docs/SWIFT_WEATHERKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_WEATHERKIT_ARCHITECTURE.md)：新增、评审或迁移跨 Apple 客户端客观高山气象预报、冰冻层/雪线估算、多年历史气候统计、持久化缓存及远程代理契约（`weather-kit-swift` / `OutdoorWeatherKit`）前必读。
- [docs/SWIFT_MACKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_MACKIT_ARCHITECTURE.md)：新建、抽取、接入、评审、排查或接手真机验收 macOS 共享基础能力（开机自启、菜单栏生命周期、藏图标后的找回、浮层点外面关、更新检查、发版脚本、新应用模板），或评估某段应用代码该不该迁进公共库前**必读**。不读会把登录网络包和菜单栏生命周期混成一包、做成必须全套接入的基类、把配色圆角抽成跨产品组件库，或把第一批已接源码当成还没做而重做骨架。
- [go-authkit/AGENTS.md](~/Codes/SharedPlatform/go-authkit/AGENTS.md)：**统一用户身份鉴权库（唯一权威实现）**；新增/评审/排查任何服务的登录鉴权、JWT 校验、`X-User-Id` 信任，或 Sign in with Apple 服务端授权码换取/令牌撤销（子包 `appleauth`）前必读。Remote：`ssh://git@forgejo.caozc.top:2222/Max/go-authkit.git`
- [go-events/](~/Codes/SharedPlatform/go-events/)：Go 事件链路库；迁移 JotBox 事件生产、Kafka/Avro/Schema Registry 编解码和消费端解析时使用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/go-events.git`
- [go-dedup/](~/Codes/SharedPlatform/go-dedup/)：文本+图像去重指纹 SDK 与本地整理 CLI；迁移上传去重、agent 整理相册/文档时使用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/go-dedup.git`
- [go-agentloop/](~/Codes/SharedPlatform/go-agentloop/)：极简零依赖纯 Go Pi 风格流式 Agent Loop、标准 SSE 输出器（`SSEWriter`）与 `tavily` 联网搜索客户端；供跨产品 AI 对话/答疑后端复用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/go-agentloop.git`
- [agent-chat-ui/](~/Codes/SharedPlatform/agent-chat-ui/)：与 `go-agentloop` 配套的跨产品 React AI 对话侧栏与 SSE Hook 组件包（`@caozc/agent-chat`，发布至 Forgejo npm）。Remote：`ssh://git@forgejo.caozc.top:2222/Max/agent-chat-ui.git`
- [agent-kit-swift/](~/Codes/SharedPlatform/agent-kit-swift/)：与 `go-agentloop` 契约对齐的跨 Apple 平台（iOS 18+ / macOS 15+，Swift 6）流式 Agent SDK（`AgentKitCore` + `AgentKitTools` + `AgentKitSession` 零外部依赖；`AgentKitUI` 默认复用 `StreamMarkdownUI`，含 `Examples/AgentKitDemo`）；架构见 [docs/SWIFT_AGENTKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_AGENTKIT_ARCHITECTURE.md)。Remote：`ssh://git@forgejo.caozc.top:2222/Max/agent-kit-swift.git`
- [stream-markdown-swift/](~/Codes/SharedPlatform/stream-markdown-swift/)：零依赖 Swift 6 流式 Markdown 解析与 TextKit 1 高性能渲染 SDK（`StreamMarkdownCore` + `StreamMarkdownUI` + `StreamMarkdown`，iOS 17+ / macOS 14+）；架构见 [docs/SWIFT_STREAM_MARKDOWN_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_STREAM_MARKDOWN_ARCHITECTURE.md)。Remote：`ssh://git@forgejo.caozc.top:2222/Max/stream-markdown-swift.git`
- [go-llmclient/](~/Codes/SharedPlatform/go-llmclient/)：Go 大模型网关客户端：`/chat/completions`、JSON 模式与 `/systemone` 决策。Remote：`ssh://git@forgejo.caozc.top:2222/Max/go-llmclient.git`
- [go-servicekit/](~/Codes/SharedPlatform/go-servicekit/)：Go 服务基础包；迁移环境变量解析、`/healthz`、HTTP server、worker 生命周期、PostgreSQL pool 和重试工具时使用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/go-servicekit.git`
- [push-center-go/](~/Codes/SharedPlatform/push-center-go/)：PushCenter Go SDK；迁移后端服务推送调用时使用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/push-center-go.git`
- [web-ui-kit/](~/Codes/SharedPlatform/web-ui-kit/)：公开共享前端设计系统（`@x0c/ui` 与 `@x0c/tokens`，通过 GitHub Release 不可变 `.tgz` 压缩包免鉴权分发），含 Flat Monochrome Token、可选 Geist 字体、基础原语、后台外壳模式及预览 Playground。公开真源 `https://github.com/x0c/web-ui-kit`。
- [caozc-brand/](~/Codes/SharedPlatform/caozc-brand/)：私有 `caozc` 品牌层（`@caozc/brand`，发布至 Forgejo npm），提供 `CaozcMark`、`CaozcWordmark`、`CaozcBrandMark` 与 `CaozcBrandLockup`。Remote：`ssh://git@forgejo.caozc.top:2222/Max/caozc-brand.git`
- [apple-ui-kit-swift/](~/Codes/SharedPlatform/apple-ui-kit-swift/)：Apple 开放式 SwiftUI 主题令牌与复合 UI 壳层（`AppleUITheme` + `AppleUIChrome`，支持 `@Environment(\.appTheme)` 换肤与 `*Style` 协议逃生舱，零业务 SDK 依赖）；架构见 [docs/SWIFT_APPLE_UI_KIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_APPLE_UI_KIT_ARCHITECTURE.md)。Remote：`ssh://git@forgejo.caozc.top:2222/Max/apple-ui-kit-swift.git`
- [auth-kit-swift/](~/Codes/SharedPlatform/auth-kit-swift/)：Apple `AuthCenter`（`id.caozc.com`）OIDC PKCE 客户端与零耦合 `AuthTokenProvider` 协议（`AuthCenterKit`）；供 NeatAuth、Ping 等共用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/auth-kit-swift.git`
- [billing-kit-swift/](~/Codes/SharedPlatform/billing-kit-swift/)：Apple 内购与权益统一 Swift SDK（StoreKit 2 + Ed25519 离线快照校验）；架构见 [docs/BILLING_PLATFORM_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/BILLING_PLATFORM_ARCHITECTURE.md)。Remote：`ssh://git@forgejo.caozc.top:2222/Max/billing-kit-swift.git`
- [client-kit-swift/](~/Codes/SharedPlatform/client-kit-swift/)：Swift 客户端基础包；迁移 Apple 客户端会话、单飞刷新、Bearer 请求、网络状态、可靠离线写队列基础设施时使用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/client-kit-swift.git`
- [config-kit-swift/](~/Codes/SharedPlatform/config-kit-swift/)：极简远程配置与版本门控包（`ConfigKit` + `tools/configsign`）；提供 Ed25519 验签、防回滚、ETag 缓存与零隐私采集门控。Remote：`ssh://git@forgejo.caozc.top:2222/Max/config-kit-swift.git`
- [diagnostic-kit-swift/](~/Codes/SharedPlatform/diagnostic-kit-swift/)：分层诊断与可观测性包（`DiagnosticCore` 零网络脱敏导出 + `DiagnosticUpload` 按需 MetricKit 上报）。Remote：`ssh://git@forgejo.caozc.top:2222/Max/diagnostic-kit-swift.git`
- [document-kit-swift/](~/Codes/SharedPlatform/document-kit-swift/)：Apple 跨应用文档生命周期与文件协调 Swift SDK（`DocumentKit`，含 2 秒防抖自动保存调度、FIFO 串行协调 I/O、排 `.attrib` 与 `.sb-*` 200ms 稳态判定的 `NSFilePresenter`+vnode 监听、保守行级三方合并、无覆盖独占发布冲突副本与恢复快照）；供 NeatMark、NeatEditor 等共用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/document-kit-swift.git`
- [location-kit-swift/](~/Codes/SharedPlatform/location-kit-swift/)：Swift 定位采集内核；迁移 Apple 客户端位置变化检测、圆形地理围栏（`GeofenceMonitor`）、授权阶梯、坐标转换、历史轨迹聚类、柔性日期解析时使用。Remote：`ssh://git@forgejo.caozc.top:2222/Max/location-kit-swift.git`
- [markdown-kit-swift/](~/Codes/SharedPlatform/markdown-kit-swift/)：私有闭源 Markdown 引擎与原生 TextKit 2 渲染/编辑组件（`NeatMarkCore` + `NeatMarkdownKit`，含只读预览与全功能实时编辑双档位）；供 NeatMark 与 NeatEditor 商业版接入。架构、包结构、tag 锁定与引擎/产品差异闸门见 [docs/SWIFT_MARKDOWNKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_MARKDOWNKIT_ARCHITECTURE.md)。Remote：`ssh://git@forgejo.caozc.top:2222/Max/markdown-kit-swift.git`
- [mac-kit-swift/](~/Codes/SharedPlatform/mac-kit-swift/)：macOS 应用基础包；迁移开机自启、菜单栏生命周期、浮层点外面关、权限检查或新开 Mac 应用脚手架时使用。公开依赖 `https://github.com/x0c/mac-kit-swift`。内网镜像 `ssh://git@forgejo.caozc.top:2222/Max/mac-kit-swift.git`。架构见 [docs/SWIFT_MACKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_MACKIT_ARCHITECTURE.md)。

- [voice-kit-swift/](~/Codes/SharedPlatform/voice-kit-swift/)：跨 Apple 平台（macOS 14+ / iOS 17+，Swift 6）流式语音输入 SDK（`VoiceKit`，原生支持 Gemini 3.5 Transcribe Live Smart 模式自纠错与语音编辑、`LLMPlatform` 网关控制面临时令牌、DashScope、Soniox、双轨文本缓冲与 500ms 前置环形音频采集）；首发接入 NeatInput（OpenInput）。Remote：`ssh://git@forgejo.caozc.top:2222/Max/voice-kit-swift.git`
- [weather-kit-swift/](~/Codes/SharedPlatform/weather-kit-swift/)：跨 Apple 平台（iOS 17+ / macOS 14+，Swift 6）客观高山气象 SDK（`OutdoorWeatherKit`，含 `OpenMeteoWeatherProvider`、`RemoteWeatherProxyProvider`、`FallbackOutdoorWeatherProvider`、`CachingOutdoorWeatherProvider`、`FileWeatherCacheStore` 与装配工厂）；首发接入 Trailore。架构见 [docs/SWIFT_WEATHERKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_WEATHERKIT_ARCHITECTURE.md)。Remote：`ssh://git@forgejo.caozc.top:2222/Max/weather-kit-swift.git`
- [subswap-kit-swift/](~/Codes/SharedPlatform/subswap-kit-swift/)：Subswap 配额快照模型、解码排序与同心圆环 SwiftUI 组件库；供独立客户端与只读宿主端共用。公开依赖 `https://github.com/x0c/subswap-kit-swift`。内网镜像 `ssh://git@forgejo.caozc.top:2222/Max/subswap-kit-swift.git`。架构见 [docs/SWIFT_SUBSWAPKIT_ARCHITECTURE.md](~/Codes/SharedPlatform/docs/SWIFT_SUBSWAPKIT_ARCHITECTURE.md)。
- [backend-template-java/](~/Codes/SharedPlatform/backend-template-java/): Existing Java template for maintenance and migration reference only. New services follow the [global platform constraints](~/.config/agentsync/AGENTS.md#coding-data-and-repository-changes).。Remote：`ssh://git@forgejo.caozc.top:2222/Max/backend-template-java.git`

<!-- managed:inherited-agents:end -->

# MacKit（macOS 应用基础包）

本仓库是跨 macOS 应用的行为机制包。公开 Remote：`https://github.com/x0c/mac-kit-swift`。下游只依赖 GitHub tag，禁止用本地路径作为发布形态。架构权威：[../docs/SWIFT_MACKIT_ARCHITECTURE.md](../docs/SWIFT_MACKIT_ARCHITECTURE.md)（SharedPlatform 根文档）。

## 硬约束

- 一项能力一个 product；未引用的不进产物。
- 库不自动加菜单项、设置页、快捷键或程序坞入口。
- 普通菜单和设置不内置用户可见默认文案；既有权限引导的文案与调用范围见架构文档。
- 不抽配色、圆角数值、成品按钮。
- 待系统批准的开机自启不能显示成已开启。
- 没有公开更新源的应用不要依赖 `MacKitUpdater`；检查结果用 `PersonalBuildUpdateChecker` 得到「没有公开更新源」，由应用自己写说明。
- 藏图标必须另有恢复窗口；点外面就关的浮层不能当恢复面。
- 产品与最低系统以 `Package.swift` 为准；新应用模板位于 `templates/MenuBarAppTemplate/`。已发布版本与下游状态见架构文档。
- 左键有主操作时，不要把菜单赋给状态项，否则左键会变成弹菜单。

## 文档导航

- [README.md](README.md) / [README.zh-CN.md](README.zh-CN.md)：改安装说明或产物边界前必读。
- [docs/MAC_ACCEPTANCE.md](docs/MAC_ACCEPTANCE.md)：独立权限消费者检查、Mac 真机与下游验收边界，以及菜单栏验收的资源和数据保护。
