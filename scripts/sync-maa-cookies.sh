#!/usr/bin/env bash
# sync-maa-cookies.sh — keep the telegram bot's muse.ai login in sync with MAA's.
#
# MAA (MuseAutoApprove) holds the live muse.ai session in
#   ~/workspace/muse-guardian/MuseAutoApprove/data/cookies.json (hatch_sess)
# The telegram bot (muse-cli) reads its session from
#   ~/.config/muse-cli/cookies.txt (Netscape format, written by `muse-cli auth export`)
# MAA re-authenticates from time to time (cookies.json rewritten with a new
# hatch_sess); the bot's copy then goes stale and its gateway warm-up 401s
# ("cookies expired? re-export"). This script copies the current MAA
# hatch_sess into the bot's file whenever it differs, and restarts the bot
# so the new session is verified live.
#
# Idempotent: when the two already match it does nothing and exits 0.
# Optional install component: `install.sh --with-maa-sync` puts this in
# ~/.local/bin; call it from a watchdog loop (e.g. every 60s) and before
# (re)starting the bot. The same injection logic is built into muse-cli
# as `muse-cli auth sync-maa` (src/muse_cli/maa_sync.py) — keep the two
# in step when editing either.
# Best-effort: never fail the caller, never print cookie values; logs
# only names, lengths and actions.
# Env overrides: MAA_COOKIES, BOT_COOKIES, BOT_RUN (bot start script;
# default ~/workspace/muse-cli-telegram-run.sh if present, else
# `muse-cli telegram run`), BOT_LOG, SYNC_LOG, SYNC_LOCK,
# SYNC_SKIP_LOCK=1 (caller already holds the restore lock),
# SYNC_NO_RESTART=1 (update the file only, do not restart the bot).
set -u
MAA_COOKIES="${MAA_COOKIES:-$HOME/workspace/muse-guardian/MuseAutoApprove/data/cookies.json}"
BOT_COOKIES="${BOT_COOKIES:-$HOME/.config/muse-cli/cookies.txt}"
BOT_RUN="${BOT_RUN:-$HOME/workspace/muse-cli-telegram-run.sh}"
BOT_LOG="${BOT_LOG:-$HOME/workspace/muse-cli-telegram.log}"
LOG="${SYNC_LOG:-$HOME/workspace/setup/logs/sync-maa-cookies.log}"
LOCK="${SYNC_LOCK:-$HOME/workspace/muse-guardian/.restore-lock}"
mkdir -p "$(dirname "$LOG")"
log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$*" >>"$LOG"; }

# Serialize with the restore paths (they also (re)start the bot). Non-blocking:
# if a restore is running, exit quietly and retry on the next loop iteration.
# Callers that already hold the lock (restore-all.sh) set SYNC_SKIP_LOCK=1.
if [[ "${SYNC_SKIP_LOCK:-0}" != "1" ]]; then
  mkdir -p "$(dirname "$LOCK")"
  exec 9>"$LOCK"
  if ! flock -n 9; then log "sync skipped: restore lock busy"; echo "skipped: lock busy"; exit 0; fi
fi

# Compare the two sessions and rewrite the bot file when they differ.
# python exit codes: 0 in-sync, 2 synced (file updated), 1 no valid MAA session.
SYNC_OUT="$(python3 - "$MAA_COOKIES" "$BOT_COOKIES" <<'PYEOF'
import json, os, shutil, sys

def bot_value(raw):
    # single-line curl style: hatch_sess=<value> (no tabs)
    for line in raw.splitlines():
        line = line.strip()
        if line.startswith('hatch_sess=') and '\t' not in line:
            return line[len('hatch_sess='):]
    # Netscape cookie-jar format (tab-separated)
    for line in raw.splitlines():
        if not line or line.startswith('#'):
            continue
        cols = line.split('\t')
        if len(cols) >= 7 and cols[5] == 'hatch_sess':
            return cols[6]
    return None

maa_path, bot_path = sys.argv[1], sys.argv[2]
try:
    d = json.load(open(maa_path))
except Exception as e:
    print('error: cannot read MAA cookies: %s' % e); sys.exit(3)
c = next((x for x in d if isinstance(x, dict) and x.get('name') == 'hatch_sess'), None) if isinstance(d, list) else None
v = (c or {}).get('value') or ''
if not v:
    print('no-maa-session'); sys.exit(1)
if any(ch in v for ch in ('\t', '\n', '\r', ';')):
    print('error: MAA cookie value has unsafe chars'); sys.exit(3)
cur = None
if os.path.exists(bot_path):
    try:
        cur = bot_value(open(bot_path).read())
    except Exception:
        cur = None
if cur == v:
    print('in-sync len=%d' % len(v)); sys.exit(0)
# Write the new file in Netscape format, exactly as `muse-cli auth export` does.
if os.path.exists(bot_path):
    shutil.copy2(bot_path, bot_path + '.bak')
dom = c.get('domain', '.muse.ai')
line = '\t'.join([dom, 'TRUE' if dom.startswith('.') else 'FALSE', c.get('path', '/'), 'TRUE' if c.get('secure') else 'FALSE', str(int(c.get('expires', 0) or 0)), 'hatch_sess', v])
with open(bot_path, 'w') as fh:
    fh.write('# Netscape HTTP Cookie File\n' + line + '\n')
os.chmod(bot_path, 0o600)
print('synced len=%d' % len(v)); sys.exit(2)
PYEOF
)"
rc=$?
log "sync: $SYNC_OUT"
case "$rc" in
  0) echo "in-sync"; exit 0 ;;
  1) echo "skipped: no valid MAA session (bot file left alone)"; exit 0 ;;
  2) ;;
  *) echo "skipped: $SYNC_OUT"; exit 0 ;;
esac

# The file was updated. Restart the bot so the new session is verified live:
# the bot reads its cookies only at startup, so without a restart it would
# keep the old session until its next (re)start. If the bot is not running,
# leave it to the watchdog loop / restore path, which will start it with
# the fresh file.
if [[ "${SYNC_NO_RESTART:-0}" == "1" ]]; then echo "synced (no restart)"; exit 0; fi
if ! pgrep -f "muse-cli telegram ru[n]" >/dev/null 2>&1; then
  log "bot not running, file updated; loop will start it with the fresh session"
  echo "synced (bot not running)"
  exit 0
fi
before=$(wc -l < "$BOT_LOG" 2>/dev/null || echo 0)
pkill -f "muse-cli telegram ru[n]" || true
sleep 2
# 9>&- : do not let the new bot inherit this script's flock fd (a daemonized
# child holding the lock would block every later restore forever — seen 2026-12-02).
if [[ -f "$BOT_RUN" ]]; then
  setsid nohup bash "$BOT_RUN" >>"$BOT_LOG" 2>&1 < /dev/null 9>&- &
else
  setsid nohup muse-cli telegram run >>"$BOT_LOG" 2>&1 < /dev/null 9>&- &
fi
sleep 12
if ! pgrep -f "muse-cli telegram ru[n]" >/dev/null 2>&1; then
  log "bot restart FAILED (no process after 12s)"
  echo "synced but bot restart failed"
  exit 0
fi
newlines=$(tail -n +"$((before + 1))" "$BOT_LOG" 2>/dev/null || echo "")
if echo "$newlines" | grep -q "gateway connected"; then
  log "bot restarted, gateway connected with new session"
  echo "synced, bot reconnected"
elif echo "$newlines" | grep -q "warm-up failed"; then
  log "WARNING: bot restarted but gateway still 401 (new MAA session may also be stale)"
  echo "synced but gateway still 401"
else
  log "bot restarted (gateway status not yet in log)"
  echo "synced, bot restarted"
fi
exit 0
