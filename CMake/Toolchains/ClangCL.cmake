# Cross-compiles Luma for Windows from a non-Windows host (e.g. Linux) with LLVM's MSVC-compatible tools:
# clang-cl, lld-link, llvm-lib, llvm-rc and llvm-mt. "Building on Linux" in ReadMe.md has the setup.
#
# LUMA_WINSYSROOT (a CMake or an environment variable) is the folder with the MSVC libraries and the Windows SDK, in
# clang's /winsysroot layout. LUMA_TARGET_ARCH picks x64 (default) or x86.
#
# Where a distro versions the LLVM tools' names (e.g. Debian), put LLVM's bin directory first in PATH.

set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_VERSION 10.0)

# try_compile() re-reads this file in a new project, so forward the settings it depends on.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES LUMA_TARGET_ARCH LUMA_WINSYSROOT)

if(NOT LUMA_TARGET_ARCH)
  set(LUMA_TARGET_ARCH x64)
endif()
if(LUMA_TARGET_ARCH STREQUAL "x64")
  set(CMAKE_SYSTEM_PROCESSOR AMD64)
  set(luma_triple x86_64-pc-windows-msvc)
elseif(LUMA_TARGET_ARCH STREQUAL "x86")
  set(CMAKE_SYSTEM_PROCESSOR X86)
  set(luma_triple i686-pc-windows-msvc)
else()
  message(FATAL_ERROR "LUMA_TARGET_ARCH must be x64 or x86, not \"${LUMA_TARGET_ARCH}\"")
endif()

if(NOT LUMA_WINSYSROOT AND DEFINED ENV{LUMA_WINSYSROOT})
  set(LUMA_WINSYSROOT "$ENV{LUMA_WINSYSROOT}")
endif()
if(NOT LUMA_WINSYSROOT)
  set(LUMA_WINSYSROOT "$ENV{HOME}/.local/share/xwin/vs18")
endif()
if(NOT IS_DIRECTORY "${LUMA_WINSYSROOT}/VC/Tools/MSVC" OR NOT IS_DIRECTORY "${LUMA_WINSYSROOT}/Windows Kits/10")
  message(FATAL_ERROR "No MSVC libraries and Windows SDK in \"${LUMA_WINSYSROOT}\" (see \"Building on Linux\" in ReadMe.md)")
endif()
set(LUMA_WINSYSROOT "${LUMA_WINSYSROOT}" CACHE PATH "MSVC + Windows SDK sysroot in the /winsysroot layout")

find_program(CMAKE_C_COMPILER NAMES clang-cl REQUIRED)
find_program(CMAKE_CXX_COMPILER NAMES clang-cl REQUIRED)
find_program(CMAKE_LINKER NAMES lld-link REQUIRED)
find_program(CMAKE_AR NAMES llvm-lib REQUIRED)
find_program(CMAKE_RC_COMPILER NAMES llvm-rc REQUIRED)
find_program(CMAKE_MT NAMES llvm-mt REQUIRED)
set(CMAKE_C_COMPILER_TARGET ${luma_triple})
set(CMAKE_CXX_COMPILER_TARGET ${luma_triple})

# clang-cl ignores some of the MSVC flags in the CMakeLists (e.g. /MP), and would warn about each one for every file.
set(CMAKE_C_FLAGS_INIT "/winsysroot \"${LUMA_WINSYSROOT}\" -Wno-unused-command-line-argument")
set(CMAKE_CXX_FLAGS_INIT "${CMAKE_C_FLAGS_INIT}")
foreach(kind EXE SHARED MODULE)
  set(CMAKE_${kind}_LINKER_FLAGS_INIT "/winsysroot:\"${LUMA_WINSYSROOT}\"")
endforeach()

# llvm-rc doesn't take /winsysroot: give it the SDK headers (e.g. <winres.h>).
file(GLOB luma_sdk_includes "${LUMA_WINSYSROOT}/Windows Kits/10/Include/*")
list(SORT luma_sdk_includes COMPARE NATURAL ORDER DESCENDING)
list(GET luma_sdk_includes 0 luma_sdk_include)
set(CMAKE_RC_FLAGS_INIT "")
foreach(dir um shared ucrt)
  string(APPEND CMAKE_RC_FLAGS_INIT " /I \"${luma_sdk_include}/${dir}\"")
endforeach()
