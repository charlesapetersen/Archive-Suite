#ifndef ARCHIVE_AOA_USB_H
#define ARCHIVE_AOA_USB_H
#include <stdbool.h>
#include <stdint.h>

typedef struct aoa_usb aoa_usb;
typedef struct aoa_handle aoa_handle;
typedef struct {
    uint16_t vendor, product;
    uint8_t bus, address, count, ports[8];
    bool adb;
} aoa_device;

aoa_usb *aoa_usb_create(void);
void aoa_usb_destroy(aoa_usb *);
bool aoa_usb_changed(aoa_usb *);
int aoa_usb_scan(aoa_usb *);
bool aoa_usb_device(aoa_usb *, int index, aoa_device *);
int aoa_usb_open(aoa_usb *, int index, aoa_handle **);
int aoa_usb_control(aoa_handle *, uint8_t type, uint8_t request, uint16_t index, uint8_t *, uint16_t);
int aoa_usb_claim(aoa_handle *);
int aoa_usb_bulk(aoa_handle *, bool input, uint8_t *, int count, int *transferred);
void aoa_usb_close(aoa_handle *);
#endif
