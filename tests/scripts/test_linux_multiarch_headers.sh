#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tests/scripts/test_linux_multiarch_headers.sh [--root DIR] [--jobs N] [--defs "A=1 B=1"] [--keep-outputs]

Runs ccpp against a curated set of arch-specific headers under --root (default: /usr/include/x86_64-linux-gnu).
Creates tiny sources per header, preprocesses them, and reports failures.

Options:
  --root DIR        Header root to use (default: /usr/include/x86_64-linux-gnu)
  -j, --jobs N      Parallel jobs (default: number of CPUs or 4)
  --defs STR        Extra -D definitions (space-separated)
  --keep-outputs    Keep all .i outputs (default: only keep .err logs)
EOF
}

ROOT=/usr/include/x86_64-linux-gnu
JOBS=${JOBS:-}
DEFS=""
KEEP_OUTPUTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root)
      if [[ $# -lt 2 ]]; then echo "--root requires an argument" >&2; exit 2; fi
      ROOT="$2"; shift 2;;
    -j|--jobs)
      if [[ $# -lt 2 ]]; then echo "--jobs requires an argument" >&2; exit 2; fi
      JOBS="$2"; shift 2;;
    --defs)
      if [[ $# -lt 2 ]]; then echo "--defs requires an argument" >&2; exit 2; fi
      DEFS="$2"; shift 2;;
    --keep-outputs) KEEP_OUTPUTS=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown option: $1" >&2; usage; exit 2;;
  esac
done

if [[ ! -d "$ROOT" ]]; then
  echo "Header root not found: $ROOT" >&2
  exit 1
fi

if [[ -z "${JOBS}" ]]; then
  if command -v nproc >/dev/null 2>&1; then
    JOBS=$(nproc)
  else
    JOBS=4
  fi
fi

# Curated set of arch-/glibc-specific commonly used headers
HEADERS=(
  # top-level
  a.out.h
  fpu_control.h
  ieee754.h
  # bits/*
  bits/endian.h
  bits/byteswap.h
  bits/select.h
  bits/socket.h
  bits/sockaddr.h
  bits/resource.h
  bits/mman.h
  bits/fcntl.h
  bits/stat.h
  bits/time.h
  bits/utsname.h
  # sys/*
  sys/epoll.h
  sys/inotify.h
  sys/eventfd.h
  sys/mman.h
  sys/signalfd.h
  sys/timerfd.h
  sys/prctl.h
  sys/ptrace.h
  sys/user.h
  sys/sysmacros.h
  sys/sysinfo.h
  sys/syscall.h
  sys/resource.h
  sys/stat.h
  sys/utsname.h
  sys/ucontext.h
  sys/select.h
  sys/socket.h
  sys/poll.h
  sys/un.h
  sys/ioctl.h
  sys/types.h
  # gnu/*
  gnu/libc-version.h
  gnu/stubs.h
  gnu/lib-names.h
  gnu/stubs-64.h
  gnu/lib-names-64.h
  # asm/*
  asm/param.h
  asm/unistd.h
  asm/errno.h
  asm/ioctl.h
  asm/types.h
  asm/ptrace.h
  asm/prctl.h
  asm/sigcontext.h
  asm/stat.h
  asm/termios.h
  asm/ucontext.h
  asm/posix_types.h
)

timestamp=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo now)
OUT_BASE="tests/out/linux_multiarch_${timestamp}"
OUT_DIR="$OUT_BASE/outs"
LOG_DIR="$OUT_BASE/logs"
SRC_DIR="$OUT_BASE/srcs"
mkdir -p "$OUT_DIR" "$LOG_DIR" "$SRC_DIR"

TOTAL=0
CHECKED=()
for h in "${HEADERS[@]}"; do
  if [[ -f "$ROOT/$h" ]]; then
    CHECKED+=("$h")
    TOTAL=$((TOTAL+1))
  fi
done

echo "Testing $TOTAL headers under $ROOT"

INC_FLAGS=( -I "$ROOT" )
DEF_FLAGS=()
if [[ -n "$DEFS" ]]; then
  # shellcheck disable=SC2206
  DEF_ARR=( $DEFS )
  for d in "${DEF_ARR[@]}"; do
    DEF_FLAGS+=( -D"$d" )
  done
fi

run_one() {
  local base="$1"
  local src="$SRC_DIR/${base//\//__}.c"
  local out="$OUT_DIR/${base//\//__}.i"
  local err="$LOG_DIR/${base//\//__}.err"
  mkdir -p "$(dirname "$src")" "$(dirname "$out")" "$(dirname "$err")"
  printf '#include <%s>\nint main(void){return 0;}\n' "$base" > "$src"
  local rc=0
  CCPP_SUPPRESS_DEMOTED_ERRORS=1 ./ccpp "${INC_FLAGS[@]}" "${DEF_FLAGS[@]}" "$src" > "$out" 2> "$err" || rc=$?
  if [[ $rc -ne 0 ]]; then
    echo "exit_code: $rc" >> "$err"
  fi
  if [[ $rc -eq 0 && ! -s "$err" ]]; then
    rm -f "$err"
    if [[ $KEEP_OUTPUTS -eq 0 ]]; then rm -f "$out"; fi
    echo OK "$base"
  else
    echo FAIL "$base"
  fi
}

export -f run_one
export ROOT OUT_DIR LOG_DIR SRC_DIR

printf '%s\n' "${CHECKED[@]}" | xargs -I{} -P "$JOBS" bash -c 'run_one "$@"' _ {}

FAILS=$(find "$LOG_DIR" -type f -name '*.err' | wc -l | awk '{print $1}')
OKS=$(( TOTAL - FAILS ))
echo "Summary: OK=$OKS FAIL=$FAILS TOTAL=$TOTAL"
if [[ "$FAILS" -gt 0 ]]; then
  echo "Sample failures:" >&2
  find "$LOG_DIR" -type f -name '*.err' | head -n 20 | while read -r f; do
    echo "=== $(basename "$f")" >&2
    sed -n '1,10p' "$f" >&2 || true
  done
fi

echo "Outputs in: $OUT_BASE"
