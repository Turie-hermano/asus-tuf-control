# Brilho por modo do MUX (dois níveis)

No Windows, o FX507VV mantinha **um nível de brilho por modo do MUX**: ao
trocar entre iGPU e dGPU, restaurava o último brilho usado naquele modo. No
Linux o hardware expõe um único backlight firmware
(`nvidia_wmi_ec_backlight`) via WMI `NvWmiBrightness` (`NvGetSetBrightnessLevel`
e `NvGetSetBrightnessSource`); o `i915` não registra `intel_backlight` e o
`nvidia-modeset` usa o ACPI/WMI. O KWin, por sua vez, vê eDP-1 (iGPU) e eDP-2
(dGPU) como outputs diferentes, com configuração própria em
`~/.config/kwinoutputconfig.json`.

Para reproduzir o comportamento do Windows e evitar que a troca de MUX
“herde” o brilho errado (ou brigue com o KWin), o projeto passou a manter
**dois valores** no estado `/var/lib/asustuf-mux/brightness.json`:

```json
{
  "schema": 1,
  "modes": {
    "igpu": {"pct": 50, "updated_iso": "..."},
    "dgpu": {"pct": 80, "updated_iso": "..."}
  }
}
```

## Fluxo na troca de MUX (`bin/asustuf-mux-switch`)

1. Antes da janela escura: `asustuf-brightness record <modo_origem>` lê o
   percentual atual do EC e grava na chave do modo de origem.
2. Depois da troca: `asustuf-brightness target <modo_destino> --fallback <pct>`
   lê o **bruto do EC antes de escrever** (fica no log como diagnóstico de se
   o firmware já restaurou o valor daquele modo), escolhe o último valor salvo
   do modo de destino e, se ainda não houver valor salvo para ele, usa o
   percentual atual e passa a persisti-lo.
3. O script aplica o percentual escolhido em todos os backlights graváveis.
4. Em falha/reversão de emergência, aplica de volta o percentual do modo de
   origem.

Na primeira troca para um modo sem valor salvo, o comportamento é preservar o
percentual atual (sem salto); a partir daí cada modo tem o seu próprio valor.

## Ferramenta e integrações

```sh
./bin/asustuf-brightness status [--json]
./bin/asustuf-brightness current [--json]
./bin/asustuf-brightness record <igpu|dgpu> [--json]
./bin/asustuf-brightness target <igpu|dgpu> --fallback N [--json]
sudo ./bin/asustuf-brightness set <igpu|dgpu> <pct> [--apply] [--json]
sudo ./bin/asustuf-brightness apply <pct> [--json]
./bin/asustuf-brightness --self-test
```

- `asustuf-helper brightness status|record <modo>|set <modo> <pct> [--apply]|apply <pct>`
  expõe a mesma ferramenta ao software privilegiado;
- o daemon inclui `brightness` no snapshot de status (backlights, percentual
  atual do EC e os dois valores salvos);
- o estado é gravado com permissão de leitura pública (644) para o daemon/UI
  poderem exibir os dois valores; escrita é root.

## Limitações e verificação

- Se o EC/firmware já restaurar sozinho o valor por modo, o log
  `brightness: bruto do EC após a troca` mostrará isso; o script ainda aplica o
  valor salvo para garantir consistência.
- O KWin/PowerDevil pode gravar o brilho por output (eDP-1/eDP-2) no seu
  próprio config; um teste de MUX real deve confirmar que não há disputa
  depois da troca. O laboratório noturno já mede o brilho a cada checagem de
  saúde e restaura o basal; o MUX switch agora registra os dois lados.
- O bug de brilho do 1º run noturno (queda para 1%) era outro: ociosidade do
  PowerDevil, já tratada com inibição real + piso temporário no laboratório.
