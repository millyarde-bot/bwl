#define _GNU_SOURCE
#include <assert.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include "xdg-shell.h"

static struct wl_compositor *compositor;
static struct wl_seat *seat;
static struct wl_shm *shm;
static struct xdg_wm_base *wm;
static int formats, named, capabilities, configured, frames, releases;

static void format(void *data, struct wl_shm *s, uint32_t f) {
    if (f == WL_SHM_FORMAT_ARGB8888 || f == WL_SHM_FORMAT_XRGB8888)
        formats |= 1 << f;
}
static void caps(void *data, struct wl_seat *s, uint32_t mask) {
    capabilities = mask;
}
static void name(void *data, struct wl_seat *s, const char *value) {
    named = *value != 0;
}
static void ping(void *data, struct xdg_wm_base *base, uint32_t serial) {
    xdg_wm_base_pong(base, serial);
}
static void configure(void *data, struct xdg_surface *surface, uint32_t serial) {
    xdg_surface_ack_configure(surface, serial);
    configured++;
}
static void done(void *data, struct wl_callback *cb, uint32_t ms) {
    wl_callback_destroy(cb);
    frames++;
}
static void release(void *data, struct wl_buffer *buffer) { releases++; }

static const struct wl_shm_listener shm_events = { format };
static const struct wl_seat_listener seat_events = { caps, name };
static const struct xdg_wm_base_listener wm_events = { ping };
static const struct xdg_surface_listener xdg_events = { configure };
static const struct wl_callback_listener frame_events = { done };
static const struct wl_buffer_listener buffer_events = { release };

static void global(void *data, struct wl_registry *r, uint32_t id,
                   const char *iface, uint32_t version) {
    if (!strcmp(iface, "wl_compositor")) {
        assert(version > 1);
        compositor = wl_registry_bind(r, id, &wl_compositor_interface, 1);
    } else if (!strcmp(iface, "wl_shm")) {
        shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
        wl_shm_add_listener(shm, &shm_events, NULL);
    } else if (!strcmp(iface, "wl_seat")) {
        assert(version >= 2);
        seat = wl_registry_bind(r, id, &wl_seat_interface, 2);
        wl_seat_add_listener(seat, &seat_events, NULL);
    } else if (!strcmp(iface, "xdg_wm_base")) {
        wm = wl_registry_bind(r, id, &xdg_wm_base_interface, 1);
        xdg_wm_base_add_listener(wm, &wm_events, NULL);
    }
}
static const struct wl_registry_listener registry_events = { .global = global };

int main(int argc, char **argv) {
    assert(argc == 2);
    struct wl_display *d = wl_display_connect(argv[1]);
    assert(d);
    struct wl_registry *registry = wl_display_get_registry(d);
    wl_registry_add_listener(registry, &registry_events, NULL);
    assert(wl_display_roundtrip(d) >= 0);
    assert(compositor && seat && shm && wm);
    assert(wl_display_roundtrip(d) >= 0);
    assert(formats == 3 && named && capabilities);

    struct wl_surface *surface = wl_compositor_create_surface(compositor);
    assert(wl_surface_get_version(surface) == 1);
    struct xdg_surface *xdg = xdg_wm_base_get_xdg_surface(wm, surface);
    xdg_surface_add_listener(xdg, &xdg_events, NULL);
    struct xdg_toplevel *top = xdg_surface_get_toplevel(xdg);
    wl_surface_commit(surface);
    assert(wl_display_roundtrip(d) >= 0 && configured);

    int fd = memfd_create("stock", MFD_CLOEXEC);
    assert(fd >= 0 && ftruncate(fd, 4096) == 0);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, 4096);
    close(fd);
    struct wl_buffer *buffer = wl_shm_pool_create_buffer(pool, 0, 32, 32, 128,
                                                       WL_SHM_FORMAT_ARGB8888);
    wl_shm_pool_destroy(pool);
    wl_buffer_add_listener(buffer, &buffer_events, NULL);
    wl_surface_attach(surface, buffer, 0, 0);
    wl_surface_damage(surface, 0, 0, 32, 32);
    wl_callback_add_listener(wl_surface_frame(surface), &frame_events, NULL);
    wl_surface_commit(surface);
    while (!frames) assert(wl_display_dispatch(d) >= 0);
    wl_surface_attach(surface, NULL, 0, 0);
    wl_surface_commit(surface);
    assert(wl_display_roundtrip(d) >= 0 && frames == 1 && releases == 1);
    wl_buffer_destroy(buffer);
    xdg_toplevel_destroy(top);
    xdg_surface_destroy(xdg);
    wl_surface_destroy(surface);
    xdg_wm_base_destroy(wm);
    assert(wl_display_roundtrip(d) >= 0);
    wl_seat_destroy(seat);
    wl_shm_destroy(shm);
    wl_compositor_destroy(compositor);
    wl_registry_destroy(registry);
    wl_display_disconnect(d);
}
