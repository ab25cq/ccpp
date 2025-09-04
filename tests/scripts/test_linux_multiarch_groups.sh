#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tests/scripts/test_linux_multiarch_groups.sh [--root DIR] [--jobs N] [--defs "A=1 B=1"] [--subdirs "bits sys gnu asm"] [--keep-outputs]

Runs ccpp against ALL headers under selected subdirectories of a multiarch include root (default: /usr/include/x86_64-linux-gnu).
Creates tiny sources per header, preprocesses them, and reports failures.

Options:
  --root DIR        Multiarch root (default: /usr/include/x86_64-linux-gnu)
  -j, --jobs N      Parallel jobs (default: number of CPUs or 4)
  --defs STR        Extra -D definitions (space-separated)
  --subdirs STR     Space-separated subdirs under root to scan (default: "bits sys gnu asm")
  --keep-outputs    Keep all .i outputs (default: only keep .err logs)
EOF
}

ROOT=/usr/include/x86_64-linux-gnu
JOBS=${JOBS:-}
DEFS=""
SUBDIRS="bits sys gnu asm"
KEEP_OUTPUTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) [[ $# -ge 2 ]] || { echo "--root needs arg" >&2; exit 2; }; ROOT="$2"; shift 2;;
    -j|--jobs) [[ $# -ge 2 ]] || { echo "--jobs needs arg" >&2; exit 2; }; JOBS="$2"; shift 2;;
    --defs) [[ $# -ge 2 ]] || { echo "--defs needs arg" >&2; exit 2; }; DEFS="$2"; shift 2;;
    --subdirs) [[ $# -ge 2 ]] || { echo "--subdirs needs arg" >&2; exit 2; }; SUBDIRS="$2"; shift 2;;
    --keep-outputs) KEEP_OUTPUTS=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown option: $1" >&2; usage; exit 2;;
  esac
done

if [[ ! -d "$ROOT" ]]; then
  echo "Root not found: $ROOT" >&2
  exit 1
fi

if [[ -z "${JOBS}" ]]; then
  if command -v nproc >/dev/null 2>&1; then JOBS=$(nproc); else JOBS=4; fi
fi

timestamp=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo now)
OUT_BASE="tests/out/linux_multiarch_groups_${timestamp}"
OUT_DIR="$OUT_BASE/outs"
LOG_DIR="$OUT_BASE/logs"
SRC_DIR="$OUT_BASE/srcs"
mkdir -p "$OUT_DIR" "$LOG_DIR" "$SRC_DIR"

# Collect headers
mapfile -t HEADERS < <(
  cd "$ROOT" && \
  for g in $SUBDIRS; do
    if [[ -d "$g" ]]; then find "$g" -type f -name '*.h'; fi
  done | LC_ALL=C sort -u
)

TOTAL=${#HEADERS[@]}
echo "Discovered $TOTAL headers under $ROOT for subdirs: $SUBDIRS"

INC_FLAGS=( -I "$ROOT" )
DEF_FLAGS=()
if [[ -n "$DEFS" ]]; then
  # shellcheck disable=SC2206
  DEF_ARR=( $DEFS )
  for d in "${DEF_ARR[@]}"; do DEF_FLAGS+=( -D"$d" ); done
fi

run_one() {
  local rel="$1"  # relative like bits/endian.h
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
