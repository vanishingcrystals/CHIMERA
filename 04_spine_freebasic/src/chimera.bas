'' CHIMERA CLAP plugin, FreeBASIC 1.10.1
'' Vanishing Crystals
''
'' Loads CHIMERA_dsp.dll from its own folder and runs CHIMERA_gui.exe as a separate process.
'' Build: see README.md
#include once "clap.bi"
#include once "crt/string.bi"
#include once "string.bi"
#ifdef __FB_WIN32__
#include once "windows.bi"
#else
#include once "file.bi"
#endif
#include once "shm_layout.bi"

'' ------------------------------------------------------------------------- Brain entry points
Type fnCreate      As Function Cdecl () As Long
Type fnId          As Sub Cdecl (ByVal id As Long)
Type fnActivate    As Function Cdecl (ByVal id As Long, ByVal fs As Double, ByVal nch As Long, ByVal maxfr As Long) As Long
Type fnIdInt       As Function Cdecl (ByVal id As Long) As Long
Type fnSetParam    As Sub Cdecl (ByVal id As Long, ByVal pid As Long, ByVal v As Double)
Type fnGetParam    As Function Cdecl (ByVal id As Long, ByVal pid As Long) As Double
Type fnParamInfo   As Function Cdecl (ByVal pid As Long) As Double
Type fnSetOffline  As Sub Cdecl (ByVal id As Long, ByVal offline As Long)
Type fnProcess     As Sub Cdecl (ByVal id As Long, ByVal inl As Single Ptr, ByVal inr As Single Ptr, ByVal outl As Single Ptr, ByVal outr As Single Ptr, ByVal n As Long)
Type fnTierbOpen   As Function Cdecl (ByVal id As Long, ByVal path As ZString Ptr) As Long
Type fnMeters      As Sub Cdecl (ByVal id As Long, ByVal v As Double Ptr)
Type fnQPush       As Function Cdecl (ByVal id As Long, ByVal pid As Long, ByVal kind As Long, ByVal v As Double) As Long
Type fnQPop        As Function Cdecl (ByVal id As Long, ByVal pid As Long Ptr, ByVal kind As Long Ptr, ByVal v As Double Ptr) As Long
Type fnPopBin      As Function Cdecl (ByVal id As Long, ByVal vin As Single Ptr, ByVal vout As Single Ptr, ByVal vgr As Single Ptr) As Long

Dim Shared As Any Ptr g_brain
Dim Shared As fnCreate     b_create
Dim Shared As fnId         b_destroy, b_deactivate, b_reset, b_idle, b_tierb_close
Dim Shared As fnActivate   b_activate
Dim Shared As fnIdInt      b_latency
Dim Shared As fnSetParam   b_set_param
Dim Shared As fnGetParam   b_get_param
Dim Shared As fnParamInfo  b_pdef, b_pmin, b_pmax
Dim Shared As fnSetOffline b_set_offline
Dim Shared As fnProcess    b_process
Dim Shared As fnTierbOpen  b_tierb_open
Dim Shared As fnMeters     b_meters
Dim Shared As fnQPush      b_qpush
Dim Shared As fnQPop       b_qpop
Dim Shared As fnPopBin     b_popbin
Dim Shared As String g_dir           '' folder of CHIMERA.clap, with a trailing separator
Dim Shared As ULong g_uid_counter
Dim Shared As Long g_init_count      '' clap_entry init/deinit pairs (entry.h: must be ref-counted)

#ifdef __FB_WIN32__
Const BRAIN_FILE = "CHIMERA_dsp.dll"
Const NGSPICE_FILE = "ngspice\libngspice-0.dll"
Const FACE_FILE = "CHIMERA_gui.exe"
Const PATHSEP = "\"
#else
Const BRAIN_FILE = "libchimera_dsp.so"
Const NGSPICE_FILE = "ngspice/libngspice.so"
Const PATHSEP = "/"
#endif

Const TB_OPEN_DELAY = 1.0            '' seconds after the first activate before Tier B is opened

Function file_present(ByRef path As String) As Boolean
#ifdef __FB_WIN32__
    Dim As DWORD a = GetFileAttributesA(StrPtr(path))
    Return (a <> INVALID_FILE_ATTRIBUTES) AndAlso ((a And FILE_ATTRIBUTE_DIRECTORY) = 0)
#else
    Return FileExists(path)
#endif
End Function

'' main thread, from the first create_plugin.  The handle is never freed (see en_deinit).
Function brain_load() As Boolean
    g_brain = DyLibLoad(g_dir & BRAIN_FILE)
    If g_brain = 0 Then Return False
    b_create      = DyLibSymbol(g_brain, "chimera_create")
    b_destroy     = DyLibSymbol(g_brain, "chimera_destroy")
    b_activate    = DyLibSymbol(g_brain, "chimera_activate")
    b_deactivate  = DyLibSymbol(g_brain, "chimera_deactivate")
    b_reset       = DyLibSymbol(g_brain, "chimera_reset")
    b_latency     = DyLibSymbol(g_brain, "chimera_get_latency")
    b_set_param   = DyLibSymbol(g_brain, "chimera_set_param")
    b_get_param   = DyLibSymbol(g_brain, "chimera_get_param")
    b_pdef        = DyLibSymbol(g_brain, "chimera_param_default")
    b_pmin        = DyLibSymbol(g_brain, "chimera_param_min")
    b_pmax        = DyLibSymbol(g_brain, "chimera_param_max")
    b_set_offline = DyLibSymbol(g_brain, "chimera_set_offline")
    b_process     = DyLibSymbol(g_brain, "chimera_process_f32")
    b_tierb_open  = DyLibSymbol(g_brain, "chimera_tierb_open")
    b_tierb_close = DyLibSymbol(g_brain, "chimera_tierb_close")
    b_idle        = DyLibSymbol(g_brain, "chimera_idle")
    b_meters      = DyLibSymbol(g_brain, "chimera_get_meters")
    b_qpush       = DyLibSymbol(g_brain, "chimera_queue_push")
    b_qpop        = DyLibSymbol(g_brain, "chimera_queue_pop")
    b_popbin      = DyLibSymbol(g_brain, "chimera_pop_meter_bin")
    If b_create = 0 OrElse b_destroy = 0 OrElse b_activate = 0 OrElse b_deactivate = 0 OrElse _
       b_reset = 0 OrElse b_latency = 0 OrElse b_set_param = 0 OrElse b_get_param = 0 OrElse _
       b_pdef = 0 OrElse b_pmin = 0 OrElse b_pmax = 0 OrElse b_set_offline = 0 OrElse _
       b_process = 0 OrElse b_tierb_open = 0 OrElse b_tierb_close = 0 OrElse b_idle = 0 OrElse _
       b_meters = 0 OrElse b_qpush = 0 OrElse b_qpop = 0 OrElse b_popbin = 0 Then
        '' an incomplete DLL never ran any code of ours: unloading it is safe
        DyLibFree(g_brain)
        g_brain = 0
        Return False
    End If
    Return True
End Function

'' ------------------------------------------------------------------------- parameters
Const NPARAM = 10
Enum
    P_INPUT = 0, P_CEILING, P_TWIN, P_INERTIA, P_MELT, P_SEEK, P_LINK, P_RPM, P_BYPASS, P_DELTA
End Enum
Dim Shared As ZString * 16 g_pname(0 To NPARAM - 1) = { "INPUT", "CEILING", "TWIN", "INERTIA", _
    "MELT", "SEEK", "LINK", "RPM", "BYPASS", "DELTA" }

Function param_flags(ByVal i As Long) As ULong
    Select Case i
    Case P_INPUT
        Return CLAP_PARAM_IS_AUTOMATABLE Or CLAP_PARAM_IS_MODULATABLE
    Case P_RPM
        Return CLAP_PARAM_IS_AUTOMATABLE Or CLAP_PARAM_IS_STEPPED Or CLAP_PARAM_IS_ENUM
    Case P_BYPASS
        Return CLAP_PARAM_IS_AUTOMATABLE Or CLAP_PARAM_IS_STEPPED Or CLAP_PARAM_IS_BYPASS
    Case P_DELTA
        Return CLAP_PARAM_IS_STEPPED          '' monitoring only: not automatable, not saved
    Case Else
        Return CLAP_PARAM_IS_AUTOMATABLE
    End Select
End Function

'' NaN test on the bits: fbc optimises `v <> v` away
Function is_nan(ByVal v As Double) As Boolean
    Dim As ULongInt b = *Cast(ULongInt Ptr, @v)
    Return ((b Shr 52) And &h7FFull) = &h7FFull AndAlso (b And &hFFFFFFFFFFFFFull) <> 0
End Function

'' A value from outside (host event, saved state, GUI, typed text) made safe: NaN becomes the
'' default, the value is clamped to the range and stepped parameters are rounded half up, the
'' same way the Brain rounds them (so get_value reports what the Brain really uses).
Function param_sane(ByVal i As Long, ByVal v As Double) As Double
    If is_nan(v) Then Return b_pdef(i)
    Dim As Double lo = b_pmin(i), hi = b_pmax(i)
    If v < lo Then v = lo
    If v > hi Then v = hi
    If i = P_RPM OrElse i = P_BYPASS OrElse i = P_DELTA Then v = Fix(v + 0.5)
    Return v
End Function

'' One decimal, always with a point.  Not Format(v, "0.0"): it takes the decimal symbol from the
'' user's Windows locale ("-1,5", which Val and hosts read back as -1, so a typed or round-tripped
'' CEILING lost its decimals), and it shows 0.05 .. 0.09 as "0.0" (a -0.09 dBTP ceiling read "0.0").
Function fmt1(ByVal v As Double) As String
    Dim As LongInt t = CLngInt(Fix(Abs(v) * 10.0 + 0.5))
    Dim As String s = Str(t \ 10) & "." & Str(t Mod 10)
    If v < 0 AndAlso t <> 0 Then s = "-" & s
    Return s
End Function

'' v must already be inside the parameter's range (pr_to_text clamps it first)
Function param_text(ByVal i As Long, ByVal v As Double) As String
    Dim As String dot = " " & Chr(&hC2, &hB7) & " "          '' U+00B7 in UTF-8
    Select Case i
    Case P_INPUT
        '' the dB figure is computed from the displayed percentage so text -> value -> text
        '' round-trips exactly (clap-validator param-conversions)
        Dim As Double vq = Val(fmt1(v))
        Dim As Double d = 18.0 * (vq / 100.0) ^ 1.35
        Return fmt1(v) & "%" & dot & "+" & fmt1(d) & " dB"
    Case P_CEILING
        Return fmt1(v) & " dBTP"
    Case P_INERTIA
        Dim As Double hz = Val(fmt1(v))
        If hz < 1.0 Then hz = 1.0
        Return fmt1(v) & " Hz" & dot & "~" & Str(CLng(6000.0 / hz)) & " ms"
    Case P_SEEK
        Return fmt1(v) & " ms"
    Case P_RPM
        Select Case CLng(v)
        Case 0: Return "1200 RPM" & dot & "20 Hz"
        Case 2: Return "7200 RPM" & dot & "120 Hz"
        Case Else: Return "3600 RPM" & dot & "60 Hz"
        End Select
    Case P_BYPASS, P_DELTA
        Return IIf(v >= 0.5, "On", "Off")
    Case Else
        Return fmt1(v) & "%"
    End Select
End Function

'' typed text must start like a number (digit, sign or point) and hold a digit: "banana" is not 0
Function looks_numeric(ByRef t As String) As Boolean
    If Len(t) = 0 Then Return False
    Dim As Long c = t[0]
    If (c < 48 OrElse c > 57) AndAlso c <> 45 AndAlso c <> 43 AndAlso c <> 46 Then Return False
    For k As Long = 0 To Len(t) - 1
        If t[k] >= 48 AndAlso t[k] <= 57 Then Return True
    Next
    Return False
End Function

'' ------------------------------------------------------------------------- the plugin instance
Const PEND_MAX = 256                  '' GUI events waiting for room in the Brain's queue

Type ChimeraPlugin
    plugin As clap_plugin_t
    host As Const clap_host_t Ptr
    h_params As Const clap_host_params_t Ptr
    h_latency As Const clap_host_latency_t Ptr
    h_timer As Const clap_host_timer_support_t Ptr
    h_state As Const clap_host_state_t Ptr
    h_gui As Const clap_host_gui_t Ptr
    h_log As Const clap_host_log_t Ptr
    timer_id As ULong
    has_timer As Boolean                   '' the host's clap.timer-support drives main_tick
    own_timer As Boolean                   '' else a private Win32 timer does
    in_tick As Boolean
    brain As Long
    mono As Boolean
    active As Boolean
    passthru As Boolean                    '' active at a rate the Brain does not model: audio passes unprocessed
    processing As Boolean
    is_wrapper As Boolean                  '' the host is clap-wrapper (CHIMERA.vst3), see wrapper_sync
    host_stale As Boolean                  '' a GUI edit reached the plugin but not the VST3 host
    sample_rate As Double
    latency As ULong                       '' last value reported to the host
    tb_state As Long                       '' Tier B: 0 not due yet, 1 due at tb_due, 2 done
    tb_due As Double
    pbase(0 To NPARAM - 1) As Double       '' base values (host / state / GUI): what get_value reports
    pmod(0 To NPARAM - 1) As Double        '' CLAP modulation offsets (audio only)
    blocks As ULong
    '' GUI events on their way to the Brain's queue (main thread only)
    pend_pid(0 To PEND_MAX - 1) As Long
    pend_kind(0 To PEND_MAX - 1) As Long
    pend_v(0 To PEND_MAX - 1) As Double
    pend_n As Long
    pend_dropped As Boolean
    '' GUI / shared memory
    gui_created As Boolean
    gui_floating As Boolean
    gui_embedded As Boolean                '' clap-wrapper VST3 only: native panel + floating Face
    gui_visible As Boolean                 '' the host has shown the editor
    uid As ULong
    shm As UByte Ptr
    shm_name As ZString * 96
    gui_seq_seen(0 To 15) As ULong
    gui_in_gesture(0 To 15) As Boolean     '' a GUI drag is open toward the host
    last_gui_beat As ULong
    beat_ms As ULong                       '' GetTickCount when the GUI heartbeat last moved
    spawn_ms As ULong                      '' GetTickCount at the last Face spawn
    gr_hold As Single
    gr_hold_age As Long
#ifdef __FB_WIN32__
    shm_handle As HANDLE
    gui_pi As PROCESS_INFORMATION
    gui_running As Boolean
    panel As HWND                          '' embedded panel (child of the host window)
    tick_wnd As HWND                       '' message-only window of the private timer
#endif
End Type

#define SELF Cast(ChimeraPlugin Ptr, plugin->plugin_data)

Declare Sub wrapper_sync(ByVal p As ChimeraPlugin Ptr)

Sub logmsg(ByVal p As ChimeraPlugin Ptr, ByVal sev As Long, ByRef msg As String)
    If p->h_log <> 0 AndAlso p->h_log->log_ <> 0 Then p->h_log->log_(p->host, sev, StrPtr(msg))
End Sub

'' GUI edits wait here when the Brain's queue is full
Sub ev_queue(ByVal p As ChimeraPlugin Ptr, ByVal pid As Long, ByVal kind As Long, ByVal v As Double)
    Dim As Long n = p->pend_n
    '' consecutive values of one drag collapse into the newest
    If kind = 2 AndAlso n > 0 AndAlso p->pend_kind(n - 1) = 2 AndAlso p->pend_pid(n - 1) = pid Then
        p->pend_v(n - 1) = v
        Exit Sub
    End If
    If n >= PEND_MAX Then
        If Not p->pend_dropped Then logmsg(p, CLAP_LOG_WARNING, "CHIMERA: the host is not taking GUI edits; some were dropped")
        p->pend_dropped = True
        Exit Sub
    End If
    p->pend_pid(n) = pid: p->pend_kind(n) = kind: p->pend_v(n) = v
    p->pend_n = n + 1
End Sub

'' hand pending events to the Brain in order; stops at the first refusal (queue full) and keeps
'' the rest for the next tick.  Returns True when something was handed over.
Function ev_drain(ByVal p As ChimeraPlugin Ptr) As Boolean
    Dim As Long k = 0
    While k < p->pend_n
        If b_qpush(p->brain, p->pend_pid(k), p->pend_kind(k), p->pend_v(k)) = 0 Then Exit While
        k += 1
    Wend
    If k = 0 Then Return False
    Dim As Long rest = p->pend_n - k
    For j As Long = 0 To rest - 1
        p->pend_pid(j) = p->pend_pid(j + k): p->pend_kind(j) = p->pend_kind(j + k): p->pend_v(j) = p->pend_v(j + k)
    Next
    p->pend_n = rest
    Return True
End Function

'' main thread: hand waiting events to the Brain and ask the host for a flush
Sub ev_send(ByVal p As ChimeraPlugin Ptr)
    Dim As Boolean moved = ev_drain(p)
    If (moved OrElse p->pend_n > 0) AndAlso p->h_params <> 0 AndAlso p->h_params->request_flush <> 0 Then
        p->h_params->request_flush(p->host)
    End If
End Sub

'' never leave the host inside a gesture (Face closed, killed or died mid-drag)
Sub end_open_gestures(ByVal p As ChimeraPlugin Ptr)
    For i As Long = 0 To NPARAM - 1
        If p->gui_in_gesture(i) Then
            ev_queue(p, i, 3, p->pbase(i)): p->gui_in_gesture(i) = False
        End If
    Next
End Sub

'' ------------------------------------------------------------------------- shared memory (Face)
#ifdef __FB_WIN32__
Const GUI_W = 1255                    '' the Face is 1x only (2x fails: DBPro Runtime Error 1507)
Const GUI_H = 460
Const FACE_START_MS = 15000           '' a first start can take several seconds
Const FACE_HANG_MS = 3000             '' a READY Face whose heartbeat stops this long is hung

Dim Shared As HINSTANCE g_hinst        '' this module (CHIMERA.clap)

Sub shm_write_params(ByVal p As ChimeraPlugin Ptr)
    For i As Long = 0 To NPARAM - 1
        Dim As Single v = CSng(p->pbase(i))      '' the base value, never base + modulation
        If shm_f32(p->shm, SHM_PARAM_VALUE + 4 * i) <> v Then
            shm_f32(p->shm, SHM_PARAM_VALUE + 4 * i) = v
            shm_u32(p->shm, SHM_PARAM_SEQ_PLUGIN + 4 * i) += 1
        End If
    Next
End Sub

'' a 32-bit HWND from the block: window handles are 32-bit significant and sign-extend
Function shm_hwnd(ByVal p As ChimeraPlugin Ptr, ByVal off As Long) As HWND
    Return Cast(HWND, Cast(LongInt, Cast(Long, shm_u32(p->shm, off))))
End Function

'' Create this instance's block.  The name carries the host PID, this module's load address
'' (two copies of CHIMERA.clap in one process have separate uid counters) and the instance uid.
Function shm_open(ByVal p As ChimeraPlugin Ptr) As Boolean
    Dim As String base_ = "Local\CHIMERA_" & Str(GetCurrentProcessId()) & "_" & _
                          Hex(Cast(UInteger, g_hinst)) & "_" & Str(p->uid)
    For attempt As Long = 0 To 7
        Dim As String nm = base_
        If attempt > 0 Then nm &= "_" & Str(attempt)
        Dim As HANDLE h = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, SHM_SIZE, StrPtr(nm))
        If h = NULL Then Return False
        If GetLastError() = ERROR_ALREADY_EXISTS Then
            CloseHandle(h)                        '' somebody else's block: never share or zero it
            Continue For
        End If
        Dim As UByte Ptr v = MapViewOfFile(h, FILE_MAP_ALL_ACCESS, 0, 0, SHM_SIZE)
        If v = NULL Then
            CloseHandle(h)
            Return False
        End If
        p->shm_handle = h
        p->shm = v
        p->shm_name = nm
        memset(p->shm, 0, SHM_SIZE)
        shm_u32(p->shm, SHM_MAGIC) = SHM_MAGIC_VALUE
        shm_u32(p->shm, SHM_ABI) = SHM_ABI_VERSION
        shm_u32(p->shm, SHM_UID) = p->uid
        shm_u32(p->shm, SHM_EMBED_MODE) = 0           '' the Face is never embedded (Error 502)
        shm_u32(p->shm, SHM_DPI) = 100                '' and always 1x
        For i As Long = 0 To 511
            shm_f32(p->shm, SHM_HIST_IN + 4 * i) = -150.0
            shm_f32(p->shm, SHM_HIST_OUT + 4 * i) = -150.0
        Next
        shm_write_params(p)
        '' a fresh block starts every sequence at 0: forget the previous editor session, or its
        '' last sequence numbers make the zeroed block look like a new edit (reopen -> value 0.0)
        For i As Long = 0 To 15
            p->gui_seq_seen(i) = 0
            p->gui_in_gesture(i) = False
        Next
        p->last_gui_beat = 0
        p->beat_ms = GetTickCount()
        p->gr_hold = 0: p->gr_hold_age = 0
        Return True
    Next
    Return False
End Function

Sub shm_close(ByVal p As ChimeraPlugin Ptr)
    If p->shm <> 0 Then UnmapViewOfFile(p->shm): p->shm = 0
    If p->shm_handle <> NULL Then CloseHandle(p->shm_handle): p->shm_handle = NULL
End Sub

'' Stop the Face process, if any.  grace_ms > 0 asks it to quit first; 0 terminates at once.
'' Always waits for the process to be gone, so a respawn never shares the block with it.
Sub face_stop(ByVal p As ChimeraPlugin Ptr, ByVal grace_ms As ULong)
    If p->gui_running Then
        Dim As HANDLE hp = p->gui_pi.hProcess
        If grace_ms > 0 AndAlso p->shm <> 0 Then
            shm_u32(p->shm, SHM_GUI_SHOULD_QUIT) = 1
            If WaitForSingleObject(hp, grace_ms) <> WAIT_OBJECT_0 Then
                TerminateProcess(hp, 0)
                WaitForSingleObject(hp, 2000)
            End If
        Else
            TerminateProcess(hp, 0)
            WaitForSingleObject(hp, 2000)
        End If
        CloseHandle(hp)
        p->gui_pi.hProcess = NULL
        p->gui_running = False
    End If
    If p->shm <> 0 Then
        shm_u32(p->shm, SHM_GUI_SHOULD_QUIT) = 0
        shm_u32(p->shm, SHM_GUI_READY) = 0
        shm_u32(p->shm, SHM_GUI_HWND) = 0
    End If
    end_open_gestures(p)
End Sub

'' Start a Face on this instance's block: CHIMERA_gui.exe <mapping name>, working directory =
'' plugin folder.  Any previous Face is terminated first: never two Faces on one mapping.
Function face_spawn(ByVal p As ChimeraPlugin Ptr) As Boolean
    If p->shm = 0 Then Return False
    face_stop(p, 0)
    Dim As String exe = g_dir & FACE_FILE
    If Not file_present(exe) Then Return False
    shm_u32(p->shm, SHM_GUI_SHOULD_QUIT) = 0
    shm_u32(p->shm, SHM_GUI_READY) = 0
    shm_u32(p->shm, SHM_GUI_HWND) = 0
    Dim As STARTUPINFOA si
    si.cb = SizeOf(si)
    Dim As ZString * 1200 cbuf = """" & exe & """ " & p->shm_name
    Dim As ZString * 1024 wdir = g_dir
    If CreateProcessA(NULL, @cbuf, NULL, NULL, FALSE, 0, NULL, @wdir, @si, @p->gui_pi) = 0 Then
        logmsg(p, CLAP_LOG_WARNING, "CHIMERA: CHIMERA_gui.exe could not be started")
        p->gui_running = False
        Return False
    End If
    CloseHandle(p->gui_pi.hThread): p->gui_pi.hThread = NULL
    p->gui_running = True
    p->spawn_ms = GetTickCount()
    p->beat_ms = p->spawn_ms
    p->last_gui_beat = shm_u32(p->shm, SHM_GUI_HEARTBEAT)
    Return True
End Function

'' Is the Face alive and answering?  Before READY it gets a start-up allowance (cold starts take
'' seconds); after READY its heartbeat must have moved within FACE_HANG_MS.
Function face_healthy(ByVal p As ChimeraPlugin Ptr) As Boolean
    If (Not p->gui_running) OrElse p->shm = 0 Then Return False
    If WaitForSingleObject(p->gui_pi.hProcess, 0) = WAIT_OBJECT_0 Then Return False
    Dim As ULong now_ = GetTickCount()
    Dim As ULong gb = shm_u32(p->shm, SHM_GUI_HEARTBEAT)
    If gb <> p->last_gui_beat Then p->last_gui_beat = gb: p->beat_ms = now_
    Dim As ULong age
    If shm_u32(p->shm, SHM_GUI_READY) = 0 Then
        age = now_ - p->spawn_ms
        Return age < FACE_START_MS
    End If
    age = now_ - p->beat_ms
    Return age < FACE_HANG_MS
End Function

'' bring a shown Face to the front (the host is in the foreground while it calls us)
Sub face_raise(ByVal p As ChimeraPlugin Ptr)
    If (Not p->gui_running) OrElse p->shm = 0 Then Exit Sub
    AllowSetForegroundWindow(GetProcessId(p->gui_pi.hProcess))
    If shm_u32(p->shm, SHM_GUI_READY) = 0 Then Exit Sub
    Dim As HWND w = shm_hwnd(p, SHM_GUI_HWND)
    If w = 0 OrElse IsWindow(w) = 0 Then Exit Sub
    If IsWindowVisible(w) = 0 Then Exit Sub        '' the Face shows itself on its next frame
    If IsIconic(w) <> 0 Then ShowWindow(w, SW_RESTORE)
    SetForegroundWindow(w)
End Sub

'' MAIN THREAD: show the floating Face, (re)starting it when it is gone or hung
Function face_show(ByVal p As ChimeraPlugin Ptr) As Boolean
    If p->shm = 0 Then Return False
    If Not face_healthy(p) Then
        If Not face_spawn(p) Then Return False
    End If
    shm_u32(p->shm, SHM_VISIBLE) = 1
    face_raise(p)
    Return True
End Function

'' main-thread timer work for the Face
Sub gui_tick(ByVal p As ChimeraPlugin Ptr)
    If p->shm = 0 Then Exit Sub
    shm_u32(p->shm, SHM_PLUGIN_HEARTBEAT) += 1
    '' GUI -> plugin: drags become host parameter events (begin / value / end)
    For i As Long = 0 To NPARAM - 1
        '' interlocked read: a full barrier, so gesture and value are read after the sequence
        Dim As ULong sq = CULng(InterlockedCompareExchange(Cast(LONG Ptr, p->shm + SHM_PARAM_SEQ_GUI + 4 * i), 0, 0))
        If sq <> p->gui_seq_seen(i) Then
            p->gui_seq_seen(i) = sq
            Dim As ULong g = shm_u32(p->shm, SHM_PARAM_GESTURE + 4 * i)
            Dim As Double v = shm_f32(p->shm, SHM_PARAM_GUI_VALUE + 4 * i)
            '' the Face always writes gesture 1..3; 0 means a zeroed or foreign block, not an edit
            If g < 1 OrElse g > 3 Then Continue For
            If is_nan(v) Then Continue For
            v = param_sane(i, v)
            '' The Face can move through begin -> active -> end faster than this 30 ms timer, so
            '' a state may be skipped. Keep the host's begin/end pairs balanced regardless.
            If g = 1 Then
                If p->gui_in_gesture(i) Then ev_queue(p, i, 3, v)   '' an end we never saw
                ev_queue(p, i, 1, v): p->gui_in_gesture(i) = True
            ElseIf Not p->gui_in_gesture(i) Then
                ev_queue(p, i, 1, v): p->gui_in_gesture(i) = True    '' a begin we never saw
            End If
            ev_queue(p, i, 2, v)
            If g = 3 Then ev_queue(p, i, 3, v): p->gui_in_gesture(i) = False
        End If
    Next
    '' the Face went away on its own (closed, crashed, its watchdog fired): reap it, close any
    '' open gesture and, for a floating editor the host shows, tell the host it was closed
    If p->gui_running AndAlso WaitForSingleObject(p->gui_pi.hProcess, 0) = WAIT_OBJECT_0 Then
        face_stop(p, 0)
        shm_u32(p->shm, SHM_VISIBLE) = 0
        If p->gui_floating AndAlso p->gui_visible Then
            p->gui_visible = False
            If p->h_gui <> 0 AndAlso p->h_gui->closed <> 0 Then p->h_gui->closed(p->host, False)
            '' a host may call gui.destroy from inside closed(): the block is gone then
            If p->shm = 0 Then Exit Sub
        End If
        If p->panel <> 0 Then InvalidateRect(p->panel, NULL, FALSE)
    End If
    ev_send(p)
    If p->shm = 0 Then Exit Sub
    If p->is_wrapper Then wrapper_sync(p)
    '' plugin -> GUI: values (host automation, state load)
    shm_write_params(p)
    '' meters: history bins (A2) and the GR bar
    Dim As Single vin, vout, vgr
    Dim As ULong w = shm_u32(p->shm, SHM_HIST_WRITE)
    While b_popbin(p->brain, @vin, @vout, @vgr) <> 0
        w = (w + 1) And 511
        shm_f32(p->shm, SHM_HIST_IN + 4 * w) = vin
        shm_f32(p->shm, SHM_HIST_OUT + 4 * w) = vout
        shm_f32(p->shm, SHM_HIST_GR + 4 * w) = vgr
    Wend
    shm_u32(p->shm, SHM_HIST_WRITE) = w
    Dim As Double m(0 To 7)
    b_meters(p->brain, @m(0))
    Dim As Single now_ = CSng(m(1))
    If now_ >= p->gr_hold Then
        p->gr_hold = now_: p->gr_hold_age = 0
    Else
        p->gr_hold_age += 1
        If p->gr_hold_age > 50 Then p->gr_hold = now_      '' ~1.5 s at the 30 ms timer
    End If
    shm_f32(p->shm, SHM_GR_NOW) = CSng(m(0))
    shm_f32(p->shm, SHM_GR_HOLD) = p->gr_hold
    shm_f32(p->shm, SHM_RELEASE_MS) = CSng(m(7))
    shm_u32(p->shm, SHM_METER_SEQ) += 1
    '' heartbeat bookkeeping for the watchdog (face_healthy, used by show and the panel)
    Dim As ULong gb = shm_u32(p->shm, SHM_GUI_HEARTBEAT)
    If gb <> p->last_gui_beat Then p->last_gui_beat = gb: p->beat_ms = GetTickCount()
End Sub

'' editor destroyed: the Face quits (1.5 s grace, then terminate), open gestures are closed.
'' tell_host = False from plugin destroy: no request_flush for an instance that is going away.
Sub gui_close(ByVal p As ChimeraPlugin Ptr, ByVal tell_host As Boolean)
    face_stop(p, 1500)
    end_open_gestures(p)
    If tell_host Then ev_send(p)
    shm_close(p)
End Sub
#endif

'' ngspice opens on the main thread, TB_OPEN_DELAY after the first activate, never during a scan
Sub tierb_tick(ByVal p As ChimeraPlugin Ptr)
    If p->tb_state <> 1 OrElse (Not p->active) Then Exit Sub
    If p->passthru Then Exit Sub                  '' a rate the Brain does not model
    If Timer() < p->tb_due Then Exit Sub
    p->tb_state = 2                               '' one attempt per instance
    Dim As String ng = Environ("CHIMERA_NGSPICE")
    If ng = "" Then ng = g_dir & NGSPICE_FILE
    If b_tierb_open(p->brain, StrPtr(ng)) = 0 Then
        logmsg(p, CLAP_LOG_INFO, "CHIMERA: circuit simulation (Tier B) unavailable, using the Tier A models")
    End If
End Sub

'' main thread, about every 30 ms: from the host timer, from the private timer when the host has
'' none, or (last resort) from on_main_thread
Sub main_tick(ByVal p As ChimeraPlugin Ptr)
    If p->in_tick Then Exit Sub
    p->in_tick = True
    tierb_tick(p)
    b_idle(p->brain)
#ifdef __FB_WIN32__
    If p->gui_created Then gui_tick(p)
#endif
    p->in_tick = False
End Sub

'' ------------------------------------------------------------------------- events
'' the only place that adds the modulation: the Brain gets base + mod, everything else sees base
Sub apply_param(ByVal p As ChimeraPlugin Ptr, ByVal id As Long)
    b_set_param(p->brain, id, p->pbase(id) + p->pmod(id))
End Sub

Sub handle_in_events(ByVal p As ChimeraPlugin Ptr, ByVal evs As Const clap_input_events_t Ptr)
    If evs = 0 Then Exit Sub
    Dim As ULong n = evs->size(evs)
    For k As ULong = 0 To n - 1
        If n = 0 Then Exit For
        Dim As Const clap_event_header_t Ptr h = evs->get_(evs, k)
        If h = 0 OrElse h->space_id <> CLAP_CORE_EVENT_SPACE_ID Then Continue For
        If h->type_ = CLAP_EVENT_PARAM_VALUE Then
            Dim As Const clap_event_param_value_t Ptr e = Cast(Const clap_event_param_value_t Ptr, h)
            If e->param_id < NPARAM Then
                p->pbase(e->param_id) = param_sane(e->param_id, e->value)
                apply_param(p, e->param_id)
            End If
        ElseIf h->type_ = CLAP_EVENT_PARAM_MOD Then
            Dim As Const clap_event_param_value_t Ptr e = Cast(Const clap_event_param_value_t Ptr, h)
            If e->param_id = P_INPUT Then           '' layout of param_mod == param_value
                Dim As Double amt = e->value
                If is_nan(amt) Then amt = 0
                p->pmod(P_INPUT) = amt
                apply_param(p, P_INPUT)
            End If
        End If
    Next
End Sub

'' GUI drags queued on the main thread -> host events + the Brain (audio thread or flush)
Sub drain_gui_queue(ByVal p As ChimeraPlugin Ptr, ByVal outev As Const clap_output_events_t Ptr)
    Dim As Long pid, kind
    Dim As Double v
    While b_qpop(p->brain, @pid, @kind, @v) <> 0
        If pid < 0 OrElse pid >= NPARAM Then Continue While
        If kind = 2 Then
            p->pbase(pid) = param_sane(pid, v)
            apply_param(p, pid)
            If outev = 0 OrElse (Not p->processing) Then p->host_stale = True
            If outev <> 0 Then
                Dim As clap_event_param_value_t e
                e.header.size = SizeOf(e): e.header.time = 0
                e.header.space_id = CLAP_CORE_EVENT_SPACE_ID: e.header.type_ = CLAP_EVENT_PARAM_VALUE
                e.header.flags = 0
                e.param_id = pid: e.cookie = 0: e.note_id = -1: e.port_index = -1
                e.channel = -1: e.key = -1: e.value = p->pbase(pid)
                outev->try_push(outev, @e.header)
            End If
        ElseIf outev <> 0 Then
            Dim As clap_event_param_gesture_t g
            g.header.size = SizeOf(g): g.header.time = 0
            g.header.space_id = CLAP_CORE_EVENT_SPACE_ID
            g.header.type_ = IIf(kind = 1, CLAP_EVENT_PARAM_GESTURE_BEGIN, CLAP_EVENT_PARAM_GESTURE_END)
            g.header.flags = 0: g.param_id = pid
            outev->try_push(outev, @g.header)
        End If
    Wend
End Sub

'' clap-wrapper only flushes while the plugin is active. While it is not, take the GUI edits here
'' and tell the host with rescan and mark_dirty.
Sub wrapper_sync(ByVal p As ChimeraPlugin Ptr)
    If Not p->active Then drain_gui_queue(p, 0)
    If Not p->host_stale Then Exit Sub
    For i As Long = 0 To NPARAM - 1
        If p->gui_in_gesture(i) Then Exit Sub
    Next
    p->host_stale = False
    If p->h_params <> 0 AndAlso p->h_params->rescan <> 0 Then p->h_params->rescan(p->host, 1)   '' CLAP_PARAM_RESCAN_VALUES
    If p->h_state <> 0 AndAlso p->h_state->mark_dirty <> 0 Then p->h_state->mark_dirty(p->host)
End Sub

'' ------------------------------------------------------------------------- extensions
Function ap_count Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal is_input As Boolean) As ULong
    Return 1
End Function
Function ap_get Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal index As ULong, ByVal is_input As Boolean, ByVal info As clap_audio_port_info_t Ptr) As Boolean
    If index <> 0 OrElse info = 0 Then Return False
    Dim p As ChimeraPlugin Ptr = SELF
    info->id = 0
    info->name = IIf(is_input, "Main In", "Main Out")
    info->flags = CLAP_AUDIO_PORT_IS_MAIN
    info->channel_count = IIf(p->mono, 1, 2)
    info->port_type = IIf(p->mono, @"mono", @"stereo")
    '' no in-place pairing declared (the Brain copies through its own buffers, so in-place is
    '' safe anyway)
    info->in_place_pair = CLAP_INVALID_ID
    Return True
End Function
Dim Shared As clap_plugin_audio_ports_t ext_audio_ports = (@ap_count, @ap_get)

Function apc_count Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
    Return 2
End Function
Function apc_get Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal index As ULong, ByVal cfg As clap_audio_ports_config_t Ptr) As Boolean
    If index > 1 OrElse cfg = 0 Then Return False
    Dim As ULong nch = IIf(index = 0, 2, 1)
    cfg->id = index
    cfg->name = IIf(index = 0, "Stereo", "Mono")
    cfg->input_port_count = 1: cfg->output_port_count = 1
    cfg->has_main_input = True: cfg->main_input_channel_count = nch
    cfg->main_input_port_type = IIf(index = 0, @"stereo", @"mono")
    cfg->has_main_output = True: cfg->main_output_channel_count = nch
    cfg->main_output_port_type = cfg->main_input_port_type
    Return True
End Function
Function apc_select Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal config_id As ULong) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If p->active OrElse config_id > 1 Then Return False
    p->mono = (config_id = 1)
    Return True
End Function
Dim Shared As clap_plugin_audio_ports_config_t ext_ports_config = (@apc_count, @apc_get, @apc_select)

Function pr_count Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
    Return NPARAM
End Function
Function pr_get_info Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal index As ULong, ByVal info As clap_param_info_t Ptr) As Boolean
    If index >= NPARAM OrElse info = 0 Then Return False
    memset(info, 0, SizeOf(clap_param_info_t))
    info->id = index
    info->flags = param_flags(index)
    info->cookie = 0
    info->name = g_pname(index)
    info->module_ = ""
    info->min_value = b_pmin(index)
    info->max_value = b_pmax(index)
    info->default_value = b_pdef(index)
    Return True
End Function
Function pr_get_value Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal param_id As ULong, ByVal out_value As Double Ptr) As Boolean
    If param_id >= NPARAM OrElse out_value = 0 Then Return False
    Dim p As ChimeraPlugin Ptr = SELF
    *out_value = p->pbase(param_id)           '' the base value: modulation is not reported back
    Return True
End Function
Function pr_to_text Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal param_id As ULong, ByVal value As Double, ByVal out_buf As ZString Ptr, ByVal cap As ULong) As Boolean
    If param_id >= NPARAM OrElse out_buf = 0 OrElse cap < 2 Then Return False
    Dim As String s = param_text(param_id, param_sane(param_id, value))
    Dim As Long n = Len(s)
    If n > CLng(cap) - 1 Then
        n = CLng(cap) - 1
        '' never cut a UTF-8 sequence in half (the middle dot is two bytes)
        While n > 0 AndAlso (s[n] And &hC0) = &h80
            n -= 1
        Wend
    End If
    If n > 0 Then memcpy(out_buf, StrPtr(s), n)
    out_buf[n] = 0
    Return True
End Function
Function pr_from_text Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal param_id As ULong, ByVal text As Const ZString Ptr, ByVal out_value As Double Ptr) As Boolean
    If param_id >= NPARAM OrElse text = 0 OrElse out_value = 0 Then Return False
    Dim As String t = LCase(Trim(*text))
    If Len(t) = 0 Then Return False
    Dim As Double v
    Select Case param_id
    Case P_RPM
        If InStr(t, "1200") Then
            v = 0
        ElseIf InStr(t, "7200") Then
            v = 2
        ElseIf InStr(t, "3600") Then
            v = 1
        ElseIf t = "0" OrElse t = "1" OrElse t = "2" Then
            v = Val(t)
        Else
            Return False
        End If
    Case P_BYPASS, P_DELTA
        Select Case t
        Case "on", "1", "true", "yes"
            v = 1.0
        Case "off", "0", "false", "no"
            v = 0.0
        Case Else
            Return False
        End Select
    Case Else
        If Not looks_numeric(t) Then Return False
        '' a decimal comma is what the user sees in many locales' other software: "-1,5" is -1.5
        For k As Long = 0 To Len(t) - 1
            If t[k] = 44 Then t[k] = 46
        Next
        v = Val(t)
    End Select
    If is_nan(v) Then Return False
    *out_value = param_sane(param_id, v)
    Return True
End Function
Sub pr_flush Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal in_ As Const clap_input_events_t Ptr, ByVal out_ As Const clap_output_events_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
    handle_in_events(p, in_)
    drain_gui_queue(p, out_)
End Sub
Dim Shared As clap_plugin_params_t ext_params = (@pr_count, @pr_get_info, @pr_get_value, @pr_to_text, @pr_from_text, @pr_flush)

'' state: "CHMR", version 2, count, then count x (id u32, value f64); DELTA is never saved.
'' The BASE values are saved: a modulated INPUT must not bake its modulation into the project.
Function st_save Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal stream As Const clap_ostream_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If stream = 0 Then Return False
    Dim As UByte buf(0 To 12 + 12 * NPARAM - 1)
    Dim As ULong Ptr u = Cast(ULong Ptr, @buf(0))
    u[0] = &h524D4843ul: u[1] = 2: u[2] = NPARAM - 1
    Dim As Long o = 12
    For i As Long = 0 To NPARAM - 1
        If i = P_DELTA Then Continue For
        *Cast(ULong Ptr, @buf(o)) = i
        *Cast(Double Ptr, @buf(o + 4)) = p->pbase(i)
        o += 12
    Next
    Dim As Long done = 0
    While done < o
        Dim As LongInt w = stream->write_(stream, @buf(done), o - done)
        If w <= 0 Then Return False
        done += w
    Wend
    Return True
End Function
Function st_load Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal stream As Const clap_istream_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If stream = 0 Then Return False
    Dim As UByte buf(0 To 4095)
    Dim As Long got = 0
    Do
        Dim As LongInt r = stream->read_(stream, @buf(got), 4096 - got)
        If r < 0 Then Return False
        If r = 0 Then Exit Do
        got += r
        If got >= 4096 Then Exit Do
    Loop
    If got < 12 Then Return False
    Dim As ULong Ptr u = Cast(ULong Ptr, @buf(0))
    If u[0] <> &h524D4843ul OrElse u[1] < 1 OrElse u[1] > 2 Then Return False
    Dim As ULong cnt = u[2]
    '' a truncated blob is refused whole: half a preset reported as success is a silently wrong mix
    If 12 + 12 * CLngInt(cnt) > got Then Return False
    For k As ULong = 0 To cnt - 1
        If cnt = 0 Then Exit For
        Dim As Long o = 12 + 12 * k
        If o + 12 > got Then Exit For
        Dim As ULong id = *Cast(ULong Ptr, @buf(o))
        Dim As Double v = *Cast(Double Ptr, @buf(o + 4))
        If id < NPARAM AndAlso id <> P_DELTA Then
            '' state version 1 stored INERTIA as 20..120 Hz; the Toshiba range is 30..90 Hz
            If u[1] = 1 AndAlso id = P_INERTIA Then
                If Not is_nan(v) Then v = 30.0 + (v - 20.0) * 0.6
            End If
            '' corrupt or foreign values: NaN -> default, everything clamped to the range
            p->pbase(id) = param_sane(id, v)
            apply_param(p, id)
        End If
    Next
    If p->h_params <> 0 AndAlso p->h_params->rescan <> 0 Then p->h_params->rescan(p->host, 1)   '' CLAP_PARAM_RESCAN_VALUES
    Return True
End Function
Dim Shared As clap_plugin_state_t ext_state = (@st_save, @st_load)

Function lat_get Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
    Dim p As ChimeraPlugin Ptr = SELF
    Return p->latency
End Function
Dim Shared As clap_plugin_latency_t ext_latency = (@lat_get)

Function tail_get Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
    Dim p As ChimeraPlugin Ptr = SELF
    If p->passthru Then Return 0                  '' a plain copy rings for nothing, at any rate
    '' release (up to 600 ms) and the liquid velvet (120 ms) ring past the input
    Return p->latency + CULng(0.72 * p->sample_rate)
End Function
Dim Shared As clap_plugin_tail_t ext_tail = (@tail_get)

Function rd_hard Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    Return False
End Function
Function rd_set Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal mode As Long) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    b_set_offline(p->brain, IIf(mode = CLAP_RENDER_OFFLINE, 1, 0))
    Return True
End Function
Dim Shared As clap_plugin_render_t ext_render = (@rd_hard, @rd_set)

Sub tm_on_timer Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal timer_id As ULong)
    Dim p As ChimeraPlugin Ptr = SELF
    If p->has_timer Then main_tick(p)
End Sub
Dim Shared As clap_plugin_timer_support_t ext_timer = (@tm_on_timer)

#ifdef __FB_WIN32__
'' Win32 windows: the VST3 panel, and a hidden window for the timer.
'' Colours need BGR(); RGB() is not a COLORREF.
Const PANEL_W = 420
Const PANEL_H = 120
Const PANEL_TIMER_ID = 1
Const TICK_TIMER_ID = 1
Const BTN_X0 = 206, BTN_Y0 = 28, BTN_X1 = 404, BTN_Y1 = 72

Dim Shared As Boolean g_panel_class, g_tick_class
Dim Shared As ZString * 64 g_panel_class_name, g_tick_class_name
Dim Shared As HFONT g_font_big, g_font_btn, g_font_small

Function host_is_vst3_wrapper(ByVal p As ChimeraPlugin Ptr) As Boolean
    '' clap-wrapper's IPlugView always creates an EMBEDDED editor; it identifies itself so
    If p = 0 OrElse p->host = 0 OrElse p->host->vendor = 0 Then Return False
    Return *p->host->vendor = "The CLAP Wrapper Team"
End Function

Sub panel_text(ByVal dc As HDC, ByVal x As Long, ByVal y As Long, ByVal f As HFONT, ByVal col As COLORREF, ByRef s As String)
    If f <> 0 Then SelectObject(dc, f)
    SetTextColor(dc, col)
    TextOutA(dc, x, y, StrPtr(s), Len(s))
End Sub

'' draws the panel into wdc (WM_PAINT, or WM_PRINTCLIENT when a host or a test captures it)
Sub panel_draw(ByVal hwnd As HWND, ByVal wdc As HDC, ByVal p As ChimeraPlugin Ptr)
    Dim As RECT rc
    GetClientRect(hwnd, @rc)
    '' double-buffered so the status refresh never flickers
    Dim As HDC dc = CreateCompatibleDC(wdc)
    Dim As HBITMAP bm = CreateCompatibleBitmap(wdc, rc.right, rc.bottom)
    Dim As HGDIOBJ oldbm = SelectObject(dc, bm)
    Dim As HGDIOBJ oldfont = SelectObject(dc, GetStockObject(DEFAULT_GUI_FONT))
    Dim As HBRUSH bg = CreateSolidBrush(BGR(20, 18, 24))
    FillRect(dc, @rc, bg)
    DeleteObject(bg)
    SetBkMode(dc, TRANSPARENT)

    panel_text(dc, 18, 10, g_font_big, BGR(238, 234, 244), "CHIMERA")
    panel_text(dc, 20, 52, g_font_small, BGR(158, 152, 170), "TRUE-PEAK BRICKWALL LIMITER")
    panel_text(dc, 20, 68, g_font_small, BGR(112, 106, 124), "Vanishing Crystals")

    '' the clickable area (the whole panel opens the window; this is where it says so)
    Dim As HBRUSH bf = CreateSolidBrush(BGR(58, 30, 26))
    Dim As HPEN pn = CreatePen(PS_SOLID, 2, BGR(236, 110, 64))
    Dim As HGDIOBJ oldb = SelectObject(dc, bf), oldp = SelectObject(dc, pn)
    RoundRect(dc, BTN_X0, BTN_Y0, BTN_X1, BTN_Y1, 12, 12)
    SelectObject(dc, oldb): SelectObject(dc, oldp)
    DeleteObject(bf): DeleteObject(pn)
    Dim As RECT br
    br.left = BTN_X0: br.top = BTN_Y0: br.right = BTN_X1: br.bottom = BTN_Y1
    If g_font_btn <> 0 Then SelectObject(dc, g_font_btn)
    SetTextColor(dc, BGR(250, 236, 226))
    DrawTextA(dc, "Open CHIMERA window", -1, @br, DT_CENTER Or DT_VCENTER Or DT_SINGLELINE)

    Dim As String status = "Click to open the CHIMERA window."
    If p <> 0 AndAlso p->shm <> 0 AndAlso CLng(p->gui_running) <> 0 Then
        If shm_u32(p->shm, SHM_GUI_READY) = 0 Then
            status = "The CHIMERA window is starting..."
        ElseIf shm_u32(p->shm, SHM_VISIBLE) = 1 Then
            status = "The CHIMERA window is open (click to bring it forward)."
        End If
    End If
    panel_text(dc, 20, 92, g_font_small, BGR(132, 126, 146), status)

    BitBlt(wdc, 0, 0, rc.right, rc.bottom, dc, 0, 0, SRCCOPY)
    SelectObject(dc, oldfont)
    SelectObject(dc, oldbm)
    DeleteObject(bm)
    DeleteDC(dc)
End Sub

Function panel_proc(ByVal hwnd As HWND, ByVal msg As UINT, ByVal wp As WPARAM, ByVal lp As LPARAM) As LRESULT
    Select Case msg
    Case WM_NCCREATE
        Dim As CREATESTRUCTA Ptr cs = Cast(CREATESTRUCTA Ptr, lp)
        If cs <> 0 Then SetWindowLongPtrA(hwnd, GWLP_USERDATA, Cast(LONG_PTR, cs->lpCreateParams))
    Case WM_ERASEBKGND
        Return 1
    Case WM_PAINT
        Dim As PAINTSTRUCT ps
        Dim As HDC wdc = BeginPaint(hwnd, @ps)
        If wdc <> 0 Then panel_draw(hwnd, wdc, Cast(ChimeraPlugin Ptr, GetWindowLongPtrA(hwnd, GWLP_USERDATA)))
        EndPaint(hwnd, @ps)
        Return 0
    Case WM_PRINTCLIENT
        If wp <> 0 Then panel_draw(hwnd, Cast(HDC, wp), Cast(ChimeraPlugin Ptr, GetWindowLongPtrA(hwnd, GWLP_USERDATA)))
        Return 0
    Case WM_TIMER
        InvalidateRect(hwnd, NULL, FALSE)
        Return 0
    Case WM_SETCURSOR
        If LoWord(lp) = HTCLIENT Then
            SetCursor(LoadCursor(NULL, IDC_HAND))
            Return 1
        End If
    Case WM_LBUTTONUP
        Dim As ChimeraPlugin Ptr p = Cast(ChimeraPlugin Ptr, GetWindowLongPtrA(hwnd, GWLP_USERDATA))
        If p <> 0 AndAlso p->panel = hwnd AndAlso CLng(p->gui_created) <> 0 Then face_show(p)
        InvalidateRect(hwnd, NULL, FALSE)
        Return 0
    Case WM_DESTROY
        KillTimer(hwnd, PANEL_TIMER_ID)
        Dim As ChimeraPlugin Ptr p = Cast(ChimeraPlugin Ptr, GetWindowLongPtrA(hwnd, GWLP_USERDATA))
        If p <> 0 AndAlso p->panel = hwnd Then
            '' the host destroyed its window under us.  clap-wrapper's removed() says nothing to
            '' the plugin and gui.destroy only comes when the host lets go of the view: the
            '' floating Face must not stay on screen for an editor that is gone
            p->panel = 0
            If p->shm <> 0 Then shm_u32(p->shm, SHM_VISIBLE) = 0
        End If
        SetWindowLongPtrA(hwnd, GWLP_USERDATA, 0)
        Return 0
    End Select
    Return DefWindowProcA(hwnd, msg, wp, lp)
End Function

Function tick_proc(ByVal hwnd As HWND, ByVal msg As UINT, ByVal wp As WPARAM, ByVal lp As LPARAM) As LRESULT
    Select Case msg
    Case WM_NCCREATE
        Dim As CREATESTRUCTA Ptr cs = Cast(CREATESTRUCTA Ptr, lp)
        If cs <> 0 Then SetWindowLongPtrA(hwnd, GWLP_USERDATA, Cast(LONG_PTR, cs->lpCreateParams))
    Case WM_TIMER
        Dim As ChimeraPlugin Ptr p = Cast(ChimeraPlugin Ptr, GetWindowLongPtrA(hwnd, GWLP_USERDATA))
        If p <> 0 AndAlso p->tick_wnd = hwnd Then
            If p->own_timer OrElse (Not p->active) Then main_tick(p)
        End If
        Return 0
    Case WM_DESTROY
        KillTimer(hwnd, TICK_TIMER_ID)
        SetWindowLongPtrA(hwnd, GWLP_USERDATA, 0)
        Return 0
    End Select
    Return DefWindowProcA(hwnd, msg, wp, lp)
End Function

Function class_register(ByRef nm As ZString, ByVal proc As WNDPROC, ByVal cur As HCURSOR) As Boolean
    Dim As WNDCLASSEXA wc
    wc.cbSize = SizeOf(WNDCLASSEXA)
    wc.style = 0
    wc.lpfnWndProc = proc
    wc.hInstance = g_hinst
    wc.hCursor = cur
    wc.lpszClassName = @nm
    Return RegisterClassExA(@wc) <> 0
End Function

Function panel_register() As Boolean
    If g_panel_class Then Return True
    If g_hinst = 0 Then Return False
    g_panel_class_name = "CHIMERA21_Panel_" & Hex(Cast(UInteger, g_hinst))
    If Not class_register(g_panel_class_name, @panel_proc, LoadCursor(NULL, IDC_HAND)) Then Return False
    g_font_big = CreateFontA(-32, 0, 0, 0, FW_BOLD, 0, 0, 0, ANSI_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, "Segoe UI")
    g_font_btn = CreateFontA(-14, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, ANSI_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, "Segoe UI")
    g_font_small = CreateFontA(-12, 0, 0, 0, FW_NORMAL, 0, 0, 0, ANSI_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, "Segoe UI")
    g_panel_class = True
    Return True
End Function

Function tick_register() As Boolean
    If g_tick_class Then Return True
    If g_hinst = 0 Then Return False
    g_tick_class_name = "CHIMERA21_Tick_" & Hex(Cast(UInteger, g_hinst))
    If Not class_register(g_tick_class_name, @tick_proc, NULL) Then Return False
    g_tick_class = True
    Return True
End Function

Sub classes_unregister()
    If g_panel_class Then
        UnregisterClassA(@g_panel_class_name, g_hinst)
        If g_font_big <> 0 Then DeleteObject(g_font_big)
        If g_font_btn <> 0 Then DeleteObject(g_font_btn)
        If g_font_small <> 0 Then DeleteObject(g_font_small)
        g_font_big = 0: g_font_btn = 0: g_font_small = 0
        g_panel_class = False
    End If
    If g_tick_class Then
        UnregisterClassA(@g_tick_class_name, g_hinst)
        g_tick_class = False
    End If
End Sub

Sub panel_destroy(ByVal p As ChimeraPlugin Ptr)
    If p->panel <> 0 Then
        Dim As HWND w = p->panel
        p->panel = 0
        '' the host may already have destroyed it along with its own window
        If IsWindow(w) <> 0 Then DestroyWindow(w)
    End If
End Sub

'' private 30 ms timer on the main thread, for hosts without clap.timer-support: the Face, the
'' GUI-edit path and the Tier B chunk pump must not depend on process() being called
Function tick_window_create(ByVal p As ChimeraPlugin Ptr) As Boolean
    If Not tick_register() Then Return False
    p->tick_wnd = CreateWindowExA(0, @g_tick_class_name, "", 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, g_hinst, p)
    If p->tick_wnd = 0 Then Return False
    If SetTimer(p->tick_wnd, TICK_TIMER_ID, 30, NULL) = 0 Then
        DestroyWindow(p->tick_wnd): p->tick_wnd = 0
        Return False
    End If
    Return True
End Function

Sub tick_window_destroy(ByVal p As ChimeraPlugin Ptr)
    If p->tick_wnd <> 0 Then
        Dim As HWND w = p->tick_wnd
        p->tick_wnd = 0
        If IsWindow(w) <> 0 Then DestroyWindow(w)
    End If
End Sub

'' The Face always floats. Embedded is offered to clap-wrapper only, with a small native panel.
Function api_ok(ByVal api As Const ZString Ptr, ByVal is_floating As Boolean) As Boolean
    If api = 0 Then Return is_floating                '' gui.h: may be null or blank for floating
    If (*api)[0] = 0 Then Return is_floating
    Return *api = "win32"
End Function

Function gu_supported Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal api As Const ZString Ptr, ByVal is_floating As Boolean) As Boolean
    If Not api_ok(api, is_floating) Then Return False
    If Not file_present(g_dir & FACE_FILE) Then Return False
    If is_floating Then Return True
    Return host_is_vst3_wrapper(SELF)
End Function
Function gu_preferred Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal api As Const ZString Ptr Ptr, ByVal is_floating As Boolean Ptr) As Boolean
    If api = 0 OrElse is_floating = 0 Then Return False
    *api = @"win32"
    *is_floating = Not host_is_vst3_wrapper(SELF)   '' architecture 4.2: floating first
    Return True
End Function
Function gu_create Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal api As Const ZString Ptr, ByVal is_floating As Boolean) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If p->gui_created Then Return False
    If Not gu_supported(plugin, api, is_floating) Then Return False
    p->gui_floating = is_floating
    p->gui_embedded = Not is_floating
    p->gui_visible = False
    If Not shm_open(p) Then Return False
    '' the Face starts now, hidden, so a cold start (seconds) overlaps the host's own set-up
    If Not face_spawn(p) Then
        shm_close(p)
        Return False
    End If
    p->gui_created = True
    Return True
End Function
Sub gu_destroy Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
    If Not p->gui_created Then Exit Sub
    gui_close(p, True)
    panel_destroy(p)
    p->gui_created = False
    p->gui_embedded = False
    p->gui_visible = False
End Sub
Function gu_set_scale Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal scale As Double) As Boolean
    '' accepted and ignored: the Face is 1x only.  A DPI-unaware DBPro window cannot open at 2x
    '' on a display narrower than 2510 physical px (Runtime Error 1507); Windows bitmap-stretches
    '' the 1x window instead.
    Return True
End Function
Function gu_get_size Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal w As ULong Ptr, ByVal h As ULong Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If w = 0 OrElse h = 0 Then Return False
    If p->gui_embedded Then
        *w = PANEL_W: *h = PANEL_H
    Else
        *w = GUI_W: *h = GUI_H
    End If
    Return True
End Function
Function gu_can_resize Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    Return False
End Function
Function gu_hints Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal hints As clap_gui_resize_hints_t Ptr) As Boolean
    Return False
End Function
Function gu_adjust Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal w As ULong Ptr, ByVal h As ULong Ptr) As Boolean
    Return gu_get_size(plugin, w, h)
End Function
Function gu_set_size Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal w As ULong, ByVal h As ULong) As Boolean
    Dim As ULong ww, hh
    gu_get_size(plugin, @ww, @hh)
    Return (w = ww AndAlso h = hh)
End Function
'' embedded (clap-wrapper) only: build the panel inside the host's window.  The Face is owned by
'' the host's top-level window; no parent HWND is ever written for it to SetParent into.
Function gu_set_parent Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal win As Const clap_window_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If (Not p->gui_created) OrElse (Not p->gui_embedded) OrElse p->shm = 0 OrElse win = 0 Then Return False
    Dim As HWND parent = Cast(HWND, win->handle)
    If parent = 0 OrElse IsWindow(parent) = 0 Then Return False
    If Not panel_register() Then Return False
    panel_destroy(p)
    Dim As HWND root = GetAncestor(parent, GA_ROOT)
    If root = 0 Then root = parent
    shm_u32(p->shm, SHM_OWNER_HWND) = CULng(CULngInt(root) And &hFFFFFFFFull)
    shm_u32(p->shm, SHM_EMBED_MODE) = 0
    shm_u32(p->shm, SHM_HOST_PARENT_HWND) = 0
    p->panel = CreateWindowExA(0, @g_panel_class_name, "CHIMERA", WS_CHILD Or WS_VISIBLE Or WS_CLIPSIBLINGS, _
                               0, 0, PANEL_W, PANEL_H, parent, NULL, g_hinst, p)
    If p->panel = 0 Then Return False
    SetTimer(p->panel, PANEL_TIMER_ID, 250, NULL)
    Return True
End Function
Function gu_set_transient Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal win As Const clap_window_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If p->gui_embedded OrElse p->shm = 0 OrElse win = 0 Then Return False
    shm_u32(p->shm, SHM_OWNER_HWND) = CULng(CULngInt(win->handle) And &hFFFFFFFFull)
    Return True
End Function
Sub gu_title Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal title As Const ZString Ptr)
End Sub
Function gu_show Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If (Not p->gui_created) OrElse p->shm = 0 Then Return False
    If p->gui_embedded Then
        '' the panel IS the embedded editor; the Face opens beside it.  If the Face cannot start
        '' the panel still stands, and a click on it tries again.
        If p->panel <> 0 AndAlso IsWindow(p->panel) <> 0 Then ShowWindow(p->panel, SW_SHOW)
        p->gui_visible = True
        face_show(p)
        If p->panel <> 0 Then InvalidateRect(p->panel, NULL, FALSE)
        Return True
    End If
    If Not face_show(p) Then Return False
    p->gui_visible = True
    Return True
End Function
Function gu_hide Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    If p->shm = 0 Then Return False
    shm_u32(p->shm, SHM_VISIBLE) = 0             '' the Face hides (and ends any drag itself)
    p->gui_visible = False
    If p->panel <> 0 AndAlso IsWindow(p->panel) <> 0 Then ShowWindow(p->panel, SW_HIDE)
    Return True
End Function
Dim Shared As clap_plugin_gui_t ext_gui = (@gu_supported, @gu_preferred, @gu_create, @gu_destroy, _
    @gu_set_scale, @gu_get_size, @gu_can_resize, @gu_hints, @gu_adjust, @gu_set_size, _
    @gu_set_parent, @gu_set_transient, @gu_title, @gu_show, @gu_hide)
#endif

'' ------------------------------------------------------------------------- plugin callbacks
Function pl_init Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    Dim h As Const clap_host_t Ptr = p->host
    If h->get_extension <> 0 Then
        p->h_params  = h->get_extension(h, @"clap.params")
        p->h_latency = h->get_extension(h, @"clap.latency")
        p->h_timer   = h->get_extension(h, @"clap.timer-support")
        p->h_state   = h->get_extension(h, @"clap.state")
        p->h_gui     = h->get_extension(h, @"clap.gui")
        p->h_log     = h->get_extension(h, @"clap.log")
    End If
    p->brain = b_create()
    If p->brain < 0 Then Return False
    For i As Long = 0 To NPARAM - 1
        p->pbase(i) = b_pdef(i): p->pmod(i) = 0
    Next
    p->has_timer = False
    If p->h_timer <> 0 AndAlso p->h_timer->register_timer <> 0 Then
        Dim As ULong tid = CLAP_INVALID_ID
        If p->h_timer->register_timer(h, 30, @tid) AndAlso tid <> CLAP_INVALID_ID Then
            p->timer_id = tid
            p->has_timer = True
        End If
    End If
#ifdef __FB_WIN32__
    p->is_wrapper = host_is_vst3_wrapper(p)
    If Not p->has_timer Then
        p->own_timer = tick_window_create(p)
    ElseIf p->is_wrapper Then
        '' clap-wrapper fires timers only while the VST3 component is active.  An editor opened on
        '' an inactive component would get no ticks and no plugin heartbeat (the Face then closes
        '' itself after 30 s), so the private timer stands in, for the inactive time only
        tick_window_create(p)
    End If
#endif
    '' Tier B is NOT opened here: see tierb_tick
    Return True
End Function

Sub pl_destroy Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
#ifdef __FB_WIN32__
    If p->gui_created Then
        gui_close(p, False)
        panel_destroy(p)
        p->gui_created = False
    End If
    tick_window_destroy(p)
    p->own_timer = False
#endif
    If p->has_timer AndAlso p->h_timer->unregister_timer <> 0 Then p->h_timer->unregister_timer(p->host, p->timer_id)
    p->has_timer = False
    If p->brain >= 0 Then
        b_tierb_close(p->brain)
        b_destroy(p->brain)
    End If
    Delete p
End Sub

Function pl_activate Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal sample_rate As Double, ByVal min_frames As ULong, ByVal max_frames As ULong) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    Dim As Long mf = max_frames
    If mf < 1 OrElse mf > 65536 Then mf = 4096
    '' NaN passes the Brain's range test (fs < 8000 .or. fs > 400000) and later faults in process
    If is_nan(sample_rate) OrElse b_activate(p->brain, sample_rate, IIf(p->mono, 1, 2), mf) < 0 Then
        '' rates the Brain does not support pass through with no latency
        If sample_rate >= 8000 AndAlso sample_rate <= 400000 Then Return False
        p->passthru = True
        logmsg(p, CLAP_LOG_WARNING, "CHIMERA: " & sample_rate & " Hz is outside 8 kHz .. 400 kHz - audio passes through unprocessed")
    Else
        p->passthru = False
    End If
    p->sample_rate = sample_rate
    p->active = True
    '' the latency comes from the Brain (it depends on the rate and on the Brain's stages); a
    '' changed figure is announced here, the one place latency.h allows it to change
    Dim As ULong lat = 0
    If Not p->passthru Then lat = CULng(b_latency(p->brain))
    If lat <> p->latency Then
        p->latency = lat
        If p->h_latency <> 0 AndAlso p->h_latency->changed <> 0 Then p->h_latency->changed(p->host)
    End If
    If p->tb_state = 0 AndAlso (Not p->passthru) Then
        p->tb_state = 1
        p->tb_due = Timer() + TB_OPEN_DELAY
    End If
    Return True
End Function
Sub pl_deactivate Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
    b_deactivate(p->brain)
    p->active = False
    p->passthru = False
End Sub
Function pl_start Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    Dim p As ChimeraPlugin Ptr = SELF
    p->processing = True
    Return True
End Function
Sub pl_stop Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
    p->processing = False
End Sub
Sub pl_reset Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
    b_reset(p->brain)
End Sub

Function pl_process Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal pr As Const clap_process_t Ptr) As Long
    Dim p As ChimeraPlugin Ptr = SELF
    If pr = 0 OrElse (Not p->active) Then Return CLAP_PROCESS_ERROR
    handle_in_events(p, pr->in_events)
    drain_gui_queue(p, pr->out_events)
    If pr->audio_inputs_count < 1 OrElse pr->audio_outputs_count < 1 Then Return CLAP_PROCESS_CONTINUE
    Dim As Const clap_audio_buffer_t Ptr ib = @pr->audio_inputs[0]
    Dim As clap_audio_buffer_t Ptr ob = @pr->audio_outputs[0]
    If ib->data32 = 0 OrElse ob->data32 = 0 Then Return CLAP_PROCESS_ERROR
    Dim As Single Ptr il = ib->data32[0], ol = ob->data32[0]
    Dim As Single Ptr ir = 0, orr = 0
    If ib->channel_count > 1 AndAlso ob->channel_count > 1 Then
        ir = ib->data32[1]: orr = ob->data32[1]
    End If
    b_process(p->brain, il, ir, ol, orr, pr->frames_count)
    ob->constant_mask = 0
    '' no timer at all (neither the host's nor a private one): ask for main-thread time now and
    '' then, so the Tier B chunk pump and the Face keep running
    p->blocks += 1
    If (Not p->has_timer) AndAlso (Not p->own_timer) AndAlso (p->blocks Mod 16) = 0 Then
        If p->host->request_callback <> 0 Then p->host->request_callback(p->host)
    End If
    Return CLAP_PROCESS_CONTINUE
End Function

Function pl_get_extension Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal id As Const ZString Ptr) As Const Any Ptr
    If id = 0 Then Return 0
    Select Case *id
    Case "clap.audio-ports":        Return @ext_audio_ports
    Case "clap.audio-ports-config": Return @ext_ports_config
    Case "clap.params":             Return @ext_params
    Case "clap.state":              Return @ext_state
    Case "clap.latency":            Return @ext_latency
    Case "clap.tail":               Return @ext_tail
    Case "clap.render":             Return @ext_render
    Case "clap.timer-support":      Return @ext_timer
#ifdef __FB_WIN32__
    Case "clap.gui":                Return @ext_gui
#endif
    End Select
    Return 0
End Function

Sub pl_on_main_thread Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    Dim p As ChimeraPlugin Ptr = SELF
    '' requested every 16 blocks only when no timer exists (see pl_process)
    If (Not p->has_timer) AndAlso (Not p->own_timer) Then main_tick(p)
End Sub

'' ------------------------------------------------------------------------- descriptor, factory, entry
Dim Shared As ZString Ptr g_features(0 To 5) = { @"audio-effect", @"limiter", @"mastering", _
    @"stereo", @"mono", 0 }
Dim Shared As clap_plugin_descriptor_t g_desc = ( (1, 2, 10), _
    @"com.vanishingcrystals.chimera", @"CHIMERA", @"Vanishing Crystals", @"", @"", @"", _
    @"2.1.0", @"True-peak brickwall limiter with circuit-simulated character", _
    Cast(Const ZString Const Ptr Ptr, @g_features(0)) )

Function fa_count Cdecl (ByVal factory As Const clap_plugin_factory_t Ptr) As ULong
    Return 1
End Function
Function fa_desc Cdecl (ByVal factory As Const clap_plugin_factory_t Ptr, ByVal index As ULong) As Const clap_plugin_descriptor_t Ptr
    If index = 0 Then Return @g_desc
    Return 0
End Function
Function fa_create Cdecl (ByVal factory As Const clap_plugin_factory_t Ptr, ByVal host As Const clap_host_t Ptr, ByVal plugin_id As Const ZString Ptr) As Const clap_plugin_t Ptr
    If plugin_id = 0 OrElse *plugin_id <> *g_desc.id Then Return 0
    If host = 0 OrElse host->clap_version.major < 1 Then Return 0
    If g_init_count <= 0 Then Return 0
    '' the Brain is loaded on the first instantiation, not at entry init, so a host's plugin
    '' SCAN never pays for mapping it (main thread, like init)
    If g_brain = 0 Then brain_load()
    If g_brain = 0 Then Return 0
    Dim p As ChimeraPlugin Ptr = New ChimeraPlugin
    p->host = host
    p->brain = -1
    p->timer_id = CLAP_INVALID_ID
    p->sample_rate = 48000.0
    g_uid_counter += 1
    p->uid = g_uid_counter
    p->plugin.desc = @g_desc
    p->plugin.plugin_data = p
    p->plugin.init = @pl_init
    p->plugin.destroy = @pl_destroy
    p->plugin.activate = @pl_activate
    p->plugin.deactivate = @pl_deactivate
    p->plugin.start_processing = @pl_start
    p->plugin.stop_processing = @pl_stop
    p->plugin.reset = @pl_reset
    p->plugin.process = @pl_process
    p->plugin.get_extension = @pl_get_extension
    p->plugin.on_main_thread = @pl_on_main_thread
    Return @p->plugin
End Function
Dim Shared As clap_plugin_factory_t g_factory = (@fa_count, @fa_desc, @fa_create)

#ifdef __FB_WIN32__
'' CLAP paths are UTF-8, the file calls take ANSI; use the 8.3 name for what ANSI cannot spell
Function ansi_path(ByRef u8 As String) As String
    Dim As Boolean plain = True
    For k As Long = 0 To Len(u8) - 1
        If u8[k] > 127 Then plain = False
    Next
    If plain Then Return u8
    Dim As WString * 2048 w, sh
    If MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, StrPtr(u8), -1, @w, 2048) = 0 Then Return u8
    Dim As ZString * 6144 a
    Dim As BOOL lossy = FALSE
    If WideCharToMultiByte(CP_ACP, WC_NO_BEST_FIT_CHARS, @w, -1, @a, 6144, NULL, @lossy) <> 0 AndAlso lossy = FALSE Then Return a
    If GetShortPathNameW(@w, @sh, 2048) = 0 Then Return u8
    lossy = FALSE
    If WideCharToMultiByte(CP_ACP, WC_NO_BEST_FIT_CHARS, @sh, -1, @a, 6144, NULL, @lossy) <> 0 AndAlso lossy = FALSE Then Return a
    Return u8
End Function
#endif

'' init / deinit come in matched pairs and may nest (two loaders in one process, e.g. FL's CLAP
'' host and the VST3 wrapper): only the first init and the last deinit do any work
Function en_init Cdecl (ByVal plugin_path As Const ZString Ptr) As Boolean
    If g_init_count > 0 Then
        g_init_count += 1
        Return True
    End If
    If plugin_path = 0 Then Return False
    Dim As String path = *plugin_path
#ifdef __FB_WIN32__
    path = ansi_path(path)
#endif
    Dim As Long k = InStrRev(path, Any "\/")
    g_dir = IIf(k > 0, Left(path, k), "." & PATHSEP)
    '' the plugin is not listed without its Brain; only the file is checked here (cheap scans)
    If Not file_present(g_dir & BRAIN_FILE) Then Return False
#ifdef __FB_WIN32__
    If g_hinst = 0 Then
        GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS Or GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, _
                           Cast(LPCSTR, @en_init), @g_hinst)
    End If
#endif
    g_init_count = 1
    Return True
End Function
Sub en_deinit Cdecl ()
    If g_init_count <= 0 Then Exit Sub
    g_init_count -= 1
    If g_init_count > 0 Then Exit Sub
#ifdef __FB_WIN32__
    classes_unregister()
#endif
    '' The Brain stays loaded: ngspice threads may still call into it.
End Sub
Function en_get_factory Cdecl (ByVal factory_id As Const ZString Ptr) As Const Any Ptr
    If factory_id <> 0 AndAlso *factory_id = "clap.plugin-factory" Then Return @g_factory
    Return 0
End Function

Extern clap_entry Alias "clap_entry" As clap_plugin_entry_t
Dim Shared clap_entry As clap_plugin_entry_t = ( (1, 2, 10), @en_init, @en_deinit, @en_get_factory )
