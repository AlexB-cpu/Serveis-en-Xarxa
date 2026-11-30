@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo === 1. Canvis que es pujaran ===
git add -A
git status --short
echo.
set /p MSG=Missatge del commit (Enter per defecte): 
if "%MSG%"=="" set MSG=docs: actualitza la memoria de la practica
echo.
echo === 2. Fent el commit ===
git commit -m "%MSG%"
echo.
echo === 3. Baixant els canvis de GitHub ===
git pull --rebase origin main
echo.
echo === 4. Pujant a GitHub ===
git push origin main
echo.
echo Si a dalt surt un error en vermell, fes-ne una captura i envia-me-la.
pause
