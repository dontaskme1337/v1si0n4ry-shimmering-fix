"""Rebuild and test the reference package using a local Microsoft DXC SDK."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent


def run(cmd, cwd=ROOT):
    subprocess.run(cmd, check=True, cwd=cwd)


def verify():
    count = 0
    for row in (ROOT / 'SHA256SUMS.txt').read_text(encoding='utf-8').splitlines():
        digest, name = row.split('  ', 1)
        if hashlib.sha256((ROOT / name).read_bytes()).hexdigest() != digest:
            raise ValueError(f'Checksum failed for {name}. Extract a fresh copy.')
        count += 1
    print(f'{count} reference files verified.', flush=True)
    run([sys.executable, 'pair.py', 'verify'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sdk', type=Path, help='extracted DXC SDK root for a full rebuild')
    parser.add_argument('--out', type=Path, default=Path('rebuilt'), help='new directory for the rebuilt shaders')
    args = parser.parse_args()
    verify()
    if args.sdk is None:
        run([sys.executable, 'tests/check.py'])
        print('Offline checks passed. To rebuild, add --sdk followed by the extracted DXC directory.')
        return
    sdk = args.sdk.resolve()
    out = args.out.resolve()
    if out.exists():
        raise ValueError('Choose a new --out directory. Existing files will be preserved.')
    win = sys.platform == 'win32'
    dxc = sdk / ('bin/x64/dxc.exe' if win else 'bin/dxc')
    if not dxc.is_file():
        raise ValueError(f'Missing {dxc}. See README.md for the SDK layout.')
    with tempfile.TemporaryDirectory() as work:
        source = ROOT / 'assemble.cpp'
        helper = Path(work) / ('assemble.exe' if win else 'assemble')
        if win:
            import os
            os.environ['PATH'] = str(dxc.parent) + os.pathsep + os.environ.get('PATH', '')
            run(['cl.exe', '/nologo', '/std:c++17', '/EHsc', '/I' + str(sdk / 'inc'),
                 source, '/Fe:assemble.exe', '/link', '/LIBPATH:' + str(sdk / 'lib/x64'),
                 'dxcompiler.lib'], work)
        else:
            run(['g++', '-std=c++17', '-I' + str(sdk / 'include'), source, '-L' + str(sdk / 'lib'),
                 '-Wl,-rpath,' + str(sdk / 'lib'), '-ldxcompiler', '-o', helper], work)
        run([sys.executable, 'tests/check.py', '--dxc', dxc])
        run([sys.executable, 'pair.py', 'rebuild', '--dxc', dxc,
             '--assembler', helper, '--out', out])
    for f in (ROOT / 'pair-shaders').rglob('*'):
        if f.is_file() and (out / f.relative_to(ROOT / 'pair-shaders')).read_bytes() != f.read_bytes():
            raise ValueError(f'Byte mismatch for {f.name}')
    print(f'Byte-for-byte comparison passed. Rebuilt shaders are in {out}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        sys.exit(f'Stopped: {err}')
