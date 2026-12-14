.PHONY: all build test clean

all: build

build:
	mkdir -p build
	gpasm -p12f508 -o build/firmware.hex src/main.asm

test: build
	python3 tests/regression.py build/firmware.cod

clean:
	rm -rf build
