#!/usr/bin/env bash
# Copy built THL CSC physical partition images into the flashable ZIP root.
for _csc_img in "prism.img" "optics.img"; do
    if [ -f "$TMP_DIR/$_csc_img" ]; then
        LOG "- $_csc_img already staged in ZIP workspace"
    elif [ -f "$WORK_DIR/csc/$_csc_img" ]; then
        LOG "- Copying $_csc_img into flashable ZIP"
        cp -a "$WORK_DIR/csc/$_csc_img" "$TMP_DIR/$_csc_img" || exit 1
    else
        LOGE "Missing THL CSC image: $WORK_DIR/csc/$_csc_img"
        exit 1
    fi
done
unset _csc_img
