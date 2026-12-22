! CHIMERA brain -- operating-system layer (dynamic loading, waiting, clocks, file copies)
! Windows (x64): kernel32 via bind(C) (winmm is loaded at run time, only while Tier B is open).
! Linux: libc/libdl via bind(C).
module cx_platform
  use, intrinsic :: iso_c_binding
  implicit none
  private
  public :: os_dlopen, os_dlsym, os_dlclose, os_sleep_ms, os_copy_file, os_getenv, &
            os_file_size, os_mkdir, os_slot_dir, cstr, fstr
  public :: os_now_ms, os_event_new, os_event_set, os_event_wait, os_timer_hires, &
            os_pid, os_mutex_claim, os_mutex_release, os_module_loaded, os_pin_self, &
            os_trylock, os_unlock, os_fresh_copy
#ifdef _WIN32
  type, bind(C) :: file_attr_t                ! WIN32_FILE_ATTRIBUTE_DATA (36 bytes)
    integer(c_int32_t) :: attr, ct_lo, ct_hi, at_lo, at_hi, wt_lo, wt_hi, size_hi, size_lo
  end type
  interface
    function LoadLibraryExA(name, hfile, flags) bind(C, name='LoadLibraryExA')
      import :: c_ptr, c_char, c_int32_t
      character(kind=c_char), dimension(*), intent(in) :: name
      type(c_ptr), value :: hfile
      integer(c_int32_t), value :: flags
      type(c_ptr) :: LoadLibraryExA
    end function
    function GetProcAddress(h, name) bind(C, name='GetProcAddress')
      import :: c_ptr, c_funptr, c_char
      type(c_ptr), value :: h
      character(kind=c_char), dimension(*), intent(in) :: name
      type(c_funptr) :: GetProcAddress
    end function
    function FreeLibrary(h) bind(C, name='FreeLibrary')
      import :: c_ptr, c_int
      type(c_ptr), value :: h
      integer(c_int) :: FreeLibrary
    end function
    subroutine w32_sleep(ms) bind(C, name='Sleep')
      import :: c_int32_t
      integer(c_int32_t), value :: ms
    end subroutine
    function CopyFileA(src, dst, failexist) bind(C, name='CopyFileA')
      import :: c_char, c_int
      character(kind=c_char), dimension(*), intent(in) :: src, dst
      integer(c_int), value :: failexist
      integer(c_int) :: CopyFileA
    end function
    function MoveFileExA(src, dst, flags) bind(C, name='MoveFileExA')
      import :: c_char, c_int, c_int32_t
      character(kind=c_char), dimension(*), intent(in) :: src, dst
      integer(c_int32_t), value :: flags
      integer(c_int) :: MoveFileExA
    end function
    function DeleteFileA(path) bind(C, name='DeleteFileA')
      import :: c_char, c_int
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int) :: DeleteFileA
    end function
    function GetFileAttributesExA(path, level, info) bind(C, name='GetFileAttributesExA')
      import :: c_char, c_int, file_attr_t
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int), value :: level
      type(file_attr_t), intent(out) :: info
      integer(c_int) :: GetFileAttributesExA
    end function
    function CreateDirectoryA(path, sec) bind(C, name='CreateDirectoryA')
      import :: c_char, c_int, c_ptr
      character(kind=c_char), dimension(*), intent(in) :: path
      type(c_ptr), value :: sec
      integer(c_int) :: CreateDirectoryA
    end function
    function QueryPerformanceCounter(t) bind(C, name='QueryPerformanceCounter')
      import :: c_int64_t, c_int
      integer(c_int64_t), intent(out) :: t
      integer(c_int) :: QueryPerformanceCounter
    end function
    function QueryPerformanceFrequency(f) bind(C, name='QueryPerformanceFrequency')
      import :: c_int64_t, c_int
      integer(c_int64_t), intent(out) :: f
      integer(c_int) :: QueryPerformanceFrequency
    end function
    function CreateEventA(sec, manual, initial, name) bind(C, name='CreateEventA')
      import :: c_ptr, c_int
      type(c_ptr), value :: sec, name
      integer(c_int), value :: manual, initial
      type(c_ptr) :: CreateEventA
    end function
    function SetEvent(h) bind(C, name='SetEvent')
      import :: c_ptr, c_int
      type(c_ptr), value :: h
      integer(c_int) :: SetEvent
    end function
    function WaitForSingleObject(h, ms) bind(C, name='WaitForSingleObject')
      import :: c_ptr, c_int32_t
      type(c_ptr), value :: h
      integer(c_int32_t), value :: ms
      integer(c_int32_t) :: WaitForSingleObject
    end function
    function CreateMutexA(sec, owner, name) bind(C, name='CreateMutexA')
      import :: c_ptr, c_int, c_char
      type(c_ptr), value :: sec
      integer(c_int), value :: owner
      character(kind=c_char), dimension(*), intent(in) :: name
      type(c_ptr) :: CreateMutexA
    end function
    function CloseHandle(h) bind(C, name='CloseHandle')
      import :: c_ptr, c_int
      type(c_ptr), value :: h
      integer(c_int) :: CloseHandle
    end function
    function GetLastError() bind(C, name='GetLastError')
      import :: c_int32_t
      integer(c_int32_t) :: GetLastError
    end function
    function GetCurrentProcessId() bind(C, name='GetCurrentProcessId')
      import :: c_int32_t
      integer(c_int32_t) :: GetCurrentProcessId
    end function
    function GetModuleHandleA(name) bind(C, name='GetModuleHandleA')
      import :: c_ptr, c_char
      character(kind=c_char), dimension(*), intent(in) :: name
      type(c_ptr) :: GetModuleHandleA
    end function
    function GetModuleHandleExA(flags, addr, hmod) bind(C, name='GetModuleHandleExA')
      import :: c_ptr, c_funptr, c_int, c_int32_t
      integer(c_int32_t), value :: flags
      type(c_funptr), value :: addr                ! FROM_ADDRESS: any address inside the module
      type(c_ptr), intent(out) :: hmod
      integer(c_int) :: GetModuleHandleExA
    end function
    function TryAcquireSRWLockExclusive(lk) bind(C, name='TryAcquireSRWLockExclusive')
      import :: c_ptr, c_signed_char
      type(c_ptr), value :: lk
      integer(c_signed_char) :: TryAcquireSRWLockExclusive
    end function
    subroutine ReleaseSRWLockExclusive(lk) bind(C, name='ReleaseSRWLockExclusive')
      import :: c_ptr
      type(c_ptr), value :: lk
    end subroutine
  end interface
  abstract interface
    function tm_period_t(ms) bind(C)                ! winmm timeBeginPeriod / timeEndPeriod
      import :: c_int32_t
      integer(c_int32_t), value :: ms
      integer(c_int32_t) :: tm_period_t
    end function
  end interface
  integer(c_int32_t), parameter :: LOAD_LIBRARY_SEARCH_SYSTEM32 = int(z'800', c_int32_t)
  integer(c_int64_t), save :: qpf = 0
  integer, save :: hires_refs = 0
  procedure(tm_period_t), pointer, save :: tm_begin => null(), tm_end => null()
  logical, save :: winmm_tried = .false.
  logical, save :: pinned = .false.
  ! one slim reader/writer lock per Tier B slot (an SRWLOCK is one pointer, zero = unlocked)
  integer(c_intptr_t), target, save :: srw(0:15) = 0
#else
  interface
    function dlopen(name, mode) bind(C, name='dlopen')
      import :: c_ptr, c_char, c_int
      character(kind=c_char), dimension(*), intent(in) :: name
      integer(c_int), value :: mode
      type(c_ptr) :: dlopen
    end function
    function dlsym(h, name) bind(C, name='dlsym')
      import :: c_ptr, c_funptr, c_char
      type(c_ptr), value :: h
      character(kind=c_char), dimension(*), intent(in) :: name
      type(c_funptr) :: dlsym
    end function
    function dlclose(h) bind(C, name='dlclose')
      import :: c_ptr, c_int
      type(c_ptr), value :: h
      integer(c_int) :: dlclose
    end function
    function usleep(us) bind(C, name='usleep')
      import :: c_int, c_int32_t
      integer(c_int32_t), value :: us
      integer(c_int) :: usleep
    end function
    function c_mkdir(path, mode) bind(C, name='mkdir')
      import :: c_char, c_int
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int), value :: mode
      integer(c_int) :: c_mkdir
    end function
    function c_getpid() bind(C, name='getpid')
      import :: c_int
      integer(c_int) :: c_getpid
    end function
  end interface
  integer(c_int), parameter :: RTLD_NOW = 2, RTLD_LOCAL = 0
  logical, save :: lnx_lock(0:15) = .false.        ! Linux test builds: plain flag (not atomic)
#endif
contains
  function cstr(s) result(c)
    character(len=*), intent(in) :: s
    character(kind=c_char, len=len_trim(s)+1) :: c
    c = trim(s) // c_null_char
  end function cstr

  ! copy a NUL-terminated C string into a Fortran string
  function fstr(p, maxlen) result(s)
    type(c_ptr), intent(in) :: p
    integer, intent(in) :: maxlen
    character(len=maxlen) :: s
    character(kind=c_char), pointer :: a(:)
    integer :: i
    s = ' '
    if (.not. c_associated(p)) return
    call c_f_pointer(p, a, [maxlen])
    do i = 1, maxlen
      if (a(i) == c_null_char) exit
      s(i:i) = a(i)
    end do
  end function fstr

  function os_dlopen(path) result(h)
    character(len=*), intent(in) :: path
    type(c_ptr) :: h
#ifdef _WIN32
    ! LOAD_WITH_ALTERED_SEARCH_PATH (0x8): the library's own folder is searched for its
    ! dependencies, so each ngspice slot finds the runtime DLLs copied next to it
    h = LoadLibraryExA(cstr(path), c_null_ptr, 8_c_int32_t)
#else
    h = dlopen(cstr(path), ior(RTLD_NOW, RTLD_LOCAL))
#endif
  end function os_dlopen

  function os_dlsym(h, name) result(f)
    type(c_ptr), intent(in) :: h
    character(len=*), intent(in) :: name
    type(c_funptr) :: f
#ifdef _WIN32
    f = GetProcAddress(h, cstr(name))
#else
    f = dlsym(h, cstr(name))
#endif
  end function os_dlsym

  subroutine os_dlclose(h)
    type(c_ptr), intent(in) :: h
    integer(c_int) :: rc
    if (.not. c_associated(h)) return
#ifdef _WIN32
    rc = FreeLibrary(h)
#else
    rc = dlclose(h)
#endif
  end subroutine os_dlclose

  subroutine os_sleep_ms(ms)
    integer, intent(in) :: ms
#ifdef _WIN32
    call w32_sleep(int(ms, c_int32_t))
#else
    integer(c_int) :: rc
    rc = usleep(int(ms, c_int32_t) * 1000_c_int32_t)
#endif
  end subroutine os_sleep_ms

  ! monotonic wall clock in milliseconds (timeouts count real time, not loop iterations)
  real(c_double) function os_now_ms()
#ifdef _WIN32
    integer(c_int64_t) :: t
    integer(c_int) :: rc
    if (qpf == 0) rc = QueryPerformanceFrequency(qpf)
    rc = QueryPerformanceCounter(t)
    os_now_ms = real(t, c_double) * 1000.0_c_double / real(max(qpf, 1_c_int64_t), c_double)
#else
    integer(c_int64_t) :: t, r
    call system_clock(t, r)
    os_now_ms = real(t, c_double) * 1000.0_c_double / real(max(r, 1_c_int64_t), c_double)
#endif
  end function os_now_ms

  ! auto-reset event (one waiter); Linux has none and waits by sleeping
  function os_event_new() result(h)
    type(c_ptr) :: h
#ifdef _WIN32
    h = CreateEventA(c_null_ptr, 0_c_int, 0_c_int, c_null_ptr)
#else
    h = c_null_ptr
#endif
  end function os_event_new

  subroutine os_event_set(h)
    type(c_ptr), intent(in) :: h
#ifdef _WIN32
    integer(c_int) :: rc
    if (c_associated(h)) rc = SetEvent(h)
#endif
  end subroutine os_event_set

  ! wait until the event is set or ms elapse (the caller re-checks its own condition)
  subroutine os_event_wait(h, ms)
    type(c_ptr), intent(in) :: h
    integer, intent(in) :: ms
#ifdef _WIN32
    integer(c_int32_t) :: rc
    if (c_associated(h)) then
      rc = WaitForSingleObject(h, int(max(ms, 0), c_int32_t))
    else
      call w32_sleep(1_c_int32_t)
    end if
#else
    call os_sleep_ms(min(max(ms, 0), 1))
#endif
  end subroutine os_event_wait

  ! reference-counted 1 ms system timer resolution (main thread only); Windows' default 15.6 ms
  ! tick would otherwise stretch every timed wait of the Tier B lock-step
  subroutine os_timer_hires(on)
    logical, intent(in) :: on
#ifdef _WIN32
    type(c_ptr) :: h
    type(c_funptr) :: f
    integer(c_int32_t) :: rc
    if (.not. winmm_tried) then
      winmm_tried = .true.
      h = LoadLibraryExA(cstr('winmm.dll'), c_null_ptr, LOAD_LIBRARY_SEARCH_SYSTEM32)
      if (c_associated(h)) then                  ! kept loaded: it is a system DLL
        f = GetProcAddress(h, cstr('timeBeginPeriod'))
        if (c_associated(f)) call c_f_procpointer(f, tm_begin)
        f = GetProcAddress(h, cstr('timeEndPeriod'))
        if (c_associated(f)) call c_f_procpointer(f, tm_end)
        if (.not. (associated(tm_begin) .and. associated(tm_end))) then
          tm_begin => null(); tm_end => null()
        end if
      end if
    end if
    if (.not. associated(tm_begin)) return
    if (on) then
      hires_refs = hires_refs + 1
      if (hires_refs == 1) rc = tm_begin(1_c_int32_t)
    else if (hires_refs > 0) then
      hires_refs = hires_refs - 1
      if (hires_refs == 0) rc = tm_end(1_c_int32_t)
    end if
#else
    if (on) return
#endif
  end subroutine os_timer_hires

  integer function os_pid()
#ifdef _WIN32
    os_pid = int(GetCurrentProcessId())
#else
    os_pid = int(c_getpid())
#endif
  end function os_pid

  ! claim a process-wide name: returns a handle, or NULL if another module of this process holds it
  function os_mutex_claim(name) result(h)
    character(len=*), intent(in) :: name
    type(c_ptr) :: h
#ifdef _WIN32
    integer(c_int32_t) :: err
    integer(c_int) :: rc
    h = CreateMutexA(c_null_ptr, 0_c_int, cstr(name))
    err = GetLastError()
    if (c_associated(h) .and. err == 183_c_int32_t) then      ! ERROR_ALREADY_EXISTS
      rc = CloseHandle(h)
      h = c_null_ptr
    end if
#else
    ! Linux test builds: one module per process assumed, any non-NULL token will do
    h = transfer(int(len(name) + 1, c_intptr_t), h)
#endif
  end function os_mutex_claim

  subroutine os_mutex_release(h)
    type(c_ptr), intent(inout) :: h
#ifdef _WIN32
    integer(c_int) :: rc
    if (c_associated(h)) rc = CloseHandle(h)
#endif
    h = c_null_ptr
  end subroutine os_mutex_release

  ! is a library of this path already mapped into the process (by anybody)?
  logical function os_module_loaded(path)
    character(len=*), intent(in) :: path
#ifdef _WIN32
    os_module_loaded = c_associated(GetModuleHandleA(cstr(path)))
#else
    os_module_loaded = (len(path) < 0)
#endif
  end function os_module_loaded

  ! keep this DLL mapped until the process ends: foreign threads (ngspice) hold pointers into it
  subroutine os_pin_self(any_proc)
    type(c_funptr), intent(in) :: any_proc
#ifdef _WIN32
    type(c_ptr) :: hm
    integer(c_int) :: rc
    if (pinned) return
    ! GET_MODULE_HANDLE_EX_FLAG_PIN (1) | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS (4)
    rc = GetModuleHandleExA(5_c_int32_t, any_proc, hm)
    pinned = (rc /= 0)
#else
    if (.not. c_associated(any_proc)) return
#endif
  end subroutine os_pin_self

  ! non-blocking try-lock / unlock of slot k (0..15)
  logical function os_trylock(k)
    integer, intent(in) :: k
#ifdef _WIN32
    os_trylock = TryAcquireSRWLockExclusive(c_loc(srw(k))) /= 0
#else
    os_trylock = .not. lnx_lock(k)
    if (os_trylock) lnx_lock(k) = .true.
#endif
  end function os_trylock

  subroutine os_unlock(k)
    integer, intent(in) :: k
#ifdef _WIN32
    call ReleaseSRWLockExclusive(c_loc(srw(k)))
#else
    lnx_lock(k) = .false.
#endif
  end subroutine os_unlock

  function os_getenv(name) result(v)
    character(len=*), intent(in) :: name
    character(len=512) :: v
    integer :: n, st
    call get_environment_variable(name, v, n, st)
    if (st /= 0) v = ' '
  end function os_getenv

  integer(c_int64_t) function os_file_size(path)
    character(len=*), intent(in) :: path
    logical :: ex
    integer :: sz
    inquire(file=trim(path), exist=ex, size=sz)
    if (ex) then
      os_file_size = int(sz, c_int64_t)
    else
      os_file_size = -1_c_int64_t
    end if
  end function os_file_size

  subroutine os_mkdir(path)
    character(len=*), intent(in) :: path
    integer(c_int) :: rc
#ifdef _WIN32
    rc = CreateDirectoryA(cstr(path), c_null_ptr)
#else
    rc = c_mkdir(cstr(path), int(o'755', c_int))
#endif
  end subroutine os_mkdir

  ! byte copy with Fortran stream I/O (portable; used once per ngspice slot)
  logical function os_copy_file(src, dst)
    character(len=*), intent(in) :: src, dst
#ifdef _WIN32
    os_copy_file = CopyFileA(cstr(src), cstr(dst), 0_c_int) /= 0
#else
    integer :: u1, u2, sz, ios
    character(len=:), allocatable :: buf
    os_copy_file = .false.
    inquire(file=trim(src), size=sz)
    if (sz <= 0) return
    allocate(character(len=sz) :: buf, stat=ios)
    if (ios /= 0) return
    open(newunit=u1, file=trim(src), access='stream', form='unformatted', status='old', &
         action='read', iostat=ios)
    if (ios /= 0) return
    read(u1, iostat=ios) buf
    close(u1)
    if (ios /= 0) return
    open(newunit=u2, file=trim(dst), access='stream', form='unformatted', status='replace', &
         action='write', iostat=ios)
    if (ios /= 0) return
    write(u2, iostat=ios) buf
    close(u2)
    os_copy_file = (ios == 0)
#endif
  end function os_copy_file

  ! make dst an up-to-date copy of src: same size AND same last-write time (CopyFile keeps the
  ! time).  The copy goes to a private temporary name first and is then renamed into place, so a
  ! second process never sees a half-written library.  .false. if dst is stale and cannot be
  ! replaced (e.g. another process has the old copy loaded).
  logical function os_fresh_copy(src, dst)
    character(len=*), intent(in) :: src, dst
#ifdef _WIN32
    character(len=1100) :: tmp
    character(len=12) :: pid
    integer(c_int) :: rc
    os_fresh_copy = .false.
    if (.not. same_stamp(src, dst, ok_src=os_fresh_copy)) then
      if (.not. os_fresh_copy) return                 ! no source
      write(pid, '(i0)') os_pid()
      tmp = trim(dst) // '.' // trim(pid) // '.tmp'
      if (CopyFileA(cstr(src), cstr(tmp), 0_c_int) /= 0) then
        ! MOVEFILE_REPLACE_EXISTING (1) | MOVEFILE_WRITE_THROUGH (8)
        if (MoveFileExA(cstr(tmp), cstr(dst), 9_c_int32_t) == 0) rc = DeleteFileA(cstr(tmp))
      end if
      os_fresh_copy = same_stamp(src, dst)
    else
      os_fresh_copy = .true.
    end if
#else
    os_fresh_copy = .true.
    if (os_file_size(dst) /= os_file_size(src)) then
      os_fresh_copy = os_copy_file(src, dst)
      if (.not. os_fresh_copy) os_fresh_copy = (os_file_size(dst) == os_file_size(src))
    end if
#endif
  end function os_fresh_copy

#ifdef _WIN32
  logical function same_stamp(a, b, ok_src)
    character(len=*), intent(in) :: a, b
    logical, intent(out), optional :: ok_src
    type(file_attr_t) :: fa, fb
    integer(c_int) :: ra, rb
    ra = GetFileAttributesExA(cstr(a), 0_c_int, fa)          ! GetFileExInfoStandard
    rb = GetFileAttributesExA(cstr(b), 0_c_int, fb)
    if (present(ok_src)) ok_src = (ra /= 0)
    same_stamp = (ra /= 0 .and. rb /= 0)
    if (same_stamp) same_stamp = fa%size_lo == fb%size_lo .and. fa%size_hi == fb%size_hi .and. &
                                 fa%wt_lo == fb%wt_lo .and. fa%wt_hi == fb%wt_hi
  end function same_stamp
#endif

  ! per-user folder for the renamed ngspice copies (ngspice manual 19.6.1)
  function os_slot_dir() result(d)
    character(len=512) :: d
#ifdef _WIN32
    d = trim(os_getenv('LOCALAPPDATA'))
    if (len_trim(d) == 0) d = trim(os_getenv('TEMP'))
    call os_mkdir(trim(d) // '\Vanishing Crystals')
    call os_mkdir(trim(d) // '\Vanishing Crystals\CHIMERA')
    d = trim(d) // '\Vanishing Crystals\CHIMERA\slots'
    call os_mkdir(d)
#else
    d = trim(os_getenv('TMPDIR'))
    if (len_trim(d) == 0) d = '/tmp'
    d = trim(d) // '/chimera_ngspice_slots'
    call os_mkdir(d)
#endif
  end function os_slot_dir
end module cx_platform
