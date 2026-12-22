import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import zipfile

root = Path('assets')
root.mkdir()
for n in (0, 1, 55, 56, 63, 64, 65, 262143, 262144, 262145, 524344):
    (root / str(n)).write_bytes(os.urandom(n))
(root / 'video.MP4').write_bytes(os.urandom(512 * 1024))
subprocess.run(['./resource_test'], check=True)
manifest = plistlib.loads(Path('CodeResources').read_bytes())
for item in root.iterdir():
    data = item.read_bytes()
    assert manifest['files'][item.name] == hashlib.sha1(data).digest()
    assert manifest['files2'][item.name]['hash2'] == hashlib.sha256(data).digest()
for file, method in [('fast.zip', zipfile.ZIP_STORED), ('balanced.zip', zipfile.ZIP_DEFLATED)]:
    with zipfile.ZipFile(file) as archive:
        assert archive.testzip() is None
        assert archive.getinfo('video.MP4').compress_type == method
        assert archive.getinfo('262144').compress_type == zipfile.ZIP_DEFLATED
        for item in root.iterdir():
            assert archive.read(item.name) == item.read_bytes()
        offset = archive.getinfo('video.MP4').header_offset
# Mutate a stored file without updating its CRC: import must not accept it.
with open('fast.zip', 'r+b') as stream:
    stream.seek(offset + 200)
    byte = stream.read(1)[0]
    stream.seek(offset + 200)
    stream.write(bytes([byte ^ 1]))
run = subprocess.run([sys.argv[1], 'unzip', 'fast.zip', 'bad'], capture_output=True)
assert run.returncode != 0 and b'corrupt IPA entry' in run.stderr, run.stderr
print('resource streaming, archive modes and corrupt IPA rejection ok')
