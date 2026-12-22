#!/bin/bash
# Runs the Windows build without Windows: a stand-in for its hands (`Pretend.swift`), in a container of its own that is thrown away.
#   scripts/windows/pretend.sh                                             every page, once
#   scripts/windows/pretend.sh "link=nook://notch;wait=1;type=25m tea;key=13;say;quit"     steps, acted out
# Needs Docker, and Swift's static Linux SDK (`swift sdk list`; SWIFT and SDK_FLAGS say where they are if not in the usual place).
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/build/pretend arch=$(uname -m); arch=${arch/arm64/aarch64}
NOOK_PORT=bare "${SWIFT:-swift}" build --scratch-path "$out/swift" ${SDK_FLAGS:-} --swift-sdk "$arch-swift-linux-musl" -Xswiftc -gnone
mkdir -p "$out/run"; cp "$(find "$out/swift" -name Nook -type f -perm +111 -not -path '*.build/*' | head -1)" "$out/run/Nook"
if [[ -n ${1:-} ]]; then data=/data/nook with=(-e "NOOK_PLAY=$1"); else data=/data/nook-shots with=(-e NOOK_SHOTS=/data/nook-shots); fi
docker run --rm -v "$out/run:/n:ro" --tmpfs /data -e HOME=/data -e NOOK_DATA=$data "${with[@]}" alpine:3.22 \
  sh -c "mkdir -p $data; echo '{\"general.onboarded\":true}' > $data/settings.json; timeout 240 /n/Nook"
