/* Runs the real window without a host.
     face_harness <folder with CHIMERA_gui.exe> <test> [snapshot.bin]
     float    window, frame rate, screenshot, automation, hide and show, quit
     embed    a request to embed is ignored
     dpi150   size stays 1255 x 460
     frame    minimise and restore
     pid      host process ends
     hb       plugin heartbeat stops
     close    close button
     flash    no black window at start-up
     mouse    mouse handling (test build only)
   gcc -O1 -Wall -o face_harness.exe face_harness.c -luser32 -lgdi32 -lpsapi -lwinmm -ldwmapi */
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <math.h>
#include <dwmapi.h>

/* DWM cloaking: a cloaked window is not on the screen even when IsWindowVisible says so */
static int cloaked(HWND h) { DWORD c = 0; return SUCCEEDED(DwmGetWindowAttribute(h, 14 /* DWMWA_CLOAKED */, &c, sizeof c)) && c != 0; }

#define SHM_SIZE 8192
#define U32(o) (*(volatile uint32_t *)(shm + (o)))
#define F32(o) (*(volatile float *)(shm + (o)))
#define PANEL_W 1255
#define PANEL_H 460
#define PIN 7600                /* probe build: input the harness writes */
#define POUT 7700               /* probe build: what HandleMouse made of it */
static unsigned char *shm;
static FILE *g_log;
static int g_fail = 0, g_anim = 1;
static const char *g_dir;
static DWORD g_face_pid;
#define LOG(...) do { printf(__VA_ARGS__); fflush(stdout); if (g_log) { fprintf(g_log, __VA_ARGS__); fflush(g_log);} } while (0)
#define CHECK(cond, ...) do { int ok_ = (cond); if (!ok_) g_fail = 1; LOG("RESULT %s ", ok_ ? "PASS" : "FAIL"); LOG(__VA_ARGS__); LOG("\n"); } while (0)
#define INFO(...) do { LOG("INFO "); LOG(__VA_ARGS__); LOG("\n"); } while (0)

/* ---- per-thread DPI context (Windows 10+), looked up at run time */
typedef HANDLE (WINAPI *SetTDAC)(HANDLE);
static SetTDAC pSetTDAC;
#define DPI_CTX_UNAWARE ((HANDLE)(intptr_t)-1)
static HANDLE dpi_push_unaware(void) { return pSetTDAC ? pSetTDAC(DPI_CTX_UNAWARE) : NULL; }
static void dpi_pop(HANDLE old) { if (pSetTDAC && old) pSetTDAC(old); }

static HWND hostwnd;
static LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }
static void pump(void) { MSG msg; while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); } }

/* ---- the Spine side, as gui_tick does it: GUI edits (recorded), plugin heartbeat, meters */
typedef struct { int pid; uint32_t seq, g; float v; DWORD t; } Ev;
static Ev g_ev[8192]; static int g_nev;
static uint32_t g_seen[10];
static int g_mirror = 1;            /* write accepted GUI values back to PVAL, as shm_write_params does */
static DWORD g_lastbeat;
static void scan_gui(void) {
    for (int i = 0; i < 10; i++) {
        uint32_t sq = U32(248 + 4 * i);
        if (sq != g_seen[i]) {
            g_seen[i] = sq;
            uint32_t g = U32(312 + 4 * i); float v = F32(184 + 4 * i);
            if (g_nev < 8192) { g_ev[g_nev].pid = i; g_ev[g_nev].seq = sq; g_ev[g_nev].g = g; g_ev[g_nev].v = v; g_ev[g_nev].t = GetTickCount(); g_nev++; }
            if (g_mirror && g >= 1 && g <= 3) { F32(56 + 4 * i) = v; U32(120 + 4 * i) += 1; }
        }
    }
}
static void service(int beat) {
    DWORD now = GetTickCount();
    scan_gui();
    if (now - g_lastbeat >= 30) {
        g_lastbeat = now;
        if (beat) U32(12) += 1;
        if (g_anim) {
            uint32_t w = (U32(388) + 1) & 511;
            F32(400 + 4 * w) = -6.0f - (float)(w % 20);
            F32(2448 + 4 * w) = -1.0f - (float)(w % 7) * 0.5f;
            F32(4496 + 4 * w) = (float)(w % 9);
            U32(388) = w;
            U32(376) += 1;
        }
    }
    pump();
}
static void tickfor(int ms, int beat) {
    DWORD t0 = GetTickCount();
    while ((int)(GetTickCount() - t0) < ms) { service(beat); Sleep(1); }
}
static uint32_t hb_rate(int ms) {
    uint32_t a = U32(16); DWORD t0 = GetTickCount(); tickfor(ms, 1); uint32_t b = U32(16);
    DWORD dt = GetTickCount() - t0;
    return (uint32_t)((b - a) * 1000ull / (dt ? dt : 1));
}

/* ---- 24-bit BMP writer */
static void write_bmp(const char *path, int w, int h, const unsigned char *bgr, int stride) {
    FILE *f = fopen(path, "wb"); if (!f) return;
    BITMAPINFOHEADER bi = {sizeof(bi), w, -h, 1, 24, BI_RGB};
    BITMAPFILEHEADER fh = {0x4D42, (DWORD)(sizeof fh + sizeof bi + (size_t)stride * h), 0, 0, sizeof fh + sizeof bi};
    fwrite(&fh, sizeof fh, 1, f); fwrite(&bi, sizeof bi, 1, f); fwrite(bgr, stride, h, f); fclose(f);
}
static void dib_save(HDC mdc, HBITMAP bm, int w, int h, const char *path) {
    BITMAPINFOHEADER bi = {sizeof(bi), w, -h, 1, 24, BI_RGB};
    int stride = ((w * 3 + 3) & ~3); unsigned char *px = malloc((size_t)stride * h);
    GetDIBits(mdc, bm, 0, h, px, (BITMAPINFO *)&bi, DIB_RGB_COLORS);
    write_bmp(path, w, h, px, stride); free(px);
}
/* client area through PrintWindow(PW_CLIENTONLY | PW_RENDERFULLCONTENT) in the window's own
   (DPI-unaware, logical) coordinates: the panel exactly as the Face renders it */
static int shot_client(HWND g, const char *name, int *ow, int *oh) {
    HANDLE old = dpi_push_unaware();
    RECT cr; GetClientRect(g, &cr); int w = cr.right, h = cr.bottom;
    *ow = w; *oh = h;
    int ok = 0;
    if (w > 0 && h > 0 && w < 8000 && h < 8000) {
        HDC sdc = GetDC(0), mdc = CreateCompatibleDC(sdc);
        HBITMAP bm = CreateCompatibleBitmap(sdc, w, h); HGDIOBJ o = SelectObject(mdc, bm);
        ok = PrintWindow(g, mdc, 1 | 2);
        char path[MAX_PATH]; snprintf(path, sizeof path, "%s\\%s.bmp", g_dir, name);
        dib_save(mdc, bm, w, h, path);
        SelectObject(mdc, o); DeleteObject(bm); DeleteDC(mdc); ReleaseDC(0, sdc);
        LOG("  shot %s: client %dx%d via PrintWindow ok=%d\n", name, w, h, ok);
    }
    dpi_pop(old);
    return ok;
}
/* the whole window as it appears on the (physical) screen */
static void shot_screen(HWND g, const char *name) {
    RECT r; if (!GetWindowRect(g, &r)) return;
    int w = r.right - r.left, h = r.bottom - r.top;
    if (w <= 0 || h <= 0 || w > 8000 || h > 8000) return;
    HDC sdc = GetDC(0), mdc = CreateCompatibleDC(sdc);
    HBITMAP bm = CreateCompatibleBitmap(sdc, w, h); HGDIOBJ o = SelectObject(mdc, bm);
    BitBlt(mdc, 0, 0, w, h, sdc, r.left, r.top, SRCCOPY);
    char path[MAX_PATH]; snprintf(path, sizeof path, "%s\\%s.bmp", g_dir, name);
    dib_save(mdc, bm, w, h, path);
    SelectObject(mdc, o); DeleteObject(bm); DeleteDC(mdc); ReleaseDC(0, sdc);
    LOG("  shot %s: screen %dx%d at (%ld,%ld)\n", name, w, h, r.left, r.top);
}

/* ---- DBPro error dialogs (Runtime Error ...) of the Face process */
static int g_dialogs;
static BOOL CALLBACK childtxt(HWND h, LPARAM lp) {
    char t[1024] = "", cc[64] = ""; GetWindowTextA(h, t, sizeof t); GetClassNameA(h, cc, sizeof cc);
    if (t[0]) LOG("        dialog text (%s): '%s'\n", cc, t);
    return TRUE;
}
static BOOL CALLBACK dlgproc(HWND h, LPARAM lp) {
    DWORD pid = 0; GetWindowThreadProcessId(h, &pid);
    char c[64] = ""; GetClassNameA(h, c, sizeof c);
    if (pid == (DWORD)lp && !strcmp(c, "#32770") && IsWindowVisible(h)) {
        char t[256] = ""; GetWindowTextA(h, t, sizeof t); LOG("    DIALOG '%s'\n", t);
        EnumChildWindows(h, childtxt, 0); g_dialogs++;
    }
    return TRUE;
}
static int dialogs_now(void) { g_dialogs = 0; EnumWindows(dlgproc, g_face_pid); return g_dialogs; }

/* ---- DBPro's start-up window: on screen before the Face's first statement hides it? */
static double screen_mean(RECT r) {     /* one BitBlt into memory, never saved */
    int w = r.right - r.left, h = r.bottom - r.top; if (w <= 0 || h <= 0) return -1.0;
    HDC sdc = GetDC(0), mdc = CreateCompatibleDC(sdc);
    HBITMAP bm = CreateCompatibleBitmap(sdc, w, h); HGDIOBJ o = SelectObject(mdc, bm);
    BitBlt(mdc, 0, 0, w, h, sdc, r.left, r.top, SRCCOPY);
    BITMAPINFOHEADER bi = {sizeof(bi), w, -h, 1, 24, BI_RGB};
    int stride = ((w * 3 + 3) & ~3); unsigned char *px = malloc((size_t)stride * h);
    GetDIBits(mdc, bm, 0, h, px, (BITMAPINFO *)&bi, DIB_RGB_COLORS);
    unsigned long long sum = 0;
    for (int y = 0; y < h; y += 2) for (int x = 0; x < w * 3; x += 3) sum += px[(size_t)y * stride + x] + px[(size_t)y * stride + x + 1] + px[(size_t)y * stride + x + 2];
    free(px); SelectObject(mdc, o); DeleteObject(bm); DeleteDC(mdc); ReleaseDC(0, sdc);
    return sum / (3.0 * w * ((h + 1) / 2));
}
static double g_baseline = -1.0, g_flashdelta = 0.0;
static int g_flash;
static char g_lasttitle[256];
static BOOL CALLBACK flashproc(HWND h, LPARAM lp) {
    DWORD pid = 0; GetWindowThreadProcessId(h, &pid);
    if (pid == (DWORD)lp) { char tt[256] = ""; GetWindowTextA(h, tt, sizeof tt); if (tt[0]) strcpy(g_lasttitle, tt); }
    if (pid == (DWORD)lp && IsWindowVisible(h) && !cloaked(h)) {
        char cc[64] = ""; GetClassNameA(h, cc, sizeof cc);
        if (strcmp(cc, "IME") && strcmp(cc, "MSCTFIME UI")) {
            RECT r; GetWindowRect(h, &r);
            RECT v = {GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN), 0, 0};
            v.right = v.left + GetSystemMetrics(SM_CXVIRTUALSCREEN); v.bottom = v.top + GetSystemMetrics(SM_CYVIRTUALSCREEN);
            RECT x; if (IntersectRect(&x, &r, &v)) {
                if (g_flash < 2) LOG("  start-up window on screen: class='%.40s' rect=(%ld,%ld,%ld,%ld)\n", cc, r.left, r.top, r.right, r.bottom);
                RECT pr = {0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
                double m = screen_mean(pr), d = fabs(m - g_baseline);
                if (d > g_flashdelta) g_flashdelta = d;
                g_flash++;
            }
        }
    }
    return TRUE;
}

/* ---- loaded modules: every DLL from the run folder or from a dbpdata folder, written to
   modules_<scenario>.txt (name TAB folder); any from dbpdata is a failure */
static int listmods(HANDLE hp, const char *scen, int verbose) {
    HMODULE mods[1024]; DWORD need = 0; int fromtemp = 0, n = 0;
    if (!EnumProcessModulesEx(hp, mods, sizeof mods, &need, LIST_MODULES_32BIT)) { LOG("  EnumProcessModulesEx failed %lu\n", GetLastError()); return -1; }
    char lp[MAX_PATH]; snprintf(lp, sizeof lp, "%s\\modules_%s.txt", g_dir, scen);
    FILE *mf = fopen(lp, "w");
    for (DWORD i = 0; i < need / sizeof(HMODULE); i++) {
        char p[MAX_PATH] = ""; GetModuleFileNameExA(hp, mods[i], p, MAX_PATH);
        char lo[MAX_PATH]; strcpy(lo, p); for (char *q = lo; *q; q++) *q = (char)tolower((unsigned char)*q);
        int dbp = strstr(lo, "dbpro") || strstr(lo, "\\conv") || strstr(lo, "dbpdata");
        if (dbp) {
            n++;
            if (verbose) LOG("    module %s\n", p);
            char *sl = strrchr(p, '\\');
            if (mf && sl) { *sl = 0; fprintf(mf, "%s\t%s\n", sl + 1, p); }
        }
        if (strstr(lo, "dbpdata")) fromtemp++;
    }
    if (mf) fclose(mf);
    LOG("  %d DBPro modules loaded, %d from a dbpdata folder (list: %s)\n", n, fromtemp, lp);
    return fromtemp;
}
static int count_files(const char *dir) {
    char pat[2 * MAX_PATH + 4]; snprintf(pat, sizeof pat, "%s\\*", dir);
    WIN32_FIND_DATAA fd; HANDLE h = FindFirstFileA(pat, &fd); int n = 0;
    if (h == INVALID_HANDLE_VALUE) return 0;
    do {
        if (!strcmp(fd.cFileName, ".") || !strcmp(fd.cFileName, "..")) continue;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) { char sub[2 * MAX_PATH + 2]; snprintf(sub, sizeof sub, "%s\\%s", dir, fd.cFileName); n += count_files(sub); }
        else { n++; LOG("    extracted: %s (%lu bytes)\n", fd.cFileName, fd.nFileSizeLow); }
    } while (FindNextFileA(h, &fd));
    FindClose(h);
    return n;
}

/* ---- window checks */
static void window_checks(HWND g, const char *tag, int centred) {
    LONG st = GetWindowLongA(g, GWL_STYLE);
    HWND own = GetWindow(g, GW_OWNER), par = GetParent(g), anc = GetAncestor(g, GA_PARENT);
    char t[256] = ""; GetWindowTextA(g, t, sizeof t);
    RECT wr; GetWindowRect(g, &wr);
    HANDLE old = dpi_push_unaware(); RECT cr; GetClientRect(g, &cr); RECT lwr; GetWindowRect(g, &lwr); dpi_pop(old);
    LOG("  [%s] hwnd=%p vis=%d style=%08lx title='%s' rect(phys)=(%ld,%ld,%ld,%ld) rect(logical)=(%ld,%ld,%ld,%ld) client(logical)=%ldx%ld owner=%p parent=%p\n",
        tag, (void *)g, IsWindowVisible(g), st, t, wr.left, wr.top, wr.right, wr.bottom, lwr.left, lwr.top, lwr.right, lwr.bottom,
        cr.right, cr.bottom, (void *)own, (void *)par);
    CHECK(!(st & WS_CHILD) && par == NULL && anc == GetDesktopWindow(), "[%s] top-level window (not a child, parent=%p)", tag, (void *)par);
    CHECK((st & WS_CAPTION) == WS_CAPTION && (st & WS_SYSMENU), "[%s] normal caption with system menu / [X] (style %08lx)", tag, st);
    INFO("[%s] DBPro's own frame: sizing border %s, maximise box %s", tag, (st & WS_THICKFRAME) ? "yes" : "no", (st & WS_MAXIMIZEBOX) ? "yes" : "no");
    CHECK(!strcmp(t, "CHIMERA"), "[%s] caption text '%s'", tag, t);
    CHECK(!cloaked(g), "[%s] not cloaked: DWM shows it", tag);
    CHECK(cr.right == PANEL_W && cr.bottom == PANEL_H, "[%s] client area %ldx%ld (want %dx%d)", tag, cr.right, cr.bottom, PANEL_W, PANEL_H);
    HMONITOR hm = MonitorFromWindow(g, MONITOR_DEFAULTTONEAREST); MONITORINFO mi = {sizeof mi}; GetMonitorInfoA(hm, &mi);
    RECT w = mi.rcWork;
    CHECK(wr.left >= w.left && wr.top >= w.top && wr.right <= w.right && wr.bottom <= w.bottom,
          "[%s] fully on the monitor work area (%ld,%ld,%ld,%ld)", tag, w.left, w.top, w.right, w.bottom);
    if (centred) {
        long dx = (wr.left + wr.right) / 2 - (w.left + w.right) / 2, dy = (wr.top + wr.bottom) / 2 - (w.top + w.bottom) / 2;
        CHECK(labs(dx) <= 4 && labs(dy) <= 4, "[%s] centred on the work area (offset %ld,%ld px)", tag, dx, dy);
    }
}

/* ---- spawning, as face_spawn does it (+ TEMP/TMP redirect) */
static char *env_with_temp(const char *tmp) {
    char *src = GetEnvironmentStringsA(), *p = src;
    size_t total = 0; while (*p) { size_t l = strlen(p) + 1; total += l; p += l; }
    char *out = malloc(total + 2 * strlen(tmp) + 64), *o = out;
    for (p = src; *p; p += strlen(p) + 1) {
        if (!_strnicmp(p, "TEMP=", 5) || !_strnicmp(p, "TMP=", 4)) continue;
        strcpy(o, p); o += strlen(p) + 1;
    }
    o += sprintf(o, "TEMP=%s", tmp) + 1;
    o += sprintf(o, "TMP=%s", tmp) + 1;
    *o = 0;
    FreeEnvironmentStringsA(src);
    return out;
}
static int spawn_face(const char *nm, const char *scen, int hidden_start, PROCESS_INFORMATION *pi) {
    char tmp[MAX_PATH]; snprintf(tmp, sizeof tmp, "%s\\tmp_%s_%lu", g_dir, scen, GetCurrentProcessId());
    CreateDirectoryA(tmp, NULL);
    char *env = env_with_temp(tmp);
    char cmd[1024]; snprintf(cmd, sizeof cmd, "\"%s\\CHIMERA_gui.exe\" %s", g_dir, nm);
    STARTUPINFOA si = {sizeof si};
    if (hidden_start) { si.dwFlags = STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE; }
    int ok = CreateProcessA(NULL, cmd, NULL, NULL, FALSE, 0, env, g_dir, &si, pi);
    free(env);
    if (!ok) { LOG("CreateProcess failed %lu\n", GetLastError()); return 0; }
    g_face_pid = pi->dwProcessId;
    return 1;
}
static void quit_face(PROCESS_INFORMATION *pi, int check) {
    /* as the Spine's gui_close does it: QUIT, then a BLOCKING wait (no message pump on this, the
       owner window's, thread) with 1.5 s grace before it would terminate the Face */
    U32(20) = 1;
    DWORD tq = GetTickCount();
    DWORD wr = WaitForSingleObject(pi->hProcess, 1500);
    DWORD tq_ms = GetTickCount() - tq;
    if (wr != WAIT_OBJECT_0) { DWORD t2 = GetTickCount(); while (GetTickCount() - t2 < 3000) { tickfor(20, 1); if ((wr = WaitForSingleObject(pi->hProcess, 0)) == WAIT_OBJECT_0) break; } }
    DWORD ec = 0; GetExitCodeProcess(pi->hProcess, &ec);
    if (check) {
        CHECK(tq_ms < 1500 && ec == 0, "QUIT: Face exited by itself after %lu ms while the host thread was blocked (code %lu)", tq_ms, ec);
        CHECK(U32(24) == 0, "QUIT: READY back to 0 (%u)", U32(24));
    }
    if (wr != WAIT_OBJECT_0) { LOG("Face still running - terminating\n"); TerminateProcess(pi->hProcess, 99); WaitForSingleObject(pi->hProcess, 2000); }
}
static void shm_init(const char *snap, int dpi) {
    memset(shm, 0, SHM_SIZE);
    if (snap) { FILE *f = fopen(snap, "rb"); if (f) { if (fread(shm, 1, SHM_SIZE, f) != SHM_SIZE) LOG("short snapshot\n"); fclose(f); memset(shm + 6600, 0, SHM_SIZE - 6600); LOG("loaded snapshot %s\n", snap); } }
    U32(0) = 0x524D4843u; U32(4) = 2; U32(8) = 77; U32(12) = 1; U32(16) = 0; U32(20) = 0; U32(24) = 0;
    U32(28) = 0; U32(32) = 0; U32(36) = 0; U32(40) = 0; U32(44) = (uint32_t)dpi; U32(48) = 0;
    for (int i = 0; i < 10; i++) g_seen[i] = U32(248 + 4 * i);
    g_nev = 0;
}
/* hidden phase until READY; samples the screen for DBPro's start-up window */
static DWORD wait_ready(PROCESS_INFORMATION *pi, int sample) {
    DWORD t0 = GetTickCount();
    while (U32(24) == 0 && GetTickCount() - t0 < 30000) {
        if (sample) for (int q = 0; q < 4; q++) { EnumWindows(flashproc, pi->dwProcessId); Sleep(2); }
        tickfor(10, 1);
        if (WaitForSingleObject(pi->hProcess, 0) == WAIT_OBJECT_0) break;
    }
    return GetTickCount() - t0;
}
/* every distinct on-screen rectangle a visible window of the Face had while it was being shown */
static RECT g_seen_r[8]; static int g_nseen;
static BOOL CALLBACK showproc(HWND h, LPARAM lp) {
    DWORD pid = 0; GetWindowThreadProcessId(h, &pid);
    if (pid != (DWORD)lp || !IsWindowVisible(h) || cloaked(h)) return TRUE;
    char cc[64] = ""; GetClassNameA(h, cc, sizeof cc); if (!strcmp(cc, "IME") || !strcmp(cc, "MSCTFIME UI")) return TRUE;
    RECT r; GetWindowRect(h, &r);
    RECT v = {GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN), 0, 0};
    v.right = v.left + GetSystemMetrics(SM_CXVIRTUALSCREEN); v.bottom = v.top + GetSystemMetrics(SM_CYVIRTUALSCREEN);
    RECT x; if (!IntersectRect(&x, &r, &v)) return TRUE;          /* parked off-screen: not seen */
    for (int i = 0; i < g_nseen; i++) if (EqualRect(&r, &g_seen_r[i])) return TRUE;
    if (g_nseen < 8) g_seen_r[g_nseen++] = r;
    return TRUE;
}
static HWND show_face(PROCESS_INFORMATION *pi) {
    DWORD ts = GetTickCount();
    U32(48) = 1;
    HWND g = NULL;
    g_nseen = 0;
    while (GetTickCount() - ts < 15000) {
        EnumWindows(showproc, pi->dwProcessId);
        service(1); Sleep(1);
        g = (HWND)(uintptr_t)U32(40);
        if (dialogs_now()) break;
        if (IsWindow(g) && IsWindowVisible(g)) break;
        if (WaitForSingleObject(pi->hProcess, 0) == WAIT_OBJECT_0) break;
    }
    LOG("shown after %lu ms\n", GetTickCount() - ts);
    for (int k = 0; k < 30; k++) { EnumWindows(showproc, pi->dwProcessId); tickfor(20, 1); }
    for (int i = 0; i < g_nseen; i++) LOG("  visible while showing: (%ld,%ld)-(%ld,%ld)\n", g_seen_r[i].left, g_seen_r[i].top, g_seen_r[i].right, g_seen_r[i].bottom);
    CHECK(g_nseen <= 1, "the window appears once, in its final place (%d distinct on-screen rectangles while showing)", g_nseen);
    return g;
}

/* ================================================================== mouse (probe build) */
static HWND g_face;
static uint32_t pframe(void) { return U32(POUT); }
static int wait_frames(int n) {
    uint32_t f0 = pframe(); DWORD t0 = GetTickCount();
    while ((int)(pframe() - f0) < n) { if (GetTickCount() - t0 > 3000) return 0; service(1); Sleep(1); }
    return 1;
}
static void pin_pos(int x, int y) { U32(PIN + 4) = (uint32_t)(x + 100000); U32(PIN + 8) = (uint32_t)(y + 100000); }   /* offset: signed */
static void pin_btn(int b) { U32(PIN + 12) = (uint32_t)b; }
static void pin_keys(int ctrl, int shift) { U32(PIN + 20) = (uint32_t)ctrl; U32(PIN + 24) = (uint32_t)shift; }
static int ev_mark(void) { scan_gui(); return g_nev; }
static int count_ev(int from, int pid) { int n = 0; for (int k = from; k < g_nev; k++) if (g_ev[k].pid == pid) n++; return n; }
static Ev *last_ev(int from, int pid) { for (int k = g_nev - 1; k >= from; k--) if (g_ev[k].pid == pid) return &g_ev[k]; return NULL; }
static void tipstr(char *out) {
    int n = (int)U32(POUT + 44); if (n < 0 || n > 24) n = 0;
    for (int i = 0; i < n; i++) { unsigned c = U32(POUT + 48 + 4 * i); out[i] = (char)(c == 183 ? '*' : (c == 150 ? '-' : c)); }
    out[n] = 0;
}
/* the Spine's gesture bookkeeping (gui_tick) replayed over the recorded updates */
static int spine_balance(int from, int *bad_pid) {
    int in_g[10] = {0}, begins = 0, ends = 0;
    for (int k = from; k < g_nev; k++) {
        Ev *e = &g_ev[k]; int i = e->pid;
        if (e->g < 1 || e->g > 3) { *bad_pid = i; return -1; }
        if (e->g == 1) { if (in_g[i]) ends++; begins++; in_g[i] = 1; }
        else if (!in_g[i]) { begins++; in_g[i] = 1; }
        if (e->g == 3) { ends++; in_g[i] = 0; }
    }
    for (int i = 0; i < 10; i++) if (in_g[i]) { *bad_pid = i; return -2; }
    return begins == ends ? begins : -3;
}
static void click_at(int x, int y) {
    pin_pos(x, y); wait_frames(2);
    pin_btn(1); wait_frames(3);
    pin_btn(0); wait_frames(3);
}
static void past_dblclick(void) { tickfor((int)U32(POUT + 40) + 150, 1); }

static void mouse_test(HWND g) {
    g_face = g;
    uint32_t seq_start[10]; for (int i = 0; i < 10; i++) seq_start[i] = U32(248 + 4 * i);
    /* known plugin values */
    float init[10] = {0.0f, -2.0f, 70.0f, 60.0f, 25.0f, 2.0f, 100.0f, 1.0f, 0.0f, 0.0f};
    for (int i = 0; i < 10; i++) { F32(56 + 4 * i) = init[i]; U32(120 + 4 * i) += 1; }
    tickfor(400, 1);
    U32(PIN) = 1; U32(PIN + 32) = 1; pin_keys(0, 0); pin_btn(0); pin_pos(600, 20);
    uint32_t f0 = pframe(); tickfor(300, 1);
    CHECK(pframe() - f0 >= 5, "probe build: HandleMouse reports every frame (%u frames in 300 ms)", pframe() - f0);
    if (pframe() == f0) { LOG("  not a probe build (compile_face.ps1 -Probe) - mouse test skipped\n"); return; }
    INFO("double-click time the Face uses: %u ms", U32(POUT + 40));
    int all0 = ev_mark();
    char tip[64];

    /* A: hover over INPUT */
    pin_pos(198, 153); wait_frames(3);
    CHECK(U32(POUT + 20) == 1, "hover: INPUT hit-tested at its centre (hit %d)", (int)U32(POUT + 20) - 1);
    pin_pos(198 + 59, 153); wait_frames(2); int in_r = (int)U32(POUT + 20) - 1;
    pin_pos(198 + 61, 153); wait_frames(2); int out_r = (int)U32(POUT + 20) - 1;
    CHECK(in_r == 0 && out_r == -1, "INPUT hit circle radius 60: +59 px -> %d, +61 px -> %d", in_r, out_r);
    pin_pos(600, 20); wait_frames(2);
    CHECK(U32(POUT + 20) == 0, "no control at (600,20)");

    /* B: press + release INPUT without moving: tooltip, NO host traffic */
    int m = ev_mark();
    pin_pos(198, 153); wait_frames(2); pin_btn(1); wait_frames(3);
    tipstr(tip);
    CHECK(U32(POUT + 24) == 1 && U32(POUT + 32) == 1, "press INPUT: held (drag pid %d), tooltip visible (%u)", (int)U32(POUT + 24) - 1, U32(POUT + 32));
    CHECK(!strcmp(tip, "0% * +0.0 dB"), "tooltip while held: '%s' (want '0%% * +0.0 dB', * = the 183 dot)", tip);
    pin_btn(0); wait_frames(3);
    CHECK(U32(POUT + 24) == 0, "release: not held any more");
    CHECK(count_ev(m, 0) == 0, "press + release without moving sends nothing to the host (%d updates)", count_ev(m, 0));
    past_dblclick();

    /* C: drag INPUT up 22 px (2 px per frame): begin, actives, end; 22 / 220 of 100 % = +10 */
    m = ev_mark();
    pin_pos(198, 153); wait_frames(2); pin_btn(1); wait_frames(2);
    for (int k = 1; k <= 11; k++) { pin_pos(198, 153 - 2 * k); wait_frames(1); }
    wait_frames(2); tipstr(tip);
    pin_btn(0); wait_frames(3);
    int n = count_ev(m, 0); Ev *first = NULL; for (int k = m; k < g_nev; k++) if (g_ev[k].pid == 0) { first = &g_ev[k]; break; }
    Ev *last = last_ev(m, 0);
    int mono = 1, seqok = 1; float pv = -1; uint32_t ps = 0;
    for (int k = m; k < g_nev; k++) if (g_ev[k].pid == 0) {
        if (g_ev[k].v < pv) { mono = 0; } pv = g_ev[k].v;
        if (ps && g_ev[k].seq != ps + 1) { seqok = 0; } ps = g_ev[k].seq;
        if (k != (int)(first - g_ev) && k != (int)(last - g_ev) && g_ev[k].g != 2) seqok = 0;
    }
    CHECK(n >= 3 && first && first->g == 1 && last && last->g == 3, "drag INPUT: %d updates, first gesture %u (want 1), last %u (want 3)", n, first ? first->g : 0, last ? last->g : 0);
    CHECK(first && first->v > 0.5f && first->v < 2.0f, "drag INPUT: the begin already carries the first moved value (%.3f)", first ? first->v : -1.f);
    CHECK(mono && seqok, "drag INPUT: values rise monotonically, middle updates are gesture 2, sequence numbers +1 each");
    CHECK(last && fabsf(last->v - 10.0f) < 0.01f, "drag INPUT 22 px up = +10 %% (end value %.4f)", last ? last->v : -1.f);
    CHECK(!strcmp(tip, "10% * +0.8 dB"), "tooltip during the drag: '%s' (want '10%% * +0.8 dB')", tip);
    past_dblclick();

    /* D: Shift = 10x finer: 22 px = +1 % */
    m = ev_mark();
    pin_pos(198, 153); wait_frames(2); pin_keys(0, 1); pin_btn(1); wait_frames(2);
    for (int k = 1; k <= 11; k++) { pin_pos(198, 153 - 2 * k); wait_frames(1); }
    pin_btn(0); wait_frames(3); pin_keys(0, 0);
    last = last_ev(m, 0);
    CHECK(last && last->g == 3 && fabsf(last->v - 11.0f) < 0.01f, "Shift-drag 22 px = +1 %% (end value %.4f)", last ? last->v : -1.f);
    past_dblclick();

    /* E: drag past the top edge of the window: positions above it arrive as 65536 - n and must
       keep counting up (no jump to the minimum), clamped at 100 */
    m = ev_mark();
    pin_pos(198, 153); wait_frames(2); pin_btn(1); wait_frames(2);
    int ys[] = {120, 80, 40, 10, -20, -60, -100, -140};
    for (int k = 0; k < 8; k++) { pin_pos(198, ys[k]); wait_frames(2); }
    int myd = (int)U32(POUT + 16) - 100000;
    pin_btn(0); wait_frames(3);
    mono = 1; pv = -1; for (int k = m; k < g_nev; k++) if (g_ev[k].pid == 0) { if (g_ev[k].v < pv) { mono = 0; } pv = g_ev[k].v; }
    last = last_ev(m, 0);
    CHECK(myd == -140, "pointer 140 px above the window used as y = %d", myd);
    CHECK(mono && last && last->g == 3 && fabsf(last->v - 100.0f) < 0.01f, "drag past the top edge: values never fall, end clamped at 100 (%.3f)", last ? last->v : -1.f);
    CHECK(U32(POUT + 24) == 0, "release outside the window ends the drag");
    past_dblclick();

    /* F: double-click CEILING (-2.0) -> exactly one update, the default -1.0, gesture 3 */
    m = ev_mark();
    click_at(1057, 153); pin_btn(1); wait_frames(3); pin_btn(0); wait_frames(3);
    n = count_ev(m, 1); last = last_ev(m, 1);
    CHECK(n == 1 && last && last->g == 3 && fabsf(last->v + 1.0f) < 1e-6f, "double-click CEILING: %d update(s), gesture %u, value %.3f (want 1 x gesture 3, -1.0)", n, last ? last->g : 0, last ? last->v : 0.f);
    past_dblclick();

    /* F2: a drag is not the first click of a double-click: two quick drags of LINK (100, 22 px then
       10 px down), the second pressed inside the double-click time, must add up (it reset the knob) */
    m = ev_mark();
    DWORD tp1 = GetTickCount();
    pin_pos(1011, 368); wait_frames(2); pin_btn(1); wait_frames(2);
    for (int k = 1; k <= 11; k++) { pin_pos(1011, 368 + 2 * k); wait_frames(1); }
    pin_btn(0); wait_frames(2);
    pin_pos(1011, 368); wait_frames(1);
    DWORD tp2 = GetTickCount();
    pin_btn(1); wait_frames(2);
    for (int k = 1; k <= 5; k++) { pin_pos(1011, 368 + 2 * k); wait_frames(1); }
    pin_btn(0); wait_frames(3);
    last = last_ev(m, 6);
    INFO("second press %lu ms after the first (double-click time %u ms)", tp2 - tp1, U32(POUT + 40));
    CHECK(last && last->g == 3 && fabsf(last->v - (100.0f - 32.0f / 2.2f)) < 0.02f, "two quick drags of LINK add up (end value %.3f, want 85.455; the default is 100)", last ? last->v : -1.f);
    past_dblclick();
    /* ... and a double-click still resets with 1 px of hand tremor on its first click */
    m = ev_mark();
    pin_pos(1011, 368); wait_frames(2); pin_btn(1); wait_frames(2); pin_pos(1011, 369); wait_frames(2); pin_btn(0); wait_frames(2);
    pin_pos(1011, 368); wait_frames(2); pin_btn(1); wait_frames(3); pin_btn(0); wait_frames(3);
    last = last_ev(m, 6);
    CHECK(last && last->g == 3 && fabsf(last->v - 100.0f) < 1e-3f, "double-click LINK with 1 px of tremor resets it (value %.3f, want 100)", last ? last->v : -1.f);
    past_dblclick();

    /* G: Ctrl-click TWIN (70) -> default 30 */
    m = ev_mark();
    pin_keys(1, 0); click_at(432, 368); pin_keys(0, 0);
    n = count_ev(m, 2); last = last_ev(m, 2);
    CHECK(n == 1 && last && last->g == 3 && fabsf(last->v - 30.0f) < 1e-4f, "Ctrl-click TWIN: %d update(s), value %.3f (want 1 x gesture 3, 30)", n, last ? last->v : 0.f);
    past_dblclick();

    /* H: wheel on MELT (25): +1 notch = +1 %, Shift +1 notch = +0.1 %, -2 notches at once = -2 % */
    m = ev_mark();
    pin_pos(551, 368); wait_frames(2);
    U32(PIN + 16) += 120; wait_frames(3); last = last_ev(m, 4); float w1 = last ? last->v : -1.f;
    tipstr(tip);
    pin_keys(0, 1); U32(PIN + 16) += 120; wait_frames(3); pin_keys(0, 0); last = last_ev(m, 4); float w2 = last ? last->v : -1.f;
    U32(PIN + 16) -= 240; wait_frames(3); last = last_ev(m, 4); float w3 = last ? last->v : -1.f;
    n = count_ev(m, 4); int allg3 = 1; for (int k = m; k < g_nev; k++) if (g_ev[k].pid == 4 && g_ev[k].g != 3) allg3 = 0;
    CHECK(n == 3 && allg3, "wheel MELT: %d updates, all gesture 3", n);
    CHECK(fabsf(w1 - 26.0f) < 1e-3f && fabsf(w2 - 26.1f) < 1e-3f && fabsf(w3 - 24.1f) < 1e-3f, "wheel MELT 25 -> %.3f (+1 notch) -> %.3f (Shift) -> %.3f (-2 notches)", w1, w2, w3);
    CHECK(!strcmp(tip, "26%"), "tooltip after a wheel step: '%s' (want '26%%')", tip);
    /* the wheel does nothing over the RPM toggle or off the controls */
    m = ev_mark(); pin_pos(776, 368); wait_frames(2); U32(PIN + 16) += 120; wait_frames(3);
    pin_pos(600, 20); wait_frames(2); U32(PIN + 16) += 120; wait_frames(3);
    CHECK(g_nev == m, "wheel over RPM / off the controls sends nothing (%d updates)", g_nev - m);

    /* I: RPM thirds: upper -> 2 (7200), middle -> 1, lower -> 0 */
    m = ev_mark(); click_at(776, 341); last = last_ev(m, 7); float r1 = last ? last->v : -1.f; tipstr(tip);
    int r_ev1 = count_ev(m, 7);
    int m2 = ev_mark(); click_at(776, 368); last = last_ev(m2, 7); float r2 = last ? last->v : -1.f;
    int m3 = ev_mark(); click_at(776, 395); last = last_ev(m3, 7); float r3 = last ? last->v : -1.f;
    for (int k = m; k < g_nev; k++) if (g_ev[k].pid == 7) LOG("    RPM update seq %u gesture %u value %.3f\n", g_ev[k].seq, g_ev[k].g, g_ev[k].v);
    CHECK(r_ev1 == 1 && r1 == 2.0f && r2 == 1.0f && r3 == 0.0f, "RPM thirds: upper %.0f, middle %.0f, lower %.0f (want 2, 1, 0), one update per click", r1, r2, r3);
    CHECK(!strcmp(tip, "7200 RPM * 120 Hz"), "RPM tooltip: '%s'", tip);
    past_dblclick();

    /* J: BYPASS latches on, then off; DELTA on */
    m = ev_mark(); click_at(1171, 368); last = last_ev(m, 8); float b1 = last ? last->v : -1.f; tipstr(tip);
    tickfor(500, 1);
    m2 = ev_mark(); click_at(1171, 368); last = last_ev(m2, 8); float b2 = last ? last->v : -1.f;
    m3 = ev_mark(); click_at(1105, 368); last = last_ev(m3, 9); float d1 = last ? last->v : -1.f;
    CHECK(b1 == 1.0f && b2 == 0.0f && d1 == 1.0f, "BYPASS click -> %.0f, click again -> %.0f; DELTA click -> %.0f", b1, b2, d1);
    CHECK(!strcmp(tip, "BYPASS On"), "BYPASS tooltip: '%s'", tip);

    /* K: hide in the middle of a drag (SEEK): the Face must end the gesture itself */
    m = ev_mark();
    pin_pos(884, 368); wait_frames(2); pin_btn(1); wait_frames(2);
    for (int k = 1; k <= 5; k++) { pin_pos(884, 368 - 2 * k); wait_frames(1); }
    U32(48) = 0; tickfor(300, 1);
    last = last_ev(m, 5);
    CHECK(last && last->g == 3, "hidden mid-drag: SEEK gesture ended by the Face (last gesture %u)", last ? last->g : 0);
    pin_btn(0); U32(48) = 1; tickfor(500, 1); wait_frames(3);

    /* L: the release build's pointer: GetCursorPos + ScreenToClient in the Face, against the same
       two calls made here in a DPI-unaware thread context (the Face is DPI-unaware). The real
       cursor is only read, never moved; a few tries in case the user moves it meanwhile */
    U32(PIN + 32) = 0;
    int okpos = 0; long hx = 0, hy = 0; int fx = 0, fy = 0;
    for (int tries = 0; tries < 6 && !okpos; tries++) {
        wait_frames(2);
        HANDLE old = dpi_push_unaware(); POINT p; GetCursorPos(&p); ScreenToClient(g, &p); dpi_pop(old);
        fx = (int)U32(POUT + 4) - 100000; fy = (int)U32(POUT + 8) - 100000; hx = p.x; hy = p.y;
        okpos = labs(fx - hx) <= 1 && labs(fy - hy) <= 1 && (int)U32(POUT + 12) - 100000 == fx && (int)U32(POUT + 16) - 100000 == fy;
    }
    CHECK(okpos, "pointer from GetCursorPos + ScreenToClient: Face (%d,%d), harness (%ld,%ld) - the real cursor, client coordinates", fx, fy, hx, hy);
    /* the same with the pointer up and left of the client area, wherever the real cursor happens
       to be (the window moves, the cursor does not): the signed decode, MemI */
    {   POINT cp; GetCursorPos(&cp); RECT wr0; GetWindowRect(g, &wr0);
        SetWindowPos(g, NULL, cp.x + 300, cp.y + 200, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        tickfor(300, 1);
        int okneg = 0;
        for (int tries = 0; tries < 6 && !okneg; tries++) {
            wait_frames(2);
            HANDLE old = dpi_push_unaware(); POINT p; GetCursorPos(&p); ScreenToClient(g, &p); dpi_pop(old);
            fx = (int)U32(POUT + 4) - 100000; fy = (int)U32(POUT + 8) - 100000; hx = p.x; hy = p.y;
            okneg = fx < 0 && fy < 0 && labs(fx - hx) <= 1 && labs(fy - hy) <= 1;
        }
        CHECK(okneg, "pointer left of and above the window: Face (%d,%d), harness (%ld,%ld), both negative", fx, fy, hx, hy);
        SetWindowPos(g, NULL, wr0.left, wr0.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        tickfor(300, 1);
    }
    /* the user made the window bigger: DBPro stretches the panel, the pointer must be scaled back */
    {   RECT wr0; GetWindowRect(g, &wr0);
        SetWindowPos(g, NULL, 0, 0, wr0.right - wr0.left + 200, wr0.bottom - wr0.top + 100, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
        tickfor(600, 1);
        int okscale = 0; long ex = 0, ey = 0, cw = 0, ch = 0;
        for (int tries = 0; tries < 6 && !okscale; tries++) {
            wait_frames(2);
            HANDLE old = dpi_push_unaware(); POINT p; GetCursorPos(&p); ScreenToClient(g, &p); RECT cr; GetClientRect(g, &cr); dpi_pop(old);
            cw = cr.right; ch = cr.bottom;
            ex = cw ? p.x * PANEL_W / cw : 0; ey = ch ? p.y * PANEL_H / ch : 0;
            fx = (int)U32(POUT + 4) - 100000; fy = (int)U32(POUT + 8) - 100000;
            okscale = (cw != PANEL_W) && labs(fx - ex) <= 1 && labs(fy - ey) <= 1;
        }
        CHECK(okscale, "client resized to %ldx%ld: pointer scaled back to panel pixels, Face (%d,%d), expected (%ld,%ld)", cw, ch, fx, fy, ex, ey);
        SetWindowPos(g, NULL, 0, 0, wr0.right - wr0.left, wr0.bottom - wr0.top, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
        tickfor(600, 1);
    }
    U32(PIN + 32) = 1; pin_pos(600, 20); wait_frames(2);

    /* M: everything above, as the Spine sees it */
    tickfor(200, 1);
    int bad = -1, bal = spine_balance(all0, &bad);
    CHECK(bal > 0, "Spine view of all %d updates: every gesture 1..3, begins = ends = %d, nothing left open (bad pid %d)", g_nev - all0, bal, bad);
    int seqs = 1; for (int i = 0; i < 10; i++) { uint32_t s0 = seq_start[i]; for (int k = all0; k < g_nev; k++) if (g_ev[k].pid == i) { if (g_ev[k].seq != s0 + 1) seqs = 0; s0 = g_ev[k].seq; } }
    CHECK(seqs, "per-parameter sequence numbers continue from the block's and step by exactly 1");
    U32(PIN) = 0; U32(PIN + 32) = 0;
}

/* N: QUIT in the middle of a drag (TWIN): the Face ends the gesture itself before it exits */
static void mouse_quit_test(PROCESS_INFORMATION *pi) {
    int m = ev_mark();
    U32(PIN) = 1; U32(PIN + 32) = 1; pin_keys(0, 0); pin_btn(0);
    pin_pos(432, 368); wait_frames(3); pin_btn(1); wait_frames(2);
    for (int k = 1; k <= 5; k++) { pin_pos(432, 368 - 2 * k); wait_frames(1); }
    U32(20) = 1;
    WaitForSingleObject(pi->hProcess, 1500);
    scan_gui();
    Ev *last = last_ev(m, 2);
    CHECK(last && last->g == 3, "QUIT mid-drag: TWIN gesture ended by the Face (last gesture %u)", last ? last->g : 0);
}

int main(int argc, char **argv) {
    if (argc >= 2 && !strcmp(argv[1], "--sleeper")) { Sleep(600000); return 0; }  /* stand-in host process */
    if (argc < 3) { printf("usage: face_harness <rundir> float|embed|dpi150|frame|pid|hb|close|flash|mouse [snapshot.bin]\n"); return 2; }
    SetProcessDPIAware();
    timeBeginPeriod(1);
    pSetTDAC = (SetTDAC)GetProcAddress(GetModuleHandleA("user32.dll"), "SetThreadDpiAwarenessContext");
    g_dir = argv[1]; const char *scen = argv[2];
    const char *snap = argc > 3 ? argv[3] : NULL;
    char lp[MAX_PATH]; snprintf(lp, sizeof lp, "%s\\harness_%s.log", g_dir, scen); g_log = fopen(lp, "w");

    /* the Spine's mapping name: Local\CHIMERA_<host pid>_<module address hex>_<uid>; the pid
       scenario uses a stand-in host process and appends a suffix, as the Spine does on a clash */
    PROCESS_INFORMATION sp = {0};
    DWORD hostpid = GetCurrentProcessId();
    char nm[128];
    if (!strcmp(scen, "pid")) {
        char self[MAX_PATH], cmd[MAX_PATH + 32]; GetModuleFileNameA(NULL, self, MAX_PATH);
        snprintf(cmd, sizeof cmd, "\"%s\" --sleeper", self);
        STARTUPINFOA si0 = {sizeof si0};
        if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si0, &sp)) { LOG("sleeper spawn failed %lu\n", GetLastError()); return 1; }
        hostpid = sp.dwProcessId;
        snprintf(nm, sizeof nm, "Local\\CHIMERA_%lu_7ffa12340000_77_2", hostpid);
    } else snprintf(nm, sizeof nm, "Local\\CHIMERA_%lu_7ffa12340000_77", hostpid);
    HANDLE hm = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, SHM_SIZE, nm);
    shm = MapViewOfFile(hm, FILE_MAP_ALL_ACCESS, 0, 0, SHM_SIZE);
    if (!shm) { LOG("map failed\n"); return 1; }
    shm_init(snap, !strcmp(scen, "dpi150") ? 150 : 100);

    WNDCLASSA wc = {0}; wc.lpfnWndProc = wp; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "FaceHarnessHost";
    wc.hbrBackground = (HBRUSH)GetStockObject(GRAY_BRUSH); RegisterClassA(&wc);
    hostwnd = CreateWindowExA(0, "FaceHarnessHost", "face harness host", WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
                              40, 40, 600, 300, 0, 0, wc.hInstance, 0);
    if (!strcmp(scen, "embed")) { ShowWindow(hostwnd, SW_SHOWNOACTIVATE); U32(28) = 1; U32(32) = (uint32_t)(uintptr_t)hostwnd; }
    else U32(36) = (uint32_t)(uintptr_t)hostwnd;      /* floating owner (the Spine's OWNER_HWND) */
    if (!strcmp(scen, "frame")) ShowWindow(hostwnd, SW_SHOWNOACTIVATE);
    pump();

    PROCESS_INFORMATION pi = {0};
    if (!strcmp(scen, "flash")) {
        for (int mode = 0; mode < 2; mode++) {
            int seen = 0, changed = 0; double worst = 0;
            for (int r = 0; r < 4; r++) {
                shm_init(snap, 100); U32(36) = (uint32_t)(uintptr_t)hostwnd;
                RECT pr = {0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
                g_baseline = screen_mean(pr); g_flash = 0; g_flashdelta = 0;
                if (!spawn_face(nm, "flash", mode, &pi)) return 1;
                DWORD rt = wait_ready(&pi, 1);
                LOG("  %s spawn %d: READY after %lu ms; start-up window seen %d time(s), largest screen change %.1f / 255\n",
                    mode ? "SW_HIDE" : "Spine-style", r + 1, rt, g_flash, g_flashdelta);
                if (g_flash) seen++;
                if (g_flashdelta >= 4.0) changed++;
                if (g_flashdelta > worst) worst = g_flashdelta;
                if (mode == 1 && r == 0) {   /* the hidden start must not stop the Face from showing */
                    HWND g = show_face(&pi);
                    CHECK(IsWindow(g) && IsWindowVisible(g), "SW_HIDE start: the Face still shows on VISIBLE=1");
                    if (IsWindow(g)) window_checks(g, "SW_HIDE start", 1);
                    CHECK(hb_rate(1500) >= 50, "SW_HIDE start: frame rate while visible");
                }
                quit_face(&pi, 0);
                CloseHandle(pi.hProcess); CloseHandle(pi.hThread);
                tickfor(300, 1);
            }
            INFO("%s spawns: start-up window on screen in %d of 4, visible screen change (>= 4/255) in %d of 4, worst %.1f",
                 mode ? "STARTF_USESHOWWINDOW + SW_HIDE" : "Spine-style (zeroed STARTUPINFO)", seen, changed, worst);
            /* compile_face.ps1 sets the hidden start-up mode; the default flashes a black window */
            if (mode == 0) CHECK(seen == 0 && changed == 0, "Spine-style spawns: no start-up window on screen, no visible flash");
        }
        goto done_noface;
    }

    if (!spawn_face(nm, scen, 0, &pi)) return 1;
    LOG("scenario=%s spawn: \"%s\\CHIMERA_gui.exe\" %s\n", scen, g_dir, nm);
    { RECT pr = {0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)}; g_baseline = screen_mean(pr); }
    DWORD ready_ms = wait_ready(&pi, 1);
    CHECK(U32(24) == 1 && U32(40) != 0, "READY=%u after %lu ms, GUI_HWND=%08x", U32(24), ready_ms, U32(40));
    if (U32(24) == 0) { LOG("  last Face window title seen: '%s'\n", g_lasttitle); goto finish; }
    INFO("hidden start-up: DBPro's start-up window seen %d time(s), largest screen change %.1f / 255 (see the flash scenario)", g_flash, g_flashdelta);
    uint32_t hr = hb_rate(1000);
    CHECK(hr >= 20, "hidden-phase heartbeat %u /s", hr);

    HWND g = show_face(&pi);
    CHECK(IsWindow(g) && IsWindowVisible(g), "Face window visible after VISIBLE=1");
    CHECK(dialogs_now() == 0, "no DBPro error dialog after show");
    if (!IsWindow(g)) goto finish;
    window_checks(g, "shown", 1);
    if (!strcmp(scen, "embed")) {
        CHECK(GetParent(g) != hostwnd && !IsChild(hostwnd, g), "embed request ignored: not a child of the host window");
    } else {
        CHECK(GetWindow(g, GW_OWNER) == hostwnd, "owned by the host window (GW_OWNER %p, host %p)", (void *)GetWindow(g, GW_OWNER), (void *)hostwnd);
    }
    uint32_t fps = hb_rate(3000);
    CHECK(fps >= 50, "frame rate while visible: %u fps (heartbeat = one per frame; want >= 50)", fps);
    CHECK(dialogs_now() == 0, "no DBPro error dialog while running");
    int fromtemp = listmods(pi.hProcess, scen, !strcmp(scen, "float"));
    CHECK(fromtemp == 0, "no DBPro module loaded from a dbpdata folder (%d)", fromtemp);
    { char tmp[MAX_PATH]; snprintf(tmp, sizeof tmp, "%s\\tmp_%s_%lu", g_dir, scen, GetCurrentProcessId()); int nf = count_files(tmp);
      INFO("DBPro unpacked %d embedded files into the Face's own TEMP\\dbpdata (it always does; they are deleted at exit). What matters is the load path above", nf); }

    if (!strcmp(scen, "float")) {
        /* freeze the meters, let a few frames go by, then keep the SHM the frame was drawn from */
        g_anim = 0; tickfor(500, 1);
        char sp2[MAX_PATH]; snprintf(sp2, sizeof sp2, "%s\\shot_shm.bin", g_dir);
        FILE *f = fopen(sp2, "wb"); if (f) { fwrite((const void *)shm, 1, SHM_SIZE, f); fclose(f); }
        int w = 0, h = 0;
        shot_client(g, "shot_client", &w, &h);
        shot_screen(g, "shot_screen");
        CHECK(w == PANEL_W && h == PANEL_H, "screenshot is the full %dx%d panel (%dx%d)", PANEL_W, PANEL_H, w, h);
        g_anim = 1;
        /* no input, so no gesture; and the release build ignores the probe bytes */
        /* the Face is on the live desktop: a person's real mouse can reach it. Watch for that
           (cursor over the window, a physical button down) so it is reported, not blamed on the Face */
        int m0 = ev_mark(), user = 0;
        U32(PIN) = 1; U32(PIN + 32) = 1; U32(PIN + 4) = 100198; U32(PIN + 8) = 100153; U32(PIN + 12) = 1;
        for (int k = 0; k < 30; k++) {
            POINT cp; GetCursorPos(&cp); RECT wr; GetWindowRect(g, &wr);
            if (PtInRect(&wr, cp) || (GetAsyncKeyState(VK_LBUTTON) & 0x8000) || (GetAsyncKeyState(VK_RBUTTON) & 0x8000)) user = 1;
            tickfor(20, 1);
        }
        U32(PIN + 12) = 0; tickfor(200, 1); U32(PIN) = 0; U32(PIN + 32) = 0;
        if (g_nev != m0 && user)
            INFO("release build: %d GUI update(s) while a real pointer was over the window / a button was down - a person's input, not checked", g_nev - m0);
        else
            CHECK(g_nev == m0, "release build: no GUI parameter updates without input (%d updates)", g_nev - m0);
        CHECK(U32(POUT) == 0, "release build: the probe bytes are ignored (probe counter %u)", U32(POUT));
        /* Escape must not close the Face (DISABLE ESCAPEKEY): DBPro's window procedure turns a
           WM_KEYDOWN VK_ESCAPE into a quit when it is enabled */
        PostMessageA(g, WM_KEYDOWN, VK_ESCAPE, 0x00010001); PostMessageA(g, WM_KEYUP, VK_ESCAPE, 0xC0010001);
        tickfor(800, 1);
        CHECK(WaitForSingleObject(pi.hProcess, 0) == WAIT_TIMEOUT && hb_rate(500) >= 50, "Escape key does not close the Face");
        /* host automation: the knob follows */
        F32(56) = 90.0f; U32(120) += 1; F32(60) = -2.5f; U32(124) += 1;
        tickfor(700, 1);
        int w2, h2; shot_client(g, "shot_automation", &w2, &h2);
        /* hide, show */
        U32(48) = 0; tickfor(800, 1);
        CHECK(!IsWindowVisible(g), "hidden after VISIBLE=0");
        uint32_t hh = hb_rate(1000);
        CHECK(hh >= 20, "heartbeat while hidden again %u /s", hh);
        U32(48) = 1; tickfor(800, 1);
        CHECK(IsWindowVisible(g), "visible again after VISIBLE=1");
        window_checks(g, "reshown", 1);
    }
    if (!strcmp(scen, "frame")) {
        LOG("frame: minimise and restore the Face\n");
        ShowWindow(g, SW_MINIMIZE); tickfor(800, 1);
        CHECK(IsIconic(g), "Face minimised");
        ShowWindow(g, SW_RESTORE); tickfor(1200, 1);
        window_checks(g, "restored", 1);
        CHECK(hb_rate(1500) >= 50, "frame rate after restore");
        int w = 0, h = 0; shot_client(g, "shot_restored", &w, &h);
        LOG("frame: minimise and restore the owner (host) window\n");
        ShowWindow(hostwnd, SW_MINIMIZE); tickfor(800, 1);
        CHECK(!IsWindowVisible(g), "owner minimised: the owned Face is hidden with it (visible=%d)", IsWindowVisible(g));
        ShowWindow(hostwnd, SW_RESTORE); tickfor(1200, 1);
        CHECK(IsWindowVisible(g), "owner restored: the Face is back");
        window_checks(g, "owner restored", 1);
        CHECK(hb_rate(1500) >= 50, "frame rate after the owner's restore");
        /* what a user resize and a maximise do (DBPro's frame allows both) */
        LOG("frame: resize the Face by +200 x +100 (as a border drag would), then maximise and restore\n");
        RECT wr0; GetWindowRect(g, &wr0);
        SetWindowPos(g, NULL, 0, 0, wr0.right - wr0.left + 200, wr0.bottom - wr0.top + 100, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
        tickfor(1200, 1);
        { HANDLE old = dpi_push_unaware(); RECT cr; GetClientRect(g, &cr); dpi_pop(old);
          INFO("after a resize: client %ldx%ld (DBPro stretches the panel over it; the Face scales the pointer)", cr.right, cr.bottom); }
        int w2 = 0, h2 = 0; shot_client(g, "shot_resized", &w2, &h2);
        CHECK(hb_rate(1000) >= 50 && dialogs_now() == 0, "resized: still drawing at full rate, no error dialog");
        ShowWindow(g, SW_MAXIMIZE); tickfor(1200, 1);
        { HANDLE old = dpi_push_unaware(); RECT cr; GetClientRect(g, &cr); dpi_pop(old);
          INFO("maximised: client %ldx%ld, zoomed=%d", cr.right, cr.bottom, IsZoomed(g)); }
        CHECK(hb_rate(1000) >= 50 && dialogs_now() == 0, "maximised: still drawing at full rate, no error dialog");
        ShowWindow(g, SW_RESTORE); tickfor(1200, 1);
        SetWindowPos(g, NULL, wr0.left, wr0.top, wr0.right - wr0.left, wr0.bottom - wr0.top, SWP_NOZORDER | SWP_NOACTIVATE);
        tickfor(1200, 1);
        { HANDLE old = dpi_push_unaware(); RECT cr; GetClientRect(g, &cr); dpi_pop(old);
          CHECK(cr.right == PANEL_W && cr.bottom == PANEL_H, "restored and sized back: client %ldx%ld", cr.right, cr.bottom); }
        CHECK(dialogs_now() == 0, "no DBPro error dialog");
    }
    if (!strcmp(scen, "mouse")) {
        mouse_test(g);
        CHECK(dialogs_now() == 0 && WaitForSingleObject(pi.hProcess, 0) == WAIT_TIMEOUT, "Face alive, no error dialog after the mouse test");
        mouse_quit_test(&pi);
    }
    if (!strcmp(scen, "pid")) {
        LOG("pid: the stand-in host process %lu is killed; the plugin heartbeat keeps running\n", hostpid);
        TerminateProcess(sp.hProcess, 0); WaitForSingleObject(sp.hProcess, 2000);
        DWORD tw = GetTickCount();
        while (WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0 && GetTickCount() - tw < 8000) tickfor(10, 1);
        DWORD dt = GetTickCount() - tw;
        int gone = WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0;
        DWORD ec = 0; GetExitCodeProcess(pi.hProcess, &ec);
        CHECK(gone && dt <= 1500 && ec == 0, "Face closed %lu ms after the host process died (exit code %lu)", dt, ec);
        CHECK(U32(24) == 0, "READY back to 0 (%u)", U32(24));
        goto done;
    }
    if (!strcmp(scen, "hb")) {
        LOG("hb: the plugin heartbeat stops; the host process (this harness) lives\n");
        DWORD tw = GetTickCount();
        while (WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0 && GetTickCount() - tw < 40000) tickfor(100, 0);
        DWORD dt = GetTickCount() - tw;
        int gone = WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0;
        CHECK(gone && dt >= 15000 && dt <= 33000, "Face closed %lu ms after the heartbeat stopped (want ~30 s, never before 15 s)", dt);
        CHECK(U32(24) == 0, "READY back to 0 (%u)", U32(24));
        goto done;
    }
    if (!strcmp(scen, "close")) {
        LOG("close: WM_SYSCOMMAND SC_CLOSE to the Face window (what the caption's [X] sends)\n");
        DWORD tw = GetTickCount();
        PostMessageA(g, WM_SYSCOMMAND, SC_CLOSE, 0);
        while (WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0 && GetTickCount() - tw < 5000) tickfor(10, 1);
        DWORD dt = GetTickCount() - tw;
        int gone = WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0;
        DWORD ec = 0; GetExitCodeProcess(pi.hProcess, &ec);
        CHECK(gone && dt <= 1500 && ec == 0, "Face ended %lu ms after [X] (exit code %lu)", dt, ec);
        CHECK(dialogs_now() == 0, "no error dialog on close");
        /* DBPro turns WM_CLOSE into PostQuitMessage and jumps to the end of the program, so the
           Face's own ShutDown never runs on this path: READY stays 1 in the block. The OS unmaps
           the view and closes the handles at exit; the Spine sees the process end
           (WaitForSingleObject in gui_tick), reports closed() to the host and clears READY /
           GUI_HWND in face_stop. Reported, not failed. */
        INFO("READY after [X] = %u (cleared by the Spine's reap, not by the Face: DBPro ends at once)", U32(24));
        goto done;
    }

finish:
    quit_face(&pi, 1);
done:
    if (WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0) {
        LOG("Face still running - terminating\n"); TerminateProcess(pi.hProcess, 99); WaitForSingleObject(pi.hProcess, 2000);
    }
done_noface:
    if (sp.hProcess) { TerminateProcess(sp.hProcess, 0); CloseHandle(sp.hProcess); CloseHandle(sp.hThread); }
    timeEndPeriod(1);
    LOG("SUMMARY %s %s\n", scen, g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
