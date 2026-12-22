# muse-cli

Talk to your personal muse.ai AI agent from the terminal, and optionally
run it from Telegram. Chat, automate with scripts (every command prints
JSON), manage side chats, feed, goals, ideas and sessions, browse System
Files, and approve pending actions — no browser needed after login.

This repository is a maintained repackage of muse-cli 0.6.1 (originally by
Nik Ships, MIT) as actually run in production, with two changes:

- **Group mention filter** (Telegram): in group/supergroup chats the bot
  only responds when mentioned as `@<bot_username>` or `@all`. Private
  chats are unaffected. Toggle with `"group_mentions_only": false` in
  `telegram.json` (default `true`).
- Protobuf descriptors ship base64-encoded (`desc0.bin.b64`,
  `desc1.bin.b64`) so the source tree is plain UTF-8 text; the decoded
  bytes are identical to the original `desc*.bin`.

Version is bumped to 0.6.3 to distinguish this build. `muse-cli update`
and the daily update check track this repository. The MAA session
injection script is maintained here too, as an install option (below).

## Install

Requires Python 3.10+ and [uv](https://docs.astral.sh/uv/)
(or pipx):

```bash
uv tool install git+https://github.com/lucaslml0/muse-cli.git
muse-cli --version   # muse-cli 0.6.3
```

Or use the installer, which offers the optional MAA session sync:

```bash
curl -fsSL https://raw.githubusercontent.com/lucaslml0/muse-cli/main/install.sh | bash
# non-interactive:
curl -fsSL https://raw.githubusercontent.com/lucaslml0/muse-cli/main/install.sh | bash -s -- --with-maa-sync
curl -fsSL https://raw.githubusercontent.com/lucaslml0/muse-cli/main/install.sh | bash -s -- --no-maa-sync
```

### Optional: MAA session injection (`--with-maa-sync`)

For machines running MAA (MuseAutoApprove), which holds the live
muse.ai session in `~/workspace/muse-guardian/MuseAutoApprove/data/cookies.json`.
When MAA re-authenticates, muse-cli's own copy goes stale and gateway
calls 401. The injection copies MAA's current `hatch_sess` into
muse-cli's `cookies.txt` whenever it differs:

- Built in, always available: `muse-cli auth sync-maa [--check]`
  (`--maa-cookies PATH` or `$MAA_COOKIES` for a non-default location;
  respects `--profile`; never prints the cookie value).
- `--with-maa-sync` additionally installs
  [`scripts/sync-maa-cookies.sh`](scripts/sync-maa-cookies.sh) to
  `~/.local/bin/` for watchdog use: call it every ~60s and before
  (re)starting the telegram bot; it locks against restore paths,
  updates the file only on change, and restarts the bot to verify the
  new session live. Env overrides (`MAA_COOKIES`, `BOT_COOKIES`,
  `BOT_RUN`, …) are documented in the script header.

Upgrade later with `muse-cli update`, or
`uv tool install --upgrade git+https://github.com/lucaslml0/muse-cli.git`.
Remove with `uv tool uninstall muse-cli`.

## Log in once

muse-cli uses your own muse.ai login cookies, stored at
`~/.config/muse-cli/cookies.txt` (mode 600). Each Muse / machine must use
its **own** login — never share cookies between accounts.

Easiest: with Chrome open, logged in to https://muse.ai/ and remote
debugging enabled (`chrome://inspect/#remote-debugging`), and
[agent-browser](https://github.com/vercel-labs/agent-browser) installed
(`npm i -g agent-browser`):

```bash
muse-cli auth export
muse-cli status
```

Or copy cookies by hand: DevTools → Application → Cookies →
`https://muse.ai`, copy at least `hatch_sess`:

```bash
mkdir -p ~/.config/muse-cli
printf '%s\n' 'hatch_sess=<value-from-devtools>' > ~/.config/muse-cli/cookies.txt
chmod 600 ~/.config/muse-cli/cookies.txt
muse-cli status
```

If your network reaches muse.ai only through a proxy, export the usual
`http_proxy` / `https_proxy` variables before running muse-cli.

Multiple logins: `--profile NAME` (or `MUSE_CLI_PROFILE=NAME`) keeps each
login in `~/.config/muse-cli/profiles/NAME/`.

## Usage

```bash
muse-cli                                   # interactive chat
muse-cli status                            # identity, VM, unread count
muse-cli threads                           # main chat + side chats
muse-cli history --limit 5
muse-cli send "summarize my unread" --wait 120
muse-cli send "do X" --until-done          # exit 0 done / 2 failed / 4 needs approval / 124 timeout
muse-cli approvals ; muse-cli approve ID --always ; muse-cli deny ID
muse-cli feed --limit 5
muse-cli goals
muse-cli ideas
muse-cli session-start --title "trip planning"
muse-cli fs ls                             # System Files
muse-cli raw <method> --body '{}'          # any of the 258 gateway methods
muse-cli --help                            # full command list
```

## Telegram bot

Run your Muse from Telegram: streaming replies, approval buttons, photos
and files both ways, chat switching, System Files browsing.

1. Create a bot with [@BotFather](https://t.me/BotFather) (`/newbot`) and
   copy its token. Each Muse needs its **own** bot.
2. Pair it (token is read from a hidden prompt, never an argument):

   ```bash
   muse-cli telegram setup
   ```

   Send `/start CODE` to the bot as shown; that Telegram account becomes
   the owner. Add more users with `--allow USER_ID`. Config lands in
   `~/.config/muse-cli/telegram.json` (mode 600) — keep it secret, never
   commit it.
3. Run it:

   ```bash
   muse-cli telegram run                    # foreground
   muse-cli telegram install-service        # systemd unit (or --user)
   muse-cli telegram status
   ```

In groups the bot stays silent unless mentioned (`@<bot_username>` or
`@all`); set `"group_mentions_only": false` in `telegram.json` to answer
everything. `/help` in Telegram lists bot commands (`/status`, `/chats`,
`/main`, `/new`, `/approvals`, `/files`, `/fs …`, `/login`, `/update`, …).

## Security notes

- `cookies.txt` and `telegram.json` are credentials. They live only under
  `~/.config/muse-cli/` with mode 600 and are git-ignored here.
- The bot ignores updates from anyone not on its allowlist and never logs
  the token.
- Internal muse.ai APIs are unversioned and can change; respect
  muse.ai's terms and rate limits.

## Layout

```
src/muse_cli/
  cli.py        argument parsing and all commands
  gateway.py    gateway client (auth, Noise transport, subscriptions)
  conn.py       shared warm connection: heartbeat, reconnect, retries
  chat.py       interactive chat
  wait.py       turn waiting, approvals, auto-approve
  fs.py         System Files commands
  tgapi.py      Telegram Bot API client
  tgbot.py      Telegram bot (incl. group mention filter)
  update.py     update check / self-upgrade via this repo
  maa_sync.py   MAA session injection (`auth sync-maa`)
  routes.json   258 gateway methods
  desc*.bin.b64 protobuf descriptors (base64)
scripts/sync-maa-cookies.sh   watchdog wrapper for MAA injection (optional install)
install.sh                    installer with --with-maa-sync option
pyproject.toml
```

## License

MIT. See [LICENSE](LICENSE). Original copyright Nik Ships; this repackage
keeps the original license and attribution.
