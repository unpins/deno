# deno

[Deno](https://deno.com/) — a runtime for JavaScript and TypeScript, with its package manager, formatter, linter and test runner. A single self-contained binary, built natively for Linux.

[![CI](https://github.com/unpins/deno/actions/workflows/deno.yml/badge.svg)](https://github.com/unpins/deno/actions)
![Linux](https://img.shields.io/badge/Linux-✓-success?logo=linux&logoColor=white)

Part of the [unpins](https://unpins.org) catalog; install it with [`unpin`](https://github.com/unpins/unpin): `unpin install deno`.

## Usage

Run `deno` with [unpin](https://github.com/unpins/unpin):

```bash
unpin deno run script.ts
unpin deno eval 'console.log("hello from", Deno.build.arch)'
```

To install it onto your PATH:

```bash
unpin install deno
```

`unpin install deno` creates the `deno` and `dx` commands; `dx` is `deno x`, which runs a program from npm or JSR.

## Build locally

```bash
nix build github:unpins/deno
./result/bin/deno --version
```

Or run directly:

```bash
nix run github:unpins/deno -- --version
```

The first invocation will offer to add the `cache.unpins.org` substituter. Accept it: without it, the V8 engine is compiled on your machine, which takes hours.

## Manual download

The [Releases](https://github.com/unpins/deno/releases) page has standalone binaries for manual download.

## Build notes

- **Six Linux architectures:** x86_64, aarch64, i686, armv7l, ppc64le and riscv64. V8 is built from source for each one.
- **armv7l** needs a CPU with NEON, which V8 requires.
- **No native add-ons:** npm packages that load a `.node` file do not work. Packages with a WebAssembly or plain JavaScript version do.
- **Not included:** `Deno.dlopen` (the binary loads no shared library); WebGPU adapters (the same: they need the system's Vulkan library); `deno compile` (it downloads a runtime that Deno does not publish for these builds); `deno upgrade` (off in nixpkgs; use `unpin`).
- **`deno bundle`** downloads esbuild from npm and runs it, as upstream.
- **No macOS or Windows build:** Deno publishes single-binary releases for both.
- **Tests:** deno's test suite is not run: it needs network access and prebuilt helper programs.
