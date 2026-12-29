// Forward both regular launches and off-focus PNG checks to the native app.
use std::{env, os::unix::process::CommandExt, path::Path, process::Command};

fn main() -> std::io::Result<()> {
    let bundle = Path::new("Stoker.app/Contents/MacOS/Stoker");
    let folder = if cfg!(debug_assertions) { "target/debug" } else { "target/release" };
    let path = env::current_exe()?
        .ancestors()
        .skip(1)
        .map(|dir| dir.join(bundle))
        .find(|file| file.is_file())
        .unwrap_or_else(|| Path::new(env!("CARGO_MANIFEST_DIR")).join(folder).join(bundle));
    Err(Command::new(path).args(env::args_os().skip(1)).exec())
}
