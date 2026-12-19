obj-m := ov7251.o
KVER ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVER)/build
all modules:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
