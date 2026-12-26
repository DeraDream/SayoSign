#include "sayo.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Deterministic malformed-input smoke test, not a replacement for a fuzzer. */
int main(int argc, char **argv) {
    assert(argc == 3);
    FILE *in = fopen(argv[1], "rb"); assert(in);
    assert(!fseek(in, 0, SEEK_END)); long n = ftell(in); assert(n > 8 && n < 1024 * 1024);
    rewind(in);
    unsigned char *base = malloc((size_t)n), *bytes = malloc((size_t)n);
    assert(base && bytes && fread(base, 1, (size_t)n, in) == (size_t)n); fclose(in);
    assert(sayo_deb_control(NULL, NULL) == -1);
    sayo_buf output;
    assert(sayo_deb_control(NULL, &output) == -1); sayo_buf_free(&output);
    uint32_t random = 0x1030507u;
    for (int iteration = 0; iteration < 1000; iteration++) {
        memcpy(bytes, base, (size_t)n);
        random = random * 1664525u + 1013904223u;
        int changes = (int)(random % 8u) + 1;
        for (int k = 0; k < changes; k++) {
            random = random * 1664525u + 1013904223u;
            size_t at = random % (size_t)n;
            random = random * 1664525u + 1013904223u;
            bytes[at] ^= (unsigned char)(random >> 24);
        }
        size_t length = iteration % 7 == 0 ? (size_t)(random % (uint32_t)n) : (size_t)n;
        FILE *out = fopen(argv[2], "wb"); assert(out);
        assert(fwrite(bytes, 1, length, out) == length); assert(!fclose(out));
        int rc = sayo_deb_control(argv[2], &output);
        assert((rc == 0 || rc == -1 || rc == -2) && output.len <= 65536);
        sayo_buf_free(&output);
    }
    free(bytes); free(base);
    puts("DEB metadata deterministic malformed-input smoke test PASS");
    return 0;
}
