<p align="center">
  <picture>
    <source media="(max-width: 510px)" srcset="docs/brand/banner-en-mobile.png">
    <img src="docs/brand/banner-en.png" width="838" alt="FlashQuill · Light as a feather, swift as speech.">
  </picture>
</p>
<p align="center">
  <img src="docs/brand/badges/version.svg" alt="version: v0.4.0-beta.1">
  <a href="LICENSE"><img src="docs/brand/badges/mit.svg" alt="license: MIT"></a>
  <img src="docs/brand/badges/macos.svg" alt="platform: macOS 15+">
  <img src="docs/brand/badges/architecture.svg" alt="architecture: Apple Silicon">
  <img src="docs/brand/badges/stack.svg" alt="built with: Rust · C++ · Objective-C">
</p>
<p align="center"><a href="https://github.com/Linzaer/FlashQuill/releases/download/v0.4.0-beta.1/FlashQuill-0.4.0-beta.1-arm64.dmg"><strong>↓ Download for Mac · Apple Silicon</strong></a> · <a href="CHANGELOG.md">Release notes</a></p>
<p align="center"><a href="README.md">简体中文</a> · <a href="#installation-and-permissions">Installation and permissions</a> · <a href="#build-from-source">Build from source</a></p>

FlashQuill is a fast, lightweight offline dictation app for macOS. Built on [X-ASR](https://huggingface.co/GilgameshWind/X-ASR-zh-en) and optimized for Apple silicon, its speech recognition engine achieved **29 ms median latency** and used just **13.5 MB of peak memory** in our benchmarks. Dictate across apps, mix English and Chinese in the same sentence, and use your personal dictionary, all offline.

<p align="center"><img src="docs/brand/demo.gif" width="840" alt="Offline demo with sample audio in a test editor. Tap Right Command, speak, then tap again to insert."></p>

## Offline transcription performance

All three engines ran inference on the **Apple M6 CPU**. We tested each engine three times on the same 120 English, Chinese and mixed-language clips. Compared with the stock ONNX versions of X-ASR and SenseVoice Small, FlashQuill cut **median latency by 56.3–72.3%** and **peak engine memory by over 98%**.

<p align="center">
  <img src="docs/brand/speed-en.svg" width="840" alt="FlashQuill, stock X-ASR ONNX and stock SenseVoice Small ONNX, respectively. Median latency was 28.98, 66.37 and 104.68 ms. Peak engine memory was 13.53, 736.38 and 910.08 MB. Mean CPU time per clip was 51.65, 156.55 and 210.27 ms.">
</p>

FlashQuill reads the offline, non-streaming X-ASR model on demand to keep memory use low. For longer passages, it transcribes chunks as you speak and inserts the full text when you finish.

[Benchmark methods and results](xnative/STOCK.md)

## Installation and permissions

1. Open the downloaded `.dmg`, drag **FlashQuill** into **Applications**, then launch it from there.
2. If macOS can’t verify FlashQuill on first launch and you trust the download, go to **System Settings → Privacy & Security**. Click [**Open Anyway**](https://support.apple.com/en-us/102445), then **Open**.
3. Click the feather in the menu bar, open **Settings → General**, and grant two permissions.

   - **Microphone** lets FlashQuill record your voice. Click **Allow Mic**, then **Allow**.
   - **Accessibility** enables global shortcuts and text insertion in other apps. Click **Enable Access…** and turn on FlashQuill in System Settings. If you see **System & App Protection Override**, allow FlashQuill to control your Mac and all apps.

## Start dictating

Click a text field. Hold <kbd>Right ⌘</kbd> to speak and release to insert. For hands-free dictation, tap once to start and again to finish. Press <kbd>Esc</kbd> to cancel. You decide when to send the text.

<p align="center"><img src="docs/brand/settings-en.png" width="600" alt="FlashQuill General settings with shortcut and microphone controls"></p>

## Everyday features

- **Bilingual dictation.** Get automatic punctuation, number formatting and spacing between Chinese and English.
- **[Personal dictionary](docs/brand/dictionary-en.png).** Use built-in hotwords or add your own names, product terms and corrections.
- **Works offline.** No account required. FlashQuill never uploads audio or saves recordings or transcript history. Some apps use the clipboard for insertion. If FlashQuill can’t locate a text field, you can paste manually.

## Build from source

With Apple Clang (SME2 support), Rust and Python 3.12 installed, run the [build commands](xnative/README.md#构建) from the repository root. The build downloads the model and dependencies and produces `dist/FlashQuill.app`.

---

[Source code · MIT](LICENSE) · [X-ASR model · Apache 2.0](xnative/licenses/X-ASR-Apache-2.0.txt) · [Third-party notices](xnative/THIRD_PARTY.md)
