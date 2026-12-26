#!/usr/bin/env bash
# Apply the StealthChop + Sensorless Homing patch to Klipper's tmc5262.py
# Usage: sudo bash scripts/install.sh [/data/klipper]
set -euo pipefail

KLIPPER_DIR="${1:-/data/klipper}"
TARGET="$KLIPPER_DIR/klippy/extras/tmc5262.py"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -f "$TARGET" ]; then
    echo "ERROR: $TARGET not found. Pass your Klipper source dir as the first argument." >&2
    exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: python3 is required." >&2
    exit 1
fi

python3 - "$TARGET" <<'PY'
import sys, shutil, datetime

target = sys.argv[1]
with open(target, "r", encoding="utf-8") as f:
    src = f.read()

old1 = '''        tmc.TMCWaveTableHelper(config, self.mcu_tmc)
        self.fields.set_config_field(config, "offset_sin90", 0)
        self.fields.set_field("en_pwm_mode", 0)
        self.fields.set_field("tpwmthrs", 0)
        self.fields.set_field("tcoolthrs", 0)
        self.fields.set_field("thigh", 0)
        self.fields.registers["DO_CONF"] = 0
'''
new1 = '''        tmc.TMCWaveTableHelper(config, self.mcu_tmc)
        tmc.TMCStealthchopHelper(config, self.mcu_tmc)
        self.fields.set_config_field(config, "offset_sin90", 0)
        self.fields.set_field("tcoolthrs", 0)
        self.fields.set_field("thigh", 0)
        self.fields.registers["DO_CONF"] = 0
        # Sensorless homing: TMC5262 routes stall through DO_CONF.do0_stall
        # / do1_stall (datasheet pg 140), unlike GCONF.diag*_stall on older
        # chips. Prime do0_invpp / do1_invpp = 1 (chip-default active-low)
        # so the homing handler's stall-bit writes don't clear them.
        virtual_pin_helper = tmc.TMCVirtualPinHelper(config, self.mcu_tmc)
        if config.get("diag0_pin", None) is not None:
            virtual_pin_helper.diag_pin = config.get("diag0_pin")
            virtual_pin_helper.diag_pin_field = "do0_stall"
        elif config.get("diag1_pin", None) is not None:
            virtual_pin_helper.diag_pin = config.get("diag1_pin")
            virtual_pin_helper.diag_pin_field = "do1_stall"
        self.fields.set_field("do0_invpp", 1)
        self.fields.set_field("do1_invpp", 1)
'''

old2 = '''        set_config_field(config, "tbl", 2)
        set_config_field(config, "tpfd", 4)

        self.fields.registers["COOLCONF"] = 0
'''
new2 = '''        set_config_field(config, "tbl", 2)
        self.fields.registers["COOLCONF"] = 0
        set_config_field(config, "sgt", 0)
        set_config_field(config, "tpfd", 4)
'''

if "tmc.TMCStealthchopHelper(config, self.mcu_tmc)" in src:
    print("Patch already applied; nothing to do.")
    sys.exit(0)

if src.count(old1) != 1 or src.count(old2) != 1:
    print("ERROR: source anchors do not match. This patch targets upstream tmc5262.py (commit 2d9c7fe).", file=sys.stderr)
    sys.exit(1)

stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
backup = "%s.bak-%s" % (target, stamp)
shutil.copy2(target, backup)

out = src.replace(old1, new1, 1).replace(old2, new2, 1)
with open(target, "w", encoding="utf-8", newline="") as f:
    f.write(out)

print("Backup written to: %s" % backup)
print("Patch applied successfully.")
PY

echo
echo "Now run FIRMWARE_RESTART (or 'sudo systemctl restart klipper') and verify with DUMP_TMC."
