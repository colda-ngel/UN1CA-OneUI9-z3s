#!/usr/bin/env bash
SKIPUNZIP=1

MALI_LIB="$WORK_DIR/vendor/lib64/egl/libGLES_mali.so"
GRALLOC_LIB="$WORK_DIR/vendor/lib64/hw/gralloc.exynos990.so"

if [ ! -f "$MALI_LIB" ] || [ ! -f "$GRALLOC_LIB" ]; then
    LOGW "- Mali or gralloc library missing; skipping P010 mapping fix"
    unset MALI_LIB GRALLOC_LIB
    return 0
fi

LOG "- Applying Exynos 990 Mali P010 mapping fix for c2s"
python3 "$MODPATH/fix_p010_mapping_c2s.py" "$MALI_LIB" "$GRALLOC_LIB" || {
    ABORT "Exynos 990 Mali P010 mapping fix failed"
    return 1
}

unset MALI_LIB GRALLOC_LIB
