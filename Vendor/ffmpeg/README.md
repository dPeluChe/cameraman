# ffmpeg (LGPL)

`ffmpeg` here is built by `scripts/build-ffmpeg.sh` (git-ignored; `make ffmpeg` builds it) and copied into
`Contents/Helpers/` by `scripts/embed-mcp.sh`. `VERSION` is the release it was built from.

FFmpeg is licensed under the GNU LGPL 2.1 or later (https://ffmpeg.org/legal.html). The build enables no GPL or
non-free parts; the source is https://ffmpeg.org/releases/ffmpeg-<VERSION>.tar.xz with the configure options in the
script. Cameraman runs it as a separate program and does not link it.
