use crate::native::Engine;
use std::{cell::RefCell, path::Path};
use xasr_core::Segmenter;

pub struct Models {
    engine: Option<RefCell<Engine>>,
    words: String,
    wide: bool,
}
impl Models {
    pub fn compile_hotwords(vocab: &xasr_core::hotwords::Vocabulary, words: &str) -> String {
        if let Some((count, phrases)) = words.split_once('\t') {
            if let Ok(personal) = count.parse::<usize>() {
                return vocab.compile_native_ranked(phrases, personal);
            }
        }
        vocab.compile_native(words)
    }
    // Editing a dictionary replaces only the bias graph. The sole offline
    // model stays open and there is never a second set of streaming weights.
    pub fn prepare(slot: &mut Option<Self>, dir: &Path, words: String, wide: bool, _live: bool) {
        let wide = wide && !words.is_empty();
        let state = slot.get_or_insert_with(|| Self {
            engine: None,
            words: String::new(),
            wide: false,
        });
        if state.engine.is_none() {
            match Engine::open(&dir.join("model.xai"), false) {
                Ok(e) => {
                    state.engine = Some(RefCell::new(e));
                    state.words.clear();
                    state.wide = false;
                }
                Err(msg) => {
                    eprintln!("X-ASR initialization failed. {msg}");
                    return;
                }
            }
        }
        if state.words != words || state.wide != wide {
            let result = state
                .engine
                .as_mut()
                .unwrap()
                .get_mut()
                .configure(&words, wide);
            if let Err(msg) = result {
                state.engine = None;
                eprintln!("X-ASR dictionary configuration failed. {msg}");
                return;
            }
            state.words = words;
            state.wide = wide;
        }
    }
    pub fn ready(&self) -> bool {
        self.engine.is_some()
    }
    fn decode(&self, samples: &[f32]) -> Option<String> {
        let mut engine = self.engine.as_ref()?.borrow_mut();
        match engine.decode(samples) {
            Ok(text) => Some(text.to_owned()),
            Err(msg) => {
                eprintln!("X-ASR recognition failed. {msg}");
                None
            }
        }
    }
}
#[derive(Default)]
pub struct Task {
    pub id: u64,
    pub keep_period: bool,
    pub format_numbers: bool,
    pub failed: bool,
    audio: Segmenter,
    parts: Vec<String>,
}
impl Task {
    pub fn new(id: u64) -> Self {
        Self {
            id,
            ..Self::default()
        }
    }
    pub fn committed_utf16(&self) -> usize {
        0
    }
    pub fn feed(&mut self, models: &Models, x: &[f32], _preview: bool) -> Option<&str> {
        self.audio.feed(x, |samples| match models.decode(samples) {
            Some(text) => self.parts.push(text),
            None => self.failed = true,
        });
        None
    }
    pub fn finish(mut self, models: &Models) -> (String, bool) {
        self.audio.flush(|samples| match models.decode(samples) {
            Some(text) => self.parts.push(text),
            None => self.failed = true,
        });
        let mut text = xasr_core::finish_text_with_period(self.parts, self.keep_period);
        if self.format_numbers {
            text = xasr_core::itn::normalize(&text);
        }
        (text, self.failed)
    }
}
