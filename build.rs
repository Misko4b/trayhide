use std::env;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let native_dir = manifest_dir.join("src").join("native");

    println!(
        "cargo:rerun-if-changed={}",
        native_dir.join("bridge.h").display()
    );
    println!(
        "cargo:rerun-if-changed={}",
        native_dir.join("tray_bridge.m").display()
    );

    let profile = env::var("PROFILE").unwrap_or_else(|_| "debug".to_string());
    let opt_flag = if profile == "release" { "-O3" } else { "-O1" };

    let obj_path = out_dir.join("tray_bridge.o");
    let status = Command::new("clang")
        .args([
            "-fobjc-arc",
            "-fmodules",
            opt_flag,
            "-Wall",
            "-Wextra",
            "-Wno-unused-parameter",
            "-mmacosx-version-min=14.0",
            "-I",
            native_dir.to_str().unwrap(),
            "-c",
            native_dir.join("tray_bridge.m").to_str().unwrap(),
            "-o",
            obj_path.to_str().unwrap(),
        ])
        .status()
        .expect("failed to invoke clang");

    if !status.success() {
        panic!("clang failed compiling tray_bridge.m");
    }

    let lib_path = out_dir.join("libtrayhide_native.a");
    let ar_ok = Command::new("ar")
        .args(["rcs", lib_path.to_str().unwrap(), obj_path.to_str().unwrap()])
        .status()
        .expect("failed to invoke ar")
        .success();
    if !ar_ok {
        panic!("ar failed building libtrayhide_native.a");
    }

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=static=trayhide_native");

    // Strictly minimal UI frameworks — ZERO network, ZERO Accessibility, ZERO ScreenCaptureKit!
    for fw in ["Cocoa", "AppKit", "Foundation", "CoreGraphics", "QuartzCore"] {
        println!("cargo:rustc-link-lib=framework={}", fw);
    }
    println!("cargo:rustc-link-lib=objc");
}
