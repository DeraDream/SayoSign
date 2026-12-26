#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/build/sayosign"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
cd "$T"
head -c 2000000 /dev/urandom > rnd
{ cat "$ROOT"/core/src/*.c; cat rnd; seq 1 100000; } > big
for l in 1 3 9 19; do
  zstd -q -f -$l big -o big.$l.zst
  "$BIN" zstd big.$l.zst out.$l
  cmp big out.$l
done
echo "zstd ok"
mkdir -p src/a/b && cp big src/a/b/ && echo hi > src/x.txt && chmod +x src/x.txt && ln -s ../x.txt src/a/link
"$BIN" zip src t.zip 2>/dev/null
unzip -tq t.zip
"$BIN" unzip t.zip dst 2>/dev/null
diff -r --no-dereference src dst
echo "zip ok"
cc -O2 -I"$ROOT/core/include" -I"$ROOT/core/src" "$ROOT/tests/resource_test.c" "$ROOT/build/libsayocore.a" -lcrypto -lz -llzma -o resource_test
python3 "$ROOT/tests/resource_check.py" "$BIN"
python3 "$ROOT/tests/macho_stream_check.py" "$BIN"
python3 "$ROOT/tests/permissions_check.py" "$BIN"
mkdir -p deb/data/Library/MobileSubstrate/DynamicLibraries
cp "$BIN" deb/data/Library/MobileSubstrate/DynamicLibraries/Test.dylib
(cd deb/data && tar cf ../data.tar .)
zstd -q deb/data.tar -o deb/data.tar.zst
echo "2.0" > deb/debian-binary
(cd deb && tar czf control.tar.gz debian-binary && ar rc ../t.deb debian-binary control.tar.gz data.tar.zst)
"$BIN" deb t.deb debout | grep -q "Test.dylib"
echo "deb ok"
mkdir -p deb-inspect/control deb-inspect/bomb deb-inspect/bad deb-inspect/large deb-inspect/duplicate
printf '2.0\n' > deb-inspect/debian-binary
printf 'Package: dev.example.tweak\nVersion: 1.0\nArchitecture: iphoneos-arm\nDepends: mobilesubstrate\n' > deb-inspect/control/control
(cd deb-inspect/control && tar -czf ../control.tar.gz ./control)
(cd deb-inspect/control && tar -cf ../data.tar ./control)
(cd deb-inspect && ar rc good.deb debian-binary control.tar.gz data.tar)
cp deb-inspect/control.tar.gz deb-inspect/control.tar.xz
(cd deb-inspect && ar rc unsupported.deb debian-binary control.tar.xz data.tar)
printf 'not an archive' > deb-inspect/invalid.deb
(cd deb-inspect && ar rc missing.deb debian-binary control.tar.gz)
python3 - <<'PY'
import gzip
import io
import tarfile
from pathlib import Path
root = Path('deb-inspect')
(root / 'bomb/control.tar.gz').write_bytes(gzip.compress(b'\0' * (9 * 1024 * 1024)))
bad = bytearray(gzip.decompress((root / 'control.tar.gz').read_bytes()))
bad[0] ^= 1
(root / 'bad/control.tar.gz').write_bytes(gzip.compress(bad))
(root / 'large/control').write_bytes(b'X' * 65537)
with tarfile.open(root / 'duplicate/control.tar.gz', 'w:gz') as archive:
    for text in [b'Package: good\nVersion: 1\n', b'Package: evil\nVersion: 2\n']:
        info = tarfile.TarInfo('./control')
        info.size = len(text)
        archive.addfile(info, io.BytesIO(text))
PY
(cd deb-inspect/large && tar -czf control.tar.gz ./control)
for dir in bomb bad large duplicate; do
  (cd deb-inspect && ar rc "$dir.deb" debian-binary "$dir/control.tar.gz" data.tar)
done
cc -O2 -I"$ROOT/core/include" "$ROOT/tests/deb_inspect_test.c" "$ROOT/build/libsayocore.a" -lcrypto -lz -llzma -o deb_inspect_test
./deb_inspect_test deb-inspect/good.deb deb-inspect/unsupported.deb deb-inspect/invalid.deb deb-inspect/bomb.deb deb-inspect/bad.deb deb-inspect/missing.deb deb-inspect/large.deb deb-inspect/duplicate.deb
cc -O2 -I"$ROOT/core/include" "$ROOT/tests/deb_inspect_fuzz.c" "$ROOT/build/libsayocore.a" -lcrypto -lz -llzma -o deb_inspect_fuzz
./deb_inspect_fuzz deb-inspect/good.deb deb-inspect/fuzz.deb
cc -O2 -I"$ROOT/core/include" "$ROOT/tests/crypto_test.c" "$ROOT/build/libsayocore.a" -lcrypto -lz -llzma -o crypto_test
./crypto_test > crypto.txt
python3 "$ROOT/tests/crypto_check.py" crypto.txt
echo "all tests passed"
