# Mac 真机验收（MacKit 与下游接入）

The 2026-09-01 acceptance was handed off from a Linux development host. That describes the historical session, not every future development machine. Run macOS builds and the relevant real user-path checks on an appropriate Mac; package tests or a source-only change do not establish installed-app acceptance.

## 本机红线（2026-09-01：一次验收把电脑打满）

这台 16GB Mac 上，代码目录里有成百上千份构建出来的安装包和更新器。系统会把它们登记成「也是应用」。验收动作稍重，就会让系统去注销整棵目录，风扇狂转、点不动、排队过百。

禁止：

1. **一次藏掉多个菜单栏图标再集体重开。** 找回窗只对正在测的那一个应用改偏好；测完立刻把图标可见写回开。不要五个一起藏。
2. **打开代码目录里的构建产物。** 只打开「应用程序」里正在用的那一份。打开构建目录会让系统把整棵工作区登记进去。
3. **用短应用名扫全机进程。** 系统注销扫描的命令行里会带上工作区里每一份安装包的名字；短名一扫就会命中那条超长注销命令，看起来像「应用还在跑」，接着再杀就会把扫描杀残、再被系统拉起来继续扫。只按精确进程名杀正在测的那一个。
4. **并行五路苹果编译、或一边编实时字幕一边点验收。** 实时字幕的模型库会单独把机器打满。

电脑已经卡死时：先停掉系统那条「注销工作区安装包」的扫描，把五个应用的菜单栏图标可见都写回开，只从「应用程序」打开用户日常在用的那几个。不要再为了验收把图标藏掉。细节与症状路由见全局「本机卡死：工作区安装包登记扫描」。

## 本包

As of 2026-12-03, the latest published tag is `v0.6.0`; recheck repository tags before a new migration. The later microphone sequencing and Local Network recovery work is source-only until a new version is published. For current product boundaries, see [README.md](../README.md); workspace maintainers also have the SharedPlatform MacKit architecture. The `v0.1.0`–`v0.1.4` releases were the original 2026-09-01 batch, not the current release list.

1. `swift test`（至少 `MacKitCoreTests`；含登录静默不弹恢复窗、时间窗内二次打开即使图标可见也出窗用例）
2. Xcode 把本包作为依赖加进一个空白菜单栏应用，只链接 `MacKitLaunchAtLogin`，确认没有被拉进 Sparkle
3. 再链接 `MacKitUpdater`，确认 Sparkle 才会进产物

For an independent permission consumer, run `scripts/check-external-permissions.sh` from this
checkout. Its default requires clean permission sources and consumer-check files, plus a commit already
on GitHub `main`, then
resolves that exact GitHub revision in a temporary SwiftPM project and tests Debug and Release on
the host architecture.
Pass a full commit SHA to check a specific source revision instead; this explicit mode does not assert
that it matches the current checkout or remains available remotely, because SwiftPM may use its cache.
The fixture checks public callback compatibility, unknown Local Network retry and first-microphone
refusal without opening a system alert. It is not
proof of a real permission prompt, an installed app or a released version. Test the check itself with
`python3 -m unittest discover -s scripts/tests -v`.

登录静默、隐藏图标资格及找回提示、**右键与配置窗功能对等（含检查更新）**、菜单栏主入口二次启动防呆以全局 `MACOS_APP_DEVELOPMENT_GUIDE.md` 为准；本包不往窗口里画「检查更新」按钮。

## 接入了菜单栏能力的应用（2026-09-01 源码已接）

每个应用先按该仓库工程描述重新生成 Xcode 工程，再构建并覆盖安装正在用的那份。不要手改生成出来的工程文件。

| 应用 | 藏图标后的找回面 | 检查更新 |
|---|---|---|
| 网页应用容器 | 已有主窗口 | 已有公开源 |
| 随手记 | 已有主窗口 | 已有公开源 |
| 摄像头镜像 | 镜子窗口（左键仍开镜子） | 已有公开源 |
| 实时字幕 | 已有主窗口 | 已有公开源 |
| Mac Resource Monitor | 轻量窗口，**不是**进程表；左键仍开表 | 已有公开源 |
| 智能输入小窗 | 轻量窗口，**不是**输入浮层 | 已有公开源 |
| 剪贴板历史 | 轻量窗口，历史浮层仍点外面关且不抢前台 | 按该应用既有渠道 |
| 常驻问答框 | 设置窗作找回；问答框仍常驻 | **自用版，没有公开源，禁止假装已是最新** |
| 邮件整理入口 | 小型主窗口，不是邮箱客户端 | 同上，自用版 |

逐项核对：

- 图标可见：右键菜单有应用声明的那些项；左键仍是该应用自己的主操作
- **右键有的项，配置 / 主窗口也有**（典型：检查更新、开机自启、退出）；藏图标后只开窗口仍能点「检查更新」
- 开机自启关掉后重新登录不启动；打开后会启动；系统还在等批准时开关不能显示成已开启，并有去登录项的入口
- 隐藏菜单栏图标后应用仍按约定运行，且**不会被系统因图标消失而顺手退出**；主窗口或轻量恢复窗能把图标找回来
- 图标隐藏后再从「应用程序」或 Spotlight 打开：恢复窗口到前台，第二次点击不能毫无反应
- 菜单栏即主入口：首次启动无程序窗口；就绪后约 60 秒内再次打开（图标仍可见）须出配置 / 主窗口
- 有公开更新源：有更新 / 已是最新 / 断网 三种结果都实测（菜单与窗口各走一遍入口）
- 没有公开更新源：点检查更新后说明这是自用版、没有公开更新源，不能显示已是最新

## 本机结果（2026-09-01）

公共包：`swift test` 17 项全过。只链开机自启的可执行文件不链接 Sparkle；链更新检查单元才会带上 Sparkle。解析图里仍会出现 Sparkle（包级依赖），验收看产物链没链，不看锁文件有没有这个名字。

本会话五款已装进「应用程序」（Debug 覆盖安装，版本与工程号一致）：

| 应用 | 已装 | 藏图标找回 | 检查更新 |
|---|---|---|---|
| 智能输入小窗 | 1.1.1 (6) | 已出示找回窗（不是输入浮层） | 有公开源，未逐项点三种网络结果 |
| 摄像头镜像 | 1.0.8 (9) | 未再藏图标（左键仍开镜子；一次藏多个会把本机打满） | 有公开源，未逐项点 |
| 实时字幕 | 0.3.1 (16) | 已出示主窗口（不是悬浮字幕） | 有自己的公开源，未逐项点 |
| 常驻问答框 | 0.2.28 (31) | 未再藏图标 | **已弹出**「This is a personal build with no public update channel.」，不是「已是最新」 |
| 邮件整理入口 | 0.3.1 (2) | 此前已出示小型主窗口 | 同一套自用版检查器；点检查更新会出模态。附件应用的提示窗截图工具看不见。不要跑会拉起宿主的 XCTest |

未测：开机自启「关/开后重新登录」；公开源三种网络结果。不要为了补藏图标项再一次改多个应用的图标可见。

另一路正在发的网页应用容器 / 随手记 / 剪贴板历史 / Mac Resource Monitor：本会话不重装、不抢发版。

<!-- 该文档整理/压缩于 2026-09-05 -->
