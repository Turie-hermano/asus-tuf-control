# Laboratório noturno de validação

Script: `bin/asustuf-night-lab` (orquestrador) e `bin/asustuf-night-run` (entrada única, instala dependências, compila e inicia como root).

## Comando único

Como usuário normal (não root):

```bash
cd ~/Documentos/asus-tuf-mux
./bin/asustuf-night-run --hours 8
```

O `asustuf-night-run`:

1. instala `cardwire` (e `rust`, se não houver `cargo`) via
   `sudo pacman -S --needed --noconfirm ...` caso faltem;
2. compila ferramentas C, daemon/helper Rust e UI Qt6/QML como o seu usuário;
3. roda `./bin/asustuf-night-lab --self-test` (23 verificações rápidas);
4. inicia o laboratório como root com `sudo`. A senha pode ser pedida uma vez
   (ou duas, se o timestamp do sudo expirar).

Dependência do sistema (se preferir instalar antes):

```bash
sudo pacman -S --needed --noconfirm cardwire
```

O `rustup` local em `~/.cargo` já é usado pelo build; não é necessário instalar
o pacote `rust` do sistema.

Para só ver o plano, sem root e sem tocar no hardware:

```bash
./bin/asustuf-night-lab --plan --hours 8
./bin/asustuf-night-lab --self-test
```

## O que é testado (8 h por padrão)

- **GameVisual (iGPU):** os 9 modos não-default (`racing`, `scenery`, `rtsrpg`,
  `fps`, `cinema`, `vivid`, `eyecare-l1`, `eyecare-l2`, `eyecare-l4`), em três
  janelas espaçadas. Cada aplicação confirma KWin com ICC + origem `ICC`,
  preferência `prefer efficiency` e a LUT programada no `GAMMA_LUT` do CRTC
  (KMS, 1024 entradas, não-identidade); depois restaura EDID/original.
- **MUX ao vivo:** 3 ciclos completos iGPU→dGPU→iGPU. Em cada ida: verifica
  painel em `card0-eDP-2`, KWin PID preservado, janela escura, brilho; testa 2
  modos GameVisual no MUX dGPU (com fallback para `preferAccuracy` se o KMS não
  programar LUT na NVIDIA); em 2 ciclos suspende e acorda ainda no MUX dGPU;
  deixa o painel na dGPU durante o intervalo longo (soak) antes de voltar.
- **cardwire:** 3 ciclos de bloqueio/desbloqueio. Verifica `cardwire set
  integrated`, GPU marcada como `blocked`, acesso a `/dev/nvidiactl` e
  `nvidia-smi` negados para processo comum, e que a dGPU atinge `D3cold`
  (amostragem de `power_state`/`runtime_status`). Em 2 ciclos, suspende e acorda
  com a dGPU bloqueada e reavalia ~2 min depois se ela continua bloqueada,
  `D3cold` e com o painel correto.
- **Suspensão/wake (7 no total):** 2 com dGPU bloqueada, 2 no MUX dGPU, 3 em
  Hybrid/iGPU. Usa `rtcwake -m mem -s 75` (o RTC é o alarme de segurança; a
  máquina acorda sozinha). Em cada um: rc, tempo decorrido, RTC acordou, KWin
  PID preservado, painel antes/depois, brilho, fontes de wake e, ~2 min depois,
  uma verificação tardia. A última fase (Hybrid/iGPU) emenda em soak final longo
  com checagens periódicas.
- **Daemon/helper:** `helper selftest` como root (inclui DSDT em execução,
  ABI, cardwire, perfis, wake), política AC/bateria em modo simulado
  (`--dry-run --simulate-ac 1/0`), daemon `asustufd` no D-Bus de sessão
  (`Ping`, `GetStatus`, `CheckWake`, `ListGameVisualModes`, `GetAudio`,
  `SetAudioBypass` ida/volta, presets `Dolby-Detailed`→`Dolby-Balanced`,
  `ApplyGameVisual`/`RevertGameVisual`).
- **Saúde contínua:** a cada 5 min durante os intervalos, verifica conectores
  eDP, KWin PID, atributos ASUS (`gpu_mux_mode=1`, `dgpu_disable=0`,
  `dgpu_power_state`), `asustufmux` descarregado, hash do override DSDT, hook
  `acpi_override`, `s2idle`, LID0, touchpad, RTC e brilho não-zero, além de
  varrer novos erros críticos de kernel (`NVRM: Xid`, `ACPI Error`, `BUG:`,
  `Oops:`, `Hardware Error`, AER fatal).
- **Ociosidade:** o laboratório simula atividade do usuário a cada ~3 min
  (`org.freedesktop.ScreenSaver.SimulateUserActivity`) e força `--dpms on`
  antes de GameVisual, para que o timer de 300 s do PowerDevil não desligue a
  tela/bloqueie a sessão no meio de um teste.

## Esperas e jitter

As esperas entre fases são calculadas para preencher `--hours` (menos o tempo
ativo estimado e 200 s de reserva para limpeza), com jitter de ±12% nos pesos.
No plano de 8 h, as esperas ficam entre ~15 min e ~38 min, e a última fase
emenda num soak final de ~30–40 min. Se uma fase demorar mais que o estimado, as
esperas seguintes encolhem automaticamente; o soak final fecha o prazo. Isso
evita rajadas de testes e dá tempo para falhas tardias aparecerem (como o
problema de wake que funcionava logo depois de aplicar e falhava mais tarde).

## Logs e relatório

Tudo fica em `/var/log/asustuf-lab/<AAAAMM-DD-HHMMSS>/` (symlink
`/var/log/asustuf-lab/latest`):

- `report.md` — relatório legível com resumo executivo, tabelas de MUX,
  suspensão/wake, cardwire, GameVisual, daemon, saúde, anomalias de kernel,
  limpeza e limitações;
- `report.json` — mesmo conteúdo em JSON (para análise);
- `lab.log` — log cronológico de tudo;
- `events.jsonl` — eventos estruturados;
- `state.json` — fase atual, heartbeat a cada 10 s, contadores e status
  (`running`, `completed`, `completed_with_failures`, `failed`, `interrupted`);
- `artifacts/` — baseline, snapshots do cardwire, `dmesg.log`, resultados
  numerados, `cleanup.json`.

Se o notebook for reiniciado à força e uma nova execução for iniciada, o
laboratório detecta o `state.json` anterior ainda em `running`, grava
`interrupted.txt` na pasta antiga e registra no relatório novo a fase e o último
heartbeat (comparando o `boot_id`).

## Segurança, limpeza e recuperação

- Não altera configuração permanente: snapshot de `/etc/cardwire` e
  `/var/lib/cardwire` (restaurados; removidos se não existiam), KWin/GameVisual
  restaurados ao perfil original (EDID/PreferAccuracy), perfil de plataforma
  restaurado se tiver mudado, `asustufmux` descarregado, painel de volta na
  iGPU, `cardwired` parado (ou reativado se já estava ativo antes), daemon
  próprio encerrado e `mode.json` nunca deixado em `integrated/smart`.
- Nenhum comando ACPI/EC bruto; a troca do MUX usa o script já validado
  (`asustuf-mux-switch` via `systemd-run --scope`), o bloqueio usa o cardwire e
  o GameVisual usa `kscreen-doctor`/KWin.
- `cardwire` nunca é colocado em `integrated` com o painel no MUX dGPU (trava no
  helper e no laboratório).
- Ctrl+C/SIGTERM interrompem a espera, executam a limpeza e gravam o relatório
  como `interrupted`. SIGHUP é ignorado: pode fechar o terminal depois de
  iniciar que o laboratório continua gravando em `/var/log/asustuf-lab` (o
  `report.md` aparece ao final; acompanhe por `tail -f` se quiser).
- Se a tela ficar apagada numa troca de MUX, o próprio `asustuf-mux-switch` já
  tenta reverter pelo RM. Se ao final não houver conector eDP conectado, o
  laboratório grava `REBOOT_REQUIRED` e logs claros. Por padrão **não reinicia**
  sozinho; existe `--reboot-on-panel-loss` para agendar `systemctl reboot` em
  10 s nesse caso extremo. Se a máquina travar, reinicie pelo botão de energia
  (o boot volta para Hybrid/iGPU).
- `--no-suspend` desabilita os testes de suspensão (não recomendado; os testes
  de wake ficam SKIP).
- O script não instala serviço nem ativa `cardwired` no boot; apenas usa
  `systemctl start/stop` durante o teste.

## Limitações

- A troca real AC↔bateria não é automatizada (exigiria desligar o carregador);
  a política é validada em modo simulado e os dois ramos de execução
  (Hybrid/Integrated) são exercitados ao vivo.
- A reversão em falha do MUX não é injetada artificialmente.
- O direct scanout é inferido pela programação da LUT no `GAMMA_LUT` do CRTC
  com `preferEfficiency` (sem shadow buffer no KWin 6.8); não há medição de
  FPS/latência em jogo.

## Como interpretar o resultado

- Tudo `PASS` e `cleanup.estado_final` PASS: rotina validada nas condições do
  teste. Ainda vale repetir em outra noite e testar AC↔bateria manualmente.
- `FAIL` em `cardwire.d3cold_*`: a dGPU não chegou a D3cold; veja
  `artifacts/cardwire-*-blocked-status.json` e `dmesg.log` (processos usando a
  GPU, runtime PM, etc.).
- `FAIL` em `gamevisual.dgpu*` com fallback `preferAccuracy` PASS: funciona no
  MUX dGPU via shader/shadow buffer, sem offload KMS (perde o direct scanout).
- `FAIL` em `suspend.*`: veja tempo decorrido, RTC, KWin preservado, fontes de
  wake e anomalias de kernel; se a máquina não acordou com o RTC, o relatório
  terá a última fase/heartbeat antes do sono.
- `completed_with_failures`: a limpeza foi concluída, mas houve falha em algum
  teste; o relatório lista as falhas no topo.
