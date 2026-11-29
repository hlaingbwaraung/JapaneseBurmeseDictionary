#!/usr/bin/env bash
set -euo pipefail

# One-step Mac -> iPhone installer for JapaneseBurmeseDictionary
# Default target iPhone: "aaaa" (override via: ./install_to_iphone.sh "Other iPhone" or TARGET_DEVICE="")
# Usage on macOS (with your iPhone plugged in via USB or paired over Wi-Fi):
#   ./install_to_iphone.sh
#   ./install_to_iphone.sh "aaaa"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

TARGET_DEVICE="${1:-${TARGET_DEVICE:-aaaa}}"

echo "========================================================"
echo " 🇯🇵 ⇄ 🇲🇲 Japanese–Burmese Dictionary — iPhone Installer"
echo "========================================================"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "❌ Error: This installer must be run on your Mac with Xcode installed."
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "❌ Error: Xcode is not installed or xcode-select is not configured."
  echo "   Install Xcode from the Mac App Store, then run:"
  echo "   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

if [[ -n "$TARGET_DEVICE" ]]; then
  echo "🔍 Looking for iPhone named \"$TARGET_DEVICE\"..."
else
  echo "🔍 Looking for any connected iPhone..."
fi

DETECT_OUTPUT="$(TARGET_DEVICE="$TARGET_DEVICE" /usr/bin/python3 - <<'PY'
import json, os, re, subprocess, tempfile

target = os.environ.get("TARGET_DEVICE", "").strip()
target_lower = target.lower()

candidates = []
all_seen = []

# 1. Xcode 15/16+ CoreDevice (devicectl)
tmp = tempfile.NamedTemporaryFile(suffix=".json", delete=False)
tmp.close()
try:
    res = subprocess.run(
        ["xcrun", "devicectl", "list", "devices", "--json-output", tmp.name],
        capture_output=True, text=True, timeout=15
    )
    if res.returncode == 0 and os.path.exists(tmp.name):
        data = json.load(open(tmp.name))
        devices = data.get("result", {}).get("devices", [])
        for d in devices:
            hw = d.get("hardwareProperties", {})
            conn = d.get("connectionProperties", {})
            dev_props = d.get("deviceProperties", {})
            if hw.get("platform") == "iOS" and hw.get("reality") == "physical":
                name = (dev_props.get("name") or "iPhone").strip()
                udid = (hw.get("udid") or "").strip()
                core_id = (d.get("identifier") or udid).strip()
                pairing = conn.get("pairingState", "")
                transport = conn.get("transportType", "")
                tunnel = conn.get("tunnelState", "")
                all_seen.append((name, udid or core_id, pairing, transport, tunnel, "devicectl"))

                if not (udid or core_id):
                    continue
                if pairing == "paired":
                    # Higher priority for wired & connected devices
                    conn_score = 0
                    if transport == "wired":
                        conn_score += 20
                    elif transport == "localNetwork":
                        conn_score += 10
                    if tunnel in ("connected", "available"):
                        conn_score += 10
                    candidates.append({
                        "udid": udid or core_id,
                        "core_id": core_id or udid,
                        "name": name,
                        "mode": "devicectl",
                        "conn_score": conn_score,
                    })
except Exception:
    pass
finally:
    try:
        os.unlink(tmp.name)
    except OSError:
        pass

# 2. Fallback to xctrace (covers iOS 16 / older Xcode / wired USB devices)
if not candidates or (target_lower and not any(c["name"].lower() == target_lower for c in candidates)):
    try:
        out = subprocess.check_output(
            ["xcrun", "xctrace", "list", "devices"],
            stderr=subprocess.STDOUT, text=True, timeout=15
        )
        in_devices = False
        for line in out.splitlines():
            s = line.strip()
            if s == "== Devices ==":
                in_devices = True
                continue
            if s.startswith("==") and s != "== Devices ==":
                in_devices = False
                continue
            if not in_devices or not s:
                continue
            # Match: "<Device Name> (<OS Version>) (<UDID>)"
            m = re.match(r"^(.+?)\s+\(([0-9.]+)\)\s+\(([0-9A-Fa-f-]+)\)$", s)
            if not m:
                continue
            name, _, udid = m.group(1).strip(), m.group(2), m.group(3).strip()
            # Skip macOS host entries unless explicitly requested by name
            if ("Mac" in name and "iPhone" not in name and "iPad" not in name) and name.lower() != target_lower:
                continue
            if not any(seen[1] == udid for seen in all_seen):
                all_seen.append((name, udid, "paired", "wired", "available", "xctrace"))
            if not any(c["udid"] == udid for c in candidates):
                candidates.append({
                    "udid": udid,
                    "core_id": udid,
                    "name": name,
                    "mode": "xctrace",
                    "conn_score": 5,
                })
    except Exception:
        pass

selected = None
if target_lower:
    exact = [c for c in candidates if c["name"].lower() == target_lower]
    if exact:
        selected = sorted(exact, key=lambda c: c["conn_score"], reverse=True)[0]
    else:
        partial = [c for c in candidates if target_lower in c["name"].lower()]
        if partial:
            selected = sorted(partial, key=lambda c: c["conn_score"], reverse=True)[0]
else:
    if candidates:
        selected = sorted(candidates, key=lambda c: c["conn_score"], reverse=True)[0]

if selected:
    print(f"MATCH\t{selected['udid']}\t{selected['core_id']}\t{selected['name']}\t{selected['mode']}")
else:
    for item in all_seen:
        print(f"SEEN\t{item[0]}\t{item[1]}\t{item[2]}\t{item[3]}\t{item[4]}")
PY
)"

MATCH_LINE="$(printf '%s\n' "$DETECT_OUTPUT" | grep '^MATCH	' | head -n 1 || true)"

if [[ -z "$MATCH_LINE" ]]; then
  if [[ -n "$TARGET_DEVICE" ]]; then
    echo "⚠️  Could not find a paired iPhone named \"$TARGET_DEVICE\"."
  else
    echo "⚠️  Could not auto-detect a paired iPhone."
  fi

  SEEN_LINES="$(printf '%s\n' "$DETECT_OUTPUT" | grep '^SEEN	' || true)"
  if [[ -n "$SEEN_LINES" ]]; then
    echo ""
    echo "📱 iOS devices currently visible to Xcode:"
    while IFS=$'\t' read -r _ s_name s_id s_pair s_trans s_tunnel; do
      echo "   • $s_name  (ID: $s_id | pairing: $s_pair | transport: $s_trans | tunnel: $s_tunnel)"
    done <<< "$SEEN_LINES"
    echo ""
    echo "   Tip: If your phone is listed above under a different name, run:"
    echo "        ./install_to_iphone.sh \"<Exact Device Name>\""
  fi

  echo ""
  echo "   Checklist for \"$TARGET_DEVICE\":"
  echo "   1. Plug \"$TARGET_DEVICE\" into your Mac with USB and unlock its screen."
  echo "   2. Tap 'Trust This Computer' on the iPhone if prompted."
  echo "   3. Ensure Settings → Privacy & Security → Developer Mode is ON (iOS 16+)."
  echo ""
  echo "👉 Opening Xcode now so you can select \"$TARGET_DEVICE\" and press Cmd + R..."
  open "$ROOT_DIR/JapaneseBurmeseDictionary.xcodeproj"
  exit 1
fi

DEVICE_UDID="$(printf '%s' "$MATCH_LINE" | cut -f2)"
DEVICE_COREDEVICE_ID="$(printf '%s' "$MATCH_LINE" | cut -f3)"
DEVICE_NAME="$(printf '%s' "$MATCH_LINE" | cut -f4)"
DEVICE_MODE="$(printf '%s' "$MATCH_LINE" | cut -f5)"
echo "✅ Found target iPhone: $DEVICE_NAME (UDID: $DEVICE_UDID)"

# Detect Apple Development Team ID from Xcode preferences (or TEAM_ID env var)
TEAM_ID="${TEAM_ID:-}"
if [[ -z "$TEAM_ID" ]]; then
  TEAM_ID="$(/usr/bin/python3 - <<'PY'
import json, os, subprocess

plist_path = os.path.expanduser("~/Library/Preferences/com.apple.dt.Xcode.plist")
if os.path.exists(plist_path):
    try:
        raw = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", plist_path], text=True)
        data = json.loads(raw)
        teams_map = data.get("IDEProvisioningTeams", {})
        for _, teams in teams_map.items():
            if isinstance(teams, list):
                for t in teams:
                    tid = t.get("teamID")
                    if tid:
                        print(tid)
                        raise SystemExit(0)
    except SystemExit:
        raise
    except Exception:
        pass
PY
)"
fi

if [[ -z "$TEAM_ID" ]]; then
  echo "⚠️  No Apple ID Development Team found in Xcode yet."
  echo "   Opening JapaneseBurmeseDictionary.xcodeproj in Xcode..."
  open "$ROOT_DIR/JapaneseBurmeseDictionary.xcodeproj"
  echo ""
  echo "   In Xcode (takes 20 seconds):"
  echo "   1. Open Xcode → Settings (Cmd + ,) → Accounts → click '+' → sign in with your Apple ID."
  echo "   2. Click 'JapaneseBurmeseDictionary' in the left sidebar → 'Signing & Capabilities' → pick your Team."
  echo "   3. Select '$DEVICE_NAME' at the top and press Cmd + R!"
  exit 0
fi

USER_SLUG="$(id -un | tr -cd 'a-zA-Z0-9' | tr '[:upper:]' '[:lower:]')"
BUNDLE_ID="${BUNDLE_ID:-com.${USER_SLUG:-user}.jpmmdictionary}"
DERIVED_DATA="$ROOT_DIR/build/DerivedData"

echo "✅ Using Apple Team ID: $TEAM_ID"
echo "📦 Bundle Identifier:   $BUNDLE_ID"
echo "🔨 Building native SwiftUI app for \"$DEVICE_NAME\"..."

if ! xcodebuild \
  -project "$ROOT_DIR/JapaneseBurmeseDictionary.xcodeproj" \
  -scheme JapaneseBurmeseDictionary \
  -configuration Debug \
  -destination "platform=iOS,id=$DEVICE_UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  CODE_SIGN_STYLE=Automatic \
  build; then
  echo ""
  echo "⚠️  CLI build/signing needed interactive Xcode confirmation."
  echo "👉 Opening project in Xcode — select your Team in 'Signing & Capabilities', choose '$DEVICE_NAME', and press Cmd + R!"
  open "$ROOT_DIR/JapaneseBurmeseDictionary.xcodeproj"
  exit 1
fi

APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphoneos/JapaneseBurmeseDictionary.app"

if [[ "$DEVICE_MODE" == "devicectl" ]]; then
  echo "📲 Installing JapaneseBurmeseDictionary onto \"$DEVICE_NAME\"..."
  xcrun devicectl device install app --device "$DEVICE_COREDEVICE_ID" "$APP_PATH"
  echo "🚀 Launching app on \"$DEVICE_NAME\"..."
  xcrun devicectl device process launch --device "$DEVICE_COREDEVICE_ID" "$BUNDLE_ID" || true
  echo ""
  echo "🎉 Installed on \"$DEVICE_NAME\"! Look at your iPhone!"
  echo "   (If iOS shows 'Untrusted Developer' on first run: open iPhone Settings → General → VPN & Device Management → Trust your Apple ID.)"
else
  echo "✅ Build succeeded at: $APP_PATH"
  echo "👉 Opening Xcode — select '$DEVICE_NAME' and press Cmd + R to finish installing!"
  open "$ROOT_DIR/JapaneseBurmeseDictionary.xcodeproj"
fi
