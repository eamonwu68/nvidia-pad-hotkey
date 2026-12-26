# 手柄背键 → NVIDIA 截图 / 录屏热键

把支持**组合宏**的手柄背键（例如北通阿修罗2 Pro 的 M1/M2）变成 NVIDIA 截图与录屏开关的 Windows 托盘小工具。

常驻托盘、开机自启、**多套命名配置方案一键切换**、组合键与提示音效可在图形界面里修改，**不修改游戏、不注入 DLL、不安装驱动**。

![设置界面](docs/settings-combo1.png)

![组合键选择](docs/settings-combo2.png)

## 功能

- **组合键 → 截图 / 录屏**：识别手柄上 2–4 个键同时按下的组合，转成 `Alt+F1`（NVIDIA 截图）与 `Alt+F9`（NVIDIA 录制开关）。
- **配置方案（Profiles）**：每个方案是一套完整的「组合键 + 截图方式 + 音效 + 时间参数」。
  - 侧边栏列表点击即切换并立即生效，不用重启；
  - 支持**新建（自定义命名）**、**重命名**、**删除**；
  - 内置「默认」方案不可删除，作为回退。
- **图形化设置窗口**：深色标题栏 + 卡片式分组的浅色界面，所有设置一屏可见。
- **多套提示音效**：快门、Windows 通知、通用提示、叮、轻点、风铃、自定义 wav，**可关闭音效**，支持「试听」。
- **两种截图方式**
  - `nvidia`：向系统注入 `Alt+F1`，交给 NVIDIA 自己保存。
  - `builtin`：脚本直接抓屏保存（绕开 NVIDIA 抓屏偶发卡死），保存路径与命名**跟随 NVIDIA 设置**，可配提示音。
- **连拍保护**：截图最小间隔 + 突发次数限制，避免高频截图把保存管线打挂。
- **托盘控制**：左键单击暂停/启用；右键菜单包含 设置、重新载入配置、打开配置文件、试听提示音、隐藏图标、退出。
- **单实例**、隐藏后重新运行脚本即可唤出图标。
- 所有时间参数、音效、启动是否暂停都在配置里，可手改 JSON。

## 工作原理

```
手柄背键（北通宏发出组合键，如 LB+RB+RS）
        │
        ▼
XInputGetState 读取按键位（15ms 轮询）
        │  组合键判定（默认 1500ms 窗口）
        ▼
┌───────────────┴────────────────┐
│ nvidia 模式                     │ builtin 模式
│ keybd_event(Alt+F1) → NVIDIA    │ GDI 抓屏 → 写 PNG（路径跟随 NVIDIA）
└─────────────────────────────────┘
```

本工具**只做两件事**：用 Windows 公开 API（XInput）读取手柄状态；发送键盘事件或保存屏幕截图。代码全部在 `nvidia-pad-hotkey.ps1` 里，可逐行审阅。

## 安装

1. 下载本仓库（`Code → Download ZIP` 或 `git clone`）。
2. 解压到一个**固定目录**（快捷方式、开机自启都指向绝对路径，之后别移动）。
3. 双击 `nvidia-pad-hotkey.ps1`；若系统拦截，可在 PowerShell 中执行：

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\nvidia-pad-hotkey.ps1
   ```

4. 托盘区出现**绿色圆形**图标（Win11 默认收在 `^` 溢出面板里，可拖出来固定）。图标是**灰色**表示已暂停——点一下启用。
5. 装开机自启（可选）：

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\nvidia-pad-hotkey.ps1 -Install
   ```

   取消：`-Uninstall`。

> 首次运行会在同目录生成 `hotkey-config.json` 和 `profiles/默认.json`（均已加入 `.gitignore`，不随仓库分发）。
> 想先看一份模板可以用 `config.example.json`。

## 配合手柄宏使用

1. 用**北通智控 / 外设助手**给背键 M1、M2 各录一个宏（例如 `LB+RB+RS`、`LB+RB+LS`），**保存到设备**。
2. 在托盘「设置...」里把截图/录屏组合键勾成**同一组键**，保存并生效。
3. 按下背键 → 脚本识别 → 截图 / 录屏。

换游戏时：北通里把宏改成该游戏不会同时出现的键，再把这里的组合改成同一组即可。

## 配置方案（Profiles）

![多套配置](docs/settings-combo1.png)

| 操作 | 说明 |
|---|---|
| **切换** | 左侧列表点击方案名，立即写入并重新载入（正在运行的实例同步生效） |
| **新建配置** | 把**当前界面上的设置**保存为一个新名字（如「游戏A」），并自动切换到它 |
| **重命名** | 给当前方案改名（「默认」不可重命名） |
| **删除** | 删除当前方案（有二次确认；「默认」不可删除），删除后自动回到「默认」 |
| **保存并生效** | 把界面上的修改写回当前方案；切换前若有未保存修改，会询问「保存后切换 / 放弃并切换 / 取消」 |

存储位置：

```
hotkey-config.json          ← 当前生效的配置（含「当前配置」字段）
profiles/
  默认.json
  游戏A.json
  游戏B.json                ← 每个方案一个文件，文件名即方案名
```

> 备份/迁移：把 `profiles/` 整个复制走即可；想恢复时粘贴回来，重新打开设置即可看到。

## 提示音效

设置窗口「提示音效」下拉里可选（本机缺少的 Windows 音频会自动隐藏）：

| 选项 | 说明 |
|---|---|
| 快门 · 相机咔嚓（默认） | 随附的合成快门声 `shutter.wav` |
| 通知 · Windows Notify | 系统 `Windows Notify.wav` |
| 系统 · 通用提示 | 系统 `Windows Notify System Generic.wav` |
| 叮 · 短促清亮 | 系统 `ding.wav` |
| 轻点 · 菜单命令 | 系统 `Windows Menu Command.wav` |
| 风铃 · 轻柔 | 系统 `chimes.wav` |
| 自定义 wav 文件 | 用「浏览…」选任意 `.wav`；也可直接填路径 |
| **关闭音效** | 不播放任何声音 |

点「▷ 试听」可立即听效果（只预览，不改当前保存值）。只有内置抓屏成功时会播放提示音。

## 命令行动作

| 参数 | 说明 |
|---|---|
| （无参数） | 运行，出现托盘图标 |
| `-ShowSettings` | 直接打开设置窗口 |
| `-Install` / `-Uninstall` | 安装 / 移除开机自启 |
| `-StartPaused` | 启动即暂停（配置里也可设） |
| `-Diag` | 详细诊断日志（记录每一次按键变化） |
| `-Test` | 日志同时打印到控制台 |
| `-ShotNow` | 立即用内置方式截一张（自检） |

## 配置说明（`hotkey-config.json`）

| 字段 | 默认 | 说明 |
|---|---|---|
| `当前配置` | `默认` | 当前启用的方案名（界面切换时自动维护） |
| `启动时暂停` | `true` | 启动后不自动工作，需点托盘图标启用 |
| `截图方式` | `nvidia` | `nvidia` 或 `builtin`。建议用 `builtin` |
| `截图_组合键` | `LB,RB,RS` | 2–4 个键，逗号/加号分隔，如 `LB+RS` |
| `录制_组合键` | `LB,RB,LS` | 同上 |
| `组合键_判定窗口毫秒` | `1500` | 各键按下的最大时间跨度 |
| `轮询间隔毫秒` | `15` | 越小越灵敏，越吃 CPU |
| `截图_最小间隔毫秒` | `3000` | 两次截图最小间隔 |
| `截图_突发保护_张数/窗口秒/静默秒` | `4 / 30 / 10` | 窗口内超过张数则静默一段时间 |
| `录屏_最小间隔毫秒` | `600` | 两次录制开关最小间隔 |
| `截图提示音方案` | `shutter` | `shutter` `notify` `generic` `ding` `menu` `chimes` `custom` `off` |
| `内置截图_程序名` | `""` | 留空自动识别前台程序，决定子文件夹名 |
| `内置截图提示音` | `true` | 旧字段：仅用于兼容旧配置，`off` 方案时为 `false` |
| `内置截图提示音_文件` | `""` | 自定义 wav 路径（`custom` 方案使用） |

可用按键名：`A B X Y LB RB LS RS Start Back Up Down Left Right`（LT/RT 暂不支持）。

配置里还有一段 `说明` 字段，只是给人看的文本。

## 内置抓屏的保存路径

- 根目录读取 NVIDIA 的 `DefaultPathW`（`HKCU\SOFTWARE\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS`），默认 `E:\NVIDIA`；读不到则用 `E:\NVIDIA`。
- 子目录按**当前前台程序名**（桌面为 `Desktop`）。
- 文件名：`<程序名> Screenshot yyyy.MM.dd - HH.mm.ss.ff.png`，与 NVIDIA 命名一致，混在同一目录也不违和。
- 如果某些游戏的程序名与 NVIDIA 的文件夹名不一致，可在设置里填 `内置截图_程序名` 覆盖。

## 注意 & 常见问题

- **NVIDIA 截图偶发“按了没反应”**：NVIDIA 的截图管线在高频或录屏切换后会卡住，只有重启能恢复。`builtin` 模式完全绕开它；NVIDIA 录屏（`Alt+F9`）一直较稳。
- **内置抓屏黑屏**：GDI 抓屏对**独占全屏**游戏可能得到黑屏。把游戏设为「无边框窗口化」即可；或切回 `nvidia` 方式。
- **找不到托盘图标**：双击桌面快捷方式（或重新运行脚本）会把已有实例的图标唤出；图标被隐藏时同理。
- **开机不自动工作**：默认 `启动时暂停=true`，在设置里取消勾选即可。
- **提示音太小 / 想换**：在「提示音效」里点「试听」选一个；或选「自定义 wav 文件」。
- **两个方案会不会冲突**：不会。同一时间只有当前方案生效；切换时旧方案的状态会被重置。
- **反作弊**：本工具是**用户态按键注入**，没有内存读写、没有 DLL 注入、没有驱动。绝大多数情况下没有问题，但它不是硬件键盘；介意的话竞技排位前点一下托盘暂停。

## 文件结构

```
nvidia-pad-hotkey.ps1   主程序（PowerShell + WinForms）
nvidia-pad-hotkey.ico   图标（快捷方式 / 任务栏）
shutter.wav             默认截图提示音（合成快门声）
config.example.json     配置模板
profiles/               各配置方案的 JSON（运行时生成，不纳入 git）
docs/                   设计说明与示意图
  controller-keys-visual.html      手柄背面双键布局（基础）
  controller-keys-symmetric.html   中心对称「三明治」模块（DIY 硬件路线）
  controller-keys-wiring.html      XIAO 接线与烧录说明
  controller-keys-pico.html        Pico 中间层（手柄 → Pico → PC）路线
  *.png                            对应预览图
```

`docs/` 里是「不用脚本、自己做一个蓝牙双键模块 / Pico 中间层」的探索与图纸，供参考。

## 版本管理

- 使用语义化版本（`vMAJOR.MINOR.PATCH`），每次发版在 `CHANGELOG.md` 记录。
- 发布：打 tag 并创建 GitHub Release。
- `.github/workflows/syntax.yml` 会在 push/PR 时用 PowerShell 解析器检查脚本语法。

当前版本：**v1.1.0**

## 许可

[MIT](LICENSE)

## 免责声明

本项目仅供个人学习与自用。请遵守所使用游戏、手柄厂商的用户协议；因使用本工具产生的任何账号或设备问题由使用者自行承担。
