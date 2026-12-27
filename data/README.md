# data/

Somente os logs de validação no Linux em `data/linux/` são versionados neste
repositório:

- `data/linux/preflight-pass-cachyos.log`: saída do preflight read-only (PASS).
- `data/linux/switch-20261227-164143-dgpu-sucesso.log`: troca ao vivo iGPU→dGPU.
- `data/linux/switch-20261227-164519-igpu-sucesso.log`: troca ao vivo dGPU→iGPU.
- `data/linux/switch-20261227-falha-variavel-nao-definida.log`: primeiro teste
  (falhou antes do RM por bug de variável no script; já corrigido).

A coleta bruta feita no Windows/ASUS (`acpi/`, `wmi/`, `nvidia/`, `system/`,
`registry/`, `hardware/`, `edid/`), bem como a cópia local do Armoury Crate em
`armoury-crate/`, **não é versionada** neste fork público: são dados
específicos da máquina (registro, SMBIOS, EDID, ACPI, inventário de drivers),
incluem material proprietário da ASUS e somam centenas de MB. Ela permanece na
cópia local do projeto e é referenciada em `docs/indice-evidencias.md` como
evidência local.

Os logs em `data/linux/` não contêm chaves, tokens ou senhas; apenas DMI, IDs de
painel/EDID públicos do modelo, saídas do RM e mensagens de controle.
