/* (C) Marcell Slyuch, 2026 */
#include "movavg.h"

int movavg_init(movavg *a, int n)
{
    if (n < 1 || n > MOVAVG_MAX) return -1;
    a->n = n;
    a->idx = 0;
    a->count = 0;
    for (int i = 0; i < MOVAVG_MAX; i++) a->buf[i] = 0.0;
    return 0;
}

double movavg_update(movavg *a, double x)
{
    // overwrite the oldest sample
    a->buf[a->idx] = x;
    a->idx = (a->idx + 1) % a->n;
    if (a->count < a->n) a->count++;
    // average the valid samples (the first count slots)
    double sum = 0.0;
    for (int i = 0; i < a->count; i++) sum += a->buf[i];
    return sum / (double)a->count;
}
