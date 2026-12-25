# Copyright (c) 2026
# SPDX-License-Identifier: GPL-3.0-or-later

# z3s (Galaxy S20 Ultra 5G) device-specific debloat list
# Trims optional user-installable Google apps so total dynamic partition size
# (~9.23 GB) fits within stock z3s super group_basic (9,432,989,696 bytes).
PRODUCT_DEBLOAT+="
app/Duo
app/Gmail2
app/Maps
"
