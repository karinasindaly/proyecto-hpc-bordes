@echo off
REM Demostracion en vivo: lanza un Job, muestra los pods por nodo y arma el mosaico.
cd /d "%~dp0"
"%ProgramFiles%\Git\bin\bash.exe" -c "./scripts/demo.sh"
echo.
echo Mosaico guardado en resultados\mosaico_demo.png
pause
