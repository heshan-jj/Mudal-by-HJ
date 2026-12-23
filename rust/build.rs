use std::env;

fn main() {
    let src_dir = sqlite3mc_src::source_dir();
    let source = src_dir.join(sqlite3mc_src::SOURCE_FILE);
    let header = src_dir.join(sqlite3mc_src::HEADER_FILE);

    println!("cargo:rerun-if-changed={}", source.display());
    println!("cargo:rerun-if-changed={}", header.display());

    let mut build = cc::Build::new();
    build
        .file(&source)
        .include(&src_dir)
        .define("SQLITE_HAS_CODEC", Some("1"))
        .define("SQLITE_TEMP_STORE", Some("3"))
        .define("SQLITE_THREADSAFE", Some("1"))
        .define("SQLITE_ENABLE_COLUMN_METADATA", Some("1"))
        .warnings(false);

    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        build.define("HAVE_USLEEP", Some("1"));
    }

    build.compile("sqlite3mc");
}
