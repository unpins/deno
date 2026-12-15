#!/usr/bin/env bash
# usage: install-check.sh <deno>; needs no network.
set -euo pipefail
deno=$1
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT; cd "$w"
export HOME=$w DENO_DIR=$w/cache NO_COLOR=1 DENO_NO_UPDATE_CHECK=1

# check <name> <expected output> <command…>
check() {
  local name=$1 want=$2 got; shift 2
  got=$("$@" 2>&1) || { echo "installCheck $name: exit $?: $got" >&2; exit 1; }
  [ "$got" = "$want" ] || { echo "installCheck $name: $got" >&2; exit 1; }
}

cat > a.ts <<'T'
interface P { x: number }
const p: P = { x: 41 };
console.log("ts", p.x + 1);
T
check run "ts 42" "$deno" run a.ts
check check "Check a.ts" "$deno" check a.ts
echo 'const x: number = "s"; console.log(x)' > bad.ts
if "$deno" check bad.ts 2> /dev/null; then echo "installCheck: a type error passed" >&2; exit 1; fi
# The lazy part of the snapshot, through a dynamic import().
check node "2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae" "$deno" eval \
  'const c = await import("node:crypto"); console.log(c.createHash("sha256").update("foo").digest("hex"))'
check zlib "hi br zs" "$deno" eval \
  'const z = await import("node:zlib"); console.log(`${z.gunzipSync(z.gzipSync("hi"))} ${z.brotliDecompressSync(z.brotliCompressSync("br"))} ${z.zstdDecompressSync(z.zstdCompressSync("zs"))}`)'
check sqlite "42" "$deno" eval \
  'import { DatabaseSync } from "node:sqlite"; console.log(new DatabaseSync(":memory:").prepare("select 42 v").get().v)'
check jit "149999997" "$deno" eval \
  'let s = 0; for (let i = 0; i < 5e7; i++) s += i % 7; console.log(s)'
check gc "true" "$deno" eval \
  'let k = []; for (let i = 0; i < 4e5; i++) { const o = { i, s: "k" + i }; if (i % 7 === 0) k.push(o); } console.log(k.every((o) => o.s === "k" + o.i))'
check worker "42" "$deno" eval \
  'const w = new Worker("data:text/javascript," + encodeURIComponent("self.onmessage=e=>{postMessage(e.data*2);close()}"), { type: "module" }); w.onmessage = (e) => console.log(e.data); w.postMessage(21)'
check recursion "RangeError" "$deno" eval \
  'function f() { return f() + 1 } try { f() } catch (e) { console.log(e.name) }'
check serve "srv" "$deno" eval \
  'const s = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen() {} }, () => new Response("srv")); console.log(await (await fetch(`http://127.0.0.1:${s.addr.port}`)).text()); await s.shutdown()'
check intl "quinta-feira, 1 de janeiro de 1970" "$deno" eval \
  'console.log(new Intl.DateTimeFormat("pt-BR", { dateStyle: "full", timeZone: "UTC" }).format(new Date(0)))'
ln -s "$deno" dx
./dx --help 2>&1 | grep -q "npm" || { echo "installCheck: dx is not deno x" >&2; exit 1; }
