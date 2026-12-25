#include "internal.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Read only load commands and the signature, not the whole executable. Original
 * entitlements are requests, never proof of authorization or signature validity. */
static uint32_t be(const uint8_t *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static uint32_t le(const uint8_t *p) {
    return (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0];
}
static int read_at(FILE *f, uint64_t off, void *p, size_t n) {
    return off > INT64_MAX || fseeko(f, (off_t)off, SEEK_SET) || fread(p, 1, n, f) != n ? -1 : 0;
}

static pl_node *read_der_value(der_r *r, unsigned depth) {
    der_item it;
    if (depth > 32 || der_next(r, &it)) return NULL;
    pl_node *v = NULL;
    if (it.tag == 0x70) {
        der_r inner = { it.val, it.len };
        der_item version;
        if (der_next(&inner, &version) || version.tag != 2 || version.len != 1 || version.val[0] != 1) return NULL;
        v = read_der_value(&inner, depth + 1);
        if (inner.n) { pl_free(v); return NULL; }
    } else if (it.tag == 0xb0 || it.tag == 0x31 || it.tag == 0x30) {
        bool dict = it.tag != 0x30;
        v = pl_new(dict ? PL_DICT : PL_ARRAY);
        der_r inner = { it.val, it.len };
        while (v && inner.n) {
            pl_node *child;
            if (dict) {
                der_item entry, key;
                if (der_next(&inner, &entry) || entry.tag != 0x30) goto fail;
                der_r pair = { entry.val, entry.len };
                if (der_next(&pair, &key) || key.tag != 0x0c || !key.len || memchr(key.val, 0, key.len)) goto fail;
                char *name = malloc(key.len + 1);
                if (!name) goto fail;
                memcpy(name, key.val, key.len); name[key.len] = 0;
                child = read_der_value(&pair, depth + 1);
                if (!child || pair.n || pl_get(v, name)) { free(name); pl_free(child); goto fail; }
                int rc = pl_set(v, name, child);
                free(name);
                if (rc) { pl_free(child); goto fail; }
            } else {
                child = read_der_value(&inner, depth + 1);
                if (!child || pl_push(v, child)) { pl_free(child); goto fail; }
            }
        }
    } else if (it.tag == 0x0c && !memchr(it.val, 0, it.len)) {
        v = pl_new(PL_STRING);
        if (!v) return NULL;
        v->str = malloc(it.len + 1);
        if (!v->str) goto fail;
        memcpy(v->str, it.val, it.len); v->str[it.len] = 0;
    } else if (it.tag == 1 && it.len == 1) {
        v = pl_new(PL_BOOL);
        if (v) v->i = it.val[0] != 0;
    } else if (it.tag == 2 && it.len && it.len <= 8) {
        v = pl_new(PL_INT);
        uint64_t number = it.val[0] & 0x80 ? UINT64_MAX : 0;
        for (size_t i = 0; i < it.len; i++) number = (number << 8) | it.val[i];
        if (v) v->i = (int64_t)number;
    } else if (it.tag == 4) {
        v = pl_new(PL_DATA);
        if (!v) return NULL;
        v->data = malloc(it.len ? it.len : 1);
        if (!v->data) goto fail;
        memcpy(v->data, it.val, it.len); v->data_len = it.len;
    }
    return v;
fail:
    pl_free(v); return NULL;
}

static bool same_entitlements(const pl_node *a, const pl_node *b) {
    if (!a || !b) return a == b;
    sayo_buf x = {0}, y = {0};
    bool same = !ent_to_der(a, &x) && !ent_to_der(b, &y) && x.len == y.len && !memcmp(x.data, y.data, x.len);
    sayo_buf_free(&x); sayo_buf_free(&y);
    return same;
}

static int slice_entitlements(FILE *f, uint64_t off, uint64_t size, pl_node **out) {
    uint8_t h[32];
    if (size < 28 || read_at(f, off, h, size < 32 ? 28 : 32)) return -1;
    uint32_t magic = le(h), header = magic == 0xfeedfacf ? 32 : 28;
    if (magic != 0xfeedface && magic != 0xfeedfacf) return -1;
    uint32_t count = le(h + 16), commands = le(h + 20);
    if (size < header || commands > size - header || commands > 16 * 1024 * 1024 || count > commands / 8) return -1;
    uint64_t cursor = header, end = header + (uint64_t)commands;
    uint32_t sigoff = 0, siglen = 0;
    bool signature = false;
    for (uint32_t i = 0; i < count; i++) {
        uint8_t c[16];
        if (cursor + 8 > end || read_at(f, off + cursor, c, 8)) return -1;
        uint32_t cmd = le(c), len = le(c + 4);
        if (len < 8 || len > end - cursor) return -1;
        if (cmd == 0x1d) {
            if (signature || len < 16 || read_at(f, off + cursor, c, 16)) return -1;
            signature = true; sigoff = le(c + 8); siglen = le(c + 12);
        }
        cursor += len;
    }
    if (!signature || (!siglen && sigoff <= size)) return 0;
    if (siglen < 12 || siglen > 16 * 1024 * 1024 || sigoff < end || sigoff > size || siglen > size - sigoff) return -1;
    uint8_t *sig = malloc(siglen);
    if (!sig) return -1;
    int rc = -1;
    pl_node *der_ents = NULL;
    if (read_at(f, off + sigoff, sig, siglen) || be(sig) != 0xfade0cc0) goto done;
    uint32_t len = be(sig + 4), n = be(sig + 8);
    if (len < 12 || len > siglen || n > (len - 12) / 8) goto done;
    bool xml = false, der = false;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t slot = be(sig + 12 + 8 * i), pos = be(sig + 16 + 8 * i);
        if (pos < 12 + 8 * n || pos > len - 8) goto done;
        uint32_t bloblen = be(sig + pos + 4);
        if (bloblen < 8 || bloblen > len - pos) goto done;
        if (slot == 5) {
            if (xml || be(sig + pos) != 0xfade7171) goto done;
            xml = true;
            *out = pl_parse(sig + pos + 8, bloblen - 8);
            if (!*out || (*out)->type != PL_DICT) goto done;
        } else if (slot == 7) {
            if (der || be(sig + pos) != 0xfade7172) goto done;
            der = true;
            der_r input = { sig + pos + 8, bloblen - 8 };
            der_ents = read_der_value(&input, 0);
            if (!der_ents || der_ents->type != PL_DICT || input.n) goto done;
        }
    }
    if (xml && der && !same_entitlements(*out, der_ents)) goto done;
    if (!xml && der) { *out = der_ents; der_ents = NULL; }
    rc = 0;
done:
    pl_free(der_ents);
    free(sig);
    if (rc) { pl_free(*out); *out = NULL; }
    return rc;
}

int macho_read_entitlements(const char *path, pl_node **out) {
    *out = NULL;
    FILE *f = fopen(path, "rb");
    uint8_t h[8];
    int rc = -1;
    if (!f) goto done;
    if (fseeko(f, 0, SEEK_END)) goto done;
    off_t size = ftello(f);
    if (size < 8 || read_at(f, 0, h, 8)) goto done;
    if (be(h) == 0xcafebabe) {
        uint32_t count = be(h + 4);
        if (!count || count > 32 || (uint64_t)size < 8 + 20 * count) goto done;
        for (uint32_t i = 0; i < count; i++) {
            uint8_t a[20];
            pl_node *next = NULL;
            if (read_at(f, 8 + 20 * i, a, 20)) goto done;
            uint32_t off = be(a + 8), len = be(a + 12);
            if (off < 8 + 20 * count || off > size || len > (uint64_t)size - off ||
                slice_entitlements(f, off, len, &next)) goto done;
            /* All slices must request the same permissions; never guess which
             * architecture the installer will use. */
            if (i) {
                int different = !same_entitlements(*out, next);
                pl_free(next);
                if (different) goto done;
            } else *out = next;
        }
        rc = 0;
    } else rc = slice_entitlements(f, 0, (uint64_t)size, out);
done:
    if (f) fclose(f);
    if (rc) {
        pl_free(*out); *out = NULL;
        sayo_set_error("Cannot read original signature entitlements in %s (malformed, inconsistent, or unsupported entitlement encoding)", path);
    }
    return rc;
}

int sayo_macho_entitlements_xml(const char *path, sayo_buf *xml) {
    sayo_buf_init(xml);
    pl_node *ents = NULL;
    if (macho_read_entitlements(path, &ents)) return -1;
    if (!ents) return 1;
    int rc = pl_to_xml(ents, xml);
    pl_free(ents);
    return rc;
}

static bool identity_key(const char *key) {
    return !strcmp(key, "application-identifier") || !strcmp(key, "com.apple.developer.team-identifier") ||
           !strcmp(key, "keychain-access-groups") || !strcmp(key, "get-task-allow");
}
static bool pattern_matches(const char *pattern, const char *value) {
    const char *star = strchr(pattern, '*');
    if (!star) return !strcmp(pattern, value);
    /* Profile wildcards, not arbitrary regexes. */
    if (strchr(star + 1, '*')) return false;
    size_t prefix = (size_t)(star - pattern), suffix = strlen(star + 1), n = strlen(value);
    return n >= prefix + suffix && !strncmp(pattern, value, prefix) && !strcmp(star + 1, value + n - suffix);
}
static bool authorized(const pl_node *request, const pl_node *allowed) {
    if (request->type == PL_ARRAY) {
        for (size_t i = 0; i < request->count; i++) if (!authorized(request->items[i], allowed)) return false;
        return true;
    }
    /* A false boolean disables a capability; it does not request a grant. */
    if (request->type == PL_BOOL && !request->i) return true;
    if (!allowed) return false;
    if (allowed->type == PL_ARRAY) {
        for (size_t i = 0; i < allowed->count; i++) if (authorized(request, allowed->items[i])) return true;
        return false;
    }
    if (request->type == PL_STRING && allowed->type == PL_STRING)
        return pattern_matches(allowed->str, request->str);
    if (request->type != allowed->type) return false;
    if (request->type == PL_BOOL || request->type == PL_INT) return request->i == allowed->i;
    if (request->type == PL_DICT) {
        for (size_t i = 0; i < request->count; i++) {
            pl_node *it = request->items[i];
            if (!it->key || !authorized(it, pl_get(allowed, it->key))) return false;
        }
        return true;
    }
    return false; /* Unknown authorization rules fail explicitly. */
}
static bool valid_domain(const char *value) {
    const char *colon = strchr(value, ':');
    if (!colon) return false;
    size_t service = (size_t)(colon - value);
    if (!((service == 8 && !strncmp(value, "applinks", 8)) ||
          (service == 14 && !strncmp(value, "webcredentials", 14)) ||
          (service == 20 && !strncmp(value, "activitycontinuation", 20)) ||
          (service == 8 && !strncmp(value, "appclips", 8)))) return false;
    const char *host = colon + 1, *query = strchr(host, '?');
    size_t n = query ? (size_t)(query - host) : strlen(host);
    if (query && strcmp(query, "?mode=developer") && strcmp(query, "?mode=managed") && strcmp(query, "?mode=developer+managed")) return false;
    if (n > 2 && host[0] == '*' && host[1] == '.') { host += 2; n -= 2; }
    if (!n || n > 253 || host[0] == '.' || host[n - 1] == '.') return false;
    size_t label = 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)host[i];
        if (c == '.') {
            if (!label || host[i - 1] == '-') return false;
            label = 0;
        } else {
            if (!(isalnum(c) || c == '-') || (!label && c == '-') || ++label > 63) return false;
        }
    }
    return label && host[n - 1] != '-';
}

/* Profile supplies identity only. App-level capabilities come from requests. */
pl_node *permissions_merge(const pl_node *profile, const pl_node *original, const pl_node *extra) {
    pl_node *result = pl_new(PL_DICT);
    if (!result) return NULL;
    const char *identity[] = { "application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups", "get-task-allow", NULL };
    for (size_t i = 0; identity[i]; i++) {
        pl_node *v = pl_get(profile, identity[i]);
        if (v && pl_set(result, identity[i], pl_clone(v))) goto fail;
    }
    const pl_node *sources[] = { original, extra };
    for (size_t s = 0; s < 2; s++) {
        const pl_node *src = sources[s];
        if (!src) continue;
        for (size_t i = 0; i < src->count; i++) {
            pl_node *v = src->items[i];
            if (!v->key || identity_key(v->key)) continue;
            if (pl_set(result, v->key, pl_clone(v))) goto fail;
        }
    }
    for (size_t i = 0; i < result->count; i++) {
        pl_node *v = result->items[i];
        if (identity_key(v->key) || !strcmp(v->key, "com.apple.security.application-groups")) continue;
        if (!strcmp(v->key, "com.apple.developer.associated-domains")) {
            if (v->type != PL_ARRAY) {
                sayo_set_error("Associated Domains must be an array of service:domain strings, not a profile wildcard"); goto fail;
            }
            for (size_t j = 0; j < v->count; j++) {
                if (v->items[j]->type != PL_STRING || !valid_domain(v->items[j]->str)) {
                    sayo_set_error("Invalid Associated Domains entry; expected service:domain"); goto fail;
                }
            }
        }
        if (!authorized(v, pl_get(profile, v->key))) {
            sayo_set_error("Entitlement %s is not authorized by the new provisioning profile (unsupported authorization rules also require review)", v->key);
            goto fail;
        }
    }
    return result;
fail:
    pl_free(result);
    return NULL;
}
