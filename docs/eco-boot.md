# Teste de Eco no boot (`asustuf-eco-boot`)

O 2º run do laboratório noturno mostrou que `cardwire set integrated` **a quente**
não coloca a dGPU em D3cold: KWin, Xwayland, RDD Process e outros já mantêm
`/dev/nvidia0`, `/dev/nvidiactl` e `/dev/dri/*` abertos, e o eBPF só bloqueia
novas aberturas. Para o modo Eco funcionar de verdade, o `cardwired` precisa
estar ativo em `Integrated` **antes do display manager / KWin**.

Este teste valida exatamente esse cenário, de forma rápida (sem as esperas de
~10 min do laboratório noturno) e com restauração completa do estado ao final.

## Uso

```sh
./bin/asustuf-eco-boot              # 1) arma o teste (snapshot + configuração) e pede reboot
./bin/asustuf-eco-boot --reboot     # igual, mas reinicia automaticamente
./bin/asustuf-eco-boot              # 2) após o login no KDE: verifica, restaura e gera o relatório
./bin/asustuf-eco-boot --abort      # desarma e restaura sem reiniciar/verificar
./bin/asustuf-eco-boot --status     # mostra o estado atual
./bin/asustuf-eco-boot --with-suspend   # opcional: inclui um ciclo rtcwake (30 s) na verificação
./bin/asustuf-eco-boot --self-test  # testes internos (não precisa root)
```

O script pede `sudo` automaticamente (a senha é solicitada no terminal). O
estado é guardado em `/var/lib/asustuf-eco-boot/state.json`; os relatórios ficam
em `/var/log/asustuf-lab/eco-boot-<timestamp>/` (symlink
`/var/log/asustuf-lab/eco-boot-latest`).

## Fase 1 — setup (antes do reboot)

1. **Pré-condições:** modelo FX507VV, painel no iGPU/MUX iGPU, `cardwire`
   instalado, `cardwired.service` presente, KWin do usuário rodando.
2. **Snapshot completo (root-only):** `/etc/cardwire`,
   `/var/lib/cardwire`, drop-ins de systemd que serão criados, estado
   `enabled`/`active` do `cardwired`, `nvidia-powerd`, brilho basal,
   conectores e atributos ASUS.
3. **Configuração do cardwire:** inicia o daemon, aplica
   `experimental-nvidia-block=true`, `battery-auto-switch=false` e
   `cardwire set integrated` (persistido em `/var/lib/cardwire/mode.json`),
   depois para o daemon.
4. **Ordem de boot temporária:** cria dois drop-ins e habilita o serviço:
   - `/etc/systemd/system/cardwired.service.d/10-asustuf-eco-boot.conf`:
     `Before=plasmalogin.service display-manager.service`,
     `ExecStartPre=-udevadm settle`, `TimeoutStartSec=25`;
   - `/etc/systemd/system/<display-manager>.d/10-asustuf-eco-boot.conf`:
     `Wants=cardwired.service` e `After=cardwired.service`.
   Assim o `cardwired` (Type=dbus) aplica o modo antes de o display manager
   iniciar o greeter/KWin.
5. Reinicia (manual ou com `--reboot`).

## Fase 2 — verificação (depois do login)

Sem alterar o modo de forma permanente, o script coleta e registra PASS/FAIL:

- **Boot/ordem:** `cardwired` ativo e `ActiveEnterTimestampMonotonic` menor que
  o start do display manager e que a primeira linha do KWin do usuário no
  journal; journal do `cardwired` contém `Switched to Integrated` e não contém
  fallback para Hybrid.
- **cardwire:** modo `Integrated`, configs seguras, dGPU com `blocked=true`,
  acesso negado no processo do usuário (`/dev/nvidiactl`, `/dev/nvidia0`,
  `/dev/dri/card1`, `/dev/dri/renderD129`, `nvidia-smi`), `nvidia-powerd`
  parado.
- **Sessão/KWin:** KWin no renderer Intel, saída `eDP-1` habilitada no
  `kscreen-doctor`, painel conectado na iGPU, brilho > 0, journal do KWin do
  usuário sem `There are no outputs`, `Atomic commit failed`, `EACCES`,
  `EGL_BAD_CONTEXT` ou reset de camada.
- **D3cold:** consulta `cardwire gpu <id> --power` via D-Bus do daemon (o
  processo root do teste é bloqueado pelo eBPF para ler o sysfs) até `D3cold`
  (padrão 45 s, polling de 2 s). Salva amostras e `cardwire gpu <id> --lsof`,
  verificando que KWin/Xwayland/RDD/Plasma não estão entre os seguradores.
- **Kernel:** `dmesg` completo do boot filtrado pelos ruídos benignos
  conhecidos; qualquer `NVRM: Xid`, `nvGpuOpsReportFatalError`, UVM fatal,
  `BUG`/`Oops`/`ACPI Error` (fora o `SEN2` conhecido) reprova.
- **Suspensão opcional (`--with-suspend`):** `rtcwake -m mem -s 30`, confere
  RTC/wake, KWin preservado, painel iGPU/kscreen, renderer Intel, sem erros de
  saída, `cardwire` Integrated bloqueado e D3cold de volta após acordar, sem
  anomalias críticas de kernel desde antes da suspensão.
- **Estabilidade final:** o KWin inicial continua o mesmo, painel iGPU,
  kscreen ok e journal sem erros de saída.

## Limpeza e restauração (sempre)

Executada no final da verificação, em falha ou em `--abort`:

1. para o `cardwired`;
2. remove (ou restaura, se existia antes) os drop-ins temporários e roda
   `daemon-reload`;
3. restaura `enabled`/`active` originais do `cardwired`;
4. restaura `/etc/cardwire` e `/var/lib/cardwire` do snapshot (e confere o
   digest; nunca deixa `mode.json` restaurado em Integrated/Smart);
5. restaura `nvidia-powerd` e o brilho basal;
6. confere a sessão (KWin vivo, painel iGPU, brilho > 0).

## Resultado do 1º run (2026-12-28, boot `6afcc1fa`, log `eco-boot-20261228-151737`)

**Eco no boot validado:** o `cardwired` iniciou antes do display manager e a
dGPU atingiu **D3cold já na primeira leitura** após o login.

- **Ordem de boot:** `cardwired` ativo em **5,623 s** (monotônico), antes do
  `plasmalogin.service` em **5,644 s** e da primeira linha do KWin do usuário
  em **15,471 s**; journal do `cardwired` com `Switched to Integrated` e sem
  fallback para Hybrid.
- **cardwire:** modo `Integrated`, `experimental-nvidia-block=true`,
  `battery-auto-switch=false`, dGPU `blocked=true`; processo do usuário recebeu
  `ENOENT` em `/dev/nvidiactl`, `/dev/nvidia0` e `/dev/dri/renderD129`,
  `nvidia-smi` retornou rc 9; `nvidia-powerd` ficou `inactive`.
- **Sessão:** KWin PID 2053 no renderer `Intel / Mesa Intel(R) Graphics
  (RPL-P)`, saída `eDP-1` habilitada no `kscreen-doctor`, painel em
  `card1-eDP-1` (iGPU), brilho 11%, sem erros de saída no journal do usuário.
- **D3cold:** `cardwire gpu 1 --power` = **D3cold** em `t=0,0 s`; o `lsof` do
  daemon mostrou apenas o próprio `cardwired` (nenhum processo da sessão).
- **Kernel:** 0 anomalias críticas, 0 Xid, 0 avisos, 11 linhas benignas
  conhecidas.
- **Limpeza/restauração:** toda PASS (arquivos de cardwire, drop-ins,
  `cardwired` disabled/inactive, `nvidia-powerd` active, brilho 11%, sessão
  intacta).

O relatório desse run saiu `completed_with_failures` com **27 PASS / 2 FAIL**,
mas os dois FAIL eram **bugs do verificador**, não do sistema:

1. `boot.ordem_*` comparava `ActiveEnterTimestampMonotonic` do systemd (em
   **microssegundos**) com o timestamp do journal (em **segundos**);
2. `cardwire.acesso_negado` testava `/dev/dri/card1` fixo, mas neste boot
   `card1` é a **iGPU** (a dGPU é `card0`; o teste agora usa `card`/`render`/
   `nvidia_minor` vindos do `cardwire list`).

Os dois verificadores foram corrigidos (e cobertos pelo `--self-test`, 13
PASS); a evidência bruta do run acima confirma que o bloqueio e a ordem de boot
estavam corretos.

## Limitações e próximos passos

- O teste **não deixa o Eco permanente**: para o produto, será necessário um
  instalador/opção que mantenha os drop-ins e o `cardwired` habilitado (e o
  `mode.json` em Integrated) ou uma política equivalente.
- Após a restauração, o KWin que subiu em Integrated continua sem a dGPU até
  logout/reboot; a configuração já está restaurada.
- Próximo passo: teste em bateria (troca física AC↔bateria, política,
  perfil Quiet/Integrated, suspensão e consumo).

## Saída esperada

- `status`: `passed`, `completed_with_failures`, `failed` ou `aborted`.
- `report.md` com resumo, tabela de resultados, destaques (tempo até D3cold,
  seguradores do lsof), snapshot original, drop-ins e observações.
- `report.json` com todos os dados brutos e `artifacts/` com dumps de journal,
  dmesg, resultados numerados e snapshot em `snapshot/`.
