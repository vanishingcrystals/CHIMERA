/* Modulation must not change the parameter's own value or the saved state.
 * gcc -O2 -I <clap/include> -o modtest.exe modtest.c */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <clap/clap.h>
static const void *get_ext(const clap_host_t *h, const char *id) { return NULL; }
static void req(const clap_host_t *h) {}
static clap_host_t host = { CLAP_VERSION_INIT, NULL, "modtest", "Vanishing Crystals tests", "", "1", get_ext, req, req, req };
static union { clap_event_param_mod_t mod; clap_event_param_value_t val; } ev;
static uint32_t in_size(const clap_input_events_t *l) { return 1; }
static const clap_event_header_t *in_get(const clap_input_events_t *l, uint32_t i) { return &ev.mod.header; }
static bool out_push(const clap_output_events_t *l, const clap_event_header_t *e) { return true; }
static unsigned char sbuf[4096]; static int slen;
static int64_t w_(const clap_ostream_t *s, const void *b, uint64_t n) { memcpy(sbuf + slen, b, n); slen += (int)n; return (int64_t)n; }
static int fails;
static void send_mod(const clap_plugin_t *p, const clap_plugin_params_t *pr, double amount)
{
    memset(&ev, 0, sizeof ev);
    ev.mod.header.size = sizeof ev.mod; ev.mod.header.space_id = CLAP_CORE_EVENT_SPACE_ID; ev.mod.header.type = CLAP_EVENT_PARAM_MOD;
    ev.mod.param_id = 0; ev.mod.note_id = -1; ev.mod.port_index = -1; ev.mod.channel = -1; ev.mod.key = -1; ev.mod.amount = amount;
    clap_input_events_t in = { NULL, in_size, in_get }; clap_output_events_t out = { NULL, out_push };
    pr->flush(p, &in, &out);
}
static void send_val(const clap_plugin_t *p, const clap_plugin_params_t *pr, double v)
{
    memset(&ev, 0, sizeof ev);
    ev.val.header.size = sizeof ev.val; ev.val.header.space_id = CLAP_CORE_EVENT_SPACE_ID; ev.val.header.type = CLAP_EVENT_PARAM_VALUE;
    ev.val.param_id = 0; ev.val.note_id = -1; ev.val.port_index = -1; ev.val.channel = -1; ev.val.key = -1; ev.val.value = v;
    clap_input_events_t in = { NULL, in_size, in_get }; clap_output_events_t out = { NULL, out_push };
    pr->flush(p, &in, &out);
}
static double saved_input(const clap_plugin_t *p, const clap_plugin_state_t *st)
{
    clap_ostream_t os = { NULL, w_ }; slen = 0; st->save(p, &os);
    for (int o = 12; o + 12 <= slen; o += 12) { unsigned id; double d; memcpy(&id, sbuf + o, 4); memcpy(&d, sbuf + o + 4, 8); if (id == 0) return d; }
    return -999;
}
#define CHECK(cond, ...) do { int ok_ = (cond); printf("%s  ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)
int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: modtest.exe <CHIMERA.clap>\n"); return 2; }
    HMODULE dll = LoadLibraryA(argv[1]);
    if (!dll) { printf("FAIL load\n"); return 1; }
    const clap_plugin_entry_t *e = (const clap_plugin_entry_t *)GetProcAddress(dll, "clap_entry");
    if (!e->init(argv[1])) { printf("FAIL init\n"); return 1; }
    const clap_plugin_factory_t *f = e->get_factory(CLAP_PLUGIN_FACTORY_ID);
    const clap_plugin_t *p = f->create_plugin(f, &host, f->get_plugin_descriptor(f, 0)->id);
    if (!p || !p->init(p)) { printf("FAIL create\n"); return 1; }
    const clap_plugin_params_t *pr = p->get_extension(p, CLAP_EXT_PARAMS);
    const clap_plugin_state_t *st = p->get_extension(p, CLAP_EXT_STATE);
    double v0, v; pr->get_value(p, 0, &v0); printf("INPUT base before mod: %.3f\n", v0);
    send_mod(p, pr, 40.0);
    pr->get_value(p, 0, &v); CHECK(v == v0, "INPUT get_value after PARAM_MOD +40: %.3f (base %.3f)", v, v0);
    double s = saved_input(p, st); CHECK(s == v0, "saved state INPUT after PARAM_MOD +40: %.3f (base %.3f)", s, v0);
    send_val(p, pr, 25.0);
    pr->get_value(p, 0, &v); CHECK(v == 25.0, "INPUT get_value after PARAM_VALUE 25 (mod still +40): %.3f", v);
    s = saved_input(p, st); CHECK(s == 25.0, "saved state INPUT: %.3f (expected 25)", s);
    send_mod(p, pr, 0.0);
    pr->get_value(p, 0, &v); CHECK(v == 25.0, "INPUT get_value after the modulation returns to 0: %.3f", v);
    p->destroy(p);
    /* the modulation still reaches the audio: a quiet sine comes out louder with INPUT mod +40 */
    double rms[2];
    for (int k = 0; k < 2; ++k) {
        p = f->create_plugin(f, &host, f->get_plugin_descriptor(f, 0)->id); p->init(p);
        pr = p->get_extension(p, CLAP_EXT_PARAMS);
        if (k == 1) send_mod(p, pr, 40.0);
        p->activate(p, 48000, 1, 1024); p->start_processing(p);
        static float a[1024], b[1024]; float *in[2] = { a, a }, *out[2] = { b, b };
        clap_audio_buffer_t ai = { in, NULL, 2, 0, 0 }, ao = { out, NULL, 2, 0, 0 };
        clap_output_events_t oe = { NULL, out_push };
        clap_process_t prc = { 0 }; prc.frames_count = 1024; prc.audio_inputs = &ai; prc.audio_outputs = &ao;
        prc.audio_inputs_count = 1; prc.audio_outputs_count = 1; prc.in_events = NULL; prc.out_events = &oe;
        double acc = 0; long n = 0;
        for (int blk = 0; blk < 40; ++blk) {
            for (int i = 0; i < 1024; ++i) a[i] = (float)(0.03 * sin(2 * 3.14159265 * 440 * (blk * 1024 + i) / 48000.0));
            p->process(p, &prc);
            if (blk >= 20) for (int i = 0; i < 1024; ++i) { acc += (double)b[i] * b[i]; ++n; }
        }
        rms[k] = 20 * log10(sqrt(acc / n) + 1e-30);
        p->stop_processing(p); p->deactivate(p); p->destroy(p);
    }
    CHECK(rms[1] - rms[0] > 2.0, "audio: INPUT mod +40 raises a quiet sine by %.2f dB (out %.2f -> %.2f dBFS)", rms[1] - rms[0], rms[0], rms[1]);
    e->deinit();
    printf("\n%s\n", fails ? "MODULATION TEST FAILED" : "MODULATION TEST PASSED");
    return fails ? 1 : 0;
}
