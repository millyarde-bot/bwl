// A single connection deliberately shares the object and serial namespaces.
#define _GNU_SOURCE
#include <assert.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include "xdg-shell.h"
#include "text-input.h"

static struct wl_display *display;
static struct wl_registry *registry;
static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm;
static struct wl_data_device_manager *data;
static struct zwp_text_input_manager_v3 *ime;
static struct wl_surface *windows[3];
static struct xdg_toplevel *tops[3];
static int phase, count, removed;
static const char *mime[] = {"text/x-first", "text/x-second", "text/x-third"};
static const char *payload[] = {"text0", "text1", "text2"};

struct seat {
    struct wl_seat *seat;
    struct wl_keyboard *keyboard;
    struct wl_pointer *pointer;
    struct wl_data_device *device;
    struct zwp_text_input_v3 *input;
    struct wl_data_offer *offer;
    struct wl_data_source *source;
    uint32_t global, index, caps, enter_serial, press_serial;
    int enters, presses, releases, mods, pointed, moved, buttons, ups;
    int offers, selections, sends, commits, done, enabled;
};
static struct seat slots[3], *seats[3];

static void sync_display(void) {
    int rc = wl_display_roundtrip(display);
    assert(rc >= 0 && !wl_display_get_error(display));
}

static void advance(int n, const char *title) {
    phase = n;
    xdg_toplevel_set_title(tops[0], title);
    sync_display(); // The server processes the title after stepping the request batch.
    sync_display();
}

static void capabilities(void *ctx, struct wl_seat *seat, uint32_t caps) {
    struct seat *s = ctx;
    assert(!phase || (phase == 7 && s->index == 2));
    s->caps = caps;
}
static void named(void *ctx, struct wl_seat *seat, const char *name) {
    struct seat *s = ctx;
    assert(!strncmp(name, "seat", 4) && strlen(name) == 5);
    s->index = name[4] - '0';
    assert(s->index < 3 && !seats[s->index]);
    seats[s->index] = s;
}
static const struct wl_seat_listener seat_events = {capabilities, named};

static void global(void *ctx, struct wl_registry *reg, uint32_t id, const char *name, uint32_t v) {
#define BIND(target, type) if (!strcmp(name, #type)) target = wl_registry_bind(reg, id, &type##_interface, 1)
    BIND(compositor, wl_compositor);
    BIND(shm, wl_shm);
    BIND(wm, xdg_wm_base);
    BIND(data, wl_data_device_manager);
    BIND(ime, zwp_text_input_manager_v3);
#undef BIND
    if (!strcmp(name, "wl_seat")) {
        assert(count < 3 && v >= 3);
        struct seat *s = &slots[count++];
        s->global = id;
        s->seat = wl_registry_bind(reg, id, &wl_seat_interface, 3);
        wl_seat_add_listener(s->seat, &seat_events, s);
    }
}
static void gone(void *ctx, struct wl_registry *reg, uint32_t id) {
    assert(phase == 7 && id == seats[2]->global && removed == 3);
    removed++;
}
static const struct wl_registry_listener registry_events = {global, gone};

static void keymap(void *ctx, struct wl_keyboard *k, uint32_t format, int fd, uint32_t size) {
    close(fd);
}
static void enter(void *ctx, struct wl_keyboard *k, uint32_t serial, struct wl_surface *w, struct wl_array *keys) {
    struct seat *s = ctx;
    assert(phase == 1 || phase == 2 || phase == 8);
    assert(w == windows[phase == 1 ? s->index : 2]);
    if (phase == 2) {
        assert(keys->size == sizeof(uint32_t) && *(uint32_t *)keys->data == 30 + s->index);
    } else assert(!keys->size);
    s->enters++;
}
static void leave(void *ctx, struct wl_keyboard *k, uint32_t serial, struct wl_surface *w) {
    struct seat *s = ctx;
    assert(w == windows[s->index]);
    if (phase == 2) assert(s->index < 2);
    else {
        assert(phase == 7 && s->index == 2 && removed == 0);
        removed++;
    }
}
static void key(void *ctx, struct wl_keyboard *k, uint32_t serial, uint32_t t, uint32_t code, uint32_t down) {
    struct seat *s = ctx;
    assert(code == 30 + s->index && (phase == 1 || (phase == 9 && s->index < 2)));
    if (down) s->presses++;
    else s->releases++;
}
static void mods(void *ctx, struct wl_keyboard *k, uint32_t serial, uint32_t dep, uint32_t lat, uint32_t lock, uint32_t group) {
    struct seat *s = ctx;
    assert(!lat && !lock && !group && phase != 7);
    if (phase == 8) assert(dep == 0);
    if (dep) {
        assert(dep == (1u << s->index));
        s->mods++;
    } else assert(!s->mods);
}
static const struct wl_keyboard_listener keyboard_events = {keymap, enter, leave, key, mods};

static void point(void *ctx, struct wl_pointer *p, uint32_t serial, struct wl_surface *w, wl_fixed_t x, wl_fixed_t y) {
    struct seat *s = ctx;
    assert(phase == 3 && w == windows[s->index] && !s->pointed);
    s->pointed++;
    s->enter_serial = serial;
}
static void unpoint(void *ctx, struct wl_pointer *p, uint32_t serial, struct wl_surface *w) {
    assert(phase == 7 && ctx == seats[2] && w == windows[2] && removed == 1);
    removed++;
}
static void motion(void *ctx, struct wl_pointer *p, uint32_t t, wl_fixed_t x, wl_fixed_t y) {
    struct seat *s = ctx;
    assert(phase == 3 || phase == 9);
    if (t == 31) {
        assert(s->buttons == 1 && x == wl_fixed_from_int(100 + s->index));
        s->moved++;
    }
}
static void button(void *ctx, struct wl_pointer *p, uint32_t serial, uint32_t t, uint32_t code, uint32_t down) {
    struct seat *s = ctx;
    assert(code == 272 + s->index && s->pointed);
    if (down) {
        assert(phase == 3);
        s->press_serial = serial;
        s->buttons++;
    } else {
        assert(phase == 9 && s->index < 2);
        s->ups++;
    }
}
static const struct wl_pointer_listener pointer_events = {point, unpoint, motion, button};

static void text_enter(void *ctx, struct zwp_text_input_v3 *input, struct wl_surface *w) {
    struct seat *s = ctx;
    assert((phase == 1 && w == windows[s->index]) || ((phase == 2 || phase == 8) && w == windows[2]));
    s->enabled = 1;
}
static void text_leave(void *ctx, struct zwp_text_input_v3 *input, struct wl_surface *w) {
    struct seat *s = ctx;
    assert(phase == 2 || (phase == 7 && s->index == 2));
    s->enabled = 0;
}
static void text(void *ctx, struct zwp_text_input_v3 *input, const char *str) {
    struct seat *s = ctx;
    assert(phase == 5 && !strcmp(str, payload[s->index]));
    s->commits++;
}
static void done(void *ctx, struct zwp_text_input_v3 *input, uint32_t serial) {
    struct seat *s = ctx;
    assert(phase == 5 && s->commits == 1 && serial == 1);
    s->done++;
}
static const struct zwp_text_input_v3_listener text_events = {
    .enter = text_enter, .leave = text_leave, .commit_string = text, .done = done
};

static void offered(void *ctx, struct wl_data_offer *offer, const char *type) {
    struct seat *s = ctx;
    assert(!strcmp(type, mime[s->index]) && s->offer == offer);
    s->offers++;
}
static const struct wl_data_offer_listener offer_events = {.offer = offered};
static void new_offer(void *ctx, struct wl_data_device *device, struct wl_data_offer *offer) {
    struct seat *s = ctx;
    assert(phase == 4 && !s->offer);
    s->offer = offer;
    wl_data_offer_add_listener(offer, &offer_events, s);
}
static void selection(void *ctx, struct wl_data_device *device, struct wl_data_offer *offer) {
    struct seat *s = ctx;
    if (!offer) {
        assert(!s->selections || (phase == 7 && s->index == 2));
        return;
    }
    assert(phase == 4 && s->offer == offer && s->offers == 1);
    s->selections++;
}
static const struct wl_data_device_listener device_events = {.data_offer = new_offer, .selection = selection};
static struct wl_data_source *bad_selection, *bad_drag;
static int rejected;
static void cancelled(void *ctx, struct wl_data_source *source) {
    if (source == bad_selection || source == bad_drag) {
        assert(phase == 4);
        rejected |= source == bad_selection ? 1 : 2;
    } else {
        assert(phase == 7 && source == seats[2]->source && removed == 2);
        removed++;
    }
}
static void send_data(void *ctx, struct wl_data_source *source, const char *type, int fd) {
    struct seat *s = ctx;
    assert(source == s->source && !strcmp(type, mime[s->index]));
    ssize_t n = write(fd, payload[s->index], 5);
    assert(n == 5);
    close(fd);
    s->sends++;
}
static const struct wl_data_source_listener source_events = {.send = send_data, .cancelled = cancelled};
static struct wl_data_source *make_source(struct seat *s) {
    struct wl_data_source *source = wl_data_device_manager_create_data_source(data);
    wl_data_source_add_listener(source, &source_events, s);
    wl_data_source_offer(source, mime[s->index]);
    return source;
}
static void clipboard(void) {
    for (int i = 0; i < 3; i++) {
        struct seat *s = seats[i];
        s->source = make_source(s);
        wl_data_device_set_selection(s->device, s->source, s->press_serial);
    }
    sync_display();
    bad_selection = make_source(seats[1]);
    bad_drag = make_source(seats[1]);
    wl_data_device_set_selection(seats[1]->device, bad_selection, seats[0]->press_serial);
    wl_data_device_start_drag(seats[1]->device, bad_drag, windows[1], NULL, seats[0]->press_serial);
    sync_display();
    assert(rejected == 3);
    for (int i = 0; i < 3; i++) {
        struct seat *s = seats[i];
        assert(s->selections == 1 && s->offers == 1);
        int fds[2];
        int rc = pipe(fds);
        assert(rc == 0);
        wl_data_offer_receive(s->offer, mime[i], fds[1]);
        close(fds[1]);
        sync_display();
        char bytes[16];
        ssize_t n = read(fds[0], bytes, sizeof bytes);
        assert(s->sends == 1 && n == 5 && !memcmp(bytes, payload[i], 5));
        n = read(fds[0], bytes, sizeof bytes);
        assert(n == 0);
        close(fds[0]);
    }
}

static void configure(void *ctx, struct xdg_surface *surface, uint32_t serial) {
    xdg_surface_ack_configure(surface, serial);
    *(int *)ctx = 1;
}
static const struct xdg_surface_listener xdg_events = {configure};
// At wl_pointer v3 there are no frame events. Match every event per pointer;
// button has no coordinates, so a warp would require an extra motion or enter.
static int step[2];
static void grant_enter(void *ctx, struct wl_pointer *p, uint32_t serial, struct wl_surface *w, wl_fixed_t x, wl_fixed_t y) {
    struct seat *s = ctx;
    assert(p == s->pointer && w == windows[0] && phase == 1 && step[s->index] == 0);
    assert(x == wl_fixed_from_int(3 + 16 * s->index) && y == wl_fixed_from_int(5));
    step[s->index]++;
}
static void grant_motion(void *ctx, struct wl_pointer *p, uint32_t t, wl_fixed_t x, wl_fixed_t y) {
    struct seat *s = ctx;
    int n = step[s->index];
    assert(p == s->pointer && phase == 1 && (n == 1 || n == 3));
    assert(t == (n == 1 ? 10 : 12));
    assert(x == wl_fixed_from_int(16 * s->index + (n == 1 ? 3 : 9)));
    assert(y == wl_fixed_from_int(n == 1 ? 5 : 13));
    step[s->index]++;
}
static void grant_button(void *ctx, struct wl_pointer *p, uint32_t serial, uint32_t t, uint32_t code, uint32_t state) {
    struct seat *s = ctx;
    assert(p == s->pointer && code == 272 + s->index);
    if (state == WL_POINTER_BUTTON_STATE_PRESSED) {
        assert(phase == 1 && t == 11 && step[s->index] == 2);
    } else {
        assert(state == WL_POINTER_BUTTON_STATE_RELEASED && phase == 3 + s->index && step[s->index] == 4);
    }
    step[s->index]++;
}
static void grant_leave(void *ctx, struct wl_pointer *p, uint32_t serial, struct wl_surface *w) {
    struct seat *s = ctx;
    assert(p == s->pointer && w == windows[0] && phase == 3 + s->index && step[s->index] == 5);
    step[s->index]++;
}
static void grant_axis(void *ctx, struct wl_pointer *p, uint32_t t, uint32_t axis, wl_fixed_t value) {
    assert(0 && "unexpected pointer axis");
}
static const struct wl_pointer_listener grant_events = {grant_enter, grant_leave, grant_motion, grant_button, grant_axis};

static void exercise_grants(void) {
    assert(seats[0]->seat != seats[1]->seat && seats[0]->pointer != seats[1]->pointer);
    advance(1, "grant:hold");
    assert(step[0] == 4 && step[1] == 4);
    advance(2, "grant:outside");
    assert(step[0] == 4 && step[1] == 4);
    advance(3, "grant:a");
    assert(step[0] == 6 && step[1] == 4);
    advance(4, "grant:b");
    assert(step[0] == 6 && step[1] == 6);
}

static void setup(int grants) {
    registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_events, NULL);
    sync_display();
    sync_display();
    assert(count == 3 && compositor && wm && shm && data && ime);
    static int configured[3];
    for (int i = 0; i < (grants ? 2 : 3); i++) {
        struct seat *s = seats[i];
        assert(s && (s->caps & WL_SEAT_CAPABILITY_KEYBOARD) && (s->caps & WL_SEAT_CAPABILITY_POINTER));
        s->pointer = wl_seat_get_pointer(s->seat);
        wl_pointer_add_listener(s->pointer, grants ? &grant_events : &pointer_events, s);
        if (grants) continue;
        s->keyboard = wl_seat_get_keyboard(s->seat);
        wl_keyboard_add_listener(s->keyboard, &keyboard_events, s);
        s->device = wl_data_device_manager_get_data_device(data, s->seat);
        wl_data_device_add_listener(s->device, &device_events, s);
        s->input = zwp_text_input_manager_v3_get_text_input(ime, s->seat);
        zwp_text_input_v3_add_listener(s->input, &text_events, s);
    }
    int window_count = grants ? 1 : 3;
    for (int i = 0; i < window_count; i++) {
        windows[i] = wl_compositor_create_surface(compositor);
        struct xdg_surface *xdg = xdg_wm_base_get_xdg_surface(wm, windows[i]);
        xdg_surface_add_listener(xdg, &xdg_events, &configured[i]);
        tops[i] = xdg_surface_get_toplevel(xdg);
        wl_surface_commit(windows[i]);
    }
    sync_display();
    int fd = memfd_create("seats", MFD_CLOEXEC);
    assert(fd >= 0);
    int rc = ftruncate(fd, window_count * 4096);
    assert(!rc);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, window_count * 4096);
    close(fd);
    for (int i = 0; i < window_count; i++) {
        assert(configured[i]);
        struct wl_buffer *buf = wl_shm_pool_create_buffer(pool, i * 4096, 32, 32, 128, WL_SHM_FORMAT_XRGB8888);
        wl_surface_attach(windows[i], buf, 0, 0);
        wl_surface_commit(windows[i]);
    }
    wl_shm_pool_destroy(pool);
    sync_display();
}

static void exercise(void) {
    advance(1, "phase:1");
    for (int i = 0; i < 3; i++) {
        struct seat *s = seats[i];
        assert(s->enters == 1 && s->presses == 1 && !s->releases && s->mods == 1);
    }
    advance(2, "phase:2");
    for (int i = 0; i < 3; i++) assert(seats[i]->enters == (i == 2 ? 1 : 2));
    advance(3, "phase:3");
    for (int i = 0; i < 3; i++) {
        struct seat *s = seats[i];
        assert(s->buttons == 1 && s->moved == 1);
        wl_pointer_set_cursor(s->pointer, s->enter_serial, wl_compositor_create_surface(compositor), i, 0);
    }
    assert(seats[0]->enter_serial != seats[1]->enter_serial && seats[0]->press_serial != seats[1]->press_serial);
    wl_pointer_set_cursor(seats[1]->pointer, seats[0]->enter_serial, NULL, 0, 0);
    advance(4, "phase:4");
    clipboard();
    for (int i = 0; i < 3; i++) {
        assert(seats[i]->enabled);
        zwp_text_input_v3_enable(seats[i]->input);
        zwp_text_input_v3_commit(seats[i]->input);
    }
    advance(5, "phase:5");
    for (int i = 0; i < 3; i++) assert(seats[i]->commits == 1 && seats[i]->done == 1);
    xdg_toplevel_move(tops[1], seats[1]->seat, seats[0]->press_serial);
    advance(6, "phase:6");
    advance(7, "phase:7");
    assert(removed == 4);
    struct seat *dead = seats[2];
    wl_pointer_set_cursor(dead->pointer, dead->enter_serial, NULL, 0, 0);
    wl_data_device_set_selection(dead->device, NULL, dead->press_serial);
    zwp_text_input_v3_commit(dead->input);
    wl_keyboard_release(dead->keyboard);
    wl_seat_get_pointer(dead->seat);
    struct wl_seat *late = wl_registry_bind(registry, dead->global, &wl_seat_interface, 3);
    wl_keyboard_release(wl_seat_get_keyboard(late));
    sync_display();
    advance(9, "phase:release");
    for (int i = 0; i < 2; i++) {
        struct seat *s = seats[i];
        assert(s->enabled && s->ups == 1 && s->releases == 1 && s->presses == 2);
    }
}

int main(int argc, char **argv) {
    assert(argc == 3);
    display = wl_display_connect(argv[1]);
    assert(display);
    int grants = !strcmp(argv[2], "grants");
    setup(grants);
    if (grants) exercise_grants();
    else if (!strcmp(argv[2], "reconnect")) {
        advance(8, "phase:8");
        for (int i = 0; i < 3; i++) assert(seats[i]->enters == 1 && seats[i]->mods == 0);
    } else exercise();
    assert(!wl_display_get_error(display));
    wl_display_disconnect(display);
    return 0;
}
