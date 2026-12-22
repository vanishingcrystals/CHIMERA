! the limiter; signal flow in 09_docs/ARCHITECTURE.md
module cx_core
  use, intrinsic :: iso_c_binding
  use, intrinsic :: ieee_arithmetic
  use cx_kinds
  use cx_halfband
  use cx_circuits
  use cx_tierb
  implicit none
  private
  public :: chimera_t, NPARAM, core_activate, core_deactivate, core_reset, core_process, core_latency, &
            core_set_param, core_get_param_default, core_meters, core_idle, core_open_tierb, &
            core_close_tierb, P_INPUT, P_CEILING, P_TWIN, P_INERTIA, P_MELT, P_SEEK, P_LINK, &
            P_RPM, P_BYPASS, P_DELTA, param_min, param_max, MAXINST, BINRING, bin_ring, bin_w

  integer, parameter :: NPARAM = 10
  integer, parameter :: P_INPUT = 0, P_CEILING = 1, P_TWIN = 2, P_INERTIA = 3, P_MELT = 4, &
                        P_SEEK = 5, P_LINK = 6, P_RPM = 7, P_BYPASS = 8, P_DELTA = 9
  real(dp), parameter :: param_min(0:NPARAM-1) = [0.0_dp, -3.0_dp, 0.0_dp, 30.0_dp, 0.0_dp, &
                                                  0.5_dp, 0.0_dp, 0.0_dp, 0.0_dp, 0.0_dp]
  real(dp), parameter :: param_max(0:NPARAM-1) = [100.0_dp, 0.0_dp, 100.0_dp, 90.0_dp, 100.0_dp, &
                                                  5.0_dp, 100.0_dp, 2.0_dp, 1.0_dp, 1.0_dp]
  real(dp), parameter :: param_def(0:NPARAM-1) = [0.0_dp, -1.0_dp, 30.0_dp, 60.0_dp, 25.0_dp, &
                                                  2.0_dp, 100.0_dp, 1.0_dp, 0.0_dp, 0.0_dp]
  real(dp), parameter :: CEIL_MARGIN_DB = 0.05_dp        ! internal headroom under CEILING
  real(dp), parameter :: LOOKAHEAD_S = 0.005_dp          ! fixed buffer (max SEEK)
  integer,  parameter :: TB_DELAY = 2                    ! exchanges between push and use
  ! meter history: 512 bins over 4.5 s; the audio thread publishes
  ! finished bins here, the Spine's main-thread timer folds them into shared memory
  integer, parameter :: MAXINST = 64, BINRING = 1024
  real(sp), volatile, save :: bin_ring(3, 0:BINRING-1, 0:MAXINST-1)    ! in dBFS, out dBTP, GR dB
  integer, parameter :: DMSK = 63                        ! host-rate compensation rings (> TP_LA + TP_DF)
  integer(c_int64_t), volatile, save :: bin_w(0:MAXINST-1) = 0
  real(dp), parameter :: RPM_SCALE(0:2) = [1.0_dp, 3.0_dp, 6.0_dp]

  type :: chan_t
    type(os_chain) :: os
    type(readamp) :: ra
    type(servo) :: sv
    type(sid_voice) :: vo
    real(dp), allocatable :: la(:)          ! look-ahead ring, internal samples
    real(dp), allocatable :: mr(:)          ! window-maximum ring, internal samples
    integer(8), allocatable :: dq_i(:)      ! deque of sample stamps
    real(dp), allocatable :: dq_v(:)        ! deque values
    integer :: dq_h = 1, dq_t = 0, dq_cap = 0
    real(dp), allocatable :: pre(:)         ! host-rate pre-limiter delay (residual alignment)
    real(dp), allocatable :: dry(:)         ! host-rate dry delay (bypass)
    real(dp), allocatable :: hist(:)        ! voiced residual history (velvet)
    real(dp) :: gr = 0.0_dp                 ! gain reduction, dB (the arm)
    logical :: attacking = .false.
    real(dp) :: gain = 1.0_dp
    real(dp) :: fb = 0.0_dp                 ! TWIN re-injection for the next sample
    real(dp) :: tilt_z = 0.0_dp
    real(dp) :: u(32) = 0.0_dp, y(32) = 0.0_dp
    real(dp) :: agc_env = 0.0_dp
    real(dp) :: dl(0:DMSK) = 0.0_dp         ! DELTA monitor delayed by TP_LA (aligned with the output)
  end type chan_t

  type :: chimera_t
    logical :: active = .false.
    integer :: id = 0
    integer :: bin_len = 387, bin_cnt = 0
    real(dp) :: b_in = 0.0_dp, b_out = 0.0_dp, b_gr = 0.0_dp
    real(dp) :: fs = 48000.0_dp, fs_int = 768000.0_dp
    ! lat_host: the limiter core (oversampling + look-ahead); lat_tot adds the true-peak stage
    integer :: factor = 16, cd = 4, la_int = 0, pad = 0, lat_host = 0, d_int = 0, lat_tot = 0
    integer(8) :: wpos = 0_8, lmask = 0_8
    integer :: llen = 0, hpos = 0, hlen = 0, vlen = 0, vpos = 0
    integer :: nch = 2
    ! parameters: targets (written by any thread) and smoothed values
    real(dp) :: target(0:NPARAM-1) = param_def
    real(dp) :: p(0:NPARAM-1) = param_def
    type(iec_cv) :: iec(0:NPARAM-1)
    type(reset556) :: rst
    type(iec_cv) :: soft
    type(chan_t) :: ch(2)
    ! control plane
    type(spindle) :: sp
    type(inverter) :: inv
    type(thermal) :: th
    type(velvet) :: vs, vl                  ! solid and liquid velvets
    real(dp) :: g_sust = 0.0_dp, sust_a = 0.0_dp, load = 0.0_dp
    real(dp) :: rho = 1.0_dp, rho_a = 0.0_dp
    real(dp) :: twin_amt = 0.0_dp, twin_a = 0.0_dp
    real(dp) :: melt_m = 0.0_dp, frac = 0.0_dp, temp = T_COLD, flag = 0.0_dp, rail = 12.0_dp
    real(dp) :: tilt_a = 0.0_dp, tilt_d = 0.0_dp
    real(dp) :: ceil_db = -1.0_dp, ceil_lin = 1.0_dp, ceil_eff_db = -1.05_dp
    real(dp) :: drive = 1.0_dp
    real(dp) :: tau_rel = 0.1_dp, rel_k = 0.0_dp
    integer :: last_rpm = 1, last_seek_w = -1
    real(dp) :: last_r7 = -1.0_dp, last_rail = -1.0_dp
    ! Tier B.  tb_slot / tb_ok / tb_gen belong to the main thread.  The audio thread reads only
    ! tb_pub, one aligned word holding the whole attachment (see core_open_tierb), and owns the rest
    integer :: tb_slot = -1, tb_gen = 0
    logical :: tb_ok = .false., offline = .false.
    integer :: tb_pub = -1, tb_seen = -1    ! -1: none; else tb_gen * TB_MAXSLOT + slot
    integer(c_int64_t) :: ex_k = 0
    integer :: ex_len = 480, ex_cnt = 0
    integer :: tb_miss = 0, tb_hits = 0
    real(dp) :: tbo_last(TB_NOUT) = 0.0_dp  ! last Tier B outputs (held over an isolated late exchange)
    logical :: tbo_have = .false.
    ! host-rate true-peak stage and output meter
    type(tp_stage) :: tp
    type(tp_meter) :: tm
    integer :: dpos = 0                     ! write index of the host-rate rings below
    real(dp) :: tps(0:DMSK) = 1.0_dp        ! true-peak stage gain per frame
    real(dp) :: grr(0:DMSK) = 0.0_dp        ! core gain reduction per frame (dB)
    real(dp), allocatable :: inr(:)         ! input peak per frame (meter alignment, hlen)
    ! meters (block).  m_gr_now drives the control plane (core arm only); m_grd is what the
    ! meters show: core + true-peak stage, aligned with the output frame being metered
    real(dp) :: m_in = 0.0_dp, m_out = 0.0_dp, m_gr = 0.0_dp, m_gr_now = 0.0_dp, m_grd = 0.0_dp
  end type chimera_t

contains

  real(dp) function core_get_param_default(i)
    integer, intent(in) :: i
    core_get_param_default = param_def(i)
  end function

  subroutine core_set_param(c, i, v)
    type(chimera_t), intent(inout) :: c
    integer, intent(in) :: i
    real(dp), intent(in) :: v
    if (i < 0 .or. i >= NPARAM) return
    if (v /= v) return
    c%target(i) = clampd(v, param_min(i), param_max(i))
    if (i == P_RPM .or. i == P_BYPASS .or. i == P_DELTA) c%target(i) = real(nint(c%target(i)), dp)
  end subroutine

  ! attach Tier B from the main thread. The audio thread only reads tb_pub, a single word.
  ! busy: this slot is taken, try another
  logical function core_open_tierb(c, slot, lib_path, busy)
    type(chimera_t), intent(inout) :: c
    integer, intent(in) :: slot
    character(len=*), intent(in) :: lib_path
    logical, intent(out) :: busy
    core_open_tierb = .false.
    busy = .false.
    c%tb_ok = .false.
    if (slot < 0) return
    if (tb_open(slot, lib_path, busy)) then
      c%tb_slot = slot; c%tb_ok = .true.
      c%tb_gen = c%tb_gen + 1
      c%tb_pub = c%tb_gen * TB_MAXSLOT + slot
      core_open_tierb = .true.
    end if
  end function

  ! the audio thread is told first: the slot is withdrawn before it is taken apart
  subroutine core_close_tierb(c)
    type(chimera_t), intent(inout) :: c
    c%tb_pub = -1
    if (c%tb_slot >= 0) call tb_close(c%tb_slot)
    c%tb_slot = -1; c%tb_ok = .false.
  end subroutine

  subroutine core_idle(c)
    type(chimera_t), intent(inout) :: c
    if (c%tb_ok) call tb_pump(c%tb_slot)
  end subroutine

  ! ---------------------------------------------------------------- activation (main thread)
  ! returns the latency in host samples, or -1 if memory could not be had (instance stays inactive)
  integer function core_activate(c, fs, nch)
    type(chimera_t), intent(inout) :: c
    real(dp), intent(in) :: fs
    integer, intent(in) :: nch
    integer :: k, need, total, e1, e2
    core_activate = -1
    c%active = .false.
    c%fs = fs
    c%nch = max(1, min(2, nch))
    call os_init(c%ch(1)%os, fs, e1)
    call os_init(c%ch(2)%os, fs, e2)
    if (e1 /= 0 .or. e2 /= 0) return
    c%factor = c%ch(1)%os%factor
    c%fs_int = fs * c%factor
    c%cd = max(1, c%factor / 4)
    c%d_int = os_delay_int(c%ch(1)%os)
    c%la_int = nint(LOOKAHEAD_S * c%fs_int)
    total = c%d_int + c%la_int
    c%lat_host = (total + c%factor - 1) / c%factor
    c%pad = c%lat_host * c%factor - total
    c%lat_tot = c%lat_host + TP_LA
    ! ring sizes (powers of two for masking)
    need = c%la_int + c%pad + 4
    c%llen = 1
    do while (c%llen < need)
      c%llen = c%llen * 2
    end do
    c%lmask = int(c%llen - 1, 8)
    c%hlen = c%lat_tot + TP_DF + 4
    ! velvets: solid tau 12 ms, liquid tau 30 ms
    call velvet_build(c%vs, fs, 0.012_dp, 0)
    call velvet_build(c%vl, fs, 0.030_dp, 977)
    c%vlen = max(c%vs%len, c%vl%len) + 2
    e1 = 0
    do k = 1, 2
      if (allocated(c%ch(k)%la)) deallocate(c%ch(k)%la)
      if (allocated(c%ch(k)%mr)) deallocate(c%ch(k)%mr)
      if (allocated(c%ch(k)%dq_i)) deallocate(c%ch(k)%dq_i)
      if (allocated(c%ch(k)%dq_v)) deallocate(c%ch(k)%dq_v)
      if (allocated(c%ch(k)%pre)) deallocate(c%ch(k)%pre)
      if (allocated(c%ch(k)%dry)) deallocate(c%ch(k)%dry)
      if (allocated(c%ch(k)%hist)) deallocate(c%ch(k)%hist)
      c%ch(k)%dq_cap = c%la_int + 8
      if (e1 == 0) allocate(c%ch(k)%la(0:c%llen-1), c%ch(k)%mr(0:c%llen-1), stat=e1)
      if (e1 == 0) allocate(c%ch(k)%dq_i(c%ch(k)%dq_cap), c%ch(k)%dq_v(c%ch(k)%dq_cap), stat=e1)
      if (e1 == 0) allocate(c%ch(k)%pre(0:c%hlen-1), c%ch(k)%dry(0:c%hlen-1), &
                            c%ch(k)%hist(0:c%vlen-1), stat=e1)
      call readamp_init(c%ch(k)%ra, fs)
      call servo_init(c%ch(k)%sv, c%fs_int / c%cd)
      call voice_init(c%ch(k)%vo, fs)
    end do
    if (allocated(c%inr)) deallocate(c%inr)
    if (e1 == 0) allocate(c%inr(0:c%hlen-1), stat=e1)
    if (e1 /= 0) return
    call tp_init(c%tp, c%tm, fs)
    c%sust_a = onepole_a(1.5_dp, fs)
    c%rho_a = onepole_a(0.05_dp, fs)
    c%ex_len = nint(TB_DT_EX * fs)
    c%bin_len = max(1, nint(fs * 4.5_dp / 512.0_dp))
    c%active = .true.
    call core_reset(c)
    core_activate = c%lat_tot
  end function core_activate

  ! latency reported to the host: limiter core + true-peak stage
  integer function core_latency(c)
    type(chimera_t), intent(in) :: c
    core_latency = c%lat_tot
  end function core_latency

  subroutine core_deactivate(c)
    type(chimera_t), intent(inout) :: c
    c%active = .false.
  end subroutine

  subroutine core_reset(c)
    type(chimera_t), intent(inout) :: c
    integer :: k, i
    do k = 1, 2
      call os_clear(c%ch(k)%os)
      c%ch(k)%la = 0.0_dp; c%ch(k)%mr = 0.0_dp
      c%ch(k)%dq_h = 1; c%ch(k)%dq_t = 0
      c%ch(k)%pre = 0.0_dp; c%ch(k)%dry = 0.0_dp; c%ch(k)%hist = 0.0_dp
      c%ch(k)%gr = 0.0_dp; c%ch(k)%gain = 1.0_dp; c%ch(k)%fb = 0.0_dp; c%ch(k)%tilt_z = 0.0_dp
      c%ch(k)%attacking = .false.; c%ch(k)%agc_env = 0.0_dp
      c%ch(k)%dl = 0.0_dp
      call servo_detent(c%ch(k)%sv, 0.0_dp)
      call readamp_init(c%ch(k)%ra, c%fs)
      call voice_init(c%ch(k)%vo, c%fs)
    end do
    c%wpos = 0_8; c%hpos = 0; c%vpos = 0
    c%p = c%target
    do i = 0, NPARAM - 1
      call iec_init(c%iec(i), c%fs, c%target(i))
    end do
    call reset_init(c%rst, c%fs)
    call iec_init(c%soft, c%fs, 0.0_dp)
    call spindle_init(c%sp, RPM_SCALE(nint(c%target(P_RPM))))
    call inverter_init(c%inv, c%target(P_INERTIA))
    call thermal_init(c%th)
    c%g_sust = 0.0_dp; c%load = 0.0_dp; c%rho = 1.0_dp; c%twin_amt = 0.0_dp
    c%melt_m = 0.0_dp; c%frac = 0.0_dp; c%temp = T_COLD; c%flag = 0.0_dp; c%rail = 12.0_dp
    c%last_seek_w = -1; c%last_r7 = -1.0_dp; c%last_rail = -1.0_dp
    c%ex_cnt = 0
    ! Tier B keeps its own clock: exchanges continue from where they are (no restart on reset)
    call tp_init(c%tp, c%tm, c%fs)
    c%dpos = 0; c%tps = 1.0_dp; c%grr = 0.0_dp; c%inr = 0.0_dp
    c%bin_cnt = 0; c%b_in = 0.0_dp; c%b_out = 0.0_dp; c%b_gr = 0.0_dp
    ! meter peaks are linear (0 = silence); core_meters converts to dB
    c%m_in = 0.0_dp; c%m_out = 0.0_dp; c%m_gr = 0.0_dp; c%m_gr_now = 0.0_dp; c%m_grd = 0.0_dp
  end subroutine core_reset

  ! ---------------------------------------------------------------- per-block parameter work
  subroutine block_params(c)
    type(chimera_t), intent(inout) :: c
    integer :: w, k
    real(dp) :: m, r7
    ! SEEK window in internal samples (kept one control step short of the fixed buffer)
    w = max(1, min(c%la_int - c%cd + 1, nint(c%p(P_SEEK) * 1.0e-3_dp * c%fs_int)))
    if (w /= c%last_seek_w) then
      do k = 1, 2
        call servo_set(c%ch(k)%sv, real(w, dp) / c%fs_int)
      end do
      c%last_seek_w = w
    end if
    ! RPM switch (discrete): pole-change / inverter-overdrive bends of the spindle drive
    k = nint(c%target(P_RPM))
    if (k /= c%last_rpm) then
      c%sp%rpm_scale = RPM_SCALE(k)
      c%last_rpm = k
    end if
    c%inv%f_top = c%p(P_INERTIA)
    ! MELT state -> SID voice R7 bend and rail headroom (only re-designed when they move)
    m = c%melt_m
    r7 = 10.0e3_dp * 10.0_dp ** m
    if (abs(r7 - c%last_r7) > 50.0_dp .or. abs(c%rail - c%last_rail) > 0.02_dp) then
      do k = 1, 2
        call voice_set(c%ch(k)%vo, r7, c%rail)
      end do
      c%last_r7 = r7; c%last_rail = c%rail
    end if
    ! tilt: SID filter-cap bend; depth up to half the high band (-6 dB shelf) at full MELT
    c%tilt_a = exp(-TWO_PI * min(sidcap_fc(m), 0.45_dp * c%fs) / c%fs)
    c%tilt_d = 0.5_dp * m * c%p(P_MELT) / 100.0_dp
    ! TWIN: depth 0..0.5 of loop gain; reabsorption inertia 200 ms solid -> 50 ms liquid
    c%twin_a = onepole_a(0.2_dp - 0.15_dp * c%frac, c%fs)
    ! release time constant from the inverter frequency: tau = 6 cycles of the output
    c%tau_rel = 6.0_dp / max(c%inv%f, 5.0_dp)
    c%rel_k = 1.0_dp - exp(-real(c%cd, dp) / (c%tau_rel * c%fs_int))
  end subroutine block_params

  ! inbuf, outbuf: (frames, channels). Assumed shape, so gfortran makes no copies
  subroutine core_process(c, inbuf, outbuf, nfr)
    type(chimera_t), intent(inout) :: c
    integer, intent(in) :: nfr
    real(dp), intent(in) :: inbuf(:, :)
    real(dp), intent(inout) :: outbuf(:, :)
    integer :: n, k, j, i, ticks, nc, F, cd, jj, pub, slot
    integer(8) :: idx, ia, im
    real(dp) :: x, pre, a(2), mx, d, mctl(2), tgt, lp, res, vv, acc, wl, ws, y, out, tp, bmix, dmix
    real(dp) :: env, agc, deficit, heat, ss, dt, s_in, s_out, sg, thr
    real(dp) :: tbo(TB_NOUT), tbi(TB_NIN), o2(2), yo(2), ov(2)
    logical :: ok, ulf
    if (.not. c%active) then
      outbuf(1:nfr, 1:2) = inbuf(1:nfr, 1:2)
      return
    end if
    call ieee_get_underflow_mode(ulf)
    call ieee_set_underflow_mode(.false.)      ! flush denormals to zero inside the brain
    nc = c%nch
    F = c%factor
    cd = c%cd
    dt = 1.0_dp / c%fs
    call block_params(c)
    do n = 1, nfr
      ! ---- parameters through the IEC CV lines
      do i = 0, NPARAM - 1
        if (i == P_RPM) cycle
        c%p(i) = iec_step(c%iec(i), c%target(i))
      end do
      c%drive = db_to_lin(18.0_dp * (c%p(P_INPUT) / 100.0_dp) ** 1.35_dp)
      c%ceil_db = c%p(P_CEILING)
      c%ceil_eff_db = c%ceil_db - CEIL_MARGIN_DB
      c%ceil_lin = db_to_lin(c%ceil_db)
      c%twin_amt = c%twin_amt + (1.0_dp - c%twin_a) * (0.5_dp * c%p(P_TWIN) / 100.0_dp - c%twin_amt)
      ss = reset_step(c%rst)
      ! ---- host-rate front end and upsampling
      s_in = 0.0_dp
      do k = 1, nc
        x = sane(inbuf(n, k)) * c%drive
        c%ch(k)%dry(c%hpos) = sane(inbuf(n, k))
        pre = x + c%ch(k)%fb
        ! MELT tilt: pre - d*(pre - LP(pre))
        c%ch(k)%tilt_z = pre + c%tilt_a * (c%ch(k)%tilt_z - pre)
        pre = pre - c%tilt_d * (pre - c%ch(k)%tilt_z)
        lp = readamp_step(c%ch(k)%ra, pre)
        c%ch(k)%pre(c%hpos) = pre
        s_in = max(s_in, abs(pre))
        call os_up(c%ch(k)%os, pre, c%ch(k)%u)
      end do
      c%inr(c%hpos) = s_in
      if (nc == 1) then
        c%ch(2)%u = c%ch(1)%u
      end if
      ! ---- internal rate
      do j = 1, F
        a(1) = abs(c%ch(1)%u(j)); a(2) = abs(c%ch(2)%u(j))
        mx = max(a(1), a(2))
        idx = iand(c%wpos, c%lmask)
        do k = 1, 2
          d = (1.0_dp - c%p(P_LINK) / 100.0_dp) * a(k) + c%p(P_LINK) / 100.0_dp * mx
          call dq_push(c%ch(k), c%wpos, d, c%last_seek_w + cd)
          c%ch(k)%mr(idx) = c%ch(k)%dq_v(c%ch(k)%dq_h)
          c%ch(k)%la(idx) = c%ch(k)%u(j)
        end do
        ! control step every cd internal samples
        if (mod(j, cd) == 0) then
          do k = 1, 2
            ! maximum over [s, s + cd - 1 + W], s = the sample now leaving the look-ahead:
            ! the deque (window W + cd) read at stamp s + cd - 1 + W
            im = iand(c%wpos - int(c%la_int + c%pad - c%last_seek_w - cd + 1, 8), c%lmask)
            mctl(k) = c%ch(k)%mr(im)
            tgt = max(0.0_dp, lin_to_db(mctl(k)) - c%ceil_eff_db)
            if (tgt > c%ch(k)%gr + 1.0e-6_dp) then
              if (.not. c%ch(k)%attacking) then
                call servo_detent(c%ch(k)%sv, c%ch(k)%gr)
                c%ch(k)%attacking = .true.
              end if
              c%ch(k)%gr = max(c%ch(k)%gr, servo_step(c%ch(k)%sv, tgt))
            else
              c%ch(k)%attacking = .false.
              if (c%inv%zone < 8) then
                c%ch(k)%gr = max(tgt, c%ch(k)%gr - c%rel_k * (c%ch(k)%gr - tgt))
              end if
            end if
            c%ch(k)%gain = db_to_lin(-c%ch(k)%gr)
          end do
        end if
        do k = 1, 2
          ia = iand(c%wpos - int(c%la_int + c%pad, 8), c%lmask)
          y = c%ch(k)%la(ia) * c%ch(k)%gain
          y = clampd(y, -c%ceil_lin, c%ceil_lin)            ! internal-rate clamp
          c%ch(k)%y(j) = y
        end do
        c%wpos = c%wpos + 1_8
      end do
      c%m_gr_now = max(c%ch(1)%gr, merge(c%ch(2)%gr, 0.0_dp, nc == 2))
      ! ---- back end
      bmix = c%p(P_BYPASS)
      dmix = c%p(P_DELTA)
      c%dpos = iand(c%dpos + 1, DMSK)
      o2 = 0.0_dp
      do k = 1, nc
        out = os_down(c%ch(k)%os, c%ch(k)%y(1:F))
        o2(k) = out
        i = mod(c%hpos - c%lat_host + c%hlen * 4, c%hlen)
        res = c%ch(k)%pre(i) - out
        ! TWIN: SID voice -> velvet (solid/liquid blend) -> re-injection on the next sample
        vv = voice_step(c%ch(k)%vo, res)
        c%ch(k)%hist(c%vpos) = vv
        acc = 0.0_dp
        ws = 1.0_dp - c%frac; wl = c%frac
        do jj = 1, c%vs%n
          acc = acc + ws * c%vs%w(jj) * c%ch(k)%hist(mod(c%vpos - c%vs%pos(jj) + c%vlen * 8, c%vlen))
        end do
        do jj = 1, c%vl%n
          acc = acc + wl * c%vl%w(jj) * c%ch(k)%hist(mod(c%vpos - c%vl%pos(jj) + c%vlen * 8, c%vlen))
        end do
        c%ch(k)%fb = sane(c%twin_amt * acc)
        ! DELTA monitor with the read amplifier's AGC (target -18 dBFS, up to +24 dB)
        env = c%ch(k)%agc_env
        c%ch(k)%agc_env = max(abs(res), env * (1.0_dp - 1.0_dp / (0.3_dp * c%fs)))
        agc = clampd(0.125_dp / max(c%ch(k)%agc_env, 1.0e-6_dp), 1.0_dp, 16.0_dp)
        c%ch(k)%dl(c%dpos) = clampd(res * agc, -1.0_dp, 1.0_dp)
      end do
      ! ---- host-rate true-peak stage: what the user hears passes here, the twin loop above does
      !      not (its residual stays the core's, so the circuits behave as before).  Everything
      !      mixed with it (DELTA, BYPASS dry) is delayed by the same TP_LA frames.
      thr = c%ceil_lin * TP_THR
      call tp_step(c%tp, o2, nc, thr, yo, sg)
      j = iand(c%dpos - TP_LA, DMSK)
      i = mod(c%hpos - c%lat_tot + c%hlen * 4, c%hlen)
      do k = 1, nc
        out = clampd(yo(k), -c%ceil_lin, c%ceil_lin)        ! final sample clamp (backstop)
        out = (1.0_dp - dmix) * out + dmix * c%ch(k)%dl(j)
        out = (1.0_dp - bmix) * out + bmix * c%ch(k)%dry(i)
        outbuf(n, k) = sane(out * ss)
      end do
      if (nc == 1) outbuf(n, 2) = outbuf(n, 1)
      ! ---- meters, all aligned with the output interval the true-peak meter reads (TP_DF back):
      !      output true peak (8x estimate of what leaves), input peak and gain reduction
      !      (core arm + true-peak stage) of the same audio
      c%tps(c%dpos) = sg
      c%grr(c%dpos) = c%m_gr_now
      ov(1) = outbuf(n, 1); ov(2) = outbuf(n, 2)
      s_out = tp_meter_step(c%tm, ov, nc, min(c%m_out, c%b_out))
      s_in = c%inr(mod(c%hpos - c%lat_tot - TP_DF + c%hlen * 4, c%hlen))
      c%m_grd = c%grr(iand(c%dpos - TP_LA - TP_DF, DMSK))
      sg = c%tps(iand(c%dpos - TP_DF, DMSK))
      if (sg < 1.0_dp) c%m_grd = c%m_grd - lin_to_db(sg)
      c%m_in = max(c%m_in, s_in); c%m_out = max(c%m_out, s_out); c%m_gr = max(c%m_gr, c%m_grd)
      ! ---- meter history bin
      c%b_in = max(c%b_in, s_in); c%b_out = max(c%b_out, s_out); c%b_gr = max(c%b_gr, c%m_grd)
      c%bin_cnt = c%bin_cnt + 1
      if (c%bin_cnt >= c%bin_len) then
        i = int(mod(bin_w(c%id), int(BINRING, c_int64_t)))
        bin_ring(1, i, c%id) = real(lin_to_db(c%b_in), sp)
        bin_ring(2, i, c%id) = real(lin_to_db(c%b_out), sp)
        bin_ring(3, i, c%id) = real(c%b_gr, sp)
        bin_w(c%id) = bin_w(c%id) + 1                     ! publish after the data
        c%bin_cnt = 0; c%b_in = 0.0_dp; c%b_out = 0.0_dp; c%b_gr = 0.0_dp
      end if
      c%hpos = mod(c%hpos + 1, c%hlen)
      c%vpos = mod(c%vpos + 1, c%vlen)
      ! ---- sustained work, bass weighting (read amplifier envelopes)
      c%g_sust = c%m_gr_now + c%sust_a * (c%g_sust - c%m_gr_now)
      c%load = clampd((c%g_sust - 4.0_dp) / 8.0_dp, 0.0_dp, 1.0_dp)
      env = c%ch(1)%ra%envf + merge(c%ch(2)%ra%envf, 0.0_dp, nc == 2)
      if (env > 1.0e-6_dp) then
        tp = (c%ch(1)%ra%env + merge(c%ch(2)%ra%env, 0.0_dp, nc == 2)) / env
        c%rho = tp + c%rho_a * (c%rho - tp)
      end if
      ! ---- control ticks: RAMAC record-start heads clock the Toshiba micro
      ticks = spindle_step(c%sp, dt, c%load)
      do i = 1, ticks
        deficit = c%m_gr_now - c%g_sust
        if (c%m_gr_now > 0.5_dp) deficit = deficit + (1.0_dp - clampd(c%rho, 0.0_dp, 1.0_dp)) * 6.0_dp
        call inverter_tick(c%inv, deficit, c%load)
        c%tau_rel = 6.0_dp / max(c%inv%f, 5.0_dp)
        c%rel_k = 1.0_dp - exp(-real(cd, dp) / (c%tau_rel * c%fs_int))
      end do
      ! ---- Tier B exchange every 10 ms of audio
      c%ex_cnt = c%ex_cnt + 1
      if (c%ex_cnt >= c%ex_len) then
        c%ex_cnt = 0
        heat = (c%p(P_MELT) / 100.0_dp) * 0.969_dp * c%inv%current**2
        call thermal_step(c%th, TB_DT_EX, heat)                  ! Tier A mirror, always
        call thermal_state(c%th, c%temp, c%frac, c%flag)
        c%rail = rail_p12(c%p(P_MELT) / 100.0_dp, c%load)
        pub = c%tb_pub                                    ! one read: the attachment of this exchange
        if (pub /= c%tb_seen) then                        ! attached or detached since the last one
          c%tb_seen = pub; c%ex_k = 0; c%tbo_have = .false.
        end if
        if (pub >= 0) then
          slot = mod(pub, TB_MAXSLOT)
          tbi = [c%load, c%p(P_MELT) / 100.0_dp, max(30.0_dp, min(90.0_dp, c%inv%f))]
          call tb_push(slot, c%ex_k, tbi)
          ok = .false.
          if (c%ex_k >= TB_DELAY) then
            ok = tb_fetch(slot, c%ex_k - TB_DELAY, tbo, merge(10000, 0, c%offline), c%offline)
          end if
          if (ok) then
            c%tbo_last = tbo; c%tbo_have = .true.
            c%tb_hits = c%tb_hits + 1
          else if (c%ex_k >= TB_DELAY) then
            c%tb_miss = c%tb_miss + 1
            ! realtime, the exchange is late (at a chunk change, or the main-thread timer stalled):
            ! hold the last simulated values rather than jumping to the Tier A mirror, for as long
            ! as the slot lives (at most the input ring, 81 s); a dead slot falls back to Tier A
            ok = c%tbo_have .and. tb_alive(slot)
            if (ok) tbo = c%tbo_last
          end if
          if (ok) then
            c%rail = tbo(1); c%temp = tbo(2); c%frac = tbo(3); c%flag = tbo(4)
            c%sp%s = clampd(1.0_dp - tbo(5) / c%sp%ws_unit, 0.0_dp, 0.05_dp)
          end if
          c%ex_k = c%ex_k + 1
        end if
        c%melt_m = 0.5_dp * clampd((c%temp - T_COLD) / (T_MELT - T_COLD), 0.0_dp, 1.0_dp) &
                   + 0.5_dp * c%frac
        call block_params(c)
      end if
    end do
    call ieee_set_underflow_mode(ulf)
  end subroutine core_process

  ! monotonic deque: maximum of d over the last w stamps
  subroutine dq_push(ch, stamp, d, w)
    type(chan_t), intent(inout) :: ch
    integer(8), intent(in) :: stamp
    integer, intent(in) :: w
    real(dp), intent(in) :: d
    integer :: cap
    cap = ch%dq_cap
    ! drop from the back everything not larger than d
    do while (ch%dq_t >= ch%dq_h)
      if (ch%dq_v(1 + mod(ch%dq_t - 1, cap)) > d) exit
      ch%dq_t = ch%dq_t - 1
    end do
    ch%dq_t = ch%dq_t + 1
    ch%dq_v(1 + mod(ch%dq_t - 1, cap)) = d
    ch%dq_i(1 + mod(ch%dq_t - 1, cap)) = stamp
    ! expire from the front
    do while (ch%dq_i(1 + mod(ch%dq_h - 1, cap)) <= stamp - int(w, 8))
      ch%dq_h = ch%dq_h + 1
    end do
    if (ch%dq_h > cap .and. ch%dq_t > cap) then
      ch%dq_h = ch%dq_h - cap; ch%dq_t = ch%dq_t - cap
    end if
  end subroutine dq_push

  subroutine core_meters(c, v)
    type(chimera_t), intent(inout) :: c
    real(dp), intent(out) :: v(8)
    v(1) = c%m_grd                                       ! core arm + true-peak stage
    v(2) = c%m_gr
    v(3) = lin_to_db(c%m_in)
    v(4) = lin_to_db(c%m_out)                            ! host-rate output, 8x true-peak estimate
    v(5) = real(c%lat_tot, dp)
    v(6) = 0.0_dp                                        ! attached AND alive (a dead slot reads 0)
    if (c%tb_ok) then
      if (tb_alive(c%tb_slot)) v(6) = 1.0_dp
    end if
    v(7) = real(c%tb_miss, dp)
    v(8) = 6.0_dp / max(c%inv%f, 5.0_dp) * 1000.0_dp     ! release time constant, ms (A4)
    c%m_in = 0.0_dp; c%m_out = 0.0_dp; c%m_gr = 0.0_dp
  end subroutine core_meters
end module cx_core
