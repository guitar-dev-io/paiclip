#!/bin/bash
# ติดตั้งหรืออัปเดตป้ายคลิปบน Mac (รันซ้ำได้ ข้อมูลเดิมไม่หาย)
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
HOME_DIR="$HOME/Library/Application Support/PaiClip"
APP="$HOME/Applications/PaiClip.app"
[ "$(uname)" = Darwin ] || [ -n "${PAICLIP_TEST:-}" ] || { echo "ตัวติดตั้งนี้ใช้กับ macOS เท่านั้น"; exit 1; }

echo "1/4 คัดลอกโปรแกรม"
curl -s -m 2 -X POST -H "x-paiclip: 1" http://localhost:8787/api/quit >/dev/null 2>&1 && sleep 3 || true
mkdir -p "$HOME_DIR" "$HOME/Applications"
rm -rf "$HOME_DIR/program"; mkdir -p "$HOME_DIR/program"
cp -R "$SRC/app" "$SRC/web" "$SRC/fonts" "$SRC/requirements.txt" "$HOME_DIR/program/"

echo "2/4 เตรียม Python (แยกจากของเครื่อง)"
export UV_PYTHON_INSTALL_DIR="$HOME_DIR/python" UV_CACHE_DIR="$HOME_DIR/uv-cache"
UV="$HOME_DIR/bin/uv"
if [ ! -x "$UV" ]; then
  curl -LsSf https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$HOME_DIR/bin" sh
fi
"$UV" venv --quiet --clear --python 3.12 "$HOME_DIR/venv"

echo "3/4 ติดตั้งตัวตัดต่อ (ครั้งแรกโหลดราว 100 MB)"
"$UV" pip install --quiet --python "$HOME_DIR/venv/bin/python" -r "$HOME_DIR/program/requirements.txt"
(cd "$HOME_DIR/program" && DATA_DIR="$HOME_DIR/data" "$HOME_DIR/venv/bin/python" -c "
import subprocess
from app import main, media
f = subprocess.run([media.FF, '-hide_banner', '-filters'], capture_output=True, text=True).stdout
assert ' ass ' in f and ' zscale ' in f, 'ตัวตัดต่อไม่ครบ'")
rm -rf "$UV_CACHE_DIR"

echo "4/4 สร้างไอคอนแอป"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$SRC/icon.icns" "$APP/Contents/Resources/icon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>ป้ายคลิป</string><key>CFBundleDisplayName</key><string>ป้ายคลิป</string>
<key>CFBundleIdentifier</key><string>local.paiclip</string><key>CFBundleExecutable</key><string>paiclip</string>
<key>CFBundleIconFile</key><string>icon</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string><key>LSUIElement</key><true/>
</dict></plist>
P
cat > "$APP/Contents/MacOS/paiclip" <<'P'
#!/bin/bash
D="$HOME/Library/Application Support/PaiClip"; URL=http://localhost:8787
up() { curl -s -m 1 "$URL/manifest.webmanifest" | grep -q icon-512; }
if ! up; then
  cd "$D/program" && DATA_DIR="$D/data" nohup "$D/venv/bin/python" -m app.main > "$D/log.txt" 2>&1 &
  for _ in $(seq 60); do up && break; sleep 0.5; done
fi
if ! up; then
  osascript -e 'display alert "เปิดป้ายคลิปไม่สำเร็จ" message "ดูรายละเอียดใน Library/Application Support/PaiClip/log.txt"'; exit 1
fi
if [ -d "/Applications/Google Chrome.app" ]; then open -na "Google Chrome" --args --app="$URL"; else open "$URL"; fi
P
chmod +x "$APP/Contents/MacOS/paiclip"
echo "เสร็จแล้ว เปิด PaiClip ได้จาก Launchpad หรือโฟลเดอร์ Applications ในโฮม"
[ -n "${PAICLIP_TEST:-}" ] || open "$APP"
