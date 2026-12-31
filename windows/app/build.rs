fn main() {
    #[cfg(target_os = "windows")]
    {
        let mut res = winresource::WindowsResource::new();
        res.set_icon("assets/icon.ico");
        res.set("ProductName", "SmoothSay");
        res.set("FileDescription", "SmoothSay — Private Offline Voice Dictation");
        res.set("LegalCopyright", "Copyright (c) SmoothSay Contributors (MIT)");
        if let Err(e) = res.compile() {
            println!("cargo:warning=winresource failed: {e}");
        }
    }
}
