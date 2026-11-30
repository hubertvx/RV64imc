#include <stdlib.h>
extern "C" const char* getenvval(const char* n) { const char* v = getenv(n); return v ? v : ""; }
