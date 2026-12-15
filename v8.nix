# V8 and its C++ binding (librusty_v8.a) for one Linux arch, from source, built
# on x86_64-linux by the unpins engine: no prebuilt V8, no gcc, no emulator.
#
# V8 writes its builtins and snapshot with a program (mksnapshot) that runs
# during the build. For a foreign target that program is this machine's code
# around a V8 that generates the target's code and runs it in V8's own
# simulator. Output `sim` is that V8 as a library; deno.nix makes deno's
# snapshot with it.
{ lib, np, ulib, rust, archs, crossPkgs, arch }:
let
  a = archs.${arch};
  # The arch whose code runs during the build: same word size as the target's.
  runs = if a ? simulatedOn then a.simulatedOn else arch;
  upstream = np.deno.librusty_v8;
  llvm = np.llvmPackages_21; # the engine's version

  ccOf = n: (ulib.engineStdenv {
    pkgs = crossPkgs.${n};
    toolchain = ulib.unpinToolchain "x86_64-linux";
    lto = false;
  }).cc;
  ccEnv = prefix: n: let cc = ccOf n; c = "${cc}/bin/${cc.targetPrefix}"; in {
    "${prefix}CC" = "${c}cc";
    "${prefix}CXX" = "${c}c++";
    "${prefix}AR" = "${cc.bintools.bintools}/bin/${cc.targetPrefix}ar";
    "${prefix}NM" = "${cc.bintools.bintools}/bin/${cc.targetPrefix}nm";
  };

  rustRoot = np.symlinkJoin {
    name = "rusty-v8-rust";
    paths = [ rust np.rust-bindgen-unwrapped llvm.libclang.lib ];
  };
  # GN only looks for compiler-rt here; the engine cc links its own.
  clangRoot = np.runCommand "rusty-v8-clang" { } ''
    mkdir -p $out/lib/clang/21/lib
    ln -s ${llvm.clang}/bin $out/bin
    for t in x86_64-unknown-linux-gnu i386-unknown-linux-gnu i686-unknown-linux-gnu \
        aarch64-unknown-linux-gnu arm-unknown-linux-gnueabihf armv7-unknown-linux-gnueabihf \
        powerpc64le-unknown-linux-gnu ppc64le-unknown-linux-gnu riscv64-unknown-linux-gnu linux; do
      mkdir $out/lib/clang/21/lib/$t
      printf '!<arch>\n' > $out/lib/clang/21/lib/$t/libclang_rt.builtins.a
    done
  '';

  toolchain = "//build/toolchain/linux/unbundle";
  gnArgs = {
    is_debug = false;
    symbol_level = 0;
    system_headers_in_deps = false;
    is_clang = true;
    clang_version = "21";
    clang_base_path = "${clangRoot}";
    use_lld = true;
    use_musl = true;
    use_glib = false;
    use_sysroot = false;
    use_custom_libcxx = false;
    treat_warnings_as_errors = false;
    target_cpu = a.cpu;
    v8_target_cpu = a.cpu;
    custom_toolchain = "${toolchain}:default";
    host_toolchain = "${toolchain}:host";
    v8_snapshot_toolchain = "${toolchain}:${if a ? simulatedOn then "snapshot" else "default"}";
    # As upstream's default archive, the one deno links.
    v8_enable_sandbox = false;
    v8_enable_pointer_compression = false;
    rusty_v8_enable_simdutf = true;
    rust_sysroot_absolute = "${rustRoot}";
    rust_bindgen_root = "${rustRoot}";
    rustc_version = rust.version;
  } // lib.optionalAttrs (arch == "armv7l") { arm_float_abi = "hard"; };

  # build_binding() of rusty_v8's build.rs, on a header the engine preprocessed:
  # its own headers exist only inside its clang.
  binding = n: out: ''
    "${ccOf n}/bin/${(ccOf n).targetPrefix}c++" -x c++ -std=c++20 -E -Iv8/include -I. \
      "''${defs[@]}" src/binding.hpp -o binding.hpp
    bindgen binding.hpp --generate-cstr \
      --rustified-enum '.*UseCounterFeature' --rustified-enum '.*ModuleImportPhase' --rustified-enum '.*Intercepted' \
      --bitfield-enum '.*GCType' --bitfield-enum '.*GCCallbackFlags' \
      --allowlist-item 'v8__.*' --allowlist-item 'cppgc__.*' --allowlist-item RustObj \
      --allowlist-item memory_span_t --allowlist-item const_memory_span_t --allowlist-item ExternalConstOneByteStringResource \
      --blocklist-item 'cppgc.*Visitor' --blocklist-item 'RustObj.*Trace' \
      -o ${out}/src_binding.rs -- --target=${lib.removeSuffix "-" (ccOf n).targetPrefix} -x c++ -std=c++20
  '';
in
np.stdenvNoCC.mkDerivation {
  pname = "rusty-v8-${arch}";
  inherit (upstream) version src;
  patches = upstream.patches ++ [ ./v8/engine-toolchain.patch ./v8/linux-arches.patch ];
  postPatch = ''
    ln -s ${rustRoot} third_party/rust-toolchain
    patchShebangs --build .
  '';

  nativeBuildInputs = [ np.python3 np.gn np.ninja llvm.lld np.rust-bindgen-unwrapped ];
  dontUseGnConfigure = true;
  dontUseNinjaBuild = true;
  dontUseNinjaInstall = true;
  dontUseNinjaCheck = true;

  env = ccEnv "" arch // ccEnv "BUILD_" "x86_64" // ccEnv "SNAP_" runs // {
    SNAP_CPU = archs.${runs}.cpu;
    SNAP_V8_CPU = a.cpu;
    RUST_HOST_CC = "${llvm.clang}/bin/clang";
    RUST_HOST_CXX = "${llvm.clang}/bin/clang++";
    LIBCLANG_PATH = "${llvm.libclang.lib}/lib";
    RUSTC_BOOTSTRAP = "1";
    PYTHONDONTWRITEBYTECODE = "1";
  };

  configurePhase = ''
    runHook preConfigure
    # The ccs read these unsalted: they keep their own defaults.
    unset NIX_HARDENING_ENABLE NIX_CFLAGS_COMPILE NIX_LDFLAGS
    export PATH=${rustRoot}/bin:$PATH
    export {,BUILD_,SNAP_}CFLAGS= {,BUILD_,SNAP_}CXXFLAGS= {,BUILD_,SNAP_}CPPFLAGS= {,BUILD_,SNAP_}LDFLAGS=
    mkdir -p gnout
    cp ${np.writeText "args.gn" (lib.concatStrings (lib.mapAttrsToList
      (k: v: "${k}=${builtins.toJSON v}\n") gnArgs))} gnout/args.gn
    gn gen gnout --script-executable=python3 --ide=json
    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild
    ninja -C gnout -j $NIX_BUILD_CORES rusty_v8 rusty_v8_snapshot_host
    mapfile -d "" -t defs < <(python3 tools/get_bindgen_args.py --gn-out gnout; printf '\0')
    runHook postBuild
  '';

  outputs = [ "out" ] ++ lib.optional (a ? simulatedOn) "sim";
  installPhase = ''
    runHook preInstall
    install -Dm644 -t $out gnout/obj/librusty_v8.a
    ${binding arch "$out"}
    ${lib.optionalString (a ? simulatedOn) ''
      install -Dm644 -t $sim gnout/snapshot/obj/librusty_v8.a
      ${binding runs "$sim"}
    ''}
    runHook postInstall
  '';
  dontFixup = true;

  requiredSystemFeatures = [ "big-parallel" ];
  meta = upstream.meta // { platforms = [ "x86_64-linux" ]; };
}
