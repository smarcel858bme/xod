#include "csvlog.h"
#include <stdio.h>


FILE * csv_open(const char *path) {
    FILE * fp = fopen(path, "w");
    if(fp == NULL) { return NULL; }
    fprintf(fp, "time_unix_s,state,forced,offset_ns,n_samples,freq_ppb,pi_ppb,model_ppb,temp_osc_c,temp_heatsink_c,temp_air_c,temp_ice_c,latency_us,tick_late_us,temp_osc_raw_c\n");
    fflush(fp);
    return fp;
}

void  csv_write(FILE *fp, const csv_rec *r) {
    if(fp == NULL) {
        return;
    }
    fprintf(fp, "%.3f,%s,%d,%lld,%d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,,%.1f,%.1f,%.3f\n",
            r->t_unix, r->state, r->forced, (long long)r->offset_ns, r->n_samples,
            r->freq_ppb, r->pi_ppb, r->model_ppb,
            r->temp_osc, r->temp_heatsink, r->temp_air,
            r->latency_us, r->tick_late_us, r->temp_osc_raw);
    fflush(fp);
}


void  csv_close(FILE *fp) {
    if(fp != NULL) {
        fclose(fp);
    }
}
