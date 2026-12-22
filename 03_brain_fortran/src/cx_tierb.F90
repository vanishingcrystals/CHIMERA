! Tier B: the slow circuits in ngspice (02_circuits/spice/frankenboard_tierB.cir)
!
! Each instance has its own copy of the ngspice library (a slot). Every DT_EX seconds of audio:
!   audio thread   : tb_push(k) writes inputs, tb_fetch(k-D) reads outputs
!   ngspice thread : GetVSRCData reads inputs, GetSyncData holds the time step to the inputs
!                    that exist, SendData writes outputs
! Outputs are used D exchanges late, so the result does not depend on thread timing.
!
! The transient runs in chunks of CHUNK_LEN seconds, because ngspice keeps every time point.
! State is carried over with .ic.
!
! A slot library is never unloaded: ngspice's thread still runs for a moment after it reports
! that it has stopped. Slots are claimed with a named mutex.
module cx_tierb
  use, intrinsic :: iso_c_binding
  use cx_kinds
  use cx_platform
  use cx_ngspice
  implicit none
  private
  public :: TB_MAXSLOT, TB_NIN, TB_NOUT, TB_DT_EX
  public :: tb_open, tb_close, tb_push, tb_fetch, tb_pump, tb_counts, tb_errors, tb_alive

  integer, parameter :: TB_MAXSLOT = 16
  integer, parameter :: RING = 8192
  integer, parameter :: TB_NIN = 3          ! 1 load 0..1, 2 melt 0..1, 3 inverter Hz
  integer, parameter :: TB_NOUT = 6         ! 1 p12 V, 2 slug K, 3 liquid frac, 4 melt flag, 5 spindle rad/s, 6 inverter A
  integer, parameter :: NSTATE = 10
  real(dp), parameter :: TB_DT_EX = 0.01_dp       ! exchange period, s
  real(dp), parameter :: CHUNK_LEN = 4.0_dp       ! 240 mains cycles, 400 exchanges
  real(dp), parameter :: STOP_WAIT_MS = 5000.0_dp ! tb_close: longest wait for the thread's reports
  integer, parameter :: HIST_FREE = 64            ! chunks between ngSpice_Command(NULL) clean-ups
  character(len=6), parameter :: OUT_NODES(TB_NOUT) = [character(len=6) :: &
       'p12', 'rm', 'frac', 'mfd', 'wsp', 'iinv']
  character(len=6), parameter :: STATE_NODES(NSTATE) = [character(len=6) :: &
       'unreg', 'j', 'c88', 'in12', 'p12', 'can5', 'hs', 'h', 'wsp', 'mfd']

  include 'cx_tierb_netlist.inc'

  type(ngspice_lib), save :: libs(0:TB_MAXSLOT-1)
  integer(c_int), target, save :: idents(0:TB_MAXSLOT-1)
  logical, save :: slot_used(0:TB_MAXSLOT-1) = .false.     ! attached to an instance
  logical, save :: loaded(0:TB_MAXSLOT-1) = .false.        ! library mapped + ngspice initialised
  logical, save :: zombie(0:TB_MAXSLOT-1) = .false.        ! thread never confirmed stopped: unusable
  type(c_ptr), save :: owner(0:TB_MAXSLOT-1) = c_null_ptr  ! per-process claim (named mutex)
  type(c_ptr), save :: ev_in(0:TB_MAXSLOT-1) = c_null_ptr  ! set by tb_push (inputs published)
  type(c_ptr), save :: ev_out(0:TB_MAXSLOT-1) = c_null_ptr ! set by SendData (outputs published)
  integer, save :: n_chunks(0:TB_MAXSLOT-1) = 0

  real(dp), volatile, save :: in_ring(TB_NIN, 0:RING-1, 0:TB_MAXSLOT-1)
  real(dp), volatile, save :: out_ring(TB_NOUT, 0:RING-1, 0:TB_MAXSLOT-1)
  real(dp), volatile, save :: st_ring(NSTATE, 0:RING-1, 0:TB_MAXSLOT-1)
  integer(c_int64_t), volatile, save :: in_count(0:TB_MAXSLOT-1)
  integer(c_int64_t), volatile, save :: out_count(0:TB_MAXSLOT-1)
  real(dp), volatile, save :: chunk_t0(0:TB_MAXSLOT-1)
  ! background runs: issued by us (bg_run), started / exited as reported by the thread itself
  integer(c_int64_t), volatile, save :: n_issued(0:TB_MAXSLOT-1) = 0
  integer(c_int64_t), volatile, save :: n_started(0:TB_MAXSLOT-1) = 0
  integer(c_int64_t), volatile, save :: n_exited(0:TB_MAXSLOT-1) = 0
  logical, volatile, save :: quit_req(0:TB_MAXSLOT-1)
  logical, volatile, save :: dead(0:TB_MAXSLOT-1)
  integer, volatile, save :: n_err(0:TB_MAXSLOT-1)
  ! SendData bookkeeping (touched only by that slot's ngspice thread)
  integer, save :: vmap(TB_NOUT + NSTATE, 0:TB_MAXSLOT-1)
  integer, save :: vscale(0:TB_MAXSLOT-1)
  logical, save :: vmap_ok(0:TB_MAXSLOT-1) = .false.
  real(dp), save :: last_t(0:TB_MAXSLOT-1)
  real(dp), save :: last_v(TB_NOUT + NSTATE, 0:TB_MAXSLOT-1)

  ! sharedspice.h structs used by the callbacks
  type, bind(C) :: vecvalues_t
    type(c_ptr) :: name
    real(c_double) :: creal, cimag
    logical(c_bool) :: is_scale, is_complex
  end type
  type, bind(C) :: vecvaluesall_t
    integer(c_int) :: veccount, vecindex
    type(c_ptr) :: vecsa
  end type

contains

  ! ---------------------------------------------------------------- public API (main thread)

  ! Attach slot: load (once per process lifetime) a private copy of the library, start the first
  ! chunk.  lib_path = the shipped ngspice library.  Returns .false. if anything fails (the instance
  ! then runs Tier A only); busy = .true. means "this slot cannot be used, another may".
  logical function tb_open(slot, lib_path, busy)
    integer, intent(in) :: slot
    character(len=*), intent(in) :: lib_path
    logical, intent(out), optional :: busy
    character(len=1024) :: dst
    character(len=4) :: tag
    character(len=12) :: pid
    integer(c_int) :: rc
    logical :: bz
    tb_open = .false.
    bz = .false.
    if (present(busy)) busy = .false.
    if (slot < 0 .or. slot >= TB_MAXSLOT) return
    if (slot_used(slot) .or. zombie(slot)) then
      if (present(busy)) busy = .true.
      return
    end if
    if (.not. loaded(slot)) then
      if (os_file_size(lib_path) <= 0) return
      write(tag, '(i2.2)') slot
      write(pid, '(i0)') os_pid()
      ! one owner per process: a second brain module (another copy of CHIMERA_dsp.dll) skips it
      if (.not. c_associated(owner(slot))) then
        owner(slot) = os_mutex_claim('Local\VanishingCrystals_CHIMERA_slot' // trim(tag) // '_' // trim(pid))
      end if
      if (.not. c_associated(owner(slot))) bz = .true.
#ifdef _WIN32
      dst = trim(os_slot_dir()) // '\ngspice_slot' // trim(tag) // '.dll'
#else
      dst = trim(os_slot_dir()) // '/libngspice_slot' // trim(tag) // '.so'
#endif
      ! mapped already by somebody without our claim (e.g. an older CHIMERA brain): not ours
      if (.not. bz) bz = os_module_loaded(trim(dst))
      ! stale copy that cannot be replaced (another process may have it loaded): try another slot
      if (.not. bz) bz = .not. os_fresh_copy(lib_path, trim(dst))
      if (bz) then
        call os_mutex_release(owner(slot))
        if (present(busy)) busy = .true.
        return
      end if
#ifdef _WIN32
      ! the MSYS2 build of ngspice needs its runtime next to it (fftw, gcc, gomp, stdc++, pthread)
      call copy_deps(lib_path, dst)
#endif
      ! ngspice will call back into this DLL from its own thread from now on: never unmap it
      call os_pin_self(c_funloc(cb_bgrun))
      if (.not. ng_load(libs(slot), trim(dst))) then
        call ng_unload(libs(slot))          ! nothing of it ever ran: unloading is safe here
        call os_mutex_release(owner(slot))
        return
      end if
      if (.not. c_associated(ev_in(slot))) ev_in(slot) = os_event_new()
      if (.not. c_associated(ev_out(slot))) ev_out(slot) = os_event_new()
      idents(slot) = int(slot, c_int)
      rc = libs(slot)%init(c_funloc(cb_sendchar), c_funloc(cb_sendstat), c_funloc(cb_exit), &
                           c_funloc(cb_senddata), c_funloc(cb_sendinit), c_funloc(cb_bgrun), &
                           c_null_ptr)
      rc = libs(slot)%init_sync(c_funloc(cb_getvsrc), c_null_funptr, c_funloc(cb_getsync), &
                                c_loc(idents(slot)), c_null_ptr)
      loaded(slot) = .true.
    end if
    in_count(slot) = 0; out_count(slot) = 0; chunk_t0(slot) = 0.0_dp
    quit_req(slot) = .false.; dead(slot) = .false.; n_err(slot) = 0
    vmap_ok(slot) = .false.; last_t(slot) = -1.0_dp; n_chunks(slot) = 0
    slot_used(slot) = .true.
    call os_timer_hires(.true.)
    if (.not. start_chunk(slot, initial=.true.)) then
      call tb_close(slot)
      return
    end if
    tb_open = .true.
  end function tb_open

  ! Detach slot: stop the background run for certain, remove the circuit, keep the library.
  subroutine tb_close(slot)
    integer, intent(in) :: slot
    integer :: rc
    if (slot < 0 .or. slot >= TB_MAXSLOT) return
    if (.not. slot_used(slot)) return
    quit_req(slot) = .true.               ! releases any wait inside GetSyncData / GetVSRCData
    call os_event_set(ev_in(slot)); call os_event_set(ev_out(slot))
    if (stop_thread(slot)) then
      rc = ng_command(libs(slot), 'destroy all')
      rc = ng_command(libs(slot), 'remcirc')
    else
      zombie(slot) = .true.               ! never reused (and, like every slot, never unloaded)
    end if
    slot_used(slot) = .false.
    call os_timer_hires(.false.)
  end subroutine tb_close

  ! audio thread: publish the inputs of exchange k (k must be in_count)
  subroutine tb_push(slot, k, vin)
    integer, intent(in) :: slot
    integer(c_int64_t), intent(in) :: k
    real(dp), intent(in) :: vin(TB_NIN)
    integer :: r
    if (.not. slot_used(slot)) return
    if (k /= in_count(slot)) return
    if (k - out_count(slot) > RING - 64) then
      dead(slot) = .true.                 ! simulation hopelessly behind: stop feeding it
      return
    end if
    r = int(mod(k, int(RING, c_int64_t)))
    in_ring(:, r, slot) = vin
    in_count(slot) = k + 1                ! publish after the data
    call os_event_set(ev_in(slot))
  end subroutine tb_push

  ! outputs of exchange k. wait_ms > 0 waits (offline); a timeout marks the slot dead
  logical function tb_fetch(slot, k, vout, wait_ms, pump_while_waiting)
    integer, intent(in) :: slot, wait_ms
    integer(c_int64_t), intent(in) :: k
    real(dp), intent(out) :: vout(TB_NOUT)
    logical, intent(in) :: pump_while_waiting
    integer :: r
    real(dp) :: t0, el
    tb_fetch = .false.
    vout = 0.0_dp
    if (.not. slot_used(slot) .or. dead(slot) .or. k < 0) return
    if (out_count(slot) <= k) then
      if (wait_ms <= 0) return
      t0 = os_now_ms()
      do while (out_count(slot) <= k)
        if (dead(slot)) return
        if (pump_while_waiting) call tb_pump(slot)
        if (out_count(slot) > k) exit
        if (dead(slot)) return
        el = os_now_ms() - t0
        if (el >= real(wait_ms, dp)) then
          dead(slot) = .true.
          return
        end if
        call os_event_wait(ev_out(slot), max(1, min(5, int(real(wait_ms, dp) - el))))
      end do
    end if
    if (out_count(slot) - k > RING - 8) return       ! overwritten
    r = int(mod(k, int(RING, c_int64_t)))
    vout = out_ring(:, r, slot)
    tb_fetch = .true.
  end function tb_fetch

  ! start the next chunk when the current one has finished; one caller at a time
  subroutine tb_pump(slot)
    integer, intent(in) :: slot
    logical :: ok
    if (slot < 0 .or. slot >= TB_MAXSLOT) return
    if (.not. slot_used(slot) .or. dead(slot) .or. quit_req(slot)) return
    if (n_exited(slot) < n_issued(slot)) return          ! a background run is still going
    if (.not. os_trylock(slot)) return
    if (n_exited(slot) >= n_issued(slot) .and. .not. dead(slot) .and. .not. quit_req(slot)) then
      if (real(out_count(slot), dp) * TB_DT_EX >= chunk_t0(slot) + CHUNK_LEN - 1.0e-9_dp) then
        ok = start_chunk(slot, initial=.false.)
        if (.not. ok) dead(slot) = .true.
      else
        dead(slot) = .true.
      end if
    end if
    call os_unlock(slot)
  end subroutine tb_pump

  subroutine tb_counts(slot, nin, nout)
    integer, intent(in) :: slot
    integer(c_int64_t), intent(out) :: nin, nout
    nin = in_count(slot); nout = out_count(slot)
  end subroutine tb_counts

  integer function tb_errors(slot)
    integer, intent(in) :: slot
    tb_errors = n_err(slot)
  end function tb_errors

  logical function tb_alive(slot)
    integer, intent(in) :: slot
    tb_alive = slot_used(slot) .and. .not. dead(slot)
  end function tb_alive

  ! ---------------------------------------------------------------- chunk management

  ! wait until every background run issued has reported its start AND its exit.  bg_halt is only
  ! sent once the thread is known to be running: sent earlier, ngspice clears its flags while the
  ! thread is still being created, and the thread then runs on with ngSpice_running() = false.
  logical function stop_thread(slot)
    integer, intent(in) :: slot
    integer :: rc
    real(dp) :: t0
    stop_thread = .false.
    if (.not. loaded(slot)) then
      stop_thread = .true.
      return
    end if
    t0 = os_now_ms()
    do while (n_started(slot) < n_issued(slot))
      if (os_now_ms() - t0 > STOP_WAIT_MS) return
      call os_sleep_ms(1)
    end do
    if (n_exited(slot) < n_issued(slot)) rc = ng_command(libs(slot), 'bg_halt')
    t0 = os_now_ms()
    do while (n_exited(slot) < n_issued(slot))
      if (os_now_ms() - t0 > STOP_WAIT_MS) return
      call os_sleep_ms(1)
    end do
    stop_thread = .true.
  end function stop_thread

  logical function start_chunk(slot, initial)
    integer, intent(in) :: slot
    logical, intent(in) :: initial
    character(len=TB_CARDW), allocatable :: cards(:)
    character(len=64) :: num
    integer :: n, i, rc, r, ierr
    integer(c_int64_t) :: kb
    real(dp) :: st(NSTATE)
    start_chunk = .false.
    if (.not. initial) then
      rc = ng_command(libs(slot), 'destroy all')
      rc = ng_command(libs(slot), 'remcirc')            ! every chunk's circuit, or ngspice keeps them all
      n_chunks(slot) = n_chunks(slot) + 1
      if (mod(n_chunks(slot), HIST_FREE) == 0) rc = ng_command_null(libs(slot))
      last_t(slot) = chunk_t0(slot) + CHUNK_LEN
      chunk_t0(slot) = chunk_t0(slot) + CHUNK_LEN
      kb = nint(chunk_t0(slot) / TB_DT_EX, c_int64_t)
      r = int(mod(kb, int(RING, c_int64_t)))
      st = st_ring(:, r, slot)
    else
      ! start from the running state of every board
      st = [10.3_dp, 20.8_dp, 20.8_dp, 20.8_dp, 12.0_dp, 5.0_dp, 225.65_dp, 0.0_dp, &
            125.6637_dp * (1.0_dp - 0.0092_dp), 0.0_dp]
      ! exchange 0 is the initial condition itself (ngspice's first SendData point precedes .ic)
      out_ring(:, 0, slot) = [12.0_dp, 225.65_dp, 0.0_dp, 0.0_dp, st(9), 0.0_dp]
      st_ring(:, 0, slot) = st
      out_count(slot) = 1
      last_t(slot) = 0.0_dp
    end if
    n = TB_NCARD + 3 + NSTATE
    allocate(cards(n), stat=ierr)
    if (ierr /= 0) return
    cards(1:TB_NCARD) = TB_CARDS
    cards(TB_NCARD+1) = '.save ' // 'v(p12) v(rm) v(frac) v(mfd) v(wsp) v(iinv) v(unreg) v(j) ' // &
                        'v(c88) v(in12) v(can5) v(hs) v(h)'
    ! one .ic card per state node (a single card would overflow the card width)
    do i = 1, NSTATE
      write(num, '(es23.15e3)') st(i)
      cards(TB_NCARD+1+i) = '.ic v(' // trim(STATE_NODES(i)) // ')=' // trim(adjustl(num))
    end do
    write(num, '(f10.4)') CHUNK_LEN
    cards(TB_NCARD+NSTATE+2) = '.tran 1m ' // trim(adjustl(num)) // ' 0 1m uic'
    cards(TB_NCARD+NSTATE+3) = '.end'
    vmap_ok(slot) = .false.
    rc = ng_circ(libs(slot), cards, n)
    deallocate(cards)
    if (rc /= 0) return
    n_issued(slot) = n_issued(slot) + 1   ! counted before the thread can report anything
    rc = ng_command(libs(slot), 'bg_run')
    if (rc /= 0) then
      n_issued(slot) = n_issued(slot) - 1
      return
    end if
    start_chunk = .true.
  end function start_chunk

  ! ---------------------------------------------------------------- callbacks (ngspice thread)

  integer(c_int) function cb_sendchar(str, ident, ud) bind(C)
    type(c_ptr), value :: str, ud
    integer(c_int), value :: ident
    character(len=200) :: s
    s = fstr(str, 200)
    if (index(s, 'rror') > 0) then
      if (ident >= 0 .and. ident < TB_MAXSLOT) n_err(ident) = n_err(ident) + 1
    end if
    cb_sendchar = 0
  end function cb_sendchar

  integer(c_int) function cb_sendstat(str, ident, ud) bind(C)
    type(c_ptr), value :: str, ud
    integer(c_int), value :: ident
    cb_sendstat = 0
  end function cb_sendstat

  integer(c_int) function cb_exit(status, immediate, quitexit, ident, ud) bind(C)
    integer(c_int), value :: status, ident
    logical(c_bool), value :: immediate, quitexit
    type(c_ptr), value :: ud
    if (ident >= 0 .and. ident < TB_MAXSLOT) then
      dead(ident) = .true.
      zombie(ident) = .true.              ! ngspice asked to be torn down: never start it again
    end if
    cb_exit = 0
  end function cb_exit

  ! BGThreadRunning: called by the background thread itself, once when it starts (argument
  ! .false.) and once as its last action (argument .true.).
  ! The ngspice manual has this the other way round.
  integer(c_int) function cb_bgrun(notrunning, ident, ud) bind(C)
    logical(c_bool), value :: notrunning
    integer(c_int), value :: ident
    type(c_ptr), value :: ud
    if (ident >= 0 .and. ident < TB_MAXSLOT) then
      if (logical(notrunning)) then
        n_exited(ident) = n_exited(ident) + 1
        call os_event_set(ev_out(ident))  ! a fetch waiting on this run must look again
      else
        n_started(ident) = n_started(ident) + 1
      end if
    end if
    cb_bgrun = 0
  end function cb_bgrun

  integer(c_int) function cb_sendinit(info, ident, ud) bind(C)
    type(c_ptr), value :: info, ud
    integer(c_int), value :: ident
    if (ident >= 0 .and. ident < TB_MAXSLOT) vmap_ok(ident) = .false.
    cb_sendinit = 0
  end function cb_sendinit

  ! values of all saved vectors at an accepted time point
  integer(c_int) function cb_senddata(pva, count, ident, ud) bind(C)
    type(c_ptr), value :: pva, ud
    integer(c_int), value :: count, ident
    type(vecvaluesall_t), pointer :: va
    type(c_ptr), pointer :: arr(:)
    type(vecvalues_t), pointer :: v
    real(dp) :: t, vals(TB_NOUT + NSTATE), tb, w
    integer :: i, j, s, r
    integer(c_int64_t) :: k, kfirst
    character(len=32) :: nm
    cb_senddata = 0
    s = ident
    if (s < 0 .or. s >= TB_MAXSLOT) return
    if (.not. c_associated(pva)) return
    call c_f_pointer(pva, va)
    if (va%veccount < 1) return
    call c_f_pointer(va%vecsa, arr, [va%veccount])
    if (.not. vmap_ok(s)) then
      vmap(:, s) = 0; vscale(s) = 0
      do i = 1, va%veccount
        call c_f_pointer(arr(i), v)
        nm = lower(fstr(v%name, 32))
        if (logical(v%is_scale)) vscale(s) = i
        do j = 1, TB_NOUT
          if (match(nm, OUT_NODES(j))) vmap(j, s) = i
        end do
        do j = 1, NSTATE
          if (match(nm, STATE_NODES(j))) vmap(TB_NOUT + j, s) = i
        end do
      end do
      if (vscale(s) == 0 .or. any(vmap(:, s) == 0)) then
        n_err(s) = n_err(s) + 1
        return
      end if
      vmap_ok(s) = .true.
    end if
    call c_f_pointer(arr(vscale(s)), v)
    t = chunk_t0(s) + v%creal
    do j = 1, TB_NOUT + NSTATE
      call c_f_pointer(arr(vmap(j, s)), v)
      vals(j) = v%creal
    end do
    if (last_t(s) < 0.0_dp .or. t <= last_t(s) + 1.0e-12_dp) then
      last_t(s) = t; last_v(:, s) = vals
      return
    end if
    ! every exchange boundary in (last_t, t] gets a value, linearly interpolated
    kfirst = out_count(s)
    k = kfirst
    do
      tb = real(k, dp) * TB_DT_EX
      if (tb > t + 1.0e-9_dp) exit
      if (tb >= last_t(s) - 1.0e-9_dp) then
        if (t - last_t(s) > 1.0e-12_dp) then
          w = clampd((tb - last_t(s)) / (t - last_t(s)), 0.0_dp, 1.0_dp)
        else
          w = 1.0_dp
        end if
        r = int(mod(k, int(RING, c_int64_t)))
        out_ring(:, r, s) = (1.0_dp - w) * last_v(1:TB_NOUT, s) + w * vals(1:TB_NOUT)
        st_ring(:, r, s) = (1.0_dp - w) * last_v(TB_NOUT+1:, s) + w * vals(TB_NOUT+1:)
        out_count(s) = k + 1
      end if
      k = k + 1
    end do
    last_t(s) = t; last_v(:, s) = vals
    if (out_count(s) /= kfirst) call os_event_set(ev_out(s))
  end function cb_senddata

  ! EXTERNAL voltage sources: zero-order hold of the pushed inputs
  integer(c_int) function cb_getvsrc(vout, time, name, ident, ud) bind(C)
    real(c_double), intent(out) :: vout
    real(c_double), value :: time
    type(c_ptr), value :: name, ud
    integer(c_int), value :: ident
    character(len=32) :: nm
    integer :: s, i, r
    integer(c_int64_t) :: k
    cb_getvsrc = 0
    vout = 0.0_c_double
    s = ident
    if (s < 0 .or. s >= TB_MAXSLOT) return
    nm = lower(fstr(name, 32))
    if (index(nm, 'vload') > 0 .or. index(nm, 'ext_load') > 0) then
      i = 1
    else if (index(nm, 'vmelt') > 0 .or. index(nm, 'ext_melt') > 0) then
      i = 2
    else if (index(nm, 'vfreq') > 0 .or. index(nm, 'ext_freq') > 0) then
      i = 3
    else
      return
    end if
    ! left-continuous hold: t in (k*DT, (k+1)*DT] reads input k, so the value at a boundary is
    ! the one already published (a right-continuous hold would read an input that may not exist
    ! yet and make the result depend on thread timing)
    k = int(ceiling((chunk_t0(s) + time) / TB_DT_EX - 1.0e-7_dp), c_int64_t) - 1
    if (k < 0) k = 0
    do while (k >= in_count(s))
      if (quit_req(s) .or. dead(s)) return
      call os_event_wait(ev_in(s), 5)
    end do
    r = int(mod(k, int(RING, c_int64_t)))
    vout = in_ring(i, r, s)
  end function cb_getvsrc

  ! time-step synchronisation: never run past the inputs that exist; land on boundaries
  integer(c_int) function cb_getsync(time, delta, olddelta, redostep, ident, location, ud) bind(C)
    real(c_double), value :: time, olddelta
    real(c_double), intent(inout) :: delta
    integer(c_int), value :: redostep, ident, location
    type(c_ptr), value :: ud
    real(dp) :: t, b
    integer :: s
    cb_getsync = 0
    s = ident
    if (s < 0 .or. s >= TB_MAXSLOT) return
    t = chunk_t0(s) + time
    b = (floor(t / TB_DT_EX + 1.0e-7_dp) + 1.0_dp) * TB_DT_EX
    if (t + delta > b + 1.0e-12_dp .and. b - t > 1.0e-9_dp) delta = b - t
    do while (real(in_count(s), dp) * TB_DT_EX < t + delta - 1.0e-9_dp)
      if (quit_req(s) .or. dead(s)) exit
      call os_event_wait(ev_in(s), 5)
    end do
  end function cb_getsync

  ! ---------------------------------------------------------------- helpers

#ifdef _WIN32
  subroutine copy_deps(lib_path, dst)
    character(len=*), intent(in) :: lib_path, dst
    character(len=24), parameter :: DEPS(5) = [character(len=24) :: 'libfftw3-3.dll', &
         'libgcc_s_seh-1.dll', 'libgomp-1.dll', 'libstdc++-6.dll', 'libwinpthread-1.dll']
    character(len=1024) :: sdir, ddir
    integer :: i, k
    logical :: ok
    k = index(lib_path, '\', back=.true.); if (k == 0) k = index(lib_path, '/', back=.true.)
    sdir = lib_path(1:k)
    k = index(dst, '\', back=.true.); if (k == 0) k = index(dst, '/', back=.true.)
    ddir = dst(1:k)
    do i = 1, size(DEPS)
      ! a runtime DLL another process has loaded cannot be replaced; the old one is kept then
      if (os_file_size(trim(sdir) // trim(DEPS(i))) > 0) &
        ok = os_fresh_copy(trim(sdir) // trim(DEPS(i)), trim(ddir) // trim(DEPS(i)))
    end do
  end subroutine copy_deps
#endif

  pure function lower(s) result(o)
    character(len=*), intent(in) :: s
    character(len=len(s)) :: o
    integer :: i, c
    o = s
    do i = 1, len(s)
      c = iachar(s(i:i))
      if (c >= 65 .and. c <= 90) o(i:i) = achar(c + 32)
    end do
  end function lower

  ! "v(p12)" or "p12" (shared ngspice names node vectors by the node name)
  pure logical function match(nm, node)
    character(len=*), intent(in) :: nm, node
    match = (trim(nm) == trim(node)) .or. (trim(nm) == 'v(' // trim(node) // ')')
  end function match
end module cx_tierb
