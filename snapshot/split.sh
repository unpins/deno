#!/usr/bin/env bash
# usage: split.sh <this directory>; runs in deno's source root.
# Deno writes its snapshot in a build script, with the build machine's own V8.
# Move that code to a program, deno_snapshot_gen, so that it can be linked with a
# V8 that generates the target's code; the build script only copies the result.
set -euo pipefail
d=$1
mkdir cli/snapshot_gen
cp --no-preserve=mode "$d/Cargo.toml" cli/snapshot_gen/Cargo.toml
sed 's|^mod shared;|#[path = "../snapshot/shared.rs"]\nmod shared;|; /feature = "disable"/d' \
  cli/snapshot/build.rs > cli/snapshot_gen/main.rs
grep -q 'path = "../snapshot/shared.rs"' cli/snapshot_gen/main.rs
sed -i 's|^  "cli/snapshot",|&\n  "cli/snapshot_gen",|' Cargo.toml
grep -q '"cli/snapshot_gen"' Cargo.toml
cp --no-preserve=mode "$d/build.rs" cli/snapshot/build.rs
sed -i '/^\[build-dependencies\]/,$d' cli/snapshot/Cargo.toml

# The other build scripts that link V8 only want linker flags from it: N-API's
# exported symbols (a static binary loads no addon) and Windows' delay loading.
sed -i '/^\[build-dependencies\]/,/^$/{/^deno_runtime\|^deno_core\|^v8/d}' cli/Cargo.toml cli/rt/Cargo.toml
sed -i '/^use deno_runtime::\*;/d; /^  deno_napi::print_linker_flags/d; /^  deno_webgpu::print_linker_flags/d' cli/build.rs
if grep -q deno_runtime cli/build.rs; then echo "cli/build.rs still uses V8" >&2; exit 1; fi
echo 'fn main() {}' > cli/rt/build.rs
