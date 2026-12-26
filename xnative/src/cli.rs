use xasr_core::{hotwords, itn, Segmenter, RATE};
mod native;
use native::Engine;
use std::{
    env, fs,
    io::{self, BufRead, Read},
    time::Instant,
};

extern "C" {
    fn proc_pid_rusage(pid: i32, flavor: i32, info: *mut u64) -> i32;
}
fn event(phase: &str, ms: f64, uid: &str, text: &str) {
    // macOS rusage_info_v4 has 296 bytes, RSS at +64, footprint at +72 and peak at +240.
    let mut u = [0u64; 37];
    assert_eq!(
        unsafe { proc_pid_rusage(std::process::id() as i32, 4, u.as_mut_ptr()) },
        0
    );
    let text = text.replace('\\', "\\\\").replace('"', "\\\"");
    println!(
        r#"{{"phase":"{phase}","ms":{ms},"segments":1,"uid":"{uid}","text":"{text}","rss":{},"footprint":{},"max_footprint":{}}}"#,
        u[8], u[9], u[30]
    );
}
fn audio(path: &str, pcm: &mut Vec<f32>) -> Result<(), String> {
    let err = "Expected 16 kHz mono float32 (.f32 or WAV) or PCM16 WAV";
    let size = fs::metadata(path).map_err(|e| e.to_string())?.len() as usize;
    if size > 256 << 20 || size == 0 {
        return Err(err.into());
    }
    if path.ends_with(".f32") {
        if size % 4 != 0 {
            return Err(err.into());
        }
        pcm.resize(size / 4, 0.0);
        // All bit patterns are valid f32. The engine validates finite input.
        let bytes = unsafe { std::slice::from_raw_parts_mut(pcm.as_mut_ptr().cast::<u8>(), size) };
        fs::File::open(path)
            .and_then(|mut f| f.read_exact(bytes))
            .map_err(|e| e.to_string())?;
        return Ok(());
    }
    let raw = fs::read(path).map_err(|e| e.to_string())?;
    let mut data = &raw[..];
    let mut pcm16 = false;
    {
        if data.len() < 12 || &data[..4] != b"RIFF" || &data[8..12] != b"WAVE" {
            return Err(err.into());
        }
        let mut fmt = false;
        let mut rest = &data[12..];
        data = &[];
        while rest.len() >= 8 {
            let n = u32::from_le_bytes(rest[4..8].try_into().unwrap()) as usize;
            let p = rest.get(8..8 + n).ok_or(err)?;
            if &rest[..4] == b"fmt " && n >= 16 {
                if p[2..8] != [1, 0, 128, 62, 0, 0] {
                    return Err(err.into());
                }
                pcm16 = p[..2] == [1, 0] && p[14..16] == [16, 0];
                fmt = pcm16 || (p[..2] == [3, 0] && p[14..16] == [32, 0]);
            } else if &rest[..4] == b"data" {
                data = p;
            }
            rest = rest.get(8 + n + n % 2..).unwrap_or_default();
        }
        if !fmt {
            return Err(err.into());
        }
    }
    if data.is_empty() || data.len() % (if pcm16 { 2 } else { 4 }) != 0 {
        return Err(err.into());
    }
    pcm.clear();
    if pcm16 {
        pcm.extend(
            data.chunks_exact(2)
                .map(|x| i16::from_le_bytes(x.try_into().unwrap()) as f32 / 32768.),
        )
    } else {
        pcm.extend(
            data.chunks_exact(4)
                .map(|x| f32::from_le_bytes(x.try_into().unwrap())),
        )
    }
    Ok(())
}
fn main() -> Result<(), String> {
    let mut args = env::args().skip(1);
    let (mut model, mut resident, mut bench, mut format) = (None, false, false, true);
    let mut files = Vec::new();
    let mut personal = 0usize;
    let (mut dictionary, mut wide) = (None, false);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--model" => model = args.next(),
            "--hotwords" => dictionary = Some(args.next().ok_or("Expected phrase file")?),
            "--personal-count" => {
                personal = args.next().and_then(|s| s.parse().ok()).filter(|&n| n <= 128)
                    .ok_or("Expected personal phrase count between 0 and 128")?;
            }
            "--wide" => wide = true,
            "--resident" => resident = true,
            "--bench" => bench = true,
            "--no-itn" => format = false,
            "--help" => {
                println!("xasr --model model.xai [--resident] [--no-itn] [--hotwords FILE [--personal-count N] [--wide]] (--bench | FILE...)\n16 kHz mono .f32 or WAV. Longer files use local pause segmentation.");
                return Ok(());
            }
            s if s.starts_with("--") => return Err(arg),
            _ => files.push(arg),
        }
    }
    if bench != files.is_empty() {
        return Err("Choose --bench or audio files".into());
    }
    let model = model.ok_or("Expected --model")?;
    if bench {
        event("before", 0., "", "");
    }
    let start = Instant::now();
    let mut engine = Engine::open(std::path::Path::new(&model), resident)?;
    if let Some(file) = dictionary {
        let tokens = fs::read_to_string(std::path::Path::new(&model).with_file_name("tokens.txt"))
            .map_err(|e| e.to_string())?;
        let words = fs::read_to_string(file).map_err(|e| e.to_string())?;
        if personal > words.lines().count() {
            return Err("Personal count exceeds dictionary size".into());
        }
        let encoded = hotwords::Vocabulary::parse(&tokens).compile_native_ranked(&words, personal);
        if encoded.is_empty() {
            return Err("No supported hotwords".into());
        }
        engine.configure(&encoded, wide)?;
    } else if wide || personal != 0 {
        return Err("--wide and --personal-count require --hotwords".into());
    }
    if bench {
        event("ready", start.elapsed().as_secs_f64() * 1e3, "", "");
    }
    let mut pcm = Vec::with_capacity(15 * 16000);
    let mut process = |file: &str, uid: &str| -> Result<(), String> {
        audio(file, &mut pcm)?;
        let t = Instant::now();
        let result = if pcm.len() <= 15 * RATE {
            let text = engine.decode(&pcm)?;
            if format {
                itn::normalize(text)
            } else {
                text.to_owned()
            }
        } else {
            if bench {
                return Err("Bench audio must fit one 15 s window".into());
            }
            let mut split = Segmenter::default();
            let mut parts = Vec::new();
            let mut collect = |x: &[f32]| parts.push(engine.decode(x).map(str::to_owned));
            split.feed(&pcm, &mut collect);
            split.flush(&mut collect);
            let combined = xasr_core::finish_text_with_period(
                parts.into_iter().collect::<Result<_, _>>()?,
                true,
            );
            if format {
                itn::normalize(&combined)
            } else {
                combined
            }
        };
        let ms = t.elapsed().as_secs_f64() * 1e3;
        if bench {
            event("decode", ms, uid, &result);
        } else {
            println!("{result}");
        }
        Ok(())
    };
    if bench {
        for line in io::stdin().lock().lines() {
            let id = line.map_err(|e| e.to_string())?;
            if id.is_empty()
                || !id
                    .bytes()
                    .all(|c| c.is_ascii_alphanumeric() || b"_-. ".contains(&c))
            {
                return Err("Invalid file ID".into());
            }
            process(&format!("{id}.f32"), &id)?;
        }
    } else {
        for file in files {
            process(&file, "")?;
        }
    }
    drop(pcm);
    drop(engine);
    if bench {
        event("released", 0., "", "");
    }
    Ok(())
}
