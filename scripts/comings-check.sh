#!/bin/zsh
# Nook notices apps that live in the menu bar opening and closing. macOS sends no notice for those, and Nook once waited
# for one: Flick opened and Nook said "Opening Flick…" for ever. A tiny app of each kind is opened behind your windows.
set -euo pipefail
root=${0:A:h:h}; w=$(mktemp -d); trap 'rm -rf $w' EXIT
print 'import AppKit
DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApplication.shared.terminate(nil) }
NSApplication.shared.run()' > $w/app.swift
print 'import AppKit
@main struct Check { static func main() {
  let app = NSApplication.shared; app.setActivationPolicy(.accessory)
  var heard: [String] = []
  for name in [AppComings.opened, AppComings.closed] {
    _ = AppComings.center.addObserver(forName: name, object: nil, queue: .main) { note in
      let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? ""
      if id.hasPrefix("nook.comings.") { MainActor.assumeIsolated { heard.append(name.rawValue.split(separator: ".").last! + " " + id.dropFirst(13)) } }
    }
  }
  let quiet = NSWorkspace.OpenConfiguration(); quiet.activates = false
  for path in CommandLine.arguments.dropFirst() { NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: quiet) }
  DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
    let want = ["opened dock", "opened menubar", "closed dock", "closed menubar"], missing = want.filter { !heard.contains($0) }
    print(missing.isEmpty ? "ok   apps with and without a Dock icon are noticed coming and going" : "FAIL not noticed: \(missing). Heard: \(heard)")
    exit(missing.isEmpty ? 0 : 1)
  }
  app.run()
} }' > $w/check.swift
swiftc $w/app.swift -o $w/app & swiftc -swift-version 5 -default-isolation MainActor -parse-as-library $w/check.swift $root/Sources/Nook/App/AppComings.swift -o $w/check & wait
for kind in dock menubar; do
  a=$w/$kind.app/Contents; mkdir -p $a/MacOS; cp $w/app $a/MacOS/app
  print "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>nook.comings.$kind</string><key>CFBundleExecutable</key><string>app</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><$([[ $kind == menubar ]] && print true || print false)/></dict></plist>" > $a/Info.plist
  codesign -fs - $w/$kind.app 2>/dev/null
done
$w/check $w/dock.app $w/menubar.app
