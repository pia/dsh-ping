# dsh-ping

**DeepSeek Harness 的对话完成提醒插件** —— 对话一完成，屏幕右下角「叮咚」一下。

> `dsh` = DeepSeek Harness，`ping` = 一次轻量提醒。

## 特性

- 主对话每一轮**正常完成**（`turn/end` → `completed`）时，在屏幕右下角弹出置顶的桌面提醒窗，并播放「叮咚」提示音。
- 标题取该对话的会话标题（取不到时回落到「对话已完成」）。
- 多条提醒**自下而上堆叠**：新提醒从底部出现，已有提醒平滑上移；点某条的「关闭」后，上方的提醒会**平滑下落补位**，不会悬空。
- **只有点弹窗里的「关闭」按钮才会关闭**（Alt+F4 / WM_CLOSE 会被拦截）；不自动消失、无超时。
- 只提醒主对话；子智能体（subagent）与 side 会话不弹；中止、出错、被拦截的轮次不弹。
- 仅支持 Windows（Windows PowerShell 5.1 + WPF，系统自带，无需安装依赖）。
- 提醒窗由 Host 侧直接弹出，不依赖页面是否打开或窗口是否最小化；与其他通知插件互不影响。

## 安装

需要 DeepSeek Harness `0.3.0-rc.4` 或兼容的 `0.3.x` 版本。

1. 克隆本仓库：
   ```powershell
   git clone https://github.com/pia/dsh-ping.git
   ```
2. 在 DSH 的 **设置 → 插件（Plugins）→ 添加插件** 中选择 `dsh-ping` 目录（或让宿主通过 `install_bundle` 安装该目录）。
3. 若插件管理器提示需要重启，重启一次 DeepSeek Harness。

> Windows 的本地目录安装会在 profile 的 `node_modules` 下创建 junction，它不能指向映射的网络盘；源码放在网络盘时，请先复制到本地磁盘再安装。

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
- `notify.js` 维护一个常驻的弹窗宿主连接：第一次提醒时启动一个 PowerShell/WPF 进程，之后每条提醒都是写到其 stdin 的一行 JSON。
- `popup.ps1` 单进程持有所有提醒窗：在右下角按槽位排布、关闭时用动画重新排布、播放提示音；stdin 断开且窗口全部关闭后自行退出。

## 目录结构

| 文件 | 作用 |
| --- | --- |
| `index.js` | Host 插件入口：监听会话事件、取标题、发提醒 |
| `notify.js` | 事件判定、标题读取、弹窗宿主连接（stdin JSON 行协议） |
| `popup.ps1` | 原生 WPF 提醒宿主：右下角堆叠、关闭后下落补位、置顶、仅按钮可关、叮咚音 |
| `assets/dingdong.wav` | 两音「叮咚」提示音（由 `scripts/make_chime.py` 生成） |
| `cordis.patch.yml` | Bundle 补丁，插入 `dsh-ping` 插件行 |
| `locale/*.json`、`icon.svg` | 插件管理器显示元数据与图标 |
| `scripts/test-notify.mjs` | 逻辑单元测试 |
| `scripts/verify-popup.ps1` | 弹窗行为自检（右下角位置、堆叠间距、WM_CLOSE 忽略、关闭后上方补位） |
| `scripts/preview.mjs` | 手动预览：带声音弹出示例提醒 |

## 验证与预览

```powershell
# 逻辑单元测试
node scripts/test-notify.mjs
# 弹窗行为自检（测试时静音；会短暂弹出三个测试窗并自动点「关闭」）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/verify-popup.ps1
# 手动预览三条带声音的提醒（会一直停留，逐条点「关闭」即可）
node scripts/preview.mjs
```

## 已知限制

- 仅支持 Windows；弹窗固定出现在主显示器工作区的右下角（已避开任务栏），不跟随多显示器或高 DPI 单独定位。
- 依赖系统自带的 Windows PowerShell 5.1（`powershell.exe`）。
- 会话标题取弹出瞬间已记录的标题；若模型自动生成的标题稍晚才到达，本次显示的是当时的标题。
- 提示音音量跟随系统音量，没有单独的插件音量设置。
- 关闭提醒后，上方提醒是约 0.24 秒的平滑下落动画，不是瞬间跳变。

## License

[MIT](./LICENSE)
