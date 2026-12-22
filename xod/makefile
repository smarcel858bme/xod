# (C) Marcell Slyuch, 2026
#
# Build XOD: needs only gcc and make on Linux (C standard library + libm).
#
#   make          build the daemon: build/xod
#   make test     build and run the unit tests (tests/run_tests.sh, no hardware)
#   make clean    remove build/
#
# Run from the repository root:  sudo ./build/xod -o out.csv -m 1

CC      = gcc
CFLAGS  ?= -std=gnu11 -Wall -Wextra -O2
LDLIBS  := -lm

SRC := src/xod.c \
       $(wildcard src/core/*.c) \
       $(wildcard src/io/*.c) \
       $(wildcard src/util/*.c)
HDR := $(wildcard src/*.h src/core/*.h src/io/*.h src/util/*.h)

.PHONY: all test clean

all: build/xod

build/xod: $(SRC) $(HDR)
	@mkdir -p build
	$(CC) $(CFLAGS) -Isrc -o $@ $(SRC) $(LDLIBS)

test:
	bash tests/run_tests.sh

clean:
	rm -rf build