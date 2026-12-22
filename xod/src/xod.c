#define _GNU_SOURCE
#include "io/modelfile.h"
#include "io/sensor.h"
#include <string.h>
#include <unistd.h>
#include "core/fsm.h"
#include "io/phc.h"
#include "io/signals.h"
#include "config.h"
#include "util/log.h"
#include "core/movavg.h"
#include "io/ptp_mgmt.h"
#include "io/timer.h"
#include <sys/epoll.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include "io/csvlog.h"
#include <time.h>
#include <sys/stat.h>
#include <stdlib.h>

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1e6 + ts.tv_nsec / 1e3;
}

static int apply_action(clockid_t clk, const fsm_action *a, double *cur_freq) {
    if(a->step) {
        if(phc_step(clk, a->step_ns) < 0) { return -1; }
    }
    if(a->set_freq) {
        if(phc_set_freq(clk, a->freq_ppb) < 0) { return -1; }
        *cur_freq = a->freq_ppb;
    }
    return 0;
}

static int ep_add(int ep, int fd) {
    struct epoll_event ev;
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN;
    ev.data.fd = fd;
    return epoll_ctl(ep, EPOLL_CTL_ADD, fd, &ev);
}


int main(int argc, char *argv[]) {
    
    double t_start = 0.0;
    uint64_t ticks = 0;
    double last_late_us = 0.0;

    double last_lat_us = 0.0;
    
    const char *csv_arg = NULL;
    int model_on = XOD_MODEL_ON;
    int opt;


    while ((opt = getopt(argc, argv, "o:m:")) != -1) {
    if (opt == 'o') csv_arg = optarg;
    else if (opt == 'm') model_on = atoi(optarg);
    else { fprintf(stderr, "usage: %s [-o csv] [-m 0|1]\n", argv[0]); return 2; }
    }


    int64_t last_off = 0;
    int n_samples = 0;
    double cur_freq = 0.0;
    static const char *state_name[] = { "ACQUIRE", "LOCKED", "HOLDOVER" };
    int sig_fd = -1, phc_fd = -1, sens_fd = -1, ret = 1, ep_fd = -1;
    model_coef coef;
    fsm_params p;
    fsm f;
    movavg tavg;
    sensor_temps t;
    double temp0 = 0.0;
    ptp_mgmt pm;
    int tim_fd = -1, pm_open = 0;
    double temp = 0.0;
    int sub_age_s = 0;
    FILE * csv = NULL;
    char csv_path[256];
    time_t now = time(NULL);
    struct tm tm;
    localtime_r(&now, &tm);
    char ts[32];
    strftime(ts, sizeof(ts), "%Y%m%d_%H%M%S", &tm);
    snprintf(csv_path, sizeof(csv_path), "%sxod_%s.csv", XOD_CSV_DIR, ts);
    if(csv_arg != NULL) {
        snprintf(csv_path, sizeof(csv_path), "%s", csv_arg);
    }
    sig_fd = signals_open();
    if (sig_fd < 0) {
        LOG_ERROR("signals_open() failed!");
        goto out;
    }
    if(modelfile_load(XOD_MODEL_PATH, &coef) < 0) {
        LOG_ERROR("failed to load model from: %s", XOD_MODEL_PATH);
        goto out;
    } else { LOG_INFO("Modelfile %s successfully loaded!", XOD_MODEL_PATH); }
    phc_fd = phc_open(XOD_IFNAME);
    if(phc_fd < 0) {
        LOG_ERROR("phc_open(%s) failed", XOD_IFNAME);
        goto out;
    } else { LOG_INFO("phc %s opened!", XOD_IFNAME);}
    clockid_t clk = phc_clockid(phc_fd);
    int max_adj = 0;
    if(phc_get_max_adj(phc_fd, &max_adj) < 0) {
        LOG_ERROR("phc_get_max_adj() failed!");
        goto out;
    } 
    sens_fd = sensor_open(XOD_SENSOR_DEV);
    if(sens_fd < 0) {
        LOG_ERROR("Failed to open sensor at: %s", XOD_SENSOR_DEV);
        goto out;
    }
    if(movavg_init(&tavg, XOD_TEMP_WINDOW) < 0) {
        LOG_ERROR("Failed to initialize movavg!");
        goto out;
    }
    if(sensor_read(sens_fd, &t) < 0) {
        LOG_ERROR("Failed to read from temperature sensor!");
        goto out;
    }
    temp0 = movavg_update(&tavg, t.osc);
    temp = temp0;
    memset(&p, 0, sizeof(p));
    p.lock_samples = XOD_LOCK_SAMPLES;
    p.lock_ns = XOD_LOCK_NS;
    p.unlock_ns = XOD_UNLOCK_NS;
    p.lost_s = XOD_LOST_S;
    p.model_on = model_on;
    p.step_ns_threshold = XOD_STEP_NS;
    if(fsm_init(&f, &p, XOD_KP, XOD_KI, max_adj, XOD_PI_ALPHA, &coef, temp0) < 0) {
        LOG_ERROR("Failed to initialize FSM!");
        goto out;
    } else { LOG_INFO("fsm ready: T0 %.2f C, model %.1f ppb", temp0, f.m_out); }
    if(ptp_mgmt_open(&pm, XOD_PTP4L_SOCK) == 0) {
        LOG_INFO("Opened ptp4l socket!");
        pm_open = 1;
        if(ptp_mgmt_subscribe(&pm, XOD_SUB_DURATION) == 0) {
            LOG_INFO("Subscribed to receive TIME_STATUS_NP messages from ptp4l for %d", XOD_SUB_DURATION);
        } else { LOG_ERROR("Failed to subscribe to ptp4l!"); goto out;}
    } else { LOG_ERROR("Failed to open %s", XOD_PTP4L_SOCK); goto out;}
    t_start = now_us();
    tim_fd = timer_open(XOD_TICK_S);
    if(tim_fd < 0) {
        LOG_ERROR("Failed to open timer!");
        goto out;
    } else { LOG_INFO("Sucessfully opened the timer fd!");}
    ep_fd = epoll_create1(EPOLL_CLOEXEC);
    if(ep_fd < 0) {
        LOG_ERROR("Failed to create epoll fd!");
        goto out;
    }
    if(ep_add(ep_fd, sig_fd) < 0) {
        LOG_ERROR("Failed to add sig_fd to epoll!");
        goto out;
    }
    if(ep_add(ep_fd, tim_fd) < 0) {
        LOG_ERROR("Failed to add tim_fd to epoll!");
        goto out;
    }
    if(ep_add(ep_fd, pm.fd) < 0) {
        LOG_ERROR("Failed to add pm.fd to epoll!");
        goto out;
    }
    mkdir(XOD_CSV_DIR, 0755);
    csv = csv_open(csv_path);
    if(csv == NULL) {
        LOG_ERROR("Failed to open %s logfile!", csv_path);
        goto out;
    }
    int running = 1;
    while(running) {
        struct epoll_event evs[4];
        int n = epoll_wait(ep_fd, evs, 4, -1);
        if (n < 0) {
            if (errno == EINTR) continue;
            LOG_ERROR("epoll_wait failed");
            goto out;
        }
        double t_wake = now_us();
        for(int i = 0; i < n; i++) {
            int fd = evs[i].data.fd;
            if(fd == sig_fd) {
                int sig = signals_read(sig_fd);
                if(sig == SIGINT || sig == SIGTERM) {
                    LOG_INFO("Exiting...");
                    running = 0;
                } else if(sig == SIGUSR1) {
                    fsm_action a = fsm_handle(&f, FORCE_ON, 0);
                    apply_action(clk, &a, &cur_freq);
                    if(f.state == HOLDOVER) { LOG_INFO("forced holdover ON, freq %.1f ppb", a.freq_ppb);} else { LOG_WARN("forced holdover refused: not LOCKED or average not ready"); }
                } else if(sig == SIGUSR2) {
                    fsm_action a = fsm_handle(&f, FORCE_OFF, 0);
                    apply_action(clk, &a, &cur_freq);
                    if(f.state == ACQUIRE) { LOG_INFO("forced holdover OFF, back to ACQUIRE"); } else { LOG_WARN("FORCE_OFF ignored: not in holdover"); }}
            } else if ( fd == tim_fd) {
                uint64_t exp;
                read(tim_fd, &exp, sizeof(exp));
                ticks += exp;
                last_late_us = t_wake - (t_start + ticks * XOD_TICK_S * 1e6);
                if(sensor_read(sens_fd,&t) == 0) {
                    temp = movavg_update(&tavg, t.osc);
                } else { LOG_WARN("Failed to read temperatures from oscillator!"); }
                fsm_action a = fsm_handle(&f, TICK, temp);
                if(apply_action(clk, &a, &cur_freq) < 0) {
                    LOG_ERROR("Failed to apply action to phc!");
                }
                struct timespec now_ts;
                clock_gettime(CLOCK_REALTIME, &now_ts);
                csv_rec r;
                r.t_unix        = now_ts.tv_sec + now_ts.tv_nsec * 1e-9;
                r.state         = state_name[f.state];
                r.forced        = f.forced;
                r.offset_ns     = last_off;
                r.n_samples     = n_samples;
                r.freq_ppb      = cur_freq;
                r.model_ppb     = f.m_out;
                r.pi_ppb        = cur_freq - (p.model_on ? f.m_out : 0.0);
                r.temp_osc      = temp;
                r.temp_heatsink = t.heatsink;
                r.temp_air      = t.air;
                r.latency_us   = last_lat_us;
                r.tick_late_us = last_late_us;
                r.temp_osc_raw = t.osc;
                csv_write(csv, &r);
                n_samples = 0;
                sub_age_s++;
                if(sub_age_s >= (XOD_SUB_DURATION / 2)) { 
                    if(ptp_mgmt_subscribe(&pm, XOD_SUB_DURATION) == 0) {
                        LOG_INFO("subscription to ptp4l renewed!");
                        sub_age_s = 0;
                } else { LOG_WARN("Failed to renew ptp4l subscription!"); }
            }
            } else if ( fd == pm.fd) {
                int64_t off;
                int r = ptp_mgmt_recv(&pm, &off);
                if (r == 1) {
                    last_off = off;
                    n_samples++;
                    fsm_action a = fsm_handle(&f, SAMPLE, (double)off);
                    LOG_DEBUG("state %d offset %lld ns freq %.1f ppb", f.state, (long long)off, a.freq_ppb);
                if(apply_action(clk, &a, &cur_freq) < 0) {
                    LOG_ERROR("Failed to apply action to phc!");
                    }
                last_lat_us = now_us() - t_wake;
                } else if (r < 0) {
                    LOG_WARN("failed to receive ptp_mgmt message!");
                }
            }
        }
    }
    ret = 0;
    out:
    csv_close(csv);
    if(ep_fd >= 0)   close(ep_fd);
    if(tim_fd >= 0)  close(tim_fd);
    if(pm_open)      ptp_mgmt_close(&pm);
    if(sens_fd >= 0) sensor_close(sens_fd);
    if(phc_fd >= 0)  phc_close(phc_fd);
    if(sig_fd >= 0)  close(sig_fd);
    return ret;
}