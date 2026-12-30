#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include <wayland-client.h>
#include "output-management.h"

#define SERVER_BASE 0xff000000u
static uint32_t seat, manager, outputs;
static unsigned count, selections, mimes, changes, created, finished;
static struct wl_data_offer *current, *pending;

static void global(void *data, struct wl_registry *r, uint32_t name, const char *iface, uint32_t version) {
    if (!strcmp(iface, "wl_seat")) seat = name;
    if (!strcmp(iface, "wl_data_device_manager")) manager = name;
    if (!strcmp(iface, "zwlr_output_manager_v1") && version >= 2) outputs = name;
}
static const struct wl_registry_listener registry_listener = { .global = global };

static void capabilities(void *data, struct wl_seat *s, uint32_t caps) {
    assert(caps & WL_SEAT_CAPABILITY_KEYBOARD);
}
static const struct wl_seat_listener seat_listener = { .capabilities = capabilities };

static void mime(void *data, struct wl_data_offer *offer, const char *type) {
    assert(offer == pending && mimes < 2);
    assert(!strcmp(type, mimes ? "text/html" : "text/plain"));
    mimes++;
}
static const struct wl_data_offer_listener offer_listener = { .offer = mime };

static void announce(void *data, struct wl_data_device *device, struct wl_data_offer *offer) {
    assert(!pending && offer && selections < count);
    uint32_t id = wl_proxy_get_id((struct wl_proxy *)offer);
    assert(id == SERVER_BASE + selections % 2);
    if (current) {
        assert(id != wl_proxy_get_id((struct wl_proxy *)current));
        // Debug slice: destroy during dispatch, before the new proxy receives its MIME events.
        if (count == 1000) {
            wl_data_offer_destroy(current);
            current = NULL;
        }
    }
    pending = offer;
    mimes = 0;
    int rc = wl_data_offer_add_listener(offer, &offer_listener, NULL);
    assert(rc == 0);
}

static void selection(void *data, struct wl_data_device *device, struct wl_data_offer *offer) {
    assert(offer && offer == pending && mimes == 2);
    if (current) wl_data_offer_destroy(current);
    current = pending;
    pending = NULL;
    selections++;
}
static const struct wl_data_device_listener device_listener = { .data_offer = announce, .selection = selection };

// v2 has no release request. Keep even finished proxies until the last hotplug.
static struct wl_proxy *objects[16];
static int output_event(const void *impl, void *target, uint32_t opcode,
                        const struct wl_message *msg, union wl_argument *args) {
    if (!strcmp(msg->name, "head") || !strcmp(msg->name, "mode")) {
        struct wl_proxy *proxy = (struct wl_proxy *)args[0].o;
        assert(created < 16 && wl_proxy_get_id(proxy) == SERVER_BASE + created);
        assert(wl_proxy_get_version(proxy) == 2);
        objects[created++] = proxy;
        int rc = wl_proxy_add_dispatcher(proxy, output_event, NULL, NULL);
        assert(rc == 0);
    } else if (!strcmp(msg->name, "finished")) {
        static unsigned retired;
        unsigned index = wl_proxy_get_id(target) - SERVER_BASE;
        assert(index < created && target == objects[index] && !(retired & (1u << index)));
        retired |= 1u << index;
        finished++;
    } else if (!strcmp(msg->name, "done")) {
        changes++;
        assert(created == (changes + 1) / 2 * 2 && finished == changes / 2 * 2);
    }
    return 0;
}

int main(int argc, char **argv) {
    assert(argc == 3);
    count = atoi(argv[2]);
    struct wl_display *d = wl_display_connect(argv[1]);
    assert(d);
    struct wl_registry *r = wl_display_get_registry(d);
    int rc = wl_registry_add_listener(r, &registry_listener, NULL);
    assert(rc == 0);
    int rt = wl_display_roundtrip(d);
    assert(rt >= 0);
    if (count) {
        assert(seat && manager);
        struct wl_seat *s = wl_registry_bind(r, seat, &wl_seat_interface, 1);
        rc = wl_seat_add_listener(s, &seat_listener, NULL);
        assert(rc == 0);
        struct wl_data_device_manager *m = wl_registry_bind(r, manager, &wl_data_device_manager_interface, 1);
        struct wl_data_device *device = wl_data_device_manager_get_data_device(m, s);
        rc = wl_data_device_add_listener(device, &device_listener, NULL);
        assert(rc == 0);
        while (selections < count) {
            int dispatched = wl_display_dispatch(d);
            assert(dispatched >= 0);
        }
        wl_data_offer_destroy(current);
        wl_data_device_destroy(device);
        wl_data_device_manager_destroy(m);
        wl_seat_destroy(s);
    } else {
        assert(outputs);
        struct wl_proxy *m = wl_registry_bind(r, outputs, &zwlr_output_manager_v1_interface, 2);
        rc = wl_proxy_add_dispatcher(m, output_event, NULL, NULL);
        assert(rc == 0);
        while (changes < 16) {
            int dispatched = wl_display_dispatch(d);
            assert(dispatched >= 0);
        }
        assert(created == 16 && finished == 16);
        for (unsigned i = 0; i < created; i++) wl_proxy_destroy(objects[i]);
        wl_proxy_destroy(m);
    }
    rt = wl_display_roundtrip(d);
    assert(rt >= 0 && !wl_display_get_error(d));
    wl_registry_destroy(r);
    wl_display_disconnect(d);
}
