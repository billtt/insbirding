"""Transport/integrity regression tests using synthetic payloads only."""
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
from pathlib import Path
import tempfile
import threading
import unittest

spec = importlib.util.spec_from_file_location('prepare_models', Path(__file__).with_name('prepare_models.py'))
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
PAYLOAD = b'synthetic model data' * 100

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        start = int(self.headers.get('Range', 'bytes=0-')[6:-1])
        partial = 'Range' in self.headers and self.path != '/ignore-range'
        if not partial:
            start = 0
        self.send_response(206 if partial else 200)
        if partial:
            self.send_header('Content-Range', f'bytes {start}-{len(PAYLOAD)-1}/{len(PAYLOAD)}')
        self.end_headers()
        self.wfile.write(PAYLOAD[start:] if self.path != '/corrupt' else bytes(len(PAYLOAD)))
    def log_message(self, *_):
        pass

class DownloadTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(('127.0.0.1',0), Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True); cls.thread.start()
    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown(); cls.server.server_close(); cls.thread.join()
    def test_resume_and_range_fallback(self):
        for route in ['/resume', '/ignore-range']:
            with tempfile.TemporaryDirectory() as directory:
                target = Path(directory)/'file'
                target.with_suffix('.part').write_bytes(PAYLOAD[:31])
                item = dict(path='test', bytes=len(PAYLOAD), sha256=hashlib.sha256(PAYLOAD).hexdigest())
                module.download(f'http://127.0.0.1:{self.server.server_port}{route}',target,item)
                self.assertEqual(target.read_bytes(), PAYLOAD)
    def test_bad_hash_does_not_replace_existing_file(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory)/'file';target.write_bytes(b'previous')
            item = dict(path='test',bytes=len(PAYLOAD),sha256=hashlib.sha256(PAYLOAD).hexdigest())
            with self.assertRaises(ValueError):
                module.download(f'http://127.0.0.1:{self.server.server_port}/corrupt',target,item)
            self.assertEqual(target.read_bytes(),b'previous')
            self.assertFalse(target.with_suffix('.part').exists())
    def test_verified_file_uses_no_network(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory)/'file';target.write_bytes(PAYLOAD)
            item=dict(path='test',bytes=len(PAYLOAD),sha256=hashlib.sha256(PAYLOAD).hexdigest())
            module.download('http://invalid.invalid/',target,item)
    def test_pinned_manifest_is_valid(self):
        manifest=module.load_manifest(Path(__file__).resolve().parents[1]/'App/Resources/model-manifest.json')
        self.assertEqual(len(manifest['files']),7)

if __name__ == '__main__':
    unittest.main()
