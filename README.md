# asus-tuf-control

**Português (Brasil)** | [English](README.en.md)

Projeto pessoal desenvolvido com assistência de IA, validado em hardware próprio.

**Driver de MUX ao vivo para o ASUS TUF Gaming F15 FX507VV** (BIOS
FX507VV.332, Intel UHD + RTX 4060 Laptop, painel BOE0B68 / NE156QHM-NY1).

Este repositório contém o módulo de kernel `asustufmux` (via RM do driver
NVIDIA open, ABI `620.85.02`), os scripts de preflight/status/troca ao
vivo/fallback WMI, a unidade systemd opt-in e a documentação do driver.

> **O software (Armoury recriado / TUF Control) fica em repositório separado:**
> **[asus-tuf-armoury](https://github.com/Turie-hermano/asus-tuf-armoury)**.
> Ele usa este repositório como **driver obrigatório** (submódulo `driver/` ou
> pacote `asus-tuf-control`) e fornece UI Qt6/QML + Kirigami, daemon D-Bus em
> Rust (`asustufd`), helper privilegiado, GameVisual, áudio, bateria/política,
> brilho por modo (`igpu`/`dgpu`), laboratório noturno e testes finais.

## English overview

> Full English documentation: [README.en.md](README.en.md). Technical docs
> under `docs/` have a [bilingual index](docs/README.md).

Personal project developed with AI assistance, validated on my own hardware.

**Live MUX driver for the ASUS TUF Gaming F15 FX507VV** (BIOS FX507VV.332,
Intel UHD + RTX 4060 Laptop, BOE0B68 / NE156QHM-NY1 panel).

This repository contains the `asustufmux` kernel module (via the NVIDIA open
driver RM, ABI `620.85.02`), the live preflight/status/switch/WMI-fallback
scripts, the opt-in systemd unit and the driver documentation.

> **The software (recreated Armoury / TUF Control) lives in a separate
> repository:** **[asus-tuf-armoury](https://github.com/Turie-hermano/asus-tuf-armoury)**.
> It uses this repository as a **required driver** (`driver/` submodule or
> `asus-tuf-control` package) and provides the Qt6/QML + Kirigami UI, Rust
> D-Bus daemon (`asustufd`), privileged helper, GameVisual, audio,
> battery/policy, per-mode brightness (`igpu`/`dgpu`), night lab and final
> tests.

## Aviso

- Preflight read-only validado no CachyOS (kernel `7.4.0-3-cachyos`,
  `nvidia-open 620.85.02`): **PASS**.
- Troca ao vivo `iGPU → dGPU → iGPU` validada em 2026-12-27 (sessão preservada,
  janelas escuras ~1,4–1,6 s, brilho preservado); 3 ciclos completos no
  laboratório noturno com saída KWin/NVIDIA validada.
- Ainda em aberto (ver [docs/verificacao-futura.md](docs/verificacao-futura.md)):
  `Xid 31/154` ao suspender após ciclos de MUX (bloqueado pelo guard de
  suspensão; ainda não é seguro suspender após MUX no mesmo boot),
  `Atomic commit failed: EACCESS` transitório na entrada da suspensão com
  cardwire Integrated (lado software), fallback WMI e validação do hook de
  suspensão. O `Xid 13` em hotplug foi **mitigado e validado**: 20 ciclos
  (40 trocas) no mesmo boot com 0 `Xid 13` (ver `data/linux/stress-20261229-023639-20ciclos.md`).
- Um erro de MUX pode deixar a tela apagada até reiniciar. Leia
  [docs/recuperacao.md](docs/recuperacao.md) antes de testar.
- O caminho de troca ao vivo exige opt-in explícito (`ASUSTUF_MUX_OPT_IN=1`) e
  o módulo nunca é carregado no boot com `allow_switch=1`.

## Origem (fork)

Fork de [ProgrmerJack/predator-mux](https://github.com/ProgrmerJack/predator-mux)
(MIT), base commit `96b82bd9596d36c2871a5fa82bbef5e10f1464d7`. A adaptação para
o ASUS TUF FX507VV está na branch `asus-tuf-fx507vv`; o branch `main` mantém o
upstream intacto.

## Estado atual

| Etapa | Situação |
|---|---|
| Coleta ACPI/EDID/WMI/Windows | Feita; ver [docs/indice-evidencias.md](docs/indice-evidencias.md) |
| Módulo `asustufmux` | Compila em `7.4.0-3-cachyos`; ABI `620.85.02`; DKMS em `kernel/` |
| Preflight read-only | **PASS** em `data/linux/preflight-pass-cachyos.log` |
| Troca ao vivo (`asustuf-mux-switch`) | Validada ida/volta e 3 ciclos no laboratório; brilho por modo (2 níveis) via `asustuf-brightness` do repo de software |
| Fallback WMI com reboot (`asustuf-mux-reboot-wmi`) | Script criado; não testado em hardware |
| systemd unit do MUX | `asustuf-mux-switch@.service` (opt-in, não habilitada no boot) |
| Empacotamento | `packaging/PKGBUILD` (driver: DKMS + scripts + unit); `makepkg`/`dkms` real ainda não testados em chroot/VM |

## Requisitos

- ASUS TUF FX507VV (ou ASUS com o mesmo NvDDS/MUX; adaptar/validar);
- Kernel com `asus-armoury` e headers do kernel em execução;
- Driver NVIDIA **open kernel modules** exportando `nvidia_get_rm_ops`
  (`nvidia-open 620.85.02` aqui);
- KDE Plasma/KWin em Wayland para o handoff da troca ao vivo;
- `udevadm`, `pgrep`, `awk`, `od`, `sed`, `basename`, `python3` etc.

## Construir e instalar

```bash
make -C kernel                 # gera kernel/asustufmux.ko + nvidia.symvers
make -C kernel clean
```

O `gen-symvers.sh` lê o CRC de `nvidia_get_rm_ops` do `nvidia.ko` do kernel
alvo (regerado a cada build pelo Makefile). Para instalar o módulo via DKMS:
veja `packaging/PKGBUILD` e `kernel/dkms.conf`. `AUTOINSTALL="yes"` é o
caminho multi-kernel: o DKMS compila/instala o `.ko` para cada kernel, mas
**não carrega** o módulo no boot nem autoriza troca; `asustuf-mux-compat` e o
preflight continuam obrigatórios a cada tentativa. Sem DKMS/headers, o fallback
é seguro: se o único `.ko` local for de outro kernel, o compat recusa
(`kernel_mismatch`) sem `insmod`. DKMS também não resolve mudança de ABI das
structs RM da NVIDIA (`620.85.02`): isso exige revisar os headers e atualizar o
módulo.

O software (`asus-tuf-armoury`) resolve o driver por `ASUSTUF_DRIVER_ROOT`,
`<repo>/driver` (submódulo), `/usr/local/lib/asustuf-control` (pacote) ou
`/usr/local/lib/asustuf`.

## Preflight (somente leitura; faça sempre antes)

```bash
sudo sh bin/asustuf-mux-preflight
sh bin/asustuf-mux-status --sysfs-only
sudo sh bin/asustuf-mux-status --force-diag
```

O preflight chama primeiro `sh bin/asustuf-mux-compat assert` e recusa cedo
(modelo DMI FX507VV, kernel, vermagic do módulo e ABI NVIDIA) sem carregar
nada. Só se compatível ele carrega o `asustufmux` com `allow_switch=0`,
consulta o RM em modo somente leitura e descarrega o módulo; **não troca o
MUX**. Para ver o gate sem root:

```bash
sh bin/asustuf-mux-compat status
sh bin/asustuf-mux-compat status --json
sh bin/asustuf-mux-compat assert
sh bin/asustuf-mux-selftest   # testes sem root, usa fixtures ASUSTUF_MUX_TEST_*
```

## Troca ao vivo (experimental; opt-in explícito)

> Leia [docs/recuperacao.md](docs/recuperacao.md). Tenha um segundo TTY/SSH ou
> esteja pronto para reiniciar.

```bash
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch igpu
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu switch-only
```

O script roda o preflight, **não impõe limite de trocas** (o teste de estresse
`bin/asustuf-mux-stress --cycles 20` validou 20 ciclos/40 trocas no mesmo boot
com 0 `Xid 13`, KWin preservado e painel sempre válido), carrega o módulo com
`allow_switch=1`, executa a sequência RM
completa (ou INIT+SWITCH no `switch-only`), libera o connector de origem, força
detecção no destino **sem disparar udev enquanto desconectado**, dispara udev
`change` único após `connected` (mitigação `Xid 13`) e valida o connector com
reversão pelo RM em falha. O brilho é preservado **por modo do MUX** (dois
níveis `igpu`/`dgpu`, como no Windows) usando `asustuf-brightness` do repo de
software/`PATH`; o log registra o bruto do EC antes de reaplicar.

O hook `/usr/lib/systemd/system-sleep/asustuf-mux-suspend-guard` (script
`bin/asustuf-mux-suspend-guard`) bloqueia a suspensão **somente** quando o
painel está no MUX dGPU ou quando há `NVRM: Xid`/UVM fatal no dmesg do boot
(mitigação `Xid 31/154`), registrando em
`/var/log/asustuf-mux/suspend-guard.log`. O escopo foi refinado em 2026-12-29:
após 20 ciclos/40 trocas retornando à iGPU, `rtcwake`+`systemctl suspend`
(logind, 30 s) passou sem Xid, com KWin/brilho/painel preservados (evidência em
`data/linux/suspend-after-mux-20261229-024724.md`). O estado
`/run/asustuf-mux/live-switch.state` é mantido só para telemetria, sem limitar
trocas nem bloquear suspensão sozinho.

Logs: `/var/log/asus-tuf-mux/switch-*.log` e `preflight-*.log` (ou
`ASUSTUF_MUX_LOG_DIR`).

## Fallback WMI (SEMPRE exige reboot; separado do driver ao vivo)

```bash
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi dgpu
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi hybrid
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi igpu
```

`dgpu` = Ultimate (`dgpu_disable=0`, `gpu_mux_mode=0`); `hybrid` =
(`0`,`1`); `igpu` = Integrated/Eco (`1`,`1`). Não use ACPI bruto.

## systemd

`systemd/asustuf-mux-switch@.service` aceita apenas `igpu`/`dgpu`, roda o
preflight inline (`CHILD=1`) e não é habilitada por padrão:

```bash
sudo install -Dm644 systemd/asustuf-mux-switch@.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl start asustuf-mux-switch@dgpu.service
```

## Estrutura

- `kernel/`: `asustufmux.c`, `Makefile`, `gen-symvers.sh`, `dkms.conf`.
- `bin/asustuf-mux-*`: `asustuf-mux-compat` (gate read-only multi-kernel),
  preflight, status, troca ao vivo, fallback WMI, guard de suspensão,
  `asustuf-mux-stress` (teste de estresse de ciclos) e `asustuf-mux-selftest`.
- `systemd/asustuf-mux-switch@.service`: troca opt-in via systemd;
  `systemd/asustuf-mux-suspend-guard`: hook systemd-sleep (Xid 31/154).
- `packaging/`: `PKGBUILD` do driver (DKMS), `asus-tuf-control.install`, README.
- `docs/`: `arquitetura.md`, `validacao.md`, `recuperacao.md`,
  `indice-evidencias.md`, `verificacao-futura.md` (índice bilíngue em
  `docs/README.md`).
- `data/linux/`: logs de validação do driver no Linux.
- `reference/`: predator-mux (MIT) e headers do open-gpu-kernel-modules (MIT).
- Software, UI, GameVisual, testes e laboratório: **asus-tuf-armoury**.

## Segurança e limites

- Nada de ACPI/EC/GPIO/MMIO bruto; mutação só pelo RM da NVIDIA.
- `allow_switch=0` por padrão; opt-in explícito no módulo, script e unit.
- Gate multi-kernel `asustuf-mux-compat` somente leitura recusa antes de
  qualquer `insmod` se DMI não for FX507VV, se o módulo for de outro kernel ou
  faltar, ou se a ABI NVIDIA divergir; `force=1` nunca libera mutação.
- Recusa em ABI divergente, DMI não-ASUS, EDID inválido/ausente, NvDDS
  ausente, preflight falho ou display sem `DYNAMIC`.
- Fallback WMI é rota separada com reboot; nunca chamar `MXDS`/`SGOV`/`DEVS`
  por ACPI bruto.
- Suspensão no MUX dGPU e suspensão após ciclos de MUX ao vivo não são
  recomendadas (Xid 31/154 observados); use o laboratório do software em boots
  separados.

## Créditos e licença

Base predator-mux (MIT, Copyright (c) 2026 Abduxoliq Ashuraliyev) e headers
NVIDIA open `620.85.02` (MIT) em `reference/`. O código original deste fork é
`Dual MIT/GPL` (ver `LICENSE` e cabeçalhos). Projeto não afiliado à ASUS nem à
NVIDIA; não distribui ROMs/ISOs/binários proprietários.
