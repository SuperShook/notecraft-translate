@echo off
chcp 65001 >nul
cd /d "%~dp0app"
echo === 排版回归安全网：真书逐页像素比对 ===
flutter test --no-pub test/layout_baseline_test.dart 2>&1 | findstr /C:"LAYOUT|"
echo.
echo 差异 0 处 = 没有任何一页被改动影响；出现 DIFF 行 = 有页面变了，先查再提交。
pause
