// The snapshot comes ready from deno_snapshot_gen, in DENO_PREBUILT_SNAPSHOT.
use std::path::PathBuf;
use std::{env, fs};

fn main() {
  println!("cargo:rerun-if-env-changed=DENO_PREBUILT_SNAPSHOT");
  let from = PathBuf::from(
    env::var_os("DENO_PREBUILT_SNAPSHOT").expect("DENO_PREBUILT_SNAPSHOT"),
  );
  let to = PathBuf::from(env::var_os("OUT_DIR").unwrap());
  // fs::write and not fs::copy: the store's files are read-only.
  for f in ["CLI_SNAPSHOT.bin", "EXTENSION_RESIDUAL_SOURCES.rs"] {
    fs::write(to.join(f), fs::read(from.join(f)).unwrap()).unwrap();
  }
  let (from, to) = (from.join("residual_sources"), to.join("residual_sources"));
  fs::create_dir_all(&to).unwrap();
  for e in fs::read_dir(from).unwrap() {
    let e = e.unwrap();
    fs::write(to.join(e.file_name()), fs::read(e.path()).unwrap()).unwrap();
  }
}
