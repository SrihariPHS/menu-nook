#!/bin/zsh
# Run in a logged-in macOS session. No running Nook instance or online media required.
set -euo pipefail
cd "${0:A:h}/.."
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to generate the silent test video." >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/nook-float.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# Replace only the disposable copy's entry point. Do not launch Nook's usual tools or load its data.
cp -R Package.swift Sources Tests "$work/"
cp scripts/FloatCheck.swift "$work/Sources/Nook/main.swift"
cd "$work"
ffmpeg -nostdin -loglevel error -f lavfi -i color=c=navy:s=640x360:r=15 -t 30 -an -c:v libx264 -pix_fmt yuv420p -movflags +faststart clip.mp4
ffmpeg -nostdin -loglevel error -i clip.mp4 -frames:v 1 -c:v copy -bsf:v h264_mp4toannexb -f h264 frame.h264
cat > clip.srt <<'SRT'
1
00:00:00,100 --> 00:00:04,000
First line from a file.

2
00:00:04,500 --> 00:00:30,000
Second line, <i>styled</i>,
and it wraps onto two lines.
SRT
swift build --product Nook > build.log 2>&1 || { tail -80 build.log; exit 1; }
mkdir -p NookQA.app/Contents/MacOS
cat > NookQA.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NookQA</string>
<key>CFBundleIdentifier</key><string>app.nook.FloatCheck</string>
<key>CFBundleName</key><string>NookQA</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
cp "$(swift build --show-bin-path)/Nook" NookQA.app/Contents/MacOS/NookQA
codesign --force --sign - NookQA.app
NookQA.app/Contents/MacOS/NookQA
