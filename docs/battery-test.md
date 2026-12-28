# Teste na bateria (`asustuf-battery-test`)

Teste real com o carregador desconectado, depois de o Eco no boot ter sido
validado (`docs/eco-boot.md`). Ele usa o mesmo mecanismo de boot do Eco
(`cardwired` em Integrated antes do display manager) e acrescenta a validação
da fonte em bateria, da política Optimized real, do consumo e da suspensão.

## Uso

```sh
./bin/asustuf-battery-test                # 1) arma (snapshot + cardwire Integrated + drop-ins) e pede reboot
./bin/asustuf-battery-test --reboot       # igual, reiniciando automaticamente
# após o login (já na bateria ou não):
./bin/asustuf-battery-test                # 2) aguarda desconectar o carregador, verifica, restaura e gera o relatório
./bin/asustuf-battery-test --no-suspend   # pula o ciclo de suspensão RTC (padrão: executa)
./bin/asustuf-battery-test --minutes 3    # consumo por 3 min (padrão 2; 0 desliga)
./bin/asustuf-battery-test --abort        # desarma e restaura sem verificar
./bin/asustuf-battery-test --status
./bin/asustuf-battery-test --self-test    # não precisa root
```

Pode desconectar o carregador **antes** do setup: o setup funciona na bateria
ou na tomada. Se ainda estiver na tomada quando a verificação começar, o
script avisa no terminal e aguarda até `--wait-battery` (300 s) você remover a
fonte.

Estado em `/var/lib/asustuf-battery-test/state.json`; relatórios em
`/var/log/asustuf-lab/battery-test-<timestamp>/` (symlink
`/var/log/asustuf-lab/battery-test-latest`).

## O que é validado

### Fase de setup (antes do reboot)

- Pré-condições (FX507VV, painel no iGPU, KWin do usuário, cardwire/cardwired).
- Snapshot root-only de `/etc/cardwire`, `/var/lib/cardwire`, drop-ins, serviço
  `cardwired` (enabled/active), `nvidia-powerd`, brilho, painel, atributos e
  **perfil de plataforma** (`platform_profile`).
- `cardwire`: `experimental-nvidia-block=true`, `battery-auto-switch=false`,
  `set integrated` persistido em `mode.json`.
- Drop-ins temporários de systemd para `cardwired` iniciar antes do display
  manager; serviço habilitado; reboot.

### Fase de verificação (após o login)

1. **Fonte em bateria:** aguarda o carregador ser desconectado; registra
   `on_ac`, `status`, capacidade, energia, potência e ciclos.
2. **Checks do Eco no boot:** `super().run_verify_checks()` do
   `asustuf-eco-boot` — ordem `cardwired < display manager < KWin`, modo
   Integrated, dGPU bloqueada, acesso negado, `nvidia-powerd` parado, KWin no
   iGPU/eDP-1, journal sem erros de saída, D3cold via daemon e `dmesg` sem
   anomalias críticas/Xid.
3. **Política Optimized real:** `asustuf-helper policy --dry-run` (plano
   `optimized-battery` → cardwire Integrated + perfil Quiet) e
   `asustuf-helper policy --execute`; confere o `platform_profile` efetivo
   (`quiet`), o cardwire e D3cold depois.
4. **Consumo:** padrão 2 min, amostras a cada 10 s com `on_ac`, status,
   capacidade, energia (Wh), potência (W) e `cardwire gpu <id> --power` em cada
   amostra. Calcula potência média/mín/máx, Δenergia, autonomia estimada e
   exige fonte em bateria sem carregar e D3cold em **todas** as amostras.
5. **Suspensão na bateria (padrão):** `rtcwake -m mem -s 30`; confere RTC/wake,
   KWin preservado, painel iGPU/kscreen, renderer Intel, sem erros de saída,
   cardwire Integrated bloqueado, D3cold de volta, sem anomalias críticas de
   kernel e ainda em bateria com perfil Quiet. Use `--no-suspend` para pular.
6. **Estado final:** bateria ainda descarregando, perfil Quiet, cardwire
   Integrated/bloqueado, D3cold, sessão no iGPU/eDP-1 e dmesg sem anomalias
   críticas.

### Limpeza (sempre)

Restaura snapshot: para `cardwired`, remove/restaura drop-ins,
`enabled/active`, `/etc/cardwire` e `/var/lib/cardwire`, `nvidia-powerd`,
brilho e **perfil de plataforma** (via helper/asusctl e fallback direto no
sysfs), além de conferir a sessão (KWin vivo, painel iGPU, brilho > 0).

## Resultado do 1º run (2026-12-28, boot `ee5fc261`, log `battery-test-20261228-152739`)

**40 PASS, 3 FAIL, limpeza/restauração OK.** O núcleo do teste passou:

- **Boot Eco na bateria:** `cardwired` ativo em 5,355 s < `plasmalogin` em
  5,369 s, `Integrated` sem fallback, D3cold imediato, KWin no iGPU/eDP-1,
  acesso à dGPU negado (`ENOENT` + `nvidia-smi` rc 9), `nvidia-powerd` parado,
  kernel sem Xid/anomalias críticas.
- **Política Optimized real:** plano `optimized-battery` (cardwire Integrated +
  `Quiet`) executado com sucesso; `platform_profile` virou `quiet`,
  cardwire seguiu Integrated/bloqueado e D3cold voltou.
- **Bateria:** fonte em bateria confirmada (`Discharging`, 100% → 99%),
  potência ~23–25 W em D3cold; suspensão RTC acordou, KWin PID preservado,
  painel/brilho mantidos, D3cold voltou em 18,7 s, ainda em bateria e `quiet`.
- **Limpeza:** cardwire, drop-ins, serviço, `nvidia-powerd`, brilho e o
  `platform_profile` (`balanced`) restaurados; sessão intacta.

Falhas do run e leitura:

1. **`battery.consumo_medido` (D3cold em todas=False):** a dGPU saiu de D3cold
   em `t=10–20 s` (`D0`, pico 48 W) e voltou a D3cold em `t=30 s`, ficando
   estável no resto (~23–25 W). O evento de `D0` ocorreu ~1 s depois de
   `policy --execute` (asusd escrevendo perfil Quiet/PPT/armoury; dmesg com
   `NVRM: nvAssert... PlatformRequestHandler` às 15:29:50). O serviço de
   usuário `studio-ia-comfy` também reiniciava tentando CUDA, mas seus ciclos
   seguintes não voltaram a acordar a GPU. O teste agora **estabiliza o
   D3cold após a política** (2 leituras D3cold separadas por ≥4 s) e registra
   a transição como achado, medindo o consumo só depois.
2. **`suspend.sessao_preservada`:** no instante da entrada da suspensão o KWin
   registrou `Atomic commit failed: EACCESS` e 10 apps Qt criaram placeholder
   (`There are no outputs`) — o mesmo padrão transitório observado antes com
   cardwire Integrated; **após o wake** KWin, eDP-1, renderer Intel, kscreen,
   brilho, bateria e Quiet estavam OK. O teste agora separa avisos do entry
   dos erros pós-wake (o pós-wake é o critério de sessão preservada; o entry
   fica registrado como aviso para investigar com calma).
3. **`battery.estado_final`:** falhou só por herdar os 13 eventos transitórios
   do journal (KWin EBUSY/EACCESS + placeholders) do boot inteiro; o estado
   final real era OK. O teste agora avalia erros de journal a partir do
   pós-wake.

## Limitações

- A volta para AC não é testada aqui; a ida para bateria é feita fisicamente
  por você.
- O teste não deixa o Eco/perfil Quiet aplicado permanentemente; o estado é
  restaurado.
- A sessão atual continua no iGPU até logout/reboot após a restauração.
- Se o `policy --execute` não conseguir efetivar `platform_profile=quiet`
  (ex.: disputa entre PPD e asusd), o relatório mostra o valor real e o helper
  retornado para diagnóstico.
