# dsh-ping

**DeepSeek Harness 的对话完成提醒插件** —— 对话一完成，屏幕右下角「叮」一声，轻轻提醒你。

> `dsh` = DeepSeek Harness，`ping` = 轻推 / 提醒一下。
>
> A Windows desktop notification plugin for DeepSeek Harness. When a main conversation turn completes, dsh-ping shows a topmost bottom-right toast titled with the conversation title and plays a soft ascending chime. Toasts stack upward; closing one slides the ones above it down into the gap. Only the Close button can dismiss a toast.

## 特性

- 主对话每一轮**正常完成**（`turn/end` → `completed`）时，在屏幕右下角弹出置顶的提醒窗，并播放一段**轻柔的四音上行琶音**（D 大调，由 `scripts/make_chime.py` 合成，无第三方音频素材）。
- 标题取该对话的会话标题（取不到时回落到「对话已完成」）。
- 多条提醒**自下而上堆叠**：新提醒从底部出现，已有提醒平滑上移；点某条的「关闭」后，上方的提醒会**平滑下落补位**（约 0.24 秒动画），不会悬空。
  - 没有「最多三层」的硬上限：以 1920×1080、任务栏 40 px 的屏幕为例，最多整齐排 6 层；再多时最上面的窗口会停在屏幕顶部并相互重叠。
- **只有点弹窗里的「关闭」按钮才会关闭**（Alt+F4 / WM_CLOSE 会被拦截）；不自动消失、无超时。
- 只提醒主对话；子智能体（subagent）与 side 会话不弹；中止、出错、被拦截的轮次不弹。
- 仅支持 Windows（使用系统自带的 Windows PowerShell 5.1 + WPF，无需安装依赖）。
- 提醒窗由 Host 侧直接弹出，不依赖页面是否打开或窗口是否最小化；与其他通知插件互不影响。

## 安装（把 GitHub 上的项目装进自己的 DeepSeek Harness）

要求：Windows；DeepSeek Harness `0.3.0-rc.4` 或兼容的 `0.3.x`；可访问 GitHub。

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

- **插件 → 已安装** 中能看到 **dsh-ping**（版本 1.1.0 或更高），并且处于开启状态。
- 打开任意一个主对话、等它这一轮回复完成：右下角弹出标题为该对话标题的提醒窗，同时响起提示音。
- 连续触发多条（例如同时开多个会话让它们完成）时，提醒会自下而上堆叠；关掉中间一条，上方的提醒会平滑下落补位。

## 配置

在 profile 的 `cordis.patch.yml` 中覆盖插件行可静音：

```yaml
- id: dsh-ping
  name: dsh-ping
  config:
    sound: false
```

## 工作原理

- `index.js`（Host 插件）监听 `session/event`，筛出主对话的 `turn/end`（`completed`），通过 `ctx.get('sessionTitle')` 读取会话标题。
- `notify.js` 维护一个常驻的弹窗宿主连接：第一次提醒时启动一个 PowerShell/WPF 进程，之后每条提醒都是写到其 stdin 的一行 JSON（`{"title":"…"}`）。
- `popup.ps1` 单进程持有所有提醒窗：在右下角按槽位排布、关闭时用动画重新排布并让上方窗口下落补位、播放提示音；stdin 断开且窗口全部关闭后自行退出。

## 目录结构

| 文件 | 作用 |
| --- | --- |
| `index.js` | Host 插件入口：监听会话事件、取标题、发提醒 |
| `notify.js` | 事件判定、标题读取、弹窗宿主连接（stdin JSON 行协议） |
| `popup.ps1` | 原生 WPF 提醒宿主：右下角堆叠、关闭后下落补位、置顶、仅按钮可关、提示音 |
| `assets/chime.wav` | 轻柔的四音上行提示音（由 `scripts/make_chime.py` 合成） |
| `cordis.patch.yml` | Bundle 补丁，插入 `dsh-ping` 插件行 |
| `locale/*.json`、`icon.svg` | 插件管理器显示元数据与图标 |
| `scripts/test-notify.mjs` | 逻辑单元测试 |
| `scripts/verify-popup.ps1` | 弹窗行为自检（右下角位置、堆叠间距、WM_CLOSE 忽略、关闭后上方补位） |
| `scripts/preview.mjs` | 手动预览：带声音弹出示例提醒，逐条关闭后退出 |

## 本地开发与验证

```powershell
# 逻辑单元测试
node scripts/test-notify.mjs
# 弹窗行为自检（测试时静音；会短暂弹出三个测试窗并自动点「关闭」）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/verify-popup.ps1
# 手动预览三条带声音的提醒（约 1.9 秒的四音提示音）
# 会一直停留，逐条点「关闭」观察上方提醒下落补位；全部关完后脚本退出
node scripts/preview.mjs
```

## 已知限制

- 仅支持 Windows；弹窗固定出现在主显示器工作区的右下角（已避开任务栏），不跟随多显示器或高 DPI 做单独定位。
- 依赖系统自带的 Windows PowerShell 5.1（`powershell.exe`）。
- 会话标题取弹出瞬间已记录的标题；若模型自动生成的标题稍晚才到达，本次显示的是当时的标题。
- 提示音音量跟随系统音量，没有单独的插件音量设置。
- 提醒超过屏幕可容纳的层数时，最上面的窗口会停在屏幕顶部并相互重叠（不会丢失，可逐条关闭）。

## License

[MIT](./LICENSE)
