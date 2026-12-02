// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
library;

/// One verification-sweep sample from the bridge's magnetic_reset job,
/// mirroring the turns_list/angles_list/absolute_angles_list/fault_list
/// arrays plotted by magnetic_reset_example.py.
class MagneticResetStep {
  final double turns;
  final double angle;
  final double absoluteAngle;
  final int fault;

  const MagneticResetStep({
    required this.turns,
    required this.angle,
    required this.absoluteAngle,
    required this.fault,
  });

  factory MagneticResetStep.fromJson(Map<String, dynamic> json) {
    return MagneticResetStep(
      turns: (json['turns'] as num).toDouble(),
      angle: (json['angle'] as num).toDouble(),
      absoluteAngle: (json['absolute_angle'] as num).toDouble(),
      fault: json['fault'] as int,
    );
  }
}
