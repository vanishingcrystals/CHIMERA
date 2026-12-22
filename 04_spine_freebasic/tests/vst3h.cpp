// Small VST3 host for CHIMERA.vst3.
//   vst3h <wrapper .vst3> <sync | editor | editor_nopro | editor_inactive | wait_inactive N>
//   g++ -O2 -static -I <vst3sdk> -o vst3h.exe vst3h.cpp
#define INIT_CLASS_IID
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <vector>
#include "pluginterfaces/base/funknown.h"
#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/base/ipluginbase.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivstcomponent.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivsthostapplication.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstmessage.h"
using namespace Steinberg;
using namespace Steinberg::Vst;

static LONG WINAPI veh(EXCEPTION_POINTERS *ep)
{
    DWORD code = ep->ExceptionRecord->ExceptionCode;
    if (code != EXCEPTION_ACCESS_VIOLATION && code != EXCEPTION_STACK_OVERFLOW) return EXCEPTION_CONTINUE_SEARCH;
    HMODULE m = NULL; char name[MAX_PATH] = "?";
    if (GetModuleHandleExA(6, (LPCSTR)ep->ExceptionRecord->ExceptionAddress, &m)) GetModuleFileNameA(m, name, MAX_PATH);
    printf("CRASH %08lx at %s + 0x%llx (addr %llx)\n", code, name, (unsigned long long)((char *)ep->ExceptionRecord->ExceptionAddress - (char *)m),
           (unsigned long long)ep->ExceptionRecord->ExceptionInformation[1]);
    fflush(stdout); TerminateProcess(GetCurrentProcess(), 3); return 0;
}
static int fails;
#define CHECK(cond, ...) do { int ok_ = (cond); printf("%s  ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); printf("\n"); fflush(stdout); fails += !ok_; } while (0)

#define IMPL_REF uint32 PLUGIN_API addRef() override { return 1; } uint32 PLUGIN_API release() override { return 1; }
struct Stream : IBStream {
    std::vector<unsigned char> d; size_t pos = 0;
    tresult PLUGIN_API queryInterface(const TUID, void **o) override { *o = nullptr; return kNoInterface; }
    IMPL_REF
    tresult PLUGIN_API read(void *b, int32 n, int32 *r) override { size_t left = d.size() - pos; size_t k = (size_t)n < left ? n : left; memcpy(b, d.data() + pos, k); pos += k; if (r) *r = (int32)k; return kResultOk; }
    tresult PLUGIN_API write(void *b, int32 n, int32 *w) override { d.insert(d.end(), (unsigned char *)b, (unsigned char *)b + n); if (w) *w = n; return kResultOk; }
    tresult PLUGIN_API seek(int64 p, int32 mode, int64 *r) override { pos = (size_t)(mode == kIBSeekSet ? p : mode == kIBSeekCur ? pos + p : d.size() + p); if (r) *r = pos; return kResultOk; }
    tresult PLUGIN_API tell(int64 *p) override { if (p) *p = pos; return kResultOk; }
};
static void blob(Stream &s, uint32_t n, const uint32_t *ids, const double *vals)
{
    uint32_t h[3] = { 0x524D4843u, 2, n }; s.d.assign((unsigned char *)h, (unsigned char *)h + 12); s.pos = 0;
    for (uint32_t i = 0; i < n; ++i) { s.d.insert(s.d.end(), (unsigned char *)&ids[i], (unsigned char *)&ids[i] + 4); s.d.insert(s.d.end(), (unsigned char *)&vals[i], (unsigned char *)&vals[i] + 8); }
}
static double blob_get(Stream &s, uint32_t id)
{
    for (size_t o = 12; o + 12 <= s.d.size(); o += 12) { uint32_t i; double v; memcpy(&i, &s.d[o], 4); memcpy(&v, &s.d[o + 4], 8); if (i == id) return v; }
    return -999;
}
struct Host : IHostApplication, IComponentHandler, IComponentHandler2 {
    tresult PLUGIN_API queryInterface(const TUID iid, void **o) override {
        if (FUnknownPrivate::iidEqual(iid, IHostApplication::iid)) { *o = (IHostApplication *)this; return kResultOk; }
        if (FUnknownPrivate::iidEqual(iid, IComponentHandler::iid)) { *o = (IComponentHandler *)this; return kResultOk; } if (FUnknownPrivate::iidEqual(iid, IComponentHandler2::iid)) { *o = (IComponentHandler2 *)this; return kResultOk; }
        if (FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *o = (IHostApplication *)this; return kResultOk; }
        *o = nullptr; return kNoInterface; }
    IMPL_REF
    tresult PLUGIN_API getName(String128 n) override { const char *s = "vst3h"; for (int i = 0; i <= 5; ++i) n[i] = s[i]; return kResultOk; }
    tresult PLUGIN_API createInstance(TUID, TUID, void **o) override { *o = nullptr; return kResultFalse; }
    int beg[16] = {0}, perf[16] = {0}, end[16] = {0}, restarts = 0, rlat = 0, rvals = 0; double last[16] = {0};
    IEditController *ec = nullptr;
    tresult PLUGIN_API beginEdit(ParamID id) override { if (id < 16) beg[id]++; return kResultOk; }
    tresult PLUGIN_API performEdit(ParamID id, ParamValue v) override { if (id < 16) { perf[id]++; last[id] = v; } return kResultOk; }
    tresult PLUGIN_API endEdit(ParamID id) override { if (id < 16) end[id]++; return kResultOk; }
    int dirty = 0; tresult PLUGIN_API setDirty(TBool d) override { if (d) dirty++; return kResultOk; } tresult PLUGIN_API requestOpenEditor(FIDString) override { return kResultFalse; } tresult PLUGIN_API startGroupEdit() override { return kResultOk; } tresult PLUGIN_API finishGroupEdit() override { return kResultOk; }
    tresult PLUGIN_API restartComponent(int32 f) override { restarts++; if (f & kLatencyChanged) rlat++; if (f & kParamValuesChanged) rvals++; return kResultOk; }
} host;

struct PQ : IParamValueQueue {
    ParamID id; int32 off; double v;
    tresult PLUGIN_API queryInterface(const TUID, void **o) override { *o = nullptr; return kNoInterface; }
    IMPL_REF
    ParamID PLUGIN_API getParameterId() override { return id; }
    int32 PLUGIN_API getPointCount() override { return 1; }
    tresult PLUGIN_API getPoint(int32, int32 &o, ParamValue &val) override { o = off; val = v; return kResultOk; }
    tresult PLUGIN_API addPoint(int32 o, ParamValue val, int32 &idx) override { off = o; v = val; idx = 0; return kResultOk; }
};
struct PC : IParameterChanges {
    std::vector<PQ> q;
    tresult PLUGIN_API queryInterface(const TUID, void **o) override { *o = nullptr; return kNoInterface; }
    IMPL_REF
    int32 PLUGIN_API getParameterCount() override { return (int32)q.size(); }
    IParamValueQueue *PLUGIN_API getParameterData(int32 i) override { return &q[i]; }
    IParamValueQueue *PLUGIN_API addParameterData(const ParamID &id, int32 &idx) override { for (size_t i = 0; i < q.size(); ++i) if (q[i].id == id) { idx = (int32)i; return &q[i]; } q.push_back(PQ()); q.back().id = id; q.back().off = 0; q.back().v = 0; idx = (int32)q.size() - 1; return &q.back(); }
};
static IComponent *comp; static IEditController *ec; static IAudioProcessor *ap; static IPluginFactory *fac;
static float ib[2][512], ob[2][512];
static int out_seen[16]; static double out_last[16];
static void process_block(PC *in)
{
    float *ip[2] = { ib[0], ib[1] }, *op[2] = { ob[0], ob[1] };
    AudioBusBuffers ibus, obus; ibus.numChannels = 2; ibus.silenceFlags = 0; ibus.channelBuffers32 = ip; obus.numChannels = 2; obus.silenceFlags = 0; obus.channelBuffers32 = op;
    ProcessData d; d.processMode = kRealtime; d.symbolicSampleSize = kSample32; d.numSamples = 512; d.numInputs = 1; d.numOutputs = 1; d.inputs = &ibus; d.outputs = &obus;
    static PC out; static std::vector<PQ> keep; out.q.clear(); out.q.reserve(32);
    d.inputParameterChanges = in; d.outputParameterChanges = &out; d.inputEvents = nullptr; d.outputEvents = nullptr; d.processContext = nullptr;
    ap->process(d);
    for (auto &q : out.q) if (q.id < 16) { out_seen[q.id]++; out_last[q.id] = q.v; ec->setParamNormalized(q.id, q.v); }
}
static void pump(int ms, int with_audio)
{
    DWORD t0 = GetTickCount();
    while (GetTickCount() - t0 < (DWORD)ms) {
        MSG msg; while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        if (with_audio) process_block(nullptr);
        Sleep(10);
    }
}
static void set_mode(const char *m) { FILE *mm = fopen("mock_mode.txt", "w"); fputs(m, mm); fclose(mm); }
static int count_faces(void)
{
    int n = 0; PROCESSENTRY32 pe; pe.dwSize = sizeof pe; char cwd[MAX_PATH], img[MAX_PATH]; DWORD il; GetCurrentDirectoryA(MAX_PATH, cwd);
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (Process32First(s, &pe)) do { if (!_stricmp(pe.szExeFile, "CHIMERA_gui.exe")) { HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID); il = MAX_PATH; if (ph && QueryFullProcessImageNameA(ph, 0, img, &il) && !_strnicmp(img, cwd, strlen(cwd))) n++; if (ph) CloseHandle(ph); } } while (Process32Next(s, &pe));
    CloseHandle(s); return n;
}
static HWND found_panel;
static BOOL CALLBACK find_panel(HWND w, LPARAM) { char cls[128]; GetClassNameA(w, cls, sizeof cls); if (!strncmp(cls, "CHIMERA21_Panel_", 16)) { found_panel = w; return FALSE; } return TRUE; }
static int log_int(const char *key)
{
    FILE *f = fopen("mock2_log.txt", "r"); char line[512]; int v = -1; if (!f) return -1;
    while (fgets(line, sizeof line, f)) { const char *q = strstr(line, key); if (q) sscanf(q + strlen(key), "%d", &v); }
    fclose(f); return v;
}
static void load_plugin(const char *path)
{
    HMODULE m = LoadLibraryA(path);
    if (!m) { printf("FAIL load %s err %lu\n", path, GetLastError()); exit(1); }
    auto init = (bool (PLUGIN_API *)())GetProcAddress(m, "InitDll");
    auto gf = (IPluginFactory * (PLUGIN_API *)())GetProcAddress(m, "GetPluginFactory");
    if (init) init();
    fac = gf();
    if (!fac) { printf("FAIL no factory\n"); exit(1); }
    PClassInfo ci; int found = 0;
    for (int i = 0; i < fac->countClasses(); ++i) { fac->getClassInfo(i, &ci); if (!strcmp(ci.category, kVstAudioEffectClass)) { found = 1; printf("class '%s'\n", ci.name); if (fac->createInstance(ci.cid, IComponent::iid, (void **)&comp) != kResultOk) { printf("FAIL createInstance\n"); exit(1); } break; } }
    if (!found) { printf("FAIL no audio class\n"); exit(1); }
    tresult r = comp->initialize((IHostApplication *)&host); printf("initialize %d\n", r);
    if (r != kResultOk) exit(1);
    comp->queryInterface(IEditController::iid, (void **)&ec); comp->queryInterface(IAudioProcessor::iid, (void **)&ap);
    if (!ec || !ap) { printf("FAIL no controller/processor\n"); exit(1); }
    printf("parameters %d\n", ec->getParameterCount());
}
static void go_active(int processing)
{
    SpeakerArrangement a = SpeakerArr::kStereo; ap->setBusArrangements(&a, 1, &a, 1);
    ProcessSetup ps; ps.processMode = kRealtime; ps.symbolicSampleSize = kSample32; ps.maxSamplesPerBlock = 512; ps.sampleRate = 48000; ap->setupProcessing(ps);
    comp->activateBus(kAudio, kInput, 0, true); comp->activateBus(kAudio, kOutput, 0, true);
    comp->setActive(true);
    if (processing) ap->setProcessing(true);
}
static void stop_active(int processing) { if (processing) ap->setProcessing(false); comp->setActive(false); }
static const double NV_CEIL(double db) { return (db + 3.0) / 3.0; }
int main(int argc, char **argv)
{
    AddVectoredExceptionHandler(1, veh); SetErrorMode(SEM_NOGPFAULTERRORBOX);
    const char *sc = argc > 2 ? argv[2] : "sync";
    remove("mock2_log.txt");
    load_plugin(argv[1]);
    IPtr<IPlugView> *dummy = nullptr; (void)dummy;
    Stream s;
    uint32_t ids[2] = { 1, 8 }; double vals[2] = { -2.5, 1.0 };
    HWND top = CreateWindowExA(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, "STATIC", "fake", WS_POPUP, -4000, -4000, 640, 300, NULL, NULL, NULL, NULL);
    ShowWindow(top, SW_SHOWNOACTIVATE);
    HWND frame = CreateWindowExA(0, "STATIC", "", WS_CHILD | WS_VISIBLE, 0, 0, 420, 120, top, NULL, NULL, NULL);

    if (!strcmp(sc, "sync")) {
        /* state before a handler exists: the crash the wrapper patch fixes */
        blob(s, 2, ids, vals);
        tresult r = comp->setState(&s); CHECK(r == kResultOk, "setState with no component handler -> %d (no crash)", r);
        double n = ec->getParamNormalized(1), b = ec->getParamNormalized(8);
        CHECK(fabs(n - NV_CEIL(-2.5)) < 1e-6 && b == 1.0, "controller in sync: CEILING normalized %g (want %g), BYPASS %g", n, NV_CEIL(-2.5), b);
        ec->setComponentHandler(&host);
        vals[0] = -1.5; vals[1] = 0.0; blob(s, 2, ids, vals); host.rvals = 0;
        r = comp->setState(&s); n = ec->getParamNormalized(1); b = ec->getParamNormalized(8);
        CHECK(r == kResultOk && host.rvals == 1 && fabs(n - NV_CEIL(-1.5)) < 1e-6 && b == 0.0, "setState with handler: kParamValuesChanged %d, CEILING %g, BYPASS %g", host.rvals, n, b);
        /* corrupt state */
        Stream bad; bad.d.assign(8, 0); r = comp->setState(&bad); CHECK(r != kResultOk, "garbage state refused (%d)", r);
        /* getState round trip through a fresh setState */
        Stream out; r = comp->getState(&out); CHECK(r == kResultOk && fabs(blob_get(out, 1) + 1.5) < 1e-9, "getState CEILING %g", blob_get(out, 1));
        /* param text */
        String128 t; ec->getParamStringByValue(1, NV_CEIL(-1.5), t); char a[64]; for (int i = 0; i < 63; ++i) { a[i] = (char)t[i]; if (!t[i]) break; } a[63] = 0; printf("text '%s'\n", a);
        ParamValue pv = -1; ec->getParamValueByString(1, t, pv); CHECK(fabs(pv - NV_CEIL(-1.5)) < 1e-6, "text->value %g", pv);
        ParameterInfo pi; ec->getParameterInfo(7, pi); printf("RPM stepCount %d flags %x; norm(2)=%g plain(1.0)=%g\n", pi.stepCount, pi.flags, ec->plainParamToNormalized(7, 2), ec->normalizedParamToPlain(7, 1.0));
        ec->getParameterInfo(8, pi); CHECK(pi.flags & ParameterInfo::kIsBypass, "BYPASS is kIsBypass (flags %x)", pi.flags);
        /* active: latency + limiting + host automation in */
        host.rlat = 0; go_active(1);
        uint32 lat = ap->getLatencySamples(); CHECK(lat == 366 && host.rlat >= 1, "latency %u, kLatencyChanged %d, tail %u", lat, host.rlat, ap->getTailSamples());
        for (int k = 0; k < 512; ++k) ib[0][k] = ib[1][k] = (k & 1) ? 1.5f : -1.5f;
        for (int i = 0; i < 100; ++i) process_block(nullptr);
        double pk = 0; for (int k = 0; k < 512; ++k) if (fabs(ob[0][k]) > pk) pk = fabs(ob[0][k]);
        CHECK(20 * log10(pk) < -1.4, "limited to the loaded ceiling: peak %.2f dBFS (ceiling -1.5)", 20 * log10(pk));
        PC in; int32 idx; in.q.reserve(4); auto *q = in.addParameterData(1, idx); int32 pi2; q->addPoint(0, NV_CEIL(-3.0), pi2);
        process_block(&in); for (int i = 0; i < 100; ++i) process_block(nullptr);
        pk = 0; for (int k = 0; k < 512; ++k) if (fabs(ob[0][k]) > pk) pk = fabs(ob[0][k]);
        CHECK(20 * log10(pk) < -2.9, "host automation moved CEILING: peak %.2f dBFS", 20 * log10(pk));
        Stream o2; comp->getState(&o2); CHECK(fabs(blob_get(o2, 1) + 3) < 1e-6, "state follows automation %g", blob_get(o2, 1));
        stop_active(1);
        /* inactive rescan & second activate: no duplicate changed */
        host.rlat = 0; go_active(1); uint32 lat2 = ap->getLatencySamples(); CHECK(lat2 == 366, "re-activate latency %u, kLatencyChanged %d", lat2, host.rlat); stop_active(1);
    } else if (!strcmp(sc, "editor") || !strcmp(sc, "editor_nopro") || !strcmp(sc, "editor_inactive")) {
        int active = strcmp(sc, "editor_inactive") != 0, proc = !strcmp(sc, "editor");
        ec->setComponentHandler(&host);
        if (active) go_active(proc);
        for (int k = 0; k < 512; ++k) ib[0][k] = ib[1][k] = 0.1f;
        set_mode(argc > 3 ? argv[3] : "click3");
        pump(200, proc);
        IPlugView *v = ec->createView(ViewType::kEditor);
        CHECK(v != nullptr, "createView"); if (!v) return 1;
        CHECK(v->isPlatformTypeSupported(kPlatformTypeHWND) == kResultTrue, "HWND supported");
        ViewRect vr; v->getSize(&vr); CHECK(vr.getWidth() == 420 && vr.getHeight() == 120, "getSize %dx%d", vr.getWidth(), vr.getHeight());
        printf("canResize %d\n", v->canResize());
        tresult ra = v->attached(frame, kPlatformTypeHWND); CHECK(ra == kResultOk, "attached");
        found_panel = NULL; EnumChildWindows(frame, find_panel, 0);
        CHECK(found_panel != NULL, "panel inside the host frame %p", (void *)found_panel);
        CHECK(count_faces() == 1, "one Face after attach (%d)", count_faces());
        pump(4000, proc);
        printf("handler: begin %d perform %d end %d last %g; process out-changes %d last %g\n", host.beg[8], host.perf[8], host.end[8], host.last[8], out_seen[8], out_last[8]);
        Stream o; comp->getState(&o);
        double hb1 = log_int("hb2s="), pv = log_int("bypass2s=");
        printf("mock saw: plugin heartbeat after 2 s %g, PVAL BYPASS after 2 s %g; state BYPASS %g; getParamNormalized %g\n", hb1, pv, blob_get(o, 8), ec->getParamNormalized(8));
        if (proc) {
            CHECK(host.beg[8] == 1 && host.perf[8] >= 1 && host.end[8] == 1 && host.last[8] == 1.0, "Face click reaches the VST3 host as begin/perform/end");
            CHECK(out_seen[8] >= 1 && out_last[8] == 1.0, "and as an output parameter change");
        } else if (active) {
            printf("(no process running) handler events %d\n", host.beg[8] + host.perf[8] + host.end[8]);
        } if (!proc) { CHECK(host.rvals >= 1 && host.dirty >= 1, "an edit the host got no event for: kParamValuesChanged %d, setDirty %d", host.rvals, host.dirty);
        }
        CHECK(blob_get(o, 8) == 1.0, "plugin state took the click: BYPASS %g", blob_get(o, 8));
        CHECK(hb1 > 0, "plugin heartbeat runs while the editor is open: %g", hb1);
        CHECK(fabs(ec->getParamNormalized(8) - 1.0) < 1e-9, "controller value in sync after the click: getParamNormalized %g", ec->getParamNormalized(8));
        if (active) { /* a second click on the panel does not double the Face */ }
        SendMessageA(found_panel, WM_LBUTTONUP, 0, 0); pump(200, proc);
        CHECK(count_faces() == 1, "click: still one Face");
        /* attach to another frame without releasing (hosts do re-dock) */
        v->removed();
        printf("after removed(): faces %d, panel alive %d\n", count_faces(), IsWindow(found_panel));
        HWND frame2 = CreateWindowExA(0, "STATIC", "", WS_CHILD | WS_VISIBLE, 0, 0, 420, 120, top, NULL, NULL, NULL);
        ra = v->attached(frame2, kPlatformTypeHWND); found_panel = NULL; EnumChildWindows(frame2, find_panel, 0);
        CHECK(ra == kResultOk && found_panel != NULL, "re-attached to a new frame, panel there");
        pump(200, proc);
        v->removed();
        DWORD t0 = GetTickCount(); uint32 rc = v->release(); DWORD dt = GetTickCount() - t0;
        printf("view released rc %u in %lu ms\n", rc, dt);
        Sleep(100);
        CHECK(count_faces() == 0, "view released: no Face (%d)", count_faces());
        CHECK(!IsWindow(found_panel), "view released: panel gone");
        /* a second editor session on the same component */
        IPlugView *v2 = ec->createView(ViewType::kEditor); v2->getSize(&vr); v2->attached(frame, kPlatformTypeHWND); pump(300, proc);
        CHECK(count_faces() == 1, "second editor session: one Face"); v2->removed(); v2->release(); Sleep(100);
        CHECK(count_faces() == 0, "second session closed: no Face");
        if (active) stop_active(proc);
    } else if (!strcmp(sc, "wait_inactive")) {
        /* the Face's 30 s plugin watchdog while the host keeps the component deactivated */
        ec->setComponentHandler(&host); set_mode("idle");
        IPlugView *v = ec->createView(ViewType::kEditor); ViewRect vr; v->getSize(&vr); v->attached(frame, kPlatformTypeHWND);
        pump(atoi(argv[3]) * 1000, 0);
        printf("after %s s inactive: faces %d\n", argv[3], count_faces());
        v->removed(); v->release();
    }
    comp->terminate();
    DestroyWindow(frame); DestroyWindow(top);
    printf("\nDONE %s (%d failed)\n", sc, fails);
    return fails ? 1 : 0;
}


