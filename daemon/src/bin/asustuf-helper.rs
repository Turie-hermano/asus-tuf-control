//! asustuf-helper - helper privilegiado (root) da central ASUS TUF.
//!
//! Uso:
//!   asustuf-helper [--root DIR] status
//!   asustuf-helper [--root DIR] selftest
//!   asustuf-helper [--root DIR] wake-check
//!   asustuf-helper [--root DIR] mux preflight|status|switch <dgpu|igpu>
//!   asustuf-helper [--root DIR] cardwire start|stop|status|set <integrated|hybrid>
//!   asustuf-helper [--root DIR] policy (--dry-run|--execute) [--simulate-ac auto|1|0]
//!
//! Todas as saídas são JSON.  Mutações exigem root; leitura funciona como usuário.
//! O helper nunca chama ACPI/EC bruto: MUX vai pelo RM via asustuf-mux-switch,
//! bloqueio da dGPU vai pelo cardwire (eBPF) e perfil térmico via asusctl/asusd.

use asustuf_core::*;
use serde_json::{json, Value};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::thread;
use std::time::Duration;

fn is_root() -> bool {
    // geteuid sem libc: /proc/self/status "Uid:"
    fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            s.lines()
                .find(|l| l.starts_with("Uid:"))
                .and_then(|l| l.split_whitespace().nth(1))
                .and_then(|v| v.parse::<u32>().ok())
        })
        .unwrap_or(1)
        == 0
}

fn need_root(cmd: &str) -> Result<(), Value> {
    if is_root() {
        Ok(())
    } else {
        Err(json!({"ok": false, "error": format!("'{cmd}' exige root (use sudo)")}))
    }
}

fn tail(s: &str, max_lines: usize) -> String {
    let lines: Vec<&str> = s.lines().collect();
    lines[lines.len().saturating_sub(max_lines)..].join("\n")
}

fn mux_switch(root: &Path, target: &str) -> Value {
    if let Err(e) = need_root("mux switch") {
        return e;
    }
    if target != "dgpu" && target != "igpu" {
        return json!({"ok": false, "error": format!("alvo invalido: {target}")});
    }
    let script = root.join("bin/asustuf-mux-switch");
    if !script.is_file() {
        return json!({"ok": false, "error": format!("script ausente: {}", script.display())});
    }
    let logdir = PathBuf::from("/var/log/asus-tuf-mux");
    let _ = fs::create_dir_all(&logdir);
    let ts = now_epoch();
    let logf = logdir.join(format!("helper-switch-{ts}-{target}.log"));
    let unit = format!("asustuf-mux-h-{target}-{ts}-{}", std::process::id());
    let logf_s = logf.to_string_lossy().to_string();
    let script_s = script.to_string_lossy().to_string();
    let unit_arg = format!("--unit={unit}");
    let systemd_ok = Path::new("/run/systemd/system").is_dir();
    let (rc, out, err) = if systemd_ok {
        cmd_output(
            "systemd-run",
            &[
                "--scope",
                "--quiet",
                "--collect",
                &unit_arg,
                "--setenv=CHILD=1",
                "--setenv=ASUSTUF_MUX_OPT_IN=1",
                &format!("--setenv=MUX_SELF={script_s}"),
                &format!("--setenv=LOGF={logf_s}"),
                "/bin/sh",
                &script_s,
                target,
                "full",
            ],
        )
    } else {
        cmd_output_env(
            "/bin/sh",
            &[&script_s, target, "full"],
            &[
                ("CHILD", "1"),
                ("ASUSTUF_MUX_OPT_IN", "1"),
                ("MUX_SELF", &script_s),
                ("LOGF", &logf_s),
            ],
        )
    };
    let logtext = fs::read_to_string(&logf).unwrap_or_default();
    let panel = panel_mux_state();
    let expected = if target == "dgpu" { "dgpu" } else { "igpu" };
    json!({
        "ok": rc == 0 && panel == expected,
        "rc": rc,
        "target": target,
        "panel_mux_after": panel,
        "panel_expected": expected,
        "log": logf_s,
        "log_tail": tail(&logtext, 60),
        "stdout": out.trim(),
        "stderr": err.trim(),
    })
}

fn brightness_tool(root: &Path, args: &[&str]) -> Value {
    let script = root.join("bin/asustuf-brightness");
    if !script.is_file() {
        return json!({"ok": false, "error": format!("script ausente: {}", script.display())});
    }
    let (rc, out, err) = cmd_output(script.to_str().unwrap_or(""), args);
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

fn brightness_cmd(root: &Path, rest: &[&str]) -> Value {
    let tool = root.join("bin/asustuf-brightness");
    if !tool.is_file() {
        return json!({"ok": false, "error": format!("script ausente: {}", tool.display())});
    }
    match rest.first().copied() {
        Some("status") | None => brightness_tool(root, &["status", "--json"]),
        Some("record") => {
            if let Err(e) = need_root("brightness record") {
                return e;
            }
            let mode = rest.get(1).copied().unwrap_or("");
            brightness_tool(root, &["record", mode, "--json"])
        }
        Some("apply") => {
            if let Err(e) = need_root("brightness apply") {
                return e;
            }
            let pct = rest.get(1).copied().unwrap_or("");
            brightness_tool(root, &["apply", pct, "--json"])
        }
        Some("set") => {
            if let Err(e) = need_root("brightness set") {
                return e;
            }
            let mode = rest.get(1).copied().unwrap_or("");
            let pct = rest.get(2).copied().unwrap_or("");
            let mut args = vec!["set", mode, pct, "--json"];
            if rest.iter().any(|a| *a == "--apply") {
                args.push("--apply");
            }
            brightness_tool(root, &args)
        }
        _ => json!({"ok": false, "error": "uso: brightness status|record <igpu|dgpu>|set <igpu|dgpu> <pct> [--apply]|apply <pct>"}),
    }
}

fn cardwire_start() -> Value {
    let before = systemd_active("cardwired");
    if before != "active" {
        let (rc, out, err) = cmd_output("systemctl", &["start", "cardwired"]);
        if rc != 0 {
            return json!({"ok": false, "error": format!("systemctl start cardwired rc={rc}: {} {}", out.trim(), err.trim())});
        }
    }
    // Espera o D-Bus do daemon ficar pronto.
    let mut alive = false;
    let mut last = String::new();
    for _ in 0..20 {
        thread::sleep(Duration::from_millis(300));
        let (rc, out, err) = cmd_output("cardwire", &["manager", "status"]);
        if rc == 0 && out.contains("Daemon is alive") {
            alive = true;
            break;
        }
        last = format!("rc={rc} {}{}", out.trim(), err.trim());
    }
    json!({
        "ok": alive,
        "service_before": before,
        "service_after": systemd_active("cardwired"),
        "error": if alive { Value::Null } else { Value::String(format!("cardwired nao respondeu: {last}")) },
        "state": cardwire_state(),
    })
}

fn cardwire_set(mode: &str) -> Value {
    if mode != "integrated" && mode != "hybrid" {
        return json!({"ok": false, "error": format!("modo cardwire invalido: {mode}")});
    }
    // Trava de seguranca: nunca bloquear a dGPU enquanto ela conduz o painel (MUX dGPU).
    if mode == "integrated" && panel_mux_state() == "dgpu" {
        return json!({
            "ok": false,
            "error": "RECUSA: painel esta no MUX dGPU; volte o MUX para igpu antes de bloquear a dGPU",
            "panel_mux": panel_mux_state(),
        });
    }
    let start = cardwire_start();
    if start["ok"] != true {
        return json!({"ok": false, "stage": "start", "start": start});
    }
    let (rc, out, err) = cmd_output("cardwire", &["set", mode]);
    thread::sleep(Duration::from_millis(800));
    let state = cardwire_state();
    let lsof = cardwire_lsof_dgpu(&state);
    json!({
        "ok": rc == 0 && state["available"] == true && state["mode"].as_str().map(|m| m.eq_ignore_ascii_case(mode)).unwrap_or(false),
        "rc": rc,
        "requested": mode,
        "stdout": out.trim(),
        "stderr": err.trim(),
        "panel_mux": panel_mux_state(),
        "state": state,
        "dgpu_lsof": lsof,
    })
}

fn cardwire_lsof_dgpu(state: &Value) -> Value {
    let gpus = &state["gpus"];
    let mut dgpu_id: Option<u64> = None;
    if let Some(obj) = gpus.as_object() {
        for (k, g) in obj {
            let is_disc = g["device_type"] == "Discrete" || g["discrete"] == true || g["default"] == false && g["vendor"] == "nvidia";
            if is_disc {
                if let Some(id) = g["id"].as_u64().or_else(|| k.parse::<u64>().ok()) {
                    dgpu_id = Some(id);
                    break;
                }
            }
        }
    }
    let Some(id) = dgpu_id else {
        return json!({"error": "dGPU nao identificada no cardwire list"});
    };
    let (rc, out, err) = cmd_output("cardwire", &["gpu", &id.to_string(), "--lsof"]);
    json!({"id": id, "rc": rc, "stdout": out.trim(), "stderr": err.trim()})
}

fn cardwire_stop() -> Value {
    let hybrid = cardwire_set("hybrid");
    let (rc, out, err) = cmd_output("systemctl", &["stop", "cardwired"]);
    json!({
        "ok": rc == 0,
        "rc": rc,
        "stdout": out.trim(),
        "stderr": err.trim(),
        "service_after": systemd_active("cardwired"),
        "hybrid_step": hybrid,
    })
}

fn asus_profile_set(profile: &str) -> Value {
    if !["Quiet", "Balanced", "Performance"].contains(&profile) {
        return json!({"ok": false, "error": format!("perfil invalido: {profile}")});
    }
    let (rc, out, err) = cmd_output("asusctl", &["profile", "set", profile]);
    thread::sleep(Duration::from_millis(300));
    json!({
        "ok": rc == 0,
        "rc": rc,
        "profile": profile,
        "stdout": out.trim(),
        "stderr": err.trim(),
        "platform_profile": read_trim("/sys/firmware/acpi/platform_profile"),
    })
}

fn policy_plan(simulate_ac: &str, _root: &Path) -> (Value, bool, &'static str) {
    let actual_ac = {
        // lê /sys/class/power_supply
        let mut ac = false;
        if let Ok(rd) = fs::read_dir("/sys/class/power_supply") {
            for e in rd.flatten() {
                let ty = read_trim(e.path().join("type")).unwrap_or_default();
                if ty == "Mains" && read_trim(e.path().join("online")).as_deref() == Some("1") {
                    ac = true;
                }
            }
        }
        ac
    };
    let ac = match simulate_ac {
        "auto" => actual_ac,
        "1" | "true" | "ac" => true,
        "0" | "false" | "battery" => false,
        _ => actual_ac,
    };
    let panel = panel_mux_state();
    let mut steps: Vec<Value> = Vec::new();
    let policy_name;
    if ac {
        policy_name = "optimized-ac";
        // Em AC: dGPU liberada (Hybrid no cardwire) e perfil Performance.
        if actual_ac {
            steps.push(json!({"action": "cardwire", "mode": "hybrid"}));
            steps.push(json!({"action": "asus_profile", "profile": "Performance"}));
        } else {
            steps.push(json!({"action": "cardwire", "mode": "hybrid", "simulated": true}));
            steps.push(json!({"action": "asus_profile", "profile": "Performance", "simulated": true}));
        }
        if panel == "dgpu" {
            steps.push(json!({"action": "keep_mux", "reason": "dGPU em uso no MUX durante AC"}));
        }
    } else {
        policy_name = "optimized-battery";
        // Em bateria: painel sempre na iGPU e dGPU bloqueada (cardwire integrated).
        if panel == "dgpu" {
            if actual_ac {
                steps.push(json!({"action": "mux_switch", "target": "igpu"}));
            } else {
                steps.push(json!({"action": "mux_switch", "target": "igpu", "simulated": true}));
            }
        }
        if actual_ac {
            steps.push(json!({"action": "cardwire", "mode": "integrated"}));
            steps.push(json!({"action": "asus_profile", "profile": "Quiet"}));
        } else {
            steps.push(json!({"action": "cardwire", "mode": "integrated", "simulated": true}));
            steps.push(json!({"action": "asus_profile", "profile": "Quiet", "simulated": true}));
        }
    }
    let plan = json!({
        "ok": true,
        "policy": policy_name,
        "ac_online": ac,
        "ac_simulated": simulate_ac != "auto",
        "actual_ac_online": actual_ac,
        "panel_mux": panel,
        "steps": steps,
        "note": "Politica nao altera dgpu_disable/gpu_mux_mode do firmware; bloqueio e por cardwire (runtime) e MUX ao vivo pelo RM quando necessario.",
    });
    (plan, actual_ac, if ac { "Performance" } else { "Quiet" })
}

fn policy_execute(root: &Path, simulate_ac: &str) -> Value {
    if simulate_ac != "auto" {
        return json!({"ok": false, "error": "execute nao aceita --simulate-ac; use --dry-run"});
    }
    let (plan, _ac, _profile) = policy_plan("auto", root);
    if plan["ac_online"] != true {
        // Em bateria: garante painel na iGPU antes de bloquear.
        if panel_mux_state() == "dgpu" {
            let sw = mux_switch(root, "igpu");
            if sw["ok"] != true {
                return json!({"ok": false, "stage": "mux_switch igpu", "plan": plan, "step": sw});
            }
        }
    }
    let mut results = Vec::new();
    let mut all_ok = true;
    if let Some(steps) = plan["steps"].as_array() {
        for st in steps {
            let action = st["action"].as_str().unwrap_or("");
            let r = match action {
                "cardwire" => cardwire_set(st["mode"].as_str().unwrap_or("hybrid")),
                "asus_profile" => asus_profile_set(st["profile"].as_str().unwrap_or("Balanced")),
                _ => json!({"ok": true, "skipped": true, "action": action}),
            };
            if r["ok"] != true {
                all_ok = false;
            }
            results.push(json!({"step": st, "result": r}));
            if !all_ok {
                break;
            }
        }
    }
    json!({"ok": all_ok, "plan": plan, "results": results})
}

fn selftest(root: &Path) -> Value {
    let abi = module_abi(root);
    let driver = nvidia_driver_version();
    let mut checks = serde_json::Map::new();
    checks.insert("root".into(), json!(is_root()));
    let model = read_trim("/sys/class/dmi/id/product_name").unwrap_or_default();
    checks.insert("model_fx507vv".into(), json!(model.contains("FX507VV")));
    checks.insert("module_abi_ok".into(), json!(driver.is_some() && driver == abi));
    let local_ko = root.join("kernel/asustufmux.ko").is_file();
    // No layout DKMS (pacote) o .ko não fica na árvore do projeto; aceita
    // também o módulo instalado no kernel atual via modinfo.
    let modinfo_ok = cmd_output("modinfo", &["asustufmux"]).0 == 0;
    checks.insert("kernel_module_built".into(), json!(local_ko || modinfo_ok));
    checks.insert("scripts".into(), json!(["asustuf-mux-preflight", "asustuf-mux-switch", "asustuf-mux-status", "asustuf-gamevisual", "asustuf-build-tools"].iter().all(|s| root.join("bin").join(s).is_file())));
    checks.insert("tools_built".into(), json!(root.join("build/drm-lut").is_file() && root.join("build/mk-icc").is_file()));
    let idx = gamevisual_modes(root);
    let nmodes = idx["modes"].as_array().map(|a| a.len()).unwrap_or(0);
    checks.insert("gamevisual_profiles_10".into(), json!(nmodes == 10));
    let (crc, _, _) = cmd_output("cardwire", &["--version"]);
    checks.insert("cardwire_bin_ok".into(), json!(crc == 0));
    // O Easy Effects é Flatpak de usuário; como root, 'flatpak info' não o enxerga.
    let ee_dir = desktop_home().join(".local/share/flatpak/app/com.github.wwmm.easyeffects");
    let ee_presets = audio_basic();
    let ee_ok = ee_dir.is_dir()
        || !ee_presets["output_presets"].as_array().map(|a| a.is_empty()).unwrap_or(true);
    checks.insert("easyeffects_flatpak".into(), json!(ee_ok));
    let wake = wake_checks(is_root());
    checks.insert("wake_ok".into(), json!(wake["ok"] == true));
    checks.insert("panel_mux_igpu".into(), json!(panel_mux_state() == "igpu"));
    checks.insert("asustufmux_unloaded".into(), json!(!module_loaded()));
    let ok = checks.values().all(|v| v == true) && wake["ok"] == true;
    json!({
        "ok": ok,
        "checks": checks,
        "model": model,
        "bios": read_trim("/sys/class/dmi/id/bios_version"),
        "kernel": read_trim("/proc/sys/kernel/osrelease"),
        "nvidia_driver": driver,
        "module_abi": abi,
        "n_gpu_modes": nmodes,
        "wake": wake,
    })
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut root = root_dir();
    let mut i = 1;
    while i < args.len() {
        if args[i] == "--root" && i + 1 < args.len() {
            root = PathBuf::from(&args[i + 1]);
            i += 2;
        } else {
            break;
        }
    }
    let root = fs::canonicalize(&root).unwrap_or(root);
    let cmd = args.get(i).map(|s| s.as_str()).unwrap_or("");
    let rest: Vec<&str> = args.iter().skip(i + 1).map(|s| s.as_str()).collect();
    let out: Value = match cmd {
        "status" => status_snapshot(&root, is_root()),
        "selftest" => selftest(&root),
        "wake-check" => wake_checks(is_root()),
        "mux" => match rest.first().copied() {
            Some("preflight") => {
                let script = root.join("bin/asustuf-mux-preflight");
                let (rc, o, e) = cmd_output(script.to_str().unwrap_or(""), &[]);
                json!({"ok": rc == 0, "rc": rc, "stdout": o, "stderr": e})
            }
            Some("status") => {
                let script = root.join("bin/asustuf-mux-status");
                let (rc, o, e) = cmd_output(script.to_str().unwrap_or(""), &[]);
                json!({"ok": rc == 0, "rc": rc, "stdout": o, "stderr": e, "panel_mux": panel_mux_state()})
            }
            Some("switch") => {
                let target = rest.get(1).copied().unwrap_or("");
                mux_switch(&root, target)
            }
            _ => json!({"ok": false, "error": "uso: mux preflight|status|switch <dgpu|igpu>"}),
        },
        "brightness" => brightness_cmd(&root, &rest),
        "cardwire" => match rest.first().copied() {
            Some("status") => json!({"ok": true, "state": cardwire_state(), "panel_mux": panel_mux_state()}),
            Some("start") => {
                if let Err(e) = need_root("cardwire start") { e } else { cardwire_start() }
            }
            Some("stop") => {
                if let Err(e) = need_root("cardwire stop") { e } else { cardwire_stop() }
            }
            Some("set") => {
                if let Err(e) = need_root("cardwire set") { e } else { cardwire_set(rest.get(1).copied().unwrap_or("")) }
            }
            _ => json!({"ok": false, "error": "uso: cardwire start|stop|status|set <integrated|hybrid>"}),
        },
        "profile" => match rest.first().copied() {
            Some("set") => {
                if let Err(e) = need_root("profile set") {
                    e
                } else {
                    asus_profile_set(rest.get(1).copied().unwrap_or(""))
                }
            }
            Some("get") | None => json!({
                "ok": true,
                "platform_profile": read_trim("/sys/firmware/acpi/platform_profile"),
                "choices": read_trim("/sys/firmware/acpi/platform_profile_choices"),
                "ppd": ppd_get(),
                "asusctl": cmd_output("asusctl", &["profile", "get"]).1.trim(),
            }),
            _ => json!({"ok": false, "error": "uso: profile get | profile set <Quiet|Balanced|Performance>"}),
        },
        "policy" => {
            let dry = rest.contains(&"--dry-run") || !rest.contains(&"--execute");
            let mut sim = "auto";
            let mut j = 0;
            while j < rest.len() {
                if rest[j] == "--simulate-ac" && j + 1 < rest.len() {
                    sim = rest[j + 1];
                    j += 2;
                } else {
                    j += 1;
                }
            }
            if dry {
                let (plan, _, _) = policy_plan(sim, &root);
                plan
            } else if let Err(e) = need_root("policy --execute") {
                e
            } else {
                policy_execute(&root, sim)
            }
        }
        _ => json!({
            "ok": false,
            "error": "comando desconhecido",
            "usage": "asustuf-helper [--root DIR] status|selftest|wake-check|mux ...|brightness ...|cardwire ...|policy ...",
        }),
    };
    println!("{}", serde_json::to_string_pretty(&out).unwrap_or_else(|_| "{}".into()));
    let ok = out.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
    if !ok {
        std::process::exit(1);
    }
}
