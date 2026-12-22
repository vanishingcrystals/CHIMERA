/* The plugin with the real window, which stays hidden.
 *   e2e.exe <CHIMERA.clap>
 * gcc -O2 -I <clap/include> -o e2e.exe e2e.c */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <clap/clap.h>

static uint32_t g_timer_registered = 0;
static bool reg_timer(const clap_host_t *h, uint32_t ms, clap_id *id) { *id = 7; g_timer_registered = ms; return true; }
static bool unreg_timer(const clap_host_t *h, clap_id id) { return true; }
static const clap_host_timer_support_t h_timer = { reg_timer, unreg_timer };
static void h_log(const clap_host_t *h, clap_log_severity s, const char *m) { printf("  [plugin log %d] %s\n", s, m); }
static const clap_host_log_t h_logext = { h_log };
static const void *get_ext(const clap_host_t *h, const char *id) {
    if (!strcmp(id, CLAP_EXT_TIMER_SUPPORT)) return &h_timer;
    if (!strcmp(id, CLAP_EXT_LOG)) return &h_logext;
    return NULL;
}
static void req(const clap_host_t *h) {}
static clap_host_t host = { CLAP_VERSION_INIT, NULL, "e2e", "Vanishing Crystals tests", "", "1", get_ext, req, req, req };
static int fails;
#define CHECK(cond, ...) do { int ok_ = (cond); printf("%s  ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)

static int count_faces(const char *dir)
{
    int n = 0; PROCESSENTRY32 pe; pe.dwSize = sizeof pe; char img[MAX_PATH]; DWORD il;
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (Process32First(s, &pe)) do { if (!_stricmp(pe.szExeFile, "CHIMERA_gui.exe")) { HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID); il = MAX_PATH; if (ph && QueryFullProcessImageNameA(ph, 0, img, &il) && !_strnicmp(img, dir, strlen(dir))) n++; if (ph) CloseHandle(ph); } } while (Process32Next(s, &pe));
    CloseHandle(s); return n;
}

int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: e2e.exe <CHIMERA.clap>\n"); return 2; }
    char full[MAX_PATH], dir[MAX_PATH]; GetFullPathNameA(argv[1], MAX_PATH, full, NULL);
    strcpy(dir, full); char *slash = strrchr(dir, '\\'); if (slash) slash[1] = 0;
    HMODULE dll = LoadLibraryA(full);
    if (!dll) { printf("FAIL load %lu\n", GetLastError()); return 1; }
    const clap_plugin_entry_t *e = (const clap_plugin_entry_t *)GetProcAddress(dll, "clap_entry");
    if (!e->init(full)) { printf("FAIL entry init\n"); return 1; }
    const clap_plugin_factory_t *f = e->get_factory(CLAP_PLUGIN_FACTORY_ID);
    const clap_plugin_t *p = f->create_plugin(f, &host, f->get_plugin_descriptor(f, 0)->id);
    if (!p || !p->init(p)) { printf("FAIL create/init\n"); return 1; }
    const clap_plugin_gui_t *gui = p->get_extension(p, CLAP_EXT_GUI);
    const clap_plugin_timer_support_t *tim = p->get_extension(p, CLAP_EXT_TIMER_SUPPORT);
    const clap_plugin_params_t *par = p->get_extension(p, CLAP_EXT_PARAMS);
    printf("timer registered: %u ms\n", g_timer_registered);
    int sup = gui->is_api_supported(p, "win32", true);
    bool ok = gui->create(p, "win32", true);
    uint32_t w = 0, hh = 0; gui->get_size(p, &w, &hh);
    CHECK(sup && ok && w == 1255 && hh == 460, "is_api_supported %d, create %d, get_size %ux%u", sup, ok, w, hh);
    char nm[160]; snprintf(nm, sizeof nm, "Local\\CHIMERA_%lu_%llX_1", GetCurrentProcessId(), (unsigned long long)(uintptr_t)dll);
    HANDLE hm = OpenFileMappingA(FILE_MAP_ALL_ACCESS, FALSE, nm);
    volatile uint32_t *shm = hm ? (volatile uint32_t *)MapViewOfFile(hm, FILE_MAP_ALL_ACCESS, 0, 0, 8192) : NULL;
    if (!shm) { printf("FAIL cannot open the Spine's mapping %s\n", nm); return 1; }
    DWORD t0 = GetTickCount();
    while (GetTickCount() - t0 < 20000) {
        tim->on_timer(p, 7); Sleep(30);
        if (shm[24 / 4] == 1) break;
    }
    DWORD tready = GetTickCount() - t0;
    CHECK(shm[6] == 1 && shm[10] != 0, "READY=%u after %lu ms, GUI_HWND=%08x (Face %d running)", shm[6], tready, shm[10], count_faces(dir));
    CHECK(shm[0] == 0x524D4843u && shm[1] == 2 && shm[7] == 0 && shm[8] == 0 && shm[11] == 100,
          "magic=%08x abi=%u embed=%u parent=%08x dpi=%u", shm[0], shm[1], shm[7], shm[8], shm[11]);
    uint32_t hb0 = shm[4], ph0 = shm[3];
    for (int i = 0; i < 33; i++) { tim->on_timer(p, 7); Sleep(30); }
    CHECK(shm[4] - hb0 > 5 && shm[3] - ph0 > 20, "GUI heartbeat +%u, plugin heartbeat +%u in ~1 s (hidden); meter_seq %u", shm[4] - hb0, shm[3] - ph0, shm[376 / 4]);
    int mirror = 1; printf("PVAL: ");
    for (int i = 0; i < 10; i++) { float fv; memcpy(&fv, (const void *)(shm + 56 / 4 + i), 4); double gv; par->get_value(p, i, &gv); printf("%.2f ", fv); if (fv != (float)gv) mirror = 0; }
    printf("\n");
    CHECK(mirror, "PVAL mirrors get_value for all 10 parameters");
    CHECK(shm[48 / 4] == 0, "the Face stays hidden (VISIBLE 0): nothing appears on screen");
    UnmapViewOfFile((void *)shm); CloseHandle(hm);
    DWORD td = GetTickCount();
    gui->destroy(p);
    DWORD dt = GetTickCount() - td; Sleep(100);
    int left = count_faces(dir);
    CHECK(left == 0 && dt < 2000, "gui.destroy returned after %lu ms, Face processes left %d", dt, left);
    p->destroy(p);
    e->deinit();
    printf("\n%s (%d failed)\n", fails ? "E2E FAILED" : "E2E PASSED", fails);
    return fails ? 1 : 0;
}
