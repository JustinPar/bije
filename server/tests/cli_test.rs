#[test]
fn version_subcommand_needs_no_database() {
    // An empty working directory: no .env to find, no DATABASE_URL in the environment.
    let dir = tempfile::tempdir().unwrap();
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_server"))
        .arg("version")
        .env_clear()
        .current_dir(dir.path())
        .output()
        .unwrap();
    assert!(out.status.success(), "stderr: {}", String::from_utf8_lossy(&out.stderr));
    assert_eq!(String::from_utf8(out.stdout).unwrap().trim(), bijsender::health::BUILD_ID);
}
