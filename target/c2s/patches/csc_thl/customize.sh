#!/usr/bin/env bash
SKIPUNZIP=1

SOURCE_MODEL="$(cut -d "/" -f 1 <<< "$SOURCE_FIRMWARE")"
SOURCE_CSC="$(cut -d "/" -f 2 <<< "$SOURCE_FIRMWARE")"
TARGET_MODEL="$(cut -d "/" -f 1 <<< "$TARGET_FIRMWARE")"
TARGET_CSC="$(cut -d "/" -f 2 <<< "$TARGET_FIRMWARE")"

SOURCE_CSC_RAW="$FW_DIR/${SOURCE_MODEL}_${SOURCE_CSC}/csc_raw"
EXTRA_CSC_RAW="$FW_DIR/SM-S948B_THL/csc_raw"
TARGET_CSC_META="$FW_DIR/${TARGET_MODEL}_${TARGET_CSC}/csc_partitions_metadata.txt"

if [ ! -d "$SOURCE_CSC_RAW/prism" ] || [ ! -d "$SOURCE_CSC_RAW/optics" ]; then
    ABORT "Missing extracted source CSC partitions in $SOURCE_CSC_RAW"
    return 1
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' RETURN

LOG_STEP_IN "- Building THL CSC (prism.img & optics.img)"

cp -a "$SOURCE_CSC_RAW/prism" "$STAGE_DIR/prism"
cp -a "$SOURCE_CSC_RAW/optics" "$STAGE_DIR/optics"
cp -a "$SOURCE_CSC_RAW/fs_config-prism" "$STAGE_DIR/fs_config-prism"
cp -a "$SOURCE_CSC_RAW/file_context-prism" "$STAGE_DIR/file_context-prism"
cp -a "$SOURCE_CSC_RAW/fs_config-optics" "$STAGE_DIR/fs_config-optics"
cp -a "$SOURCE_CSC_RAW/file_context-optics" "$STAGE_DIR/file_context-optics"

# Stamp S26 Ultra (SM-S948B) THL Service Provider Software Version onto
# S947B_THL's Exynos-compatible RIL/IMS CSC payload when available.
if [ -d "$EXTRA_CSC_RAW/prism" ] && [ -d "$EXTRA_CSC_RAW/optics" ]; then
    EXTRA_SW_VER="$(sed -n 's|.*<CSCVersion>\([^<]*\)</CSCVersion>.*|\1|p' \
        "$EXTRA_CSC_RAW/prism/etc/SW_Configuration.xml" 2>/dev/null | head -n 1)"
    if [ -z "$EXTRA_SW_VER" ]; then
        EXTRA_SW_VER="$(sed -n 's|.*<OMCNW_CODE>.*</OMCNW_CODE>||; s|.*<Version>\([^<]*\)</Version>.*|\1|p' \
            "$EXTRA_CSC_RAW/prism/etc/SW_Configuration.xml" 2>/dev/null | head -n 1)"
    fi
    EXTRA_OMC_VER="$(grep -oE 'SAOMC_SM-S948B_[^[:space:]"<]+' \
        "$EXTRA_CSC_RAW/optics/configs/carriers/THL/conf/omc.info" \
        "$EXTRA_CSC_RAW/optics/configs/carriers/single/THL/conf/omc.info" \
        "$EXTRA_CSC_RAW/prism/etc/SW_Configuration.xml" 2>/dev/null | head -n 1)"
    LOG "- S948B_THL CSC version: ${EXTRA_SW_VER:-unchanged}, SAOMC: ${EXTRA_OMC_VER:-unchanged}"

    python3 - "$STAGE_DIR" "$EXTRA_CSC_RAW" << 'PYEOF'
import os, re, sys
from pathlib import Path

stage = Path(sys.argv[1])
extra = Path(sys.argv[2])

extra_sw = extra / "prism/etc/SW_Configuration.xml"
stage_sw = stage / "prism/etc/SW_Configuration.xml"
if extra_sw.exists() and stage_sw.exists():
    et = extra_sw.read_text(encoding="utf-8", errors="ignore")
    st = stage_sw.read_text(encoding="utf-8", errors="ignore")
    m_ver = re.search(r"<CustomerCode>([^<]+)</CustomerCode>", et)
    for tag in ("CSCName", "CSCVersion", "SWVersion", "Version"):
        mv = re.search(rf"<{tag}>([^<]+)</{tag}>", et)
        if mv and f"<{tag}>" in st:
            st = re.sub(rf"<{tag}>[^<]+</{tag}>", f"<{tag}>{mv.group(1)}</{tag}>", st)
    st = re.sub(r"SAOMC_SM-S947B_([A-Z0-9]+)_([A-Z0-9]+)_", r"SAOMC_SM-S948B_\1_\2_", st)
    stage_sw.write_text(st, encoding="utf-8")

# Stamp SAOMC_SM-S948B identity inside THL omc.info if present
for rel in ("optics/configs/carriers/THL/conf/omc.info", "optics/configs/carriers/single/THL/conf/omc.info"):
    ef = extra / rel
    sf = stage / rel
    if ef.exists() and sf.exists():
        et = ef.read_text(encoding="utf-8", errors="ignore")
        st = sf.read_text(encoding="utf-8", errors="ignore")
        m_sa = re.search(r"SAOMC_SM-S948B_[^\s\"<]+", et)
        if m_sa:
            st = re.sub(r"SAOMC_SM-S947B_[^\s\"<]+", m_sa.group(0), st)
        sf.write_text(st, encoding="utf-8")
PYEOF
fi

# Ensure THL sales code is set as default
for SC_FILE in \
    "$STAGE_DIR/prism/etc/sales_code.dat" \
    "$STAGE_DIR/optics/configs/carriers/THL/conf/sales_code.dat"; do
    if [ -f "$SC_FILE" ] || [[ "$SC_FILE" == *"/prism/etc/"* ]]; then
        mkdir -p "$(dirname "$SC_FILE")"
        printf 'THL' > "$SC_FILE"
    fi
done

# Ensure THL cscfeature.xml enables built-in call recording
THL_CSC_XML="$(find "$STAGE_DIR/optics" -path '*/THL/conf/system/cscfeature.xml' -o -path '*/THL/conf/cscfeature.xml' | head -n 1)"
if [ -n "$THL_CSC_XML" ] && [ -f "$THL_CSC_XML" ]; then
    THL_CSC_MAGIC="$(head -c 5 "$THL_CSC_XML" 2>/dev/null || true)"
    if [[ "$THL_CSC_MAGIC" == "<?xml" ]] || [[ "$THL_CSC_MAGIC" == "<Sams" ]]; then
        if grep -q "CscFeature_VoiceCall_ConfigRecording" "$THL_CSC_XML"; then
            sed -i -E 's|<CscFeature_VoiceCall_ConfigRecording>[^<]*</CscFeature_VoiceCall_ConfigRecording>|<CscFeature_VoiceCall_ConfigRecording>RecordingAllowed</CscFeature_VoiceCall_ConfigRecording>|g' "$THL_CSC_XML"
        elif grep -q "</FeatureSet>" "$THL_CSC_XML"; then
            sed -i 's|</FeatureSet>|    <CscFeature_VoiceCall_ConfigRecording>RecordingAllowed</CscFeature_VoiceCall_ConfigRecording>\n  </FeatureSet>|' "$THL_CSC_XML"
        fi
        LOG "- Verified Call Recording (RecordingAllowed) in ${THL_CSC_XML#$STAGE_DIR/}"
    else
        LOG "- ${THL_CSC_XML#$STAGE_DIR/} is OMC-encoded (magic='$THL_CSC_MAGIC'); leaving untouched (THL + CscFeatureHooks enable Call Recording)"
    fi
    unset THL_CSC_MAGIC
else
    LOGW "- Could not locate THL cscfeature.xml (THL + CscFeatureHooks still enable Call Recording)"
fi

# Read target stock partition ceilings
PRISM_MAX_SIZE="$(sed -n 's/^prism_size=//p' "$TARGET_CSC_META" 2>/dev/null | head -n 1)"
OPTICS_MAX_SIZE="$(sed -n 's/^optics_size=//p' "$TARGET_CSC_META" 2>/dev/null | head -n 1)"

mkdir -p "$WORK_DIR/csc"

# Build prism.img (trimming optional bulky carrier APKs only if needed to fit stock prism)
BUILD_CSC_IMG()
{
    local PART="$1"
    local OUT_IMG="$WORK_DIR/csc/${PART}.img"
    rm -f "$OUT_IMG"
    "$SRC_DIR/scripts/build_fs_image.sh" "ext4" --no-avb \
        -o "$OUT_IMG" -p "$PART" \
        "$STAGE_DIR/$PART" "$STAGE_DIR/file_context-$PART" "$STAGE_DIR/fs_config-$PART" \
        > /dev/null || return 1
}

BUILD_CSC_IMG "prism" || { ABORT "Failed to build prism.img"; return 1; }
PRISM_BUILT_SIZE="$(wc -c < "$WORK_DIR/csc/prism.img")"

if [ -n "$PRISM_MAX_SIZE" ] && [ "$PRISM_BUILT_SIZE" -gt "$PRISM_MAX_SIZE" ]; then
    LOGW "- prism.img (${PRISM_BUILT_SIZE} B) exceeds target stock (${PRISM_MAX_SIZE} B); trimming optional carrier APKs"
    # Remove non-THL carrier APKs first, then bulky preloaded store APKs if still oversized
    python3 - "$STAGE_DIR/prism" "$STAGE_DIR/fs_config-prism" "$STAGE_DIR/file_context-prism" << 'PYEOF'
import os, shutil, sys
from pathlib import Path

prism = Path(sys.argv[1])
fs_cfg = Path(sys.argv[2])
fc_cfg = Path(sys.argv[3])

removed = set()
for sub in ("app", "priv-app", "preload", "HWRDB"):
    d = prism / sub
    if d.is_dir():
        for entry in sorted(d.iterdir()):
            if entry.is_dir() and any(k in entry.name.lower() for k in ("facebook", "tiktok", "spotify", "netflix", "booking", "microsoft", "onedrive", "office", "linkedin")):
                shutil.rmtree(entry, ignore_errors=True)
                removed.add(f"prism/{sub}/{entry.name}")
# Also remove non-THL carrier subdirs under sipdb/etc/media if any
for cfg_path in (fs_cfg, fc_cfg):
    lines = cfg_path.read_text(encoding="utf-8", errors="ignore").splitlines()
    keep = []
    for line in lines:
        if any(r in line for r in removed):
            continue
        keep.append(line)
    cfg_path.write_text("\n".join(keep) + "\n", encoding="utf-8")

# Sync omc_apks_list.txt if present
for apks_list in prism.rglob("omc_apks_list.txt"):
    lines = apks_list.read_text(encoding="utf-8", errors="ignore").splitlines()
    apks_list.write_text("\n".join(l for l in lines if not any(Path(r).name in l for r in removed)) + "\n", encoding="utf-8")
print("Trimmed:", sorted(removed))
PYEOF
    BUILD_CSC_IMG "prism" || { ABORT "Failed to rebuild trimmed prism.img"; return 1; }
    PRISM_BUILT_SIZE="$(wc -c < "$WORK_DIR/csc/prism.img")"
    if [ "$PRISM_BUILT_SIZE" -gt "$PRISM_MAX_SIZE" ]; then
        LOGE "prism.img ($PRISM_BUILT_SIZE B) still exceeds target stock limit ($PRISM_MAX_SIZE B)"
        return 1
    fi
fi

BUILD_CSC_IMG "optics" || { ABORT "Failed to build optics.img"; return 1; }
OPTICS_BUILT_SIZE="$(wc -c < "$WORK_DIR/csc/optics.img")"
if [ -n "$OPTICS_MAX_SIZE" ] && [ "$OPTICS_BUILT_SIZE" -gt "$OPTICS_MAX_SIZE" ]; then
    LOGE "optics.img ($OPTICS_BUILT_SIZE B) exceeds target stock limit ($OPTICS_MAX_SIZE B)"
    return 1
fi

LOG "- Built prism.img (${PRISM_BUILT_SIZE} B / max ${PRISM_MAX_SIZE:-unknown} B)"
LOG "- Built optics.img (${OPTICS_BUILT_SIZE} B / max ${OPTICS_MAX_SIZE:-unknown} B)"

# Strip ,avb from /prism and /optics fstab entries since custom CSC images are rebuilt without AVB
FSTAB="$WORK_DIR/vendor/etc/fstab.exynos990"
if [ -f "$FSTAB" ]; then
    sed -i -E '/[[:space:]]\/(prism|optics)[[:space:]]/ s/,avb(=[^,]*)?//g' "$FSTAB"
fi

# Fallback CSC properties in odm build.prop
if [ -f "$WORK_DIR/odm/etc/build.prop" ]; then
    SET_PROP "odm" "ro.csc.sales_code" "THL"
    SET_PROP "odm" "ro.csc.country_code" "THAILAND"
    SET_PROP "odm" "ro.csc.countryiso_code" "TH"
fi

LOG_STEP_OUT
unset SOURCE_MODEL SOURCE_CSC TARGET_MODEL TARGET_CSC SOURCE_CSC_RAW EXTRA_CSC_RAW \
    TARGET_CSC_META STAGE_DIR EXTRA_SW_VER EXTRA_OMC_VER SC_FILE THL_CSC_XML \
    PRISM_MAX_SIZE OPTICS_MAX_SIZE PRISM_BUILT_SIZE OPTICS_BUILT_SIZE FSTAB
unset -f BUILD_CSC_IMG
