#include "log.h"
#include "../config.h"
#include <unistd.h>

LogLevel current_log_level = XOD_LOG_LEVEL;

const char *log_color(FILE *s, const char *color) {
    if(isatty(fileno(s))) {
        return color;
    }
    return "";
}