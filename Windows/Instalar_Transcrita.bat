@echo off
setlocal
echo ============================================
echo   Instalador do Transcrita para Windows
echo ============================================
echo.
set "TARGET=%LOCALAPPDATA%\Transcrita"
echo Instalando em: "%TARGET%"
if not exist "%TARGET%" mkdir "%TARGET%"
xcopy /E /I /Y "%~dp0*" "%TARGET%\" >nul

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ws = New-Object -ComObject WScript.Shell; " ^
  "$desktop = [Environment]::GetFolderPath('Desktop'); " ^
  "$s1 = $ws.CreateShortcut(\"$desktop\Transcrita.lnk\"); " ^
  "$s1.TargetPath = '%TARGET%\Transcrita.exe'; " ^
  "$s1.WorkingDirectory = '%TARGET%'; " ^
  "$s1.Save(); " ^
  "$startMenu = [Environment]::GetFolderPath('Programs'); " ^
  "$s2 = $ws.CreateShortcut(\"$startMenu\Transcrita.lnk\"); " ^
  "$s2.TargetPath = '%TARGET%\Transcrita.exe'; " ^
  "$s2.WorkingDirectory = '%TARGET%'; " ^
  "$s2.Save()"

echo.
echo Transcrita instalado com sucesso!
echo Atalho criado na Area de Trabalho e no Menu Iniciar.
pause
