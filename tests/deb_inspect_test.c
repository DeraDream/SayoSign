#include "sayo.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    assert(argc == 9);
    sayo_buf out;
    assert(sayo_deb_control(argv[1], &out) == 0);
    assert(out.data && out.len > 0 && out.len < 65536);
    assert(sayo_buf_byte(&out, 0) == 0);
    assert(strstr((char *)out.data, "Package: dev.example.tweak"));
    assert(strstr((char *)out.data, "Depends: mobilesubstrate"));
    sayo_buf_free(&out);
    assert(sayo_deb_control(argv[2], &out) == -2 && out.len == 0); sayo_buf_free(&out);
    for (int i = 3; i < argc; i++) {
        assert(sayo_deb_control(argv[i], &out) == -1 && out.len == 0);
        sayo_buf_free(&out);
    }
    puts("DEB bounded control metadata, unsupported compression and malformed archive checks PASS");
    return 0;
}
