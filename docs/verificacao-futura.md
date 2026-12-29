# Verificação futura (pendente de hardware/tempo)

Anotado em 2026-12-28 para conferirmos quando houver mais tempo. Nada aqui deve
ser marcado como validado em hardware até ser realmente executado nesta máquina
(ASUS TUF FX507VV, BIOS FX507VV.332, CachyOS 7.4.0-3-cachyos, nvidia-open
620.85.02, KWin Wayland). Os builds/self-tests estáticos atuais passam.

## Driver (`asus-tuf-control`)

1. **Mitigação Xid 13 (udev único após `connected`)** — **VALIDADA em
   2026-12-29**: `bin/asustuf-mux-stress --cycles 20` fez **20 ciclos = 40
   trocas** no mesmo boot (KWin PID 2060 inalterado em todas, painel sempre
   válido, durações ~1,3–1,8 s, **0 `NVRM: Xid`** no dmesg). Evidência em
   `data/linux/stress-20261229-023639-20ciclos.md`. Ainda vale repetir em boot
   limpo após mudanças futuras.
2. **Sem limite de trocas por boot** — a trava de quantidade foi removida
   depois do teste de estresse. Validar em uso real que trocas ilimitadas no
   mesmo boot continuam estáveis; `/run/asustuf-mux/live-switch.state` guarda
   apenas contador/telemetria e o guard de suspensão (não bloqueia trocas).
3. **Guard de suspensão (Xid 31/154) — escopo refinado em 2026-12-29** — hook
   `/usr/lib/systemd/system-sleep/asustuf-mux-suspend-guard` + script
   `bin/asustuf-mux-suspend-guard`:
   - **testado em uso real:** após 20 ciclos/40 trocas + retorno à iGPU +
     `rtcwake -m no -s 30` + `systemctl suspend` (logind): passou, 0 Xid,
     KWin/brilho/painel preservados, RTC IRQ incrementou
     (`data/linux/suspend-after-mux-20261229-024724.md`); o bloqueio anterior
     por "qualquer MUX ao vivo" era escopo largo demais;
   - `pre` agora bloqueia apenas: (a) painel conectado na dGPU (vendor `0x10de`)
     ou (b) `NVRM: Xid`/`nvGpuOpsReportFatalError`/UVM fatal no dmesg do boot;
   - `/run/asustuf-mux/live-switch.state` é telemetria e não bloqueia sozinho;
   - validado com log: permite com state file + painel iGPU + dmesg limpo
     (rc=0), bloqueia com Xid simulado no dmesg (rc=1); falta validar o bloqueio
     real com painel no MUX dGPU e a instalação pelo pacote
     (`/usr/lib/systemd/system-sleep/` + wrapper `/usr/local/bin/`).
4. **Fallback WMI (`asustuf-mux-reboot-wmi`)** — ainda não executado em
   hardware: testar `hybrid`/`dgpu`/`igpu` com reboot e conferir
   `gpu_mux_mode`/`dgpu_disable` e o painel após reiniciar (rota separada, não
   altera a sessão viva).
5. **Reversão automática em falha** e modo `switch-only` — continuam sem
   exercício real; testar somente com TTY/SSH e snapshot.
6. **`makepkg`/DKMS real** — `pakepkg --printsrcinfo`, `sh -n` e `make -C kernel`
   passam; falta `makepkg` completo + instalação em chroot/VM descartável
   (incluindo instalação do novo hook systemd-sleep e wrappers).
7. **Compatibilidade ABI** — se o driver NVIDIA mudar de `620.85.02`, revisar
   structs/headers e ABI antes de qualquer troca; não usar `force=1` para mutar.

## Software/Armoury (`asus-tuf-armoury`) — anotações para o outro agente

1. **Eco no boot (`eco enable/disable`) novo** — validar em hardware com root:
   - `eco enable` cria `asustuf-eco-profile.service` e faz patch opt-in em
     `/etc/asusd/asusd.ron` (`change_platform_profile_on_ac/on_battery=false`,
     `dc_profile_tunings.Quiet.enabled=false`); `eco disable` restaura ron,
     unit e reinicia `asusd`;
   - em boot Eco na bateria, o `apply-boot-profile` deve aplicar `quiet` + EPP
     `power` antes do cardwired/display manager (dGPU ainda em D0) e
     `/var/log/asustuf-eco/eco-boot.log` deve registrar; `eco status` deve
     mostrar `asusd_guard.ok=true`;
   - após o boot, `policy --execute` já em Quiet/Integrated deve ser early-return
     (0 wake/0 `NVRM nvAssert`) e `policy --execute` com perfil diferente em
     D3cold deve retornar `skipped=d3cold_preservado` sem acordar a dGPU;
   - troca explícita de perfil em D3cold continua acordando ~22 s (limitação
     ACPI/firmware) mas deve ficar sem `NVRM nvAssert` e sem writes
     `asus-armoury`.
2. **Teste direcionado atualizado** — rodar
   `./bin/asustuf-quiet-wake-test` (2 comandos: setup+reboot e verificação)
   após as mudanças de guarda D3cold; validar os novos critérios
   (guarda, troca explícita sem assert, steady-state sem wake) e arquivar o
   relatório em `results/`.
3. **Teste final/battery-test** — atualizar/rodar depois de validar o Eco novo;
   o consumo deve ser medido com D3cold em todas as amostras e a política em
   bateria não deve mais gerar wake quando o perfil já sobe Quiet. Reavaliar o
   `known_issue.politica_quiet_wake` e o `_wait_d3cold_stable`.
4. **Política automática AC↔bateria** — validar `policy auto enable/disable`
   reais como root; em Eco, a guarda D3cold adia troca de perfil, mas ainda é
   preciso confirmar que `cardwire planar`/`hybrid` em AC não acorda a dGPU
   inesperadamente e que o perfil de boot (Quiet/Performance) está coerente.
5. **`asustuf-final-test --static` e self-tests** — manter passando; revisar
   referências documentais antigas a “tende a D3cold”/`software.md` quando o
   outro agente mexer na UI.

## Estética da UI do Armoury recriado (requisito explícito do usuário)

O usuário reforçou que a **estética deve ser extremamente próxima ao Armoury
Crate original** (não apenas funcional). Verificar visualmente/por screenshot
quando a UI estiver pronta:

- composição geral, densidade, agrupamento em cards, hierarquia de títulos e
  ícones, paleta/acentos, tipografia, cantos/raios, sombras/bordas, espaçamento
  e navegação lateral muito próximos às telas de referência do Armoury Crate
  (usar as capturas/coleta em `reference/`/`data/` e comparação lado a lado);
- páginas GPU/MUX, Sistema/Energia, Bateria (Eco/Política), GameVisual, Aura,
  Áudio/Easy Effects e Atualizações com aparência consistente e polida, sem
  elementos com cara de protótipo/genérico;
- validar em 2560×1440 @ 1.2x (e numa resolução menor) que não há cortes,
  sobreposição, textos truncados ou espaçamentos quebrados;
- só considerar a etapa visual concluída após revisão do usuário (comparação
  lado a lado com o Armoury Crate).

## Observações de segurança

- O hook de suspensão bloqueia **somente** painel no MUX dGPU ou Xid/UVM fatal
  no dmesg; não adicionar bypass via variável de ambiente no systemd-sleep. Não
  suspender com o painel no MUX dGPU (Xid 31/154 confirmado nesse cenário).
- Não há mais trava de quantidade de trocas (`ASUSTUF_MUX_ALLOW_MULTI` deixou
  de ser necessário); a única trava de segurança restante é a suspensão após
  MUX ao vivo no mesmo boot (Xid 31/154).
- Nada de ACPI/EC/GPIO/MMIO bruto; continuar usando apenas RM (driver) e
  atributos `asus-armoury` (fallback WMI com reboot).

## Verificado em 2026-12-29 (sem reboot, com sudo temporário)

- `make -C kernel` OK no kernel `7.4.0-3-cachyos`; `modinfo` OK (ABI
  `620.85.02`, `allow_switch`, vermagic).
- `sh -n` OK em todos os scripts (`preflight`, `status`, `switch`,
  `reboot-wmi`, `suspend-guard` e hook systemd-sleep).
- `sudo sh bin/asustuf-mux-preflight` **PASS** (read-only, `allow_switch=0`):
  DMI ASUS, EDID real, ABI, NvDDS MXDS/MXDM, `muxDisplayMask=0x80000800`,
  display eDP `DYNAMIC(switchable)`, `muxStatus=0x11`; módulo descarregado.
- Guard de suspensão testado com estado temporário: `pre` bloqueia com
  `live-switch.state` (rc=1), permite sem ele (rc=0), `post` rc=0.
- `makepkg --printsrcinfo` OK (instalação real do pacote/DKMS continua pendente).
- **Validado em 2026-12-29:** 20 ciclos/40 trocas no mesmo boot com 0 `Xid 13`
  (KWin preservado, painel válido; `data/linux/stress-20261229-023639-20ciclos.md`).
- **Ainda pendente em hardware:** bloqueio real do guard com painel no MUX
  dGPU e com Xid real, fallback WMI, reversão e `switch-only`, instalação via
  pacote/DKMS.
