#include "timer.h"
#include <string.h>
#include <sys/timerfd.h>
#include <unistd.h>


int timer_open(int period_s) {
    int fd = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC);
    if(fd < 0) { return -1; }
    struct itimerspec tim;
    memset(&tim, 0, sizeof(tim));
    tim.it_interval.tv_sec = period_s;
    tim.it_value.tv_sec = period_s;
    if(timerfd_settime(fd, 0, &tim, NULL) < 0) {
        /* error handling */
        close(fd);
        return -1;
    }
    return fd;
}