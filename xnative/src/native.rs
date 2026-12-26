//! Single-owner C ABI wrapper. Each Mac worker owns its model handle.
use std::{
    ffi::{c_char, c_void, CStr, CString},
    os::unix::ffi::OsStrExt,
    path::Path,
    ptr::NonNull,
};
extern "C" {
    fn xa_open(model: *const c_char, resident: i32) -> *mut c_void;
    fn xa_set_hotwords(e: *mut c_void, phrases: *const c_char, wide: i32) -> i32;
    fn xa_close(e: *mut c_void);
    fn xa_decode(e: *mut c_void, pcm: *const f32, count: usize) -> *const c_char;
    fn xa_error() -> *const c_char;
}

fn error() -> String {
    // The error is thread-local, valid until the next engine call.
    unsafe { CStr::from_ptr(xa_error()) }
        .to_string_lossy()
        .into_owned()
}

pub struct Engine(NonNull<c_void>);

impl Engine {
    pub fn open(model: &Path, resident: bool) -> Result<Self, String> {
        let path = CString::new(model.as_os_str().as_bytes()).map_err(|e| e.to_string())?;
        // xa_open opens the file synchronously, never retaining the path.
        NonNull::new(unsafe { xa_open(path.as_ptr(), resident as i32) })
            .map(Self)
            .ok_or_else(error)
    }
    pub fn configure(&mut self, phrases: &str, wide: bool) -> Result<(), String> {
        let words = CString::new(phrases).map_err(|e| e.to_string())?;
        // xa_set_hotwords compiles a private copy of the phrase graph.
        if unsafe { xa_set_hotwords(self.0.as_ptr(), words.as_ptr(), wide as i32) } == 1 {
            Ok(())
        } else {
            Err(error())
        }
    }
    pub fn decode(&mut self, samples: &[f32]) -> Result<&str, String> {
        // The exclusive borrow ties the lifetime of this string to the engine.
        // The native engine borrows the audio only for the duration of xa_decode.
        let raw = unsafe { xa_decode(self.0.as_ptr(), samples.as_ptr(), samples.len()) };
        if raw.is_null() {
            return Err(error());
        }
        unsafe { CStr::from_ptr(raw) }
            .to_str()
            .map_err(|e| e.to_string())
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        unsafe { xa_close(self.0.as_ptr()) }
    }
}
