/**
 ******************************************************************************
 * @file    model.h
 * @copyright Marcell Slyuch, 2026
 * @brief   This module implements the discrete-time Wiener model of the
 *  oscillator (Sections 4.3 and 5.5), with Ts = 1 s:
 *  x(k) = sum_i b_i u(k-i) - sum_{j>=1} f_j x(k-j),  y(k) = sum_i p_i x(k)^i,
 *  where u is the smoothed oscillator temperature [C] and y is the predicted
 *  frequency correction [ppb], used as m by the state machine.
 ******************************************************************************
 */
#ifndef XOD_MODEL_H
#define XOD_MODEL_H

#define MODEL_MAX 64 ///< maximum number of coefficients in a list

/**
 * @brief Coefficients of the model, as read from the model file.
 */
typedef struct {
    double b[MODEL_MAX];    ///< numerator B(q); b[0] belongs to u(k)
    int nb;                 ///< number of b coefficients
    double f[MODEL_MAX];    ///< denominator F(q); f[0] must be 1
    int nf;                 ///< number of f coefficients
    double poly[MODEL_MAX]; ///< output polynomial, lowest order first
    int np;                 ///< number of polynomial coefficients
    char name[64];          ///< model name from the file
} model_coef;

/**
 * @brief Past inputs and outputs of the linear block.
 */
typedef struct {
    double u[MODEL_MAX];    ///< u[i] = u(k-i)
    double x[MODEL_MAX];    ///< x[j] = x(k-j), j >= 1 (x[0] is not used)
} model_state;

/**
 * @brief Model: coefficients and state.
 */
typedef struct {
    model_coef c;           ///< coefficients
    model_state s;          ///< state of the linear block
} model;

/**
 * Initialize the model in steady state at the input u0, so the output does
 * not show a start-up transient.
 *
 * @param m pointer to the model
 * @param coef coefficients (copied into the model)
 * @param u0 initial input (temperature) in C
 * @return 0 on success, -1 if the DC gain is undefined (sum of f is 0)
 */
int model_init(model *m, const model_coef *coef, double u0);
/**
 * Step the model by one sample.
 *
 * @param m pointer to the model
 * @param u new input (temperature) in C
 * @return model output (frequency correction) in ppb
 */
double model_step(model *m, double u);
/**
 * Check the coefficients after loading: all lists non-empty and f[0] = 1.
 *
 * @param c coefficients
 * @return 0 if valid, -1 if not
 */
int model_check(const model_coef *c);

#endif /* XOD_MODEL_H_ */