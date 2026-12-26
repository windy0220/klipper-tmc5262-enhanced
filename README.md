# Klipper TMC5262 静音与无感归位增强补丁

[English](README.en.md) | 简体中文

为 Klipper 上游 `tmc5262.py`（合入提交 `2d9c7fe`）补齐两项能力：**可配置静音（StealthChop+）** 与 **无感归位（Sensorless Homing / `virtual_endstop`）**。补丁已在 Voron Trident 2 + FLY C8P + 雷赛 CM08 上完成实机验证。

---

## 为什么需要这个补丁

Klipper 主线在 2026-10-19 通过 commit `2d9c7fe` 合入了 TMC5262 驱动，但存在两个功能缺口：

1. **静音被硬编码关闭**：构造函数中写死了 `en_pwm_mode=0`、`tpwmthrs=0`，既没有 `stealthchop_threshold` 配置项，也没有调用 `TMCStealthchopHelper`。直接添加该配置项会报 `Option 'stealthchop_threshold' is not valid in section 'tmc5262 ...'`。
2. **无感归位未实现**：没有 `TMCVirtualPinHelper`，配置 `endstop_pin: tmc5262_stepper_x:virtual_endstop` 会启动失败。另外 TMC5262 的 stall 信号路由位于 `DO_CONF.do0_stall / do1_stall`（与旧芯片的 `GCONF.diag*_stall` 不同），且缺少 `driver_SGT` 配置入口；原代码中 `COOLCONF` 的清零还会覆盖 `sgt` 值。

本补丁以最小改动解决上述问题，不改 Klipper 其他文件、不引入新的 G-code 命令。

## 功能

- ✅ `stealthchop_threshold`（mm/s）：低速静音、超过阈值自动切回 SpreadCycle
- ✅ `diag0_pin` / `diag1_pin` + `endstop_pin: tmc5262_<stepper>:virtual_endstop`：无感归位
- ✅ `driver_SGT`（-64 ~ +63）：StallGuard2 灵敏度配置，启动时正确写入 `COOLCONF.sgt`
- ✅ 保留芯片默认 active-low DIAG 极性（`do0_invpp=1` / `do1_invpp=1`）

## 补丁内容

相对上游 `2d9c7fe` 仅两处 hunk，共 41 行 diff（见 [`patches/tmc5262-stealth-sensorless.patch`](patches/tmc5262-stealth-sensorless.patch)）：

1. 用 `tmc.TMCStealthchopHelper(config, self.mcu_tmc)` 替换硬编码的 `en_pwm_mode=0` / `tpwmthrs=0`；注册 `TMCVirtualPinHelper`，按 `diag1_pin`（或 `diag0_pin`）把 stall 路由设为 `do1_stall`（或 `do0_stall`），并预置 `do0_invpp=1`、`do1_invpp=1`。
2. 把 `self.fields.registers["COOLCONF"] = 0` 移到 `set_config_field` 之前，并新增 `set_config_field(config, "sgt", 0)`，使 `driver_SGT` 不再被清零覆盖。

参考实现：[Kalico `tmc5262-impl`](https://github.com/KalicoCrew/kalico/tree/tmc5262-impl)。

## 兼容性

- 目标：Klipper 主线上包含 `klippy/extras/tmc5262.py`（commit `2d9c7fe` 及之后、尚未原生支持静音/无感归位的版本）
- 依赖：`klippy/extras/tmc.py` 需包含 `TMCStealthchopHelper` 与 `TMCVirtualPinHelper`（Klipper 标准组件）
- 已知适用环境：FLY C8P（flyOS），TMC5262 SPI `spi1a`，`rref=12000`，24V
- ⚠️ 升级 Klipper 或 flyOS OTA 后 `tmc5262.py` 可能被覆盖，静音会**静默失效**（不报错、只是不静音）。升级后请重新检查/打补丁。

## 安装

### 方式 A：一键脚本（推荐，自动备份）

在 Klipper 主机上执行：

```bash
git clone <本仓库地址>
cd klipper-tmc5262-enhanced
sudo bash scripts/install.sh /data/klipper
```

脚本会校验锚点、备份原文件为 `tmc5262.py.bak-<时间戳>`，然后应用精确替换；已打过补丁时会安全退出。完成后执行 `FIRMWARE_RESTART`。

### 方式 B：直接复制完整文件

```bash
sudo cp /data/klipper/klippy/extras/tmc5262.py /data/klipper/klippy/extras/tmc5262.py.bak
sudo cp tmc5262.py /data/klipper/klippy/extras/tmc5262.py
sudo systemctl restart klipper
```

### 方式 C：在 Klipper 源码根目录打 patch

```bash
cd /data/klipper
patch -p1 < /path/to/patches/tmc5262-stealth-sensorless.patch
sudo systemctl restart klipper
```

## 配置示例

完整片段见 [`examples/printer.cfg.snippet`](examples/printer.cfg.snippet)。核心部分：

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

**重要**：无感归位必须配降流。推荐在 `[homing_override]` 中归位前降到 `0.6A`、归位后立即恢复 `run_current`，归位后向远离机械端方向退让 5mm，并在 X/Y 轴之间等待约 1~2 秒清 stall 标志。`homing_retract_dist` 必须为 `0`（二次归位对 StallGuard 归位无效且干扰调参）。

运行时调参（无需重启）：

```gcode
SET_TMC_FIELD STEPPER=stepper_x FIELD=sgt VALUE=1
SET_TMC_CURRENT STEPPER=stepper_x CURRENT=0.6
SET_GCODE_VARIABLE MACRO=TMC_HOME_CFG VARIABLE=home_current VALUE=0.6
DUMP_TMC STEPPER=stepper_x
```

## 实机验证数据

平台：Voron Trident 2 / FLY C8P / TMC5262 × 2（SPI）/ 雷赛 CM08（2.5A 峰值）/ VM≈24.094V / 32 微步。

| 项目 | 结果 |
|---|---|
| 静音效果 | 54 dB vs 60 dB，降约 6 dB |
| 静音阈值 80（1.0A） | 50→500 mm/s 全档位通过，无 `s2vs` / 无 shutdown |
| 静音阈值 200 / 9999（1.0A） | 静音高速触发 `s2vsb=1(ShortToSupply_B!)`；F=6600（110 mm/s）可复现 |
| 电流 1.2A + 阈值 9999 | 静音可稳定到 F=18000（300 mm/s） |
| 芯片温度 | 1.0A 长载约 60.5℃；1.2A 时 Y 轴约 80℃（165℃ 硬关断） |
| 无感归位 | 0.6A 归位电流 + `driver_SGT=1` + `homing_speed=50` 归位正常、无异响 |

## 已知限制

1. **StallGuard+ 尚未接入 Klipper 无感归位**：Klipper 通用 `TMCVirtualPinHelper` 在归位开始时强制 `en_pwm_mode=0`（切回 SpreadCycle），因此只能用 StallGuard2（`COOLCONF.sgt`）。TMC5262 数据手册 p.71 指出低速（<1 RPS）下 StallGuard2 测量不稳定，建议改用 StealthChop+ 下的 StallGuard+（`SGP_CONF.sgp_thrs`）。这导致 `driver_SGT` 可用窗口很窄（实测仅 `SGT=1` 一格，`-1` 即误触发）。
2. **不要与 TMC2209 数值直接比较**：2209 使用 `driver_SGTHRS`（0~255，StallGuard4，越大越灵敏，常见 60~80）；5262 使用 `driver_SGT`（-64~+63，StallGuard2，越小越灵敏）。
3. **1.0A 下静音高速 s2vs 误判**：属于驱动内部检测与 StealthChop+ PWM 波形适配问题，建议 `run_current ≥ 1.2A` 或把 `stealthchop_threshold` 控制在 60~80。
4. **`otpw` 预警告出厂未启用**：`OTW_OV_VTH.overtempprewarning_vth = 0x1ff`（约 267.9℃），高于 165℃ 硬关断点，实际只有硬关断生效。
5. 本补丁为社区/内测用途，非 Klipper 官方发布；请自行评估风险并保留备份。

## 许可

MIT License，详见 [LICENSE](LICENSE)。

## 致谢

- [Klipper](https://github.com/Klipper3d/klipper) 上游及 commit `2d9c7fe` 作者
- [Kalico `tmc5262-impl`](https://github.com/KalicoCrew/kalico/tree/tmc5262-impl) 的 `DO_CONF` stall 路由实现
- Analog Devices / Trinamic TMC5262 数据手册
