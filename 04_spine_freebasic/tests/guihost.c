/* Editor tests with a mock window (mock2.c built as CHIMERA_gui.exe).
 *   missing        no CHIMERA_gui.exe: no editor offered
 *   reopen         reopening sends no parameter changes
 *   hang           a hung window is replaced
 *   selfclose      the user closes the window
 *   scale          set_scale is ignored
 *   embedded       the VST3 panel
 *   notimer        host without timer support
 *   closeddestroy  destroy called inside closed()
 *   wrapperidle    VST3 host that has not activated the plugin
 *   utf8path       folder names with accents
 * gcc -O2 -I <clap/include> -o guihost.exe guihost.c -luser32 -lgdi32 */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>
#include <clap/clap.h>

static clap_id tid = 1;
static bool tm_reg(const clap_host_t *h, uint32_t ms, clap_id *id) { *id = tid; return true; }
static bool tm_unreg(const clap_host_t *h, clap_id id) { return true; }
static const clap_host_timer_support_t htimer = { tm_reg, tm_unreg };
static int flushes, rescans, dirties;
static void pr_rescan(const clap_host_t *h, clap_param_rescan_flags f) { rescans++; }
static void pr_clear(const clap_host_t *h, clap_id id, clap_param_clear_flags f) {}
static void pr_flush(const clap_host_t *h) { flushes++; }
static const clap_host_params_t hparams = { pr_rescan, pr_clear, pr_flush };
static void lg(const clap_host_t *h, clap_log_severity s, const char *m) { printf("  [log %d] %s\n", s, m); }
static const clap_host_log_t hlog = { lg };
static int closed_calls, closed_destroyed, destroy_in_closed;
static const clap_plugin_t *pl; static const clap_plugin_timer_support_t *tim; static const clap_plugin_params_t *par;
static const clap_plugin_gui_t *gui;
static void g_hints(const clap_host_t *h) {}
static bool g_resize(const clap_host_t *h, uint32_t w, uint32_t hh) { return false; }
static bool g_show(const clap_host_t *h) { return false; }
static bool g_hide(const clap_host_t *h) { return false; }
static void g_closed(const clap_host_t *h, bool was_destroyed)
{
    closed_calls++; closed_destroyed += was_destroyed;
    if (destroy_in_closed) gui->destroy(pl);
}
static const clap_host_gui_t hgui = { g_hints, g_resize, g_show, g_hide, g_closed };
static void st_dirty(const clap_host_t *h) { dirties++; }
static const clap_host_state_t hstate = { st_dirty };
static int no_timer;
static const void *get_ext(const clap_host_t *h, const char *id)
{
    if (!strcmp(id, CLAP_EXT_TIMER_SUPPORT)) return no_timer ? NULL : &htimer;
    if (!strcmp(id, CLAP_EXT_PARAMS)) return &hparams;
    if (!strcmp(id, CLAP_EXT_LOG)) return &hlog;
    if (!strcmp(id, CLAP_EXT_GUI)) return &hgui;
    if (!strcmp(id, CLAP_EXT_STATE)) return &hstate;
    return NULL;
}
static void noop(const clap_host_t *h) {}
static clap_host_t host = { CLAP_VERSION_INIT, NULL, "guihost", "Vanishing Crystals tests", "", "1", get_ext, noop, noop, noop };

static int nval[16], nbeg[16], nend[16], nall;
static bool push(const clap_output_events_t *l, const clap_event_header_t *e)
{
    if (e->type == CLAP_EVENT_PARAM_VALUE) { const clap_event_param_value_t *pv = (const void *)e; nval[pv->param_id]++; nall++; printf("    -> host gets PARAM_VALUE id %u = %g\n", pv->param_id, pv->value); }
    if (e->type == CLAP_EVENT_PARAM_GESTURE_BEGIN) { nbeg[((const clap_event_param_gesture_t *)e)->param_id]++; nall++; }
    if (e->type == CLAP_EVENT_PARAM_GESTURE_END) { nend[((const clap_event_param_gesture_t *)e)->param_id]++; nall++; }
    return true;
}
static uint32_t isz(const clap_input_events_t *l) { return 0; }
static const clap_event_header_t *iget(const clap_input_events_t *l, uint32_t i) { return NULL; }
static const clap_input_events_t in_ev = { NULL, isz, iget };
static const clap_output_events_t out_ev = { NULL, push };

static int count_faces(void)
{
    int n = 0; PROCESSENTRY32 pe; pe.dwSize = sizeof pe; char cwd[MAX_PATH], img[MAX_PATH]; DWORD il; GetCurrentDirectoryA(MAX_PATH, cwd);
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (Process32First(s, &pe)) do { if (!_stricmp(pe.szExeFile, "CHIMERA_gui.exe")) { HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID); il = MAX_PATH; if (ph && QueryFullProcessImageNameA(ph, 0, img, &il) && !_strnicmp(img, cwd, strlen(cwd))) n++; if (ph) CloseHandle(ph); } } while (Process32Next(s, &pe));
    CloseHandle(s); return n;
}
static int dead_host;       /* a wrapper with an inactive component: no timers, no flush */
static void pump(int ms)   /* main-thread timer + flush + messages, no processing (transport stopped) */
{
    DWORD t0 = GetTickCount();
    while (GetTickCount() - t0 < (DWORD)ms) {
        MSG msg; while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        if (!dead_host) {
            if (!no_timer) tim->on_timer(pl, tid);
            if (flushes) { flushes = 0; par->flush(pl, &in_ev, &out_ev); }
        }
        Sleep(30);
    }
}
static int log_count(const char *needle)
{
    FILE *f = fopen("mock2_log.txt", "r"); char line[512]; int n = 0;
    if (!f) return 0;
    while (fgets(line, sizeof line, f)) if (strstr(line, needle)) n++;
    fclose(f); return n;
}
static void set_mode(const char *m) { FILE *mm = fopen("mock_mode.txt", "w"); fputs(m, mm); fclose(mm); }
static int fails;
#define CHECK(cond, ...) do { int ok_ = (cond); printf("%s  ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)

static HWND found_panel;
static BOOL CALLBACK find_panel(HWND w, LPARAM lp)
{
    char cls[128]; GetClassNameA(w, cls, sizeof cls);
    if (!strncmp(cls, "CHIMERA21_Panel_", 16)) { found_panel = w; return FALSE; }
    return TRUE;
}
static int log_has(const char *needle, char *line_out)
{
    FILE *f = fopen("mock2_log.txt", "r"); char line[512]; int hit = 0;
    if (!f) return 0;
    while (fgets(line, sizeof line, f)) if (strstr(line, needle)) { hit = 1; if (line_out) strcpy(line_out, line); }
    fclose(f); return hit;
}

/* PrintWindow -> WM_PRINTCLIENT into a 24-bit BMP; returns 1 when the image has real content */
static int capture_panel(HWND w, const char *file)
{
    RECT rc; GetClientRect(w, &rc); int W = rc.right, H = rc.bottom;
    if (W <= 0 || H <= 0) return 0;
    HDC sdc = GetDC(NULL), mdc = CreateCompatibleDC(sdc);
    BITMAPINFO bi = { 0 }; bi.bmiHeader.biSize = sizeof bi.bmiHeader; bi.bmiHeader.biWidth = W; bi.bmiHeader.biHeight = H;
    bi.bmiHeader.biPlanes = 1; bi.bmiHeader.biBitCount = 24; bi.bmiHeader.biCompression = BI_RGB;
    void *bits = NULL; HBITMAP bm = CreateDIBSection(mdc, &bi, DIB_RGB_COLORS, &bits, NULL, 0);
    HGDIOBJ old = SelectObject(mdc, bm);
    PatBlt(mdc, 0, 0, W, H, WHITENESS);
    PrintWindow(w, mdc, 1 /* PW_CLIENTONLY */);
    GdiFlush();
    int stride = (W * 3 + 3) & ~3, distinct = 0; unsigned char *px = bits; unsigned first = px[0] | px[1] << 8 | px[2] << 16;
    for (int y = 0; y < H; ++y) for (int x = 0; x < W; ++x) { unsigned char *q = px + y * stride + x * 3; if ((unsigned)(q[0] | q[1] << 8 | q[2] << 16) != first) { distinct++; } }
    FILE *f = fopen(file, "wb");
    if (f) { BITMAPFILEHEADER fh = { 0x4D42, (DWORD)(sizeof fh + sizeof bi.bmiHeader + stride * H), 0, 0, (DWORD)(sizeof fh + sizeof bi.bmiHeader) };
             fwrite(&fh, sizeof fh, 1, f); fwrite(&bi.bmiHeader, sizeof bi.bmiHeader, 1, f); fwrite(bits, stride * H, 1, f); fclose(f); }
    SelectObject(mdc, old); DeleteObject(bm); DeleteDC(mdc); ReleaseDC(NULL, sdc);
    printf("    panel capture %d x %d, %d pixels differ from the corner colour %06x\n", W, H, distinct, first);
    return distinct > 500;
}

int main(int argc, char **argv)
{
    const char *test = argc > 1 ? argv[1] : "missing";
    if (!strcmp(test, "embedded") || !strcmp(test, "wrapperidle")) host.vendor = "The CLAP Wrapper Team";
    if (!strcmp(test, "notimer")) no_timer = 1;
    remove("mock2_log.txt");
    if (!strcmp(test, "utf8path")) {
        /* a real folder name with accents and CJK, plain UTF-8 to entry.init as every CLAP host does */
        wchar_t base[MAX_PATH], src[MAX_PATH], dst[MAX_PATH]; char u8[1024]; GetCurrentDirectoryW(MAX_PATH, base);
        const wchar_t *sub[] = { L"\\u_\x00F1\x00FA", L"\\u_\x65E5\x672C" };
        const wchar_t *files[] = { L"CHIMERA.clap", L"CHIMERA_dsp.dll", L"CHIMERA_gui.exe", L"mock_mode.txt" };
        set_mode("idle");
        for (int d = 0; d < 2; ++d) {
            wchar_t dir[MAX_PATH]; wcscpy(dir, base); wcscat(dir, sub[d]); CreateDirectoryW(dir, NULL);
            for (int i = 0; i < 4; ++i) { wcscpy(src, base); wcscat(src, L"\\"); wcscat(src, files[i]); wcscpy(dst, dir); wcscat(dst, L"\\"); wcscat(dst, files[i]); CopyFileW(src, dst, FALSE); }
            wcscpy(dst, dir); wcscat(dst, L"\\CHIMERA.clap"); WideCharToMultiByte(CP_UTF8, 0, dst, -1, u8, sizeof u8, NULL, NULL);
            HMODULE m = LoadLibraryW(dst);
            const clap_plugin_entry_t *e = m ? (const void *)GetProcAddress(m, "clap_entry") : NULL;
            int ok = e && e->init(u8);
            CHECK(ok, "folder %d: entry.init(UTF-8 path) -> %d", d, ok);
            if (!ok) continue;
            const clap_plugin_factory_t *f = e->get_factory(CLAP_PLUGIN_FACTORY_ID);
            const clap_plugin_t *q = f->create_plugin(f, &host, "com.vanishingcrystals.chimera");
            int ini = q && q->init(q); CHECK(ini, "folder %d: the Brain loads", d);
            if (ini) {
                const clap_plugin_gui_t *g = q->get_extension(q, CLAP_EXT_GUI);
                int sup = g->is_api_supported(q, "win32", true), c = g->create(q, "win32", true);
                CHECK(sup && c, "folder %d: the Face is found and starts (supported %d, create %d)", d, sup, c);
                if (c) g->destroy(q);
            }
            if (q) q->destroy(q);
            e->deinit();
        }
        printf("\n%s %s (%d failed)\n", test, fails ? "FAILED" : "PASSED", fails);
        return fails ? 1 : 0;
    }
    char path[MAX_PATH]; GetFullPathNameA("CHIMERA.clap", MAX_PATH, path, NULL);
    HMODULE dll = LoadLibraryA(path);
    const clap_plugin_entry_t *entry = dll ? (const void *)GetProcAddress(dll, "clap_entry") : NULL;
    if (!entry || !entry->init(path)) { printf("FAIL entry\n"); return 1; }
    const clap_plugin_factory_t *fac = entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
    pl = fac->create_plugin(fac, &host, "com.vanishingcrystals.chimera");
    if (!pl || !pl->init(pl)) { printf("FAIL init\n"); return 1; }
    gui = pl->get_extension(pl, CLAP_EXT_GUI);
    tim = pl->get_extension(pl, CLAP_EXT_TIMER_SUPPORT); par = pl->get_extension(pl, CLAP_EXT_PARAMS);
    printf("test %s, Face processes before: %d\n", test, count_faces());
    if (!strcmp(test, "missing")) {
        int s = gui->is_api_supported(pl, "win32", true), c = gui->create(pl, "win32", true);
        CHECK(!s && !c, "no CHIMERA_gui.exe: is_api_supported %d, create %d (both must be false: the host shows its generic UI)", s, c);
        if (c) gui->destroy(pl);
    } else if (!strcmp(test, "reopen")) {
        for (int round = 1; round <= 2; ++round) {
            memset(nval, 0, sizeof nval); memset(nbeg, 0, sizeof nbeg); memset(nend, 0, sizeof nend); nall = 0;
            set_mode(round == 1 ? "click" : "idle");
            int c = gui->create(pl, "win32", true), s = gui->show(pl);
            pump(1500);
            double v; par->get_value(pl, 8, &v);
            printf("round %d: create %d show %d, BYPASS value events %d (begin %d end %d), all events %d, BYPASS now %g\n", round, c, s, nval[8], nbeg[8], nend[8], nall, v);
            if (round == 1) CHECK(c && s && nval[8] == 1 && nbeg[8] == 1 && nend[8] == 1 && v == 1.0, "round 1: the click reaches the host as begin/value/end, BYPASS = 1");
            else CHECK(c && s && nall == 0 && v == 1.0, "round 2 (reopened editor, idle Face): no parameter event at all, BYPASS still 1");
            gui->hide(pl); gui->destroy(pl);
        }
    } else if (!strcmp(test, "hang")) {
        set_mode("hang");
        gui->create(pl, "win32", true); gui->show(pl);
        pump(4000);
        int n1 = count_faces();
        gui->hide(pl); gui->show(pl);
        Sleep(300);
        int n2 = count_faces();
        /* the count alone cannot tell "replaced" from "left hung": the second start must be in the log */
        int starts = log_count(" start mode ");
        CHECK(n1 == 1 && n2 == 1 && starts == 2, "hung Face: %d Face before, %d after hide + show, %d Face starts (exactly one running: the hung one was replaced)", n1, n2, starts);
        DWORD t0 = GetTickCount(); gui->destroy(pl);
        DWORD dt = GetTickCount() - t0; Sleep(200);
        int n3 = count_faces();
        CHECK(n3 == 0 && dt < 5000, "destroy took %lu ms; Face processes after destroy %d", dt, n3);
    } else if (!strcmp(test, "selfclose")) {
        set_mode("exit");
        gui->create(pl, "win32", true); gui->show(pl);
        pump(2500);
        int n = count_faces();
        CHECK(closed_calls == 1 && closed_destroyed == 0 && n == 0, "Face left on its own: host closed(false) calls %d (was_destroyed %d), Face processes %d", closed_calls, closed_destroyed, n);
        pump(300);
        CHECK(closed_calls == 1, "no repeated closed() and no respawn while hidden (calls %d, Faces %d)", closed_calls, count_faces());
        int s = gui->show(pl); int n2 = count_faces();
        pump(1500);
        CHECK(s && n2 == 1 && closed_calls == 2, "show() after the Face left starts a new one (show %d, Faces %d) and its exit is reported too (closed %d)", s, n2, closed_calls);
        gui->destroy(pl);
    } else if (!strcmp(test, "scale")) {
        set_mode("idle");
        const char *api = NULL; bool fl = false; gui->get_preferred_api(pl, &api, &fl);
        CHECK(api && !strcmp(api, "win32") && fl, "preferred api %s floating %d", api ? api : "(null)", fl);
        int emb = gui->is_api_supported(pl, "win32", false);
        CHECK(!emb, "embedded refused for a normal host (is_api_supported(win32, embedded) = %d)", emb);
        int c = gui->create(pl, NULL, true);
        CHECK(c, "create(NULL api, floating) accepted (gui.h: api may be null for floating) -> %d", c);
        int sc = gui->set_scale(pl, 1.5); uint32_t w = 0, h = 0; gui->get_size(pl, &w, &h);
        CHECK(sc && w == 1255 && h == 460, "set_scale(1.5) -> %d, get_size %u x %u (1x only)", sc, w, h);
        CHECK(!gui->can_resize(pl), "can_resize false");
        pump(300);
        gui->show(pl); pump(300);
        gui->destroy(pl);
        CHECK(count_faces() == 0, "destroy leaves no Face");
    } else if (!strcmp(test, "embedded")) {
        set_mode("embedcheck");
        int sup = gui->is_api_supported(pl, "win32", false);
        const char *api = NULL; bool fl = true; gui->get_preferred_api(pl, &api, &fl);
        int c = gui->create(pl, "win32", false);
        uint32_t w = 0, h = 0; gui->get_size(pl, &w, &h);
        CHECK(sup && !fl && c, "wrapper host: is_api_supported(win32, embedded) %d, preferred floating %d, create(embedded) %d", sup, fl, c);
        CHECK(w > 0 && h > 0 && w < 1255 && h < 460, "embedded get_size is the panel: %u x %u", w, h);
        /* a real, VISIBLE top-level window, but far off-screen: the panel really paints, nothing appears */
        HWND top = CreateWindowExA(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, "STATIC", "fake VST3 host window", WS_POPUP, -4000, -4000, 640, 300, NULL, NULL, NULL, NULL);
        ShowWindow(top, SW_SHOWNOACTIVATE);
        HWND frame = CreateWindowExA(0, "STATIC", "", WS_CHILD | WS_VISIBLE, 10, 10, w, h, top, NULL, NULL, NULL);
        clap_window_t win = { CLAP_WINDOW_API_WIN32, { .win32 = frame } };
        int sp = gui->set_parent(pl, &win);
        found_panel = NULL; EnumChildWindows(frame, find_panel, 0);
        CHECK(sp && found_panel && GetParent(found_panel) == frame && (GetWindowLongA(found_panel, GWL_STYLE) & WS_CHILD),
              "set_parent %d: native panel child %p inside the host frame", sp, (void *)found_panel);
        int s = gui->show(pl);
        pump(1500);
        CHECK(found_panel && (GetWindowLongA(found_panel, GWL_STYLE) & WS_VISIBLE) && IsWindowVisible(found_panel), "the panel is shown");
        CHECK(capture_panel(found_panel, "panel.bmp"), "the panel paints (WM_PRINTCLIENT capture saved to panel.bmp is not blank)");
        char line[512] = "";
        int seen = log_has("EMBEDCHECK", line);
        unsigned vis = 0, owner = 0, parent = 1, embed = 1, dpi = 0;
        if (seen) { const char *q = strstr(line, "visible="); if (q) sscanf(q, "visible=%u owner=%x parent=%x embed=%u dpi=%u", &vis, &owner, &parent, &embed, &dpi); }
        CHECK(s && seen && vis == 1 && owner == (unsigned)(uintptr_t)top && parent == 0 && embed == 0 && dpi == 100,
              "show %d: floating Face sees VISIBLE %u, OWNER %08x (top-level %08x), PARENT %08x, EMBED %u, DPI %u", s, vis, owner, (unsigned)(uintptr_t)top, parent, embed, dpi);
        int n1 = count_faces();
        SendMessageA(found_panel, WM_LBUTTONUP, 0, MAKELPARAM(300, 50));
        pump(300);
        int n2 = count_faces();
        CHECK(n1 == 1 && n2 == 1, "exactly one Face before (%d) and after (%d) a click on the panel", n1, n2);
        /* the host destroys its editor window without a word to the plugin (clap-wrapper's removed()
         * passes nothing on): the panel goes with it, and the floating Face must be told to hide */
        char mname[128]; sprintf(mname, "Local\\CHIMERA_%lu_%llX_1", GetCurrentProcessId(), (unsigned long long)(uintptr_t)dll);
        HANDLE mh = OpenFileMappingA(FILE_MAP_READ, FALSE, mname);
        volatile unsigned *shm = mh ? (volatile unsigned *)MapViewOfFile(mh, FILE_MAP_READ, 0, 0, 8192) : NULL;
        unsigned v1 = shm ? shm[12] : 99;                 /* SHM_VISIBLE = offset 48 */
        DestroyWindow(frame); pump(100);
        unsigned v2 = shm ? shm[12] : 99;
        CHECK(shm && v1 == 1 && v2 == 0 && !IsWindow(found_panel), "host window destroyed under the panel: VISIBLE %u -> %u (the Face hides), panel gone", v1, v2);
        frame = CreateWindowExA(0, "STATIC", "", WS_CHILD | WS_VISIBLE, 10, 10, w, h, top, NULL, NULL, NULL);
        win.win32 = frame;
        sp = gui->set_parent(pl, &win); s = gui->show(pl); pump(200);
        found_panel = NULL; EnumChildWindows(frame, find_panel, 0);
        CHECK(sp && s && found_panel && shm && shm[12] == 1 && count_faces() == 1, "a new host window: panel back, VISIBLE %u, still one Face (%d)", shm ? shm[12] : 99, count_faces());
        if (shm) UnmapViewOfFile((void *)shm);
        if (mh) CloseHandle(mh);
        gui->hide(pl); pump(100);
        CHECK(IsWindow(found_panel) && !(GetWindowLongA(found_panel, GWL_STYLE) & WS_VISIBLE), "hide() hides the panel");
        gui->destroy(pl); Sleep(200);
        CHECK(!IsWindow(found_panel) && count_faces() == 0, "destroy() removes the panel (%d) and the Face (%d left)", IsWindow(found_panel), count_faces());
        DestroyWindow(frame); DestroyWindow(top);
    } else if (!strcmp(test, "notimer")) {
        set_mode("click");
        int c = gui->create(pl, "win32", true), s = gui->show(pl);
        pump(1500);                                   /* messages only: on_timer is never called */
        double v; par->get_value(pl, 8, &v);
        CHECK(c && s && nval[8] == 1 && nbeg[8] == 1 && nend[8] == 1 && v == 1.0,
              "no host timer: the click still reaches the host (value %d begin %d end %d, BYPASS %g)", nval[8], nbeg[8], nend[8], v);
        gui->hide(pl); gui->destroy(pl);
    } else if (!strcmp(test, "closeddestroy")) {
        set_mode("exit"); destroy_in_closed = 1;
        int c = gui->create(pl, "win32", true), s = gui->show(pl);
        pump(2500);
        CHECK(c && s && closed_calls == 1 && count_faces() == 0, "gui->destroy inside closed(false): no crash, closed %d, Faces %d", closed_calls, count_faces());
        destroy_in_closed = 0;
        set_mode("idle");
        int c2 = gui->create(pl, "win32", true); pump(200); gui->destroy(pl);
        CHECK(c2, "the editor can be created again afterwards (create %d)", c2);
    } else if (!strcmp(test, "wrapperidle")) {
        set_mode("click"); dead_host = 1;
        int c = gui->create(pl, "win32", false); pump(100);
        int s = gui->show(pl);
        pump(1500);
        double v; par->get_value(pl, 8, &v);
        CHECK(c && s && v == 1.0, "inactive wrapper: a GUI click reaches the plugin with no host timer and no flush (BYPASS %g)", v);
        CHECK(rescans >= 1 && dirties >= 1, "and the wrapper hears of it: rescan %d, mark_dirty %d", rescans, dirties);
        gui->destroy(pl);
    } else { printf("unknown test\n"); return 2; }
    pl->destroy(pl); entry->deinit();
    int left = count_faces();
    CHECK(left == 0, "Face processes at exit: %d", left);
    printf("\n%s %s (%d failed)\n", test, fails ? "FAILED" : "PASSED", fails);
    return fails ? 1 : 0;
}
