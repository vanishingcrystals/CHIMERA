/* Edge cases: A in-place audio, B large blocks, C mono, D text conversion, E state values,
 * F process before activate, G damaged states, H decimal comma.
 * gcc -O2 -I <clap/include> -o edge.exe edge.c */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <clap/clap.h>

static LONG WINAPI veh(EXCEPTION_POINTERS *ep)
{
    DWORD code = ep->ExceptionRecord->ExceptionCode;
    if (code != EXCEPTION_ACCESS_VIOLATION && code != EXCEPTION_STACK_OVERFLOW) return EXCEPTION_CONTINUE_SEARCH;
    HMODULE m = NULL; char name[MAX_PATH] = "?";
    if (GetModuleHandleExA(6, ep->ExceptionRecord->ExceptionAddress, &m)) GetModuleFileNameA(m, name, MAX_PATH);
    printf("CRASH %08lx in %s + 0x%llx\n", code, name, (unsigned long long)((char *)ep->ExceptionRecord->ExceptionAddress - (char *)m));
    fflush(stdout); TerminateProcess(GetCurrentProcess(), 3); return 0;
}
static const void *get_ext(const clap_host_t *h, const char *id) { return NULL; }
static void noop(const clap_host_t *h) {}
static const clap_host_t host = { CLAP_VERSION_INIT, NULL, "edge", "Vanishing Crystals tests", "", "1", get_ext, noop, noop, noop };
static uint32_t ev_size(const clap_input_events_t *l) { return 0; }
static const clap_event_header_t *ev_get(const clap_input_events_t *l, uint32_t i) { return NULL; }
static bool ev_push(const clap_output_events_t *l, const clap_event_header_t *e) { return true; }
static const clap_plugin_entry_t *entry;
static int fails;
#define CHECK(cond, ...) do { int ok_ = (cond); printf("%s  ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)

static const clap_plugin_t *mk(void)
{
    const clap_plugin_factory_t *f = entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
    const clap_plugin_t *p = f->create_plugin(f, &host, "com.vanishingcrystals.chimera");
    if (!p || !p->init(p)) { printf("FAIL create\n"); exit(1); }
    return p;
}
#define NB 2048
static float sig[2][NB * 40];
static void run(const clap_plugin_t *p, int inplace, float *res, int nch, uint32_t block, int nblocks)
{
    static float ibuf[2][100000], obuf[2][100000];
    float *in[2] = { ibuf[0], ibuf[1] }, *out[2];
    if (inplace) { out[0] = ibuf[0]; out[1] = ibuf[1]; } else { out[0] = obuf[0]; out[1] = obuf[1]; }
    clap_audio_buffer_t ai = { in, NULL, (uint32_t)nch, 0, 0 }, ao = { out, NULL, (uint32_t)nch, 0, 0 };
    clap_input_events_t ie = { NULL, ev_size, ev_get }; clap_output_events_t oe = { NULL, ev_push };
    clap_process_t pr = { 0 }; pr.frames_count = block; pr.audio_inputs = &ai; pr.audio_outputs = &ao;
    pr.audio_inputs_count = 1; pr.audio_outputs_count = 1; pr.in_events = &ie; pr.out_events = &oe;
    p->start_processing(p);
    for (int b = 0; b < nblocks; ++b) {
        for (int c = 0; c < nch; ++c) memcpy(ibuf[c], sig[c] + (size_t)b * block, block * 4);
        p->process(p, &pr);
        for (int c = 0; c < nch; ++c) memcpy(res + (size_t)c * block * nblocks + (size_t)b * block, out[c], block * 4);
        pr.steady_time += block;
    }
    p->stop_processing(p);
}

static int valid_utf8(const char *s)
{
    const unsigned char *u = (const unsigned char *)s;
    while (*u) {
        int n = *u < 0x80 ? 0 : (*u & 0xE0) == 0xC0 ? 1 : (*u & 0xF0) == 0xE0 ? 2 : (*u & 0xF8) == 0xF0 ? 3 : -1;
        if (n < 0) return 0;
        ++u;
        for (int k = 0; k < n; ++k, ++u) if ((*u & 0xC0) != 0x80) return 0;
    }
    return 1;
}

/* state image: "CHMR", version, count, then (id u32, value f64) */
static unsigned char st[256]; static size_t st_len, st_pos;
static int64_t st_read(const clap_istream_t *s, void *b, uint64_t n) { if (st_pos + n > st_len) n = st_len - st_pos; memcpy(b, st + st_pos, n); st_pos += n; return (int64_t)n; }
static void st_put(uint32_t id, double v) { memcpy(st + st_len, &id, 4); memcpy(st + st_len + 4, &v, 8); st_len += 12; }

/* H: what a Spanish, German, French ... Windows answers */
static int WINAPI comma_GetLocaleInfoA(LCID lc, LCTYPE t, LPSTR buf, int cch)
{
    if ((t & 0xFFFF) == LOCALE_SDECIMAL) { if (cch == 0) return 2; strcpy(buf, ","); return 2; }
    if ((t & 0xFFFF) == LOCALE_STHOUSAND) { if (cch == 0) return 2; strcpy(buf, "."); return 2; }
    return GetLocaleInfoA(lc, t, buf, cch);
}
static int patch_iat(HMODULE m, const char *fn, void *to)
{
    unsigned char *b = (unsigned char *)m; IMAGE_NT_HEADERS *nt = (void *)(b + ((IMAGE_DOS_HEADER *)b)->e_lfanew);
    IMAGE_IMPORT_DESCRIPTOR *d = (void *)(b + nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress);
    int hits = 0;
    for (; d->Name; ++d) {
        IMAGE_THUNK_DATA *o = (void *)(b + d->OriginalFirstThunk), *f = (void *)(b + d->FirstThunk);
        for (; o->u1.AddressOfData; ++o, ++f) {
            if (o->u1.Ordinal & IMAGE_ORDINAL_FLAG64) continue;
            IMAGE_IMPORT_BY_NAME *nm = (void *)(b + o->u1.AddressOfData);
            if (!strcmp((char *)nm->Name, fn)) { DWORD old; VirtualProtect(&f->u1.Function, 8, PAGE_READWRITE, &old); f->u1.Function = (ULONG_PTR)to; VirtualProtect(&f->u1.Function, 8, old, &old); hits++; }
        }
    }
    return hits;
}

int main(int argc, char **argv)
{
    if (argc < 2) { printf("usage: edge.exe <CHIMERA.clap>\n"); return 2; }
    AddVectoredExceptionHandler(1, veh);
    HMODULE dll = LoadLibraryA(argv[1]);
    if (!dll) { printf("FAIL load\n"); return 1; }
    entry = (const void *)GetProcAddress(dll, "clap_entry");
    if (!entry->init(argv[1])) { printf("FAIL init\n"); return 1; }
    for (int i = 0; i < NB * 40; ++i) {
        double t = i / 48000.0;
        sig[0][i] = (float)(1.4 * sin(2 * 3.14159 * 110 * t) * (0.5 + 0.5 * sin(2 * 3.14159 * 3 * t)));
        sig[1][i] = (float)(1.2 * sin(2 * 3.14159 * 170 * t));
    }
    static float r1[2 * NB * 40], r2[2 * NB * 40];
    /* F */
    {
        const clap_plugin_t *p = mk();
        float z[64] = { 0 }, o[64]; float *in[2] = { z, z }, *out[2] = { o, o };
        clap_audio_buffer_t ai = { in, NULL, 2, 0, 0 }, ao = { out, NULL, 2, 0, 0 };
        clap_input_events_t ie = { NULL, ev_size, ev_get }; clap_output_events_t oe = { NULL, ev_push };
        clap_process_t pr = { 0 }; pr.frames_count = 64; pr.audio_inputs = &ai; pr.audio_outputs = &ao;
        pr.audio_inputs_count = 1; pr.audio_outputs_count = 1; pr.in_events = &ie; pr.out_events = &oe;
        int r = p->process(p, &pr);
        CHECK(r == CLAP_PROCESS_ERROR, "F process() before activate -> %d (expected CLAP_PROCESS_ERROR, no crash)", r);
        p->destroy(p);
    }
    /* A */
    const clap_plugin_t *p = mk(); p->activate(p, 48000, 1, NB); run(p, 0, r1, 2, NB, 20); p->deactivate(p); p->destroy(p);
    p = mk(); p->activate(p, 48000, 1, NB); run(p, 1, r2, 2, NB, 20); p->deactivate(p); p->destroy(p);
    double md = 0, pk = 0; for (int i = 0; i < 2 * NB * 20; ++i) { double d = fabs(r1[i] - r2[i]); if (d > md) md = d; if (fabs(r1[i]) > pk) pk = fabs(r1[i]); }
    CHECK(md == 0.0 && pk > 0.01, "A in-place vs out-of-place: max |diff| = %g (out-of-place peak %g)", md, pk);
    /* B */
    p = mk();
    int ok = p->activate(p, 48000, 1, 100000);
    run(p, 0, r1, 2, 8192, 8);
    int bad = 0; double pkb = 0; for (int i = 0; i < 2 * 8192 * 8; ++i) { if (!isfinite(r1[i])) bad++; if (fabs(r1[i]) > pkb) pkb = fabs(r1[i]); }
    CHECK(ok && bad == 0, "B activate(max_frames=100000) -> %d; 8192-frame blocks: non-finite %d, peak %g", ok, bad, pkb);
    p->deactivate(p); p->destroy(p);
    /* C */
    p = mk();
    const clap_plugin_audio_ports_config_t *pc = p->get_extension(p, CLAP_EXT_AUDIO_PORTS_CONFIG);
    int sel = pc->select(p, 1);
    p->activate(p, 48000, 1, NB); run(p, 0, r1, 1, NB, 10);
    double pkc = 0; bad = 0; for (int i = 0; i < NB * 10; ++i) { if (!isfinite(r1[i])) bad++; if (fabs(r1[i]) > pkc) pkc = fabs(r1[i]); }
    CHECK(sel && bad == 0 && pkc > 0.01, "C mono select -> %d, peak %g, non-finite %d", sel, pkc, bad);
    p->deactivate(p);
    /* D */
    const clap_plugin_params_t *pa = p->get_extension(p, CLAP_EXT_PARAMS);
    double v = -1; bool b;
    b = pa->text_to_value(p, 1, "banana", &v);     CHECK(!b, "D text_to_value(CEILING, \"banana\") rejected (returned %d)", b);
    b = pa->text_to_value(p, 1, "", &v);           CHECK(!b, "D text_to_value(CEILING, \"\") rejected (returned %d)", b);
    b = pa->text_to_value(p, 0, "nan", &v);        CHECK(!b, "D text_to_value(INPUT, \"nan\") rejected (returned %d)", b);
    b = pa->text_to_value(p, 8, "maybe", &v);      CHECK(!b, "D text_to_value(BYPASS, \"maybe\") rejected (returned %d)", b);
    b = pa->text_to_value(p, 7, "fast", &v);       CHECK(!b, "D text_to_value(RPM, \"fast\") rejected (returned %d)", b);
    v = 0; b = pa->text_to_value(p, 1, "-1.5 dBTP", &v); CHECK(b && fabs(v + 1.5) < 1e-9, "D text_to_value(CEILING, \"-1.5 dBTP\") -> %d %g", b, v);
    v = 0; b = pa->text_to_value(p, 1, "+12", &v);  CHECK(b && v == 0.0, "D text_to_value(CEILING, \"+12\") clamps to the max -> %d %g", b, v);
    v = 0; b = pa->text_to_value(p, 8, "On", &v);   CHECK(b && v == 1.0, "D text_to_value(BYPASS, \"On\") -> %d %g", b, v);
    v = 0; b = pa->text_to_value(p, 7, "7200 RPM", &v); CHECK(b && v == 2.0, "D text_to_value(RPM, \"7200 RPM\") -> %d %g", b, v);
    char buf[64];
    b = pa->value_to_text(p, 3, 0.0, buf, sizeof buf);
    CHECK(b && !strstr(buf, "-2147483648") && !strncmp(buf, "30.0 Hz", 7), "D value_to_text(INERTIA, 0.0) clamps -> '%s'", buf);
    b = pa->value_to_text(p, 0, 50.0, buf, 8);
    CHECK(b && valid_utf8(buf) && strlen(buf) < 8, "D value_to_text(INPUT, 50, cap 8) -> '%s' (valid UTF-8: %d)", buf, valid_utf8(buf));
    for (unsigned cap = 2; cap < 24; ++cap) {
        b = pa->value_to_text(p, 0, 50.0, buf, cap);
        if (!b || !valid_utf8(buf) || strlen(buf) >= cap) { CHECK(0, "D value_to_text cap %u -> '%s'", cap, buf); break; }
    }
    for (int i = 0; i < 10; ++i) {
        clap_param_info_t pi; pa->get_info(p, i, &pi); pa->value_to_text(p, pi.id, pi.default_value, buf, sizeof buf);
        double back = -999; bool rb = pa->text_to_value(p, pi.id, buf, &back);
        CHECK(rb && fabs(back - pi.default_value) < 0.051, "D param %d %-8s min %g max %g def %g -> '%s' -> %g", pi.id, pi.name, pi.min_value, pi.max_value, pi.default_value, buf, back);
    }
    p->destroy(p);
    /* E */
    p = mk();
    pa = p->get_extension(p, CLAP_EXT_PARAMS);
    const clap_plugin_state_t *sp = p->get_extension(p, CLAP_EXT_STATE);
    clap_param_info_t in0, ce1, rp7, me4; pa->get_info(p, 4, &me4); pa->get_info(p, 0, &in0); pa->get_info(p, 1, &ce1); pa->get_info(p, 7, &rp7);
    uint32_t hdr[3] = { 0x524D4843u, 2, 5 }; memcpy(st, hdr, 12); st_len = 12; st_pos = 0;
    st_put(0, NAN); st_put(1, 12.0); st_put(7, 7.6); st_put(3, -1e300); st_put(4, NAN);
    clap_istream_t is = { NULL, st_read };
    b = sp->load(p, &is);
    double vi, vc, vr, vn; pa->get_value(p, 0, &vi); pa->get_value(p, 1, &vc); pa->get_value(p, 7, &vr); pa->get_value(p, 3, &vn);
    CHECK(b && vi == in0.default_value, "E state INPUT = NaN -> get_value %g (default %g)", vi, in0.default_value);
    CHECK(vc == ce1.max_value, "E state CEILING = +12 -> get_value %g (max %g)", vc, ce1.max_value);
    CHECK(vr == rp7.max_value, "E state RPM = 7.6 -> get_value %g (max %g)", vr, rp7.max_value);
    CHECK(vn == 30.0, "E state INERTIA = -1e300 -> get_value %g (min 30)", vn);
    double vm; pa->get_value(p, 4, &vm);
    CHECK(vm == me4.default_value && vm != 0.0, "E state MELT = NaN -> get_value %g (default %g)", vm, me4.default_value);
    /* G */
    hdr[1] = 2; hdr[2] = 2; memcpy(st, hdr, 12); st_len = 12; st_pos = 0; st_put(1, -2.0); st_put(4, 77.0); size_t whole = st_len;
    b = sp->load(p, &is); pa->get_value(p, 1, &vc); pa->get_value(p, 4, &vm);
    CHECK(b && vc == -2.0 && vm == 77.0, "G a whole state still loads (%d, CEILING %g, MELT %g)", b, vc, vm);
    int bad_trunc = 0;
    for (size_t n = whole - 1; n >= 12; --n) {
        memcpy(st, hdr, 12); st_len = 12; st_pos = 0; st_put(1, -0.5); st_put(4, 11.0); st_len = n;
        b = sp->load(p, &is); pa->get_value(p, 1, &vc); pa->get_value(p, 4, &vm);
        if (b || vc != -2.0 || vm != 77.0) bad_trunc++;
    }
    CHECK(bad_trunc == 0, "G every truncation (12 .. %zu bytes) is refused and changes nothing (%d bad)", whole - 1, bad_trunc);
    hdr[2] = 0xFFFFFFFFu; memcpy(st, hdr, 12); st_len = 12; st_pos = 0; st_put(1, -0.5);
    b = sp->load(p, &is); pa->get_value(p, 1, &vc); CHECK(!b && vc == -2.0, "G count 0xFFFFFFFF refused (%d, CEILING %g)", b, vc);
    hdr[1] = 3; hdr[2] = 1; memcpy(st, hdr, 12); st_len = 12; st_pos = 0; st_put(1, -0.5);
    b = sp->load(p, &is); pa->get_value(p, 1, &vc); CHECK(!b && vc == -2.0, "G a future state version is refused (%d, CEILING %g)", b, vc);
    /* H: last, the import stays patched.  The texts are built without Format(),
     * so the import is normally gone (0 hits: nothing left to depend on the locale); a build that
     * brings it back gets the comma locale and must still pass */
    int hits = patch_iat(dll, "GetLocaleInfoA", comma_GetLocaleInfoA);
    CHECK(hits <= 1, "H GetLocaleInfoA imports patched in CHIMERA.clap: %d (0 = the texts cannot depend on the locale)", hits);
    pa->value_to_text(p, 1, -0.09, buf, sizeof buf);
    CHECK(!strncmp(buf, "-0.1", 4), "H value_to_text(CEILING, -0.09) rounds, it does not cut -> '%s'", buf);
    pa->value_to_text(p, 1, -1.5, buf, sizeof buf);
    CHECK(!strncmp(buf, "-1.5", 4), "H value_to_text(CEILING, -1.5) in a comma locale -> '%s'", buf);
    int bad_rt = 0;
    for (int i = 0; i < 10; ++i) {
        clap_param_info_t pi; pa->get_info(p, i, &pi);
        if (pi.flags & CLAP_PARAM_IS_STEPPED) continue;
        for (int k = 0; k <= 40; ++k) {
            double x = pi.min_value + (pi.max_value - pi.min_value) * k / 40.0, back = -999;
            pa->value_to_text(p, i, x, buf, sizeof buf);
            if (!pa->text_to_value(p, i, buf, &back) || fabs(back - x) > 0.051) { if (!bad_rt) printf("    %s %g -> '%s' -> %g\n", pi.name, x, buf, back); bad_rt++; }
        }
    }
    CHECK(bad_rt == 0, "H value -> text -> value round-trips for every continuous parameter (%d bad)", bad_rt);
    v = 0; b = pa->text_to_value(p, 1, "-1,5 dBTP", &v); CHECK(b && fabs(v + 1.5) < 1e-9, "H a typed \"-1,5 dBTP\" -> %d %g", b, v);
    p->destroy(p);
    entry->deinit();
    printf("\n%s (%d failed)\n", fails ? "EDGE TESTS FAILED" : "EDGE TESTS PASSED", fails);
    return fails ? 1 : 0;
}
