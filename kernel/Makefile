# Constrói asustufmux.ko contra o kernel alvo (KDIR).
#
# Adaptado de predator-mux/kernel/Makefile (MIT).  Pontos que importam:
#   - MDIR é o diretório deste Makefile, não o cwd de quem chamou.
#   - LLVM=1 é lido do .config do kernel alvo (não do kernel em execução),
#     para que um build DKMS para outro kernel use o toolchain correto.
#   - nvidia.symvers é gerado (gen-symvers.sh) porque o CRC de
#     nvidia_get_rm_ops tem de casar com o nvidia.ko do kernel alvo em
#     kernels com CONFIG_MODVERSIONS.

obj-m := asustufmux.o

MDIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
KVER ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVER)/build
SYMVERS := $(MDIR)/nvidia.symvers

LLVM_FLAG := $(shell grep -qs '^CONFIG_CC_IS_CLANG=y' $(KDIR)/.config && echo LLVM=1)

all: $(SYMVERS)
	$(MAKE) -C $(KDIR) M=$(MDIR) $(LLVM_FLAG) \
		KBUILD_EXTRA_SYMBOLS=$(SYMVERS) modules

# Regerado sempre que o script for mais novo, para um upgrade de driver não
# deixar um CRC antigo para trás.
$(SYMVERS): $(MDIR)/gen-symvers.sh
	sh $(MDIR)/gen-symvers.sh $(SYMVERS) $(KVER)

symvers:
	sh $(MDIR)/gen-symvers.sh $(SYMVERS) $(KVER)

clean:
	$(MAKE) -C $(KDIR) M=$(MDIR) $(LLVM_FLAG) clean
	rm -f $(SYMVERS)

.PHONY: all clean symvers
