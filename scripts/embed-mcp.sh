#!/bin/sh
# Build the cameraman-mcp SwiftPM executable and embed it in the app bundle at
# Contents/Helpers/, signed with the app's identity. Run as an Xcode build phase
# on the CameramanApp target (after Resources). Requires
# ENABLE_USER_SCRIPT_SANDBOXING = NO so swift build can run and write the binary.
set -eu

MCP_DIR="$SRCROOT/../MCPServer"
HELPERS_DIR="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
DEST="$HELPERS_DIR/cameraman-mcp"

if [ ! -d "$MCP_DIR" ]; then
    echo "warning: MCPServer not found at $MCP_DIR — skipping MCP embed"
    exit 0
fi

# Release ships a universal helper (the app itself is arm64 + x86_64); Debug builds native only.
# If xcodebuild restricts ARCHS to a single arch (e.g. CI with ARCHS=arm64), build native to match the
# app: `swift build --arch arm64 --arch x86_64` fails on Xcode 26.3 with the WhisperKit dependency graph.
ARCH_FLAGS=""
if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
    BUILD_ARCHS=" ${ARCHS:-arm64 x86_64} "
    case "$BUILD_ARCHS" in
        *" arm64 "*) case "$BUILD_ARCHS" in *" x86_64 "*) ARCH_FLAGS="--arch arm64 --arch x86_64" ;; esac ;;
    esac
fi

echo "Building cameraman-mcp (release${ARCH_FLAGS:+, universal})…"
# shellcheck disable=SC2086
xcrun swift build -c release $ARCH_FLAGS --package-path "$MCP_DIR" --product cameraman-mcp

# shellcheck disable=SC2086
BUILT="$(xcrun swift build -c release $ARCH_FLAGS --package-path "$MCP_DIR" --product cameraman-mcp --show-bin-path)/cameraman-mcp"
if [ ! -f "$BUILT" ]; then
    echo "error: built MCP binary not found at $BUILT"
    exit 1
fi

if [ -n "$ARCH_FLAGS" ]; then
    ARCHS_FOUND="$(lipo -archs "$BUILT")"
    case "$ARCHS_FOUND" in
        *arm64*x86_64*|*x86_64*arm64*) ;;
        *) echo "error: Release helper is not universal ($ARCHS_FOUND)"; exit 1 ;;
    esac
fi

mkdir -p "$HELPERS_DIR"
cp -f "$BUILT" "$DEST"

# Nested executables must be signed individually (hardened runtime; the outer app signature then
# seals this). A real identity needs a secure timestamp or notarization rejects the helper; the
# ad-hoc identity ("-", Debug) cannot take one and must skip it.
IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then
    codesign --force --options runtime --timestamp=none --sign - "$DEST"
else
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$DEST"
fi
echo "Embedded MCP server at $DEST"

# The LGPL ffmpeg that opens formats macOS can't (scripts/build-ffmpeg.sh). Optional in Debug: without it the
# app falls back to a Homebrew ffmpeg. Signed like the MCP helper.
FFMPEG_SRC="$SRCROOT/../Vendor/ffmpeg/ffmpeg"
if [ -x "$FFMPEG_SRC" ]; then
    if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
        case "$(lipo -archs "$FFMPEG_SRC")" in
            *arm64*x86_64*|*x86_64*arm64*) ;;
            *) echo "error: Vendor/ffmpeg/ffmpeg is not universal; rebuild it with scripts/build-ffmpeg.sh"; exit 1 ;;
        esac
    fi
    # An ffmpeg built before GIF support would silently leave GIFs to ImageIO (2+ GB).
    if [ "${CONFIGURATION:-Debug}" = "Release" ] && ! "$FFMPEG_SRC" -hide_banner -muxers 2>/dev/null | grep -q " gif "; then
        echo "error: Vendor/ffmpeg/ffmpeg has no GIF writer; rebuild it with scripts/build-ffmpeg.sh"
        exit 1
    fi
    cp -f "$FFMPEG_SRC" "$HELPERS_DIR/ffmpeg"
    if [ "$IDENTITY" = "-" ]; then
        codesign --force --options runtime --timestamp=none --sign - "$HELPERS_DIR/ffmpeg"
    else
        codesign --force --options runtime --timestamp --sign "$IDENTITY" "$HELPERS_DIR/ffmpeg"
    fi
    echo "Embedded ffmpeg at $HELPERS_DIR/ffmpeg"
    # LGPL: the app must name the ffmpeg it ships. Credits.rtf feeds the About panel and the Settings link.
    CREDITS="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Credits.rtf"
    FFMPEG_VERSION="$(cat "$SRCROOT/../Vendor/ffmpeg/VERSION")"
    if ! grep -q "FFmpeg $FFMPEG_VERSION" "$CREDITS" 2>/dev/null; then
        echo "error: Credits.rtf does not name FFmpeg $FFMPEG_VERSION (CameramanApp/CameramanApp/Credits.rtf)"
        exit 1
    fi
elif [ "${CONFIGURATION:-Debug}" = "Release" ]; then
    echo "error: Vendor/ffmpeg/ffmpeg is missing; run make ffmpeg"
    exit 1
fi
