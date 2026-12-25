package com.silentkernel.pipawoa

import android.os.Bundle
import android.widget.TextView
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.google.android.material.button.MaterialButton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.BufferedReader
import java.io.InputStreamReader

class MainActivity : AppCompatActivity() {

    private lateinit var txtStatus: TextView
    private lateinit var txtLog: TextView
    private var device = "unknown"
    private var slot = "_a"
    private var hasRoot = false

    private val uefiPath = "/sdcard/PipaWOA/UEFI/Mu-pipa.img"
    private val backupDir = "/sdcard/PipaWOA/Backups"
    private val fwDir = "/sdcard/PipaWOA/fw"
    private val winMount = "/mnt/Windows"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        txtStatus = findViewById(R.id.txtStatus)
        txtLog = findViewById(R.id.txtLog)

        findViewById<MaterialButton>(R.id.btnQuickboot).setOnClickListener { confirmQuickboot() }
        findViewById<MaterialButton>(R.id.btnMount).setOnClickListener { toggleMountWindows() }
        findViewById<MaterialButton>(R.id.btnBackupBoot).setOnClickListener { backupBoot() }
        findViewById<MaterialButton>(R.id.btnBackupAll).setOnClickListener { backupCritical() }
        findViewById<MaterialButton>(R.id.btnCopyFw).setOnClickListener { copyFirmware() }
        findViewById<MaterialButton>(R.id.btnFastboot).setOnClickListener { runShell("reboot bootloader", "Rebooting to Fastboot...") }
        findViewById<MaterialButton>(R.id.btnRecovery).setOnClickListener { runShell("reboot recovery", "Rebooting to Recovery...") }

        refreshStatus()
    }

    private fun appendLog(msg: String) {
        runOnUiThread {
            txtLog.append("$msg\n")
        }
    }

    private suspend fun execSu(cmd: String): Pair<Int, String> = withContext(Dispatchers.IO) {
        try {
            val proc = ProcessBuilder("su", "-c", cmd)
                .redirectErrorStream(true)
                .start()
            val out = BufferedReader(InputStreamReader(proc.inputStream)).use { it.readText() }
            val rc = proc.waitFor()
            rc to out.trim()
        } catch (e: Exception) {
            -1 to (e.message ?: "su execution failed")
        }
    }

    private fun refreshStatus() {
        lifecycleScope.launch {
            val (rcId, idOut) = execSu("id")
            hasRoot = rcId == 0 && idOut.contains("uid=0")
            val (_, devOut) = execSu("getprop ro.product.device")
            val (_, slotOut) = execSu("getprop ro.boot.slot_suffix")
            val (_, winBlk) = execSu("test -e /dev/block/by-name/win && echo FOUND || echo MISSING")
            val (_, uefiOk) = execSu("test -f '$uefiPath' && echo FOUND || echo MISSING")

            device = devOut.ifBlank { "unknown" }
            slot = slotOut.ifBlank { "_a" }

            txtStatus.text = buildString {
                append("Device: $device | Slot: $slot | Root: ${if (hasRoot) "OK" else "MISSING"}\n")
                append("WINPIPA: $winBlk | UEFI: $uefiOk ($uefiPath)")
            }
            if (device != "pipa") {
                appendLog("WARN: Device '$device' is not 'pipa' — flashing actions are blocked.")
            }
            if (!hasRoot) {
                appendLog("WARN: Root access (Magisk/KernelSU) is required.")
            }
        }
    }

    private fun requireReady(): Boolean {
        if (!hasRoot) {
            appendLog("ERROR: Root access missing.")
            return false
        }
        if (device != "pipa") {
            appendLog("ERROR: Refusing action on non-pipa device '$device'.")
            return false
        }
        return true
    }

    private fun runShell(cmd: String, label: String) {
        if (!requireReady()) return
        appendLog("> $label")
        lifecycleScope.launch {
            val (rc, out) = execSu(cmd)
            if (out.isNotBlank()) appendLog(out)
            appendLog(if (rc == 0) "OK" else "FAILED (exit $rc)")
        }
    }

    private fun backupBoot() {
        if (!requireReady()) return
        val cmd = """
            mkdir -p '$backupDir'
            dd if=/dev/block/by-name/boot$slot of='$backupDir/android_boot$slot.img' bs=4194304 &&
            if mountpoint -q '$winMount'; then
              cp -f '$backupDir/android_boot$slot.img' '$winMount/boot.img' &&
              echo "Copied boot.img to $winMount/boot.img"
            fi
            ls -lh '$backupDir/android_boot$slot.img'
        """.trimIndent()
        runShell(cmd, "Backing up boot$slot...")
    }

    private fun backupCritical() {
        if (!requireReady()) return
        val cmd = """
            mkdir -p '$backupDir'
            for p in boot_a boot_b dtbo_a dtbo_b vendor_boot_a vendor_boot_b persist fsc fsg modem_a modem_b; do
              if [ -e "/dev/block/by-name/${'$'}p" ]; then
                echo "Dumping ${'$'}p..."
                dd if="/dev/block/by-name/${'$'}p" of="$backupDir/${'$'}p.img" bs=4194304 2>/dev/null || echo "WARN: failed ${'$'}p"
              fi
            done
            ls -lh '$backupDir'
        """.trimIndent()
        runShell(cmd, "Backing up critical partitions...")
    }

    private fun toggleMountWindows() {
        if (!requireReady()) return
        val cmd = """
            mkdir -p '$winMount'
            if mountpoint -q '$winMount'; then
              umount '$winMount' && echo "Unmounted $winMount"
            else
              (mount -t ntfs3 -o rw /dev/block/by-name/win '$winMount' || mount.ntfs /dev/block/by-name/win '$winMount' || ntfs-3g /dev/block/by-name/win '$winMount') &&
              echo "Mounted WINPIPA at $winMount"
            fi
        """.trimIndent()
        runShell(cmd, "Toggling WINPIPA mount...")
    }

    private fun copyFirmware() {
        if (!requireReady()) return
        val cmd = """
            test -d '$fwDir' || { echo "Missing $fwDir"; exit 1; }
            mountpoint -q '$winMount' || { echo "Mount WINPIPA first"; exit 1; }
            mkdir -p '$winMount/Windows/System32/drivers'
            cp -rv '$fwDir/'* '$winMount/Windows/System32/drivers/' && sync
        """.trimIndent()
        runShell(cmd, "Copying firmware to WINPIPA...")
    }

    private fun confirmQuickboot() {
        if (!requireReady()) return
        AlertDialog.Builder(this)
            .setTitle("Quickboot to Windows?")
            .setMessage("This will flash $uefiPath to boot$slot (after verifying/creating backup android_boot$slot.img) and reboot.")
            .setPositiveButton("Flash & Reboot") { _, _ ->
                val cmd = """
                    test -f '$uefiPath' || { echo "UEFI missing: $uefiPath"; exit 1; }
                    mkdir -p '$backupDir'
                    if [ ! -f '$backupDir/android_boot$slot.img' ]; then
                      dd if=/dev/block/by-name/boot$slot of='$backupDir/android_boot$slot.img' bs=4194304 || exit 1
                    fi
                    dd if='$uefiPath' of=/dev/block/by-name/boot$slot bs=4194304 && sync && reboot
                """.trimIndent()
                runShell(cmd, "Flashing UEFI to boot$slot and rebooting...")
            }
            .setNegativeButton("Cancel", null)
            .show()
    }
}
