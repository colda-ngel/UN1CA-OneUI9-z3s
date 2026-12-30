# Copyright (c) 2026
# SPDX-License-Identifier: GPL-3.0-or-later

# c2s (Galaxy Note20 Ultra Exynos) device-specific debloat list
# Removes optional user-installable apps (along with Samsung Internet skipped in
# unica/mods/preload/customize.sh) so dynamic partitions fit cleanly inside the
# stock c2s super group_basic (10,271,850,496 bytes).
PRODUCT_DEBLOAT+="
app/Duo
app/Gmail2
app/Maps
"

# iNTC is not shipped on Exynos 990 stock firmware; S947B's app polls
# IPC_MISC_CP_METRIC every 3s which Exynos 990 RIL rejects with error 6,
# waking the modem PCIe link while idle.
SYSTEM_DEBLOAT+="
system/etc/permissions/privapp-permissions-com.sec.intc.xml
system/priv-app/iNTC
"
