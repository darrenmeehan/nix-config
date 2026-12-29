Adds `pi-bolt` 1.7.3, OpenSec's ahead-of-time compiled build of the [pi coding agent](https://github.com/earendil-works/pi). This builds Pi-Bolt from source and compiles it with the released Pi-Bolt AOT engine (Pi 1.11.0).

The engine (`pi-bolt-runtime-*.tar.gz`: patched Bun + WebKit) is released as a signed binary. Building it from source builds WebKit and Bun with LTO, which is not practical in nixpkgs, so `sourceProvenance` lists both `fromSource` and `binaryNativeCode`.

## Things done

- [x] Fits [CONTRIBUTING.md], [pkgs/README.md], [maintainers/README.md] and other READMEs.
- [x] Follows the [automation/AI policy].
- Built on platform:
  - [x] x86_64-linux
  - [ ] aarch64-linux
  - [ ] aarch64-darwin
- Tested, as applicable:
  - [x] Basic functionality of all binary files, usually in `./result/bin/`.
  - [x] Ran `nixpkgs-review` on this PR. See [nixpkgs-review usage].
  - [x] [Package tests] at `passthru.tests`.
  - [ ] [NixOS tests] in [nixos/tests].
  - [ ] Tests in [lib/tests] or [pkgs/test] for functions and "core" functionality.
- [Nixpkgs Release Notes]
  - [ ] Package update: when the change is major or breaking.
- [NixOS Release Notes]
  - [ ] Module addition: when adding a new NixOS module.
  - [ ] Module update: when the change is significant.

What was actually run locally on this head (x86_64-linux, `sandbox = true`):

- `nix-build -A pi-bolt.passthru.tests --no-out-link` — builds; `versionCheckHook` passes, and `passthru.tests.aot` confirms the AOT image is mapped rather than falling back to the Bun CLI.
- `./result/bin/pi-bolt --version` → `Pi-Bolt 1.7.3, Pi 1.11.0, linux-x64-baseline, JIT off`.
- `pi-bolt.withExtensions [ … ]` with four extensions (`@aliou/pi-guardrails`, `@melihmucuk/leash`, `@heyhuynhgiabuu/pi-diff`, `@mjasnikovs/pi-task`) — builds, and they are registered as built-in extensions.
- The same with `.override { jitSupport = true; cpu = "native"; }` — builds, `--version` → `Pi-Bolt 1.7.3, Pi 1.11.0, linux-x64-jit, JIT on`. This variant is what I run as a daily driver, so the default build and the two overridable axes are both exercised.
- The version bump is `./update.sh`: source, the three runtime hashes, `npmDepsHash` and `RUNTIME_STAMP` (`710691eb0ea6cd84` → `50b837c76c76e482`, so the engine moved with this release; it is Bun 1.5+, which has no static heap and reports the mapped image under `BUN_AOT_VERBOSE=1`, so `passthru.tests.aot` checks that instead). `update.sh` also follows the new release tag prefix, `pi-bolt-v`. Every `postPatch` substitution still matches, so the biome-check skip and the jiti-cache salt are still required.
- `nixfmt --check` clean; `nix-instantiate --parse` clean.

Also run on this tree: `nixpkgs-review pr 586143` — **1 package built: `pi-bolt`**, 0 failed — and `nix-build ci -A nixpkgs-vet` against master `ede7a10`, `Validated successfully` with zero findings. PR CI passes (Lint, and Eval/Build on all three systems), and ofBorg built `pi-bolt` on x86_64-linux; `aarch64-linux` is skipped because `meta.platforms` is x86_64-linux only, and the two darwin rows are still queued.

## Automation disclosure

Per [automation/AI policy]: the `pi-bolt` commits, this description, and the version bump were produced with LLM-based tooling — Pi-Bolt (pi coding agent), primary model `deepseek-v4.1-flash-1017`. Both commits carry an `Assisted-by:` trailer.

Output was verified rather than trusted: the package was built and its binaries executed, the `passthru.tests.aot` test was run, the extension and native-CPU variants were built, evaluation was repeated with import-from-derivation disabled, and the maintainer reviewed the resulting diff and is accountable for it.

## Notes for reviewers

- **Prebuilt runtime.** Upstream ships the AOT engine as signed binaries; the application is compiled from source. `sourceProvenance = [ fromSource binaryNativeCode ]`. The in-tree precedent for a third-party-built Bun-family runtime is `pkgs/by-name/bu/bun`.
- The runtime interpreter is patched **before** the compile; patching the compiled executable afterwards damages its AOT image. Hence `dontStrip`/`dontPatchELF`/`dontAutoPatchelf`, with `autoPatchelf` only on `lib/pi-bolt/native` (the X11 keyboard `.node`, linked to libxcb).
- The build runs a biome-based generated-schema check (`build:unbundled`). The npm deps are installed without lifecycle scripts, so biome's platform binary is unusable; the check is skipped in `postPatch`. The generated files are committed and `tsc` still compiles them.
- `npmDeps = fetchNpmDeps` pins the npm tree by `npmDepsHash` (no import-from-derivation, which nixpkgs CI disallows); `npmRebuildFlags = [ "--ignore-scripts" ]`.
- **jiti cache.** Pi caches transformed extensions in `~/.pi/agent/cache/jiti` and reuses a cached transform whenever the extension's own source is unchanged, whatever produced it, so two Pi/Pi-Bolt builds sharing that directory can hand each other incompatible output and crash Bun. `postPatch` salts the cache path with `${version}`; `JITI_FS_CACHE` is deliberately *not* set, because setting it (to anything) moves pi onto jiti's system-wide temporary directory, which is the shared-directory case that crashes.
- **Compiled-in extensions.** `passthru.withExtensions` writes a `build-pi.sh --plugins` manifest, so an extension can be part of the static heap image instead of being loaded from files at run time (where the JIT-off build interprets it). Each extension is staged with its package root and dependency tree because the manifest build maps Pi's packages with a `tsconfig` next to the staged folder. This is how I use the package, so it is exercised; `jitSupport`, `cpu` and `aotBytecodeLimit` are the other `build-pi.sh` knobs, all defaulting to upstream behaviour. Happy to drop any of them that a reviewer considers speculative.
- `--version` prints `Pi-Bolt 1.7.3, Pi 1.11.0, …`; `versionCheckHook` matches `1.7.3` against `meta.mainProgram`. `passthru.tests.aot` needs `BUN_AOT_VERBOSE=1` rather than `BUN_STATIC_HEAP_VERBOSE=1` from this engine on: the runtime stamp's engine is Bun 1.5+, which dropped the static heap.
- License: Pi-Bolt/Bun MIT; bundled WebKit LGPL-2.0-or-later and BSD-2-Clause.
- Platforms: upstream publishes assets for all three, but only x86_64-linux has been built, so `meta.platforms` is x86_64-linux only. The aarch64/darwin runtime hashes stay in `runtimeAssets` because `update.sh` maintains them and they are what a platform widening would use.
- Update script: `passthru.updateScript = ./update.sh`; this is the hook `nixpkgs-update`/r-ryantm uses. No extra registration is needed.

## Maintainer

- [x] I am the maintainer (`darrenmeehan`).

[nixpkgs-review usage]: https://github.com/Mic92/nixpkgs-review#usage
[Package tests]: https://github.com/NixOS/nixpkgs/blob/master/pkgs/README.md#package-tests
[NixOS tests]: https://nixos.org/manual/nixos/unstable/index.html#sec-nixos-tests
[CONTRIBUTING.md]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md
[automation/AI policy]: https://github.com/NixOS/nixpkgs/blob/master/CONTRIBUTING.md#automationai-policy
[lib/tests]: https://github.com/NixOS/nixpkgs/blob/master/lib/tests
[maintainers/README.md]: https://github.com/NixOS/nixpkgs/blob/master/maintainers/README.md
[nixos/tests]: https://github.com/NixOS/nixpkgs/blob/master/nixos/tests
[pkgs/README.md]: https://github.com/NixOS/nixpkgs/blob/master/pkgs/README.md
[pkgs/test]: https://github.com/NixOS/nixpkgs/blob/master/pkgs/test
[Nixpkgs Release Notes]: https://github.com/NixOS/nixpkgs/blob/master/doc/release-notes
[NixOS Release Notes]: https://github.com/NixOS/nixpkgs/blob/master/nixos/doc/manual/release-notes
