# EpieiKeia216

A Clang built from a pinned [llvm-project](https://github.com/llvm/llvm-project)
commit, used to build the KTI-SKAGARA Android kernel trees.

```
EpieiKeia216 clang version 24.0.0 (https://github.com/llvm/llvm-project bb87bbedb5...)
```

## Supported trees

| tree | kernel | ROM |
|---|---|---|
| `android_kernel_xiaomi_selene` | 4.14.357 | MIUI 12.5.20 / Android 11 |
| `android_kernel_xiaomi_selene_port_rom` | 4.14.357 | ColorOS 16 port |
| `android_kernel_xiaomi_mt6768-k419` | 4.19.325 | EsTehAnget |

The pinned commit is the same one Greenforce Clang 24.0.0 (20261024) uses. It is
a known-good baseline for these trees, not a snapshot of `main`.

## Using a release

Download the latest asset and extract it into your toolchain directory:

```bash
tar -xf epieikeia216-clang-24.0.0-<date>.tar.gz -C toolchains/
```

Then point the kernel build at it:

```bash
ln -sfn ../../toolchains/epieikeia216-clang-24.0.0-<date> \
        android_kernel_xiaomi_mt6768-k419/greenforce-clang
```

The kernel `build.sh` expects `bin/clang`, `ld.lld`, `llvm-ar`, `llvm-nm` and
`llvm-objcopy`, and checks the banner for `clang version 24`.

## Building it yourself

```bash
bash scripts/build-clang.sh     # fetch, patch, configure, compile
bash scripts/package.sh         # strip, tar, sha256
```

Local builds stage to `llvm/llvm-project` and `llvm/llvm-build` next to the
kernel trees, and write the tarball to `prebuilt/`. Override with the `KTX_*`
variables in `_ci/env.sh` or the environment.

A clean build takes a few hours on four cores. ccache is enabled, so rebuilds
after a patch are much faster.

Only the AArch64 backend is compiled. Kernel host programs are built by the host
`gcc`, so the X86 backend is never used, and leaving it out roughly halves build
time and disk use.

## CI

`.github/workflows/build-clang.yml` builds and publishes a GitHub Release. It
runs on `workflow_dispatch` or a `v*` tag only, never on pushes, because a cold
build is around 90 minutes of runner time.

The workflow is shaped by two runner limits:

- **Disk.** `ubuntu-latest` starts with about 14 GB free and the build needs
  8–12 GB. The first step wipes the preinstalled toolchains, SDKs and package
  caches, then verifies the handful of tools actually required are still there.
- **Artifact storage.** A free organization gets 500 MB of artifact storage,
  shared with Packages. The tarball is published as a release asset instead,
  which allows 2 GiB per file.

ccache is keyed on the pinned commit. The first run is cold; patching one backend
file afterwards takes 10–20 minutes.

## Patching LLVM

Drop `*.patch` files in `patches/`. Both the local script and CI apply them with
`git apply` and skip any that are already applied. Record why a patch exists in
the commit message.

## Naming

| variable | visible where | value |
|---|---|---|
| `KTX_NAME` | README, release title | `EpieiKeia216` |
| `KTX_VENDOR` | `clang --version` banner | `EpieiKeia216 ` |
| `KTX_SLUG` | tarball filename | `epieikeia216` |

The vendor string needs its trailing space: LLVM concatenates it directly onto
`clang` (`clang/lib/Basic/Version.cpp:103`), so without it the banner reads
`EpieiKeia216clang version`.

The name comes from Castorice's realname in *Honkai: Star Rail* — `EpieiKeia216`,
from the Greek *epieikeia*, the correction of a law that is too general for the
case in front of it. Fitting for a compiler that has to be talked into
understanding a 4.14 kernel.

Not affiliated with HoYoverse.

## License

LLVM and Clang are licensed under Apache-2.0 with the LLVM exception. Anything in
`patches/` carries the license of its upstream source.
