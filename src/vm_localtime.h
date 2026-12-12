#ifndef VM_LOCALTIME_H
#define VM_LOCALTIME_H

#include <stdint.h>
#include <time.h>

// The local date and time of `seconds` since 1970, as year, month (1-12), day, hour and minute in `out`.
// Returns 0 on failure. (`time_t` is a different integer type on each system, so it stays in C.)
static inline int vm_local_time(int64_t seconds, int32_t* out) {
    time_t t = (time_t)seconds;
    // Shared storage, copied out at once: only the UI thread formats dates.
    struct tm* parts = localtime(&t);
    if (!parts) return 0;
    out[0] = parts->tm_year + 1900;
    out[1] = parts->tm_mon + 1;
    out[2] = parts->tm_mday;
    out[3] = parts->tm_hour;
    out[4] = parts->tm_min;
    return 1;
}

#endif
