# Suspensão após 20 ciclos de MUX ao vivo (uso real) — 2026-12-29 02:47

Contexto: o guard anterior bloqueava suspensão após **qualquer** MUX ao vivo no
mesmo boot. Teste de escopo em uso real: boot `99d1c5cc…`, já com 42 trocas ao
vivo registradas em `/run/asustuf-mux/live-switch.state` (20 ciclos do stress +
1 ciclo normal via helper), painel de volta na iGPU, carregador conectado,
perfil `performance`, `cardwired` ativo em Hybrid, KWin PID 2060, Firefox/Comfy
abertos, sem hook de suspensão instalado.

Procedimento: `rtcwake -m no -s 30` + `systemctl suspend` (logind).

## Resultado: PASSOU (0 NVRM Xid)

- `PM: suspend entry (s2idle)` às 02:47:24; `PM: suspend exit` às 02:47:57
  (retorno em ~34 s de parede; `systemd-sleep` confirmou `System returned from
  sleep operation 'suspend'`);
- RTC: `rtc0` IRQ count incrementou (0 → 1) e alarme foi consumido;
- **0 `NVRM: Xid`** no dmesg novo e no dmesg completo (nenhum Xid 13/31/154),
  0 `nvGpuOpsReportFatalError`/UVM fatal;
- KWin PID **2060 inalterado**; painel `card1-eDP-1 connected` /
  `card0-eDP-2 disconnected`; brilho 11/100 preservado; `cardwired` ativo
  Hybrid; `nvidia-powerd`/asusd ativos; perfil `performance`; AC=1.

Conclusão de escopo: o bloqueio de suspensão após qualquer MUX era largo demais.
Os Xid 31/154 observados antes ocorreram em (1) suspensão com painel no **MUX
dGPU** e (2) suspensão após ciclo com **Xid 13**/estado gráfico anormal. Depois
de ciclos saudáveis retornando à iGPU, a suspensão normal foi segura neste
teste. O guard foi refinado: bloqueia somente painel na dGPU ou Xid/UVM fatal
no dmesg; o marcador de MUX ao vivo é apenas telemetria.

## Evidências

### dmesg novo (filtro)

```
[26431.923638] PM: suspend exit
```

### journal (trecho)

```
dez 29 02:47:24 Batbook systemd-logind[791]: suspend requested from client PID 90542 ('systemctl') (unit user@1000.service)...
dez 29 02:47:24 Batbook org_kde_powerdevil[2203]: [  2280][26380.139175] (ldbus_handle_message)Received dbus signal PrepareForSleep(true=prepare)
dez 29 02:47:24 Batbook systemd-logind[791]: The system will suspend now!
dez 29 02:47:24 Batbook systemd-sleep[90594]: Performing sleep operation 'suspend'...
dez 29 02:47:24 Batbook kernel: PM: suspend entry (s2idle)
dez 29 02:47:57 Batbook systemd-sleep[90594]: System returned from sleep operation 'suspend'.
dez 29 02:47:57 Batbook kernel: PM: suspend exit
dez 29 02:47:57 Batbook systemd-logind[791]: Operation 'suspend' finished.
dez 29 02:47:57 Batbook org_kde_powerdevil[2203]: [  2280][26413.454721] (ldbus_handle_message)Received dbus signal PrepareForSleep(false=resume)
dez 29 02:47:57 Batbook NetworkManager[770]: <info>  [1798523277.6102] manager: sleep: wake requested (sleeping: yes  enabled: yes)
```

### antes/depois

```
=== antes 2026-12-29T02:47:24-03:00 ===
uptime=26398.34 415950.19
panel_ig=connected
panel_nv=disconnected
kwin=2060 
profile=performance
ac=1
brightness=11/100
cardwired=active mode=Current Mode: Hybrid
dgpu_power=D0 runtime=active
state_file=boot_id=99d1c5cc-4871-499a-a42d-914642c3a4e1 count=42 last_target=igpu last_preops=full last_iso=2026-12-29T02:39:56-03:00 
nvidia_smi=Field "power.state" is not a valid field to query.
wakealarm=
rtc0_irq=   8:          0          0          0          0          0          0          0          0          0          0          0          0          0          0          0          0  IR-IO-APIC                  8-edge      rtc0|
hook_sleep=nvidia 
=== depois 2026-12-29T02:47:58-03:00 ===
uptime=26432.49 416023.61
panel_ig=connected
panel_nv=disconnected
kwin=2060 
profile=performance
ac=1
brightness=11/100
cardwired=active mode=Current Mode: Hybrid
dgpu_power=D0 runtime=active
state_file=boot_id=99d1c5cc-4871-499a-a42d-914642c3a4e1 count=42 last_target=igpu last_preops=full last_iso=2026-12-29T02:39:56-03:00 
nvidia_smi=Field "power.state" is not a valid field to query.
wakealarm=
rtc0_irq=   8:          0          0          0          0          0          0          0          0          0          1          0          0          0          0          0          0  IR-IO-APIC                  8-edge      rtc0|
hook_sleep=nvidia 
```
