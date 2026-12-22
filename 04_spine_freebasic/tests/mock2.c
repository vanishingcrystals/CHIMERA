/* Stands in for the window in guihost.c. mock_mode.txt picks what it does:
 * click, idle, hang, exit, embedcheck or drag. Writes mock2_log.txt.
 * gcc -O2 -mwindows -o CHIMERA_gui.exe mock2.c */
#include <windows.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#define U32(o) (*(volatile uint32_t *)(base + (o)))
#define F32(o) (*(volatile float *)(base + (o)))
enum { PLUGIN_HB = 12, GUI_HB = 16, QUIT = 20, READY = 24, EMBED = 28, PARENT = 32, OWNER = 36,
       GUI_HWND = 40, DPI = 44, VISIBLE = 48, PVAL = 56, GVAL = 184, GSEQ = 248, GEST = 312 };
static unsigned char *base;
int main(int argc, char **argv)
{
    char mode[32] = "click";
    FILE *m = fopen("mock_mode.txt", "r"); if (m) { if (fscanf(m, "%31s", mode) != 1) strcpy(mode, "click"); fclose(m); }
    FILE *lg = fopen("mock2_log.txt", "a");
    HANDLE h = OpenFileMappingA(FILE_MAP_ALL_ACCESS, FALSE, argc > 1 ? argv[1] : "");
    if (!h) { fprintf(lg, "pid %lu: no mapping\n", GetCurrentProcessId()); fclose(lg); return 2; }
    base = MapViewOfFile(h, FILE_MAP_ALL_ACCESS, 0, 0, 8192);
    fprintf(lg, "pid %lu start mode %s mapping %s gseq8=%u\n", GetCurrentProcessId(), mode, argv[1], U32(GSEQ + 32)); fflush(lg);
    U32(READY) = 1;
    if (!strcmp(mode, "hang")) {
        for (int i = 0; i < 30; ++i) { U32(GUI_HB) += 1; Sleep(10); }
        Sleep(30000);
        return 0;
    }
    if (!strcmp(mode, "exit")) {
        for (int i = 0; i < 60; ++i) { U32(GUI_HB) += 1; Sleep(10); }
        U32(READY) = 0;
        fprintf(lg, "pid %lu exits on its own\n", GetCurrentProcessId()); fclose(lg);
        return 0;
    }
    if (!strcmp(mode, "embedcheck")) {
        int k = 0;
        while (!U32(QUIT) && !U32(VISIBLE) && k < 1000) { U32(GUI_HB) += 1; Sleep(10); ++k; }
        fprintf(lg, "pid %lu EMBEDCHECK visible=%u owner=%08x parent=%08x embed=%u dpi=%u\n", GetCurrentProcessId(),
                U32(VISIBLE), U32(OWNER), U32(PARENT), U32(EMBED), U32(DPI)); fflush(lg);
        while (!U32(QUIT)) { U32(GUI_HB) += 1; Sleep(10); }
        fprintf(lg, "pid %lu quit\n", GetCurrentProcessId()); fclose(lg);
        return 0;
    }
    if (!strcmp(mode, "idle")) { while (!U32(QUIT)) { U32(GUI_HB) += 1; Sleep(10); } fprintf(lg, "pid %lu idle, quit\n", GetCurrentProcessId()); fclose(lg); return 0; }
    if (!strcmp(mode, "drag")) {
        for (int g = 1; g <= 3; ++g) {
            for (int i = 0; i < 6; ++i) { U32(GUI_HB) += 1; Sleep(10); }
            F32(GVAL + 32) = 1.0f; U32(GEST + 32) = g; MemoryBarrier(); U32(GSEQ + 32) += 1;
        }
        DWORD t0 = GetTickCount();
        while (GetTickCount() - t0 < 1800) { U32(GUI_HB) += 1; Sleep(10); }
        fprintf(lg, "hb2s=%u\nbypass2s=%d\n", U32(PLUGIN_HB), (int)F32(PVAL + 32)); fflush(lg);
        while (!U32(QUIT)) { U32(GUI_HB) += 1; Sleep(10); }
        fclose(lg);
        return 0;
    }
    Sleep(200);
    float v = F32(PVAL + 4 * 8) >= 0.5f ? 0.0f : 1.0f;
    F32(GVAL + 32) = v; U32(GEST + 32) = 3; MemoryBarrier(); U32(GSEQ + 32) += 1;
    fprintf(lg, "pid %lu sent BYPASS=%g with gui seq %u\n", GetCurrentProcessId(), v, U32(GSEQ + 32)); fflush(lg);
    while (!U32(QUIT)) { U32(GUI_HB) += 1; Sleep(10); }
    fprintf(lg, "pid %lu quit\n", GetCurrentProcessId()); fclose(lg);
    return 0;
}
