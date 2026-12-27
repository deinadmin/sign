"""Just enough Mach-O editing to inspect and rewrite dylib load commands."""
import struct

from .paths import SignError

FAT = {b"\xca\xfe\xba\xbe": (">IIIII", 20), b"\xca\xfe\xba\xbf": (">IIQQII", 32)}
MAGIC64 = b"\xcf\xfa\xed\xfe"
MAGIC32 = b"\xce\xfa\xed\xfe"

LOAD, ID, WEAK, REEXPORT, LAZY, UPWARD = 0xC, 0xD, 0x80000018, 0x8000001F, 0x20, 0x80000023
LOADS = (LOAD, WEAK, REEXPORT, LAZY, UPWARD)
RPATH, SEGMENT64, ENCRYPT, ENCRYPT64 = 0x8000001C, 0x19, 0x21, 0x2C
ARM64 = 0x0100000C


def _lc_string(data, at):
    off = struct.unpack_from("<I", data, at)[0]
    return data[off:].split(b"\0", 1)[0].decode("utf-8", "replace")


def _dylib(cmd, name, versions=(2, 0x10000, 0x10000)):
    raw = name.encode() + b"\0"
    raw += b"\0" * (-(24 + len(raw)) % 8)
    return struct.pack("<6I", cmd, 24 + len(raw), 24, *versions) + raw


class Slice:
    def __init__(self, buf, base):
        self.base = base
        head = buf[base:base + 32]
        if len(head) < 32 or head[:4] not in (MAGIC64, MAGIC32):
            raise SignError("Not a Mach-O file")
        self.is64 = head[:4] == MAGIC64
        self.header = bytearray(head if self.is64 else head[:28])
        self.cputype, self.subtype, self.filetype, ncmds, size = struct.unpack_from("<5I", head, 4)
        self.old_size = size
        self.cmds, at = [], base + len(self.header)
        if at + size > len(buf):
            raise SignError("Truncated Mach-O header")
        for _ in range(ncmds):
            cmd, length = struct.unpack_from("<II", buf, at)
            if length < 8 or at + length > base + len(self.header) + size:
                raise SignError("Damaged Mach-O load commands")
            self.cmds.append((cmd, bytes(buf[at:at + length])))
            at += length

    @property
    def is_arm64(self):
        return self.cputype == ARM64 and (self.subtype & 0xFF) != 2  # 2 = arm64e

    @property
    def encrypted(self):
        return any(c in (ENCRYPT, ENCRYPT64) and struct.unpack_from("<I", d, 16)[0]
                   for c, d in self.cmds)

    @property
    def dylibs(self):
        return [_lc_string(d, 8) for c, d in self.cmds if c in LOADS]

    @property
    def rpaths(self):
        return [_lc_string(d, 8) for c, d in self.cmds if c == RPATH]

    def limit(self):
        """File offset (inside the slice) where real content starts."""
        first = None
        for cmd, d in self.cmds:
            if cmd != SEGMENT64:
                continue
            fileoff, filesize = struct.unpack_from("<QQ", d, 40)
            if fileoff and filesize:
                first = min(first or fileoff, fileoff)
            for i in range(struct.unpack_from("<I", d, 64)[0]):
                size, offset = struct.unpack_from("<QI", d, 72 + i * 80 + 40)
                if offset and size:
                    first = min(first or offset, offset)
        return first or 0

    def rename(self, fn):
        """Apply fn(path) to every dylib reference. None keeps it."""
        out = []
        for cmd, d in self.cmds:
            new = fn(cmd, _lc_string(d, 8)) if cmd in LOADS or cmd == ID else None
            out.append((cmd, _dylib(cmd, new, struct.unpack_from("<3I", d, 12)) if new else d))
        self.cmds = out

    def add_weak(self, name):
        if name not in self.dylibs:
            self.cmds.append((WEAK, _dylib(WEAK, name)))

    def add_rpath(self, path):
        if path not in self.rpaths:
            raw = path.encode() + b"\0"
            raw += b"\0" * (-(12 + len(raw)) % 8)
            self.cmds.append((RPATH, struct.pack("<3I", RPATH, 12 + len(raw), 12) + raw))


class MachO:
    def __init__(self, path=None, data=None):
        """Read from a file, or from the leading bytes of one (read-only)."""
        self.path = path
        if data is None:
            with open(path, "rb") as f:
                data = f.read()
        self.slices = []
        kind = FAT.get(bytes(data[:4]))
        if kind:
            fmt, step = kind
            for i in range(min(struct.unpack_from(">I", data, 4)[0], 16)):
                offset = struct.unpack_from(fmt, data, 8 + i * step)[2]
                self.slices.append(Slice(data, offset))
        else:
            self.slices.append(Slice(data, 0))

    def save(self):
        blobs = []
        for s in self.slices:
            body = b"".join(d for _, d in s.cmds)
            start = len(s.header)
            if len(body) > s.old_size and start + len(body) > s.limit():
                raise SignError("No room for another load command in " + self.path)
            struct.pack_into("<II", s.header, 16, len(s.cmds), len(body))
            blobs.append((s.base, bytes(s.header) + body + b"\0" * max(0, s.old_size - len(body))))
        with open(self.path, "r+b") as f:
            for base, blob in blobs:
                f.seek(base)
                f.write(blob)
        for s in self.slices:
            s.old_size = sum(len(d) for _, d in s.cmds)


def is_macho(path):
    try:
        with open(path, "rb") as f:
            return f.read(4) in (MAGIC64, MAGIC32) + tuple(FAT)
    except OSError:
        return False
