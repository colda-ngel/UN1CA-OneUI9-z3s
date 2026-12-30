#!/usr/bin/env bash
# Fast bug-fix rebuild & TWRP flashable update/patch ZIP helper for BURNinig ROM (c2s).

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET_CODENAME="${UNICA_TARGET:-c2s}"

USAGE()
{
    cat <<'EOF'
Usage: ./scripts/quick_fix.sh <mode> [args...]

Modes:
  --help
      Show this help message.

  --apk <partition> <relative_path> [-d|-b]
      Decode (-d) or rebuild+sign (-b, default) a single APK/JAR directly in work_dir.
      Example:
        ./scripts/quick_fix.sh --apk system system/priv-app/SecSettings/SecSettings.apk -b

  --twrp-ota
      Stamp build info, create new target-files, build a signed block-level incremental
      TWRP/recovery OTA ZIP against out/target/<device>/incremental/base-target-files,
      and rotate base-target-files.

  --twrp-patch <part1> [part2 ...]
      Rebuild ONLY the requested partition(s) from work_dir and pack a standalone signed
      TWRP-flashable patch ZIP (no data wipe needed).
      Supported: boot, dtbo, system, vendor, product, odm, prism, optics

  --kernel
      Rebuild BURN-Kernel_v1.0.0 (artisankrnl) and emit a signed TWRP kernel update ZIP
      containing boot.img, dtbo.img, and dtbo_lte.img.

  --full
      Stamp build info, create target-files, preserve base-target-files snapshot, and
      build a full signed ROM ZIP using UNICA_BROTLI_QUALITY (default 4).
EOF
}

if [[ "$#" -lt 1 ]] || [[ "$1" == "--help" ]] || [[ "$1" == "-h" ]]; then
    USAGE
    exit 0
fi

MODE="$1"
shift

# shellcheck disable=SC1091
source "$REPO_ROOT/buildenv.sh" "$TARGET_CODENAME" > /dev/null
# shellcheck disable=SC1091
source "$SRC_DIR/scripts/utils/install_utils.sh"

CERT_PREFIX="aosp"
${ROM_IS_OFFICIAL:-false} && CERT_PREFIX="unica"
PRIVATE_KEY_PATH="$SRC_DIR/security/${CERT_PREFIX}_ota.pk8"
PUBLIC_KEY_PATH="$SRC_DIR/security/${CERT_PREFIX}_ota.x509.pem"
if [ ! -s "$PRIVATE_KEY_PATH" ] || [ ! -s "$PUBLIC_KEY_PATH" ]; then
    PRIVATE_KEY_PATH="$SRC_DIR/security/aosp_testkey.pk8"
    PUBLIC_KEY_PATH="$SRC_DIR/security/aosp_testkey.x509.pem"
fi

INCREMENTAL_DIR="$OUT_DIR/target/$TARGET_CODENAME/incremental"
INCREMENTAL_BASE="$INCREMENTAL_DIR/base-target-files"
INCREMENTAL_PREV="$INCREMENTAL_DIR/prev-target-files"
INCREMENTAL_TARGET="$INCREMENTAL_DIR/target-files"

REFRESH_WORK_DIR_HASH()
{
    if [ -d "$WORK_DIR" ]; then
        local SOURCE_FIRMWARE_PATH TARGET_FIRMWARE_PATH FIRMWARE_IDENTITY
        SOURCE_FIRMWARE_PATH="$(cut -d "/" -f 1 -s <<< "$SOURCE_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$SOURCE_FIRMWARE")"
        TARGET_FIRMWARE_PATH="$(cut -d "/" -f 1 -s <<< "$TARGET_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$TARGET_FIRMWARE")"
        FIRMWARE_IDENTITY="$(cat \
            "$FW_DIR/$SOURCE_FIRMWARE_PATH/.extracted" \
            "$FW_DIR/$TARGET_FIRMWARE_PATH/.extracted" 2> /dev/null | \
            sha256sum | cut -d " " -f 1)"
        {
            if [ "${TARGET_PLATFORM//none/}" ] && [ -d "$SRC_DIR/platform/$TARGET_PLATFORM" ]; then
                find -H "$SRC_DIR/scripts" "$SRC_DIR/unica" \
                    "$SRC_DIR/platform/$TARGET_PLATFORM" \
                    "$SRC_DIR/target/$TARGET_CODENAME" -type f -print0
            else
                find -H "$SRC_DIR/scripts" "$SRC_DIR/unica" \
                    "$SRC_DIR/target/$TARGET_CODENAME" -type f -print0
            fi
        } | sort -z | xargs -0 sha1sum | {
            cat
            printf 'firmware_identity  %s\n' "$FIRMWARE_IDENTITY"
        } | sha1sum | cut -d " " -f 1 | tr -d '\n' > "$WORK_DIR/.completed"
    fi
}

ASSERT_EDIFY_BLOCK()
{
    local INFO_FILE="$WORK_DIR/system/system/build.prop"
    if [ -n "$TARGET_ASSERT_MODEL" ]; then
        IFS=';' read -r -a MODELS <<< "${TARGET_ASSERT_MODEL//:/;}"
        for m in "${MODELS[@]}"; do
            echo -n "getprop(\"ro.boot.em.model\") == \"$m\" || "
        done
        echo "abort(\"E3004: This patch is for $TARGET_CODENAME devices; this is \" + getprop(\"ro.product.device\") + \".\");"
    else
        echo "getprop(\"ro.product.device\") == \"$TARGET_CODENAME\" || abort(\"E3004: This patch is for $TARGET_CODENAME devices; this is \" + getprop(\"ro.product.device\") + \".\");"
    fi
}

case "$MODE" in
    --apk)
        if [[ "$#" -lt 2 ]]; then
            echo "Usage: ./scripts/quick_fix.sh --apk <partition> <relative_path> [-d|-b]" >&2
            exit 1
        fi
        PART="$1"
        REL_PATH="$2"
        ACTION="${3:--b}"
        if [[ "$ACTION" != "-d" && "$ACTION" != "-b" ]]; then
            echo "Invalid apk action: $ACTION (expected -d or -b)" >&2
            exit 1
        fi
        "$SRC_DIR/scripts/apktool.sh" "${ACTION#-}" "$PART" "$REL_PATH"
        ;;

    --twrp-patch)
        if [[ "$#" -lt 1 ]]; then
            echo "Usage: ./scripts/quick_fix.sh --twrp-patch <boot|dtbo|system|vendor|product|odm|prism|optics ...>" >&2
            exit 1
        fi
        PARTS=("$@")
        PATCH_LABEL="$(IFS=_; echo "${PARTS[*]}")"
        DATE_TAG="$(date +%Y%m%d)"
        OUT_ZIP="$OUT_DIR/BURNinig_ROM_TWRP_PATCH_${PATCH_LABEL}_${ROM_VERSION}_${DATE_TAG}_${TARGET_CODENAME}-sign.zip"
        STAGE_DIR="$(mktemp -d -p "$OUT_DIR" "twrp_patch.XXXXXX")"
        trap 'rm -rf "$STAGE_DIR"' EXIT INT

        mkdir -p "$STAGE_DIR/META-INF/com/google/android"
        cp -a "$SRC_DIR/prebuilts/bootable/deprecated-ota/updater" "$STAGE_DIR/META-INF/com/google/android/update-binary"

        BROTLI_QUALITY="${UNICA_BROTLI_QUALITY:-4}"
        SCRIPT_FILE="$STAGE_DIR/META-INF/com/google/android/updater-script"
        {
            ASSERT_EDIFY_BLOCK
            echo 'ui_print(" ");'
            echo 'ui_print("****************************************");'
            echo "ui_print(\" BURNinig ROM TWRP Patch ($ROM_VERSION)\");"
            echo "ui_print(\" Partitions: ${PARTS[*]}\");"
            echo 'ui_print("****************************************");'
            echo 'ui_print(" ");'
        } > "$SCRIPT_FILE"

        DYN_LIST=""
        for p in "${PARTS[@]}"; do
            if IS_VALID_PARTITION_NAME "$p" && $TARGET_USE_DYNAMIC_PARTITIONS; then
                DYN_LIST+="$p "
            fi
        done

        for p in "${PARTS[@]}"; do
            case "$p" in
                boot)
                    [ -f "$WORK_DIR/kernel/boot.img" ] || { echo "Missing $WORK_DIR/kernel/boot.img" >&2; exit 1; }
                    cp -a "$WORK_DIR/kernel/boot.img" "$STAGE_DIR/boot.img"
                    if ! $TARGET_DISABLE_AVB_SIGNING; then
                        SIGN_IMAGE_WITH_AVB "$STAGE_DIR/boot.img"
                    fi
                    {
                        echo 'ui_print("Flashing boot.img...");'
                        echo -n 'package_extract_file("boot.img", '
                        GET_DEVICE_FROM_MOUNTPOINT "/boot"
                        echo ');'
                    } >> "$SCRIPT_FILE"
                    ;;
                dtbo)
                    [ -f "$WORK_DIR/kernel/dtbo.img" ] || { echo "Missing $WORK_DIR/kernel/dtbo.img" >&2; exit 1; }
                    cp -a "$WORK_DIR/kernel/dtbo.img" "$STAGE_DIR/dtbo.img"
                    if ! $TARGET_DISABLE_AVB_SIGNING; then
                        SIGN_IMAGE_WITH_AVB "$STAGE_DIR/dtbo.img"
                    fi
                    if [ -f "$WORK_DIR/kernel/dtbo_lte.img" ]; then
                        cp -a "$WORK_DIR/kernel/dtbo_lte.img" "$STAGE_DIR/dtbo_lte.img"
                        if ! $TARGET_DISABLE_AVB_SIGNING; then
                            SIGN_IMAGE_WITH_AVB "$STAGE_DIR/dtbo_lte.img"
                        fi
                    fi
                    {
                        echo 'ui_print("Flashing dtbo...");'
                        if [ -f "$STAGE_DIR/dtbo_lte.img" ]; then
                            echo 'ifelse(is_substring("N985F", getprop("ro.bootloader")),'
                            echo -n '  package_extract_file("dtbo_lte.img", '; GET_DEVICE_FROM_MOUNTPOINT "/dtbo"; echo '),'
                            echo -n '  package_extract_file("dtbo.img", '; GET_DEVICE_FROM_MOUNTPOINT "/dtbo"; echo '));'
                        else
                            echo -n 'package_extract_file("dtbo.img", '; GET_DEVICE_FROM_MOUNTPOINT "/dtbo"; echo ');'
                        fi
                    } >> "$SCRIPT_FILE"
                    ;;
                prism|optics)
                    [ -f "$WORK_DIR/csc/$p.img" ] || { echo "Missing $WORK_DIR/csc/$p.img" >&2; exit 1; }
                    cp -a "$WORK_DIR/csc/$p.img" "$STAGE_DIR/$p.img"
                    {
                        echo "ui_print(\"Flashing $p.img...\");"
                        echo "package_extract_file(\"$p.img\", \"/dev/block/by-name/$p\");"
                    } >> "$SCRIPT_FILE"
                    ;;
                system|vendor|product|system_ext|odm|vendor_dlkm|odm_dlkm|system_dlkm)
                    [ -d "$WORK_DIR/$p" ] || { echo "Missing directory $WORK_DIR/$p" >&2; exit 1; }
                    LOG "- Building $p.img ($TARGET_OS_FILE_SYSTEM_TYPE)"
                    if $TARGET_USE_DYNAMIC_PARTITIONS; then
                        "$SRC_DIR/scripts/build_fs_image.sh" "$TARGET_OS_FILE_SYSTEM_TYPE" \
                            -o "$STAGE_DIR/$p.img" -m -S \
                            "$WORK_DIR/$p" "$WORK_DIR/configs/file_context-$p" "$WORK_DIR/configs/fs_config-$p"
                    else
                        "$SRC_DIR/scripts/build_fs_image.sh" "$TARGET_OS_FILE_SYSTEM_TYPE" \
                            -o "$STAGE_DIR/$p.img" -m -S -s "$(_GET_PARTITION_SIZE "$p")" \
                            "$WORK_DIR/$p" "$WORK_DIR/configs/file_context-$p" "$WORK_DIR/configs/fs_config-$p"
                    fi
                    PART_SIZE="$(GET_IMAGE_SIZE "$STAGE_DIR/$p.img")"
                    if $TARGET_USE_DYNAMIC_PARTITIONS; then
                        echo "resize $p $PART_SIZE" >> "$STAGE_DIR/dynamic_partitions_op_list"
                    fi
                    LOG "- Converting $p.img to $p.new.dat.br (q=$BROTLI_QUALITY)"
                    img2sdat -o "$STAGE_DIR" --tgt-block-map "$STAGE_DIR/$p.map" "$STAGE_DIR/$p.img"
                    rm -f "$STAGE_DIR/$p.img" "$STAGE_DIR/$p.map"
                    brotli --quality="$BROTLI_QUALITY" --output="$STAGE_DIR/$p.new.dat.br" "$STAGE_DIR/$p.new.dat"
                    rm -f "$STAGE_DIR/$p.new.dat"
                    {
                        echo "ui_print(\"Patching $p unconditionally...\");"
                        echo -n "block_image_update("
                        GET_DEVICE_FROM_MOUNTPOINT "/$p"
                        echo ", package_extract_file(\"$p.transfer.list\"), \"$p.new.dat.br\", \"$p.patch.dat\") || abort(\"E2001: Failed to update $p.\");"
                    } >> "$SCRIPT_FILE"
                    ;;
                *)
                    echo "Unsupported partition: $p" >&2
                    exit 1
                    ;;
            esac
        done

        if [ -f "$STAGE_DIR/dynamic_partitions_op_list" ]; then
            sed -i '1i # Resize updated dynamic partitions' "$STAGE_DIR/dynamic_partitions_op_list"
            python3 - "$SCRIPT_FILE" <<'PY'
import sys
p = sys.argv[1]
txt = open(p).read()
ins = 'assert(update_dynamic_partitions(package_extract_file("dynamic_partitions_op_list")));\n'
marker = 'ui_print("Patching '
idx = txt.find(marker)
if idx != -1:
    txt = txt[:idx] + ins + txt[idx:]
open(p, "w").write(txt)
PY
        fi

        echo 'ui_print("Patch complete!");' >> "$SCRIPT_FILE"
        echo 'set_progress(1.000000);' >> "$SCRIPT_FILE"

        RAW_ZIP="$STAGE_DIR/patch_unsigned.zip"
        (
            cd "$STAGE_DIR" || exit 1
            if compgen -G "*.new.dat.br" > /dev/null || compgen -G "*.patch.dat" > /dev/null; then
                7z a -tzip -mx=0 -mmt="$(nproc)" "$RAW_ZIP" -r *.new.dat.br *.patch.dat > /dev/null
            fi
            7z a -tzip -mx=3 -mmt="$(nproc)" "$RAW_ZIP" -r META-INF dynamic_partitions_op_list *.transfer.list *.img \
                -x!patch_unsigned.zip > /dev/null 2>&1 || \
            7z a -tzip -mx=3 -mmt="$(nproc)" "$RAW_ZIP" -r * -x!*.new.dat.br -x!*.patch.dat -x!patch_unsigned.zip > /dev/null
        )
        rm -f "$OUT_ZIP"
        signapk -w "$PUBLIC_KEY_PATH" "$PRIVATE_KEY_PATH" "$RAW_ZIP" "$OUT_ZIP"
        LOG "- Created signed TWRP patch: ${OUT_ZIP//$SRC_DIR\//}"
        ls -lh "$OUT_ZIP"
        ;;

    --twrp-ota)
        [ -d "$INCREMENTAL_BASE" ] || { echo "Missing incremental baseline: $INCREMENTAL_BASE (run --full first)" >&2; exit 1; }
        REFRESH_WORK_DIR_HASH
        "$SRC_DIR/scripts/internal/stamp_build_info.sh"
        rm -rf "$INCREMENTAL_TARGET" "$INCREMENTAL_TARGET.base"
        "$SRC_DIR/scripts/internal/create_target_files_zip.sh" "$INCREMENTAL_TARGET"
        cp -al "$INCREMENTAL_TARGET" "$INCREMENTAL_TARGET.base"
        "$SRC_DIR/scripts/build_flashable_zip.sh" --incremental "$INCREMENTAL_BASE" "$INCREMENTAL_TARGET"
        rm -rf "$INCREMENTAL_PREV"
        mv -f "$INCREMENTAL_BASE" "$INCREMENTAL_PREV"
        rm -rf "$INCREMENTAL_TARGET"
        mv -f "$INCREMENTAL_TARGET.base" "$INCREMENTAL_BASE"
        ;;

    --kernel)
        "$SRC_DIR/scripts/internal/apply_modules.sh" "$SRC_DIR/platform/$TARGET_PLATFORM/patches/artisankrnl"
        exec "$0" --twrp-patch boot dtbo
        ;;

    --full)
        export UNICA_BROTLI_QUALITY="${UNICA_BROTLI_QUALITY:-4}"
        REFRESH_WORK_DIR_HASH
        "$SRC_DIR/scripts/internal/stamp_build_info.sh"
        mkdir -p "$INCREMENTAL_DIR"
        rm -rf "$INCREMENTAL_TARGET" "$INCREMENTAL_TARGET.base"
        "$SRC_DIR/scripts/internal/create_target_files_zip.sh" "$INCREMENTAL_TARGET"
        cp -al "$INCREMENTAL_TARGET" "$INCREMENTAL_TARGET.base"
        "$SRC_DIR/scripts/build_flashable_zip.sh" "$INCREMENTAL_TARGET"
        if [ -d "$INCREMENTAL_BASE" ]; then
            rm -rf "$INCREMENTAL_PREV"
            mv -f "$INCREMENTAL_BASE" "$INCREMENTAL_PREV"
        fi
        rm -rf "$INCREMENTAL_TARGET"
        mv -f "$INCREMENTAL_TARGET.base" "$INCREMENTAL_BASE"
        ;;

    *)
        echo "Unknown mode: $MODE" >&2
        USAGE >&2
        exit 1
        ;;
esac
