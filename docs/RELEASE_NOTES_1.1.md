# TouchBarPal 1.1

1.1 的主打功能是**音乐封面流**：触控栏上一条可以翻的 3D 封面墙，直接操控网易云音乐桌面版。

## 下载

- `TouchBarPal-1.1-universal.dmg`（推荐）
- `TouchBarPal-1.1-universal.zip`

Universal 2（`arm64` + `x86_64`），要求 macOS 13.0+ 与 Touch Bar 硬件。

## 新增：音乐封面流

- **真实播放队列**：通过网易云本机调试端口（`127.0.0.1:9222`）读它自己的播放队列与当前曲目，
  显示的就是桌面端正在播的那一份列表，不是搜索、也不猜。
- **封面墙**：3D 扇形、惯性拖动、按歌曲 id 命中（同名歌不会串），轻点封面即播放。
- **信息栏**：封面、跑马灯歌名、歌手、第几首 / 共几首、播放状态、进度；底图为当前封面的模糊图。
- **进度对齐**：以网易云自己的进度条为准（拖动随之跟进），辅以系统 Now Playing 做时间锚点，秒数不来回跳。
- **歌词**：LRC 同步显示，过滤「作词 / 作曲」等制作行。
- **切歌兜底**：目标歌不在当前页面时先切回队列来源歌单再重试一次，并按曲目 id 校验是否真的切过去。
- **只在可见时工作**：离开音乐页立刻停轮询、停歌词请求、释放常亮；网易云退出约 5 秒后给一次提示。

## 新增：设置 › 音乐

十个外观滑杆（封面间距、大小、弧度、反射、模糊强度、字号等）与九个开关（隐藏信息栏、平面封面、隐藏反射、跑马灯等），
外加连接状态、**以调试模式重启网易云**、恢复外观默认。主条上的「音乐」入口可随时关掉。

## 新的命令行检查

```bash
TouchBarPal.app/Contents/MacOS/TouchBarPal --dump-music-queue   # 打印真实播放队列
TouchBarPal.app/Contents/MacOS/TouchBarPal --music-toggle       # 驱动网易云播放/暂停
TBP_START_PAGE=music TBP_MUSIC_DEMO=1 open -n TouchBarPal.app  # 不需要网易云的排版预览
```

## 其它改动

- 主条顺序加入「音乐」入口；设置窗口扩为五个标签页（工具栏 / 快捷输入 / 监控 / 音乐 / 通用）。
- 首次运行提示与使用说明补上音乐入口、调试端口说明。
- 自检新增 14 项：封面流几何、队列解析、歌词解析、设置面板适配等。
- `Info.plist` 增加 ATS 例外，允许访问本机 `ws://127.0.0.1` 与 http 封面。

## 安装

见 [docs/INSTALL.md](https://github.com/bailixiyuan/TouchBarPal/blob/main/docs/INSTALL.md)。

App 为本地签名、未公证。首次打开请右键 →「打开」，或：

```bash
xattr -dr com.apple.quarantine /Applications/TouchBarPal.app
```

音乐页还需要网易云音乐以调试端口启动，两种方式任选：

```bash
# 菜单里一键：设置 › 音乐 ›「以调试模式重启网易云」
open -n -a /Applications/NeteaseMusic.app --args --remote-debugging-port=9222
```

## 已知限制

- 全局 Touch Bar 使用私有 API，系统大版本升级后可能失效。
- 未公证，无法上架 Mac App Store。
- 快捷键与粘贴依赖辅助功能权限。
- 音乐页依赖网易云页面结构，网易云大版本更新后可能要跟着调整选择器。
- 从 Finder 正常启动的网易云不带调试端口，音乐页会提示未连接。

## 致谢

音乐封面流的想法与原始实现来自 [NikoBuildNothing/TouchFlow](https://github.com/NikoBuildNothing/TouchFlow)，
按其「非盈利、标注创意来源」的要求移植并署名。Now Playing 读取器包含 BSD-3-Clause 的
`MediaRemoteMini.dylib`（nowplaying-cli），许可全文随包分发。

**完整说明：** https://github.com/bailixiyuan/TouchBarPal