{
  description = "Deno, the JavaScript and TypeScript runtime, as a single self-contained binary";

  nixConfig = {
    extra-substituters = [ "https://cache.unpins.org" ];
    extra-trusted-public-keys = [ "cache.unpins.org-1:6pLllqoL5dNZp+vfMYik9Um5soJk71rGY7IO0wb50zc=" ];
  };

  inputs.unpins-lib.url = "github:unpins/nix-lib";
  # For deno's recipe alone, until nix-lib itself moves to 26.11: the 26.05 one
  # is deno 2.8 on a V8 that does not know musl.
  inputs.nixpkgs-deno.url = "github:NixOS/nixpkgs/nixos-26.11";

  # V8 is built from source by the unpins engine for every Linux arch, always on
  # x86_64-linux (v8.nix); so is deno's startup snapshot (deno.nix). Both are
  # hours of work for a CI runner, so they are expected in cache.unpins.org.
  #
  # Linux only: upstream publishes deno for macOS and Windows itself.
  outputs = { self, unpins-lib, nixpkgs-deno }:
    let
      deno = import ./deno.nix { inherit unpins-lib nixpkgs-deno; };
    in
    unpins-lib.lib.mkStandaloneFlake {
      inherit self;
      name = "deno";
      linuxOnly = true;

      # deno reads the name it was called by: `dx` is `deno x`. Upstream ships
      # no man page, only `deno help`.
      multicall.programs = [
        { name = "deno"; noMan = true; aliases = [ { name = "dx"; noMan = true; } ]; }
      ];

      # Runs TypeScript, a node: module (a lazy part of the snapshot) and BigInt.
      smoke = [ "eval" "const n: bigint = 1n << 70n; const { arch } = await import('node:process'); console.log('unpins-smoke-ok', String(n), arch.length > 2)" ];
      smokePattern = "unpins-smoke-ok 1180591620717411303424 true";

      build = deno.build;
    }
    // { inherit (deno) v8 snapshot; };
}
