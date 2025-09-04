#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tests/scripts/test_macos_core_headers.sh [--sdkroot DIR] [--jobs N] [--defs "A=1 B=1"] [--keep-outputs]

Runs ccpp against a curated set of common C/POSIX/Darwin headers in a macOS SDK.
Creates tiny sources per header, preprocesses them, and reports failures.

Options:
  --sdkroot DIR     macOS SDK root containing usr/include (e.g. $(xcrun --show-sdk-path))
  -j, --jobs N      Parallel jobs (default: number of CPUs or 4)
  --defs STR        Extra -D definitions (space-separated), e.g. "_DARWIN_C_SOURCE=1"
  --keep-outputs    Keep all .i outputs (default: only keep .err logs)

Notes:
  - If --sdkroot is not provided, tries SDKROOT env, then xcrun --show-sdk-path, then common CLT path.
  - Passes SDKROOT to ccpp so its sysinclude search picks up SDK dirs automatically.
EOF
}

SDKROOT_VAL=${SDKROOT:-}
JOBS=${JOBS:-}
DEFS=""
KEEP_OUTPUTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sdkroot) SDKROOT_VAL="$2"; shift 2;;
    -j|--jobs) JOBS="$2"; shift 2;;
    --defs) DEFS="$2"; shift 2;;
    --keep-outputs) KEEP_OUTPUTS=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown option: $1" >&2; usage; exit 2;;
  esac
done

# Try to discover SDKROOT if not provided
if [[ -z "${SDKROOT_VAL}" ]]; then
  if command -v xcrun >/dev/null 2>&1; then
    set +e
    SDKROOT_VAL=$(xcrun --show-sdk-path 2>/dev/null)
    set -e
  fi
fi
if [[ -z "${SDKROOT_VAL}" ]]; then
  # Fallback to typical CLT path
  SDKROOT_VAL="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
fi

ROOT="$SDKROOT_VAL/usr/include"
if [[ ! -d "$ROOT" ]]; then
  echo "Header root not found: $ROOT (from SDKROOT=$SDKROOT_VAL)" >&2
  exit 1
fi

# Determine jobs
if [[ -z "${JOBS}" ]]; then
  if command -v nproc >/dev/null 2>&1; then
    JOBS=$(nproc)
  else
    JOBS=4
  fi
fi

# Curated set: C, POSIX, and common Darwin headers
HEADERS=(
  assert.h ctype.h errno.h float.h inttypes.h limits.h locale.h math.h setjmp.h stdarg.h
  stdbool.h stddef.h stdint.h stdio.h stdlib.h string.h strings.h time.h wchar.h wctype.h
  fcntl.h unistd.h dirent.h sys/types.h sys/stat.h sys/time.h sys/select.h sys/socket.h
  sys/mman.h sys/ioctl.h arpa/inet.h netinet/in.h poll.h pthread.h signal.h termios.h
  sys/param.h sys/uio.h sys/event.h sys/sysctl.h sys/mount.h
  mach/mach.h mach/mach_time.h
)

timestamp=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo now)
OUT_BASE="tests/out/macos_core_${timestamp}"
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
  SDKROOT="$SDKROOT_VAL" CCPP_SUPPRESS_DEMOTED_ERRORS=1 ./ccpp "${INC_FLAGS[@]}" "${DEF_FLAGS[@]}" "$src" > "$out" 2> "$err" || rc=$?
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
export SDKROOT_VAL ROOT OUT_DIR LOG_DIR SRC_DIR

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

