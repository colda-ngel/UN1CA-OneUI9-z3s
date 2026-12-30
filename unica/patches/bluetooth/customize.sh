SOURCE_FIRMWARE_PATH="$(cut -d "/" -f 1 -s <<< "$SOURCE_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$SOURCE_FIRMWARE")"

if [[ "$(sha1sum "$WORK_DIR/system/system/apex/com.android.bt.apex" | cut -d " " -f 1)" != \
        "$(sha1sum "$FW_DIR/$SOURCE_FIRMWARE_PATH/system/system/apex/com.android.bt.apex" | cut -d " " -f 1)" ]]; then
    LOG "\033[0;33m! Nothing to do\033[0m"
    unset SOURCE_FIRMWARE_PATH
    return 0
fi

# [
BUILD_APK_IN_APEX()
{
    local INPUT_FILE="$1"
    local OUTPUT_FILE

    if [[ "$INPUT_FILE" == *"javalib"* ]]; then
        OUTPUT_FILE="$WORK_DIR/system/system/framework/$(basename "$INPUT_FILE")"
    else
        OUTPUT_FILE="$WORK_DIR/system/system/${INPUT_FILE/$TMP_DIR\/unknown\/apex_payload\//}"
    fi

    if [ -d "$APKTOOL_DIR/${OUTPUT_FILE//$WORK_DIR\/system\//}" ]; then
        LOG "- Building ${INPUT_FILE//$TMP_DIR\/unknown\//}"
        "$SRC_DIR/scripts/apktool.sh" b "system" "${OUTPUT_FILE//$WORK_DIR\/system\//}" > /dev/null
        if [[ "$OUTPUT_FILE" == *".jar" ]]; then
            LOG "- Zipaligning ${INPUT_FILE//$TMP_DIR\/unknown\//}"
        else
            LOG "- Signing ${INPUT_FILE//$TMP_DIR\/unknown\//}"
        fi

        mv -f "$OUTPUT_FILE" "$INPUT_FILE"

        if [[ "$OUTPUT_FILE" == *".apk" ]]; then
            rm -rf "$(dirname "${APKTOOL_DIR:?}/${OUTPUT_FILE//$WORK_DIR\/system\//}")" "$(dirname "$OUTPUT_FILE")"
        else
            rm -rf "${APKTOOL_DIR:?}/${OUTPUT_FILE//$WORK_DIR\/system\//}" "$OUTPUT_FILE"
        fi
    fi
}

BUILD_APEX()
{
    LOG "- Building ${1//$WORK_DIR/}"

    mkdir -p "$TMP_DIR/build/apk"
    cp -a "$TMP_DIR/original/META-INF" "$TMP_DIR/build/apk/META-INF"

    EVAL "apktool b -j \"$(nproc)\" \"$TMP_DIR\""

    mv -f "$TMP_DIR/dist/$(basename "$1")" "$1"
}

BUILD_PAYLOAD()
{
    LOG "- Building apex_payload.img"

    "$SRC_DIR/scripts/build_fs_image.sh" "ext4" --no-avb \
        -o "$TMP_DIR/unknown/apex_payload.img" -p "system" \
        "$TMP_DIR/unknown/apex_payload" "$TMP_DIR/unknown/file_context-apex_payload" "$TMP_DIR/unknown/fs_config-apex_payload" \
        > /dev/null
    rm -rf "$TMP_DIR/unknown/apex_payload" "$TMP_DIR/unknown/file_context-apex_payload" "$TMP_DIR/unknown/fs_config-apex_payload"
}

DECODE_APEX()
{
    LOG "- Decoding ${1//$WORK_DIR/}"
    EVAL "apktool d -j \"$(nproc)\" -o \"$TMP_DIR\" -r \"$1\""
}

DECODE_APK_IN_APEX()
{
    local INPUT_FILE="$1"
    local OUTPUT_FILE

    if [[ "$INPUT_FILE" == *"javalib"* ]]; then
        OUTPUT_FILE="$WORK_DIR/system/system/framework/$(basename "$INPUT_FILE")"
    else
        mkdir -p "$WORK_DIR/system/system/$(dirname "${INPUT_FILE/$TMP_DIR\/unknown\/apex_payload\//}")"
        OUTPUT_FILE="$WORK_DIR/system/system/${INPUT_FILE/$TMP_DIR\/unknown\/apex_payload\//}"
    fi

    if [ ! -f "$OUTPUT_FILE" ]; then
        mv -f "$INPUT_FILE" "$OUTPUT_FILE"
        LOG "- Decoding ${INPUT_FILE//$TMP_DIR\/unknown\//}"
        DECODE_APK "system" "${OUTPUT_FILE//$WORK_DIR\/system\//}" > /dev/null
    fi
}

EXTRACT_PAYLOAD()
{
    LOG "- Unpacking apex_payload.img"
    EXTRACT_EXT4_IMAGE "$TMP_DIR/unknown/apex_payload.img" "$TMP_DIR/unknown/apex_payload" \
        "$TMP_DIR/unknown/fs_config-apex_payload" "$TMP_DIR/unknown/file_context-apex_payload" || return 1
    rm -f "$TMP_DIR/unknown/apex_payload.img"
}

LOG_MISSING_PATCHES()
{
    local MESSAGE="Missing SPF patches for condition ($1: [${!1}], $2: [${!2}])"

    if $DEBUG; then
        LOGW "$MESSAGE"
    else
        ABORT "${MESSAGE}. Aborting"
    fi
}

SIGN_APEX()
{
    LOG "- Signing ${1//$WORK_DIR/}"

    local CERT_PREFIX="aosp"
    if $ROM_IS_OFFICIAL; then
        CERT_PREFIX="unica"
    fi

    # https://android.googlesource.com/platform/build/+/refs/tags/android-16.0.0_r4/tools/releasetools/apex_utils.py#394
    EVAL "signapk -a 4096 --align-file-size \"$SRC_DIR/security/${CERT_PREFIX}_platform.x509.pem\" \"$SRC_DIR/security/${CERT_PREFIX}_platform.pk8\" \"$1\" \"$1.signed\""
    mv -f "$1.signed" "$1"
}

SIGN_PAYLOAD()
{
    LOG "- Signing apex_payload.img with AVB"

    local SALT
    # https://android.googlesource.com/platform/system/apex/+/refs/tags/android-16.0.0_r4/apexer/apexer.py#689
    SALT="$(sha256sum "$TMP_DIR/unknown/apex_manifest.pb" | cut -d " " -f 1)"

    # https://android.googlesource.com/platform/system/apex/+/refs/tags/android-16.0.0_r4/apexer/apexer.py#682
    EVAL "avbtool add_hashtree_footer --do_not_generate_fec --algorithm \"SHA256_RSA4096\" --hash_algorithm \"sha256\" --key \"$SRC_DIR/security/avb/testkey_rsa4096.pem\" --prop \"apex.key:com.android.bt\" --salt \"$SALT\" --image \"$TMP_DIR/unknown/apex_payload.img\""
    # https://android.googlesource.com/platform/build/+/refs/tags/android-16.0.0_r4/tools/releasetools/common.py#3775
    EVAL "avbtool extract_public_key --key \"$SRC_DIR/security/avb/testkey_rsa4096.pem\" --output \"$TMP_DIR/unknown/apex_pubkey\""
}
# ]

if [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
fi

DECODE_APEX "$WORK_DIR/system/system/apex/com.android.bt.apex"
EXTRACT_PAYLOAD || return 1

# The Bluetooth app directory includes the platform build ID and changes
# between firmware releases (for example BP2A... and BP4A...).  Resolve it
# from the extracted APEX instead of pinning a particular donor build.
BT_APK="$(find "$TMP_DIR/unknown/apex_payload/app" -mindepth 2 -maxdepth 2 \
    -type f -name "Bluetooth.apk" -print -quit)"
if [ -z "$BT_APK" ]; then
    ABORT "Could not locate Bluetooth.apk inside com.android.bt.apex"
fi
BT_APK_REL="${BT_APK#$TMP_DIR/unknown/apex_payload/}"
BT_APK_WORK_PATH="system/$BT_APK_REL"

# SEC_PRODUCT_FEATURE_BLUETOOTH_SUPPORT_A2DPSINK_PROFILE
if $SOURCE_BLUETOOTH_SUPPORT_A2DPSINK_PROFILE; then
    if ! $TARGET_BLUETOOTH_SUPPORT_A2DPSINK_PROFILE; then
        DECODE_APK_IN_APEX "$BT_APK"
        LOG "- Applying \"Disable SUPPORT_A2DPSINK_PROFILE support\" to apex_payload/$BT_APK_REL"
        APPLY_PATCH "system" "$BT_APK_WORK_PATH" \
            "$MODPATH/a2dp_sink/Bluetooth.apk/0001-Disable-SUPPORT_A2DPSINK_PROFILE-support.patch" \
            > /dev/null
        DECODE_APK_IN_APEX "$TMP_DIR/unknown/apex_payload/javalib/framework-bluetooth.jar"
        LOG "- Applying \"Disable SUPPORT_A2DPSINK_PROFILE support\" to apex_payload/javalib/framework-bluetooth.jar"
        APPLY_PATCH "system" "system/framework/framework-bluetooth.jar" \
            "$MODPATH/a2dp_sink/framework-bluetooth.jar/0001-Disable-SUPPORT_A2DPSINK_PROFILE-support.patch" \
            > /dev/null
    fi
else
    if $TARGET_BLUETOOTH_SUPPORT_A2DPSINK_PROFILE; then
        # TODO handle this condition
        LOG_MISSING_PATCHES "SOURCE_BLUETOOTH_SUPPORT_A2DPSINK_PROFILE" "TARGET_BLUETOOTH_SUPPORT_A2DPSINK_PROFILE"
    fi
fi

# SEC_PRODUCT_FEATURE_BLUETOOTH_SUPPORT_A2DP_SBM
if ! $SOURCE_BLUETOOTH_SUPPORT_A2DP_SBM; then
    if $TARGET_BLUETOOTH_SUPPORT_A2DP_SBM; then
        SBM_PATCH="$MODPATH/sbm/Bluetooth.apk/0001-Enable-SUPPORT_A2DP_SBM-support.patch"
        if [[ "$BT_APK_REL" == app/Bluetooth@BP4A.*/* ]]; then
            SBM_PATCH="$MODPATH/sbm/Bluetooth.apk/0002-Enable-SUPPORT_A2DP_SBM-support-BP4A.patch"
        fi
        DECODE_APK_IN_APEX "$BT_APK"
        LOG "- Applying \"Enable SUPPORT_A2DP_SBM support\" to apex_payload/$BT_APK_REL"
        APPLY_PATCH "system" "$BT_APK_WORK_PATH" \
            "$SBM_PATCH" \
            > /dev/null
        unset SBM_PATCH
    fi
else
    if ! $TARGET_BLUETOOTH_SUPPORT_A2DP_SBM; then
        # TODO handle this condition
        LOG_MISSING_PATCHES "SOURCE_BLUETOOTH_SUPPORT_A2DP_SBM" "TARGET_BLUETOOTH_SUPPORT_A2DP_SBM"
    fi
fi

# SEC_PRODUCT_FEATURE_BLUETOOTH_SUPPORT_HEAD_SAR_BACKOFF
if ! $SOURCE_BLUETOOTH_SUPPORT_HEAD_SAR_BACKOFF; then
    if $TARGET_BLUETOOTH_SUPPORT_HEAD_SAR_BACKOFF; then
        DECODE_APK_IN_APEX "$BT_APK"
        LOG "- Applying \"Enable SUPPORT_HEAD_SAR_BACKOFF support\" to apex_payload/$BT_APK_REL"
        APPLY_PATCH "system" "$BT_APK_WORK_PATH" \
            "$MODPATH/head_sar/Bluetooth.apk/0001-Enable-SUPPORT_HEAD_SAR_BACKOFF-support.patch" \
            > /dev/null
    fi
else
    if ! $TARGET_BLUETOOTH_SUPPORT_HEAD_SAR_BACKOFF; then
        # TODO handle this condition
        LOG_MISSING_PATCHES "SOURCE_BLUETOOTH_SUPPORT_HEAD_SAR_BACKOFF" "TARGET_BLUETOOTH_SUPPORT_HEAD_SAR_BACKOFF"
    fi
fi

# SEC_PRODUCT_FEATURE_BLUETOOTH_SUPPORT_XLNA_CONTROL
if $SOURCE_BLUETOOTH_SUPPORT_XLNA_CONTROL; then
    if ! $TARGET_BLUETOOTH_SUPPORT_XLNA_CONTROL; then
        DECODE_APK_IN_APEX "$BT_APK"
        LOG "- Applying \"Disable SUPPORT_XLNA_CONTROL support\" to apex_payload/$BT_APK_REL"
        APPLY_PATCH "system" "$BT_APK_WORK_PATH" \
            "$MODPATH/xlna/Bluetooth.apk/0001-Disable-SUPPORT_XLNA_CONTROL-support.patch" \
            > /dev/null
    fi
else
    if $TARGET_BLUETOOTH_SUPPORT_XLNA_CONTROL; then
        DECODE_APK_IN_APEX "$BT_APK"
        LOG "- Applying \"Enable SUPPORT_XLNA_CONTROL support\" to apex_payload/$BT_APK_REL"
        APPLY_PATCH "system" "$BT_APK_WORK_PATH" \
            "$MODPATH/xlna/Bluetooth.apk/0001-Enable-SUPPORT_XLNA_CONTROL-support.patch" \
            > /dev/null
    fi
fi

# Disable VaultKeeper support when the donor native implementation contains
# the known branch.  This is deliberately conditional: older targets and
# newer Android 16 Bluetooth builds can keep the VaultKeeperManager symbols
# but use a different control flow.  Applying the donor bytes to an unrelated
# TBNZ occurrence would silently alter Bluetooth behavior, so leave such
# binaries untouched and let the target's native VaultKeeper stack decide.
BT_NATIVE="$TMP_DIR/unknown/apex_payload/lib64/libbluetooth_jni.so"
if xxd -p -c 0 "$BT_NATIVE" | grep -q "8856523948050037"; then
    # Current S24+/Android 16 donor used for the M21s port.  The VaultKeeper
    # flag moved to [x20,#0x495], while the tbnz destination is unchanged.
    VK_FROM="8856523948050037"
    VK_TO="885652392a000014"
elif xxd -p -c 0 "$BT_NATIVE" | grep -q "2897773948050037"; then
    VK_FROM="2897773948050037"
    VK_TO="289777392a000014"
elif xxd -p -c 0 "$BT_NATIVE" | grep -q "8876743948050037"; then
    # Android 16 BP4A variant with a different LDRB displacement.
    VK_FROM="8876743948050037"
    VK_TO="887674392a000014"
elif xxd -p -c 0 "$BT_NATIVE" | grep -q "28f7773948050037"; then
    # August firmware variant used by current upstream donors.
    VK_FROM="28f7773948050037"
    VK_TO="28f777392a000014"
elif xxd -p -c 0 "$BT_NATIVE" | grep -q "88d6523948050037"; then
    # S26+/One UI 9 (7BZL3) donor variant verified against VaultKeeperManager::getInstance caller.
    VK_FROM="88d6523948050037"
    VK_TO="88d652392a000014"
fi

if [ -n "${VK_FROM:-}" ]; then
    HEX_PATCH "$BT_NATIVE" "$VK_FROM" "$VK_TO" > /dev/null
else
    BT_OBJDUMP="$(command -v llvm-objdump || command -v aarch64-linux-gnu-objdump || true)"
    if [ -z "$BT_OBJDUMP" ]; then
        ABORT "VaultKeeper native branch not found in ${BT_NATIVE#$TMP_DIR/unknown/} and no objdump available"
    fi
    LOG "- Searching ${BT_NATIVE#$TMP_DIR/unknown/} for VaultKeeper branch via $BT_OBJDUMP"
    VK_AUTO_RESULT="$(python3 - "$BT_OBJDUMP" "$BT_NATIVE" << 'PYEOF'
import re, struct, subprocess, sys

objdump, path = sys.argv[1], sys.argv[2]
data = open(path, "rb").read()

# Search for LDRB w8, [xN, #imm] followed immediately by TBNZ w8, #0, +0xa8 (0x37000548)
# Across Samsung One UI 7-9 builds the displacement of ldrb moves while the tbnz encoding stays 48050037.
pat = re.compile(rb"..[\x40-\x7f]\x39\x48\x05\x00\x37", re.DOTALL)
hits = []
for m in pat.finditer(data):
    off = m.start()
    insn1, insn2 = struct.unpack_from("<II", data, off)
    # ldrb w8, [xN, #imm]: bits 31..22 == 0b0011100101, rt==8
    if (insn1 & 0xFFC0001F) == 0x39400008 and insn2 == 0x37000548:
        hits.append((off, data[off:off+8].hex()))

if len(hits) > 1:
    # Filter multiple hits using the caller window [call_vaddr - 0x40, call_vaddr]
    # of _ZN18VaultKeeperManager11getInstanceEv via its JUMP_SLOT GOT/PLT stub.
    segs = []
    ph = subprocess.check_output(["readelf", "-l", "-W", path], text=True, stderr=subprocess.DEVNULL)
    for line in ph.splitlines():
        parts = line.split()
        if len(parts) >= 6 and parts[0] == "LOAD":
            segs.append((int(parts[1], 16), int(parts[2], 16), int(parts[4], 16)))

    def off_to_vaddr(off):
        for foff, vaddr, fsz in segs:
            if foff <= off < foff + fsz:
                return vaddr + (off - foff)
        return None

    rel = subprocess.check_output(["readelf", "-rW", path], text=True, stderr=subprocess.DEVNULL)
    got_addrs = set()
    for line in rel.splitlines():
        if "_ZN18VaultKeeperManager11getInstanceEv" in line and "JUMP_SLOT" in line:
            got_addrs.add(line.split()[0].lstrip("0").lower() or "0")

    plt_stubs = set()
    if got_addrs:
        plt_out = subprocess.check_output([objdump, "-d", "-j", ".plt", path], text=True, stderr=subprocess.DEVNULL)
        cur_addr = None
        cur_page = None
        for line in plt_out.splitlines():
            ma = re.match(r"\s*([0-9a-f]+):.*\badrp\s+x16,\s*([0-9a-f]+)", line)
            if ma:
                cur_addr, cur_page = ma.group(1), int(ma.group(2), 16)
                continue
            ml = re.match(r"\s*[0-9a-f]+:.*\bldr\s+x17,\s*\[x16,\s*#([0-9]+)\]", line)
            if ml and cur_page is not None:
                got = f"{cur_page + int(ml.group(1)):x}"
                if got in got_addrs:
                    plt_stubs.add(cur_addr)
                cur_addr = cur_page = None

    call_vaddrs = []
    if plt_stubs:
        bl_pat = re.compile(r"^\s*([0-9a-f]+):.*\bbl\s+(" + "|".join(re.escape(a) for a in plt_stubs) + r")\b")
        text_out = subprocess.check_output([objdump, "-d", "-j", ".text", path], text=True, stderr=subprocess.DEVNULL)
        for line in text_out.splitlines():
            mb = bl_pat.match(line)
            if mb:
                call_vaddrs.append(int(mb.group(1), 16))

    if call_vaddrs:
        filtered = []
        for off, hx in hits:
            va = off_to_vaddr(off)
            if va is not None and any(cv - 0x40 <= va <= cv for cv in call_vaddrs):
                filtered.append((off, hx))
        if filtered:
            hits = filtered

if len(hits) == 1:
    off, hex_from = hits[0]
    hex_to = hex_from[:8] + "2a000014"
    print(f"MATCH:{hex_from}:{hex_to}:0x{off:x}")
else:
    print(f"NOMATCH:{len(hits)}")
    for off, hx in hits[:10]:
        print(f"CAND:0x{off:x}:{hx}")
PYEOF
)"
    if [[ "$VK_AUTO_RESULT" == MATCH:* ]]; then
        VK_FROM="$(cut -d ":" -f 2 <<< "$VK_AUTO_RESULT")"
        VK_TO="$(cut -d ":" -f 3 <<< "$VK_AUTO_RESULT")"
        VK_OFF="$(cut -d ":" -f 4 <<< "$VK_AUTO_RESULT")"
        LOG "- Found unique VaultKeeper branch at $VK_OFF ($VK_FROM -> $VK_TO)"
        HEX_PATCH "$BT_NATIVE" "$VK_FROM" "$VK_TO" > /dev/null
    else
        LOGE "VaultKeeper native discovery result: $VK_AUTO_RESULT"
        ABORT "VaultKeeper native branch not found uniquely in ${BT_NATIVE#$TMP_DIR/unknown/}; refusing silent skip to prevent broken Bluetooth"
    fi
fi
unset BT_OBJDUMP VK_AUTO_RESULT VK_OFF

BUILD_APK_IN_APEX "$BT_APK"
BUILD_APK_IN_APEX "$TMP_DIR/unknown/apex_payload/javalib/framework-bluetooth.jar"
BUILD_PAYLOAD
SIGN_PAYLOAD
BUILD_APEX "$WORK_DIR/system/system/apex/com.android.bt.apex"
SIGN_APEX "$WORK_DIR/system/system/apex/com.android.bt.apex"

rm -rf "$TMP_DIR"

unset SOURCE_FIRMWARE_PATH BT_APK BT_APK_REL BT_APK_WORK_PATH BT_NATIVE VK_FROM VK_TO
unset -f BUILD_APK_IN_APEX BUILD_APEX BUILD_PAYLOAD \
    DECODE_APEX DECODE_APK_IN_APEX EXTRACT_PAYLOAD \
    LOG_MISSING_PATCHES SIGN_APEX SIGN_PAYLOAD
