#pragma once
#include <stdint.h>
// Stream gzip to a new file inside a private installation stage. Return its byte count or -1.
int64_t prosody_inflate(const char *compressed, const char *output, int64_t limit);
