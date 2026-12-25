@echo off
:: Check if font has already been set because if not then it will loop
if "%1" neq "nofont" (
    :: CMD font size set to approx. 34 in hex 0x00220000
    reg add "HKCU\Console" /v FontSize /t REG_DWORD /d 0x00220000 /f >nul 2>&1
    :: maximize CMD window
    reg add "HKCU\Console" /v WindowSize /t REG_DWORD /d 0x00190050 /f >nul 2>&1
    reg add "HKCU\Console" /v WindowPosition /t REG_DWORD /d 0x00000000 /f >nul 2>&1
    :: re-run the batch file with a flag so it doesnt loop
    start "" /wait cmd /c "%~f0" nofont
    exit /b
)

setlocal enabledelayedexpansion
mode 800
:: wininstaller.conf variables (substituted by updater-script)
set ESP_PART_NAME=
set ESP_PART_NO=
set WI_VERSION=
set BUILD_DATE=
set DEVICE_NAME=
set SECURE_BOOT=
set MAINTAINER=

if "%ESP_PART_NAME%"=="" set "ESP_PART_NAME=ESPPIPA"
if "%DEVICE_NAME%"=="" set "DEVICE_NAME=Xiaomi Pad 6"
if "%SECURE_BOOT%"=="" set "SECURE_BOOT=FALSE"

echo(
echo ============================================================
echo     Welcome to Windows Installation in %DEVICE_NAME%
echo              Version     : %WI_VERSION%
echo              Date        : %BUILD_DATE%
echo              Secure Boot : %SECURE_BOOT%
echo              Credits     : SILENT-KERNEL404, nishant713
echo                            Kumar_Jy, ArKT, bibarub
echo              Drivers/UEFI: %MAINTAINER%
echo ============================================================
echo(
if not exist "%~d0\boot.img" echo Failed to find the boot image (%~d0\boot.img). & goto fail
if not exist "%~dp0sta.exe" echo Failed to find sta.exe. & goto fail
"%~dp0sta.exe" -p "%~d0\boot.img" -n || (echo Failed to flash stock boot image backup. & goto fail)

echo(
echo ============================================================
echo             Checking for Windows installation...
echo ============================================================
echo(

echo Running CHKDSK to fix NTFS volume...
chkdsk %~d0 /F /X
echo CHKDSK complete.
echo(

rem Check if Windows is installed
if exist "%~d0\Windows\explorer.exe" (
    echo Windows installation detected on %~d0.
    goto formatAndAssign
) else (
    echo Windows not installed on %~d0.
    goto fail
)

:formatAndAssign
if "%ESP_PART_NO%"=="" (
    echo ESP partition number is missing!
    goto fail
)
echo ============================================================
echo       Formatting and assigning drive letter to ESP (S:)
echo ============================================================
echo(

(
    echo select volume %~d0
    echo select partition %ESP_PART_NO%
    echo format fs=fat32 quick label=%ESP_PART_NAME%
    echo assign letter=S
) | diskpart || (echo Diskpart failed to format/assign ESP partition %ESP_PART_NO%. & goto fail)

echo(
echo ============================================================
echo             Creating bootloader files (BCD)...
echo ============================================================
echo(

call :addbootentry %~d0 || goto fail

echo(
echo ============================================================
echo           Installing Xiaomi Pad 6 (pipa) drivers...
echo ============================================================
echo(

set "repo=%~dp0Driver"
set "xmlFile="
for %%f in ("%repo%\definitions\Desktop\ARM64\Internal\*.xml") do (
    set "xmlFile=%%f"
    goto xmlFound
)

echo No XML files found in %repo%\definitions\Desktop\ARM64\Internal\. & goto fail

:xmlFound
echo XML file found at %xmlFile%.

if /I "%SECURE_BOOT%"=="TRUE" (
    if exist "%repo%\Cert\PipaSB-Root.cer" (
        echo Trusting PipaSB Secure Boot root certificate in WinPE...
        certutil -addstore -f Root "%repo%\Cert\PipaSB-Root.cer" >nul 2>&1
        certutil -addstore -f CA "%repo%\Cert\PipaSB-CA.cer" >nul 2>&1
        certutil -addstore -f CA "%repo%\Cert\PipaSB-PCA.cer" >nul 2>&1
        certutil -addstore -f TrustedPublisher "%repo%\Cert\PipaSB-KMCI.cer" >nul 2>&1
    )
) else (
    if exist "%repo%\Cert\pipa_test_cert.cer" (
        echo Trusting pipa test-signing certificate in WinPE...
        certutil -addstore -f Root "%repo%\Cert\pipa_test_cert.cer" >nul 2>&1
        certutil -addstore -f TrustedPublisher "%repo%\Cert\pipa_test_cert.cer" >nul 2>&1
    )
)

set "DU_BIN=%repo%\tools\DriverUpdater\%PROCESSOR_ARCHITECTURE%\DriverUpdater.exe"
if not exist "%DU_BIN%" set "DU_BIN=%repo%\tools\DriverUpdater\ARM64\DriverUpdater.exe"
if not exist "%DU_BIN%" (
    echo DriverUpdater.exe not found under %repo%\tools\DriverUpdater\.
    goto fail
)

echo Running DriverUpdater...
"%DU_BIN%" -r "%repo%\." -d "%xmlFile%" -p %~d0
if errorlevel 1 (
    echo Warning: DriverUpdater returned errorlevel !errorlevel!.
    echo Continuing with DISM for custom pipa OEM drivers...
)

if exist "%repo%\components\Devices\Pipa" (
    if /I "%SECURE_BOOT%"=="TRUE" (
        echo Applying signed custom pipa OEM drivers with DISM...
        dism /English /Image:%~d0\ /Add-Driver /Driver:"%repo%\components\Devices\Pipa" /Recurse || (
            echo Failed to install signed custom pipa OEM drivers.
            goto fail
        )
    ) else (
        echo Applying custom pipa OEM drivers with DISM /ForceUnsigned...
        dism /English /Image:%~d0\ /Add-Driver /Driver:"%repo%\components\Devices\Pipa" /Recurse /ForceUnsigned || (
            echo Failed to install custom pipa OEM drivers.
            goto fail
        )
    )
)

echo(
echo ============================================================
echo       Applying offline registry tweaks and certificates...
echo ============================================================
echo(

set "CA_REG=%repo%\Cert\pipa_test_cert_ca.reg"
if /I "%SECURE_BOOT%"=="TRUE" if exist "%repo%\Cert\PipaSB_RootCA.reg" set "CA_REG=%repo%\Cert\PipaSB_RootCA.reg"
if exist "%CA_REG%" (
    reg unload HKLM\OFFSW >nul 2>&1
    reg load HKLM\OFFSW "%~d0\Windows\System32\config\SOFTWARE" >nul 2>&1
    if not errorlevel 1 (
        reg import "%CA_REG%"
        reg unload HKLM\OFFSW
    ) else (
        echo Warning: Could not load offline SOFTWARE hive.
    )
)

reg unload HKLM\OFFSYS >nul 2>&1
reg load HKLM\OFFSYS "%~d0\Windows\System32\config\SYSTEM" >nul 2>&1
if not errorlevel 1 (
    reg add HKLM\OFFSYS\ControlSet001\Control\USB /v OsDefaultRoleSwitchMode /t REG_DWORD /d 1 /f >nul 2>&1
    reg add HKLM\OFFSYS\ControlSet001\Control\BitLocker /v PreventDeviceEncryption /t REG_DWORD /d 1 /f >nul 2>&1
    if /I "%SECURE_BOOT%"=="TRUE" (
        echo Enabling Custom Kernel Signers (SSDE) CI policy keys...
        reg add HKLM\OFFSYS\ControlSet001\Control\CI\Policy /v WhqlSettings /t REG_DWORD /d 1 /f >nul 2>&1
        reg add HKLM\OFFSYS\ControlSet001\Control\CI\Protected /v Licensed /t REG_DWORD /d 1 /f >nul 2>&1
    )
    reg unload HKLM\OFFSYS
) else (
    echo Warning: Could not load offline SYSTEM hive for USB/BitLocker/CI settings.
)

echo(
echo ============================================================
echo   Installation completed! Flashing UEFI (Secure Boot=%SECURE_BOOT%)
echo ============================================================
echo(
if not exist "%~dp0uefi.img" echo Failed to find uefi.img. & goto fail
"%~dp0sta.exe" -p "%~dp0uefi.img" -n || (echo Failed to flash the UEFI image. & goto fail)

echo(
echo ============================================================
echo       Cleaning installation files and rebooting...
echo ============================================================
rmdir /s /q "%~dp0" & shutdown /r /t 5
exit /b

:fail
echo(
echo Installation failed! Stock Android boot.img was restored at the start.
echo Take a photo of this screen, force reboot, and check:
echo   https://github.com/SILENT-KERNEL404/pipa-woa-flasher
pause
exit /b 1

:addbootentry
bcdboot %~1\Windows /s S: /f UEFI || exit /b 1
if /I "%SECURE_BOOT%"=="TRUE" (
    echo Configuring BCD with Secure Boot ON (custom PipaSB SiPolicy.p7b + SSDE)...
    if exist "%~dp0SiPolicy.p7b" (
        copy /Y "%~dp0SiPolicy.p7b" "S:\EFI\Microsoft\Boot\SiPolicy.p7b" >nul || exit /b 1
    )
    bcdedit /store S:\EFI\Microsoft\BOOT\BCD /set {default} recoveryenabled no >nul 2>&1
    bcdedit /store S:\EFI\Microsoft\BOOT\BCD /set {default} bootstatuspolicy IgnoreAllFailures >nul 2>&1
) else (
    echo Configuring BCD with Secure Boot OFF (testsigning + nointegritychecks)...
    bcdedit /store S:\EFI\Microsoft\BOOT\BCD /set {default} testsigning on || exit /b 1
    bcdedit /store S:\EFI\Microsoft\BOOT\BCD /set {default} nointegritychecks on || exit /b 1
    bcdedit /store S:\EFI\Microsoft\BOOT\BCD /set {default} recoveryenabled no >nul 2>&1
    bcdedit /store S:\EFI\Microsoft\BOOT\BCD /set {default} bootstatuspolicy IgnoreAllFailures >nul 2>&1
)
exit /b 0
