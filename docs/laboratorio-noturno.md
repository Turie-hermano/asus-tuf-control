# Laboratório noturno de validação

Script: `bin/asustuf-night-lab` (orquestrador) e `bin/asustuf-night-run`
(entrada única, instala dependências, compila e inicia como root).

## Comando único

Como usuário normal (não root):

```bash
cd ~/Documentos/asus-tuf-mux
./bin/asustuf-night-run            # padrão 4 h; fases ativas com intervalos de ~10 min
# ou, se quiser soak final até 8 h:
./bin/asustuf-night-run --hours 8
```

O `asustuf-night-run`:

1. instala `cardwire` (e `rust`, se não houver `cargo`) via
   `sudo pacman -S --needed --noconfirm ...` caso faltem;
2. compila ferramentas C, daemon/helper Rust e UI Qt6/QML como o seu usuário;
3. roda `./bin/asustuf-night-lab --self-test`;
4. inicia o laboratório como root com `sudo`. A senha pode ser pedida uma vez
   (ou duas, se o timestamp do sudo expirar).

Dependência do sistema (se preferir instalar antes):

```bash
sudo pacman -S --needed --noconfirm cardwire
```

Para só ver o plano, sem root e sem tocar no hardware:

```bash
./bin/asustuf-night-lab --plan --hours 8
./bin/asustuf-night-lab --plan --hours 4
./bin/asustuf-night-lab --self-test
```

### Duração e delays (atualizado em 2026-12-28)

- O intervalo entre fases agora é **~10 min** (jitter de ±10%, ou seja,
  **9–11 min**, nunca acima de 11 min). O padrão antigo distribuía 8 h e gerou
  intervalos de 18–35 min; isso foi removido.
- Com 17 fases, o tempo ativo estimado (~71 min) + 16 intervalos de ~10 min +
  reserva de limpeza (200 s) dá **~4 h**. O padrão agora é `--hours 4`, que
  fecha o ciclo completo em ~4 h. Com `--hours 8`, o restante (~4 h) é **soak
  final** em Hybrid/iGPU com checagens de saúde a cada 5 min.
- Se `--hours` for curto, as esperas encolhem proporcionalmente para caber no
  prazo (mínimo 20 s). O `--plan` mostra a estimativa exata.
- O relatório (`report.md`/`report.json`) é reescrito **ao final de cada fase**
  e a cada 30 min durante o soak final, então já há um relatório parcial se você
  acordar antes do fim.

## O que é testado (padrão, 17 fases)

A ordem mudou depois do incidente do primeiro run: **MUX e GameVisual primeiro,
cardwire por último**.

1. **Baseline:** selftest root, snapshots, backup do cardwire/KWin, `dmesg`
   baseline por timestamp, inibição de tela do PowerDevil, brilho basal (se
   estiver < 30%, usa piso temporário de 35% e restaura o valor basal no fim).
2. **GameVisual iGPU:** os 9 modos não-default (`racing`, `scenery`, `rtsrpg`,
   `fps`, `cinema`, `vivid`, `eyecare-l1`, `eyecare-l2`, `eyecare-l4`) em três
   janelas espaçadas. Cada aplicação confirma KWin com ICC + origem `ICC`,
   preferência `prefer efficiency` e a LUT programada no `GAMMA_LUT` do CRTC
   (KMS, 1024 entradas, não-identidade); depois restaura EDID/original.
3. **MUX ao vivo (até 3 ciclos iGPU→dGPU→iGPU, antes do cardwire):**
   - Cada ida para dGPU passa por **validação real**: `kscreen-doctor -j` precisa
     listar um output conectado/habilitado e `nvidia-smi display_active` precisa
     ser `Enabled` (até 5 tentativas de 1,5 s). O sysfs `connected` sozinho não
     basta.
   - Se a validação falhar, o laboratório **reverte imediatamente para iGPU**
     (`muxN.retorno_emergencial`), marca o MUX como não funcional e registra
     SKIP nos ciclos seguintes — sem deixar o painel em dGPU durante o soak.
   - Com saída válida: testa 2 modos GameVisual no MUX dGPU (com fallback para
     `preferAccuracy` se `preferEfficiency` não programar KMS na NVIDIA), valida
     a saída de novo após o GameVisual, e deixa o painel em dGPU durante o
     intervalo de ~10 min (com checagem de saúde no meio; se a saída cair, há
     retorno emergencial automático). Depois volta para iGPU e valida a saída.
   - **Suspensão no MUX dGPU está DESATIVADA por padrão.** O primeiro run causou
     `NVRM Xid 31` + `Xid 154` (recuperação = OS Reboot) ao suspender/retomar no
     MUX dGPU; use `--risky-dgpu-suspend` apenas se quiser reproduzir o problema.
4. **Suspensão/wake em Hybrid/iGPU (3 vezes)** e **com dGPU bloqueada pelo
   cardwire (2 vezes)** = **5 suspensões** com `rtcwake -m mem -s 75` (RTC é o
   alarme de segurança). Em cada uma: rc, tempo decorrido, RTC acordou, KWin PID
   preservado, painel antes/depois, brilho, fontes de wake, saída do KWin e
   verificação tardia (~2 min depois).
5. **cardwire (por último, depois de todos os MUX):** 3 ciclos
   bloquear/desbloquear. Verifica `cardwire set integrated`, GPU marcada como
   `blocked`, acesso a `/dev/nvidiactl` e `nvidia-smi` negados para processo
   comum, e o `power_state` real da dGPU **lido pelo daemon do cardwire via
   D-Bus** (`cardwire gpu 1 --power`) — o processo do laboratório é bloqueado
   pelo eBPF e não consegue ler o sysfs da dGPU. Em 2 ciclos, suspende e acorda
   com a dGPU bloqueada e reavalia ~2 min depois. O `lsof` do cardwire é salvo
   para mostrar quem mantém a dGPU aberta (ex.: `kwin_wayland`).
6. **Daemon/helper:** `helper selftest` como root (inclui DSDT em execução,
   ABI, cardwire, perfis, wake), política AC/bateria em modo simulado
   (`--dry-run --simulate-ac 1/0`), daemon `asustufd` no D-Bus de sessão
   (`Ping`, `GetStatus`, `CheckWake`, `ListGameVisualModes`, `GetAudio`,
   `SetAudioBypass` ida/volta, presets `Dolby-Detailed`→`Dolby-Balanced`,
   `ApplyGameVisual`/`RevertGameVisual`).
7. **Saúde contínua:** durante os intervalos e o soak, a cada 5 min: conectores
   eDP, KWin PID, **saída do KWin (`kscreen-doctor -j`)**, se em dGPU também
   `nvidia-smi display_active`, atributos ASUS (`gpu_mux_mode=1`,
   `dgpu_disable=0`, `dgpu_power_state`), `asustufmux` descarregado, hash do
   override DSDT, hook `acpi_override`, `s2idle`, LID0, touchpad, RTC, brilho
   dentro de ±2% do basal de trabalho, e anomalias novas de kernel
   (`NVRM: Xid`, `ACPI Error`, `BUG:`, `Oops:`, `Hardware Error`, AER fatal).

## Tela, brilho e ociosidade

O primeiro run revelou que `org.freedesktop.ScreenSaver.SimulateUserActivity` a
cada 3 min **não** impedia o PowerDevil de dimir/desligar a tela pelo timer de
ociosidade (120 s/300 s): o brilho caiu de 50% para 1% já no primeiro intervalo.
Agora o laboratório:

- mantém uma inibição `ChangeScreenSettings` (tipo 4) no PolicyAgent do
  PowerDevil por um processo Python/D-Bus persistente durante todo o run
  (liberada no cleanup);
- continua chamando `SimulateUserActivity` periodicamente;
- restaura o brilho basal antes de cada GameVisual/checagem e religa o DPMS;
- se o brilho basal for < 30%, usa piso temporário de 35% e restaura o valor
  basal original no cleanup.

## Esperas, jitter e soak

As esperas são de ~10 min (9–11 min) e não dependem mais de preencher 8 h. Se o
prazo (`--hours`) for curto, elas encolhem para caber; se sobrar tempo, o soak
final ocupa o restante. Isso evita os intervalos de 30+ min e mantém o teste com
cadência de ~10 min. O soak final e os intervalos longos existem para pegar
falhas tardias (como o wake que funciona logo após aplicar e falha depois).

## Logs e relatório

Tudo fica em `/var/log/asustuf-lab/<AAAAMM-DD-HHMMSS>/` (symlink
`/var/log/asustuf-lab/latest`):

- `report.md` / `report.json` — relatório legível/JSON, reescrito a cada fase e
  a cada 30 min no soak final;
- `lab.log` — log cronológico;
- `events.jsonl` — eventos estruturados;
- `state.json` — fase atual, heartbeat a cada 10 s, contadores, status
  (`running`, `completed`, `completed_with_failures`, `failed`, `interrupted`);
- `artifacts/` — baseline, `baseline-dmesg.txt`, snapshots do cardwire,
  `dmesg.log` (só linhas novas, por timestamp), resultados numerados,
  `cleanup.json`.

Se o laboratório anterior ainda estiver `running` quando uma nova execução
começar (ex.: reboot forçado), o novo run grava `interrupted.txt` na pasta
antiga e registra no relatório a fase e o último heartbeat (comparando
`boot_id`).

## Segurança, limpeza e recuperação

- Não altera configuração permanente: snapshot de `/etc/cardwire` e
  `/var/lib/cardwire` (restaurados; removidos se não existiam), KWin/GameVisual
  restaurados ao perfil original (EDID/PreferAccuracy), perfil de plataforma
  restaurado se tiver mudado, `asustufmux` descarregado, painel de volta na
  iGPU, `cardwired` parado (ou reativado se já estava ativo antes), daemon
  próprio encerrado, `mode.json` nunca deixado em `integrated/smart`, inibição
  de tela liberada e brilho basal restaurado.
- Nenhum comando ACPI/EC bruto; MUX pelo script validado via
  `systemd-run --scope`; bloqueio pelo cardwire; GameVisual por
  `kscreen-doctor`/KWin.
- `cardwire` nunca é colocado em `integrated` com o painel no MUX dGPU.
- Ctrl+C/SIGTERM interrompem a espera, executam a limpeza e gravam o relatório
  como `interrupted`. SIGHUP é ignorado: pode fechar o terminal; os logs
  continuam em `/var/log/asustuf-lab`.
- Se a tela ficar apagada numa troca de MUX, o `asustuf-mux-switch` já tenta
  reverter pelo RM e o laboratório valida/retorna sozinho (emergência). Se ao
  final não houver conector eDP conectado, grava `REBOOT_REQUIRED`. Por padrão
  **não reinicia**; `--reboot-on-panel-loss` agenda `systemctl reboot` em 10 s
  nesse caso extremo. Se a máquina travar, reinicie pelo botão de energia (o
  boot volta para Hybrid/iGPU).
- `--no-suspend` desabilita os testes de suspensão (não recomendado).

## O que aconteceu no primeiro run (2026-12-28 01:00–05:09)

Log em `/var/log/asustuf-lab/20261228-010044/` (interrompido por reboot
forçado às ~05:09; a limpeza não rodou). Resumo do diagnóstico:

1. **Tela preta + brilho 1%:** o laboratório chamava `SimulateUserActivity`, mas
   o PowerDevil continuou o timer de ociosidade: a tela desligou/dimiu e o
   brilho foi para 1/100 já às 01:05 (todo o resto rodou com brilho 1%). O novo
   run usa inibição real do PolicyAgent + restauração/piso de brilho.
2. **KWin perdeu a GPU NVIDIA durante o cardwire + suspensão:** às 01:27:12,
   com `cardwire` em Integrated e entrando em suspensão, o KWin registrou
   `Atomic commit failed: EACCESS` / `Failed to find a working output layer
   configuration` e os clientes passaram a dizer “There are no outputs”
   (`drmModeListLessees failed: permissão negada`). O `cardwire` esconde os nós
   NVIDIA do KWin, que não está na whitelist do eBPF; depois disso o KWin não
   voltou a enxergar a GPU NVIDIA para a troca de MUX (em uma sessão recém
   iniciada o KWin registra “Atomic Mode Setting on GPU 0/1: true”).
3. **MUX para dGPU sem saída:** no MUX1 (02:52) e MUX2 (05:04), a troca
   mecânica funcionou (janela escura 1,36 s / 1,43 s, KWin PID preservado,
   conectores trocados), mas o KWin ficou sem outputs e `nvidia-smi
   display_active` ficou `Disabled`; os GameVisual no dGPU falharam com “nenhum
   output conectado/habilitado no KWin”. O laboratório antigo não validava a
   saída e deixava o painel em dGPU durante o intervalo de 35 min — daí a tela
   preta ao acordar.
4. **Xid 31/154 no dGPU:** ao suspender/retomar no MUX dGPU (02:57:51), o
   kernel registrou `NVRM: Xid 31 ... MMU Fault` e `Xid 154 GPU recovery action
   changed ... to 0x2 (OS Reboot)` e, na suspensão seguinte, `uvm encountered
   global fatal error 0x60`. A GPU só se recupera com reboot. Por isso a
   suspensão no MUX dGPU está desativada por padrão.
5. **D3cold não foi medido corretamente:** o processo do laboratório lia
   `power_state` direto no sysfs, mas o eBPF do cardwire bloqueia essa leitura
   (retornava vazio) — os três testes de D3cold falharam por medição, não
   necessariamente por hardware. O `lsof` do cardwire mostrou `kwin_wayland`
   (e Xwayland) com `/dev/dri/card0` e `/dev/nvidiactl` abertos. Agora a medida
   é feita pelo daemon (`cardwire gpu ID --power`).
6. **Falso positivo no dmesg:** o ring buffer descartava linhas antigas e o
   índice de linha fazia o script reler o boot, duplicando anomalias (471
   registros, incluindo um ACPI Error de boot e vários `nvidia-modeset`); agora
   o scan usa timestamp monotônico e inicia no baseline.

O que passou no primeiro run (evidência aproveitável): 6 dos 9 modos
GameVisual no iGPU via ICC/vcgt+KMS (racing, scenery, rtsrpg, fps, cinema,
vivid; o slot 3 não chegou a rodar); bloqueio/desbloqueio eBPF do cardwire e
acesso negado à dGPU; as 3 suspensões executadas (blocked_1, dgpu_1 e
hybrid_1) acordaram pelo RTC, preservaram o KWin e os conectores; o KWin
manteve o PID nas trocas; helper/daemon/áudio/política simulada passaram; o
retorno dGPU→iGPU do MUX1 funcionou (janela 1,32 s).

## Resultado do 2º run (2026-12-28 05:34–09:31, 4 h, log `20261228-053440`)

**81 PASS, 6 FAIL, 2 SKIP, limpeza OK.** O relatório completo está em
`/var/log/asustuf-lab/20261228-053440/report.md`.

### Passou

- **MUX ao vivo:** 3 ciclos iGPU→dGPU→iGPU completos. Ida: 1,38 s / 1,35 s /
  1,34 s de janela escura; volta: 1,56 s / 1,58 s / 1,51 s. KWin PID 2155
  preservado, saída validada no KWin (`eDP-2` na ida, `eDP-1` na volta) e
  `nvidia-smi display_active=Enabled` em todos os ciclos; brilho 35%.
- **GameVisual:** 9/9 modos no iGPU e 6 aplicações no MUX dGPU (`cinema`,
  `eyecare-l4`, `fps`, `vivid`, `racing`, `eyecare-l2`) passaram com
  `preferEfficiency` e LUT real no `GAMMA_LUT` do **`nvidia-drm`** (1024
  entradas, não-identidade; blobs 793–797). O fallback `preferShader` não foi
  necessário. Restauração para EDID/PreferAccuracy confirmada (no nvidia-drm o
  `drm-lut` cai no GETGAMMA legado e mostra um padrão 0/65280 que não
  representa a LUT ativa; o blob GAMMA_LUT está 0).
- **Suspensão/wake:** as 5 suspensões acordaram pelo RTC (75 s → ~78 s),
  KWin preservado, painel e brilho mantidos, fontes de wake OK.
- **cardwire:** bloqueio/desbloqueio eBPF, GPU marcada `blocked`, acesso
  negado a `/dev/nvidiactl`/`nvidia-smi` e retorno ao Hybrid passaram nos 3
  ciclos.
- **Daemon/helper/áudio/política simulada e limpeza:** todos PASS; estado final
  restaurado (painel iGPU, GameVisual original, cardwired parado, módulo
  descarregado, atributos ASUS originais, brilho 11% basal, inibição de tela
  liberada).

### Falhas e achados reais

1. **D3cold NÃO foi atingido em nenhum ciclo do cardwire (4 FAIL).**
   `cardwire gpu 1 --power` via daemon mostrou `D0` o tempo todo (184 s / 120 s
   / 60 s / 120 s). O `lsof` do cardwire mostra por que:
   `/dev/nvidiactl`, `/dev/nvidia0`, `/dev/dri/card0`, `/dev/dri/renderD129`
   estavam abertos por `kwin_wayland`, `RDD Process`, `Xwayland`, `systemd`,
   `systemd-logind` e `python` **antes** do bloqueio. O eBPF do cardwire só
   nega novas aberturas; não fecha descritores existentes. Conclusão: em uma
   sessão KDE já iniciada, `cardwire set integrated` sozinho **não** coloca a
   dGPU em D3cold. Para o modo Eco realmente economizar, é preciso iniciar a
   sessão (KWin/Xwayland/apps) já com o cardwire em Integrated (modo persistido
   antes do login/boot) ou usar `dgpu_disable=1` + reboot.
2. **Xid 13 no `kwin_wayland` nos ciclos 2 e 3 (2 FAIL de health).** No
   instante da troca para dGPU, o KWin registra `A graphics reset attributable
   to the current GL context occurred`, `EGL_BAD_CONTEXT`, `Rendering a layer
   failed` e a NVIDIA registra `Xid 13 Graphics Exception: Shader Program
   Header 18 Error` no processo `kwin_wayland`. O KWin recria o contexto, a
   saída e o GameVisual dGPU continuam funcionando (todos os testes funcionais
   passaram depois), mas é um erro real da NVIDIA/KWin. O ciclo 1 não
   apresentou Xid 13.
3. **Xid 31 + Xid 154 em `suspend.hybrid_2` (GRAVE).** Depois de 2 ciclos de
   MUX, a suspensão em Hybrid/iGPU (sem cardwire) sofreu `NVRM Xid 31` (MMU
   Fault, ENGINE CE2_PBDMA0) na entrada da suspensão e `Xid 154` (GPU recovery
   action = OS Reboot). O RTC acordou e o KWin sobreviveu, mas a GPU ficou
   marcada para recuperação por reboot. O teste antigo marcou `PASS` porque só
   olhava rc/RTC/KWin; o laboratório agora considera **anomalia crítica de
   kernel como falha do teste de suspensão** (e `nvGpuOpsReportFatalError`/UVM
   fatal 0x60 como crítico).
4. **UVM fatal 0x60 em `suspend.blocked_1` (consequência do Xid 154).** A
   suspensão seguinte (já com a GPU marcada para reboot) registrou
   `uvm encountered global fatal error 0x60, requiring os reboot to recover`;
   o RTC acordou normalmente. É consequência do Xid 154, não uma falha
   independente.
5. **Aviso `nvidia-drm` no retorno do ciclo 3:** `WARNING ...
   __nv_drm_handle_flip_event`; a saída iGPU/GameVisual não foi perdida.

### Interpretação para o produto

- O **GameVisual no Linux está validado nos dois caminhos** (iGPU e MUX dGPU,
  KMS offload) e o **MUX ao vivo funciona em 3 ciclos** com sessão preservada.
- **Suspender depois de 2+ ciclos de MUX ao vivo é inseguro** neste driver
  (Xid 13 no hotplug → Xid 31/154 na suspensão seguinte). Para o laboratório,
  MUX e suspensão devem ser testados em **boots separados** (ou reiniciar antes
  de suspender). Após este run, reinicie a máquina para limpar o estado de
  recuperação da GPU (Xid 154).
- **cardwire Integrated a quente não dá D3cold** com KWin/Xwayland/RDD já
  rodando. O modo Eco precisa ser aplicado antes do login/boot, ou trocado por
  `dgpu_disable` + reboot; a política precisa ser revista antes de prometer
  D3cold no perfil bateria.
- **Próximo teste:** `bin/asustuf-eco-boot` (ver [eco-boot.md](eco-boot.md))
  arma o `cardwired` em Integrated antes do display manager e reinicia para
  validar D3cold e a sessão no iGPU sem os delays longos, com restauração
  completa ao final. Depois dele vem o teste em bateria (troca AC↔bateria).

## Limitações

- A troca real AC↔bateria não é automatizada; a política é validada em modo
  simulado e os dois ramos de execução (Hybrid/Integrated) são exercitados ao
  vivo.
- A reversão em falha do MUX não é injetada artificialmente (mas a validação
  pós-troca e o retorno emergencial são exercitados se a saída falhar).
- O direct scanout é inferido pela programação da LUT no `GAMMA_LUT` do CRTC
  com `preferEfficiency` (sem shadow buffer no KWin 6.8); não há medição de
  FPS/latência em jogo.
- O efeito do `cardwire integrated` sobre o KWin (perda da GPU NVIDIA após
  suspensão) é uma limitação de integração ainda em investigação; por isso o
  laboratório roda cardwire depois dos ciclos de MUX e documenta o resultado de
  D3cold com e sem KWin segurando a dGPU.
- **No 2º run (2026-12-28):** `cardwire set integrated` a quente **não atingiu
  D3cold** (dGPU permaneceu em D0; `lsof` mostrou `kwin_wayland`, `RDD
  Process`, `Xwayland` etc. com a dGPU aberta antes do bloqueio). Além disso,
  após 2 ciclos de MUX o `suspend.hybrid_2` sofreu **Xid 31/154** (recuperação
  = OS Reboot), e o hotplug dos ciclos 2 e 3 gerou **Xid 13** no
  `kwin_wayland` (recuperado, sem perda de saída). Ver a seção
  “Resultado do 2º run” acima. Para o próximo teste, separe MUX e suspensão em
  boots distintos. O teste dedicado `bin/asustuf-eco-boot` cobre o Eco no boot
  (cardwire antes do display manager) e está documentado em
  [eco-boot.md](eco-boot.md).

## Como interpretar o resultado

- Tudo `PASS` e `cleanup.estado_final` PASS: rotina validada nas condições do
  teste.
- `FAIL` em `cardwire.d3cold_*`: veja `estado_final` e `lsof` no resumo —
  provavelmente a dGPU não chegou a D3cold (ex.: `kwin_wayland` com fd aberto).
- `FAIL` em `gamevisual.dgpu*` com fallback `preferAccuracy` PASS: funciona no
  MUX dGPU via shader/shadow buffer, sem offload KMS.
- `FAIL` em `muxN.go` + `muxN.retorno_emergencial` PASS: a troca mecânica
  ocorreu mas não houve saída válida; o painel foi devolvido à iGPU e os testes
  continuaram.
- `FAIL` em `suspend.*`: veja tempo decorrido, RTC, KWin preservado, saída do
  KWin, fontes de wake e anomalias de kernel.
- `completed_with_failures`: a limpeza foi concluída, mas houve falha em algum
  teste; o relatório lista as falhas no topo.
