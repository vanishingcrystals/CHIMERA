! Tier B engine test: two slots (two renamed ngspice copies) run the frankenboard in lock-step
! with a synthetic audio thread; compares against the stand-alone ngspice run.
program test_tierb
  use, intrinsic :: iso_c_binding
  use cx_kinds
  use cx_tierb
  implicit none
  character(len=512) :: lib
  integer(c_int64_t) :: k, nin, nout
  real(dp) :: vin(TB_NIN), vout(TB_NOUT), t, t0, t1
  logical :: ok0, ok1, okf
  integer :: nsec, s, u, ndelay, misses(0:1)
  integer(c_int64_t) :: c0, c1, cr
  call get_command_argument(1, lib)
  nsec = 30
  ndelay = 2
  misses = 0
  ok0 = tb_open(0, trim(lib))
  ok1 = tb_open(1, trim(lib))
  print '(a,l2,a,l2)', 'open slot0', ok0, '  slot1', ok1
  if (.not. (ok0 .and. ok1)) stop 1
  open(newunit=u, file='../results/test_tierb.dat', status='replace')
  call system_clock(c0, cr)
  do k = 0, int(nsec / TB_DT_EX, c_int64_t)
    t = real(k, dp) * TB_DT_EX
    ! slot 0: the stand-alone profile (load 1 from 2 s to 12 s, MELT 1, 90 Hz)
    vin = [merge(1.0_dp, 0.0_dp, t >= 2.0_dp .and. t < 12.0_dp), 1.0_dp, 90.0_dp]
    call tb_push(0, k, vin)
    ! slot 1: a different profile at the same time (half load, MELT 0.5, 30 Hz)
    vin = [merge(0.5_dp, 0.0_dp, t >= 1.0_dp), 0.5_dp, 30.0_dp]
    call tb_push(1, k, vin)
    do s = 0, 1
      call tb_pump(s)
      if (k >= ndelay) then
        okf = tb_fetch(s, k - ndelay, vout, 5000, .true.)
        if (.not. okf) then
          misses(s) = misses(s) + 1
        else if (s == 0) then
          write(u, '(f9.3,6es16.6e3)') real(k - ndelay, dp) * TB_DT_EX, vout
        end if
      end if
    end do
  end do
  call system_clock(c1)
  close(u)
  call tb_counts(0, nin, nout)
  print '(a,i0,a,i0)', 'slot0 exchanges in ', nin, ' out ', nout
  call tb_counts(1, nin, nout)
  print '(a,i0,a,i0)', 'slot1 exchanges in ', nin, ' out ', nout
  print '(a,2i6)', 'fetch misses (slot0, slot1):', misses
  print '(a,i0,a,i0)', 'ngspice error lines: ', tb_errors(0), ' / ', tb_errors(1)
  print '(a,f8.3,a,i0,a)', 'wall time ', real(c1 - c0, dp) / real(cr, dp), ' s for ', nsec, &
        ' s of simulated audio time, two instances'
  call tb_close(0)
  call tb_close(1)
  print *, 'closed'
end program test_tierb
