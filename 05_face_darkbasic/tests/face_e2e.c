/* The plugin with the real window on screen: show, close button, show again, destroy.
     face_e2e.exe <CHIMERA.clap>
   gcc -O2 -Wall -I <clap/include> -o face_e2e.exe face_e2e.c -luser32 -lgdi32 */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <clap/clap.h>

static int g_closed, g_closed_destroyed;
static bool reg_timer(const clap_host_t *h, uint32_t ms, clap_id *id) { *id = 7; return true; }
static bool unreg_timer(const clap_host_t *h, clap_id id) { return true; }
static const clap_host_timer_support_t h_timer = { reg_timer, unreg_timer };
static void h_log(const clap_host_t *h, clap_log_severity s, const char *m) { printf("  [plugin log %d] %s\n", s, m); }
static const clap_host_log_t h_logext = { h_log };
static void g_hints(const clap_host_t *h) {}
static bool g_req_resize(const clap_host_t *h, uint32_t w, uint32_t hh) { return false; }
static bool g_req_show(const clap_host_t *h) { return false; }
static bool g_req_hide(const clap_host_t *h) { return false; }
static void g_closed_cb(const clap_host_t *h, bool was_destroyed) { g_closed++; if (was_destroyed) g_closed_destroyed++; }
static const clap_host_gui_t h_gui = { g_hints, g_req_resize, g_req_show, g_req_hide, g_closed_cb };
static const void *get_ext(const clap_host_t *h, const char *id) {
    if (!strcmp(id, CLAP_EXT_TIMER_SUPPORT)) return &h_timer;
    if (!strcmp(id, CLAP_EXT_LOG)) return &h_logext;
    if (!strcmp(id, CLAP_EXT_GUI)) return &h_gui;
    return NULL;
}
static void req(const clap_host_t *h) {}
static clap_host_t host = { CLAP_VERSION_INIT, NULL, "face_e2e", "Vanishing Crystals tests", "", "1", get_ext, req, req, req };
static int fails;
#define CHECK(cond, ...) do { int ok_ = (cond); printf("RESULT %s ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); printf("\n"); fflush(stdout); fails += !ok_; } while (0)

static int count_faces(const char *dir) {
    int n = 0; PROCESSENTRY32 pe; pe.dwSize = sizeof pe; char img[MAX_PATH]; DWORD il;
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (Process32First(s, &pe)) do { if (!_stricmp(pe.szExeFile, "CHIMERA_gui.exe")) { HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID); il = MAX_PATH; if (ph && QueryFullProcessImageNameA(ph, 0, img, &il) && !_strnicmp(img, dir, strlen(dir))) n++; if (ph) CloseHandle(ph); } } while (Process32Next(s, &pe));
    CloseHandle(s); return n;
}
static LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }
static void pump(void) { MSG msg; while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); } }
static const clap_plugin_t *P; static const clap_plugin_timer_support_t *TIM;
static void ticks(int ms) { DWORD t0 = GetTickCount(); while ((int)(GetTickCount() - t0) < ms) { TIM->on_timer(P, 7); pump(); Sleep(30); } }

int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: face_e2e.exe <CHIMERA.clap>\n"); return 2; }
    SetProcessDPIAware();
    char full[MAX_PATH], dir[MAX_PATH]; GetFullPathNameA(argv[1], MAX_PATH, full, NULL);
    strcpy(dir, full); char *slash = strrchr(dir, '\\'); if (slash) slash[1] = 0;
    HMODULE dll = LoadLibraryA(full);
    if (!dll) { printf("FAIL load %lu\n", GetLastError()); return 1; }
    const clap_plugin_entry_t *e = (const clap_plugin_entry_t *)GetProcAddress(dll, "clap_entry");
    if (!e || !e->init(full)) { printf("FAIL entry init\n"); return 1; }
    const clap_plugin_factory_t *f = e->get_factory(CLAP_PLUGIN_FACTORY_ID);
    P = f->create_plugin(f, &host, f->get_plugin_descriptor(f, 0)->id);
    if (!P || !P->init(P)) { printf("FAIL create/init\n"); return 1; }
    const clap_plugin_gui_t *gui = P->get_extension(P, CLAP_EXT_GUI);
    TIM = P->get_extension(P, CLAP_EXT_TIMER_SUPPORT);

    WNDCLASSA wc = {0}; wc.lpfnWndProc = wp; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "FaceE2EHost";
    wc.hbrBackground = (HBRUSH)GetStockObject(GRAY_BRUSH); RegisterClassA(&wc);
    HWND hostw = CreateWindowExA(0, "FaceE2EHost", "face_e2e host", WS_OVERLAPPEDWINDOW, 60, 60, 500, 260, 0, 0, wc.hInstance, 0);
    ShowWindow(hostw, SW_SHOWNOACTIVATE); pump();

    bool ok = gui->create(P, "win32", true);
    clap_window_t win = { CLAP_WINDOW_API_WIN32, { .win32 = hostw } };
    bool tr = gui->set_transient(P, &win);
    CHECK(ok && tr, "create(win32, floating) %d, set_transient(host window) %d", ok, tr);
    char nm[160]; snprintf(nm, sizeof nm, "Local\\CHIMERA_%lu_%llX_1", GetCurrentProcessId(), (unsigned long long)(uintptr_t)dll);
    HANDLE hm = OpenFileMappingA(FILE_MAP_ALL_ACCESS, FALSE, nm);
    volatile uint32_t *shm = hm ? (volatile uint32_t *)MapViewOfFile(hm, FILE_MAP_ALL_ACCESS, 0, 0, 8192) : NULL;
    if (!shm) { printf("FAIL cannot open the Spine's mapping %s\n", nm); return 1; }

    for (int round = 1; round <= 2; round++) {
        DWORD t0 = GetTickCount();
        bool sh = gui->show(P);
        while (GetTickCount() - t0 < 30000) { ticks(30); HWND g = (HWND)(uintptr_t)shm[10]; if (shm[6] == 1 && IsWindow(g) && IsWindowVisible(g)) break; }
        HWND g = (HWND)(uintptr_t)shm[10];
        ticks(800);
        RECT cr = {0}; GetClientRect(g, &cr); char t[64] = ""; GetWindowTextA(g, t, sizeof t);
        CHECK(sh && shm[6] == 1 && IsWindowVisible(g), "[round %d] show(): READY %u, Face window visible after %lu ms", round, shm[6], GetTickCount() - t0);
        /* DPI-aware here: the DPI-unaware Face's 1255 x 460 client appears scaled by the monitor DPI */
        UINT dpi = 96; HMODULE u = GetModuleHandleA("user32.dll"); typedef UINT (WINAPI *GDFW)(HWND); GDFW gd = (GDFW)GetProcAddress(u, "GetDpiForWindow"); if (gd) dpi = gd(g);
        CHECK(GetWindow(g, GW_OWNER) == hostw && GetParent(g) == NULL && !strcmp(t, "CHIMERA"),
              "[round %d] floating, owned by the host window, caption '%s'; client %ldx%ld physical at %u dpi", round, t, cr.right, cr.bottom, dpi);
        uint32_t b0 = shm[4]; DWORD tb = GetTickCount(); ticks(2000); uint32_t fps = (shm[4] - b0) * 1000u / (GetTickCount() - tb);
        CHECK(fps >= 50, "[round %d] Face heartbeat while shown: %u /s (one per frame)", round, fps);
        if (round == 1) {
            int c0 = g_closed;
            PostMessageA(g, WM_SYSCOMMAND, SC_CLOSE, 0);
            DWORD tc = GetTickCount(); int faces = 1;
            while (GetTickCount() - tc < 5000) { ticks(30); if ((faces = count_faces(dir)) == 0 && shm[6] == 0) break; }
            ticks(200);
            CHECK(faces == 0, "[X]: the Face process ended (%lu ms)", GetTickCount() - tc);
            CHECK(shm[6] == 0 && shm[10] == 0 && shm[12] == 0, "[X]: READY %u, GUI_HWND %08x, VISIBLE %u after the Spine's reap", shm[6], shm[10], shm[12]);
            CHECK(g_closed - c0 == 1 && g_closed_destroyed == 0, "[X]: host gui.closed(false) called %d time(s)", g_closed - c0);
        }
    }
    DWORD td = GetTickCount();
    gui->destroy(P);
    DWORD dt = GetTickCount() - td; Sleep(150);
    int left = count_faces(dir);
    /* the Spine asks the Face to quit and gives it 1.5 s before TerminateProcess, blocking this (the
       host's GUI) thread meanwhile: a Face that waits for its owner's thread would take all of it */
    CHECK(left == 0 && dt < 1000, "gui.destroy returned after %lu ms (the Face quit by itself, well inside the Spine's 1.5 s grace), Face processes left %d", dt, left);
    UnmapViewOfFile((void *)shm); CloseHandle(hm);
    P->destroy(P);
    e->deinit();
    DestroyWindow(hostw);
    printf("SUMMARY face_e2e %s (%d failed)\n", fails ? "FAIL" : "PASS", fails);
    return fails ? 1 : 0;
}
