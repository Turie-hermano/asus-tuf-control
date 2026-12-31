# Empacotamento do driver (`asus-tuf-control`)

Este pacote é o **driver de MUX ao vivo** para o ASUS TUF FX507VV:
- fontes DKMS do módulo `asustufmux` em `/usr/src/asustufmux-0.1.0/` (sem
  `.ko`/`.o`/`nvidia.symvers` gerados);
- scripts de driver em `/usr/local/lib/asustuf-control/bin/`
  (`asustuf-mux-compat`, `asustuf-mux-preflight`, `asustuf-mux-status`,
  `asustuf-mux-switch`, `asustuf-mux-reboot-wmi`, `asustuf-mux-suspend-guard`,
  `asustuf-mux-stress`, `asustuf-mux-selftest`), com wrappers em
  `/usr/local/bin/`;
- unidade opt-in `asustuf-mux-switch@.service`;
- hook systemd-sleep `/usr/lib/systemd/system-sleep/asustuf-mux-suspend-guard`
  (bloqueia suspensão com painel no MUX dGPU ou com Xid/UVM fatal no dmesg —
  Xid 31/154);
- `asustuf-control.install` registra/compila/instala o DKMS no `post_install`.

O software (Armoury recriado / TUF Control: UI, daemon, helper, GameVisual,
áudio, bateria, brilho por modo e testes) fica no repositório separado
**`asus-tuf-armoury`**, cujo pacote declara `depends=('asus-tuf-control')` e
inclui este repositório como submódulo `driver/`. O helper/daemon do software
localiza o driver por `ASUSTUF_DRIVER_ROOT`, `<software>/driver`,
`/usr/local/lib/asustuf-control` ou `/usr/local/lib/asustuf`.

DKMS é o caminho multi-kernel: `AUTOINSTALL="yes"` faz o DKMS compilar e
instalar `asustufmux.ko` para cada kernel novo (usando `$kernelver` e os
headers/NVIDIA daquele kernel), mas **não carrega** o módulo no boot nem
autoriza troca de MUX — ele não entra em modules-load/udev e toda tentativa ao
vivo passa antes por `asustuf-mux-compat`/`asustuf-mux-preflight` e pelo
opt-in explícito. Sem DKMS/headers (ou com o `.ko` local de outro kernel), o
fallback é seguro: o compat recusa (`kernel_mismatch`/`missing_module`), nada é
carregado e o restante do software continua funcionando.

`nvidia.symvers` é regenerado a cada build por `kernel/Makefile`/`gen-symvers.sh`
a partir do `nvidia.ko` do kernel alvo: o CRC de `nvidia_get_rm_ops` é
específico de cada kernel/driver. Isso resolve o vínculo de símbolo, não uma
mudança de layout das structs RM da NVIDIA (ABI `620.85.02` transcrita à mão):
essas structs exigem revisão e o gate de ABI em runtime continua obrigatório.

## Testado / não testado

- Testado: `make -C kernel` no kernel atual (`7.4.0-3-cachyos`), `modinfo`,
  `bash -n`/`sh -n` dos scripts, `makepkg --printsrcinfo` (metadados).
- Não testado: `makepkg` completo, instalação via `pacman`/`dkms` real em
  chroot/VM descartável. Ver também `packaging/README.md` do repositório
  `asus-tuf-armoury` para o lado do software.
