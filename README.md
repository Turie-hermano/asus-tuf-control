# asus-tuf-mux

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
| systemd unit | Criada; não instalada/testada |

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
- `bin/asustuf-mux-preflight`: validação read-only completa (root).
- `bin/asustuf-mux-status`: resumo read-only; com root consulta o RM (opcional).
- `bin/asustuf-mux-switch`: troca ao vivo experimental (opt-in).
- `bin/asustuf-mux-reboot-wmi`: fallback WMI com reboot (opt-in).
- `systemd/asustuf-mux-switch@.service`: unidade oneshot opt-in.
- `docs/`: arquitetura, validação, recuperação e índice de evidências.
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
O módulo `kernel/asustufmux.c` é `Dual MIT/GPL`; os scripts e documentos deste
repositório seguem a licença MIT (ver [LICENSE](LICENSE)), salvo os materiais
proprietários de terceiros em `data/` e `armoury-crate/` (locais, não
versionados) e os arquivos de referência sob suas próprias licenças (NVIDIA
MIT; Linux GPL-2.0-or-later).
