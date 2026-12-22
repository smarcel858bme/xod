/**
 ******************************************************************************
 * @file    holdover.h
 * @copyright Marcell Slyuch, 2026
 * @brief   This module computes the exponential average of the PI output,
 *  the base frequency of holdover (Section 5.3):
 *  f(k) = f(k-1) + alpha * (uPI(k) - f(k-1)). The average is updated only in
 *  LOCKED, so it contains the constant error of the temperature model.
 ******************************************************************************
 */
#ifndef XOD_HOLDOVER_H
#define XOD_HOLDOVER_H

/**
 * @brief Exponential average of the PI output.
 */
typedef struct {
    double avg;     ///< current value of the average [ppb]
    double alpha;   ///< smoothing factor (2/101)
    int n;          ///< number of samples averaged so far
} exp_avg;

/**
 * Initialize the average: set alpha and clear the average.
 *
 * @param avg pointer to the average
 * @param alpha smoothing factor
 */
void avg_init(exp_avg* avg, double alpha);
/**
 * Add one PI output to the average. The first sample initializes the average.
 *
 * @param avg pointer to the average
 * @param pi_output output of the PI controller in ppb
 */
void avg_update(exp_avg* avg, double pi_output);
/**
 * Is the average ready for holdover? It is ready after 1/alpha (= 50) samples.
 *
 * @param avg pointer to the average
 * @return 1 if ready, 0 if not
 */
int avg_ready(const exp_avg *avg);

#endif /* XOD_HOLDOVER_H_ */