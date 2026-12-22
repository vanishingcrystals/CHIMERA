! CHIMERA brain -- kinds and small numeric helpers
module cx_kinds
  use, intrinsic :: iso_c_binding
  implicit none
  integer, parameter :: dp = c_double
  integer, parameter :: sp = c_float
  real(dp), parameter :: PI = 3.14159265358979323846_dp
  real(dp), parameter :: TWO_PI = 2.0_dp * PI
contains
  pure elemental real(dp) function clampd(x, lo, hi)
    real(dp), intent(in) :: x, lo, hi
    clampd = min(hi, max(lo, x))
  end function clampd
  pure elemental real(dp) function db_to_lin(db)
    real(dp), intent(in) :: db
    db_to_lin = 10.0_dp ** (db / 20.0_dp)
  end function db_to_lin
  pure elemental real(dp) function lin_to_db(x)
    real(dp), intent(in) :: x
    lin_to_db = 20.0_dp * log10(max(x, 1.0e-12_dp))
  end function lin_to_db
  ! one-pole smoothing coefficient for time constant tau (s) at rate fs
  pure real(dp) function onepole_a(tau, fs)
    real(dp), intent(in) :: tau, fs
    if (tau <= 0.0_dp) then
      onepole_a = 0.0_dp
    else
      onepole_a = exp(-1.0_dp / (tau * fs))
    end if
  end function onepole_a
  ! NaN / Inf / denormal guard ("bad-sector remap")
  pure elemental real(dp) function sane(x)
    real(dp), intent(in) :: x
    if (x /= x .or. abs(x) > 1.0e30_dp) then
      sane = 0.0_dp
    else if (abs(x) < 1.0e-30_dp) then
      sane = 0.0_dp
    else
      sane = x
    end if
  end function sane
end module cx_kinds
