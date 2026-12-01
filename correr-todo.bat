@echo off
REM Doble clic para correr todo el proyecto en Windows (requiere Docker Desktop y Git for Windows).
REM El avance se guarda en resultados\log_todo.txt
cd /d "%~dp0"
if not exist resultados mkdir resultados
"%ProgramFiles%\Git\bin\bash.exe" -c "./scripts/todo.sh 2>&1 | tee -a resultados/log_todo.txt; exit ${PIPESTATUS[0]}"
echo.
echo Proceso terminado. Revisa resultados\log_todo.txt
pause
