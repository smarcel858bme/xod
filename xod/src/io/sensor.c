#include "sensor.h"
#include "lin_temp.h"           /* ad_to_celsius() */

#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

int sensor_open(const char *dev)
{
    char buffer[512];           /* boot messages can be long */
    int fd = open(dev, O_RDWR | O_NOCTTY | O_SYNC);
    if (fd < 0) return -1;

    struct termios tty;
    if (tcgetattr(fd, &tty) != 0) {
        close(fd);
        return -1;
    }
    cfsetospeed(&tty, B115200);
    cfsetispeed(&tty, B115200);
    tty.c_cflag = (tty.c_cflag & ~CSIZE) | CS8;
    tty.c_iflag &= ~IGNBRK;
    tty.c_lflag = 0;
    tty.c_oflag = 0;
    tty.c_cc[VMIN]  = 0;
    tty.c_cc[VTIME] = 5;        /* 0.5 s read timeout */
    tty.c_iflag &= ~(IXON | IXOFF | IXANY);
    tty.c_cflag |= (CLOCAL | CREAD);
    tty.c_cflag &= ~HUPCL;      /* no hang-up (reset) on close */
    tcsetattr(fd, TCSANOW, &tty);

    /* wait 1.5 s: the ESP32 may reboot on open and print its boot message */
    usleep(1500000);

    /* 1st attempt: the boot message */
    int n = read(fd, buffer, sizeof(buffer) - 1);
    if (n > 0) {
        buffer[n] = '\0';
        if (strstr(buffer, "ESP32 NTC temp") != NULL) {
            tcflush(fd, TCIOFLUSH);
            return fd;
        }
    }

    /* 2nd attempt: ask with "id" (the board was not reset) */
    tcflush(fd, TCIOFLUSH);
    if (write(fd, "id\r\n", 4) != 4) {
        close(fd);
        return -1;
    }
    usleep(200000);             /* 200 ms for the answer */
    n = read(fd, buffer, sizeof(buffer) - 1);
    if (n > 0) {
        buffer[n] = '\0';
        if (strstr(buffer, "NTCTEMP") != NULL) {
            tcflush(fd, TCIOFLUSH);
            return fd;
        }
    }

    close(fd);                  /* not the thermometer */
    return -1;
}

int sensor_read(int fd, sensor_temps *t)
{
    char buffer[256];
    tcflush(fd, TCIFLUSH);      /* drop anything old */
    if (write(fd, "t\r\n", 3) != 3) return -1;

    usleep(50000);              /* about 50 ms for the answer */

    int n = read(fd, buffer, sizeof(buffer) - 1);
    if (n <= 0) return -1;
    buffer[n] = '\0';

    /* CSV: CH0_AVG(heatsink), CH1_AVG(osc), CH2_AVG(i225), SHT_TEMP(air), SHT_HUM
     * e.g. 354.38,303.00,494.19,29.98,29.24 */
    double ad_heatsink, ad_osc, ad_i225, air, hum;
    int parsed = sscanf(buffer, "%lf,%lf,%lf,%lf,%lf",
                        &ad_heatsink, &ad_osc, &ad_i225, &air, &hum);
    if (parsed < 4) return -1;

    t->osc      = ad_to_celsius(ad_osc);
    t->air      = air;
    t->heatsink = ad_to_celsius(ad_heatsink);
    return 0;
}

void sensor_close(int fd)
{
    close(fd);
}
