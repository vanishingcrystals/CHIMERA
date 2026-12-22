! Tier A vs ngspice: drives each per-sample circuit model of cx_circuits.F90 with the stimulus its
! netlist used and writes the response to text files in tests/out; compare_circuits.py reads both and
! states the error.  Build and run: see compare_circuits.py (it does both).
program test_circuits
  use cx_kinds
  use cx_circuits
  implicit none
  character(len=*), parameter :: D = 'out/'
  call t_iec(); call t_reset(); call t_voice(); call t_readamp(); call t_servo()
  call t_spindle(); call t_thermal(); call t_rail()
contains

  ! IEC line: the DAC steps of c64_iec_cv.cir (0 -> 5 V at 10 ms, -> 1.25 V at 100 ms), fs 48 kHz
  subroutine t_iec()
    type(iec_cv) :: c
    integer :: n, u
    real(dp) :: t, x, y
    call iec_init(c, 48000.0_dp, 0.0_dp)
    open(newunit=u, file=D//'iec.txt', status='replace')
    do n = 0, 9599
      t = n / 48000.0_dp
      x = merge(5.0_dp, 0.0_dp, t >= 10.0e-3_dp)
      if (t >= 100.0e-3_dp) x = 1.25_dp
      y = iec_step(c, x)
      write(u, '(es16.8e3,1x,es16.8e3)') t, y
    end do
    close(u)
  end subroutine

  ! 556 soft start: first sample above 0 and first sample at unity, fs 44.1 kHz
  subroutine t_reset()
    type(reset556) :: r
    integer :: n, u, n0, n1
    real(dp) :: g
    call reset_init(r, 44100.0_dp)
    n0 = -1; n1 = -1
    do n = 1, 8000
      g = reset_step(r)
      if (n0 < 0 .and. g > 0.0_dp) n0 = n
      if (n1 < 0 .and. g >= 1.0_dp) n1 = n
    end do
    open(newunit=u, file=D//'reset.txt', status='replace')
    write(u, '(a,f10.5,a,f10.5)') 'first_nonzero_ms ', n0 / 44.1_dp, ' unity_ms ', n1 / 44.1_dp
    close(u)
  end subroutine

  ! SID output stage: impulse responses at 192 kHz for R7 = 10k, 22k, 47k, 100k (rail 12 V),
  ! small amplitude so the follower stays linear
  subroutine t_voice()
    type(sid_voice) :: v
    real(dp), parameter :: R7S(4) = [10.0e3_dp, 22.0e3_dp, 47.0e3_dp, 100.0e3_dp]
    character(len=4), parameter :: TAG(4) = ['10k ', '22k ', '47k ', '100k']
    integer, parameter :: N = 2**20
    integer :: k, i, u
    real(dp) :: y
    do k = 1, 4
      call voice_init(v, 192000.0_dp)
      call voice_set(v, R7S(k), 12.0_dp)
      open(newunit=u, file=D//'voice_ir_'//trim(TAG(k))//'.txt', status='replace')
      do i = 0, N - 1
        y = voice_step(v, merge(1.0e-3_dp, 0.0_dp, i == 0)) / 1.0e-3_dp
        write(u, '(es17.9e3)') y
      end do
      close(u)
    end do
  end subroutine

  ! read amplifier coupling network: impulse response at 48 kHz
  subroutine t_readamp()
    type(readamp) :: r
    integer :: i, u
    real(dp) :: y
    call readamp_init(r, 48000.0_dp)
    open(newunit=u, file=D//'readamp_ir.txt', status='replace')
    do i = 0, 2**17 - 1
      y = readamp_step(r, merge(1.0_dp, 0.0_dp, i == 0))
      write(u, '(es17.9e3)') y
    end do
    close(u)
  end subroutine

  ! access servo: the PWL target of ramac_servo.cir, at 1 MHz (the netlist's step) and at
  ! 176.4 kHz (CHIMERA's control rate at 44.1 kHz host rate), SEEK 0.5 / 2 / 5 ms
  subroutine t_servo()
    type(servo) :: s
    real(dp), parameter :: SEEKS(3) = [0.5e-3_dp, 2.0e-3_dp, 5.0e-3_dp]
    real(dp), parameter :: RATES(2) = [1.0e6_dp, 176400.0_dp]
    character(len=4), parameter :: ST(3) = ['0.5m', '2m  ', '5m  ']
    character(len=4), parameter :: RT(2) = ['1M  ', '176k']
    integer :: k, q, i, u, n
    real(dp) :: t, tg, x
    do q = 1, 2
      do k = 1, 3
        call servo_init(s, RATES(q)); call servo_set(s, SEEKS(k))
        n = nint(0.06_dp * RATES(q))
        open(newunit=u, file=D//'servo_'//trim(ST(k))//'_'//trim(RT(q))//'.txt', status='replace')
        do i = 1, n
          t = i / RATES(q)
          tg = 0.0_dp
          if (t > 1.0e-3_dp) tg = 12.0_dp
          if (t > 20.0e-3_dp) tg = 3.0_dp
          if (t > 40.0e-3_dp) tg = 36.0_dp
          x = servo_step(s, tg)
          if (mod(i, max(1, nint(RATES(q) / 200000.0_dp))) == 0) write(u, '(es16.8e3,1x,es16.8e3)') t, x
        end do
        close(u)
      end do
    end do
  end subroutine

  ! spindle: steady speed and record-start pulse rate at zero load, 60 s
  subroutine t_spindle()
    type(spindle) :: p
    integer :: i, u, pulses
    real(dp) :: dt
    call spindle_init(p, 1.0_dp)
    dt = 1.0_dp / 1000.0_dp
    pulses = 0
    do i = 1, 60000
      pulses = pulses + spindle_step(p, dt, 0.0_dp)
    end do
    open(newunit=u, file=D//'spindle.txt', status='replace')
    write(u, '(a,f10.4,a,f10.4,a,f10.3)') 'slip_pct ', 100.0_dp * p%s, ' rpm ', 1200.0_dp * (1.0_dp - p%s), &
      ' pulses_per_s ', pulses / 60.0_dp
    close(u)
  end subroutine

  ! heat path + slug + NTC: 60 W from 1 s to 21 s (toshiba_thermal.cir), 10 ms steps
  subroutine t_thermal()
    type(thermal) :: th
    integer :: i, u
    real(dp) :: t, p, temp, frac, flag
    call thermal_init(th)
    open(newunit=u, file=D//'thermal.txt', status='replace')
    do i = 1, 6000
      t = i * 0.01_dp
      p = merge(60.0_dp, 0.0_dp, t > 1.0_dp .and. t <= 21.0_dp)
      call thermal_step(th, 0.01_dp, p)
      call thermal_state(th, temp, frac, flag)
      write(u, '(4(es16.8e3,1x))') t, temp, frac, flag
    end do
    close(u)
  end subroutine

  ! +12 rail table at off-grid points
  subroutine t_rail()
    integer :: u, i, j
    open(newunit=u, file=D//'rail.txt', status='replace')
    do i = 0, 10
      do j = 0, 4
        write(u, '(3f10.4)') i / 10.0_dp, j / 4.0_dp, rail_p12(i / 10.0_dp, j / 4.0_dp)
      end do
    end do
    close(u)
  end subroutine
end program
