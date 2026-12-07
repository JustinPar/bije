use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-changed=migrations");
    println!("cargo:rerun-if-env-changed=BIJE_BUILD_ID");
    contract_fixtures();
}

/// Lists `contract/fixtures/` for `src/openapi`: the examples of `/openapi.json` are these files, embedded in the binary.
fn contract_fixtures() {
    let dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap()).join("../contract/fixtures");
    println!("cargo:rerun-if-changed=../contract/fixtures");
    let mut names: Vec<String> = fs::read_dir(&dir)
        .unwrap_or_else(|e| panic!("{}: {e}", dir.display()))
        .map(|entry| entry.unwrap().file_name().into_string().unwrap())
        .filter(|name| !name.starts_with('.'))
        .collect();
    names.sort();
    let mut out = String::from("/// Every file of `contract/fixtures/`: (name, contents).\npub const FIXTURES: &[(&str, &str)] = &[\n");
    for name in names {
        let path = dir.join(&name).canonicalize().unwrap();
        out.push_str(&format!("    ({name:?}, include_str!({:?})),\n", path.display().to_string()));
    }
    out.push_str("];\n");
    fs::write(PathBuf::from(env::var("OUT_DIR").unwrap()).join("contract_fixtures.rs"), out).unwrap();
}
