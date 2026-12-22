"""Inject MAA's live muse.ai session into muse-cli's cookies file.

MAA (MuseAutoApprove) keeps the live session in its own cookies.json
(a JSON list of cookie objects). muse-cli reads ~/.config/muse-cli/
cookies.txt. When MAA re-authenticates, muse-cli's copy goes stale and
gateway calls 401. This module copies the current MAA ``hatch_sess``
into the muse-cli file whenever it differs.

Maintained together with scripts/sync-maa-cookies.sh, which wraps this
logic for watchdog use (locking + telegram bot restart). Cookie values
are never printed or logged; results carry only status and length.
"""
import json
import os
import shutil

DEFAULT_MAA_COOKIES = os.path.expanduser(
    "~/workspace/muse-guardian/MuseAutoApprove/data/cookies.json")


def _bot_value(raw):
    """Current hatch_sess in a muse-cli cookies.txt, or None."""
    for line in raw.splitlines():
        line = line.strip()
        if line.startswith("hatch_sess=") and "\t" not in line:
            return line[len("hatch_sess="):]
    for line in raw.splitlines():
        if not line or line.startswith("#"):
            continue
        cols = line.split("\t")
        if len(cols) >= 7 and cols[5] == "hatch_sess":
            return cols[6]
    return None


def _maa_cookie(path):
    """The hatch_sess cookie object from MAA's cookies.json, or None."""
    with open(path) as fh:
        data = json.load(fh)
    if isinstance(data, list):
        for item in data:
            if isinstance(item, dict) and item.get("name") == "hatch_sess":
                return item
    return None


def sync_maa_cookies(maa_cookies=None, bot_cookies=None, check_only=False):
    """Sync MAA hatch_sess into bot_cookies. Returns a status dict.

    status: "in-sync" | "synced" | "would-sync" (check_only) |
            "no-maa-session" | "error". Never includes the cookie value.
    """
    maa_path = os.path.expanduser(
        maa_cookies or os.environ.get("MAA_COOKIES") or DEFAULT_MAA_COOKIES)
    bot_path = os.path.expanduser(bot_cookies)
    result = {"maa_cookies": maa_path, "cookies_file": bot_path}
    try:
        cookie = _maa_cookie(maa_path)
    except Exception as exc:  # unreadable / not JSON: leave bot file alone
        return {**result, "status": "error",
                "error": f"cannot read MAA cookies: {exc}"}
    value = (cookie or {}).get("value") or ""
    if not value:
        return {**result, "status": "no-maa-session"}
    if any(ch in value for ch in ("\t", "\n", "\r", ";")):
        return {**result, "status": "error",
                "error": "MAA cookie value has unsafe chars"}
    current = None
    if os.path.exists(bot_path):
        try:
            with open(bot_path) as fh:
                current = _bot_value(fh.read())
        except OSError:
            current = None
    if current == value:
        return {**result, "status": "in-sync", "len": len(value)}
    if check_only:
        return {**result, "status": "would-sync", "len": len(value)}
    # Write Netscape format, exactly as `muse-cli auth export` does.
    os.makedirs(os.path.dirname(bot_path) or ".", exist_ok=True)
    if os.path.exists(bot_path):
        shutil.copy2(bot_path, bot_path + ".bak")
    domain = cookie.get("domain", ".muse.ai")
    line = "\t".join([
        domain,
        "TRUE" if domain.startswith(".") else "FALSE",
        cookie.get("path", "/"),
        "TRUE" if cookie.get("secure") else "FALSE",
        str(int(cookie.get("expires", 0) or 0)),
        "hatch_sess",
        value,
    ])
    tmp = bot_path + ".tmp"
    with open(tmp, "w") as fh:
        fh.write("# Netscape HTTP Cookie File\n" + line + "\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, bot_path)
    return {**result, "status": "synced", "len": len(value)}
