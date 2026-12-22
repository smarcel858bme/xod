#include "ptp_msg.h"
#include <string.h>

#define MANAGEMENT_MSG      0x0D
#define PTPV2               0x02
#define MSG_LEN             120
#define controlField        0x04
#define logMessageInterval  0x7F
#define startingBHops       1
#define boundaryHops        1
#define SET_action          1
#define TLV_type_mgmt       1
#define TLV_length          68
#define SUBSCRIBE_EVENTS_NP 0xC003
#define TIME_SYNC           0x02
#define TIME_STATUS_NP      0xC000

static void put_u16(uint8_t *p, uint16_t v) {
    p[0] = (v >> 8);
    p[1] = (v & 0xFF);
}

static uint16_t get_u16(const uint8_t *p) {
    return p[1] | (p[0] << 8);
}

/*

static void put_u64(uint8_t *p, uint64_t v) {
    for(int i = 0; i < 8; i++) {
        p[i] = v >> (8*(7-i));
    }
} 

*/

static int64_t get_i64(const uint8_t *p) {
    uint64_t v = 0;
    for(int i = 0; i < 8; i++) {
        v = (v << 8) | (p[i]);
    }
    return (int64_t)v;
}


int ptp_msg_subscribe(uint8_t *buf, size_t size, uint16_t seq, uint16_t duration_s) {
    if(size < MSG_LEN) { return -1; }
    memset(buf, 0, MSG_LEN);
    buf[0] = MANAGEMENT_MSG;
    buf[1] = PTPV2;
    put_u16(buf + 2, MSG_LEN);
    put_u16(buf + 30, seq);
    buf[32] = controlField;
    buf[33] = logMessageInterval;
    memset(buf + 34, 0xFF, 10);
    buf[44] = startingBHops;
    buf[45] = boundaryHops;
    buf[46] = SET_action;
    put_u16(buf + 48, TLV_type_mgmt);
    put_u16(buf + 50, TLV_length);
    put_u16(buf + 52, SUBSCRIBE_EVENTS_NP);
    put_u16(buf + 54, duration_s);
    buf[56] = TIME_SYNC;
    return 120;
}



int ptp_msg_time_status(const uint8_t *buf, size_t len, int64_t *offset_ns, int *gm_present) {
    if(len < 54) {
        /* error handling */
        return -1;
    }
    if((buf[0] & 0x0F) != MANAGEMENT_MSG) { 
        /* error handling */
        return 0;
    }
    if(get_u16(buf + 48) != TLV_type_mgmt) {
        /* error handling */
        return 0;
    }
    if(get_u16(buf + 52) != TIME_STATUS_NP) {
        /* error handling */
        return 0;
    }
    if(len < 104) {
        /* error handling */
        return -1;
    }
    *offset_ns = get_i64(buf + 54);
    *gm_present = (buf[92] | buf[93] | buf[94] | buf[95]) != 0;
    return 1;
}

