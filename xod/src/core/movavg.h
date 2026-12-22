/**
 ******************************************************************************
 * @file    movavg.h
 * @copyright Marcell Slyuch, 2026
 * @brief   This module implements a moving average over the last n samples,
 *  used to smooth the oscillator temperature before it enters the model
 *  (20 samples). It comes from smooth_osc_temp() of my project laboratory
 *  work, with the state in a struct instead of static variables, so it is
 *  testable and the window is a parameter.
 ******************************************************************************
 */
#ifndef XOD_MOVAVG_H
#define XOD_MOVAVG_H

#define MOVAVG_MAX 64 ///< maximum window length

/**
 * @brief State of the moving average.
 */
typedef struct {
    double buf[MOVAVG_MAX]; ///< ring buffer of the samples
    int    n;               ///< window length
    int    idx;             ///< where the next sample goes
    int    count;           ///< samples so far, at most n
} movavg;

/**
 * Initialize the moving average.
 *
 * @param a pointer to the moving average
 * @param n window length, 1..MOVAVG_MAX
 * @return 0 on success, -1 if n is out of range
 */
int    movavg_init(movavg *a, int n);

/**
 * Add a sample. Until n samples have arrived, the samples received so far
 * are averaged.
 *
 * @param a pointer to the moving average
 * @param x new sample
 * @return average of the last (at most n) samples
 */
double movavg_update(movavg *a, double x);

#endif /* MOVAVG_H */
