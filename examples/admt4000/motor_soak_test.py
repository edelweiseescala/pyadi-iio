# Copyright (C) 2026 Analog Devices, Inc.
#
# SPDX short identifier: ADIBSD
"""Soak test for the board-stops-responding failure with the motor running.

Runs a fixed-rate capture for a set time on ONE IIO context, with the motor
written from that same context (as Eval Studio does), and reports how long it
ran before the first error. After a failure it probes the board once to tell
a transient error from a board that has stopped responding.

Modes:
    buffered - 1-sample buffer of all 6 admt4000 channels, refilled at --rate
    polling  - attribute reads per cycle: 6 channel raws, power_enable, faults,
               gpio0-5, tmc5240 velocity/position and a FAULT register read

Usage:
    python motor_soak_test.py --uri serial:COM5,230400,8n1 --mode buffered --motor-velocity 8000
    python motor_soak_test.py --uri serial:COM5,230400,8n1 --mode polling --motor-velocity 8000
    python motor_soak_test.py --uri serial:COM5,230400,8n1 --mode buffered
"""
import argparse
import time

from adi.admt4000ard1z import admt4000ard1z

ADMT4000_REG_FAULT = 0x06


def poll_once(kit):
    """One polling cycle; returns the number of attribute reads done."""
    sensor = kit.sensor
    _ = sensor.turns.raw
    _ = sensor.angle.raw
    _ = sensor.temp.raw
    _ = sensor.sine.raw
    _ = sensor.cosine.raw
    _ = sensor.radius.raw
    _ = kit.power_enable
    _ = sensor.faults
    for i in range(6):
        _ = sensor.gpio[i]
    _ = kit.motor.angular_velocity.raw
    _ = kit.motor.angular_position.raw
    _ = sensor.reg_read(ADMT4000_REG_FAULT)
    return 17


def board_responds(kit):
    """Probe the board once after a failure."""
    try:
        _ = kit.sensor.angle.raw
        return True
    except Exception:
        return False


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="ADMT4000 motor soak test")
    parser.add_argument(
        "--uri",
        type=str,
        default="serial:COM10,230400,8n1",
        help="IIO context URI. Use 'ip:<address>' for Ethernet"
        " or 'serial:<port>,<baud>,8n1' for USB serial.",
    )
    parser.add_argument(
        "--mode", choices=["buffered", "polling"], default="buffered",
    )
    parser.add_argument(
        "--motor-velocity",
        type=int,
        default=None,
        help="TMC5240 raw velocity written from this same context."
        " Leave unset for the motor-stopped baseline.",
    )
    parser.add_argument(
        "--rate", type=float, default=12.0, help="Capture cycles per second."
    )
    parser.add_argument(
        "--seconds", type=float, default=600.0, help="Test duration in seconds."
    )
    args = parser.parse_args()

    ################################################################################
    # Use this with MCUs running tinyiiod and make sure to use the correct com port.
    kit = admt4000ard1z(uri=args.uri)
    sensor = kit.sensor

    if args.mode == "buffered":
        sensor.rx_output_type = "raw"
        sensor.rx_enabled_channels = [0, 1, 2, 3, 4, 5]
        sensor.rx_buffer_size = 1

    if args.motor_velocity is not None:
        kit.motor.angular_velocity.raw = args.motor_velocity

    period = 1.0 / args.rate
    cycles = 0
    reads = 0
    failure = None

    print(
        "Mode: {}  motor: {}  rate: {} Hz  duration: {} s".format(
            args.mode,
            "stopped" if args.motor_velocity is None else args.motor_velocity,
            args.rate,
            args.seconds,
        )
    )

    t0 = time.perf_counter()
    next_t = t0
    try:
        while time.perf_counter() - t0 < args.seconds:
            if args.mode == "buffered":
                sensor.rx()
                reads += 1
            else:
                reads += poll_once(kit)
            cycles += 1

            if cycles % int(args.rate * 30) == 0:
                print(
                    "  {:6.0f} s  {} cycles OK".format(
                        time.perf_counter() - t0, cycles
                    )
                )

            next_t += period
            delay = next_t - time.perf_counter()
            if delay > 0:
                time.sleep(delay)
    except Exception as e:
        failure = e
    elapsed = time.perf_counter() - t0

    if failure is None:
        print("PASS: {:.0f} s, {} cycles, {} reads, no errors".format(
            elapsed, cycles, reads))
    else:
        print("FAIL after {:.1f} s ({} cycles, {} reads)".format(
            elapsed, cycles, reads))
        print("  error: {!r}".format(failure))
        if board_responds(kit):
            print("  board still responds: transient error")
        else:
            print("  board does not respond: reset the K1 to recover")

    try:
        if args.mode == "buffered":
            sensor.rx_destroy_buffer()
        if args.motor_velocity is not None:
            kit.motor.angular_velocity.raw = 0
    except Exception:
        pass

    del kit
