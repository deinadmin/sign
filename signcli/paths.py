import json
import os
import shlex
import shutil
import tempfile
from urllib.parse import unquote, urlparse

BASE = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
TOOLS = os.path.join(os.path.dirname(BASE), "Helpers")  # only exists inside Sign.app
SUPPORT = os.path.expanduser("~/Library/Application Support/Sign")


def library():
    """The folder with certificates, tweaks and signed apps.

    The project folder, or for the copy inside Sign.app the one chosen there.
    """
    chosen = os.environ.get("SIGN_LIBRARY")
    if chosen:
        return chosen
    if not BASE.endswith(".app/Contents/Resources"):
        return BASE
    try:
        with open(os.path.join(SUPPORT, "location"), encoding="utf-8") as f:
            return f.read().strip() or SUPPORT
    except OSError:
        return SUPPORT


LIBRARY = library()
CERTS = os.path.join(LIBRARY, "certs")
TWEAKS = os.path.join(LIBRARY, "tweaks")
SIGNED = os.path.join(LIBRARY, "signed")
DOWNLOADS = os.path.join(LIBRARY, "downloads")  # apps the Mac app imported or loaded from its store
STATE = os.path.join(LIBRARY, "state.json")
FRAMEWORKS = os.path.join(BASE, "signcli", "vendor", "frameworks")


class SignError(Exception):
    """An error with a message meant for the user."""


def clean_path(text):
    """Turn typed, pasted or dragged-in text into a real path."""
    text = text.strip()
    if text.startswith("file://"):
        text = unquote(urlparse(text).path)
    path = os.path.expanduser(text)
    if not os.path.exists(path) and any(c in text for c in "\\'\""):
        try:
            parts = shlex.split(text)
        except ValueError:
            parts = []
        if parts:
            path = os.path.expanduser(parts[0])
    return os.path.abspath(path) if path else ""


def short(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path.startswith(home + "/") else path


def tool(name):
    found = shutil.which(name, path=TOOLS) or shutil.which(name) or \
        shutil.which(name, path="/opt/homebrew/bin:/usr/local/bin")
    if not found:
        raise SignError("%s is not installed. Run: brew install %s" % (name, name))
    return found


def unique(path):
    """First free variant of path: name, name-2, name-3, …"""
    stem, ext = os.path.splitext(path)
    n, out = 2, path
    while os.path.lexists(out):
        out = "%s-%d%s" % (stem, n, ext)
        n += 1
    return out


def trash(path):
    """Move to the Trash, so a mistaken delete can be undone."""
    dest = os.path.join(os.path.expanduser("~/.Trash"), os.path.basename(path))
    shutil.move(path, unique(dest))


def workdir():
    return tempfile.mkdtemp(prefix="signcli-")  # mode 0700


def load_state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def remember_ipa(path):
    state = load_state()
    recent = [p for p in state.get("recent", []) if p != path]
    state["recent"] = [path] + recent[:7]
    os.makedirs(LIBRARY, exist_ok=True)
    with open(STATE, "w") as f:
        json.dump(state, f, indent=1)
