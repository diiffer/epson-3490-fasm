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

test: all build/server-idle build/median-ref build/reference build/scan-pause build/server-pause build/chain-pause
	./build/smoke > build/test.txt
	grep -Fx 'FASM x86-64 OK' build/test.txt
	test "$$(wc -c < build/test.ppm)" -eq 29
	bash Tests/test.sh
	timeout 15 bash Tests/cancel.sh
	timeout 15 bash Tests/disconnect.sh
	timeout 10 bash Tests/disconnect.sh owner
	timeout 15 bash Tests/disconnect.sh chain
	timeout 15 bash Tests/disconnect.sh batch
	timeout 3 bash Tests/session.sh

demo: build/gray.pgm build/binary.pgm
	od -An -tu1 -j11 build/gray.pgm
	od -An -tu1 -j11 build/binary.pgm

build/gray.pgm: build/scan build/test.ppm
	./build/scan build/test.ppm $@.tmp && mv $@.tmp $@

build/binary.pgm: build/scan build/test.ppm
	./build/scan build/test.ppm $@.tmp 128 && mv $@.tmp $@

clean:
	rm -f build/book.o build/photos.o build/histogram.o build/local.o build/blank.o build/server-idle build/server-idle.o build/bounds.o build/deskew.o build/background.o build/median-ref build/server build/server.o build/server-pause
	rm -f build/scan-pause build/pause.o build/chain-pause build/chain-pause.o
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

SERVER_SRC = Core/server.asm Core/batch.asm Core/pipeline.asm Core/protocol.asm Core/session.asm Core/relay.asm Core/workers.asm
SERVER_LIBS = build/book.o build/photos.o build/histogram.o build/local.o build/blank.o build/bounds.o build/deskew.o build/background.o
build/server-idle.o: $(SERVER_SRC) | build
	fasm -d TEST_IDLE=1 $< $@

build/server-idle: build/server-idle.o $(SERVER_LIBS) build/grayscale.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/server.o: $(SERVER_SRC) | build
	fasm $< $@

build/server: build/server.o $(SERVER_LIBS) build/grayscale.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/server-pause: build/server.o $(SERVER_LIBS) build/pause.o build/threshold.o build/median.o
	ld -z noexecstack $^ -o $@

build/chain-pause.o: Tests/pause.asm | build
	fasm -d PIPE_TEST=1 $< $@

build/chain-pause: build/server.o $(SERVER_LIBS) build/grayscale.o build/chain-pause.o build/median.o
	ld -z noexecstack $^ -o $@

build/median-ref: Tests/median.c | build
	$(CC) $(CFLAGS) -O2 $< -o $@


# Отдельная диагностика. В основном приложении libusb не нужна.
.PHONY: test-usb test-usb-fasm epson-usb
test-usb: | build
	$(CC) $(CFLAGS) Tests/epson.c -o build/check-usb
	./build/check-usb

build/epson.o: Core/epson.asm | build
	fasm $< $@

test-usb-fasm: build/epson.o
	$(CC) $(CFLAGS) -DUSE_FASM Tests/epson.c $< -Wl,-z,noexecstack -o build/check-usb-fasm
	./build/check-usb-fasm

USB_FLAGS ?= $(shell pkg-config --cflags --libs libusb-1.0)
epson-usb: | build
	$(CC) $(CFLAGS) Tools/EpsonUSB.c $(USB_FLAGS) -o build/epson-usb


.PHONY: epson-usb-fasm
epson-usb-fasm: build/epson.o
	$(CC) $(CFLAGS) -DUSE_FASM Tools/EpsonUSB.c $< $(USB_FLAGS) -Wl,-z,noexecstack -o build/epson-usb-fasm
