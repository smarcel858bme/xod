# XOD – Crystal Oscillator Daemon

XOD disciplines the PTP Hardware Clock (PHC) of a network card alongside linuxptp, and keeps its frequency during holdover with a temperature model of the crystal oscillator (software-defined TCXO). It was developed for the BSc thesis *LinuxPTP-compatible oscillator daemon service development* (BME, 2026).

## Layout

All code is in the `xod/` folder.

| Path | Contents |
|---|---|
| `src/` | `xod.c`, `config.h`; `core/` (state machine, PI, holdover average, model, moving average); `io/` (PHC, ptp4l socket, thermometer, model file, timer, signals, CSV log); `util/` |
| `models/` | model files `hw_2026_10_01` (default) and `hw_2026_12_08` |
| `scripts/` | measurement scripts `fan_campaign.sh`, `ident_run.sh` |


## Build and run

```sh
cd xod
make                                     # -> build/xod
sudo ptp4l -m -q -i <interface> --clock_servo nullf
sudo ./build/xod -o out.csv -m 1         # -m 0: model off (frozen holdover)
```

The interface, the devices and the gains are set in `src/config.h`. Use `SIGUSR1` to start forced holdover, `SIGUSR2` to stop it, and `SIGINT` or `SIGTERM` to exit.

## Licence

MIT, see `LICENSE`. XOD contains no code from linuxptp.
