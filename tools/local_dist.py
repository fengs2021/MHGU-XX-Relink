"""Private desktop package with recompiled game code and optional bonus save.

usage: python tools/local_dist.py <build dir> <windows|linux> <version> [--bonus <file>]
"""
import hashlib
import io
import os
import re
import sys
import tarfile
import time
import zipfile

DATA_NOTE = ('Put your own dump of Monster Hunter Generations Ultimate 1.4.0 here: the exefs and romfs folders\n'
             '(data/exefs/main, data/romfs/...).\n')


def files(build, platform):
    """(path in the archive, file on disk, executable) of everything shipped from the build folder."""
    if platform == 'windows':
        programs = ['mhgurecomp.exe', 'mhgugame.dll', 'mhgurecomp-updater.exe']
        extra = sorted(n for n in os.listdir(build) if n.lower().endswith('.dll') and n not in programs)
    else:
        programs = ['mhgurecomp', 'mhgugame.so', 'mhgurecomp-updater']
        extra = []
    out = []
    for n in programs + extra:
        p = os.path.join(build, n)
        if not os.path.isfile(p):
            sys.exit(f'local-dist: {p} is missing (make first)')
        out.append((n, p, n in programs))
    pl = os.path.join(build, 'pipelines.list')  # (the recorded pipelines a first run builds: make's pipelist)
    if not os.path.isfile(pl):
        sys.exit(f'local-dist: {pl} is missing (make first)')
    out.append(('pipelines.list', pl, False))
    lic = os.path.join(build, 'licenses')
    if not os.path.isdir(lic):
        sys.exit(f'local-dist: {lic} is missing (make first)')
    for d, _, names in sorted(os.walk(lic)):
        for n in sorted(names):
            p = os.path.join(d, n)
            out.append(('licenses/' + os.path.relpath(p, lic).replace(os.sep, '/'), p, False))
    n = 'mhgurecomp-cjk.otf'  # (the menus' Chinese, Korean and symbol glyphs: overlay.cpp)
    font = os.path.join(build, n)
    if not os.path.isfile(font):
        sys.exit(f'local-dist: {font} is missing (make first)')
    out.append((n, font, False))
    return out


def check_version(build, platform, version):
    """The updater must be this version's: it compares its own with GitHub's latest release."""
    p = os.path.join(build, 'mhgurecomp-updater' + ('.exe' if platform == 'windows' else ''))
    with open(p, 'rb') as f:
        if b'MHGURecomp-updater/' + version.encode() + b'\0' not in f.read():
            sys.exit(f'local-dist: {p} was not built as version {version} (make local-dist VERSION={version} rebuilds it)')


def main():
    args = sys.argv[1:]
    bonus = None
    if '--bonus' in args:
        i = args.index('--bonus')
        if i + 1 == len(args):
            sys.exit(__doc__)
        bonus = args[i + 1]
        del args[i:i + 2]
    if len(args) != 3 or args[1] not in ('windows', 'linux') or not re.fullmatch(r'[0-9]+(?:\.[0-9]+)*', args[2]):
        sys.exit(__doc__)
    build, platform, version = args
    out_dir = os.path.join(build, 'private')
    check_version(build, platform, version)
    # (Linux-: up to 0.11.4 ArchLinux-, when it needed Arch's SDL3 and shaderc; every updater takes both)
    top = ('Windows' if platform == 'windows' else 'Linux') + '-MHGURecomp'
    name = f'{top}.{version}' + ('.zip' if platform == 'windows' else '.tar.gz')
    entries = files(build, platform)
    if bonus:
        if not os.path.isfile(bonus):
            sys.exit(f'local-dist: {bonus} is missing')
        entries.append(('bonus/system', bonus, False))
    else:
        print('local-dist: no bonus/system (BONUS=<file>): bonus/ left empty')
    dirs = ['', 'data', 'mods', 'cheats', 'bonus']
    for rel, _, _ in entries:
        parts = rel.split('/')[:-1]
        for k in range(1, len(parts) + 1):
            d = '/'.join(parts[:k])
            if d not in dirs:
                dirs.append(d)
    note = 'data/putexefsromfsfoldershere.txt'

    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, name)
    part = path + '.part'
    now = time.time()
    if platform == 'windows':
        with zipfile.ZipFile(part, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for d in dirs:
                z.writestr(zipfile.ZipInfo((top + '/' + d).rstrip('/') + '/', time.localtime(now)[:6]), b'')
            z.writestr(zipfile.ZipInfo(f'{top}/{note}', time.localtime(now)[:6]), DATA_NOTE, zipfile.ZIP_DEFLATED)
            for rel, p, _ in entries:
                z.write(p, f'{top}/{rel}')
    else:
        def info(rel, size, mode, mtime, kind=tarfile.REGTYPE):
            t = tarfile.TarInfo((top + '/' + rel).rstrip('/'))
            t.size, t.mode, t.mtime, t.type = size, mode, int(mtime), kind
            t.uid = t.gid = 0
            t.uname = t.gname = ''
            return t
        with tarfile.open(part, 'w:gz', compresslevel=9, format=tarfile.GNU_FORMAT) as t:
            for d in dirs:
                t.addfile(info(d, 0, 0o755, now, tarfile.DIRTYPE))
            t.addfile(info(note, len(DATA_NOTE), 0o644, now), io.BytesIO(DATA_NOTE.encode()))
            for rel, p, program in entries:
                with open(p, 'rb') as f:
                    t.addfile(info(rel, os.path.getsize(p), 0o755 if program else 0o644, os.path.getmtime(p)), f)
    os.replace(part, path)

    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    print(f'local-dist: {path}')
    print(f'      {os.path.getsize(path)} bytes, sha256:{h.hexdigest()}')
    print('      Private build with game code. Do not distribute.')


if __name__ == '__main__':
    main()
