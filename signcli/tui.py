"""Small terminal UI toolkit: full-screen drawing, keys, lists and inputs."""
import os
import re
import select
import shutil
import signal
import sys
import termios
import threading
import time
import unicodedata

from .paths import clean_path, short

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"


def _style(code):
    # Re-apply after nested resets, so styles can be combined.
    return lambda s: "\x1b[%sm%s\x1b[0m" % (code, str(s).replace("\x1b[0m", "\x1b[0m\x1b[%sm" % code))


bold, dim, invert = _style("1"), _style("2"), _style("7")
red, green, yellow, accent = _style("31"), _style("32"), _style("33"), _style("38;5;75")
BACK = object()


def char_width(c):
    if unicodedata.combining(c) or unicodedata.category(c) in ("Cf", "Cc", "Mn", "Me"):
        return 0
    return 2 if unicodedata.east_asian_width(c) in "WF" else 1


def width(s):
    return sum(char_width(c) for c in ANSI.sub("", s))


def clip(s, n):
    """Cut to n columns, keeping colour codes intact."""
    if width(s) <= n:
        return s
    out, used, i = [], 0, 0
    while i < len(s):
        m = ANSI.match(s, i)
        if m:
            out.append(m.group())
            i = m.end()
            continue
        w = char_width(s[i])
        if used + w > n - 1:
            break
        out.append(s[i])
        used += w
        i += 1
    return "".join(out) + "…\x1b[0m" if n > 0 else ""


def pad(s, n):
    s = clip(s, n)
    return s + " " * (n - width(s))


def clip_left(s, n):
    """Cut the beginning instead: useful for paths."""
    while width(s) > n and len(s) > 1:
        s = "…" + s[2:]
    return s


def size(n):
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1000 or unit == "GB":
            return ("%d %s" if unit in ("B", "KB") else "%.1f %s") % (n, unit)
        n /= 1000.0


def spinner():
    return SPIN[int(time.time() * 10) % len(SPIN)]


KEYS = {"[A": "up", "[B": "down", "[C": "right", "[D": "left", "OA": "up", "OB": "down", "OC": "right",
        "OD": "left", "[H": "home", "[F": "end", "OH": "home", "OF": "end", "[3~": "delete",
        "[5~": "pgup", "[6~": "pgdn", "[Z": "shift-tab", "b": "word-left", "f": "word-right"}
PLAIN = {"\r": "enter", "\n": "enter", "\t": "tab", "\x7f": "backspace", "\x08": "backspace", "\x01": "home",
         "\x05": "end", "\x15": "kill", "\x17": "kill-word"}


class Term:
    def __init__(self):
        self.fd = sys.stdin.fileno()
        self.buf = ""
        self.last = None

    def __enter__(self):
        self.saved = termios.tcgetattr(self.fd)
        mode = termios.tcgetattr(self.fd)
        mode[0] &= ~(termios.ICRNL | termios.IXON)
        mode[3] &= ~(termios.ECHO | termios.ICANON | termios.ISIG | termios.IEXTEN)
        termios.tcsetattr(self.fd, termios.TCSADRAIN, mode)
        self.write("\x1b[?1049h\x1b[?25l\x1b[?2004h\x1b[2J")

        def leave(signum, frame):
            raise SystemExit(128 + signum)
        signal.signal(signal.SIGTERM, leave)
        signal.signal(signal.SIGHUP, leave)
        return self

    def __exit__(self, *exc):
        try:
            self.write("\x1b[?2004l\x1b[?25h\x1b[?1049l")
            termios.tcsetattr(self.fd, termios.TCSADRAIN, self.saved)
        except OSError:
            pass  # terminal window is already gone

    def write(self, s):
        data = s.encode("utf-8", "replace")
        while data:
            data = data[os.write(sys.stdout.fileno(), data):]

    @property
    def size(self):
        s = shutil.get_terminal_size((80, 24))
        return s.columns, s.lines

    def draw(self, crumbs, body, keys=""):
        """Header, body lines and a footer with key hints."""
        w, h = self.size
        head = "  " + dim(" › ").join([bold(accent("sign"))] + [bold(c) if c == crumbs[-1] else c for c in crumbs])
        lines = [head, ""] + ["  " + l for l in body]
        lines = lines[:h - 1]
        lines += [""] * (h - 1 - len(lines)) + ["  " + dim(keys)]
        frame = "\r\n".join(clip(l, w) + "\x1b[0m\x1b[K" for l in lines)
        if (frame, w, h) != self.last:
            self.last = (frame, w, h)
            self.write("\x1b[?2026h\x1b[H" + frame + "\x1b[J\x1b[?2026l")

    def _fill(self, timeout):
        try:
            ready = select.select([self.fd], [], [], timeout)[0]
        except InterruptedError:
            return False
        if not ready:
            return False
        data = os.read(self.fd, 65536)
        if not data:
            raise SystemExit(0)
        while True:
            try:
                self.buf += data.decode()
                return True
            except UnicodeDecodeError:  # a character split across reads
                if len(data) > 65536 or not select.select([self.fd], [], [], 0.05)[0]:
                    self.buf += data.decode("utf-8", "replace")
                    return True
                data += os.read(self.fd, 65536)

    def key(self, timeout=0.2):
        """Next key name, a character, ("paste", text), or None."""
        if not self.buf and not self._fill(timeout):
            return None
        c = self.buf[0]
        if c == "\x03":
            raise KeyboardInterrupt
        if c != "\x1b":
            self.buf = self.buf[1:]
            return PLAIN.get(c) or (c if c.isprintable() else None)
        if len(self.buf) == 1 and not self._fill(0.04):
            self.buf = ""
            return "esc"
        if self.buf.startswith("\x1b[200~"):
            while "\x1b[201~" not in self.buf and self._fill(1):
                pass
            text, _, self.buf = self.buf[6:].partition("\x1b[201~")
            return ("paste", text)
        m = re.match(r"\x1b(\[[0-9;]*[A-Za-z~]|O[A-Z]|[a-z])", self.buf)
        if not m:
            self.buf = self.buf[1:]
            return "esc"
        self.buf = self.buf[m.end():]
        return KEYS.get(m.group(1))


class Line:
    """Editable single line of text."""

    def __init__(self, text=""):
        self.text, self.pos = text, len(text)

    def handle(self, key):
        t, p = self.text, self.pos
        word = len(re.sub(r"[^\s/]*[\s/]*$", "", t[:p]))
        if isinstance(key, tuple):
            new = "".join(c for c in key[1].strip("\r\n") if c.isprintable())
            self.text, self.pos = t[:p] + new + t[p:], p + len(new)
        elif key == "backspace":
            self.text, self.pos = t[:max(0, p - 1)] + t[p:], max(0, p - 1)
        elif key == "delete":
            self.text = t[:p] + t[p + 1:]
        elif key in ("left", "right"):
            self.pos = max(0, min(len(t), p + (1 if key == "right" else -1)))
        elif key == "home":
            self.pos = 0
        elif key == "end":
            self.pos = len(t)
        elif key == "word-left":
            self.pos = word
        elif key == "word-right":
            self.pos = p + len(re.match(r"[\s/]*[^\s/]*", t[p:]).group())
        elif key == "kill":
            self.text, self.pos = t[p:], 0
        elif key == "kill-word":
            self.text, self.pos = t[:word] + t[p:], word
        elif isinstance(key, str) and len(key) == 1:
            self.text, self.pos = t[:p] + key + t[p:], p + 1
        else:
            return False
        return True

    def render(self, n, mask=False):
        text = "•" * len(self.text) if mask else self.text
        left = clip_left(text[:self.pos], max(1, n - 2))
        cursor = text[self.pos:self.pos + 1] or " "
        rest = clip(text[self.pos + 1:], max(0, n - width(left) - 1))
        return left + invert(cursor) + rest


class Item:
    def __init__(self, label, value=None, hint="", sub="", enabled=True):
        self.label, self.value, self.hint, self.sub, self.enabled = label, value, hint, sub, enabled


def window(rows, cursor, height):
    """Scroll `rows` (lists of lines) so that the cursor row stays visible."""
    start, end = cursor, cursor + 1
    used = len(rows[cursor]) if rows else 0
    while True:
        if end < len(rows) and used + len(rows[end]) <= height:
            used += len(rows[end])
            end += 1
        elif start > 0 and used + len(rows[start - 1]) <= height:
            start -= 1
            used += len(rows[start])
        else:
            break
    return [l for r in rows[start:end] for l in r], start > 0, end < len(rows)


def item_lines(item, active, label_w, mark=""):
    pointer = accent("❯ ") if active else "  "
    label = pad(item.label, label_w)
    label = dim(label) if not item.enabled else bold(label) if active else label
    lines = [pointer + mark + label + ("  " + item.hint if item.hint else "")]
    if item.sub:
        lines.append("  " + " " * width(mark) + dim(item.sub))
    return lines


def move(key, cursor, n):
    step = {"up": -1, "down": 1, "shift-tab": -1, "tab": 1, "pgup": -10, "pgdn": 10}.get(key)
    if not n or step is None:
        return {"home": 0, "end": max(0, n - 1)}.get(key, cursor)
    return (cursor + step) % n if abs(step) == 1 else max(0, min(n - 1, cursor + step))


def choose(term, crumbs, items, intro=(), keys="↑↓ move   ↵ select   esc back", cursor=0, hotkeys="", live=False):
    """Pick one entry. `items` may be a function for live content."""
    source = items if callable(items) else lambda: items
    while True:
        rows = source()
        cursor = min(cursor, max(0, len(rows) - 1))
        w, h = term.size
        label_w = min(max([width(i.label) for i in rows] or [0]), max(20, w // 2))
        lines, more_up, more_down = window([item_lines(i, n == cursor, label_w) for n, i in enumerate(rows)],
                                           cursor, max(3, h - 6 - len(intro)))
        body = list(intro) + ([""] if intro else [])
        body += [dim("  ↑ more")] if more_up else []
        body += lines + ([dim("  ↓ more")] if more_down else [])
        term.draw(crumbs, body, keys)
        key = term.key(0.15 if live else 0.5)
        if key == "esc" or key == "left":
            return BACK
        if key in ("enter", "right") and rows and rows[cursor].enabled:
            return rows[cursor].value
        if isinstance(key, str) and len(key) == 1 and key in hotkeys and rows:
            return (key, rows[cursor].value)
        cursor = move(key, cursor, len(rows))


def message(term, crumbs, lines, keys="↵ continue"):
    while True:
        term.draw(crumbs, lines, keys)
        if term.key(0.5) in ("enter", "esc", " "):
            return


def wrap(text, n):
    out, line = [], ""
    for word in text.split():
        if line and width(line) + 1 + width(word) > n:
            out.append(line)
            line = word
        else:
            line = (line + " " + word).strip()
    return out + [line]


def error(term, crumbs, text):
    lines = wrap(str(text), max(20, term.size[0] - 6))
    message(term, crumbs, [red("✗ ") + lines[0]] + ["  " + l for l in lines[1:]])


def confirm(term, crumbs, lines, yes, no="Cancel"):
    return choose(term, crumbs, [Item(no, False), Item(yes, True)], intro=lines) is True


def ask(term, crumbs, label, text="", mask=False, check=None, intro=()):
    """Ask for text. check(text) returns an error message or None."""
    line, problem = Line(text), None
    while True:
        term.draw(crumbs, list(intro) + ([""] if intro else []) + [
            bold(label), accent("❯ ") + line.render(term.size[0] - 6, mask), "",
            red(problem) if problem else ""], "↵ confirm   esc back")
        key = term.key(0.5)
        if key == "esc":
            return BACK
        if key == "enter":
            problem = check(line.text) if check else None
            if not problem:
                return line.text
        elif line.handle(key):
            problem = None


def _matches(text, ok):
    """Directory entries that continue the typed path."""
    path = os.path.expanduser(text)
    folder, prefix = os.path.split(path)
    try:
        names = sorted(os.listdir(folder or "."), key=str.lower)
    except OSError:
        return []
    out = []
    for n in names:
        full = os.path.join(folder, n)
        if n.lower().startswith(prefix.lower()) and (prefix.startswith(".") or not n.startswith(".")):
            if ok(full) or os.path.isdir(full):
                out.append(full)
    return out


def ask_path(term, crumbs, label, ok, suggestions=(), hint="Drag a file into this window, or type a path."):
    """Ask for a path. ok(path) says whether it is an acceptable target."""
    line, cursor, problem = Line(), -1, None
    while True:
        w, h = term.size
        typed = line.text.strip()
        options = _matches(line.text, ok) if typed else list(suggestions)
        if typed and clean_path(typed) in options:
            options = [o for o in options if o != clean_path(typed)] if not ok(clean_path(typed)) else []
        cursor = min(cursor, len(options) - 1)
        body = [bold(label), accent("❯ ") + line.render(w - 6), red(problem) if problem else dim(hint), ""]
        if options:
            if not typed:
                body.append(dim("Recent"))
            rows = []
            for i, o in enumerate(options):
                name = os.path.basename(o) + ("/" if os.path.isdir(o) and not ok(o) else "")
                where = "" if typed else "  " + dim(short(os.path.dirname(o)))
                rows.append([(accent("❯ ") + bold(name) if i == cursor else "  " + name) + where])
            body += window(rows, max(0, cursor), max(3, h - 9))[0]
        term.draw(crumbs, body, "↑↓ choose   tab complete   ↵ confirm   esc back")
        key = term.key(0.5)
        if key == "esc":
            return BACK
        if key == "up" and options:
            cursor = max(-1, cursor - 1)
        elif key == "down" and options:
            cursor = min(len(options) - 1, cursor + 1)
        elif key == "tab" and options:
            pick = options[max(0, cursor)]
            if cursor < 0 and typed and len(options) > 1:
                common = os.path.commonprefix(options)
                pick = common if len(common) > len(os.path.expanduser(typed)) else pick
            line = Line(pick + ("/" if os.path.isdir(pick) and not ok(pick) else ""))
            cursor = -1
        elif key == "enter":
            path = options[cursor] if cursor >= 0 else clean_path(typed) if typed else ""
            if not path:
                problem = "Enter a path first."
            elif not os.path.exists(path):
                problem = "File not found."
            elif ok(path):
                return path
            elif os.path.isdir(path):
                line, cursor = Line(path.rstrip("/") + "/"), -1
            else:
                problem = "This file type does not work here."
        elif line.handle(key):
            cursor, problem = -1, None


def run(term, crumbs, work):
    """Run work(step) in the background and show its steps. Returns its result."""
    steps, box = [], {}

    def body():
        try:
            box["result"] = work(steps.append)
        except BaseException as e:  # re-raised in the main thread below
            box["error"] = e
    thread = threading.Thread(target=body, daemon=True)
    thread.start()
    try:
        while thread.is_alive():
            term.draw(crumbs, [green("✓ ") + s for s in steps[:-1]] + [accent(spinner()) + " " + s for s in steps[-1:]],
                      "ctrl-c cancel")
            term.key(0.08)
    except KeyboardInterrupt:
        # Let the current step finish so the caller can clean up safely.
        term.draw(crumbs, [yellow("Cancelling…")])
        thread.join(30)
        raise
    if "error" in box:
        raise box["error"]
    return box.get("result")


