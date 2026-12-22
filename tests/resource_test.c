#include "internal.h"
#include <stdio.h>

int main(void) {
    sayo_buf manifest;
    if (code_resources("assets", NULL, NULL, NULL, NULL, &manifest)) return 1;
    int rc = sayo_write_file("CodeResources", manifest.data, manifest.len);
    sayo_buf_free(&manifest);
    if (rc || sayo_zip_dir("assets", "fast.zip", 1, NULL, NULL)) return 1;
    return sayo_zip_dir("assets", "balanced.zip", 6, NULL, NULL) != 0;
}
