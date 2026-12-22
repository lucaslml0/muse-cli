#!/usr/bin/env bash
# install.sh — install muse-cli, with optional MAA session injection.
#
# Usage:
#   ./install.sh                    # interactive: asks about MAA sync
#   ./install.sh --with-maa-sync    # also install sync-maa-cookies.sh
#   ./install.sh --no-maa-sync      # muse-cli only
#   curl -fsSL https://raw.githubusercontent.com/lucaslml0/muse-cli/main/install.sh | bash -s -- --with-maa-sync
#
# The MAA sync option is for machines running MAA (MuseAutoApprove):
# it installs scripts/sync-maa-cookies.sh to ~/.local/bin so a watchdog
# can keep muse-cli's cookies.txt injected with MAA's live hatch_sess
# (and restart the telegram bot when it changes). The same injection is
# built in as `muse-cli auth sync-maa` either way.
set -euo pipefail

REPO="https://github.com/lucaslml0/muse-cli.git"
RAW="https://raw.githubusercontent.com/lucaslml0/muse-cli/main"
WITH_MAA=""

for arg in "$@"; do
  case "$arg" in
    --with-maa-sync) WITH_MAA=1 ;;
    --no-maa-sync) WITH_MAA=0 ;;
    -h|--help) sed -n '2,15p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "unknown option: $arg (try --with-maa-sync / --no-maa-sync)" >&2; exit 2 ;;
  esac
done

if [[ -z "$WITH_MAA" ]]; then
  if [[ -t 0 ]]; then
    printf 'Also install MAA session sync (sync-maa-cookies.sh)? [y/N] '
    read -r answer
    case "$answer" in y|Y|yes|YES) WITH_MAA=1 ;; *) WITH_MAA=0 ;; esac
  else
    WITH_MAA=0
  fi
fi

command -v uv >/dev/null 2>&1 || {
  echo "uv not found; install it first: https://docs.astral.sh/uv/" >&2
  exit 1
}

echo "Installing muse-cli from $REPO ..."
uv tool install --force "git+$REPO"
muse-cli --version

if [[ "$WITH_MAA" == "1" ]]; then
  dest="$HOME/.local/bin/sync-maa-cookies.sh"
  mkdir -p "$(dirname "$dest")"
  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || echo "")"
  if [[ -n "$here" && -f "$here/scripts/sync-maa-cookies.sh" ]]; then
    cp "$here/scripts/sync-maa-cookies.sh" "$dest"
  else
    curl -fsSL "$RAW/scripts/sync-maa-cookies.sh" -o "$dest"
  fi
  chmod +x "$dest"
  echo "Installed $dest"
  echo "Check the injection once:  muse-cli auth sync-maa --check"
  echo "Then call the script from your watchdog loop, e.g. every 60s:"
  echo "  $dest"
  echo "Defaults: MAA cookies at ~/workspace/muse-guardian/MuseAutoApprove/data/cookies.json"
  echo "Override with MAA_COOKIES / BOT_COOKIES / BOT_RUN env vars (see script header)."
fi

echo "Next: muse-cli auth export   # or: muse-cli auth sync-maa (MAA machines)"
echo "Then: muse-cli status"
