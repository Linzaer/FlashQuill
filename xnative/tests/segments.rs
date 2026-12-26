//! Exercise the Mac dictation task, including pause splitting and final ITN.
#[path = "../src/native.rs"]
mod native;
#[path = "../app/passes.rs"]
mod passes;
use passes::{Models, Task};
use std::{
    env, fs,
    io::{self, BufRead},
    path::Path,
};
use xasr_core::{Segmenter, RATE};

fn main() {
    let args: Vec<_> = env::args().collect();
    if args[1] == "--finish" {
        let parts = io::stdin()
            .lock()
            .lines()
            .collect::<Result<Vec<_>, _>>()
            .unwrap();
        let text = xasr_core::finish_text_with_period(parts, false);
        println!("{}", xasr_core::itn::normalize(&text));
        return;
    }
    let resources = Path::new(&args[1]);
    let mut models = None;
    Models::prepare(&mut models, resources, String::new(), false, false);
    let models = models.unwrap();
    assert!(models.ready());
    for (i, name) in args[2..].iter().enumerate() {
        let bytes = fs::read(name).unwrap();
        assert_eq!(bytes.len() % 4, 0);
        let audio: Vec<_> = bytes
            .chunks_exact(4)
            .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
            .collect();
        // Export independent segment boundaries for the original offline engine.
        let mut cuts = Segmenter::default();
        let mut count = 0;
        let mut save = |x: &[f32]| {
            assert!(x.len() <= 10 * RATE);
            let mut buf: Vec<u8> = x.iter().flat_map(|f| f.to_le_bytes()).collect();
            buf.resize(buf.len().max(RATE), 0); // pad short tails to 250 ms
            fs::write(format!("part-{i}-{count}.f32"), buf).unwrap();
            count += 1;
        };
        cuts.feed(&audio, &mut save);
        cuts.flush(save);
        let mut task = Task::new((i + 1) as u64);
        assert_eq!(task.id, (i + 1) as u64);
        task.format_numbers = true;
        for chunk in audio.chunks(320) {
            assert!(task.feed(&models, chunk, true).is_none());
            assert_eq!(task.committed_utf16(), 0);
        }
        let (text, failed) = task.finish(&models);
        assert!(!failed);
        fs::write(format!("result-{i}.txt"), text).unwrap();
        println!("{count}");
    }
}
