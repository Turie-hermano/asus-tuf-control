//! Núcleo compartilhado entre `asustufd` (daemon de sessão) e `asustuf-helper` (root).
//!
//! Tudo aqui é leitura de sysfs/proc ou chamada de utilitários do projeto; nenhuma
//! operação mutante de hardware é feita nesta biblioteca.  Mutações ficam no helper
//! e nos scripts já validados (`asustuf-mux-switch`, `cardwire`, `asusctl`).

use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

pub const EXPECTED_DSDT_SHA256: &str =
    "8989e1958c844c6442df9404b2b826c9c6698fee0069c007719cdf55c8bf5c1f";
pub const DSDT_OVERRIDE_PATH: &str = "/etc/initcpio/acpi_override/dsdt.aml";

/// Raiz do projeto (contém bin/, gamevisual/, kernel/).
pub fn root_dir() -> PathBuf {
    if let Ok(r) = env::var("ASUSTUF_ROOT") {
        if !r.is_empty() {
            return PathBuf::from(r);
        }
    }
    if Path::new("bin/asustuf-gamevisual").is_file() {
        if let Ok(cwd) = env::current_dir() {
            return cwd;
        }
    }
    if let Ok(exe) = env::current_exe() {
        for anc in exe.ancestors().skip(1).take(4) {
            if anc.join("bin/asustuf-gamevisual").is_file() {
                return anc.to_path_buf();
            }
        }
    }
    PathBuf::from("/usr/local/lib/asustuf")
}

pub fn now_epoch() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

pub fn read_trim(path: impl AsRef<Path>) -> Option<String> {
    fs::read_to_string(path).ok().map(|s| s.trim().to_string())
}

pub fn read_first_line(path: impl AsRef<Path>) -> Option<String> {
    read_trim(path)
}

pub fn sha256_file(path: impl AsRef<Path>) -> Option<String> {
    let data = fs::read(path).ok()?;
    let mut h = Sha256::new();
    h.update(&data);
    Some(format!("{:x}", h.finalize()))
}

/// Roda um comando e devolve (rc, stdout, stderr); rc=-1 se não executou.
pub fn cmd_output(cmd: &str, args: &[&str]) -> (i32, String, String) {
    match Command::new(cmd).args(args).env("LC_ALL", "C").output() {
        Ok(out) => (
            out.status.code().unwrap_or(-1),
            String::from_utf8_lossy(&out.stdout).to_string(),
            String::from_utf8_lossy(&out.stderr).to_string(),
        ),
        Err(e) => (-1, String::new(), e.to_string()),
    }
}

pub fn cmd_output_env(cmd: &str, args: &[&str], extra_env: &[(&str, &str)]) -> (i32, String, String) {
    let mut c = Command::new(cmd);
    c.args(args).env("LC_ALL", "C");
    for (k, v) in extra_env {
        c.env(k, v);
    }
    match c.output() {
        Ok(out) => (
            out.status.code().unwrap_or(-1),
            String::from_utf8_lossy(&out.stdout).to_string(),
            String::from_utf8_lossy(&out.stderr).to_string(),
        ),
        Err(e) => (-1, String::new(), e.to_string()),
    }
}

pub fn home_of_user(user: &str) -> Option<String> {
    let passwd = fs::read_to_string("/etc/passwd").ok()?;
    for line in passwd.lines() {
        let f: Vec<&str> = line.split(':').collect();
        if f.len() >= 6 && f[0] == user {
            return Some(f[5].to_string());
        }
    }
    None
}

/// Home do usuário da sessão gráfica mesmo quando chamado como root.
pub fn desktop_home() -> PathBuf {
    for key in ["ASUSTUF_HOME", "HOME"] {
        if let Ok(h) = env::var(key) {
            if !h.is_empty() && Path::new(&h).is_dir() {
                if key == "HOME" && env::var("ASUSTUF_HOME").is_ok() {
                    continue;
                }
                return PathBuf::from(h);
            }
        }
    }
    if let Ok(u) = env::var("ASUSTUF_USER") {
        if let Some(h) = home_of_user(&u) {
            return PathBuf::from(h);
        }
    }
    if let Ok(u) = env::var("SUDO_USER") {
        if u != "root" {
            if let Some(h) = home_of_user(&u) {
                return PathBuf::from(h);
            }
        }
    }
    env::var("HOME").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from("/root"))
}

fn card_vendor(card_name: &str) -> Option<String> {
    read_trim(format!("/sys/class/drm/{card_name}/device/vendor"))
}

/// Lista conectores eDP de todos os cards DRM com vendor e status.
pub fn edp_connectors() -> Vec<Value> {
    let mut out = Vec::new();
    let mut cards: Vec<(String, String)> = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/class/drm") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if let Some((card, _)) = name.split_once('-') {
                if card.starts_with("card") && !cards.iter().any(|(c, _)| c == card) {
                    if let Some(v) = card_vendor(card) {
                        cards.push((card.to_string(), v));
                    }
                }
            }
        }
    }
    cards.sort();
    for (card, vendor) in cards {
        let prefix = format!("{card}-eDP-");
        if let Ok(rd) = fs::read_dir("/sys/class/drm") {
            let mut names: Vec<String> = rd
                .flatten()
                .map(|e| e.file_name().to_string_lossy().to_string())
                .filter(|n| n.starts_with(&prefix))
                .collect();
            names.sort();
            for n in names {
                let status = read_trim(format!("/sys/class/drm/{n}/status")).unwrap_or_else(|| "unknown".into());
                let edid_bytes = fs::read(format!("/sys/class/drm/{n}/edid")).map(|b| b.len()).unwrap_or(0);
                let gpu = match vendor.as_str() {
                    "0x10de" => "dgpu",
                    "0x8086" | "0x1002" => "igpu",
                    _ => "other",
                };
                out.push(json!({
                    "connector": n,
                    "card": card,
                    "gpu": gpu,
                    "vendor": vendor,
                    "status": status,
                    "connected": status == "connected",
                    "edid_bytes": edid_bytes,
                }));
            }
        }
    }
    out
}

/// "dgpu" se o painel eDP está conectado no card NVIDIA; "igpu" se conectado em Intel/AMD; senão "unknown".
pub fn panel_mux_state() -> &'static str {
    let conns = edp_connectors();
    if conns.iter().any(|c| c["gpu"] == "dgpu" && c["connected"] == true) {
        "dgpu"
    } else if conns.iter().any(|c| c["gpu"] == "igpu" && c["connected"] == true) {
        "igpu"
    } else {
        "unknown"
    }
}

pub fn asus_attrs() -> Value {
    let base = "/sys/class/firmware-attributes/asus-armoury/attributes";
    let mut map = serde_json::Map::new();
    if let Ok(rd) = fs::read_dir(base) {
        let mut names: Vec<String> = rd
            .flatten()
            .map(|e| e.file_name().to_string_lossy().to_string())
            .collect();
        names.sort();
        for n in names {
            if let Some(v) = read_trim(format!("{base}/{n}/current_value")) {
                map.insert(n, Value::String(v));
            }
        }
    }
    Value::Object(map)
}

fn nvidia_pci() -> Option<(String, String)> {
    if let Ok(rd) = fs::read_dir("/sys/class/drm") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            let Some((card, _)) = name.split_once('-') else { continue };
            if !card.starts_with("card") {
                continue;
            }
            if card_vendor(card).as_deref() == Some("0x10de") {
                let link = fs::canonicalize(format!("/sys/class/drm/{card}/device")).ok()?;
                let pci = link.file_name()?.to_string_lossy().to_string();
                return Some((card.to_string(), pci));
            }
        }
    }
    None
}

pub fn nvidia_power() -> Value {
    let (card, pci) = nvidia_pci().unwrap_or(("card0".into(), "0000:01:00.0".into()));
    let base = format!("/sys/bus/pci/devices/{pci}");
    let proc_power = format!("/proc/driver/nvidia/gpus/{pci}/power");
    let runtime_d3 = read_trim(&proc_power).and_then(|t| {
        t.lines()
            .find(|l| l.starts_with("Runtime D3 status:"))
            .map(|l| l.trim_start_matches("Runtime D3 status:").trim().to_string())
    });
    json!({
        "card": card,
        "pci": pci,
        "power_state": read_trim(format!("{base}/power_state")),
        "runtime_status": read_trim(format!("{base}/power/runtime_status")),
        "runtime_control": read_trim(format!("{base}/power/control")),
        "runtime_d3_status": runtime_d3,
        "driver_version": nvidia_driver_version(),
    })
}

pub fn nvidia_driver_version() -> Option<String> {
    let line = read_trim("/proc/driver/nvidia/version")?;
    // "NVRM version: NVIDIA UNIX Open Kernel Module for x86_64  620.85.02  Release Build  ..."
    for tok in line.split_whitespace() {
        let parts: Vec<&str> = tok.split('.').collect();
        if parts.len() == 3 && parts.iter().all(|p| !p.is_empty() && p.chars().all(|c| c.is_ascii_digit())) {
            return Some(tok.to_string());
        }
    }
    None
}

pub fn module_abi(root: &Path) -> Option<String> {
    let src = fs::read_to_string(root.join("kernel/asustufmux.c")).ok()?;
    for line in src.lines() {
        if let Some(rest) = line.strip_prefix("#define ASUSTUFMUX_ABI_VERSION") {
            let q: Vec<&str> = rest.split('"').collect();
            if q.len() >= 2 {
                return Some(q[1].to_string());
            }
        }
    }
    None
}

pub fn module_loaded() -> bool {
    fs::read_to_string("/proc/modules")
        .map(|s| s.lines().any(|l| l.starts_with("asustufmux ")))
        .unwrap_or(false)
}

pub fn kwin_pid() -> Option<u32> {
    if let Ok(rd) = fs::read_dir("/proc") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if !name.chars().all(|c| c.is_ascii_digit()) {
                continue;
            }
            if let Ok(comm) = fs::read_to_string(e.path().join("comm")) {
                if comm.trim() == "kwin_wayland" {
                    if let Ok(pid) = name.parse::<u32>() {
                        return Some(pid);
                    }
                }
            }
        }
    }
    None
}

pub fn process_running(comm: &str) -> bool {
    if let Ok(rd) = fs::read_dir("/proc") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if !name.chars().all(|c| c.is_ascii_digit()) {
                continue;
            }
            if let Ok(c) = fs::read_to_string(e.path().join("comm")) {
                if c.trim() == comm {
                    return true;
                }
            }
        }
    }
    false
}

pub fn systemd_active(unit: &str) -> String {
    let (rc, out, _) = cmd_output("systemctl", &["is-active", unit]);
    let s = out.trim().to_string();
    if s.is_empty() {
        format!("inactive(rc={rc})")
    } else {
        s
    }
}

pub fn wake_checks(read_running_dsdt: bool) -> Value {
    let override_sha = sha256_file(DSDT_OVERRIDE_PATH);
    let override_ok = override_sha.as_deref() == Some(EXPECTED_DSDT_SHA256);
    let (running_sha, running_matches, running_error) = if read_running_dsdt {
        match sha256_file("/sys/firmware/acpi/tables/DSDT") {
            Some(h) => {
                let m = h == EXPECTED_DSDT_SHA256;
                (Some(h), Some(m), None)
            }
            None => (None, None, Some("sem permissao para ler /sys/firmware/acpi/tables/DSDT".to_string())),
        }
    } else {
        (None, None, None)
    };

    let hook_ok = fs::read_to_string("/etc/mkinitcpio.conf")
        .map(|s| {
            s.lines().any(|l| {
                let t = l.trim();
                !t.starts_with('#') && t.starts_with("HOOKS=") && t.contains("acpi_override")
            })
        })
        .unwrap_or(false);

    let mem_sleep_raw = read_trim("/sys/power/mem_sleep").unwrap_or_default();
    let s2idle = mem_sleep_raw.contains("[s2idle]");

    let wakeup_raw = read_trim("/proc/acpi/wakeup").unwrap_or_default();
    let lid0_lines: Vec<&str> = wakeup_raw
        .lines()
        .filter(|l| l.split_whitespace().next() == Some("LID0"))
        .collect();
    let lid0_enabled = lid0_lines.iter().any(|l| l.contains("*enabled"));
    let lid0_line = lid0_lines.first().map(|s| s.trim().to_string());

    // Touchpad I2C: ASUP1205 e ITE5570 (mesmos dispositivos do laudo de wake).
    let mut touchpad_sources: Vec<String> = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/bus/i2c/devices") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if name.contains("ASUP1205") || name.contains("ITE5570") {
                let p = e.path().join("power/wakeup");
                if let Some(v) = read_trim(&p) {
                    touchpad_sources.push(format!("{name}={v}"));
                }
            }
        }
    }
    touchpad_sources.sort();
    let touchpad_wakeup = touchpad_sources.iter().any(|s| s.ends_with("=enabled"));

    let rtc_wakeup = read_trim("/sys/class/rtc/rtc0/device/power/wakeup").as_deref() == Some("enabled");
    let resume = read_trim("/sys/power/resume").unwrap_or_default();
    let cmdline = read_trim("/proc/cmdline").unwrap_or_default();
    let hibernate_configured = !resume.is_empty() && resume != "0:0" && cmdline.contains("resume=");

    let checks = json!({
        "override_file_hash_ok": override_ok,
        "acpi_override_hook": hook_ok,
        "s2idle_selected": s2idle,
        "lid0_wakeup_enabled": lid0_enabled,
        "touchpad_wakeup_enabled": touchpad_wakeup,
        "rtc_wakeup_enabled": rtc_wakeup,
    });
    let mut ok = override_ok && hook_ok && s2idle && lid0_enabled && touchpad_wakeup && rtc_wakeup;
    if let Some(m) = running_matches {
        ok = ok && m;
    }
    json!({
        "ok": ok,
        "checks": checks,
        "override_sha256": override_sha,
        "expected_sha256": EXPECTED_DSDT_SHA256,
        "running_dsdt_sha256": running_sha,
        "running_dsdt_matches_override": running_matches,
        "running_dsdt_error": running_error,
        "mem_sleep": mem_sleep_raw,
        "lid0_line": lid0_line,
        "touchpad_sources": touchpad_sources,
        "rtc_wakeup": rtc_wakeup,
        "hibernate_configured": hibernate_configured,
        "resume": resume,
    })
}

pub fn cardwire_state() -> Value {
    let (rc, out, err) = cmd_output("cardwire", &["get"]);
    if rc != 0 {
        return json!({
            "available": false,
            "error": format!("cardwire get rc={rc}: {}{}", out.trim(), err.trim()),
            "service": systemd_active("cardwired"),
        });
    }
    let mode = out
        .lines()
        .find(|l| l.starts_with("Current Mode:"))
        .map(|l| l.trim_start_matches("Current Mode:").trim().to_string());
    let available = out
        .lines()
        .find(|l| l.starts_with("Available Mode:"))
        .map(|l| l.trim_start_matches("Available Mode:").trim().to_string());
    let (lrc, lout, lerr) = cmd_output("cardwire", &["list", "--json"]);
    let gpus: Value = if lrc == 0 {
        serde_json::from_str(&lout).unwrap_or(Value::Null)
    } else {
        json!({"error": format!("cardwire list rc={lrc}: {}", lerr.trim())})
    };
    let nvidia_block_config = cmd_output("cardwire", &["config", "experimental-nvidia-block"]).1.trim().to_string();
    let battery_auto_switch = cmd_output("cardwire", &["config", "battery-auto-switch"]).1.trim().to_string();
    json!({
        "available": true,
        "service": systemd_active("cardwired"),
        "mode": mode,
        "available_modes": available,
        "gpus": gpus,
        "nvidia_power": nvidia_power(),
        "nvidia_block_config": nvidia_block_config,
        "battery_auto_switch": battery_auto_switch,
    })
}

pub fn brightness_state(root: &Path) -> Value {
    let script = root.join("bin/asustuf-brightness");
    if !script.is_file() {
        return json!({"ok": false, "error": format!("script ausente: {}", script.display())});
    }
    let (rc, out, err) = cmd_output(script.to_str().unwrap_or(""), &["status", "--json"]);
    match serde_json::from_str::<Value>(&out) {
        Ok(mut v) => {
            if rc != 0 {
                v["ok"] = Value::Bool(false);
                v["stderr"] = Value::String(err.trim().to_string());
            }
            v
        }
        Err(e) => json!({"ok": false, "rc": rc, "error": format!("saida invalida: {e}"),
                         "stdout": out.trim(), "stderr": err.trim()}),
    }
}

pub fn gamevisual_modes(root: &Path) -> Value {
    let path = root.join("gamevisual/index.json");
    match fs::read_to_string(&path).ok().and_then(|s| serde_json::from_str::<Value>(&s).ok()) {
        Some(v) => v,
        None => json!({"error": format!("nao foi possivel ler {}", path.display()), "modes": []}),
    }
}

pub fn gamevisual_status(root: &Path) -> Value {
    let script = root.join("bin/asustuf-gamevisual");
    if !script.is_file() {
        return json!({"ok": false, "error": format!("script ausente: {}", script.display())});
    }
    let (rc, out, err) = cmd_output(script.to_str().unwrap_or(""), &["status", "--json"]);
    match serde_json::from_str::<Value>(&out) {
        Ok(mut v) => {
            if rc != 0 {
                v["ok"] = Value::Bool(false);
                v["stderr"] = Value::String(err);
            }
            v
        }
        Err(e) => json!({"ok": false, "rc": rc, "error": format!("saida invalida: {e}"), "stdout": out, "stderr": err}),
    }
}

pub fn gamevisual_apply(root: &Path, mode: &str, tradeoff: &str) -> Value {
    let valid_mode = gamevisual_modes(root)
        .get("modes")
        .and_then(|m| m.as_array())
        .map(|a| a.iter().any(|m| m.get("id").and_then(|v| v.as_str()) == Some(mode)))
        .unwrap_or(false);
    if !valid_mode {
        return json!({"ok": false, "error": format!("modo GameVisual invalido: {mode}")});
    }
    if tradeoff != "preferEfficiency" && tradeoff != "preferAccuracy" {
        return json!({"ok": false, "error": format!("tradeoff invalido: {tradeoff}")});
    }
    let script = root.join("bin/asustuf-gamevisual");
    let (rc, out, err) = cmd_output(
        script.to_str().unwrap_or(""),
        &["apply", mode, "--tradeoff", tradeoff, "--json"],
    );
    match serde_json::from_str::<Value>(&out) {
        Ok(v) => v,
        Err(e) => json!({"ok": false, "rc": rc, "error": format!("saida invalida: {e}"), "stdout": out, "stderr": err}),
    }
}

pub fn gamevisual_revert(root: &Path) -> Value {
    let script = root.join("bin/asustuf-gamevisual");
    let (rc, out, err) = cmd_output(script.to_str().unwrap_or(""), &["revert", "--json"]);
    match serde_json::from_str::<Value>(&out) {
        Ok(v) => v,
        Err(e) => json!({"ok": false, "rc": rc, "error": format!("saida invalida: {e}"), "stdout": out, "stderr": err}),
    }
}

fn audio_base() -> PathBuf {
    desktop_home().join(".var/app/com.github.wwmm.easyeffects/data/easyeffects")
}

fn list_json_names(dir: &Path) -> Vec<String> {
    let mut v: Vec<String> = Vec::new();
    if let Ok(rd) = fs::read_dir(dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.extension().and_then(|s| s.to_str()) == Some("json") {
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    v.push(stem.to_string());
                }
            }
        }
    }
    v.sort();
    v
}

fn autoload_summary(dir: &Path) -> Vec<String> {
    let mut v = Vec::new();
    if let Ok(rd) = fs::read_dir(dir) {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            let device = name.trim_end_matches(".json").rsplit(':').next().unwrap_or(&name).to_string();
            let mut summary = name.clone();
            if let Some(text) = read_trim(e.path()) {
                if let Ok(j) = serde_json::from_str::<Value>(&text) {
                    let preset = j["preset-name"].as_str().unwrap_or("?");
                    let dev = j["device"].as_str().unwrap_or("");
                    summary = if dev.is_empty() {
                        format!("{device} -> {preset}")
                    } else {
                        format!("{device} ({dev}) -> {preset}")
                    };
                }
            }
            v.push(summary);
        }
    }
    v.sort();
    v
}

pub fn audio_basic() -> Value {
    let base = audio_base();
    json!({
        "easyeffects_dir": base.to_string_lossy(),
        "output_presets": list_json_names(&base.join("output")),
        "input_presets": list_json_names(&base.join("input")),
        "autoload_output": autoload_summary(&base.join("autoload/output")),
        "autoload_input": autoload_summary(&base.join("autoload/input")),
        "irs": list_json_names(&base.join("irs")),
        "running": process_running("easyeffects"),
    })
}

fn flatpak_ee(args: &[&str]) -> (i32, String, String) {
    let mut full = vec!["run", "--command=easyeffects", "com.github.wwmm.easyeffects"];
    full.extend_from_slice(args);
    cmd_output("flatpak", &full)
}

pub fn audio_runtime() -> Value {
    let (brc, bout, berr) = flatpak_ee(&["-b", "3"]);
    let bypass_code = bout.trim().parse::<i32>().ok();
    let (src, sout, _serr) = flatpak_ee(&["-s"]);
    let (prc, pout, _perr) = flatpak_ee(&["-p"]);
    let mut v = audio_basic();
    v["bypass_code"] = json!(bypass_code);
    v["bypass_rc"] = json!(brc);
    v["bypass_error"] = json!(if brc != 0 { berr.trim() } else { "" });
    // 2 = efeitos ativos (sem bypass); 1 = bypass ativo
    v["effects_enabled"] = json!(bypass_code == Some(2));
    v["last_loaded"] = json!(if src == 0 { sout.trim() } else { "" });
    v["presets_cli"] = json!(if prc == 0 { pout.trim() } else { "" });
    v
}

pub fn audio_load_preset(preset: &str) -> Value {
    let basic = audio_basic();
    let mut all: Vec<String> = Vec::new();
    for key in ["output_presets", "input_presets"] {
        if let Some(arr) = basic[key].as_array() {
            for v in arr {
                if let Some(s) = v.as_str() {
                    all.push(s.to_string());
                }
            }
        }
    }
    if !all.iter().any(|p| p == preset) {
        return json!({"ok": false, "error": format!("preset desconhecido: {preset}"), "available": all});
    }
    let (rc, out, err) = flatpak_ee(&["-l", preset]);
    let (lrc, lout, lerr) = flatpak_ee(&["-s"]);
    json!({
        "ok": rc == 0 && !out.to_lowercase().contains("error"),
        "preset": preset,
        "rc": rc,
        "stdout": out.trim(),
        "stderr": err.trim(),
        "last_loaded": if lrc == 0 { lout.trim().to_string() } else { lerr.trim().to_string() },
    })
}

pub fn audio_set_bypass(enable_bypass: bool) -> Value {
    let arg = if enable_bypass { "1" } else { "2" };
    let (rc, out, err) = flatpak_ee(&["-b", arg]);
    let (crc, cout, _cerr) = flatpak_ee(&["-b", "3"]);
    let code = cout.trim().parse::<i32>().ok();
    json!({
        "ok": rc == 0,
        "requested_bypass": enable_bypass,
        "rc": rc,
        "stdout": out.trim(),
        "stderr": err.trim(),
        "bypass_code": code,
        "effects_enabled": code == Some(2),
        "read_rc": crc,
    })
}

fn battery_info() -> Value {
    let mut batteries = Vec::new();
    let mut mains = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/class/power_supply") {
        for e in rd.flatten() {
            let ty = read_trim(e.path().join("type")).unwrap_or_default();
            let name = e.file_name().to_string_lossy().to_string();
            if ty == "Battery" {
                batteries.push(json!({
                    "name": name,
                    "capacity": read_trim(e.path().join("capacity")).and_then(|s| s.parse::<i64>().ok()),
                    "status": read_trim(e.path().join("status")),
                    "power_now": read_trim(e.path().join("power_now")).and_then(|s| s.parse::<i64>().ok()),
                    "energy_now": read_trim(e.path().join("energy_now")).and_then(|s| s.parse::<i64>().ok()),
                    "energy_full": read_trim(e.path().join("energy_full")).and_then(|s| s.parse::<i64>().ok()),
                    "cycle_count": read_trim(e.path().join("cycle_count")).and_then(|s| s.parse::<i64>().ok()),
                }));
            } else if ty == "Mains" {
                mains.push(json!({
                    "name": name,
                    "online": read_trim(e.path().join("online")).map(|s| s == "1").unwrap_or(false),
                }));
            }
        }
    }
    let on_ac = mains.iter().any(|m| m["online"] == true);
    json!({"on_ac": on_ac, "mains": mains, "batteries": batteries})
}

fn monitoring() -> Value {
    // hwmon
    let mut hwmons = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/class/hwmon") {
        let mut dirs: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
        dirs.sort();
        for dir in dirs {
            let name = read_trim(dir.join("name")).unwrap_or_else(|| "?".into());
            let mut temps = Vec::new();
            let mut fans = Vec::new();
            let mut pwms = Vec::new();
            if let Ok(files) = fs::read_dir(&dir) {
                let mut names: Vec<String> = files
                    .flatten()
                    .map(|e| e.file_name().to_string_lossy().to_string())
                    .collect();
                names.sort();
                for f in names {
                    if f.starts_with("temp") && f.ends_with("_input") {
                        let idx = &f[4..f.len() - 6];
                        if let Some(v) = read_trim(dir.join(&f)).and_then(|s| s.parse::<f64>().ok()) {
                            let label = read_trim(dir.join(format!("temp{idx}_label")))
                                .unwrap_or_else(|| format!("temp{idx}"));
                            temps.push(json!({"label": label, "celsius": (v / 1000.0 * 10.0).round() / 10.0}));
                        }
                    } else if f.starts_with("fan") && f.ends_with("_input") {
                        let idx = &f[3..f.len() - 6];
                        if let Some(v) = read_trim(dir.join(&f)).and_then(|s| s.parse::<i64>().ok()) {
                            let label = read_trim(dir.join(format!("fan{idx}_label")))
                                .unwrap_or_else(|| format!("fan{idx}"));
                            fans.push(json!({"label": label, "rpm": v}));
                        }
                    } else if f.starts_with("pwm") && f.ends_with("_enable") {
                        if let Some(v) = read_trim(dir.join(&f)) {
                            pwms.push(json!({"control": f, "value": v}));
                        }
                    }
                }
            }
            if !temps.is_empty() || !fans.is_empty() || !pwms.is_empty() {
                hwmons.push(json!({"name": name, "temps": temps, "fans": fans, "pwm_controls": pwms}));
            }
        }
    }
    let loadavg = read_trim("/proc/loadavg").unwrap_or_default();
    let meminfo = fs::read_to_string("/proc/meminfo").unwrap_or_default();
    let mut mem_total_kb = 0i64;
    let mut mem_avail_kb = 0i64;
    for l in meminfo.lines() {
        let mut it = l.split_whitespace();
        let k = it.next().unwrap_or("");
        let v = it.next().and_then(|x| x.parse::<i64>().ok()).unwrap_or(0);
        if k == "MemTotal:" {
            mem_total_kb = v;
        } else if k == "MemAvailable:" {
            mem_avail_kb = v;
        }
    }
    let uptime = read_trim("/proc/uptime")
        .and_then(|s| s.split_whitespace().next().and_then(|x| x.parse::<f64>().ok()))
        .unwrap_or(0.0);
    json!({
        "hwmon": hwmons,
        "loadavg": loadavg,
        "mem_total_kb": mem_total_kb,
        "mem_available_kb": mem_avail_kb,
        "mem_used_pct": if mem_total_kb > 0 { ((mem_total_kb - mem_avail_kb) as f64 * 1000.0 / mem_total_kb as f64).round() / 10.0 } else { 0.0 },
        "uptime_sec": uptime.round() as i64,
        "cpu_count": std::thread::available_parallelism().map(|n| n.get()).unwrap_or(0),
    })
}

pub fn ppd_get() -> Option<String> {
    let (rc, out, _) = cmd_output("powerprofilesctl", &["get"]);
    if rc == 0 {
        Some(out.trim().to_string())
    } else {
        None
    }
}

/// Snapshot completo do sistema. `read_running_dsdt` só funciona como root.
pub fn status_snapshot(root: &Path, read_running_dsdt: bool) -> Value {
    let abi = module_abi(root);
    let driver = nvidia_driver_version();
    let audio = audio_basic();
    let batt = battery_info();
    let timestamp_epoch = now_epoch();
    let on_ac = batt["on_ac"].clone();
    let ee_running = audio["running"].clone();
    json!({
        "ok": true,
        "version": env!("CARGO_PKG_VERSION"),
        "timestamp_epoch": timestamp_epoch,
        "root": root.to_string_lossy(),
        "system": {
            "model": read_trim("/sys/class/dmi/id/product_name"),
            "vendor": read_trim("/sys/class/dmi/id/sys_vendor"),
            "bios": read_trim("/sys/class/dmi/id/bios_version"),
            "kernel": read_trim("/proc/sys/kernel/osrelease"),
            "boot_id": read_trim("/proc/sys/kernel/random/boot_id"),
        },
        "gpu": {
            "panel_mux": panel_mux_state(),
            "edp_connectors": edp_connectors(),
            "nvidia": nvidia_power(),
            "nvidia_driver": driver,
            "module_abi": abi,
            "abi_ok": driver.is_some() && driver == abi,
            "module_loaded": module_loaded(),
            "asustufmux_proc": Path::new("/proc/asustufmux").exists(),
            "kwin_pid": kwin_pid(),
        },
        "asus_attrs": asus_attrs(),
        "power": {
            "on_ac": on_ac,
            "battery": batt,
            "ppd_profile": ppd_get(),
            "platform_profile": read_trim("/sys/firmware/acpi/platform_profile"),
            "platform_profile_choices": read_trim("/sys/firmware/acpi/platform_profile_choices"),
        },
        "cardwire": cardwire_state(),
        "brightness": brightness_state(root),
        "gamevisual": gamevisual_status(root),
        "audio": audio,
        "wake": wake_checks(read_running_dsdt),
        "monitoring": monitoring(),
        "services": {
            "asusd": systemd_active("asusd"),
            "power-profiles-daemon": systemd_active("power-profiles-daemon"),
            "cardwired": systemd_active("cardwired"),
            "easyeffects_running": ee_running,
        }
    })
}

/// Atualizações gerenciadas pelo gerenciador da distro (CachyOS/Arch/Flatpak).
pub fn check_updates() -> Value {
    let (p_rc, p_out, p_err) = cmd_output("checkupdates", &[]);
    let pacman = if p_rc == 0 {
        json!({"available": true, "count": p_out.lines().filter(|l| !l.trim().is_empty()).count(), "lines": p_out.lines().take(200).collect::<Vec<_>>()})
    } else if p_rc == 2 {
        json!({"available": true, "count": 0, "lines": []})
    } else {
        json!({"available": false, "error": format!("checkupdates rc={p_rc}: {}", p_err.trim())})
    };
    let (a_rc, a_out, _a_err) = cmd_output("paru", &["-Qua"]);
    let aur = if a_rc == 0 {
        json!({"available": true, "count": a_out.lines().filter(|l| !l.trim().is_empty()).count()})
    } else {
        json!({"available": a_rc != 127, "count": serde_json::Value::Null})
    };
    let (f_rc, f_out, f_err) = cmd_output("flatpak", &["remote-ls", "--updates", "--columns=application"]);
    let flatpak = if f_rc == 0 {
        json!({"available": true, "count": f_out.lines().filter(|l| !l.trim().is_empty()).count(), "apps": f_out.lines().take(100).collect::<Vec<_>>()})
    } else {
        json!({"available": false, "error": f_err.trim()})
    };
    json!({
        "ok": true,
        "timestamp_epoch": now_epoch(),
        "note": "Atualizacoes do CachyOS/Arch/AUR/Flatpak. BIOS/EC: somente manual via ASUS EZ Flash.",
        "pacman": pacman,
        "aur": aur,
        "flatpak": flatpak,
    })
}
