import io
import unittest
from PIL import Image
from service import load_primary_image

class ImageFormatTests(unittest.TestCase):
    def test_mpf_jpeg_uses_full_resolution_primary(self):
        primary = Image.new('RGB', (64, 48), (255, 0, 0))
        auxiliary = Image.new('RGB', (16, 12), (0, 0, 255))
        data = io.BytesIO()
        primary.save(data, format='MPO', save_all=True, append_images=[auxiliary])
        result = load_primary_image(data.getvalue())
        self.assertEqual(result.size, (64, 48))
        self.assertGreater(result.getpixel((32, 24))[0], 240)

    def test_plain_jpeg_still_works(self):
        data = io.BytesIO()
        Image.new('RGB', (20, 10)).save(data, format='JPEG')
        self.assertEqual(load_primary_image(data.getvalue()).size, (20, 10))
