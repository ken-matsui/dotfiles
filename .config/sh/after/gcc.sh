#!/usr/bin/env sh

export GCC_SRC_DIR="${GCC_SRC_DIR:-$HOME/workspace/gcc}"

[ -d "$GCC_SRC_DIR" ] || return 0

export GCC_BUILD_ROOT="${GCC_BUILD_ROOT:-$HOME/workspace/gcc-build}"
export GCC_JOBS="${GCC_JOBS:-$(nproc)}"

# Select the active build configuration.
gcc_use() {
  case "${1:-}" in
    debug|release|bootstrap) ;;
    *)
      printf 'Usage: gcc_use {debug|release|bootstrap}\n' >&2
      return 2
      ;;
  esac

  export GCC_BUILD_TYPE="$1"
  export GCC_OBJ_DIR="$GCC_BUILD_ROOT/$1"
  export GCC_OUT_DIR="$GCC_OBJ_DIR/gcc"
}

gcc_use "${GCC_BUILD_TYPE:-debug}"

# Configure GCC in an out-of-source build directory.
_gcc_configure() {
  local kind="$1"
  shift

  if [ ! -f "$GCC_SRC_DIR/configure" ]; then
    printf 'GCC source not found: %s\n' "$GCC_SRC_DIR" >&2
    return 1
  fi

  local objdir="$GCC_BUILD_ROOT/$kind"
  mkdir -p "$objdir" || return 1

  (
    cd "$objdir" || exit 1

    if [ "$kind" = debug ]; then
      CFLAGS='-O0 -g3' CXXFLAGS='-O0 -g3' \
        "$GCC_SRC_DIR/configure" "$@"
    else
      "$GCC_SRC_DIR/configure" "$@"
    fi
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

# Internal make wrapper.
_gcc_make_in() {
  local objdir="$1"
  shift

  if [ ! -f "$objdir/Makefile" ]; then
    printf 'GCC build not configured: %s\n' "$objdir" >&2
    return 1
  fi

  command make -C "$objdir" "$@"
}

# Build the active configuration.
gcc_make() {
  _gcc_make_in "$GCC_OBJ_DIR" "-j$GCC_JOBS" "$@"
}

# Explicit build commands.
gcc_make_debug() {
  _gcc_make_in "$GCC_BUILD_ROOT/debug" "-j$GCC_JOBS" "$@"
}

gcc_make_release() {
  _gcc_make_in "$GCC_BUILD_ROOT/release" "-j$GCC_JOBS" "$@"
}

gcc_make_bootstrap() {
  _gcc_make_in "$GCC_BUILD_ROOT/bootstrap" "-j$GCC_JOBS" "$@"
}

# Tests: operate on the active configuration.
gcc_test_frontend() {
  _gcc_make_in "$GCC_OBJ_DIR" -k check-g++ "$@"
}

gcc_test_frontend_ext() {
  gcc_test_frontend 'RUNTESTFLAGS=dg.exp=ext*' "$@"
}

gcc_test_libstdcxx() {
  _gcc_make_in "$GCC_OBJ_DIR" -k \
    check-target-libstdc++-v3 "$@"
}

# C++ tests across supported standard modes.
gcc_test_cpp_all() {
  _gcc_make_in "$GCC_OBJ_DIR/gcc" -k check-c++-all "$@"
}

# Entire GCC testsuite.
gcc_test_all() {
  _gcc_make_in "$GCC_OBJ_DIR" -k check "$@"
}

# Run build-tree binaries without replacing system GCC.
gcc_xgcc() {
  "$GCC_OUT_DIR/xgcc" "-B$GCC_OUT_DIR/" "$@"
}

gcc_xgpp() {
  "$GCC_OUT_DIR/xg++" "-B$GCC_OUT_DIR/" "$@"
}

# Preserve the original command name.
alias gcc_xg++='gcc_xgpp'

gcc_cc1plus() {
  "$GCC_OUT_DIR/cc1plus" "$@"
}

# Debug cc1plus directly.
gcc_gdb() {
  command gdb --args "$GCC_OUT_DIR/cc1plus" "$@"
}
