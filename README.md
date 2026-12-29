# Gee

[![最新版本](https://img.shields.io/github/v/release/EvanTop/gee?label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=black)](https://github.com/EvanTop/gee/releases/latest)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)](https://github.com/EvanTop/gee/releases/latest)
[![MIT](https://img.shields.io/badge/license-MIT-black)](./LICENSE)
[![下载量](https://img.shields.io/github/downloads/EvanTop/gee/total?label=%E4%B8%8B%E8%BD%BD&color=black)](https://github.com/EvanTop/gee/releases)

把桌面变成文件夹的收纳分区 —— 拖入即移动，不留副本，不占 Dock。

macOS 14+｜原生 AppKit 绘制｜无第三方依赖｜菜单栏常驻

设计者：[Evan](https://evan.top)

![分区外观（深色壁纸）](docs/shot-zones-dark.png)

![分区外观（浅色壁纸）](docs/shot-zones-light.png)

## 它是什么

桌面上可以摆几块几乎看不见的半透明分区，每块绑定一个真实文件夹。
把文件拖进去，文件就**真实移动**到那个文件夹里 —— 不建副本，不覆盖同名文件，能一键撤销。

它解决的是一个很具体的麻烦：桌面上的东西越堆越多，但是——

- 按文件夹整理太慢，得开 Finder、找到目录、拖过去、回来；
- 用「叠放 / 堆栈」只能按系统规则自动分类，不能自己指定位置和归属；
- 第三方收纳工具往往要接管整个桌面，还常驻一堆进程。

Gee 只做一件事：桌面上留几个「看得见但几乎不存在」的框，拖进去就是移动。全天候运行，常驻内存 20–50 MB 左右（视分区数与文件数），只出现在菜单栏。

## 功能

- **拖入即移动**：真实 `FileManager.moveItem` 语义；同名文件自动去重成 `文件名 2.pdf`，不覆盖任何东西。
- **四档材质**：雾 3% / 沙 12% / 玻璃 26% / 列表无底色，每档都为亮暗壁纸各配一套 token。
- **自动反相**：按壁纸平均亮度采样，亮壁纸上标题和文件名自动转深色，3% 底色下也不会消失。
- **安静**：没有工具条、没有常驻按钮，悬停时只有标题、文件名、图标与描边提亮；所有操作都在右键菜单里。
- **多选与框选**：⌘ 逐个加减、⇧ 范围选择、空白处拖动框选；选中态是中性细描边，不用彩色框。
- **可拖出**：按住已选文件拖出分区，拖到别的分区即移动，拖到 Finder 同卷移动、按 ⌥ 复制。
- **每个分区独立**：档位、列数、排列方式、不透明度、位置、尺寸全部单独记忆。
- **撤销**：误拖了一堆文件，菜单栏「撤销上次收纳」一次性退回原位。
- **不碰系统**：不改 Finder 设置、不注入桌面、不需要辅助功能权限；只在你第一次拖文件时申请「桌面文件夹」访问。

## 安装

### 下载安装包（推荐）

直接下载：[**Gee-1.0.dmg**](https://github.com/EvanTop/gee/releases/download/Gee_v1.0/Gee-1.0.dmg)（348 KB，字节数 356551）

- SHA-256：`8fc0fe42ec0c6f383442115bfaadf3da19f93f36e780aced005d66287f171f92`
- 也可以在 [Releases](https://github.com/EvanTop/gee/releases) 里找对应版本。

打开 DMG 后，把 `Gee.app` 拖进「应用程序」即可。

Gee 是 ad-hoc 签名的开源应用，**没有经过 Apple 公证**，所以首次打开时系统会提示「无法验证开发者」。处理方式：

1. 在「应用程序」里对 Gee 右键 → 打开 → 再点「打开」（只需一次）；
2. 或者执行一次：

```bash
xattr -dr com.apple.quarantine /Applications/Gee.app
```

启动后 Gee 只在菜单栏出现图标（`LSUIElement`，不占 Dock），并在 `~/Desktop/Gee/` 下自动建一个「今日」分区。

### 从源码构建

需要 Xcode Command Line Tools（Swift 6 工具链）。仓库不依赖任何第三方库：

```bash
git clone https://github.com/EvanTop/gee.git
cd gee
./build.sh release      # swift build + 组装 dist/Gee.app + ad-hoc 签名
./package.sh            # 可选：打成 dist/Gee-1.0.dmg 并输出 SHA-256
open dist/Gee.app
```

`build.sh` 里的 `VERSION` 就是写入 `Info.plist` 的 `CFBundleShortVersionString`，改它即可改版本号；设置面板与「关于」面板显示的版本都从这一处读取，不会不同步。

## 版本更新

设置面板最下方有「版本更新」区。检查时机：

| 时机 | 是否发请求 |
|---|---|
| 启动 5 秒后 | 距上次检查 ≥ 6 小时才请求 |
| 打开设置面板 / 关于窗口 | 距上次检查 ≥ 10 分钟才请求 |
| 点「检查更新」按钮 | 立即请求，不受间隔限制 |

时间戳存在 `Gee.lastUpdateCheckAt`，所以正常使用时基本不用管，需要立刻确认时点一下按钮即可。

- 检查源（两条通道并行，取版本更高的那个）：
  1. GitHub Release：`https://api.github.com/repos/EvanTop/gee/releases/latest`，下载资产里的 `.dmg`；
  2. 仓库内 `releases/` 目录：文件名以 `Gee-` 开头、`.dmg` 结尾，如 `Gee-1.0.dmg`（还没建 Release 时也能更新）。
- 有新版本时，按钮变成「下载并更新」；下载完成后变「安装并重启」，点一下就把当前 `Gee.app` 换成新版本并自动重启（旧版本移入废纸篓，失败会回滚）。
- 当前版本号与「关于」窗口同源（`CFBundleShortVersionString`），检测到新版本时两处都会显示 `v1.0 → v1.1`。
- 不做静默自动安装：任何替换动作都需要你点一次确认。
- 也可以点「GitHub 仓库」打开仓库首页，手动去 Releases 下载。

> 发新版本时：把 `build.sh` 里的 `VERSION` 改掉 → `./build.sh release && ./package.sh` → 把 `dist/Gee-<版本>.dmg` 放进仓库 `releases/` 目录（或挂到 GitHub Release 上）。Gee 会自动检测到。

## 使用

| 操作 | 方式 |
|---|---|
| 收纳文件 | 把文件 / 文件夹拖进分区任意位置 |
| 选中文件 | 单击（中性细描边 + 极浅底） |
| 打开文件 | 双击 |
| 多选 | ⌘ 单击逐个加减，⇧ 单击按范围选 |
| 框选 | 在空白处按住拖动，蓝色选框圈中的都会选中 |
| 拖动拿走 / 复制 | 按住任意已选文件拖出：拖到别的分区即移过去，拖到 Finder 同卷移动、跨卷或按 ⌥ 复制 |
| 在 Finder 中显示 | 右键 → 在 Finder 中显示分区文件夹 |
| 移动分区 | 按住标题行拖动（也支持 ⌥ 拖任意空白处） |
| 调整分区大小 | 拖右下角（指针变十字，悬停时显示斜线握把） |
| 打开分区文件夹 | 双击空白处，或右键 → 在 Finder 中打开 |
| 翻页看更多文件 | 鼠标在分区上滚动滚轮，右下角显示「当前区间 / 总数」 |
| 按内容撑开尺寸 | 右键分区 → 按内容调整尺寸 |
| 把分区绑到已有文件夹 | 右键分区 → 指定文件夹…（分区名跟随文件夹名） |
| 把分区文件夹搬家 | 右键分区 → 移动文件夹到…（文件整体移动，分区自动跟随） |
| 换收纳位置 | 菜单栏 → 设置… → 收纳位置「更改…」/「恢复默认」 |
| 换排列方式 | 右键分区 → 排列方式（按名称 / 修改日期 / 类型 / 大小 / 保持原顺序，各带升降序） |
| 改档位 / 列数 / 重命名 / 隐藏 | 右键分区 |
| 调全局不透明度 | 菜单栏 → 设置…（⌘,）→ 拖动滑块，实时生效，范围 15%–100% |
| 调单块不透明度 | 右键分区 → 此分区不透明度（跟随全局 / 100% / 80% / 60% / 40% / 25%） |
| 撤销上次收纳 | 菜单栏 → 撤销上次收纳（或右键 → 撤销上次收纳） |
| 新建分区 | 菜单栏 → 新建分区 → 输入名称 |
| 一键隐藏所有分区 | 菜单栏 → 显示 / 隐藏所有分区（⌘⇧D） |
| 开机自启动 | 菜单栏 → 设置… → 分区 → 开机自启动 |

![设置面板](docs/shot-settings.png)

## 视觉

| 档位 | 常驻底 | 悬停底 | 说明 |
|---|---|---|---|
| 雾 Fog | 白 3% | 白 12% | 只有文件名，几乎融进壁纸 |
| 沙 Sand | 白 12% | 白 17% | 默认，轻微毛玻璃 |
| 玻璃 Glass | 白 26% | 白 32% | 最实，适合壁纸很花时 |
| 列表 List | 无底 | 白 6% | 只排文件名，信息密度最高 |

- 毛玻璃用系统 `NSVisualEffectView` 材质，不自行模糊，所以性能和功耗与系统面板同量级。
- 文件名在暗壁纸上带柔和黑影、亮壁纸上带白晕，保证 3% 底色下依然可读。
- 四角弧度滑块 0–36（默认 18），0 是完全直角，36 接近胶囊。

## 排列方式

右键分区 → 排列方式，每个分区独立保存：

| 方式 | 升序含义 |
|---|---|
| 按名称 | A → Z（数字与中文按系统自然排序） |
| 按修改日期 | 旧 → 新 |
| 按类型 | 扩展名分组，同类型内按名称；文件夹排最前 |
| 按大小 | 小 → 大（文件夹按 0 计） |
| 保持原顺序 | 文件系统返回顺序，不受名称影响 |

同一切换也支持降序。排序只影响显示，不改动磁盘上的文件。

## 外观（浅色 / 深色）

设置面板「外观 → 模式」三档，**完全独立于系统外观** —— 系统是浅色时也能整体切成深色：

| 选项 | 设置面板 / 菜单 | 分区块 | 字体 |
|---|---|---|---|
| 跟随系统（默认） | 跟系统外观 | 白雾，按壁纸亮度决定 | 亮壁纸深字、暗壁纸浅字 |
| 浅色 | 强制浅色 | 白雾加厚 | 深字 |
| 深色 | 强制深色（同系统深色样式） | 黑雾 | 白字 |

实现上切换 `NSApp.appearance`（aqua / darkAqua），所以设置面板、右键菜单、系统对话框会一起变。

「底色浓度」滑块（30%–200%）只改变底板厚度，不影响文字和图标清晰度 ——
想更黑但不想整块变淡，调它，而不是调不透明度。跟随系统时该项不生效（自动置灰）。

## 透明度

- **全局不透明度**：设置面板滑块，作用于所有分区，15%–100%，拖动即时生效，重启保留。
- **单块不透明度**：右键块内菜单可单独覆盖（跟随全局 / 100% / 80% / 60% / 40% / 25%）。
- 两者相乘：实际显示 = 单块 × 全局。例如单块 60%、全局 70%，最终 42%。
- 透明度是整块淡出（含文字与图标），不是只淡底板。低于 40% 时文件名会难辨认 ——
  想更隐形又要读得清，用「雾」档代替降低不透明度。

## 数据位置

| 内容 | 位置 |
|---|---|
| 分区配置 | `~/Library/Application Support/Gee/zones.json` |
| 分区内排序 | `~/Library/Application Support/Gee/order.json` |
| 收纳根目录 | 默认 `~/Desktop/Gee/`，可在设置里改（记在 `Gee.rootPath`） |
| 界面偏好 | `~/Library/Preferences/com.evan.gee.plist`（`Gee.appearanceMode` / `Gee.tintStrength` 等） |
| 更新检查时间戳 | `Gee.lastUpdateCheckAt` 偏好项 |

- 改根目录只影响**之后新建**的分区，已有分区不搬家 —— 需要单独搬的用右键「移动文件夹到…」
- 移除分区只删除分区视图，**不删除磁盘上的文件夹和文件**（会弹窗二次确认）。

## 工程结构

```
gee/
├── Package.swift               SwiftPM 工程（macOS 14+）
├── build.sh                    编译 + 组装 .app + ad-hoc 签名
├── package.sh                  生成分发用 .dmg（含 SHA-256）
├── LICENSE                     MIT 许可
├── Assets/AppIcon.icns         图标
├── docs/                       README 截图
├── releases/                   分发用 DMG（更新检查的备用通道）
└── Sources/Gee/
    ├── main.swift              启动入口（含 --render-* 离屏渲染）
    ├── AppDelegate.swift       菜单栏、菜单项、启动检查更新
    ├── ZoneController.swift    分区窗口生命周期、右键菜单、撤销
    ├── ZoneWindow.swift        贴在桌面层的无边框面板
    ├── ZoneContentView.swift   自绘材质、标题、图标网格、拖放
    ├── ZoneModel.swift         分区模型、JSON 持久化、壁纸亮度采样
    ├── FileOps.swift           真实移动、同名去重、撤销、图标
    ├── Appearance.swift        档位 token（四个档位 × 明暗两套）
    ├── SettingsPanel.swift     设置面板（外观、分区、收纳位置、版本更新）
    ├── AboutPanel.swift        关于面板
    ├── UpdateChecker.swift     GitHub Releases 检查、下载、替换重启
    ├── LaunchAtLogin.swift     登录项登记
    └── PreviewRenderer.swift   离屏渲染校验（--render-preview / -settings / -about）
```

![关于面板](docs/shot-about.png)

## 自检渲染

不进桌面也能验证绘制效果（CI 或改样式时很有用）：

```bash
./dist/Gee.app/Contents/MacOS/Gee --render-preview ./docs-preview   # 分区各档位 × 明暗
./dist/Gee.app/Contents/MacOS/Gee --render-settings ./docs-preview  # 设置面板
./dist/Gee.app/Contents/MacOS/Gee --render-about ./docs-preview     # 关于面板
```

会直接写出 PNG，不需要屏幕录制权限。

## 已知限制

- 分区窗口压在桌面图标之上，所以分区覆盖范围内无法直接点到桌面图标（挪开即可）。
- 毛玻璃用系统材质，模糊半径不可自定义。
- 分区最小尺寸 200×140；拖拽缩放的握把 30×30，需要瞄一下右下角。
- 只在自家 macOS 14 / 15 / 26 / 27 上验证过，未做 Intel 机型的实机测试（`swift build` 理论上通用）。
- 更新走 GitHub API，未登录时有每小时 60 次的速率上限（Gee 自己也做了 6 小时节流，正常使用不会碰到）。

## 反馈

有 bug 或想法，欢迎开 [Issue](https://github.com/EvanTop/gee/issues)。

## 许可

MIT License，见 [LICENSE](LICENSE)。
