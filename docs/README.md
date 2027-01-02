# Documentação do driver / Driver documentation

Documentação técnica do driver `asus-tuf-control` (`asustufmux`), em português
do Brasil. Esta página é um índice bilíngue (PT/EN).

Technical documentation for the `asus-tuf-control` driver (`asustufmux`), in
Brazilian Portuguese. This page is a bilingual (PT/EN) index.

| Documento | Português | English |
|---|---|---|
| [arquitetura.md](arquitetura.md) | Arquitetura do módulo, sequência RM, travas de segurança e ABI. | Module architecture, RM sequence, safety locks and ABI. |
| [validacao.md](validacao.md) | Resultados de validação e matriz de testes do driver. | Driver validation results and test matrix. |
| [recuperacao.md](recuperacao.md) | O que fazer se a tela apagar ou uma troca de MUX falhar. | Recovery steps if the screen goes off or a MUX switch fails. |
| [indice-evidencias.md](indice-evidencias.md) | Índice de evidências (ACPI, EDID, WMI, referências upstream). | Evidence index (ACPI, EDID, WMI, upstream references). |
| [verificacao-futura.md](verificacao-futura.md) | Verificações futuras e limitações conhecidas do driver. | Future checks and known driver limitations. |

Outros caminhos / Other paths:

- `data/linux/` — logs de validação no Linux / Linux validation logs.
- `../README.md` — README do driver (PT) / [English](../README.en.md).
- `../bin/asustuf-mux-selftest` — testes sem root do gate de compatibilidade / rootless compatibility gate tests.
