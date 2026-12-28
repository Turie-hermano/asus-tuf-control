import QtQuick
import QtQuick.Controls as C
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Kirigami.ApplicationWindow {
    id: root
    width: 1360
    height: 880
    minimumWidth: 1080
    minimumHeight: 700
    visible: true
    title: "TUF Control — Central Linux (FX507VV)"
    color: "#0c0f14"

    readonly property color cBg: "#0c0f14"
    readonly property color cPanel: "#151b24"
    readonly property color cBorder: "#232d3a"
    readonly property color cAccent: "#ff7a1a"
    readonly property color cText: "#e8eef5"
    readonly property color cMuted: "#8b98aa"
    readonly property color cGreen: "#3fb950"
    readonly property color cRed: "#f85149"
    readonly property color cBlue: "#58a6ff"

    property var status: ({})
    property var modes: []
    property var audioData: ({})
    property var updates: ({})
    property var lastAction: ({ title: "", ok: true, text: "" })
    property bool busy: false
    property bool refreshing: false
    property string busyText: ""
    property string backendError: ""
    property string lastRefresh: "—"
    property int currentPage: 0
    property string tradeoff: "preferEfficiency"
    property string muxTarget: ""

    // derivados reativos
    readonly property var gpu: status.gpu || ({})
    readonly property var mon: status.monitoring || ({})
    readonly property var wake: status.wake || ({})
    readonly property var power: status.power || ({})
    readonly property var attrs: status.asus_attrs || ({})
    readonly property var cardwire: status.cardwire || ({})
    readonly property var brightness: status.brightness || ({})
    readonly property var gamevisual: status.gamevisual || ({})
    readonly property var audio: status.audio || ({})
    readonly property var services: status.services || ({})
    readonly property var systemInfo: status.system || ({})
    readonly property var edp: gpu.edp_connectors || []
    readonly property var bat: (power.battery && power.battery.batteries && power.battery.batteries.length > 0) ? power.battery.batteries[0] : ({})
    readonly property string muxState: gpu.panel_mux || "unknown"
    readonly property string gvMode: gamevisual.gamevisual_mode || "default"
    readonly property bool effectsEnabled: audioData.effects_enabled === true

    readonly property var pages: [
        { title: "Visão geral", icon: "utilities-system-monitor", sub: "Estado da máquina em um só lugar" },
        { title: "GPU e MUX", icon: "video-display", sub: "Painel interno, MUX ao vivo, cardwire e políticas de energia" },
        { title: "GameVisual", icon: "preferences-desktop-display", sub: "LUTs 1D reais do painel, aplicadas via ICC/vcgt + KMS pelo KWin" },
        { title: "Desempenho", icon: "speedometer", sub: "Perfis, limites de energia, ventoinhas e sensores" },
        { title: "Áudio", icon: "audio-volume-high", sub: "Easy Effects, presets Dolby e cancelamento de ruído do microfone" },
        { title: "Bateria", icon: "battery-good", sub: "Carga, fonte de energia e política Optimized/Eco" },
        { title: "Sistema e wake", icon: "system-run", sub: "Hardware, driver, DSDT/wake, serviços e diagnóstico" },
        { title: "Atualizações", icon: "system-software-update", sub: "CachyOS/Arch, AUR e Flatpak (BIOS/EC somente manual)" }
    ]

    // ---------- utilidades JS ----------
    function parse(s) {
        try { return JSON.parse(s); }
        catch (e) { return { ok: false, error: "resposta inválida: " + e }; }
    }
    function g(o, k, d) {
        return (o && o[k] !== undefined && o[k] !== null) ? o[k] : d;
    }
    function refresh() {
        if (refreshing || busy) return;
        refreshing = true;
        var s = parse(backend.status());
        status = s;
        backendError = (s && s.ok === true) ? "" : (g(s, "error", "daemon indisponível — inicie com bin/asustuf-control"));
        lastRefresh = new Date().toTimeString().slice(0, 8);
        refreshing = false;
    }
    function loadModes() {
        var m = parse(backend.gamevisualModes());
        if (m && m.modes) modes = m.modes;
    }
    function modeLabel(id) {
        for (var i = 0; i < modes.length; i++) if (modes[i].id === id) return modes[i].label;
        return id === "default" ? "Padrão" : id;
    }
    function modeList() {
        var out = [];
        for (var i = 0; i < modes.length; i++) if (modes[i].id !== "default") out.push(modes[i]);
        return out;
    }
    function muxLabel() {
        if (muxState === "dgpu") return "dGPU — Ultimate";
        if (muxState === "igpu") return "iGPU — Hybrid";
        return "Desconhecido";
    }
    function wakeTone(ok) { return ok === true ? cGreen : cRed; }
    function boolText(v) { return v === true ? "sim" : (v === false ? "não" : "?"); }
    function pretty(o) {
        try { return JSON.stringify(o, null, 2); } catch (e) { return String(o); }
    }
    function touchpadText() {
        var a = root.wake.touchpad_sources || [];
        return a.join(", ");
    }
    // brilho por modo do MUX (dois níveis: igpu/dgpu, como no Windows)
    function bMode() { return root.muxState === "dgpu" ? "dgpu" : "igpu"; }
    function bCurrent() {
        var v = g(root.brightness, "current_pct", null);
        return (v === null || v === undefined) ? null : Number(v);
    }
    function bSaved(mode) {
        var modes = g(root.brightness, "modes", {});
        var e = g(modes, mode, {});
        var p = g(e, "pct", null);
        return (p === null || p === undefined) ? null : Number(p);
    }
    function brightnessStep(delta) {
        var cur = bCurrent();
        if (cur === null) cur = bSaved(bMode());
        if (cur === null) cur = 50;
        var nxt = Math.max(1, Math.min(100, Math.round(cur + delta)));
        root.runHelper("Brilho " + bMode() + " → " + nxt + "%", ["brightness", "set", bMode(), String(nxt), "--apply"]);
    }
    function brightnessSaveCurrent() {
        root.runHelper("Salvar brilho atual em " + bMode(), ["brightness", "record", bMode()]);
    }

    function allFans() {
        var out = [];
        var hs = g(mon, "hwmon", []);
        for (var i = 0; i < hs.length; i++) {
            var fs = hs[i].fans || [];
            for (var j = 0; j < fs.length; j++) out.push({ label: fs[j].label, value: fs[j].rpm + " RPM" });
        }
        return out;
    }
    function summaryTemps() {
        var out = [];
        var hs = g(mon, "hwmon", []);
        for (var i = 0; i < hs.length; i++) {
            var name = hs[i].name;
            var ts = hs[i].temps || [];
            for (var j = 0; j < ts.length; j++) {
                if (name === "coretemp" && ts[j].label === "Package id 0")
                    out.push({ label: "CPU (pacote)", value: ts[j].celsius + " °C" });
                else if (name === "acpitz" && j === 0)
                    out.push({ label: "Placa (acpitz)", value: ts[j].celsius + " °C" });
            }
        }
        return out;
    }
    function allTemps() {
        var out = [];
        var hs = g(mon, "hwmon", []);
        for (var i = 0; i < hs.length; i++) {
            var name = hs[i].name;
            if (name !== "coretemp" && name !== "acpitz" && name !== "asus") continue;
            var ts = hs[i].temps || [];
            for (var j = 0; j < ts.length && out.length < 10; j++) {
                if (name === "coretemp" && ts[j].label !== "Package id 0") continue;
                if (name === "acpitz" && j > 0) continue;
                out.push({ label: name + (ts[j].label && ts[j].label !== "temp1" ? " / " + ts[j].label : ""), value: ts[j].celsius + " °C" });
            }
        }
        return out;
    }
    function tempFraction(t) {
        var m = String(t.value).match(/-?[0-9.]+/);
        if (!m) return -1;
        return Math.max(0, Math.min(1, (parseFloat(m[0]) - 30) / 65));
    }

    // ---------- ações ----------
    function runGameVisual(id) {
        if (busy) return;
        busy = true; busyText = "Aplicando GameVisual " + modeLabel(id) + "...";
        var r = parse(backend.applyGameVisual(id, tradeoff));
        lastAction = { title: "GameVisual " + modeLabel(id), ok: r.ok === true, text: pretty(r) };
        busy = false; refresh();
    }
    function runGameVisualRevert() {
        if (busy) return;
        busy = true; busyText = "Restaurando o perfil original do output...";
        var r = parse(backend.revertGameVisual());
        lastAction = { title: "GameVisual — restaurar padrão", ok: r.ok === true, text: pretty(r) };
        busy = false; refresh();
    }
    function refreshAudio() {
        if (busy) return;
        var a = parse(backend.audio());
        if (a && a.output_presets) audioData = a; else audioData = a;
    }
    function loadAudioPreset(p) {
        if (busy) return;
        busy = true; busyText = "Carregando preset de áudio " + p + "...";
        var r = parse(backend.loadAudioPreset(p));
        lastAction = { title: "Preset de áudio " + p, ok: r.ok === true, text: pretty(r) };
        busy = false; refreshAudio();
    }
    function toggleBypass() {
        if (busy) return;
        var wantBypass = effectsEnabled;
        busy = true; busyText = wantBypass ? "Ativando bypass do Easy Effects..." : "Reativando efeitos do Easy Effects...";
        var r = parse(backend.setAudioBypass(wantBypass));
        lastAction = { title: wantBypass ? "Bypass ativado" : "Efeitos reativados", ok: r.ok === true, text: pretty(r) };
        busy = false; refreshAudio();
    }
    function runHelper(label, args) {
        if (busy) return;
        busy = true; busyText = label + " (autenticação/execução)...";
        var r = parse(backend.runHelper(args));
        lastAction = { title: label, ok: r.ok === true, text: pretty(r) };
        busy = false; refresh();
    }
    function runSelftest() { runHelper("Verificação completa (root)", ["selftest"]); }
    function runCheckUpdates() {
        if (busy) return;
        busy = true; busyText = "Consultando atualizações (pacman/paru/Flatpak)...";
        updates = parse(backend.checkUpdates());
        busy = false;
    }
    function openLogs() {
        var r = parse(backend.openLogs());
        lastAction = { title: "Abrir logs", ok: r.ok === true, text: pretty(r) };
    }

    Component.onCompleted: { loadModes(); refresh(); }

    Timer {
        interval: 10000; running: true; repeat: true
        onTriggered: if (!busy && currentPage !== 4) refresh()
    }
    onCurrentPageChanged: { if (currentPage === 4) refreshAudio(); if (currentPage !== 0 && currentPage !== 7) { /* status já atualizado pelo timer */ } }

    // ---------- janela ----------
    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ===== Barra lateral =====
        Rectangle {
            Layout.preferredWidth: 228
            Layout.fillHeight: true
            color: "#10141b"

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 10
                    spacing: 10
                    Rectangle {
                        width: 38; height: 38; radius: 9; color: root.cAccent
                        Text { anchors.centerIn: parent; text: "T"; color: "#14100a"; font.pixelSize: 22; font.weight: Font.Black }
                    }
                    ColumnLayout {
                        spacing: 0
                        Text { text: "TUF CONTROL"; color: root.cText; font.pixelSize: 15; font.weight: Font.Bold; font.letterSpacing: 1.2 }
                        Text { text: "FX507VV • Linux"; color: root.cMuted; font.pixelSize: 10 }
                    }
                }

                Repeater {
                    model: root.pages
                    delegate: Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        radius: 8
                        color: root.currentPage === index ? "#1e2734" : (navMouse.containsMouse ? "#171e28" : "transparent")
                        Rectangle {
                            visible: root.currentPage === index
                            width: 3; height: 20; radius: 2; color: root.cAccent
                            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                        }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12; anchors.rightMargin: 8
                            spacing: 10
                            Kirigami.Icon {
                                source: modelData.icon
                                implicitWidth: 17; implicitHeight: 17
                                color: root.currentPage === index ? root.cAccent : "#8d9bae"
                            }
                            Text {
                                text: modelData.title
                                color: root.currentPage === index ? root.cText : "#a9b6c7"
                                font.pixelSize: 13
                                font.weight: root.currentPage === index ? Font.DemiBold : Font.Normal
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                            }
                        }
                        MouseArea {
                            id: navMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.currentPage = index
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                Rectangle { Layout.fillWidth: true; height: 1; color: root.cBorder }
                Text {
                    text: "Laboratório noturno\nlogs: /var/log/asustuf-lab/latest\n" + (root.lastRefresh === "—" ? "" : "atualizado às " + root.lastRefresh)
                    color: "#6f7d8f"; font.pixelSize: 10; lineHeight: 1.3
                    Layout.fillWidth: true
                }
            }
        }

        // ===== Área principal =====
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Cabeçalho
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 68
                color: "#0f131a"
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.cBorder }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 24; anchors.rightMargin: 24
                    spacing: 12
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text { text: root.pages[root.currentPage].title; color: root.cText; font.pixelSize: 20; font.weight: Font.DemiBold }
                        Text { text: root.pages[root.currentPage].sub; color: root.cMuted; font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
                    }
                    RowLayout {
                        spacing: 8
                        Pill { label: root.power.on_ac === true ? "AC" : "Bateria"; tone: root.power.on_ac === true ? root.cGreen : root.cAccent }
                        Pill { label: root.muxState === "dgpu" ? "MUX dGPU" : "MUX iGPU"; tone: root.muxState === "dgpu" ? root.cAccent : root.cBlue }
                        Pill { label: g(root.power, "platform_profile", "?"); tone: "#b48cff" }
                        AppButton { text: "Atualizar"; glyph: "↻"; variant: "ghost"; enabled: !root.busy; onClicked: root.refresh() }
                    }
                }
            }

            // faixa de erro do daemon
            Rectangle {
                visible: root.backendError.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? 34 : 0
                color: "#3a1718"
                Text {
                    anchors.fill: parent; anchors.leftMargin: 24
                    verticalAlignment: Text.AlignVCenter
                    text: "⚠ " + root.backendError
                    color: "#ffb4ae"; font.pixelSize: 12; elide: Text.ElideRight
                }
            }

            // Conteúdo
            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: root.currentPage

                // ================= PÁGINA 0: VISÃO GERAL =================
                C.ScrollView {
                    id: page0
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page0.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 3
                            columnSpacing: 16
                            rowSpacing: 16

                            Card {
                                Layout.fillWidth: true; Layout.preferredWidth: 300
                                title: "GPU / MUX"; subtitle: "Painel interno e gráficos híbridos"; icon: "video-display"
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: root.muxLabel(); color: root.cText; font.pixelSize: 22; font.weight: Font.Bold; Layout.fillWidth: true }
                                    Pill { label: "cardwire: " + g(root.cardwire, "mode", g(root.cardwire, "available", false) ? "?" : "off"); tone: root.cardwire.available === true ? root.cGreen : "#7d8a9c" }
                                }
                                Text {
                                    text: "gpu_mux_mode=" + g(root.attrs, "gpu_mux_mode", "?") + "  •  dgpu_disable=" + g(root.attrs, "dgpu_disable", "?") + "\n" +
                                          "dGPU: " + g(gpu.nvidia, "power_state", "?") + " / " + g(gpu.nvidia, "runtime_status", "?") + "  •  driver " + g(gpu, "nvidia_driver", "?")
                                    color: root.cMuted; font.pixelSize: 11; lineHeight: 1.25; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                                AppButton { text: "Abrir GPU e MUX"; variant: "ghost"; onClicked: root.currentPage = 1 }
                            }

                            Card {
                                Layout.fillWidth: true; Layout.preferredWidth: 300
                                title: "GameVisual"; subtitle: "LUT 1D real via KWin ICC/vcgt"; icon: "preferences-desktop-display"; accent: "#ffb454"
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: root.modeLabel(root.gvMode); color: root.cText; font.pixelSize: 22; font.weight: Font.Bold; Layout.fillWidth: true }
                                    Pill {
                                        label: root.gamevisual.drm && root.gamevisual.drm.source === "gamma_lut" ? "KMS offload" : "Original / sem LUT"
                                        tone: root.gamevisual.drm && root.gamevisual.drm.source === "gamma_lut" ? root.cGreen : "#7d8a9c"
                                    }
                                }
                                Text {
                                    text: "Blob GAMMA_LUT: " + g(root.gamevisual.drm, "blob_id", "?") + "  •  " + g(root.gamevisual.drm, "entries", 0) + " entradas  •  " + g(root.gamevisual.drm, "driver", "?") + "\n" +
                                          "Fonte de cor: " + g(root.gamevisual.kwin, "color_profile_source", "?") + "  •  preferência: " + g(root.gamevisual.kwin, "color_power_preference", "?")
                                    color: root.cMuted; font.pixelSize: 11; lineHeight: 1.25; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                                AppButton { text: "Abrir GameVisual"; variant: "ghost"; onClicked: root.currentPage = 2 }
                            }

                            Card {
                                Layout.fillWidth: true; Layout.preferredWidth: 300
                                title: "Energia e bateria"; subtitle: "Fonte, carga e perfil ativo"; icon: "battery-good"; accent: "#3fb950"
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: g(root.bat, "capacity", "—") + "%"; color: root.cText; font.pixelSize: 22; font.weight: Font.Bold }
                                    Text { text: g(root.bat, "status", ""); color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true }
                                    Pill { label: root.power.on_ac === true ? "Conectado à tomada" : "Na bateria"; tone: root.power.on_ac === true ? root.cGreen : root.cAccent }
                                }
                                Text {
                                    text: "Perfil ASUS (plataforma): " + g(root.power, "platform_profile", "?") + "\nPPD: " + g(root.power, "ppd_profile", "?") + "  •  asusd: " + g(root.services, "asusd", "?") + "\nPolítica Optimized: AC → Hybrid+Performance; bateria → Eco (cardwire integrated) + Quiet."
                                    color: root.cMuted; font.pixelSize: 11; lineHeight: 1.25; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                                AppButton { text: "Abrir bateria"; variant: "ghost"; onClicked: root.currentPage = 5 }
                            }

                            Card {
                                Layout.fillWidth: true; Layout.columnSpan: 2; Layout.preferredWidth: 620
                                title: "Sensores"; subtitle: "Temperaturas e ventoinhas em tempo real"; icon: "speedometer"; accent: "#58a6ff"
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 22
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 4
                                        Repeater {
                                            model: root.summaryTemps()
                                            delegate: MetricRow { Layout.fillWidth: true; label: modelData.label; value: modelData.value; tone: "#58a6ff"; fraction: root.tempFraction(modelData) }
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 14
                                        Repeater {
                                            model: root.allFans()
                                            delegate: RowLayout {
                                                Layout.fillWidth: true
                                                Text { text: modelData.label; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true }
                                                Text { text: modelData.value; color: root.cText; font.pixelSize: 14; font.weight: Font.DemiBold }
                                            }
                                        }
                                        MetricRow { Layout.fillWidth: true; label: "Memória usada"; value: g(root.mon, "mem_used_pct", 0) + "%"; fraction: g(root.mon, "mem_used_pct", 0) / 100; tone: "#b48cff" }
                                        MetricRow { Layout.fillWidth: true; label: "Carga (1/5/15 min)"; value: String(g(root.mon, "loadavg", "—")).split(" ").slice(0, 3).join(" "); tone: "#3fb950" }
                                    }
                                }
                            }

                            Card {
                                Layout.fillWidth: true; Layout.preferredWidth: 300
                                title: "Áudio"; subtitle: "Easy Effects + presets ativos"; icon: "audio-volume-high"; accent: "#b48cff"
                                Text { text: g(root.services, "easyeffects_running", false) ? "Easy Effects em execução" : "Easy Effects parado"; color: g(root.services, "easyeffects_running", false) ? root.cGreen : root.cMuted; font.pixelSize: 13; font.weight: Font.DemiBold }
                                Text {
                                    text: "Saída: " + (g(root.audio, "output_presets", []).join(", ") || "—") + "\nMicrofone: " + (g(root.audio, "input_presets", []).join(", ") || "—")
                                    color: root.cMuted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25
                                }
                                AppButton { text: "Abrir áudio"; variant: "ghost"; onClicked: root.currentPage = 4 }
                            }

                            Card {
                                Layout.fillWidth: true; Layout.columnSpan: 3
                                title: "Wake, DSDT e diagnóstico"; subtitle: "Correção de wake ativa e verificações de suspensão"; icon: "system-run"; accent: "#3fb950"
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Pill { label: "Override DSDT"; tone: root.wakeTone(g(root.wake.checks, "override_file_hash_ok", false)) }
                                    Pill { label: "hook acpi_override"; tone: root.wakeTone(g(root.wake.checks, "acpi_override_hook", false)) }
                                    Pill { label: "s2idle"; tone: root.wakeTone(g(root.wake.checks, "s2idle_selected", false)) }
                                    Pill { label: "LID0 wake"; tone: root.wakeTone(g(root.wake.checks, "lid0_wakeup_enabled", false)) }
                                    Pill { label: "touchpad wake"; tone: root.wakeTone(g(root.wake.checks, "touchpad_wakeup_enabled", false)) }
                                    Pill { label: "RTC wake"; tone: root.wakeTone(g(root.wake.checks, "rtc_wakeup_enabled", false)) }
                                    Pill { label: "hibernação"; tone: root.wakeTone(g(root.wake, "hibernate_configured", false)) }
                                    Pill { label: "DSDT em execução: " + (root.wake.running_dsdt_matches_override === true ? "confere" : (root.wake.running_dsdt_matches_override === false ? "DIVERGE" : "verificar como root")); tone: root.wake.running_dsdt_matches_override === true ? root.cGreen : (root.wake.running_dsdt_matches_override === false ? root.cRed : "#7d8a9c") }
                                }
                                Text {
                                    text: (root.wake.ok === true ? "✓ " : "⚠ ") + "Checagem de arquivos/fontes de wake: " + (root.wake.ok === true ? "OK" : "há falhas") + ".  A confirmação do DSDT em execução e o selftest completo exigem root (aba Sistema e wake)."
                                    color: root.cMuted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                            }
                        }
                    }
                }

                // ================= PÁGINA 1: GPU E MUX =================
                C.ScrollView {
                    id: page1
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page1.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        Card {
                            Layout.fillWidth: true
                            title: "Topologia do painel interno"; subtitle: "eDP conectado atualmente e modo do MUX"; icon: "video-display"
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 14
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 108; radius: 10
                                    color: root.muxState === "igpu" ? "#14251c" : "#121821"
                                    border.color: root.muxState === "igpu" ? root.cGreen : root.cBorder; border.width: root.muxState === "igpu" ? 2 : 1
                                    ColumnLayout {
                                        anchors.centerIn: parent; spacing: 4
                                        Text { text: "iGPU — Intel UHD"; color: root.cText; font.pixelSize: 16; font.weight: Font.DemiBold; Layout.alignment: Qt.AlignHCenter }
                                        Text { text: "painel eDP / Hybrid"; color: root.cMuted; font.pixelSize: 11; Layout.alignment: Qt.AlignHCenter }
                                        Pill { label: root.muxState === "igpu" ? "● conduzindo o painel" : "em espera"; tone: root.muxState === "igpu" ? root.cGreen : "#7d8a9c"; Layout.alignment: Qt.AlignHCenter }
                                    }
                                }
                                ColumnLayout {
                                    spacing: 2
                                    Text { text: "⇄"; color: root.cAccent; font.pixelSize: 28; Layout.alignment: Qt.AlignHCenter }
                                    Text { text: "MUX"; color: root.cMuted; font.pixelSize: 10; font.weight: Font.Bold; Layout.alignment: Qt.AlignHCenter }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 108; radius: 10
                                    color: root.muxState === "dgpu" ? "#2a1d12" : "#121821"
                                    border.color: root.muxState === "dgpu" ? root.cAccent : root.cBorder; border.width: root.muxState === "dgpu" ? 2 : 1
                                    ColumnLayout {
                                        anchors.centerIn: parent; spacing: 4
                                        Text { text: "dGPU — RTX 4060"; color: root.cText; font.pixelSize: 16; font.weight: Font.DemiBold; Layout.alignment: Qt.AlignHCenter }
                                        Text { text: "saída direta / Ultimate"; color: root.cMuted; font.pixelSize: 11; Layout.alignment: Qt.AlignHCenter }
                                        Pill { label: root.muxState === "dgpu" ? "● conduzindo o painel" : "em espera"; tone: root.muxState === "dgpu" ? root.cAccent : "#7d8a9c"; Layout.alignment: Qt.AlignHCenter }
                                    }
                                }
                            }
                            Flow {
                                Layout.fillWidth: true; spacing: 8
                                Repeater {
                                    model: root.edp
                                    delegate: Pill {
                                        label: modelData.connector + ": " + modelData.status
                                        tone: modelData.connected ? (modelData.gpu === "dgpu" ? root.cAccent : root.cGreen) : "#7d8a9c"
                                    }
                                }
                            }
                        }

                        Card {
                            Layout.fillWidth: true
                            title: "Estado do hardware e do cardwire"; subtitle: "O bloqueio da dGPU só é permitido com o painel na iGPU"; icon: "system-run"; accent: "#58a6ff"
                            GridLayout {
                                Layout.fillWidth: true; columns: 2; columnSpacing: 28; rowSpacing: 6
                                MetricRow { Layout.fillWidth: true; label: "gpu_mux_mode (firmware)"; value: g(root.attrs, "gpu_mux_mode", "?") + "  (1=Hybrid, 0=Ultimate)" }
                                MetricRow { Layout.fillWidth: true; label: "dgpu_disable (firmware)"; value: g(root.attrs, "dgpu_disable", "?") + "  (0=ligada, 1=Eco)" }
                                MetricRow { Layout.fillWidth: true; label: "Driver NVIDIA / ABI do módulo"; value: g(root.gpu, "nvidia_driver", "?") + " / " + g(root.gpu, "module_abi", "?") + (root.gpu.abi_ok === true ? "  ✓" : "  ✗") }
                                MetricRow { Layout.fillWidth: true; label: "asustufmux carregado?"; value: root.gpu.module_loaded === true ? "sim" : "não" }
                                MetricRow { Layout.fillWidth: true; label: "KWin PID"; value: g(root.gpu, "kwin_pid", "—") }
                                MetricRow { Layout.fillWidth: true; label: "dGPU PCI / runtime"; value: g(gpu.nvidia, "power_state", "?") + " / " + g(gpu.nvidia, "runtime_status", "?") + "  (D3: " + g(gpu.nvidia, "runtime_d3_status", "?") + ")" }
                                MetricRow { Layout.fillWidth: true; label: "cardwire — modo e serviço"; value: (root.cardwire.available === true ? g(root.cardwire, "mode", "?") : "indisponível") + " / " + g(root.cardwire, "service", "?") }
                                MetricRow { Layout.fillWidth: true; label: "cardwire — bloqueio NVIDIA"; value: g(root.cardwire, "nvidia_block_config", "?") + "  •  auto-switch bateria: " + g(root.cardwire, "battery_auto_switch", "?") }
                            }
                            Text {
                                text: "Aviso: a troca ao vivo do MUX é experimental e pode apagar a tela até reiniciar. Salve o trabalho e prefira ter SSH/TTY disponível. A política Optimized nunca escreve dgpu_disable/gpu_mux_mode no firmware: usa cardwire (runtime) e, quando necessário, o MUX ao vivo pelo RM."
                                color: "#d5b37a"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25
                            }
                            Flow {
                                Layout.fillWidth: true; spacing: 8
                                AppButton { text: "Cardwire Hybrid (liberar dGPU)"; variant: "ghost"; enabled: !root.busy; onClicked: root.runHelper("Cardwire → Hybrid", ["cardwire", "set", "hybrid"]) }
                                AppButton { text: "Cardwire Eco (bloquear dGPU)"; variant: "ghost"; enabled: !root.busy && root.muxState !== "dgpu"; onClicked: root.runHelper("Cardwire → Integrated", ["cardwire", "set", "integrated"]) }
                                AppButton { text: "Aplicar política Optimized"; variant: "primary"; enabled: !root.busy; onClicked: root.runHelper("Política Optimized", ["policy", "--execute"]) }
                                AppButton { text: "Parar cardwired"; variant: "quiet"; enabled: !root.busy; onClicked: root.runHelper("Parar cardwired", ["cardwire", "stop"]) }
                            }
                            Rectangle { Layout.fillWidth: true; height: 1; color: root.cBorder }
                            Flow {
                                Layout.fillWidth: true; spacing: 8
                                AppButton { text: "MUX ao vivo → iGPU"; variant: "ghost"; enabled: !root.busy && root.muxState === "dgpu"; onClicked: { root.muxTarget = "igpu"; confirmMux.open(); } }
                                AppButton { text: "MUX ao vivo → dGPU"; variant: "danger"; enabled: !root.busy && root.muxState === "igpu"; onClicked: { root.muxTarget = "dgpu"; confirmMux.open(); } }
                                AppButton { text: "Preflight (somente leitura)"; variant: "quiet"; enabled: !root.busy; onClicked: root.runHelper("Preflight do MUX", ["mux", "preflight"]) }
                            }
                        }

                        Card {
                            visible: root.lastAction.title.length > 0
                            Layout.fillWidth: true
                            title: "Último resultado: " + root.lastAction.title
                            subtitle: root.lastAction.ok ? "Operação concluída" : "A operação retornou falha — veja o JSON abaixo"
                            icon: root.lastAction.ok ? "emblem-ok-symbolic" : "dialog-error"
                            accent: root.lastAction.ok ? root.cGreen : root.cRed
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: Math.min(300, actionText.implicitHeight + 24)
                                color: "#0d1219"; radius: 8; border.color: root.cBorder
                                C.ScrollView {
                                    anchors.fill: parent; anchors.margins: 8; clip: true
                                    C.TextArea {
                                        id: actionText
                                        text: root.lastAction.text
                                        readOnly: true
                                        color: "#c9d6e4"
                                        font.family: "monospace"; font.pixelSize: 11
                                        wrapMode: TextEdit.WrapAnywhere
                                        background: null
                                    }
                                }
                            }
                        }
                    }
                }

                // ================= PÁGINA 2: GAMEVISUAL =================
                C.ScrollView {
                    id: page2
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page2.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        Card {
                            Layout.fillWidth: true
                            title: "GameVisual"; subtitle: "Perfis Extraídos do Windows: LUT 1D 3×256 aplicada como vcgt no perfil ICC do output"; icon: "preferences-desktop-display"; accent: "#ffb454"
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Modo atual: " + root.modeLabel(root.gvMode); color: root.cText; font.pixelSize: 18; font.weight: Font.Bold; Layout.fillWidth: true }
                                Pill {
                                    label: root.gamevisual.drm && root.gamevisual.drm.source === "gamma_lut" ? "KMS GAMMA_LUT ativo" : "Pipeline original (EDID)"
                                    tone: root.gamevisual.drm && root.gamevisual.drm.source === "gamma_lut" ? root.cGreen : "#7d8a9c"
                                }
                            }
                            Text {
                                text: "KWin: ICC=" + (g(root.gamevisual.kwin, "icc_profile", "") || "nenhum") + "  •  origem=" + g(root.gamevisual.kwin, "color_profile_source", "?") + "  •  preferência=" + g(root.gamevisual.kwin, "color_power_preference", "?") + "\n" +
                                      "KMS: driver=" + g(root.gamevisual.drm, "driver", "?") + "  •  blob=" + g(root.gamevisual.drm, "blob_id", "?") + "  •  entradas=" + g(root.gamevisual.drm, "entries", 0) + "  •  identidade=" + root.boolText(root.gamevisual.drm ? root.gamevisual.drm.identity : undefined)
                                color: root.cMuted; font.pixelSize: 11; lineHeight: 1.3; wrapMode: Text.Wrap; Layout.fillWidth: true
                            }
                            Flow {
                                Layout.fillWidth: true; spacing: 8
                                AppButton { text: "KMS / direct scanout (preferEfficiency)"; variant: root.tradeoff === "preferEfficiency" ? "primary" : "ghost"; onClicked: root.tradeoff = "preferEfficiency" }
                                AppButton { text: "Shader (preferAccuracy)"; variant: root.tradeoff === "preferAccuracy" ? "primary" : "ghost"; onClicked: root.tradeoff = "preferAccuracy" }
                                AppButton { text: "Restaurar padrão (EDID)"; variant: "ghost"; glyph: "↺"; enabled: !root.busy; onClicked: root.runGameVisualRevert() }
                            }
                            Text {
                                text: "Com preferEfficiency o KWin 6.8 converte o pipeline ICC/vcgt no GAMMA_LUT do CRTC (KMS), sem shadow buffer — o caminho de direct scanout em tela cheia permanece disponível. Em preferAccuracy o KWin usa shader/shadow buffer e a LUT de hardware fica vazia; use como fallback se o offload KMS falhar (por exemplo, no MUX dGPU)."
                                color: "#7f90a3"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 3
                            columnSpacing: 14
                            rowSpacing: 14
                            Repeater {
                                model: root.modeList()
                                delegate: Rectangle {
                                    id: modeCard
                                    property var prof: ({})
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 290
                                    implicitHeight: modeCol.implicitHeight + 28
                                    radius: 12
                                    color: root.gvMode === modelData.id ? "#1d2532" : root.cPanel
                                    border.color: root.gvMode === modelData.id ? root.cAccent : root.cBorder
                                    border.width: root.gvMode === modelData.id ? 2 : 1
                                    ColumnLayout {
                                        id: modeCol
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                                        anchors.margins: 14
                                        spacing: 8
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Text { text: modelData.label; color: root.cText; font.pixelSize: 16; font.weight: Font.DemiBold; Layout.fillWidth: true }
                                            Pill { visible: root.gvMode === modelData.id; label: "ATIVO"; tone: root.cAccent }
                                        }
                                        Text { text: modelData.label_source + "  •  " + (modelData.group === "eyecare" ? "proteção ocular" : "perfil de jogo"); color: root.cMuted; font.pixelSize: 10 }
                                        Curve { Layout.fillWidth: true; Layout.preferredHeight: 74; profileData: modeCard.prof }
                                        Text { text: modelData.description; color: "#a9b6c7"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25; Layout.minimumHeight: 44 }
                                        AppButton {
                                            text: root.gvMode === modelData.id ? "Reaplicar" : "Aplicar modo"
                                            variant: "primary"; Layout.fillWidth: true
                                            enabled: !root.busy
                                            onClicked: root.runGameVisual(modelData.id)
                                        }
                                    }
                                    Component.onCompleted: {
                                        var p = root.parse(backend.gamevisualProfile(modelData.id));
                                        if (p && p.r) modeCard.prof = p;
                                    }
                                }
                            }
                        }

                        Card {
                            visible: root.lastAction.title.length > 0
                            Layout.fillWidth: true
                            title: "Último resultado: " + root.lastAction.title
                            subtitle: root.lastAction.ok ? "OK" : "Falha — veja o JSON"
                            accent: root.lastAction.ok ? root.cGreen : root.cRed
                            Text { text: root.lastAction.text; color: "#c9d6e4"; font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; maximumLineCount: 16; elide: Text.ElideRight }
                        }
                    }
                }

                // ================= PÁGINA 3: DESEMPENHO =================
                C.ScrollView {
                    id: page3
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page3.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        RowLayout {
                            Layout.fillWidth: true; spacing: 16
                            Card {
                                Layout.fillWidth: true; title: "Perfis"; subtitle: "Perfil ativo via asusd/plataforma e Power Profiles Daemon"; icon: "speedometer"
                                RowLayout {
                                    Layout.fillWidth: true
                                    Pill { label: "ASUS: " + g(root.power, "platform_profile", "?"); tone: "#ff7a1a" }
                                    Pill { label: "PPD: " + g(root.power, "ppd_profile", "?"); tone: "#58a6ff" }
                                    Pill { label: "asusd: " + g(root.services, "asusd", "?"); tone: root.cGreen }
                                }
                                Text { text: "Disponíveis: " + g(root.power, "platform_profile_choices", "?"); color: root.cMuted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                Flow {
                                    Layout.fillWidth: true; spacing: 8
                                    AppButton { text: "Quiet"; variant: g(root.power, "platform_profile", "") === "quiet" ? "primary" : "ghost"; enabled: !root.busy; onClicked: root.runHelper("Perfil Quiet", ["profile", "set", "Quiet"]) }
                                    AppButton { text: "Balanced"; variant: g(root.power, "platform_profile", "") === "balanced" ? "primary" : "ghost"; enabled: !root.busy; onClicked: root.runHelper("Perfil Balanced", ["profile", "set", "Balanced"]) }
                                    AppButton { text: "Performance"; variant: g(root.power, "platform_profile", "") === "performance" ? "primary" : "ghost"; enabled: !root.busy; onClicked: root.runHelper("Perfil Performance", ["profile", "set", "Performance"]) }
                                }
                                Text { text: "O perfil é aplicado pelo asusd (plataforma); o PPD permanece em balanced para não disputar o platform_profile. A política Optimized troca o perfil conforme a fonte de energia."; color: "#7f90a3"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true }
                            }
                            Card {
                                Layout.fillWidth: true; title: "Limites de energia (asus-armoury)"; subtitle: "Somente leitura nesta versão"; icon: "battery-good"; accent: "#ffb454"
                                MetricRow { Layout.fillWidth: true; label: "PPT PL1 (SPL)"; value: g(root.attrs, "ppt_pl1_spl", "?") + " W"; fraction: Number(g(root.attrs, "ppt_pl1_spl", 0)) / 150; tone: "#ff7a1a" }
                                MetricRow { Layout.fillWidth: true; label: "PPT PL2 (SPPT)"; value: g(root.attrs, "ppt_pl2_sppt", "?") + " W"; fraction: Number(g(root.attrs, "ppt_pl2_sppt", 0)) / 180; tone: "#ffb454" }
                                MetricRow { Layout.fillWidth: true; label: "Dynamic Boost (NVIDIA)"; value: g(root.attrs, "nv_dynamic_boost", "?") + " W"; fraction: Number(g(root.attrs, "nv_dynamic_boost", 0)) / 30; tone: "#3fb950" }
                                MetricRow { Layout.fillWidth: true; label: "Thermal Target"; value: g(root.attrs, "nv_temp_target", "?") + " °C"; fraction: Number(g(root.attrs, "nv_temp_target", 0)) / 100; tone: "#58a6ff" }
                                MetricRow { Layout.fillWidth: true; label: "Panel Overdrive"; value: g(root.attrs, "panel_overdrive", "?") === "1" ? "ativado" : "desativado"; tone: "#b48cff" }
                            }
                        }

                        Card {
                            Layout.fillWidth: true
                            title: "Sensores e ventoinhas"; subtitle: "Leituras de hwmon (temperaturas, RPM e controles PWM)"; icon: "utilities-system-monitor"; accent: "#58a6ff"
                            RowLayout {
                                Layout.fillWidth: true; spacing: 24
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 6
                                    Repeater {
                                        model: root.allTemps()
                                        delegate: MetricRow { Layout.fillWidth: true; label: modelData.label; value: modelData.value; fraction: root.tempFraction(modelData); tone: "#58a6ff" }
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 8
                                    Repeater {
                                        model: root.allFans()
                                        delegate: RowLayout {
                                            Layout.fillWidth: true
                                            Text { text: modelData.label; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true }
                                            Text { text: modelData.value; color: root.cText; font.pixelSize: 15; font.weight: Font.DemiBold }
                                        }
                                    }
                                    Repeater {
                                        model: (root.mon.hwmon || []).filter(function(h) { return h.name === "asus_custom_fan_curve"; })
                                        delegate: Text {
                                            text: "Curvas PWM customizadas: " + (modelData.pwm_controls || []).map(function(p) { return p.control + "=" + p.value; }).join("  ")
                                            color: root.cMuted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true
                                        }
                                    }
                                }
                            }
                            Text {
                                text: "Curvas de ventoinha e edição de PL1/PL2/Dynamic Boost/temp target são expostas pelo asusctl/asus-armoury (ex.: asusctl fan-curve --mod-profile <perfil> --fan cpu|gpu --data \"30c:1%,...\"). Nesta versão a UI mostra a leitura; a escrita segura será adicionada ao helper após a validação noturna."
                                color: "#7f90a3"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25
                            }
                        }

                        Card {
                            visible: root.lastAction.title.length > 0
                            Layout.fillWidth: true
                            title: "Último resultado: " + root.lastAction.title
                            accent: root.lastAction.ok ? root.cGreen : root.cRed
                            Text { text: root.lastAction.text; color: "#c9d6e4"; font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; maximumLineCount: 14; elide: Text.ElideRight }
                        }
                    }
                }

                // ================= PÁGINA 4: ÁUDIO =================
                C.ScrollView {
                    id: page4
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page4.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        Card {
                            Layout.fillWidth: true
                            title: "Easy Effects"; subtitle: "Presets Dolby (saída) e cancelamento de ruído do microfone (entrada)"; icon: "audio-volume-high"; accent: "#b48cff"
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: root.audioData.output_presets ? (root.effectsEnabled ? "Efeitos ativos" : "Bypass global ativo") : "Carregando estado do Easy Effects..."; color: root.effectsEnabled ? root.cGreen : "#ffb454"; font.pixelSize: 17; font.weight: Font.Bold; Layout.fillWidth: true }
                                Pill { label: "processo: " + (g(root.audioData, "running", false) ? "ativo" : "parado"); tone: g(root.audioData, "running", false) ? root.cGreen : root.cRed }
                                AppButton { text: root.effectsEnabled ? "Ativar bypass global" : "Reativar efeitos"; variant: root.effectsEnabled ? "ghost" : "primary"; enabled: !root.busy && root.audioData.output_presets !== undefined; onClicked: root.toggleBypass() }
                                AppButton { text: "Atualizar"; variant: "quiet"; enabled: !root.busy; onClicked: root.refreshAudio() }
                            }
                            Text {
                                text: "Últimos presets carregados:\n" + (g(root.audioData, "last_loaded", "") || "—")
                                color: root.cMuted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 16
                            Card {
                                Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                                title: "Saída — alto-falantes"; subtitle: "Dolby Access: Balanced, Detailed e Warm (IRs incluídos)"; accent: "#b48cff"
                                Flow {
                                    Layout.fillWidth: true; spacing: 8
                                    Repeater {
                                        model: g(root.audioData, "output_presets", [])
                                        delegate: AppButton {
                                            text: modelData
                                            variant: modelData === "Nothing" ? "quiet" : "ghost"
                                            enabled: !root.busy && root.audioData.output_presets !== undefined
                                            onClicked: root.loadAudioPreset(modelData)
                                        }
                                    }
                                }
                                Text { text: "Autoload por dispositivo:"; color: root.cMuted; font.pixelSize: 11; font.weight: Font.DemiBold }
                                Repeater {
                                    model: g(root.audioData, "autoload_output", [])
                                    delegate: Text { text: "• " + modelData; color: "#9aa7b8"; font.pixelSize: 10; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                }
                            }
                            Card {
                                Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                                title: "Entrada — microfone interno"; subtitle: "DeepFilterNet e RNNoise como equivalentes ao AI Noise Canceling"; accent: "#58a6ff"
                                Flow {
                                    Layout.fillWidth: true; spacing: 8
                                    Repeater {
                                        model: g(root.audioData, "input_presets", [])
                                        delegate: AppButton {
                                            text: modelData
                                            variant: modelData === "Nothing" ? "quiet" : "ghost"
                                            enabled: !root.busy && root.audioData.output_presets !== undefined
                                            onClicked: root.loadAudioPreset(modelData)
                                        }
                                    }
                                }
                                Text { text: "Autoload por dispositivo:"; color: root.cMuted; font.pixelSize: 11; font.weight: Font.DemiBold }
                                Repeater {
                                    model: g(root.audioData, "autoload_input", [])
                                    delegate: Text { text: "• " + modelData; color: "#9aa7b8"; font.pixelSize: 10; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                }
                            }
                        }

                        Card {
                            visible: root.lastAction.title.length > 0
                            Layout.fillWidth: true
                            title: "Último resultado: " + root.lastAction.title
                            accent: root.lastAction.ok ? root.cGreen : root.cRed
                            Text { text: root.lastAction.text; color: "#c9d6e4"; font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; maximumLineCount: 12; elide: Text.ElideRight }
                        }
                    }
                }

                // ================= PÁGINA 5: BATERIA =================
                C.ScrollView {
                    id: page5
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page5.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        RowLayout {
                            Layout.fillWidth: true; spacing: 16
                            Card {
                                Layout.fillWidth: true; title: "Bateria"; subtitle: g(root.bat, "name", "BAT0") + " • " + g(root.bat, "status", ""); icon: "battery-good"; accent: "#3fb950"
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: g(root.bat, "capacity", "—") + "%"; color: root.cText; font.pixelSize: 44; font.weight: Font.Black }
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 6
                                        Pill { label: root.power.on_ac === true ? "Carregador conectado" : "Na bateria"; tone: root.power.on_ac === true ? root.cGreen : root.cAccent }
                                        MetricRow { Layout.fillWidth: true; label: "Carga"; value: g(root.bat, "capacity", 0) + "%"; fraction: Number(g(root.bat, "capacity", 0)) / 100; tone: Number(g(root.bat, "capacity", 0)) <= 20 ? root.cRed : root.cGreen }
                                    }
                                }
                                MetricRow { Layout.fillWidth: true; label: "Energia atual / total"; value: (g(root.bat, "energy_now", 0) / 1000000).toFixed(1) + " / " + (g(root.bat, "energy_full", 0) / 1000000).toFixed(1) + " Wh"; fraction: Number(g(root.bat, "energy_now", 0)) / Math.max(1, Number(g(root.bat, "energy_full", 1))); tone: "#3fb950" }
                                MetricRow { Layout.fillWidth: true; label: "charge_mode (asus-armoury)"; value: g(root.attrs, "charge_mode", "?") + "  (1 = padrão; limites via asusctl battery limit)"; tone: "#58a6ff" }
                            }
                            Card {
                                Layout.fillWidth: true; title: "Política Optimized / Eco"; subtitle: "Sem alterar o firmware: bloqueio em runtime e MUX ao vivo"; icon: "system-run"; accent: "#ffb454"
                                Text {
                                    text: "• Na tomada: painel na iGPU, cardwire em Hybrid, perfil Performance.\n• Na bateria: painel na iGPU (MUX ao vivo se necessário), cardwire em Integrated (dGPU bloqueada por eBPF, tende a D3cold), perfil Quiet.\n• dgpu_disable/gpu_mux_mode do firmware não são escritos pela política.\n• O cardwire NUNCA bloqueia a dGPU enquanto o painel estiver no MUX dGPU."
                                    color: "#a9b6c7"; font.pixelSize: 12; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.35
                                }
                                Flow {
                                    Layout.fillWidth: true; spacing: 8
                                    AppButton { text: "Executar política agora"; variant: "primary"; enabled: !root.busy; onClicked: root.runHelper("Política Optimized", ["policy", "--execute"]) }
                                    AppButton { text: "Abrir GPU e MUX"; variant: "ghost"; onClicked: root.currentPage = 1 }
                                }
                                Text { text: "A transição AC↔bateria ao vivo não pode ser automatizada sem desligar o carregador; o laboratório noturno testa os dois ramos (integrated/hybrid) e a política em modo simulado. Faça o teste real desconectando o carregador com o notebook acordado."; color: "#7f90a3"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25 }
                            }
                        }

                        Card {
                            Layout.fillWidth: true
                            title: "Brilho por modo do MUX (iGPU / dGPU)"
                            subtitle: "Como no Windows: cada modo guarda o seu último nível; o MUX restaura o valor salvo do modo de destino"
                            icon: "preferences-desktop-display"
                            accent: "#58a6ff"
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 16
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    MetricRow { Layout.fillWidth: true; label: "Modo atual do painel"; value: root.muxLabel() + " (" + root.bMode() + ")" }
                                    MetricRow { Layout.fillWidth: true; label: "Brilho atual (EC)"; value: (root.bCurrent() !== null ? root.bCurrent() : "—") + "%"; fraction: (root.bCurrent() || 0) / 100; tone: root.cAccent }
                                    MetricRow { Layout.fillWidth: true; label: "Salvo no modo iGPU"; value: (root.bSaved("igpu") !== null ? root.bSaved("igpu") : "—") + "%" }
                                    MetricRow { Layout.fillWidth: true; label: "Salvo no modo dGPU"; value: (root.bSaved("dgpu") !== null ? root.bSaved("dgpu") : "—") + "%" }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        AppButton { text: "−5%"; variant: "ghost"; enabled: !root.busy && root.bCurrent() !== null; onClicked: root.brightnessStep(-5) }
                                        AppButton { text: "+5%"; variant: "ghost"; enabled: !root.busy && root.bCurrent() !== null; onClicked: root.brightnessStep(5) }
                                        AppButton { text: "Salvar atual em " + root.bMode(); variant: "quiet"; enabled: !root.busy && root.bCurrent() !== null; onClicked: root.brightnessSaveCurrent() }
                                    }
                                    Text {
                                        text: "Os botões ±5% gravam e aplicam o novo valor no modo atual (" + root.bMode() + "). Ao trocar o MUX, o asustuf-mux-switch guarda o brilho do modo de origem e aplica o último valor salvo do modo de destino; o log registra o bruto do EC antes de reaplicar."
                                        color: "#7f90a3"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.25
                                    }
                                }
                            }
                        }

                        Card {
                            visible: root.lastAction.title.length > 0
                            Layout.fillWidth: true
                            title: "Último resultado: " + root.lastAction.title
                            accent: root.lastAction.ok ? root.cGreen : root.cRed
                            Text { text: root.lastAction.text; color: "#c9d6e4"; font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; maximumLineCount: 14; elide: Text.ElideRight }
                        }
                    }
                }

                // ================= PÁGINA 6: SISTEMA E WAKE =================
                C.ScrollView {
                    id: page6
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page6.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        RowLayout {
                            Layout.fillWidth: true; spacing: 16
                            Card {
                                Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                                title: "Sistema"; subtitle: "Hardware, kernel e driver"; icon: "computer"
                                MetricRow { Layout.fillWidth: true; label: "Modelo"; value: g(root.systemInfo, "model", "?") }
                                MetricRow { Layout.fillWidth: true; label: "BIOS"; value: g(root.systemInfo, "bios", "?") }
                                MetricRow { Layout.fillWidth: true; label: "Kernel"; value: g(root.systemInfo, "kernel", "?") }
                                MetricRow { Layout.fillWidth: true; label: "Driver NVIDIA / ABI asustufmux"; value: g(root.gpu, "nvidia_driver", "?") + " / " + g(root.gpu, "module_abi", "?") + (root.gpu.abi_ok === true ? "  ✓" : "  ✗") }
                                MetricRow { Layout.fillWidth: true; label: "KWin PID"; value: g(root.gpu, "kwin_pid", "—") }
                                MetricRow { Layout.fillWidth: true; label: "Serviços"; value: "asusd=" + g(root.services, "asusd", "?") + " • ppd=" + g(root.services, "power-profiles-daemon", "?") + " • cardwired=" + g(root.services, "cardwired", "?") }
                                Flow {
                                    Layout.fillWidth: true; spacing: 8
                                    AppButton { text: "Verificação completa (root)"; variant: "primary"; glyph: "✓"; enabled: !root.busy; onClicked: root.runSelftest() }
                                    AppButton { text: "Abrir logs do laboratório"; variant: "ghost"; onClicked: root.openLogs() }
                                }
                            }
                            Card {
                                Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                                title: "Wake e DSDT"; subtitle: "Override ativo no initramfs; hash esperado 8989e195…"; icon: "system-run"; accent: "#3fb950"
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 6
                                    RowLayout { Layout.fillWidth: true; Text { text: "Override DSDT (hash)"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(g(root.wake.checks, "override_file_hash_ok", false)); tone: root.wakeTone(g(root.wake.checks, "override_file_hash_ok", false)) } }
                                    RowLayout { Layout.fillWidth: true; Text { text: "Hook acpi_override no mkinitcpio"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(g(root.wake.checks, "acpi_override_hook", false)); tone: root.wakeTone(g(root.wake.checks, "acpi_override_hook", false)) } }
                                    RowLayout { Layout.fillWidth: true; Text { text: "s2idle selecionado"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(g(root.wake.checks, "s2idle_selected", false)); tone: root.wakeTone(g(root.wake.checks, "s2idle_selected", false)) } }
                                    RowLayout { Layout.fillWidth: true; Text { text: "LID0 em /proc/acpi/wakeup"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(g(root.wake.checks, "lid0_wakeup_enabled", false)); tone: root.wakeTone(g(root.wake.checks, "lid0_wakeup_enabled", false)) } }
                                    RowLayout { Layout.fillWidth: true; Text { text: "Touchpad (ASUP1205/ITE5570)"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(g(root.wake.checks, "touchpad_wakeup_enabled", false)); tone: root.wakeTone(g(root.wake.checks, "touchpad_wakeup_enabled", false)) } }
                                    RowLayout { Layout.fillWidth: true; Text { text: "RTC wake (alarme de segurança)"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(g(root.wake.checks, "rtc_wakeup_enabled", false)); tone: root.wakeTone(g(root.wake.checks, "rtc_wakeup_enabled", false)) } }
                                    RowLayout { Layout.fillWidth: true; Text { text: "DSDT em execução confere com o override"; color: root.cMuted; font.pixelSize: 12; Layout.fillWidth: true } Pill { label: root.boolText(root.wake.running_dsdt_matches_override); tone: root.wake.running_dsdt_matches_override === true ? root.cGreen : (root.wake.running_dsdt_matches_override === false ? root.cRed : "#7d8a9c") } }
                                }
                                Text {
                                    text: "mem_sleep: " + g(root.wake, "mem_sleep", "?") + "\n" + g(root.wake, "lid0_line", "") + "\nTouchpad: " + root.touchpadText() + "\nHibernação configurada: " + root.boolText(root.wake.hibernate_configured) + " (resume=" + g(root.wake, "resume", "?") + ")"
                                    color: root.cMuted; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.3
                                }
                            }
                        }

                        Card {
                            visible: root.lastAction.title.length > 0
                            Layout.fillWidth: true
                            title: "Último resultado: " + root.lastAction.title
                            subtitle: root.lastAction.ok ? "OK" : "Falha"
                            accent: root.lastAction.ok ? root.cGreen : root.cRed
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: Math.min(340, selftestText.implicitHeight + 24)
                                color: "#0d1219"; radius: 8; border.color: root.cBorder
                                C.ScrollView {
                                    anchors.fill: parent; anchors.margins: 8; clip: true
                                    C.TextArea {
                                        id: selftestText
                                        text: root.lastAction.text
                                        readOnly: true; color: "#c9d6e4"; font.family: "monospace"; font.pixelSize: 11
                                        wrapMode: TextEdit.WrapAnywhere; background: null
                                    }
                                }
                            }
                        }
                    }
                }

                // ================= PÁGINA 7: ATUALIZAÇÕES =================
                C.ScrollView {
                    id: page7
                    clip: true
                    contentWidth: availableWidth
                    C.ScrollBar.vertical.policy: C.ScrollBar.AsNeeded
                    ColumnLayout {
                        width: page7.availableWidth - 48
                        x: 24; y: 20
                        spacing: 16

                        Card {
                            Layout.fillWidth: true
                            title: "Atualizações do sistema"; subtitle: "Substitui o Update Center oficial da ASUS por pacman/paru/AUR e Flatpak"; icon: "system-software-update"; accent: "#58a6ff"
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Atualizações gerenciadas pela distro"; color: root.cText; font.pixelSize: 17; font.weight: Font.Bold; Layout.fillWidth: true }
                                AppButton { text: "Verificar atualizações"; variant: "primary"; glyph: "↻"; enabled: !root.busy; onClicked: root.runCheckUpdates() }
                            }
                            Text {
                                text: "BIOS e EC (firmware) NÃO são atualizados por aqui: use o ASUS EZ Flash/MyASUS no Windows ou o procedimento manual da ASUS, sempre com carregador conectado. Este aplicativo não redistribui BIOS, EC, ROMs nem o Update Center proprietário."
                                color: "#d5b37a"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.3
                            }
                            Text { text: g(root.updates, "note", "Clique em Verificar atualizações para consultar checkupdates, paru -Qua e flatpak remote-ls --updates."); color: "#7f90a3"; font.pixelSize: 11; wrapMode: Text.Wrap; Layout.fillWidth: true }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 16
                            Card {
                                Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                                title: "CachyOS / Arch (pacman)"; subtitle: "checkupdates"; accent: "#3fb950"
                                Text {
                                    text: root.updates.pacman ? (root.updates.pacman.available ? (g(root.updates.pacman, "count", "?") + " pacote(s) com atualização") : ("Indisponível: " + g(root.updates.pacman, "error", ""))) : "Ainda não consultado"
                                    color: root.cText; font.pixelSize: 16; font.weight: Font.DemiBold; wrapMode: Text.Wrap; Layout.fillWidth: true
                                }
                                Text {
                                    text: root.updates.pacman && root.updates.pacman.lines ? (root.updates.pacman.lines.slice(0, 40).join("\n") || "Nenhuma atualização pendente.") : ""
                                    color: "#a9b6c7"; font.family: "monospace"; font.pixelSize: 10; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true
                                }
                            }
                            Card {
                                Layout.fillWidth: true; Layout.alignment: Qt.AlignTop
                                title: "AUR (paru) e Flatpak"; subtitle: "paru -Qua e flatpak remote-ls --updates"; accent: "#b48cff"
                                Text {
                                    text: "AUR: " + (root.updates.aur ? (root.updates.aur.available ? (g(root.updates.aur, "count", "—") + " pacote(s)") : "paru indisponível") : "—") + "\nFlatpak: " + (root.updates.flatpak ? (root.updates.flatpak.available ? (g(root.updates.flatpak, "count", 0) + " app(s)") : "indisponível") : "—")
                                    color: root.cText; font.pixelSize: 14; font.weight: Font.DemiBold; wrapMode: Text.Wrap; Layout.fillWidth: true; lineHeight: 1.35
                                }
                                Text {
                                    text: root.updates.flatpak && root.updates.flatpak.apps ? (root.updates.flatpak.apps.join("\n") || "Nenhum app Flatpak pendente.") : "Atualize com: sudo pacman -Syu  •  paru -Sua  •  flatpak update"
                                    color: "#a9b6c7"; font.family: "monospace"; font.pixelSize: 10; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ===== Diálogo de confirmação do MUX ao vivo =====
    C.Dialog {
        id: confirmMux
        title: "Trocar o MUX ao vivo?"
        modal: true
        anchors.centerIn: parent
        width: 500
        standardButtons: C.Dialog.Ok | C.Dialog.Cancel
        onAccepted: root.runHelper("MUX ao vivo → " + root.muxTarget, ["mux", "switch", root.muxTarget])
        contentItem: Text {
            text: "O painel será movido para a " + root.muxTarget + " com a sessão viva. A tela pode piscar/apagar por alguns segundos; se algo falhar, o script tenta reverter pelo RM. Salve o trabalho e tenha SSH/TTY à mão. Continuar?"
            color: "#ffd7d5"; font.pixelSize: 12; wrapMode: Text.Wrap; lineHeight: 1.3
        }
        background: Rectangle { color: "#1a222e"; radius: 12; border.color: "#7a2f2b"; border.width: 1 }
    }

    // ===== Rodapé de progresso =====
    Rectangle {
        visible: root.busy
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 18
        width: busyRow.implicitWidth + 34
        height: 40
        radius: 20
        color: "#1b2431"
        border.color: root.cAccent
        border.width: 1
        RowLayout {
            id: busyRow
            anchors.centerIn: parent
            spacing: 10
            Text { text: "⏳"; color: root.cAccent; font.pixelSize: 16 }
            Text { text: root.busyText; color: root.cText; font.pixelSize: 12; font.weight: Font.DemiBold }
        }
    }
}
