#!/usr/bin/env bash
set -euo pipefail

mkdir -p /build/wheels /cache
python3 -m venv /build/venv
export PATH="/build/venv/bin:$PATH"
export PIP_CACHE_DIR=/cache/pip

python3 -m pip install --no-deps --require-hashes \
    -r /build/electrum/contrib/deterministic-build/requirements-build-base.txt

# Disable optional C extensions in wheels built on Linux.
export AIOHTTP_NO_EXTENSIONS=1 MULTIDICT_NO_EXTENSIONS=1
export FROZENLIST_NO_EXTENSIONS=1 YARL_NO_EXTENSIONS=1 PROPCACHE_NO_EXTENSIONS=1
export ELECTRUM_ECC_DONT_COMPILE=1 CBOR2_BUILD_C_EXTENSION=0
export CHARSET_NORMALIZER_USE_MYPYC=0

python3 - <<'PY'
from pathlib import Path
from packaging.requirements import Requirement
from packaging.utils import canonicalize_name

native = {'pyqt6', 'pyqt6-qt6', 'pyqt6-sip', 'scrypt', 'cffi', 'cryptography', 'hidapi'}
requirements = {}
for name in ('requirements.txt', 'requirements-hw.txt', 'requirements-binaries-mac.txt'):
    text = (Path('/build/electrum/contrib/deterministic-build') / name).read_text()
    for line in text.replace('\\\n', ' ').splitlines():
        if not line.strip() or line.startswith('#'):
            continue
        requirement, *hashes = line.split('--hash=')
        key = canonicalize_name(Requirement(requirement.strip()).name)
        previous = requirements.setdefault(key, (requirement.strip(), set()))
        if previous[0].lower() != requirement.strip().lower():
            raise ValueError(f'Conflicting pinned versions: {key}')
        previous[1].update(h.strip() for h in hashes)
for filename, selected in (('native.txt', native), ('pure.txt', requirements.keys() - native)):
    with (Path('/build') / filename).open('w') as out:
        for key in sorted(selected):
            requirement, hashes = requirements[key]
            out.write(requirement + ''.join(' --hash=' + h for h in sorted(hashes)) + '\n')
PY

python3 -m pip download --no-deps --require-hashes --only-binary=:all: \
    --platform macosx_11_0_x86_64 --python-version 3.12 --implementation cp \
    --abi cp312 --abi abi3 --abi none \
    -r /build/native.txt --dest /build/wheels
python3 -m pip wheel --no-cache-dir --no-deps --no-build-isolation --require-hashes --no-binary=:all: \
    -r /build/pure.txt --wheel-dir /build/wheels

PYTHON_PKG=/cache/python-3.12.10-macos11.pkg
if [ ! -f "$PYTHON_PKG" ]; then
    wget -O "$PYTHON_PKG" \
        https://www.python.org/ftp/python/3.12.10/python-3.12.10-macos11.pkg
fi
echo "8373e58da4ea146b3eb1c1f9834f19a319440b6b679b06050b1f9ee3237aa8e4  $PYTHON_PKG" | sha256sum -c -
