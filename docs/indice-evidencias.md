# Índice de evidências

Mapa das afirmações principais para os arquivos coletados. Caminhos relativos à
raiz do projeto; dados Windows/ASUS coletados em modo somente leitura, salvo a
2ª tentativa autorizada de leitura de RAM via `AsIO3` (sem escritas).

> **Nota sobre o fork público:** os arquivos brutos de `data/` (ACPI, EDID,
> WMI, NVIDIA, registro, sistema e hardware) e `armoury-crate/` são específicos
> da máquina, incluem material proprietário e ficam **apenas na cópia local**
> (fora do git). Neste repositório só são versionados os logs em
> `data/linux/`. As referências abaixo a `data/...` apontam para a coleta local
> descrita em [data/README.md](../data/README.md).

## Hardware e painel

| Afirmação | Evidência |
|---|---|
| Modelo, BIOS, CPU/GPU, SMBIOS | `data/hardware/pnp-acpi-pci.json`, `data/system/smbios.bin`, `data/system/machine.json`, `data/system/dxdiag.txt` |
| iGPU Intel `00:02.0`, dGPU NVIDIA `01:00.0` (10DE:28E0) | `data/hardware/pnp-acpi-pci.json`, `data/system/dxdiag.txt`, `data/nvidia/nvidia-smi-query.csv` |
| Painel real BOE0B68 / NE156QHM-NY1, EDID `0xE509:0x0B68` | `data/edid/BOE0B68_*`, `data/edid/index.json`, `data/linux/preflight-pass-cachyos.log` |
| EDID de referência NvDDS `09 E5 09 0A` (não usar) | `data/acpi/dsl/19_SSDT_NvDDS_NvDDSN20.dsl` |

## ACPI / firmware

| Afirmação | Evidência |
|---|---|
| 22 tabelas ACPI e DSL desmontadas | `data/acpi/*.aml`, `data/acpi/dsl/*.dsl`, `data/acpi/index.json` |
| NvDDS: `_DOD=0x8000A450`, `LCD0._ADR`, `MXDS`, `MXDM`, `MXID`, `MMID PS8461E` | `data/acpi/dsl/19_SSDT_NvDDS_NvDDSN20.dsl` |
| DSDT: `WMNB`, `GGOV/SGOV`, `TPNV` (`TPNB=0x406D4000`, `TPNL=0x3F`, `DPMF` em 0x35, `SDMF` em 0x36), `LPCB.NEDP/IVGA`, `SBRG`, `GPCL` | `data/acpi/dsl/00_DSDT__ASUS__Notebook.dsl` |
| `OptRf2`: criação load-time de `EDP1` ligada a `NEDP` | `data/acpi/dsl/20_SSDT_OptRf2_Opt2Tabl.dsl` |
| WMI: `AsusAtkWmi_WMNB`, `AsusAtkWmiEvent`, `NvWmiBrightness`; 0 eventos passivos | `data/wmi/asus-nv-classes.json`, `data/wmi/asus-wmi-events.json`, `data/wmi/root-wmi-classes.txt` |
| DSTS/GLCD/SFUN/VERS/GDSP (somente leitura) | `data/wmi/asus-wmi-calls.json` |

## NvDDS / DDS / Windows

| Afirmação | Evidência |
|---|---|
| Estado Windows Hybrid: Intel conduz, NVIDIA `display_active=Disabled`; “Mux Support Inactive - Ok” | `data/system/dxdiag.txt`, `data/nvidia/nvidia-smi-query.csv`, `data/nvidia/dds-status.txt` |
| `DPMF=0x04` lido de `0x406D4035`; `SDMF=0x00`; `VEND=0x10DE`, `DEID=0x28E0`, `HYSS=0x18ED1043`; leitura via `AsIO3` 1.04.05 assinado, somente `ASIO_MapMem` leitura | `data/wmi/nvds-read-only-attempt.json` |
| `MXID(0)=0x00010003` via `acpiexec` offline | `data/wmi/nvds-read-only-attempt.json` |
| `MXDS(0)`/`GGOV` não lidos em MMIO; inferência `MXDS=1` e `GET_MUX_STATUS=0x11` | `data/wmi/nvds-read-only-attempt.json` |
| Registro/Drivers NVIDIA (MSHybrid, DDS etc.) | `data/nvidia/*.reg`, `data/nvidia/registry-mux-related.json` |
| Extração Armoury Crate 6.7.6.0 (proprietária, estudo de UI) | `armoury-crate/README.txt`, `armoury-crate/manifest.json` (12 hashes-chave conferidos) |

## Código/referência

| Afirmação | Evidência |
|---|---|
| Headers NVIDIA `620.85.02` (17 arquivos, hashes SHA-256) | `reference/nvidia-headers/620.85.02/`, `_provenance.json` |
| Estruturas de MUX/rm_ops compatíveis entre `610.57.04` e `620.85.02` | `reference/nvidia-headers/610.57.04/` vs `620.85.02/` (`nv-modeset-interface.h`, `nv-gpu-info.h`, `nv-kernel-rmapi-ops.h`, `ctrl0073dfp.h`, `ctrl0073system.h`, `ctrl0073specific.h`) |
| RM cacha MXDM/MXDS e expõe `mode=4` (DYNAMIC) em `GET_MUX_STATUS` no caminho externo | `reference/nvidia-headers/620.85.02/acpi_common.c` (`_acpiCacheMethodData`), `disp_common_ctrl_acpi.c` (`_dispDfpGetExternalMuxStatus`) |
| Base de arquitetura e limitações | `reference/predator-mux-main/` (README, `kernel/nvmuxk.c`, `bin/mux-switch`, etc.; MIT) |
| Comportamento `asus-wmi`/`gpu_mux_mode` (rota reboot) | `reference/linux-v6.12-asus-wmi.c` |

## Linux (CachyOS)

| Afirmação | Evidência |
|---|---|
| Preflight PASS: `acpiId 0x8000a450`, `muxDisplayMask=0x00000800`, eDP `0x00000800` `mode=DYNAMIC(switchable)`, `state=INTEGRATED_GPU`, `allow_switch=0` | `data/linux/preflight-pass-cachyos.log` |
| Módulo compila em `7.4.0-3-cachyos`; ABI `620.85.02`; scripts passam em `sh -n` | `kernel/asustufmux.ko` (artefato local), fontes em `kernel/`, logs de build citados em `docs/validacao.md` |
| Correções: ABI para `620.85.02`, check de `nvidia_get_rm_ops`, parsing de `acpiid` no preflight | `kernel/asustufmux.c`, `bin/asustuf-mux-preflight`, `bin/asustuf-mux-status` |

## Limites desta evidência

- Preflight é read-only; a troca ao vivo, reversão e fallback WMI **não** foram
  testados em hardware.
- A leitura `DPMF=0x04` no Windows não substitui o preflight Linux, que já
  confirmou `mode=DYNAMIC` pelo RM neste estado Hybrid; ainda assim a sequência
  mutante pode falhar em `INIT_MUX_DATA` ou no handoff do KWin.
- O `armoury-crate/` é proprietário da ASUS; não redistribuir. `data/` e
  `reference/` contêm material de terceiros com suas próprias licenças.
