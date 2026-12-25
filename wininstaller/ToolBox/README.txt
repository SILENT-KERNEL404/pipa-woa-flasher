Xiaomi Pad 6 (pipa) WinInstaller ToolBox
========================================

Notes:
1. Secure Boot is OFF in this package:
   - UEFI (Mu-Silicium pipa_k) is compiled with ENABLE_SECUREBOOT=0.
   - Windows BCD is configured with testsigning=on and nointegritychecks=on.

2. Proprietary device firmware is NOT redistributed in this ZIP.
   Extract from your own Xiaomi Pad 6 vendor/super dump and copy into Windows:
   - Touch FW : C:\Windows\System32\drivers\nt36532_csot.bin / nt36532_tianma.bin
   - BT FW    : C:\Windows\System32\drivers\htbtfw20.tlv / htnv20.bin
   - Audio FW : adsp.* + aw88230_2113_pipa.bin
   - Wi-Fi FW : bd_pipa255.elf
   - Sensors  : slpi.*

3. Dualboot helper APK:
   - Copied to /sdcard/woahelper.apk (PipaWOAHelper.apk).
   - Install it inside rooted Android (Magisk / KernelSU) for one-tap Windows switching.

4. Windows activation:
   - Use a genuine Microsoft Windows license key in Settings -> System -> Activation.

Guides & Source:
  https://github.com/SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6
  https://github.com/SILENT-KERNEL404/pipa-woa-flasher
  https://github.com/SILENT-KERNEL404/windows_oem_xiaomi_pipa
