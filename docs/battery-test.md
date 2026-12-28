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

## Limitações

- A volta para AC não é testada aqui; a ida para bateria é feita fisicamente
  por você.
- O teste não deixa o Eco/perfil Quiet aplicado permanentemente; o estado é
  restaurado.
- A sessão atual continua no iGPU até logout/reboot após a restauração.
- Se o `policy --execute` não conseguir efetivar `platform_profile=quiet`
  (ex.: disputa entre PPD e asusd), o relatório mostra o valor real e o helper
  retornado para diagnóstico.
