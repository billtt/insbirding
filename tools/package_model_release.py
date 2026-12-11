"""Prepare versioned GitHub assets from the verified portable Core ML packages."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version', default='models-v1')
    parser.add_argument('--classifier', type=Path, default=ROOT/'work/coreml/BioCLIPBirds.mlpackage')
    parser.add_argument('--detector', type=Path, default=ROOT/'work/local-pipeline/yolo26s.mlpackage')
    parser.add_argument('--labels', type=Path, default=ROOT/'work/coreml/bird_labels.json')
    parser.add_argument('--output', type=Path, default=ROOT/'work/model-release/assets')
    args = parser.parse_args()
    import re
    if not re.fullmatch(r'models-v[0-9]+(?:[.][0-9]+)*', args.version):
        parser.error('Use a version such as models-v1; never overwrite an existing release')
    labels = json.loads(args.labels.read_text())
    assert len(labels) == 10785
    assert all(set(row) <= {'scientificName','chineseName','englishName','ebirdCode'} for row in labels)
    args.output.mkdir(parents=True, exist_ok=True)
    files = []
    def add(source, relative):
        assert source.is_file() and not source.is_symlink(), source
        asset = relative.replace('/', '--')
        destination = args.output/asset
        shutil.copyfile(source, destination)
        if source.suffix == '.mlmodel':
            from coremltools.proto import Model_pb2
            spec = Model_pb2.Model()
            spec.ParseFromString(destination.read_bytes())
            metadata = spec.description.metadata
            private_markers = ('/Users/', '/home/', '/private/', str(ROOT))
            for key in list(metadata.userDefined):
                if any(marker in metadata.userDefined[key] for marker in private_markers):
                    del metadata.userDefined[key]
            for field in ('shortDescription', 'author', 'license', 'versionString'):
                if any(marker in getattr(metadata, field) for marker in private_markers):
                    setattr(metadata, field, '')
            destination.write_bytes(spec.SerializeToString())
        files.append(dict(path=relative, asset=asset, bytes=destination.stat().st_size, sha256=digest(destination)))
    for source, name in [(args.classifier, 'BioCLIPBirds'), (args.detector, 'BirdDetector960')]:
        for suffix in ['Manifest.json','Data/com.apple.CoreML/model.mlmodel','Data/com.apple.CoreML/weights/weight.bin']:
            add(source/suffix, name+'.mlpackage/'+suffix)
    add(args.labels, 'bird_labels.json')
    manifest = dict(schemaVersion=1, version=args.version,
        baseURL=f'https://github.com/billtt/insbirding/releases/download/{args.version}/',
        totalBytes=sum(f['bytes'] for f in files), requiredFreeBytes=4_500_000_000,
        labelCount=len(labels), files=files)
    encoded=json.dumps(manifest, ensure_ascii=False, indent=2)+'\n'
    (args.output/'model-manifest.json').write_text(encoded)
    (ROOT/'App/Resources/model-manifest.json').write_text(encoded)
    (args.output/'SHA256SUMS').write_text(''.join(f"{digest(p)}  {p.name}\n" for p in sorted(args.output.iterdir()) if p.is_file() and p.name!='SHA256SUMS'))
    print(json.dumps({'version':args.version,'files':len(files),'bytes':manifest['totalBytes']},indent=2))


if __name__ == '__main__':
    main()
