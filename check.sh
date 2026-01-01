#!/usr/bin/env bash
# =============================================================================
# check.sh — pre-publish self-check for a plugin
# =============================================================================
# Verifies the mechanical parts of the quality bar (docs/QUALITY.md):
#   - bash syntax on every shell script
#   - shellcheck, if installed
#   - no leftover template placeholders
#   - no obviously-committed secrets
# Exits non-zero if anything fails. The parts a script CAN'T check (error
# handling, async polling, urlencoding) are still on you — see docs/QUALITY.md.
# =============================================================================

set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

fail=0
c_grn=$'\033[0;32m'; c_red=$'\033[0;31m'; c_yel=$'\033[1;33m'; c_nc=$'\033[0m'
ok()   { echo "  ${c_grn}✓${c_nc} $*"; }
bad()  { echo "  ${c_red}✗${c_nc} $*"; fail=1; }
warn() { echo "  ${c_yel}!${c_nc} $*"; }

scripts=(plugin.sh check.sh test.sh)
while IFS= read -r f; do scripts+=("$f"); done < <(find lib -name '*.sh' 2>/dev/null)

echo "── syntax (bash -n) ──"
for f in "${scripts[@]}"; do
  [[ -f "$f" ]] || continue
  if bash -n "$f" 2>/dev/null; then ok "$f"; else bad "$f has a syntax error"; fi
done

echo "── shellcheck ──"
if command -v shellcheck >/dev/null 2>&1; then
  for f in "${scripts[@]}"; do
    [[ -f "$f" ]] || continue
    if shellcheck -S warning "$f" >/dev/null 2>&1; then ok "$f"; else
      bad "$f has shellcheck warnings — run: shellcheck $f"; fi
  done
else
  warn "shellcheck not installed — skipping (install it for the full check)"
fi

echo "── placeholders (did you rename everything?) ──"
# check.sh / CONTRIBUTING.md legitimately mention the placeholder name.
placeholders=$(grep -rIl --exclude-dir=.git \
  -e 'my-plugin' -e 'Replace this' -e 'my-real-name' . 2>/dev/null \
  | grep -v -e 'check.sh' -e 'CONTRIBUTING.md' || true)
# Is this the unmodified template itself? If so, placeholders are expected —
# warn instead of fail. A real fork replaces the name and this becomes a hard fail.
is_template=false
grep -q 'THIS_IS_THE_TEMPLATE_MARKER' plugin.json 2>/dev/null \
  && grep -q '"name": "my-plugin"' plugin.json 2>/dev/null && is_template=true
if [[ -z "$placeholders" ]]; then
  ok "no template placeholders left"
elif [[ "$is_template" == "true" ]]; then
  warn "this is the template itself — placeholders expected; a fork must replace them"
else
  bad "template placeholders remain in:"; echo "$placeholders" | sed 's/^/      /'
fi

echo "── secret scan ──"
# Look for likely committed credentials in tracked files (not .env, not examples).
secret_hits=$(grep -rInE --exclude-dir=.git --exclude='.env.example' --exclude='check.sh' \
  -e '(password|passwd|secret|token|api[_-]?key)[[:space:]]*[:=][[:space:]]*['"'"'"][A-Za-z0-9/+_-]{16,}' \
  -e 'AKIA[0-9A-Z]{16}' \
  -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' \
  . 2>/dev/null || true)
if [[ -z "$secret_hits" ]]; then
  ok "no obvious secrets in tracked files"
else
  bad "possible secret(s) committed:"; echo "$secret_hits" | sed 's/^/      /'
fi

echo
if [[ $fail -eq 0 ]]; then
  echo "${c_grn}check.sh: PASS${c_nc} — mechanical checks clean."
  echo "Now confirm the rest by hand: docs/QUALITY.md (error handling, async polling, exit codes)."
  exit 0
else
  echo "${c_red}check.sh: FAIL${c_nc} — fix the items above."
  exit 1
fi
