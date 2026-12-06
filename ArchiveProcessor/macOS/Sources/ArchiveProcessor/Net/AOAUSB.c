#include "AOAUSB.h"
#include <libusb.h>
#include <stdatomic.h>
#include <stdlib.h>

struct aoa_usb {
    libusb_context *ctx;
    libusb_device **list;
    libusb_hotplug_callback_handle callback;
    bool has_callback;
    atomic_bool changed;
};

struct aoa_handle {
    libusb_device_handle *handle;
    int claimed;
    uint8_t in, out;
};

static int LIBUSB_CALL device_changed(libusb_context *ctx, libusb_device *device,
                                      libusb_hotplug_event event, void *owner) {
    (void)ctx; (void)device; (void)event;
    atomic_store(&((aoa_usb *)owner)->changed, true);
    return 0;
}

aoa_usb *aoa_usb_create(void) {
    aoa_usb *usb = calloc(1, sizeof(*usb));
    if (!usb) return NULL;
    atomic_init(&usb->changed, true);
    if (libusb_init(&usb->ctx) != 0) {
        free(usb);
        return NULL;
    }
    if (libusb_has_capability(LIBUSB_CAP_HAS_HOTPLUG)) {
        usb->has_callback = libusb_hotplug_register_callback(usb->ctx,
            LIBUSB_HOTPLUG_EVENT_DEVICE_ARRIVED | LIBUSB_HOTPLUG_EVENT_DEVICE_LEFT, 0,
            LIBUSB_HOTPLUG_MATCH_ANY, LIBUSB_HOTPLUG_MATCH_ANY, LIBUSB_HOTPLUG_MATCH_ANY,
            device_changed, usb, &usb->callback) == 0;
    }
    return usb;
}

void aoa_usb_destroy(aoa_usb *usb) {
    if (usb->has_callback) libusb_hotplug_deregister_callback(usb->ctx, usb->callback);
    if (usb->list) libusb_free_device_list(usb->list, 1);
    libusb_exit(usb->ctx);
    free(usb);
}

bool aoa_usb_changed(aoa_usb *usb) {
    struct timeval immediate = {0, 0};
    libusb_handle_events_timeout(usb->ctx, &immediate);
    return atomic_exchange(&usb->changed, false);
}

int aoa_usb_scan(aoa_usb *usb) {
    if (usb->list) libusb_free_device_list(usb->list, 1);
    usb->list = NULL;
    return (int)libusb_get_device_list(usb->ctx, &usb->list);
}

bool aoa_usb_device(aoa_usb *usb, int index, aoa_device *out) {
    libusb_device *device = usb->list[index];
    struct libusb_device_descriptor desc;
    if (libusb_get_device_descriptor(device, &desc) != 0) return false;
    out->vendor = desc.idVendor;
    out->product = desc.idProduct;
    out->bus = libusb_get_bus_number(device);
    out->address = libusb_get_device_address(device);
    int count = libusb_get_port_numbers(device, out->ports, sizeof(out->ports));
    if (count <= 0) return false;
    out->count = (uint8_t)count;
    out->adb = false;
    struct libusb_config_descriptor *config = NULL;
    if (libusb_get_active_config_descriptor(device, &config) != 0 &&
        libusb_get_config_descriptor(device, 0, &config) != 0) return true;
    for (int i = 0; i < config->bNumInterfaces; ++i) {
        const struct libusb_interface *interface = &config->interface[i];
        for (int a = 0; a < interface->num_altsetting; ++a) {
            const struct libusb_interface_descriptor *alt = &interface->altsetting[a];
            if (alt->bInterfaceClass == 0xff && alt->bInterfaceSubClass == 0x42 &&
                alt->bInterfaceProtocol == 0x01) out->adb = true;
        }
    }
    libusb_free_config_descriptor(config);
    return true;
}

int aoa_usb_open(aoa_usb *usb, int index, aoa_handle **out) {
    aoa_handle *handle = calloc(1, sizeof(*handle));
    if (!handle) return LIBUSB_ERROR_NO_MEM;
    handle->claimed = -1;
    int rc = libusb_open(usb->list[index], &handle->handle);
    if (rc == 0) *out = handle;
    else free(handle);
    return rc;
}

int aoa_usb_control(aoa_handle *usb, uint8_t type, uint8_t request, uint16_t index, uint8_t *data, uint16_t count) {
    return libusb_control_transfer(usb->handle, type, request, 0, index, data, count, 500);
}

int aoa_usb_claim(aoa_handle *usb) {
    int configuration;
    int rc = libusb_get_configuration(usb->handle, &configuration);
    if (rc) return rc;
    // The accessory PIDs use configuration 1. Changing an active configuration would
    // tear down other interfaces, including ADB.
    if (configuration != 0 && configuration != 1) return LIBUSB_ERROR_BUSY;
    if (configuration == 0 && (rc = libusb_set_configuration(usb->handle, 1)) != 0) return rc;
    struct libusb_config_descriptor *config;
    rc = libusb_get_active_config_descriptor(libusb_get_device(usb->handle), &config);
    if (rc) return rc;
    for (int i = 0; i < config->bNumInterfaces; ++i) {
        const struct libusb_interface *interface = &config->interface[i];
        for (int a = 0; a < interface->num_altsetting; ++a) {
            const struct libusb_interface_descriptor *alt = &interface->altsetting[a];
            if (alt->bInterfaceNumber != 0 || alt->bAlternateSetting != 0 ||
                alt->bInterfaceClass != 0xff || alt->bInterfaceSubClass != 0xff ||
                alt->bInterfaceProtocol != 0) continue;
            for (int e = 0; e < alt->bNumEndpoints; ++e) {
                const struct libusb_endpoint_descriptor *ep = &alt->endpoint[e];
                if ((ep->bmAttributes & LIBUSB_TRANSFER_TYPE_MASK) != LIBUSB_TRANSFER_TYPE_BULK) continue;
                uint8_t *endpoint = (ep->bEndpointAddress & LIBUSB_ENDPOINT_IN) ? &usb->in : &usb->out;
                if (*endpoint != 0) {
                    libusb_free_config_descriptor(config);
                    return LIBUSB_ERROR_NOT_SUPPORTED;
                }
                *endpoint = ep->bEndpointAddress;
            }
        }
    }
    libusb_free_config_descriptor(config);
    if (!usb->in || !usb->out) return LIBUSB_ERROR_NOT_SUPPORTED;
    rc = libusb_claim_interface(usb->handle, 0);
    if (rc == 0) usb->claimed = 0;
    return rc;
}

int aoa_usb_bulk(aoa_handle *usb, bool input, uint8_t *bytes, int count, int *transferred) {
    int rc = libusb_bulk_transfer(usb->handle, input ? usb->in : usb->out,
                                  bytes, count, transferred, input ? 30 : 500);
    return input && rc == LIBUSB_ERROR_TIMEOUT ? 0 : rc;
}

void aoa_usb_close(aoa_handle *usb) {
    if (usb->claimed >= 0) libusb_release_interface(usb->handle, usb->claimed);
    libusb_close(usb->handle);
    free(usb);
}
