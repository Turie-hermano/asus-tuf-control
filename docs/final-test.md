# Teste final (`asustuf-final-test`)

`bin/asustuf-final-test` é o harness de fechamento do ASUS TUF FX507VV
(branch `asus-tuf-fx507vv`). É Python 3, usa apenas a biblioteca padrão e
**não precisa de root**. Ele **não executa etapas de hardware, não pede sudo e
não reinicia a máquina**: valida estaticamente o repositório, lê os relatórios
recentes e imprime o roteiro manual das etapas que exigem root/reboot.

## Uso

```sh
./bin/asustuf-final-test                  # padrão = --static
./bin/asustuf-final-test --static         # verificações estáticas (sem root)
./bin/asustuf-final-test --status         # últimos relatórios + alertas
./bin/asustuf-final-test --plan           # roteiro manual do teste em hardware
./bin/asustuf-final-test --all            # --static + --status + --plan
./bin/asustuf-final-test --self-test      # valida o próprio harness
./bin/asustuf-final-test --static --json  # saída JSON de --static
./bin/asustuf-final-test --status --json  # saída JSON de --status
```

- Sem argumentos equivale a `--static`.
- `--json` é aceito apenas com `--static` ou `--status`.
- Exit code: `--static` (e `--all`, refletindo a parte estática) retorna `0`
  se não houver `FAIL` e `1` se houver `FAIL`; `--self-test` retorna `0` se
  todos os checks internos passarem; `--status` e `--plan` são informativos e
  retornam `0`.

## O que cada modo valida

### `--self-test`

- `py_compile` do próprio `bin/asustuf-final-test` e permissão de execução.
- Parsing de relatório/JSON (status, data, contagens `PASS`/`FAIL`/`SKIP`,
  `meta.log_dir`, derivação de `log_dir` resolvendo symlink, lista de falhas).
- Tratamento de relatório ausente e JSON inválido sem lançar exceção.
- Funções puras: detecção de alerta para `completed_with_failures`/`failed`,
  `format_age`, `policy_plan_ok`, `brightness_status_ok`, `parse_json_stdout`,
  resumo de checks e presença dos comandos/checkpoints no `--plan`.

### `--static`

Roda em sequência, sem root:

1. Self-tests existentes:
   - `bin/asustuf-brightness --self-test`
   - `bin/asustuf-eco-boot --self-test`
   - `bin/asustuf-battery-test --self-test`
   - `bin/asustuf-night-lab --self-test`
2. `sh -n` nos scripts shell principais: `asustuf-mux-switch`,
   `asustuf-mux-preflight`, `asustuf-mux-status`, `asustuf-build-all`,
   `asustuf-night-run`, `asustuf-build-tools`, `asustuf-build-ui`.
3. `python3 -m py_compile` dos scripts Python do projeto (`bin/asustuf-*` e
   `tools/extract-gamevisual-luts.py`).
4. Existência/executabilidade dos binários e ferramentas geradas:
   `daemon/target/release/asustuf-helper`,
   `daemon/target/release/asustufd`, `build/drm-lut`, `build/mk-icc`,
   `build/asustuf-control`; e existência/não vazio de
   `kernel/asustufmux.ko`.
5. `asustuf-helper --root ROOT brightness status` como usuário normal: deve
   devolver JSON com `ok` booleano e `backlights`.
6. `asustuf-helper --root ROOT policy --dry-run --simulate-ac 0`: deve devolver
   o plano `optimized-battery` com `cardwire integrated` e perfil `Quiet`.

A saída é uma tabela `STATUS / CHECAGEM / DETALHE` (`PASS`, `FAIL` ou `SKIP`)
seguida de `RESUMO: N PASS, N FAIL, N SKIP`. Se o helper não existir, os dois
checks dependentes aparecem como `SKIP` (o check do binário já marca `FAIL`).

### `--status`

Lê os três relatórios mais recentes e mostra data/hora atual, status, data do
resultado (e idade), contagens `PASS`/`FAIL`/`SKIP`, `cleanup` e log dir:

- `/var/log/asustuf-lab/eco-boot-latest/report.json`
- `/var/log/asustuf-lab/battery-test-latest/report.json`
- `/var/log/asustuf-lab/latest/report.json` (laboratório noturno)

Relatórios ausentes ou ilegíveis são mostrados como `AUSENTE`/`ILEGÍVEL` e
**não** fazem o comando falhar. Se o último resultado ainda tiver falhas (por
exemplo `status=completed_with_failures`, `failed`, `fatal_error` ou
`FAIL > 0`), o relatório é destacado com `ALERTA: último resultado ainda é um
run antigo com falhas ...; refaça o teste limpo em hardware.` e as primeiras
falhas são listadas.

### `--plan`

Imprime o roteiro manual completo (etapas A–D), com comandos exatos e
checkpoints, deixando explícito que o harness não executa hardware/root/reboot:

- **Etapa A (estática):** `./bin/asustuf-final-test --static` e `--status`.
- **Etapa B (Eco+Bateria):** na tomada,
  `./bin/asustuf-battery-test --reboot`; após o login, desconectar o
  carregador se necessário (o script aguarda) e rodar
  `./bin/asustuf-battery-test`; conferir relatório limpo,
  `platform_profile` restaurado e `cardwired` parado.
- **Etapa C (MUX+GameVisual+Brilho por modo):**
  `./bin/asustuf-night-run --hours 4` (ou `--hours 8` com soak); conferir nos
  logs de `asustuf-mux-switch` (incluindo `helper-switch-*.log` gerados pelo
  laboratório) as linhas `brightness: por modo` e
  `bruto do EC após a troca`, e `./bin/asustuf-brightness status` com `igpu` e
  `dgpu` distintos; lembrar os riscos conhecidos (Xid 13 em hotplug, não
  suspender no MUX dGPU, MUX/GameVisual antes do cardwire).
- **Etapa D (encerramento):** `./bin/asustuf-final-test --status`, conferir
  restauração/limpeza, coletar logs.

## Critérios de aceite

1. **Estático:** `./bin/asustuf-final-test --static` com `0 FAIL` (todos os
   self-tests existentes 100% PASS, sintaxe, compilação, binários/ferramentas e
   checks do helper OK).
2. **Relatórios finais de Eco/Bateria:** `eco-boot-latest` e
   `battery-test-latest` com status `passed` (não `completed_with_failures`),
   `FAIL=0`, `cleanup_ok=true`; `platform_profile` restaurado ao basal,
   `cardwired` parado, configs/drop-ins restaurados e sessão no iGPU.
   O battery-test inclui: ordem `cardwired < display manager < KWin`, D3cold,
   política `optimized-battery`/`Quiet`, consumo (média geral e média só em
   D3cold) e suspensão com avisos do entry separados dos erros pós-wake.
3. **Laboratório noturno:** `latest/report.json` com status `completed` e
   `FAIL=0`, `cleanup_ok=true`; MUX ao vivo (ciclos iGPU↔dGPU com sessão
   preservada e saída validada), GameVisual iGPU e dGPU, suspensões/wake sem
   anomalia crítica de kernel, ciclos cardwire e **brilho por modo** OK (logs
   `brightness: por modo` / `bruto do EC após a troca` e valores `igpu`/`dgpu`
   distintos em `asustuf-brightness status`).
4. **Limpeza final:** sem `asustufmux` carregado, `cardwired` inativo, painel
   no iGPU, GameVisual original, `platform_profile` e brilho restaurados, nenhum
   teste armado pendente; relatórios e logs coletados.

## Limitações e riscos conhecidos

- O harness cobre apenas validação estática, leitura de relatórios e roteiro.
  Troca AC↔bateria, reboot, MUX real, GameVisual, suspensão e cardwire são
  manuais/hardware; `--status` apenas informa e não bloqueia por relatório
  ausente/antigo.
- A detecção de "run antigo com falhas" no `--status` é baseada no conteúdo do
  relatório (`status`/`FAIL`/`fatal_error`) e na idade exibida, não em um
  carimbo de versão do código.
- **Xid 13** no hotplug do MUX (`kwin_wayland`, Graphics Exception/Shader
  Program Header 18): o contexto costuma se recuperar, mas conta como falha de
  saúde; ciclos repetidos podem preceder problemas de suspensão.
- **Xid 31/154** ao suspender/retomar com o painel no MUX dGPU (recuperação =
  OS Reboot): a suspensão no MUX dGPU está desativada por padrão; não use
  `--risky-dgpu-suspend` no teste final.
- **Ordem importa:** MUX/GameVisual primeiro, cardwire por último; nunca
  `cardwire Integrated` com o painel no MUX dGPU. `cardwire Integrated` a
  quente não atinge D3cold se KWin/Xwayland/RDD já mantêm a dGPU aberta — o
  caminho Eco usa o boot com `cardwired` antes do display manager.
- Se a tela apagar numa troca de MUX, aguarde a reversão automática; se
  persistir, reinicie pelo botão de energia (o boot volta ao Hybrid/iGPU).
- O `--static` exige que `bin/asustuf-build-all` já tenha rodado (binários em
  `build/` e `daemon/target/release/`, e `kernel/asustufmux.ko` presente).
- A coleta de evidências deve evitar os snapshots root-only; copie
  `report.json`, `report.md` e logs de switch.
