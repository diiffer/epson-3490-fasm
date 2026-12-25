# Scanline

**Сканирование, обработка документов и сборка PDF на macOS**<br>
Epson Perfection 3490 Photo · SwiftUI · FASM x86-64 · Linux в Docker

[Исходники 0.14.0](https://github.com/diiffer/epson-3490-fasm/tree/stage-13-batch) · [Руководство](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/README.md) · [Протокол SCAN v2](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/Docs/protocol.md) · [Этапы разработки](#этапы-разработки)

Scanline помогает превратить стопку листов в один документ. Можно снять страницы на Epson или открыть готовые изображения, выровнять текст, убрать тени от бумаги и проверить результат рядом с оригиналом. PDF редактируется в отдельной вкладке.

> В `main` находятся обзор проекта и исходники первого этапа. Для сборки приложения выбери **stage-13-batch**. Каждая ветка содержит рабочие материалы своего этапа и инструкцию по проверке.

## Запуск

Нужны macOS 14 или новее, Xcode с выбранным инструментарием и запущенный Docker Desktop с поддержкой Linux AMD64. Для захвата через «Захват изображений» нужен совместимый драйвер Epson. Готовые файлы можно обрабатывать без сканера.

```bash
git clone --branch stage-13-batch https://github.com/diiffer/epson-3490-fasm.git
cd epson-3490-fasm
./build_app.sh
open build/Scanline.app
```

Первая сборка загружает зависимости Docker. Приложение подписывается локально. Для проверки ядра выполни `./run_fasm.sh make test`.

## От листа до PDF

1. **Открой оригиналы.** ⌘O принимает TIFF, JPEG, PNG и HEIC. Для Epson выбери A4, 10 × 15 см или выдели область на обзоре планшета. Нажми ⌘R. Исходный TIFF сохраняется отдельно.
2. **Проверь один лист.** Выровняй строки, проверь границы и при необходимости поправь рамку. На вкладках доступны независимая отмена, поворот, масштаб, коррекция цвета и сравнение до и после обработки.
3. **Подбери фильтры.** Для печатного текста попробуй цепочку «Документ». Для карандашных пометок начни с «Полутонов», чтобы сохранить слабые линии.
4. **Открой очередь через ⌘J.** Добавь вкладки, файлы или папку. Для ручной смены листов включи «Серия». При включённых «Кнопках Epson» Start запускает следующий проход без дополнительного подтверждения. Дождись завершения предыдущего.
5. **Сохрани результат.** В режиме PNG страницы сразу записываются с номерами. Для PDF открой черновик через ⌘2, проверь порядок и нажми ⌘S. Вернуться к сканеру можно через ⌘1.

В редакторе PDF можно объединять документы, чередовать лицевые и оборотные стороны, переносить, дублировать, вращать и удалять страницы. Доступны извлечение в PDF, PNG и JPEG, разделение по диапазонам, интервалам, закладкам или примерному размеру.

## Как устроена обработка

```text
Epson → ImageCaptureCore ─┐
                         ├→ SwiftUI → кадр RGB8 → FASM → результат Gray8
TIFF / PNG / JPEG / HEIC ┘               ↓                  ↓
                                    оригинал          PNG / черновик PDF
```

[Приложение](https://github.com/diiffer/epson-3490-fasm/tree/stage-13-batch/App) управляет устройством, правками и экспортом. [Сервер](https://github.com/diiffer/epson-3490-fasm/tree/stage-13-batch/Core) выполняет фильтры в Linux x86-64. Одна цепочка передаёт исходный кадр один раз. После перевода в оттенки серого можно менять порядок медианы, очистки фона и бинаризации.

**Два уровня очереди.** Swift обрабатывает файлы последовательно. Внутри страницы [очередь на FASM](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/Core/batch.asm) распределяет полосы между 1–8 процессами. Родитель создаёт общую память через `mmap` и запускает дочерние процессы через `fork`. Кольцевой буфер вмещает 64 задания. Свободный процесс забирает следующую полосу. Доступ к очереди защищают `cmpxchg` и `futex`. Перед следующим проходом родитель ждёт завершения работников через `wait4`.

## Алгоритмы на FASM

| Операция | Как получается результат |
| --- | --- |
| [Оттенки серого](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/grayscale.asm) | Яркость равна целой части `(77R + 150G + 29B) / 256`. Деление заменено сдвигом на 8 бит. |
| [Медиана 3×3](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/median.asm) | Из девяти значений вокруг пикселя выбирается пятое по величине. Так исчезают одиночные точки шума. |
| [Удаление фона](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/background.asm) | Максимум яркости по горизонтали и вертикали на расстояниях 3, 8 и 16 пикселей задаёт местную белую точку. Яркость масштабируется относительно неё. |
| [Бинаризация](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/threshold.asm) | Значения ниже порога становятся чёрными, остальные белыми. Порог задаётся от 0 до 255. |
| [Границы](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/bounds.asm) | По четырём углам оценивается фон. Отличия по строкам и столбцам задают рамку. На белом планшете стоит проверить поля вручную. |
| [Выравнивание](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/deskew.asm) | Для точек перепада яркости сравниваются горизонтальные проекции. По найденному наклону в пределах ±10° Core Image поворачивает снимок. |
| [Пустая страница](https://github.com/diiffer/epson-3490-fasm/blob/stage-13-batch/ImageProcessing/blank.asm) | Лист пропускается, если не более 0,01% точек темнее 190 и не более 1% темнее 235. Пропущенный лист с бледным текстом можно вернуть повторной обработкой. |

## Хранение и ограничения

- В версии 0.14.0 контейнер работает с отключённой внешней сетью. TCP используется внутри контейнера, а приложение передаёт данные через стандартные потоки Docker. Для сеанса создаётся временный ключ.
- Сканирование и экспорт оригиналов доступны без запущенного Docker. Для FASM нужен Docker Desktop. Ограничение кадра RGB8 составляет 128 МиБ. Для A4 подойдут 300 или 600 dpi.
- После сна очередь остаётся на паузе. Прерванное сканирование запускается заново. Очередь действует до выхода, черновик PDF можно восстановить после сбоя.
- Обрезка PDF скрывает содержимое за рамкой. Для удаления конфиденциальных данных она непригодна. При экспорте могут потеряться подписи, интерактивные формы и аннотации.

## Этапы разработки

| Ветка | Задача |
| --- | --- |
| [stage-1](https://github.com/diiffer/epson-3490-fasm/tree/stage-1) | Диагностика Epson |
| [stage-2](https://github.com/diiffer/epson-3490-fasm/tree/stage-2) | От скана A4 до пикселей |
| [stage-3](https://github.com/diiffer/epson-3490-fasm/tree/stage-3) | Параллельная обработка строк |
| [stage-4](https://github.com/diiffer/epson-3490-fasm/tree/stage-4) | Обмен кадрами и медианный фильтр |
| [stage-5](https://github.com/diiffer/epson-3490-fasm/tree/stage-5) | Первое окно Scanline |
| [stage-5-edit](https://github.com/diiffer/epson-3490-fasm/tree/stage-5-edit) | Правки снимка |
| [stage-5-pdf](https://github.com/diiffer/epson-3490-fasm/tree/stage-5-pdf) | Первый многостраничный PDF |
| [stage-5-ui](https://github.com/diiffer/epson-3490-fasm/tree/stage-5-ui) | Панель инструментов |
| [stage-5-color](https://github.com/diiffer/epson-3490-fasm/tree/stage-5-color) | Цветокоррекция |
| [stage-6-bounds](https://github.com/diiffer/epson-3490-fasm/tree/stage-6-bounds) | Поиск границ листа |
| [stage-6-deskew](https://github.com/diiffer/epson-3490-fasm/tree/stage-6-deskew) | Выравнивание текста |
| [stage-6-background](https://github.com/diiffer/epson-3490-fasm/tree/stage-6-background) | Удаление фона бумаги |
| [stage-7-interface](https://github.com/diiffer/epson-3490-fasm/tree/stage-7-interface) | Графитовый интерфейс |
| [stage-8-buttons](https://github.com/diiffer/epson-3490-fasm/tree/stage-8-buttons) | Кнопки на корпусе Epson |
| [stage-9-security](https://github.com/diiffer/epson-3490-fasm/tree/stage-9-security) | Изоляция и восстановление |
| [stage-10-workspace](https://github.com/diiffer/epson-3490-fasm/tree/stage-10-workspace) | Вкладки и настройки |
| [stage-11-pdf](https://github.com/diiffer/epson-3490-fasm/tree/stage-11-pdf) | Рабочая область PDF |
| [stage-12-pipeline](https://github.com/diiffer/epson-3490-fasm/tree/stage-12-pipeline) | Цепочки фильтров |
| [stage-13-batch](https://github.com/diiffer/epson-3490-fasm/tree/stage-13-batch) | Пакетная обработка и серия сканов |
