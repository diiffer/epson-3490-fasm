# syntax=docker/dockerfile:1
FROM --platform=$BUILDPLATFORM ubuntu:24.04 AS emulator
RUN apt-get update && apt-get install -y --no-install-recommends qemu-user-static

FROM ubuntu:22.04

RUN apt-get update && apt-get install -y \
    fasm \
    make \
    gdb \
    gcc \
    gcc-multilib \
    libc6-dev \
    && rm -rf /var/lib/apt/lists/*


COPY --from=emulator /usr/bin/qemu-x86_64-static /usr/bin/qemu-i386-static /usr/local/bin/

COPY --chmod=755 <<'GDB_WRAPPER' /usr/local/bin/gdb
#!/bin/sh
exec /usr/bin/gdb -ix /usr/local/share/fasm-gdb.py "$@"
GDB_WRAPPER

COPY <<'GDB_PY' /usr/local/share/fasm-gdb.py
import atexit
import os
import subprocess
import tempfile
import time

import gdb


class RunX86(gdb.Command):
    def __init__(self):
        super().__init__("run", gdb.COMMAND_RUNNING)
        self.process = None
        self.directory = None
        atexit.register(self.cleanup)

    def cleanup(self):
        if self.process is not None and self.process.poll() is None:
            self.process.kill()
            self.process.wait()
        if self.directory is not None:
            self.directory.cleanup()

    def invoke(self, args, from_tty):
        program = gdb.current_progspace().filename
        if not program:
            raise gdb.GdbError("Сначала укажи программу командой file.")
        if gdb.selected_inferior().connection is not None:
            gdb.execute("kill")
        self.cleanup()

        with open(program, "rb") as binary:
            header = binary.read(20)
        emulator = {
            (1, b"\x03\x00"): "qemu-i386-static",
            (2, b"\x3e\x00"): "qemu-x86_64-static",
        }.get((header[4], header[18:20])) if header.startswith(b"\x7fELF") else None
        if emulator is None:
            raise gdb.GdbError("Укажи 32- или 64-битную программу Linux x86 в формате ELF.")

        if args:
            gdb.execute("set args " + args)
        else:
            # GDB 12 показывает аргументы как строку в кавычках.
            current = gdb.execute("show args", to_string=True)
            args = current.split('"', 1)[1].rsplit('"', 1)[0]

        self.directory = tempfile.TemporaryDirectory(prefix="fasm-gdb-")
        socket = os.path.join(self.directory.name, "gdb.sock")
        self.process = subprocess.Popen([
            emulator, "-g", socket, os.path.abspath(program), *gdb.string_to_argv(args),
        ])
        try:
            for _ in range(100):
                if os.path.exists(socket):
                    break
                if self.process.poll() is not None:
                    raise gdb.GdbError("QEMU не смог запустить программу.")
                time.sleep(0.02)
            else:
                raise gdb.GdbError("QEMU не открыл отладочный сокет.")

            gdb.execute("target remote " + socket)
        except Exception:
            self.cleanup()
            raise
        gdb.execute("continue", from_tty=from_tty)


RunX86()
GDB_PY

WORKDIR /asm

CMD ["/bin/bash"]
