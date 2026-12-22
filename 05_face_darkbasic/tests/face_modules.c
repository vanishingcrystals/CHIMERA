/* Lists the DarkBASIC DLLs the window loads. All must come from its own folder.
     face_modules <folder with CHIMERA_gui.exe> [out.txt]
   gcc -O1 -Wall -o face_modules.exe face_modules.c -lpsapi */
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <ctype.h>

#define SHM_SIZE 8192
#define U32(o) (*(volatile uint32_t *)(shm + (o)))
static unsigned char *shm;

static void lower(char *d, const char *s) { while (*s) *d++ = (char)tolower((unsigned char)*s++); *d = 0; }

int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: face_modules <folder> [out.txt]\n"); return 2; }
    const char *dir = argv[1];
    char nm[128]; snprintf(nm, sizeof nm, "Local\\CHIMERA_%lu_7ffa12340000_5", GetCurrentProcessId());
    HANDLE hm = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, SHM_SIZE, nm);
    shm = MapViewOfFile(hm, FILE_MAP_ALL_ACCESS, 0, 0, SHM_SIZE);
    if (!shm) { printf("map failed\n"); return 1; }
    memset(shm, 0, SHM_SIZE);
    U32(0) = 0x524D4843u; U32(4) = 2; U32(8) = 5; U32(12) = 1; U32(44) = 100;
    /* TEMP/TMP of the child -> <dir>\tmp_modules */
    char tmp[MAX_PATH]; snprintf(tmp, sizeof tmp, "%s\\tmp_modules", dir); CreateDirectoryA(tmp, NULL);
    char *src = GetEnvironmentStringsA(), *p, env[32768], *o = env;
    for (p = src; *p; p += strlen(p) + 1) {
        if (!_strnicmp(p, "TEMP=", 5) || !_strnicmp(p, "TMP=", 4)) continue;
        size_t l = strlen(p) + 1; if (o + l + 2 * MAX_PATH + 16 > env + sizeof env) break;
        memcpy(o, p, l); o += l;
    }
    o += sprintf(o, "TEMP=%s", tmp) + 1; o += sprintf(o, "TMP=%s", tmp) + 1; *o = 0;
    FreeEnvironmentStringsA(src);
    char cmd[1024]; snprintf(cmd, sizeof cmd, "\"%s\\CHIMERA_gui.exe\" %s", dir, nm);
    printf("spawn: %s\n", cmd);
    STARTUPINFOA si = {sizeof si}; PROCESS_INFORMATION pi;
    DWORD t0 = GetTickCount();
    if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, 0, env, dir, &si, &pi)) { printf("CreateProcess failed %lu\n", GetLastError()); return 1; }
    while (U32(24) == 0 && GetTickCount() - t0 < 30000) {
        U32(12) += 1; Sleep(30);
        if (WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0) break;
    }
    int ready = U32(24) == 1;
    printf("READY=%d after %lu ms\n", ready, GetTickCount() - t0);
    if (ready) {   /* show it: images, sprites, drawing */
        U32(48) = 1;
        for (int k = 0; k < 66; k++) { U32(12) += 1; Sleep(30); }
    }
    int fromtemp = 0, outside = 0, n = 0;
    HMODULE mods[1024]; DWORD need = 0;
    char ldir[MAX_PATH]; GetFullPathNameA(dir, MAX_PATH, ldir, NULL); lower(ldir, ldir);
    char lshort[MAX_PATH] = ""; GetShortPathNameA(dir, lshort, MAX_PATH); lower(lshort, lshort);
    FILE *out = argc > 2 ? fopen(argv[2], "w") : NULL;
    if (EnumProcessModulesEx(pi.hProcess, mods, sizeof mods, &need, LIST_MODULES_32BIT)) {
        for (DWORD i = 0; i < need / sizeof(HMODULE); i++) {
            char path[MAX_PATH] = "", lp[MAX_PATH]; GetModuleFileNameExA(pi.hProcess, mods[i], path, MAX_PATH);
            lower(lp, path);
            if (!(strstr(lp, "dbpro") || strstr(lp, "\\conv") || strstr(lp, "dbpdata"))) continue;
            n++;
            char *sl = strrchr(path, '\\'); char folder[MAX_PATH] = ""; if (sl) { memcpy(folder, path, sl - path); folder[sl - path] = 0; }
            char lf[MAX_PATH]; lower(lf, folder);
            int here = !strcmp(lf, ldir) || !strcmp(lf, lshort);
            if (strstr(lp, "dbpdata")) fromtemp++;
            else if (!here) outside++;
            printf("  %-28s %s%s\n", sl ? sl + 1 : path, folder, strstr(lp, "dbpdata") ? "   <-- from dbpdata" : (here ? "" : "   <-- not the exe folder"));
            if (out) fprintf(out, "%s\t%s\n", sl ? sl + 1 : path, folder);
        }
    } else printf("EnumProcessModulesEx failed %lu\n", GetLastError());
    if (out) fclose(out);
    U32(20) = 1;
    DWORD tq = GetTickCount();
    while (GetTickCount() - tq < 4000) { U32(12) += 1; Sleep(30); if (WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0) break; }
    if (WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0) { printf("no exit on QUIT, terminating\n"); TerminateProcess(pi.hProcess, 99); WaitForSingleObject(pi.hProcess, 2000); }
    printf("%d DBPro modules: %d from dbpdata, %d from another folder\n", n, fromtemp, outside);
    int ok = ready && n > 0 && fromtemp == 0 && outside == 0;
    printf("RESULT %s every DBPro module loaded from the exe's folder\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
