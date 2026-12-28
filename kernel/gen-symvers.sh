#!/bin/sh
# Gera nvidia.symvers para construir asustufmux.ko contra nvidia.ko sem a
# árvore de código-fonte da NVIDIA.
#
# Adaptado de predator-mux/kernel/gen-symvers.sh (MIT).  Um módulo out-of-tree
# que usa um símbolo exportado por outro módulo precisa desse símbolo em um
# Module.symvers; com CONFIG_MODVERSIONS o CRC vai para __versions e é
# comparado no carregamento.  Por isso o CRC é lido do nvidia.ko instalado, e
# não chutado.  Sem MODVERSIONS, __crc_<símbolo> não existe e 0 é a resposta
# correta.  O símbolo usado é nvidia_get_rm_ops (dos módulos open kernel).
#
# Uso: gen-symvers.sh [arquivo-saída] [release-do-kernel]
set -e

OUT=${1:-$(dirname -- "$0")/nvidia.symvers}
KVER=${2:-$(uname -r)}
SYM=nvidia_get_rm_ops
MOD=nvidia

find_module() {
    modinfo -k "$KVER" -n "$MOD" 2>/dev/null && return 0
    for d in extramodules updates kernel/drivers/video kernel/drivers/gpu/drm/nvidia; do
        for e in "" .zst .xz .gz; do
            p="/lib/modules/$KVER/$d/$MOD.ko$e"
            [ -f "$p" ] && { printf '%s\n' "$p"; return 0; }
        done
    done
    return 1
}

decompress_to() {
    case "$1" in
        *.zst) zstd -dcq   -- "$1" > "$2" ;;
        *.xz)  xz   -dc    -- "$1" > "$2" ;;
        *.gz)  gzip -dc    -- "$1" > "$2" ;;
        *)     cat         -- "$1" > "$2" ;;
    esac
}

crc=0x00000000
if KO=$(find_module); then
    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT INT TERM
    if decompress_to "$KO" "$TMP/$MOD.ko" 2>/dev/null; then
        # Campo 1 é o valor do símbolo; para __crc_* é o próprio CRC.
        v=$(nm -- "$TMP/$MOD.ko" 2>/dev/null \
            | awk -v s="__crc_$SYM" '$NF == s { print $1; exit }')
        if [ -n "$v" ]; then
            crc="0x$(printf '%s' "$v" | tr 'A-F' 'a-f' | sed 's/^0*\(........\)$/\1/')"
            echo "gen-symvers: CRC de $SYM = $crc (de $KO)" >&2
        else
            echo "gen-symvers: $KO não exporta __crc_$SYM; kernel sem MODVERSIONS, CRC 0 é o correto" >&2
        fi
    else
        rm -f "$TMP/$MOD.ko"
        echo "gen-symvers: AVISO - falha ao descompactar $KO (zstd/xz/gzip ausente?); usando CRC 0" >&2
    fi
    # Recusa adivinhar se o módulo existe mas não exporta o que precisamos.
    if ! nm -- "$TMP/$MOD.ko" 2>/dev/null | grep -q "__ksymtab_$SYM"; then
        echo "gen-symvers: AVISO - $KO não exporta $SYM." >&2
        echo "gen-symvers: asustufmux exige os módulos open kernel da NVIDIA;" >&2
        echo "gen-symvers: o driver somente proprietário não exporta esse símbolo." >&2
    fi
else
    echo "gen-symvers: AVISO - nenhum $MOD.ko encontrado para o kernel $KVER." >&2
    echo "gen-symvers: gravando CRC 0; o módulo compila mas pode não carregar." >&2
fi

printf '%s\t%s\t%s\tEXPORT_SYMBOL\t\n' "$crc" "$SYM" "$MOD" > "$OUT"
echo "gen-symvers: gravado $OUT" >&2
