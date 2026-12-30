# shellcheck disable=SC2034
SKIPUNZIP=1

if ! ${ROM_OTA_ENABLED:-false} && ! $ROM_IS_OFFICIAL; then
    LOG "- OTA updates disabled. Skipping"
    return 0
fi

if [ ! -s "$SRC_DIR/security/unica_ota.x509.pem" ] || [ ! -s "$SRC_DIR/security/unica_ota.pk8" ]; then
    ABORT "OTA updates require security/unica_ota.{x509.pem,pk8}; run scripts/generate_ota_key.sh --help"
    return 1
fi

ADD_TO_WORK_DIR "$MODPATH" "system" "." 0 0 755 "u:object_r:system_file:s0"

# Rebuild with the same platform certificate as Settings (shared android.uid.system).
DECODE_APK "system" "system/priv-app/ChoiDujour/ChoiDujour.apk"
if [ -n "${ROM_OTA_URL:-}" ]; then
    SET_PROP "system" "ro.unica.ota_url" "$ROM_OTA_URL"
    EVAL "echo \"ro.unica.ota_url u:object_r:build_prop:s0 exact string\" >> \"$WORK_DIR/system/system/etc/selinux/plat_property_contexts\""
    APPLY_PATCH "system" "system/priv-app/ChoiDujour/ChoiDujour.apk" \
        "$MODPATH/ChoiDujour.apk/0001-Use-build-OTA-manifest.patch"
fi
APPLY_PATCH "system" "system/priv-app/ChoiDujour/ChoiDujour.apk" \
    "$MODPATH/ChoiDujour.apk/0002-Use-identity-encoding-for-download-size-checks.patch"
APPLY_PATCH "system" "system/priv-app/ChoiDujour/ChoiDujour.apk" \
    "$MODPATH/ChoiDujour.apk/0003-Prepare-package-before-recovery-reboot.patch"
APPLY_PATCH "system" "system/priv-app/ChoiDujour/ChoiDujour.apk" \
    "$MODPATH/ChoiDujour.apk/0004-Handle-empty-OTA-lists.patch"
APPLY_PATCH "system" "system/priv-app/ChoiDujour/ChoiDujour.apk" \
    "$MODPATH/ChoiDujour.apk/0005-Register-OTA-installation-in-the-bootloader-message.patch" || return 1

# Keep io.mesalabs.choidujour installed as a system app for future BURNinig ROM
# OTA rebranding, but strip launcher/Settings entry-point categories and skip
# all SecSettings injections so it stays hidden from Settings and App Drawer.
CHOIDUJOUR_MANIFEST="$APKTOOL_DIR/system/priv-app/ChoiDujour/ChoiDujour.apk/AndroidManifest.xml"
if [ -f "$CHOIDUJOUR_MANIFEST" ]; then
    LOG "- Hiding io.mesalabs.choidujour from Launcher and Settings UI"
    python3 - "$CHOIDUJOUR_MANIFEST" << 'PYEOF'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = re.sub(r'\s*<category android:name="android\.intent\.category\.LAUNCHER"\s*/>', '', text)
text = re.sub(r'\s*<category android:name="com\.android\.settings\.suggested\.category\.[^"]+"\s*/>', '', text)
text = re.sub(r'\s*<action android:name="com\.android\.settings\.action\.[^"]+"\s*/>', '', text)
open(path, "w", encoding="utf-8").write(text)
PYEOF
fi
unset CHOIDUJOUR_MANIFEST

# uncrypt's realpath(userdata) needs getattr before it can create block.map.
CHOIDUJOUR_SEPOLICY="$WORK_DIR/system/system/etc/selinux/plat_sepolicy.cil"
[ -s "$CHOIDUJOUR_SEPOLICY" ] || { ABORT "Missing platform SELinux policy"; return 1; }
if ! grep -qFx '(allow uncrypt userdata_block_device (blk_file (getattr)))' "$CHOIDUJOUR_SEPOLICY"; then
    printf '\n(allow uncrypt userdata_block_device (blk_file (getattr)))\n' >> "$CHOIDUJOUR_SEPOLICY" || return 1
fi
unset CHOIDUJOUR_SEPOLICY

LOG "- Patching /system/system/etc/security/otacerts.zip"
EVAL "rm \"$WORK_DIR/system/system/etc/security/otacerts.zip\""
EVAL "zip -q -j \"$WORK_DIR/system/system/etc/security/otacerts.zip\" \"$SRC_DIR/security/unica_ota.x509.pem\"" || return 1

LOG "- Keeping io.mesalabs.choidujour hidden from SecSettings (OTA hooks disabled)"
