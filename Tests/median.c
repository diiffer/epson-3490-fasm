#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

// Эталон для P6 от ToPPM и тестового генератора
int main(void) {
    unsigned w, h;
    if (scanf("P6 %u %u", &w, &h) != 2 || !w || !h ||
        w > 128 * 1024 * 1024 / 3 / h)
        return 1;
    unsigned maxval;
    if (scanf("%u", &maxval) != 1 || maxval != 255 || getchar() != '\n')
        return 1;

    size_t n = (size_t)w * h;
    uint8_t *gray = malloc(n);
    if (!gray)
        return 1;
    for (size_t i = 0; i < n; i++) {
        int r = getchar(), g = getchar(), b = getchar();
        if (b == EOF) {
            free(gray);
            return 1;
        }
        gray[i] = (77 * r + 150 * g + 29 * b) / 256;
    }

    printf("P5\n%u %u\n255\n", w, h);
    for (unsigned y = 0; y < h; y++) {
        for (unsigned x = 0; x < w; x++) {
            if (!x || !y || x == w - 1 || y == h - 1) {
                putchar(gray[y * w + x]);
                continue;
            }

            int values[9], k = 0;
            for (unsigned row = y - 1; row <= y + 1; row++) {
                for (unsigned col = x - 1; col <= x + 1; col++) {
                    int value = gray[row * w + col];
                    int j = k++;
                    while (j > 0 && values[j - 1] > value) {
                        values[j] = values[j - 1];
                        j--;
                    }
                    values[j] = value;
                }
            }
            putchar(values[4]);
        }
    }
    free(gray);
    return ferror(stdout) || fflush(stdout);
}
