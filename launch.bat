@echo off
REM Runs Quill OS without building an .exe (needs Python installed).
REM Add --here to stay in this console window instead of opening its own window.
py "%~dp0quillos.py" %*
