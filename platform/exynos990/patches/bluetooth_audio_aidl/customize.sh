#!/usr/bin/env bash

SKIPUNZIP=1

# The Android 17 Bluetooth apex first asks for the AIDL provider factory. The
# old y2s vendor only advertises Samsung's HIDL provider, so the apex falls
# back to the legacy audio.primary path and can leave SBC in a permanently
# suspended session. Take only the generic AIDL audio provider from the source
# S26+ vendor. Do not import its Qualcomm HCI service, firmware, or Bluetooth
# transport implementation: y2s keeps its Broadcom HIDL HCI.
SOURCE_CANDIDATES=()
if [ "$SOURCE_FIRMWARE" ]; then
    SOURCE_MODEL="$(cut -d "/" -f 1 <<< "$SOURCE_FIRMWARE")"
    SOURCE_CSC="$(cut -d "/" -f 2 <<< "$SOURCE_FIRMWARE")"
    if [ "$SOURCE_MODEL" ] && [ "$SOURCE_CSC" ]; then
        SOURCE_CANDIDATES+=("$FW_DIR/${SOURCE_MODEL}_${SOURCE_CSC}")
    fi
fi
SOURCE_CANDIDATES+=("$FW_DIR/SM-S947B_EUX")

DONOR=""
for CANDIDATE in "${SOURCE_CANDIDATES[@]}"; do
    [ -d "$CANDIDATE" ] || continue
    if [ -f "$CANDIDATE/vendor/lib64/android.hardware.bluetooth.audio-impl.so" ] && \
       [ -f "$CANDIDATE/vendor/lib64/android.hardware.bluetooth.audio-V5-ndk.so" ] && \
       [ -f "$CANDIDATE/vendor/lib64/libbluetooth_audio_session_aidl.so" ] && \
       [ -f "$CANDIDATE/vendor/etc/vintf/manifest/bluetooth_audio.xml" ]; then
        DONOR="$CANDIDATE"
        break
    fi
done

if [ ! "$DONOR" ]; then
    ABORT "No Android 17 Bluetooth Audio AIDL donor with a complete provider closure was found"
    return 1
fi

LOG "- Importing generic Bluetooth Audio AIDL provider from ${DONOR#$FW_DIR/}"

# These are the provider and its private ABI closure. The two existing
# Samsung HIDL audio interface libraries are retained because
# libbluetooth_audio_session_aidl.so bridges the AIDL session to them.
AIDL_AUDIO_LIBS=(
    "android.hardware.bluetooth.audio-impl.so"
    "android.hardware.bluetooth.audio-V5-ndk.so"
    "libbluetooth_audio_session_aidl.so"
    "android.hardware.audio.common-V4-ndk.so"
    "android.media.audio.common.types-V4-ndk.so"
    "android.hardware.common.fmq-V1-ndk.so"
    "libflatbuffers-cpp.so"
    "libaconfig_storage_read_api_cc.so"
    "server_configurable_flags.so"
)

for LIB in "${AIDL_AUDIO_LIBS[@]}"; do
    [ -f "$DONOR/vendor/lib64/$LIB" ] || {
        ABORT "Bluetooth Audio AIDL dependency is missing from donor: vendor/lib64/$LIB"
        return 1
    }
    ADD_TO_WORK_DIR "$DONOR" "vendor" "lib64/$LIB" \
        0 0 644 "u:object_r:vendor_file:s0" || return 1
done

# The session bridge links against these HIDL interface libraries. Keep the
# target copies when present; import them only for a target whose vendor did
# not already contain the exact SONAMEs.
for LIB in \
    "android.hardware.bluetooth.audio@2.0.so" \
    "android.hardware.bluetooth.audio@2.1.so"; do
    if [ ! -f "$WORK_DIR/vendor/lib64/$LIB" ]; then
        [ -f "$DONOR/vendor/lib64/$LIB" ] || {
            ABORT "Bluetooth Audio HIDL compatibility dependency is missing: vendor/lib64/$LIB"
            return 1
        }
        ADD_TO_WORK_DIR "$DONOR" "vendor" "lib64/$LIB" \
            0 0 644 "u:object_r:vendor_file:s0" || return 1
    fi
done

ADD_TO_WORK_DIR "$MODPATH" "vendor" \
    "etc/vintf/manifest/bluetooth_audio.xml" \
    0 0 644 "u:object_r:vendor_configs_file:s0" || return 1
ADD_TO_WORK_DIR "$MODPATH" "vendor" \
    "etc/bluetooth_audio_policy_configuration.xml" \
    0 0 644 "u:object_r:vendor_configs_file:s0" || return 1

# Audit imported Android 17 vendor binaries for Exynos 990 (ARMv8.2-A, VNDK 30):
# 1) Add libcomposer3_cxxshim.so if __libcpp_verbose_abort is undefined.
# 2) Lower ARMv8.3 retaa/retab -> ret and ARMv8.4 ldapur/stlur -> ldur/stur.
# 3) Roll back cleanly to HIDL 2.0/2.1 + software A2DP if unsupported ARMv8.3+/8.4+
#    or missing VNDK 30 dependencies remain.
BT_AUDIT_LIBS=()
for LIB in "${AIDL_AUDIO_LIBS[@]}" \
    "android.hardware.bluetooth.audio@2.0.so" \
    "android.hardware.bluetooth.audio@2.1.so"; do
    BT_AUDIT_LIBS+=("$WORK_DIR/vendor/lib64/$LIB")
done
BT_CXX_SHIM="$WORK_DIR/vendor/lib64/libcomposer3_cxxshim.so"
BT_ROLLBACK=false
BT_ROLLBACK_REASON=""

if command -v readelf >/dev/null 2>&1 && command -v patchelf >/dev/null 2>&1; then
    for LIB_PATH in "${BT_AUDIT_LIBS[@]}"; do
        [ -f "$LIB_PATH" ] || continue
        if readelf --dyn-syms -W "$LIB_PATH" 2>/dev/null | grep -q ' UND .*_ZNSt3__122__libcpp_verbose_abortEPKcz'; then
            if [ -f "$BT_CXX_SHIM" ] && nm -D --defined-only "$BT_CXX_SHIM" 2>/dev/null | grep -q '_ZNSt3__122__libcpp_verbose_abortEPKcz'; then
                if ! patchelf --print-needed "$LIB_PATH" 2>/dev/null | grep -qx "libcomposer3_cxxshim.so"; then
                    LOG "- Adding libcomposer3_cxxshim.so dependency to $(basename "$LIB_PATH")"
                    patchelf --add-needed "libcomposer3_cxxshim.so" "$LIB_PATH" || {
                        BT_ROLLBACK=true
                        BT_ROLLBACK_REASON="patchelf failed on $(basename "$LIB_PATH")"
                        break
                    }
                fi
            else
                BT_ROLLBACK=true
                BT_ROLLBACK_REASON="$(basename "$LIB_PATH") requires __libcpp_verbose_abort but libcomposer3_cxxshim.so is missing"
                break
            fi
        fi
    done
fi

if ! $BT_ROLLBACK; then
    BT_OBJDUMP="$(command -v llvm-objdump || command -v aarch64-linux-gnu-objdump || true)"
    if [ -n "$BT_OBJDUMP" ]; then
        BT_COMPAT_RESULT="$(python3 - "$BT_OBJDUMP" "${BT_AUDIT_LIBS[@]}" << 'PYEOF'
import re, struct, subprocess, sys

objdump = sys.argv[1]
libs = sys.argv[2:]
bad_insns = re.compile(r'\b(ldapur[bhsw]\w*|stlur[bhsw]\w*|ldraa|ldrab|pacga|autia\w*|autib\w*|pacia\w*|pacib\w*|braa\w*|brab\w*|blraa\w*|blrab\w*)\b')
patch_insns = re.compile(r'^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(retaa|retab|ldapur|stlur)\b', re.I)
verify_bad = re.compile(r'\b(retaa|retab|ldapur\w*|stlur\w*)\b', re.I)

def get_file_offset(elf_path, vaddr):
    out = subprocess.check_output(["readelf", "-l", "-W", elf_path], text=True, stderr=subprocess.DEVNULL)
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 6 and parts[0] == "LOAD":
            offset = int(parts[1], 16)
            virt = int(parts[2], 16)
            filesz = int(parts[4], 16)
            if virt <= vaddr < virt + filesz:
                return offset + (vaddr - virt)
    return None

for lib in libs:
    dis = subprocess.check_output([objdump, "-d", lib], text=True, stderr=subprocess.DEVNULL)
    patches = []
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
            # skip paciasp/autiasp/bti hint instructions which execute as NOP on ARMv8.2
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
        while IFS= read -r LINE; do
            case "$LINE" in
                PATCHED:*)
                    LOG "- Lowered ARMv8.3/8.4 -> ARMv8.2-A in ${LINE#PATCHED:}"
                    ;;
                FAIL:*)
                    BT_ROLLBACK=true
                    BT_ROLLBACK_REASON="${LINE#FAIL:}"
                    ;;
            esac
        done <<< "$BT_COMPAT_RESULT"
    fi
fi

# Verify DT_NEEDED closure against vendor/lib64, system/lib64 (public/vndk), and libcomposer3_cxxshim.so
if ! $BT_ROLLBACK && command -v patchelf >/dev/null 2>&1; then
    for LIB_PATH in "${BT_AUDIT_LIBS[@]}"; do
        [ -f "$LIB_PATH" ] || continue
        while IFS= read -r NEEDED; do
            [ -n "$NEEDED" ] || continue
            case "$NEEDED" in
                libc.so|libm.so|libdl.so|liblog.so|libbinder_ndk.so|libutils.so|libcutils.so|libbase.so|libc++.so|libvndksupport.so|libhidlbase.so|libfmq.so|libxml2.so|android.hardware.bluetooth.audio@*.so)
                    continue
                    ;;
            esac
            if [ ! -f "$WORK_DIR/vendor/lib64/$NEEDED" ]; then
                BT_ROLLBACK=true
                BT_ROLLBACK_REASON="$(basename "$LIB_PATH") needs missing vendor library: $NEEDED"
                break 2
            fi
        done < <(patchelf --print-needed "$LIB_PATH" 2>/dev/null)
    done
fi

if $BT_ROLLBACK; then
    LOGW "! Rolling back Bluetooth Audio AIDL provider ($BT_ROLLBACK_REASON)"
    LOGW "! Bluetooth will use the target HIDL 2.0/2.1 path with software A2DP"
    for LIB in "${AIDL_AUDIO_LIBS[@]}"; do
        DELETE_FROM_WORK_DIR "vendor" "lib64/$LIB"
    done
    DELETE_FROM_WORK_DIR "vendor" "etc/vintf/manifest/bluetooth_audio.xml"
    DELETE_FROM_WORK_DIR "vendor" "etc/bluetooth_audio_policy_configuration.xml"
else
    LOG "- Verified Bluetooth Audio AIDL provider compatibility for Exynos 990"
fi

# The software SBC path (persist.bluetooth.a2dp_offload.disabled) is set by
# the miscs module; the provider still exposes offload capabilities for a
# later per-codec test.

unset SOURCE_CANDIDATES SOURCE_MODEL SOURCE_CSC CANDIDATE DONOR LIB AIDL_AUDIO_LIBS \
    BT_AUDIT_LIBS BT_CXX_SHIM BT_ROLLBACK BT_ROLLBACK_REASON LIB_PATH BT_OBJDUMP \
    BT_COMPAT_RESULT LINE NEEDED
