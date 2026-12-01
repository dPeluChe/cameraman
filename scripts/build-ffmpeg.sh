#!/bin/bash
# Builds the small ffmpeg Cameraman ships in Contents/Helpers to open video and audio macOS can't (MKV, WebM,
# AVI, MXF, Ogg…) and to write GIFs. LGPL only (no GPL or non-free parts), universal (arm64 + x86_64), with the container readers,
# the decoders macOS lacks, a .mov writer and Apple's hardware encoder; nothing else.
#   ./scripts/build-ffmpeg.sh [version]    writes Vendor/ffmpeg/ffmpeg (git-ignored) and Vendor/ffmpeg/VERSION
# Rerun with a newer version for security fixes. `make release` runs it when the binary is missing.
set -euo pipefail
VERSION="${1:-9.1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Vendor/ffmpeg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cd "$WORK"
curl -fsSLO "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz"
tar xf "ffmpeg-$VERSION.tar.xz"

build() {
  local arch="$1"; shift
  mkdir "build-$arch" && cd "build-$arch"
  # A fixed prefix: configure writes it into the program, and a build folder's path would carry the user name.
  "../ffmpeg-$VERSION/configure" \
    --prefix=/usr/local --arch="$arch" --cc="clang -arch $arch" --target-os=darwin --enable-cross-compile \
    --disable-everything --disable-autodetect --disable-doc --disable-debug --disable-network \
    --disable-ffplay --disable-ffprobe --enable-ffmpeg --enable-small --disable-shared --enable-static \
    --enable-videotoolbox --enable-zlib --enable-audiotoolbox \
    --enable-protocol=file,pipe \
    --enable-demuxer=image2,matroska,webm_dash_manifest,avi,flv,asf,mpegts,mpegps,mxf,ogg,mov,wav,flac,mp3,aac,ac3,eac3,dv,mpegvideo,h264,hevc,m4v \
    --enable-muxer=mov,gif,image2 \
    --enable-parser=h264,hevc,aac,ac3,dca,mlp,mpegaudio,mpegvideo,vp8,vp9,av1,opus,vorbis,flac,dnxhd \
    --enable-bsf=aac_adtstoasc,extract_extradata,vp9_superframe,h264_mp4toannexb,hevc_mp4toannexb \
    --enable-decoder=png,mpeg1video,mpeg2video,mpeg4,msmpeg4v3,wmv2,wmv3,vc1,dnxhd,vp8,vp9,theora,h264,hevc,dvvideo,flv,vorbis,opus,mp2,mp3,ac3,eac3,dca,truehd,flac,aac,wmav2,pcm_s16le,pcm_s24le,pcm_s32le,pcm_s16be,pcm_s24be,pcm_bluray,pcm_dvd \
    --enable-encoder=h264_videotoolbox,hevc_videotoolbox,aac,pcm_s16le,gif,png \
    --enable-filter=scale,format,aresample,aformat,null,anull,setpts,asetpts,palettegen,paletteuse \
    --enable-swscale --enable-swresample \
    $([ "$arch" = x86_64 ] && echo --disable-x86asm) \
    --extra-cflags="-Os -mmacosx-version-min=13.0" --extra-ldflags="-Wl,-dead_strip -mmacosx-version-min=13.0" \
    >/dev/null
  make -j"$(sysctl -n hw.ncpu)" ffmpeg >/dev/null
  cd ..
}

build arm64
build x86_64
lipo -create build-arm64/ffmpeg build-x86_64/ffmpeg -output ffmpeg
strip -x ffmpeg

# Nothing from this Mac in the program: no home folder, temporary folder or user name.
if strings -a ffmpeg | grep -E "/Users/|/private/var/|/var/folders/|$USER"; then
  echo "The build has a local path in it (above); not copied." >&2
  exit 1
fi
# Only system libraries: a dylib from Homebrew or /usr/local would be missing on users' Macs.
if otool -L ffmpeg | grep -vE ":$" | grep -vE "^[[:space:]]*(/usr/lib/|/System/Library/)"; then
  echo "The build links a library outside the system (above); not copied." >&2
  exit 1
fi
if strings -a ffmpeg | grep -qE -- "--enable-gpl|--enable-nonfree"; then
  echo "GPL or non-free parts are enabled; not copied." >&2
  exit 1
fi

mkdir -p "$OUT"
cp ffmpeg "$OUT/ffmpeg"
echo "$VERSION" > "$OUT/VERSION"
lipo -archs "$OUT/ffmpeg"
ls -la "$OUT/ffmpeg"
