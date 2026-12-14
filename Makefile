SHELL := /bin/sh
SHA := $(shell git rev-parse --short HEAD 2>/dev/null)

# SLEEP variant: swapped GP1/GP2, sleep in off state, stepping disabled,
# long press 800 ms -> fixed ~3% level.
SLEEP_DEFS = -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1
# AUTO variant: SLEEP plus automatic timeouts (100% 1 h, 50% 2 h,
# 3% and red-light 20 h).  The _TEST build compresses hours into seconds.
AUTO_DEFS  = $(SLEEP_DEFS) -DOPT_TIMEOUT=1
AUTO_TEST_DEFS = $(AUTO_DEFS) -DOPT_TIMER_TEST=1

.PHONY: all build base sleep auto auto_test test test-base test-sleep test-auto release clean

all: build

build: base sleep auto

base:
	mkdir -p build
	gpasm -p12f508 -o build/base.hex src/main.asm

sleep:
	mkdir -p build
	gpasm -p12f508 $(SLEEP_DEFS) -o build/sleep.hex src/main.asm

auto:
	mkdir -p build
	gpasm -p12f508 $(AUTO_DEFS) -o build/auto.hex src/main.asm

auto_test:
	mkdir -p build
	gpasm -p12f508 $(AUTO_TEST_DEFS) -o build/auto_test.hex src/main.asm

test: test-base test-sleep test-auto

test-base: base
	python3 tests/regression.py build/base.cod

test-sleep: sleep
	python3 tests/regression_sleep.py build/sleep.cod

test-auto: auto_test
	python3 tests/regression_auto.py build/auto_test.cod

# Build artifacts named after the current commit (run after committing).
release:
	mkdir -p build
	@test -n "$(SHA)" || (echo "error: not a git repository" >&2; exit 1)
	gpasm -p12f508 -o build/firmware-base-$(SHA).hex src/main.asm
	gpasm -p12f508 $(SLEEP_DEFS) -o build/firmware-sleep-$(SHA).hex src/main.asm
	gpasm -p12f508 $(AUTO_DEFS) -o build/firmware-auto-$(SHA).hex src/main.asm
	@echo "Built build/firmware-{base,sleep,auto}-$(SHA).hex"

clean:
	rm -rf build
