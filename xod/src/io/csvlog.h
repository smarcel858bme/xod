#ifndef XOD_CSVLOG_H
#define XOD_CSVLOG_H
#include <stdint.h>
#include <stdio.h>


typedef struct {
    double t_unix;
    const char *state;
    int forced;
    int64_t offset_ns;
    int n_samples;
    double freq_ppb, pi_ppb, model_ppb;
    double temp_osc, temp_heatsink, temp_air;
    double latency_us, tick_late_us, temp_osc_raw;
} csv_rec;

FILE *csv_open(const char *path);
void  csv_write(FILE *fp, const csv_rec *r);
void  csv_close(FILE *fp);

#endif /* XOD_CSVLOG_H */