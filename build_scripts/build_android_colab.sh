#!/usr/bin/env bash
set -e
echo "===================================================="
echo "  بناء وصل لينك إنفينيتي (WaslLink Infinity v5.0) - Android APK"
echo "===================================================="
cd "$(dirname "$0")/.."

if [ ! -f "android/build.gradle" ] && [ ! -f "android/build.gradle.kts" ]; then
  echo "[1/5] تهيئة هيكل أندرويد..."
  flutter create --platforms=android --org com.ahmaddragon --project-name wasllink .
fi

echo "[2/5] إزالة أي MainActivity.java افتراضي لتفادي التعارض مع Kotlin..."
find android/app/src/main/java -name "MainActivity.java" -delete 2>/dev/null || true

echo "[3/5] التأكد من صلاحيات الأيقونات والموارد..."
ls -la assets/app_icon.png android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png

echo "[4/5] جلب الحزم..."
flutter pub get

echo "[5/5] بناء تطبيق الأندرويد (Release APK)..."
flutter build apk --release --split-per-abi
echo ""
echo "تم البناء بنجاح! ستجد ملفات APK هنا:"
ls -lh build/app/outputs/flutter-apk/*.apk
