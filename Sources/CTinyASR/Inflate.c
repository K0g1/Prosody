#include "Inflate.h"
#include <stdio.h>
#include <zlib.h>

int64_t prosody_inflate(const char *compressed, const char *output, int64_t limit) {
    gzFile input = gzopen(compressed, "rb");
    if (!input) return -1;
    FILE *dest = fopen(output, "wbx");
    if (!dest) { gzclose(input); return -1; }
    unsigned char buffer[32768];
    int count;
    int64_t total = 0;
    while ((count = gzread(input, buffer, sizeof buffer)) > 0) {
        if (count > limit - total || fwrite(buffer, 1, count, dest) != (size_t)count) {
            total = -1;
            break;
        }
        total += count;
    }
    int status = gzclose(input);
    if (fclose(dest) || count < 0 || status != Z_OK || total <= 0) {
        remove(output);
        return -1;
    }
    return total;
}
