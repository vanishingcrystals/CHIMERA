! exported C functions
!   main thread : create, destroy, activate, deactivate, tierb_open, tierb_close, idle, get_meters
!   audio thread: process_f32, reset
!   any thread  : set_param, get_param, set_offline
module cx_api
  use, intrinsic :: iso_c_binding
  use cx_kinds
  use cx_core
  use cx_platform, only: fstr
  implicit none
  private
  integer, parameter :: QLEN = 256
  ! GUI -> audio parameter queue (single producer: main thread; single consumer: audio thread)
  integer(c_int), volatile, save :: q_pid(0:QLEN-1, 0:MAXINST-1), q_kind(0:QLEN-1, 0:MAXINST-1)
  real(c_double), volatile, save :: q_val(0:QLEN-1, 0:MAXINST-1)
  integer(c_int64_t), volatile, save :: q_w(0:MAXINST-1) = 0, q_r(0:MAXINST-1) = 0
  integer(c_int64_t), save :: bin_r(0:MAXINST-1) = 0
  type :: slot_t
    type(chimera_t) :: c
    logical :: used = .false.
    integer :: maxfr = 0
    real(dp), allocatable :: wi(:,:), wo(:,:)
  end type
  type(slot_t), allocatable, target, save :: inst(:)   ! allocated on the first create (main thread)
  type(chimera_t), save :: c_fresh                     ! a default-initialised instance to copy from
  logical, save :: tb_slot_taken(0:15) = .false.
contains

  logical function valid(id)
    integer(c_int), intent(in) :: id
    valid = allocated(inst)
    if (valid) valid = (id >= 0 .and. id < MAXINST)
    if (valid) valid = inst(id)%used
  end function

  integer(c_int) function chimera_api_version() bind(C, name='chimera_api_version')
    chimera_api_version = 1_c_int
  end function

  integer(c_int) function chimera_create() bind(C, name='chimera_create')
    integer :: i, ierr
    chimera_create = -1_c_int
    if (.not. allocated(inst)) then
      allocate(inst(0:MAXINST-1), stat=ierr)
      if (ierr /= 0) return
    end if
    do i = 0, MAXINST - 1
      if (.not. inst(i)%used) then
        inst(i)%used = .true.
        ! reset in place from a static template (no structure-constructor temporary on the stack)
        inst(i)%c = c_fresh
        inst(i)%c%id = i
        q_w(i) = 0; q_r(i) = 0
        bin_r(i) = bin_w(i)
        chimera_create = int(i, c_int)
        return
      end if
    end do
  end function

  subroutine chimera_destroy(id) bind(C, name='chimera_destroy')
    integer(c_int), value :: id
    if (.not. valid(id)) return
    call chimera_tierb_close(id)
    if (allocated(inst(id)%wi)) deallocate(inst(id)%wi)
    if (allocated(inst(id)%wo)) deallocate(inst(id)%wo)
    inst(id)%maxfr = 0
    inst(id)%c%active = .false.
    inst(id)%used = .false.
  end subroutine

  integer(c_int) function chimera_activate(id, fs, nch, maxfr) bind(C, name='chimera_activate')
    integer(c_int), value :: id, nch, maxfr
    real(c_double), value :: fs
    integer :: ierr
    chimera_activate = -1_c_int
    if (.not. valid(id)) return
    ! written so that a NaN rate is refused too (it would build the rings from garbage sizes)
    if (.not. (fs >= 8000.0_c_double .and. fs <= 400000.0_c_double) .or. maxfr < 1) return
    if (allocated(inst(id)%wi)) deallocate(inst(id)%wi)
    if (allocated(inst(id)%wo)) deallocate(inst(id)%wo)
    inst(id)%maxfr = 0
    inst(id)%c%active = .false.
    allocate(inst(id)%wi(maxfr, 2), inst(id)%wo(maxfr, 2), stat=ierr)
    if (ierr /= 0) return
    inst(id)%maxfr = int(maxfr)
    chimera_activate = int(core_activate(inst(id)%c, real(fs, dp), int(nch)), c_int)
  end function

  subroutine chimera_deactivate(id) bind(C, name='chimera_deactivate')
    integer(c_int), value :: id
    if (.not. valid(id)) return
    call core_deactivate(inst(id)%c)
  end subroutine

  subroutine chimera_reset(id) bind(C, name='chimera_reset')
    integer(c_int), value :: id
    if (.not. valid(id)) return
    if (inst(id)%c%active) call core_reset(inst(id)%c)
  end subroutine

  integer(c_int) function chimera_get_latency(id) bind(C, name='chimera_get_latency')
    integer(c_int), value :: id
    chimera_get_latency = 0_c_int
    if (.not. valid(id)) return
    chimera_get_latency = int(core_latency(inst(id)%c), c_int)
  end function

  subroutine chimera_set_param(id, pid, v) bind(C, name='chimera_set_param')
    integer(c_int), value :: id, pid
    real(c_double), value :: v
    if (.not. valid(id)) return
    call core_set_param(inst(id)%c, int(pid), real(v, dp))
  end subroutine

  real(c_double) function chimera_get_param(id, pid) bind(C, name='chimera_get_param')
    integer(c_int), value :: id, pid
    chimera_get_param = 0.0_c_double
    if (.not. valid(id) .or. pid < 0 .or. pid >= NPARAM) return
    chimera_get_param = inst(id)%c%target(pid)
  end function

  real(c_double) function chimera_param_default(pid) bind(C, name='chimera_param_default')
    integer(c_int), value :: pid
    chimera_param_default = 0.0_c_double
    if (pid < 0 .or. pid >= NPARAM) return
    chimera_param_default = core_get_param_default(int(pid))
  end function

  real(c_double) function chimera_param_min(pid) bind(C, name='chimera_param_min')
    integer(c_int), value :: pid
    chimera_param_min = 0.0_c_double
    if (pid < 0 .or. pid >= NPARAM) return
    chimera_param_min = param_min(pid)
  end function

  real(c_double) function chimera_param_max(pid) bind(C, name='chimera_param_max')
    integer(c_int), value :: pid
    chimera_param_max = 0.0_c_double
    if (pid < 0 .or. pid >= NPARAM) return
    chimera_param_max = param_max(pid)
  end function

  subroutine chimera_set_offline(id, offline) bind(C, name='chimera_set_offline')
    integer(c_int), value :: id, offline
    if (.not. valid(id)) return
    inst(id)%c%offline = (offline /= 0)
  end subroutine

  ! in_r / out_r may be NULL for mono
  subroutine chimera_process_f32(id, in_l, in_r, out_l, out_r, nfr) bind(C, name='chimera_process_f32')
    integer(c_int), value :: id, nfr
    type(c_ptr), value :: in_l, in_r, out_l, out_r
    real(c_float), pointer :: il(:), ir(:), ol(:), orr(:)
    integer :: done, n, mf
    logical :: stereo
    ir => null(); orr => null()
    if (.not. valid(id) .or. nfr <= 0) return
    if (.not. c_associated(in_l) .or. .not. c_associated(out_l)) return
    call c_f_pointer(in_l, il, [nfr])
    call c_f_pointer(out_l, ol, [nfr])
    stereo = c_associated(in_r) .and. c_associated(out_r)
    if (stereo) then
      call c_f_pointer(in_r, ir, [nfr])
      call c_f_pointer(out_r, orr, [nfr])
    end if
    mf = inst(id)%maxfr
    if (mf < 1 .or. .not. inst(id)%c%active) then
      ! not activated (CLAP forbids this, but a host bug must not crash): pass the input through
      ! (element loop: in and out may be the same buffer, and an array copy would allocate)
      do done = 1, nfr
        ol(done) = il(done)
        if (stereo) orr(done) = ir(done)
      end do
      return
    end if
    done = 0
    do while (done < nfr)
      n = min(mf, nfr - done)
      inst(id)%wi(1:n, 1) = real(il(done+1:done+n), dp)
      if (stereo) then
        inst(id)%wi(1:n, 2) = real(ir(done+1:done+n), dp)
      else
        inst(id)%wi(1:n, 2) = inst(id)%wi(1:n, 1)
      end if
      call core_process(inst(id)%c, inst(id)%wi(1:n, :), inst(id)%wo(1:n, :), n)
      ol(done+1:done+n) = real(inst(id)%wo(1:n, 1), c_float)
      if (stereo) orr(done+1:done+n) = real(inst(id)%wo(1:n, 2), c_float)
      done = done + n
    end do
  end subroutine

  ! main thread: attach a private ngspice copy (Tier B). lib_path: the shipped ngspice library.
  integer(c_int) function chimera_tierb_open(id, lib_path) bind(C, name='chimera_tierb_open')
    integer(c_int), value :: id
    type(c_ptr), value :: lib_path
    character(len=1024) :: p
    integer :: s
    logical :: busy
    chimera_tierb_open = 0_c_int
    if (.not. valid(id)) return
    if (inst(id)%c%tb_ok) then
      chimera_tierb_open = 1_c_int
      return
    end if
    if (.not. c_associated(lib_path)) return
    p = fstr(lib_path, 1024)
    ! first free slot this module can own (a slot held by another brain module of this process,
    ! or left unusable, reports busy and the next one is tried)
    do s = 0, 15
      if (.not. tb_slot_taken(s)) then
        if (core_open_tierb(inst(id)%c, s, trim(p), busy)) then
          tb_slot_taken(s) = .true.
          chimera_tierb_open = 1_c_int
          return
        end if
        if (.not. busy) return
      end if
    end do
  end function

  subroutine chimera_tierb_close(id) bind(C, name='chimera_tierb_close')
    integer(c_int), value :: id
    integer :: s
    if (.not. valid(id)) return
    s = inst(id)%c%tb_slot
    call core_close_tierb(inst(id)%c)
    if (s >= 0 .and. s <= 15) tb_slot_taken(s) = .false.
  end subroutine

  subroutine chimera_idle(id) bind(C, name='chimera_idle')
    integer(c_int), value :: id
    if (.not. valid(id)) return
    call core_idle(inst(id)%c)
  end subroutine

  ! main thread: queue a parameter change made in the GUI. kind: 1 gesture begin, 2 value,
  ! 3 gesture end. Returns 0 if the queue is full.
  integer(c_int) function chimera_queue_push(id, pid, kind, v) bind(C, name='chimera_queue_push')
    integer(c_int), value :: id, pid, kind
    real(c_double), value :: v
    integer :: r
    chimera_queue_push = 0_c_int
    if (.not. valid(id)) return
    if (q_w(id) - q_r(id) >= QLEN) return
    r = int(mod(q_w(id), int(QLEN, c_int64_t)))
    q_pid(r, id) = pid; q_kind(r, id) = kind; q_val(r, id) = v
    q_w(id) = q_w(id) + 1
    chimera_queue_push = 1_c_int
  end function

  ! audio thread: take the next queued change. Returns 0 when empty.
  integer(c_int) function chimera_queue_pop(id, pid, kind, v) bind(C, name='chimera_queue_pop')
    integer(c_int), value :: id
    integer(c_int), intent(out) :: pid, kind
    real(c_double), intent(out) :: v
    integer :: r
    chimera_queue_pop = 0_c_int
    pid = -1; kind = 0; v = 0.0_c_double
    if (.not. valid(id)) return
    if (q_r(id) >= q_w(id)) return
    r = int(mod(q_r(id), int(QLEN, c_int64_t)))
    pid = q_pid(r, id); kind = q_kind(r, id); v = q_val(r, id)
    q_r(id) = q_r(id) + 1
    chimera_queue_pop = 1_c_int
  end function

  ! main thread: next finished meter-history bin (in dBFS, out dBTP, GR dB). 0 when none.
  integer(c_int) function chimera_pop_meter_bin(id, vin, vout, vgr) bind(C, name='chimera_pop_meter_bin')
    integer(c_int), value :: id
    real(c_float), intent(out) :: vin, vout, vgr
    integer :: r
    chimera_pop_meter_bin = 0_c_int
    vin = -150.0; vout = -150.0; vgr = 0.0
    if (.not. valid(id)) return
    if (bin_w(id) - bin_r(id) > BINRING - 4) bin_r(id) = bin_w(id) - (BINRING - 4)   ! fell behind
    if (bin_r(id) >= bin_w(id)) return
    r = int(mod(bin_r(id), int(BINRING, c_int64_t)))
    vin = bin_ring(1, r, id); vout = bin_ring(2, r, id); vgr = bin_ring(3, r, id)
    bin_r(id) = bin_r(id) + 1
    chimera_pop_meter_bin = 1_c_int
  end function

  ! out(1..8): GR now dB (core arm + true-peak stage), GR block max dB, in peak dBFS,
  !            out true peak dBTP (host-rate output, 8x estimate), latency samples,
  !            Tier B attached (1/0), Tier B late exchanges, release tau ms
  subroutine chimera_get_meters(id, outv) bind(C, name='chimera_get_meters')
    integer(c_int), value :: id
    real(c_double), intent(out) :: outv(8)
    real(dp) :: v(8)
    outv = 0.0_c_double
    if (.not. valid(id)) return
    call core_meters(inst(id)%c, v)
    outv = v
  end subroutine
end module cx_api
