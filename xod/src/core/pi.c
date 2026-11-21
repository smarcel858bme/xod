#include "pi.h"
#include "../util/macros.h"

void pi_init(pi* controler, double kp, double ki, double max_adj_ppb) {
    controler->ki = ki;
    controler->kp = kp;
    controler->integral = 0;
    controler->max_adj_ppb = MIN(max_adj_ppb, PI_OUT_LIMIT);
    return;
}



double pi_step(pi* controler, double offset) {
    double error = -offset;
    controler->integral += error * controler->ki;
    controler->integral = CLAMP(controler->integral, -PI_I_MAX, PI_I_MAX);
    double u = (controler->kp * error + controler->integral);
    u = CLAMP(u, -controler->max_adj_ppb, controler->max_adj_ppb);
    return u; 
}