//! asustufd - daemon de sessão (D-Bus) da central de controle ASUS TUF.
//!
//! Serviço: org.asustuf.Control
//! Objeto:  /org/asustuf/Control
//! Todos os métodos retornam JSON em string para simplificar a UI e os testes.

use asustuf_core::*;
use std::path::PathBuf;
use zbus::interface;

struct Control {
    root: PathBuf,
}

#[interface(name = "org.asustuf.Control")]
impl Control {
    #[zbus(name = "Ping")]
    fn ping(&self) -> String {
        "pong".to_string()
    }

    #[zbus(name = "GetStatus")]
    fn get_status(&self) -> String {
        status_snapshot(&self.root, false).to_string()
    }

    #[zbus(name = "GetMonitoring")]
    fn get_monitoring(&self) -> String {
        let mut snap = status_snapshot(&self.root, false);
        snap["gamevisual"] = serde_json::json!({"ok": true, "skipped": true});
        snap["cardwire"] = serde_json::json!({"skipped": true});
        snap.to_string()
    }

    #[zbus(name = "CheckWake")]
    fn check_wake(&self) -> String {
        wake_checks(false).to_string()
    }

    #[zbus(name = "GetAudio")]
    fn get_audio(&self) -> String {
        audio_runtime().to_string()
    }

    #[zbus(name = "LoadAudioPreset")]
    fn load_audio_preset(&self, preset: String) -> String {
        audio_load_preset(&preset).to_string()
    }

    #[zbus(name = "SetAudioBypass")]
    fn set_audio_bypass(&self, enable_bypass: bool) -> String {
        audio_set_bypass(enable_bypass).to_string()
    }

    #[zbus(name = "ListGameVisualModes")]
    fn list_gamevisual_modes(&self) -> String {
        gamevisual_modes(&self.root).to_string()
    }

    #[zbus(name = "ApplyGameVisual")]
    fn apply_gamevisual(&self, mode: String, tradeoff: String) -> String {
        gamevisual_apply(&self.root, &mode, &tradeoff).to_string()
    }

    #[zbus(name = "RevertGameVisual")]
    fn revert_gamevisual(&self) -> String {
        gamevisual_revert(&self.root).to_string()
    }

    #[zbus(name = "CheckUpdates")]
    fn check_updates(&self) -> String {
        check_updates().to_string()
    }
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut root = root_dir();
    let args: Vec<String> = std::env::args().collect();
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--root" if i + 1 < args.len() => {
                root = PathBuf::from(&args[i + 1]);
                i += 2;
            }
            "--version" => {
                println!("asustufd {}", env!("CARGO_PKG_VERSION"));
                return Ok(());
            }
            "--help" | "-h" => {
                println!("Uso: asustufd [--root DIR] [--version]");
                return Ok(());
            }
            other => {
                eprintln!("argumento desconhecido: {other}");
                std::process::exit(2);
            }
        }
    }
    let root = std::fs::canonicalize(&root).unwrap_or(root);
    let control = Control { root: root.clone() };
    let _conn = zbus::connection::Builder::session()?
        .name("org.asustuf.Control")?
        .serve_at("/org/asustuf/Control", control)?
        .build()
        .await?;
    println!(
        "asustufd {} pronto em org.asustuf.Control /org/asustuf/Control (root={})",
        env!("CARGO_PKG_VERSION"),
        root.display()
    );
    use std::io::Write;
    let _ = std::io::stdout().flush();

    let mut sigterm = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    tokio::select! {
        _ = tokio::signal::ctrl_c() => {},
        _ = sigterm.recv() => {},
        _ = std::future::pending::<()>() => {},
    }
    Ok(())
}
