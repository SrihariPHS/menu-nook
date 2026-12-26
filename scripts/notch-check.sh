#!/bin/zsh
# Uses the real notch, in an isolated copy: every button on every page, arrow keys, swipes with a
# still pointer, menus opening over it, where clicks land, and how fast it opens and shuts.
# Your data, clipboard, keyboard and pointer are never touched. Behind a lock screen it needs the
# display asleep: macOS stops updating where covered windows are solid while it is on.
#   scripts/notch-check.sh                  everything, about a minute after the build
#   PARTS="swipes menu" scripts/notch-check.sh
#   CONFIG=release PARTS=cost scripts/notch-check.sh    CPU as the app you install would use it
#   MINUTES=10 SECS=800 PARTS=web scripts/notch-check.sh   what open and put-away websites use (online)
#   PARTS=tandem scripts/notch-check.sh     the Tandem inside Nook, with a made-up screen: on, off, seen, killed, and next to the Tandem app
#   PARTS=off PHASE=after scripts/notch-check.sh   what is left when ClipSync and Tandem are off (scripts/off-check.sh runs it all)
#   CONFIG=release PARTS=long scripts/notch-check.sh    how long Nook holds things up with 500 to-dos and a full clipboard (MANY=2000)
#   PARTS=flick scripts/notch-check.sh      Flick's pill, with a stand-in for Flick
#   PARTS=share scripts/notch-check.sh      the shared tray, with two real ClipSyncs in the run's own folder
#   OUT=/tmp/pages PARTS=draw scripts/notch-check.sh    draws each page to a file
set -euo pipefail
root=${0:A:h}/..; root=${root:A}; w=$root/.build/notch-check; mkdir -p $w/runs
# BUILT=1 runs what was built last time.
A=$w/NotchCheck.app
if [[ -z ${BUILT:-} ]]; then
# Changed in a copy of its own first. Only what then differs from last time goes to where it is built, so only that is built again.
mkdir -p $w/next; rsync -a --delete $root/Package.swift $root/Sources $root/Tests $w/next/
cp $root/scripts/NotchCheck.swift $w/next/Sources/Nook/main.swift; cd $w/next
sed -i '' 's|FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)\[0\]|URL(fileURLWithPath: FileManager.default.currentDirectoryPath)|' Sources/NookCore/Support.swift
grep -q 'fileURLWithPath: FileManager.default.currentDirectoryPath' Sources/NookCore/Support.swift
grep -rl 'NSPasteboard.general' Sources/Nook | xargs sed -i '' 's/NSPasteboard.general/qaPasteboard/g'
# A paste is counted, never typed into whatever is in front.
sed -i '' 's/    static func pressPaste() {/    static var pastes = 0\n    static func pressPaste() {\n        pastes += 1; if true { return }/' Sources/Nook/Tools/Clipboard/ClipboardTool.swift; grep -q 'static var pastes' Sources/Nook/Tools/Clipboard/ClipboardTool.swift
grep -rl 'NSEvent.mouseLocation' Sources/Nook | grep -v main.swift | xargs sed -i '' 's/NSEvent.mouseLocation/qaPointer/g'
sed -i '' 's/NSApp.currentEvent?.type == .scrollWheel/(qaScrolling || NSApp.currentEvent?.type == .scrollWheel)/' Sources/Nook/Notch/Dial.swift
sed -i '' 's/config.websiteDataStore = .default()/config.websiteDataStore = .nonPersistent()/' Sources/Nook/Tools/Float/FloatWeb.swift
# The Tandem app you have open is never seen, used or stopped: a stand-in has another name.
sed -i '' 's/"com.srihari.tandem.desktop"/"app.nook.tandem-standin"/; s/"com.srihari.tandem-node"/"app.nook.no-such-job"/' Sources/Nook/Tools/MiniCast/Companion.swift Sources/Nook/Tools/MiniCast/Tandem.swift
grep -q tandem-standin Sources/Nook/Tools/MiniCast/Companion.swift; grep -q no-such-job Sources/Nook/Tools/MiniCast/Tandem.swift
# Nor do Tandem's windows take the keyboard from whoever is using this Mac.
sed -i '' 's/private func front() { NSApp.activate();/private func front() { if ProcessInfo.processInfo.environment["OUT"] == nil { window.alphaValue = 0.01; window.ignoresMouseEvents = true; window.orderFrontRegardless(); return }; NSApp.activate();/' Sources/Nook/Tools/MiniCast/TandemScreen.swift; grep -q orderFrontRegardless Sources/Nook/Tools/MiniCast/TandemScreen.swift
sed -i '' 's/        NSApp.activate()$/        if ProcessInfo.processInfo.environment["OUT"] != nil { NSApp.activate() }/' Sources/Nook/Tools/MiniCast/TandemWindows.swift; grep -q '"OUT"' Sources/Nook/Tools/MiniCast/TandemWindows.swift
cp $root/scripts/TandemWindowCheck.swift Sources/TandemWindow/Check.swift
sed -i '' 's/^            default: break$/            default: checked(d)/; s/^NSApplication.shared.run()/hush(); NSApplication.shared.run()/' Sources/TandemWindow/main.swift; grep -q 'checked(d)' Sources/TandemWindow/main.swift; grep -q '^hush' Sources/TandemWindow/main.swift
# Never your saved pairings.
sed -i '' 's/"app.nook.Nook.clipsync"/"app.nook.NotchCheck.clipsync"/' Sources/Nook/Tools/Clipboard/ClipSession.swift
# Your own clicks must not let go of what the test is holding.
sed -i '' 's/if let m = NSEvent.addGlobalMonitorForEvents(matching: held/if false, let m = NSEvent.addGlobalMonitorForEvents(matching: held/' Sources/Nook/Notch/LiveHand.swift
sed -i '' 's/static let takesRealEscape = true/static let takesRealEscape = false/' Sources/Nook/App/Hotkeys.swift
# A search never opens your browser.
sed -i '' 's/NSWorkspace.shared.open(url)/qaOpened.append(url)/' Sources/Nook/Notch/Pages/AllToolsPage.swift; grep -q 'qaOpened.append(url)' Sources/Nook/Notch/Pages/AllToolsPage.swift
cp $root/scripts/NotchCheckHooks.swift Sources/Nook/QAHooks.swift; cp $root/scripts/NotchCheckHelpers.swift Sources/Nook/QAHelpers.swift
python3 - <<'P'
import re
p='Sources/Nook/Notch/HoodSurface.swift'; s=open(p).read()
s=s.replace("        configuration.label\n            .contentShape(.rect)","        configuration.label\n            .modifier(QAProbe(pressed: configuration.isPressed))\n            .contentShape(.rect)",1)
assert "        label\n            .contentShape(.rect)" in s
s=s.replace("        label\n            .contentShape(.rect)","        label\n            .modifier(QAProbe(pressed: down))\n            .contentShape(.rect)",1)
s=s.replace("        .buttonStyle(SoftPress(scale: 0.88))","        .buttonStyle(SoftPress(scale: 0.88)).environment(\\.qaLabel, title)",1); open(p,'w').write(s)
p='Sources/Nook/Notch/Pages/ToolPages.swift'; s=open(p).read()
s=s.replace(".buttonStyle(SoftPress(scale: 0.94))",".buttonStyle(SoftPress(scale: 0.94)).environment(\\.qaLabel, option.label)",1); open(p,'w').write(s)
p='Sources/Nook/Notch/Pages/ClipboardPage.swift'; s=open(p).read()
s=s.replace('.buttonStyle(SoftPress(scale: 0.98))','.buttonStyle(SoftPress(scale: 0.98)).environment(\\.qaLabel, "row " + clip.title)',1); open(p,'w').write(s)
p='Sources/Nook/Notch/Pages/ClipboardPage.swift'; s=open(p).read()
s=s.replace('.menuStyle(.button).buttonStyle(SoftPress())','.menuStyle(.button).buttonStyle(SoftPress()).environment(\\.qaLabel, "menu")'); open(p,'w').write(s)
p='Sources/Nook/Notch/Pages/FloatPage.swift'; s=open(p).read()
s=s.replace('.menuStyle(.button).buttonStyle(SoftPress())','.menuStyle(.button).buttonStyle(SoftPress()).environment(\\.qaLabel, "menu")'); open(p,'w').write(s)
p='Sources/Nook/Notch/Dial.swift'; s=open(p).read()
s=s.replace(".buttonStyle(SoftPress(scale: 0.86))",".buttonStyle(SoftPress(scale: 0.86)).environment(\\.qaLabel, \"play\")",1); open(p,'w').write(s)
p='Sources/Nook/Notch/NotchRoot.swift'; s=open(p).read()
s=s.replace('.buttonStyle(SoftPress(scale: 0.92)).help("Put it back','.buttonStyle(SoftPress(scale: 0.92)).environment(\\.qaLabel, "Undo").help("Put it back',1)
s=s.replace('.buttonStyle(SoftPress()).accessibilityLabel(state.page == "options"','.buttonStyle(SoftPress()).environment(\\.qaLabel, "Back to Home").accessibilityLabel(state.page == "options"',1); open(p,'w').write(s)
p='Sources/Nook/Tools/Flick/FlickRow.swift'; s=open(p).read()
for scale, label in (("0.88","name"),("0.84",'"New Flick"'),("0.96",'"Open " + one.title')):
    assert s.count(".buttonStyle(SoftPress(scale: %s))"%scale)==1; s=s.replace(".buttonStyle(SoftPress(scale: %s))"%scale,".buttonStyle(SoftPress(scale: %s)).environment(\\.qaLabel, %s)"%(scale,label))
open(p,'w').write(s)
p='Sources/Nook/Tools/Flick/FlickPillContent.swift'; s=open(p).read()
assert s.count(".buttonStyle(SoftPress(scale: 0.95))")==1; s=s.replace(".buttonStyle(SoftPress(scale: 0.95))",".buttonStyle(SoftPress(scale: 0.95)).environment(\\.qaLabel, words)"); open(p,'w').write(s)
p='Sources/Nook/App/Hotkeys.swift'; s=open(p).read()
s=s.replace("func arrows(_ action: (@MainActor (UInt16) -> Void)?) {","func arrows(_ action: (@MainActor (UInt16) -> Void)?) {\n        if true { return }"); open(p,'w').write(s)
p='Sources/Nook/Notch/NotchStage.swift'; s=open(p).read()
s=s.replace("    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }\n}\n\nstruct HostedRoot","    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }\n    override func layout() { let t = CACurrentMediaTime(); super.layout(); let k = String(describing: Content.self); qaLayouts[k, default: (0, 0)].0 += 1; qaLayouts[k, default: (0, 0)].1 += CACurrentMediaTime() - t }\n}\n\nstruct HostedRoot",1); assert "qaLayouts" in s
s=s.replace("    // MARK: Pages\n","    var qaShown: Hosted<PageRoot>? { shown }\n    var qaParts: [(String, NSView)] { [(\"glass\", glass), (\"shade\", shade), (\"pages\", pages), (\"lead\", lead), (\"tail\", tail), (\"dock\", dock), (\"c0\", corners[0]), (\"c1\", corners[1])] }\n    var qaFloor: CGRect { floor.path?.boundingBox ?? .zero }\n    var qaPath: CGPath? { (mask.presentation() ?? mask).path }\n    // MARK: Pages\n",1); open(p,'w').write(s)
P
rsync -rc --delete $w/next/Package.swift $w/next/Sources $w/next/Tests $w/; cd $w
for product in Nook TandemWindow; do swift build --disable-index-store -c ${CONFIG:-debug} --product $product -Xswiftc -Xfrontend -Xswiftc -warn-long-expression-type-checking=1200 > build.log 2>&1 || { grep error: build.log | sort -u | head -30; exit 1; }; done
mkdir -p $A/Contents/MacOS
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>NotchCheck</string><key>CFBundleIdentifier</key><string>app.nook.NotchCheck</string><key>CFBundleName</key><string>NotchCheck</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' > $A/Contents/Info.plist
cp .build/${CONFIG:-debug}/Nook $A/Contents/MacOS/NotchCheck;
# A release is checked without the names build-app.sh takes out, as people get it.
slim() { [[ ${CONFIG:-debug} == debug ]] || strip -x $1 2>/dev/null; }; slim $A/Contents/MacOS/NotchCheck
codesign --force --sign - $A 2>/dev/null
$root/scripts/tandem-window.sh .build/${CONFIG:-debug}/TandemWindow $w/window app.nook.NotchCheck.tandem-window; slim $w/window/Tandem.app/Contents/MacOS/Tandem; codesign --force --sign - $w/window/Tandem.app 2>/dev/null
fi; cd $w
# Stands in for another app's menu.
print 'import AppKit
let a = NSApplication.shared; a.setActivationPolicy(.accessory)
let w = NSPanel(contentRect: NSRect(x: 40, y: 40, width: 60, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
w.level = .popUpMenu; w.alphaValue = 0.02; w.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }
a.run()' > menu.swift; [[ -x menu ]] || swiftc -o menu menu.swift
export MENU=$w/menu
# The real Tandem, with a made-up screen, a folder and an address of its own. Other parts have none.
export NOOK_TANDEM=
if [[ ${PARTS:-} == (tandem|off) ]]; then
  (cd $root && TANDEM_TEST=1 scripts/tandem.sh); [[ -x $root/build/tandem-test ]] || { print "There is no Tandem to check with."; exit 1; }
  export NOOK_TANDEM=$root/build/tandem-test NOOK_TANDEM_WINDOW=$w/window/Tandem.app/Contents/MacOS/Tandem TANDEM_PORT=${TANDEM_PORT:-48893}
fi
if [[ ${PARTS:-} == tandem ]]; then
  export TANDEM_APP=$w/Tandem.app
  pkill -f $TANDEM_APP/Contents/ 2>/dev/null || true; trap "pkill -f $TANDEM_APP/Contents/ 2>/dev/null || true" EXIT
  mkdir -p $TANDEM_APP/Contents/{MacOS,Resources}; cp $NOOK_TANDEM $TANDEM_APP/Contents/Resources/host
  print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Standin</string><key>CFBundleIdentifier</key><string>app.nook.tandem-standin</string><key>CFBundleName</key><string>Tandem stand-in</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > $TANDEM_APP/Contents/Info.plist
  [[ $TANDEM_APP/Contents/MacOS/Standin -nt $root/scripts/TandemStandin.swift ]] || swiftc -o $TANDEM_APP/Contents/MacOS/Standin $root/scripts/TandemStandin.swift
  codesign --force --deep --sign - $TANDEM_APP 2>/dev/null
fi
# The Flick you have open is never touched: there is a stand-in, or nothing there at all.
export FLICK_NOTCH_SOCKET=/tmp/nook-no-flick
if [[ ${PARTS:-} == *flick* ]]; then
  export FLICK_LOG=$w/flick.log FLICK_NOTCH_SOCKET=$w/flick.sock; python3 $root/scripts/flick-standin.py $FLICK_NOTCH_SOCKET $FLICK_LOG & standin=$!
  trap 'kill $standin 2>/dev/null || true' EXIT
fi
# Two real ClipSyncs, each with a folder of its own. Yours, and what it is paired with, are never opened.
if [[ ${PARTS:-} == *share* || ${PARTS:-} == off ]]; then (cd $root && scripts/clipsync.sh); [[ -x $root/build/clipsync ]] || { print "There is no ClipSync to check with."; exit 1; }; export NOOK_CLIPSYNC=$root/build/clipsync; else export NOOK_CLIPSYNC=; fi
bad=0; pids=()
run() { local code r=$(mktemp -d $w/runs/XXXXXX); cd $r; cp -R $A Check.app
  plutil -replace CFBundleIdentifier -string app.nook.NotchCheck.$1${TANDEM_PORT:+.$TANDEM_PORT} Check.app/Contents/Info.plist; codesign --force --sign - Check.app 2>/dev/null
  # DATA_FROM=<folder>: start from a copy of that data (to find what real use costs); MSL=1 records where memory came from. KEEP=1 keeps each run's folder (logs, data) afterwards.
  [[ -n ${DATA_FROM:-} ]] && cp -R "$DATA_FROM"/. $r/
  [[ $1 == (share|off) ]] && export CLIPSYNC_DIR=$r/mine
  [[ $1 == (tandem|off) ]] && export TANDEM_DATA_DIR=$r/tandem TANDEM_FILES_DIR=$r/files
  env ${MSL:+MallocStackLogging=1} MallocSpaceEfficient=1 PART=$1 perl -e "alarm ${SECS:-$([[ $1 == cost ]] && print 240 || print 110)}; exec @ARGV" $r/Check.app/Contents/MacOS/NotchCheck > log 2>&1 && code=0 || code=$?; print "== $1"; grep -v 'buttons$' log || true; cd $w; if [[ -n ${KEEP:-} ]]; then rm -rf $r/Check.app; else rm -rf $r; fi; return $code }
# A few at a time: timings mean little on a busy Mac.
# The pretend menu closes every open notch, as a real one would, so it runs by itself.
# Map and reach run by themselves: another copy can close their notch (a menu opening) or take the keyboard at the same moment.
batches=("arrows swipes acts" "map" "reach" "routes" "cost" "motion press" "settings logic" "live wings" "hand" "strip" "menu"); [[ -n ${PARTS:-} ]] && batches=("$PARTS")
[[ ${PARTS:-} == build ]] && exit 0
for batch in $batches; do
  pids=(); for p in ${=batch}; do run $p & pids+=($!); done
  for p in $pids; do wait $p || bad=1; done
done
(( bad )) && { print "Something failed."; exit 1 }; print "All good."
