#include "signals.h"
#include <signal.h>
#include <sys/signalfd.h>
#include <unistd.h>


int signals_open(void) {
    int fd;
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGINT);
    sigaddset(&mask, SIGTERM);
    sigaddset(&mask, SIGUSR1);
    sigaddset(&mask, SIGUSR2);
    if(sigprocmask(SIG_BLOCK, &mask, NULL) < 0) { return -1;}
    fd = signalfd(-1, &mask, SFD_CLOEXEC);
    return fd;
}


int signals_read(int fd) {
    struct signalfd_siginfo si;
    ssize_t n = read(fd, &si, sizeof(si));
    if(n != sizeof(si)) {
        /* error handling */
        return -1;
    }
    return (int)si.ssi_signo;
}