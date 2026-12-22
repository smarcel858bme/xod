#ifndef PTP_MSG_H
#define PTP_MSG_H

#include <stdint.h>
#include <stdio.h>

int ptp_msg_subscribe(uint8_t *buf, size_t size, uint16_t seq, uint16_t duration_s);
int ptp_msg_time_status(const uint8_t *buf, size_t len, int64_t *offset_ns, int *gm_present);


#endif