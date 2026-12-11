"""Download and verify the pinned InsBirding model release (Python standard library only)."""
import argparse
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
PACKAGES = ('BioCLIPBirds', 'BirdDetector960')


def load_manifest(path):
    manifest = json.loads(path.read_text())
    version = manifest['version']
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,179}', version):
        raise ValueError('Invalid version')
    expected = {'bird_labels.json'} | {name+'.mlpackage/'+suffix for name in PACKAGES for suffix in (
        'Manifest.json','Data/com.apple.CoreML/model.mlmodel','Data/com.apple.CoreML/weights/weight.bin')}
    files = manifest['files']
    if (manifest['schemaVersion'] != 1 or manifest['labelCount'] != 10785 or
        manifest['baseURL'] != f'https://github.com/billtt/insbirding/releases/download/{version}/' or
        len(files) != 7 or {item['path'] for item in files} != expected or
        len({item['asset'] for item in files}) != len(files)):
        raise ValueError('Invalid model manifest')
    for item in files:
        if (not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,179}', item['asset']) or
            not re.fullmatch(r'[0-9a-f]{64}', item['sha256']) or not 0 < item['bytes'] < 2_000_000_000):
            raise ValueError('Invalid model asset')
    if sum(item['bytes'] for item in files) != manifest['totalBytes']:
        raise ValueError('Invalid total size')
    return manifest


def verify(path, item):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != item['bytes']:
        return False
    with path.open('rb') as source:
        return hashlib.file_digest(source, 'sha256').hexdigest() == item['sha256']


def download(url, target, item):
    if verify(target, item):
        print('Verified cached:', item['path'], flush=True)
        return
    partial = target.with_name(target.name + '.part')
    if partial.is_symlink() or target.is_symlink():
        raise ValueError('Refusing to write through a symbolic link')
    offset = partial.stat().st_size if partial.exists() else 0
    if offset == item['bytes'] and verify(partial, item):
        os.replace(partial, target)
        return
    if offset >= item['bytes']:
        partial.unlink(); offset = 0
    headers = {'User-Agent': 'InsBirding-model-setup'}
    if offset:
        headers['Range'] = f'bytes={offset}-'
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=60) as response:
        if response.status == 206:
            expected = f'bytes {offset}-'
            content_range = response.headers.get('Content-Range', '')
            if not content_range.startswith(expected) or not content_range.endswith('/'+str(item['bytes'])):
                raise ValueError('Invalid resume response')
        elif response.status == 200:
            offset = 0
        else:
            raise ValueError('Unexpected download status')
        count = offset
        last = 0.0
        with partial.open('ab' if offset else 'wb') as output:
            while chunk := response.read(1024 * 1024):
                count += len(chunk)
                if count > item['bytes']:
                    raise ValueError('Download exceeds manifest size')
                output.write(chunk)
                if time.monotonic()-last > 3:
                    print(f"{item['path']}: {count/item['bytes']:.0%}", flush=True)
                    last = time.monotonic()
    if not verify(partial, item):
        partial.unlink(missing_ok=True)
        raise ValueError('SHA-256 verification failed: '+item['path'])
    os.replace(partial, target)


def download_parallel(url, target, item, chunk_size=8*1024*1024, workers=8):
    if verify(target, item):
        print('Verified cached:', item['path'], flush=True)
        return
    chunks = target.with_name(target.name + '.chunks-' + item['sha256'][:16])
    if chunks.is_symlink():
        raise ValueError('Unsafe chunk directory')
    chunks.mkdir(exist_ok=True)
    count = (item['bytes'] + chunk_size - 1) // chunk_size
    def fetch(index):
        start = index * chunk_size
        end = min(item['bytes'], start + chunk_size)
        chunk = chunks/str(index)
        if chunk.is_file() and not chunk.is_symlink() and chunk.stat().st_size == end-start:
            return
        request = urllib.request.Request(url, headers={'Range':f'bytes={start}-{end-1}', 'User-Agent':'InsBirding-model-setup'})
        with urllib.request.urlopen(request, timeout=60) as response:
            if response.status != 206 or response.headers.get('Content-Range') != f'bytes {start}-{end-1}/{item["bytes"]}':
                raise ValueError('Range request was not honored')
            partial = chunk.with_suffix('.part')
            if partial.is_symlink() or chunk.is_symlink():
                raise ValueError('Unsafe chunk path')
            size = 0
            with partial.open('wb') as output:
                while block := response.read(1024*1024):
                    size += len(block)
                    if size > end-start:
                        raise ValueError('Oversized chunk')
                    output.write(block)
            if size != end-start:
                raise ValueError('Incomplete chunk')
            os.replace(partial,chunk)
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        futures = [pool.submit(fetch,index) for index in range(count)]
        try:
            for done, future in enumerate(concurrent.futures.as_completed(futures), 1):
                future.result()
                print(f"{item['path']}: {done}/{count} segments", flush=True)
        except BaseException:
            for future in futures:
                future.cancel()
            raise
    partial = target.with_name(target.name+'.part')
    if partial.is_symlink() or target.is_symlink():
        raise ValueError('Unsafe destination')
    with partial.open('wb') as output:
        for index in range(count):
            with (chunks/str(index)).open('rb') as source:
                shutil.copyfileobj(source,output,1024*1024)
    if not verify(partial,item):
        partial.unlink(missing_ok=True)
        shutil.rmtree(chunks)
        raise ValueError('SHA-256 verification failed: '+item['path'])
    os.replace(partial, target)
    shutil.rmtree(chunks)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', type=Path, default=ROOT/'App/Resources/model-manifest.json')
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--output', type=Path, help='Model-source directory (default: work/model-assets/VERSION)')
    group.add_argument('--bundle', action='store_true', help='Include sources in the next app build for offline first-run installation')
    parser.add_argument('--verify-only', action='store_true', help='Check local files without using the network')
    args = parser.parse_args()
    manifest = load_manifest(args.manifest)
    folder = args.output or ((ROOT/'App/Resources/OfflineModels' if args.bundle else ROOT/'work/model-assets')/manifest['version'])
    folder.mkdir(parents=True, exist_ok=True)
    folder = folder.resolve()
    for item in manifest['files']:
        target = folder/item['path']
        if not target.resolve().is_relative_to(folder):
            raise ValueError('Unsafe destination')
        target.parent.mkdir(parents=True, exist_ok=True)
        if args.verify_only:
            if not verify(target, item):
                raise ValueError('Missing or invalid asset: '+item['path'])
        else:
            transfer = download_parallel if item['bytes'] > 32*1024*1024 else download
            transfer(manifest['baseURL']+item['asset'], target, item)
    print(f"Ready: {manifest['version']} ({manifest['totalBytes']:,} bytes) at {folder}")
    if args.bundle:
        print('Build the app normally. First launch compiles and installs these assets without downloading.')
    else:
        print('Use --bundle to include sources in an offline build. Default app builds download on first use.')


if __name__ == '__main__':
    main()
