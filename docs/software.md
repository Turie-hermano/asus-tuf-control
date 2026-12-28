# Software Linux — arquitetura e uso

Além do módulo de MUX ao vivo (`kernel/asustufmux.c` + `bin/asustuf-mux-*`),
o repositório agora contém a base da central de controle para o ASUS TUF
Gaming F15 FX507VV: daemon D-Bus, helper privilegiado, GameVisual real,
controles de áudio, política AC/bateria, UI Qt6/QML + Kirigami e laboratório
noturno.

## Componentes

| Caminho | Função |
|---|---|
| `kernel/asustufmux.c` | Módulo do MUX ao vivo via RM da NVIDIA (já validado) |
| `bin/asustuf-mux-*` | Preflight, status, troca ao vivo opt-in e fallback WMI |
| `tools/drm-lut.c` → `build/drm-lut` | Lê o `GAMMA_LUT` do CRTC eDP ativo (KMS) e o gamma legado; somente leitura |
| `tools/mk-icc.c` → `build/mk-icc` | Gera ICC sRGB com tag `vcgt` 3×256 a partir de uma LUT 8 bits |
| `gamevisual/profiles/*.json` | 10 perfis (default + 9 modos) extraídos das capturas reais do Windows; hashes SHA-256 conferidos |
| `bin/asustuf-gamevisual` | Lista/aplica/verifica/restaura GameVisual via `kscreen-doctor` (KWin 6.8) |
| `daemon/` (Rust) | `asustufd` (daemon D-Bus de sessão `org.asustuf.Control`) e `asustuf-helper` (root) |
| `ui/` (Qt6/QML + Kirigami) | `TUF Control`, UI própria com fundo escuro e acento laranja |
| `bin/asustuf-build-*` | Compilação local sem root (C, Rust, UI) |
| `bin/asustuf-control` | Inicia o daemon de sessão, se preciso, e abre a UI |
| `bin/asustuf-night-lab` / `asustuf-night-run` | Laboratório noturno com fases espaçadas, RTC wake e relatório |
| `systemd/`, `packaging/` | Unidade de usuário e esqueleto de empacotamento Arch/CachyOS |

## Como compilar e abrir a UI

```bash
cd ~/Documentos/asus-tuf-mux
./bin/asustuf-build-all        # ferramentas C + daemon/helper Rust + UI Qt6
./bin/asustuf-control          # sobe asustufd (sessão) se preciso e abre a UI
```

A UI se conecta ao daemon de sessão `org.asustuf.Control` em
`/org/asustuf/Control`. Ações que exigem root (MUX ao vivo, cardwire, perfil
ASUS, selftest completo) chamam `pkexec` com o `asustuf-helper`, então o agente
do polkit (KDE) pede a senha na hora. GameVisual e áudio não precisam de root.

## GameVisual no Linux

O GameVisual do Windows não usa o gamma GDI tradicional nem um ICC aplicado
como perfil WCS: o `AsusSplendid` programa o bloco `1D_LUT` (327428) do pipeline
de pixel transformation da Intel IGCL, e o driver espelha a mesma LUT em
`CUILut800050`. A captura final no Windows (772 arquivos, 772/772 hashes
SHA-256 conferidos) obteve a LUT 1D 3×256 de cada modo.

No Linux:

1. `gamevisual/profiles/<modo>.json` guarda os valores R/G/B 8 bits e o SHA-256;
2. `mk-icc` cria um ICC de display sRGB (lcms2) e grava a LUT como tag `vcgt`;
3. `bin/asustuf-gamevisual apply <modo>` chama `kscreen-doctor` e define no
   output interno `iccProfilePath`, `colorProfileSource=ICC` e
   `colorPowerTradeoff=preferEfficiency`;
4. O KWin 6.8 lê `vcgt` em `IccProfile` (`drm_output.cpp`) e, com
   `PreferEfficiency`, tenta descarregar o pipeline no KMS; observamos o
   `GAMMA_LUT` do CRTC com 1024 entradas e valores não-identidade em todos os
   9 modos no iGPU (`i915`), sem `shadow buffer` (`needsShadowBuffer=false`).
   Com `PreferAccuracy` o KWin usa shader/shadow buffer e o `GAMMA_LUT` fica
   vazio; use como fallback se o offload KMS não funcionar (ex.: MUX dGPU).
5. `default`/`revert` restauram a configuração original do output
   (EDID/preferAccuracy/sem ICC), confirmada por diff do `kwinoutputconfig.json`.

O estado original de cada conector é salvo em
`~/.local/state/asustuf/gamevisual/state.json`; os ICCs gerados ficam em
`~/.cache/asustuf/gamevisual/icc/`. Os ICMs oficiais da ASUS e a coleta bruta
do Windows continuam locais em `data/` (fora do git).

Validação já feita neste boot: 9/9 modos aplicados no iGPU com KMS offload
(1024 entradas, blob ≠ 0, não-identidade), restauração exata do
`kwinoutputconfig.json`. A validação no MUX dGPU (NVIDIA DRM) é feita pelo
laboratório noturno, com fallback automático para `preferAccuracy`.

Limites conhecidos: a captura só expôs a LUT 1D; blocos 3D/degamma/matriz não
são legíveis via IGCL CURRENT, mas a LUT 1D explica todos os modos capturados.
E-Reading (CSC + `Asus_Monochrome.icm`) fica fora dos 8 modos da UI e não foi
recriado.

## Daemon D-Bus (`asustufd`)

Serviço de sessão `org.asustuf.Control`, objeto `/org/asustuf/Control`. Todos os
métodos retornam JSON em string:

- `Ping`, `GetStatus`, `GetMonitoring`, `CheckWake`;
- `ListGameVisualModes`, `ApplyGameVisual(mode, tradeoff)`, `RevertGameVisual`;
- `GetAudio`, `LoadAudioPreset(preset)`, `SetAudioBypass(enable)`;
- `CheckUpdates`.

`GetStatus` reúne: DMI/BIOS/kernel/boot_id, painel e conectores eDP, driver
NVIDIA e ABI do `asustufmux`, atributos `asus-armoury`, bateria/fonte, perfis
(plataforma, PPD, asusd), cardwire (modo, GPU bloqueada, energia PCI), estado
do GameVisual/KWin/KMS, presets de áudio, checagens de wake/DSDT (hash do
override, hook, s2idle, LID0, touchpad, RTC, hibernação) e sensores (hwmon,
carga, memória). `GetAudio` consulta o Easy Effects Flatpak (`-b 3`, `-s`, `-p`).

O daemon não faz operações privilegiadas; ele lê sysfs/proc e chama utilitários
do usuário. Ações root ficam no helper.

## Helper privilegiado (`asustuf-helper`)

Uso: `asustuf-helper [--root DIR] <comando>`; saída sempre JSON.

- `status`, `selftest`, `wake-check`;
- `mux preflight|status|switch <dgpu|igpu>` — o switch chama
  `bin/asustuf-mux-switch` dentro de `systemd-run --scope`, com opt-in e logs em
  `/var/log/asus-tuf-mux/`;
- `cardwire start|stop|status|set <integrated|hybrid>` — `set integrated` é
  recusado se o painel estiver no MUX dGPU; o helper nunca escreve
  `dgpu_disable`/`gpu_mux_mode` do firmware;
- `profile get|set <Quiet|Balanced|Performance>` — via asusd (`asusctl`);
- `brightness status|record <igpu|dgpu>|set <igpu|dgpu> <pct> [--apply]|apply <pct>`
  — brilho por modo do MUX (dois níveis; ver [brilho-por-modo.md](brilho-por-modo.md));
- `policy (--dry-run|--execute) [--simulate-ac auto|1|0]` — política Optimized:
  AC → cardwire Hybrid + perfil Performance; bateria → painel iGPU (MUX ao vivo
  se necessário) + cardwire Integrated (bloqueio eBPF) + perfil Quiet. O PPD não
  é alterado para não disputar o `platform_profile` com o asusd.

`cardwire` (pacote CachyOS 0.12.5-1, GPL-3.0) usa eBPF LSM para esconder os
dispositivos da dGPU de processos não autorizados e colocá-la em D3cold. O
laboratório noturno mede o `power_state` pelo daemon (o processo do lab também
é bloqueado pelo eBPF), salva o `lsof` do cardwire e restaura `/etc/cardwire` e
`/var/lib/cardwire`.

**Interação conhecida com o KWin (1º run, 2026-12-28):** o KWin abre as duas
GPUs no boot e não está na whitelist do cardwire. Em `Integrated`, ele não
consegue reabrir os nós NVIDIA; se isso coincide com uma suspensão, o KWin
registra `Atomic commit failed: EACCESS` e perde a GPU NVIDIA (“There are no
outputs”), e um MUX dGPU posterior fica sem saída (tela preta). Por isso o
laboratório agora roda **MUX/GameVisual primeiro** em uma sessão recém-iniciada
e deixa o **cardwire por último**. A suspensão no MUX dGPU também foi
desativada por padrão: no 1º run ela gerou `NVRM Xid 31`/`Xid 154` (recuperação
= OS Reboot). A política Eco/Integrated em produção precisa considerar que,
após um ciclo Integrated + suspensão, pode ser necessário reabrir a sessão para
o KWin voltar a enxergar a GPU NVIDIA antes de usar o MUX dGPU.

**D3cold a quente (2º run, 2026-12-28):** bloqueio/desbloqueio eBPF e negação
de acesso funcionam, mas **D3cold não é atingido** com `cardwire set integrated`
em uma sessão já iniciada: `kwin_wayland`, `Xwayland`, `RDD Process`, `systemd`,
`systemd-logind` e `cardwired` já mantêm `/dev/nvidia0`, `/dev/nvidiactl`,
`/dev/dri/card0`/`renderD129` abertos, e o eBPF só bloqueia novas aberturas
(não fecha descritores existentes); a dGPU permanece em `D0`. Para Eco real, o
cardwire precisa estar em `Integrated` antes do login/boot (modo persistido)
ou usar `dgpu_disable=1` + reboot. O relatório do laboratório lista os
processos seguradores a partir do `lsof`.

O teste `bin/asustuf-eco-boot` valida esse caminho de boot: cria drop-ins
temporários de systemd para o `cardwired` iniciar antes do display manager
(`Before=` no `cardwired`, `Wants=`/`After=` no display manager), persiste o
modo `Integrated` em `mode.json`, reinicia, confere D3cold e a sessão no iGPU,
e restaura snapshot/serviço/drop-ins ao final. No 1º run (2026-12-28) a dGPU
atingiu D3cold já na primeira leitura após o login, com o `cardwired` ativo
antes do `plasmalogin` e do KWin. Detalhes e resultado em
[eco-boot.md](eco-boot.md).

## Áudio

O daemon lista os presets instalados no Easy Effects 8.3.3 Flatpak
(`Dolby-Balanced`, `Dolby-Detailed`, `Dolby-Warm`, `Nothing`, e no microfone
`Mic-Noise-Cancellation`, `Mic-RNNoise`, `Nothing`), carrega preset com
`easyeffects -l <nome>`, consulta o último preset carregado (`-s`) e o bypass
global (`-b 1/2/3`). O autoload por dispositivo existente é exibido na UI.

Limite aceito: o AI Noise Canceling do Windows/Realtek (360°, direcional,
apresentador) não é reproduzido bit a bit; DeepFilterNet/RNNoise cobrem a
função de redução de ruído.

## UI (`TUF Control`)

Original, escrita em Qt6/QML com componentes Kirigami, sem assets ou código do
Armoury Crate. Páginas: Visão geral, GPU e MUX, GameVisual (com curvas R/G/B
reais de cada perfil), Desempenho, Áudio, Bateria, Sistema e wake,
Atualizações (CachyOS/Arch/AUR/Flatpak; BIOS/EC somente manual).

MVP atual: leitura de perfis/limites/ventoinhas e edição de curvas de ventoinha
ou escrita de PL1/PL2/temp target ainda não estão expostas na UI (leitura
completa e comandos documentados); a escrita segura entrará no helper depois da
validação noturna. Na página Bateria, o card **Brilho por modo do MUX** mostra
o brilho atual do EC e os dois valores salvos (`igpu`/`dgpu`), com botões ±5%
e "Salvar atual" via `asustuf-helper brightness ...` (estado em
`/var/lib/asustuf-mux/brightness.json`, restaurado por modo no MUX switch).
O resto do escopo (GPU/MUX, GameVisual, áudio, bateria, política, wake,
atualizações) está funcional.

## Atualizações e empacotamento

O Update Center da ASUS foi substituído por `checkupdates`, `paru -Qua` e
`flatpak remote-ls --updates`. BIOS/EC não são atualizados pelo app.

`packaging/PKGBUILD` é um esqueleto experimental para Arch/CachyOS; a via
suportada nesta fase é `./bin/asustuf-build-all` + `./bin/asustuf-control`.
