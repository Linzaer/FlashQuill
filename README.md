<p align="center">
  <picture>
    <source media="(max-width: 510px)" srcset="docs/brand/banner-zh-mobile.png">
    <img src="docs/brand/banner-zh.png" width="838" alt="FlashQuill 闪羽 · 轻若羽翼，声落成文。">
  </picture>
</p>
<p align="center">
  <img src="docs/brand/badges/version.svg" alt="version: v0.4.0-beta.1">
  <a href="LICENSE"><img src="docs/brand/badges/mit.svg" alt="license: MIT"></a>
  <img src="docs/brand/badges/macos.svg" alt="platform: macOS 15+">
  <img src="docs/brand/badges/architecture.svg" alt="architecture: Apple Silicon">
  <img src="docs/brand/badges/stack.svg" alt="built with: Rust · C++ · Objective-C">
</p>
<p align="center"><a href="https://github.com/Linzaer/FlashQuill/releases/download/v0.4.0-beta.1/FlashQuill-0.4.0-beta.1-arm64.dmg"><strong>↓ 下载 Mac 版 · Apple Silicon</strong></a> · <a href="CHANGELOG.md">更新日志</a></p>
<p align="center"><a href="README.en.md">English</a> · <a href="#安装与授权">安装与授权</a> · <a href="xnative/README.md#构建">从源码构建</a></p>

FlashQuill 闪羽是一款追求极致性能与轻量化的 macOS 离线语音输入工具。基于 [X-ASR](https://huggingface.co/GilgameshWind/X-ASR-zh-en) 模型，闪羽针对 Apple Silicon 深度优化了推理引擎，实测识别延迟中位数约 **29 毫秒**，引擎峰值内存仅 **13.5 MB**。支持跨应用输入、中英文混说与个性化词典，断网也能畅快使用。

<p align="center"><img src="docs/brand/demo.gif" width="840" alt="测试编辑器内回放中英文示例语音，轻按右 Command 开始，再按一次填入。"></p>

## 离线识别性能

三款引擎均使用 **Apple M6 的 CPU** 进行推理，分别用同一组 120 条中英文录音测试三轮。与 X-ASR 和 SenseVoice Small 的原版 ONNX 模型相比，闪羽的**识别延迟降低 56.3% 至 72.3%**，**引擎峰值内存减少超过 98%**。

<p align="center">
  <img src="docs/brand/speed-zh.svg" width="840" alt="按闪羽、原版 X-ASR ONNX、原版 SenseVoice Small ONNX 的顺序，识别延迟中位数分别为 28.98、66.37、104.68 毫秒，引擎峰值内存为 13.53、736.38、910.08 MB，单条平均 CPU 耗时为 51.65、156.55、210.27 毫秒。">
</p>

闪羽按需读取 X-ASR 离线非流式模型，减少内存占用。听写长段落时，闪羽会边录边分段识别，结束时一次填入全文。

[测试方法与完整数据](xnative/STOCK.md)

## 安装与授权

1. 打开下载的 `.dmg`，将 **FlashQuill** 拖入「应用程序」，再从那里打开。
2. 若首次启动时 macOS 无法验证 FlashQuill，确认来源可信后，前往「系统设置 → 隐私与安全性」，点[「仍要打开」](https://support.apple.com/zh-cn/102445)，再点「打开」。
3. 点菜单栏的羽毛图标，进入「设置 → 通用」，开启两项权限。

   - **麦克风**用于录音。点「允许麦克风」，在系统弹窗中点「允许」。
   - **辅助功能**用于全局快捷键和跨应用填入。点「开启跨应用…」，在系统设置中启用 FlashQuill。若出现「系统与 App 保护覆盖」，选择「控制整台 Mac 和所有 App」。

## 开始听写

点进输入框，按住 <kbd>右 ⌘</kbd> 说话，松开填入。也可以轻按一次开始，再按一次结束。按 <kbd>Esc</kbd> 取消。闪羽只填入文字，发送由你决定。

<p align="center"><img src="docs/brand/settings.png" width="600" alt="闪羽通用设置，可更改快捷键和麦克风"></p>

## 日常使用

- **中英混说**。自动补标点、整理数字和中英文间距。
- **[我的词典](docs/brand/dictionary.png)**。支持内置热词和个人词典，可添加人名、产品名和纠错规则。
- **断网也能用**。无需账号。闪羽不上传音频，不保存录音或转录历史。部分应用会用剪贴板填入，无法定位输入框时可手动粘贴。

---

[源代码 MIT](LICENSE) · [X-ASR 模型 Apache 2.0](xnative/licenses/X-ASR-Apache-2.0.txt) · [第三方声明](xnative/THIRD_PARTY.md)
