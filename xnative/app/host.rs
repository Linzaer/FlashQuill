//! AppKit entry point using the same shortcut and session state as XASR Input.
#[path = "../../src-tauri/src/engine.rs"]
mod engine;
#[path = "../src/native.rs"]
mod native;
mod passes;

use std::ffi::{c_char, CString};
extern "C" {
    fn xa_run_app(test: *const c_char);
}

fn main() {
    let test = std::env::args()
        .nth(1)
        .filter(|s| s == "--self-test")
        .and_then(|_| std::env::args().nth(2))
        .unwrap_or_default();
    let path = CString::new(test).unwrap();
    let program = std::env::current_exe().unwrap();
    let resources = program
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .join("Resources");
    engine::init(resources);
    // NSApplication runs on this thread and copies the test path on entry.
    unsafe { xa_run_app(path.as_ptr()) };
}
