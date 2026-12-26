#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 5)
        return 1;

    int w = atoi(argv[1]);
    int h = atoi(argv[2]);
    int t = atoi(argv[3]);
    FILE *input = fopen(argv[4], "wb");
    if (!input)
        return 1;

    fprintf(input, "P6\n%d %d\n255\n", w, h);
    printf("P5\n%d %d\n255\n", w, h);
    srand(3490);
    for (int i = 0; i < w * h; i++) {
        int r = rand() % 256;
        int g = rand() % 256;
        int b = rand() % 256;
        if (i < 256)
            r = g = b = i;
        fputc(r, input);
        fputc(g, input);
        fputc(b, input);
        int y = (77 * r + 150 * g + 29 * b) / 256;
        if (t >= 0)
            y = y >= t ? 255 : 0;
        putchar(y);
    }
    return ferror(input) || fclose(input) || ferror(stdout) || fflush(stdout);
}
