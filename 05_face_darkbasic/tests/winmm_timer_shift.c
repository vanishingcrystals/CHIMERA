/* winmm.dll stand-in that makes TIMER() negative, as after 25 days without a restart. */
__declspec(dllimport) void *__stdcall LoadLibraryA(const char *);
__declspec(dllimport) void *__stdcall GetProcAddress(void *, const char *);
typedef unsigned long (__stdcall *tgt_t)(void);
static tgt_t real;
unsigned long __stdcall my_timeGetTime(void) {
    if (!real) real = (tgt_t)GetProcAddress(LoadLibraryA("winmm_real.dll"), "timeGetTime");
    return real() + 0x80000000UL;
}
int __stdcall DllMainCRTStartup(void *h, unsigned r, void *p) { return 1; }
