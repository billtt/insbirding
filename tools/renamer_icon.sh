#!/bin/sh
set -eu
# Build the Mac icon from the app's existing bird artwork.
icons="$DERIVED_FILE_DIR/InsBirding.iconset"
mkdir -p "$icons" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        /usr/bin/sips -z "$pixels" "$pixels" "$SCRIPT_INPUT_FILE_0" --out "$icons/icon_${size}x${size}$suffix.png" > /dev/null
    done
done
/usr/bin/iconutil -c icns -o "$SCRIPT_OUTPUT_FILE_0" "$icons"
