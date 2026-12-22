/* (C) Marcell Slyuch, 2026 */
#include "model.h"
#include <math.h>

int model_init(model *m, const model_coef *coef, double u0) {
    m->c = *coef;
    // steady state of the linear block for a constant input u0:
    // x_ss = u0 * B(1) / F(1), where B(1) and F(1) are the coefficient sums
    double b_sum = 0, f_sum = 0;
    for(int i = 0; i < m->c.nb; i++) { b_sum += m->c.b[i]; }
    for(int i = 0; i < m->c.nf; i++) { f_sum += m->c.f[i]; }
    if(fabs(f_sum) < 1e-12) { 
        // pole at z = 1: there is no finite steady state    
        return -1;
    } else {
        double x_ss = (u0 * ((b_sum) / (f_sum)));
        // fill the whole history, as if u0 had been applied forever
        for(int i = 0; i < MODEL_MAX; i++) {
        m->s.u[i] = u0;
        m->s.x[i] = x_ss;
    }
    return 0;
    }
}

double model_step(model *m, double u) {
    // shift the input history: u[i] = u(k-i)    
    for(int i = ((m->c.nb) - 1); i >= 1; i--) {
        m->s.u[i] = m->s.u[i - 1]; 
    }
    m->s.u[0] = u;
    // linear block: difference equation of B(q)/F(q), with f[0] = 1
    double x_new = 0;
    for(int i = 0; i < (m->c.nb); i++) { x_new += m->c.b[i] * m->s.u[i]; }
    for(int i = 1; i < (m->c.nf); i++) { x_new -= m->c.f[i] * m->s.x[i]; }
    // shift the output history; x[1] = x(k) is x(k-1) in the next step
    for(int j = (m->c.nf - 1); j > 1; j--) {
        m->s.x[j] = m->s.x[j - 1];
    }
    m->s.x[1] = x_new;
    // output polynomial with Horner's method
    double y = m->c.poly[m->c.np-1];
    for(int i = (m->c.np - 2); i >= 0; i--) { y = y * x_new + m->c.poly[i]; }

    return y;
}

int model_check(const model_coef *c) {
    // the difference equation assumes a monic denominator    
    if((c->nb > 0) && (c->nf > 0) && (c->np > 0)) {
        if(fabs(c->f[0] - 1.0) < 1e-12) { return 0;}
    }
    /* error handling */
    return -1;

}