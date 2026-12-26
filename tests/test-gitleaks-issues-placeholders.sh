#!/usr/bin/env bash
# Regression contract for .gitleaks.issues.toml rule
# revealui-postgres-connection-with-credentials.
#
# Shell-variable placeholders on BOTH sides of the colon are not credentials.
# A literal user or a literal password must still be reported.
# Shell expansions that carry an operator or a default value, such as
# ${PASS:-secret}, ${PASS:=secret}, ${PASS-secret}, ${PASS:+secret},
# ${PASS:?secret} or ${PASS/old/secret}, can embed a literal credential,
# so they must still be reported.
# Sample strings are assembled at runtime so this tracked file is not itself
# a connection-string finding for the repository gitleaks scan.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$ROOT/.gitleaks.issues.toml"
RULE="revealui-postgres-connection-with-credentials"

if ! command -v gitleaks >/dev/null 2>&1; then
  echo "FAIL: gitleaks is required on PATH"
  exit 1
fi
if [[ ! -f "$CONFIG" ]]; then
  echo "FAIL: missing $CONFIG"
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is required on PATH to read the gitleaks JSON report"
  exit 1
fi

PASS=0
FAIL=0
pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

scheme_pg="postgres"
scheme_pgl="postgresql"
scheme_my="mysql"
scheme_mo="mongodb"
scheme_mos="mongodb+srv"
sep="://"
at="@"

dollar='$'
lb='{'
rb='}'
ph() { printf '%s%s%s%s' "$dollar" "$lb" "$1" "$rb"; }

scan_file() {
  local file=$1
  local report="$TMP/report.json"
  local code=0
  set +e
  gitleaks detect --no-git --no-banner --redact --config "$CONFIG" --source "$file" --report-format json --report-path "$report" >"$TMP/scan.log" 2>&1
  code=$?
  set -e
  printf '%s' "$code" >"$TMP/scan.rc"
}

rule_hit() {
  python3 - "$TMP/report.json" "$RULE" <<'PY'
import json, sys
path, rule = sys.argv[1], sys.argv[2]
try:
    data = json.load(open(path))
except Exception:
    sys.exit(2)
if not isinstance(data, list):
    sys.exit(2)
hits = [item for item in data if item.get("RuleID") == rule]
sys.exit(0 if hits else 1)
PY
}

expect_clean() {
  local name=$1
  local text=$2
  local file="$TMP/case.txt"
  printf '%s\n' "$text" >"$file"
  scan_file "$file"
  local code
  code="$(cat "$TMP/scan.rc")"
  if [[ "$code" -gt 1 ]]; then
    fail "$name (gitleaks exit $code)"
    return
  fi
  set +e
  rule_hit
  local hit=$?
  set -e
  if [[ "$hit" -eq 0 ]]; then
    fail "$name (placeholder was reported)"
  elif [[ "$hit" -eq 1 && "$code" -eq 0 ]]; then
    pass "$name"
  else
    fail "$name (unexpected gitleaks exit $code, report status $hit)"
  fi
}

expect_finding() {
  local name=$1
  local text=$2
  local file="$TMP/case.txt"
  printf '%s\n' "$text" >"$file"
  scan_file "$file"
  local code
  code="$(cat "$TMP/scan.rc")"
  if [[ "$code" -gt 1 ]]; then
    fail "$name (gitleaks exit $code)"
    return
  fi
  set +e
  rule_hit
  local hit=$?
  set -e
  if [[ "$hit" -eq 0 && "$code" -eq 1 ]]; then
    pass "$name"
  else
    fail "$name (expected $RULE, gitleaks exit $code, report status $hit)"
  fi
}

U="$(ph _user)"
P="$(ph _p)"
USERV="$(ph USER)"
PASSV="$(ph PASS)"
DBU="$(ph DB_USER)"
DBP="$(ph DB_PASSWORD)"

expect_clean "pr body interpolated postgresql placeholder" \
  "Interpolated URLs such as \`${scheme_pgl}${sep}${U}:${P}${at}...\` are not treated as credentials."
expect_clean "postgres both sides shell variables" \
  "${scheme_pg}${sep}${USERV}:${PASSV}${at}host:5432/db"
expect_clean "postgresql named env placeholders" \
  "${scheme_pgl}${sep}${DBU}:${DBP}${at}localhost:5432/app"
expect_clean "mysql both sides shell variables" \
  "${scheme_my}${sep}$(ph MYSQL_USER):$(ph MYSQL_PASSWORD)${at}127.0.0.1:3306/app"
expect_clean "mongodb both sides shell variables" \
  "${scheme_mo}${sep}$(ph MONGO_USER):$(ph MONGO_PASS)${at}localhost:27017/app"
expect_clean "mongodb+srv both sides shell variables" \
  "${scheme_mos}${sep}$(ph MONGO_USER):$(ph MONGO_PASS)${at}cluster.example/app"

expect_finding "postgresql literal user and literal password" \
  "${scheme_pgl}${sep}user:secret${at}host/db"
expect_finding "postgres literal admin password" \
  "${scheme_pg}${sep}admin:p4ssw0rd${at}db.internal:5432/prod"
expect_finding "postgres literal admin and RealPass123" \
  "${scheme_pg}${sep}admin:RealPass123${at}host/db"
expect_finding "postgres variable user and literal password" \
  "${scheme_pg}${sep}${USERV}:RealPass123${at}host/db"
expect_finding "postgres literal user and variable password" \
  "${scheme_pg}${sep}admin:${PASSV}${at}host/db"
expect_finding "mysql literal credentials" \
  "${scheme_my}${sep}root:secret${at}localhost/db"
expect_finding "mongodb+srv literal credentials" \
  "${scheme_mos}${sep}user:secret${at}cluster.example/db"

same="${scheme_pg}${sep}${USERV}:${PASSV}${at}host/db and ${scheme_pgl}${sep}admin:RealPass123${at}db/prod"
expect_finding "same line keeps literal credential beside placeholders" "$same"

# Shell expansions with an operator or default value must stay findings.
PGU="$(ph PGUSER)"
PGPASS_DEFAULT="$(ph 'PGPASS:-RealProdPassword123')"
expect_finding "postgres password default value :- embeds literal"   "${scheme_pg}${sep}${PGU}:${PGPASS_DEFAULT}${at}prod.db.internal/app"
expect_finding "postgresql password default value :- embeds literal"   "${scheme_pgl}${sep}${PGU}:${PGPASS_DEFAULT}${at}prod.db.internal/app"
expect_finding "mysql password default value :- embeds literal"   "${scheme_my}${sep}${PGU}:${PGPASS_DEFAULT}${at}prod.db.internal/app"
expect_finding "mongodb password default value :- embeds literal"   "${scheme_mo}${sep}${PGU}:${PGPASS_DEFAULT}${at}prod.db.internal/app"
expect_finding "mongodb+srv password default value :- embeds literal"   "${scheme_mos}${sep}${PGU}:${PGPASS_DEFAULT}${at}prod.db.internal/app"
expect_finding "postgres password assign default := embeds literal"   "${scheme_pg}${sep}${PGU}:$(ph 'PGPASS:=RealProdPassword123')${at}prod.db.internal/app"
expect_finding "postgres unset default - on both sides embeds literal"   "${scheme_pg}${sep}$(ph 'PGUSER-admin'):$(ph 'PGPASS-RealProdPassword123')${at}prod.db.internal/app"
expect_finding "postgres password alternate value :+ embeds literal"   "${scheme_pg}${sep}${PGU}:$(ph 'PGPASS:+RealProdPassword123')${at}prod.db.internal/app"
expect_finding "postgres password error if unset :? embeds literal"   "${scheme_pg}${sep}${PGU}:$(ph 'PGPASS:?RealProdPassword123')${at}prod.db.internal/app"
expect_finding "postgres password pattern substitution /old/new embeds literal"   "${scheme_pg}${sep}${PGU}:$(ph 'PGPASS/old/RealProdPassword123')${at}prod.db.internal/app"
expect_finding "postgres punctuation inside user braces"   "${scheme_pg}${sep}$(ph 'secret_value_with_punctuation!#$%'):$(ph PASS)${at}host/db"
expect_finding "postgres plus sign inside both braces"   "${scheme_pg}${sep}$(ph 'a+b'):$(ph 'c+d')${at}host/db"

same_default="${scheme_pg}${sep}${PGU}:${PGPASS_DEFAULT}${at}prod.db.internal/app and ${scheme_pgl}${sep}admin:RealPass123${at}db/prod"
expect_finding "same line keeps literal credential beside default value expansion" "$same_default"

echo "gitleaks $(gitleaks version)"
echo "passed=$PASS failed=$FAIL"
if [[ "$FAIL" -ne 0 ]]; then
  exit 1
fi
