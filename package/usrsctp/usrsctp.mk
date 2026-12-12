USRSCTP_VERSION = 0.9.5.0
USRSCTP_SITE = $(call github,sctplab,usrsctp,$(USRSCTP_VERSION))
USRSCTP_LICENSE = BSD-3-Clause
USRSCTP_LICENSE_FILES = LICENSE.md
USRSCTP_INSTALL_STAGING = YES
# usrsctp defaults sctp_werror=ON, and 0.9.5.0 has set-but-unused variables
# that gcc 16 warns about by default. The library is not ours to fix, and
# -Werror on foreign code only turns a toolchain bump into a build break.
# Warnings stay visible; they just stop being fatal.
USRSCTP_CONF_OPTS = -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -Dsctp_werror=OFF

$(eval $(cmake-package))
