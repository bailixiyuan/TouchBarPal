# TouchBarPal 1.5

1.5 的主要内容是**界面**：设置窗口整体重做成卡片式、主条真正铺满整条触控栏、
App 区改成原生可滑动的图标条，菜单栏标记换成「外框 + 细 T」。

## 下载

- `TouchBarPal-1.5-universal.dmg`（推荐）
- `TouchBarPal-1.5-universal.zip`

Universal 2（`arm64` + `x86_64`），要求 macOS 13.0+ 与 Touch Bar 硬件。

## 设置窗口

![设置窗口](https://raw.githubusercontent.com/bailixiyuan/TouchBarPal/main/docs/images/settings-bar.png)
![音乐设置](https://raw.githubusercontent.com/bailixiyuan/TouchBarPal/main/docs/images/settings-music.png)

- 左侧五个分区（工具栏 / 快捷输入 / 监控 / 音乐 / 通用），右侧按 macOS 13 系统设置的分组卡片重排；
  窗口 900 × 680，最小 780 × 560，长页可滚动，浅深色跟随系统。
- 间距、字号、圆角、卡片描边全部收进 `Sources/PreferencesDesign.swift` 的 token：
  侧栏 208 pt、行高 44 / 49 pt、卡片圆角 10 pt、页边距 32 pt、页标题栏 28 pt，改版式不再散落各文件。
- 卡片底色用 `controlBackgroundColor`、页面底色浅色 `#F0F0F2` / 深色 `#191A22`，
  滚动时页面底色始终填满，不会再出现白卡片贴到窗口边缘的接缝。
- 打开设置窗口时会临时切到 `.regular` 激活策略，Dock 里能看到图标、Cmd-Tab 能切到它；
  关窗口回到 `.accessory`，平时仍然只挂在状态栏。
- 截图由 `tools/render-settings.sh` 离屏渲染（`settings-bar / phrases / monitors / music / general / dark` 六张），
  渲染器同时打印每页内容高度，版式回归可以直接比对数字。

## 宠物形象：平铺选择

![设置](https://raw.githubusercontent.com/bailixiyuan/TouchBarPal/main/docs/images/settings-general.png)

- 下拉框换成缩略图网格：每格显示该宠物待机帧裁剪后的真实样子，选中有强调色描边 + 勾选角标。
- 18 只宠物在 720 pt 宽的内容区排 5 列、每格 104 pt（高 118 pt），卡片高约 502 pt。
- 新增「宠物墙」开关：关掉后主条不再显示宠物墙 chip，省出的宽度立刻还给 App 区。

## 主条：铺满 + 可滑动

- **宽度**：`NSCustomTouchBarItem` 的宽度完全由 view 的 `intrinsicContentSize` 决定。
  实测（窗口 956 pt）：写死 860 → 右边空 96 pt；写死 1200 → 被窗口裁掉 244 pt；
  `noIntrinsicMetric` → 系统只给 892 pt，仍空 64 pt。改为**采纳所在 Touch Bar 窗口的宽度**后
  得到 `bounds = 956 / window = 956`，真正铺满。
- **App 区**：从自绘平移改成 `NSScrubber`（`mode = .free`、`itemAlignment = .none`、
  `showsAdditionalContentIndicators = true`、滚动静性关闭、项 28 × 30、间距 3），
  与应用页同一套原生滑动，越界的 App 可以滑出来看；自定义列表上百个 App 也不会被 14 个上限吃掉。
- **布局顺序**：固定 chip 从左往右（剪贴板、快捷输入、应用、快捷键、宠物墙、音乐）→ 监控 chip →
  App 图标条吃掉剩余宽度；宠物画在顶层。极窄时先按右到左丢掉音乐、宠物墙、监控，
  再钳住 chip，任何元素都不会画到边界之外。

## 菜单栏标记

![菜单栏标记](https://raw.githubusercontent.com/bailixiyuan/TouchBarPal/main/docs/images/icon-menubar.png)

- 换成 `M5 外框细 T`：14.6 pt 圆角描边框（描边 1.4、圆角 4.2），框内横杠 9.4 × 2.2、竖笔 2.2。
- 仍是 18 pt 画布里 16 × 16 的满盒尺寸，但 1x 墨量从 140 px 降到 100 px（−28.6%），
  在系统天气、电池那排实心图形旁边不再糊成一团；1x 中轴竖切三段（框上边 / 杠+竖笔 / 框下边），
  细笔画没有丢线。
- 旧的四款（满高 T、满高胶囊条、堆叠三横条、方板三窗）保留在 `BrandIcon.Style`，
  `--dump-menubar-styles` 可导出全部五款对比。

## App 目录

- `LSUIElement` 过滤不再一刀切：只跳过 `/System/` 里的系统代理，第三方菜单栏 App
  （如 LocalSend、RunCat、Mos 等）现在也会出现在列表里。本机扫描结果从 106 个候选里识别到 97 → 106 个可用项。

## 自检

`--selftest` 扩到 **129 项**，新增覆盖：

- 设置界面：卡片/行高/分隔线几何、页面可滚动、深浅色底色采样、Dock 激活策略往返。
- 宠物选择：每只一个格子、选中态唯一、缩略图裁剪不为空、换行与高度增长。
- App 目录：临时假 bundle（menubar / plain / agent）验证筛选规则。
- 主条：App 条铺到右边缘、条目数等于列表长度、超出时可滑、点按映射到正确索引、
  窄条上 chip 溢出被钳制、宠物覆盖层不吃触摸。

## 安装

见 [docs/INSTALL.md](https://github.com/bailixiyuan/TouchBarPal/blob/main/docs/INSTALL.md)。

App 为本地签名、未公证。首次打开请右键 →「打开」，或：

```bash
xattr -dr com.apple.quarantine /Applications/TouchBarPal.app
```

## 已知限制

- 全局 Touch Bar 使用私有 API，系统大版本升级后可能失效。
- 未公证，无法上架 Mac App Store。
- 快捷键与粘贴依赖辅助功能权限。
- 音乐页依赖网易云页面结构与它的调试端口。
- 触控栏可见宽度有限（实测 956 pt 里 App 区最多分到 892 − 固定 chip 的宽度），
  开着多个监控时一屏只能看到 3–5 个 App 图标，其余需要滑动。

## 致谢

音乐封面流的想法与原始实现来自 [NikoBuildNothing/TouchFlow](https://github.com/NikoBuildNothing/TouchFlow)，
按其「非盈利、标注创意来源」的要求移植并署名。Now Playing 读取器包含 BSD-3-Clause 的
`MediaRemoteMini.dylib`（nowplaying-cli），许可全文随包分发。

**完整说明：** https://github.com/bailixiyuan/TouchBarPal
