#include <stdio.h>

int main(void) {
    unsigned char pixels[] = {
        255, 0, 0,   0, 255, 0,   0, 0, 255,
        0, 0, 0,   255, 255, 255,   128, 128, 128
    };

    printf("P6\n3 2\n255\n");
    if (fwrite(pixels, 1, sizeof(pixels), stdout) != sizeof(pixels))
        return 1;
    return fflush(stdout) != 0;
}
