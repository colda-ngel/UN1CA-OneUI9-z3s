#!/usr/bin/env bash
# VaultKeeper AIDL front-end for the Exynos 990.
#
# The Android 17 (S947B) system talks to VaultKeeper through the AIDL
# interface vendor.samsung.hardware.security.vaultkeeper.ISehVaultKeeper
# (libvkmanager.so, libvkjni.so, /system/bin/scs, the Bluetooth APEX). The y2s
# vendor only serves the HIDL 2.0 interface, so those clients could not reach
# it (missing Activated ID / original CSC, Bluetooth link errors).
#
# Only the S26+ AIDL service binary and its NDK interface library are taken.
# The service forwards every call through libvkmanager_vendor.so to the stock
# vaultkeeperd, TEEgris TA and /efs/vk; those stay the y2s ones, because the
# S26+ TA is built for a different TEE and the vault data must not change
# format. Checked against the y2s vendor: every VaultKeeperManager symbol the
# service imports is exported by the y2s libvkmanager_vendor.so, the vendor
# and system V1-ndk libraries carry the same interface hash, libbinder_ndk is
# LLNDK, and the VNDK 30 libbase/libutils/libbinder/libhidlbase provide the
# rest. The HIDL 2.0 service keeps running beside it.

SKIPUNZIP=1

VK_AIDL_SERVICE="bin/vendor.samsung.hardware.security.vaultkeeper-service"
VK_AIDL_NDK="lib64/vendor.samsung.hardware.security.vaultkeeper-V1-ndk.so"
VK_AIDL_RC="etc/init/vendor.samsung.hardware.security.vaultkeeper-service.rc"
VK_AIDL_VINTF="etc/vintf/manifest/vendor.samsung.hardware.security.vaultkeeper-manifest.xml"
VK_AIDL_INSTANCE="vendor.samsung.hardware.security.vaultkeeper.ISehVaultKeeper/default"

VK_DONOR=""
for CANDIDATE in \
        "$FW_DIR/$(cut -d "/" -f 1 -s <<< "$SOURCE_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$SOURCE_FIRMWARE")" \
        "$FW_DIR/SM-S947B_EUX"; do
    if [ -f "$CANDIDATE/vendor/$VK_AIDL_SERVICE" ] && [ -f "$CANDIDATE/vendor/$VK_AIDL_NDK" ]; then
        VK_DONOR="$CANDIDATE"
        break
    fi
done
if [ ! "$VK_DONOR" ]; then
    ABORT "No VaultKeeper AIDL donor (vendor/$VK_AIDL_SERVICE) was found"
    return 1
fi

# The front-end only works over the stock backend it was checked against.
for VK_FILE in \
        "bin/vaultkeeperd" \
        "bin/vendor.samsung.hardware.security.vaultkeeper@2.0-service" \
        "lib64/libvkmanager_vendor.so" \
        "etc/init/vaultkeeper_common.rc"; do
    if [ ! -f "$WORK_DIR/vendor/$VK_FILE" ]; then
        ABORT "Stock VaultKeeper backend file is missing: /vendor/$VK_FILE"
        return 1
    fi
done
VK_MISSING_SYMBOLS="$(LC_ALL=C comm -23 \
    <(nm -D --undefined-only "$VK_DONOR/vendor/$VK_AIDL_SERVICE" | awk '{print $NF}' | grep VaultKeeperManager | LC_ALL=C sort -u) \
    <(nm -D --defined-only "$WORK_DIR/vendor/lib64/libvkmanager_vendor.so" | awk '{print $NF}' | LC_ALL=C sort -u))"
if [ "$VK_MISSING_SYMBOLS" ]; then
    ABORT "The target libvkmanager_vendor.so lacks symbols the AIDL service needs: $VK_MISSING_SYMBOLS"
    return 1
fi

LOG "- Adding the VaultKeeper AIDL front-end from ${VK_DONOR#$FW_DIR/}"
# Same exec label as the stock HIDL service: it runs in the vaultkeeperd
# domain, which already reaches /dev/socket/vaultkeeper and is binder-callable
# by system_server, scs, bluetooth, rild and ssud.
ADD_TO_WORK_DIR "$VK_DONOR" "vendor" "$VK_AIDL_SERVICE" \
    0 2000 755 "u:object_r:vaultkeeperd_exec:s0" || return 1
ADD_TO_WORK_DIR "$VK_DONOR" "vendor" "$VK_AIDL_NDK" \
    0 0 644 "u:object_r:vendor_file:s0" || return 1
# The S26+ NDK interface library references std::__1::__libcpp_verbose_abort,
# which the VNDK 30 libc++ in the y2s vendor namespace lacks, so it would fail
# to load. libcomposer3_cxxshim.so (graphics_aidl) exports exactly that symbol
# as a trap, the same terminal behavior libc++ has there.
if nm -D --undefined-only "$WORK_DIR/vendor/$VK_AIDL_NDK" | grep -q " _ZNSt3__122__libcpp_verbose_abortEPKcz$"; then
    if [ ! -f "$WORK_DIR/vendor/lib64/libcomposer3_cxxshim.so" ] || \
            ! nm -D --defined-only "$WORK_DIR/vendor/lib64/libcomposer3_cxxshim.so" \
            | grep -q " _ZNSt3__122__libcpp_verbose_abortEPKcz$"; then
        ABORT "vendor/lib64/libcomposer3_cxxshim.so (graphics_aidl) is required by the VaultKeeper AIDL library"
        return 1
    fi
    if ! patchelf --print-needed "$WORK_DIR/vendor/$VK_AIDL_NDK" | grep -qx "libcomposer3_cxxshim.so"; then
        patchelf --add-needed "libcomposer3_cxxshim.so" "$WORK_DIR/vendor/$VK_AIDL_NDK" || return 1
    fi
fi

# Lower ARMv8.3 retaa/retab -> ret and ARMv8.4 ldapur/stlur -> ldur/stur for
# Exynos 990 (ARMv8.2-A) after patchelf (which may shift ELF offsets).
VK_OBJDUMP="$(command -v llvm-objdump || command -v aarch64-linux-gnu-objdump || true)"
if [ -n "$VK_OBJDUMP" ]; then
    VK_COMPAT_RESULT="$(python3 - "$VK_OBJDUMP" "$WORK_DIR/vendor/$VK_AIDL_SERVICE" "$WORK_DIR/vendor/$VK_AIDL_NDK" << 'PYEOF'
import re, struct, subprocess, sys

objdump = sys.argv[1]
libs = sys.argv[2:]
bad_insns = re.compile(r'\b(ldapur[bhsw]\w*|stlur[bhsw]\w*|ldraa|ldrab|pacga|autia\w*|autib\w*|pacia\w*|pacib\w*|braa\w*|brab\w*|blraa\w*|blrab\w*)\b')
patch_insns = re.compile(r'^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(retaa|retab|ldapur|stlur)\b', re.I)
verify_bad = re.compile(r'\b(retaa|retab|ldapur\w*|stlur\w*)\b', re.I)

for lib in libs:
    dis = subprocess.check_output([objdump, "-d", lib], text=True, stderr=subprocess.DEVNULL)
    out_segs = subprocess.check_output(["readelf", "-l", "-W", lib], text=True, stderr=subprocess.DEVNULL)
    segs = []
    for sline in out_segs.splitlines():
        sp = sline.split()
        if len(sp) >= 6 and sp[0] == "LOAD":
            segs.append((int(sp[1], 16), int(sp[2], 16), int(sp[4], 16)))

    def vaddr_to_off(va):
        for foff, virt, fsz in segs:
            if virt <= va < virt + fsz:
                return foff + (va - virt)
        return None

    patches = []
    for line in dis.splitlines():
        m = patch_insns.match(line)
        if m:
            vaddr = int(m.group(1), 16)
            mnem = m.group(3).lower()
            off = vaddr_to_off(vaddr)
            if off is None:
                print(f"FAIL:cannot map vaddr 0x{vaddr:x} in {lib}")
                sys.exit(0)
            patches.append((off, mnem, line.strip()))
            continue
        low = line.lower()
        if "\t" in low:
            if re.search(r'\b(paciasp|autiasp|pacibsp|autibsp|bti)\b', low):
                continue
            mb = bad_insns.search(low)
            if mb:
                print(f"FAIL:unsupported ARMv8.3+ instruction '{mb.group(1)}' in {lib}: {line.strip()}")
                sys.exit(0)
    if patches:
        data = bytearray(open(lib, "rb").read())
        n_ret = 0
        n_mem = 0
        for off, mnem, raw_line in patches:
            if mnem in ("retaa", "retab"):
                struct.pack_into("<I", data, off, 0xD65F03C0)
                n_ret += 1
            elif mnem == "ldapur":
                insn = struct.unpack_from("<I", data, off)[0]
                if (insn & 0xFFE00C00) == 0xD9400000:
                    struct.pack_into("<I", data, off, (insn & 0x001FF3FF) | 0xF8400000)
                elif (insn & 0xFFE00C00) == 0x99400000:
                    struct.pack_into("<I", data, off, (insn & 0x001FF3FF) | 0xB8400000)
                else:
                    print(f"FAIL:unsupported ldapur encoding 0x{insn:08x} in {lib}: {raw_line}")
                    sys.exit(0)
                n_mem += 1
            elif mnem == "stlur":
                insn = struct.unpack_from("<I", data, off)[0]
                if (insn & 0xFFE00C00) == 0xD9000000:
                    struct.pack_into("<I", data, off, (insn & 0x001FF3FF) | 0xF8000000)
                elif (insn & 0xFFE00C00) == 0x99000000:
                    struct.pack_into("<I", data, off, (insn & 0x001FF3FF) | 0xB8000000)
                else:
                    print(f"FAIL:unsupported stlur encoding 0x{insn:08x} in {lib}: {raw_line}")
                    sys.exit(0)
                n_mem += 1
        open(lib, "wb").write(data)
        check_dis = subprocess.check_output([objdump, "-d", lib], text=True, stderr=subprocess.DEVNULL)
        for cline in check_dis.splitlines():
            if "\t" in cline and verify_bad.search(cline):
                print(f"FAIL:unpatched instruction remains in {lib}: {cline.strip()}")
                sys.exit(0)
        print(f"PATCHED:{lib}:ret={n_ret},ldapur_stlur={n_mem}")
print("OK")
PYEOF
)"
    while IFS= read -r VK_LINE; do
        case "$VK_LINE" in
            PATCHED:*)
                LOG "- Lowered ARMv8.3/8.4 -> ARMv8.2-A in ${VK_LINE#PATCHED:}"
                ;;
            FAIL:*)
                ABORT "VaultKeeper AIDL ARMv8.2 lowering failed: ${VK_LINE#FAIL:}"
                return 1
                ;;
        esac
    done <<< "$VK_COMPAT_RESULT"
fi
unset VK_OBJDUMP VK_COMPAT_RESULT VK_LINE

ADD_TO_WORK_DIR "$MODPATH" "vendor" "$VK_AIDL_RC" \
    0 0 644 "u:object_r:vendor_configs_file:s0" || return 1
ADD_TO_WORK_DIR "$MODPATH" "vendor" "$VK_AIDL_VINTF" \
    0 0 644 "u:object_r:vendor_configs_file:s0" || return 1

# On-device contexts (restorecon and servicemanager lookups).
VENDOR_FILE_CONTEXTS="$WORK_DIR/vendor/etc/selinux/vendor_file_contexts"
VENDOR_SERVICE_CONTEXTS="$WORK_DIR/vendor/etc/selinux/vendor_service_contexts"
VENDOR_SEPOLICY="$WORK_DIR/vendor/etc/selinux/vendor_sepolicy.cil"

VK_FILE_CONTEXT='/vendor/bin/vendor\.samsung\.hardware\.security\.vaultkeeper-service      u:object_r:vaultkeeperd_exec:s0'
grep -qF 'vaultkeeper-service ' "$VENDOR_FILE_CONTEXTS" 2> /dev/null || \
    grep -qF 'vaultkeeper-service	' "$VENDOR_FILE_CONTEXTS" 2> /dev/null || \
    printf '%s\n' "$VK_FILE_CONTEXT" >> "$VENDOR_FILE_CONTEXTS"

touch "$VENDOR_SERVICE_CONTEXTS"
if ! grep -qF "$VK_AIDL_INSTANCE" "$VENDOR_SERVICE_CONTEXTS"; then
    printf '%s u:object_r:hal_vaultkeeper_service:s0\n' "$VK_AIDL_INSTANCE" >> "$VENDOR_SERVICE_CONTEXTS"
fi

# hal_vaultkeeper_service exists only in the S26+ vendor policy. Platform
# types are named with the vendor's 30.0 mapping suffix. The clients are the
# domains the y2s policy already lets call vaultkeeperd over hwbinder.
VK_SEPOLICY_RULES=(
    "(type hal_vaultkeeper_service)"
    "(roletype object_r hal_vaultkeeper_service)"
    "(typeattributeset service_manager_type (hal_vaultkeeper_service))"
    "(allow vaultkeeperd binder_device_30_0 (chr_file (ioctl read write getattr lock append map open watch watch_reads)))"
    "(allow vaultkeeperd servicemanager_30_0 (binder (call transfer)))"
    "(allow servicemanager_30_0 vaultkeeperd (binder (call transfer)))"
    "(allow servicemanager_30_0 vaultkeeperd (dir (search)))"
    "(allow servicemanager_30_0 vaultkeeperd (file (read open)))"
    "(allow servicemanager_30_0 vaultkeeperd (process (getattr)))"
    "(allow vaultkeeperd hal_vaultkeeper_service (service_manager (add find)))"
)
for VK_CLIENT in system_server_30_0 scs_30_0 bluetooth_30_0 rild ssud_30_0 emservice hal_drk_default; do
    if grep -qF "(allow $VK_CLIENT vaultkeeperd (binder (call" "$VENDOR_SEPOLICY"; then
        VK_SEPOLICY_RULES+=("(allow $VK_CLIENT hal_vaultkeeper_service (service_manager (find)))")
    fi
done
for VK_RULE in "${VK_SEPOLICY_RULES[@]}"; do
    grep -qxF "$VK_RULE" "$VENDOR_SEPOLICY" || printf '%s\n' "$VK_RULE" >> "$VENDOR_SEPOLICY"
done

unset VK_AIDL_SERVICE VK_AIDL_NDK VK_AIDL_RC VK_AIDL_VINTF VK_AIDL_INSTANCE VK_DONOR \
    CANDIDATE VK_FILE VK_MISSING_SYMBOLS VK_FILE_CONTEXT VK_SEPOLICY_RULES VK_CLIENT \
    VK_RULE VENDOR_FILE_CONTEXTS VENDOR_SERVICE_CONTEXTS VENDOR_SEPOLICY
