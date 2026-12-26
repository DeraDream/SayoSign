#include "sayo.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <sys/types.h>
#include <zlib.h>

/* Metadata inspection never extracts files. All buffers and loops are bounded. */
#define CONTROL_COMPRESSED_LIMIT (4u * 1024u * 1024u)
#define CONTROL_TAR_LIMIT (8u * 1024u * 1024u)
#define CONTROL_TEXT_LIMIT (64u * 1024u)
#define AR_MEMBER_LIMIT 256

static int decimal(const unsigned char *p, size_t n, uint64_t *value) {
    uint64_t v = 0;
    int saw = 0, ended = 0;
    for (size_t i = 0; i < n; i++) {
        if (p[i] == ' ') { if (saw) ended = 1; continue; }
        if (ended || p[i] < '0' || p[i] > '9' || v > (UINT64_MAX - 9) / 10) return -1;
        saw = 1; v = v * 10 + (uint64_t)(p[i] - '0');
    }
    if (!saw) return -1;
    *value = v; return 0;
}

static int octal_field(const unsigned char *p, size_t n, uint64_t *value) {
    uint64_t v = 0;
    int saw = 0, ended = 0;
    for (size_t i = 0; i < n; i++) {
        if (p[i] == ' ' || p[i] == 0) { if (saw) ended = 1; continue; }
        if (ended || p[i] < '0' || p[i] > '7' || v > (UINT64_MAX - 7) / 8) return -1;
        saw = 1; v = v * 8 + (uint64_t)(p[i] - '0');
    }
    *value = v; return 0;
}

static int control_from_tar(const unsigned char *data, size_t length, sayo_buf *out) {
    size_t pos = 0;
    int found = 0;
    while (pos <= length && length - pos >= 512) {
        const unsigned char *h = data + pos;
        int zero = 1;
        for (size_t i = 0; i < 512; i++) if (h[i]) { zero = 0; break; }
        if (zero) return found ? 0 : -1;
        uint64_t expected = 0, file_size = 0, checksum = 0;
        if (octal_field(h + 148, 8, &expected) || octal_field(h + 124, 12, &file_size)) return -1;
        for (size_t i = 0; i < 512; i++) checksum += (i >= 148 && i < 156) ? 32 : h[i];
        if (checksum != expected || file_size > length - pos - 512) return -1;
        char name[101], prefix[156];
        memcpy(name, h, 100); name[100] = 0;
        memcpy(prefix, h + 345, 155); prefix[155] = 0;
        const char *n = name;
        while (n[0] == '.' && n[1] == '/') n += 2;
        if (!*prefix && !strcmp(n, "control") && (h[156] == '0' || h[156] == 0)) {
            if (found || !file_size || file_size > CONTROL_TEXT_LIMIT || sayo_buf_append(out, h + 512, (size_t)file_size)) return -1;
            found = 1;
        }
        if (file_size > UINT64_MAX - 511) return -1;
        uint64_t padded = (file_size + 511) & ~(uint64_t)511;
        if (padded > length - pos - 512) return -1;
        pos += 512 + (size_t)padded;
    }
    return -1;
}

static int inflate_control(const unsigned char *compressed, size_t length, sayo_buf *tar) {
    z_stream z;
    memset(&z, 0, sizeof z);
    if (inflateInit2(&z, 15 + 16) != Z_OK) return -1;
    z.next_in = (Bytef *)compressed;
    z.avail_in = (uInt)length;
    unsigned char chunk[65536];
    int result = -1;
    for (;;) {
        z.next_out = chunk; z.avail_out = sizeof chunk;
        int rc = inflate(&z, Z_NO_FLUSH);
        size_t written = sizeof chunk - z.avail_out;
        if (written > CONTROL_TAR_LIMIT - tar->len || sayo_buf_append(tar, chunk, written)) break;
        if (rc == Z_STREAM_END) { if (z.avail_in == 0) result = 0; break; }
        if (rc != Z_OK || (!written && z.avail_in == 0)) break;
    }
    inflateEnd(&z);
    return result;
}

int sayo_deb_control(const char *path, sayo_buf *out) {
    if (!out) return -1;
    sayo_buf_init(out);
    if (!path) return -1;
    FILE *file = fopen(path, "rb");
    if (!file) return -1;
    int result = -1, saw_version = 0, saw_data = 0, control_kind = 0, members = 0;
    uint64_t control_offset = 0, control_size = 0;
    if (fseeko(file, 0, SEEK_END)) goto done;
    off_t end = ftello(file);
    if (end < 8 || fseeko(file, 0, SEEK_SET)) goto done;
    unsigned char magic[8];
    if (fread(magic, 1, sizeof magic, file) != sizeof magic || memcmp(magic, "!<arch>\n", 8)) goto done;
    uint64_t offset = 8, total = (uint64_t)end;
    while (offset < total) {
        if (++members > AR_MEMBER_LIMIT || total - offset < 60 || fseeko(file, (off_t)offset, SEEK_SET)) goto done;
        unsigned char header[60];
        if (fread(header, 1, sizeof header, file) != sizeof header || header[58] != '`' || header[59] != '\n') goto done;
        uint64_t length = 0;
        if (decimal(header + 48, 10, &length) || length > total - offset - 60) goto done;
        char name[17]; memcpy(name, header, 16); name[16] = 0;
        size_t n = 16;
        while (n && (name[n - 1] == ' ' || name[n - 1] == '/')) name[--n] = 0;
        if (!n) goto done;
        for (size_t i = 0; i < n; i++) if ((unsigned char)name[i] < 33 || (unsigned char)name[i] > 126) goto done;
        if (!strcmp(name, "debian-binary")) {
            unsigned char version[4];
            if (saw_version++ || length != sizeof version || fread(version, 1, sizeof version, file) != sizeof version || memcmp(version, "2.0\n", 4)) goto done;
        } else if (!strncmp(name, "control.tar", 11)) {
            if (control_kind) goto done;
            control_kind = !strcmp(name, "control.tar.gz") ? 1 : !strcmp(name, "control.tar") ? 2 : 3;
            control_offset = offset + 60; control_size = length;
        } else if (!strncmp(name, "data.tar", 8)) {
            if (strcmp(name, "data.tar") && strcmp(name, "data.tar.gz") && strcmp(name, "data.tar.xz") &&
                strcmp(name, "data.tar.zst") && strcmp(name, "data.tar.lzma")) goto done;
            if (saw_data++ || !length) goto done;
        }
        if (length + (length & 1) > total - offset - 60) goto done;
        offset += 60 + length + (length & 1);
    }
    if (!saw_version || !saw_data || !control_kind || !control_size) goto done;
    if (control_kind == 3) { result = -2; goto done; }
    if (control_size > CONTROL_COMPRESSED_LIMIT || fseeko(file, (off_t)control_offset, SEEK_SET)) goto done;
    unsigned char *input = malloc((size_t)control_size);
    if (!input) goto done;
    if (fread(input, 1, (size_t)control_size, file) == (size_t)control_size) {
        sayo_buf tar; sayo_buf_init(&tar);
        int rc = control_kind == 1 ? inflate_control(input, (size_t)control_size, &tar) : sayo_buf_append(&tar, input, (size_t)control_size);
        if (!rc) result = control_from_tar(tar.data, tar.len, out);
        sayo_buf_free(&tar);
    }
    free(input);
done:
    fclose(file);
    if (result != 0) { sayo_buf_free(out); sayo_buf_init(out); }
    return result;
}
