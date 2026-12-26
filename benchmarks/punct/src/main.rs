// The Python driver verifies WAVs and writes mono f32le inputs. Time only the recognizer.
use serde_json::json;
use sherpa_onnx::{OfflineRecognizer, OfflineRecognizerConfig, OfflineTransducerModelConfig};
use std::{env, fs, io::{self, BufRead}, time::Instant};

fn main() {
    let mut args = env::args().skip(1);
    let mut cfg = OfflineRecognizerConfig::default();
    cfg.model_config.transducer = OfflineTransducerModelConfig {
        encoder: Some(args.next().expect("encoder")),
        decoder: Some(args.next().expect("decoder")),
        joiner: Some(args.next().expect("joiner")),
    };
    cfg.model_config.tokens = Some(args.next().expect("tokens"));
    cfg.model_config.num_threads = 2;
    cfg.model_config.provider = Some("cpu".into());
    cfg.decoding_method = Some(args.next().unwrap_or_else(|| "greedy_search".into()));
    cfg.max_active_paths = args.next().map_or(4, |s| s.parse().expect("beam width"));
    cfg.hotwords_score = args.next().map_or(0.0, |s| s.parse().expect("boost score"));
    cfg.model_config.modeling_unit = Some("cjkchar".into());
    let hotwords = args.next();
    let debug = env::var_os("SHOW_TOKENS").is_some();

    let start = Instant::now();
    let rec = OfflineRecognizer::create(&cfg).expect("load offline transducer");
    let load_ms = start.elapsed().as_secs_f64() * 1000.0;
    println!("{}", json!({"load_ms":load_ms}));
    for line in io::stdin().lock().lines() {
        let id = line.expect("input id");
        let bytes = fs::read(format!("{id}.f32")).expect("audio");
        assert!(!bytes.is_empty() && bytes.len() % 4 == 0);
        let audio: Vec<_> = bytes.chunks_exact(4)
            .map(|chunk| f32::from_le_bytes(chunk.try_into().unwrap())).collect();
        let start = Instant::now();
        let stream = match &hotwords {
            Some(words) => rec.create_stream_with_hotwords(words),
            None => rec.create_stream(),
        };
        stream.accept_waveform(16000, &audio);
        rec.decode(&stream);
        let result = stream.get_result().expect("recognition result");
        let text = result.text;
        let ms = start.elapsed().as_secs_f64() * 1000.0;
        if debug {
            eprintln!("{id} {:?}", result.tokens);
        }
        println!("{}", json!({"uid":id, "ms":ms, "text":text}));
    }
}
