! Tier A: per-sample circuit models. Constants come from the netlists in 02_circuits/spice.
!
!   iec_cv     C64 serial line          parameter smoothing
!   reset556   C64 power-on reset       fade-in
!   sid_voice  C64 SID output stage     TWIN
!   sidcap     SID filter capacitor     MELT tilt
!   rail       C64 +12 V supply         TWIN headroom
!   readamp    RAMAC read amplifier     sensing, LINK
!   servo      RAMAC access servo       attack
!   spindle    RAMAC motor              control tick, RPM
!   velvet     RAMAC clock oscillators  TWIN diffusion
!   inverter   Toshiba inverter         release
!   thermal    Toshiba heat path        MELT
module cx_circuits
  use cx_kinds
  implicit none
  private
  public :: iec_cv, iec_init, iec_step
  public :: reset556, reset_init, reset_step
  public :: sid_voice, voice_init, voice_set, voice_step
  public :: readamp, readamp_init, readamp_step
  public :: servo, servo_init, servo_set, servo_step, servo_detent
  public :: spindle, spindle_init, spindle_step
  public :: inverter, inverter_init, inverter_tick, INV_ITAB
  public :: thermal, thermal_init, thermal_step, thermal_state
  public :: rail_p12
  public :: velvet, velvet_build
  public :: sidcap_fc
  public :: T_COLD, T_MELT

  ! ------------------------------------------------------------------ C64: IEC CV line
  type :: iec_cv
    real(dp) :: a = 0.0_dp, y = 0.0_dp
  end type
  ! ngspice c64_iec_cv.cir: tau = (3.3k || 100k) * 4.7u = 15.009 ms
  real(dp), parameter :: IEC_TAU = 15.0087e-3_dp

  ! ------------------------------------------------------------------ C64: 556 reset
  type :: reset556
    real(dp) :: t = 0.0_dp, dt = 0.0_dp
    logical :: released = .false.
  end type
  ! ngspice c64_reset556.cir: R34 1k, R50 100k -> /RESET released at 11.4912 ms
  real(dp), parameter :: RESET_T = 11.4912e-3_dp

  ! ------------------------------------------------------------------ C64: SID output stage
  type :: sid_voice
    real(dp) :: fs = 48000.0_dp
    real(dp) :: g = 1.0_dp                    ! passband gain (linear)
    real(dp) :: b0 = 0.0_dp, b1 = 0.0_dp, a1 = 0.0_dp      ! low-pass (R7, C37)
    real(dp) :: h0 = 0.0_dp, ha1 = 0.0_dp                  ! high-pass (C13 into the load)
    real(dp) :: xl = 0.0_dp, yl = 0.0_dp, xh = 0.0_dp, yh = 0.0_dp
    real(dp) :: clip_pos = 4.0_dp, clip_neg = 3.0_dp       ! follower headroom, full-scale units
  end type
  ! ngspice c64_sid_out.cir (Tier C): R7 -> (gain at 1 kHz dB, -3 dB high, -3 dB low, Ve DC)
  real(dp), parameter :: VOICE_R7(4)  = [10.0e3_dp, 22.0e3_dp, 47.0e3_dp, 100.0e3_dp]
  real(dp), parameter :: VOICE_G(4)   = [-1.40265_dp, -2.01192_dp, -3.22982_dp, -5.51816_dp]
  real(dp), parameter :: VOICE_FHI(4) = [16661.4_dp, 8207.29_dp, 4505.69_dp, 2865.59_dp]
  real(dp), parameter :: VOICE_FLO(4) = [1.58118_dp, 1.55583_dp, 1.48639_dp, 1.34319_dp]
  real(dp), parameter :: VOICE_VE(4)  = [4.52125_dp, 4.25682_dp, 3.79290_dp, 3.07494_dp]
  ! SID full scale: 3 V p-p (datasheet) -> 1.5 V peak = 1.0 in CHIMERA's residual units
  real(dp), parameter :: SID_FS_V = 1.5_dp

  ! ------------------------------------------------------------------ IBM 350: read amplifier
  type :: readamp
    real(dp) :: c1 = 0.0_dp, c2 = 0.0_dp          ! bilinear 1st-order HPF coefficients
    real(dp) :: s1(2, 2) = 0.0_dp                  ! (stage, x/y) state
    real(dp) :: hold_a = 0.0_dp
    real(dp) :: env = 0.0_dp                       ! own-channel envelope (HPF)
    real(dp) :: envf = 0.0_dp                      ! full-band envelope
  end type
  ! coupling: two buffered RC stages 0.1u / 20.6k = 77.26 Hz each -> 120.05 Hz (ngspice)
  real(dp), parameter :: RA_FC1 = 1.0_dp / (TWO_PI * 20.6e3_dp * 0.1e-6_dp)
  real(dp), parameter :: RA_HOLD_TAU = 0.1e-6_dp * 100.0e3_dp     ! AGC capacitor 0.1u, 100k

  ! ------------------------------------------------------------------ IBM 350: access servo
  type :: servo
    real(dp) :: wn = 4000.0_dp, kp = 3.125_dp, g = 0.0_dp, kt = 0.0_dp
    real(dp) :: tauc = 50.0e-6_dp, ac = 0.0_dp, dt = 0.0_dp
    real(dp) :: i = 0.0_dp, w = 0.0_dp, x = 0.0_dp      ! clutch current, arm speed, position (dB)
    integer  :: nsub = 1                                 ! sub-steps per control sample
    real(dp) :: h = 0.0_dp                               ! sub-step, s
  end type
  real(dp), parameter :: SERVO_SPAN = 48.0_dp, SERVO_VPOT = 150.0_dp, SERVO_VSAT = 60.0_dp

  ! ------------------------------------------------------------------ IBM 350: spindle
  type :: spindle
    real(dp) :: s = 0.0092_dp            ! slip
    real(dp) :: theta = 0.0_dp           ! angle within one fifth of a revolution, rad
    real(dp) :: ws_unit = 125.66370614359172_dp   ! 1200 rpm synchronous, rad/s
    real(dp) :: rpm_scale = 1.0_dp       ! 1, 3, 6 (pole-change and inverter bends)
  end type
  ! ngspice ramac_motor.cir near synchronism at 220 V: T = 266.5*s - 0.198 N*m; J = 4.83 kg m^2;
  ! load 2.281 N*m gives the measured 0.92 % slip.
  real(dp), parameter :: SP_K1 = 266.5_dp, SP_K0 = -0.198_dp, SP_J = 4.83_dp, SP_TL = 2.281_dp

  ! ------------------------------------------------------------------ Toshiba: inverter + micro
  type :: inverter
    real(dp) :: f = 60.0_dp              ! actual output frequency, Hz
    real(dp) :: f_cap = 90.0_dp          ! peak-current release cap
    real(dp) :: f_top = 60.0_dp          ! INERTIA (zone a frequency)
    integer  :: zone = 8                 ! 1..8 = a..h
    integer  :: zone_age = 0             ! ticks spent in this zone (time element)
    integer  :: shift = 0                ! bands the zone boundaries have moved (0..2)
    integer  :: pause = 0                ! ticks left on a pause platform
    real(dp) :: current = 0.0_dp         ! inverter input current, A
  end type
  ! zone ladder of Toshiba Review 37-7 Fig. 4, as fractions of the top frequency
  real(dp), parameter :: ZONE_FRAC(8) = [90.0_dp, 80.0_dp, 70.0_dp, 60.0_dp, 50.0_dp, 40.0_dp, &
                                         30.0_dp, 0.0_dp] / 90.0_dp
  ! inverter input current at full load (ngspice toshiba_inverter.cir): 30/60/90 Hz
  real(dp), parameter :: INV_ITAB(3) = [4.06586_dp, 6.72604_dp, 7.86943_dp]
  real(dp), parameter :: I_RELEASE = 7.0_dp, I_KEEP = 6.5_dp    ! speed-down / speed-keep lines

  ! ------------------------------------------------------------------ Toshiba + Red Mercury thermal
  real(dp), parameter :: T_COLD = 225.65_dp, T_MELT = 235.65_dp
  type :: thermal
    real(dp) :: ths = T_COLD             ! heatsink, K
    real(dp) :: h = 0.0_dp               ! slug enthalpy above the cold state, J
    real(dp) :: flag = 0.0_dp            ! micro's melt flag (filtered)
  end type
  real(dp), parameter :: TH_CHS = 20.0_dp, TH_RHS = 3.0_dp, TH_RLK = 0.1_dp, TH_RCP = 0.5_dp
  real(dp), parameter :: TH_CS = 20.2_dp * 0.14_dp, TH_HL = 20.2_dp * 11.4_dp
  real(dp), parameter :: TH_H1 = 20.2_dp * 0.14_dp * 10.0_dp
  real(dp), parameter :: SH_A = 1.246302e-03_dp, SH_B = 2.195715e-04_dp, SH_C = 1.097619e-07_dp

  ! ------------------------------------------------------------------ velvet (twin oscillators)
  integer, parameter :: VMAX = 256
  type :: velvet
    integer :: n = 0
    integer :: pos(VMAX) = 0             ! tap positions, host samples
    real(dp) :: w(VMAX) = 0.0_dp         ! signed, decaying weights
    integer :: len = 1
  end type

contains

  ! ================================================================== IEC CV line
  subroutine iec_init(c, fs, y0)
    type(iec_cv), intent(inout) :: c
    real(dp), intent(in) :: fs, y0
    c%a = onepole_a(IEC_TAU, fs); c%y = y0
  end subroutine
  real(dp) function iec_step(c, x)
    type(iec_cv), intent(inout) :: c
    real(dp), intent(in) :: x
    c%y = x + c%a * (c%y - x)
    iec_step = c%y
  end function

  ! ================================================================== 556 reset
  subroutine reset_init(r, fs)
    type(reset556), intent(inout) :: r
    real(dp), intent(in) :: fs
    r%t = 0.0_dp; r%dt = 1.0_dp / fs; r%released = .false.
  end subroutine
  ! output gain for the activation soft start: 0 while /RESET is held low, then a 33 ms
  ! raised-cosine rise (the 10-90 % time of the IEC line's 15 ms RC is 2.2*tau = 33 ms; an RC
  ! never reaches unity, the raised cosine does, so the brain is bit-exact once it has risen)
  real(dp) function reset_step(r)
    type(reset556), intent(inout) :: r
    real(dp), parameter :: RISE = 0.033_dp
    if (.not. r%released) then
      r%t = r%t + r%dt
      if (r%t >= RESET_T + RISE) r%released = .true.
    end if
    if (r%released) then
      reset_step = 1.0_dp
    else if (r%t < RESET_T) then
      reset_step = 0.0_dp
    else
      reset_step = 0.5_dp - 0.5_dp * cos(PI * (r%t - RESET_T) / RISE)
    end if
  end function

  ! ================================================================== SID output stage
  subroutine voice_init(v, fs)
    type(sid_voice), intent(inout) :: v
    real(dp), intent(in) :: fs
    v%fs = fs
    v%xl = 0.0_dp; v%yl = 0.0_dp; v%xh = 0.0_dp; v%yh = 0.0_dp
    call voice_set(v, 10.0e3_dp, 12.0_dp)
  end subroutine

  ! R7 (ohm) and the +12 rail (V) -> filter coefficients and follower headroom
  subroutine voice_set(v, r7, v12)
    type(sid_voice), intent(inout) :: v
    real(dp), intent(in) :: r7, v12
    real(dp) :: lr, gdb, fhi, flo, ve, k
    integer :: i
    lr = log(clampd(r7, VOICE_R7(1), VOICE_R7(4)))
    i = 1
    do while (i < 3 .and. lr > log(VOICE_R7(i + 1)))
      i = i + 1
    end do
    k = (lr - log(VOICE_R7(i))) / (log(VOICE_R7(i + 1)) - log(VOICE_R7(i)))
    gdb = VOICE_G(i) + k * (VOICE_G(i + 1) - VOICE_G(i))
    fhi = exp(log(VOICE_FHI(i)) + k * (log(VOICE_FHI(i + 1)) - log(VOICE_FHI(i))))
    flo = VOICE_FLO(i) + k * (VOICE_FLO(i + 1) - VOICE_FLO(i))
    ve  = VOICE_VE(i) + k * (VOICE_VE(i + 1) - VOICE_VE(i))
    ! ngspice measured the corners 3 dB below the 1 kHz gain, which already carries the low-pass's
    ! droop; for a first-order pole fp that point sits at fhi^2 = fp^2 + 2*(1 kHz)^2
    fhi = sqrt(max(fhi * fhi - 2.0e6_dp, 1.0e6_dp))
    ! flat passband gain = the 1 kHz gain with that droop taken out
    v%g = db_to_lin(gdb) * sqrt(1.0_dp + (1000.0_dp / fhi)**2)
    ! bilinear low-pass with pre-warp (capped below Nyquist)
    k = tan(PI * min(fhi, 0.45_dp * v%fs) / v%fs)
    v%b0 = k / (1.0_dp + k); v%b1 = v%b0; v%a1 = (k - 1.0_dp) / (k + 1.0_dp)
    k = tan(PI * flo / v%fs)
    v%h0 = 1.0_dp / (1.0_dp + k); v%ha1 = (k - 1.0_dp) / (k + 1.0_dp)
    ! Q8 emitter follower: up to the rail less ~0.9 V, down to cut-off at 0 V (R38 to ground)
    v%clip_pos = max(0.05_dp, (v12 - 0.9_dp - ve) / SID_FS_V)
    v%clip_neg = max(0.05_dp, ve / SID_FS_V)
  end subroutine

  real(dp) function voice_step(v, x)
    type(sid_voice), intent(inout) :: v
    real(dp), intent(in) :: x
    real(dp) :: y, th
    ! low-pass (R7, C37) -- the base node
    y = v%b0 * x + v%b1 * v%xl - v%a1 * v%yl
    v%xl = x; v%yl = y
    ! follower headroom: soft limit, asymmetric (only reached with a starved rail)
    th = merge(v%clip_pos, v%clip_neg, y >= 0.0_dp)
    y = th * tanh(y / th)
    ! high-pass (C13 into the load) and gain
    voice_step = v%g * v%h0 * (y - v%xh) - v%ha1 * v%yh
    v%xh = y; v%yh = voice_step
  end function

  ! ================================================================== read amplifier
  subroutine readamp_init(r, fs)
    type(readamp), intent(inout) :: r
    real(dp), intent(in) :: fs
    real(dp) :: k
    k = tan(PI * RA_FC1 / fs)
    r%c1 = 1.0_dp / (1.0_dp + k)              ! y = c1*(x - x1) - c2*y1
    r%c2 = (k - 1.0_dp) / (k + 1.0_dp)
    r%s1 = 0.0_dp
    r%hold_a = onepole_a(RA_HOLD_TAU, fs)
    r%env = 0.0_dp; r%envf = 0.0_dp
  end subroutine

  ! one host sample; returns the high-passed signal, updates the hold envelopes
  real(dp) function readamp_step(r, x)
    type(readamp), intent(inout) :: r
    real(dp), intent(in) :: x
    real(dp) :: y1, y2, a
    y1 = r%c1 * (x - r%s1(1, 1)) - r%c2 * r%s1(1, 2)
    r%s1(1, 1) = x; r%s1(1, 2) = y1
    y2 = r%c1 * (y1 - r%s1(2, 1)) - r%c2 * r%s1(2, 2)
    r%s1(2, 1) = y1; r%s1(2, 2) = y2
    ! push-pull outputs + cathode follower into the hold capacitor: instant charge, RC discharge
    a = abs(y2)
    r%env = max(a, r%hold_a * r%env)
    r%envf = max(abs(x), r%hold_a * r%envf)
    readamp_step = y2
  end function

  ! ================================================================== access servo
  subroutine servo_init(s, fs_int)
    type(servo), intent(inout) :: s
    real(dp), intent(in) :: fs_int
    s%dt = 1.0_dp / fs_int
    s%i = 0.0_dp; s%w = 0.0_dp; s%x = 0.0_dp
    call servo_set(s, 2.0e-3_dp)
  end subroutine

  ! SEEK window (s): wn = 8/SEEK, zeta = 1, clutch coil tau = SEEK/40 (ngspice ramac_servo.cir)
  subroutine servo_set(s, seek)
    type(servo), intent(inout) :: s
    real(dp), intent(in) :: seek
    s%wn = 8.0_dp / seek
    s%kp = SERVO_VPOT / SERVO_SPAN
    s%g = s%wn * s%wn / s%kp
    s%kt = 2.0_dp * s%wn / s%g
    s%tauc = seek / 40.0_dp
    ! keep wn*h <= 0.05 so the semi-implicit integrator tracks the netlist's settling to ~1 %
    ! (one sub-step at 1 MHz; two at 176.4 kHz with SEEK 0.5 ms)
    s%nsub = max(1, ceiling(s%wn * s%dt / 0.05_dp))
    s%h = s%dt / s%nsub
    s%ac = 1.0_dp - exp(-s%h / s%tauc)
  end subroutine

  ! drive the arm (gain reduction, dB) toward target; one internal sample
  real(dp) function servo_step(s, target)
    type(servo), intent(inout) :: s
    real(dp), intent(in) :: target
    real(dp) :: vw, vt, va
    integer :: k
    do k = 1, s%nsub
      vw = s%kp * (target - s%x)             ! wiper: 150 V across the span, tap = target
      vt = s%kt * s%w                        ! tachometer, opposing
      va = clampd(vw - vt, -SERVO_VSAT, SERVO_VSAT)
      s%i = s%i + s%ac * (va - s%i)          ! clutch coil L/R
      s%w = s%w + s%g * s%i * s%h            ! semi-implicit: speed first, then position
      s%x = s%x + s%w * s%h
    end do
    servo_step = s%x
  end function

  ! null detector -> detent air: the arm is locked where it is, clutches de-energised
  subroutine servo_detent(s, x)
    type(servo), intent(inout) :: s
    real(dp), intent(in) :: x
    s%x = x; s%w = 0.0_dp; s%i = 0.0_dp
  end subroutine

  ! ================================================================== spindle
  subroutine spindle_init(p, rpm_scale)
    type(spindle), intent(inout) :: p
    real(dp), intent(in) :: rpm_scale
    p%s = 0.0092_dp; p%theta = 0.0_dp; p%rpm_scale = rpm_scale
  end subroutine

  ! advance by dt; load 0..1; returns the number of record-start pulses (5 per revolution)
  integer function spindle_step(p, dt, load)
    type(spindle), intent(inout) :: p
    real(dp), intent(in) :: dt, load
    real(dp) :: te, tl, w
    ! per-unit slip dynamics are kept identical at every RPM setting (same J*ws/k1 = 2.28 s)
    te = SP_K1 * p%s + SP_K0
    tl = SP_TL * (1.0_dp + 0.6_dp * clampd(load, 0.0_dp, 1.0_dp))
    p%s = p%s - dt * (te - tl) / (SP_J * p%ws_unit)
    p%s = clampd(p%s, 0.0_dp, 0.05_dp)
    w = p%ws_unit * p%rpm_scale * (1.0_dp - p%s)
    p%theta = p%theta + w * dt
    spindle_step = 0
    do while (p%theta >= TWO_PI / 5.0_dp)
      p%theta = p%theta - TWO_PI / 5.0_dp
      spindle_step = spindle_step + 1
    end do
  end function

  ! ================================================================== Toshiba inverter / micro
  subroutine inverter_init(v, f_top)
    type(inverter), intent(inout) :: v
    real(dp), intent(in) :: f_top
    v%f_top = f_top; v%f = 0.5_dp * f_top; v%f_cap = f_top
    v%zone = 8; v%zone_age = 0; v%shift = 0; v%pause = 0; v%current = 0.0_dp
  end subroutine

  ! one control tick. deficit_db: gain reduction above its average; load: 0..1
  subroutine inverter_tick(v, deficit_db, load)
    type(inverter), intent(inout) :: v
    real(dp), intent(in) :: deficit_db, load
    integer :: z, newz
    real(dp) :: e, f_cmd, i_full, step
    ! zone from the deficit: Toshiba bands of 0.5 K from -2.5 K to +0.5 K, read here as 1 dB
    ! bands from 5 dB down to -1 dB; the time element moves the boundaries up by whole bands
    e = deficit_db - real(v%shift, dp)
    if (e > 5.0_dp) then
      newz = 1
    else if (e > -1.0_dp) then
      newz = 2 + int(floor(5.0_dp - e))
      newz = min(newz, 7)
    else
      newz = 8
    end if
    if (newz == v%zone) then
      v%zone_age = v%zone_age + 1
      ! time element: after 0.4 s of audio in one zone the boundaries step up one band (max 2)
      if (v%zone_age >= 40 .and. v%shift < 2 .and. v%zone < 8) then
        v%shift = v%shift + 1; v%zone_age = 0
      end if
    else
      if (newz < v%zone) v%shift = 0       ! a colder room resets the time element
      v%zone = newz; v%zone_age = 0
    end if
    z = v%zone
    f_cmd = ZONE_FRAC(z) * v%f_top
    ! peak-current release (SVM-05019 Fig. 6-2-3: speed down above, keep between the lines)
    if (v%f <= 30.0_dp) then
      i_full = INV_ITAB(1)
    else if (v%f <= 60.0_dp) then
      i_full = INV_ITAB(1) + (v%f - 30.0_dp) / 30.0_dp * (INV_ITAB(2) - INV_ITAB(1))
    else
      i_full = INV_ITAB(2) + (v%f - 60.0_dp) / 30.0_dp * (INV_ITAB(3) - INV_ITAB(2))
    end if
    v%current = clampd(load, 0.0_dp, 1.0_dp) * i_full
    if (v%current > I_RELEASE) then
      v%f_cap = max(30.0_dp * v%f_top / 90.0_dp, v%f_cap - 1.0_dp)   ! "little by little"
    else if (v%current <= I_KEEP) then
      v%f_cap = min(v%f_top, v%f_cap + 1.0_dp)
    end if
    f_cmd = min(f_cmd, v%f_cap)
    ! ramp: down freely (2 Hz per tick); up through pause platforms at every ladder frequency
    if (z == 8) then
      return                                 ! STOP: the inverter holds; release is suspended
    end if
    if (v%pause > 0) then
      v%pause = v%pause - 1
      return
    end if
    step = 2.0_dp
    if (f_cmd > v%f) then
      v%f = min(f_cmd, v%f + step)
      if (any(abs(v%f - ZONE_FRAC(1:7) * v%f_top) < 0.5_dp * step) .and. v%f < f_cmd) v%pause = 3
    else
      v%f = max(f_cmd, v%f - step)
    end if
  end subroutine

  ! ================================================================== thermal (Tier A mirror)
  subroutine thermal_init(t)
    type(thermal), intent(inout) :: t
    t%ths = T_COLD; t%h = 0.0_dp; t%flag = 0.0_dp
  end subroutine

  pure real(dp) function slug_temp(h)
    real(dp), intent(in) :: h
    if (h < TH_H1) then
      slug_temp = T_COLD + h / TH_CS
    else if (h < TH_H1 + TH_HL) then
      slug_temp = T_MELT
    else
      slug_temp = T_MELT + (h - TH_H1 - TH_HL) / TH_CS
    end if
  end function

  ! advance by dt with heat input p (W); sub-stepped for stability (the slug's tau is ~1.4 s)
  subroutine thermal_step(t, dt, p)
    type(thermal), intent(inout) :: t
    real(dp), intent(in) :: dt, p
    integer :: k, nsub
    real(dp) :: h, trm, qlk, qcp, qhs, vs, rn
    nsub = max(1, ceiling(dt / 1.0e-3_dp))
    h = dt / nsub
    do k = 1, nsub
      trm = slug_temp(t%h)
      qlk = (t%ths - trm) / TH_RLK
      qcp = (trm - T_COLD) / TH_RCP
      qhs = (t%ths - T_COLD) / TH_RHS
      t%ths = t%ths + h * (p - qlk - qhs) / TH_CHS
      t%h = max(0.0_dp, t%h + h * (qlk - qcp))
    end do
    ! NTC (Steinhart-Hart fit of the Toshiba table) in a 300k divider, comparator with a hold band
    rn = ntc_r(slug_temp(t%h))
    vs = 5.0_dp * rn / (rn + 300.0e3_dp)
    if (vs < 2.545_dp) then
      t%flag = 1.0_dp
    else if (vs > 2.616_dp) then
      t%flag = 0.0_dp
    end if
  end subroutine

  ! temperature (K), liquid fraction 0..1, flag
  subroutine thermal_state(t, temp, frac, flag)
    type(thermal), intent(in) :: t
    real(dp), intent(out) :: temp, frac, flag
    temp = slug_temp(t%h)
    frac = clampd((t%h - TH_H1) / TH_HL, 0.0_dp, 1.0_dp)
    flag = t%flag
  end subroutine

  pure real(dp) function ntc_r(tk)
    real(dp), intent(in) :: tk
    real(dp) :: x, y
    x = (SH_A - 1.0_dp / tk) / (2.0_dp * SH_C)
    y = sqrt((SH_B / (3.0_dp * SH_C))**3 + x * x)
    ntc_r = exp(sign(abs(y - x)**(1.0_dp/3.0_dp), y - x) - sign(abs(y + x)**(1.0_dp/3.0_dp), y + x))
  end function

  ! C64 +12 V rail, table from 02_circuits/analysis/rail_table.py
  pure real(dp) function rail_p12(melt, load)
    real(dp), intent(in) :: melt, load
    real(dp), parameter :: RM(7) = [0.0_dp, 0.5_dp, 0.6_dp, 0.7_dp, 0.8_dp, 0.9_dp, 1.0_dp]
    real(dp), parameter :: RL(5) = [0.0_dp, 0.25_dp, 0.5_dp, 0.75_dp, 1.0_dp]
    real(dp), parameter :: RT(7, 5) = reshape([ &
      11.9992_dp, 11.9993_dp, 11.9993_dp, 11.9993_dp, 11.9993_dp, 11.9993_dp, 11.9848_dp, &
      11.9991_dp, 11.9991_dp, 11.9991_dp, 11.9991_dp, 11.9991_dp, 11.8605_dp, 11.2100_dp, &
      11.9990_dp, 11.9990_dp, 11.9990_dp, 11.9990_dp, 11.7612_dp, 10.9790_dp, 10.1518_dp, &
      11.9989_dp, 11.9989_dp, 11.9989_dp, 11.7564_dp, 10.9200_dp, 10.0094_dp,  9.1010_dp, &
      11.9988_dp, 11.9988_dp, 11.8268_dp, 11.0211_dp, 10.0293_dp,  9.0380_dp,  8.0458_dp], [7, 5])
    real(dp) :: m, l, fm, fl
    integer :: i, j
    m = clampd(melt, 0.0_dp, 1.0_dp); l = clampd(load, 0.0_dp, 1.0_dp)
    i = 1
    do while (i < 6 .and. m > RM(i + 1))
      i = i + 1
    end do
    j = 1
    do while (j < 4 .and. l > RL(j + 1))
      j = j + 1
    end do
    fm = (m - RM(i)) / (RM(i + 1) - RM(i)); fl = (l - RL(j)) / (RL(j + 1) - RL(j))
    rail_p12 = (1.0_dp - fm) * ((1.0_dp - fl) * RT(i, j) + fl * RT(i, j + 1)) &
             + fm * ((1.0_dp - fl) * RT(i + 1, j) + fl * RT(i + 1, j + 1))
  end function

  ! velvet noise: two oscillators switched by the SID noise register (23 bits, taps 22 and 17).
  ! Each upward crossing gives one impulse, signed by the current bit.
  subroutine velvet_build(v, fs, tau, seed_skip)
    type(velvet), intent(inout) :: v
    real(dp), intent(in) :: fs, tau
    integer, intent(in) :: seed_skip
    integer(8) :: lfsr
    integer :: k, b, n
    real(dp) :: fosc, tb, t_next_bit, t_cross, tl, e
    fosc = 90909.0909_dp / 45.0_dp
    tb = 1.0_dp / fosc
    tl = min(5.0_dp * tau, 0.12_dp)
    lfsr = int(z'7FFFF8', 8)
    do k = 1, seed_skip
      lfsr = lfsr_next(lfsr)
    end do
    n = 0
    t_cross = 0.5_dp * tb
    t_next_bit = tb
    e = 0.0_dp
    do while (t_cross < tl .and. n < VMAX)
      ! read bits arriving before the next crossing may restart the clock
      do while (t_next_bit < t_cross)
        lfsr = lfsr_next(lfsr)
        b = int(iand(ishft(lfsr, -22), 1_8))
        if (b == 1) t_cross = t_next_bit + 0.5_dp * tb    ! restart at mid-point, heading down
        t_next_bit = t_next_bit + tb * 1.37_dp            ! read bits are not on the clock grid
      end do
      if (t_cross >= tl) exit
      n = n + 1
      v%pos(n) = nint(t_cross * fs)
      b = int(iand(lfsr, 1_8))
      v%w(n) = merge(1.0_dp, -1.0_dp, b == 1) * exp(-t_cross / tau)
      e = e + v%w(n)**2
      t_cross = t_cross + tb
    end do
    v%n = n
    if (n > 0 .and. e > 0.0_dp) v%w(1:n) = v%w(1:n) / sqrt(e)
    v%len = maxval(v%pos(1:max(n,1))) + 1
  end subroutine

  pure integer(8) function lfsr_next(r)
    integer(8), intent(in) :: r
    integer(8) :: bit
    bit = iand(ieor(ishft(r, -22), ishft(r, -17)), 1_8)
    lfsr_next = ior(iand(ishft(r, 1), int(z'7FFFFF', 8)), bit)
  end function

  ! ================================================================== SID filter cap bend
  ! FCmax = 2.6e-5 / C (MOS 6581 datasheet); C slides 470 pF -> 10 nF with m in 0..1
  pure real(dp) function sidcap_fc(m)
    real(dp), intent(in) :: m
    real(dp) :: c
    c = 470.0e-12_dp * (10.0e-9_dp / 470.0e-12_dp) ** clampd(m, 0.0_dp, 1.0_dp)
    sidcap_fc = 2.6e-5_dp / c
  end function
end module cx_circuits
