/* Latency at several sample rates, and changed() when it differs.
 * gcc -O2 -I <clap/include> -o latency.exe latency.c */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <clap/clap.h>
static uint32_t ev_size(const clap_input_events_t *l) { return 0; }
static const clap_event_header_t *ev_get(const clap_input_events_t *l, uint32_t i) { return NULL; }
static bool ev_push(const clap_output_events_t *l, const clap_event_header_t *e) { return true; }
static int changed_calls;
static void lchanged(const clap_host_t *h) { changed_calls++; }
static const clap_host_latency_t hl = { lchanged };
static const void *get_ext(const clap_host_t *h, const char *id) { return !strcmp(id, CLAP_EXT_LATENCY) ? &hl : NULL; }
static void noop(const clap_host_t *h) {}
static const clap_host_t host = { CLAP_VERSION_INIT, NULL, "lat", "Vanishing Crystals tests", "", "1", get_ext, noop, noop, noop };
int main(int argc, char **argv)
{
    if (argc < 2) { printf("usage: latency.exe <CHIMERA.clap>\n"); return 2; }
    HMODULE dll = LoadLibraryA(argv[1]);
    if (!dll) { printf("FAIL load\n"); return 1; }
    const clap_plugin_entry_t *entry = (const void *)GetProcAddress(dll, "clap_entry");
    if (!entry->init(argv[1])) { printf("FAIL init\n"); return 1; }
    const clap_plugin_factory_t *f = entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
    const clap_plugin_t *p = f->create_plugin(f, &host, "com.vanishingcrystals.chimera");
    if (!p || !p->init(p)) { printf("FAIL create\n"); return 1; }
    const clap_plugin_latency_t *lt = p->get_extension(p, CLAP_EXT_LATENCY);
    const clap_plugin_tail_t *tl = p->get_extension(p, CLAP_EXT_TAIL);
    uint32_t prev = lt->get(p);
    printf("before activate: latency %u tail %u\n", prev, tl->get(p));
    double rates[] = { 44100, 48000, 48000, 96000, 192000, 22050, 44100 };
    int fails = 0;
    for (int i = 0; i < 7; ++i) {
        int c0 = changed_calls;
        bool ok = p->activate(p, rates[i], 1, 512);
        uint32_t lat = lt->get(p);
        int calls = changed_calls - c0, want = (lat != prev) ? 1 : 0;
        int pass = ok && lat > 0 && calls == want;
        printf("%s  activate %6.0f -> %d latency %u tail %u, changed() calls during activate %d (expected %d)\n",
               pass ? "PASS" : "FAIL", rates[i], ok, lat, tl->get(p), calls, want);
        fails += !pass;
        prev = lat;
        p->deactivate(p);
    }
    /* unsupported rates pass through; a normal rate afterwards limits again */
    double odd[] = { 1234.5678, 1234567.8, 48000 };
    for (int i = 0; i < 3; ++i) {
        int c0 = changed_calls;
        bool ok = p->activate(p, odd[i], 1, 512);
        uint32_t lat = lt->get(p);
        int calls = changed_calls - c0, want = (lat != prev) ? 1 : 0;
        static float in[2][512], out[2][512]; float *ip[2] = { in[0], in[1] }, *op[2] = { out[0], out[1] };
        for (int k = 0; k < 512; ++k) { in[0][k] = in[1][k] = (k & 1) ? 1.9f : -1.9f; out[0][k] = out[1][k] = 0; }
        clap_audio_buffer_t ib = { ip, NULL, 2, 0, 0 }, ob = { op, NULL, 2, 0, 0 };
        clap_input_events_t ie = { NULL, ev_size, ev_get }; clap_output_events_t oe = { NULL, ev_push };
        int same = 1; double pk = 0;
        if (ok) {
            p->start_processing(p);
            for (int b = 0; b < 4; ++b) {
                clap_process_t pr = { -1, 512, NULL, &ib, &ob, 1, 1, &ie, &oe };
                p->process(p, &pr);
            }
            p->stop_processing(p);
            for (int k = 0; k < 512; ++k) { if (out[0][k] != in[0][k] || out[1][k] != in[1][k]) same = 0; if (fabs(out[0][k]) > pk) pk = fabs(out[0][k]); }
        }
        int passthru = odd[i] < 8000 || odd[i] > 400000;
        int pass = ok && calls == want && (passthru ? (lat == 0 && same) : (lat > 0 && !same && pk < 1.2));
        printf("%s  activate %10.4f -> %d latency %u, changed() %d (expected %d), %s (output peak %.3f, input peak 1.900)\n",
               pass ? "PASS" : "FAIL", odd[i], ok, lat, calls, want, passthru ? (same ? "pass-through: output == input" : "output != input") : "limited", pk);
        fails += !pass;
        prev = lat;
        p->deactivate(p);
    }
    p->destroy(p);
    /* the same as the first activate of a new instance, and with NaN */
    double fresh[] = { 768000, NAN };
    for (int i = 0; i < 2; ++i) {
        p = f->create_plugin(f, &host, "com.vanishingcrystals.chimera");
        if (!p || !p->init(p)) { printf("FAIL create\n"); return 1; }
        lt = p->get_extension(p, CLAP_EXT_LATENCY); tl = p->get_extension(p, CLAP_EXT_TAIL);
        bool ok = p->activate(p, fresh[i], 1, 512);
        static float in[2][512], out[2][512]; float *ip[2] = { in[0], in[1] }, *op[2] = { out[0], out[1] };
        for (int k = 0; k < 512; ++k) { in[0][k] = in[1][k] = (k & 1) ? 1.9f : -1.9f; out[0][k] = out[1][k] = 0; }
        clap_audio_buffer_t ib = { ip, NULL, 2, 0, 0 }, ob = { op, NULL, 2, 0, 0 };
        clap_input_events_t ie = { NULL, ev_size, ev_get }; clap_output_events_t oe = { NULL, ev_push };
        clap_process_t pr = { -1, 512, NULL, &ib, &ob, 1, 1, &ie, &oe };
        int same = 1;
        if (ok) { p->start_processing(p); p->process(p, &pr); p->stop_processing(p); same = !memcmp(in, out, sizeof in); }
        int pass = ok && lt->get(p) == 0 && tl->get(p) == 0 && same;
        printf("%s  fresh instance, first activate %g -> %d latency %u tail %u, output == input %d\n", pass ? "PASS" : "FAIL", fresh[i], ok, lt->get(p), tl->get(p), same);
        fails += !pass;
        if (ok) p->deactivate(p);
        p->destroy(p);
    }
    entry->deinit();
    printf("\n%s\n", fails ? "LATENCY TEST FAILED" : "LATENCY TEST PASSED");
    return fails ? 1 : 0;
}
