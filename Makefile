CC = gcc
CFLAGS = -std=c11 -g -Wall -Wextra -Wpedantic

.PHONY: all test demo clean
all: build/server build/scan build/smoke build/test.ppm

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

test: all build/median-ref build/reference build/scan-pause build/server-pause
	./build/smoke > build/test.txt
	grep -Fx 'FASM x86-64 OK' build/test.txt
	test "$$(wc -c < build/test.ppm)" -eq 29
	bash Tests/test.sh
	timeout 15 bash Tests/cancel.sh
	timeout 15 bash Tests/disconnect.sh

demo: build/gray.pgm build/binary.pgm
	od -An -tu1 -j11 build/gray.pgm
	od -An -tu1 -j11 build/binary.pgm

build/gray.pgm: build/scan build/test.ppm
	./build/scan build/test.ppm $@.tmp && mv $@.tmp $@

build/binary.pgm: build/scan build/test.ppm
	./build/scan build/test.ppm $@.tmp 128 && mv $@.tmp $@

clean:
	rm -f build/bounds.o build/deskew.o build/background.o build/median-ref build/server build/server.o build/server-pause
	rm -f build/scan-pause build/pause.o
	rm -f build/gray.pgm.tmp build/binary.pgm.tmp
	rm -f build/main.o build/grayscale.o build/threshold.o build/median.o build/scan build/reference build/gray.pgm build/binary.pgm
	rm -f build/smoke build/smoke.o build/fixture build/test.ppm build/test.ppm.tmp build/test.txt

build/main.o: Core/main.asm Core/ppm.asm Core/workers.asm | build
	fasm $< $@

build/%.o: ImageProcessing/%.asm | build
	fasm $< $@

build/scan: build/main.o build/grayscale.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/reference: Tests/reference.c | build
	$(CC) $(CFLAGS) $< -o $@

build/pause.o: Tests/pause.asm | build
	fasm $< $@

build/scan-pause: build/main.o build/pause.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/server.o: Core/server.asm Core/protocol.asm Core/workers.asm | build
	fasm $< $@

build/server: build/server.o build/bounds.o build/deskew.o build/background.o build/grayscale.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/server-pause: build/server.o build/bounds.o build/deskew.o build/background.o build/pause.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/median-ref: Tests/median.c | build
	$(CC) $(CFLAGS) -O2 $< -o $@
