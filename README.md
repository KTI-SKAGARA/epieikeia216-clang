# EpieiKeia216

Clang built from a pinned [llvm-project](https://github.com/llvm/llvm-project)
commit, for the KTI-SKAGARA Android kernel trees.

```
$ clang --version
EpieiKeia216 clang version 24.0.0 (https://github.com/llvm/llvm-project bb87bbedb5...)
```

## Supported trees

| tree | kernel | ROM |
|---|---|---|
| `android_kernel_xiaomi_selene` | 4.14.357 | MIUI 12.5.20 / Android 11 |
| `android_kernel_xiaomi_selene_port_rom` | 4.14.357 | ColorOS 16 port |
| `android_kernel_xiaomi_mt6768-k419` | 4.19.325 | EsTehAnget |

The pinned commit is the one Greenforce Clang 24.0.0 (20261024) builds from — a
known-good baseline for these trees, not a snapshot of `main`.

## Using a release

Grab the latest asset and extract it next to your kernels:

```bash
tar -xf epieikeia216-clang-24.0.0-<date>.tar.gz -C toolchains/
```

Point the kernel build at it:

```bash
ln -sfn ../../toolchains/epieikeia216-clang-24.0.0-<date> \
        android_kernel_xiaomi_mt6768-k419/greenforce-clang
```

`build.sh` needs `bin/clang`, `ld.lld`, `llvm-ar`, `llvm-nm` and `llvm-objcopy`,
and checks that the banner says `clang version 24`.

## Building it yourself

```bash
bash scripts/build-clang.sh     # fetch, patch, configure, compile
bash scripts/package.sh         # strip, tar, sha256
```

Sources stage to `llvm/llvm-project`, objects to `llvm/llvm-build`, and the
tarball lands in `prebuilt/`. All of that is overridable through the `KTX_*`
variables in `_ci/env.sh` or the environment.

A clean build takes a few hours on four cores. ccache is on, so rebuilds after a
patch are much faster.

Only the AArch64 backend is compiled — kernel host programs are built by the host
`gcc`, so X86 is never used, and leaving it out roughly halves build time and disk
use. ClangIR is disabled: it pulls in MLIR as a dependency, which roughly
quadruples the build and does not compile cleanly with a `gcc` 15 host.

## CI

`.github/workflows/build-clang.yml` builds and publishes a release. It only runs
on `workflow_dispatch` or a `v*` tag, never on pushes — a cold build is about 90
minutes of runner time.

Two runner limits shape the workflow:

**Disk.** `ubuntu-latest` starts with ~14 GB free and the build needs 8–12 GB. The
first step wipes preinstalled SDKs, toolchains and package caches, then checks
that the handful of tools the build actually needs are still present. (It
rejects `ccache` and `ld.lld` on purpose: one is installed by a later step, the
other is what we're building.)

**Artifact storage.** A free organization gets 500 MB of artifact storage shared
with Packages, so the tarball is published as a release asset instead (2 GiB per
file).

ccache is keyed on the pinned commit. The first run is cold; patching one backend
file afterwards takes 10–20 minutes.

## Patching LLVM

Drop `*.patch` files in `patches/`. Both the local script and CI apply them with
`git apply`, skipping any that are already applied. Record why a patch exists in
the commit message.

## Naming

| variable | visible where | value |
|---|---|---|
| `KTX_NAME` | README, release title | `EpieiKeia216` |
| `KTX_VENDOR` | `clang --version` banner | `EpieiKeia216 ` |
| `KTX_SLUG` | tarball filename | `epieikeia216` |

The trailing space in the vendor string is required: LLVM concatenates it
directly onto `clang` (`clang/lib/Basic/Version.cpp:103`), so without it the
banner reads `EpieiKeia216clang version`.

The name comes from Castorice's realname in *Honkai: Star Rail* — `EpieiKeia216`,
from the Greek *epieikeia*: the correction of a law that is too general for the
case in front of it. A reasonable description of what it takes to build a 4.14
kernel with a 2026 compiler.

Not affiliated with HoYoverse.

## License

LLVM and Clang are Apache-2.0 with the LLVM exception. Anything under `patches/`
carries the license of its upstream source.
