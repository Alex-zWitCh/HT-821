SHELL := /bin/sh
SHA := $(shell git rev-parse --short HEAD 2>/dev/null)

# SLEEP variant: swapped GP1/GP2, sleep in off state, stepping disabled,
# long press 800 ms -> fixed ~3% level.
SLEEP_DEFS = -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1

.PHONY: all build base sleep test test-base test-sleep release clean

all: build

build: base sleep

base:
	mkdir -p build
	gpasm -p12f508 -o build/base.hex src/main.asm

sleep:
	mkdir -p build
	gpasm -p12f508 $(SLEEP_DEFS) -o build/sleep.hex src/main.asm

test: test-base test-sleep

test-base: base
	python3 tests/regression.py build/base.cod

test-sleep: sleep
	python3 tests/regression_sleep.py build/sleep.cod

# Build artifacts named after the current commit (run after committing).
release:
	mkdir -p build
	@test -n "$(SHA)" || (echo "error: not a git repository" >&2; exit 1)
	gpasm -p12f508 -o build/firmware-base-$(SHA).hex src/main.asm
	gpasm -p12f508 $(SLEEP_DEFS) -o build/firmware-sleep-$(SHA).hex src/main.asm
	@echo "Built build/firmware-base-$(SHA).hex and build/firmware-sleep-$(SHA).hex"

clean:
	rm -rf build
