# FlashQuill · macOS

## 构建

在 Apple silicon Mac 上安装支持 SME2 的 Apple Clang、Rust stable 和 Python 3.12。在仓库根目录执行以下命令。首次构建下载 X-ASR 带标点模型、kaldi-native-fbank 和 KissFFT，打包时核对权重、词表和依赖校验值。成品已包含模型。

On Apple silicon, install Apple Clang with SME2 support, stable Rust and Python 3.12. Run these commands from the repository root. The initial build downloads the model and dependencies. The resulting app runs offline.

```sh
python3.12 -m venv target/build-env
export PYTHON="$PWD/target/build-env/bin/python"
"$PYTHON" -m pip install numpy onnx
model=sherpa-onnx-x-asr-zipformer-transducer-zh-en-punct-int8-2026-06-03
curl -fL "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$model.tar.bz2" -o "target/$model.tar.bz2"
tar -xjf "target/$model.tar.bz2" -C target
export XASR_SOURCE="$PWD/target/$model"
make -C xnative pack
make -C xnative package XASR_SIGN_IDENTITY=-
open dist/FlashQuill.app
```

运行 `bash scripts/dmg.sh` 生成临时签名的 DMG 和 SHA-256 校验文件。此构建方式不需要开发者账号，更新后可能需要重新授权。

Run `bash scripts/dmg.sh` to create an ad hoc signed disk image and checksum. No Apple Developer account is required. Updates may require new permissions.

## 测试

```sh
cargo test --locked --manifest-path core/Cargo.toml
make -C xnative check-bias
make -C xnative check-settings
bash tests/mac/languages.sh
```

## 复测

[性能报告](STOCK.md)使用 120 条公开录音。按 [sources.json](results/sources.json) 的 dataset、revision 和 path 获取三份 Parquet 文件，按 file 字段重命名放入 `$SHARDS`。将 `SENSE_SOURCE` 指向报告中 SenseVoice Small 的解压目录，沿用构建步骤的环境变量。下列命令在仓库根目录运行，测试音频和逐条识别文本不进仓库。

For the optional benchmark, download the three pinned dataset shards in [sources.json](results/sources.json) into `$SHARDS`, using the specified local file names. Set `SENSE_SOURCE` to the extracted SenseVoice Small directory and keep the build environment from above.

```sh
"$PYTHON" -m pip install -r xnative/requirements.txt
W=$(mktemp -d)
"$PYTHON" xnative/tests/prepare_main.py "$SHARDS" "$W/corpus"
export SHERPA_ONNX_LIB_DIR=$("$PYTHON" -c 'import pathlib,sherpa_onnx;print(pathlib.Path(sherpa_onnx.__file__).parent/"lib")')
export CARGO_TARGET_DIR="$W/reference"
cargo build --locked --release --manifest-path benchmarks/punct/Cargo.toml --features xasr-itn --bin memory
"$PYTHON" xnative/tests/stock.py --bench "$CARGO_TARGET_DIR/release/memory" --data "$W/corpus/data" \
  --xasr "$XASR_SOURCE" --sense "$SENSE_SOURCE" --out "$W/stock.json"
```
