# Arquitetura

## Visão geral

O `asustuf-mux` é uma adaptação do `predator-mux` (MIT) para o ASUS TUF Gaming
F15 FX507VV. O objetivo é mover o MUX do painel interno (eDP) entre a GPU
integrada Intel e a GPU dedicada NVIDIA **sem reiniciar a sessão**, usando os
controles privilegiados do Resource Manager (RM) da NVIDIA via módulo de kernel
e o re-probe do KWin via udev.

O Linux não tem uma API DRM/KMS de dynamic mux switching suportada. A solução
segue o caminho do predator-mux:

1. um módulo out-of-tree (`asustufmux`) obtém a tabela de operações do RM pelo
   símbolo exportado `nvidia_get_rm_ops()` dos módulos open da NVIDIA;
2. emite os controles `KERNEL_PRIVILEGED` de MUX:
   `INIT_MUX_DATA`, `RUN_PRE_DISP_MUX_OPERATIONS`, `SWITCH_DISP_MUX`,
   `RUN_POST_DISP_MUX_OPERATIONS`, `GET_DISP_MUX_STATUS`, entre outros;
3. o script libera o connector no GPU de origem, aciona o RM, força detecção do
   connector no GPU de destino e dispara udev `change` para o KWin reprovar o
   output;
4. o brilho é preservado **por modo do MUX** (`igpu`/`dgpu`), com dois níveis
   salvos em `/var/lib/asustuf-mux/brightness.json` (como no Windows).

## Componentes

### `kernel/asustufmux.c`

- `/proc/asustufmux` (modo 0200, somente root) aceita:
  - `status` — somente leitura, sempre permitido;
  - `dgpu`, `igpu` — sequência RM completa;
  - `sw-dgpu`, `sw-igpu` — somente INIT + SWITCH (experimental).
- ABI transcrita dos headers `620.85.02` do `open-gpu-kernel-modules`; o
  módulo exige que `ops.version_string` seja exatamente `620.85.02`.
- `force=1` permite carregar em driver divergente apenas para diagnóstico
  somente leitura; comandos mutantes continuam bloqueados.
- Travas de mutação (`mutation_block_reason()`):
  - `allow_switch=1` (padrão 0 = read-only);
  - `abi_exact` (versão do driver == `620.85.02`);
  - DMI ASUS (system ou board vendor começa com ASUS);
  - `manfid` e `productid` válidos fornecidos no carregamento;
  - `nvds_ok`: filho ACPI do painel precisa ter `MXDS` e `MXDM` no namespace
    da dGPU.
- Deriva o `acpiId` do `_DOD` da dGPU (`0x8000A450` no FX507VV) e confirma o
  filho `LCD0` com `MXDS`/`MXDM`.
- Seleciona apenas display com `DFP_FLAG_EMBEDDED_DP` (bit 15), que responda
  `GET_MUX_STATUS` e esteja em `muxDisplayMask` quando
  `QUERY_DISPLAY_IDS_WITH_MUX` suporta.
- `do_init()` envia `SET_ACPI_ID_MAPPING` + `INIT_MUX_DATA` com os IDs reais do
  painel; IDs ausentes ou fora de faixa são recusados.

### `bin/asustuf-mux-compat`

Gate read-only, sem root/rede, chamado no início do preflight e antes de
qualquer `insmod` no `asustuf-mux-switch`:

- exige DMI ASUS **e** modelo contendo `FX507VV` (trava de validação; os
  demais valores — EDID, `_DOD`/`_ADR`, GPUs/conectores — continuam descobertos
  em runtime, sem hardcode);
- prefere o módulo instalado para o kernel atual via
  `modinfo -k <release> -n asustufmux`; senão usa `kernel/asustufmux.ko`;
- compara `vermagic` com o kernel, `ASUSTUFMUX_ABI_VERSION` com
  `/proc/driver/nvidia/version` e verifica `/proc/asustufmux`/módulo carregado;
- `model_supported` (true só para ASUS FX507VV) e `display_mux_detected`
  (eDP físico nas duas GPUs, independente do modelo); `available` só é true
  com modelo validado + mux físico detectado + kernel/vermagic + ABI NVIDIA OK;
- estados: `ready`, `loaded`, `unsupported_model`, `missing_module`,
  `kernel_mismatch`, `nvidia_abi_mismatch`, `no_display_mux`, `proc_missing`;
- `status`, `status --json` (JSON válido sem jq) e `assert` (rc=1 com motivo);
  `force=1` não é aceito. Suporta fixtures `ASUSTUF_MUX_TEST_*` sem root
  (inclusive `ASUSTUF_MUX_TEST_DRM_ROOT` para eDP nas duas GPUs).

### `bin/asustuf-mux-preflight`

Executado como root, somente leitura:

- chama `asustuf-mux-compat assert` **antes** de carregar módulo ou avaliar
  ACPI; incompatibilidade recusa cedo sem efeitos colaterais;
- valida DMI ASUS, GPUs, eDP nas duas GPUs, EDID real, IDs ACPI;
- verifica driver `nvidia`, `nvidia_modeset`, exportação de `nvidia_get_rm_ops`
  e igualdade de ABI;
- carrega o módulo com `allow_switch=0` (nunca `1`), pede `status` e descarrega;
- exige `muxDisplayMask != 0`, display eDP com `mode=DYNAMIC(switchable)` e
  display selecionado; se algo falhar, retorna `RECUSA` (exit 1) e manda não
  trocar.
- O `acpiId` derivado é lido da linha de carga (`acpiid=0x...`) quando o
  comando `status` não o repete.

### `bin/asustuf-mux-status`

Resumo sem root (`--sysfs-only`) e consulta RM opcional com root. Não troca o
MUX; carrega o módulo somente sem `allow_switch`.

### `bin/asustuf-mux-switch`

- Uso: `sudo ASUSTUF_MUX_OPT_IN=1 sh bin/asustuf-mux-switch dgpu|igpu [full|switch-only]`.
- Exige alvo explícito e a variável `ASUSTUF_MUX_OPT_IN=1`.
- No processo pai roda o preflight; só destaca o trabalhador se `PASS`.
  `load_asustufmux` também roda `asustuf-mux-compat assert` antes de qualquer
  `insmod`/`modprobe` e nunca usa `force=1`; em falha o caminho aborta sem
  fallback inseguro.
- **Sem limite de trocas:** não há trava de quantidade de ciclos por boot. O
  teste de estresse `bin/asustuf-mux-stress --cycles 20` validou **20 ciclos
  (40 trocas)** no mesmo boot com **0 `Xid 13`**, KWin preservado e painel
  válido em todas as trocas (mitigação de udev único após `connected`; ver
  `data/linux/stress-20261229-023639-20ciclos.md`). `/run/asustuf-mux/live-switch.state`
  continua sendo gravado (`boot_id`, `count`, alvo) apenas para telemetria; não
  bloqueia trocas nem suspensão por si só (ver guard de suspensão abaixo).
- Descobre cards/connectors por vendor PCI; lê o EDID real do conector; recusa
  os IDs de referência NvDDS.
- `bin/asustuf-mux-switch` guarda o brilho atual no modo de origem (`igpu` ou
  `dgpu`) e aplica o último brilho salvo do modo de destino usando
  `bin/asustuf-brightness` (dois níveis por modo, como no Windows). O valor
  bruto lido do EC logo após a troca, antes de reaplicar, fica no log para
  diagnosticar se o firmware já restaura o estado de cada modo. Estado em
  `/var/lib/asustuf-mux/brightness.json`.
- Carrega o módulo com `allow_switch=1` e os IDs do painel; libera o connector
  de origem, aciona o RM e pede detecção no destino. **Mitigação Xid 13:** o
  udev `change` do destino só é disparado **uma vez após o connector ficar
  `connected`** (antes era disparado a cada tentativa, inclusive desconectado).
- Verifica se o connector de destino conectou; em falha tenta reversão pelo RM
  (sequência completa) e, se o painel continuar apagado, registra instruções de
  TTY/reboot em vez de tentar ACPI/EC bruto ou reiniciar o compositor de forma
  especulativa.
- `bin/asustuf-mux-stress --cycles N`: executa N ciclos completos (ida+volta)
  em sequência, registra dmesg (Xid 13/31/154/fatal), PID do KWin, painel e
  `nvidia-smi display_active` por troca; aborta e tenta voltar à iGPU em falha.
- Logs em `/var/log/asus-tuf-mux/` e `data/linux/` (evidências dos runs).

### `bin/asustuf-mux-suspend-guard` + hook systemd-sleep

- Instalado em `/usr/lib/systemd/system-sleep/asustuf-mux-suspend-guard`
  (wrapper que chama o script em `bin/`).
- No `pre`, recusa a suspensão (`exit 1`) somente se:
  1. o painel interno está conectado na dGPU (`vendor 0x10de` — cenário do 1º
     run noturno com Xid 31/154); ou
  2. há `NVRM: Xid`/`nvGpuOpsReportFatalError`/UVM fatal no dmesg do boot
     (cenário do 2º run noturno, que teve Xid 13 antes do Xid 31/154).
- `/run/asustuf-mux/live-switch.state` é registrado no log como telemetria, mas
  **não bloqueia sozinho**: teste de escopo em 2026-12-29 após 20 ciclos/40
  trocas retornando à iGPU + suspensão logind/RTC 30 s passou sem Xid, com KWin
  e painel preservados (`data/linux/suspend-after-mux-20261229-024724.md`).
  `/run` é limpo no reboot; `post` apenas registra.
- Log em `/var/log/asus-tuf-mux/suspend-guard.log`.

### `bin/asustuf-mux-reboot-wmi`

Rota separada, opt-in (`ASUSTUF_MUX_WMI_OPT_IN=1`), que escreve nos atributos do
`asus-armoury`:

| Alvo | `dgpu_disable` | `gpu_mux_mode` | Resultado |
|---|---|---|---|
| `dgpu` | 0 | 0 | Ultimate (painel na dGPU) |
| `hybrid` | 0 | 1 | Hybrid (iGPU conduz) |
| `igpu` | 1 | 1 | Integrated/Eco (dGPU desligada) |

Sempre exige reboot; não preserva sessão. Evita reescrever valor já igual para
não provocar erro `EIO` de escrita no-op.

### `systemd/asustuf-mux-switch@.service`

Unidade oneshot opt-in, aceita apenas `igpu|dgpu`, procura o script em
`/usr/lib/asus-tuf-mux/bin`, `/usr/local/lib/asus-tuf-mux/bin`,
`/usr/local/lib/asustuf/bin` (layout do pacote) ou `/opt/asus-tuf-mux/bin`,
mantém a superfície estreita (somente `igpu`/`dgpu`) com preflight/compat como
barreira antes de qualquer `insmod`, usa `CHILD=1` para execução inline (sem
detach) e define `TimeoutStartSec=300`. Não é habilitada no boot. O serviço de sessão
`systemd/asustufd.service` (instalado em `/usr/lib/systemd/user/`) executa o
daemon com `--root /usr/local/lib/asustuf`.

### Empacotamento Arch/CachyOS (`packaging/`)

- `packaging/PKGBUILD` compila com `bin/asustuf-build-all` e instala a árvore
  de runtime em `/usr/local/lib/asustuf/`, o desktop file em
  `/usr/share/applications/`, a unidade de sistema em
  `/usr/lib/systemd/system/` e a unidade de usuário em
  `/usr/lib/systemd/user/`.
- O módulo vai por **DKMS**: as fontes (`asustufmux.c`, `Makefile`,
  `dkms.conf`, `gen-symvers.sh`) ficam em `/usr/src/asustufmux-0.1.0/`, sem
  `.ko`/`.o`/`nvidia.symvers`; `packaging/asus-tuf-control.install` registra,
  compila e instala com `dkms add/build/install` para cada kernel (usando
  `${1%-*}` porque o pacman passa `pkgver-pkgrel`). `dkms.conf` usa
  `PACKAGE_NAME="asustufmux"` e `AUTOINSTALL="yes"`: o DKMS compila/instala o
  `.ko` para cada kernel novo (caminho multi-kernel), mas **não carrega** o
  módulo no boot nem autoriza troca. A compatibilidade é barrada em runtime por
  `asustuf-mux-compat`/preflight e pela trava de ABI/modelo do módulo. Sem
  DKMS/headers, o fallback seguro é recusar (`kernel_mismatch`/`missing_module`)
  sem `insmod`. O `Makefile` regenera `nvidia.symvers` a cada build a partir do
  `nvidia.ko` do kernel alvo (CRC de `nvidia_get_rm_ops` é por kernel/driver);
  DKMS não resolve mudança de ABI das structs RM da NVIDIA.
- Em `/usr/local/bin/` os scripts Python viram symlinks (resolvem
  `__file__`); os scripts shell que calculam a raiz por `$0` viram wrappers
  `exec /usr/local/lib/asustuf/<script> "$@"`, para não apontar a raiz para
  `/usr/local`. Os comandos `asustuf-mux-*` preferem um `.ko` no checkout e
  caem para `modprobe asustufmux` (caminho usado no pacote DKMS).
- `packaging/README.md` documenta o layout, as dependências e o que ainda não
  foi testado (em particular, `makepkg` não foi executado nesta máquina).

## Decisões de segurança

- Nada de ACPI/EC/GPIO/MMIO bruto; toda ação de MUX vai pelo RM da NVIDIA.
- `allow_switch=0` por padrão; mutação só com opt-in explícito de script e do
  módulo.
- Recusa em ABI divergente, DMI não-ASUS, EDID ausente/errado, NvDDS ausente,
  preflight com falha ou display sem `DYNAMIC`.
- Sem fallback especulativo de ACPI; recuperação documentada em
  `docs/recuperacao.md`.
- Backlight tratado por percentual e descoberto dinamicamente; a troca ao vivo
  mantém dois brilhos (um por modo do MUX), reproduzindo o comportamento do
  Windows (`bin/asustuf-brightness`, estado em `/var/lib/asustuf-mux/brightness.json`).
