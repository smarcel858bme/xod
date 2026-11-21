#ifndef MODEL_H
#define MODEL_H
#define MODEL_MAX 64

typedef struct {
    double b[MODEL_MAX]; int nb;
    double f[MODEL_MAX]; int nf;
    double poly[MODEL_MAX]; int np;
    char name[64];
} model_coef;

typedef struct {
    double u[MODEL_MAX];
    double x[MODEL_MAX];
} model_state;

typedef struct {
    model_coef c;
    model_state s;
} model;

int model_init(model *m, const model_coef *coef, double u0);
double model_step(model *m, double u);
int model_check(const model_coef *c);

#endif