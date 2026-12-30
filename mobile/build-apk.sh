#!/bin/bash
# สร้าง APK และติดตั้งลงมือถือที่ต่อ USB อยู่ (ถ้ามี)
set -euo pipefail
cd "$(dirname "$0")"
command -v flutter >/dev/null || { echo "ยังไม่พบคำสั่ง flutter ติดตั้งจาก https://docs.flutter.dev/get-started/install ก่อน"; exit 1; }
echo "1/4 เติมไฟล์โครง Android ที่ขาด"
flutter create --platforms=android --org com.paiclip --project-name paiclip . >/dev/null
rm -f test/widget_test.dart
G=android/app/build.gradle.kts
perl tool/signing.pl "$G" > "$G.new" && mv "$G.new" "$G"
[ -f android/key.properties ] && echo "    เซ็นด้วยกุญแจใน android/key.properties" || echo "    ไม่พบ android/key.properties จึงเซ็นด้วยกุญแจ debug"
echo "2/4 ดาวน์โหลดแพ็กเกจ"
flutter pub get
echo "3/4 ตรวจและสร้าง APK"
flutter test
flutter build apk --release --split-per-abi
APK=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
cp "$APK" paiclip.apk
echo "ได้ไฟล์ $(pwd)/paiclip.apk"
if command -v adb >/dev/null; then
  for D in $(adb devices | awk 'NR>1 && $2=="device"{print $1}'); do
    echo "4/4 ติดตั้งลง $D"
    adb -s "$D" install -r paiclip.apk || echo "ติดตั้งลง $D ไม่ได้ ดูหน้าจอมือถือว่ามีคำถามขออนุญาตไหม"
  done
fi
