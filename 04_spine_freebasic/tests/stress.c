/* Loads and unloads the plugin over and over.
 *   stress.exe <CHIMERA.clap> <cycles> <mode>
 *   0 init and destroy   1 with an empty state   2 with audio and state
 *   3 with a full unload   4 with Tier B   5 with Tier B, no host timer
 * gcc -O2 -I <clap/include> -o stress.exe stress.c -lpsapi */
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <clap/clap.h>

static LONG WINAPI veh(EXCEPTION_POINTERS *ep)
{
    DWORD code = ep->ExceptionRecord->ExceptionCode;
    if (code != EXCEPTION_ACCESS_VIOLATION && code != EXCEPTION_STACK_OVERFLOW && code != EXCEPTION_ILLEGAL_INSTRUCTION)
        return EXCEPTION_CONTINUE_SEARCH;
    void *addr = ep->ExceptionRecord->ExceptionAddress;
    HMODULE m = NULL; char name[MAX_PATH] = "?";
    if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, addr, &m))
        GetModuleFileNameA(m, name, MAX_PATH);
    printf("CRASH code %08lx at %p (module %s + 0x%llx) thread %lu, AV %s %p\n", code, addr, name,
           (unsigned long long)((char *)addr - (char *)m), GetCurrentThreadId(),
           ep->ExceptionRecord->NumberParameters > 1 ? (ep->ExceptionRecord->ExceptionInformation[0] ? "write" : "read") : "",
           ep->ExceptionRecord->NumberParameters > 1 ? (void *)ep->ExceptionRecord->ExceptionInformation[1] : NULL);
    fflush(stdout);
    TerminateProcess(GetCurrentProcess(), 3);
    return EXCEPTION_CONTINUE_SEARCH;
}

static int g_mode;
static bool tm_reg(const clap_host_t *h, uint32_t ms, clap_id *id) { *id = 5; return true; }
static bool tm_unreg(const clap_host_t *h, clap_id id) { return true; }
static const clap_host_timer_support_t htimer = { tm_reg, tm_unreg };
static const void *get_ext(const clap_host_t *h, const char *id)
{
    if (g_mode == 4 && !strcmp(id, CLAP_EXT_TIMER_SUPPORT)) return &htimer;
    return NULL;
}
static void noop(const clap_host_t *h) {}
static const clap_host_t host = { CLAP_VERSION_INIT, NULL, "clap-validator", "Robbert van der Helm", "", "0.3.2",
                                  get_ext, noop, noop, noop };

static unsigned char sbuf[65536]; static size_t slen, spos;
static int64_t ow(const clap_ostream_t *s, const void *b, uint64_t n) { memcpy(sbuf + slen, b, n); slen += n; return (int64_t)n; }
static int64_t ir(const clap_istream_t *s, void *b, uint64_t n) { if (n > 7) n = 7; if (spos + n > slen) n = slen - spos; memcpy(b, sbuf + spos, n); spos += n; return (int64_t)n; }
static uint32_t ev_size(const clap_input_events_t *l) { return 0; }
static const clap_event_header_t *ev_get(const clap_input_events_t *l, uint32_t i) { return NULL; }
static bool ev_push(const clap_output_events_t *l, const clap_event_header_t *e) { return true; }

static int ngspice_slot_loaded(void)
{
    HMODULE mods[1024]; DWORD need = 0; char nm[MAX_PATH];
    if (!EnumProcessModules(GetCurrentProcess(), mods, sizeof mods, &need)) return 0;
    for (DWORD i = 0; i < need / sizeof(HMODULE); ++i)
        if (GetModuleBaseNameA(GetCurrentProcess(), mods[i], nm, MAX_PATH) && !_strnicmp(nm, "ngspice_slot", 12)) return 1;
    return 0;
}

int main(int argc, char **argv)
{
    if (argc < 4) { printf("usage: stress.exe <CHIMERA.clap> <cycles> <mode>\n"); return 2; }
    AddVectoredExceptionHandler(1, veh);
    int cycles = atoi(argv[2]), mode = atoi(argv[3]), tb_cycles = 0;
    g_mode = mode;
    HMODULE dll = NULL; const clap_plugin_entry_t *entry = NULL;
    static float a[2][1024], b[2][1024];
    DWORD t0 = GetTickCount();
    for (int c = 0; c < cycles; ++c) {
        if (!dll) {
            dll = LoadLibraryA(argv[1]);
            if (!dll) { printf("load fail %lu\n", GetLastError()); return 1; }
            entry = (const void *)GetProcAddress(dll, "clap_entry");
            if (!entry || !entry->init(argv[1])) { printf("entry init fail\n"); return 1; }
        }
        const clap_plugin_factory_t *f = entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
        const clap_plugin_t *p = f->create_plugin(f, &host, "com.vanishingcrystals.chimera");
        if (!p || !p->init(p)) { printf("create/init fail at %d\n", c); return 1; }
        const clap_plugin_state_t *st = p->get_extension(p, CLAP_EXT_STATE);
        const clap_plugin_params_t *pa = p->get_extension(p, CLAP_EXT_PARAMS);
        if (mode >= 1 && mode <= 3) { clap_istream_t is = { NULL, ir }; slen = spos = 0; if (st->load(p, &is)) { printf("FAIL empty state load returned true\n"); return 1; } }
        if (mode >= 2) {
            if (!p->activate(p, 44100, 1, 1024)) { printf("activate fail\n"); return 1; }
            p->start_processing(p);
            float *in[2] = { a[0], a[1] }, *out[2] = { b[0], b[1] };
            clap_audio_buffer_t ai = { in, NULL, 2, 0, 0 }, ao = { out, NULL, 2, 0, 0 };
            clap_input_events_t ie = { NULL, ev_size, ev_get }; clap_output_events_t oe = { NULL, ev_push };
            clap_process_t pr = { 0 }; pr.frames_count = 1024; pr.audio_inputs = &ai; pr.audio_outputs = &ao;
            pr.audio_inputs_count = 1; pr.audio_outputs_count = 1; pr.in_events = &ie; pr.out_events = &oe;
            if (mode >= 4) {
                const clap_plugin_timer_support_t *tim = p->get_extension(p, CLAP_EXT_TIMER_SUPPORT);
                DWORD s0 = GetTickCount();
                while (GetTickCount() - s0 < 1400) {
                    for (int i = 0; i < 1024; ++i) a[0][i] = a[1][i] = (float)((rand() / 16384.0) - 1.0);
                    p->process(p, &pr); pr.steady_time += 1024;
                    if (tim) tim->on_timer(p, 5);
                    MSG msg; while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
                    Sleep(20);
                }
                tb_cycles += ngspice_slot_loaded();
                p->stop_processing(p); p->deactivate(p);
            } else {
                for (int k = 0; k < 5; ++k) { for (int i = 0; i < 1024; ++i) a[0][i] = a[1][i] = (float)((rand() / 16384.0) - 1.0); p->process(p, &pr); pr.steady_time += 1024; }
                p->stop_processing(p); p->deactivate(p);
                clap_ostream_t os = { NULL, ow }; slen = 0; st->save(p, &os);
                clap_istream_t is = { NULL, ir }; spos = 0; st->load(p, &is);
                pa->flush(p, &ie, &oe);
            }
        }
        p->destroy(p);
        if (mode == 3) { entry->deinit(); FreeLibrary(dll); dll = NULL; }
    }
    if (dll) { entry->deinit(); FreeLibrary(dll); }
    if (mode >= 4) { printf("Tier B (ngspice slot) loaded in %d of %d cycles\n", tb_cycles, cycles); if (tb_cycles != cycles) { printf("FAIL Tier B did not open in every cycle\n"); return 5; } }
    else if (ngspice_slot_loaded()) { printf("FAIL an ngspice slot was loaded although no instance was activated + ticked\n"); return 4; }
    else printf("no ngspice slot loaded at the end (Tier B stays closed for scan/probe instances)\n");
    printf("OK %d cycles mode %d (%lu ms)\n", cycles, mode, GetTickCount() - t0);
    return 0;
}
