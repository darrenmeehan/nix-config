---
title: "What the pi-bolt nixpkgs PR contributes, and how to review it"
date: 2026-12-29T17:57:00Z
project: "nix-config"
agent: "pi"
type: "research"
status: "draft"
tags: ["nixpkgs", "pi-bolt", "packaging", "review"]
---

# What the pi-bolt nixpkgs PR contributes

PR #586143 adds `pi-bolt` 1.7.3 to nixpkgs: OpenSec's ahead-of-time compiled build
of the `pi` coding agent (bundles Pi 1.11.0). Three files, ~440 lines:
`pkgs/by-name/pi/pi-bolt/package.nix` (391), `update.sh` (47), and one
`maintainers/maintainer-list.nix` entry.

The package is non-trivial because it assembles three different kinds of input:

1. **Application, built from source** — `fetchFromGitHub` at tag `pi-bolt-v1.7.3`,
   npm tree pinned with `fetchNpmDeps` (`npmDepsHash`), installed by
   `npmHooks.npmConfigHook` with `npmRebuildFlags = [ "--ignore-scripts" ]`, then
   compiled with `npm run build:offline` (tsc).
2. **Engine, a prebuilt binary** — `runtimeAssets` fetchurls
   `pi-bolt-runtime-{linux-x64,linux-arm64,darwin-arm64}.tar.gz`, a signed
   patched Bun + WebKit. `sourceProvenance = [ fromSource binaryNativeCode ]`;
   in-tree precedent is `pkgs/by-name/bu/bun`.
3. **AOT compile** — `scripts/build-pi.sh --cpu … --jit … --plugins …` turns the
   built JS plus an optional extension manifest into one AOT image at
   `$out/lib/pi-bolt/pi`; a `makeWrapper` shell adds `ripgrep`/`fd` to PATH.

`postPatch` makes three edits to upstream JS: skip a biome schema check (its
binary cannot run without lifecycle scripts), salt the jiti cache path with
`${version}` (two builds sharing `~/.pi/agent/cache/jiti` hand each other
incompatible transforms and crash Bun), and add `@sinclair/typebox` to the
tsconfig `paths` map. All three use `--replace-fail`, so a version bump that
changes the source strings fails the build loudly.

Hardening exceptions: `dontStrip`, `dontPatchELF`, `dontAutoPatchelf` — the
executable *is* the AOT image and patching it damages it. The interpreter is
patched with `patchelf --set-interpreter` *before* the compile, and only
`$out/lib/pi-bolt/native` (the X11 keyboard `.node`, linked against libxcb) goes
through `autoPatchelf`.

Optional build knobs (`jitSupport ? false`, `extensions ? []`,
`aotBytecodeLimit ? null`, `cpu ? null`) are `build-pi.sh` flags; `passthru.withExtensions`
is the `.override` shorthand. `passthru.tests.aot` asserts the AOT image loaded
(`BUN_AOT_VERBOSE=1` → `[aot] image: N bytes`; Bun 1.5+ has no static heap), and
`versionCheckHook` matches `1.7.3` against `meta.mainProgram`.
`passthru.updateScript = ./update.sh` is what `nixpkgs-update` calls.

## Build flow

```mermaid
flowchart TD
  src["fetchFromGitHub<br/>opensec-git/Pi-Bolt pi-bolt-v1.7.3"] --> unpack["unpack"]
  npm["fetchNpmDeps<br/>npmDepsHash"] --> unpack
  rt["fetchurl: pi-bolt-runtime-linux-x64.tar.gz<br/>patched Bun + WebKit, FOD"] --> unpack
  unpack --> pp["postUnpack:<br/>untar runtime, patchelf --set-interpreter bun"]
  pp --> patch["postPatch:<br/>drop biome check / salt jiti cache / typebox path"]
  patch --> build["buildPhase: npm run build:offline (tsc)"]
  build --> plugins["python: stage each extension + its node_modules<br/>into $TMPDIR/plugins"]
  plugins --> compile["scripts/build-pi.sh<br/>--cpu --jit --plugins --out $out/lib/pi-bolt"]
  compile --> image["$out/lib/pi-bolt/pi — the AOT image<br/>(not stripped, not patched)"]
  image --> fixup["postFixup: autoPatchelf $out/lib/pi-bolt/native<br/>(libxcb)"]
  fixup --> wrap["makeWrapper $out/bin/pi-bolt<br/>PATH += ripgrep, fd"]
  wrap --> checks["installCheck: versionCheckHook (1.7.3)"]
  wrap --> tests["passthru.tests.aot<br/>BUN_AOT_VERBOSE=1 → '[aot] image: N bytes'"]
```

## How to validate it yourself

Ordered from cheap to expensive; each step says what it actually proves.

```bash
cd ~/code/nix-config/nixpkgs-pr
```

1. **Read the whole change** — it is one file plus a script:
   `git diff origin/master..HEAD --stat` then read `package.nix` top to bottom.
   Look for anything that bypasses stdenv: the three `dont*` flags, the two
   `fetchurl`s, `__structuredAttrs`/`strictDeps`.
2. **Build the package and run it** — `nix-build -A pi-bolt` then
   `HOME=$(mktemp -d) ./result/bin/pi-bolt --version` and `doctor`. Proves it
   installs and starts; says nothing about *which* payload ran.
3. **Prove the AOT image loaded** — `nix-build -A pi-bolt.passthru.tests`. The
   `aot` test greps `[aot] image: N bytes`, which only appears if the compiled
   image was mapped; a plain `--version` would pass with the Bun CLI fallback.
4. **Prove it is built from source, not the prebuilt app** — `nix log -A pi-bolt`
   should show `npm run build:offline`, the `postPatch` substitutions and the
   `build-pi.sh` invocation; and `ls result/lib/pi-bolt` should have the image
   plus `native/`, not a copy of the runtime tarball.
5. **Check the fixed-output hashes** — `nix-build -A pi-bolt.runtimeAssets.x86_64-linux`
   and compare against the release asset, or re-run `update.sh` (must report
   "package is up-to-date"). `--replace-fail` in `postPatch` means a moved
   upstream will fail rather than silently skip.
6. **Exercise the extension path** (the part `nixpkgs-review` does not touch):
   `nix-build -E 'with import ./. {}; pi-bolt.withExtensions [ … ]'`, then
   `doctor` and confirm each is listed as `builtin:`.
7. **Evaluate the way CI does** — `nix-build --option allow-import-from-derivation false -A pi-bolt`.
8. **Full review run** — `nixpkgs-review pr 586143` (needs the pushed branch).

What cannot be proven locally: aarch64 (only `x86_64-linux` is built, and
`meta.platforms` says so), the trustworthiness of the signed runtime binary
(hash-pinned FOD, no signature check in nix), and behavioural parity between
the AOT build and the interpreted one — that needs a real model call.
