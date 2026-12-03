#!/usr/bin/env python3
"""Relocate Mach-O libraries in an x86_64 macOS app."""

import argparse
import os
from pathlib import Path
import posixpath
import struct
import subprocess
import tempfile


FAT_MAGICS = {b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca", b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca"}
MACH_MAGICS = FAT_MAGICS | {b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xce"}
DYLIB_COMMANDS = {0xC, 0x18 | 0x80000000, 0x1F | 0x80000000, 0x20, 0x23 | 0x80000000}
LC_ID_DYLIB, LC_SEGMENT_64, LC_CODE_SIGNATURE, LC_RPATH = 0xD, 0x19, 0x1D, 0x8000001C


def commands(path):
    data = bytearray(path.read_bytes())
    if data[:4] != b"\xcf\xfa\xed\xfe" or len(data) < 32:
        raise ValueError(f"{path}: expected a thin little-endian 64-bit Mach-O")
    cpu, = struct.unpack_from("<I", data, 4)
    if cpu != 0x01000007:
        raise ValueError(f"{path}: expected x86_64, found CPU type {cpu:#x}")
    count, size = struct.unpack_from("<II", data, 16)
    end = 32 + size
    if end > len(data):
        raise ValueError(f"{path}: truncated Mach-O load commands")
    result = []
    offset = 32
    for _ in range(count):
        if offset + 8 > end:
            raise ValueError(f"{path}: truncated Mach-O load command")
        command, length = struct.unpack_from("<II", data, offset)
        if length < 8 or length % 8 or offset + length > end:
            raise ValueError(f"{path}: invalid Mach-O load command length")
        if command in {0x24, 0x32}:  # LC_VERSION_MIN_MACOSX / LC_BUILD_VERSION
            minimum_offset = 8 if command == 0x24 else 12
            if length < minimum_offset + 4:
                raise ValueError(f"{path}: truncated deployment target")
            minimum, = struct.unpack_from("<I", data, offset + minimum_offset)
            if minimum > 0x000B0000:
                raise ValueError(f"{path}: minimum macOS {minimum >> 16}.{(minimum >> 8) & 255} exceeds 11.0")
        result.append((command, offset, length))
        offset += length
    if offset != end:
        raise ValueError(f"{path}: inconsistent Mach-O load command size")
    return data, result


def strip_signature(path):
    data, table = commands(path)
    signatures = [(offset, length) for command, offset, length in table if command == LC_CODE_SIGNATURE]
    if not signatures:
        return
    if len(signatures) != 1 or signatures[0][1] != 16:
        raise ValueError(f"{path}: unexpected code signature commands")
    signature, signature_size = struct.unpack_from("<II", data, signatures[0][0] + 8)
    commands_end = 32 + struct.unpack_from("<I", data, 20)[0]
    if signature_size and (signature < commands_end or signature + signature_size > len(data)):
        raise ValueError(f"{path}: invalid code signature bounds")
    original_size = len(data)
    new_size = signature if signature_size and signature + signature_size == original_size else original_size
    if signature_size:
        data[signature:signature + signature_size] = b"\0" * signature_size
    retained = []
    for command, offset, length in table:
        if command == LC_CODE_SIGNATURE:
            continue
        entry = bytearray(data[offset:offset + length])
        if command == LC_SEGMENT_64:
            if length < 72:
                raise ValueError(f"{path}: truncated segment command")
            file_offset, file_size = struct.unpack_from("<QQ", entry, 40)
            if file_offset + file_size > new_size:
                if entry[8:24].rstrip(b"\0") != b"__LINKEDIT" or file_offset > new_size:
                    raise ValueError(f"{path}: signature overlaps a non-LINKEDIT segment")
                file_size = new_size - file_offset
                struct.pack_into("<Q", entry, 48, file_size)
                struct.pack_into("<Q", entry, 32, (file_size + 4095) & ~4095)
        retained.append(entry)
    # Compact load commands without moving segment data.
    packed = b"".join(retained)
    data[32:commands_end] = packed + b"\0" * (commands_end - 32 - len(packed))
    struct.pack_into("<II", data, 16, len(retained), len(packed))
    path.write_bytes(data[:new_size])


def names(path):
    data, table = commands(path)
    imports, identifiers, rpaths = [], [], []
    for command, offset, length in table:
        if command not in DYLIB_COMMANDS | {LC_ID_DYLIB, LC_RPATH}:
            continue
        minimum = 12 if command == LC_RPATH else 24
        if length < minimum:
            raise ValueError(f"{path}: truncated dylib/rpath command")
        start, = struct.unpack_from("<I", data, offset + 8)
        if start < minimum or start >= length:
            raise ValueError(f"{path}: invalid dylib/rpath name offset")
        value = bytes(data[offset + start:offset + length])
        if b"\0" not in value:
            raise ValueError(f"{path}: unterminated dylib/rpath name")
        value = value.split(b"\0", 1)[0].decode("utf-8")
        if not value:
            raise ValueError(f"{path}: empty dylib/rpath name")
        (rpaths if command == LC_RPATH else identifiers if command == LC_ID_DYLIB else imports).append(value)
    return imports, identifiers, rpaths


def system_library(name):
    return name.startswith("/") and posixpath.normpath(name).startswith(("/usr/lib/", "/System/Library/"))


def relocate(app):
    files = []
    for path in sorted(app.rglob("*")):
        # Skip build-only archives and object files.
        if path.is_symlink() or not path.is_file() or path.suffix in {".a", ".o"}:
            continue
        with path.open("rb") as stream:
            magic = stream.read(4)
        if magic not in MACH_MAGICS:
            continue
        if magic in FAT_MAGICS:
            mode = path.stat().st_mode & 0o7777
            descriptor, temporary = tempfile.mkstemp(prefix=".thin-", dir=path.parent)
            os.close(descriptor)
            try:
                subprocess.run(["llvm-lipo-19", str(path), "-thin", "x86_64", "-output", temporary], check=True)
                os.chmod(temporary, mode)
                os.replace(temporary, path)
            finally:
                if os.path.exists(temporary):
                    os.unlink(temporary)
        strip_signature(path)
        files.append(path)
    if not files:
        raise ValueError(f"{app}: no Mach-O files found")

    metadata = {path: names(path) for path in files}
    bundled = set(files)
    identities, basenames, frameworks = {}, {}, {}
    for path, (_, identifiers, _) in metadata.items():
        basenames.setdefault(path.name, set()).add(path)
        for identifier in identifiers:
            identities.setdefault(identifier, set()).add(path)
        for parent in path.parents:
            if parent == app:
                break
            if parent.name.endswith(".framework"):
                frameworks.setdefault(parent.name, set()).add(parent)

    def expand(name, owner):
        if name.startswith("@loader_path/"):
            return owner.parent / name[len("@loader_path/"):]
        if name.startswith("@executable_path/"):
            return app / "Contents/MacOS" / name[len("@executable_path/"):]
        if name.startswith("/"):
            return Path(name)
        return None

    def unique(candidates, owner, name):
        if len(candidates) != 1:
            matches = ", ".join(str(path.relative_to(app)) for path in sorted(candidates))
            raise ValueError(f"{owner}: {'ambiguous' if candidates else 'unresolved'} dependency {name!r}: {matches}")
        return next(iter(candidates))

    def resolve(name, owner, rpaths):
        direct = expand(name, owner)
        if direct is not None and direct.resolve() in bundled:
            return direct.resolve()
        if name.startswith("@rpath/"):
            candidates = set()
            for rpath in rpaths:
                base = expand(rpath + "/", owner)
                if base is not None:
                    target = (base / name[len("@rpath/"):]).resolve()
                    if target in bundled:
                        candidates.add(target)
            if candidates:
                return unique(candidates, owner, name)
        if name in identities:
            return unique(identities[name], owner, name)
        parts = Path(name).parts
        for index, part in enumerate(parts):
            if part.endswith(".framework"):
                candidates = {(framework.joinpath(*parts[index + 1:])).resolve()
                              for framework in frameworks.get(part, set())}
                return unique(candidates & bundled, owner, name)
        return unique(basenames.get(Path(name).name, set()), owner, name)

    # Check all dependencies before rewriting load commands.
    changes = {}
    for path, (imports, _, rpaths) in metadata.items():
        changes[path] = {name: "@loader_path/" + os.path.relpath(resolve(name, path, rpaths), path.parent)
                         for name in imports if not system_library(name)}
    for path, (_, identifiers, rpaths) in metadata.items():
        arguments = []
        for old, new in sorted(changes[path].items()):
            if old != new:
                arguments += ["-change", old, new]
        if identifiers:
            arguments += ["-id", "@loader_path/" + path.name]
        if rpaths:
            arguments += ["-delete_all_rpaths"]
        if arguments:
            subprocess.run(["llvm-install-name-tool-19", *arguments, str(path)], check=True)
        imports, _, remaining_rpaths = names(path)
        if remaining_rpaths:
            raise ValueError(f"{path}: rpaths remain after relocation")
        for name in imports:
            if not system_library(name):
                target = expand(name, path)
                if not name.startswith("@loader_path/") or target is None or target.resolve() not in bundled:
                    raise ValueError(f"{path}: dependency escaped bundle after relocation: {name!r}")
    print(f"Relocated {len(files)} x86_64 Mach-O files in {app}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    try:
        app = args.app.resolve(strict=True)
        if not app.is_dir():
            raise ValueError(f"{app}: expected an app directory")
        relocate(app)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"relocate: {error}\n")
