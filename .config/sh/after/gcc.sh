#!/usr/bin/env sh
#
# Configure, build and test GCC, with several checkouts side by side.
#
# Source tree:       GCC_SRC_DIR, or the checkout that contains the current
#                    directory, or ~/workspace/gcc
# Object directory:  <source tree>-build/{debug,release,bootstrap}, or the same
#                    below GCC_BUILD_ROOT. One that was configured for another
#                    source tree is refused.
# Jobs:              GCC_JOBS, or all CPUs. A later -jN argument wins.
#
# Only the build type (gcc_use) is remembered, in GCC_BUILD_TYPE. Everything else
# is looked up at each call, so one-off shells and scripts can use this too:
#
#   cd <worktree> && gcc_conf_debug && gcc_make_debug
#   GCC_BUILD_TYPE=release gcc_test_libstdcxx RUNTESTFLAGS='conformance.exp=20_util/*'
#   gcc_info

[ -d "${GCC_SRC_DIR:-$HOME/workspace/gcc}" ] || return 0

_gcc_src() {
  local dir
  dir="${GCC_SRC_DIR:-}"
  if [ -z "$dir" ]; then
    dir="$(pwd -P)"
    # An object directory leads to its source tree.
    while [ -n "$dir" ] && [ ! -f "${dir%-build}/gcc/BASE-VER" ]; do
      dir="${dir%/*}"
    done
    dir="${dir%-build}"
  fi
  printf '%s\n' "${dir:-$HOME/workspace/gcc}"
}

_gcc_kind() {
  printf '%s\n' "${GCC_BUILD_TYPE:-debug}"
}

# Object directory of a build type, by default the active one.
gcc_objdir() {
  printf '%s\n' "${GCC_BUILD_ROOT:-$(_gcc_src)-build}/${1:-$(_gcc_kind)}"
}

_gcc_jobs() {
  printf '%s\n' "${GCC_JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}"
}

# Fail if an object directory was configured for another source tree.
_gcc_check_owner() {
  local src owner
  src="$(_gcc_src)"
  owner="$(sed -n '/^srcdir = */{s///p;q;}' "$1/Makefile" 2>/dev/null)"
  if [ -n "$owner" ] && ! (cd "$1" && [ "$owner" -ef "$src" ]); then
    printf '%s belongs to %s, not to %s.\n' "$1" "$owner" "$src" >&2
    printf 'Set GCC_SRC_DIR, or another GCC_BUILD_ROOT.\n' >&2
    return 1
  fi
}

# Show what the other commands would work on.
gcc_info() {
  local src kind obj state
  src="$(_gcc_src)"
  printf 'source     %s (%s, %s)\n' "$src" "$(cat "$src/gcc/BASE-VER")" \
    "$(git -C "$src" describe --all --always 2>/dev/null)"
  for kind in debug release bootstrap; do
    obj="$(gcc_objdir "$kind")"
    if [ ! -f "$obj/Makefile" ]; then
      state='not configured'
    elif ! _gcc_check_owner "$obj" 2>/dev/null; then
      state='belongs to another source tree'
    elif [ -x "$obj/gcc/cc1plus" ]; then
      state='has a compiler'
    else
      state='configured'
    fi
    printf '%-10s %s (%s)\n' "$kind" "$obj" "$state"
  done
  printf 'active     %s, %s jobs\n' "$(_gcc_kind)" "$(_gcc_jobs)"
}

# Select the active build type.
gcc_use() {
  case "${1:-}" in
    debug|release|bootstrap) export GCC_BUILD_TYPE="$1" ;;
    *)
      printf 'Usage: gcc_use {debug|release|bootstrap}\n' >&2
      return 2
      ;;
  esac
}

# Configure GCC in an out-of-source build directory.
_gcc_configure() {
  local src obj flags
  src="$(_gcc_src)"
  obj="$(gcc_objdir "$1")"
  flags=
  if [ "$1" = debug ]; then
    flags='-O0 -g3'
  fi
  shift

  if [ ! -f "$src/configure" ]; then
    printf 'GCC source not found: %s\n' "$src" >&2
    return 1
  fi
  _gcc_check_owner "$obj" || return 1
  printf 'gcc: configuring %s in %s\n' "$src" "$obj" >&2

  mkdir -p "$obj" || return 1
  (
    cd "$obj" || exit 1
    if [ -n "$flags" ]; then
      export CFLAGS="$flags" CXXFLAGS="$flags"
    fi
    "$src/configure" "$@"
  )
}

# Debug: fast iteration and GDB debugging.
gcc_conf_debug() {
  _gcc_configure debug \
    --enable-languages=c,c++ \
    --disable-bootstrap \
    --disable-multilib \
    --disable-werror \
    --enable-checking=yes,extra \
    "$@"
}

# Release: optimized compiler with inexpensive checks.
gcc_conf_release() {
  _gcc_configure release \
    --enable-languages=c,c++ \
    --disable-bootstrap \
    --disable-multilib \
    --disable-werror \
    --enable-checking=release \
    "$@"
}

# Bootstrap: more complete upstream validation.
gcc_conf_bootstrap() {
  _gcc_configure bootstrap \
    --enable-bootstrap \
    --disable-multilib \
    "$@"
}

# Run make in an object directory: _gcc_make_in <directory> <make argument>...
_gcc_make_in() {
  local obj
  obj="$1"
  shift

  if [ ! -f "$obj/Makefile" ]; then
    printf 'GCC build not configured: %s\n' "$obj" >&2
    return 1
  fi
  _gcc_check_owner "${obj%/gcc}" || return 1

  command make -C "$obj" "-j$(_gcc_jobs)" "$@"
}

# Build a type. with-room, where it is installed, starts the build once the disk
# has room for it (sizes measured in December 2026).
_gcc_build() {
  local kind obj need
  kind="$1"
  obj="$(gcc_objdir "$kind")"
  shift
  printf 'gcc: building %s in %s\n' "$(_gcc_src)" "$obj" >&2

  if [ -f "$obj/Makefile" ] && command -v with-room >/dev/null; then
    _gcc_check_owner "$obj" || return 1
    if [ "$kind" = bootstrap ]; then
      need=14G
    elif [ -x "$obj/gcc/cc1plus" ]; then
      need=1G
    else
      need=7G
    fi
    with-room --max-wait 1800 --need "$obj=$need" -- \
      make -C "$obj" "-j$(_gcc_jobs)" "$@"
  else
    _gcc_make_in "$obj" "$@"
  fi
}

# Build the active type.
gcc_make() {
  _gcc_build "$(_gcc_kind)" "$@"
}

# Explicit build commands.
gcc_make_debug() {
  _gcc_build debug "$@"
}

gcc_make_release() {
  _gcc_build release "$@"
}

gcc_make_bootstrap() {
  _gcc_build bootstrap "$@"
}

# Tests: operate on the active build type.
gcc_test_frontend() {
  _gcc_make_in "$(gcc_objdir)/gcc" -k check-g++ "$@"
}

gcc_test_frontend_ext() {
  gcc_test_frontend 'RUNTESTFLAGS=dg.exp=ext*' "$@"
}

gcc_test_libstdcxx() {
  _gcc_make_in "$(gcc_objdir)" -k check-target-libstdc++-v3 "$@"
}

# C++ tests across supported standard modes.
gcc_test_cpp_all() {
  _gcc_make_in "$(gcc_objdir)/gcc" -k check-c++-all "$@"
}

# Entire GCC testsuite.
gcc_test_all() {
  _gcc_make_in "$(gcc_objdir)" -k check "$@"
}

# Run build-tree binaries without replacing system GCC.
_gcc_run() {
  local dir program
  dir="$(gcc_objdir)/gcc"
  program="$1"
  shift
  "$dir/$program" "-B$dir/" "$@"
}

gcc_xgcc() {
  _gcc_run xgcc "$@"
}

gcc_xgpp() {
  _gcc_run xg++ "$@"
}

# Preserve the original command name.
alias gcc_xg++='gcc_xgpp'

gcc_cc1plus() {
  "$(gcc_objdir)/gcc/cc1plus" "$@"
}

# Debug cc1plus directly.
gcc_gdb() {
  command gdb --args "$(gcc_objdir)/gcc/cc1plus" "$@"
}
