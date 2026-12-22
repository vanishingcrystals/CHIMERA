! binding to the ngspice 42 shared library (sharedspice.h), loaded at run time
module cx_ngspice
  use, intrinsic :: iso_c_binding
  use cx_platform
  implicit none
  private
  public :: ngspice_lib, ng_load, ng_unload, ng_command, ng_command_null, ng_circ, ng_running, ng_vec_last

  ! --- exported functions (sharedspice.h) ---
  abstract interface
    function ng_init_t(printfcn, statfcn, ngexit, sdata, sinitdata, bgtrun, userdata) bind(C)
      import :: c_funptr, c_ptr, c_int
      type(c_funptr), value :: printfcn, statfcn, ngexit, sdata, sinitdata, bgtrun
      type(c_ptr), value :: userdata
      integer(c_int) :: ng_init_t
    end function
    function ng_init_sync_t(vsrc, isrc, syncf, ident, userdata) bind(C)
      import :: c_funptr, c_ptr, c_int
      type(c_funptr), value :: vsrc, isrc, syncf
      type(c_ptr), value :: ident            ! int*
      type(c_ptr), value :: userdata
      integer(c_int) :: ng_init_sync_t
    end function
    function ng_command_t(cmd) bind(C)
      import :: c_ptr, c_int
      type(c_ptr), value :: cmd              ! char*, may be NULL
      integer(c_int) :: ng_command_t
    end function
    function ng_circ_t(lines) bind(C)
      import :: c_ptr, c_int
      type(c_ptr), value :: lines            ! char**, NULL-terminated
      integer(c_int) :: ng_circ_t
    end function
    function ng_running_t() bind(C)
      import :: c_bool
      logical(c_bool) :: ng_running_t
    end function
    function ng_get_vec_info_t(name) bind(C)
      import :: c_ptr
      type(c_ptr), value :: name
      type(c_ptr) :: ng_get_vec_info_t
    end function
  end interface

  type :: ngspice_lib
    type(c_ptr) :: handle = c_null_ptr
    procedure(ng_init_t),         pointer, nopass :: init      => null()
    procedure(ng_init_sync_t),    pointer, nopass :: init_sync => null()
    procedure(ng_command_t),      pointer, nopass :: command   => null()
    procedure(ng_circ_t),         pointer, nopass :: circ      => null()
    procedure(ng_running_t),      pointer, nopass :: running   => null()
    procedure(ng_get_vec_info_t), pointer, nopass :: vec_info  => null()
  end type ngspice_lib

  ! sharedspice.h: struct vector_info
  type, bind(C) :: vector_info_t
    type(c_ptr)    :: v_name
    integer(c_int) :: v_type
    integer(c_short) :: v_flags
    type(c_ptr)    :: v_realdata
    type(c_ptr)    :: v_compdata
    integer(c_int) :: v_length
  end type vector_info_t

contains

  logical function ng_load(lib, path)
    type(ngspice_lib), intent(inout) :: lib
    character(len=*), intent(in) :: path
    type(c_funptr) :: f
    ng_load = .false.
    lib%handle = os_dlopen(path)
    if (.not. c_associated(lib%handle)) return
    f = os_dlsym(lib%handle, 'ngSpice_Init');      if (.not. c_associated(f)) return
    call c_f_procpointer(f, lib%init)
    f = os_dlsym(lib%handle, 'ngSpice_Init_Sync'); if (.not. c_associated(f)) return
    call c_f_procpointer(f, lib%init_sync)
    f = os_dlsym(lib%handle, 'ngSpice_Command');   if (.not. c_associated(f)) return
    call c_f_procpointer(f, lib%command)
    f = os_dlsym(lib%handle, 'ngSpice_Circ');      if (.not. c_associated(f)) return
    call c_f_procpointer(f, lib%circ)
    f = os_dlsym(lib%handle, 'ngSpice_running');   if (.not. c_associated(f)) return
    call c_f_procpointer(f, lib%running)
    f = os_dlsym(lib%handle, 'ngGet_Vec_Info');    if (.not. c_associated(f)) return
    call c_f_procpointer(f, lib%vec_info)
    ng_load = .true.
  end function ng_load

  subroutine ng_unload(lib)
    type(ngspice_lib), intent(inout) :: lib
    call os_dlclose(lib%handle)
    lib%handle = c_null_ptr
    lib%init => null(); lib%init_sync => null(); lib%command => null()
    lib%circ => null(); lib%running => null(); lib%vec_info => null()
  end subroutine ng_unload

  integer function ng_command(lib, cmd)
    type(ngspice_lib), intent(in) :: lib
    character(len=*), intent(in) :: cmd
    character(kind=c_char, len=len_trim(cmd)+1), target :: buf
    buf = trim(cmd) // c_null_char
    ng_command = lib%command(c_loc(buf))
  end function ng_command

  ! ngSpice_Command(NULL): frees the command memory ngspice keeps (sharedspice.c); only while the
  ! background thread is stopped
  integer function ng_command_null(lib)
    type(ngspice_lib), intent(in) :: lib
    ng_command_null = lib%command(c_null_ptr)
  end function ng_command_null

  ! send a netlist (array of lines); ngspice copies the strings (sharedspice.c)
  integer function ng_circ(lib, lines, n)
    type(ngspice_lib), intent(in) :: lib
    integer, intent(in) :: n
    character(len=*), intent(in) :: lines(n)
    character(kind=c_char, len=len(lines)+1), allocatable, target :: store(:)
    type(c_ptr), allocatable, target :: ptrs(:)
    integer :: i, ierr
    ng_circ = -1
    allocate(store(n), ptrs(n+1), stat=ierr)
    if (ierr /= 0) return
    do i = 1, n
      store(i) = trim(lines(i)) // c_null_char
      ptrs(i) = c_loc(store(i))
    end do
    ptrs(n+1) = c_null_ptr
    ng_circ = lib%circ(c_loc(ptrs))
    deallocate(store, ptrs)
  end function ng_circ

  logical function ng_running(lib)
    type(ngspice_lib), intent(in) :: lib
    ng_running = logical(lib%running())
  end function ng_running

  ! last value of a vector in the current plot (main thread only, background thread halted)
  real(c_double) function ng_vec_last(lib, name, ok)
    type(ngspice_lib), intent(in) :: lib
    character(len=*), intent(in) :: name
    logical, intent(out) :: ok
    character(kind=c_char, len=len_trim(name)+1), target :: buf
    type(c_ptr) :: p
    type(vector_info_t), pointer :: vi
    real(c_double), pointer :: d(:)
    ok = .false.; ng_vec_last = 0.0_c_double
    buf = trim(name) // c_null_char
    p = lib%vec_info(c_loc(buf))
    if (.not. c_associated(p)) return
    call c_f_pointer(p, vi)
    if (vi%v_length < 1 .or. .not. c_associated(vi%v_realdata)) return
    call c_f_pointer(vi%v_realdata, d, [vi%v_length])
    ng_vec_last = d(vi%v_length)
    ok = .true.
  end function ng_vec_last
end module cx_ngspice
