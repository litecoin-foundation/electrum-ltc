#!/usr/bin/env python3
"""Assemble the macOS app bundle."""

import argparse
from pathlib import Path, PurePosixPath
import plistlib
import shutil
import stat
import subprocess
import tempfile
import zipfile


QT_PLUGINS = {'generic', 'iconengines', 'imageformats', 'multimedia', 'networkinformation',
              'platforms', 'styles', 'tls', 'networkaccess', 'printsupport',
              'platforminputcontexts', 'platformthemes', 'accessiblebridge'}


def unpack_wheel(wheel: Path, destination: Path):
    platform = wheel.stem.rsplit('-', 1)[-1]
    if platform != 'any' and not platform.startswith('macosx_'):
        raise ValueError(f'Non-macOS binary wheel: {wheel.name}')
    with zipfile.ZipFile(wheel) as archive:
        for member in archive.infolist():
            relative = PurePosixPath(member.filename)
            if not relative.parts or relative.is_absolute() or '..' in relative.parts:
                raise ValueError(f'Invalid wheel path: {member.filename}')
            if relative.parts[0].endswith('.data'):
                # Install both purelib and platlib wheel data.
                if len(relative.parts) < 3 or relative.parts[1] not in ('purelib', 'platlib'):
                    continue
                relative = PurePosixPath(*relative.parts[2:])
            target = destination.joinpath(*relative.parts)
            if not target.resolve().is_relative_to(destination.resolve()):
                raise ValueError(f'Wheel path leaves site-packages: {member.filename}')
            mode = member.external_attr >> 16
            if member.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            if stat.S_ISLNK(mode):
                link = archive.read(member).decode('utf-8')
                if not (target.parent / link).resolve().is_relative_to(destination.resolve()):
                    raise ValueError(f'Wheel symlink leaves site-packages: {member.filename}')
                target.symlink_to(link)
            else:
                with archive.open(member) as source, target.open('wb') as output:
                    shutil.copyfileobj(source, output)


def assemble(args):
    wheels = sorted(args.wheelhouse.glob('*.whl'))
    if not wheels:
        raise ValueError(f'No wheels found in {args.wheelhouse}')
    sevenzip = shutil.which('7zz') or shutil.which('7z')
    if sevenzip is None:
        raise RuntimeError('7zip is required to extract the Python installer.')

    contents = args.output / 'Contents'
    framework = contents / 'Frameworks/Python.framework'
    args.output.mkdir(parents=True, exist_ok=False)
    framework.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix='electrum-python-pkg-') as temporary:
        payload = Path(temporary) / 'Payload'
        with payload.open('wb') as output:
            subprocess.run([sevenzip, 'x', '-so', str(args.python_pkg),
                            'Python_Framework.pkg/Payload'], stdout=output, check=True)
        subprocess.run(['bsdtar', '-xf', str(payload), '-C', str(framework),
                        '--no-same-owner'], check=True)
    runtime = framework / 'Versions/3.12'
    if not (runtime / 'Python').is_file():
        raise ValueError('Installer did not contain the Python 3.12 framework.')
    shutil.rmtree(runtime / 'bin')
    shutil.rmtree(runtime / 'Resources/Python.app')
    shutil.rmtree(runtime / 'lib/python3.12/test')

    site_packages = runtime / 'lib/python3.12/site-packages'
    site_packages.mkdir(parents=True, exist_ok=True)
    for wheel in wheels:
        unpack_wheel(wheel, site_packages)

    # Keep desktop Qt plugins; 3D plugins need frameworks absent from this wheel.
    qt = site_packages / 'PyQt6/Qt6'
    for directory in (qt / 'plugins').iterdir():
        if directory.is_dir() and directory.name not in QT_PLUGINS:
            shutil.rmtree(directory)
    shutil.rmtree(qt / 'qml', ignore_errors=True)

    resources = contents / 'Resources'
    app = resources / 'app'
    app.mkdir(parents=True)
    shutil.copytree(args.source / 'electrum', app / 'electrum', symlinks=True,
                    ignore=shutil.ignore_patterns('.git*', '.DS_Store', '__pycache__', 'tests',
                                                 '*.pyc', '*.pyo', '*.so', '*.so.*', '*.dylib', '*.dll'))
    shutil.copy2(args.source / 'run_electrum', app / 'run_electrum')
    shutil.copy2(args.source / 'electrum/gui/icons/electrum.icns', resources / 'electrum.icns')
    shutil.copy2(args.source / 'LICENCE', resources / 'LICENCE')
    (resources / 'qt.conf').write_text(
        '[Paths]\n'
        'Prefix=Frameworks/Python.framework/Versions/3.12/lib/python3.12/site-packages/PyQt6/Qt6\n'
        'Plugins=plugins\nTranslations=translations\nLibraries=lib\n')
    (contents / 'MacOS').mkdir()
    info = {
        'CFBundleExecutable': 'Electrum',
        'CFBundleIdentifier': 'org.electrum.electrum-ltc',
        'CFBundleName': 'Electrum',
        'CFBundleDisplayName': 'Electrum',
        'CFBundlePackageType': 'APPL',
        'CFBundleVersion': args.version,
        'CFBundleShortVersionString': args.version,
        'CFBundleIconFile': 'electrum.icns',
        'LSMinimumSystemVersion': '11.0',
        'NSHighResolutionCapable': True,
        'NSSupportsAutomaticGraphicsSwitching': True,
        'NSCameraUsageDescription': 'Electrum would like to access the camera to scan for QR codes',
        'CFBundleURLTypes': [{'CFBundleURLName': 'litecoin',
                              'CFBundleURLSchemes': ['litecoin', 'lightningltc', 'lnurlp', 'lnurlw']}],
    }
    with (contents / 'Info.plist').open('wb') as output:
        plistlib.dump(info, output, sort_keys=True)
    (contents / 'PkgInfo').write_bytes(b'APPL????')
    print(f'Staged {args.output}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--python-pkg', type=Path, required=True)
    parser.add_argument('--wheelhouse', type=Path, required=True)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--version', required=True)
    assemble(parser.parse_args())


if __name__ == '__main__':
    main()
