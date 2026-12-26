//! Shared session rules. Only the UI thread can claim a completed session.
pub mod hotwords;
pub mod itn;
#[derive(Debug, PartialEq, Eq, Default, Clone, Copy)]
pub enum Phase {
    #[default]
    Idle,
    Held,
    Latched,
    Finishing,
}

#[derive(Default)]
pub struct Session {
    phase: Phase,
    id: u64,
    down_ms: u64,
}

#[derive(Clone, Copy)]
pub enum Event {
    Down,
    Up,
    Menu,
    Stop,
    Cancel,
    Chord,
}

impl Session {
    pub fn id(&self) -> u64 { self.id }
    pub fn phase(&self) -> Phase { self.phase }

    pub fn input(&mut self, event: Event, now: u64) -> Phase {
        use Event::*;
        use Phase::*;
        self.phase = match (self.phase, event) {
            (_, Cancel) | (Held, Chord) => Idle,
            (Idle, Down | Menu) => {
                self.id += 1;
                self.down_ms = now;
                if matches!(event, Menu) { Latched } else { Held }
            }
            (Held, Up) if now.saturating_sub(self.down_ms) < 280 => Latched,
            (Held, Up | Stop) | (Latched, Stop | Down | Menu) | (Held, Menu) => Finishing,
            (other, _) => other,
        };
        self.phase
    }

    pub fn claim(&mut self, id: u64) -> bool {
        if id != self.id || self.phase != Phase::Finishing { return false; }
        self.phase = Phase::Idle;
        true
    }
}

#[derive(PartialEq, Debug)]
pub enum Destination { Drop, Insert, Copy }

pub fn destination(protected: bool, same_target: bool, nonempty: bool) -> Destination {
    match (protected || !nonempty, same_target) {
        (true, _) => Destination::Drop,
        (false, true) => Destination::Insert,
        (false, false) => Destination::Copy,
    }
}

pub const RATE: usize = 16_000;
const LIMIT: usize = 10 * RATE;

const FRAME: usize = RATE / 50;

fn energy(frame: &[f32]) -> f32 {
    frame.iter().map(|v| v*v).sum::<f32>() / frame.len() as f32
}

fn floor(peak: f32) -> f32 {
    (peak * 0.0025).clamp(1e-8, 4e-6)
}

/// Frames are mono 16 kHz. A pause can flush a segment but never ends the session.
#[derive(Default)]
pub struct Segmenter {
    samples: Vec<f32>,
    quiet: usize,
    relative_quiet: usize,
    voiced: usize,
    peak_power: f32,
}

impl Segmenter {
    fn observe(&mut self, power: f32, n: usize) {
        self.peak_power = self.peak_power.max(power);
        // Room noise can exceed the conservative silence floor. A longer
        // pause at least 26 dB below speech also ends the current phrase.
        if power <= (self.peak_power * 0.0025).clamp(1e-8, 0.000064) {
            self.relative_quiet += n;
        } else {
            self.relative_quiet = 0;
        }
        if power > floor(self.peak_power) {
            self.voiced += n;
            self.quiet = 0;
        } else {
            self.quiet += n;
        }
    }

    // At the hard limit prefer the middle of a short, quiet gap. Keep the
    // uncommitted suffix for the next decode, without copying overlapping speech.
    fn cut(&self) -> usize {
        let start = 6*RATE;
        let mut best = (0, LIMIT);
        let mut run = 0;
        let threshold = (self.peak_power * 0.004).clamp(1e-8, 0.00004);
        for (i, frame) in self.samples[start..].chunks_exact(FRAME).enumerate() {
            if energy(frame) <= threshold {
                run += 1;
                if run >= 4 && run >= best.0 {
                    best = (run, start + (i+1-run/2)*FRAME);
                }
            } else {
                run = 0;
            }
        }
        if self.quiet >= 4*FRAME { LIMIT } else { best.1 }
    }

    pub fn feed(&mut self, mut x: &[f32], mut emit: impl FnMut(&[f32])) {
        while !x.is_empty() {
            let n = x.len().min(FRAME - self.samples.len()%FRAME);
            let (frame, rest) = x.split_at(n);
            x = rest;
            self.samples.extend_from_slice(frame);
            let len = self.samples.len();
            if len%FRAME != 0 { continue; }
            self.observe(energy(&self.samples[len-FRAME..]), FRAME);
            if (self.voiced >= RATE/20 && self.relative_quiet >= 30*FRAME)
                || (len >= 5*RATE && self.quiet >= 18*FRAME) {
                self.flush(&mut emit);
            } else if len == LIMIT {
                let cut = self.cut();
                if cut == LIMIT {
                    self.flush(&mut emit);
                } else {
                    let next = self.samples.split_off(cut);
                    self.flush(&mut emit);
                    self.samples = next;
                    for i in (0..self.samples.len()).step_by(FRAME) {
                        self.observe(energy(&self.samples[i..i+FRAME]), FRAME);
                    }
                }
            }
        }
    }

    /// All uncommitted samples, including the suffix retained by a lookback cut.
    pub fn pending(&self) -> &[f32] { &self.samples }

    pub fn voiced_samples(&self) -> usize { self.voiced }

    pub fn has_speech(&self) -> bool {
        self.voiced > 0
    }

    /// Borrow the uncommitted prefix without consuming samples or changing segmentation.
    pub fn preview(&self) -> Option<&[f32]> {
        (self.voiced >= RATE / 20 && self.samples.len() >= RATE / 2)
            .then_some(self.samples.as_slice())
    }

    pub fn flush(&mut self, mut emit: impl FnMut(&[f32])) {
        let rem = self.samples.len()%FRAME;
        if rem > 0 { self.observe(energy(&self.samples[self.samples.len()-rem..]), rem); }
        if self.voiced >= RATE / 20 { emit(&self.samples); }
        self.samples.clear();
        self.voiced = 0;
        self.peak_power = 0.;
        self.relative_quiet = 0;
        self.quiet = 0;
    }
}

/// Reuse the same offline recognizer at most once per interval. Only observations
/// of new speech warrant another pass over a growing segment.
#[derive(Default)]
pub struct PreviewClock {
    elapsed: usize,
    voiced: usize,
}

impl PreviewClock {
    pub fn due(&mut self, audio: &Segmenter) -> bool {
        let n = audio.samples.len();
        if n < self.elapsed { *self = Self::default(); }
        if audio.preview().is_none() || self.voiced == audio.voiced { return false; }
        if self.elapsed != 0 && n - self.elapsed < RATE * 3 / 5 { return false; }
        self.elapsed = n;
        self.voiced = audio.voiced;
        true
    }
}

pub fn finish_text(parts: Vec<String>) -> String {
    finish_text_with_period(parts, false)
}

pub fn finish_text_with_period(parts: Vec<String>, keep: bool) -> String {
    let mut out = String::new();
    for part in parts {
        let clean: String = part.split_whitespace().collect::<Vec<_>>().join(" ");
        if clean.is_empty() { continue; }
        if out.ends_with(|c: char| c.is_ascii()) && clean.starts_with(|c: char| c.is_ascii_alphanumeric()) {
            out.push(' ');
        }
        out.push_str(&clean);
    }
    if !keep && (out.ends_with('。') || (out.ends_with('.') && !out.ends_with(".."))) { out.pop(); }
    out.trim().to_owned()
}

#[cfg(test)]
mod tests {
    use super::{Event::*, Phase::*, *};

    #[test]
    fn period_preference_preserves_only_recognized_punctuation() {
        assert_eq!(finish_text_with_period(vec!["好。".into()],true),"好。");
        assert_eq!(finish_text_with_period(vec!["OK.".into()],false),"OK");
        assert_eq!(finish_text_with_period(vec!["OK".into()],true),"OK");
        assert_eq!(finish_text_with_period(vec!["好？".into()],false),"好？");
    }

    #[test]
    fn hold_and_repeat_deliver_once() {
        let mut s = Session::default();
        assert_eq!(s.input(Down, 0), Held);
        assert_eq!(s.input(Down, 250), Held);
        assert_eq!(s.input(Up, 280), Finishing);
        assert_eq!(s.input(Down, 500), Finishing);
        assert!(s.claim(1));
        assert!(!s.claim(1));
    }
    #[test]
    fn tap_and_menu_latch_until_explicit_stop() {
        let mut s = Session::default();
        s.input(Down, 0);
        assert_eq!(s.input(Up, 120), Latched);
        assert_eq!(s.input(Up, 140), Latched);
        assert_eq!(s.input(Down, 700), Finishing);
        assert!(s.claim(1));
        assert_eq!(s.input(Menu, 710), Latched);
        assert_eq!(s.input(Stop, 800), Finishing);
        assert!(s.claim(2));
    }
    #[test]
    fn chord_and_late_result_never_commit() {
        let mut s = Session::default();
        s.input(Down, 0);
        assert_eq!(s.input(Chord, 10), Idle);
        assert_eq!(s.input(Up, 20), Idle);
        s.input(Menu, 30);
        s.input(Stop, 60);
        s.input(Cancel, 65);
        s.input(Menu, 70);
        s.input(Stop, 100);
        assert!(!s.claim(1) && !s.claim(2) && s.claim(3));
    }
    #[test]
    fn delivery_protections() {
        assert_eq!(destination(true, false, true), Destination::Drop);
        assert_eq!(destination(false, true, false), Destination::Drop);
        assert_eq!(destination(false, false, true), Destination::Copy);
        assert_eq!(destination(false, true, true), Destination::Insert);
    }
    #[test]
    fn short_phrase_ends_on_sustained_quiet_not_a_breath() {
        let mut audio = Segmenter::default();
        let mut segments = vec![];
        for (value, frames) in [(0.1, 30), (0., 14), (0.1, 30), (0.003, 32)] {
            for _ in 0..frames {
                audio.feed(&[value; FRAME], |x| segments.push(x.len()));
            }
        }
        assert_eq!(segments.len(), 1);
        assert!(segments[0] >= (30+14+30+25)*FRAME);
        audio.feed(&[0.; RATE], |_| panic!("repeated commit"));
        audio.feed(&[0.04; RATE], |_| panic!("early commit"));
        audio.feed(&[0.; RATE], |x| segments.push(x.len()));
        assert_eq!(segments.len(), 2);
    }

    #[test]
    fn silence_and_long_speech() {
        let mut seg = Segmenter::default();
        seg.feed(&vec![0.; 11*RATE], |_| panic!());
        seg.flush(|_| panic!());
        let mut lens = vec![];
        seg.feed(&vec![0.1; 60*RATE], |x| lens.push(x.len()));
        assert_eq!(lens, vec![10*RATE; 6]);
        seg.feed(&vec![0.1; 6*RATE], |_| panic!());
        seg.feed(&vec![0.; RATE], |x| lens.push(x.len()));
        assert_eq!(lens.len(), 7);
        assert!(lens[6] < RATE*7);
    }
    #[test]
    fn gap_at_limit_carries_every_sample_once() {
        let mut x = vec![0.1; LIMIT + RATE + 73];
        x[8*RATE..8*RATE+6*FRAME].fill(0.);
        x[9*RATE..].fill(-0.2);
        for size in [127, FRAME, 1600, x.len()] {
            let mut audio = Segmenter::default();
            let mut parts = Vec::new();
            for chunk in x.chunks(size) {
                audio.feed(chunk, |p| parts.push(p.to_vec()));
            }
            assert_eq!(parts.len(), 1);
            assert_eq!(parts[0].len(), 8*RATE+3*FRAME);
            assert!(audio.has_speech());
            assert_eq!(audio.preview().unwrap(), &x[parts[0].len()..]);
            audio.flush(|p| parts.push(p.to_vec()));
            assert_eq!(parts.concat(), x);
        }
    }

    #[test]
    fn streaming_can_replay_a_short_lookback_suffix_before_offline_preview() {
        let mut x = vec![0.2; LIMIT];
        x[LIMIT-12*FRAME..LIMIT-8*FRAME].fill(0.);
        let mut audio = Segmenter::default();
        let mut committed = 0;
        audio.feed(&x, |part| committed += part.len());
        assert_eq!(committed, LIMIT-10*FRAME);
        assert!(audio.has_speech() && audio.preview().is_none());
        assert_eq!(audio.pending(), &x[committed..]);
        let used = audio.pending().len();
        audio.feed(&[-0.2; FRAME], |_| panic!());
        assert_eq!(&audio.pending()[used..], &[-0.2; FRAME]);
        audio.flush(|tail| assert_eq!(tail.len(), used + FRAME));
        assert!(audio.pending().is_empty());
    }

    #[test]
    fn sustained_speech_and_second_pause_keep_the_tail() {
        let mut x = vec![0.2; 21*RATE];
        x[7*RATE..7*RATE+4*FRAME].fill(0.);
        x[9*RATE..9*RATE+8*FRAME].fill(0.);
        let mut a = Segmenter::default();
        let mut cuts = Vec::new();
        a.feed(&x, |p| cuts.push(p.len()));
        a.flush(|p| cuts.push(p.len()));
        assert_eq!(cuts[0], 9*RATE+4*FRAME);
        assert!(cuts.iter().all(|&n| n <= LIMIT));
        assert_eq!(cuts.iter().sum::<usize>(), x.len());
    }

    #[test]
    fn ten_minutes_with_recurring_words_have_no_overlap() {
        let mut audio = Segmenter::default();
        let mut original = Vec::new();
        let mut count = 0;
        let mut seconds = 0;
        for i in 0..600 {
            let mut second = vec![0.1 + (i%7) as f32/100.; RATE];
            if i%9 == 7 { second[FRAME..6*FRAME].fill(0.); }
            original.extend_from_slice(&second);
            audio.feed(&second, |p| {
                assert_eq!(p, &original[count..count+p.len()]);
                count += p.len();
                seconds += 1;
            });
            assert!(audio.samples.len()<LIMIT);
            if count>0 { original.drain(..count); count=0; }
        }
        audio.flush(|p| { assert_eq!(p, original); count += p.len(); });
        assert_eq!(count, original.len());
        assert!(seconds >= 60);
    }

    #[test]
    fn soft_speech_is_not_dropped() {
        let mut seg = Segmenter::default();
        let mut delivered = 0;
        seg.feed(&vec![0.0005; RATE], |_| panic!());
        seg.flush(|samples| delivered += samples.len());
        assert_eq!(delivered, RATE);
    }
    #[test]
    fn live_snapshots_do_not_consume_audio_or_repeat_during_pauses() {
        let mut clock = PreviewClock::default();
        let mut a = Segmenter::default();
        let mut snapshots = Vec::new();
        let mut cuts = Vec::new();
        for i in 0..100 {
            a.feed(&[if i < 60 { 0.2 } else { 0.0 };320], |x| cuts.push(x.len()));
            if clock.due(&a) { snapshots.push(a.preview().unwrap().len()); }
        }
        // Include the last 100 ms of speech once, then stop previewing silence.
        assert_eq!(snapshots, [8000, 17600, 27200]);
        assert_eq!(cuts, [90*FRAME]);
        assert_eq!(a.pending().len(), 10*FRAME);
        a.flush(|_| panic!("silence alone must not emit"));
        assert!(a.preview().is_none());
        a.feed(&[0.1;8000], |_| panic!());
        assert!(clock.due(&a));
    }
    #[test]
    fn output_is_plain_and_preserves_repetition() {
        assert_eq!(finish_text(vec!["不要".into(), "不要。".into()]), "不要不要");
        assert_eq!(finish_text(vec!["Hello".into(), "there\r\nagain?".into()]), "Hello there again?");
        assert_eq!(finish_text(vec!["3.14...".into()]), "3.14...");
    }
}
