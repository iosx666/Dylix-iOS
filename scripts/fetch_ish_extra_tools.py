#!/usr/bin/env python3
"""Build the small OFFLINE extra-tools kit for the Dylix iSH rootfs.

The developer kit already contains every row of the 22-tool page. This kit
covers the additional packages required by the AOJIT image list: OpenSSH,
Pillow, NumPy, libwebp and libjpeg-turbo. Dependencies are resolved from the
same Alpine 3.21 indexes, while packages already pinned by the developer or
reverse kits are excluded so the archives never disagree on a version.

Output:
    DylixResources/iSH/extra-tools.tar
    DylixResources/iSH/extra-tools.json   (packages, sha256, size)

Usage:
    python3 scripts/fetch_ish_extra_tools.py [--cache DIR]
"""

import argparse
import concurrent.futures
import hashlib
import json
import re
import subprocess
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = 'https://dl-cdn.alpinelinux.org/alpine/v3.21/'
ISH = ROOT / 'DylixResources' / 'iSH'
TOOLS = [
    'openssh-client-default', 'openssh-client-common',
    'py3-pillow', 'py3-numpy', 'libwebp', 'libjpeg-turbo',
]


def download(url, path):
    if path.is_file() and path.stat().st_size:
        return
    temporary = path.with_suffix(path.suffix + '.partial')
    subprocess.run(['curl', '--fail', '--location', '--retry', '3', '--connect-timeout', '20',
                    '--max-time', '900', '--continue-at', '-', '--silent', '--show-error',
                    url, '-o', str(temporary)], check=True)
    temporary.replace(path)


def pinned_names():
    names = set()
    for tier in ('developer-tools', 'reverse-tools'):
        index = ISH / (tier + '.json')
        if not index.is_file():
            continue
        for row in json.loads(index.read_text(encoding='utf-8')).get('packages', []):
            names.add(row['name'])
    return names


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache', type=Path, default=Path('/tmp/dylix-alpine-extra'))
    args = parser.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    packages = {}
    providers = {}
    for repo in ('main', 'community'):
        index = args.cache / (repo + '-APKINDEX.tar.gz')
        download(BASE + repo + '/aarch64/APKINDEX.tar.gz', index)
        with tarfile.open(index) as archive:
            text = archive.extractfile('APKINDEX').read().decode()
        for block in text.split('\n\n'):
            entry = dict(line.split(':', 1) for line in block.splitlines() if ':' in line)
            if not entry.get('P'):
                continue
            entry['repo'] = repo
            packages.setdefault(entry['P'], entry)
            for provide in entry.get('p', '').split():
                providers.setdefault(re.split(r'[<>=~]', provide)[0], entry)

    skip = pinned_names()
    selected = {}
    pending = list(TOOLS)
    while pending:
        dep = re.split(r'[<>=~]', pending.pop())[0]
        if dep.startswith('!') or dep in selected or dep in skip:
            continue
        pkg = packages.get(dep) or providers.get(dep)
        if not pkg:
            raise RuntimeError('No official provider for ' + dep)
        if pkg['P'] in skip:
            continue
        selected[pkg['P']] = pkg
        pending.extend(pkg.get('D', '').split())

    def fetch(pkg):
        name = pkg['P'] + '-' + pkg['V'] + '.apk'
        path = args.cache / name
        download(BASE + pkg['repo'] + '/aarch64/' + name, path)
        return {'name': pkg['P'], 'version': pkg['V'], 'file': name,
                'url': BASE + pkg['repo'] + '/aarch64/' + name,
                'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                'bytes': path.stat().st_size,
                'license': pkg.get('L', ''), 'origin': pkg.get('o', pkg['P'])}

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        rows = list(pool.map(fetch, selected.values()))
    rows.sort(key=lambda r: r['file'])
    target = ISH / 'extra-tools.tar'
    with tarfile.open(target, 'w') as archive:
        for row in rows:
            info = archive.gettarinfo(str(args.cache / row['file']), arcname='packages/' + row['file'])
            info.uid = info.gid = 0
            info.uname = info.gname = 'root'
            info.mtime = 0
            info.mode = 0o644
            with (args.cache / row['file']).open('rb') as stream:
                archive.addfile(info, stream)
    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    (ISH / 'extra-tools.json').write_text(json.dumps({
        'repository': BASE, 'architecture': 'aarch64', 'tools': TOOLS,
        'signatureVerification': 'Alpine apk verification required; never --allow-untrusted',
        'sha256': digest, 'packages': rows,
    }, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'packages': len(rows), 'archive_bytes': target.stat().st_size,
                      'sha256': digest,
                      'names': [row['name'] for row in rows]}, ensure_ascii=False))


if __name__ == '__main__':
    main()
