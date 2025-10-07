#!/usr/bin/env bash
# run_all_sid.sh - Read SIDs (and optional ORACLE_HOME) from a file and run:
#   SELECT name, open_mode FROM gv$database;
set -euo pipefail

ORATAB_PATH="/etc/oratab"
AS_SYSDBA=0
DB_USER=""
OUTFILE=""
SIDS_FILE=""

usage() {
  cat <<'USAGE'
Usage:
  ./run_all_sid.sh --sids-file sids.txt [--oratab PATH] [--as-sysdba] [--user USER] [--out FILE]

Notes:
  - sids.txt accepts lines as:
      SID,ORACLE_HOME        (CSV)
      SID ORACLE_HOME        (whitespace)
      SID                    (no OH; script will try to resolve it)
  - Lines starting with # or blank are ignored.
  - ASM (+ASM*, ASM*) is skipped automatically.
USAGE
}

# ---------- args ----------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --sids-file) SIDS_FILE="$2"; shift 2;;
    --oratab) ORATAB_PATH="$2"; shift 2;;
    --as-sysdba) AS_SYSDBA=1; shift;;
    --user) DB_USER="$2"; shift 2;;
    --out) OUTFILE="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown arg: $1"; exit 1;;
  esac
done

[[ -z "${SIDS_FILE}" ]] && { echo "Error: --sids-file required"; exit 1; }
[[ ! -f "${SIDS_FILE}" ]] && { echo "Error: file not found: ${SIDS_FILE}"; exit 1; }
[[ -n "${DB_USER}" && $AS_SYSDBA -eq 1 ]] && { echo "Cannot use --user and --as-sysdba together."; exit 1; }

DB_PASS=""
if [[ -n "$DB_USER" ]]; then
  read -s -rp "Password for ${DB_USER}: " DB_PASS; echo
  [[ -z "$DB_PASS" ]] && { echo "Empty password not allowed."; exit 1; }
fi

# ---------- helpers ----------
get_from_oratab_exact() {  # $1=oratab $2=sid
  local p="$1" s="$2"
  [[ -f "$p" ]] || { echo ""; return 0; }
  awk -F: -v sid="$s" '$1==sid {gsub(/[[:space:]]*/,"",$2); print $2; exit}' "$p" || true
}

get_from_oratab_dbname() { # tenta variantes sem dígitos no fim
  local p="$1" s="$2" base
  [[ -f "$p" ]] || { echo ""; return 0; }
  base="$(echo "$s" | sed -E 's/[0-9]+$//')"   # remove dígitos finais
  [[ -z "$base" ]] && { echo ""; return 0; }
  awk -F: -v b="$base" '$1 ~ "^" b {gsub(/[[:space:]]*/,"",$2); print $2; exit}' "$p" || true
}

get_home_from_pmon() {     # $1=SID -> deduz do binário do PMON
  local sid="$1" pid exe oh
  pid="$(pgrep -f "(ora_)?pmon[_-]${sid}" | head -n1 || true)"
  [[ -z "$pid" ]] && { echo ""; return 0; }
  exe="$(readlink -f "/proc/${pid}/exe" 2>/dev/null || true)"
  [[ -z "$exe" ]] && { echo ""; return 0; }
  oh="$(dirname "$(dirname "$exe")")"   # .../product/<ver>/bin/oracle -> OH = dirname(dirname)
  echo "$oh"
}

resolve_oracle_home() {    # $1=SID  (fallback chain)
  local sid="$1" oh=""
  oh="$(get_from_oratab_exact "$ORATAB_PATH" "$sid")"
  [[ -n "$oh" ]] && { echo "$oh"; return 0; }
  oh="$(get_from_oratab_dbname "$ORATAB_PATH" "$sid")"
  [[ -n "$oh" ]] && { echo "$oh"; return 0; }
  oh="$(get_home_from_pmon "$sid")"
  [[ -n "$oh" ]] && { echo "$oh"; return 0; }
  [[ -n "${ORACLE_HOME:-}" ]] && { echo "$ORACLE_HOME"; return 0; }
  echo ""
}

# ---------- read sids file ----------
declare -a SID_LIST OH_LIST
while IFS= read -r raw; do
  # trim
  line="$(echo "$raw" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
  [[ -z "$line" || "$line" =~ ^# ]] && continue

  sid=""
  oh=""

  if [[ "$line" == *","* ]]; then
    # CSV: SID,OH,(desc… ignored)
    sid="$(echo "$line" | awk -F, '{gsub(/^[ \t]+|[ \t]+$/,"",$1); print $1}')"
    oh="$(echo  "$line" | awk -F, '{gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2}')"
  else
    # whitespace: SID [OH]
    sid="$(echo "$line" | awk '{print $1}')"
    oh="$(echo  "$line" | awk '{print $2}')"
  fi

  [[ -z "$sid" ]] && continue
  SID_LIST+=("$sid")
  OH_LIST+=("${oh:-}")
done < "$SIDS_FILE"

[[ ${#SID_LIST[@]} -eq 0 ]] && { echo "No SIDs parsed from ${SIDS_FILE}"; exit 1; }

echo "SIDs to process: ${SID_LIST[*]}"

# ---------- output header ----------
if [[ -n "${OUTFILE:-}" && ! -f "${OUTFILE}" ]]; then
  echo "SID,NAME,OPEN_MODE,TS,NOTE" > "${OUTFILE}"
fi

# ---------- SQL (quoted to avoid $ expansion) ----------
read -r -d '' SQL_QUERY <<'SQL'
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 VERIFY OFF ECHO OFF
SELECT name||','||open_mode||','||TO_CHAR(SYSDATE,'YYYY-MM-DD"T"HH24:MI:SS')
FROM gv$database;
EXIT
SQL

ok=0; err=0

for i in "${!SID_LIST[@]}"; do
  SID="${SID_LIST[$i]}"
  OH_IN="${OH_LIST[$i]}"

  # skip ASM
  if [[ "$SID" == +ASM* || "$SID" == ASM* ]]; then
    echo "-------------------------------------------"
    echo "SID: $SID (ASM) -> skipping"
    [[ -n "${OUTFILE:-}" ]] && echo "$SID,,,,$(printf 'ASM skipped')" >> "${OUTFILE}"
    continue
  fi

  echo "-------------------------------------------"
  echo "SID: $SID"

  # Resolve OH: prefer the one from file; otherwise fallback chain
  OH="$OH_IN"
  if [[ -z "$OH" ]]; then
    OH="$(resolve_oracle_home "$SID")"
  fi

  if [[ -z "$OH" || ! -x "$OH/bin/sqlplus" ]]; then
    echo "  ERROR: Invalid ORACLE_HOME (no sqlplus): '$OH'"
    ((err++))
    [[ -n "${OUTFILE:-}" ]] && echo "$SID,,,,$(printf 'Invalid OH or sqlplus missing')" >> "${OUTFILE}"
    continue
  fi

  export ORACLE_HOME="$OH"
  export PATH="$ORACLE_HOME/bin:$PATH"
  export ORACLE_SID="$SID"
  echo "  ORACLE_HOME: $ORACLE_HOME"
  echo "  sqlplus:     $(command -v sqlplus)"

  # Execute
  if [[ $AS_SYSDBA -eq 1 || -z "$DB_USER" ]]; then
    echo "  Using: sqlplus -L -s / as sysdba"
    output="$(printf "%s\n" "$SQL_QUERY" | sqlplus -L -s "/ as sysdba" 2>&1)" || true
  else
    echo "  Using: sqlplus -L -s ${DB_USER}/***"
    output="$(printf "%s\n" "$SQL_QUERY" | sqlplus -L -s "${DB_USER}/${DB_PASS}" 2>&1)" || true
  fi

  if [[ -z "$output" ]]; then
    echo "  ERROR: empty output"
    ((err++))
    [[ -n "${OUTFILE:-}" ]] && echo "$SID,,,,$(printf 'empty output')" >> "${OUTFILE}"
    continue
  fi

  had=0 rc=0 note=""
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    had=1
    if [[ "$line" =~ ^(ORA-|SP2-|ERROR|Usage:|/bin/bash: sqlplus:) ]]; then
      echo "  ERROR: $line"
      rc=1
      note="$line"
      continue
    fi
    IFS=',' read -r NAME OPEN_MODE TS <<< "${line},,"
    [[ -z "${NAME:-}" ]] && continue
    printf "  %-30s  %-16s  %s\n" "$NAME" "$OPEN_MODE" "$TS"
    [[ -n "${OUTFILE:-}" ]] && printf "%s,%s,%s,%s,%s\n" "$SID" "$NAME" "$OPEN_MODE" "$TS" "$note" >> "${OUTFILE}"
  done <<< "$output"

  if [[ $had -eq 0 || $rc -ne 0 ]]; then
    ((err++))
    [[ -n "${OUTFILE:-}" && -z "$note" ]] && echo "$SID,,,,$(printf 'no rows')" >> "${OUTFILE}"
  else
    ((ok++))
  fi
done

echo "-------------------------------------------"
echo "Finished. OK=${ok} ERR=${err}"
