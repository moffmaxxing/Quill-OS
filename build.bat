@echo off
REM ---------------------------------------------------------------------------
REM  Builds QuillOS.exe  (Quill OS, with the pixel Q-screen icon).
REM  Run on Windows 10 or 11 with Python 3.8+ installed (tick "Add to PATH").
REM  Keep this whole folder together; the .exe appears in the "dist" folder.
REM ---------------------------------------------------------------------------
cd /d "%~dp0"

for %%F in (quillos.py quill.py quill_ui.py quillc.py qfiles.py qbrowser.py qout.py qconsole.py qdbg_core.py qsound.py qaudio.py qusb.py qchars.py qsingle.py qspell.py qsite.py qhtml.py qav.py qcompose.py qphysics.py qerrors.py qsprite.py qmodel.py qboot.py qclose.py qbackup.py qkernel.py qpaint.py qscreen.py qstats.py make_icon.py osimage\system\boot.q) do (
    if not exist "%%F" (
        echo Missing file: %%F  - keep the whole QuillOS folder together.
        pause
        exit /b 1
    )
)

echo [1/4] Making assets\quillos.ico ...
py make_icon.py
if errorlevel 1 goto :fail

echo [2/4] Installing PyInstaller ...
py -m pip install --upgrade pyinstaller
if errorlevel 1 goto :fail

echo [3/4] Building QuillOS.exe ...
py -m PyInstaller --onefile --console --clean --noconfirm --workpath "%TEMP%\QuillOS_build" --specpath "%TEMP%\QuillOS_build" --name QuillOS ^
   --icon "%~dp0assets\quillos.ico" ^
   --add-data "%~dp0assets\quillos.ico;assets" ^
   --add-data "%~dp0osimage;osimage" ^
   --hidden-import quill --hidden-import quill_ui --hidden-import quillc ^
   --hidden-import qfiles --hidden-import qbrowser --hidden-import qout ^
   --hidden-import qconsole --hidden-import qdbg_core --hidden-import qsound --hidden-import qaudio --hidden-import qusb --hidden-import qchars --hidden-import qsingle --hidden-import qspell --hidden-import qsite --hidden-import qhtml --hidden-import qav --hidden-import qcompose --hidden-import qphysics --hidden-import qerrors --hidden-import qsprite --hidden-import qmodel --hidden-import qboot --hidden-import qclose --hidden-import qbackup --hidden-import tkinter --hidden-import tkinter.ttk --hidden-import qkernel --hidden-import qpaint --hidden-import http.server --hidden-import socketserver --hidden-import qstats --hidden-import winsound ^
   "%~dp0quillos.py"
if errorlevel 1 goto :fail

echo [4/4] Copying the icon and examples next to the exe ...
if not exist "dist\assets" mkdir "dist\assets"
copy /y "assets\quillos.ico" "dist\assets\" >nul
if not exist "dist\examples" mkdir "dist\examples"
copy /y "examples\*.q" "dist\examples\" >nul
copy /y "APP_GUIDE.txt" "dist\" >nul

echo.
echo Done!  Quill OS is:  %~dp0dist\QuillOS.exe
echo Start it from the Quill OS Installer (Boot Quill OS) - it asks where to boot: Terminal or Kernel.
pause
exit /b 0

:fail
echo.
echo Build failed. Check that Python is installed and the "py" launcher works.
pause
exit /b 1
