#include "fsm.h"
#include "holdover.h"
#include "model.h"
#include "pi.h"
#include <math.h>
#include <string.h>


int fsm_init(fsm *f, fsm_params *p, double kp, double ki, double max_adj_ppb, double alpha, const model_coef *coef, double temp0) {
    memset(f, 0, sizeof(*f));
    f->params = *p;
    f->state = ACQUIRE;
    pi_init(&f->pi, kp, ki, max_adj_ppb);
    avg_init(&f->avg, alpha);
    if(model_init(&f->model, coef, temp0) < 0) {
        /* error handling */
        return -1;
    }
    f->m_out = model_step(&f->model, temp0);
    return 0;
}


fsm_action fsm_handle(fsm *f, fsm_event ev, double offset) {
    fsm_action a = {0};
    switch(ev) {
        case TICK:
            f->m_out = model_step(&f->model, offset);
            f->since_sample_s++;
            if(f->state == LOCKED) {
                if(f->since_sample_s >= f->params.lost_s) {
                    f->state = HOLDOVER;
                }
            }
            if(f->state == HOLDOVER) {
                a.set_freq = 1;
                a.freq_ppb = f->avg.avg + (f->params.model_on ? f->m_out : 0.0);
            }
            break;
        case SAMPLE:
            f->since_sample_s = 0;
            if(f->state == ACQUIRE) {
                if(fabs(offset) > f->params.step_ns_threshold) {
                    a.step = 1;
                    a.step_ns = -offset;
                    f->good_samples = 0;
                } else {
                    a.set_freq = true;
                    a.freq_ppb = pi_step(&f->pi, offset) + ((f->params.model_on) ? f->m_out : 0);
                    if(fabs(offset) < f->params.lock_ns) { f->good_samples++;} 
                    else { f->good_samples = 0; }
                }
                if(f->good_samples >= f->params.lock_samples) { f->state = LOCKED;}
            } else if(f->state == LOCKED) {
                double pi_out = pi_step(&f->pi, offset);
                a.set_freq = true;
                a.freq_ppb = pi_out + ((f->params.model_on) ? f->m_out : 0);
                avg_update(&f->avg, pi_out);
            } else if(f->state == HOLDOVER) {
                if(!f->forced) {
                f->good_samples = 0;
                f->state = ACQUIRE;
                }
            }
            break;
        case FORCE_ON:
            if((f->state == LOCKED) && (avg_ready(&f->avg))) { 
                f->state = HOLDOVER;
                f->forced = true;
                a.set_freq = 1;
                a.freq_ppb = f->avg.avg + (f->params.model_on ? f->m_out : 0.0);
            }
            break;
        case FORCE_OFF:
            if(f->state == HOLDOVER) {
                f->forced = false;
                f->state = ACQUIRE;
                f->good_samples = 0;
            }
            break;
        default: 
        /* error handling */
        break;
        }
    return a;
}