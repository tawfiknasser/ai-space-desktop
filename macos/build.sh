#!/bin/bash
# Builds "AI Space.app", a native macOS window for AI Space (https://github.com/tawfiknasser/AISpace).
# Usage: macos/build.sh [--repo PATH | --command PATH] [--out DIR] [--install]
#   --repo     AI Space source checkout; the app starts it with "npm run dev"
#   --command  installed `aispace` command (npm install -g); the app starts "aispace --no-open"
#   --out      where to put the app (default: build/)
#   --install  also copy the app to ~/Applications
# Without --repo or --command: $AI_SPACE_REPO, else ~/AISpace, else `aispace` on your PATH.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO=""
COMMAND=""
OUT="$(cd "$HERE/.." && pwd)/build"
INSTALL=0
VERSION="$(cat "$HERE/../VERSION")"

while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --command) COMMAND="$2"; shift 2 ;;
    --install) INSTALL=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [ "$(uname)" != "Darwin" ]; then echo "The desktop app is for macOS only." >&2; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift is missing. Install the Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi
if [ -n "$REPO" ] && [ -n "$COMMAND" ]; then echo "Pass --repo or --command, not both." >&2; exit 2; fi

if [ -z "$REPO" ] && [ -z "$COMMAND" ]; then
  if [ -n "${AI_SPACE_REPO:-}" ]; then REPO="$AI_SPACE_REPO"
  elif [ -f "$HOME/AISpace/server/package.json" ]; then REPO="$HOME/AISpace"
  elif command -v aispace >/dev/null 2>&1; then COMMAND="$(command -v aispace)"
  else
    echo "AI Space was not found. Clone https://github.com/tawfiknasser/AISpace to ~/AISpace," >&2
    echo "or pass --repo <checkout> or --command <path to aispace>." >&2
    exit 1
  fi
fi

if [ -n "$REPO" ]; then
  if [ ! -f "$REPO/server/package.json" ]; then
    echo "No AI Space server in $REPO. Pass --repo <path to your AISpace checkout>." >&2
    exit 1
  fi
  REPO="$(cd "$REPO" && pwd)"
  ROOT="$REPO"
else
  if [ ! -x "$COMMAND" ]; then echo "$COMMAND is not an executable aispace command." >&2; exit 1; fi
  COMMAND="$(cd "$(dirname "$COMMAND")" && pwd)/$(basename "$COMMAND")"
  # npm links bin/aispace.mjs into its bin folder; the package root is one folder up from the real file.
  ROOT="$(cd "$(dirname "$(perl -MCwd -e 'print Cwd::realpath($ARGV[0])' "$COMMAND")")/.." && pwd)"
  if [ ! -f "$ROOT/server/dist/index.js" ]; then
    echo "$COMMAND does not look like the aispace command (no server in $ROOT)." >&2
    exit 1
  fi
fi

# A node that can load the server's native module (better-sqlite3).
NODE_BIN=""
CANDIDATES=()
if command -v node >/dev/null 2>&1; then CANDIDATES+=("$(command -v node)"); fi
for candidate in "$HOME"/.nvm/versions/node/*/bin/node /opt/homebrew/bin/node /usr/local/bin/node; do
  [ -x "$candidate" ] && CANDIDATES+=("$candidate")
done
for candidate in "${CANDIDATES[@]+"${CANDIDATES[@]}"}"; do
  if (cd "$ROOT/server" && "$candidate" -e "require('better-sqlite3')(':memory:').close()" >/dev/null 2>&1); then
    NODE_BIN="$(dirname "$candidate")"
    break
  fi
done
if [ -z "$NODE_BIN" ]; then
  echo "Warning: no node could load better-sqlite3 in $ROOT/server; the app will use the node on your login PATH." >&2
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

REPO="$REPO" COMMAND="$COMMAND" NODE_BIN="$NODE_BIN" node -e '
const quote = (value) => "\x27" + value.replace(/\x27/g, "\x27\\\x27\x27") + "\x27";
const fromCheckout = Boolean(process.env.REPO);
const config = {
  ...(fromCheckout ? { repo: process.env.REPO } : {}),
  serverUrl: "http://127.0.0.1:3001",
  uiUrls: fromCheckout ? ["http://localhost:5173", "http://127.0.0.1:3001"] : ["http://127.0.0.1:3001"],
  startCommand: fromCheckout ? "npm run dev" : `exec ${quote(process.env.COMMAND)} --no-open`,
  logFile: "~/Library/Logs/AI Space/server.log",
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
  <key>NSAppleEventsUsageDescription</key><string>AI Space opens and watches your AI sessions in Terminal.</string>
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
