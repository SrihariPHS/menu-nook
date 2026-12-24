#!/bin/zsh
# Run in a logged-in macOS session. No running Nook instance or online media required.
set -euo pipefail
cd "${0:A:h}/.."
built=$PWD/.build/float-check
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to generate the silent test video." >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/nook-float.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# Replace only the disposable copy's entry point. Do not launch Nook's usual tools or load its data.
# It is changed here first. Only what then differs from last time goes to where it is built, so only that is built again.
mkdir -p "$work/next" "$built"
cp -R Package.swift Sources Tests "$work/next/"
cp scripts/FloatCheck.swift "$work/next/Sources/Nook/main.swift"
cd "$work/next"
# Real drags and timers schedule writes. Confine the disposable build to its own
# directory, WebKit session and pasteboard, even if a test starts a whole tool.
sed -i '' 's|FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)\[0\]|URL(fileURLWithPath: FileManager.default.currentDirectoryPath)|' Sources/NookCore/Support.swift
sed -i '' 's/config.websiteDataStore = .default()/config.websiteDataStore = .nonPersistent()/' Sources/Nook/Tools/Float/FloatWeb.swift
# Unrelated clicks in other apps must not dismiss the isolated test windows.
sed -i '' 's/if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks/if false, let m = NSEvent.addGlobalMonitorForEvents(matching: clicks/' Sources/Nook/Notch/NotchController.swift
# NO_CAMERA=1: act as a screen without a camera and a 24-point menu bar, with the island off to the left of the
# real camera so it can be seen (ONLY=looks photographs it).
if [[ -n "${NO_CAMERA:-}" ]]; then
  sed -i '' 's/    var nookCutout: NSRect? {/    var nookCutout: NSRect? { if true { return nil };/' Sources/Nook/Notch/NotchController.swift
  sed -i '' 's/let bar = screen.maxY - visible.maxY/let bar: CGFloat = 24/;s/let x = (visible.minX + travel/let x = (visible.minX - 330 + travel/' Sources/NookCore/NotchLayout.swift
  grep -q 'visible.minX - 330' Sources/NookCore/NotchLayout.swift
fi
sed -i '' 's/static let takesRealEscape = true/static let takesRealEscape = false/' Sources/Nook/App/Hotkeys.swift
grep -q 'fileURLWithPath: FileManager.default.currentDirectoryPath' Sources/NookCore/Support.swift
grep -q 'config.websiteDataStore = .nonPersistent()' Sources/Nook/Tools/Float/FloatWeb.swift
sed -i '' 's/NSPasteboard.general/qaPasteboard/g' Sources/Nook/Tools/Clipboard/ClipboardTool.swift
sed -i '' 's/let board = NSPasteboard.general/let board = qaPasteboard/' Sources/Nook/Tools/Float/FloatTool.swift
grep -q 'let pb = qaPasteboard' Sources/Nook/Tools/Clipboard/ClipboardTool.swift
grep -q 'let board = qaPasteboard' Sources/Nook/Tools/Float/FloatTool.swift
rsync -rc --delete Package.swift Sources Tests "$built/"
# It runs in a folder of its own, which starts empty every time and goes afterwards.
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
swift build --package-path "$built" --disable-index-store --product Nook > build.log 2>&1 || { tail -80 build.log; exit 1; }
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
cp "$(swift build --package-path "$built" --show-bin-path)/Nook" NookQA.app/Contents/MacOS/NookQA
codesign --force --sign - NookQA.app
# It opens windows and types into them, so it can wait until nobody is at the Mac.
if [[ -n ${WAIT_IDLE:-} ]]; then
  until (( $(ioreg -c IOHIDSystem | awk '/HIDIdleTime/{print $NF; exit}') / 1000000000 >= WAIT_IDLE )); do sleep 15; done
fi
# Windows that move with the display need it awake, even behind a lock screen.
caffeinate -u -t 5 & caffeinate -d -w $$ &
NookQA.app/Contents/MacOS/NookQA
