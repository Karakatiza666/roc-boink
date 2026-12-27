#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

void *roc_alloc(size_t n, size_t a) { return malloc(n); }
void *roc_realloc(void *p, size_t n, size_t a) { return realloc(p, n); }
void roc_dealloc(void *p, size_t a) { free(p); }
void roc_dbg(const char *s, size_t n) {}
void roc_expect_failed(const char *s, size_t n) {}
void roc_crashed(const char *s, size_t n) { abort(); }

uint64_t roc_call(uint64_t x);

int main(void) { printf("%llu\n", (unsigned long long)roc_call(0)); }
