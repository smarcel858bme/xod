#define _GNU_SOURCE
#include "phc.h"

// includes for phc functions
#include <linux/ethtool.h>
#include <net/if.h>
#include <stdio.h>
#include <sys/socket.h>
#include <string.h>
#include <linux/sockios.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/timex.h>
#include <math.h>

// for max_ptp_ppb
#include <linux/ptp_clock.h>


/* Convert the file descriptor to a POSIX clock ID
*  Note: The file descriptor (fd) remains open. It must stay open for 
*  the clockid to remain valid during the program's lifecycle.
*/
clockid_t phc_clockid(int fd) {
    clockid_t id = (clockid_t)((((unsigned int)~fd) << 3) | 3);
    return id;
}


/*
*  Open the phc of the given interface
*/
int phc_open(const char *ifname) {
    
    // necessary variables for opening the phc
    struct ifreq ifr;
    struct ethtool_ts_info info;
    int sd;

    sd = socket(AF_INET, SOCK_DGRAM, 0);
    if(sd < 0) {
        /* error handling ...*/
        return -1;
    }

    // clear the behind the pointers
    memset( &ifr, 0, sizeof(ifr));
    memset( &info, 0, sizeof(info));

    // set if name
    strncpy(ifr.ifr_name, ifname, IFNAMSIZ - 1);

    // command tool structure setup
    info.cmd = ETHTOOL_GET_TS_INFO;
    ifr.ifr_data = (char *)&info;

    // perform ioctl to get timestamping info
    if(ioctl(sd, SIOCETHTOOL, &ifr) < 0) {
        /* error handling ... */
        close(sd);
        return -1;
    }

    // phc index can be -1!
    if (info.phc_index < 0) {
        close(sd);
        return -1;
    }
    // close socket, dont need it anymore
    close(sd);

    // build the device path
    char phc_dev[32];
    snprintf(phc_dev, sizeof(phc_dev), "/dev/ptp%d", info.phc_index);



    // open phc device
    int fd = open(phc_dev, O_RDWR);
    if(fd < 0) {
        /* error handling: Failed to open PHC! */
        return -1;
    }

    return fd;
}


/*
*  Get max adjustment of frequency from phc
*/
int phc_get_max_adj(int fd, int *max_ppb) {
    struct ptp_clock_caps caps;
    if(ioctl(fd, PTP_CLOCK_GETCAPS, &caps) < 0) {
        return -1;
    }
    *max_ppb = caps.max_adj;
    return 0;
}

/*
*  close phc
*/

void phc_close(int fd) {
    close(fd);
}



/* 
*   adjust the frequency of the phc
*   return: 0 - success
*/
int phc_set_freq(clockid_t clk, double ppb) {
    
    struct timex tx;
    memset(&tx, 0, sizeof(tx));
    
    /* tx.freq is in scaled ppm: 1 ppm = 2^16 units  ->  1 ppb = 65.536 units */
    tx.modes = ADJ_FREQUENCY;
    tx.freq = (long)round(ppb * 65.536);

    if(clock_adjtime(clk, &tx) < 0) {
        /* error handling */
        return -1;
    }
    
    return 0;
}


int phc_step(clockid_t clk, int64_t delta_ns) {
    struct timex tx;
    memset(&tx, 0, sizeof(tx));

    tx.modes = ADJ_SETOFFSET | ADJ_NANO;
    int64_t sec = delta_ns / 1000000000;
    int64_t nsec = delta_ns % 1000000000;
    if(nsec < 0) {
        nsec += 1000000000;
        sec -= 1;
    }

    tx.time.tv_sec = sec;
    tx.time.tv_usec = nsec;

    if(clock_adjtime(clk, &tx) < 0) {
        /* error handling */
        return -1;
    }
    

    return 0;
}