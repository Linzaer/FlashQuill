use crate::passes::{Models, Task};
use std::{
    cell::RefCell,
    ffi::{c_char, CStr, CString},
    path::PathBuf,
    sync::{
        atomic::{AtomicU64, AtomicUsize, Ordering},
        mpsc::{channel, RecvTimeoutError, Sender},
        OnceLock,
    },
    time::Duration,
};
use xasr_core::{destination, Destination, Event, Phase, Session, RATE};

extern "C" {
    fn mac_seal_audio();
    fn mac_keep_period() -> bool;
    fn mac_format_numbers() -> bool;
    fn mac_live_drafts() -> bool;
    fn mac_hotwords() -> *const c_char;
    fn mac_wide_search() -> bool;
    fn mac_partial(id: u64, text: *const c_char, committed: usize);
    fn mac_result(id: u64, text: *const c_char, failed: bool);
}

thread_local! { static SESSION: RefCell<Session> = RefCell::default(); }
static WORK: OnceLock<Sender<Job>> = OnceLock::new();
// Bound audio independently so a full audio backlog never prevents cancel or teardown.
static QUEUED: AtomicUsize = AtomicUsize::new(0);

// Load only the small text vocabulary when validating the first phrase.
// The settings UI never constructs a recognizer.
static RESOURCES: OnceLock<PathBuf> = OnceLock::new();
static VOCAB: OnceLock<xasr_core::hotwords::Vocabulary> = OnceLock::new();

fn vocabulary() -> &'static xasr_core::hotwords::Vocabulary {
    VOCAB.get_or_init(|| {
        let tokens = std::fs::read_to_string(RESOURCES.get().unwrap().join("tokens.txt"))
            .unwrap_or_default();
        xasr_core::hotwords::Vocabulary::parse(&tokens)
    })
}

#[no_mangle]
extern "C" fn hotword_supported(word: *const c_char) -> bool {
    if word.is_null() {
        return false;
    }
    // Borrowed UTF-8 string from the settings field, only during this call.
    unsafe { CStr::from_ptr(word) }
        .to_str()
        .ok()
        .is_some_and(|w| vocabulary().encode(w).is_some())
}

fn begin(id: u64) -> Job {
    // Copy once on the UI thread. Changes while dictating apply to the next session.
    unsafe {
        let words = CStr::from_ptr(mac_hotwords())
            .to_string_lossy()
            .into_owned();
        Job::Begin {
            id,
            keep_period: mac_keep_period(),
            format_numbers: mac_format_numbers(),
            words,
            wide: mac_wide_search(),
            live: mac_live_drafts(),
        }
    }
}

static LIVE: AtomicU64 = AtomicU64::new(0);

#[no_mangle]
extern "C" fn session_live(id: u64) {
    LIVE.store(id, Ordering::Release);
}

enum Job {
    Begin {
        id: u64,
        keep_period: bool,
        format_numbers: bool,
        words: String,
        wide: bool,
        live: bool,
    },
    Audio(u64, Vec<f32>),
    Finish(u64),
    Discard(u64),
    Release,
}

// All calls except the audio enqueue run on the UI thread. No OS objects cross this boundary.
#[no_mangle]
extern "C" fn session_id() -> u64 {
    SESSION.with(|s| s.borrow().id())
}

#[no_mangle]
extern "C" fn session_event(key: u8, ms: u64) -> u8 {
    SESSION.with(|s| {
        let mut s = s.borrow_mut();
        let before = s.phase();
        let event = match key {
            1 => Event::Down,
            2 => Event::Up,
            3 => Event::Menu,
            4 => Event::Stop,
            5 => Event::Cancel,
            6 => Event::Chord,
            _ => return phase(before),
        };
        let after = s.input(event, ms);
        if before != after {
            if after != Phase::Latched {
                session_live(0);
            }
            let job = match (before, after) {
                (Phase::Idle, _) => Some(begin(s.id())),
                (_, Phase::Finishing) => {
                    // Serial audio callbacks only use session_audio, never the UI state.
                    unsafe { mac_seal_audio() };
                    Some(Job::Finish(s.id()))
                }
                (_, Phase::Idle) => Some(Job::Discard(s.id())),
                _ => None,
            };
            if let Some(job) = job {
                if WORK.get().unwrap().send(job).is_err() {
                    s.input(Event::Cancel, ms);
                    return 4;
                }
            }
        }
        phase(after)
    })
}

fn phase(value: Phase) -> u8 {
    match value {
        Phase::Idle => 0,
        Phase::Held => 1,
        Phase::Latched => 2,
        Phase::Finishing => 3,
    }
}

#[no_mangle]
extern "C" fn session_audio(id: u64, samples: *const f32, count: usize) -> bool {
    if count == 0 || count > RATE || samples.is_null() {
        return false;
    }
    // Buffer owned by AudioQueue and valid only for this call.
    let x = unsafe { std::slice::from_raw_parts(samples, count) };
    if QUEUED.fetch_add(count, Ordering::Relaxed) + count > 20 * RATE {
        QUEUED.fetch_sub(count, Ordering::Relaxed);
        return false;
    }
    if WORK
        .get()
        .unwrap()
        .send(Job::Audio(id, x.to_vec()))
        .is_err()
    {
        QUEUED.fetch_sub(count, Ordering::Relaxed);
        return false;
    }
    true
}

#[no_mangle]
extern "C" fn session_claim(id: u64, protected: bool, same: bool, nonempty: bool) -> u8 {
    if !SESSION.with(|s| s.borrow_mut().claim(id)) {
        return 0;
    }
    match destination(protected, same, nonempty) {
        Destination::Drop => 1,
        Destination::Insert => 2,
        Destination::Copy => 3,
    }
}

#[no_mangle]
extern "C" fn session_release() {
    let _ = WORK.get().unwrap().send(Job::Release);
}

fn send_result(id: u64, out: String, failed: bool) {
    let text = CString::new(out).unwrap_or_default();
    // Adapter copies text before dispatching to the main queue.
    unsafe { mac_result(id, text.as_ptr(), failed) };
}

pub fn init(dir: PathBuf) {
    assert!(RESOURCES.set(dir.clone()).is_ok());
    let (tx, rx) = channel();
    assert!(WORK.set(tx).is_ok());
    std::thread::spawn(move || {
        let mut model = None;
        let mut task = Task::default();
        let mut release_when_idle = false;
        loop {
            let job = if model.is_some() && task.id == 0 {
                match rx.recv_timeout(Duration::from_secs(60)) {
                    Ok(job) => job,
                    Err(RecvTimeoutError::Timeout) => Job::Release,
                    Err(_) => break,
                }
            } else {
                let Ok(job) = rx.recv() else { break };
                job
            };
            if let Job::Audio(_, x) = &job {
                QUEUED.fetch_sub(x.len(), Ordering::Relaxed);
            }
            match job {
                Job::Begin { id, keep_period, format_numbers, words, wide, live } => {
                    task = Task::new(id);
                    task.keep_period = keep_period;
                    task.format_numbers = format_numbers;
                    let encoded = if words.is_empty() {
                        words
                    } else {
                        Models::compile_hotwords(vocabulary(), &words)
                    };
                    Models::prepare(&mut model, &dir, encoded, wide, live);
                    if !model.as_ref().unwrap().ready() {
                        task.failed = true;
                        send_result(id, String::new(), true);
                    }
                }
                Job::Discard(id) if task.id == id => task = Task::default(),
                Job::Release => release_when_idle = true,
                Job::Audio(id, x) if task.id == id && !task.failed => {
                    let live = LIVE.load(Ordering::Acquire) == id
                        && QUEUED.load(Ordering::Relaxed) <= RATE / 3;
                    if let Some(next) = task.feed(model.as_ref().unwrap(), &x, live) {
                        if LIVE.load(Ordering::Acquire) == id {
                            if let Ok(text) = CString::new(next) {
                                unsafe { mac_partial(id, text.as_ptr(), task.committed_utf16()) };
                            }
                        }
                    }
                }
                Job::Finish(id) if task.id == id => {
                    let (text, failed) = std::mem::take(&mut task).finish(model.as_ref().unwrap());
                    send_result(id, text, failed);
                }
                _ => {}
            }
            // A settings change must never destroy a recognizer used by an active stream.
            if release_when_idle && task.id == 0 {
                model = None;
                release_when_idle = false;
            }
        }
    });
}
