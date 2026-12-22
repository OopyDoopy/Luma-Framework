# vcpkg's x86-windows triplet for non-Windows hosts, where vcpkg can't look for Visual Studio: it uses Luma's toolchain,
# which needs LUMA_WINSYSROOT exported. "Building on Linux" in ReadMe.md has the command.
set(VCPKG_TARGET_ARCHITECTURE x86)
set(VCPKG_CRT_LINKAGE dynamic)
set(VCPKG_LIBRARY_LINKAGE dynamic)
set(VCPKG_CHAINLOAD_TOOLCHAIN_FILE "${CMAKE_CURRENT_LIST_DIR}/../Toolchains/ClangCL.cmake")
set(VCPKG_CMAKE_CONFIGURE_OPTIONS "-DLUMA_TARGET_ARCH=x86")
