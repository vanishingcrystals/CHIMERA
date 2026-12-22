! oversampling chain test: impulse delay, passband flatness, image rejection (writes a report)
program test_halfband
  use cx_kinds
  use cx_halfband
  implicit none
  type(os_chain) :: ch
  real(dp) :: fsl(8), fs, y(32), x, out, acc, f, a, b, ref, pk
  integer :: i, n, k, m, nd, dly_host_int, u, best
  real(dp), allocatable :: h(:)
  fsl = [22050.0_dp, 32000.0_dp, 44100.0_dp, 48000.0_dp, 88200.0_dp, 96000.0_dp, 176400.0_dp, 192000.0_dp]
  open(newunit=u, file='../results/test_halfband.txt', status='replace')
  do k = 1, size(fsl)
    fs = fsl(k)
    call os_init(ch, fs)
    nd = os_delay_int(ch)
    ! impulse through up -> down; find the peak
    n = 4096
    allocate(h(n))
    do i = 1, n
      x = merge(1.0_dp, 0.0_dp, i == 1)
      call os_up(ch, x, y)
      h(i) = os_down(ch, y(1:ch%factor))
    end do
    best = maxloc(abs(h), 1) - 1
    write(u, '(a,f9.1,a,i3,a,i2,a,i6,a,f9.4,a,i5,a,f12.9)') 'fs ', fs, '  factor ', ch%factor, &
      '  stages ', ch%nst, '  delay(int) ', nd, '  = host ', real(nd, dp) / ch%factor, &
      '  impulse peak at ', best, '  peak value ', h(best + 1)
    ! sine response at 1 kHz and at 0.4535*fs (20 kHz at 44.1 kHz)
    do m = 1, 2
      f = merge(1000.0_dp, 0.4535_dp * fs, m == 1)
      call os_clear(ch)
      a = 0.0_dp; b = 0.0_dp; ref = 0.0_dp
      do i = 1, 20000
        x = sin(TWO_PI * f * (i - 1) / fs)
        call os_up(ch, x, y)
        out = os_down(ch, y(1:ch%factor))
        if (i > 4000) then
          a = a + out * sin(TWO_PI * f * (i - 1) / fs)
          b = b + out * cos(TWO_PI * f * (i - 1) / fs)
          ref = ref + sin(TWO_PI * f * (i - 1) / fs)**2
        end if
      end do
      write(u, '(a,f9.1,a,f12.7,a)') '   sine ', f, ' Hz: up->down gain ', &
           20.0_dp * log10(sqrt(a*a + b*b) / ref), ' dB'
    end do
    ! intersample peak capture: fs/4 sine at 45 degrees -> host samples at 0.7071, true peak 1.0
    call os_clear(ch)
    pk = 0.0_dp
    do i = 1, 8000
      x = sin(TWO_PI * 0.25_dp * (i - 1) + PI / 4.0_dp)
      call os_up(ch, x, y)
      if (i > 2000) pk = max(pk, maxval(abs(y(1:ch%factor))))
    end do
    write(u, '(a,f10.6,a)') '   fs/4 sine sampled at +-0.7071: internal-rate peak ', pk, ' (true peak 1.0)'
    deallocate(h)
  end do
  close(u)
end program test_halfband
