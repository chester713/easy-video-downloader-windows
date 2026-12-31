#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP_PATH="${EVD_APP_OUTPUT_PATH:-$ROOT/build/Easy Video Downloader.app}"
ARCH_MODE="${EVD_ARCHES:-universal}"

PREFLIGHT_DIR="$(mktemp -d)"
trap 'rm -rf "$PREFLIGHT_DIR"' EXIT
cat > "$PREFLIGHT_DIR/preflight.swift" <<'EOF'
import SwiftUI
struct SwiftUIMacroPreflightView: View {
    @State private var value = 0
    var body: some View { Text("\(value)") }
}
EOF
if ! swiftc -typecheck "$PREFLIGHT_DIR/preflight.swift" >"$PREFLIGHT_DIR/preflight.log" 2>&1; then
  echo "Error: SwiftUI macro preflight failed with the current toolchain." >&2
  echo "Full Xcode is required to build this app (Command Line Tools alone lacks SwiftUI macro plugins)." >&2
  echo "Install Xcode from the App Store (free; a paid Apple Developer account is NOT required), then run:" >&2
  echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  echo "  sudo xcodebuild -license accept" >&2
  echo "Or point DEVELOPER_DIR at your Xcode.app/Contents/Developer directory." >&2
  echo "Current xcode-select path: $(xcode-select -p 2>/dev/null || echo unknown)" >&2
  sed -n '1,12p' "$PREFLIGHT_DIR/preflight.log" >&2
  exit 1
fi

echo "Building Swift package ($CONFIG, arch=$ARCH_MODE)..."
if [ "$ARCH_MODE" = "native" ]; then
  swift build -c "$CONFIG"
  BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
else
  swift build -c "$CONFIG" --arch arm64 --arch x86_64
  BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --arch x86_64 --show-bin-path)"
fi

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  echo "Generating app icon..."
  TMP_ICON_DIR="$(mktemp -d)"
  swift "$ROOT/scripts/generate-icon.swift" "$TMP_ICON_DIR/icon-1024.png"
  ICONSET="$TMP_ICON_DIR/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for spec in "16:16x16" "32:16x16@2x" "32:32x32" "64:32x32@2x" "128:128x128" "256:128x128@2x" "256:256x256" "512:256x256@2x" "512:512x512" "1024:512x512@2x"; do
    px="${spec%%:*}"
    name="${spec#*:}"
    sips -z "$px" "$px" "$TMP_ICON_DIR/icon-1024.png" --out "$ICONSET/icon_${name}.png" >/dev/null
  done
  mkdir -p "$ROOT/Resources"
  iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
  rm -rf "$TMP_ICON_DIR"
fi

echo "Assembling $APP_PATH"
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BIN_DIR/EasyVideoDownloader" "$APP_PATH/Contents/MacOS/EasyVideoDownloader"
cp "$ROOT/Resources/AppIcon.icns" "$APP_PATH/Contents/Resources/AppIcon.icns"

cat > "$APP_PATH/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>Easy Video Downloader</string>
  <key>CFBundleExecutable</key>
  <string>EasyVideoDownloader</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>local.easyvideodownloader.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Easy Video Downloader</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>2</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticTermination</key>
  <false/>
</dict>
</plist>
PLIST

plutil -lint "$APP_PATH/Contents/Info.plist" >/dev/null

BIN_ARCHS="$(lipo -archs "$APP_PATH/Contents/MacOS/EasyVideoDownloader")"
if [ "$ARCH_MODE" != "native" ]; then
  case " $BIN_ARCHS " in
    *" arm64 "*) ;;
    *) echo "Error: universal build missing arm64 slice (got: $BIN_ARCHS)" >&2; exit 1 ;;
  esac
  case " $BIN_ARCHS " in
    *" x86_64 "*) ;;
    *) echo "Error: universal build missing x86_64 slice (got: $BIN_ARCHS)" >&2; exit 1 ;;
  esac
fi
echo "Binary architectures: $BIN_ARCHS"

codesign --force --sign - --timestamp=none "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

echo "Done: $APP_PATH"
du -sh "$APP_PATH"
