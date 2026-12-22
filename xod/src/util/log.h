#ifndef XOD_LOG_H
#define XOD_LOG_H
#include <stdio.h>

// Define loglevels
typedef enum {
    LOG_LEVEL_ERROR,
    LOG_LEVEL_WARNING,
    LOG_LEVEL_INFO,
    LOG_LEVEL_DEBUG
} LogLevel;

extern LogLevel current_log_level;

const char *log_color(FILE *s, const char *color);

// ANSI color codes for terminal output
#define COLOR_RESET "\033[0m"
#define COLOR_ERROR "\033[31m"   // Red
#define COLOR_WARNING "\033[33m" // Yellow
#define COLOR_INFO "\033[36m"    // Cyan
#define COLOR_DEBUG "\033[35m"   // Magenta

// Logging macro
#define LOG(level, color, prefix, fmt, ...) \
    do { \
        FILE *s_ = ((level) <= LOG_LEVEL_WARNING) ? stderr : stdout; \
        if ((level) <= current_log_level) { \
            fprintf(s_, "%s[%s] " fmt "%s\n", log_color(s_, color), prefix, ##__VA_ARGS__, log_color(s_, COLOR_RESET)); \
        } \
    } while (0)

#define LOG_DEBUG(fmt, ...) LOG(LOG_LEVEL_DEBUG, COLOR_DEBUG,   "DEBUG", fmt, ##__VA_ARGS__)
#define LOG_INFO(fmt, ...)  LOG(LOG_LEVEL_INFO,  COLOR_INFO,  "INFO ", fmt, ##__VA_ARGS__)
#define LOG_WARN(fmt, ...)  LOG(LOG_LEVEL_WARNING,  COLOR_WARNING, "WARN ", fmt, ##__VA_ARGS__)
#define LOG_ERROR(fmt, ...) LOG(LOG_LEVEL_ERROR, COLOR_ERROR,    "ERROR", fmt, ##__VA_ARGS__)

#endif /* XOD_LOG_H */