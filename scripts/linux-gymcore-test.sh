#!/bin/bash
# Runs GymCore's tests on Linux (no Mac needed). GymCore imports CryptoKit, which Linux lacks, so this copies the
# package to a scratch folder, drops `import CryptoKit` and adds a SHA256 stand-in (scripts/linux/LinuxSHA256Shim.swift.txt).
# Needs Swift 6.2 on PATH, e.g.:
#   curl -sL https://download.swift.org/swift-6.2-release/ubuntu2404/swift-6.2-RELEASE/swift-6.2-RELEASE-ubuntu24.04.tar.gz | tar xz -C /opt
#   mv /opt/swift-6.2-RELEASE-ubuntu24.04 /opt/swift && export PATH=/opt/swift/usr/bin:$PATH
# Usage: scripts/linux-gymcore-test.sh [swift test args, e.g. --filter RampProgression]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/ios/Packages/GymCore
DST=$ROOT/ios/Packages/GymCoreLinux  # inside ios/Packages: tests find fixtures by relative path; git-ignored
mkdir -p "$DST"
rm -rf "$DST/Sources" "$DST/Tests"
cp -r "$SRC/Sources" "$SRC/Tests" "$DST/"
cp "$ROOT/scripts/linux/LinuxSHA256Shim.swift.txt" "$DST/Sources/GymCore/LinuxSHA256Shim.swift"
grep -rl '^import CryptoKit$' "$DST/Sources" | xargs -r sed -i 's/^import CryptoKit$//'
cat > "$DST/Package.swift" <<'PKG'
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GymCore",
    products: [.library(name: "GymCore", targets: ["GymCore"])],
    targets: [
        .target(name: "GymCore"),
        .testTarget(name: "GymCoreTests", dependencies: ["GymCore"]),
    ]
)
PKG
cd "$DST" && swift test "$@"
