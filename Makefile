CC = gcc
CFLAGS = -std=c11 -g -Wall -Wextra -Wpedantic

.PHONY: all test demo clean
all: build/smoke build/test.ppm

build:
	mkdir -p build

build/smoke.o: Tests/smoke.asm | build
	fasm $< $@

build/smoke: build/smoke.o
	ld -z noexecstack $< -o $@

build/fixture: Tests/fixture.c | build
	$(CC) $(CFLAGS) $< -o $@

build/test.ppm: build/fixture
	./build/fixture > $@.tmp && mv $@.tmp $@

test: all
	./build/smoke > build/test.txt
	grep -Fx 'FASM x86-64 OK' build/test.txt
	test "$$(wc -c < build/test.ppm)" -eq 29

demo: all
	./build/smoke

clean:
	rm -f build/smoke build/smoke.o build/fixture build/test.ppm build/test.ppm.tmp build/test.txt
