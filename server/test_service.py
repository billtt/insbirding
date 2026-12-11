import json, unittest
from unittest.mock import patch
from types import SimpleNamespace
from service import metadata
class MetadataTests(unittest.TestCase):
    def get(self, tags, name):
        with patch('subprocess.run',return_value=SimpleNamespace(stdout=json.dumps([tags]))):
            return metadata('/temporary/test.jpg',name)
    def test_three_bursts_with_subsecond_gaps_stay_separate(self):
        base={'Model':'ILCE-7M5','SerialNumber':'test','DateTimeOriginal':'2026:12:11 09:00:00'}
        keys=[]
        for start in (1,7,13):
            burst=[self.get({**base,'SequenceFileNumber':i},f'DSC{start+i-1:05d}.JPG')['burstKey'] for i in range(1,7)]
            self.assertEqual(len(set(burst)),1);keys.append(burst[0])
        self.assertEqual(len(set(keys)),3)
    def test_missing_metadata_never_guesses_from_time(self):
        r=self.get({'DateTimeOriginal':'2026:12:11 09:00:00'},'DSC00001.JPG')
        self.assertIsNone(r['burstKey']);self.assertIsNone(r['latitude']);self.assertIsNone(r['captureTimeZone'])
    def test_renamed_file_requires_review(self):
        r=self.get({'Model':'ILCE-7M5','DateTimeOriginal':'2026:12:11 09:00:00','SequenceFileNumber':1},'DSC00001-sig.jpg')
        self.assertIsNone(r['burstKey'])
    def test_south_west_coordinates_are_signed(self):
        r=self.get({'GPSLatitude':12.5,'GPSLatitudeRef':'S','GPSLongitude':45.5,'GPSLongitudeRef':'W'},'DSC00001.JPG')
        self.assertEqual(r['latitude'],-12.5);self.assertEqual(r['longitude'],-45.5)
    def test_sony_retry_suffix_preserves_burst(self):
        tags={'Model':'ILCE-7M5','DateTimeOriginal':'2026:12:11 09:00:00','SequenceFileNumber':1}
        self.assertEqual(self.get(tags,'DSC00001.JPG')['burstKey'],self.get(tags,'DSC00001_1.JPG')['burstKey'])
if __name__=='__main__': unittest.main()
