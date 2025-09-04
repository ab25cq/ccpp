#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tests/scripts/test_macos_c_unix_headers.sh [--sdkroot DIR] [--jobs N] [--defs "A=1 B=1"] [--keep-outputs]

Runs ccpp against C standard headers and a curated set of common POSIX/Unix headers in a macOS SDK.
Creates tiny sources per header, preprocesses them, and reports failures.

Options:
  --sdkroot DIR     macOS SDK root containing usr/include (e.g. $(xcrun --show-sdk-path))
  -j, --jobs N      Parallel jobs (default: number of CPUs or 4)
  --defs STR        Extra -D definitions (space-separated). Defaults: _DARWIN_C_SOURCE=1 _POSIX_C_SOURCE=200809L
  --keep-outputs    Keep all .i outputs (default: only keep .err logs)

Notes:
  - If --sdkroot is not provided, tries SDKROOT env, then xcrun --show-sdk-path, then common CLT path.
  - Passes SDKROOT to ccpp so its sysinclude search picks up SDK dirs automatically.
  - Only headers present under <SDKROOT>/usr/include are tested; compiler-builtin headers are skipped.
EOF
}

SDKROOT_VAL=${SDKROOT:-}
JOBS=${JOBS:-}
DEFS="${DEFS:-_DARWIN_C_SOURCE=1 _POSIX_C_SOURCE=200809L}"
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

# Discover SDKROOT if not provided
if [[ -z "${SDKROOT_VAL}" ]]; then
  if command -v xcrun >/dev/null 2>&1; then
    set +e
    SDKROOT_VAL=$(xcrun --show-sdk-path 2>/dev/null)
    set -e
  fi
fi
if [[ -z "${SDKROOT_VAL}" ]]; then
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

# C standard headers (filter later to those present under ROOT)
C_HEADERS=(
  assert.h complex.h ctype.h errno.h fenv.h float.h inttypes.h iso646.h limits.h locale.h
  math.h setjmp.h signal.h stdalign.h stdarg.h stdatomic.h stdbool.h stddef.h stdint.h
  stdio.h stdlib.h stdnoreturn.h string.h tgmath.h time.h uchar.h wchar.h wctype.h
)

# POSIX / Unix subset
POSIX_HEADERS=(
  unistd.h fcntl.h dirent.h dlfcn.h poll.h pthread.h termios.h
  sys/types.h sys/stat.h sys/time.h sys/select.h sys/socket.h sys/mman.h sys/utsname.h
  arpa/inet.h netinet/in.h
)

HEADERS=()
for h in "${C_HEADERS[@]}" "${POSIX_HEADERS[@]}"; do
  if [[ -f "$ROOT/$h" ]]; then
    HEADERS+=("$h")
  fi
done
TOTAL=${#HEADERS[@]}
echo "Testing $TOTAL headers under $ROOT"

timestamp=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo now)
OUT_BASE="tests/out/macos_c_unix_${timestamp}"
OUT_DIR="$OUT_BASE/outs"
LOG_DIR="$OUT_BASE/logs"
SRC_DIR="$OUT_BASE/srcs"
mkdir -p "$OUT_DIR" "$LOG_DIR" "$SRC_DIR"

# Flags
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

printf '%s\n' "${HEADERS[@]}" | xargs -I{} -P "$JOBS" bash -c 'run_one "$@"' _ {}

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

