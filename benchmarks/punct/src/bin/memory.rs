// macOS memory probe for P0-5. Run one model and one configuration per process.
#[cfg(feature = "xasr-itn")]
#[path = "../../../../core/src/itn.rs"]
mod itn;
use serde_json::{json, Value};
use sherpa_onnx::*;
use std::{env, fs, io::{self, BufRead, Read}, time::Instant};

#[repr(C)]
#[derive(Default)]
struct Usage {
    uuid: [u8; 16],
    // rusage_info_v4 from sys/resource.h, first 8 quantities through phys_footprint.
    time_and_faults: [u64; 6],
    rss: u64,
    footprint: u64,
    to_logical_writes: [u64; 20],
    max_footprint: u64,
    remainder: [u64; 6],
}

extern "C" {
    #[cfg(feature = "memory-allocator")] fn mem_open(limit: usize);
    #[cfg(feature = "memory-allocator")] fn mem_close();
    fn proc_pid_rusage(pid: i32, flavor: i32, info: *mut Usage) -> i32;
}

fn sample(mut event: Value) {
    assert_eq!(std::mem::size_of::<Usage>(), 296);
    assert_eq!(std::mem::offset_of!(Usage, max_footprint), 240);
    let mut usage = Usage::default();
    // SAFETY: macOS RUSAGE_INFO_V4 writes a fixed-size, C-layout rusage_info_v4.
    let rc = unsafe { proc_pid_rusage(std::process::id() as i32, 4, &mut usage) };
    assert_eq!(rc, 0);
    assert!(usage.max_footprint >= usage.footprint && usage.footprint > 0);
    event["rss"] = usage.rss.into();
    event["footprint"] = usage.footprint.into();
    event["max_footprint"] = usage.max_footprint.into();
    println!("{event}");
}

enum Engine {
    Offline(OfflineRecognizer),
    Online(OnlineRecognizer),
}

impl Engine {
    fn open(kind: &str, provider: &str, paths: &[String], hot: bool) -> Self {
        if kind == "online" {
            let mut c = OnlineRecognizerConfig::default();
            c.model_config.transducer = OnlineTransducerModelConfig {
                encoder: Some(paths[0].clone()), decoder: Some(paths[1].clone()),
                joiner: Some(paths[2].clone()),
            };
            c.model_config.tokens = Some(paths[3].clone());
            c.model_config.num_threads = 2;
            c.model_config.provider = Some(provider.to_owned());
            c.model_config.model_type = env::var("XASR_ONLINE_MODEL_TYPE").ok();
            c.decoding_method = Some("greedy_search".into());
            c.max_active_paths = 4;
            return Self::Online(OnlineRecognizer::create(&c).expect("online recognizer"));
        }
        let mut c = OfflineRecognizerConfig::default();
        if kind == "sense" {
            c.model_config.sense_voice = OfflineSenseVoiceModelConfig {
                model: Some(paths[0].clone()), language: Some("auto".into()),
                // Keep the historical benchmark default. The SenseVoice ITN
                // comparison opts in explicitly for both ONNX and ORT inputs.
                use_itn: env::var("BENCH_SENSE_ITN").as_deref() == Ok("1"),
            };
        } else {
            assert_eq!(kind, "offline");
            c.model_config.transducer = OfflineTransducerModelConfig {
                encoder: Some(paths[0].clone()), decoder: Some(paths[1].clone()),
                joiner: Some(paths[2].clone()),
            };
        }
        c.model_config.tokens = Some(paths.last().unwrap().clone());
        c.model_config.provider = Some(provider.to_owned());
        c.model_config.num_threads = 2;
        c.model_config.modeling_unit = Some("cjkchar".into());
        if let Ok(name) = env::var("MODEL_TYPE") { c.model_config.model_type = Some(name); }
        c.decoding_method = Some(if hot {"modified_beam_search"} else {"greedy_search"}.into());
        // Mirror the Mac app's optional wider local hotword search.
        c.max_active_paths = if hot && env::var("BENCH_WIDE").as_deref() == Ok("1") { 8 } else { 4 };
        c.hotwords_score = 2.0;
        Self::Offline(OfflineRecognizer::create(&c).expect("offline recognizer"))
    }

    fn decode(&self, x: &[f32], words: Option<&str>) -> String {
        match self {
            Self::Offline(rec) => {
                let s = match words {
                    Some(w) => rec.create_stream_with_hotwords(w),
                    None => rec.create_stream(),
                };
                s.accept_waveform(16000, x);
                rec.decode(&s);
                s.get_result().expect("result").text
            }
            Self::Online(rec) => {
                let s = rec.create_stream();
                for part in x.chunks(320) {
                    s.accept_waveform(16000, part);
                    while rec.is_ready(&s) { rec.decode(&s); }
                }
                s.accept_waveform(16000, &vec![0.; 25600]);
                s.input_finished();
                while rec.is_ready(&s) { rec.decode(&s); }
                rec.get_result(&s).expect("result").text
            }
        }
    }
}

fn main() {
    let args: Vec<_> = env::args().skip(1).collect();
    let words = env::var("BENCH_WORDS").ok();
    #[cfg(feature = "memory-allocator")]
    let threshold = env::var("MEM_THRESHOLD").ok().map(|s| s.parse::<usize>().unwrap());
    #[cfg(feature = "memory-allocator")]
    // SAFETY: one registration in this benchmark process, before any sessions.
    if let Some(limit) = threshold { unsafe { mem_open(limit); } }
    sample(json!({"phase":"before"}));
    let start = Instant::now();
    let rec = Engine::open(&args[0], &args[1], &args[2..], words.is_some());
    let mut ready = json!({"phase":"ready", "ms": start.elapsed().as_secs_f64()*1000.});
    if cfg!(feature = "xasr-itn") && args[0] == "offline" {
        ready["xasr_itn"] = Value::Bool(true);
    }
    sample(ready);
    for line in io::stdin().lock().lines() {
        let uid = line.unwrap();
        let mut file = fs::File::open(format!("{uid}.f32")).expect("input");
        let n = usize::try_from(file.metadata().unwrap().len()).unwrap();
        assert!(n > 0 && n % 4 == 0);
        let block = block_size(n, env::var_os("BENCH_UNSPLIT_30").is_some());
        let mut total_ms = 0.0;
        let mut pieces = Vec::new();
        let mut remaining = n;
        while remaining > 0 {
            let mut bytes = vec![0; remaining.min(block)];
            file.read_exact(&mut bytes).unwrap();
            remaining -= bytes.len();
            let audio: Vec<_> = bytes.chunks_exact(4)
                .map(|v| f32::from_le_bytes(v.try_into().unwrap())).collect();
            drop(bytes);
            let start = Instant::now();
            let text = rec.decode(&audio, words.as_deref());
            #[cfg(feature = "xasr-itn")]
            let text = if args[0] == "offline" { itn::normalize(&text) } else { text };
            pieces.push(text);
            total_ms += start.elapsed().as_secs_f64() * 1000.;
        }
        // Hard cuts test memory only. Production segmentation needs speech boundaries.
        sample(json!({"phase":"decode","uid":uid,"ms":total_ms,
                      "segments":pieces.len(),"text":pieces.join(" ")}));
    }
    drop(rec);
    #[cfg(feature = "memory-allocator")]
    // SAFETY: all streams and the sole recognizer have been dropped.
    if threshold.is_some() { unsafe { mem_close(); } }
    sample(json!({"phase":"released"}));
}

const SECOND: usize = 16000 * std::mem::size_of::<f32>();

fn block_size(bytes: usize, stress: bool) -> usize {
    if bytes <= 15 * SECOND || (stress && bytes <= 30 * SECOND) {
        bytes
    } else {
        // Equalize blocks to avoid a very short last slice.
        let frames = bytes / 4;
        let count = bytes.div_ceil(10 * SECOND);
        4 * frames.div_ceil(count)
    }
}

#[test]
fn length_guard() {
    assert_eq!(block_size(15 * SECOND, false), 15 * SECOND);
    assert_eq!(block_size(30 * SECOND, true), 30 * SECOND);
    for seconds in [16, 20, 30, 31, 60, 600] {
        let size = block_size(seconds * SECOND, false);
        assert!(size <= 10 * SECOND && size % 4 == 0);
    }
    assert_eq!(block_size(60 * SECOND, true), 10 * SECOND);
}
