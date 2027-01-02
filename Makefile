# Thingino Firmware
# https://github.com/themactep/thingino-firmware

include Makefile.guided

# Ensure default target builds firmware rather than guided placeholder
.DEFAULT_GOAL := all

BR2_HOSTARCH = $(shell uname -m)
export BR2_HOSTARCH

ifeq ($(__BASH_MAKE_COMPLETION__),1)
	exit
endif

# Per-user environment (THINGINO_BUILD_IN_RAM and the Thingino paths).  Written
# by ram-setup-persist; loaded here, before anything reads those variables.
ifneq ($(wildcard $(HOME)/.thingino/env),)
include $(HOME)/.thingino/env
endif
export THINGINO_BUILDROOT_DIR THINGINO_OUTPUT_ROOT_DIR
export THINGINO_DL_CACHE DL_MIRROR_DIR THINGINO_BUILD_IN_RAM

# project directories
BR2_EXTERNAL := $(CURDIR)
SCRIPTS_DIR := $(BR2_EXTERNAL)/scripts
# Buildroot tree. Defaults to the in-tree buildroot/ (a submodule); set
# THINGINO_BUILDROOT_DIR to point at an external checkout instead, so the
# in-tree symlink/submodule is not needed.
BUILDROOT_DIR := $(or $(THINGINO_BUILDROOT_DIR),$(BR2_EXTERNAL)/buildroot)

# CI detection. GitHub Actions exports CI and GITHUB_ACTIONS; the thingino CI
# also passes WORKFLOW=1. Gates CI-only tooling (buildscope).
THINGINO_CI := $(if $(filter 1 true,$(WORKFLOW) $(CI) $(GITHUB_ACTIONS)),1)

# --- CI / automation fast-paths -------------------------------------
#
# WORKFLOW=1
#   Skips the dependency check and interactive camera selection.
#   Intended for CI/CD pipelines where the environment is known-good
#   and CAMERA= is always supplied on the command line.  Without this
#   flag, a headless 'make' without CAMERA= would hang waiting for
#   fzf/whiptail input that will never come.
#
# PRISTINE=1
#   Disables user configuration layer ($(THINGINO_USER_DIR) set to
#   /dev/null).  Use for reproducible/OEM builds where local user
#   fragments, overlays, and local.mk must not leak into the image.
#
# Run dependency check before doing anything.
# Skip when WORKFLOW=1, when .prereqs.done exists, or for `make update`.
ifeq ($(WORKFLOW),)
ifneq ($(filter update update-certs,$(MAKECMDGOALS)),)
$(info Skipping dependency check for update/update-certs target)
else ifeq ($(wildcard $(CURDIR)/.prereqs.done),)
_dep_check := $(shell $(SCRIPTS_DIR)/dep_check.sh>&2; echo $$?)
ifneq ($(lastword $(_dep_check)),0)
$(error Dependency check failed)
endif
endif
else
$(info Skipping dependency check for workflow)
endif

# Camera IP address
# shortened to just IP for convenience of running from command line
IP ?=

# TFTP server IP address to upload compiled images to (leave empty to disable TFTP copy)
TFTP_IP_ADDRESS ?=
# TFTP server root directory for local server
TFTP_ROOT ?=

# Buildroot downloads directory
# can be reused from environment, just export the value:
# export BR2_DL_DIR=/path/to/your/local/storage
BR2_DL_DIR ?= $(BR2_EXTERNAL)/dl
export BR2_DL_DIR

# Shared source mirror (network storage). Used as Buildroot's primary
# download site and as the write-back target for upstream downloads.
DL_MIRROR_DIR ?=
DL_SYNC ?= 1
export DL_MIRROR_DIR DL_SYNC

THINGINO_USER_DIR ?= $(BR2_EXTERNAL)/user
ifdef PRISTINE
THINGINO_USER_DIR := /dev/null
endif
export THINGINO_USER_DIR
THINGINO_USER_COMMON_DIR := $(THINGINO_USER_DIR)/common

# Opt-in creation of the user config skeleton (empty local.fragment, etc.).
# Set USER_DIRS=1 or run `make user-dirs`; plain builds leave user/ untouched.
USER_DIRS ?=

# Global backup directory for camera overlay archives
THINGINO_BACKUP_DIR ?= $(HOME)/.thingino/backups

# repo data
GIT_BRANCH := $(shell git rev-parse --abbrev-ref HEAD | tr -d '()' | xargs)
GIT_HASH = "$(shell git show -s --format=%H | cut -c1-7)"
GIT_DATE = "$(TZ=UTC0 git show --quiet --date='format-local:%Y-%m-%d %H:%M:%S UTC' --format="%cd")"
BUILD_DATE = "$(shell env -u SOURCE_DATE_EPOCH TZ=UTC date '+%Y-%m-%d %H:%M:%S %z')"

ifeq ($(GROUP),github)
CAMERA_SUBDIR := configs/github
else ifeq ($(GROUP),)
CAMERA_SUBDIR := configs/cameras
else
CAMERA_SUBDIR := configs/cameras-$(GROUP)
endif
export CAMERA_SUBDIR

# Support BOARD as an alias for CAMERA (for backward compatibility with workflows)
ifdef BOARD
CAMERA ?= $(BOARD)
endif

# handle the board
include $(BR2_EXTERNAL)/board.mk

export CAMERA
export CAMERA_CONFIG_REAL

CAMERA_IP_ADDRESS := $(strip $(IP))
IP_OUTPUT_TAG := $(if $(CAMERA_IP_ADDRESS),$(shell printf '%s' "$(CAMERA_IP_ADDRESS)" | sed 's/[^A-Za-z0-9._-]/_/g'))

ifdef CAMERA
THINGINO_USER_CAMERA_DIR := $(THINGINO_USER_DIR)/$(CAMERA)
ifneq ($(CAMERA_IP_ADDRESS),)
THINGINO_USER_DEVICE_DIR := $(THINGINO_USER_CAMERA_DIR)/$(CAMERA_IP_ADDRESS)
endif
endif

# Migrate a pre-split per-layer thingino.json to the split user file name
# before the wildcards below read the layers. Runs once; later builds see
# only thingino.user.json.
$(foreach _dir,$(THINGINO_USER_COMMON_DIR) $(THINGINO_USER_CAMERA_DIR) $(THINGINO_USER_DEVICE_DIR),$(shell [ -d "$(_dir)" ] && $(SCRIPTS_DIR)/migrate-user-config.sh "$(_dir)" >/dev/null;))

THINGINO_USER_FRAGMENT_FILES := $(wildcard $(THINGINO_USER_COMMON_DIR)/local.fragment)
THINGINO_USER_MK_FILES := $(wildcard $(THINGINO_USER_COMMON_DIR)/local.mk)
THINGINO_USER_JSON_FILES := $(wildcard $(THINGINO_USER_COMMON_DIR)/thingino.user.json)
THINGINO_USER_PRUDYNT_JSON_FILES := $(wildcard $(THINGINO_USER_COMMON_DIR)/prudynt.json)
THINGINO_USER_UENV_FILES := $(wildcard $(THINGINO_USER_COMMON_DIR)/local.uenv.txt)
THINGINO_USER_OVERLAY_DIRS := $(wildcard $(THINGINO_USER_COMMON_DIR)/overlay)
THINGINO_USER_OPT_DIRS := $(wildcard $(THINGINO_USER_COMMON_DIR)/opt)
THINGINO_ROOT_LOCAL_MK_FILES := $(wildcard $(BR2_EXTERNAL)/local.mk)

ifdef THINGINO_USER_CAMERA_DIR
THINGINO_USER_FRAGMENT_FILES += $(wildcard $(THINGINO_USER_CAMERA_DIR)/local.fragment)
THINGINO_USER_MK_FILES += $(wildcard $(THINGINO_USER_CAMERA_DIR)/local.mk)
THINGINO_USER_JSON_FILES += $(wildcard $(THINGINO_USER_CAMERA_DIR)/thingino.user.json)
THINGINO_USER_PRUDYNT_JSON_FILES += $(wildcard $(THINGINO_USER_CAMERA_DIR)/prudynt.json)
THINGINO_USER_UENV_FILES += $(wildcard $(THINGINO_USER_CAMERA_DIR)/local.uenv.txt)
THINGINO_USER_OVERLAY_DIRS += $(wildcard $(THINGINO_USER_CAMERA_DIR)/overlay)
THINGINO_USER_OPT_DIRS += $(wildcard $(THINGINO_USER_CAMERA_DIR)/opt)
endif

ifdef THINGINO_USER_DEVICE_DIR
THINGINO_USER_FRAGMENT_FILES += $(wildcard $(THINGINO_USER_DEVICE_DIR)/local.fragment)
THINGINO_USER_MK_FILES += $(wildcard $(THINGINO_USER_DEVICE_DIR)/local.mk)
THINGINO_USER_JSON_FILES += $(wildcard $(THINGINO_USER_DEVICE_DIR)/thingino.user.json)
THINGINO_USER_PRUDYNT_JSON_FILES += $(wildcard $(THINGINO_USER_DEVICE_DIR)/prudynt.json)
THINGINO_USER_UENV_FILES += $(wildcard $(THINGINO_USER_DEVICE_DIR)/local.uenv.txt)
THINGINO_USER_OVERLAY_DIRS += $(wildcard $(THINGINO_USER_DEVICE_DIR)/overlay)
THINGINO_USER_OPT_DIRS += $(wildcard $(THINGINO_USER_DEVICE_DIR)/opt)
endif

export THINGINO_USER_COMMON_DIR
export THINGINO_USER_CAMERA_DIR
export THINGINO_USER_DEVICE_DIR
export THINGINO_ROOT_LOCAL_MK_FILES
export THINGINO_USER_FRAGMENT_FILES
export THINGINO_USER_MK_FILES
export THINGINO_USER_JSON_FILES
export THINGINO_USER_PRUDYNT_JSON_FILES
export THINGINO_USER_UENV_FILES
export THINGINO_USER_OVERLAY_DIRS
export THINGINO_USER_OPT_DIRS

define collect_user_tree_files
$(strip $(foreach dir,$(1),$(shell if [ -d "$(dir)" ]; then find "$(dir)" -type f | LC_ALL=C sort; fi)))
endef

THINGINO_USER_OVERLAY_FILES := $(call collect_user_tree_files,$(THINGINO_USER_OVERLAY_DIRS))
THINGINO_USER_OPT_FILES := $(call collect_user_tree_files,$(THINGINO_USER_OPT_DIRS))

BUILD_SUMMARY_TARGETS := all fast dev cleanbuild build build_fast
ifeq ($(origin THINGINO_BUILD_START_EPOCH), undefined)
THINGINO_BUILD_START_EPOCH := $(shell date +%s)
endif
export THINGINO_BUILD_START_EPOCH
ifeq ($(origin THINGINO_BUILD_START_DISK_SECTORS), undefined)
THINGINO_BUILD_START_DISK_SECTORS := $(shell $(SCRIPTS_DIR)/disk_sectors_written.sh)
endif
export THINGINO_BUILD_START_DISK_SECTORS
THINGINO_LOG_TARGETS := all fast dev cleanbuild build build_fast pack repack

define print_build_user_files_section
$(if $(strip $(2)),$(info $(1):)$(foreach file,$(2),$(info   - $(file))),$(info $(1): none))
endef

ifneq ($(filter $(BUILD_SUMMARY_TARGETS),$(CURRENT_TARGETS)),)
$(info )
$(info === User Build Inputs ===)
$(info THINGINO_USER_DIR: $(THINGINO_USER_DIR))
$(call print_build_user_files_section,repo local.mk,$(THINGINO_ROOT_LOCAL_MK_FILES))
$(call print_build_user_files_section,local.fragment,$(THINGINO_USER_FRAGMENT_FILES))
$(call print_build_user_files_section,user local.mk,$(THINGINO_USER_MK_FILES))
$(call print_build_user_files_section,thingino.user.json,$(THINGINO_USER_JSON_FILES))
$(call print_build_user_files_section,prudynt.json,$(THINGINO_USER_PRUDYNT_JSON_FILES))
$(call print_build_user_files_section,local.uenv.txt,$(THINGINO_USER_UENV_FILES))
$(call print_build_user_files_section,overlay files,$(THINGINO_USER_OVERLAY_FILES))
$(call print_build_user_files_section,opt files,$(THINGINO_USER_OPT_FILES))
$(info =========================)
$(info )
endif

FRAGMENTS = $(if $(CAMERA_CONFIG_REAL),$(shell awk '/FRAG:/ {$$1=$$1;gsub(/^.+:\s*/,"");print}' $(CAMERA_CONFIG_REAL)))
RAW_DEFCONFIG_MODE = $(if $(strip $(FRAGMENTS)),,y)
CONFIG_FRAGMENT_FILES = $(addprefix configs/fragments/,$(addsuffix .fragment,$(FRAGMENTS)))
EARLY_TOOLCHAIN_INPUT_FILES = $(CONFIG_FRAGMENT_FILES) $(CAMERA_CONFIG_REAL) $(THINGINO_USER_FRAGMENT_FILES)

# Resolve toolchain fragment from the effective pre-Buildroot config stack.
TOOLCHAIN_TYPE_RAW := $(if $(CAMERA_CONFIG_REAL),$(strip $(shell $(SCRIPTS_DIR)/resolve_toolchain_value.sh TYPE $(EARLY_TOOLCHAIN_INPUT_FILES))))
TOOLCHAIN_GCC_RAW := $(if $(CAMERA_CONFIG_REAL),$(strip $(shell $(SCRIPTS_DIR)/resolve_toolchain_value.sh GCC $(EARLY_TOOLCHAIN_INPUT_FILES))))
TOOLCHAIN_LIBC_RAW := $(if $(CAMERA_CONFIG_REAL),$(strip $(shell $(SCRIPTS_DIR)/resolve_toolchain_value.sh LIBC $(EARLY_TOOLCHAIN_INPUT_FILES))))

TOOLCHAIN_TYPE_RAW := $(if $(TOOLCHAIN_TYPE_RAW),$(TOOLCHAIN_TYPE_RAW),EXTERNAL)
TOOLCHAIN_GCC_RAW := $(if $(TOOLCHAIN_GCC_RAW),$(TOOLCHAIN_GCC_RAW),16)
TOOLCHAIN_LIBC_RAW := $(if $(TOOLCHAIN_LIBC_RAW),$(TOOLCHAIN_LIBC_RAW),UCLIBC)

TOOLCHAIN_TYPE_TAG := $(if $(filter BUILDROOT,$(TOOLCHAIN_TYPE_RAW)),br,$(if $(filter EXTERNAL,$(TOOLCHAIN_TYPE_RAW)),ext,$(if $(filter LOCAL,$(TOOLCHAIN_TYPE_RAW)),loc,ext)))
TOOLCHAIN_LIBC_TAG := $(shell echo "$(TOOLCHAIN_LIBC_RAW)" | tr 'A-Z' 'a-z')
TOOLCHAIN_FRAGMENT_FILE := configs/fragments/toolchain/$(TOOLCHAIN_TYPE_TAG)-gcc$(TOOLCHAIN_GCC_RAW)-$(TOOLCHAIN_LIBC_TAG).fragment

# Path to a locally installed toolchain (BR2_THINGINO_TOOLCHAIN_TYPE_LOCAL).
# Host-specific: override by exporting THINGINO_TOOLCHAIN_LOCAL_PATH. The
# default matches the Buildroot SDK built for this kernel version.
THINGINO_TOOLCHAIN_LOCAL_PATH ?= $(HOME)/thingino/toolchain/mipsel-thingino-linux-uclibc_sdk-buildroot-k$(KERNEL_VERSION)
export THINGINO_TOOLCHAIN_LOCAL_PATH

# The from-source uClibc toolchain generates its locale data on the build
# host: uClibc-ng's gen_locale calls setlocale(LC_ALL, "en_US.UTF-8") and
# bakes the result into the toolchain. Fail early when the host cannot
# provide that locale instead of a cryptic error deep inside the uClibc build.
# The check itself lives in scripts/dep_check.sh (--check-locale), which the
# full dependency check cannot gate because the toolchain is resolved later.
ifeq ($(TOOLCHAIN_TYPE_RAW)-$(TOOLCHAIN_LIBC_RAW),BUILDROOT-UCLIBC)
ifneq ($(shell locale -a 2>/dev/null | grep -qiE '^en_US(\.utf-?8)?$$' && echo y),y)
$(error Host locale en_US.UTF-8 is required to build the uClibc toolchain from source. Generate it with: sudo localedef -i en_US -f UTF-8 en_US.UTF-8)
endif
endif

# Resolve U-Boot version fragment
THINGINO_UBOOT_VERSION_RAW := $(if $(CAMERA_CONFIG_REAL),$(strip $(shell grep -h '^BR2_THINGINO_UBOOT_VERSION_' $(EARLY_TOOLCHAIN_INPUT_FILES) 2>/dev/null | grep '=y$$' | tail -1 | sed 's/.*UBOOT_VERSION_\(.*\)=y/\1/')))
THINGINO_UBOOT_VERSION_RAW := $(if $(THINGINO_UBOOT_VERSION_RAW),$(THINGINO_UBOOT_VERSION_RAW),2013_07)
THINGINO_UBOOT_VERSION_TAG := $(if $(filter 2026_10,$(THINGINO_UBOOT_VERSION_RAW)),2026-10,$(if $(filter 2026_07,$(THINGINO_UBOOT_VERSION_RAW)),2026-07,$(if $(filter 2026_04,$(THINGINO_UBOOT_VERSION_RAW)),2026-04,$(if $(filter 2013_07,$(THINGINO_UBOOT_VERSION_RAW)),2013-07,$(if $(filter CUSTOM_FORK,$(THINGINO_UBOOT_VERSION_RAW)),custom-fork,$(shell echo "$(THINGINO_UBOOT_VERSION_RAW)" | tr 'A-Z' 'a-z' | tr '_' '-'))))))
THINGINO_UBOOT_FRAGMENT_FILE := configs/fragments/uboot/v$(THINGINO_UBOOT_VERSION_TAG).fragment

# Default U-Boot binary name per version; xiaomi/t31lc boards don't build the lzo variant
# Deferred (=) so it evaluates after thingino.mk sets UBOOT_BOARDNAME
ifeq ($(THINGINO_UBOOT_VERSION_TAG),2013-07)
UBOOT_BIN_NAME = $(if $(filter isvp_t31_xiaomi% isvp_t31lc%,$(UBOOT_BOARDNAME)),u-boot-with-spl.bin,u-boot-lzo-with-spl.bin)
else
UBOOT_BIN_NAME = $(if $(filter custom-fork,$(THINGINO_UBOOT_VERSION_TAG)),u-boot-lzo-with-spl.bin,u-boot-with-spl-lzma.bin)
endif
# loaduenv must run AFTER autoupdate: a full autoupdate erases the whole chip
# (env partition included) and resets, so an env imported before flashing would
# be lost. Running after means uenv.txt is applied on the first boot of the
# freshly flashed firmware (autoupdate skips via its .done marker by then).
AUTOUPDATE_PREFIX := $(if $(filter 2013-07,$(THINGINO_UBOOT_VERSION_TAG)),,run autoupdate;run loaduenv;)

ifneq ($(CAMERA_CONFIG_REAL),)
ifndef TOOLCHAIN_LIBC
TOOLCHAIN_LIBC := $(if $(TOOLCHAIN_LIBC_TAG),$(TOOLCHAIN_LIBC_TAG),musl)
endif
export TOOLCHAIN_LIBC
$(info TOOLCHAIN_LIBC: $(TOOLCHAIN_LIBC))
endif

# THINGINO_BUILD_IN_RAM=y (or 1) makes the default targets build on a tmpfs;
# see Makefile.targets for the RAM build targets.  Evaluated here because
# OUTPUT_DIR (below) points at the tmpfs tree when it is set.
RAM_BUILD_DIR ?= /tmp/thingino-build
_THINGINO_IN_RAM := $(filter-out 0 no false,$(THINGINO_BUILD_IN_RAM))
THINGINO_BUILD_IN_RAM := $(_THINGINO_IN_RAM)
export THINGINO_BUILD_IN_RAM

# working directory - set after CAMERA is defined
# THINGINO_-prefixed variants allow safe overrides from the global environment
ifdef THINGINO_OUTPUT_ROOT_DIR
OUTPUT_ROOT_DIR := $(THINGINO_OUTPUT_ROOT_DIR)
endif
ifdef THINGINO_OUTPUT_DIR
OUTPUT_DIR := $(THINGINO_OUTPUT_DIR)
endif
OUTPUT_ROOT_DIR ?= $(BR2_EXTERNAL)/output
OUTPUT_BASE_DIR = $(OUTPUT_ROOT_DIR)/$(GIT_BRANCH)/$(CAMERA)-$(KERNEL_VERSION)-$(TOOLCHAIN_LIBC)
ifeq ($(SKIP_CAMERA_SELECTION),)
OUTPUT_DIR ?= $(OUTPUT_BASE_DIR)$(if $(IP_OUTPUT_TAG),-$(IP_OUTPUT_TAG))
else
OUTPUT_DIR ?= $(OUTPUT_ROOT_DIR)/$(GIT_BRANCH)
endif
# THINGINO_BUILD_IN_RAM=y redirects the build to the tmpfs tree; the disk tree
# is still where artifacts land.  The explicit RAM targets manage the tmpfs
# themselves and are left alone.
_IN_RAM_OUTPUT_DIR :=
ifneq ($(_THINGINO_IN_RAM),)
ifeq ($(THINGINO_OUTPUT_DIR),)
ifneq ($(words $(filter-out ram-build ram-dev ram-setup ram-setup-persist help show-vars,$(if $(MAKECMDGOALS),$(MAKECMDGOALS),all))),0)
_RAM_DISK_OUTPUT_DIR := $(OUTPUT_DIR)
OUTPUT_BASE_DIR := $(RAM_BUILD_DIR)/$(GIT_BRANCH)/$(CAMERA)-$(KERNEL_VERSION)-$(TOOLCHAIN_LIBC)
_IN_RAM_OUTPUT_DIR := $(OUTPUT_BASE_DIR)$(if $(IP_OUTPUT_TAG),-$(IP_OUTPUT_TAG))
OUTPUT_DIR := $(_IN_RAM_OUTPUT_DIR)
endif
endif
endif
export OUTPUT_DIR

ifneq ($(filter $(THINGINO_LOG_TARGETS),$(CURRENT_TARGETS)),)
THINGINO_LOG_BASENAME := $(shell printf '%s' "$(CURRENT_TARGETS)" | tr ' /' '__' | tr -cd 'A-Za-z0-9._-')
THINGINO_LOG_DIR = $(OUTPUT_DIR)/logs
THINGINO_LOG_TIMESTAMP := $(shell date '+%Y%m%d-%H%M%S')
THINGINO_LOG_FILE ?= $(THINGINO_LOG_DIR)/$(THINGINO_LOG_BASENAME)-$(THINGINO_LOG_TIMESTAMP).log
export THINGINO_LOG_FILE
endif

GENERIC_OUTPUT_DIR = $(OUTPUT_BASE_DIR)

HOST_DIR = $(OUTPUT_DIR)/host

# include thingino makefile only when board configuration is available
ifeq ($(SKIP_CAMERA_SELECTION),)
# board.mk reads only the camera defconfig. Read the user local.fragment files
# on top, as .config gets them, so thingino.mk derives the ISP module
# parameters from the same values. "# X is not set" undefines X, a "#" in a
# value is plain text, other lines do not count. $(VAR) in a value is expanded,
# as in the camera defconfig. @S, @T and @A carry space, tab and @ through the
# word list.
_hash := \#
_space := $(subst x,,x x)
_tab := $(subst x,,x	x)
$(foreach _l,$(if $(strip $(THINGINO_USER_FRAGMENT_FILES)),$(shell sed -n \
	-e 's/\r$$//' \
	-e 's/^$(_hash) \([A-Za-z0-9_][A-Za-z0-9_]*\) is not set$$/undefine@S\1/p' \
	-e '/^[A-Za-z0-9_][A-Za-z0-9_]*=/{s/@/@A/g;s/\(\\*\)$(_hash)/\1\1\\$(_hash)/g;s/ /@S/g;s/\t/@T/g;p}' \
	$(THINGINO_USER_FRAGMENT_FILES))),$(eval $(subst @A,@,$(subst @T,$(_tab),$(subst @S,$(_space),$(_l))))))
include $(BR2_EXTERNAL)/thingino.mk
endif

# Capped XBurst1 SoCs (T10/T20/T21/T30) boot a TPL chain with modern u-boot; allow legacy names
ifneq ($(THINGINO_UBOOT_VERSION_TAG),2013-07)
ifneq ($(SOC_MODEL),)
UBOOT_BIN_NAME := $(or $(SOC_UBOOT_BIN),u-boot-with-spl-lzma.bin)
# Camera defconfig can override the binary name (e.g. MMC boards produce
# u-boot-with-spl-mmc-lzma.bin).  The defconfig is included before this
# point, so BR2_TARGET_UBOOT_FORMAT_CUSTOM_NAME is already set when the
# camera overrides it; the thingino.mk default matches SOC_UBOOT_BIN and
# is not an override.
_defconfig_bin := $(patsubst "%",%,$(BR2_TARGET_UBOOT_FORMAT_CUSTOM_NAME))
ifneq ($(_defconfig_bin),$(UBOOT_BIN_NAME))
ifneq ($(_defconfig_bin),)
UBOOT_BIN_NAME := $(_defconfig_bin)
endif
endif
endif
endif

TOOLCHAIN_SOC_TAG := $(SOC_ARCH)
ifeq ($(SOC_ARCH),xburst1)
ifeq ($(KERNEL_VERSION_4),y)
TOOLCHAIN_SOC_TAG := xburst1_4_4
endif
endif
export TOOLCHAIN_SOC_TAG

# Validate a LOCAL toolchain path. Evaluated here so KERNEL_VERSION (set by
# thingino.mk) is already resolved for the default path.
ifeq ($(TOOLCHAIN_TYPE_RAW),LOCAL)
ifeq ($(wildcard $(THINGINO_TOOLCHAIN_LOCAL_PATH)/bin),)
$(error LOCAL toolchain not found at '$(THINGINO_TOOLCHAIN_LOCAL_PATH)'; set THINGINO_TOOLCHAIN_LOCAL_PATH)
endif
endif

$(info OUTPUT_DIR: $(OUTPUT_DIR))

# hardcoded variables
WGET := wget --quiet --no-verbose --retry-connrefused --continue --timeout=5
RSYNC := rsync --verbose --archive
NPROC := $(shell nproc)

# Reusable sed expression to substitute template variables in config fragments
SED_CONFIG_VARS = sed \
	's/\$$[(]BR2_HOSTARCH[)]/$(BR2_HOSTARCH)/g; \
	 s/\$$[(]SOC_ARCH[)]/$(SOC_ARCH)/g; \
	 s/\$$[(]SOC_TARGET_ARCH[)]/$(SOC_TARGET_ARCH)/g; \
	 s/\$$[(]TOOLCHAIN_SOC_TAG[)]/$(TOOLCHAIN_SOC_TAG)/g; \
	 s/\$$[(]THINGINO_TOOLCHAIN_LOCAL_PATH[)]/$(subst /,\/,$(THINGINO_TOOLCHAIN_LOCAL_PATH))/g; \
	 s/\$$[(]SOC_MODEL[)]/$(SOC_MODEL)/g; \
	 s/\$$[(]SOC_FAMILY[)]/$(SOC_FAMILY)/g; \
	 s/\$$[(]NAND_FLASH_CONTROLLER_SYM[)]/$(NAND_FLASH_CONTROLLER_SYM)/g; \
	 s/\$$[(]KERNEL_VERSION[)]/$(KERNEL_VERSION)/g; \
	 s/\$$[(]KERNEL_SITE[)]/$(subst /,\/,$(KERNEL_SITE))/g; \
	 s/\$$[(]KERNEL_BRANCH[)]/$(KERNEL_BRANCH)/g; \
	 s/\$$[(]KERNEL_HASH[)]/$(KERNEL_HASH)/g; \
	 s/\$$[(]UBOOT_BOARDNAME[)]/$(UBOOT_BOARDNAME)/g; \
	 s/\$$[(]UBOOT_DEFCONFIG[)]/$(UBOOT_DEFCONFIG)/g; \
	 s/\$$[(]UBOOT_CONFIG_FRAGMENT_FILES[)]/$(subst /,\/,$(UBOOT_CONFIG_FRAGMENT_FILES))/g; \
	 s/\$$[(]U_BOOT_ENV_TXT[)]/$(subst /,\/,$(U_BOOT_ENV_TXT))/g'

ORANGE := printf '\033[1;38;5;214m%s\033[0m\n'
TEAL := printf '\033[1;38;5;30m%s\033[0m\n'
RED := printf '\033[1;38;5;160m%s\033[0m\n'
GREEN := printf '\033[1;38;5;40m%s\033[0m\n'
YELLOW := printf '\033[1;38;5;226m%s\033[0m\n'

ALIGN_BLOCK := 65536

# mkfs.jffs2 must pack nodes in the erase block size the kernel's NOR driver
# reports, or every node crossing the boundary is discarded at mount
# ("Perhaps the file system was created with the wrong erase size?").
# The mainline SPI NOR stack reports the flash's uniform block size; the
# supported parts use 64 KiB blocks, and 4 KiB sectors are disabled in the
# 7.1 config because mkfs.jffs2 rejects erase blocks below 8 KiB. The Ingenic
# vendor trees report 32 KiB unless the config selects CONFIG_ERASE_SIZE_64K.
KERNEL_CONFIG_FILE := $(BR2_EXTERNAL)/board/ingenic/$(SOC_ARCH)/kernel/$(KERNEL_VERSION)/$(SOC_FAMILY).generic.config
JFFS2_ERASE_BLOCK := $(shell \
	if grep -Eq '^CONFIG_(ERASE_SIZE_64K|MTD_SPI_NOR)=y' "$(KERNEL_CONFIG_FILE)" 2>/dev/null; then echo 65536; \
	else echo 32768; fi)
export JFFS2_ERASE_BLOCK

# JFFS2 needs at least 5 erase blocks (4 for garbage collection, 1 for data)
ifeq ($(KERNEL_VERSION),7.4)
JFFS2_NOR_ERASE_BLOCK := 65536
else ifeq ($(KERNEL_VERSION),3.10.14)
ifneq ($(filter t10 t20 t21 t23 t30 t31,$(SOC_FAMILY)),)
JFFS2_NOR_ERASE_BLOCK := 65536
else
JFFS2_NOR_ERASE_BLOCK := 32768
endif
else
JFFS2_NOR_ERASE_BLOCK := 32768
endif
export JFFS2_NOR_ERASE_BLOCK

JFFS2_MIN_SIZE := $(shell echo $$((5 * $(JFFS2_NOR_ERASE_BLOCK))))

U_BOOT_GITHUB_URL := https://github.com/gtxaspec/u-boot-ingenic/releases/download/latest

U_BOOT_BIN = $(OUTPUT_DIR)/images/$(UBOOT_BIN_NAME)
GENERIC_U_BOOT_BIN = $(GENERIC_OUTPUT_DIR)/images/$(UBOOT_BIN_NAME)
U_BOOT_VERSION = $(patsubst "%",%,$(BR2_TARGET_UBOOT_VERSION))
U_BOOT_BUILD_DIR = $(OUTPUT_DIR)/build/uboot-$(U_BOOT_VERSION)

U_BOOT_ENV_TXT = $(OUTPUT_DIR)/uenv.txt
export U_BOOT_ENV_TXT

ifeq ($(SKIP_CAMERA_SELECTION),)
FLASH_SIZE_KB  := $(shell echo $$(($(FLASH_SIZE_MB) * 1024)))
FLASH_SIZE     := $(shell echo $$((($(FLASH_SIZE_KB) * 1024))))
FLASH_SIZE_HEX := $(shell printf '0x%x' $(FLASH_SIZE))

# fixed size partitions
# The 2026.07 U-Boot binary is ~257 KB and does not fit the 192 KB slot the
# 2013.07 tree is padded to. Modern U-Boot defaults to the 320 KB boot
# partition the master branch uses; a camera profile can pin a different
# size with U_BOOT_SIZE_KB (the trimmed T41NQ image uses 256 KB).
ifeq ($(THINGINO_UBOOT_VERSION_TAG),2013-07)
U_BOOT_SIZE_KB ?= 192
else
U_BOOT_SIZE_KB ?= 320
endif
UB_ENV_SIZE_KB := 64
BACKUP_SIZE_KB := 64

# rootfs MTD index -- must match the number of partitions before rootfs
# in the offset chain below (U_BOOT -> UB_ENV -> BACKUP -> KERNEL -> ROOTFS)
ROOTFS_MTD_NUM := 4

# U-Boot CONFIG_ENV_SIZE. mkenvimage must pad the env to exactly this size or
# U-Boot rejects it with a bad CRC on every fresh flash. The 2013.07 tree
# hardcodes 0x8000 in include/configs/isvp_common.h; the Kconfig-era trees take
# 0x10000 from configs/uboot/layout/{sfcnor,sfcnand}.config.
ifeq ($(THINGINO_UBOOT_VERSION_TAG),2013-07)
UB_ENV_SIZE := 0x8000
else
UB_ENV_SIZE := 0x10000
endif

UB_ENV_BIN := $(OUTPUT_DIR)/images/u-boot-env.bin
KERNEL_BIN := $(OUTPUT_DIR)/images/uImage
ROOTFS_BIN := $(OUTPUT_DIR)/images/rootfs.squashfs
DATA_BIN := $(OUTPUT_DIR)/images/data.jffs2

FIRMWARE_NAME_FULL = thingino-$(CAMERA).bin

FIRMWARE_BIN_FULL := $(OUTPUT_DIR)/images/$(FIRMWARE_NAME_FULL)
GENERIC_FIRMWARE_BIN_FULL := $(GENERIC_OUTPUT_DIR)/images/$(FIRMWARE_NAME_FULL)

# file sizes
U_BOOT_BIN_SIZE = $(shell stat -c%s $(U_BOOT_BIN))
UB_ENV_BIN_SIZE = $(shell stat -c%s $(UB_ENV_BIN))
KERNEL_BIN_SIZE = $(shell stat -c%s $(KERNEL_BIN))
ROOTFS_BIN_SIZE = $(shell stat -c%s $(ROOTFS_BIN))
DATA_BIN_SIZE = $(shell stat -c%s $(DATA_BIN))

FIRMWARE_BIN_FULL_SIZE = $(shell stat -c%s $(FIRMWARE_BIN_FULL))

U_BOOT_BIN_SIZE_ALIGNED = $(shell echo $$((($(U_BOOT_BIN_SIZE) + $(ALIGN_BLOCK) - 1) / $(ALIGN_BLOCK) * $(ALIGN_BLOCK))))
UB_ENV_BIN_SIZE_ALIGNED = $(shell echo $$((($(UB_ENV_BIN_SIZE) + $(ALIGN_BLOCK) - 1) / $(ALIGN_BLOCK) * $(ALIGN_BLOCK))))
KERNEL_BIN_SIZE_ALIGNED = $(shell echo $$((($(KERNEL_BIN_SIZE) + $(ALIGN_BLOCK) - 1) / $(ALIGN_BLOCK) * $(ALIGN_BLOCK))))
ROOTFS_BIN_SIZE_ALIGNED = $(shell echo $$((($(ROOTFS_BIN_SIZE) + $(ALIGN_BLOCK) - 1) / $(ALIGN_BLOCK) * $(ALIGN_BLOCK))))
DATA_BIN_SIZE_ALIGNED = $(shell echo $$((($(DATA_BIN_SIZE) + $(ALIGN_BLOCK) - 1) / $(ALIGN_BLOCK) * $(ALIGN_BLOCK))))

# fixed size partitions
U_BOOT_PARTITION_SIZE := $(shell echo $$(($(U_BOOT_SIZE_KB) * 1024)))
UB_ENV_PARTITION_SIZE := $(shell echo $$(($(UB_ENV_SIZE_KB) * 1024)))
BACKUP_PARTITION_SIZE := $(shell echo $$(($(BACKUP_SIZE_KB) * 1024)))
ifeq ($(KERNEL_VERSION),5.15.170)
# The t31 5.15 vendor kernel is small once the unused subsystems are off, so
# hand the slot back to the rootfs. Must match the kernel DT partitions in
# thingino-t31.dts.
KERNEL_PARTITION_SIZE := 2359296  # 2304KB (5.15 t31)
else ifeq ($(KERNEL_VERSION),7.3.11)
# The slimmed 7.x kernel fits the 2304KB slot once the optional subsystems
# are gated per camera. Must match the kernel DT partitions in
# thingino-t31.dts.
KERNEL_PARTITION_SIZE := 2359296  # 2304KB (7.x)
else
KERNEL_PARTITION_SIZE := 1769472  # 1728KB universal
endif

# Per-camera fixed sizes. The camera defconfig sets these in KB; the
# generic defaults above stay dynamic for every other camera.
ifneq ($(KERNEL_PARTITION_SIZE_KB),)
KERNEL_PARTITION_SIZE := $(shell echo $$(($(KERNEL_PARTITION_SIZE_KB) * 1024)))
endif

ifneq ($(ROOTFS_PARTITION_SIZE_KB),)
ROOTFS_PARTITION_SIZE = $(shell echo $$(($(ROOTFS_PARTITION_SIZE_KB) * 1024)))
else
ROOTFS_PARTITION_SIZE = $(ROOTFS_BIN_SIZE_ALIGNED)
endif

export U_BOOT_PARTITION_SIZE
export UB_ENV_PARTITION_SIZE
export BACKUP_PARTITION_SIZE
export KERNEL_PARTITION_SIZE
export ALIGN_BLOCK

# Partition sizes in KB for mtdparts
KERNEL_SIZE_KB  = $(shell echo $$(($(KERNEL_PARTITION_SIZE) / 1024)))
ROOTFS_SIZE_KB  = $(shell echo $$(($(ROOTFS_PARTITION_SIZE) / 1024)))
DATA_SIZE_KB  = $(shell echo $$(($(FLASH_SIZE_KB) - $(ROOTFS_OFFSET) / 1024 - $(ROOTFS_SIZE_KB))))

# dynamic partitions
DATA_PARTITION_SIZE = $(shell echo $$(($(FLASH_SIZE) - $(DATA_OFFSET))))
else
FLASH_SIZE_KB :=
FLASH_SIZE :=
FLASH_SIZE_HEX :=
U_BOOT_PARTITION_SIZE :=
UB_ENV_PARTITION_SIZE :=
BACKUP_PARTITION_SIZE :=
endif

# partition offsets
ifeq ($(SKIP_CAMERA_SELECTION),)
U_BOOT_OFFSET := 0
UB_ENV_OFFSET = $(shell echo $$(($(U_BOOT_OFFSET) + $(U_BOOT_PARTITION_SIZE))))
BACKUP_OFFSET = $(shell echo $$(($(UB_ENV_OFFSET) + $(UB_ENV_PARTITION_SIZE))))
KERNEL_OFFSET = $(shell echo $$(($(BACKUP_OFFSET) + $(BACKUP_PARTITION_SIZE))))
ROOTFS_OFFSET = $(shell echo $$(($(KERNEL_OFFSET) + $(KERNEL_PARTITION_SIZE))))
DATA_OFFSET = $(shell echo $$(($(ROOTFS_OFFSET) + $(ROOTFS_PARTITION_SIZE))))
else
U_BOOT_OFFSET :=
UB_ENV_OFFSET :=
BACKUP_OFFSET :=
KERNEL_OFFSET :=
ROOTFS_OFFSET :=
DATA_OFFSET :=
endif
export FLASH_SIZE_MB
export U_BOOT_SIZE_KB
export UB_ENV_SIZE_KB
export BACKUP_SIZE_KB
export KERNEL_SIZE_KB

# make command for buildroot
BR2_MAKE = $(MAKE) -C $(BUILDROOT_DIR) \
	BR2_EXTERNAL=$(BR2_EXTERNAL) \
	O=$(OUTPUT_DIR) \
	BR2_DL_DIR=$(BR2_DL_DIR)

define thingino_run_build
	@if [ -n "$(THINGINO_LOG_FILE)" ]; then \
		mkdir -p "$(THINGINO_LOG_DIR)"; \
		if [ ! -f "$(THINGINO_LOG_FILE)" ]; then \
			echo "Build log: $(THINGINO_LOG_FILE)"; \
		fi; \
		set -o pipefail; $(1) 2>&1 | tee -a "$(THINGINO_LOG_FILE)"; \
	else \
		$(1); \
	fi
endef

.PHONY: all bootstrap build build_fast build-info clean clean-nfs-debug cleanbuild \
	defconfig dev distclean fast help pack ram-build ram-dev ram-setup ram-setup-persist repack remove_bins \
	sdk toolchain update update-certs br-% \
	check-config force-config show-config-deps clean-config \
	tftpd-start tftpd-stop tftpd-restart tftpd-status tftpd-logs tftp-copy tftp-upload \
	backup-overlay user-dirs user-push \
	dfu scriba ota run setup-hooks show-vars \
	dl-pull dl-push dl-sync

# Run a binary under QEMU in the build sysroot.
# Usage: CAMERA=<camera> make run CMD="/bin/ffmpeg --help"  (binary with args)
#        CAMERA=<camera> make run /bin/ffmpeg               (binary only, no args)
CMD ?=
ifeq (run,$(firstword $(MAKECMDGOALS)))
  ifneq ($(CMD),)
    _RUN_CMD := $(CMD)
  else
    _RUN_CMD := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS))
    ifneq ($(_RUN_CMD),)
      $(eval $(_RUN_CMD):;@:)
    endif
  endif
endif

# Create user directory skeleton for common, per-camera, and per-device levels
USER_DIR_FILES := local.fragment local.mk local.uenv.txt thingino.user.json

define create_user_dir
	@mkdir -p $(1)/overlay $(1)/opt
	@$(foreach f,$(USER_DIR_FILES),test -f $(1)/$(f) || touch $(1)/$(f);)
endef


# --- Target fragments --------------------------------------------------

include $(BR2_EXTERNAL)/Makefile.targets
include $(BR2_EXTERNAL)/Makefile.ota
include $(BR2_EXTERNAL)/Makefile.utils
