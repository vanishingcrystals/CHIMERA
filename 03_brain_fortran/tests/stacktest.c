/* Runs the Brain on a thread with a small stack.
 * gcc -O1 -o stacktest.exe stacktest.c
 * stacktest.exe <CHIMERA_dsp.dll> <stack KB> */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
typedef int  (*f_create)(void);
typedef int  (*f_activate)(int, double, int, int);
typedef void (*f_process)(int, const float*, const float*, float*, float*, int);
typedef void (*f_destroy)(int);
static f_create create; static f_activate activate; static f_process process; static f_destroy destroy;
static volatile int r_create = -99, r_activate = -99;
static float in[512], out_l[512], out_r[512];
static DWORD WINAPI th(LPVOID p) {
  (void)p;
  r_create = create();
  if (r_create < 0) return 1;
  r_activate = activate(r_create, 48000.0, 2, 512);
  if (r_activate >= 0) process(r_create, in, in, out_l, out_r, 512);
  destroy(r_create);
  return 0;
}
int main(int argc, char **argv) {
  if (argc < 3) { printf("usage: stacktest <dll> <stack KB>\n"); return 2; }
  HMODULE h = LoadLibraryA(argv[1]);
  if (!h) { printf("load fail %lu\n", GetLastError()); return 1; }
  create = (f_create)GetProcAddress(h, "chimera_create");
  activate = (f_activate)GetProcAddress(h, "chimera_activate");
  process = (f_process)GetProcAddress(h, "chimera_process_f32");
  destroy = (f_destroy)GetProcAddress(h, "chimera_destroy");
  for (int i = 0; i < 512; i++) in[i] = 0.5f * (float)((i * 7919) % 101 - 50) / 50.0f;
  SIZE_T st = (SIZE_T)atol(argv[2]) * 1024;
  HANDLE t = CreateThread(NULL, st, th, NULL, STACK_SIZE_PARAM_IS_A_RESERVATION, NULL);
  if (!t) { printf("CreateThread failed %lu\n", GetLastError()); return 1; }
  WaitForSingleObject(t, 20000);
  DWORD code = 0; GetExitCodeThread(t, &code);
  int ok = (code == 0 && r_create >= 0 && r_activate >= 0);
  printf("stack %s KB: create -> %d, activate -> %d, thread exit 0x%lx: %s\n",
         argv[2], r_create, r_activate, code, ok ? "PASS" : "FAIL");
  return ok ? 0 : 1;
}
