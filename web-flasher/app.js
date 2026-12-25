(() => {
  const FASTBOOT_CLASS = 0xff;
  const FASTBOOT_SUBCLASS = 0x42;
  const FASTBOOT_PROTOCOL = 0x03;
  const CHUNK_SIZE = 1024 * 1024; // 1 MiB

  const $ = (id) => document.getElementById(id);
  const enc = new TextEncoder();
  const dec = new TextDecoder();

  let device = null;
  let epIn = null;
  let epOut = null;
  let selectedFile = null;
  let isPipa = false;
  let isUnlocked = false;
  let busy = false;

  function log(msg, level = 'INFO') {
    const t = new Date().toLocaleTimeString();
    $('logOut').textContent += `[${t}] [${level}] ${msg}\n`;
    $('logOut').scrollTop = $('logOut').scrollHeight;
  }

  function setWarning(msg) {
    const b = $('warnBanner');
    if (!msg) {
      b.classList.add('hidden');
      b.textContent = '';
    } else {
      b.textContent = msg;
      b.classList.remove('hidden');
    }
  }

  function updateButtons() {
    const ready = !!device && !busy;
    $('btnRefresh').disabled = !ready;
    $('btnSlotA').disabled = !ready || !isPipa;
    $('btnSlotB').disabled = !ready || !isPipa;
    $('btnRebootBl').disabled = !ready;
    $('btnReboot').disabled = !ready;
    $('btnBoot').disabled = !ready || !selectedFile || !isPipa;
    $('btnFlash').disabled = !ready || !selectedFile || !isPipa || !isUnlocked;
  }

  async function readResponse() {
    const infoLines = [];
    while (true) {
      const res = await device.transferIn(epIn, 64);
      if (res.status !== 'ok' || !res.data || res.data.byteLength < 4) {
        throw new Error(`USB transferIn error: ${res.status}`);
      }
      const text = dec.decode(res.data);
      const tag = text.slice(0, 4);
      const body = text.slice(4);
      if (tag === 'INFO') {
        infoLines.push(body);
        log(body, 'FASTBOOT');
      } else if (tag === 'OKAY') {
        return { ok: true, data: body, info: infoLines };
      } else if (tag === 'FAIL') {
        return { ok: false, data: body, info: infoLines };
      } else if (tag === 'DATA') {
        return { ok: true, dataTag: true, size: parseInt(body, 16), info: infoLines };
      } else {
        throw new Error(`Unexpected fastboot response: ${text}`);
      }
    }
  }

  async function sendCmd(cmd) {
    await device.transferOut(epOut, enc.encode(cmd));
    return await readResponse();
  }

  async function getVar(name) {
    const r = await sendCmd(`getvar:${name}`);
    return r.ok ? r.data.trim() : '';
  }

  async function refreshInfo() {
    if (!device) return;
    busy = true;
    updateButtons();
    try {
      const product = await getVar('product');
      const unlocked = await getVar('unlocked');
      const slot = await getVar('current-slot');
      const batt = await getVar('battery-voltage');

      $('valProduct').textContent = product || 'unknown';
      $('valUnlocked').textContent = unlocked || 'unknown';
      $('valSlot').textContent = slot || 'unknown';
      $('valBattery').textContent = batt ? `${batt} mV` : 'unknown';

      isPipa = product === 'pipa';
      isUnlocked = unlocked === 'yes';

      if (slot === 'a' || slot === 'b') {
        $('slotSelect').value = slot;
      }

      if (!isPipa) {
        setWarning(`Safety block: Connected device reports product="${product || 'unknown'}", expected "pipa". Boot/Flash disabled.`);
        $('connDot').className = 'dot warn';
        $('connText').textContent = `Wrong device (${product || '?'})`;
      } else if (!isUnlocked) {
        setWarning('Bootloader does not report unlocked=yes. Permanent flashing is disabled.');
        $('connDot').className = 'dot warn';
        $('connText').textContent = 'pipa (Locked)';
      } else {
        setWarning('');
        $('connDot').className = 'dot ok';
        $('connText').textContent = `Connected: pipa (slot ${slot || '?'})`;
      }
      log(`Device info: product=${product} unlocked=${unlocked} slot=${slot} batt=${batt}`);
    } catch (e) {
      log(`Failed reading device info: ${e.message}`, 'ERROR');
    } finally {
      busy = false;
      updateButtons();
    }
  }

  async function connect() {
    if (!('usb' in navigator)) {
      setWarning('WebUSB is not supported in this browser. Use Chrome, Edge, or Chromium on desktop/Android.');
      log('WebUSB API unavailable.', 'ERROR');
      return;
    }
    try {
      device = await navigator.usb.requestDevice({
        filters: [{ classCode: FASTBOOT_CLASS, subclassCode: FASTBOOT_SUBCLASS, protocolCode: FASTBOOT_PROTOCOL }],
      });
      await device.open();
      if (device.configuration === null) {
        await device.selectConfiguration(1);
      }

      let found = null;
      for (const iface of device.configuration.interfaces) {
        for (const alt of iface.alternates) {
          if (alt.interfaceClass === FASTBOOT_CLASS && alt.interfaceSubclass === FASTBOOT_SUBCLASS && alt.interfaceProtocol === FASTBOOT_PROTOCOL) {
            const inEp = alt.endpoints.find((e) => e.direction === 'in' && e.type === 'bulk');
            const outEp = alt.endpoints.find((e) => e.direction === 'out' && e.type === 'bulk');
            if (inEp && outEp) {
              found = { iface: iface.interfaceNumber, alt: alt.alternateSetting, inEp: inEp.endpointNumber, outEp: outEp.endpointNumber };
              break;
            }
          }
        }
        if (found) break;
      }
      if (!found) throw new Error('No Fastboot bulk interface found on USB device.');

      await device.claimInterface(found.iface);
      if (found.alt !== 0) {
        await device.selectAlternateInterface(found.iface, found.alt);
      }
      epIn = found.inEp;
      epOut = found.outEp;
      log(`Opened USB device: ${device.productName || 'Fastboot'} (iface ${found.iface})`);
      await refreshInfo();
    } catch (e) {
      log(`Connect error: ${e.message}`, 'ERROR');
      device = null;
      $('connDot').className = 'dot';
      $('connText').textContent = 'Disconnected';
      updateButtons();
    }
  }

  async function downloadFile(file) {
    const buf = new Uint8Array(await file.arrayBuffer());
    const sizeHex = buf.byteLength.toString(16).padStart(8, '0');
    log(`Sending ${file.name} (${(buf.byteLength / (1024 * 1024)).toFixed(2)} MiB)...`);
    const resp = await sendCmd(`download:${sizeHex}`);
    if (!resp.dataTag) throw new Error(`Device rejected download: ${resp.data}`);

    $('progWrap').classList.remove('hidden');
    let offset = 0;
    while (offset < buf.byteLength) {
      const end = Math.min(offset + CHUNK_SIZE, buf.byteLength);
      await device.transferOut(epOut, buf.subarray(offset, end));
      offset = end;
      const pct = Math.round((offset / buf.byteLength) * 100);
      $('progBar').style.width = `${pct}%`;
      $('progText').textContent = `${pct}%`;
    }
    const done = await readResponse();
    if (!done.ok) throw new Error(`Download failed: ${done.data}`);
    log('Download OK.');
  }

  async function tempBoot() {
    if (!selectedFile || !device) return;
    busy = true;
    updateButtons();
    try {
      await downloadFile(selectedFile);
      log('Sending boot command...');
      const r = await sendCmd('boot');
      if (!r.ok) throw new Error(`boot failed: ${r.data}`);
      log('Boot command accepted! Your Xiaomi Pad 6 should start booting now.');
    } catch (e) {
      log(e.message, 'ERROR');
    } finally {
      busy = false;
      updateButtons();
    }
  }

  async function flashBootSlot(slot) {
    if (!selectedFile || !device) return;
    busy = true;
    updateButtons();
    try {
      await downloadFile(selectedFile);
      log(`Flashing boot_${slot}...`);
      const r = await sendCmd(`flash:boot_${slot}`);
      if (!r.ok) throw new Error(`flash failed: ${r.data}`);
      log(`Flashed boot_${slot} successfully!`);
    } catch (e) {
      log(e.message, 'ERROR');
    } finally {
      busy = false;
      updateButtons();
    }
  }

  async function simpleCmd(cmd, label) {
    busy = true;
    updateButtons();
    try {
      log(label);
      const r = await sendCmd(cmd);
      log(r.ok ? `OK ${r.data}` : `FAIL ${r.data}`, r.ok ? 'INFO' : 'ERROR');
      if (cmd.startsWith('set_active:')) await refreshInfo();
    } catch (e) {
      log(e.message, 'ERROR');
    } finally {
      busy = false;
      updateButtons();
    }
  }

  async function loadLatestDriverLink() {
    try {
      const res = await fetch('https://api.github.com/repos/SILENT-KERNEL404/windows_oem_xiaomi_pipa/releases/latest');
      if (!res.ok) return;
      const rel = await res.json();
      const asset = (rel.assets || []).find((a) => /^XiaomiPad6-Drivers-.*-Desktop\.7z$/.test(a.name));
      if (!asset) return;
      const mb = (asset.size / (1024 * 1024)).toFixed(1);
      $('dlLinks').firstElementChild.innerHTML = `<a href="${asset.browser_download_url}" target="_blank" rel="noopener">Full Driver Pack: ${asset.name} (${mb} MiB)</a>`;
    } catch (_) {}
  }

  $('btnConnect').addEventListener('click', connect);
  $('btnRefresh').addEventListener('click', refreshInfo);
  $('btnBoot').addEventListener('click', tempBoot);
  $('btnSlotA').addEventListener('click', () => simpleCmd('set_active:a', 'Setting active slot A...'));
  $('btnSlotB').addEventListener('click', () => simpleCmd('set_active:b', 'Setting active slot B...'));
  $('btnRebootBl').addEventListener('click', () => simpleCmd('reboot-bootloader', 'Rebooting to bootloader...'));
  $('btnReboot').addEventListener('click', () => simpleCmd('reboot', 'Rebooting system...'));
  $('btnClearLog').addEventListener('click', () => { $('logOut').textContent = ''; });

  $('imgInput').addEventListener('change', (ev) => {
    selectedFile = ev.target.files[0] || null;
    $('fileLabel').textContent = selectedFile
      ? `${selectedFile.name} (${(selectedFile.size / (1024 * 1024)).toFixed(2)} MiB)`
      : 'Choose Mu-pipa.img or recovery.img';
    updateButtons();
  });

  $('btnFlash').addEventListener('click', () => {
    const slot = $('slotSelect').value;
    $('flashModalMsg').textContent = `This will permanently flash "${selectedFile.name}" to boot_${slot}. Make sure you have a backup of your Android boot image!`;
    $('flashConfirmInput').value = '';
    $('btnModalConfirm').disabled = true;
    $('flashModal').classList.remove('hidden');
  });
  $('flashConfirmInput').addEventListener('input', (ev) => {
    $('btnModalConfirm').disabled = ev.target.value !== 'FLASH';
  });
  $('btnModalCancel').addEventListener('click', () => $('flashModal').classList.add('hidden'));
  $('btnModalConfirm').addEventListener('click', () => {
    $('flashModal').classList.add('hidden');
    flashBootSlot($('slotSelect').value);
  });

  navigator.usb?.addEventListener('disconnect', (ev) => {
    if (ev.device === device) {
      device = null;
      isPipa = false;
      isUnlocked = false;
      $('connDot').className = 'dot';
      $('connText').textContent = 'Disconnected';
      log('USB device disconnected.', 'WARN');
      updateButtons();
    }
  });

  log('Ready. Connect your Xiaomi Pad 6 in Fastboot mode using Chrome or Edge.');
  loadLatestDriverLink();
})();
