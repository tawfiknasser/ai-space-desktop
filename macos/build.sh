#!/bin/bash
# Builds "AI Space.app", a native macOS window for AI Space.
# Usage: macos/build.sh [--out DIR] [--repo PATH] [--install]
#   --out      where to put the app (default: build/)
#   --repo     AI Space (cli-manager) checkout the app starts
#              (default: $AI_SPACE_REPO, else ~/cli-manager)
#   --install  also copy the app to ~/Applications
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${AI_SPACE_REPO:-$HOME/cli-manager}"
OUT="$(cd "$HERE/.." && pwd)/build"
INSTALL=0
VERSION="$(cat "$HERE/../VERSION")"

while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --repo) REPO="$(cd "$2" && pwd)"; shift 2 ;;
    --install) INSTALL=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [ "$(uname)" != "Darwin" ]; then echo "The desktop app is for macOS only." >&2; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift is missing. Install the Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi
if [ ! -f "$REPO/server/package.json" ]; then
  echo "No AI Space server in $REPO. Pass --repo <path to your cli-manager checkout>." >&2
  exit 1
fi
REPO="$(cd "$REPO" && pwd)"

# A node that can load the server's native module (better-sqlite3).
NODE_BIN=""
CANDIDATES=()
if command -v node >/dev/null 2>&1; then CANDIDATES+=("$(command -v node)"); fi
for candidate in "$HOME"/.nvm/versions/node/*/bin/node /opt/homebrew/bin/node /usr/local/bin/node; do
  [ -x "$candidate" ] && CANDIDATES+=("$candidate")
done
for candidate in "${CANDIDATES[@]+"${CANDIDATES[@]}"}"; do
  if (cd "$REPO/server" && "$candidate" -e "require('better-sqlite3')(':memory:').close()" >/dev/null 2>&1); then
    NODE_BIN="$(dirname "$candidate")"
    break
  fi
done
if [ -z "$NODE_BIN" ]; then
  echo "Warning: no node could load better-sqlite3 in $REPO/server; the app will use the node on your login PATH." >&2
fi

APP="$OUT/AI Space.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling…"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
  -o "$APP/Contents/MacOS/AISpace" "$HERE/AISpace.swift"

echo "Drawing the icon…"
"$APP/Contents/MacOS/AISpace" --render-icon "$WORK/icon.png"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$WORK/icon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$WORK/icon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

REPO="$REPO" NODE_BIN="$NODE_BIN" node -e '
const config = {
  repo: process.env.REPO,
  serverUrl: "http://127.0.0.1:3001",
  uiUrls: ["http://localhost:5173", "http://127.0.0.1:3001"],
  startCommand: "npm run dev",
  logFile: "~/.cli-manager/logs/desktop-server.log",
  startTimeoutSeconds: 120,
  loginShell: true,
};
if (process.env.NODE_BIN) config.nodeBin = process.env.NODE_BIN;
process.stdout.write(JSON.stringify(config, null, 2) + "\n");
' > "$APP/Contents/Resources/config.json"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>AI Space</string>
  <key>CFBundleName</key><string>AI Space</string>
  <key>CFBundleExecutable</key><string>AISpace</string>
  <key>CFBundleIdentifier</key><string>com.aispace.desktop</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key><string>AI Space opens and watches your Copilot sessions in Terminal.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP" >/dev/null 2>&1
echo "Built: $APP"

if [ "$INSTALL" = 1 ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/AI Space.app"
  cp -R "$APP" "$HOME/Applications/"
  echo "Installed: $HOME/Applications/AI Space.app"
fi
