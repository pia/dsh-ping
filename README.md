# dsh-ping

**DeepSeek Harness 的对话完成提醒插件** —— 对话一完成，屏幕右下角「叮」一声，轻轻提醒你。

> `dsh` = DeepSeek Harness，`ping` = 轻推 / 提醒一下。
>
> A Windows desktop notification plugin for DeepSeek Harness. When a main conversation turn completes, dsh-ping shows a topmost bottom-right toast titled with the conversation title and plays a soft ascending chime. Only one reminder is kept per project, and at most three toasts are visible at once; extras wait in a FIFO queue. Toasts stack upward; closing or viewing one slides the rest down and promotes the next queued reminder. Entering a conversation automatically dismisses its reminder (and drops any queued copy). Each toast has a 查看 (View) button that brings DeepSeek Harness to the front, jumps to the conversation, and dismisses that toast, plus a 关闭 (Close) button that dismisses it without opening anything.

## 效果截图

> 以下为模拟场景截图（示例标题均为虚构的演示内容，不含真实用户数据）。

**三条提醒堆叠在桌面右下角**

![三条提醒堆叠在桌面右下角](docs/screenshots/notifications.png)

**关闭中间一条后，上方提醒自动下落补位**

![关闭中间一条后，上方提醒自动下落补位](docs/screenshots/reflow.png)

**单条提醒：「查看」在「关闭」左侧**

![单条提醒](docs/screenshots/single-toast.png)

## 特性

- 主对话每一轮**正常完成**（`turn/end` → `completed`）时，在屏幕右下角弹出置顶的提醒窗，并播放一段**轻柔的四音上行琶音**（D 大调，由 `scripts/make_chime.py` 合成，无第三方音频素材）。
- 标题取该对话的会话标题（取不到时回落到「对话已完成」）。
- **同一项目只保留一条提醒**：项目按会话的工作目录区分（路径不区分大小写、忽略末尾分隔符）。只要这个项目还有提醒正在显示或排队，后续完成事件不会重复弹窗、不会入队、也不会响提示音；该提醒被收起后，下一次完成才会重新提醒。
- 多条提醒**自下而上堆叠**：新提醒从底部出现，已有提醒平滑上移；点某条的「关闭」后，上方的提醒会**平滑下落补位**（约 0.24 秒动画），不会悬空。
- **最多同时显示 3 条提醒**：3 个位置都满时，新的提醒（不同项目）进入 FIFO 等待队列，不会继续往屏幕上堆；点掉任意一条（「关闭」或「查看」）后，队列里的下一条会从底部淡入补位，同时响一声提示音；再点掉一条再补下一条。
- **点进某个会话时自动收起它的提醒**：从侧栏手动点进会话，或回到已经打开该会话的 DSH 窗口时，只要 DSH 窗口处于前台焦点，这个会话的可见提醒会自动关闭，排队中的副本也会被移除（不会响铃、不会跳转，其他会话的提醒照常补位）。如果完成时你正看着这个会话，本轮也不再弹出多余提醒；切到别的应用或会话后恢复提醒。
- **自动跟随主显示器工作区/分辨率变化**：远程控制（如 UU 远程等虚拟显示器）连接或断开导致屏幕尺寸变化时，已显示的提醒会重新贴到新的右下角，不会停在屏幕范围之外；新提醒也直接使用当前工作区坐标。
- 提醒窗默认不自动消失、无超时；Alt+F4 / WM_CLOSE 会被拦截，只有「关闭」「查看」或点进对应会话会收起这一条提醒。
- 「关闭」左侧有**「查看」按钮**：点击后先把 DeepSeek Harness 主窗口恢复并**置顶到最前**（最小化/隐藏在托盘也能恢复，并激活为当前窗口；不会永久固定在其他窗口之上），再**切换到对应的那个对话**，同时**关闭这一条提醒窗**（不用再点一次「关闭」）；如有等待中的提醒，随即补入空出的槽位。
- 只提醒主对话；子智能体（subagent）与 side 会话不弹；中止、出错、被拦截的轮次不弹。
- 仅支持 Windows（使用系统自带的 Windows PowerShell 5.1 + WPF，无需安装依赖）。
- 提醒窗由 Host 侧直接弹出，不依赖页面是否打开或窗口是否最小化；与其他通知插件互不影响。

## 安装（把 GitHub 上的项目装进自己的 DeepSeek Harness）

要求：Windows；DeepSeek Harness `0.4.0-rc.1` 或兼容的 `0.4.x`；可访问 GitHub。

### 方式一：在 DSH 插件页直接填 GitHub 地址（推荐）

1. 打开 DeepSeek Harness，进入 **设置 → 插件（Plugins）**。
2. 点击 **添加插件（Add plugin）**。
3. 在包名/地址输入框中粘贴：

   ```text
   github:pia/dsh-ping
   ```

   也可以填完整地址 `https://github.com/pia/dsh-ping`。
4. 确认安装并启用。如插件管理器提示需要重启，重启一次 DeepSeek Harness。
5. 之后任意主对话的一轮回复正常完成时，屏幕右下角就会出现以该对话标题命名的提醒窗并响一声提示音。

> 插件管理器会用 pnpm 从 GitHub 拉取仓库并作为插件包装进 profile。本插件无第三方依赖、无安装/构建脚本，不需要审批任何构建脚本。
> 如果访问 GitHub 超时，请改用方式二或方式三。

### 方式二：克隆到本地，再添加本地目录

```powershell
git clone https://github.com/pia/dsh-ping.git
```

然后在 **设置 → 插件 → 添加插件** 中填入克隆下来的 `dsh-ping` 目录的**绝对路径**（例如 `C:\Users\你的用户名\dsh-ping`）。

> Windows 的本地目录安装会在 profile 的 `node_modules` 下创建 junction，它不能指向映射的网络盘；源码放在网络盘时，请先复制到本地磁盘再安装。

### 方式三：下载 ZIP，再添加本地目录

在仓库页 **Code → Download ZIP**，解压到本地磁盘后，在「添加插件」中填入解压出来的目录的绝对路径（该目录里应直接有 `package.json`）。

### 验证安装成功

- **插件 → 已安装** 中能看到 **dsh-ping**（版本 1.4.1 或更高），并且处于开启状态。
- 打开任意一个主对话、等它这一轮回复完成：右下角弹出标题为该对话标题的提醒窗，同时响起提示音。
- 点弹窗上的 **查看**：DeepSeek Harness 窗口会置顶到最前并显示该对话，同时该提醒窗自动关闭（上方提醒平滑下落补位）。
- 连续触发多个不同项目的会话完成时，最多只显示 3 条提醒，其余排队；关掉一条后队列里的下一条会补上。同一项目反复完成只保留一条提醒。
- 提醒还在时从侧栏点进对应的会话：该提醒会自动收起；已排队但未显示的同会话提醒也会被移除。

## 配置

在 profile 的 `cordis.patch.yml` 中覆盖插件行可静音：

```yaml
- id: dsh-ping
  name: dsh-ping
  config:
    sound: false
```

## 工作原理

- `index.js`（Host 插件）监听 `session/event`，筛出主对话的 `turn/end`（`completed`），通过 `ctx.get('sessionTitle')` 读取会话标题，用 `session.header.cwd` 生成项目去重键，并把 `{ title, id: session.id, project }` 发给弹窗宿主；如果你此刻正看着这个会话，则跳过提醒。同时在 DSH 的 web server 上注册三个路由：`GET /__dsh-ping/events`（SSE）、`POST /__dsh-ping/raise`（唤回窗口）与 `POST /__dsh-ping/viewing`（页面上报当前查看的会话，或上报失焦/隐藏）。
- `notify.js` 维护一个常驻的弹窗宿主连接：第一次提醒时启动一个 PowerShell/WPF 进程，之后每条提醒都是写到其 stdin 的一行 JSON（`{"title":"…","id":"…","project":"…"}`）；同时读取它的 stdout。当你在弹窗里点「查看」，弹窗宿主先用原生 Win32 把 DeepSeek Harness 窗口唤回并置顶到最前，再往 stdout 写 `{"action":"open","sessionId":"…"}`，Host 收到后通过 SSE 推给已连接的 DSH 页面；弹窗宿主随后自动关闭这一条提醒窗。进入会话时 Host 还会往 stdin 写 `{"action":"dismiss","sessionId":"…"}`，让弹窗宿主关闭可见提醒并丢弃排队副本。
- `client.js`（Client 半区）不注册任何界面；它用 `EventSource` 订阅 `/__dsh-ping/events`，收到会话事件后调用 `ctx.uiWorkspace.openSession(sessionId)` 切到该对话，并尝试通过桌面外壳或 `/__dsh-ping/raise` 把 DSH 窗口带到前台。它还订阅工作区的当前会话选择，并监听窗口焦点/可见性，把「当前正在查看的会话」上报给 `/__dsh-ping/viewing`。
- `popup.ps1` 单进程持有所有提醒窗和等待队列：按项目去重、最多显示 3 条、在右下角按槽位排布、关闭时用动画重新排布并让上方窗口下落补位或补入队列下一条、播放提示音、把 DSH 窗口带到最前、处理「查看 / 关闭」按钮以及按会话自动收起提醒；stdin 断开且窗口与队列全部清空后自行退出。

## 目录结构

| 文件 | 作用 |
| --- | --- |
| `index.js` | Host 插件入口：监听会话事件、取标题、发提醒；记录当前查看的会话并跳过该会话的提醒；SSE / 唤回窗口 / 查看状态路由 |
| `notify.js` | 事件判定、标题读取、项目键、查看状态解析、协议编码、弹窗宿主连接（stdin/stdout JSON 行协议） |
| `client.js` | Client 插件：订阅 SSE，点「查看」时打开对应会话并唤回 DSH 窗口；上报当前查看的会话，点进会话时触发自动收起提醒 |
| `popup.ps1` | 原生 WPF 提醒宿主：项目去重、最多 3 条可见 + FIFO 队列、右下角堆叠、关闭后下落补位、按会话自动收起可见/排队提醒、原生唤回并置顶 DSH、「查看 / 关闭」按钮、提示音 |
| `assets/chime.wav` | 轻柔的四音上行提示音（由 `scripts/make_chime.py` 合成） |
| `cordis.patch.yml` | Bundle 补丁，插入 `dsh-ping` 插件行 |
| `locale/*.json`、`icon.svg` | 插件管理器显示元数据与图标 |
| `scripts/test-notify.mjs` | 逻辑单元测试 |
| `scripts/test-host.mjs` | Host 半区测试（viewing 路由校验、正在查看时跳过提醒、失焦恢复提醒、自动 dismiss） |
| `scripts/test-client.mjs` | Client 半区单元测试（查看状态上报、焦点/可见性、SSE 跳转与清理） |
| `scripts/verify-popup.ps1` | 弹窗行为自检（右下角位置、堆叠间距、WM_CLOSE 忽略、关闭后上方补位、同项目去重、3 条上限与队列补位、按会话自动收起可见/排队提醒、「查看」在「关闭」左侧、发出打开请求并自动关窗） |
| `scripts/invoke-toast-button.ps1` | 自检辅助：在独立 PowerShell 进程中通过 UI Automation 点击指定提醒窗的按钮 |
| `scripts/preview.mjs` | 手动预览：带声音弹出示例提醒，逐条关闭后退出；点「查看」会打印它请求打开的会话 id 并关闭该条提醒 |

## 本地开发与验证

> 给续改 AI / 开发者的完整手册见 [AGENTS.md](./AGENTS.md)：架构与数据流、stdin/stdout 协议、SSE 路由、测试断言、踩坑清单与发布流程。

```powershell
# 逻辑单元测试
node scripts/test-notify.mjs
node scripts/test-host.mjs
node scripts/test-client.mjs
# 弹窗行为自检（测试时静音；会短暂弹出三个测试窗并自动点「关闭」，同时验证去重、3 条上限与队列补位）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/verify-popup.ps1
# 手动预览三条带声音的提醒（约 1.9 秒的四音提示音）
# 会一直停留，逐条点「关闭」或「查看」观察上方提醒下落补位；全部关完后脚本退出
node scripts/preview.mjs
```

## 已知限制

- 仅支持 Windows；弹窗固定出现在主显示器工作区的右下角（已避开任务栏），并会跟随主显示器分辨率/工作区变化重新贴边；不跟随多显示器或逐显示器 DPI 做单独定位。
- 依赖系统自带的 Windows PowerShell 5.1（`powershell.exe`）。
- 会话标题取弹出瞬间已记录的标题；若模型自动生成的标题稍晚才到达，本次显示的是当时的标题。
- 提示音音量跟随系统音量，没有单独的插件音量设置。
- 最多同时显示 3 条提醒，更多不同项目的提醒在 FIFO 队列等待；同一项目已有提醒时只保留一条。工作区小到连 3 条都放不下时，顶部窗口仍会重叠在屏幕顶端（不会丢失，可逐条关闭）。
- 点「查看」时会把 DSH 窗口恢复到前台并置顶到最前，但不会让它永久总在其他窗口之上；若当前处于 Windows 锁屏/安全桌面，系统不会允许切换到 DSH，解锁后再点即可。
- 「查看」与「点进会话自动收起提醒」都依赖 DSH 页面里已加载本插件的 Client 半区，以及弹窗宿主与 Host 的通信：刚安装或升级本插件后，请刷新 DSH 界面或重启一次 DeepSeek Harness。自动收起还依赖 DSH 窗口处于前台焦点；切到其他应用时仍会正常提醒，再回到该会话所在窗口时会立即收起对应提醒。
- `node scripts/preview.mjs` 只模拟弹窗，不与 DSH 通信：点「查看」只会在终端打印它请求打开的会话 id，并关闭该条提醒。

## License

[MIT](./LICENSE)
