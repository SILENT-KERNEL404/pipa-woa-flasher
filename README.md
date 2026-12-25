# Pipa WOA Flasher Suite (`pipa`)

All-in-one Windows 11 ARM64 flashing & dualboot toolkit for the **Xiaomi Pad 6 (`pipa`, Snapdragon 870 / SM8250-AC)** — built automatically via GitHub Actions and published in **[Releases](https://github.com/SILENT-KERNEL404/pipa-woa-flasher/releases/latest)**.

## Included Tools

| Tool | Asset | Purpose |
| --- | --- | --- |
| **1. Full WinInstaller ZIP (No PC, Nabu-style)** | [`PIPA_WinInstaller_*.zip`](https://github.com/SILENT-KERNEL404/pipa-woa-flasher/releases/tag/Pipa-WinInstaller) | All-in-one TWRP/OrangeFox recovery-flashable ZIP with `installer/pe.img` (`WinPE23H2.img`), `installer/uefi.img` (`pipa_k`, **Secure Boot OFF**), unpacked `XiaomiPad6-Drivers-*-Desktop.7z` (`components/`, `definitions/`, `tools/DriverUpdater/ARM64/`, `apps/`, `Cert/`), automated `install.bat` (`testsigning` + `nointegritychecks` + DISM `/ForceUnsigned` + offline CA & USB/BitLocker tweaks), static ARM64 recovery tools, `sta.exe`, and `PipaWOAHelper.apk`. Dynamic `ESP_PART_NO` detection and `ro.product.device == pipa` guard. |
| **2. Windows PC Flasher (GUI + CLI)** | `PipaWoaFlasher-PC.zip` | WinForms GUI & CLI deployer: checks `pipa` over ADB/Fastboot, backs up critical partitions (SHA-256), downloads & verifies the latest `XiaomiPad6-Drivers-*-Desktop.7z`, applies Win11 ARM64 ESD/WIM (4K USB sector guard), runs `DriverUpdater.exe` + offline test-cert CA injection, copies firmware blobs, configures `bcdboot` + `testsigning`, and boots/flashes UEFI. |
| **3. Lightweight Recovery Helper ZIP** | `Pipa-WinInstaller.zip` | Small config-driven recovery helper (`pipa_woa.conf`): safe default partition backup, optional GPT resize/create (`esp` + `win` with `confirm_wipe_userdata=YES`), UFS Mass Storage mode (`mount_msc`), UEFI flashing (`install_uefi`), and firmware copying (`copy_fw`). Strictly guarded for `ro.product.device == pipa`. |
| **4. Android WOA Helper App** | `PipaWOAHelper.apk` | Material 3 rooted Android app (`com.silentkernel.pipawoa`, Magisk/KernelSU): one-tap `boot.img` backup (+ copy to `WINPIPA`), critical partition backup, mount/unmount `WINPIPA`, firmware copier, Quickboot to Windows (with backup check & confirmation dialog), and Bootloader/Recovery reboot buttons. |
| **5. WebUSB Fastboot Flasher** | `pipa-web-flasher.zip` / [Live Site](https://silent-kernel404.github.io/pipa-woa-flasher/) | Zero-install Chrome/Edge browser Fastboot tool: inspects `product`/`unlocked`/`current-slot`/`battery-voltage`, temp-boots `Mu-pipa.img` or `recovery.img`, flashes `boot_a`/`boot_b` (typed `FLASH` confirmation), switches active slots, and links the latest driver pack release. |

> [!NOTE]
> The full `PIPA_WinInstaller_*.zip` builds `SILENT-KERNEL404/Mu-Silicium` with **`ENABLE_SECUREBOOT=0`** (Secure Boot OFF) and configures Windows BCD with `testsigning on` and `nointegritychecks on`. Proprietary device firmware blobs (`nt36532_*.bin`, `htbtfw20.tlv`/`htnv20.bin`, `adsp.*`, `aw88230_2113_pipa.bin`, `bd_pipa255.elf`, `slpi.*`) are not redistributed; see `ToolBox/README.txt` inside the ZIP.

## Related Repositories

- **Full Driver Pack (`XiaomiPad6-Drivers-*-Desktop.7z`):** [`SILENT-KERNEL404/windows_oem_xiaomi_pipa`](https://github.com/SILENT-KERNEL404/windows_oem_xiaomi_pipa)
- **Guides & Status:** [`SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6`](https://github.com/SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6)
- **UEFI Source (`pipaPkg`):** [`SILENT-KERNEL404/Mu-Silicium`](https://github.com/SILENT-KERNEL404/Mu-Silicium)
- **Custom Drivers Source:** [`nishant713/woa-pipa-v2`](https://github.com/nishant713/woa-pipa-v2)

> [!WARNING]
> Always back up `boot_a`/`boot_b`, `persist`, `fsc`, `fsg`, and `modem_a`/`modem_b` before modifying partitions or flashing boot images. Never format unknown partitions when Windows prompts during Mass Storage mode.
