# TouchBarPal 1.2

1.2 换掉了产品图标：从「锤子」改成一眼能看出是什么的**触控栏工具条**。

## 下载

- `TouchBarPal-1.2-universal.dmg`（推荐）
- `TouchBarPal-1.2-universal.zip`

Universal 2（`arm64` + `x86_64`），要求 macOS 13.0+ 与 Touch Bar 硬件。

## 新图标

![图标](https://raw.githubusercontent.com/bailixiyuan/TouchBarPal/main/docs/images/icon.png)

- 一条亮色胶囊代表触控栏本身，里面嵌三块深紫卡块——宽度 2.6 : 1 : 1，第一块是渐变强调块，
  对应「栏上面的一排功能」。
- 深靛紫底、20% 圆角、8.5% 内缩、投影 + 内高光，遵循 macOS 图标网格；底色与 App 的深色条一致。
- 亮底 + 深块是刻意选的反向对比：在浅色桌面和深色 Dock 里都能立刻认出，16 px 下仍是一条完整的胶囊。
- 图标由 `tools/make-icon-candidates.swift` 用代码绘制，1024 px 主稿在 `docs/images/icon.png`，
  经 `tools/apply-icon.sh` 生成 `Resources/AppIcon.icns`；想改配色或段数改一行再跑即可。

同期在 `docs/icon-candidates/` 里保留了这次评比用到的全部 10 个方案（A/A1–A4、B–F）与对比图。

## 内容

功能与 1.1 相同：剪贴板历史、快捷输入、App 启动器、快捷键提示、系统监控、宠物墙，
以及**音乐封面流**（需要网易云音乐以调试端口启动，设置 › 音乐 里有「以调试模式重启网易云」）。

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

## 致谢

音乐封面流的想法与原始实现来自 [NikoBuildNothing/TouchFlow](https://github.com/NikoBuildNothing/TouchFlow)，
按其「非盈利、标注创意来源」的要求移植并署名。Now Playing 读取器包含 BSD-3-Clause 的
`MediaRemoteMini.dylib`（nowplaying-cli），许可全文随包分发。

**完整说明：** https://github.com/bailixiyuan/TouchBarPal