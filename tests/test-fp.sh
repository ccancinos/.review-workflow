#!/bin/bash
# tests/test-fp.sh — fingerprints: review-accounting.sh fp "<key>" (golden vectors: fixtures/fp/vectors.tsv).
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
t_init test-fp

RA="$T_HARNESS/bin/review-accounting.sh"
VECTORS="$T_TESTS/fixtures/fp/vectors.tsv"
[ -f "$RA" ] || { t_fail "T-FP-0 bin/review-accounting.sh exists"; t_done; }
[ -f "$VECTORS" ] || { t_fail "T-FP-0 fixtures/fp/vectors.tsv exists"; t_done; }

# the standalone script was merged into review-accounting.sh
t_ok "T-FP-5 bin/review-fp.sh no longer exists" test ! -e "$T_HARNESS/bin/review-fp.sh"

# ---- golden vectors ---------------------------------------------------------------------------
vector_count=0
while IFS="$(printf '\t')" read -r key expected; do
  case "$key" in "" | "#"*) continue ;; esac
  vector_count=$((vector_count + 1))
  t_run -- "$RA" fp "$key"
  t_eq "T-FP-1 vector $vector_count: $key" "$expected" "$T_OUT"
  t_rc "T-FP-1 vector $vector_count exits 0" 0
  t_eq "T-FP-1 vector $vector_count prints only the fingerprint (no stderr)" "" "$T_ERR"
  case "$T_OUT" in
    fp-????????) t_pass "T-FP-1 vector $vector_count shape fp-<8 hex>" ;;
    *) t_fail "T-FP-1 vector $vector_count shape fp-<8 hex>" "$T_OUT" ;;
  esac
done <"$VECTORS"
if [ "$vector_count" -ge 4 ]; then t_pass "T-FP-1 the vectors file holds at least 4 vectors"; else t_fail "T-FP-1 the vectors file holds at least 4 vectors" "$vector_count"; fi

# ---- normalization ----------------------------------------------------------------------------
K1="acme/api:src/orders.ts:createOrder:skill:x/rule"
t_run -- "$RA" fp "ACME/API:SRC/ORDERS.TS:CREATEORDER:SKILL:X/RULE"
t_eq "T-FP-2 case-insensitive" "fp-6ce174f3" "$T_OUT"
t_run -- "$RA" fp "  acme/api:src/orders.ts:createOrder:skill:x/rule  "
t_eq "T-FP-2 leading/trailing spaces ignored" "fp-6ce174f3" "$T_OUT"
t_run -- "$RA" fp "$K1"
same_key="$T_OUT"
t_run -- "$RA" fp "judgment no tests"
spaced_key="$T_OUT"
t_run -- "$RA" fp "judgment   no  tests"
t_eq "T-FP-2 whitespace runs collapse" "$spaced_key" "$T_OUT"
t_run -- "$RA" fp "$(printf 'judgment\tno\n tests')"
t_eq "T-FP-2 tabs/newlines count as whitespace" "$spaced_key" "$T_OUT"
t_run -- "$RA" fp judgment no tests
t_eq "T-FP-2 unquoted words join with a space" "$spaced_key" "$T_OUT"

# ---- identity ---------------------------------------------------------------------------------
t_run -- "$RA" fp "$K1"
t_eq "T-FP-3 same key → same fp (stable)" "$same_key" "$T_OUT"
t_run -- "$RA" fp "acme/api:src/orders.ts:createOrder:skill:x/other-rule"
if [ "$T_OUT" != "$same_key" ]; then t_pass "T-FP-3 different criterion → different fp"; else t_fail "T-FP-3 different criterion → different fp"; fi
t_run -- "$RA" fp "acme/web:src/orders.ts:createOrder:skill:x/rule"
if [ "$T_OUT" != "$same_key" ]; then t_pass "T-FP-3 different repo → different fp"; else t_fail "T-FP-3 different repo → different fp"; fi

# ---- usage errors -----------------------------------------------------------------------------
t_run -- "$RA" fp ""
t_rc "T-FP-4 empty key → 2" 2
t_eq "T-FP-4 empty key prints nothing on stdout" "" "$T_OUT"
t_contains "T-FP-4 empty key says so on stderr" "$T_ERR" "empty key"
t_run -- "$RA" fp "   "
t_rc "T-FP-4 whitespace-only key → 2" 2
t_run -- "$RA" fp
t_rc "T-FP-4 no argument → 2" 2
t_contains "T-FP-4 no argument prints the usage" "$T_ERR" "review-accounting.sh fp"

t_done
