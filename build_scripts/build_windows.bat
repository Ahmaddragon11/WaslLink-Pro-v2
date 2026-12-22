@echo off
chcp 65001 >nul
echo ===================================================
echo   بناء وصل لينك إنفينيتي (WaslLink Infinity v5.0) - Windows
echo ===================================================
cd /d "%~dp0\.."
if not exist "windows\CMakeLists.txt" (
    echo [1/4] تهيئة ملفات منصة Windows...
    flutter create --platforms=windows .
)
echo [2/4] تثبيت الأيقونة الرسمية للبرنامج...
copy /Y "windows\runner\resources\app_icon.ico" "windows\runner\resources\app_icon.ico" >nul 2>&1
echo [3/4] جلب الحزم...
flutter pub get
echo [4/4] بناء النسخة النهائية الخفيفة (Release EXE)...
flutter build windows --release
echo.
echo تم البناء بنجاح! ستجد البرنامج داخل:
echo build\windows\x64\runner\Release\wasllink.exe
pause
