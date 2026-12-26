# FlashQuill 第三方组件

* [X-ASR](https://github.com/Gilgamesh-J/X-ASR) 使用本地带标点的 Zipformer Transducer int8 导出与原词表。打包器核对 benchmarks/punct/hashes.json 中的 SHA-256，重排权重并保留原数值。权重不加入源代码仓库。
* [sherpa-onnx 2.0.4](https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4/sherpa-onnx/csrc) 作为对照识别器，用于核对离线解码和热词行为。
* [ONNX Runtime 1.28.2](https://github.com/microsoft/onnxruntime/tree/v1.28.2/onnxruntime/core/mlas/lib) 用于对照测试。向量激活和 Softmax 沿用 MLAS 多项式的系数与舍入约定，许可见 onnxruntime-MIT.txt。对数近似使用 [Eigen](https://gitlab.com/libeigen/eigen/-/tree/1d8b82b0740839c0de7f1242a3585e3390ff5f33) 中对应有理函数的系数。运行时无需安装上述库。
* [kaldi-native-fbank 1.23.3](https://github.com/csukuangfj/kaldi-native-fbank/tree/v1.23.3) 和 [KissFFT](https://github.com/mborgerding/kissfft/tree/febd4caeed32e33ad8b2e0bb5ea77542c40f18ec) 提供窗口、Mel 频谱和实数 FFT。两份许可随应用放在 Resources/licenses。

## 发行包中的模型与许可

FlashQuill 自有代码使用 MIT，应用内附于 `licenses/LICENSE`。第三方代码、词表、模型与测试语料各自沿用上游许可。

- [X-ASR 项目](https://github.com/Gilgamesh-J/X-ASR)与[官方模型卡](https://huggingface.co/GilgameshWind/X-ASR-zh-en)标明 Apache-2.0。随包提供[许可全文](licenses/X-ASR-Apache-2.0.txt)。上游仓库根目录及所用导出包未见单独的 NOTICE。
- 导出来源为 [sherpa-onnx](https://k2-fsa.github.io/sherpa/onnx/x-asr/index.html) 的 `sherpa-onnx-x-asr-zipformer-transducer-zh-en-punct-int8-2026-06-03`。FlashQuill 将三个 ONNX 文件的参数按原生引擎布局重排并合并为 `model.xai`，保留原有参数值和量化系数，原样复制 `tokens.txt`。原始文件校验值见仓库 `benchmarks/punct/hashes.json` 的 punct 部分。未将模型改为 MIT。
- X-ASR-zh-en by the X-ASR authors, licensed under Apache-2.0. FlashQuill repacked the punctuated offline INT8 export into model.xai, changing the storage layout without retraining. The original token list is unchanged.
- 评测录音不随应用分发。基准测试使用 Google FLEURS 和 CAiRE ASCEND，报告仅提供统计结果。
