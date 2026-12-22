/* (C) Marcell Slyuch, 2026 */
#include "pi.h"
#include "../util/macros.h"

void pi_init(pi* controler, double kp, double ki, double max_adj_ppb) {
    controler->ki = ki;
    controler->kp = kp;
    controler->integral = 0;
    // never ask more than the PHC can do, nor more than our own limit
    controler->max_adj_ppb = MIN(max_adj_ppb, PI_OUT_LIMIT);
    return;
}



double pi_step(pi* controler, double offset) {
    // calculate the error (a positive offset means the PHC is ahead)
    double error = -offset;
    // update the integrator; the clamp is the anti-windup: a long transient
    // (e.g. a large initial offset) cannot build up a huge integral that
    // would overshoot later and delay the lock
    controler->integral += error * controler->ki;
    controler->integral = CLAMP(controler->integral, -PI_I_MAX, PI_I_MAX);
    // calculate the output and limit it to the range of the PHC
    double u = (controler->kp * error + controler->integral);
    u = CLAMP(u, -controler->max_adj_ppb, controler->max_adj_ppb);
    return u; 
}