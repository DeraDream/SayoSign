"""End-to-end checks of entitlements and Bundle IDs inside the resulting IPA.
Run: python3 tests/permissions_check.py build/sayosign
"""
import os
import plistlib
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
sys.dont_write_bytecode = True
from macho_stream_check import thin, check, run

DOMAIN = 'com.apple.developer.associated-domains'
APP = 'Payload/Test.app/'
ORIGINAL = 'com.example.test'
TEAM = 'TESTTEAM01'


def signed_request(image, entitlements=None, malformed=False):
    if entitlements is None and not malformed:
        return image
    payload = malformed if isinstance(malformed, bytes) else (b'not a plist' if malformed else plistlib.dumps(entitlements))
    blob = struct.pack('>II', 0xfade7171, len(payload) + 8) + payload
    signature = struct.pack('>5I', 0xfade0cc0, 20 + len(blob), 1, 5, 20) + blob
    image = bytearray(image)
    struct.pack_into('<II', image, 16, 3, 160)
    struct.pack_into('<4I', image, 176, 29, 16, len(image), len(signature))
    return bytes(image) + signature


def entitlements(image):
    count = struct.unpack_from('<I', image, 16)[0]
    cursor = 32
    for _ in range(count):
        cmd, size = struct.unpack_from('<II', image, cursor)
        if cmd == 29:
            off, length = struct.unpack_from('<II', image, cursor + 8)
            break
        cursor += size
    else:
        raise AssertionError('No signature')
    result = {}
    n = struct.unpack_from('>I', image, off + 8)[0]
    for i in range(n):
        slot, pos = struct.unpack_from('>II', image, off + 12 + 8 * i)
        magic, size = struct.unpack_from('>II', image, off + pos)
        if slot == 5:
            assert magic == 0xfade7171
            result['xml'] = plistlib.loads(image[off + pos + 8:off + pos + size])
        if slot == 7:
            result['der'] = image[off + pos + 8:off + pos + size]
    assert result['der']
    return result


def test(binary):
    run('openssl', 'req', '-new', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
        '-subj', '/CN=Test/OU=' + TEAM, '-keyout', 'test.key', '-out', 'test.pem')
    run('openssl', 'pkcs12', '-export', '-inkey', 'test.key', '-in', 'test.pem',
        '-passout', 'pass:test', '-out', 'test.p12')
    run('openssl', 'x509', '-in', 'test.pem', '-outform', 'DER', '-out', 'test.der')
    base = {'application-identifier': TEAM + '.*', 'com.apple.developer.team-identifier': TEAM,
            'keychain-access-groups': [TEAM + '.*'], 'get-task-allow': False,
            DOMAIN: '*', 'aps-environment': 'development'}

    def profile(ents):
        Path('profile').write_bytes(plistlib.dumps({'TeamIdentifier': [TEAM], 'DeveloperCertificates': [Path('test.der').read_bytes()], 'Entitlements': ents}))

    def ipa(original=None, malformed=False, extension=False, image=None):
        info = {'CFBundleExecutable': 'Test', 'CFBundleIdentifier': ORIGINAL, 'CFBundleVersion': '1'}
        with zipfile.ZipFile('input.ipa', 'w') as z:
            z.writestr(APP + 'Info.plist', plistlib.dumps(info))
            z.writestr(APP + 'Test', image or signed_request(thin(8192, 0x100000c), original, malformed))
            if extension:
                p = APP + 'PlugIns/Widget.appex/'
                z.writestr(p + 'Info.plist', plistlib.dumps({'CFBundleExecutable': 'Widget',
                               'CFBundleIdentifier': ORIGINAL + '.widget'}))
                z.writestr(p + 'Widget', thin(8192, 0x100000c))
                own = plistlib.loads(Path('profile').read_bytes())
                own['Entitlements'].pop('aps-environment', None)
                z.writestr(p + 'embedded.mobileprovision', plistlib.dumps(own))

    def sign(extra=None, flags=(), error=None, src='input.ipa'):
        args = [binary, 'sign', '-k', 'test.p12', '-p', 'test', '-m', 'profile',
                '-i', src, '-o', 'output.ipa', *flags]
        if extra is not None:
            Path('extra').write_bytes(plistlib.dumps(extra))
            args += ['-e', 'extra']
        result = subprocess.run(args, capture_output=True)
        if error:
            assert result.returncode and error in result.stderr.decode(), result.stderr.decode()
            return
        assert result.returncode == 0, result.stderr.decode()
        with zipfile.ZipFile('output.ipa') as z:
            image = z.read(APP + 'Test')
            check(image)
            return entitlements(image), plistlib.loads(z.read(APP + 'Info.plist')), result.stderr

    profile(base)
    ipa()
    ents, _, log = sign()
    assert DOMAIN not in ents['xml'] and b'No original entitlements' in log
    assert 'aps-environment' not in ents['xml']  # Profile grants are not requests.
    stripped = bytearray(thin(8192, 0x100000c))
    struct.pack_into('<II', stripped, 16, 3, 160)
    struct.pack_into('<4I', stripped, 176, 29, 16, 0, 0)
    ipa(image=bytes(stripped))
    assert DOMAIN not in sign()[0]['xml']
    assert ents['xml']['keychain-access-groups'] == [TEAM + '.' + ORIGINAL]
    domains = ['applinks:go.yforward7.top', 'webcredentials:example.org']
    ipa({DOMAIN: domains, 'application-identifier': 'OLDTEAM.com.old',
         'com.apple.developer.team-identifier': 'OLDTEAM', 'keychain-access-groups': ['OLDTEAM.old']})
    ents, _, _ = sign()
    assert ents['xml'][DOMAIN] == domains
    assert ents['xml']['application-identifier'] == TEAM + '.' + ORIGINAL
    assert ents['xml']['com.apple.developer.team-identifier'] == TEAM
    assert b'OLDTEAM' not in ents['der']
    assert b'go.yforward7.top' in ents['der']
    # Re-sign a real output: both original XML and DER must parse consistently.
    Path('resign.ipa').write_bytes(Path('output.ipa').read_bytes())
    assert sign(src='resign.ipa')[0]['xml'][DOMAIN] == domains
    with zipfile.ZipFile('resign.ipa') as z:
        signed = bytearray(z.read(APP + 'Test'))
    cursor = 32
    for _ in range(struct.unpack_from('<I', signed, 16)[0]):
        cmd, size = struct.unpack_from('<II', signed, cursor)
        if cmd == 29:
            sigoff = struct.unpack_from('<I', signed, cursor + 8)[0]
            break
        cursor += size
    for i in range(struct.unpack_from('>I', signed, sigoff + 8)[0]):
        entry = sigoff + 12 + 8 * i
        slot, pos = struct.unpack_from('>II', signed, entry)
        if slot == 5:
            xml_entry, xml_pos = entry, sigoff + pos
            break
    der_only = bytearray(signed)
    struct.pack_into('>I', der_only, xml_entry, 0x1001)
    ipa(image=bytes(der_only))
    assert sign()[0]['xml'][DOMAIN] == domains
    xml_len = struct.unpack_from('>I', signed, xml_pos + 4)[0]
    old = signed[xml_pos + 8:xml_pos + xml_len]
    signed[xml_pos + 8:xml_pos + xml_len] = old.replace(b'go.yforward7.top', b'go.xforward7.top')
    ipa(image=bytes(signed))
    sign(error='Cannot read original signature entitlements')
    ipa({DOMAIN: domains})
    assert sign({DOMAIN: ['applinks:other.example']})[0]['xml'][DOMAIN] == ['applinks:other.example']
    assert sign({DOMAIN: []})[0]['xml'][DOMAIN] == []
    sign({DOMAIN: '*'}, error='must be an array')
    ipa({DOMAIN: '*'})
    assert sign({DOMAIN: []})[0]['xml'][DOMAIN] == []
    ipa({DOMAIN: domains})
    sign({DOMAIN: ['applinks:https://bad']}, error='Invalid Associated Domains')
    denied = dict(base)
    del denied[DOMAIN]
    profile(denied)
    sign(error='not authorized')
    profile(dict(base, **{DOMAIN: ['applinks:*.example.org']}))
    sign(error='not authorized')
    assert sign({DOMAIN: ['applinks:sub.example.org']})[0]['xml'][DOMAIN] == ['applinks:sub.example.org']
    profile(base)
    ipa({'unapproved-capability': True})
    sign(error='unapproved-capability is not authorized')
    ipa(malformed=True)
    sign(error='Cannot read original signature entitlements')
    for broken in [b'<plist><dict></array></plist>', b'<plist><dict><key>x</key></dict></plist>',
                   b'<plist><dict><key>x</key><true/><key>x</key><false/></dict></plist>']:
        ipa(malformed=broken)
        sign(error='Cannot read original signature entitlements')
    # No host extras may leak into an embedded bundle, including automatic mode.
    ipa(extension=True)
    sign({DOMAIN: ['applinks:host.example'], 'aps-environment': 'development'})
    with zipfile.ZipFile('output.ipa') as z:
        widget = entitlements(z.read(APP + 'PlugIns/Widget.appex/Widget'))['xml']
        assert DOMAIN not in widget and 'aps-environment' not in widget
        # It keeps its own existing profile-based extension policy.
        assert widget['application-identifier'] == TEAM + '.' + ORIGINAL + '.widget'
    # Fixed IDs default to the profile; explicit mismatch requires fresh consent.
    profile(dict(base, **{'application-identifier': TEAM + '.com.profile.fixed'}))
    ipa()
    ents, info, _ = sign()
    assert info['CFBundleIdentifier'] == 'com.profile.fixed'
    assert ents['xml']['application-identifier'] == TEAM + '.com.profile.fixed'
    sign(flags=('-b', ORIGINAL), error='Identity confirmation required')
    ents, info, _ = sign(flags=('-b', ORIGINAL, '-Y'))
    assert info['CFBundleIdentifier'] == ORIGINAL
    assert ents['xml']['application-identifier'] == TEAM + '.com.profile.fixed'
    sign(flags=('-b', ORIGINAL), error='Identity confirmation required')
    profile(dict(base, **{'application-identifier': TEAM + '.' + ORIGINAL}))
    assert sign()[1]['CFBundleIdentifier'] == ORIGINAL
    print('permissions and final IPA identity checks passed')


if __name__ == '__main__':
    binary = str(Path(sys.argv[1]).resolve())
    with tempfile.TemporaryDirectory() as d:
        os.chdir(d)
        os.environ['TMPDIR'] = d
        test(binary)
