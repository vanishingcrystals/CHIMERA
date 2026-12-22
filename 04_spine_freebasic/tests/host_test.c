/* Small CLAP host for the shared memory test. Checks that every gesture arrives complete.
 * gcc -O2 -I <clap/include> -o host_test.exe host_test.c */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <clap/clap.h>

static int flush_requested = 0, timer_registered = 0;
static clap_id timer_id = 7;

static bool tm_register(const clap_host_t *h, uint32_t ms, clap_id *id) { *id = timer_id; timer_registered = (int)ms; return true; }
static bool tm_unregister(const clap_host_t *h, clap_id id) { return true; }
static const clap_host_timer_support_t host_timer = { tm_register, tm_unregister };
static void pr_rescan(const clap_host_t *h, clap_param_rescan_flags f) {}
static void pr_clear(const clap_host_t *h, clap_id id, clap_param_clear_flags f) {}
static void pr_flush(const clap_host_t *h) { flush_requested = 1; }
static const clap_host_params_t host_params = { pr_rescan, pr_clear, pr_flush };
static void lt_changed(const clap_host_t *h) {}
static const clap_host_latency_t host_latency = { lt_changed };
static void st_dirty(const clap_host_t *h) {}
static const clap_host_state_t host_state = { st_dirty };
static void lg_log(const clap_host_t *h, clap_log_severity s, const char *m) { printf("  [plugin log %d] %s\n", s, m); }
static const clap_host_log_t host_log = { lg_log };

static const void *get_ext(const clap_host_t *h, const char *id)
{
    if (!strcmp(id, CLAP_EXT_TIMER_SUPPORT)) return &host_timer;
    if (!strcmp(id, CLAP_EXT_PARAMS)) return &host_params;
    if (!strcmp(id, CLAP_EXT_LATENCY)) return &host_latency;
    if (!strcmp(id, CLAP_EXT_STATE)) return &host_state;
    if (!strcmp(id, CLAP_EXT_LOG)) return &host_log;
    return NULL;
}
static void req_restart(const clap_host_t *h) {}
static void req_process(const clap_host_t *h) {}
static void req_callback(const clap_host_t *h) {}
static const clap_host_t host = { CLAP_VERSION_INIT, NULL, "chimera-shm-test", "Vanishing Crystals", "", "1.0",
                                  get_ext, req_restart, req_process, req_callback };

/* ---- event lists */
#define MAXEV 4096
typedef struct { int type; int pid; double v; double t; } rec_t;
static rec_t rec[MAXEV]; static int nrec = 0; static double now_s = 0;
static bool out_push(const clap_output_events_t *l, const clap_event_header_t *e)
{
    if (nrec >= MAXEV || e->space_id != CLAP_CORE_EVENT_SPACE_ID) return true;
    if (e->type == CLAP_EVENT_PARAM_VALUE) {
        const clap_event_param_value_t *pv = (const void *)e;
        rec[nrec++] = (rec_t){ 0, (int)pv->param_id, pv->value, now_s };
    } else if (e->type == CLAP_EVENT_PARAM_GESTURE_BEGIN || e->type == CLAP_EVENT_PARAM_GESTURE_END) {
        const clap_event_param_gesture_t *g = (const void *)e;
        rec[nrec++] = (rec_t){ e->type == CLAP_EVENT_PARAM_GESTURE_BEGIN ? 1 : 3, (int)g->param_id, 0, now_s };
    }
    return true;
}
static const clap_output_events_t out_ev = { NULL, out_push };
static clap_event_param_value_t inject; static int inject_now = 0;
static uint32_t in_size(const clap_input_events_t *l) { return inject_now ? 1 : 0; }
static const clap_event_header_t *in_get(const clap_input_events_t *l, uint32_t i) { return &inject.header; }
static const clap_input_events_t in_ev = { NULL, in_size, in_get };

int main(void)
{
    char path[MAX_PATH]; GetFullPathNameA("CHIMERA.clap", MAX_PATH, path, NULL);
    HMODULE dll = LoadLibraryA(path);
    if (!dll) { printf("FAIL cannot load %s\n", path); return 1; }
    const clap_plugin_entry_t *entry = (const void *)GetProcAddress(dll, "clap_entry");
    if (!entry || !entry->init(path)) { printf("FAIL clap_entry\n"); return 1; }
    const clap_plugin_factory_t *fac = entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
    const clap_plugin_t *pl = fac->create_plugin(fac, &host, "com.vanishingcrystals.chimera");
    if (!pl || !pl->init(pl)) { printf("FAIL create/init\n"); return 1; }
    const clap_plugin_gui_t *gui = pl->get_extension(pl, CLAP_EXT_GUI);
    const clap_plugin_params_t *par = pl->get_extension(pl, CLAP_EXT_PARAMS);
    const clap_plugin_timer_support_t *tim = pl->get_extension(pl, CLAP_EXT_TIMER_SUPPORT);
    printf("plugin loaded; timer registered at %d ms; gui ext %s\n", timer_registered, gui ? "yes" : "no");
    if (!gui || !par || !tim || !timer_registered) { printf("FAIL missing extension\n"); return 1; }
    if (!pl->activate(pl, 48000.0, 32, 512) || !pl->start_processing(pl)) { printf("FAIL activate\n"); return 1; }
    if (!gui->create(pl, CLAP_WINDOW_API_WIN32, true)) { printf("FAIL gui create\n"); return 1; }
    gui->set_scale(pl, 1.0);
    uint32_t w = 0, h = 0; gui->get_size(pl, &w, &h);
    printf("gui size %u x %u\n", w, h);
    gui->show(pl);

    static float il[512], ir[512], ol[512], orr[512];
    float *in[2] = { il, ir }, *out[2] = { ol, orr };
    clap_audio_buffer_t ain = { in, NULL, 2, 0, 0 }, aout = { out, NULL, 2, 0, 0 };
    clap_process_t pr = { 0 };
    pr.frames_count = 512; pr.audio_inputs = &ain; pr.audio_outputs = &aout;
    pr.audio_inputs_count = 1; pr.audio_outputs_count = 1; pr.in_events = &in_ev; pr.out_events = &out_ev;
    memset(&inject, 0, sizeof inject);
    inject.header.size = sizeof inject; inject.header.space_id = CLAP_CORE_EVENT_SPACE_ID;
    inject.header.type = CLAP_EVENT_PARAM_VALUE; inject.param_id = 5; inject.value = 3.5;
    inject.note_id = -1; inject.port_index = -1; inject.channel = -1; inject.key = -1;

    DWORD t0 = GetTickCount(), last_timer = t0; double ph = 0; int injected = 0, flushes = 0;
    while (GetTickCount() - t0 < 4000) {
        now_s = (GetTickCount() - t0) / 1000.0;
        /* 220 Hz with a 2 Hz swell and a click every 250 ms, so the history has something to show */
        for (int i = 0; i < 512; ++i) {
            double t = (pr.steady_time + i) / 48000.0;
            double env = 0.45 + 0.4 * sin(2 * 3.14159265 * 2.0 * t);
            double click = (fmod(t, 0.25) < 0.004) ? 1.6 * exp(-fmod(t, 0.25) / 0.001) : 0.0;
            il[i] = ir[i] = (float)(env * sin(ph) + click);
            ph += 2 * 3.14159265 * 220 / 48000;
        }
        inject_now = (!injected && now_s >= 1.0); if (inject_now) injected = 1;
        pl->process(pl, &pr);
        pr.steady_time += 512; inject_now = 0;
        if (GetTickCount() - last_timer >= 30) { tim->on_timer(pl, timer_id); last_timer = GetTickCount(); }
        if (flush_requested) { flush_requested = 0; ++flushes; }   /* we process continuously: flush happens in process */
        Sleep(10);
    }
    gui->hide(pl);
    gui->destroy(pl);           /* raises gui_should_quit, waits up to 1.5 s for the Face */
    pl->stop_processing(pl); pl->deactivate(pl); pl->destroy(pl); entry->deinit();

    /* ---- verdicts */
    int fails = 0;
    printf("\nparameter events received from the plugin (%d):\n", nrec);
    for (int i = 0; i < nrec; ++i)
        if (rec[i].pid != 5)
            printf("  t=%.3f  %-6s param %d  %s%.2f\n", rec[i].t, rec[i].type == 1 ? "BEGIN" : rec[i].type == 3 ? "END" : "value",
                   rec[i].pid, rec[i].type ? "" : "= ", rec[i].type ? 0.0 : rec[i].v);
    /* The Spine samples the Face every 30 ms, so two drags finished inside one tick reach the host
     * as one gesture: what must hold is balance and the final value, not the number of pairs. */
    int pids[3] = { 0, 8, 4 }; double last_expected[3] = { 60.0, 1.0, 55.0 }; int min_pairs[3] = { 1, 1, 1 };
    const char *names[3] = { "INPUT drag", "BYPASS click", "MELT double drag" };
    for (int k = 0; k < 3; ++k) {
        int depth = 0, pairs = 0, bad = 0; double last = -1;
        for (int i = 0; i < nrec; ++i) {
            if (rec[i].pid != pids[k]) continue;
            if (rec[i].type == 1) { if (depth) bad = 1; depth = 1; }
            else if (rec[i].type == 3) { if (!depth) bad = 1; depth = 0; ++pairs; }
            else { if (!depth) bad = 1; last = rec[i].v; }
        }
        int ok = !bad && depth == 0 && pairs >= min_pairs[k] && fabs(last - last_expected[k]) < 1e-6;
        printf("%s  %-17s gestures balanced: %s, begin/end pairs %d, last value %.2f (expected %.2f)\n",
               ok ? "PASS" : "FAIL", names[k], (!bad && depth == 0) ? "yes" : "NO", pairs, last, last_expected[k]);
        fails += !ok;
    }
    printf("host automation injected at t=1.0 s: %s; flush requests while processing: %d\n", injected ? "yes" : "no", flushes);

    FILE *f = fopen("mock_face_log.txt", "r");
    if (!f) { printf("FAIL no mock_face_log.txt (the Face was not spawned)\n"); return 1; }
    char line[512]; int seen_auto = 0, seen_quit = 0, seen_meter = 0, seen_hb = 0;
    printf("\nmock Face log:\n");
    while (fgets(line, sizeof line, f)) {
        printf("  %s", line);
        if (strstr(line, "SEEK seen in SHM: yes")) seen_auto = 1;
        if (strstr(line, "quit flag seen")) seen_quit = 1;
        if (strstr(line, "plugin heartbeat moving: yes")) seen_hb = 1;
        if (strstr(line, "meter_seq advanced by") && !strstr(line, "advanced by 0,")) seen_meter = 1;
    }
    fclose(f);
    printf("%s  plugin heartbeat seen by the Face\n", seen_hb ? "PASS" : "FAIL"); fails += !seen_hb;
    printf("%s  host automation reached the Face through SHM\n", seen_auto ? "PASS" : "FAIL"); fails += !seen_auto;
    printf("%s  meters advancing in SHM\n", seen_meter ? "PASS" : "FAIL"); fails += !seen_meter;
    printf("%s  Face saw gui_should_quit and exited\n", seen_quit ? "PASS" : "FAIL"); fails += !seen_quit;
    printf("\n%s\n", fails ? "SHM PROTOCOL TEST FAILED" : "SHM PROTOCOL TEST PASSED");
    return fails ? 1 : 0;
}
