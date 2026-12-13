module manager_module
  implicit none
  private
  public :: manager, manager_new
  type manager
    integer :: nspinor = 1
  end type
  interface manager_new
    module procedure manager_new, manager_from_regions
  end interface
contains
  function manager_new(nspinor) result(value)
    integer, optional, intent(in) :: nspinor
    type(manager) :: value
    if (present(nspinor)) value%nspinor = nspinor
  end function
  function manager_from_regions(regions, nspinor) result(value)
    integer, intent(in) :: regions(:), nspinor
    type(manager) :: value
    value%nspinor = nspinor + size(regions)
  end function
end module

module facade_module
  use manager_module
  implicit none
  private
  public :: manager, manager_new
end module

program check_generic
  use facade_module, only: manager, manager_new
  implicit none
  type(manager) :: value
  value = manager_new()
  if (value%nspinor /= 1) stop 1
end program
