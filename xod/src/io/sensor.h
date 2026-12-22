#ifndef SENSOR_H
#define SENSOR_H

typedef struct {
    double osc;         /* oscillator NTC [C], raw (not smoothed) */
    double air;         /* SHT air sensor [C] */
    double heatsink;    /* heatsink NTC [C] */
} sensor_temps;

/* open and configure the port, check that it is the NTC thermometer;
 * returns the fd or -1 */
int  sensor_open(const char *dev);

/* one reading ("t" command): 0 = ok, -1 = no / bad answer */
int  sensor_read(int fd, sensor_temps *t);

void sensor_close(int fd);

#endif
