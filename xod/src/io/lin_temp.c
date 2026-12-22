#include "lin_temp.h"
#include <math.h>

// constants
#define rDiv 6190.0
#define ntcR 10000.0
#define ntcB 3980.0
#define tRefInk 298.15
#define ADmax 1023

double ad_to_celsius(double raw_temp) {

    double rNTC = rDiv * (raw_temp/(ADmax - raw_temp));
    double tKelvin = 1 / ((1/tRefInk) + (1/ntcB)*log(rNTC/ntcR));

    return (tKelvin - 273.15);
}