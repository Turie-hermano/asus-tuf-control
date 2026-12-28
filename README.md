# asus-tuf-control

> **Driver de MUX ao vivo para o ASUS TUF FX507VV.** Este repositório contém o
> módulo de kernel `asustufmux` (RM da NVIDIA open, ABI `620.85.02`), os scripts
> de preflight/status/troca ao vivo/fallback WMI e a documentação do driver.
> O **Armoury recriado / TUF Control** (UI Qt6/QML + Kirigami, daemon Rust,
> helper, GameVisual, áudio, bateria, brilho por modo e testes de software) está
> no repositório separado
> **[asus-tuf-armoury](https://github.com/turiehermano24-tech/asus-tuf-armoury)**,
> que usa este driver como dependência obrigatória (submódulo/`asus-tuf-control`).
> A cópia de software que ainda aparece neste histórico monorepo está migrando
> para o novo repositório; a fonte de verdade do software é `asus-tuf-armoury`.

Adaptação experimental do [predator-mux](reference/predator-mux-main/) para o
**ASUS TUF Gaming F15 FX507VV** (BIOS FX507VV.332, Intel UHD + RTX 4060 Laptop,
painel BOE0B68 / NE156QHM-NY1), usando os controles privilegiados do Resource
Manager (RM) do driver NVIDIA aberto para mover o MUX do painel interno entre a
iGPU e a dGPU **com a sessão viva**.

> **AVISO**
> - O preflight read-only foi validado no CachyOS (kernel `7.4.0-3-cachyos`,
>   `nvidia-open 620.85.02`) e retornou **PASS**.
> - A troca ao vivo **iGPU → dGPU → iGPU foi validada** em 2026-12-27
>   (sessão preservada, janelas escuras de 1,36 s e 1,59 s, brilho 50%).
>   Ainda faltam: ciclos repetidos, teste da reversão em falha e fallback WMI.
> - Este projeto deriva de uma adaptação comunitária validada em um único Acer
>   Predator; o caminho de troca no ASUS é experimental.
> - Um erro de MUX pode deixar a tela apagada até reiniciar. Leia
>   [docs/recuperacao.md](docs/recuperacao.md) antes de testar.
> - O projeto agora inclui a base da central de controle Linux: GameVisual
>   real (LUTs 1D capturadas do Windows aplicadas via ICC/vcgt + KMS pelo KWin),
>   daemon D-Bus em Rust (`asustufd`), helper privilegiado, UI Qt6/QML +
>   Kirigami e laboratório noturno de validação. Veja
>   [docs/software.md](docs/software.md) e
>   [docs/laboratorio-noturno.md](docs/laboratorio-noturno.md).
> - O caminho de troca ao vivo exige opt-in explícito e não é ativado no boot.
> - O projeto não distribui ROMs, ISOs nem arquivos de jogos, e não é afiliado à
>   ASUS nem à NVIDIA.

## Origem (fork)

Fork de [ProgrmerJack/predator-mux](https://github.com/ProgrmerJack/predator-mux)
(MIT), tendo como base o commit
`96b82bd9596d36c2871a5fa82bbef5e10f1464d7`. A adaptação para o ASUS TUF
FX507VV, as travas de segurança, os scripts e a documentação estão na branch
`asus-tuf-fx507vv`; o branch `main` do fork mantém o upstream intacto.

## Estado atual

| Etapa | Situação |
|---|---|
| Coleta ACPI/EDID/WMI/Windows | Feita; ver [docs/indice-evidencias.md](docs/indice-evidencias.md) |
| Módulo `asustufmux` | Compila em `7.4.0-3-cachyos`; ABI `620.85.02` |
| Preflight read-only | **PASS** em `data/linux/preflight-pass-cachyos.log` |
| Troca ao vivo (`asustuf-mux-switch`) | **Ida e volta validadas em 2026-12-27**: `dgpu` (janela escura 1,36 s) e `igpu` (1,59 s), sessão preservada, brilho 50% |
| Fallback WMI com reboot (`asustuf-mux-reboot-wmi`) | Script criado; não testado |
| systemd unit do MUX | Criada; não instalada/testada |
| GameVisual Linux (`bin/asustuf-gamevisual`) | **9/9 modos aplicados no iGPU** via KWin 6.8 ICC/vcgt + KMS `GAMMA_LUT` (1024 entradas, sem shadow buffer); restauração do `kwinoutputconfig.json` confirmada; MUX dGPU a validar no laboratório |
| Áudio (`asustufd` + Easy Effects) | Presets Dolby e microfone listados/carregados via D-Bus; bypass global testado; autoload exibido |
| Daemon/helper/UI | `asustufd` D-Bus e `asustuf-helper` compilados e testados como usuário; UI Qt6/QML+Kirigami carrega e renderiza (offscreen) |
| `cardwire` (eBPF) | 1º run: bloqueio/desbloqueio eBPF e acesso negado OK; D3cold não foi medido corretamente (eBPF bloqueia o sysfs do lab) — corrigido para ler via daemon; novo run mede D3cold real e suspensão com dGPU bloqueada |
| Laboratório noturno (`bin/asustuf-night-lab`) | Revisado após o 1º run: 17 fases, MUX/GameVisual antes do cardwire, delays de ~10 min (9–11 min), validação de saída KWin/NVIDIA com retorno emergencial, 5 suspensões (dGPU MUX desativada por padrão), inibição de tela/brilho, D3cold via daemon, relatório parcial |

Resultado relevante do preflight (`data/linux/preflight-pass-cachyos.log`):

- `acpiId = 0x8000a450`, `NvDDS MXDS/MXDM` verificados no namespace da dGPU;
- `muxDisplayMask = 0x00000800`;
- display `0x00000800`: `eDP=1`, `dfpFlags=0x4208801b [DYNAMIC_MUX_CAPABLE]`,
  `muxStatus=0x00000011` (`state=INTEGRATED_GPU`, `mode=DYNAMIC(switchable)`),
  `EMBEDDED PANEL`, `[in muxDisplayMask]`;
- o módulo selecionou o display `0x00000800`.

Isso confirma que o RM no Linux reconhece o painel como MUX dinâmico. Em
2026-12-27 a ida e a volta foram executadas com sucesso: `INIT_MUX_DATA`,
`RUN_PRE`, `SWITCH_DISP_MUX`, `RUN_POST` na ida retornaram `0x0`; o painel
conectou em `card0-eDP-2`; a volta (`igpu`) também reconectou `card1-eDP-1`
apesar de o RM registrar `0x55` em `SWITCH_DISP_MUX` (estado mudou para
`INTEGRATED_GPU` e o connector subiu). O brilho foi preservado e o KWin manteve
o mesmo PID nos dois sentidos.

## Software Linux (GameVisual, daemon, UI e laboratório noturno)

![TUF Control — Visão geral](docs/img/tuf-control-visao-geral.png)
![TUF Control — GameVisual](docs/img/tuf-control-gamevisual.png)

Depois de clonar/atualizar o repositório, compile tudo sem root:

```bash
./bin/asustuf-build-all     # ferramentas C + asustufd/asustuf-helper + UI Qt6
./bin/asustuf-control       # inicia o daemon de sessão e abre a UI TUF Control
```

GameVisual pela linha de comando (não precisa root):

```bash
./bin/asustuf-gamevisual list
./bin/asustuf-gamevisual apply cinema     # KMS/direct scanout (preferEfficiency)
./bin/asustuf-gamevisual verify
./bin/asustuf-gamevisual revert           # restaura o output original (EDID)
./build/drm-lut                           # lê o GAMMA_LUT atual do CRTC eDP
```

Brilho por modo do MUX (dois níveis, como no Windows; estado em
`/var/lib/asustuf-mux/brightness.json`):

```bash
./bin/asustuf-brightness status
./bin/asustuf-brightness current
sudo ./bin/asustuf-brightness set dgpu 80 --apply   # via helper: asustuf-helper brightness set dgpu 80 --apply
./bin/asustuf-brightness --self-test
```

O `asustuf-mux-switch` usa essa ferramenta para guardar o brilho do modo de
origem e aplicar o último valor salvo do modo de destino; veja
[docs/brilho-por-modo.md](docs/brilho-por-modo.md).

Laboratório noturno (uma noite inteira, com root apenas dentro do script):

```bash
# dependência do sistema que ainda não está instalada (o night-run instala sozinho se faltar)
sudo pacman -S --needed --noconfirm cardwire

# comando único (padrão: 4 h; com os intervalos de ~10 min a bateria de testes cabe em ~4 h)
./bin/asustuf-night-run
# equivalente explícito:
./bin/asustuf-night-run --hours 4
# se quiser as mesmas fases + ~4 h de soak final (checagens a cada 5 min):
./bin/asustuf-night-run --hours 8
```

O laboratório testa, em sessão limpa, MUX ao vivo (até 3 ciclos
iGPU→dGPU→iGPU com validação real de saída no KWin + `nvidia-smi
display_active` e retorno emergencial automático em falha) e GameVisual no
caminho dGPU; os 9 modos GameVisual no iGPU; 5 suspensões/acordar com RTC (2 com
dGPU bloqueada, 3 em Hybrid/iGPU; suspensão no MUX dGPU desativada por padrão
devido a Xid 31/154 no 1º run); depois `cardwire` (bloqueio/desbloqueio, D3cold
medido via daemon, acesso negado) por último; daemon/helper/áudio/política
simulada e saúde contínua. As esperas são de **~10 min** (9–11 min, nunca mais
de 11 min); com `--hours 4` termina em ~4 h, com `--hours 8` o restante é soak
final. Relatório parcial é reescrito a cada fase. Não altera configuração
permanente e restaura tudo no fim. Logs e relatório:
`/var/log/asustuf-lab/latest/report.md`.

No 2º run: MUX 3 ciclos + GameVisual dGPU/iGPU passaram; D3cold nunca foi
atingido com cardwire Integrated a quente (KWin/Xwayland/RDD mantêm a dGPU
aberta em D0 — `lsof` em artifacts); Xid 13 do KWin no hotplug dos ciclos 2/3;
Xid 31/154 em suspensão Hybrid após 2 ciclos de MUX (agora anomalia crítica
reprova o teste de suspensão). Veja
[docs/laboratorio-noturno.md](docs/laboratorio-noturno.md) (inclui o
diagnóstico dos runs 1 e 2) e [docs/software.md](docs/software.md).

> O laboratório **não** testa a transição física AC↔bateria (exige desligar o
> carregador) nem injeta falha artificial no RM do MUX; esses pontos estão
> documentados no relatório.

### Teste de Eco no boot (rápido, sem delays longos)

Para validar o Eco real (cardwire Integrated **antes** do display manager/KWin
→ D3cold no boot), use o teste dedicado:

```bash
./bin/asustuf-eco-boot            # 1) arma (snapshot + drop-ins + cardwire Integrated) e pede reboot
./bin/asustuf-eco-boot --reboot   # igual, reiniciando automaticamente
# depois do login no KDE:
./bin/asustuf-eco-boot            # 2) verifica D3cold/sessão/ordem de boot, restaura e gera relatório
```

Ele não tem as esperas de ~10 min do laboratório noturno, restaura todo o
estado anterior ao final (inclusive em falha) e aceita `--with-suspend` para
incluir um ciclo `rtcwake` de 30 s, `--abort` e `--status`. Relatórios em
`/var/log/asustuf-lab/eco-boot-latest/report.md`. Detalhes e o resultado do 1º
run (D3cold atingido já no boot, `cardwired` antes do display manager) em
[docs/eco-boot.md](docs/eco-boot.md).

### Teste na bateria (após o Eco)

Com o Eco validado, o próximo teste é o real com o carregador desconectado:

```bash
./bin/asustuf-battery-test --reboot   # arma o boot Eco e reinicia (pode já estar na bateria)
# após o login:
./bin/asustuf-battery-test            # aguarda desconectar o carregador, valida e restaura
```

Ele valida fonte em bateria, política Optimized real (`Integrated` + `Quiet`),
consumo por 2 min (padrão; `--minutes`), suspensão RTC de 30 s (padrão;
`--no-suspend` pula) e restaura também o perfil de plataforma. Relatório em
`/var/log/asustuf-lab/battery-test-latest/report.md`; detalhes em
[docs/battery-test.md](docs/battery-test.md).

### Teste final consolidado

```bash
./bin/asustuf-final-test              # padrão = --static (self-tests, sh -n, py_compile, binários, helper)
./bin/asustuf-final-test --status     # lê os últimos relatórios (eco, bateria, laboratório) e alerta falhas antigas
./bin/asustuf-final-test --plan       # roteiro manual das etapas de hardware (A–D)
./bin/asustuf-final-test --all        # --static + --status + --plan
```

O harness não pede root, não reinicia e não toca no hardware; o roteiro cobre
Eco+Bateria, MUX/GameVisual/brilho por modo e encerramento/limpeza. Detalhes em
[docs/final-test.md](docs/final-test.md).

## Requisitos

- ASUS TUF FX507VV (ou outra máquina ASUS com o mesmo NvDDS/MUX; adaptar/validar);
- Kernel com `asus-armoury` e headers do kernel em execução;
- Driver NVIDIA **open kernel modules** exportando `nvidia_get_rm_ops`
  (aqui `nvidia-open 620.85.02`);
- KDE Plasma/KWin em Wayland para a troca ao vivo (o handoff depende do
  comportamento observado no KWin; validado originalmente em KWin 6.7.4, aqui
  o alvo é KWin 6.8.4, ainda não testado ao vivo);
- `udevadm`, `pgrep`, `awk`, `od`, `sed`, `basename` etc. (utilitários básicos).

## Construir

```bash
cd asus-tuf-mux
make -C kernel
```

Gera `kernel/asustufmux.ko` e `kernel/nvidia.symvers`. O `gen-symvers.sh` lê o
CRC de `nvidia_get_rm_ops` do `nvidia.ko` instalado, quando aplicável.

## Preflight (somente leitura; faça sempre antes)

```bash
sudo sh bin/asustuf-mux-preflight
```

O preflight carrega o `asustufmux` com `allow_switch=0`, consulta o RM em modo
somente leitura e descarrega o módulo no final. Ele **não troca o MUX**. Se
retornar `PASS`, os gates de segurança estão satisfeitos.

Resumo sem root, ou consulta de status:

```bash
sh bin/asustuf-mux-status --sysfs-only
sudo sh bin/asustuf-mux-status --force-diag   # diagnóstico read-only com ABI divergente
```

## Troca ao vivo (experimental; opt-in explícito)

> **Não rode sem ler [docs/recuperacao.md](docs/recuperacao.md).**
> Tenha um segundo TTY/SSH ou esteja pronto para reiniciar pelo botão de energia.

```bash
# mover o painel para a NVIDIA (MUX dGPU)
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu

# voltar o painel para a Intel/AMD (MUX iGPU)
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch igpu

# modo alternativo: só INIT + SWITCH, sem RUN_PRE/RUN_POST
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu switch-only
```

O script:

1. recusa sem root, sem `ASUSTUF_MUX_OPT_IN=1` ou sem alvo explícito;
2. roda o preflight e recusa se ele não retornar `PASS`;
3. carrega o módulo com `allow_switch=1` e os IDs EDID reais do conector
   (nunca os IDs de referência do SSDT NvDDS);
4. executa a sequência RM completa por padrão (`full`);
5. libera o connector de origem, troca o MUX, pede detecção no destino e
   dispara `udevadm trigger --action=change` para o KWin reprovar;
6. preserva o percentual de brilho entre os backlights disponíveis
   (neste ASUS atualmente só existe `nvidia_wmi_ec_backlight`);
7. verifica o connector de destino; em falha tenta reverter pelo RM por uma
   sequência completa e orienta recuperação por TTY/reboot.

Logs: `/var/log/asus-tuf-mux/switch-*.log` e `preflight-*.log` (ou
`ASUSTUF_MUX_LOG_DIR`).

## Fallback WMI (SEMPRE exige reboot; separado)

Não é troca ao vivo. Use apenas se quiser a rota firmware/`asus-armoury`:

```bash
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi dgpu
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi hybrid
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi igpu
```

- `dgpu` = Ultimate (`dgpu_disable=0`, `gpu_mux_mode=0`);
- `hybrid` = Hybrid (`dgpu_disable=0`, `gpu_mux_mode=1`);
- `igpu` = Integrated/Eco (`dgpu_disable=1`, `gpu_mux_mode=1`).

O script grava direto no `asus-armoury` e avisa para reiniciar. Não chame
`MXDS`/`SGOV`/`DEVS` por ACPI bruto.

## systemd (opcional; não habilitado por padrão)

Copie o projeto para `/usr/local/lib/asus-tuf-mux`, compile o módulo lá e
instale a unidade:

```bash
sudo mkdir -p /usr/local/lib/asus-tuf-mux
sudo cp -a bin kernel systemd docs README.md /usr/local/lib/asus-tuf-mux/
sudo make -C /usr/local/lib/asus-tuf-mux/kernel
sudo install -Dm644 /usr/local/lib/asus-tuf-mux/systemd/asustuf-mux-switch@.service \
    /etc/systemd/system/asustuf-mux-switch@.service
sudo systemctl daemon-reload
# só quando quiser, com alvo explícito:
sudo systemctl start asustuf-mux-switch@dgpu.service
```

A unidade aceita apenas `igpu` ou `dgpu`, roda o preflight internamente e usa
`CHILD=1` para executar inline (sem detach). Não habilite no boot.

## Estrutura

- `kernel/`: `asustufmux.c`, `Makefile`, `gen-symvers.sh`, `dkms.conf`.
- `bin/asustuf-mux-*`: preflight, status, troca ao vivo experimental e fallback WMI.
- `bin/asustuf-gamevisual`: GameVisual (KWin ICC/vcgt + KMS) em Python.
- `bin/asustuf-build-*`, `bin/asustuf-control`: build local e launcher da UI/daemon.
- `bin/asustuf-night-run`, `bin/asustuf-night-lab`: laboratório noturno e entrada única.
- `bin/asustuf-brightness`: brilho por modo do MUX (dois níveis iGPU/dGPU; usado pelo `asustuf-mux-switch`, helper e daemon).
- `bin/asustuf-final-test`: harness do teste final (`--static`, `--status`, `--plan`, `--all`; sem root).
- `bin/asustuf-eco-boot`: teste rápido de Eco no boot (cardwire Integrated antes do display manager; D3cold/sessão/restauração).
- `bin/asustuf-battery-test`: teste real na bateria (Eco no boot + política Optimized + consumo + suspensão + restauração do perfil).
- `tools/`: `drm-lut.c` (leitura do GAMMA_LUT), `mk-icc.c` (ICC sRGB + vcgt),
  `extract-gamevisual-luts.py` e o coletor Windows.
- `gamevisual/`: `index.json` e `profiles/*.json` (10 perfis 3×256 com SHA-256;
  dados de cor medidos, sem binários/ICMs proprietários).
- `daemon/`: `asustufd` (D-Bus de sessão) e `asustuf-helper` (root), em Rust.
- `ui/`: UI `TUF Control` em Qt6/QML + Kirigami (código próprio).
- `systemd/`, `packaging/`: unidade de usuário e esqueleto de pacote Arch/CachyOS.
- `docs/`: arquitetura do MUX, validação, recuperação, software, laboratório noturno,
  brilho por modo, testes de boot/bateria e teste final
  ([software.md](docs/software.md), [laboratorio-noturno.md](docs/laboratorio-noturno.md),
  [eco-boot.md](docs/eco-boot.md), [battery-test.md](docs/battery-test.md),
  [brilho-por-modo.md](docs/brilho-por-modo.md), [final-test.md](docs/final-test.md)).
- `data/linux/`: logs de validação no Linux (versionados). Ver
  [data/README.md](data/README.md); a coleta bruta Windows/ACPI/registro fica
  local e fora do git por privacidade, tamanho e licenciamento.
- `reference/`: predator-mux (MIT) e headers do open-gpu-kernel-modules
  (MIT); `linux-v6.12-asus-wmi.*` (GPL-2.0-or-later, cópia de referência).
- `tools/collect-windows.ps1`: script de coleta somente leitura no Windows.
  Binários baixados (`iasl/`, `shellcheck/`, `.zip`) ficam fora do git.
- `armoury-crate/`: cópia local somente para estudo da UI proprietária da ASUS;
  **não redistribuir** e não versionar (≈836 MB), ignorada pelo `.gitignore`.

## Segurança e limites

- **Nunca** chame `DEVS(0x90016)`, `DEVS(0x90020)`, `SGOV` nem `MXDS` com
  escrita (`0x01`/`0x11`) por ACPI bruto. A troca usa apenas o RM da NVIDIA.
- **Nunca** use os IDs `09 E5 09 0A` / NE173QH-M-NY3 do SSDT NvDDS; o painel
  real é `0xE509:0x0B68` / NE156QHM-NY1.
- `allow_switch=0` por padrão no módulo; comandos mutantes exigem
  `allow_switch=1`, ABI exata, DMI ASUS, EDID válido e NvDDS verificado.
- O `gpu_mux_mode` do `asus-armoury` é uma rota de firmware que exige reboot;
  não é ao vivo.
- O KWin pode manter a composição na GPU primária de inicialização e copiar
  para o output; a troca ao vivo é para o scanout/jogos em tela cheia, não
  necessariamente para acelerar todo o desktop (ver README do predator-mux).
- A legalidade de engenharia reversa/uso de firmware e software proprietário
  varia; os arquivos da ASUS em `armoury-crate/` são proprietários.

## Créditos e licença

Derivado de [predator-mux](https://github.com/ProgrmerJack/predator-mux)
(`reference/predator-mux-main/`, MIT, Copyright (c) 2026 Abduxoliq Ashuraliyev).
O módulo `kernel/asustufmux.c` é `Dual MIT/GPL`; os scripts, o daemon, o helper
e a UI deste repositório seguem a licença MIT (ver [LICENSE](LICENSE)), salvo
materiais proprietários de terceiros em `data/` e `armoury-crate/` (locais, não
versionados), as LUTs medidas em `gamevisual/profiles/` (dados de cor capturados
nesta máquina, sem binários/ICMs da ASUS) e os arquivos de referência sob suas
próprias licenças (NVIDIA MIT; Linux GPL-2.0-or-later). O `cardwire` é um pacote
externo do repositório CachyOS (GPL-3.0), não redistribuído aqui; lcms2 (MIT),
Qt6/Kirigami (LGPL) e Easy Effects são dependências externas.
