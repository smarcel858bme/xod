#ifndef PHC_H
#define PHC_H
// needed for clockid_t - clock_ajdtime()!!
#include <time.h>
#include <stdint.h>

clockid_t phc_clockid(int fd);
int phc_open(const char *ifname);
int phc_get_max_adj(int fd, int *max_ppb);
void phc_close(int fd);
int phc_set_freq(clockid_t clk, double ppb);
int phc_step(clockid_t clk, int64_t delta_ns);

#endif