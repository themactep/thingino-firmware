# Rebuilding the SigmaStar ARM toolchain

A SigmaStar camera's toolchain is published as a release asset and found by its
camera defconfig the way an Ingenic camera's is: the `ext-*.fragment` URL is built
from `SOC_ARCH`, which `soc/sigmastar/infinity6c.mk` sets to the CPU target,
`cortex_a7`, as the Ingenic family files set `xburst1` and `xburst2`. This directory is the
recipe that produces it, so the asset is reproducible rather than a binary
nobody can rebuild.

## What it is

The versions that must not drift, the toolchain the producer builds
(`thingino-toolchain-x86_64_cortex_a7_uclibc_gcc16-linux-arm.tar.gz`):

```
arm-thingino-linux-uclibcgnueabihf-gcc 16.2.0
GNU ld (GNU Binutils) 2.45.1
uClibc-ng 1.0.59
kernel headers 4.9.84
```

The C library is uClibc-ng because the vendor's MI libraries are uClibc-ng
builds: every `libmi_*.so` carries `NEEDED libc.so.0`, which no glibc rootfs
can satisfy.

The producer builds against the pinned `buildroot/` submodule, not a separate
checkout. That is deliberate: its gcc 16 and binutils 2.45 are the versions
`configs/github/toolchain_*_gcc16_defconfig` already selects for every Ingenic
toolchain, so matching them is what lets this producer run in the toolchain workflow
rather than by hand.

## Building

The producer lives at `configs/github/toolchain_cortex_a7_uclibc_gcc16_defconfig`,
alongside the Ingenic ones, which is what puts it in the `toolchain-x86_64`
matrix. Build it the way the workflow does:

```sh
BOARD=toolchain_cortex_a7_uclibc_gcc16 GROUP=github make sdk
```

`GROUP=github` points `CAMERA_SUBDIR` at `configs/github`, and a defconfig with
no `FRAGMENTS` puts the build in `RAW_DEFCONFIG_MODE` — the defconfig becomes
the `.config` directly, with no toolchain or SoC fragment layered on.

Output is
`output/<branch>/toolchain_cortex_a7_uclibc_gcc16-*/images/arm-thingino-linux-uclibcgnueabihf_sdk-buildroot.tar.gz`.
The workflow renames it to the convention the `ext-*.fragment` URLs use — the
release tag names the build host, the filename names the target. By hand:

```sh
mv .../images/arm-thingino-linux-uclibcgnueabihf_sdk-buildroot.tar.gz \
   thingino-toolchain-x86_64_cortex_a7_uclibc_gcc16-linux-arm.tar.gz
gh release upload toolchain-x86_64 thingino-toolchain-*.tar.gz --clobber
```

## Checking a build

```sh
./output/host/bin/arm-thingino-linux-uclibcgnueabihf-gcc --version   # 16.x
./output/host/bin/arm-thingino-linux-uclibcgnueabihf-ld  --version   # 2.45.1
ls output/host/*/sysroot/lib/libuClibc-*.so                          # 1.0.59
grep LINUX_VERSION_CODE output/host/*/sysroot/usr/include/linux/version.h  # 264532 = 4.9.84
```

The sysroot must stay **bare** — uClibc-ng, libstdc++, libgcc and kernel headers,
nothing else. The OpenIPC toolchain this replaced bundled prebuilt mbedTLS,
curl, json-c, libevent, libubox, opus, ogg, yaml and zlib into its sysroot.
Buildroot's per-package rsync replays the toolchain *after* the package
directories, so those overwrote freshly built copies and the failure surfaced in
a different package as an undefined symbol that did exist in the version that
was built. A stock Buildroot toolchain has none of them, which is why no pruning
step is needed here.

## How the workflow picks it up

`toolchain-x86_64.yaml` and `toolchain-aarch64.yaml` take their matrix from the `configs/github/*defconfig` names
and filter on `gcc16`, so the producer needs no workflow entry of its own. Their rename and upload steps read the
target architecture from the first field of the toolchain tuple (`mipsel`, `arm`), so the Ingenic assets keep their
names.
