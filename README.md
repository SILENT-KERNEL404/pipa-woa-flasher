# Pipa WOA Flasher Suite (`pipa`)

All-in-one Windows 11 ARM64 flashing & dualboot toolkit for the **Xiaomi Pad 6 (`pipa`, Snapdragon 870 / SM8250-AC)** — built automatically via GitHub Actions and published in **[Releases](https://github.com/SILENT-KERNEL404/pipa-woa-flasher/releases/latest)**.

## Included Tools

| Tool | Asset | Purpose |
| --- | --- | --- |
| **1. Windows PC Flasher (GUI + CLI)** | `PipaWoaFlasher-PC.zip` | WinForms GUI & CLI deployer: checks `pipa` over ADB/Fastboot, backs up critical partitions (SHA-256), downloads & verifies the latest `XiaomiPad6-Drivers-*-Desktop.7z`, applies Win11 ARM64 ESD/WIM (4K USB sector guard), runs `DriverUpdater.exe` + offline test-cert CA injection, copies firmware blobs, configures `bcdboot` + `testsigning`, and boots/flashes UEFI. |
| **2. TWRP / OrangeFox Recovery ZIP** | `Pipa-WinInstaller.zip` | Config-driven recovery helper (`pipa_woa.conf`): safe default partition backup, optional GPT resize/create (`esp` + `win` with `confirm_wipe_userdata=YES`), UFS Mass Storage mode (`mount_msc`), UEFI flashing (`install_uefi`), and firmware copying (`copy_fw`). Strictly guarded for `ro.product.device == pipa`. |
| **3. Android WOA Helper App** | `PipaWOAHelper.apk` | Material 3 rooted Android app (`com.silentkernel.pipawoa`, Magisk/KernelSU): one-tap `boot.img` backup (+ copy to `WINPIPA`), critical partition backup, mount/unmount `WINPIPA`, firmware copier, Quickboot to Windows (with backup check & confirmation dialog), and Bootloader/Recovery reboot buttons. |
| **4. WebUSB Fastboot Flasher** | `pipa-web-flasher.zip` / GitHub Pages | Zero-install Chrome/Edge browser Fastboot tool: inspects `product`/`unlocked`/`current-slot`/`battery-voltage`, temp-boots `Mu-pipa.img` or `recovery.img`, flashes `boot_a`/`boot_b` (typed `FLASH` confirmation), switches active slots, and links the latest driver pack release. |

## Related Repositories

- **Full Driver Pack (`XiaomiPad6-Drivers-*-Desktop.7z`):** [`SILENT-KERNEL404/windows_oem_xiaomi_pipa`](https://github.com/SILENT-KERNEL404/windows_oem_xiaomi_pipa)
- **Guides & Status:** [`SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6`](https://github.com/SILENT-KERNEL404/Port-Windows-11-Xiaomi-Pad-6)
- **UEFI Source (`pipaPkg`):** [`SILENT-KERNEL404/Mu-Silicium`](https://github.com/SILENT-KERNEL404/Mu-Silicium)
- **Custom Drivers Source:** [`nishant713/woa-pipa-v2`](https://github.com/nishant713/woa-pipa-v2)

> [!WARNING]
> Always back up `boot_a`/`boot_b`, `persist`, `fsc`, `fsg`, and `modem_a`/`modem_b` before modifying partitions or flashing boot images. Never format unknown partitions when Windows prompts during Mass Storage mode.
