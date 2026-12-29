# Recuperação

**Leia antes de rodar `asustuf-mux-switch`.** A troca ao vivo é experimental e
pode deixar a tela apagada. O preflight PASS valida apenas a capacidade
read-only do RM; não prova que a troca completa funciona.

## Antes de testar

1. Salve todo o trabalho; feche jogos e apps que usam a dGPU.
2. Anote o estado atual:
   ```bash
   cat /sys/class/firmware-attributes/asus-armoury/attributes/gpu_mux_mode/current_value
   cat /sys/class/firmware-attributes/asus-armoury/attributes/dgpu_disable/current_value
  # estado inicial desta máquina: 1 (Hybrid), 0
   ```
3. Tenha uma forma de acesso alternativo: outro TTY de texto, SSH pela rede
   local ou outro computador para consultar o log. Em Wayland/KDE, a troca de
   TTY pode não funcionar se o KWin estiver bloqueado; SSH é mais confiável.
4. Saiba reiniciar à força pelo botão de energia se a tela não voltar. Um reboot
   normal limpa o estado do MUX/GSP; não há necessidade de recuperação por
   firmware.
5. Não rode outros utilitários de GPU/MUX (`envycontrol`, `supergfxctl`,
   troca de perfil do asusctl etc.) ao mesmo tempo.
6. Tenha o snapshot/backup do sistema, se possível. Nada no script escreve em
   disco/partições; o risco é de estado de vídeo/driver até o reboot.

## O que o switch faz se falhar

Ordem de `asustuf-mux-switch`:

1. preflight read-only; se falhar, aborta sem tocar na tela;
2. carrega o módulo `allow_switch=1` com o painel ainda aceso;
3. libera o connector de origem, aciona o RM, tenta detectar o connector de
   destino por até ~10 probes e dispara udev;
4. se o connector de destino não conectar:
   - recarrega o módulo e envia a sequência RM completa reversa;
   - limpa os status forçados (`detect`), dispara udev nas duas GPUs e espera;
   - se um dos conectores voltar, o script sai com erro (exit 1) e o painel
     deve estar de volta;
   - se nenhum conector voltar, registra instrução de reboot/TTY e **não**
     tenta ACPI/EC bruto.

Detalhes no log `/var/log/asus-tuf-mux/switch-*.log`, incluindo saída do
`dmesg` filtrada (`asustufmux|NVRM`).

## Se a tela ficar apagada

1. **Espere ~15–30 s**: o script pode estar no loop de probes/reversão.
2. Acesse por SSH (ou TTY alternativo) e leia:
   ```bash
   sudo tail -n 80 /var/log/asus-tuf-mux/switch-*.log
   dmesg | grep -iE 'asustufmux|NVRM' | tail -n 40
   ```
3. Tente `sudo systemctl reboot`. Se não houver acesso, pressione o botão de
   energia por alguns segundos para desligar e ligue de novo.
4. Após o reboot, confira o estado firmware:
   ```bash
   cat /sys/class/firmware-attributes/asus-armoury/attributes/gpu_mux_mode/current_value
   cat /sys/class/firmware-attributes/asus-armoury/attributes/dgpu_disable/current_value
   ```
   O estado Hybrid normal é `1` e `0`.
5. Se o painel continuar apagado mesmo no boot/BIOS, a causa não é o
   userspace Linux; use recuperação do firmware (reset de EC: desligar,
   desconectar carregador/bateria se possível, ou suporte ASUS).

## Se o módulo ficar carregado ou travar o mux do GSP

- Um `INIT_MUX_DATA` que falhe pode travar o estado de mux do GSP até o
  reboot; `GET_DISP_MUX_STATUS` pode retornar `NV_ERR_NOT_SUPPORTED` (0x56).
  Baixar o módulo não limpa isso. **Reinicie.**
- Para descarregar o módulo se ainda estiver carregado:
  ```bash
  sudo rmmod asustufmux
  ```
- Não tente reverter com `MXDS`/`SGOV`/`DEVS` por `acpi_call` ou raw ACPI.

## Depois de um teste bem-sucedido

- Verifique o log (`OK: painel em ...`, `SESSÃO PRESERVADA` se o PID do KWin
  ficou igual).
- Confira `card0-eDP-2`/`card1-eDP-1` em `/sys/class/drm` e o brilho.
- **Suspensão:** não suspenda com o painel no **MUX dGPU** nem se houver
  `NVRM: Xid`/UVM fatal no dmesg do boot (o hook `asustuf-mux-suspend-guard`
  bloqueia esses casos; Xid 31/154 já foi observado neles). Depois de ciclos
  saudáveis retornando à iGPU, a suspensão foi validada (20 ciclos/40 trocas +
  suspensão logind/RTC 30 s sem Xid). Não há limite de trocas por boot; o
  arquivo `/run/asustuf-mux/live-switch.state` é apenas telemetria.
- Para voltar ao estado Hybrid sem risco de handoff, use o fallback WMI e
  reinicie:
  ```bash
  sudo ASUSTUF_MUX_WMI_OPT_IN=1 sh bin/asustuf-mux-reboot-wmi hybrid
  sudo systemctl reboot
  ```
