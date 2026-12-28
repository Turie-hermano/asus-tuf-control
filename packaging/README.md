# Empacotamento Arch/CachyOS (`packaging/`)

`packaging/PKGBUILD` é um esqueleto experimental do pacote `asus-tuf-control`
para CachyOS/Arch. Ele reúne o software (UI, daemon, helper, scripts) e as
fontes DKMS do módulo `asustufmux`.

## O que o pacote instala

| Caminho | Conteúdo |
|---|---|
| `/usr/local/lib/asustuf/` | árvore de runtime (`bin/`, `gamevisual/`, `tools/`, `docs/`, `ui/qml/`, `build/` C, `daemon/target/release/` Rust, `kernel/` só fontes) |
| `/usr/src/asustufmux-0.1.0/` | fontes DKMS: `asustufmux.c`, `Makefile`, `dkms.conf`, `gen-symvers.sh` (sem `.ko`, `.o` ou `nvidia.symvers`) |
| `/usr/local/bin/` | atalhos dos comandos (`asustuf-control`, `asustuf-gamevisual`, `asustuf-brightness`, `asustuf-battery-test`, `asustuf-eco-boot`, `asustuf-mux-preflight`, `asustuf-mux-status`, `asustuf-mux-switch`, `asustuf-mux-reboot-wmi`, `asustuf-night-run`, `asustuf-helper`, `asustuf-drm-lut`) |
| `/usr/share/applications/asustuf-control.desktop` | entrada do menu `TUF Control` |
| `/usr/lib/systemd/user/asustufd.service` | serviço de sessão do daemon D-Bus |
| `/usr/lib/systemd/system/asustuf-mux-switch@.service` | unidade oneshot opt-in `asustuf-mux-switch@igpu|dgpu` |
| `/usr/share/doc/asus-tuf-control/README.md` | README do projeto |
| `/usr/share/licenses/asus-tuf-control/LICENSE` | licença MIT |

### Symlinks versus wrappers em `/usr/local/bin`

Os scripts Python (`asustuf-gamevisual`, `asustuf-brightness`,
`asustuf-battery-test`, `asustuf-eco-boot`) resolvem `__file__` com
`Path.resolve()`, então symlinks diretos preservam a raiz real em
`/usr/local/lib/asustuf`.

Os scripts shell (`asustuf-control`, `asustuf-night-run`, `asustuf-mux-*`)
calculam a raiz com `dirname "$0"/..`. Se fossem symlinks diretos em
`/usr/local/bin`, a raiz viraria `/usr/local` e eles não achariam
`kernel/`, `build/` nem `daemon/`. Por isso o `package()` gera pequenos
wrappers `exec /usr/local/lib/asustuf/<caminho-real> "$@"` para esses casos.
O helper Rust e o `drm-lut` não dependem de `$0` e podem ser symlinks diretos.

## DKMS

- `kernel/dkms.conf` usa `PACKAGE_NAME="asustufmux"` e
  `PACKAGE_VERSION="0.1.0"` para casar com `/usr/src/asustufmux-0.1.0`.
  O `package()` também ajusta `PACKAGE_NAME`/`PACKAGE_VERSION` via `sed`.
- `packaging/asus-tuf-control.install` registra (`dkms add`), compila
  (`dkms build`) e instala (`dkms install`) no `post_install`; no
  `pre_remove` descarrega o módulo e remove a versão do DKMS. O pacman passa a
  versão completa `pkgver-pkgrel`, então o scriptlet usa `${1%-*}` para
  passar só o `pkgver` ao DKMS.
- `AUTOINSTALL="no"` é mantido de propósito: o módulo não deve ser carregado
  automaticamente, porque as structs RM transcritas à mão podem não casar com
  um driver NVIDIA atualizado na mesma transação. Ainda é necessário rodar
  `asustuf-mux-preflight` (somente leitura) antes de trocar o MUX.
- `nvidia.symvers` não é empacotado: o `kernel/Makefile` regenera o CRC de
  `nvidia_get_rm_ops` a cada build lendo o `nvidia.ko` do kernel alvo via
  `gen-symvers.sh` (precisa de `zstd`/`xz`/`gzip` conforme a compressão do
  módulo). É necessário ter os headers do kernel em execução
  (`linux-cachyos-headers` no CachyOS ou `linux-headers` no Arch) e o driver
  NVIDIA **open** (`nvidia-open`, `nvidia-open-dkms` ou
  `linux-cachyos-nvidia-open`).
- Os scripts (`asustuf-mux-preflight`, `status`, `switch`) preferem um
  `kernel/asustufmux.ko` compilado no checkout; se não existir, usam
  `modinfo`/`modprobe asustufmux`, que encontra o módulo instalado pelo DKMS.
  No pacote não há `.ko` em `/usr/local/lib/asustuf/kernel/`, então o caminho
  DKMS é o usado.
- `linux-headers`, `linux-cachyos-headers`, `nvidia-open*` e `acpi_call-dkms`
  ficam em `optdepends` porque a variante depende do kernel/driver instalado
  na máquina.

## Dependências ajustadas

- `qt6-quickcontrols2` não existe como pacote separado no Arch atual (os
  módulos `QtQuick.Controls` vêm de `qt6-declarative`); foi removido de
  `depends`.
- `cargo` não é nome de pacote no Arch/CachyOS (vem de `rust`); `makedepends`
  passou a usar `rust` e ganhou `qt6-base` (fornece `qmake6`).
- Adicionados `dkms`, `kmod`, `zstd` (build/instalação do módulo) e `kscreen`
  (`kscreen-doctor` usado pelo GameVisual e pelos testes de Eco/bateria) em
  `depends`.

## Testado e não testado

### Testado nesta árvore

- `bash -n packaging/PKGBUILD`, `sh -n packaging/asus-tuf-control.install` e
  `sh -n` nos scripts shell do escopo (`kernel/gen-symvers.sh`,
  `bin/asustuf-mux-*`, `bin/asustuf-control`, `bin/asustuf-night-run`).
- `makepkg --printsrcinfo` (somente metadados; não compila nem instala).
- Execução manual de `package()` com `pkgdir` temporário, conferindo layout,
  wrappers, symlinks, `dkms.conf` ajustado e ausência de `.ko`/`.o`/
  `nvidia.symvers` na árvore empacotada.
- `make -C kernel` contra os headers do kernel em execução
  (`7.4.0-3-cachyos`), gerando `kernel/asustufmux.ko` sem erro; `modinfo`
  confirmou os `MODULE_PARM_DESC` novos e vermagic do kernel atual.
- `sh kernel/gen-symvers.sh` isolado no kernel atual (CRC 0 quando o
  `nvidia.ko.zst` não exporta `__crc_nvidia_get_rm_ops`).
- `python3 -m py_compile` e self-tests rápidos de `asustuf-brightness`,
  `asustuf-eco-boot` e `asustuf-battery-test`.
- `systemd-analyze verify` na unidade template
  (`asustuf-mux-switch@.service`) sem erros; `desktop-file-validate` no
  `.desktop` sem erros (apenas hint de categoria). `systemd-analyze --user
  verify asustufd.service` só acusa o `ExecStart` ausente porque o pacote não
  está instalado neste host.

### Não testado

- **`makepkg` completo não foi rodado** (nem `makepkg -si`/build em chroot
  limpo); apenas `makepkg --printsrcinfo`. O PKGBUILD não foi validado contra
  um repositório limpo, resolução de dependências nem empacotamento final
  `.pkg.tar.zst`.
- A instalação real via pacman e o scriptlet `.install` com `dkms add/build/
  install` não foram executados (o `dkms` não está instalado neste ambiente de
  desenvolvimento). O comportamento de `dkms autoinstall` em upgrade de
  kernel também não foi exercitado.
- O carregamento do módulo instalado pelo DKMS via `modprobe asustufmux`
  (com `nvidia.symvers` gerado para o kernel alvo) não foi testado neste
  pacote; o hardware validou o `.ko` compilado no checkout.
- `asustuf-helper selftest` aceita tanto `kernel/asustufmux.ko` no checkout
  quanto o módulo instalado pelo DKMS (`modinfo asustufmux`).

## Como testar em ambiente controlado

```bash
cd packaging
bash -n PKGBUILD
makepkg --syncdeps --cleanbuild   # em chroot/VM descartável, não na máquina de trabalho
```

Depois de instalar, conferir:

```bash
dkms status
modinfo asustufmux
sudo asustuf-mux-preflight        # read-only; deve recusar se algo faltar
systemctl --user status asustufd.service
```
