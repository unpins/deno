# deno for one Linux arch: nixpkgs 26.11's source and crates, built by nix-lib's
# mkEngineRust and linked with our own V8 (v8.nix).
{ unpins-lib, nixpkgs-deno }:
let
  ulib = unpins-lib.lib;
  nixpkgs = unpins-lib.inputs.nixpkgs;
  lib = nixpkgs.lib;

  # `simulatedOn`: the arch, of the same word size, whose code stands in for a
  # target that the build machine does not run.
  archs = {
    x86_64 = { config = "x86_64-unknown-linux-musl"; cpu = "x64"; };
    i686 = { config = "i686-unknown-linux-musl"; cpu = "x86"; };
    aarch64 = { config = "aarch64-unknown-linux-musl"; cpu = "arm64"; simulatedOn = "x86_64"; };
    armv7l = { config = "armv7l-unknown-linux-musleabihf"; cpu = "arm"; simulatedOn = "i686"; };
    ppc64le = { config = "powerpc64le-unknown-linux-musl"; cpu = "ppc64"; simulatedOn = "x86_64"; };
    riscv64 = { config = "riscv64-unknown-linux-musl"; cpu = "riscv64"; simulatedOn = "x86_64"; };
  };
  archOf = pkgs:
    let cpu = pkgs.stdenv.hostPlatform.parsed.cpu.name;
    in { powerpc64le = "ppc64le"; }.${cpu} or cpu;

  # V8 and the snapshots are built on x86_64-linux whatever the build machine, so
  # every CI runner asks the cache for the same store paths.
  np = nixpkgs-deno.legacyPackages.x86_64-linux;
  crossPkgs = lib.mapAttrs (_: a: import nixpkgs {
    system = "x86_64-linux";
    crossSystem = { inherit (a) config; };
    config.allowUnsupportedSystem = true;
  }) archs;
  rustTarget = arch: crossPkgs.${arch}.stdenv.hostPlatform.rust.rustcTarget;
  rust = (import nixpkgs {
    system = "x86_64-linux";
    overlays = [ unpins-lib.inputs.rust-overlay.overlays.default ];
  }).rust-bin.stable.latest.default.override { targets = map rustTarget (lib.attrNames archs); };
  v8 = lib.mapAttrs (arch: _:
    import ./v8.nix { inherit lib np ulib rust archs crossPkgs arch; }) archs;

  upstream = np.deno;
  v8Version = upstream.librusty_v8.version;

  # A cargo build in deno's workspace for `pkgs`, linked with the V8 in `v8Lib`.
  cargoDeno = pkgs: v8Lib: args:
    let
      # The build machine's own set: a cross set's buildPackages has a bindgen
      # wrapped for the target, with a gcc and a rustc built for it.
      bp = nixpkgs.legacyPackages.${pkgs.stdenv.buildPlatform.system};
      triple = pkgs.pkgsStatic.stdenv.hostPlatform.rust.rustcTarget;
      llvm = bp.llvmPackages;
    in
    ulib.mkEngineRust pkgs (args // {
      inherit (upstream) version src cargoDeps;
      patches = [
        ./patches/musl-init-array-args.patch
        ./patches/musl-malloc_trim.patch
        ./patches/more-linux-arches.patch
      ];
      postPatch = ''
        v8=$(echo "$cargoDepsCopy"/*/v8-${v8Version})
        patch -d "$v8" -p1 < ${./patches/crate-v8-32bit.patch}
        stacker=$(echo "$cargoDepsCopy"/*/stacker-*)
        patch -d "$stacker" -p1 < ${./patches/crate-stacker-disable-guess_os_stack_limit.patch}
        patch -d "$stacker" -p1 < ${./patches/crate-stacker-detect-stack-overflow.patch}
        bash ${./snapshot}/split.sh ${./snapshot}
      '';
      nativeBuildInputs = [
        bp.cmake # libz-ng-sys
        bp.perl # aws-lc-sys
        bp.protobuf # deno_kv
        bp.rustPlatform.bindgenHook
        bp.rust-bindgen-unwrapped # aws-lc-sys
      ];
      dontUseCmakeConfigure = true;
      # It only fits a build whose crates all come from a registry.
      auditable = false;
      env = {
        RUSTY_V8_ARCHIVE = "${v8Lib}/librusty_v8.a";
        RUSTY_V8_SRC_BINDING_PATH = "${v8Lib}/src_binding.rs";
        # aws-lc-sys' cmake build does not know our CMAKE_SYSTEM_PROCESSOR and
        # leaves the assembly out, which then misses at the link.
        AWS_LC_SYS_CMAKE_BUILDER = "0";
        # bindgenHook's arguments are the build machine's glibc headers.
        "BINDGEN_EXTRA_CLANG_ARGS_${builtins.replaceStrings [ "-" ] [ "_" ] triple}" =
          "--target=${builtins.replaceStrings [ "riscv64gc" ] [ "riscv64" ] triple} -nostdlibinc"
          + " -isystem ${llvm.clang-unwrapped.lib}/lib/clang/${lib.versions.major llvm.clang.version}/include"
          + " -isystem ${ulib.muslHeaders pkgs.pkgsStatic}/include";
        CARGO_PROFILE_RELEASE_LTO = "off";
        CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
        CARGO_PROFILE_RELEASE_DEBUG = "false";
        CARGO_PROFILE_RELEASE_SPLIT_DEBUGINFO = "off";
        # musl gives a thread that asks for no size the PT_GNU_STACK's, 128K
        # otherwise, and V8's platform threads need more.
        RUSTFLAGS = "--cfg tokio_unstable -C link-arg=-Wl,-z,stack-size=8388608";
      } // args.env or { };
      requiredSystemFeatures = [ "big-parallel" ];
    });

  # Deno's startup snapshot for `arch`, made by a program around the V8 that
  # simulates it.
  snapshot = lib.mapAttrs (arch: a:
    cargoDeno crossPkgs.${a.simulatedOn or arch} v8.${arch}.sim or v8.${arch} {
      pname = "deno-snapshot-${arch}";
      bins = [ ];
      cargoBuildFlags = [ "-p" "deno_snapshot_gen" ];
      installPhase = ''
        runHook preInstall
        mkdir $out
        OUT_DIR=$out TARGET=${rustTarget arch} \
          target/${rustTarget (a.simulatedOn or arch)}/release/deno_snapshot_gen > gen.log \
          || { tail -50 gen.log; exit 1; }
        runHook postInstall
      '';
    }) archs;

  build = pkgs:
    let arch = archOf pkgs; in
    cargoDeno pkgs v8.${arch} {
      pname = "deno";
      bins = [ "deno" ];
      # No `upgrade` (self-update), as nixpkgs.
      cargoBuildFlags = [
        "--no-default-features" "--features" "deno_core/v8,v8/v8,__vendored_zlib_ng"
        "-p" "deno" "--bin" "deno"
      ];
      env = {
        DENO_PREBUILT_SNAPSHOT = "${snapshot.${arch}}";
        # cli/build.rs refuses target != host because its own snapshot would be
        # the host's; this one is the target's.
        DENO_SKIP_CROSS_BUILD_CHECK = "1";
      };

      doInstallCheck = pkgs.stdenv.buildPlatform.canExecute pkgs.stdenv.hostPlatform;
      installCheckPhase = ''
        runHook preInstallCheck
        bash ${./install-check.sh} $out/bin/deno
        runHook postInstallCheck
      '';

      passthru.unpinComponents = [{
        pname = "rusty_v8";
        inherit (v8.${arch}) version src patches;
        license = [ lib.licenses.mit lib.licenses.bsd3 ];
      }];
      meta = upstream.meta // { platforms = lib.platforms.linux; };
    };
in
{ inherit v8 snapshot build; }
