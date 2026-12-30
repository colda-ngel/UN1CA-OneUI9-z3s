MODEL=$(echo -n "$TARGET_FIRMWARE" | cut -d "/" -f 1)
REGION=$(echo -n "$TARGET_FIRMWARE" | cut -d "/" -f 2)
TARGET_FW_DIR="$FW_DIR/${MODEL}_${REGION}"

if [ -d "$TARGET_FW_DIR/system/system/media/audio/pensounds" ]; then
    LOG_STEP_IN "- Adding SPen stack (S26 Ultra + Note20 Ultra BLE Air Actions)"

    # Prefer S26 Ultra (SM-S948B) extracted firmware when present; fall back per
    # file to dm3qxxx prebuilts so missing files never break the build.
    SPEN_DONOR_DIR=""
    for _cand in "$FW_DIR/SM-S948B_THL" "$FW_DIR"/SM-S948B_*; do
        if [ -d "$_cand/system/system/priv-app/AirReadingGlass" ] || \
                [ -d "$_cand/system/system/media/audio/pensounds" ]; then
            SPEN_DONOR_DIR="$_cand"
            break
        fi
    done
    [ -n "$SPEN_DONOR_DIR" ] && LOG "- Using S26 Ultra donor: ${SPEN_DONOR_DIR#$FW_DIR/}" \
        || LOG "- S26 Ultra donor not found; using dm3qxxx fallback"

    ADD_SPEN_ITEM()
    {
        local REL="$1"
        if [ -n "$SPEN_DONOR_DIR" ] && [ -e "$SPEN_DONOR_DIR/system/$REL" ]; then
            ADD_TO_WORK_DIR "$SPEN_DONOR_DIR" "system" "$REL"
        elif [ -e "$SRC_DIR/prebuilts/samsung/dm3qxxx/system/$REL" ]; then
            ADD_TO_WORK_DIR "dm3qxxx" "system" "$REL"
        else
            LOGW "- Optional SPen item not found in donor or dm3qxxx: $REL"
        fi
    }

    # Platform/device modules are applied before ROM-wide modules. Locate a
    # compatibility package supplied by either layer and make it authoritative
    # again after importing the generic stack below.
    AIRCOMMAND_OVERRIDE="$(find \
        "$SRC_DIR/platform/$TARGET_PLATFORM/patches" \
        "$SRC_DIR/target/$TARGET_CODENAME/patches" \
        -type f -path '*/system/priv-app/AirCommand/AirCommand.apk' \
        -print -quit 2> /dev/null)"

    ADD_SPEN_ITEM "system/app/AirGlance"
    ADD_SPEN_ITEM "system/app/LiveDrawing"
    ADD_SPEN_ITEM "system/etc/default-permissions/default-permissions-com.samsung.android.service.aircommand.xml"
    ADD_SPEN_ITEM "system/etc/permissions/privapp-permissions-com.samsung.android.app.readingglass.xml"
    ADD_SPEN_ITEM "system/etc/permissions/privapp-permissions-com.samsung.android.service.aircommand.xml"
    ADD_SPEN_ITEM "system/etc/permissions/privapp-permissions-com.samsung.android.service.airviewdictionary.xml"
    ADD_SPEN_ITEM "system/etc/public.libraries-smps.samsung.txt"
    ADD_SPEN_ITEM "system/etc/sysconfig/airviewdictionaryservice.xml"
    ADD_SPEN_ITEM "system/media/audio/pensounds"
    ADD_SPEN_ITEM "system/priv-app/AirReadingGlass"
    ADD_SPEN_ITEM "system/priv-app/SmartEye"

    # Check SM-S948B libsmpsft.smps.samsung.so for Exynos 990 (ARMv8.2-A) ISA
    # compatibility before using it; fall back to dm3qxxx if ARMv8.3+/8.4+ ops appear.
    SPEN_SMPS_SRC=""
    if [ -n "$SPEN_DONOR_DIR" ] && [ -f "$SPEN_DONOR_DIR/system/system/lib64/libsmpsft.smps.samsung.so" ]; then
        SPEN_OBJDUMP="$(command -v llvm-objdump || command -v aarch64-linux-gnu-objdump || true)"
        if [ -n "$SPEN_OBJDUMP" ]; then
            if "$SPEN_OBJDUMP" -d "$SPEN_DONOR_DIR/system/system/lib64/libsmpsft.smps.samsung.so" 2>/dev/null \
                    | grep -qE '\b(retaa|retab|ldapur\w*|stlur\w*|ldraa|ldrab|pacga)\b'; then
                LOGW "- SM-S948B libsmpsft.smps.samsung.so uses ARMv8.3+/8.4+ ops; using dm3qxxx copy"
                SPEN_SMPS_SRC="dm3qxxx"
            else
                SPEN_SMPS_SRC="$SPEN_DONOR_DIR"
            fi
        else
            SPEN_SMPS_SRC="dm3qxxx"
        fi
    else
        SPEN_SMPS_SRC="dm3qxxx"
    fi
    ADD_TO_WORK_DIR "$SPEN_SMPS_SRC" "system" "system/lib64/libsmpsft.smps.samsung.so"

    if [ "$AIRCOMMAND_OVERRIDE" ]; then
        AIRCOMMAND_OVERRIDE_ROOT="${AIRCOMMAND_OVERRIDE%/system/priv-app/AirCommand/AirCommand.apk}"

        # AirCommand may already have been decoded from the source/dm3q build
        # by an earlier module or restored decode cache. If that tree remains,
        # BUILD_APKS rebuilds it after this raw APK copy and silently replaces
        # the compatibility package again.
        EVAL "rm -rf \"$APKTOOL_DIR/system/priv-app/AirCommand/AirCommand.apk\""

        LOG "- Installing platform/device AirCommand compatibility package as final override"
        ADD_TO_WORK_DIR "$AIRCOMMAND_OVERRIDE_ROOT" "system" \
            "system/priv-app/AirCommand/AirCommand.apk" \
            0 0 644 "u:object_r:system_file:s0"

        AIRCOMMAND_OVERRIDE_SHA256="$(sha256sum "$AIRCOMMAND_OVERRIDE" | cut -d " " -f 1)"
        AIRCOMMAND_INSTALLED_SHA256="$(sha256sum \
            "$WORK_DIR/system/system/priv-app/AirCommand/AirCommand.apk" | cut -d " " -f 1)"
        if [ "$AIRCOMMAND_OVERRIDE_SHA256" != "$AIRCOMMAND_INSTALLED_SHA256" ]; then
            LOGE "AirCommand compatibility package was overwritten after installation"
            return 1
        fi
        LOG "- Verified AirCommand compatibility package ($AIRCOMMAND_INSTALLED_SHA256)"
    else
        ADD_SPEN_ITEM "system/priv-app/AirCommand"
    fi

    # Preserve Note20 Ultra (c2s) S Pen hardware floating features so BLE Air
    # Actions, garage detection, and USP level match the physical stylus.
    TARGET_FF="$TARGET_FW_DIR/system/system/etc/floating_feature.xml"
    if [ -f "$TARGET_FF" ]; then
        for _ff_key in \
            "SEC_FLOATING_FEATURE_COMMON_CONFIG_BLE_SPEN_SPEC" \
            "SEC_FLOATING_FEATURE_COMMON_CONFIG_SPEN_SENSITIVITY_ADJUSTMENT" \
            "SEC_FLOATING_FEATURE_COMMON_SUPPORT_BLE_SPEN" \
            "SEC_FLOATING_FEATURE_COMMON_SUPPORT_SPEN_ALERT" \
            "SEC_FLOATING_FEATURE_FRAMEWORK_CONFIG_SPEN_GARAGE_SPEC" \
            "SEC_FLOATING_FEATURE_FRAMEWORK_CONFIG_SPEN_VERSION" \
            "SEC_FLOATING_FEATURE_SETTINGS_CONFIG_SPEN_FCC_ID"; do
            _ff_val="$(sed -n "s|.*<${_ff_key}>\(.*\)</${_ff_key}>.*|\1|p" "$TARGET_FF" | head -n 1)"
            if [ -n "$_ff_val" ]; then
                LOG "- Setting target S Pen feature ${_ff_key}=${_ff_val}"
                SET_FLOATING_FEATURE_CONFIG "$_ff_key" "$_ff_val"
            fi
        done
    fi
    LOG_STEP_OUT
else
    LOG "- SPen support not detected in target device. Ignoring."
fi

unset MODEL REGION TARGET_FW_DIR SPEN_DONOR_DIR _cand SPEN_OBJDUMP SPEN_SMPS_SRC \
    AIRCOMMAND_OVERRIDE AIRCOMMAND_OVERRIDE_ROOT AIRCOMMAND_OVERRIDE_SHA256 \
    AIRCOMMAND_INSTALLED_SHA256 TARGET_FF _ff_key _ff_val
unset -f ADD_SPEN_ITEM
