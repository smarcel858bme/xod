#ifndef PTP_MGMT
#define PTP_MGMT
#include "ptp_msg.h"
#include <stdint.h>

typedef struct{
    int fd;
    char local_path[108];
    uint16_t seq;
} ptp_mgmt;

int ptp_mgmt_open(ptp_mgmt *m, const char *ptp4l_path);
int ptp_mgmt_subscribe(ptp_mgmt *m, uint16_t duration_s);
int ptp_mgmt_recv(ptp_mgmt *m, int64_t *offset_ns);
void ptp_mgmt_close(ptp_mgmt *m);

#endif