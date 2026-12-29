# 提词器 · macOS 原生小工具

一个给自己录口播用的本地提词器：两个窗口、不联网、不登录、无第三方依赖。给「用 MacBook 摄像头 + OBS 录自己」的场景设计，只有提词窗浮在屏幕上，不会被摄像头画面录入。

![控制台界面](docs/screenshot.png)

## 下载

到 [Releases](../../releases) 下载最新的 `Teleprompter-macOS.zip`，解压后把 `提词器.app` 拖到「应用程序」即可。

- 系统要求：macOS 13 或更新
- 通用二进制：Apple Silicon 与 Intel 均可运行
- 首次打开若被 Gatekeeper 拦截（本地 ad-hoc 签名、未公证）：右键 → **打开**，或到「系统设置 → 隐私与安全性」点「仍要打开」

## 重录本段

点击控制台「重录本段 (T)」，或点提词窗后按 T。以空白行分段，回到视口顶部当前段开头，段首落在视口顶部下约两行（随字号缩放），留出起读空间；空白间隔归前段。自动换行不分段，播放与暂停状态保持，不加倒计时。Space 开始/暂停，R 回到全文顶部并暂停，滚轮回拨后继续滚动行为不变。本地 ad-hoc 签名、未公证，首次打开按上文方式放行。

## 功能

- **两个窗口**：控制台负责编辑脚本与调参数；提词窗是黑底半透明的悬浮阅读窗，始终置顶，可跟随到所有桌面 / 全屏空间
- **提词脚本编辑**：粘贴或修改任意多行文本，提词窗实时同步；脚本自动记住
- **开始 / 暂停**：点「开始 (Space)」，或点一下提词窗后按空格
- **手动滚动不打断**：在提词窗内用滚轮、触控板或方向键手动滚动，松手后会从新位置继续自动滚动；暂停状态下手动滚动不会自动开始
- **回到顶部**：按 `R` 或点「回到顶部 (R)」；滚到结尾自动停下，再按空格从头开始
- **外观参数**：不透明度 25% – 100%、字号 24 – 96 pt、滚动速度 10 – 200 pt/s，自动记住
- **拖动与缩放**：按住提词窗内任意位置拖动窗口，拖边缘调整大小
- **关于作者**：控制台右下角「社长杨鹏鹏 · 版本 V1.1」可点击，查看简介与 GitHub
- **无界面自检**：`提词器.app/Contents/MacOS/Teleprompter --selftest`

## 配合 OBS 录制的建议

- OBS 里只添加「视频采集设备」选 MacBook 摄像头并录制；提词窗浮在屏幕上方，不会被摄像头画面录入
- 把提词窗拖到摄像头镜头附近，朗读时视线偏移更小
- 本工具不包含全局快捷键：空格只在提词窗是当前键盘焦点时生效，点一下提词窗即可

## 从源码构建

```sh
./build.sh
```

需要 macOS 自带的 `swiftc`、`lipo`、`codesign`、`ditto`、`iconutil`，无任何外部依赖或网络请求。

- 产物：`build/Teleprompter-macOS/提词器.app` 和 `build/Teleprompter-macOS.zip`
- 界面自检渲染：`提词器.app/Contents/MacOS/Teleprompter --snapshot /tmp/preview` 会生成控制台和提词窗两张 PNG

## 目录结构

```
src/main.swift    全部应用代码（单文件 Swift / AppKit）
assets/           应用图标源文件与 AppIcon.icns
build.sh          双架构构建、签名与打包脚本
Info.plist        Bundle 配置
docs/             文档截图
```

## 作者

社长杨鹏鹏 · [GitHub @mazaoshe](https://github.com/mazaoshe)

## License

[MIT](LICENSE)
