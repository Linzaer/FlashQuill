fn main() {
    #[cfg(feature = "memory-allocator")]
    {
        println!("cargo:rerun-if-env-changed=ORT_INCLUDE_DIR");
        println!("cargo:rerun-if-changed=../memory/allocator.c");
        let headers = std::env::var("ORT_INCLUDE_DIR").expect("set ORT_INCLUDE_DIR to ORT headers");
        cc::Build::new()
            .include(headers)
            .file("../memory/allocator.c")
            .compile("xasr_allocator");
    }
}
