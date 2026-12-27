use std::path::PathBuf;
use std::process::Command;
use std::sync::Arc;

use windows::core::PCWSTR;
use windows::Win32::Foundation::ERROR_SUCCESS;
use windows::Win32::System::Registry::{
    RegCloseKey, RegEnumValueW, RegOpenKeyExW, HKEY, HKEY_LOCAL_MACHINE, KEY_READ,
};

use crate::state::SharedHubState;

fn find_asset_dir(candidates: &[&str]) -> Option<PathBuf> {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            for rel in candidates {
                let p = dir.join(rel);
                if p.is_dir() {
                    return Some(p);
                }
            }
        }
    }
    if let Ok(cwd) = std::env::current_dir() {
        for rel in candidates {
            let p = cwd.join(rel);
            if p.is_dir() {
                return Some(p);
            }
        }
    }
    None
}

fn find_pio_tools() -> Option<(PathBuf, PathBuf)> {
    let profile = std::env::var_os("USERPROFILE").map(PathBuf::from)?;
    let penv_py = profile.join(r".platformio\penv\Scripts\python.exe");
    let esptool_py = profile.join(r".platformio\packages\tool-esptoolpy\esptool.py");
    if penv_py.is_file() && esptool_py.is_file() {
        Some((penv_py, esptool_py))
    } else {
        None
    }
}

fn find_pio_exe() -> PathBuf {
    if let Some(profile) = std::env::var_os("USERPROFILE").map(PathBuf::from) {
        let p = profile.join(r".platformio\penv\Scripts\pio.exe");
        if p.is_file() {
            return p;
        }
    }
    PathBuf::from("pio")
}

fn find_com_ports() -> Vec<String> {
    let mut ports = Vec::new();
    let subkey: Vec<u16> = "HARDWARE\\DEVICEMAP\\SERIALCOMM\0"
        .encode_utf16()
        .collect();
    let mut hkey = HKEY::default();
    let status = unsafe {
        RegOpenKeyExW(
            HKEY_LOCAL_MACHINE,
            PCWSTR(subkey.as_ptr()),
            0,
            KEY_READ,
            &mut hkey,
        )
    };
    if status != ERROR_SUCCESS {
        return ports;
    }

    let mut idx = 0u32;
    let mut name_buf = [0u16; 256];
    let mut data_buf = [0u8; 256];
    loop {
        let mut name_len = name_buf.len() as u32;
        let mut data_len = data_buf.len() as u32;
        let mut reg_type = 0u32;
        let res = unsafe {
            RegEnumValueW(
                hkey,
                idx,
                windows::core::PWSTR(name_buf.as_mut_ptr()),
                &mut name_len,
                None,
                Some(&mut reg_type),
                Some(data_buf.as_mut_ptr()),
                Some(&mut data_len),
            )
        };
        if res != ERROR_SUCCESS {
            break;
        }
        let val_name = String::from_utf16_lossy(&name_buf[..name_len as usize]);
        let wide_len = (data_len as usize) / 2;
        let mut wide = Vec::with_capacity(wide_len);
        for chunk in data_buf[..wide_len * 2].chunks_exact(2) {
            let u = u16::from_le_bytes([chunk[0], chunk[1]]);
            if u == 0 {
                break;
            }
            wide.push(u);
        }
        let com_name = String::from_utf16_lossy(&wide);
        // Prefer USB Serial / USB-JTAG devices
        if val_name.contains("USBSER") || com_name.starts_with("COM") {
            ports.push(com_name);
        }
        idx += 1;
    }
    unsafe {
        let _ = RegCloseKey(hkey);
    }
    ports
}

fn find_espressif_port() -> Option<String> {
    // Check PowerShell PnP for Espressif VID_303A first; fallback to highest USBSER COM port
    let out = Command::new("powershell")
        .args([
            "-NoProfile",
            "-Command",
            "Get-CimInstance Win32_SerialPort | Where-Object { $_.PNPDeviceID -match 'VID_303A' } | Select-Object -ExpandProperty DeviceID",
        ])
        .output()
        .ok();

    if let Some(o) = out {
        let txt = String::from_utf8_lossy(&o.stdout);
        if let Some(line) = txt.lines().map(str::trim).find(|l| l.starts_with("COM")) {
            return Some(line.to_string());
        }
    }

    find_com_ports().into_iter().last()
}

pub fn start_flash_async(state: &SharedHubState) {
    {
        let mut guard = state.lock().unwrap();
        if guard.flash_in_progress {
            return;
        }
        guard.flash_in_progress = true;
        guard.flash_status = "DETECTING ESP32-C3 PORT...".to_string();
    }

    let state_bg = Arc::clone(state);
    std::thread::spawn(move || {
        let port = match find_espressif_port() {
            Some(p) => p,
            None => {
                let mut guard = state_bg.lock().unwrap();
                guard.flash_in_progress = false;
                guard.flash_status = "NO ESP32-C3 COM PORT FOUND".to_string();
                return;
            }
        };

        {
            let mut guard = state_bg.lock().unwrap();
            guard.flash_status = format!("FLASHING {port}...");
        }

        let pio_dir = find_asset_dir(&["esp32c3_ble_mic", r"esp32-mic-hub\esp32c3_ble_mic"]);
        let fw_dir = find_asset_dir(&["firmware", r"esp32-mic-hub\firmware"])
            .or_else(|| pio_dir.as_ref().map(|d| d.join(r".pio\build\esp32c3")));

        let ok = if let Some(ref bdir) = fw_dir {
            let bootloader = bdir.join("bootloader.bin");
            let partitions = bdir.join("partitions.bin");
            let boot_app0 = bdir.join("boot_app0.bin");
            let firmware = bdir.join("firmware.bin");

            if bootloader.is_file() && partitions.is_file() && firmware.is_file() {
                let mut flash_args: Vec<String> = vec![
                    "--chip".into(),
                    "esp32c3".into(),
                    "--port".into(),
                    port.clone(),
                    "--baud".into(),
                    "460800".into(),
                    "--before".into(),
                    "default_reset".into(),
                    "--after".into(),
                    "hard_reset".into(),
                    "write_flash".into(),
                    "-z".into(),
                    "--flash_mode".into(),
                    "dio".into(),
                    "--flash_freq".into(),
                    "80m".into(),
                    "--flash_size".into(),
                    "4MB".into(),
                    "0x0000".into(),
                    bootloader.to_string_lossy().into_owned(),
                    "0x8000".into(),
                    partitions.to_string_lossy().into_owned(),
                ];
                if boot_app0.is_file() {
                    flash_args.push("0xe000".into());
                    flash_args.push(boot_app0.to_string_lossy().into_owned());
                }
                flash_args.push("0x10000".into());
                flash_args.push(firmware.to_string_lossy().into_owned());

                if let Some((py, esptool)) = find_pio_tools() {
                    let res = Command::new(py)
                        .arg(esptool)
                        .args(&flash_args)
                        .output();
                    matches!(res, Ok(o) if o.status.success())
                } else {
                    let res = Command::new("esptool").args(&flash_args).output();
                    if matches!(res, Ok(ref o) if o.status.success()) {
                        true
                    } else if let Some(ref pdir) = pio_dir {
                        let pio = find_pio_exe();
                        let r2 = Command::new(pio)
                            .args(["run", "-t", "upload", "--upload-port", &port])
                            .current_dir(pdir)
                            .output();
                        matches!(r2, Ok(o) if o.status.success())
                    } else {
                        false
                    }
                }
            } else if let Some(ref pdir) = pio_dir {
                let pio = find_pio_exe();
                let res = Command::new(pio)
                    .args(["run", "-t", "upload", "--upload-port", &port])
                    .current_dir(pdir)
                    .output();
                matches!(res, Ok(o) if o.status.success())
            } else {
                false
            }
        } else {
            false
        };

        let mut guard = state_bg.lock().unwrap();
        guard.flash_in_progress = false;
        if ok {
            guard.flash_status = format!("FLASH OK ({port}) // UNPLUG & REPLUG IF NEEDED");
        } else {
            guard.flash_status = format!("FLASH FAILED ON {port}");
        }
    });
}
