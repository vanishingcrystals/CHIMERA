/* Stands in for the window in the shared memory test: quick drags, a click, meters, quit.
 * gcc -O2 -mwindows -o CHIMERA_gui.exe mock_face.c */
#include <windows.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>

#define U32(o) (*(volatile uint32_t *)(base + (o)))
#define F32(o) (*(volatile float *)(base + (o)))
enum { MAGIC = 0, ABI = 4, PLUGIN_HB = 12, GUI_HB = 16, QUIT = 20, READY = 24, GUI_HWND = 40,
       VISIBLE = 48, PVAL = 56, PSEQ = 120, GVAL = 184, GSEQ = 248, GEST = 312, METER_SEQ = 376,
       GR_NOW = 380, HIST_WRITE = 388, RELEASE_MS = 392 };

static unsigned char *base;
static FILE *lg;

static void gui_set(int pid, float v, uint32_t gesture)
{
    F32(GVAL + 4 * pid) = v;            /* value and gesture first ...          */
    U32(GEST + 4 * pid) = gesture;
    MemoryBarrier();
    U32(GSEQ + 4 * pid) += 1;           /* ... then publish (x86 TSO keeps order) */
}

static void beat_sleep(int ms)
{
    for (int t = 0; t < ms; t += 5) { U32(GUI_HB) += 1; Sleep(5); }
}

int main(int argc, char **argv)
{
    lg = fopen("mock_face_log.txt", "w");
    if (argc < 2) { fprintf(lg, "FAIL no mapping name\n"); return 2; }
    HANDLE h = OpenFileMappingA(FILE_MAP_ALL_ACCESS, FALSE, argv[1]);
    if (!h) { fprintf(lg, "FAIL OpenFileMappingA(%s) error %lu\n", argv[1], GetLastError()); return 2; }
    base = MapViewOfFile(h, FILE_MAP_ALL_ACCESS, 0, 0, 8192);
    if (!base) { fprintf(lg, "FAIL MapViewOfFile\n"); return 2; }
    fprintf(lg, "mapping %s magic %08x abi %u\n", argv[1], U32(MAGIC), U32(ABI));
    if (U32(MAGIC) != 0x524D4843u || U32(ABI) != 2) { fprintf(lg, "FAIL magic/abi\n"); return 2; }
    U32(GUI_HWND) = 0;                  /* a real Face writes its window handle here */
    U32(READY) = 1;
    fflush(lg);

    /* wait until the plugin's timer is running */
    uint32_t hb0 = U32(PLUGIN_HB);
    for (int k = 0; k < 400 && U32(PLUGIN_HB) == hb0; ++k) beat_sleep(5);
    fprintf(lg, "plugin heartbeat moving: %s\n", U32(PLUGIN_HB) != hb0 ? "yes" : "NO");
    fprintf(lg, "visible flag %u, INPUT value from plugin %.3f\n", U32(VISIBLE), F32(PVAL));

    /* 1. hurried drag of INPUT (param 0): 10 -> 60 in 5 ms steps */
    gui_set(0, 10.0f, 1);
    for (int v = 20; v <= 50; v += 10) { beat_sleep(5); gui_set(0, (float)v, 2); }
    beat_sleep(5);
    gui_set(0, 60.0f, 3);
    fprintf(lg, "sent drag INPUT 10..60 (begin, active x4, end within 25 ms)\n");
    beat_sleep(150);

    /* 2. BYPASS (param 8) click: a single update carrying gesture = end */
    gui_set(8, 1.0f, 3);
    fprintf(lg, "sent click BYPASS = 1 as one 'end' update\n");
    beat_sleep(150);

    /* 3. a second drag right after a first one ended, with the end skipped by speed */
    gui_set(4, 40.0f, 1); beat_sleep(5); gui_set(4, 45.0f, 3); gui_set(4, 50.0f, 1);
    beat_sleep(5); gui_set(4, 55.0f, 3);
    fprintf(lg, "sent two back-to-back MELT drags 40..45, 50..55 inside 10 ms\n");
    beat_sleep(150);

    /* 4. watch for host automation of SEEK (param 5) and for meters */
    uint32_t ms0 = U32(METER_SEQ), hw0 = U32(HIST_WRITE);
    float seek = 0; int seen = 0;
    for (int k = 0; k < 300 && !seen; ++k) {
        seek = F32(PVAL + 4 * 5);
        if (seek > 3.49f && seek < 3.51f) seen = 1;
        beat_sleep(5);
    }
    fprintf(lg, "host automation SEEK seen in SHM: %s (%.3f)\n", seen ? "yes" : "NO", seek);
    beat_sleep(300);                    /* a fixed window of ~10 timer ticks for the meters */
    fprintf(lg, "meter_seq advanced by %u, hist_write %u -> %u, GR now %.2f dB, release %.1f ms\n",
            U32(METER_SEQ) - ms0, hw0, U32(HIST_WRITE), F32(GR_NOW), F32(RELEASE_MS));
    {   /* keep a copy of the block for the Face preview renderer (05_face_darkbasic/tools) */
        FILE *sb = fopen("shm_snapshot.bin", "wb");
        if (sb) { fwrite((const void *)base, 1, 8192, sb); fclose(sb); }
    }
    fflush(lg);

    /* 5. idle until told to quit */
    int waited = 0;
    while (!U32(QUIT) && waited < 20000) { beat_sleep(10); waited += 10; }
    fprintf(lg, "quit flag %s after %d ms\n", U32(QUIT) ? "seen" : "NOT seen", waited);
    U32(READY) = 0;
    UnmapViewOfFile(base); CloseHandle(h);
    fclose(lg);
    return 0;
}
