@echo off
chcp 65001 >nul
cd /d "%~dp0app"
echo === CSS 自检：逐条判定，不需要你看图 ===
flutter test --no-pub test/css_accept_report_test.dart 2>&1 | findstr /C:"CHECK|" /C:"SUMMARY|"
echo.
echo PASS = 该项正确；FAIL = 该项坏了。没有 CHECK 行说明 flutter 没跑起来。
pause
