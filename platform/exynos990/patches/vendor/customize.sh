LOG_STEP_IN "- Updating Vibrator/RIL/Face/WPA HALs"

# All Exynos 990 targets, including the S20+ y2s/y2slte variants, use the
# tested P3S AIDL vibrator payload. The experimental r11s vibrator HAL was
# removed because its V2 platform dependency was incomplete for this base.
VIBRATOR_DONOR="p3sxxx"
VIBRATOR_IMPL="lib64/vendor.samsung.hardware.vibrator-V3-ndk_platform.so"
VIBRATOR_CORE="lib64/android.hardware.vibrator-V1-ndk_platform.so"

# Delete hermes to get rid of weaver encryption blobs
BLOBS_LIST="
bin/hw/vendor.samsung.hardware.vibrator@2.2-service
etc/init/vendor.samsung.hardware.vibrator@2.2-service.rc
lib64/vendor.samsung.hardware.vibrator@2.0.so
lib64/vendor.samsung.hardware.vibrator@2.1.so
lib64/vendor.samsung.hardware.vibrator@2.2.so
bin/hw/vendor.samsung.hardware.vibrator-service
etc/init/vendor.samsung.hardware.vibrator-default.rc
etc/vintf/manifest/vendor.samsung.hardware.vibrator-default.xml
lib64/android.hardware.vibrator-V1-ndk_platform.so
lib64/vendor.samsung.hardware.vibrator-V3-ndk_platform.so
bin/hw/vendor.samsung.hardware.biometrics.face@2.0-service
etc/init/vendor.samsung.hardware.biometrics.face@2.0-service.rc
bin/hermesd
etc/init/hermesd.rc
lib/liboemcrypto.so
"
for blob in $BLOBS_LIST
do
    DELETE_FROM_WORK_DIR "vendor" "$blob"
done

ADD_TO_WORK_DIR "p3sxxx" "vendor" "bin/hw/vendor.samsung.hardware.biometrics.face@3.0-service" \
    0 2000 755 "u:object_r:hal_face_default_exec:s0"
SET_METADATA "vendor" "bin/hw/vendor.samsung.hardware.biometrics.face@3.0-service" \
    0 2000 755 "u:object_r:hal_face_default_exec:s0"
VENDOR_FILE_CONTEXTS="$WORK_DIR/vendor/etc/selinux/vendor_file_contexts"
if [ -f "$VENDOR_FILE_CONTEXTS" ]; then
    grep -q -F 'biometrics\.face@3\.0-service' "$VENDOR_FILE_CONTEXTS" || \
        echo '/(vendor|system/vendor)/bin/hw/vendor\.samsung\.hardware\.biometrics\.face@3\.0-service u:object_r:hal_face_default_exec:s0' \
            >> "$VENDOR_FILE_CONTEXTS"
fi
# Fix SIGSEGV (PC = 0x0) when sehAuthenticateWithPreivew calls past the 296-byte
# Exynos 990 libFaceService.so vtable (offset #280 -> #96 IFaceService::authenticate).
HEX_PATCH "$WORK_DIR/vendor/bin/hw/vendor.samsung.hardware.biometrics.face@3.0-service" \
    "e91740b905030012e3630091088d40f9" \
    "e91740b905030012e3630091083140f9" || true
# Under Camera3 AIDL mode, force ExynosConfigFactory::isSupport2PD() to return 0
# so libFaceService.so uses single-stream secureRGBConfig instead of legacy 2PD.
if [[ "${EXYNOS990_CAMERA_AIDL:-1}" == "1" ]] && [ -f "$WORK_DIR/vendor/lib64/libsecfr_model.so" ]; then
    python3 - "$WORK_DIR/vendor/lib64/libsecfr_model.so" <<'PY' || ABORT "Failed to patch libsecfr_model.so"
import re, struct, subprocess, sys
path = sys.argv[1]
syms = subprocess.check_output(["nm", "-D", "--defined-only", path], text=True)
m = re.search(r"^([0-9a-fA-F]+)\s+T\s+_ZN7android19ExynosConfigFactory12isSupport2PDEB?v$", syms, re.M)
if not m:
    m = re.search(r"^([0-9a-fA-F]+)\s+T\s+.*ExynosConfigFactory.*isSupport2PD.*", syms, re.M)
if m:
    vaddr = int(m.group(1), 16)
    with open(path, "rb") as f:
        buf = bytearray(f.read())
    e_phoff = struct.unpack_from("<Q", buf, 32)[0]
    e_phentsize, e_phnum = struct.unpack_from("<HH", buf, 54)
    foff = None
    for i in range(e_phnum):
        p_type, _, p_offset, p_vaddr, _, p_filesz, _, _ = struct.unpack_from("<IIQQQQQQ", buf, e_phoff + i * e_phentsize)
        if p_type == 1 and p_vaddr <= vaddr < p_vaddr + p_filesz:
            foff = p_offset + (vaddr - p_vaddr)
            break
    if foff is not None and bytes(buf[foff:foff+8]) != bytes.fromhex("00008052c0035fd6"):
        buf[foff:foff+8] = bytes.fromhex("00008052c0035fd6")
        with open(path, "wb") as f:
            f.write(buf)
PY
fi
ADD_TO_WORK_DIR "$VIBRATOR_DONOR" "vendor" \
    "bin/hw/vendor.samsung.hardware.vibrator-service" \
    0 2000 755 "u:object_r:hal_vibrator_default_exec:s0"
# Keep the existing non-audio p3s HAL support explicit.  Do not copy the
# whole directory: p3sxxx also contains the experimental audio @6.0 blobs,
# which are handled later by platform/exynos990/patches/p3s_audio_hal.
P3S_VENDOR_LIBS="
lib64/android.hardware.light-V1-ndk_platform.so
lib64/vendor.samsung.hardware.light-V1-ndk_platform.so
lib64/vendor.samsung.hardware.biometrics.face@2.0.so
lib64/vendor.samsung.hardware.biometrics.face@3.0.so
lib64/uwb_uci.hal.so
"
for blob in $P3S_VENDOR_LIBS; do
    ADD_TO_WORK_DIR "p3sxxx" "vendor" "$blob" \
        0 0 644 "u:object_r:vendor_file:s0"
done
ADD_TO_WORK_DIR "$VIBRATOR_DONOR" "vendor" "etc/init"
ADD_TO_WORK_DIR "$VIBRATOR_DONOR" "vendor" \
    "etc/vintf/manifest/vendor.samsung.hardware.vibrator-default.xml" \
    0 0 644 "u:object_r:vendor_configs_file:s0"

ADD_TO_WORK_DIR "$VIBRATOR_DONOR" "vendor" "$VIBRATOR_CORE" \
    0 0 644 "u:object_r:vendor_file:s0"
ADD_TO_WORK_DIR "$VIBRATOR_DONOR" "vendor" "$VIBRATOR_IMPL" \
    0 0 644 "u:object_r:vendor_file:s0"

# WPA Supplicant HAL
if [[ "$TARGET_CODENAME" != "r8s" ]]; then
    ADD_TO_WORK_DIR "p3sxxx" "vendor" "bin/hw/wpa_supplicant"
fi

# Light HAL
if [[ "$TARGET_CODENAME" != "r8s" ]]; then
    ADD_TO_WORK_DIR "p3sxxx" "vendor" "bin/hw/vendor.samsung.hardware.light-service"
    ADD_TO_WORK_DIR "p3sxxx" "vendor" "lib64/android.hardware.light-V1-ndk_platform.so"
    ADD_TO_WORK_DIR "p3sxxx" "vendor" "lib64/vendor.samsung.hardware.light-V1-ndk_platform.so"
else
    ADD_TO_WORK_DIR "a73xqxx" "vendor" "bin/hw/vendor.samsung.hardware.light-service"
    ADD_TO_WORK_DIR "a73xqxx" "vendor" "lib64/android.hardware.light-V1-ndk_platform.so"
    ADD_TO_WORK_DIR "a73xqxx" "vendor" "lib64/vendor.samsung.hardware.light-V1-ndk_platform.so"
fi

# Force software decoding for AVC/VP8/VP9 to prevent Exynos 990 YUV stride chroma shifts in WebRTC calls
for CODEC_XML in "$WORK_DIR/vendor/etc/media_codecs.xml" \
                 "$WORK_DIR/vendor/etc/media_codecs_performance.xml" \
                 "$WORK_DIR/vendor/etc/media_codecs_c2.xml"; do
    [ -f "$CODEC_XML" ] || continue
    sed -i -E \
        -e '/<MediaCodec name="(OMX\.Exynos|c2\.exynos)\.(avc|vp8|vp9)\.decoder"/,/<\/MediaCodec>/d' \
        "$CODEC_XML"
done
unset CODEC_XML

LOG_STEP_OUT
unset BLOBS_LIST P3S_VENDOR_LIBS VIBRATOR_DONOR VIBRATOR_IMPL VIBRATOR_CORE blob
