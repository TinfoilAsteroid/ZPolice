# Z-Police's Pi accelerator in C (docs/PI_HOWTO.md).  On a Pi:  make  then  ./piaccel
# -ffp-contract=off: no fused multiply-add, so the maths rounds as Python's (the list byte for byte city.py's).
# make static: linked statically, to copy to a Pi that can't compile it (the old NextPi). On AlpineNext: make.
CC ?= gcc
CFLAGS ?= -O2 -Wall -Wextra -std=c99 -D_POSIX_C_SOURCE=200809L -ffp-contract=off
SRC = main.c protocol.c accel.c city.c figs.c fill.c spi.c pipe.c

piaccel: $(SRC) piaccel.h
	$(CC) $(CFLAGS) -o $@ $(SRC) -lm

static: $(SRC) piaccel.h
	$(CC) $(CFLAGS) -static -o piaccel $(SRC) -lm

clean:
	rm -f piaccel piaccel.exe

.PHONY: clean static
