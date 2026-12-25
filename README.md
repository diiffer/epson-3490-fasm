# Scanline · Этап 1 · Диагностика Epson

[Обзор Scanline](https://github.com/diiffer/epson-3490-fasm/tree/main) · [План](PLAN.md) · [Дальше →](https://github.com/diiffer/epson-3490-fasm/tree/stage-2)

Проверяем, видит ли macOS планшетный сканер, и готовим среду Linux AMD64 для FASM.

**Как проверить**

Запусти `./run_fasm.sh make test`. Для проверки ассемблера подключать Epson не нужно.

## FASM

Открой терминал macOS в корне проекта. При установленном Docker Desktop выполни

```bash
./run_fasm.sh make test
```

Первый запуск собирает образ epson-fasm. Команда без аргументов открывает Bash в /scanner. Папка проекта примонтирована с Mac. Контейнер удаляется при выходе, файлы проекта остаются. После изменения Dockerfile пересобери образ командой `./run_fasm.sh --build`.

Внутри контейнера для проверки с нуля и отладки выполни

```bash
make clean
make test
gdb build/smoke
```

В GDB для Tests/smoke.asm

```text
break *(_start+5)
run
info registers
continue
quit
```

Обёртка из лабораторных подключается к QEMU уже на первой инструкции. В этом примере вторая инструкция начинается со смещения 5 байт.

Ожидаемый вывод — FASM x86-64 OK. Генератор Tests/fixture.c создаёт build/test.ppm размером 3 × 2 пикселя. Верхний ряд — красный, зелёный, синий. Нижний — чёрный, белый, серый (128).

## Проверка Epson на Mac

Закрой другие программы сканирования, проверь транспортный фиксатор и положи тестовый лист. Из корня проекта в терминале macOS выполни

```bash
mkdir -p build
swiftc Tools/ScannerCheck.swift -o build/scanner-check
./build/scanner-check info
```

Режим info открывает сессию и выводит возможности. Команда `./build/scanner-check preview` запускает обзор. Команда `./build/scanner-check scan` запрашивает цветной TIFF 300 dpi с участка 3 × 3 дюйма. Файлы в scans/ исключены из Git. При скрежете или упоре каретки выключи питание и проверь механику.
