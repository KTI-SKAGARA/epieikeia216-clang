# EpieiKeia216

Clang built from a pinned [llvm-project](https://github.com/llvm/llvm-project)
commit for the KTI-SKAGARA kernel trees:

| tree | kernel | ROM |
|---|---|---|
| `android_kernel_xiaomi_selene` | 4.14.357 | MIUI 12.5.20 / Android 11 |
| `android_kernel_xiaomi_selene_port_rom` | 4.14.357 | ColorOS 16 port |
| `android_kernel_xiaomi_mt6768-k419` | 4.19.325 | EsTehAnget |

## Pin

| | |
|---|---|
| llvm-project commit | `bb87bbedb513c7cc9f3a8c058adc00154181cca1` |
| clang version | 24.0.0 |
| targets built | `AArch64` |
| vendor string | `EpieiKeia216 ` |

The commit is the same one Greenforce Clang 24.0.0 (20261024) uses — a known-good
starting point for these trees, not a random `main` snapshot.

## Why AArch64 only

Kernel hostprogs are built by the host `gcc`, so the X86 backend is never used.
Dropping it roughly halves build time and disk usage.

## Build locally

```bash
# fetch, patch, configure, build (hours on 4 cores; ccache makes reruns cheap)
bash scripts/build-clang.sh

# package into <slug>-clang-<ver>-<date>.tar.gz + SHA256SUMS
bash scripts/package.sh
```

Staging dirs default to `$KTX_ROOT/llvm/{llvm-project,llvm-build}` and
`$KTX_ROOT/prebuilt`. Override via `_ci/env.sh` or env vars.

## CI

`.github/workflows/build-clang.yml` builds and publishes a GitHub Release.
It runs only on `workflow_dispatch` or a `v*` tag — a cold build is ~90 min of
runner time, so it is never triggered by pushes.

Two limits drive the workflow shape:

- **Disk.** `ubuntu-latest` has ~14 GB free; the build needs 8–12 GB. A
  "free disk space" step runs first. Without it the build dies near the end
  with ENOSPC.
- **Artifact storage.** Free orgs get 500 MB of artifact storage shared with
  Packages. The tarball is published directly as a release asset (2 GiB/file
  limit) instead — never via `upload-artifact`.

ccache is enabled with a key derived from the pinned SHA. The first run is
cold; patching one backend file afterwards rebuilds in ~10–20 min.

## Using it with the kernel build

`build.sh` expects a directory whose `bin/clang` runs and whose `--version`
matches its banner guard. Extract the release and repoint the symlink:

```bash
tar -xf <slug>-clang-<ver>-<date>.tar.gz -C ~/Projects/Kernel/toolchains
ln -sfn ../../toolchains/<slug>-clang-<ver>-<date> \
        ~/Projects/Kernel/android_kernel_xiaomi_mt6768-k419/greenforce-clang
# then update TC_RELEASE / TC_TARBALL / TC_URL / TC_SHA256 and the banner
# case in build.sh:360
```

The local Greenforce toolchain now lives in `toolchains/` and is reached
through that same symlink, so nothing else in `build.sh` needs to change
until the switch-over.

## Adding patches

Drop `*.patch` files in `patches/`. Both the local script and CI apply them
with `git apply`, skipping any that are already applied. Keep a note in the
commit message saying what each patch changes and why — the kernel trees'
`CHANGELOG.md` convention applies here too.

## Naming

| variable | visible where | value |
|---|---|---|
| `KTX_NAME` | README, release title | `EpieiKeia216` |
| `KTX_VENDOR` | `clang --version` banner | `EpieiKeia216 ` (trailing space required) |
| `KTX_SLUG` | tarball filename | `epieikeia216` |

Release asset: `epieikeia216-clang-24.0.0-<date>.tar.gz`.

LLVM concatenates the vendor string directly onto `clang`
(`clang/lib/Basic/Version.cpp:103`), so the space is not cosmetic — without it
the banner reads `EpieiKeia216clang version`.

Not affiliated with HoYoverse; the name is an homage.
