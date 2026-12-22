#ifndef XOD_CONFIG_H
#define XOD_CONFIG_H

/* limits in ppb! */
#define PI_I_MAX 50000
#define PI_OUT_LIMIT 100000

#define XOD_IFNAME "enp1s0f0np0"
#define XOD_PTP4L_SOCK "/var/run/ptp4l"
#define XOD_SENSOR_DEV "/dev/ttyUSB0"
#define XOD_MODEL_PATH "models/hw_2026_10_01.model"
#define XOD_CSV_DIR "results/"


#define XOD_MODEL_ON 1
#define XOD_KI 0.3
#define XOD_KP 0.7
#define XOD_PI_ALPHA (2.0/101.0)
#define XOD_TEMP_WINDOW 20


#define XOD_LOCK_SAMPLES 3
#define XOD_LOCK_NS 50
#define XOD_UNLOCK_NS 1000
#define XOD_LOST_S 3
#define XOD_STEP_NS 20000

#define XOD_SUB_DURATION 60
#define XOD_TICK_S 1

#define XOD_LOG_LEVEL LOG_LEVEL_INFO

#endif /* XOD_CONFIG_H */