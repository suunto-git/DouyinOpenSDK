#!/bin/bash
#
# Repacks the vendored DouyinOpenSDK device binary as Sources/DouyinOpenSDK.xcframework, which
# Package.swift uses as its binary target. Run it again whenever the vendored SDK changes.
#
# The SDK has no arm64 simulator slice, but Xcode fails a simulator build when a binary
# target lacks one. The simulator slice is therefore an empty stub: host apps must keep
# every use of the SDK inside `#if !targetEnvironment(simulator)`.
#
# Usage: ./make-xcframework.sh

set -euo pipefail

cd "$(dirname "$0")"

NAME=DouyinOpenSDK
OUTPUT="Sources/$NAME.xcframework"
SIMULATOR_MIN_IOS=16.0

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

DEVICE="$WORK/device/$NAME.framework"
SIMULATOR="$WORK/simulator/$NAME.framework"

write_info_plist() {
    local framework="$1" bundle_id="$2" version="$3" platform="$4" min_ios="$5"
    cat > "$framework/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$NAME</string>
	<key>CFBundleIdentifier</key>
	<string>$bundle_id</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$NAME</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>$version</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>$platform</string>
	</array>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>$min_ios</string>
</dict>
</plist>
EOF
}

# Device slice
mkdir -p "$(dirname "$DEVICE")"
cp -R "$NAME.framework" "$DEVICE"
lipo -thin arm64 "$NAME.framework/$NAME" -output "$DEVICE/$NAME"
# The vendored framework has no Info.plist, and an embedded framework needs one.
write_info_plist "$DEVICE" com.bytedance.DouyinOpenSDK 4.1.17 iPhoneOS 9.0

# Simulator stub
mkdir -p "$SIMULATOR/Headers" "$SIMULATOR/Modules"
echo "// Empty iOS Simulator stub for $NAME." > "$SIMULATOR/Headers/$NAME.h"
cat > "$SIMULATOR/Modules/module.modulemap" <<EOF
framework module $NAME {
  umbrella header "$NAME.h"
  export *
}
EOF
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw "$DEVICE/Info.plist")"
write_info_plist "$SIMULATOR" "$BUNDLE_ID" 1.0 iPhoneSimulator "$SIMULATOR_MIN_IOS"

echo "static const int ${NAME}_simulator_stub = 0;" > "$WORK/stub.c"
for arch in arm64 x86_64; do
    xcrun --sdk iphonesimulator clang -c -arch "$arch" \
        -mios-simulator-version-min="$SIMULATOR_MIN_IOS" \
        "$WORK/stub.c" -o "$WORK/stub-$arch.o"
    xcrun ar crs "$WORK/stub-$arch.a" "$WORK/stub-$arch.o"
done
lipo -create "$WORK/stub-arm64.a" "$WORK/stub-x86_64.a" -output "$SIMULATOR/$NAME"

find "$WORK" -name .DS_Store -delete
rm -rf "$OUTPUT"
mkdir -p Sources
xcodebuild -create-xcframework \
    -framework "$DEVICE" \
    -framework "$SIMULATOR" \
    -output "$OUTPUT"
