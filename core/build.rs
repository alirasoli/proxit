fn main() {
    cc::Build::new()
        .file("src/attrib.c")
        .flag("-Wall")
        .compile("proxit_attrib");
    println!("cargo:rerun-if-changed=src/attrib.c");
}
