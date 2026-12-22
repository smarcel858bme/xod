#ifndef FSM_H
#define FSM_H

#include "holdover.h"
#include "model.h"
#include "pi.h"
#include <stdint.h>
#include <stdbool.h>

typedef enum {
    ACQUIRE,
    LOCKED,
    HOLDOVER,
} fsm_state;

typedef enum {
    SAMPLE,
    TICK,
    FORCE_ON,
    FORCE_OFF
} fsm_event;

typedef struct {
    int set_freq;
    double freq_ppb;
    int step;
    int64_t step_ns;
} fsm_action;

typedef struct {
    int lock_samples;
    int64_t lock_ns;
    int lost_s;
    int step_ns_threshold;
    bool model_on;
    int unlock_ns;
} fsm_params;

typedef struct {
    fsm_state state;
    fsm_params params;
    bool forced;
    pi pi;
    exp_avg avg;
    model model;
    int good_samples;
    int since_sample_s;
    double m_out;
} fsm;

int fsm_init(fsm *f, fsm_params *p, double kp, double ki, double max_adj_ppb, double alpha, const model_coef *coef, double temp0);

fsm_action fsm_handle(fsm *f, fsm_event ev, double value);

#endif