# Validação

## Ambiente

- ASUS TUF Gaming F15 FX507VV_FX507VV, BIOS FX507VV.332, i7-13620H,
  Intel UHD (A7A8), NVIDIA RTX 4060 Laptop (10DE:28E0), 8 GB VRAM.
- CachyOS, kernel `7.4.0-3-cachyos`, Plasma/KWin 6.8.4 em Wayland.
- `nvidia-open 620.85.02` (Dual MIT/GPL), `nvidia_get_rm_ops` exportado.
- Painel interno BOE0B68 / NE156QHM-NY1; EDID real `manfId=0xE509`,
  `productId=0x0B68`.

## Dados coletados no Windows (somente leitura)

> A coleta bruta abaixo fica na cópia local (`data/`), fora do repositório
> público; os logs de validação no Linux em `data/linux/` são versionados.

- 22 tabelas ACPI e DSL em `data/acpi/`; `NvDDS` em
  `data/acpi/dsl/19_SSDT_NvDDS_NvDDSN20.dsl` com `_DOD=0x8000A450`, `LCD0`,
  `MXDS`, `MXDM`, `MXID`.
- `data/wmi/asus-wmi-calls.json`: DSTS(0x90016)=0x00010001 (Optimus),
  DSTS(0x90026)=0xFFFFFFFE, DSTS(0x90020)=0x00010000.
- `data/wmi/asus-nv-classes.json`: 1617 classes em `root\wmi`; relevantes
  `AsusAtkWmi_WMNB`, `AsusAtkWmiEvent`, `NvWmiBrightness`.
- `data/wmi/asus-wmi-events.json`: nenhum evento/assinatura ASUS/NVIDIA
  passivamente observado.
- `data/wmi/nvds-read-only-attempt.json`: 2ª tentativa, autorizada pelo usuário,
  leu RAM física com `AsIO3` 1.04.05 assinado pela ASUS, apenas `ASIO_MapMem`
  leitura. Em `TPNV` (`0x406D4000`):
  - `VEND=0x10DE`, `DEID=0x28E0` (RTX 4060), `HYSS=0x18ED1043`;
  - `DPMF=0x04` (offset 0x35), `SDMF=0x00` (offset 0x36);
  - `MXID(0)=0x00010003` (confirmado com `acpiexec` offline);
  - `MXDS(0)` não lido (depende de MMIO); inferido `1` (INTEGRATED_GPU);
  - `GGOV(0x090C0014)` calculado em `0xFD6A09C0` (MMIO), não lido.
- `data/nvidia/dds-status.txt`: Windows reporta “Mux Support Inactive - Ok”,
  painel na Intel UHD, RTX com `display_active=Disabled`.
- Headers `620.85.02` em `reference/nvidia-headers/620.85.02/` com
  `_provenance.json` (17 arquivos; hashes SHA-256 conferidos 17/17).

## Build e testes estáticos no Linux

- `sh -n` OK nos quatro scripts (`preflight`, `status`, `switch`,
  `reboot-wmi`).
- ABI do módulo atualizada para `620.85.02` após comparação das structs
  principais com `610.57.04`.
- `make -C kernel` compilou sem erros em `7.4.0-3-cachyos`
  (`kernel/asustufmux.ko`, vermagic `7.4.0-3-cachyos`).
- Corrigido bug de `grep` que não reconhecia `nvidia_get_rm_ops` por causa do
  sufixo `[nvidia]` em `/proc/kallsyms`.
- Corrigido o preflight para extrair `acpiid=0x...` da linha de carga quando o
  comando `status` não repete o campo.

## Preflight read-only no Linux: PASS

Saída arquivada em `data/linux/preflight-pass-cachyos.log`. Resumo:

- DMI ASUS; `card1` Intel e `card0` NVIDIA; eDP nas duas (`card1-eDP-1
  connected`, `card0-eDP-2 disconnected`).
- EDID header/checksum OK; `manfId=0xE509 productId=0x0B68`.
- `acpiId` derivado: `0x8000a450` (bit 31); `NvDDS MXDS/MXDM` verificados.
- ABI `620.85.02` == driver; `allow_switch=0`; `nvidia_get_rm_ops` exportado.
- `muxDisplayMask=0x00000800`.
- display `0x00000800`: `eDP=1`, `dfpFlags=0x4208801b`
  `[DYNAMIC_MUX_CAPABLE]`, `muxStatus=0x00000011`
  (`state=INTEGRATED_GPU`, `mode=DYNAMIC(switchable)`), `EMBEDDED PANEL`,
  `[in muxDisplayMask]`.
- display selecionado `0x00000800`.

Conclusão: o RM reconhece o painel como MUX dinâmico neste estado Hybrid.

### Ressalva técnica

No open source `620.85.02`, `GET_MUX_STATUS` usa o caminho ACPI externo
(`_dispDfpGetExternalMuxStatus`) quando `bExternalMuxSupported &&
!bEmbeddedDisplayPort`; para display marcado como eDP embutido há também o
caminho interno do GSP. O preflight mostrou `muxStatus=0x11` e
`dfpFlags=0x4208801b` para o eDP, então o RM reportou DYNAMIC nesse estado, mas
a sequência mutante (`INIT`/`RUN_PRE`/`SWITCH`/`RUN_POST`) ainda não foi
executada.

## Primeiro teste ao vivo (falhou antes do RM — bug do script)

Em 2026-12-27 16:28:51 o usuário executou `asustuf-mux-switch dgpu` pela primeira
vez. A tela ficou preta e o notebook foi reiniciado à força após alguns minutos.
Os logs mostram:

- o módulo carregou com `allow_switch=1`, ABI/EDID/NvDDS ok;
- **não há** nenhuma linha de comando aceito, sequência RM, `INIT_MUX_DATA` ou
  `SWITCH_DISP_MUX` no dmesg — a troca pelo RM nunca foi tentada;
- o log do switch parou em “asustufmux carregado (allow_switch=1)”.

Causa: bug no `bin/asustuf-mux-switch`. As variáveis `FROM_CARD` e `TO_CARD`
não tinham sido atribuídas no bloco de direção; com `set -u`, o shell abortou
logo após escrever `off` no connector de origem, ao tentar usar `$FROM_CARD` no
`udevadm trigger`. O connector ficou forçado em `off` (tela preta), o módulo
ficou carregado e não houve reversão. Não foi falha do RM, do módulo ou do
firmware.

Correções aplicadas: atribuição de `FROM_CARD`/`TO_CARD`; logs granulares em cada
etapa; aborta se o `off` falhar; trap de limpeza em EXIT/INT/TERM/HUP que
restaura `detect` nos connectors, dispara udev, descarrega o módulo e reaplica o
brilho em caso de saída inesperada na janela escura. Log da falha preservado em
`data/linux/switch-20261227-falha-variavel-nao-definida.log`.

Depois do reboot: módulo descarregado, painel de volta na Intel UHD
(`card1-eDP-1 connected`), `gpu_mux_mode=1`, `dgpu_disable=0` (Hybrid). O
próximo teste ao vivo será a primeira tentativa real da sequência RM.

## Troca ao vivo dgpu: PASSOU (2026-12-27 16:41:43)

O segundo teste ao vivo, via escopo systemd, **funcionou**:

- preflight PASS; módulo `allow_switch=1` carregado com IDs reais do painel;
- `SET_ACPI_ID_MAPPING` OK; `INIT_MUX_DATA` OK; `RUN_PRE` OK;
  `SWITCH_DISP_MUX` OK (`muxSwitch=102ms`); `RUN_POST` OK;
- `GET_MUX_STATUS` passou de `0x11` (INTEGRATED_GPU/DYNAMIC) para `0x12`
  (DISCRETE_GPU/DYNAMIC); `GET_CONNECT_STATE` conectado;
- painel: `card1-eDP-1 disconnected` → `card0-eDP-2 connected` com 256 bytes
  de EDID;
- janela escura: **1,36 s**; brilho preservado em 50% no
  `nvidia_wmi_ec_backlight`;
- **KWin PID inalterado (2101)** — sessão preservada; `nvidia-smi` passou a
  mostrar `display_active=Enabled`; módulo descarregado ao final.

Log salvo em `data/linux/switch-20261227-164143-dgpu-sucesso.log`.
O atributo firmware `gpu_mux_mode` continua `1` (Hybrid) porque a troca ao vivo
usa o RM, não a rota WMI; após reboot o painel volta para a iGPU.

## Troca ao vivo igpu (volta): PASSOU (2026-12-27 16:45:19)

O retorno pelo mesmo método (escopo systemd) também **funcionou**:

- preflight PASS com o painel já na dGPU (`muxStatus=0x12`,
  `state=DISCRETE_GPU`);
- `SET_ACPI_ID_MAPPING` OK; `INIT_MUX_DATA` OK; `RUN_PRE` OK;
- `SWITCH_DISP_MUX` (dGPU→iGPU, flags `0x3`) retornou **`0x55`**
  (`NV_ERR_NOT_READY`) e no retry após 500 ms retornou `0x55` de novo; porém o
  estado do MUX mudou para `INTEGRATED_GPU` (`0x11`), `RUN_POST` retornou `0x0`
  e o detector do módulo viu `GET_CONNECT_STATE` do display NVIDIA como não
  conectado (esperado, o painel saiu da dGPU); o connector `card1-eDP-1` subiu
  conectado em seguida;
- janela escura: **1,59 s**; brilho preservado em 50%;
- **KWin PID inalterado (2101)**; `nvidia-smi` voltou a `display_active=Disabled`;
  módulo descarregado.

Log salvo em `data/linux/switch-20261227-164519-igpu-sucesso.log`. O `0x55` em
`SWITCH_DISP_MUX` na volta é registrado pelo RM, mas não impediu a troca real
neste firmware; o script decide pelo resultado do connector, não pelo código de
retorno isolado.

## O que NÃO foi validado

- **Ciclos repetidos**: foi feito apenas um ciclo completo iGPU→dGPU→iGPU;
  repetir várias vezes é o próximo teste de estabilidade (o laboratório noturno
  planeja 3 ciclos com GameVisual no caminho dGPU e suspensão no MUX dGPU).
- **GameVisual no Linux**: 9/9 modos aplicados no iGPU via KWin ICC/vcgt +
  `GAMMA_LUT` KMS (1024 entradas), restauração exata do KWin confirmada; MUX
  dGPU (NVIDIA DRM) e ciclos longos ficam para o laboratório noturno.
- **cardwire**: não instalado/testado neste boot; bloqueio/D3cold/retorno e
  suspensão com dGPU bloqueada são validados pelo laboratório noturno.
- **Daemon/UI**: `asustufd` e `asustuf-helper` testados (status, wake, áudio,
  GameVisual via D-Bus, política simulada); UI carregada/renderizada offscreen.
  Escrita de curvas de ventoinha e PL1/PL2 pela UI ainda não foi implementada.
- **Modo `switch-only`**: não testado.
- **Reversão automática em falha**: existe em código (recarrega o módulo e envia
  a sequência reversa), mas nenhum caminho de falha foi exercitado no hardware.
- **Fallback WMI**: `bin/asustuf-mux-reboot-wmi` não foi executado; a rota
  `asus-armoury` exige reboot e não foi testada aqui.
- **systemd unit**: criada e revisada estaticamente; os testes bem-sucedidos
  usaram `systemd-run --scope`, não a unidade instalada.
- **Backlight:** o percentual de brilho é preservado por modo do MUX (dois
  níveis `igpu`/`dgpu`, como no Windows; `bin/asustuf-brightness`), tanto na
  ida quanto na volta.
- **Sessão/renderização**: a troca de MUX não necessariamente move a composição
  do desktop para a dGPU; jogos em tela cheia no dGPU tendem a ser o caso de
  ganho direto. Não foram feitos benchmarks de FPS/latência.
- **Estado após reboot**: a troca ao vivo usa o RM; o atributo firmware
  `gpu_mux_mode` continua `1` (Hybrid), então um reboot volta o painel para a
  iGPU.

Próximo passo: repetir alguns ciclos `dgpu`/`igpu` (idealmente em SSH/TTY) e
depois testar o fallback WMI em uma janela de reboot, se desejado.


## Teste de estresse do MUX ao vivo — 20 ciclos (2026-12-29 02:36–02:38) — PASSOU

Executado com `sudo python3 bin/asustuf-mux-stress --cycles 20` no boot
`99d1c5cc…`, com a mitigação de udev único após `connected`:

- **20 ciclos completos = 40 trocas** (`dgpu` + `igpu`) no mesmo boot, todas
  `rc=0`;
- painel correto em todas (`card0-eDP-2 connected` no dGPU, `card1-eDP-1
  connected` no iGPU), KWin PID **2060 inalterado** em todas as 40 trocas;
- **0 `NVRM: Xid`** no dmesg (0 Xid 13/31/154), 0 erros críticos;
- duração por troca ~1,35–1,44 s (ida) e ~1,15–1,82 s (volta); brilho por modo
  preservado (igpu=11%, dgpu=11%);
- observação: `nvidia-smi display_active` ocasionalmente apareceu defasado logo
  após a volta (ex.: `Enabled` no iGPU), mas o connector e o KWin estavam
  corretos; não é usado como critério de falha no stress;
- relatório completo em `data/linux/stress-20261229-023639-20ciclos.md` e logs
  em `/var/log/asus-tuf-mux/stress-20261229-023639/`.

Consequência: a trava de quantidade de trocas por boot foi removida do
`asustuf-mux-switch`; permanece apenas o registro de estado para telemetria.

## Suspensão após ciclos de MUX em uso real — 2026-12-29 02:47 — PASSOU

Depois de **42 trocas ao vivo no mesmo boot** (20 ciclos do stress + 1 ciclo
normal via helper), painel de volta na iGPU, AC, perfil `performance`,
`cardwired` ativo Hybrid, KWin PID 2060, Firefox/Comfy abertos:

- `rtcwake -m no -s 30` + `systemctl suspend` (logind): `PM: suspend entry
  (s2idle)` 02:47:24 → `PM: suspend exit` 02:47:57 (~34 s);
- RTC `rtc0` IRQ incrementou (0→1); KWin 2060, painel iGPU, brilho 11%,
  `cardwired`/`asusd`/`nvidia-powerd` preservados;
- **0 `NVRM: Xid`** (nenhum Xid 13/31/154) e 0 UVM fatal no dmesg novo/completo.

Escopo corrigido: o guard de suspensão agora bloqueia somente painel no **MUX
dGPU** ou Xid/UVM fatal no dmesg; o bloqueio anterior por qualquer MUX ao vivo
era amplo demais. Evidência em `data/linux/suspend-after-mux-20261229-024724.md`.
