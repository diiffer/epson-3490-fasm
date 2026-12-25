# Scanline · Этап 2 · От скана A4 до пикселей

[Обзор Scanline](https://github.com/diiffer/epson-3490-fasm/tree/main) · [План](PLAN.md) · [Предыдущая ветка](https://github.com/diiffer/epson-3490-fasm/tree/stage-1) · [Дальше →](https://github.com/diiffer/epson-3490-fasm/tree/stage-3)

Клиент сохраняет TIFF и готовит PPM. Программа на FASM последовательно переводит RGB в оттенки серого и применяет порог.

**Как проверить**

В контейнере выполни `make demo` и сравни значения двух PGM с таблицей ниже.

## Обработка изображения

В корне проекта на Mac выполни `./run_fasm.sh`. В открывшемся контейнере запусти

```bash
make test
make demo
```

Демонстрация создаёт два файла из тестовой картинки и выводит значения пикселей по строкам слева направо.

| Файл | Значения |
|---|---|
| build/gray.pgm | 76 149 28 0 255 128 |
| build/binary.pgm | 0 255 0 0 255 255 |

Для своего файла в контейнере используй команды

```bash
./build/scan scans/input.ppm scans/gray.pgm
./build/scan scans/input.ppm scans/binary.pgm 128
```

Входной файл должен содержать одно изображение PPM P6 с максимумом 255 и одним разделителем после него. TIFF от ScannerCheck сначала нужно преобразовать в P6. Выход — PGM P5. Программа сохраняет комментарии заголовка и отказывается перезаписывать существующие файлы.

[Core/main.asm](Core/main.asm) открывает файл и отображает его в память через mmap с MAP_PRIVATE. [Core/ppm.asm](Core/ppm.asm) проверяет размеры и длину растра. [grayscale.asm](ImageProcessing/grayscale.asm) вычисляет `(77*R + 150*G + 29*B) >> 8`. Один байт результата записывается вместо трёх уже прочитанных байтов RGB, поэтому можно использовать тот же буфер. Если задан порог от 0 до 255, [threshold.asm](ImageProcessing/threshold.asm) оставляет белыми пиксели с яркостью не меньше порога, остальные становятся чёрными.

Программа использует системные вызовы Linux x86-64. C нужен только для генерации входных данных и независимой проверки результата в тестах.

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

## Сканирование A4 и обработка на FASM

В терминале macOS из корня проекта собери обе утилиты и запусти сканирование листа 210 × 297 мм при 300 dpi.

```bash
mkdir -p build
swiftc Tools/ScannerCheck.swift -o build/scanner-check
swiftc -O Tools/ToPPM.swift -o build/to-ppm
./build/scanner-check a4
```

После успешного сканирования в zsh выбери последний TIFF A4 и запусти оба режима. ToPPM сохраняет рядом с оригиналом файл P6 в sRGB.

```zsh
files=(scans/a4-*.tiff(om[1]))
base=${files[1]:r}
./build/to-ppm "$base.tiff"
./run_fasm.sh make build/scan
./run_fasm.sh ./build/scan "$base.ppm" "$base-gray.pgm"
./run_fasm.sh ./build/scan "$base.ppm" "$base-bw.pgm" 128
```

Результаты остаются в scans/. Для повторной обработки того же PPM укажи новые имена выходных файлов.
