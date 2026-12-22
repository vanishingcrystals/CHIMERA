! half-band oversampling filters (design/halfband_design.py) and the true-peak stage
!
! State arrays are allocatable: fixed-size ones make gfortran put large temporaries on the stack.
module cx_halfband
  use cx_kinds
  implicit none
  private
  public :: hb_stage, os_chain, os_init, os_up, os_down, os_delay_int, os_clear, os_factor_for
  public :: TP_LA, TP_DF, TP_THR, tp_stage, tp_meter, tp_init, tp_step, tp_meter_step

  include 'cx_halfband_coefs.inc'

  integer, parameter :: MAXTAP = 96          ! >= (HB1_N+1)/2

  type :: hb_stage
    integer :: n = 0                         ! full filter length (4m+3)
    integer :: np = 0                        ! taps in the FIR branch
    integer :: dly = 0                       ! delay of the pure-delay branch, in input samples
    real(dp), allocatable :: p(:)            ! FIR branch taps (MAXTAP)
    ! interpolator state: last np inputs (2*MAXTAP, mirrored)
    real(dp), allocatable :: xi(:)
    integer :: wi = 0
    ! decimator state: even and odd input history (2*MAXTAP each, mirrored)
    real(dp), allocatable :: xe(:)
    real(dp), allocatable :: xo(:)
    integer :: wd = 0
  end type hb_stage

  type :: os_chain
    integer :: nst = 0                       ! number of 2x stages
    integer :: factor = 1
    type(hb_stage) :: up(5), dn(5)
    real(dp) :: buf_a(32), buf_b(32)         ! scratch, factor <= 32
  end type os_chain

  ! true-peak stage, at the host rate
  ! Downsampling brings peaks back over CEILING. This estimates the peaks between samples with two
  ! 8x interpolators and the BS.1770-4 filter, and lowers the gain before they arrive.
  ! look-ahead TP_LA = TP_DF + TP_W - 1 + TP_H = 29 samples
  integer, parameter :: TP_R = 8                     ! estimator oversampling
  integer, parameter :: TP_NT = 20                   ! taps per phase: samples p-9 .. p+10
  integer, parameter :: TP_DF = 10                   ! estimator look-ahead (host samples)
  integer, parameter :: TP_W = 16                    ! gain smoothing (moving average) length
  integer, parameter :: TP_H = 4                     ! flat-gain guard around each peak
  integer, parameter :: TP_M = TP_W + 2 * TP_H + 1   ! minimum-hold length (intervals)
  integer, parameter :: TP_LA = TP_DF + TP_W - 1 + TP_H
  integer, parameter :: TP_RING = 64                 ! power of two > TP_LA + TP_DF
  ! 0.03 dB under CEILING. Keep it above the core's target (CEILING - 0.05 dB): otherwise the stage
  ! acts on every limited peak and distorts low tones.
  real(dp), parameter :: TP_THR = 0.99655208013476800_dp
  real(dp), parameter :: TP_REL_S = 0.005_dp
  real(dp), parameter :: TP_BETA(2) = [5.0_dp, 12.0_dp]
  ! ITU-R BS.1770-4 Annex 2, the reference 4x filter: phase j, tap k weighs x[n - k + 1] and
  ! interpolates at (n - 6) + (2j - 1)/8.  Its passband ripple (+0.19 dB around 0.1 fs) reads higher
  ! than the two designs above, so a real dBTP meter needs its own bank.
  integer, parameter :: TP_BN = 12, TP_BP = 4
  real(dp), parameter :: TP_BS(TP_BN, TP_BP) = reshape([ &
     0.0017089843750_dp,  0.0109863281250_dp, -0.0196533203125_dp,  0.0332031250000_dp, &
    -0.0594482421875_dp,  0.1373291015625_dp,  0.9721679687500_dp, -0.1022949218750_dp, &
     0.0476074218750_dp, -0.0266113281250_dp,  0.0148925781250_dp, -0.0083007812500_dp, &
    -0.0291748046875_dp,  0.0292968750000_dp, -0.0517578125000_dp,  0.0891113281250_dp, &
    -0.1665039062500_dp,  0.4650878906250_dp,  0.7797851562500_dp, -0.2003173828125_dp, &
     0.1015625000000_dp, -0.0582275390625_dp,  0.0330810546875_dp, -0.0189208984375_dp, &
    -0.0189208984375_dp,  0.0330810546875_dp, -0.0582275390625_dp,  0.1015625000000_dp, &
    -0.2003173828125_dp,  0.7797851562500_dp,  0.4650878906250_dp, -0.1665039062500_dp, &
     0.0891113281250_dp, -0.0517578125000_dp,  0.0292968750000_dp, -0.0291748046875_dp, &
    -0.0083007812500_dp,  0.0148925781250_dp, -0.0266113281250_dp,  0.0476074218750_dp, &
    -0.1022949218750_dp,  0.9721679687500_dp,  0.1373291015625_dp, -0.0594482421875_dp, &
     0.0332031250000_dp, -0.0196533203125_dp,  0.0109863281250_dp,  0.0017089843750_dp], &
    [TP_BN, TP_BP])
  real(dp), save :: tpc(TP_NT, TP_R - 1, 2)          ! (tap, phase 1..7, window)
  real(dp), save :: tp_csum = 0.0_dp                 ! max over phases of sum |tap|: estimate bound
  logical, save :: tpc_ok = .false.

  type :: tp_stage
    real(dp) :: x(0:2*TP_RING-1, 2) = 0.0_dp         ! host-rate history (mirrored ring)
    real(dp) :: rq(0:TP_RING-1) = 1.0_dp             ! required gain per interval
    real(dp) :: rg(0:TP_RING-1) = 1.0_dp             ! released gain per interval
    integer :: w = 0, nrq = 0, nrg = 0               ! write index; entries < 1 in the windows
    real(dp) :: g = 1.0_dp, rel_a = 0.0_dp
  end type tp_stage

  ! the same estimator on the final output: the meter shows the true peak the user gets
  type :: tp_meter
    real(dp) :: x(0:2*TP_RING-1, 2) = 0.0_dp
    integer :: w = 0
  end type tp_meter

contains

  ! smallest power of two that lifts fs to >= 705.6 kHz (capped at 32)
  integer function os_factor_for(fs)
    real(dp), intent(in) :: fs
    os_factor_for = 1
    do while (fs * os_factor_for < 705600.0_dp - 1.0_dp .and. os_factor_for < 32)
      os_factor_for = os_factor_for * 2
    end do
  end function os_factor_for

  subroutine stage_set(st, h, n, ierr)
    type(hb_stage), intent(inout) :: st
    integer, intent(in) :: n
    real(dp), intent(in) :: h(n)
    integer, intent(out) :: ierr
    integer :: c, j, k
    ierr = 0
    if (.not. allocated(st%p)) allocate(st%p(MAXTAP), stat=ierr)
    if (ierr == 0 .and. .not. allocated(st%xi)) allocate(st%xi(2*MAXTAP), stat=ierr)
    if (ierr == 0 .and. .not. allocated(st%xe)) allocate(st%xe(2*MAXTAP), stat=ierr)
    if (ierr == 0 .and. .not. allocated(st%xo)) allocate(st%xo(2*MAXTAP), stat=ierr)
    if (ierr /= 0) return
    st%n = n
    c = (n - 1) / 2                          ! centre index (0-based), odd for n = 4m+3
    ! even indices form the FIR branch, the centre (odd) is the pure delay branch
    st%p = 0.0_dp
    k = 0
    do j = 0, n - 1, 2
      k = k + 1
      st%p(k) = h(j + 1)
    end do
    st%np = k
    st%dly = (c - 1) / 2                     ! odd branch index of the centre tap
    st%xi = 0.0_dp; st%xe = 0.0_dp; st%xo = 0.0_dp
    st%wi = 0; st%wd = 0
  end subroutine stage_set

  ! ierr /= 0: out of memory (the chain is then unusable)
  subroutine os_init(ch, fs, ierr)
    type(os_chain), intent(inout) :: ch
    real(dp), intent(in) :: fs
    integer, intent(out), optional :: ierr
    integer :: k, e1, e2
    real(dp) :: r
    if (present(ierr)) ierr = 0
    ch%factor = os_factor_for(fs)
    ch%nst = 0
    r = fs
    do while (2 ** ch%nst < ch%factor)
      ch%nst = ch%nst + 1
      k = ch%nst
      if (r < 80000.0_dp) then
        call stage_set(ch%up(k), HB1, HB1_N, e1); call stage_set(ch%dn(k), HB1, HB1_N, e2)
      else if (r < 160000.0_dp) then
        call stage_set(ch%up(k), HB2, HB2_N, e1); call stage_set(ch%dn(k), HB2, HB2_N, e2)
      else if (r < 320000.0_dp) then
        call stage_set(ch%up(k), HB3, HB3_N, e1); call stage_set(ch%dn(k), HB3, HB3_N, e2)
      else
        call stage_set(ch%up(k), HB4, HB4_N, e1); call stage_set(ch%dn(k), HB4, HB4_N, e2)
      end if
      if (e1 /= 0 .or. e2 /= 0) then
        ch%nst = 0; ch%factor = 1
        if (present(ierr)) ierr = 1
        return
      end if
      r = r * 2.0_dp
    end do
  end subroutine os_init

  subroutine os_clear(ch)
    type(os_chain), intent(inout) :: ch
    integer :: k
    do k = 1, ch%nst
      ch%up(k)%xi = 0.0_dp; ch%dn(k)%xe = 0.0_dp; ch%dn(k)%xo = 0.0_dp
      ch%up(k)%wi = 0; ch%dn(k)%wd = 0
    end do
  end subroutine os_clear

  ! total linear-phase delay of up + down chains, in internal (highest-rate) samples
  integer function os_delay_int(ch)
    type(os_chain), intent(in) :: ch
    integer :: k
    os_delay_int = 0
    do k = 1, ch%nst
      ! stage k runs at input rate fs*2^(k-1); its group delay is (n-1)/2 samples at fs*2^k
      os_delay_int = os_delay_int + 2 * ((ch%up(k)%n - 1) / 2) * 2 ** (ch%nst - k)
    end do
  end function os_delay_int

  ! one input sample -> two output samples (gain 2 folded in: 2*h)
  pure subroutine hb_interp(st, x, y0, y1)
    type(hb_stage), intent(inout) :: st
    real(dp), intent(in) :: x
    real(dp), intent(out) :: y0, y1
    integer :: j, idx, np
    real(dp) :: acc
    np = st%np
    st%wi = st%wi + 1
    if (st%wi > np) st%wi = 1
    st%xi(st%wi) = x
    st%xi(st%wi + np) = x                    ! mirrored copy: contiguous window, no modulo
    acc = 0.0_dp
    idx = st%wi + np
    do j = 1, np
      acc = acc + st%p(j) * st%xi(idx - j + 1)
    end do
    y0 = 2.0_dp * acc
    ! pure-delay branch: 2 * 0.5 * x[n - dly]
    y1 = st%xi(idx - st%dly)
  end subroutine hb_interp

  ! two input samples (x0 = v[2n], then x1 = v[2n+1]) -> one output sample
  real(dp) function hb_decim(st, x0, x1)
    type(hb_stage), intent(inout) :: st
    real(dp), intent(in) :: x0, x1
    integer :: j, idx, np
    real(dp) :: acc
    np = st%np
    st%wd = st%wd + 1
    if (st%wd > np) st%wd = 1
    st%xe(st%wd) = x0; st%xe(st%wd + np) = x0
    st%xo(st%wd) = x1; st%xo(st%wd + np) = x1
    idx = st%wd + np
    acc = 0.0_dp
    do j = 1, np
      acc = acc + st%p(j) * st%xe(idx - j + 1)
    end do
    ! even-phase decimation y[n] = (h*v)[2n]: the centre tap meets v[2n-c] = the odd sample of
    ! pair n-(c+1)/2, i.e. dly+1 pairs back.  Each up+down pair then delays by exactly c input
    ! samples, an integer, which keeps the residual (TWIN / DELTA) sample-aligned.
    hb_decim = acc + 0.5_dp * st%xo(idx - st%dly - 1)
  end function hb_decim

  ! host sample -> ch%factor internal samples in out(1:factor)
  subroutine os_up(ch, x, out)
    type(os_chain), intent(inout) :: ch
    real(dp), intent(in) :: x
    real(dp), intent(out) :: out(:)
    integer :: k, n, i
    real(dp) :: y0, y1
    ch%buf_a(1) = x
    n = 1
    do k = 1, ch%nst
      do i = 1, n
        call hb_interp(ch%up(k), ch%buf_a(i), y0, y1)
        ch%buf_b(2*i - 1) = y0
        ch%buf_b(2*i) = y1
      end do
      n = 2 * n
      ch%buf_a(1:n) = ch%buf_b(1:n)
    end do
    out(1:n) = ch%buf_a(1:n)
  end subroutine os_up

  ! ch%factor internal samples -> one host sample
  real(dp) function os_down(ch, x)
    type(os_chain), intent(inout) :: ch
    real(dp), intent(in) :: x(:)
    integer :: k, n, i
    n = ch%factor
    ch%buf_a(1:n) = x(1:n)
    do k = ch%nst, 1, -1
      do i = 1, n / 2
        ch%buf_b(i) = hb_decim(ch%dn(k), ch%buf_a(2*i - 1), ch%buf_a(2*i))
      end do
      n = n / 2
      ch%buf_a(1:n) = ch%buf_b(1:n)
    end do
    os_down = ch%buf_a(1)
  end function os_down

  ! ================================================================== true-peak stage

  ! modified Bessel function I0 (power series; converges for the window arguments used here)
  pure real(dp) function bessel_i0(x)
    real(dp), intent(in) :: x
    real(dp) :: t
    integer :: k
    bessel_i0 = 1.0_dp
    t = 1.0_dp
    do k = 1, 500
      t = t * (0.5_dp * x / real(k, dp))**2
      bessel_i0 = bessel_i0 + t
      if (t < 1.0e-17_dp * bessel_i0) exit
    end do
  end function bessel_i0

  ! 8x interpolator taps: the firwin(161, 1/8, ('kaiser', beta)) * 8 design of scipy's
  ! resample_poly, split into phases; phase j, tap k (sample p+k, k = -9..10) = h(80 + j - 8k)
  subroutine tp_design()
    integer, parameter :: L = 2 * 10 * TP_R + 1, C = 10 * TP_R
    real(dp) :: h(0:L-1), s, a
    integer :: b, i, j, k
    if (tpc_ok) return
    tp_csum = 0.0_dp
    do b = 1, 2
      do i = 0, L - 1
        a = real(i - C, dp) / real(C, dp)                      ! -1 .. 1 across the window
        h(i) = bessel_i0(TP_BETA(b) * sqrt(max(0.0_dp, 1.0_dp - a * a))) / bessel_i0(TP_BETA(b))
        if (i == C) then
          h(i) = h(i) / real(TP_R, dp)
        else
          s = PI * real(i - C, dp) / real(TP_R, dp)
          h(i) = h(i) * sin(s) / (PI * real(i - C, dp))
        end if
      end do
      h = h / sum(h) * real(TP_R, dp)
      do j = 1, TP_R - 1
        do k = -9, 10
          tpc(k + 10, j, b) = h(C + j - TP_R * k)
        end do
        tp_csum = max(tp_csum, sum(abs(tpc(:, j, b))))
      end do
    end do
    do j = 1, TP_BP
      tp_csum = max(tp_csum, sum(abs(TP_BS(:, j))))
    end do
    tpc_ok = .true.
  end subroutine tp_design

  ! (main thread, at activation) also builds the shared taps on first use
  subroutine tp_init(t, m, fs)
    type(tp_stage), intent(inout) :: t
    type(tp_meter), intent(inout) :: m
    real(dp), intent(in) :: fs
    call tp_design()
    t%x = 0.0_dp; t%rq = 1.0_dp; t%rg = 1.0_dp
    t%w = 0; t%nrq = 0; t%nrg = 0; t%g = 1.0_dp
    t%rel_a = 1.0_dp - exp(-1.0_dp / (TP_REL_S * fs))
    m%x = 0.0_dp; m%w = 0
  end subroutine tp_init

  ! true-peak estimate of the interval [p, p+1] (p = newest - TP_DF) of one channel's mirrored
  ! ring, newest sample at index i0.  If even the bound sum|tap| * max|x| stays at or below floor,
  ! the interpolation is skipped and the larger end sample is returned (also <= floor).
  real(dp) function tp_interval(x, i0, floor)
    real(dp), intent(in) :: x(0:)
    integer, intent(in) :: i0
    real(dp), intent(in) :: floor
    integer :: b, j, k, i1
    real(dp) :: mx, acc
    tp_interval = max(abs(x(i0 - TP_DF)), abs(x(i0 - TP_DF + 1)))
    i1 = i0 - TP_NT                          ! x(i1 + k) = sample p - 10 + k, k = 1..20
    mx = 0.0_dp
    do k = 1, TP_NT
      mx = max(mx, abs(x(i1 + k)))
    end do
    if (mx * tp_csum <= floor) return
    do b = 1, 2
      do j = 1, TP_R - 1
        acc = 0.0_dp
        do k = 1, TP_NT
          acc = acc + tpc(k, j, b) * x(i1 + k)
        end do
        tp_interval = max(tp_interval, abs(acc))
      end do
    end do
    do j = 1, TP_BP                          ! tap k weighs sample p + 7 - k (p - 5 .. p + 6)
      acc = 0.0_dp
      do k = 1, TP_BN
        acc = acc + TP_BS(k, j) * x(i1 + 17 - k)
      end do
      tp_interval = max(tp_interval, abs(acc))
    end do
  end function tp_interval

  ! one host frame through the stage: o(1:nc) in; y = the frame TP_LA samples back, with gain s
  ! (linked across channels) applied.  thr = linear threshold (CEILING * TP_THR).
  subroutine tp_step(t, o, nc, thr, y, s)
    type(tp_stage), intent(inout) :: t
    real(dp), intent(in) :: o(2), thr
    integer, intent(in) :: nc
    real(dp), intent(out) :: y(2), s
    integer, parameter :: MSK = TP_RING - 1
    integer :: k, i, i0
    real(dp) :: e, q, m, old
    t%w = iand(t%w + 1, MSK)
    do k = 1, 2
      q = 0.0_dp
      if (k <= nc) q = o(k)
      t%x(t%w, k) = q; t%x(t%w + TP_RING, k) = q
    end do
    i0 = t%w + TP_RING
    e = 0.0_dp
    do k = 1, nc
      e = max(e, tp_interval(t%x(:, k), i0, thr))
    end do
    q = 1.0_dp
    if (e > thr) q = thr / e
    ! required gain, held: m = minimum over the last TP_M intervals
    old = t%rq(iand(t%w - TP_M, MSK))
    if (old < 1.0_dp) t%nrq = t%nrq - 1
    t%rq(t%w) = q
    if (q < 1.0_dp) t%nrq = t%nrq + 1
    m = 1.0_dp
    if (t%nrq > 0) then
      do i = 0, TP_M - 1
        m = min(m, t%rq(iand(t%w - i, MSK)))
      end do
    end if
    ! instant attack, exponential release (snapped to exactly 1 at the end of the release)
    if (t%g < 1.0_dp) then
      t%g = t%g + t%rel_a * (1.0_dp - t%g)
      if (t%g > 1.0_dp - 1.0e-9_dp) t%g = 1.0_dp
    end if
    if (m < t%g) t%g = m
    old = t%rg(iand(t%w - TP_W, MSK))
    if (old < 1.0_dp) t%nrg = t%nrg - 1
    t%rg(t%w) = t%g
    if (t%g < 1.0_dp) t%nrg = t%nrg + 1
    ! moving average of the released gain; exactly 1.0 when all of it is 1.0
    s = 1.0_dp
    if (t%nrg > 0) then
      e = 0.0_dp
      do i = 0, TP_W - 1
        e = e + t%rg(iand(t%w - i, MSK))
      end do
      s = e / real(TP_W, dp)
    end if
    i = t%w + TP_RING - TP_LA
    y(1) = t%x(i, 1) * s
    y(2) = t%x(i, 2) * s
  end subroutine tp_step

  ! final-output meter: true-peak estimate of the interval TP_DF frames back; skipped (returning
  ! a value <= floor) when it cannot exceed floor, the running maximum the caller keeps
  real(dp) function tp_meter_step(m, v, nc, floor)
    type(tp_meter), intent(inout) :: m
    real(dp), intent(in) :: v(2), floor
    integer, intent(in) :: nc
    integer :: k
    m%w = iand(m%w + 1, TP_RING - 1)
    do k = 1, nc
      m%x(m%w, k) = v(k); m%x(m%w + TP_RING, k) = v(k)
    end do
    tp_meter_step = 0.0_dp
    do k = 1, nc
      tp_meter_step = max(tp_meter_step, tp_interval(m%x(:, k), m%w + TP_RING, floor))
    end do
  end function tp_meter_step
end module cx_halfband
