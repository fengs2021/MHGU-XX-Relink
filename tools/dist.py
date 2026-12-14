"""Export tracked working files, including local edits, without Git history or build output."""
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
NAME = 'MHGU-XX-Relink-source'
NOTICES = {'LICENSE', 'THIRD_PARTY_NOTICES', 'docs/SOURCE-PROVENANCE.md', 'cloud/LICENSE',
           'cloud/licenses/Android-dependencies.txt', 'cloud/licenses/PC-dependencies.txt',
           'server/federated/LICENSE', 'server/federated/LICENSE-MIT', 'server/federated/NOTICE.md',
           'third_party/adrenotools/LICENSE', 'third_party/cimgui/LICENSE', 'third_party/cimgui/imgui/LICENSE.txt',
           'third_party/enet/LICENSE', 'third_party/fsr-vulkan/LICENSE.txt', 'third_party/fsr-vulkan/NOTICE.md',
           'third_party/fsr-vulkan/upstream/ffx-1.1.4/sdk/LICENSE.txt', 'third_party/linkernsbypass/LICENSE',
           'third_party/sgsr2/LICENSE', 'third_party/vk_mem_alloc/LICENSE.txt'}
TEXT = set('.c .cpp .h .hpp .inc .py .java .rs .go .toml .lock .mod .md .txt .sh .mk .xml .rc .fs .glsl .svg .json .yml'.split())
SPECIAL = {'Makefile', 'LICENSE', 'LICENSE-MIT', 'THIRD_PARTY_NOTICES', 'CURRENT_SHA256SUMS',
           'Dockerfile', '.gitignore', '.dockerignore'}
EXCLUDED = {'.git', 'mhgu-game', 'game', 'exefs', 'romfs', 'generated', 'bonus', 'save', 'data', 'mods',
            'cache', 'build', 'dist', 'obj', 'target', 'forge-v2.0.0'}
REMOVED = {'mousemenu', 'touchgame', 'weapontree', 'hunt_overlay', 'touch_compat', 'hud_parts', 'forge_assets'}


def source(name, data, jars):
    path = Path(name)
    parts = set(name.lower().split('/'))
    if (parts & EXCLUDED or path.stem.lower() in REMOVED or path.stem.lower().startswith('weapon_tree')
            or name.lower() == 'runtime/hle/weapon.h' or name.lower().startswith(('build-', 'obj-'))):
        raise ValueError(f'excluded path: {name}')
    if name in jars:
        if hashlib.sha256(data).hexdigest() != jars[name]:
            raise ValueError(f'JAR checksum mismatch: {name}')
        return data
    if name == 'extras/pipelines.list' and data.startswith(b'MHGUPL1\0'):
        return data
    if name.startswith(('android/res/', 'docs/images/', 'extras/')):
        magic = {'.png': b'\x89PNG\r\n\x1a\n', '.ico': b'\0\0\x01\0', '.otf': b'OTTO', '.webp': b'RIFF'}
        if path.suffix in magic and data.startswith(magic[path.suffix]):
            return data
    if (path.suffix in TEXT or path.name in SPECIAL) and b'\0' not in data:
        data.decode('utf-8')
        return data.replace(b'\r\n', b'\n')
    raise ValueError(f'unreviewed file: {name}')


def export(directory):
    entries = subprocess.check_output(['git', 'ls-files', '--stage', '-z'], cwd=ROOT).decode().split('\0')
    files = {}
    for entry in filter(None, entries):
        meta, name = entry.split('\t', 1)
        mode, _, stage = meta.split()
        path = ROOT / name
        if (stage != '0' or mode not in ('100644', '100755') or path.is_symlink() or path.resolve() != path
                or '\\' in name or ':' in name):
            raise ValueError(f'unsafe or unmerged entry: {name}')
        if path.exists():  # tracked deletions are absent from the snapshot
            files[name] = int(mode, 8)
    missing = NOTICES.difference(files)
    if missing:
        raise ValueError(f'missing notices: {sorted(missing)}')
    notices = {n: (ROOT / n).read_bytes().replace(b'\r\n', b'\n') for n in NOTICES}
    license_text = notices['LICENSE'].strip()
    # The MIT notice is pinned independently of local edits to either license file.
    if (not all(v.strip() for v in notices.values())
            or hashlib.sha256(license_text).hexdigest() != '2c49390d4ba6a4782433875187726bc33afafbad4cac89b06e9671d88d366e63'
            or license_text not in notices['THIRD_PARTY_NOTICES']
            or b'd08add74f5c68caa75f328545293d3f9f6161497' not in notices['THIRD_PARTY_NOTICES']):
        raise ValueError('incomplete notices or missing gu-native v0.1.6 attribution')
    jars = {'android/libs/' + name: sha for sha, name in re.findall(
        r'^([a-f0-9]{64})  ([\w.-]+\.jar)$', notices['cloud/licenses/Android-dependencies.txt'].decode(), re.M)}
    if not jars or jars.keys() - files.keys():
        raise ValueError('missing documented Android JARs')
    directory.mkdir(parents=True, exist_ok=True)
    dest = directory / (NAME + '.zip')
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        part = Path(tmp) / dest.name
        with zipfile.ZipFile(part, 'w') as z:
            for name, mode in files.items():
                data = notices[name] if name in notices else (ROOT / name).read_bytes()
                info = zipfile.ZipInfo(f'{NAME}/{name}')
                info.create_system = 3
                info.external_attr = mode << 16
                z.writestr(info, source(name, data, jars), compress_type=zipfile.ZIP_DEFLATED)
        part.replace(dest)
    return dest


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('usage: python tools/dist.py <out dir>')
    try:
        archive = export(Path(sys.argv[1]))
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f'dist: {error}')
    print(f'dist: {archive}  sha256:{hashlib.sha256(archive.read_bytes()).hexdigest()}')
