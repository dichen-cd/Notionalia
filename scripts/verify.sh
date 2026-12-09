#!/usr/bin/env bash
# Acceptance checks. Live page checks run only when the NOTIONALIA_PAGE_* /
# NOTIONALIA_*_TEXT variables point at a page in your own Notion workspace.
set -uo pipefail

cd "$(dirname "$0")/.."
BIN=".build/debug/notionalia-probe"
PAGE_ID="${NOTIONALIA_PAGE_ID:-}"
PAGE_TITLE="${NOTIONALIA_PAGE_TITLE:-}"
EXACT_TEXT="${NOTIONALIA_EXACT_TEXT:-}"
PARTIAL_TEXT="${NOTIONALIA_PARTIAL_TEXT:-}"

pass=0; fail=0; skip=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ok()   { printf '  \033[32mPASS\033[0m %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=$((fail+1)); }
note() { printf '  \033[33mSKIP\033[0m %s\n' "$1"; skip=$((skip+1)); }

echo "== build =="
if swift build 2>&1 | grep -qE 'error:'; then
  bad "swift build"
  exit 1
fi
ok "swift build"

echo "== M2 shell logic =="
if .build/debug/notionalia-checks > "$TMP/checks.txt" 2>&1; then
  ok "core checks ($(grep -c 'PASS' "$TMP/checks.txt") assertions)"
else
  bad "core checks"
  grep 'FAIL' "$TMP/checks.txt" | head -5
fi

echo "== i18n =="
if python3 scripts/check-i18n.py > "$TMP/i18n.txt" 2>&1; then
  ok "i18n ($(tail -1 "$TMP/i18n.txt"))"
else
  bad "i18n check"
  sed -n '1,8p' "$TMP/i18n.txt"
fi

echo "== M3 streaming (live opencode serve) =="
CHAT=".build/debug/notionalia-chat"
if ! "$CHAT" --health > "$TMP/health.txt" 2>&1; then
  note "opencode serve not reachable ($(head -1 "$TMP/health.txt"))"
  note "M3 streaming end-to-end"
else
  ok "opencode serve reachable"
  mkdir -p /tmp/notionalia-ws3
  QUOTA_OK=1
  if timeout 90 "$CHAT" --text "Reply with exactly: ok" --json --timeout 60 \
       --dir /tmp/notionalia-ws3 > "$TMP/chat.jsonl" 2> "$TMP/chat.err"; then
    python3 - "$TMP/chat.jsonl" <<'PY'
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip().startswith('{')]
first=next((r['ms'] for r in rows if r.get('type')=='session.step.first-token'),None)
final=next((r.get('text','') for r in rows if r.get('type')=='final'),'')
checks={
  f'first token {first} ms < 3000': first is not None and first < 3000,
  'final text is "ok"': final.strip().lower()=='ok',
  'turn completed': any(r.get('type')=='session.execution.succeeded' for r in rows),
}
for name,good in checks.items():
    print(('  \033[32mPASS\033[0m ' if good else '  \033[31mFAIL\033[0m ')+name)
sys.exit(0 if all(checks.values()) else 1)
PY
    if [ $? -eq 0 ]; then pass=$((pass+3)); else fail=$((fail+1)); fi
  elif grep -qi "usage limit\|free-limit\|HTTP 429" "$TMP/chat.err"; then
    QUOTA_OK=0
    note "model quota exhausted; live streaming checks skipped"
    skip=$((skip+3))
  else
    bad "chat turn failed"
    tail -3 "$TMP/chat.err"
  fi

  # Stop must acknowledge quickly and end the turn.
  if [ "${QUOTA_OK:-1}" = "0" ]; then
    note "interrupt check skipped (quota)"
  else
    timeout 90 "$CHAT" --text "Count from 1 to 2000, one number per line. Do not skip any number." --json \
      --timeout 60 --dir /tmp/notionalia-ws3 --interrupt-after 2500 \
      > "$TMP/stop.jsonl" 2> "$TMP/stop.err"
    if python3 - "$TMP/stop.jsonl" <<'PY'
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip().startswith('{')]
good=any(r.get('type')=='session.execution.interrupted' for r in rows)
print(('  \033[32mPASS\033[0m ' if good else '  \033[31mFAIL\033[0m ')+'interrupt ends the turn')
sys.exit(0 if good else 1)
PY
    then pass=$((pass+1)); else fail=$((fail+1)); fi
  fi
fi

if .build/debug/notionalia --self-check > "$TMP/selfcheck.txt" 2>&1; then
  ok "panel layout ($(grep -o 'subviews=[0-9]* ambiguous=[0-9]*' "$TMP/selfcheck.txt" | head -1))"
else
  bad "panel layout self-check"
  sed -n '1,8p' "$TMP/selfcheck.txt"
fi

if [ -x .build/debug/notionalia ]; then ok "notionalia app binary built"; else bad "notionalia app binary missing"; fi

echo "== scripts =="
for script in scripts/build.sh scripts/install.sh scripts/package.sh scripts/demo-shot.sh; do
  if bash -n "$script" 2>/dev/null; then ok "$(basename "$script") parses"; else bad "$(basename "$script") syntax"; fi
done
if [ -x scripts/build.sh ] && [ -x scripts/install.sh ]; then
  ok "build/install scripts are executable"
else
  bad "build/install scripts are not executable"
fi
if scripts/install.sh --dry-run > "$TMP/install-dry.txt" 2>&1 &&
   grep -q "target: /Applications/Notionalia.app" "$TMP/install-dry.txt"; then
  ok "installer dry run"
else
  bad "installer dry run"
  sed -n '1,6p' "$TMP/install-dry.txt"
fi

echo "== cache =="
"$BIN" --dictionary > "$TMP/dict.json" 2>/dev/null
COUNT=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$TMP/dict.json" 2>/dev/null || echo 0)
if [ "$COUNT" -gt 100 ]; then
  ok "page index: $COUNT pages"
elif [ "$COUNT" -gt 0 ]; then
  note "page index: $COUNT pages (open more pages in Notion to warm the cache)"
else
  bad "page index is empty"
fi

echo "== page-specific checks =="
if [ -z "$PAGE_ID" ] || [ -z "$PAGE_TITLE" ] || [ -z "$EXACT_TEXT" ] || [ -z "$PARTIAL_TEXT" ]; then
  note "page checks skipped; set NOTIONALIA_PAGE_ID, NOTIONALIA_PAGE_TITLE, NOTIONALIA_EXACT_TEXT and NOTIONALIA_PARTIAL_TEXT"
  skip=$((skip+6))
else
  echo "== identity (title -> page id) =="
  "$BIN" --title "$PAGE_TITLE | Private - x | y" --no-selection --no-viewport --no-document \
    --compact > "$TMP/identity.json" 2>/dev/null
  GOT=$(python3 -c 'import json,sys; print((json.load(open(sys.argv[1])).get("identity") or {}).get("pageID") or "")' "$TMP/identity.json")
  SRC=$(python3 -c 'import json,sys; print((json.load(open(sys.argv[1])).get("identity") or {}).get("source") or "")' "$TMP/identity.json")
  if [ "$GOT" = "$PAGE_ID" ]; then ok "db-title resolved $GOT ($SRC)"; else bad "expected $PAGE_ID, got '$GOT'"; fi

  echo "== document render =="
  "$BIN" --page-id "$PAGE_ID" --no-selection --no-viewport --compact > "$TMP/doc.json" 2>/dev/null
  if python3 - "$PAGE_TITLE" "$TMP/doc.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[2])); md=(d.get('document') or {}).get('markdown','')
title=sys.argv[1]
checks={
 'starts with page title': md.startswith('# '+title),
 'has checkbox or bullet': ('- [ ] ' in md) or ('- [x] ' in md) or ('- ' in md),
 'no bare mention placeholder': '‣' not in md,
 'no unresolved ref marker': '⟦ref⟧' not in md,
 'non-trivial length': len(md) > 200,
}
for name,good in checks.items():
    print(('  \033[32mPASS\033[0m ' if good else '  \033[31mFAIL\033[0m ')+name)
sys.exit(0 if all(checks.values()) else 1)
PY
  then pass=$((pass+1)); else fail=$((fail+1)); fi

  echo "== block resolution =="
  "$BIN" --page-id "$PAGE_ID" --selection-text "$EXACT_TEXT" --no-viewport --no-document \
    --compact > "$TMP/exact.json" 2>/dev/null
  if python3 - "$TMP/exact.json" <<'PY'
import json,sys
b=json.load(open(sys.argv[1])).get('block') or {}
good = b.get('matchedBy')=='exact-block' and b.get('confidence')=='high' and b.get('blockID')
print(('  \033[32mPASS\033[0m ' if good else '  \033[31mFAIL\033[0m ')+f"exact text -> {b.get('blockID')} ({b.get('matchedBy')})")
sys.exit(0 if good else 1)
PY
  then pass=$((pass+1)); else fail=$((fail+1)); fi

  "$BIN" --page-id "$PAGE_ID" --selection-text "$PARTIAL_TEXT" --no-viewport --no-document \
    --compact > "$TMP/partial.json" 2>/dev/null
  if python3 - "$TMP/partial.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); b=d.get('block') or {}
good = bool(b.get('blockID')) and b.get('confidence') in ('high','medium')
print(('  \033[32mPASS\033[0m ' if good else '  \033[31mFAIL\033[0m ')+f"partial text -> {b.get('blockID')} ({b.get('matchedBy')})")
print(f"           resolver {d.get('timings',{}).get('blockResolver',0):.1f} ms")
sys.exit(0 if good else 1)
PY
  then pass=$((pass+1)); else fail=$((fail+1)); fi

  echo "== concurrency (10 parallel probes) =="
  for i in $(seq 1 10); do
    "$BIN" --page-id "$PAGE_ID" --no-selection --no-viewport --compact \
      > "$TMP/c$i.json" 2> "$TMP/c$i.err" &
  done
  wait
  okruns=0
  for i in $(seq 1 10); do
    if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d.get("document")' "$TMP/c$i.json" 2>/dev/null; then
      okruns=$((okruns+1))
    fi
  done
  if [ "$okruns" -eq 10 ]; then ok "10/10 probes returned a document"; else bad "$okruns/10 probes succeeded"; fi
  if grep -qi "busy" "$TMP"/*.err 2>/dev/null; then bad "SQLITE_BUSY observed"; else ok "no SQLITE_BUSY"; fi

fi

echo "== live AX (needs unlocked screen + Notion frontmost) =="
"$BIN" --no-selection --compact > "$TMP/live.json" 2>/dev/null
python3 - "$TMP/live.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
t=d.get('target') or {}
if not t.get('frontmost'):
    print('  \033[33mSKIP\033[0m Notion is not frontmost (screen locked or another app is active)')
    sys.exit(2)
v=d.get('viewport') or {}
if v.get('chars',0) > 0:
    print(f"  \033[32mPASS\033[0m viewport: {v.get('chars')} chars from {v.get('nodeCount')} AX nodes")
    sys.exit(0)
print(f"  \033[31mFAIL\033[0m viewport empty (source={v.get('source')}, nodes={v.get('nodeCount')})")
sys.exit(1)
PY
case $? in 0) pass=$((pass+1));; 2) skip=$((skip+1));; *) fail=$((fail+1));; esac

echo
echo "passed $pass, failed $fail, skipped $skip"
[ "$fail" -eq 0 ]
