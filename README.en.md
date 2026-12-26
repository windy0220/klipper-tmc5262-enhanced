# Klipper TMC5262 StealthChop & Sensorless Homing Patch

English | [简体中文](README.md)

A minimal patch for upstream Klipper's `tmc5262.py` (merged in commit `2d9c7fe`) that adds **configurable StealthChop+ (quiet mode)** and **sensorless homing (`virtual_endstop`)**. Validated on a real Voron Trident 2 with FLY C8P and Leadshine CM08 motors.

---

## Why This Patch Exists

Klipper merged TMC5262 support in commit `2d9c7fe` (2026-10-19), but two features are missing:

1. **StealthChop is hard-disabled**: the constructor hardcodes `en_pwm_mode=0` and `tpwmthrs=0`, with no `stealthchop_threshold` option and no `TMCStealthchopHelper`. Adding `stealthchop_threshold` to `printer.cfg` results in `Option 'stealthchop_threshold' is not valid in section 'tmc5262 ...'`.
2. **Sensorless homing is not wired up**: there is no `TMCVirtualPinHelper`, so `endstop_pin: tmc5262_stepper_x:virtual_endstop` fails at startup. On TMC5262 the stall routing lives in `DO_CONF.do0_stall / do1_stall` (instead of `GCONF.diag*_stall` on older chips), there is no `driver_SGT` config field, and the `COOLCONF` register reset overwrites `sgt`.

This patch fixes both with the smallest possible change — no other Klipper files are modified and no new G-code commands are introduced.

## Features

- ✅ `stealthchop_threshold` (mm/s): quiet operation at low speed, automatic switch back to SpreadCycle above the threshold
- ✅ `diag0_pin` / `diag1_pin` + `endstop_pin: tmc5262_<stepper>:virtual_endstop`: sensorless homing
- ✅ `driver_SGT` (-64 ~ +63): StallGuard2 sensitivity, written correctly to `COOLCONF.sgt` at startup
- ✅ Preserves chip-default active-low DIAG polarity (`do0_invpp=1` / `do1_invpp=1`)

## What the Patch Changes

Only two hunks against upstream `2d9c7fe` (41 lines of diff; see [`patches/tmc5262-stealth-sensorless.patch`](patches/tmc5262-stealth-sensorless.patch)):

1. Replace hardcoded `en_pwm_mode=0` / `tpwmthrs=0` with `tmc.TMCStealthchopHelper(config, self.mcu_tmc)`. Register `TMCVirtualPinHelper` and map `diag1_pin` (or `diag0_pin`) to `do1_stall` (or `do0_stall`), priming `do0_invpp=1` and `do1_invpp=1`.
2. Move `self.fields.registers["COOLCONF"] = 0` before the `set_config_field` calls and add `set_config_field(config, "sgt", 0)` so `driver_SGT` is no longer overwritten.

Implementation reference: [Kalico `tmc5262-impl`](https://github.com/KalicoCrew/kalico/tree/tmc5262-impl).

## Compatibility

- Target: Klipper builds that include `klippy/extras/tmc5262.py` (commit `2d9c7fe` or later, before native stealth/sensorless support lands)
- Requires: `klippy/extras/tmc.py` containing `TMCStealthchopHelper` and `TMCVirtualPinHelper` (standard Klipper components)
- Verified on: FLY C8P (flyOS), TMC5262 on SPI `spi1a`, `rref=12000`, 24V
- ⚠️ Updating Klipper or applying a flyOS OTA can overwrite `tmc5262.py` and **silently disable StealthChop** (no error, just no quiet mode). Re-check/re-apply the patch after any update.

## Installation

### Option A: Installer script (recommended, with automatic backup)

On the Klipper host:

```bash
git clone <REPO_URL>
cd klipper-tmc5262-enhanced
sudo bash scripts/install.sh /data/klipper
```

The script verifies anchor lines, backs up the original as `tmc5262.py.bak-<timestamp>`, and applies exact replacements. It exits safely if the patch is already applied. Then run `FIRMWARE_RESTART`.

### Option B: Copy the complete patched file

```bash
sudo cp /data/klipper/klippy/extras/tmc5262.py /data/klipper/klippy/extras/tmc5262.py.bak
sudo cp tmc5262.py /data/klipper/klippy/extras/tmc5262.py
sudo systemctl restart klipper
```

### Option C: Apply the unified diff from the Klipper source root

```bash
cd /data/klipper
patch -p1 < /path/to/patches/tmc5262-stealth-sensorless.patch
sudo systemctl restart klipper
```

## Configuration

A complete snippet is in [`examples/printer.cfg.snippet`](examples/printer.cfg.snippet). Core settings:

```ini
[tmc5262 stepper_x]
cs_pin: PC9
spi_bus: spi1a
rref: 12000
interpolate: False
run_current: 1.2
stealthchop_threshold: 60
diag1_pin: ^!PD9      # FLY C8P: X(DRIVER0) DIAG -> PD9
driver_SGT: 1

[tmc5262 stepper_y]
cs_pin: PC10
spi_bus: spi1a
rref: 12000
interpolate: False
run_current: 1.2
stealthchop_threshold: 60
diag1_pin: ^!PD8      # FLY C8P: Y(DRIVER1) DIAG -> PD8
driver_SGT: 1

[stepper_x]
endstop_pin: tmc5262_stepper_x:virtual_endstop
homing_speed: 50
homing_retract_dist: 0
```

**Important**: sensorless homing requires reduced current. In `[homing_override]`, lower both XY axes to `0.6A` before homing, restore `run_current` immediately afterwards, back off 5 mm away from the mechanical endstop, and wait 1–2 seconds between X and Y to let the stall flags clear. `homing_retract_dist` must be `0` (a second homing move does not help StallGuard homing and interferes with tuning).

Runtime tuning (no restart needed):

```gcode
SET_TMC_FIELD STEPPER=stepper_x FIELD=sgt VALUE=1
SET_TMC_CURRENT STEPPER=stepper_x CURRENT=0.6
SET_GCODE_VARIABLE MACRO=TMC_HOME_CFG VARIABLE=home_current VALUE=0.6
DUMP_TMC STEPPER=stepper_x
```

## Real-World Test Results

Platform: Voron Trident 2 / FLY C8P / 2x TMC5262 (SPI) / Leadshine CM08 (2.5A peak) / VM≈24.094V / 32 microsteps.

| Test | Result |
|---|---|
| Noise reduction | 54 dB vs 60 dB (~6 dB quieter) |
| Threshold 80 @ 1.0A | Full 50→500 mm/s sweep passed, no `s2vs`, no shutdown |
| Threshold 200 / 9999 @ 1.0A | `s2vsb=1(ShortToSupply_B!)` at high speed in StealthChop; reproducible at F=6600 (110 mm/s) |
| 1.2A + threshold 9999 | StealthChop stable up to F=18000 (300 mm/s) |
| Die temperature (ADC) | ~60.5℃ at 1.0A continuous; ~80℃ on Y at 1.2A (165℃ thermal shutdown) |
| Sensorless homing | 0.6A homing current + `driver_SGT=1` + `homing_speed=50`: clean homing, no hard impact |

## Known Limitations

1. **StallGuard+ is not wired into Klipper homing**: the generic `TMCVirtualPinHelper.handle_homing_move_begin()` forces `en_pwm_mode=0` (SpreadCycle) at homing start, so only StallGuard2 (`COOLCONF.sgt`) is available. The TMC5262 datasheet (p.71) notes that StallGuard2 becomes unstable at very low speed (<1 RPS) and recommends StallGuard+ (`SGP_CONF.sgp_thrs`) under StealthChop+ for a wider operating range. In practice the usable `driver_SGT` window is very narrow (only `SGT=1` worked here; `-1` triggers immediately).
2. **Do not compare numbers with TMC2209**: TMC2209 uses `driver_SGTHRS` (0–255, StallGuard4, higher = more sensitive, typically 60–80); TMC5262 uses `driver_SGT` (-64 to +63, StallGuard2, lower = more sensitive).
3. **s2vs false triggers at 1.0A in high-speed StealthChop**: a driver-side detection issue with the StealthChop+ PWM waveform; use `run_current >= 1.2A` or keep `stealthchop_threshold` at 60–80.
4. **`otpw` pre-warning is disabled by default**: `OTW_OV_VTH.overtempprewarning_vth = 0x1ff` (~267.9℃), above the 165℃ hard shutdown, so only hard shutdown is effective.
5. This is a community/beta patch, not an official Klipper release. Review the diff and keep a backup before applying.

## License

MIT — see [LICENSE](LICENSE).

## Credits

- [Klipper](https://github.com/Klipper3d/klipper) upstream and the authors of commit `2d9c7fe`
- [Kalico `tmc5262-impl`](https://github.com/KalicoCrew/kalico/tree/tmc5262-impl) for the `DO_CONF` stall routing approach
- Analog Devices / Trinamic TMC5262 datasheet
