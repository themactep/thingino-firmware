# Kernel patches — Infinity6C

The kernel fragments point `BR2_LINUX_KERNEL_PATCH` at
`package/all-patches/linux/$(KERNEL_VERSION)` and its `$(SOC_FAMILY)` subdirectory,
which is this one: the same place every other kernel's patches live. The version
directory carries no patches of its own for 5.10.

## Board device trees

This kernel links one DTB into the image (`CONFIG_SS_BUILTIN_DTB`), named by
`CONFIG_SS_DTB_NAME`. The family config selects the SigmaStar reference board,
`infinity6c-ssc027d-s01a`. A board that needs its own adds the `.dts` here as a
patch that only creates a file, so every other board is unaffected, and selects
it from its camera's kernel config fragment
(`BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES`).

- `0001-ARM-dts-infinity6c-add-the-UVision-MC-A85-module.patch`:
  `infinity6c-ssc378de-mca85`, for
  `uvision_mca85_ssc378de_gc8613_eth` and
  `uvision_n801b_ssc378de_gc8613_eth`.
- `0002-ARM-dts-infinity6c-add-the-JL12D2-module.patch`:
  `infinity6c-ssc377d-jl12d2`, for `uvision_mcl12d2_ssc377d_imx335_eth`, and
  `infinity6c-ssc377d-anjvision.dtsi`, the board wiring it shares with the
  YMF46D (FUART, sensor MIPI and I2C, microSD).
- `0003-ARM-dts-infinity6c-add-the-N803-module.patch`:
  `infinity6c-ssc378qe-n803`, for `uvision_n803_ssc378qe_imx415_eth`.
- `0004-ARM-dts-infinity6c-add-the-YMF46D-module.patch`:
  `infinity6c-ssc377d-ymf46d`, for
  `uvision_mcf46d_ssc377d_gc4653_eth`: the shared include plus its own model
  string and lights.
- `0005-ARM-dts-infinity6c-add-the-tapoc120-module.patch`:
  `infinity6c-ssc377-tapoc120`, for
  `tplink_tapo_c120_ssc377_sc438hai_rtl8188ftv`.
- `0006-ARM-dts-infinity6c-add-the-MC800S5-module.patch`:
  `infinity6c-ssc378de-mc800s5`, for `uvision_mc800s5_ssc378de_imx415_eth`.

Two boards that share an include each keep their own `.dts`, so a change to
one board's lights or model cannot reach the other.

## Do not add the armthumb BCJ patch here

Infinity6E and Infinity6B0 carry `0001-xz-use-the-armthumb-bcj-filter-on-thumb2-kernels.patch`.
It does not belong on this family, and adding it is worse than useless.

Those families wrap a **zImage** — `uImage` is `zImage` plus a 64-byte header,
`-C none`, and the kernel decompresses itself. `scripts/xz_wrap.sh` and
`lib/decompress_unxz.c` are both live on that path.

Infinity6C does not. OpenIPC's `3473bad24` rewrites the rule in
`arch/arm/boot/Makefile` to compress `Image` directly:

    xz -z -k -f $(obj)/Image
    ${MKIMAGE_BIN} ... -C lzma -d $(obj)/Image.xz $(obj)/uImage

`xz_wrap.sh` is never called, so the patch cannot reach the shipped image, and
**u-boot** does the decompressing, not the kernel — so `decompress_unxz.c` is
not involved either.

That matters because u-boot cannot decode a BCJ-filtered stream. It ships no
`lib/xz/xz_dec_bcj.c`, every `XZ_DEC_*` filter is commented out in
`lib/xz/xz_config.h`, and no BCJ symbol is linked into the binary. A filtered
stream fails the `Filter ID = LZMA2` test in `xz_dec_stream.c`.

And it fails **silently**. In `common/bootm.c` the `IH_COMP_LZMA` case — which
SigmaStar redefined to mean XZ, so the `-C lzma` label is deliberate — has its
error check commented out, and never sets `*load_end`. u-boot prints a return
code and boots whatever is at the load address. No `BOOTM_ERR_RESET`, unlike
every neighbouring case.

So: filtering the stream to save ~55KB bricks the board with no diagnostic.
Doing it needs `xz_dec_bcj.c` added to u-boot first.

Also note `xz_wrap.sh`'s `lc=1,pb=0` tuning is matched to BCJ output. Applied
here without the filter it *costs* ~32KB against plain `xz -z`.

## Anything else

The kernel is pinned to OpenIPC's `sigmastar-infinity6c` branch, which already
carries seven fixes above the BSP import — lzma uImage, spinand probe-on-type,
mtdparts identifier, watchdog magic close, python3 scripts, i2c warnings,
regulatory defaults. A new patch here should be something that branch does not
already have.
