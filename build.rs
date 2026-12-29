use std::process::Command;

fn main() {
    for source in [
        "Sources",
        "Info.plist",
        "Resources",
        "Stoker.icns",
        "Package.swift",
        "build.sh",
    ] {
        println!("cargo:rerun-if-changed={source}");
    }
    let status = Command::new("/bin/bash")
        .arg("build.sh")
        .env(
            "CONFIGURATION",
            if std::env::var("PROFILE").as_deref() == Ok("release") {
                "release"
            } else {
                "debug"
            },
        )
        .status()
        .expect("could not start the SwiftUI build");
    assert!(status.success(), "SwiftUI build failed");
}
