# EpieiKeia216

Clang 24, built from a pinned [llvm-project](https://github.com/llvm/llvm-project)
commit `bb87bbedb5`, for KTI-SKAGARA's Android kernels (arm64, 4.14 and 4.19).

```
$ clang --version
EpieiKeia216 clang version 24.0.0 (https://github.com/llvm/llvm-project bb87bbedb5...)
```

Only the AArch64 backend is built, and `aarch64-linux-gnu` is the default target
triple. Kernel host programs use the host `gcc`, so the X86 backend would just
double build time and disk use. ClangIR is off, which also keeps MLIR out of the
build.

## Install

```bash
tar -xf epieikeia216-clang-24.0.0-<date>.tar.gz -C toolchains/
```

The `bin/` directory needs to be on `PATH`. It contains `clang`, `ld.lld`,
`llvm-ar`, `llvm-nm`, `llvm-objcopy` and friends, sharing LLVM's usual symlink
layout — a single `llvm` binary dispatching on `argv[0]`, so the tarball is ~40 MB
rather than ~1 GB.

To build a kernel with it:

```bash
make O=out ARCH=arm64 CC=clang LLVM=1 LLVM_IAS=1 LD=ld.lld AR=llvm-ar NM=llvm-nm
```

## Build from source

```bash
bash scripts/build-clang.sh     # fetch, patch, configure, compile
bash scripts/package.sh         # strip, tar, sha256
```

Sources go to `llvm/llvm-project`, objects to `llvm/llvm-build`, the tarball to
`prebuilt/`. Override via `KTX_*` variables in `_ci/env.sh` or the environment.

A clean build is a few hours on four cores; ccache is on, so rebuilds after a
patch are much faster. CI does the same thing in
`.github/workflows/build-clang.yml` and publishes the tarball as a release asset.

## Patching

Drop `*.patch` files in `patches/`. Local builds and CI both apply them with
`git apply` and skip any that are already applied. Say what a patch changes and
why in the commit message.

The flags live in one place (`scripts/build-clang.sh` and the workflow's
Configure step); keep the two in sync.

## Naming

| variable | visible where | value |
|---|---|---|
| `KTX_NAME` | README, release title | `EpieiKeia216` |
| `KTX_VENDOR` | `clang --version` banner | `EpieiKeia216 ` |
| `KTX_SLUG` | tarball filename | `epieikeia216` |

The trailing space in the vendor string is required — LLVM concatenates it
directly onto `clang` (`clang/lib/Basic/Version.cpp:103`), so without it the
banner reads `EpieiKeia216clang version`.

`EpieiKeia216` is Castorice's realname in *Honkai: Star Rail*, from the Greek
*epieikeia*: the correction of a law too general for the case in front of it.
Not affiliated with HoYoverse.

## License

LLVM and Clang are Apache-2.0 with the LLVM exception. Patches carry the license
of their upstream source.
