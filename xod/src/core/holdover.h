#ifndef HOLDOVER_H
#define HOLDOVER_H

typedef struct {
    double avg;
    double alpha;
    int n;
} exp_avg;

void avg_init(exp_avg* avg, double alpha);
void avg_update(exp_avg* avg, double pi_output);
int avg_ready(const exp_avg *avg);

#endif