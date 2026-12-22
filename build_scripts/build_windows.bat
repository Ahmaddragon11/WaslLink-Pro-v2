@echo off
chcp 65001 >nul
echo ===================================================
echo   بناء برنامج وصل لينك برو v2.0 لويندوز (.exe)
echo ===================================================
if not exist "windows" (
    echo [1/3] تجهيز ملفات منصة ويندوز الأصلية...
    call flutter create --platforms=windows .
)
echo [2/3] جلب الحزم الخفيفة...
call flutter pub get
echo [3/3] بناء النسخة النهائية الخفيفة (Release)...
call flutter build windows --release
echo.
echo تم البناء بنجاح! ستجد البرنامج الجاهز في:
echo build\windows\x64\runner\Release\wasllink.exe
pause
