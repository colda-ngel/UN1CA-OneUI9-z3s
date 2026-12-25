# Property identifying the UN1CA version
SET_PROP "system" "ro.unica.version" "$ROM_VERSION"
EVAL "echo \"ro.unica.version u:object_r:build_prop:s0 exact string\" >> \"$WORK_DIR/system/system/etc/selinux/plat_property_contexts\""

# Property identifying the UN1CA build time
SET_PROP "system" "ro.unica.timestamp" "$ROM_BUILD_TIMESTAMP"
EVAL "echo \"ro.unica.timestamp u:object_r:build_prop:s0 exact string\" >> \"$WORK_DIR/system/system/etc/selinux/plat_property_contexts\""

# Property identifying the device codename UN1CA is being built for
SET_PROP "system" "ro.unica.device" "$TARGET_CODENAME"
EVAL "echo \"ro.unica.device u:object_r:build_prop:s0 exact string\" >> \"$WORK_DIR/system/system/etc/selinux/plat_property_contexts\""

# ro.unica.commit and ro.unica.fingerprint are stamped by
# scripts/internal/stamp_build_info.sh on every build (including reused work
# dirs), so they always carry the commit the image was built from.

# Enforce Android Security Patch Level 2026-12-05 (December 5, 2026)
SET_PROP "system" "ro.build.version.security_patch" "2026-12-05"
SET_PROP_IF_DIFF "system" "ro.system.build.version.security_patch" "2026-12-05"
SET_PROP_IF_DIFF "system" "ro.build.version.real_security_patch" "2026-12-05"
for _part in "product" "odm"; do
    if [ -f "$WORK_DIR/$_part/etc/build.prop" ]; then
        SET_PROP_IF_DIFF "$_part" "ro.${_part}.build.version.security_patch" "2026-12-05"
        SET_PROP_IF_DIFF "$_part" "ro.build.version.security_patch" "2026-12-05"
    fi
done
if [ -f "$WORK_DIR/system/system/system_ext/etc/build.prop" ]; then
    sed -i -E 's/^(ro\.(system_ext\.build|build)\.version\.security_patch)=.*/\1=2026-12-05/' \
        "$WORK_DIR/system/system/system_ext/etc/build.prop"
fi
unset _part
