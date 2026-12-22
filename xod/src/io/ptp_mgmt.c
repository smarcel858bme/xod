#include "ptp_mgmt.h"
#include "ptp_msg.h"
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>

int ptp_mgmt_open(ptp_mgmt *m, const char *ptp4l_path) {
    m->fd = socket(AF_UNIX, SOCK_DGRAM, 0);
    if(m->fd == -1) {
        /* error handling */
        return -1;
    }
    snprintf(m->local_path, sizeof(m->local_path), "/var/run/xod.%d", getpid());
    // remove connection from previous run (if exists)
    unlink(m->local_path);
    struct sockaddr_un sun;
    memset(&sun, 0, sizeof(sun));
    sun.sun_family = AF_UNIX;
    snprintf(sun.sun_path, sizeof(sun.sun_path), "%s", m->local_path);
    if(bind(m->fd, (struct sockaddr*)&sun, sizeof(sun)) == -1) {
        /* error handling */
        close(m->fd);
        return -1;
    }
    struct sockaddr_un ptp_s;
    memset(&ptp_s, 0, sizeof(ptp_s));
    ptp_s.sun_family = AF_UNIX;
    snprintf(ptp_s.sun_path, sizeof(ptp_s.sun_path), "%s", ptp4l_path);
    if(connect(m->fd, (struct sockaddr *)&ptp_s, sizeof(ptp_s)) != 0) {
        /* error handling */
        unlink(m->local_path);
        close(m->fd);
        return -1;
    }
    m->seq = 0;
    return 0;
}


int ptp_mgmt_subscribe(ptp_mgmt *m, uint16_t duration_s) {
    uint8_t buf[120];
    int n = ptp_msg_subscribe(buf, sizeof(buf), m->seq, duration_s);
    m->seq++;
    if(n < 0) { return -1; }
    if(send(m->fd, buf, n, 0) != n) {
        /* error handling */
        return -1;
    }
    return 0;
}

int ptp_mgmt_recv(ptp_mgmt *m, int64_t *offset_ns) {
    uint8_t buf[1500];
    int n = recv(m->fd, buf, sizeof(buf), MSG_DONTWAIT);
    if( (n < 0) && ( (errno == EAGAIN) || (errno == EINTR)) ) { return 0;}
    if( n < 0) { return -1;}
    int64_t off;
    int gm;
    int r = ptp_msg_time_status(buf, n, &off, &gm);
    if((r == 1) && (gm != 0)) { *offset_ns = off; return 1;}
    return 0;
}

void ptp_mgmt_close(ptp_mgmt *m) {
    close(m->fd);
    unlink(m->local_path);
}