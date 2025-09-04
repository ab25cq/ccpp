#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tests/scripts/test_ssh_headers.sh [--jobs N] [--defs "A=1 B=1"] [--keep-outputs]

Detects SSH-related headers (libssh, libssh2, ssh) under /usr/include and preprocesses them with ccpp.
Reports OK/FAIL and shows a short summary.

Options:
  -j, --jobs N      Parallel jobs (default: number of CPUs or 4)
  --defs STR        Extra -D definitions (space-separated)
  --keep-outputs    Keep all .i outputs (default: only keep .err logs)
EOF
}

JOBS=${JOBS:-}
DEFS=""
KEEP_OUTPUTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -j|--jobs) [[ $# -ge 2 ]] || { echo "--jobs needs arg" >&2; exit 2; }; JOBS="$2"; shift 2;;
    --defs) [[ $# -ge 2 ]] || { echo "--defs needs arg" >&2; exit 2; }; DEFS="$2"; shift 2;;
    --keep-outputs) KEEP_OUTPUTS=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown option: $1" >&2; usage; exit 2;;
  esac
done

if [[ -z "${JOBS}" ]]; then
  if command -v nproc >/dev/null 2>&1; then JOBS=$(nproc); else JOBS=4; fi
fi

ROOT=/usr/include
MA_ROOT=/usr/include/x86_64-linux-gnu

HEADERS=()
# libssh directory
if [[ -d "$ROOT/libssh" ]]; then
  while IFS= read -r -d '' f; do HEADERS+=("libssh/${f##*/}"); done < <(find "$ROOT/libssh" -maxdepth 1 -type f -name '*.h' -print0)
fi
# libssh2 top-level headers
for f in libssh2.h libssh2_sftp.h libssh2_publickey.h libssh2_poll.h libssh2_trace.h; do
  if [[ -f "$ROOT/$f" ]]; then HEADERS+=("$f"); fi
done
# ssh/* directory if present
if [[ -d "$ROOT/ssh" ]]; then
  while IFS= read -r -d '' f; do HEADERS+=("ssh/${f##*/}"); done < <(find "$ROOT/ssh" -maxdepth 1 -type f -name '*.h' -print0)
fi

TOTAL=${#HEADERS[@]}
echo "Discovered $TOTAL SSH-related headers under $ROOT"

timestamp=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo now)
OUT_BASE="tests/out/ssh_scan_${timestamp}"
OUT_DIR="$OUT_BASE/outs"
LOG_DIR="$OUT_BASE/logs"
SRC_DIR="$OUT_BASE/srcs"
mkdir -p "$OUT_DIR" "$LOG_DIR" "$SRC_DIR"

INC_FLAGS=( -I "$ROOT" )
# Also include multiarch root if present
if [[ -d "$MA_ROOT" ]]; then INC_FLAGS+=( -I "$MA_ROOT" ); fi
DEF_FLAGS=()
if [[ -n "$DEFS" ]]; then
  # shellcheck disable=SC2206
  DEF_ARR=( $DEFS )
  for d in "${DEF_ARR[@]}"; do DEF_FLAGS+=( -D"$d" ); done
fi

run_one() {
  local rel="$1"
  local src="$SRC_DIR/${rel//\//__}.c"
  local out="$OUT_DIR/${rel//\//__}.i"
  local err="$LOG_DIR/${rel//\//__}.err"
  mkdir -p "$(dirname "$src")" "$(dirname "$out")" "$(dirname "$err")"
  printf '#include <%s>\nint main(void){return 0;}\n' "$rel" > "$src"
  local rc=0
  CCPP_SUPPRESS_DEMOTED_ERRORS=1 ./ccpp "${INC_FLAGS[@]}" "${DEF_FLAGS[@]}" "$src" > "$out" 2> "$err" || rc=$?
  if [[ $rc -ne 0 ]]; then echo "exit_code: $rc" >> "$err"; fi
  if [[ $rc -eq 0 && ! -s "$err" ]]; then
    rm -f "$err"; [[ $KEEP_OUTPUTS -eq 0 ]] && rm -f "$out"
    echo OK "$rel"
  else
    echo FAIL "$rel"
  fi
}

export -f run_one
export ROOT OUT_DIR LOG_DIR SRC_DIR

if [[ $TOTAL -gt 0 ]]; then
  printf '%s\n' "${HEADERS[@]}" | xargs -I{} -P "$JOBS" bash -c 'run_one "$@"' _ {}
else
  echo "No SSH-related headers found; nothing to test."
fi

FAILS=$(find "$LOG_DIR" -type f -name '*.err' | wc -l | awk '{print $1}')
OKS=$(( TOTAL - FAILS ))
echo "Summary: OK=$OKS FAIL=$FAILS TOTAL=$TOTAL"
echo "Outputs in: $OUT_BASE"

