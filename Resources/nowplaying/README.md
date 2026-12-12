# Now Playing 读取器

音乐封面流用这两个文件把「系统正在播放什么」读出来，用来给进度条做时间锚点：

- `read-nowplaying.pl`：TouchBarPal 自己的 Perl 胶水脚本（来源：TouchFlow，MIT）。
- `MediaRemoteMini.dylib`：BSD 3-Clause，来自
  [nowplaying-cli](https://github.com/kirtan-shah/nowplaying-cli) 的 `src/mediaremote-mini/`，
  固定 commit `8c8c1fa4820681fd4bbd6a17ce0a5655e1f4ebe7`。
  许可见同目录 `BSD-3-Clause.txt`。

## 为什么用 Perl 中转

macOS 只对系统签名的进程返回 Now Playing 数据；自建 App 直接读会拿到空结果。
系统解释器 `/usr/bin/perl` 可以，所以 App 启动 Perl 脚本，脚本用 `DynaLoader`
加载 dylib 并调用它的 `adapter_get`，把 JSON 打到 stdout。

```bash
# 自测（必须用绝对路径，perl 在 hardened runtime 下不接受相对路径）
/usr/bin/perl "$PWD/Contents/Resources/nowplaying/read-nowplaying.pl" \
              "$PWD/Contents/Resources/nowplaying/MediaRemoteMini.dylib"
```

## 重新编译 dylib

```bash
# 需要 clang 与 Xcode Command Line Tools
curl -fsSL "https://codeload.github.com/kirtan-shah/nowplaying-cli/tar.gz/8c8c1fa4820681fd4bbd6a17ce0a5655e1f4ebe7" -o /tmp/np.tar.gz
tar xzf /tmp/np.tar.gz -C /tmp
# 按 TouchFlow 的 scripts/build-adapter.sh 编译 arm64 + x86_64 再 lipo 合并
```

`build.sh` 会把本目录整体复制到 `TouchBarPal.app/Contents/Resources/nowplaying/`。