#include <assert.h>
#define TEST_EPSON
#include "../Tools/EpsonUSB.c"

struct Mock {
    int index, fail, length;
    uint8_t hwst, first, last, error;
};

static int simulate(void *context, int read, uint8_t *bytes, int size)
{
    struct Mock *m = context;
    int i = m->index++;
    assert(i < 4 && read == (i > 0));
    if (!read) {
        const uint8_t cmd[] = {0x12,0,0,0,120,0};
        assert(size == 6 && !memcmp(bytes,cmd,6));
    } else {
        memset(bytes,0,size);
        if (i == 2) {
            assert(size == 120);
            bytes[40] = m->hwst;
        } else {
            assert(size == 8);
            bytes[0] = i == 1 ? m->first : m->last;
            bytes[1] = m->error;
        }
    }
    return i == m->fail ? m->length : size;
}

int main(void)
{
    struct Mock good = {.fail=-1,.first=0xf9,.last=0xfb};
    for (int i = 0; i < 256; ++i) {
        struct Mock m = good;
        m.hwst = i;
        assert(inquiry(simulate,&m) == ((i & 2) ? NEED_FIRMWARE : LOADED));
        assert(m.index == 4);
        m = good;
        m.error = i;
        assert(inquiry(simulate,&m) == ((i & 0x3e) ? INVALID : LOADED));
    }
    int lengths[] = {6,8,120,8};
    for (int i = 0; i < 4; ++i) {
        for (int n = -1; n <= lengths[i]+1; ++n) {
            if (n == lengths[i]) continue;
            struct Mock m = good;
            m.fail = i;
            m.length = n;
            assert(inquiry(simulate,&m) == INVALID && m.index == i+1);
        }
    }
    struct Mock m = good;
    m.first = 0xf8;
    assert(inquiry(simulate,&m) == INVALID && m.index == 2);
    m = good;
    m.last = 0xf9;
    assert(inquiry(simulate,&m) == INVALID && m.index == 4);
    puts("EpsonUSB mock: phases, lengths, status bits and interrupted transfers OK");
}
