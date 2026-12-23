#!/bin/sh
# Xcode declares every input and output for this phase. Never run downloaded
# code during the build or search the machine for an encoder.
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

fail() {
    echo "error: $*" >&2
    exit 1
}

output="$SCRIPT_OUTPUT_FILE_0"
[ "$output" = "$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/ffmpeg" ] || fail "Unexpected encoder destination."
work=$(mktemp -d "$TEMP_DIR/miFlicks-encoder.XXXXXX")
trap 'rm -rf "$work"' EXIT

set --
for arch in $ARCHS; do
    case "$arch" in
        arm64)
            archive="$SCRIPT_INPUT_FILE_2"
            digest="bc18dd239c4e699e080f0d92d3707004a160da54e12f8d4946e4145080143d40"
            ;;
        x86_64)
            archive="$SCRIPT_INPUT_FILE_3"
            digest="1d6e304464619a50c36dfc9a6a2f08bc124cef7f7901fa66158b9d5df1da9be2"
            ;;
        *) fail "No bundled M4V encoder for $arch." ;;
    esac
    slice="$work/$arch"
    gzip -dc "$archive" > "$slice" || fail "Cannot unpack the $arch encoder. Restore Tools/FFmpeg from Git."
    actual=$(shasum -a 256 < "$slice")
    [ "${actual%% *}" = "$digest" ] || fail "The $arch encoder checksum is invalid. Restore Tools/FFmpeg from Git."
    lipo "$slice" -verify_arch "$arch" || fail "The encoder does not contain $arch."
    set -- "$@" "$slice"
done
case "$#" in
    1) mv "$1" "$work/ffmpeg" ;;
    2) lipo -create "$@" -output "$work/ffmpeg" ;;
    *) fail "Expected a native or universal macOS build." ;;
esac

identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
set -- --force --sign "$identity" --timestamp=none --entitlements "$SCRIPT_INPUT_FILE_1"
if [ "$identity" != "-" ]; then
    set -- "$@" --options runtime
fi
chmod 755 "$work/ffmpeg"
codesign "$@" "$work/ffmpeg"
codesign --verify --strict "$work/ffmpeg"

mkdir -p "$(dirname "$output")" "$(dirname "$SCRIPT_OUTPUT_FILE_1")"
# Replace the inode so an incremental rebuild never reuses a signed file in place.
rm -f "$output"
cp "$work/ffmpeg" "$output"
cp "$SCRIPT_INPUT_FILE_4" "$SCRIPT_OUTPUT_FILE_1"
cp "$SCRIPT_INPUT_FILE_5" "$SCRIPT_OUTPUT_FILE_2"
