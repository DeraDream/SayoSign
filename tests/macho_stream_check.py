"""Sign and re-sign synthetic thin/fat executables, checking every CodeDirectory page."""
import hashlib
import os
import plistlib
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


def thin(size, cpu):
    header = struct.pack('<8I', 0xfeedfacf, cpu, 0, 2, 2, 144, 0, 0)
    for name, start, length in [(b'__TEXT', 0, 4096), (b'__LINKEDIT', 4096, size - 4096)]:
        header += struct.pack('<II16s4Q4I', 25, 72, name, start, length, start, length, 7, 5, 0, 0)
    return header.ljust(4096, b'\0') + bytes(range(251)) * ((size - 4096) // 251) + b'X' * ((size - 4096) % 251)


def check(image):
    cmd, length, off, size = struct.unpack_from('<4I', image, 32 + 144)
    assert (cmd, length, off + size) == (29, 16, len(image))
    cd = off + struct.unpack_from('>I', image, off + 16)[0]
    assert struct.unpack_from('>I', image, cd)[0] == 0xfade0c02
    pos, _, _, pages, limit = struct.unpack_from('>5I', image, cd + 16)
    assert limit == off and pages == (off + 4095) // 4096
    for page in range(pages):
        start = cd + pos + 32 * page
        data = image[page * 4096:min(off, (page + 1) * 4096)]
        assert image[start:start + 32] == hashlib.sha256(data).digest(), page


def run(*args):
    result = subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if result.returncode:
        sys.stderr.buffer.write(result.stderr)
        result.check_returncode()


def test(binary):
    run('openssl', 'req', '-new', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
        '-subj', '/CN=Test/OU=TESTTEAM01', '-keyout', 'test.key', '-out', 'test.pem')
    run('openssl', 'pkcs12', '-export', '-inkey', 'test.key', '-in', 'test.pem', '-passout', 'pass:test', '-out', 'test.p12')
    profile = {'TeamIdentifier': ['TESTTEAM01'], 'Entitlements': {'application-identifier': 'TESTTEAM01.*'}}
    Path('profile').write_bytes(plistlib.dumps(profile))
    app = 'Payload/Test.app/'
    info = {'CFBundleExecutable': 'Test', 'CFBundleIdentifier': 'com.example.test', 'CFBundleVersion': '42'}
    arm = thin(8192, 0x100000c)
    intel = thin(8192, 0x1000007)
    fat = struct.pack('>12I', 0xcafebabe, 2, 0x100000c, 0, 4096, len(arm), 12, 0x1000007, 0, 12288, len(intel), 12)
    with zipfile.ZipFile('input.ipa', 'w') as archive:
        archive.writestr(app + 'Info.plist', plistlib.dumps(info))
        archive.writestr(app + 'Test', thin(8 * 1024 * 1024 + 123, 0x100000c))
        archive.writestr(app + 'Frameworks/Test.dylib', fat.ljust(4096, b'\0') + arm + intel)
    for src, dst in [('input.ipa', 'output.ipa'), ('output.ipa', 'resigned.ipa')]:
        run(binary, 'sign', '-k', 'test.p12', '-p', 'test', '-m', 'profile', '-i', src, '-o', dst)
        with zipfile.ZipFile(dst) as archive:
            check(archive.read(app + 'Test'))
            assert archive.getinfo(app + 'Test').external_attr >> 16 & 0o111
            universal = archive.read(app + 'Frameworks/Test.dylib')
            for i in range(2):
                offset, length = struct.unpack_from('>2I', universal, 16 + i * 20)
                check(universal[offset:offset + length])


if __name__ == '__main__':
    executable = str(Path(sys.argv[1]).resolve())
    with tempfile.TemporaryDirectory() as directory:
        os.chdir(directory)
        os.environ['TMPDIR'] = directory
        test(executable)
    print('streaming and universal Mach-O signing ok')
