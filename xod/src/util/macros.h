#ifndef XOD_UTIL_MACROS_H
#define XOD_UTIL_MACROS_H

#ifndef MIN
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#endif

#ifndef MAX 
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#endif


/* limit x to [low, high] */
#ifndef CLAMP
#define CLAMP(x, low, high) MIN(MAX((x), (low)), (high))
#endif

#ifndef ARRAY_SIZE
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#endif

#endif