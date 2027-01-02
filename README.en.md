# asus-tuf-control

[Português (Brasil)](README.md) | **English**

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

> The technical documentation under [`docs/`](docs/README.md) is currently in
> Brazilian Portuguese; see the [bilingual index](docs/README.md) for an
> overview of each document.

## Notice

- Read-only preflight validated on CachyOS (kernel `7.4.0-3-cachyos`,
  `nvidia-open 620.85.02`): **PASS**.
- Live `iGPU → dGPU → iGPU` switch validated on 2026-12-27 (session preserved,
  dark windows ~1.4–1.6 s, brightness preserved); 3 full cycles in the night
  lab with validated KWin/NVIDIA output.
- Still open (see [docs/verificacao-futura.md](docs/verificacao-futura.md)):
  `Xid 31/154` when suspending after MUX cycles (blocked by the suspend guard;
  it is still not safe to suspend after MUX in the same boot),
  transient `Atomic commit failed: EACCESS` on suspend entry with cardwire
  Integrated (software side), WMI fallback and suspend hook validation. The
  `Xid 13` on hotplug was **mitigated and validated**: 20 cycles (40 switches)
  in the same boot with 0 `Xid 13` (see
  `data/linux/stress-20261229-023639-20ciclos.md`).
- A MUX error can leave the screen off until reboot. Read
  [docs/recuperacao.md](docs/recuperacao.md) before testing.
- The live switch path requires explicit opt-in (`ASUSTUF_MUX_OPT_IN=1`) and
  the module is never loaded at boot with `allow_switch=1`.

## Origin (fork)

Fork of [ProgrmerJack/predator-mux](https://github.com/ProgrmerJack/predator-mux)
(MIT), base commit `96b82bd9596d36c2871a5fa82bbef5e10f1464d7`. The ASUS TUF
FX507VV adaptation is on branch `asus-tuf-fx507vv`; the `main` branch keeps the
upstream intact.

## Current status

| Stage | Status |
|---|---|
| ACPI/EDID/WMI/Windows collection | Done; see [docs/indice-evidencias.md](docs/indice-evidencias.md) |
| `asustufmux` module | Builds on `7.4.0-3-cachyos`; ABI `620.85.02`; DKMS in `kernel/` |
| Read-only preflight | **PASS** in `data/linux/preflight-pass-cachyos.log` |
| Live switch (`asustuf-mux-switch`) | Round trip and 3 cycles validated in the lab; per-mode brightness (2 levels) via `asustuf-brightness` from the software repo |
| Reboot WMI fallback (`asustuf-mux-reboot-wmi`) | Script created; not tested on hardware |
| MUX systemd unit | `asustuf-mux-switch@.service` (opt-in, not enabled at boot) |
| Packaging | `packaging/PKGBUILD` (driver: DKMS + scripts + unit); real `makepkg`/`dkms` not yet tested in chroot/VM |

## Requirements

- ASUS TUF FX507VV (or ASUS with the same NvDDS/MUX; adapt/validate);
- Kernel with `asus-armoury` and headers for the running kernel;
- NVIDIA **open kernel modules** driver exporting `nvidia_get_rm_ops`
  (`nvidia-open 620.85.02` here);
- KDE Plasma/KWin on Wayland for the live switch handoff;
- `udevadm`, `pgrep`, `awk`, `od`, `sed`, `basename`, `python3` etc.

## Build and install

```bash
make -C kernel                 # generates kernel/asustufmux.ko + nvidia.symvers
make -C kernel clean
```

`gen-symvers.sh` reads the CRC of `nvidia_get_rm_ops` from the target kernel's
`nvidia.ko` (regenerated on every build by the Makefile). To install the module
via DKMS: see `packaging/PKGBUILD` and `kernel/dkms.conf`. `AUTOINSTALL="yes"`
is the multi-kernel path: DKMS compiles/installs the `.ko` for each kernel, but
**does not load** the module at boot nor authorize a switch; `asustuf-mux-compat`
and the preflight remain mandatory on every attempt. Without DKMS/headers, the
fallback is safe: if the only local `.ko` is from another kernel, compat refuses
(`kernel_mismatch`) without `insmod`. DKMS also does not resolve changes to the
RM struct ABI from NVIDIA (`620.85.02`): that requires reviewing the headers and
updating the module.

The software (`asus-tuf-armoury`) resolves the driver through
`ASUSTUF_DRIVER_ROOT`, `<repo>/driver` (submodule),
`/usr/local/lib/asustuf-control` (package) or `/usr/local/lib/asustuf`.

## Preflight (read-only; always do it before)

```bash
sudo sh bin/asustuf-mux-preflight
sh bin/asustuf-mux-status --sysfs-only
sudo sh bin/asustuf-mux-status --force-diag
```

The preflight first calls `sh bin/asustuf-mux-compat assert` and refuses early
(DMI model FX507VV, kernel, module vermagic and NVIDIA ABI) without loading
anything. Only when compatible does it load `asustufmux` with `allow_switch=0`,
query the RM in read-only mode and unload the module; **it does not switch the
MUX**. To check the gate without root:

```bash
sh bin/asustuf-mux-compat status
sh bin/asustuf-mux-compat status --json
sh bin/asustuf-mux-compat assert
sh bin/asustuf-mux-selftest   # tests without root, uses ASUSTUF_MUX_TEST_* fixtures
```

## Live switch (experimental; explicit opt-in)

> Read [docs/recuperacao.md](docs/recuperacao.md). Have a second TTY/SSH or be
> ready to reboot.

```bash
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch igpu
sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu switch-only
```

The script runs the preflight, **does not impose a switch limit** (the stress
test `bin/asustuf-mux-stress --cycles 20` validated 20 cycles/40 switches in the
same boot with 0 `Xid 13`, KWin preserved and panel always valid), loads the
module with `allow_switch=1`, runs the full RM sequence (or INIT+SWITCH in
`switch-only`), releases the source connector, forces detection on the target
**without triggering udev while disconnected**, triggers a single udev `change`
after `connected` (Xid 13 mitigation) and validates the connector with an RM
rollback on failure. Brightness is preserved **per MUX mode** (two levels
`igpu`/`dgpu`, like on Windows) using `asustuf-brightness` from the software
repo/`PATH`; the log records the raw EC before reapplying.

The hook `/usr/lib/systemd/system-sleep/asustuf-mux-suspend-guard` (script
`bin/asustuf-mux-suspend-guard`) blocks suspend **only** when the panel is on the
dGPU MUX or when there is a fatal `NVRM: Xid`/UVM in the boot dmesg
(`Xid 31/154` mitigation), logging to `/var/log/asustuf-mux/suspend-guard.log`.
The scope was refined on 2026-12-29: after 20 cycles/40 switches returning to
the iGPU, `rtcwake`+`systemctl suspend` (logind, 30 s) passed with no Xid, with
KWin/brightness/panel preserved (evidence in
`data/linux/suspend-after-mux-20261229-024724.md`). The state file
`/run/asustuf-mux/live-switch.state` is kept for telemetry only, without
limiting switches or blocking suspend by itself.

Logs: `/var/log/asus-tuf-mux/switch-*.log` and `preflight-*.log` (or
`ASUSTUF_MUX_LOG_DIR`).

## WMI fallback (ALWAYS requires reboot; separate from the live driver)

```bash
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi dgpu
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi hybrid
sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi igpu
```

`dgpu` = Ultimate (`dgpu_disable=0`, `gpu_mux_mode=0`); `hybrid` =
(`0`,`1`); `igpu` = Integrated/Eco (`1`,`1`). Do not use raw ACPI.

## systemd

`systemd/asustuf-mux-switch@.service` accepts only `igpu`/`dgpu`, runs the
preflight inline (`CHILD=1`) and is not enabled by default:

```bash
sudo install -Dm644 systemd/asustuf-mux-switch@.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl start asustuf-mux-switch@dgpu.service
```

## Structure

- `kernel/`: `asustufmux.c`, `Makefile`, `gen-symvers.sh`, `dkms.conf`.
- `bin/asustuf-mux-*`: `asustuf-mux-compat` (read-only multi-kernel gate),
  preflight, status, live switch, WMI fallback, suspend guard,
  `asustuf-mux-stress` (cycle stress test) and `asustuf-mux-selftest`.
- `systemd/asustuf-mux-switch@.service`: opt-in switch via systemd;
  `systemd/asustuf-mux-suspend-guard`: systemd-sleep hook (Xid 31/154).
- `packaging/`: driver `PKGBUILD` (DKMS), `asus-tuf-control.install`, README.
- `docs/`: [índice bilíngue](docs/README.md), `arquitetura.md`, `validacao.md`,
  `recuperacao.md`, `indice-evidencias.md`, `verificacao-futura.md`.
- `data/linux/`: Linux driver validation logs.
- `reference/`: predator-mux (MIT) and open-gpu-kernel-modules headers (MIT).
- Software, UI, GameVisual, tests and lab: **asus-tuf-armoury**.

## Safety and limits

- No raw ACPI/EC/GPIO/MMIO; mutation only through the NVIDIA RM.
- `allow_switch=0` by default; explicit opt-in in the module, script and unit.
- Read-only multi-kernel gate `asustuf-mux-compat` refuses before any `insmod`
  if DMI is not FX507VV, if the module is from another kernel or missing, or if
  the NVIDIA ABI differs; `force=1` never allows mutation.
- Refusal on ABI mismatch, non-ASUS DMI, invalid/missing EDID, missing NvDDS,
  failed preflight or display without `DYNAMIC`.
- WMI fallback is a separate reboot path; never call `MXDS`/`SGOV`/`DEVS`
  through raw ACPI.
- Suspend on the dGPU MUX and suspend after live MUX cycles are not recommended
  (Xid 31/154 observed); use the software lab in separate boots.

## Credits and license

Base predator-mux (MIT, Copyright (c) 2026 Abduxoliq Ashuraliyev) and NVIDIA
open `620.85.02` headers (MIT) in `reference/`. The original code of this fork is
`Dual MIT/GPL` (see `LICENSE` and headers). Project not affiliated with ASUS or
NVIDIA; does not distribute proprietary ROMs/ISOs/binaries.
