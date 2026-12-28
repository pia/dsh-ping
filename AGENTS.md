# AGENTS.md — 给续改 AI / 开发者的手册

本文件面向接下来要继续修改 **dsh-ping** 的 AI 或开发者：先读完本文件，再动代码。
本机环境相关的路径与操作（源码在哪个盘、DSH 装在哪、怎么同步到本地安装副本）放在同目录的 `AGENTS.local.md`（已 gitignore，不会推到 GitHub）；如果你们那边没有这个文件，向用户确认本地源码与安装副本的位置即可。

## 1. 项目是什么

- **dsh-ping**：DeepSeek Harness（DSH）的 Windows 桌面提醒插件。主对话一轮回复**正常完成**时，在屏幕右下角弹出置顶提醒窗（标题 = 该对话的会话标题），播放轻柔提示音；最多同时显示 3 条，自下而上堆叠，多出的提醒排队；关闭任意一条后上方提醒平滑下落补位，并补上队列里的下一条。
- 仓库：<https://github.com/pia/dsh-ping>（Public，MIT）。
- 当前版本：**1.4.1**（见 `package.json`）。包名 = bundle 名 = 插件行 id = `dsh-ping`。
- 运行要求：Windows；DSH `^0.4.0-rc.1`（在 `0.4.0-rc.1` 上验证）；使用系统自带的 **Windows PowerShell 5.1 + WPF**，无第三方依赖、无构建脚本。
- 已实现能力：
  - 监听 `session/event` 的 `turn/end`（`reason.kind === 'completed'`）；跳过 `subagent` / `side` 会话；中止、出错不提醒。
  - **正在看的会话不提醒，点进去的会话自动收起提醒**：`client.js` 上报当前可见且聚焦的会话（`selection` 变化 + `window` focus/blur + `document` visibilitychange → `POST /__dsh-ping/viewing`）；Host 记住 `viewingSessionId`。完成事件若正好是这个会话则跳过；用户在侧栏手动点进某个会话（或重新聚焦显示该会话的 DSH 窗口）时，Host 调用 `notifier.dismiss(sessionId)`，弹窗宿主立即关闭该会话的可见提醒并移除队列中的同会话副本，不发声、不跳转，其余提醒正常补位。
  - 标题用 `ctx.get('sessionTitle')?.get(session)?.title`，为空回落「对话已完成」。
  - 弹窗：右下角置顶、自下而上堆叠、**最多 3 条可见**、只有「关闭」/「查看」或点进对应会话能收起（Alt+F4 / WM_CLOSE 会被拦截）、不自动消失；关闭中间一条后上方平滑下落补位，再有空位时从 FIFO 队列补入下一条。
  - **同项目去重**：去重键取该会话的 `session.header.cwd`（标准化为小写、正斜杠、去掉末尾斜杠）；没有 cwd 时回落到 `session:<id>`。只要同一个去重键还有提醒窗可见或在队列中，后续完成事件就被忽略（不弹窗、不发声、不入队）；该提醒被「关闭」或「查看」收起后，下一次完成才可再次提醒（`session:<id>` / `title` 兜底只用于没有 project 的旧协议输入）。
  - 自动跟随主显示器工作区/分辨率变化：远程控制（UU远程等）连接或断开时虚拟显示器可能改变屏幕尺寸，已显示的提醒会重新贴到新的右下角，新提醒直接用新坐标（不再使用启动时缓存的矩形）。
  - 正文 `BodyText` 必须 `TextWrapping="Wrap"`（否则 380 px 宽的卡片会把最后几个字截掉；正文占两行，行高 17 px，卡片高度不变）。
  - 弹窗按钮：`查看` 在 `关闭` 左侧。点「查看」→ 先用 `DshPingWindow.Activate(DSH_PING_APP_PATH)` 把 DSH 主窗口恢复到前台并置顶到最前（恢复最小化/隐藏，临时 `HWND_TOPMOST`，成功后 `HWND_NOTOPMOST`，不永久固定总在最前），再广播打开对应会话，并**自动关闭这一条提醒窗**（上方提醒随即下落补位、队列有空位时补入下一条）；`关闭` 只关窗不跳转。
  - 提示音 `assets/chime.wav`：D 大调四音上行琶音（D5→F#5→A5→D6，约 1.9 s），由 `scripts/make_chime.py` 合成。
  - 静音配置：插件行 `config: { sound: false }`。

## 2. 架构与数据流

```
DSH Host 进程
  session/event: turn/end(completed)
        │ index.js: isCompletionEvent + 正在查看则跳过
        │           否则 resolveTitle + projectKey → notifier.notify({title, id, project})
        ▼
  notify.js  PopupNotifier ── stdin notify {"title":"…","id":"…","project":"…"} ─────▶ popup.ps1
        ▲                     stdin dismiss {"action":"dismiss","sessionId":"…"} ───▶ │ (PowerShell/WPF 单进程)
        │ stdout JSON {"action":"open","sessionId":"<sessionId>"} ◀───────────────────┘ 用户点「查看」；popup 先唤回/置顶 DSH
        │
        ├─▶ SSE 广播  GET /__dsh-ping/events  (event: session / data: {"sessionId":"…"})
        │        │
        │        ▼
        │   client.js（页面半区，inject: ['uiWorkspace']）
        │        ├─ 收到 session：ctx.uiWorkspace.openSession(sessionId) + raiseWindow()
        │        ├─ raiseWindow(): dshDesktop.window.raise/restore/show/focus
        │        │                否则 POST /__dsh-ping/raise（Host 重新拉起 app）
        │        └─ 当前会话/焦点变化：POST /__dsh-ping/viewing {sessionId}
        │                           └─ Host 更新 viewingSessionId；非空则 notifier.dismiss(id)
        │
        └─ raise 路由：POST /__dsh-ping/raise → raiseDesktopWindow()
```

### 文件职责

| 文件 | 职责 |
| --- | --- |
| `index.js` | Host 插件入口：监听 `session/event`、读标题、算项目键、发提醒；记录正在查看的会话并跳过其提醒；注册 SSE、raise、viewing 路由；把 `查看` 的会话 id 广播出去 |
| `notify.js` | 事件判定 `isCompletionEvent`、标题 `resolveTitle`、项目键 `projectKey`/`normalizeProjectPath`、正在查看判断 `isSessionBeingViewed`、viewing 请求解析 `parseViewingRequest`、协议编码 `encodePopupLine`/`encodeDismissLine`、弹窗宿主连接 `PopupNotifier` |
| `client.js` | Client 半区：`EventSource` 订阅 SSE，收到 `session` 事件调 `ctx.uiWorkspace.openSession(id)` 并唤回窗口；订阅当前会话选择和焦点/可见性并 POST `/viewing`；不注册任何 UI |
| `popup.ps1` | 原生 WPF 弹窗宿主（单进程多窗口）：项目去重、最多 3 条可见 + FIFO 队列、堆叠/补位动画、处理 dismiss 自动收起可见/排队提醒、原生激活并置顶 DSH、按钮、提示音、stdin/stdout 协议 |
| `assets/chime.wav` | 提示音（`scripts/make_chime.py` 生成，勿手改） |
| `scripts/make_chime.py` | 合成 `assets/chime.wav` |
| `scripts/test-notify.mjs` | Host 纯逻辑单元测试（事件判定、标题、项目键、查看状态解析、协议编码） |
| `scripts/test-host.mjs` | Host 路由/事件测试（mock ctx + mock PopupNotifier：viewing 参数校验、当前查看会话跳过提醒、清空后恢复提醒、dismiss 调用、超长 body 413） |
| `scripts/test-client.mjs` | Client 半区单元测试（mock window/document/EventSource/fetch/selection：上报查看会话、失焦/隐藏清空、SSE 跳转、dispose 清理） |
| `scripts/verify-popup.ps1` | 弹窗宿主自检（几何、按钮顺序、WM_CLOSE、同项目去重、3 条上限/FIFO 队列、补位、自动收起可见/排队提醒、查看输出、退出） |
| `scripts/invoke-toast-button.ps1` | 自检辅助：用新的 PowerShell 进程经 UI Automation 点击指定提醒窗的按钮，避免长驻测试进程在锁屏桌面上卡死在 UIA 调用里 |
| `scripts/preview.mjs` | 手动预览（带声音、三条；点查看打印假会话 id 并关闭该条提醒） |
| `package.json` | `dsh.bundle.patch`、`dsh.client`、exports、files、engines、版本 |
| `cordis.patch.yml` | 插入插件行 `id: dsh-ping, name: dsh-ping` |
| `locale/*.json`、`icon.svg` | 插件管理器显示元数据与图标 |
| `docs/screenshots/*.png` | README 用的模拟效果截图（`notifications.png` 堆叠、`reflow.png` 补位前后、`single-toast.png` 单条；通过 HTML + headless Chrome 渲染的合成图，标题为虚构示例） |
| `README.md` | 面向用户/安装者的说明（安装、配置、验证、限制） |
| `AGENTS.local.md` | 本机环境笔记（gitignore，不公开） |

### Host 半区（`index.js`）

- `export function apply(ctx, config = {})`；**不要加** `export const inject = [...]`（历史上静态 inject 会包一层 fiber，让 HMR 更难热更；标题服务用 `ctx.get('sessionTitle')` 在调用时取即可）。
- `ctx.on('session/event', (session, event) => …)`：
  - `event.type === 'turn/end'` 且 `event.data.reason.kind === 'completed'`；
  - 排除 `session.header.origin === 'subagent'` 与 `'side'`；
  - 若 `isSessionBeingViewed(viewingSessionId, session)` 为真，直接跳过本次提醒（用户正看着该会话，不再弹窗/发声）；
  - `notifier.notify({ id: String(session.id ?? ''), title: resolveTitle(ctx, session), project: projectKey(session) })`。
  - 项目键由 `session.header.cwd` 标准化得到（`C:\Work\Demo\` 与 `c:/work/demo` 都是 `c:/work/demo`）；会话没有 cwd 时用 `session:<id>`，连 id 都没有时为空串（弹窗用 title 兜底）。
- `ctx.inject(['webServer'], (webCtx) => { … })` 内注册路由，清理放进 `webCtx.effect(() => () => { … }, 'dsh-ping: routes')`：
  - `GET /__dsh-ping/events`：SSE。响应头 `content-type: text/event-stream; charset=utf-8`、`cache-control: no-cache, no-transform`、`connection: keep-alive`、`x-accel-buffering: no`；先写 `retry: 3000\n\n`；把 `res` 加入 `subscribers` Set，`req/res` 的 `close/error` 时移除。广播帧：
    ```
    event: session
    data: {"sessionId":"<id>"}

    ```
  - `POST /__dsh-ping/raise`：调 `raiseDesktopWindow()`，返回 `200 {"ok":true}`。其他方法 `405`。
  - `POST /__dsh-ping/viewing`：客户端上报当前正在查看的会话。请求体 `{"sessionId":"<id>"}`；`sessionId` 为空串表示用户失焦/最小化/没有选中会话（清空 `viewingSessionId`）。`parseViewingRequest` 只接受 `sessionId` 为字符串且 ≤512 字符，非法 JSON/字段返回 `400 {"ok":false}`，超过 4096 字节返回 `413`；合法时更新 `viewingSessionId`，非空立即 `notifier.dismiss(id)` 让弹窗关闭该会话的可见/排队提醒。其他方法 `405`。
  - 路由走 DSH `webServer` 的认证/准入：**未带凭据的 curl 会得到 `unauthorized`，这是正常现象**，不能据此判断路由没注册；页面同源 `EventSource` 正常。
- `raiseDesktopWindow()`：仅当 `process.env.ELECTRON_RUN_AS_NODE !== undefined && process.env.DSH_DESKTOP_DEV_APP !== '1'` 时，`spawn(process.execPath, [], { env: 删掉 ELECTRON_RUN_AS_NODE 的副本, detached: true, stdio: 'ignore' }).unref()`。桌面 shell 的单实例锁会把这次启动变成 `restore → show → focus`。此做法参考已安装的 `@dingyi222666/dsh-session-notification`（可在 profile 的 `node_modules` 里读它的 host/client 源码，client 里还有 `dshDesktop.window` 的 raise 探测）。
- `config.sound`：默认 `true`；`false` 时传 `DSH_PING_SOUND=0` 给弹窗宿主。

### `notify.js`

- `isCompletionEvent(session, event)`、`resolveTitle(ctx, session)`、`normalizeProjectPath(value)`、`projectKey(session)`、`isSessionBeingViewed(viewingSessionId, session)`、`parseViewingRequest(body)`、`encodePopupLine(input)`、`encodeDismissLine(sessionId)`：
  - `encodePopupLine('标题')` → `{"title":"标题"}\n`；
  - `encodePopupLine({ title, id })` → `{"title":"…","id":"…"}\n`（`id` 为空时省略该字段）；
  - `encodePopupLine({ title, id, project })` → `{"title":"…","id":"…","project":"…"}\n`（`project` 为空时省略该字段）。
  - `encodeDismissLine('session-1')` → `{"action":"dismiss","sessionId":"session-1"}\n`；空 id 返回空串。
  - `parseViewingRequest('{"sessionId":"s"}')` → `{ sessionId: 's' }`；`{"sessionId":""}` → `{ sessionId: '' }`（合法清空）；非对象/非字符串/超长/坏 JSON → `null`。
  - `isSessionBeingViewed('s', { id: 's' })` 为真；空 `viewingSessionId` 或不同 id 为假。
- `class PopupNotifier({ sound = true, onOpen })`：
  - 懒启动：首次 `notify()` 才 spawn；命令 `powershell.exe -NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File <popup.ps1 绝对路径>`；环境变量 `DSH_PING_CHIME=<chime.wav 绝对路径>`、`DSH_PING_SOUND=1|0`、`DSH_PING_APP_PATH=<process.execPath>`（供「查看」定位 DSH 主窗口）。
  - `stdio: ['pipe', 'pipe', 'ignore']`，`detached: false`，`windowsHide: true`，`child.unref()`；`child.stdout` 按 `\n` 切行 `JSON.parse`，`action === 'open'` 且 `sessionId` 非空时调用 `onOpen(sessionId)`。
  - `notify(input)` 写入一行 stdin；`dismiss(sessionId)` 只在已有存活 child 时写入 dismiss 行（**不要为了 dismiss 懒启动弹窗**：没有弹窗进程就没有提醒可收，child 为空/已退出时直接返回）；`dispose()` 只 `stdin.end()`——已经显示或排队的提醒保留到用户处理，宿主在 stdin 结束且窗口与队列全空后自行退出。
  - 退出事件里清空 `this.child` 与输出缓冲；`child.stdin.on('error', () => {})` 防 EPIPE；`child.on('error')` 只告警不抛。

### `client.js`

- `window.__ModuleLoader__.load({ id: 'dsh-ping', factory() { return { inject: ['uiWorkspace'], apply(ctx) {…} }; } })`（与 dsh-doc 的 decoration 模板同形；id 必须是包名 `dsh-ping`）。
- `apply(ctx)`：
  - `new EventSource('/__dsh-ping/events')`，`addEventListener('session', e => { sessionId = JSON.parse(e.data).sessionId; ctx.uiWorkspace.openSession(sessionId); void raiseWindow(); })`；
  - 当前会话：DSH 的 `UiWorkspace` 接口没有公开活动会话，但当前运行时 `ctx.uiWorkspace.selection` 是 `createSnapshotStore` 的 `{ sessionId }` 选择存储（编译后为普通字段，已实测在 0.4.0-rc.1 存在；TS 中是 private）。用 `selection.getSnapshot()?.sessionId` 读取、`selection.subscribe(report)` 监听变化。
  - 焦点/可见性：初始 `focused = document.visibilityState !== 'hidden' && document.hasFocus()`；监听 `window` 的 `focus`/`blur` 与 `document` 的 `visibilitychange`（visible 时重新按 `document.hasFocus()` 判断）；失焦或隐藏时上报 `{"sessionId":""}`。
  - `report()` 只在会话 id 变化时 `POST /__dsh-ping/viewing`（JSON、`content-type: application/json`、`keepalive: true`），所以手动点进会话会立即触发 Host → popup dismiss，回到该会话窗口也会触发。
  - `ctx.effect(() => () => { source.close(); stopSelection(); removeEventListener(...) })` 清理 SSE、selection 订阅与窗口/文档监听。
- `raiseWindow()`：先尝试 `globalThis.dshDesktop?.window` 的 `raise / restore / show / focus`（若全部只有 `focus` 或没有任何方法则走 fallback）；再 `window.focus()`；最后 `fetch('/__dsh-ping/raise', { method: 'POST', keepalive: true })`。不要依赖 host 在广播 SSE 时同时 raise（避免重复拉起 app）。
- `package.json` 里必须有 `"dsh": { "client": { "platform": "web", "immediately": true, "inject": ["@deepseek-ai/dsh-client-ui-workspace"] } }`、`exports["./client"] = "./client.js"`、`files` 含 `client.js`。
- 不注册任何 slot，不需要 locale。

### `popup.ps1`（最容易踩坑的文件）

- **编码：必须 UTF-8 with BOM（EF BB BF）**。Windows PowerShell 5.1 读取无 BOM 的 `.ps1` 时按系统 ANSI（中文系统是 GBK）解析，中文字面量会直接导致 ParserError。用 `write`/`edit` 改完后检查前 3 字节；丢了就：
  ```powershell
  $t = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)
  [IO.File]::WriteAllText($f, $t, [Text.UTF8Encoding]::new($true))
  ```
- 结构：
  - 顶部 `[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)`。
  - `Add-Type` C# 类 `DshPingPipe`：后台线程用 `StreamReader(Console.OpenStandardInput(), UTF8)` 逐行读 stdin 入 `ConcurrentQueue<string> Lines`，结束时置 `Closed = true`；`TryNext(out string)` 出队。UI 线程用 `DispatcherTimer`（60 ms）轮询队列，避免跨线程访问 PowerShell runspace。
  - `Add-Type` C# 类 `DshPingWindow`：按 `DSH_PING_APP_PATH` 找到拥有 `Chrome_WidgetWin_1` 顶层窗口的 DeepSeek Harness 进程（优先可见且有标题），`ShowWindow` 恢复/显示，`SetWindowPos` 临时 TOPMOST→`BringWindowToTop`/`SetForegroundWindow`/`SwitchToThisWindow`→恢复 NOTOPMOST，确保点击「查看」时 DSH 真正到最前（锁屏/安全桌面下无法取得前台属正常，此时返回 false 但不抛异常，后续 `/raise` 仍会兜底）。
  - `[Console]::Out.Write($payload + "`n"); [Console]::Out.Flush()` 把「查看」请求写回 Node（stdout 是协议通道，**脚本里不要有任何其它 stdout 输出**；`Show()`、动画、赋值等都不要返回值。`$script:app.Run() | Out-Null` 也不要漏）。stdout 帧只有一种：`{"action":"open","sessionId":"<id>"}`（`ConvertTo-Json -Compress` 生成的键序可能不同，Node 只按字段判断）。
- 窗口参数（改数字时要同步改 `scripts/verify-popup.ps1` 的断言与 `README.md` 的层数说明）：
  - `Width=404 Height=170`、`WindowStyle=None`、`AllowsTransparency=True`、`ResizeMode=NoResize`、`ShowInTaskbar=False`、`Topmost=True`、`ShowActivated=False`、`WindowStartupLocation=Manual`。
  - 坐标系：主显示器工作区的 WPF DIP（自动跟随系统缩放；仅主显示器）。
  - **不要缓存工作区，也不要把 `SystemParametersInfo` 的像素值直接当 DIP**：弹窗宿主与 DSH 同生命周期，远程控制（UU远程 / GameViewer 虚拟显示器）连接或断开会在进程存活期间改变分辨率。`DshPingScreen.GetWorkArea()` 每次直接调用 `SystemParametersInfo(SPI_GETWORKAREA)`（WPF 会把进程变成 system-DPI-aware，之后返回的是物理像素），再除以 `GetDpiForSystem()/96` 换算成 WPF DIP。WPF 自己的 `SystemParameters.WorkArea` 内部有缓存（`_cacheValid`），脚本层的 `$script:area` 也会过期，两层都不能用。首次读取必须在 `New-Object System.Windows.Application` **之后**（那之前 SPI 返回被虚拟化的逻辑值，之后才是物理值）。
  - `$script:UpdateArea` 重读工作区，变化时更新 `$script:area` 与 `$script:left` 并返回 `$true`；`OnTick` 在 `windows.Count > 0` 时每 60ms 调一次，变化就 `Relayout`；`ShowToast` 新建窗前也调一次。`Relayout` 同时同步所有窗口的 `Left`（直接赋值）和 `Top`（动画），所以屏幕变窄/变矮后左右、上下都会收回工作区内。
  - `left = area.Right - 404 - 2`；`top(i) = max(area.Top + 4, area.Bottom - 170 - 2 - i * 158)`；`$script:step = 158`。`i = 0` 是最底部 = 最新提醒；新窗 `windows.Insert(0, $w)` 插到最底，其余窗口索引 +1 被 Relayout 动画上移。
  - **最多 3 条可见**（`$script:maxVisible = 3`）：`$script:queue` 是 FIFO 等待队列（项目去重也覆盖队列）；每次 `ShowToast` 仍占最底槽位，`OnClosed` 先尝试 `ShowNextQueued`，队列空才单纯 `Relayout`。同一屏 3 条固定占 `step` 三槽；3 条也放不下的极小工作区仍会被 `TopFor` 的 `area.Top + 4` clamp。
  - XAML 在 `$script:xaml` 里（每条提醒 `XamlReader.Load` 新建一个 Window）。`Window.Resources` 定义 `PingButton` 样式（76×30、圆角 8，hover/pressed/disabled 用 `Bd` 的 Opacity）。底部按钮顺序固定：`查看`（蓝 `#FF2F6FE0`，左，右 margin 8）在 `关闭`（灰 `#FF3B4150`）左侧。`查看`/`关闭`/`TitleText` 通过 `FindName` 取。`TextBlock` 标题宽度 310、单行省略。
- 事件与状态：
  - 每个窗口的状态放 `$w.Tag = @{ AllowClose = $false; SessionId = $sessionId; Key = $key }`。**不要**用单一脚本级标志（多窗口）。WPF 事件处理器定义在脚本作用域（`$script:OnClosing` / `$script:OnClosed` / `$script:OnCloseClick` / `$script:OnViewClick`），共享容器用 `$script:windows` / `$script:queue` / `$script:Relayout` 等 `$script:` 变量；事件里的局部变量不可依赖闭包捕获。
  - 去重：`$script:KeyFor` 生成 `p:<小写项目路径>` / `s:<sessionId>` / `t:<title>`；`$script:HasActiveKey` 同时扫描 `$script:windows` 与 `$script:queue`。`OnTick` 收到行后先去重，再在可见数 <3 时直接 `ShowToast`，否则入队。
  - `OnClosing`：`if (-not $sender.Tag.AllowClose) { $eventArgs.Cancel = $true }`。
  - `OnCloseClick`：`[System.Windows.Window]::GetWindow($sender)` → `Tag.AllowClose = $true` → `Close()`（唯一关闭途径）。
  - `OnTick` 的 stdin 行优先检查 `action === 'dismiss'`：调用 `$script:DismissSession(sessionId)` 后 `continue`，不会把 dismiss 行当作提醒解析。
  - `$script:DismissSession`：先在 `$script:queue` 里从后向前删除所有 `SessionId` 匹配项；再收集 `$script:windows` 里 `Tag.SessionId` 匹配的窗口，逐个设 `Tag.AllowClose = $true` 并 `Close()`。正常走 `OnClosed` → 补位/Relayout；不写 stdout 的 open 帧、不触发 `OnViewClick` 的激活逻辑。无匹配时是 no-op。
  - `OnViewClick`：读 `$w.Tag.SessionId`，非空才先 `[DshPingWindow]::Activate($script:appPath)` 唤回并置顶 DSH，再向 stdout 写 open 帧；随后 `Tag.AllowClose = $true` 并 `Close()`（与「关闭」走同一条关闭/补位路径，点一下既跳转又收起提醒）。无 `SessionId` 时 `ViewButton.IsEnabled = $false`（`preview.mjs` 会带假 id 所以可点；旧版调用无 id）。
  - `OnClosed`：从 `$script:windows` 移除自己 → 若有队列就 `& $script:ShowNextQueued`（新窗插入底部并 `Relayout`），否则 `& $script:Relayout` → 若 `$script:pipeClosed -and windows.Count -eq 0 -and queue.Count -eq 0` 则 `timer.Stop()` + `app.Shutdown()`。
  - 布局动画 `$script:Relayout`：逐窗口算 `TopFor(i)`，与当前 `$w.Top` 差 <0.5 跳过；否则 `DoubleAnimation`（From=`$w.Top`，To=目标，Duration 240 ms，CubicEase EaseOut）动画 `[System.Windows.Window]::TopProperty`。新窗另有 180 ms 淡入（Opacity 0→1）。动画是 HoldEnd，下一次动画的 From 取当前生效的 Top 即可连续重定向。
  - 退出条件：stdin EOF 后若还有窗口或排队项，不退出；每次 tick 检查 `[DshPingPipe]::Closed`，`OnClosed` 在窗口和队列都空时才 `Shutdown()`（因此 EOF 后关一条仍会继续弹出队列里的剩余提醒）。
- 声音：启动时建一个 `System.Media.SoundPlayer` 指向 `$env:DSH_PING_CHIME`（不存在时退化为 `[System.Media.SystemSounds]::Asterisk`，没有 `.Play()` 的类型错误）；每次真正显示新窗（含队列补位）时 `Play()`（异步）；被去重的提醒不显示也不响。`DSH_PING_SOUND=0` 静音（测试用）。
- 应用入口：`[DshPingPipe]::Start()` → `New-Object System.Windows.Application`（`ShutdownMode = OnExplicitShutdown`）→ `DispatcherTimer` Start → `$script:app.Run() | Out-Null`。

## 3. 测试与验证

仓库根目录下：

```powershell
# 1) 逻辑单元测试
node scripts/test-notify.mjs
node scripts/test-host.mjs
node scripts/test-client.mjs

# 2) 弹窗宿主自检（~15 秒，静音；会短暂弹 3 个测试窗并自动点按钮）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/verify-popup.ps1

# 3) 手动预览（带声音，3 条；逐条点关闭才会退出；点查看只打印 session id）
node scripts/preview.mjs

# 4) 重新生成提示音（需要 Python 3）
python scripts/make_chime.py
```

`scripts/verify-popup.ps1` 目前断言（改动 `popup.ps1` 的布局/按钮/协议时要同步维护）：

1. 三条堆叠间距 158 ± 3，位于主显示器工作区右下角、不越界；`Get-Rect` 用 `GetWindowRectDip` 把窗口矩形按窗口 DPI 归一化成 DIP（UIA 调用会改变测试线程的 DPI 上下文，200% 缩放下不归一化会得到翻倍的物理像素）。随后用 `SPI_SETWORKAREA` 把工作区临时缩到逻辑 1000×700，断言三窗跟随到新右下角，再恢复原工作区并断言回到原右下角；不支持 `SPI_SETWORKAREA` 时该步输出 SKIPPED；A/B 发送后、C 发送前发一条同 `project` 的 A2，必须不出现；
2. `查看` 的 UIA 外框右边界 ≤ `关闭` 的左边界（当前实测 查看 1729–1805、关闭 1813–1889）；
3. 对中间窗口 `PostMessage WM_CLOSE` 后窗口仍在；
4. 点中间窗口的「关闭」→ 该窗口消失；上方 A 的 `Top` 由 552→710（落入中间槽位 ±3），底部 C 仍 868（±2）；
5. 在只剩 2 条时发 D（project-d）→ D 占空出的底槽，三槽为 A(顶)/C(中)/D(底)；再发 E（project-e）与 F（project-f）→ 3 条已满，E/F 不能可见；同时发 D2（同 D）与 E2（同 E）→ 都被去重；发 `{"action":"dismiss","sessionId":"session-E"}` 后队列中的 E 被移除（E 仍未显示）；关掉 D → 等 1.2s，F（而不是 E）被提升到底槽，A/C 槽位不变；D2/E2/E 仍不出现；
6. 点 C 的「查看」→ `StandardOutput.ReadLine()` 读到 `{"action":"open","sessionId":"session-C"}`（键序不限）；约 0.6 秒后 C 消失、A 从顶槽落到中槽、F 底槽不动；关掉 A 后再发 A3（project-a）→ 必须出现（去重释放）；发 `{"action":"dismiss","sessionId":"session-A3"}` → A3 自动关闭、F 落到底槽；最后用「关闭」关掉 F；
7. 关闭剩余窗口后 `$stdin.Close()`，宿主进程 4 秒内退出（退出码 0）。

注意：`verify-popup.ps1` 和 `popup.ps1` 一样**必须 UTF-8 BOM**；它用 Windows PowerShell 5.1 的 `UIAutomationClient`/`System.Windows.Forms`（PowerShell 7 通常没有这些程序集）。
`verify-popup.ps1` 的按钮点击通过 `invoke-toast-button.ps1` 子进程完成；实测长驻测试进程可能卡在 `InvokePattern.Invoke()`（锁屏/非交互桌面上尤其明显），而新进程调用同一按钮正常，所以不要把它改回同进程内直接 Invoke。

**Host/Client 半区现在都有落盘自动化测试**：`scripts/test-host.mjs` 用 fake ctx 收集路由/事件并 mock `PopupNotifier` 的 `notify/dismiss/dispose`，断言 viewing 路由校验（405/400/413）、当前查看会话跳过提醒、清空后恢复提醒、进入其他会话调用 dismiss、清理时 dispose；`scripts/test-client.mjs` mock `window.__ModuleLoader__`、`EventSource`、`fetch`、`document`、`selection` 存储，断言 `/__dsh-ping/viewing` 上报、失焦/隐藏清空、SSE 跳转、raise 与 dispose 清理。真实弹窗的「查看 → stdout open → SSE」仍由 `verify-popup.ps1` + 真实 DSH 手测覆盖，可选再补集成测试。

真实 DSH 内的验证：改完后需要让 DSH 重载（见 §4；**改/新增 client.js 必须刷新页面或重启 DSH**）。然后完成任意主对话：右下角弹出提醒（标题 = 会话标题、响提示音）→ 点「查看」→ DSH 窗口到前台并切到该对话，同时该提醒窗自动关闭（上方提醒平滑下落补位、队列补位）；同一项目连续完成只保留一条；4 个不同项目完成只显示 3 条，关掉一条后第 4 条出现；**点进已有提醒的会话（侧栏手动点击）→ 该会话的可见提醒自动关闭，排队中的同会话副本不再出现；正看着当前会话时该轮完成不弹提醒；切到别的应用后完成仍会提醒，回到该会话窗口时提醒自动收起**。若是本轮结束时的提醒上「查看」是灰的或点了没反应，通常是当前 DSH 页面仍跑旧代码（Host 旧实例没拿到 session id，或 client.js 未加载）；重启/刷新后即可。若「查看」能切对话但窗口仍在其他应用后面，检查旧弹窗宿主是否还在跑旧 `popup.ps1`（新宿主会通过 `DSH_PING_APP_PATH` 原生激活窗口）。

> 在普通终端工具的 Job 里跑测试时：带 WPF 弹窗的 PowerShell 子进程会随命令/Job 结束而被杀；跨工具调用没法保留弹窗。要么在一条命令里做完（起后台任务 → 另一调用点按钮 → 收结果，保持 Job 活着），要么在真实 DSH 里测。

## 4. 安装 / 本地调试 / 发布

- 用户安装（README 已写）：DSH **设置 → 插件 → 添加插件** 填 `github:pia/dsh-ping`（或完整 GitHub URL / 本地目录绝对路径）。DSH 用 pnpm 拉取 git 仓库；本包无依赖、无构建/安装脚本。
- 本地目录安装（`install_bundle <绝对路径>`）：DSH 会在 profile 的 `node_modules` 下创建 pnpm 依赖链接——Windows 上是 **junction**。**junction 不能指向映射网络盘或 UNC 路径**（实测映射盘 `X:\` 与 UNC `\\host\share\...` 都装不上：pnpm 能 +包但解析 bundle 失败，留下坏 junction）。因此：源码放网络盘时，复制到本地磁盘的安装副本，再对本地副本执行 `install_bundle`。本机具体路径见 `AGENTS.local.md`。
- 改完源码后的本机流程（通用版）：
  1. 把源码目录同步到本地安装副本（目录镜像，排除 `.git`）；
  2. 触发 DSH 重新加载：宿主工具 `plugin_manager` → `set_plugin`，target 为 `include:dsh-ping`，`enabled: true`。对本地链接的插件通常返回 `application: restart-required, restartReason: unmanaged-plugin`；这不代表一定没生效（host 模块有时已随 recompose 重载），但**不要仅凭它宣称已生效**。`install_bundle` 对已安装项目返回 already-installed 且不重载，别靠重复 install 来热更。
  3. 若行为不对、或本次改动了 `client.js`/新增了 Client 半区：请用户重启 DeepSeek Harness（或刷新 DSH 窗口）后再测。
- 旧包 `@local/dsh-completion-popup`（1.0/1.1 阶段的名字）已卸载并清理；现在只有 `dsh-ping`。不要把旧目录/旧包名加回来。
- 发布：
  - `git add -A && git commit -m "…" && git push origin main`（`origin` = `https://github.com/pia/dsh-ping.git`，分支 `main`）。
  - **隐私**：本仓库公开。提交作者使用 `pia <pia@users.noreply.github.com>`（repo-local `git config user.name/user.email` 已这样设；本机的全局 git 配置是真实姓名，不要动它、也不要在本仓库用全局身份提交，可用 `git -c user.name=pia -c user.email=pia@users.noreply.github.com commit …` 或确认 repo-local 生效）。不要在公开文件里写本机用户名/绝对路径/真实姓名；`AGENTS.local.md` 必须在 `.gitignore` 里。
  - 提交推送时 GitHub 可能间歇 TLS 超时 / `RPC failed; curl 52 ...`：直接重试 `git push` 或 `gh api`（曾第 3 次成功），不要因此 force push 或改历史。需要 force push 时（仅当确认）用 `git push --force origin main`（`--force-with-lease` 在本地 remote-tracking 也被改写后可能报 stale info）。
  - 行为/文件变化时同步更新：`README.md`（功能、目录、验证、限制）、`locale/zh.json` + `locale/en.json`（meta 描述）、`package.json` 的 `version`（1.2.0 之后按语义化递增，如新功能升 minor）。
  - 发完可复测 GitHub 安装：在干净临时目录 `pnpm add github:pia/dsh-ping`，确认版本、`files` 里的运行时文件（尤其 `client.js`、`popup.ps1`、`assets/chime.wav`、`cordis.patch.yml`、`locale`、`icon.svg`）都在、`import('dsh-ping')` 能拿到 `apply`。

## 5. 踩坑清单（保留，别重犯）

1. **PowerShell 5.1 编码**：`.ps1` 含中文必须 UTF-8 **带 BOM**；`write`/`edit` 工具可能写回无 BOM，改完检查前 3 字节并补 BOM。
2. **Node spawn PowerShell 不能 `detached: true`**：在 Windows 上 `spawn('powershell.exe', …, { detached: true, … })` 的 WPF 脚本会在 ~150 ms 内直接退出（连脚本主体都没执行/窗口不出现）。用 `detached: false` + 保留 stdin 管道；Host 长驻即可。控制台 Node 父进程退出会带走子进程（见 preview 的 keepAlive 处理）。
3. **网络盘不能装**：本地目录安装的 link 是 junction，指向映射盘/UNC 会坏；装本地副本。
4. **Host 不要用静态 `export const inject`**：用 `ctx.get('sessionTitle')` 运行时取。
5. **Client 半区新增/改动必须刷新页面或重启 DSH**；`plugin_manager` 的 `restart-required` 提示要如实告知用户，别把 HMR 的「可能已生效」当保证。
6. **SSE 路由的未认证 curl 返回 `unauthorized`** 是正常的（路由受 DSH web 层保护）；别以为没注册。同源页面 `EventSource`/`fetch` 可用。
7. **WPF 多窗口事件**：每个窗口状态放 `$w.Tag`（hashtable：`AllowClose`, `SessionId`, `Key`）；事件处理器放 `$script:` 作用域；共享列表 `$script:windows`、`$script:queue`、`$script:Relayout` 用 `$script:` 引用。
8. **stdout 是协议通道**：`popup.ps1` 里任何意外输出都会污染协议（Node 按行 JSON.parse，非 JSON 行被忽略，但测试 `ReadLine()` 会读到错的行）。给 `Show()`、`Add_Click` 等不要返回值；必要时 `[void]`。
9. **`Window.Top` 动画**：`DoubleAnimation` 设 `From = $w.Top`（生效值）→ `To` 目标；`FillBehavior` 默认 HoldEnd；重新排布从当前生效 Top 起算可平滑重定向。
10. **布局常量与上限** 404 / 170 / 158、`maxVisible = 3` 与 `verify-popup.ps1` 的 158/坐标/队列断言、README 的 3 条说明耦合，改一处要同步其它。
11. `UIAutomationClient` / `System.Windows.Forms` 在 **Windows PowerShell 5.1**（`powershell.exe`）可用，PowerShell 7（`pwsh`）默认没有——测试脚本用 `powershell.exe -File` 跑。
12. 本机曾有一个仅存在于本地安装副本的 `assets/dingdong.wav`（旧版文件名兼容，内容 = chime.wav）；仓库里已删。镜像同步 `/MIR` 会把它删掉——重启 DSH 后旧模块不再被加载，无需保留。
13. **工作区/DPI 单位**：`popup.ps1` 的弹窗宿主常驻，不能把启动时的 `WorkArea` 存下来；WPF 的 `SystemParameters.WorkArea` 也有内部缓存。远程会话切换虚拟显示器分辨率后仍在运行的老托盘中弹窗会停在屏幕外。用 `DshPingScreen.GetWorkArea()` + `UpdateArea` 轮询解决。另注意加载 WPF / 创建 `Application` 后进程变为 system-DPI-aware：`SystemParametersInfo(SPI_GETWORKAREA)` 返回物理像素，需按 `GetDpiForSystem()/96` 换算 DIP；200% 缩放下验证脚本里 UIA 调用还可能切换线程 DPI 上下文导致 `GetWindowRect` 前后单位不一致，`verify-popup.ps1` 统一用 `GetWindowRectDip`。
14. 改完 `popup.ps1` 已加载的**旧弹窗宿主进程仍跑旧代码**（它的 stdin 由 DSH Host 持有，通常不会退出）。要么重启 DSH，要么结束旧的 `powershell.exe ... popup.ps1` 子进程，下一条提醒会按新脚本重新拉起宿主。
15. **自动收起依赖 client.js 与 selection 存储**：`ctx.uiWorkspace.selection` 是当前 0.4.0-rc.1 运行时的实际字段（TS 接口未声明为 public）；访问必须 optional/容错（已做 `try` 包裹），不要因此让插件在 apply 阶段抛错。若 DSH 升级后该字段改名，退化为不自动收起/不抑制，不会影响原有弹窗与查看功能；届时可查新版 `dsh-client-ui-workspace` 编译产物里 `dsh.sessions.current` 附近的存储字段更新。

## 6. 后续可做（未实现）

- 弹窗可配置：音量、提示音（多选/自定义 WAV）、最大可见数（当前固定 3，超出 FIFO 排队）。
- 「查看」已按用户要求实现为「跳转并关闭该条提醒」；如果以后想改成保留提醒窗，先问用户。
- 多显示器 / 逐显示器 DPI 的右下角定位（当前固定主显示器工作区）。
- 点击弹窗主体（非按钮）也能打开对话。
- 弹窗内静态文案本地化（目前 XAML 里写死中文）。
- 可选：补一个 fake ctx + 真实弹窗的端到端集成测试，覆盖「查看 → stdout open → SSE」全链路（当前分段由单元测试与真实 DSH 手测覆盖）。
- 提醒历史/勿扰时段等（需要产品讨论，别自行加）。
