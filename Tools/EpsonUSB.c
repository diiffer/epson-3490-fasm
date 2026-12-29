// Отдельный транспорт диагностики. Никаких команд сканирования или загрузки прошивки.
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum { STATUS_SIZE = 8, INQUIRY_SIZE = 120, READING = 0xf9, COMPLETE = 0xfb };
enum { INVALID = -1, NEED_FIRMWARE, LOADED };

#ifdef USE_FASM
extern int epson_phase(const uint8_t *, size_t, uint8_t);
extern int epson_firmware(const uint8_t *, size_t);
#else
static int epson_phase(const uint8_t *p, size_t n, uint8_t phase)
{
    return n == STATUS_SIZE && p[0] == phase && !(p[1] & 0x3e);
}

static int epson_firmware(const uint8_t *p, size_t n)
{
    return n == INQUIRY_SIZE ? !(p[40] & 2) : INVALID;
}
#endif

// Короткий блок нельзя дополнять следующим пакетом статуса.
typedef int (*Transfer)(void *, int, uint8_t *, int);

static int inquiry(Transfer transfer, void *context)
{
    uint8_t command[] = {0x12, 0, 0, 0, INQUIRY_SIZE, 0};
    uint8_t status[STATUS_SIZE], reply[INQUIRY_SIZE];
    if (transfer(context, 0, command, sizeof command) != sizeof command) return INVALID;
    int n = transfer(context, 1, status, STATUS_SIZE);
    if (!epson_phase(status, n, READING)) return INVALID;
    n = transfer(context, 1, reply, INQUIRY_SIZE);
    int result = epson_firmware(reply, n);
    if (result == INVALID) return INVALID;
    n = transfer(context, 1, status, STATUS_SIZE);
    return epson_phase(status, n, COMPLETE) ? result : INVALID;
}

#ifndef TEST_EPSON
#include <libusb.h>

typedef struct {
    libusb_device_handle *device;
    uint8_t in, out;
    int interface;
} Transport;

static int bulk(void *context, int read, uint8_t *data, int count)
{
    Transport *usb = context;
    int actual = 0;
    int rc = libusb_bulk_transfer(usb->device, read ? usb->in : usb->out, data, count, &actual, 2000);
    if (rc) fprintf(stderr, "USB: %s\n", libusb_error_name(rc));
    return rc ? -1 : actual;
}

static int endpoints(libusb_device *device, Transport *usb)
{
    struct libusb_config_descriptor *cfg;
    int rc = libusb_get_active_config_descriptor(device, &cfg);
    if (rc) return rc;
    int found = 0;
    for (int i = 0; i < cfg->bNumInterfaces; ++i) {
        const struct libusb_interface *interface = cfg->interface + i;
        if (interface->num_altsetting != 1) continue;
        const struct libusb_interface_descriptor *d = interface->altsetting;
        if (d->bAlternateSetting != 0) continue;
        int in = 0, out = 0;
        for (int j = 0; j < d->bNumEndpoints; ++j) {
            const struct libusb_endpoint_descriptor *e = d->endpoint + j;
            if ((e->bmAttributes & LIBUSB_TRANSFER_TYPE_MASK) != LIBUSB_TRANSFER_TYPE_BULK) continue;
            uint8_t address = e->bEndpointAddress;
            if (!(address & 15)) continue;
            if (address & LIBUSB_ENDPOINT_IN) { ++in; usb->in = address; }
            else { ++out; usb->out = address; }
        }
        if (in == 1 && out == 1) {
            usb->interface = d->bInterfaceNumber;
            ++found;
        } else if (in || out) {
            found = -1;
            break;
        }
    }
    libusb_free_config_descriptor(cfg);
    return found == 1 ? 0 : LIBUSB_ERROR_NOT_FOUND;
}

static int inspect(libusb_device *device, int request)
{
    Transport usb = {0};
    int rc = endpoints(device, &usb);
    if (rc) return rc;
    printf("Epson 04b8:0122 · interface %d · bulk IN %02x OUT %02x\n", usb.interface, usb.in, usb.out);
    if (!request) return 0;
    rc = libusb_open(device, &usb.device);
    if (rc) return rc;
    rc = libusb_claim_interface(usb.device, usb.interface);
    if (!rc) {
        int result = inquiry(bulk, &usb);
        rc = libusb_release_interface(usb.device, usb.interface);
        if (result == INVALID) rc = LIBUSB_ERROR_IO;
        else puts(result == LOADED ? "HWST: прошивка загружена" : "HWST: нужна проверка прошивки");
    }
    libusb_close(usb.device);
    return rc;
}

int main(int argc, char **argv)
{
    if (argc > 2 || (argc == 2 && strcmp(argv[1],"--inquiry"))) {
        fputs("epson-usb [--inquiry]\n",stderr);
        return 1;
    }
    libusb_context *ctx;
    int rc = libusb_init(&ctx);
    if (rc) { fprintf(stderr, "%s\n",libusb_error_name(rc)); return 1; }
    libusb_device **list = NULL, *target = NULL;
    ssize_t n = libusb_get_device_list(ctx, &list);
    int matches = 0;
    for (ssize_t i = 0; i < n; ++i) {
        struct libusb_device_descriptor d;
        rc = libusb_get_device_descriptor(list[i], &d);
        if (rc) break;
        if (d.idVendor != 0x04b8 || d.idProduct != 0x0122) continue;
        target = list[i];
        ++matches;
    }
    if (n < 0) rc = (int)n;
    if (!rc && matches == 1) rc = inspect(target, argc == 2);
    if (rc) fprintf(stderr, "USB: %s\n",libusb_error_name(rc));
    else if (!matches) puts("Epson 04b8:0122 не найден");
    else if (matches > 1) puts("Найдено несколько устройств. Оставь подключённым одно.");
    if (n >= 0) libusb_free_device_list(list,1);
    libusb_exit(ctx);
    return rc || matches > 1 ? 1 : matches == 0 ? 2 : 0;
}
#endif
