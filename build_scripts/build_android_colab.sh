#!/bin/bash
# سكربت بناء تطبيق الأندرويد (.apk) على Google Colab بدون ضغط على الكمبيوتر
set -e

echo "=== 1. تثبيت Flutter SDK السريع ==="
if [ ! -d "$HOME/flutter" ]; then
  git clone https://github.com/flutter/flutter.git -b stable --depth 1 "$HOME/flutter"
fi
export PATH="$HOME/flutter/bin:$PATH"

echo "=== 2. تجهيز مشروع الأندرويد مع الحفاظ على ملفات Kotlin والـ Manifest ==="
mkdir -p /tmp/wasllink_v2_backup
cp -r android/app/src/main/* /tmp/wasllink_v2_backup/
flutter create --platforms=android --org com.ahmaddragon .
rm -f android/app/src/main/java/com/ahmaddragon/wasllink/MainActivity.java
cp -rf /tmp/wasllink_v2_backup/* android/app/src/main/

echo "=== 3. بناء ملف APK الخفيف (مناسب لـ Redmi 9AT وجميع الهواتف) ==="
flutter pub get
flutter build apk --release --split-per-abi

echo "=== تم البناء بنجاح! ==="
ls -lh build/app/outputs/flutter-apk/*.apk
