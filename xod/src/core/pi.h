/**
 ******************************************************************************
 * @file    pi.h
 * @copyright Marcell Slyuch, 2026
 * @brief   This module implements the PI controller that steers the frequency
 *  of the PHC (Section 5.3). With Ts = 1 s, an offset of 1 ns corresponds to
 *  1 ppb, so the gains are dimensionless.
 ******************************************************************************
 */
#ifndef XOD_PI_H
#define XOD_PI_H

/**
 * @brief State and parameters of the PI controller.
 */
#include "../config.h"

typedef struct {
    double ki;          ///< integrating factor
    double kp;          ///< proportional factor
    double integral;    ///< value stored in the integrator (already multiplied by ki) [ppb]
    double max_adj_ppb; ///< output limit: min(max_adj of the PHC, PI_OUT_LIMIT) [ppb]
} pi;

/**
 * Initialize the PI controller: set the gains and the output limit, and clear
 * the integrator.
 *
 * @param controler pointer to the controller
 * @param kp proportional factor
 * @param ki integrating factor
 * @param max_adj_ppb maximum frequency adjustment of the PHC in ppb
 */
void pi_init(pi* controler, double kp, double ki, double max_adj_ppb);

/**
 * Run the PI controller.
 *
 * @param controler pointer to the controller
 * @param error offset reported by ptp4l in nanoseconds
 * @return frequency correction in ppb
 */
double pi_step(pi* controler, double error);

#endif /* XOD_PI_H_ */