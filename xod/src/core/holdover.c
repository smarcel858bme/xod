#include "holdover.h"

void avg_init(exp_avg* avg, double alpha) {
    avg->alpha = alpha;
    avg->avg = 0;
    avg->n = 0;
}

void avg_update(exp_avg* avg, double pi_output) {
    if(avg->n == 0) {
        avg->avg = pi_output;
    } else {
    avg->avg += avg->alpha * (pi_output - avg->avg);
    }
    avg->n++;
}

int avg_ready(const exp_avg *avg) {
    return avg->n >= (int)(1.0 / avg->alpha);
}