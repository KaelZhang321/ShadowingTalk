#ifndef HARPER_FFI_H
#define HARPER_FFI_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Lint plain English text offline with Harper and return a UTF-8 JSON array.
/// dialect_code: 0 = American, 1 = British.
/// Caller must free the returned pointer with harper_free_string().
char *harper_lint_json(const char *input, int32_t dialect_code);

void harper_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif
