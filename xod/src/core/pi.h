#ifndef PI_H
#define PI_H
/* limits in ppb! */
#define PI_I_MAX 50000
#define PI_OUT_MAX 120000
#define PI_OUT_LIMIT 100000

typedef struct {
    double ki;
    double kp;
    double integral;
    double max_adj_ppb;
} pi;

void pi_init(pi* controler, double kp, double ki, double max_adj_ppb);
double pi_step(pi* controler, double error);

#endif