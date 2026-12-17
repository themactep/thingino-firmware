# Which kernels SigmaStar SoCs run.
#
# One per family, pinned by hash: the prebuilt MI modules are tied to a kernel
# by vermagic, so a family must keep the kernel its modules were built against.
# Fetched from thingino/thingino-linux, which holds the Infinity6C tree.
#
# Leaving KERNEL_BRANCH unset rejects the combination; thingino.mk turns that
# into an error rather than a fallback. Only Infinity6C is carried so far.

KERNEL_SITE := https://github.com/thingino/thingino-linux

# What a board gets when its defconfig names no version: Infinity6C runs 5.10,
# the MI 2.x families (Infinity6E, Infinity6B0) the vendor's 4.9. Either way it
# names the output directory and board/sigmastar/<family>/kernel/<version>/.
ifeq ($(KERNEL_VERSION),)
ifeq ($(SOC_FAMILY),infinity6c)
KERNEL_VERSION := 5.10
else
KERNEL_VERSION := 4.9
endif
endif

ifeq ($(KERNEL_VERSION),5.10)

# Linux 5.10.61 with the Infinity6C BSP applied as one patch, and the fixes
# OpenIPC made to it after that: a vanilla 5.10.61 root, the BSP patch as the
# second commit, then OpenIPC's seven fixes (nine commits in all). Unlike the
# MI 2.x families this is vanilla plus a BSP patch rather than a vendor tree.
# The release-1230 modules in sigmastar-sdk load against it (vermagic
# "5.10.61 preempt mod_unload ARMv7 thumb2 p2v8"); nothing checks more than
# that at load time.
ifeq ($(SOC_FAMILY),infinity6c)
KERNEL_BRANCH := sigmastar-infinity6c-5.10
KERNEL_HASH   := d17f67f1f90259dab41b6b6abb28fb64348d83e9
endif

endif
