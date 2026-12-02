// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
library;

/// One phase ("pre" or "post" calibration) of plot data returned by the
/// bridge's calibration job, mirroring the arrays cal_utils.print_cal_plots
/// renders in the Python/Tkinter version.
class CalibrationPhaseResult {
  final String phase;
  final List<double> primaryAngles;
  final List<double> angleError;
  final List<double> errorMag;
  final List<double>? correctedAngleError;
  final List<double>? correctedErrorMag;

  CalibrationPhaseResult({
    required this.phase,
    required this.primaryAngles,
    required this.angleError,
    required this.errorMag,
    this.correctedAngleError,
    this.correctedErrorMag,
  });

  static List<double> _toDoubleList(dynamic value) {
    return (value as List).map((e) => (e as num).toDouble()).toList();
  }

  factory CalibrationPhaseResult.fromJson(Map<String, dynamic> json) {
    return CalibrationPhaseResult(
      phase: json['phase'] as String,
      primaryAngles: _toDoubleList(json['primary_angles']),
      angleError: _toDoubleList(json['angle_error']),
      errorMag: _toDoubleList(json['error_mag']),
      correctedAngleError: json['corrected_angle_error'] != null
          ? _toDoubleList(json['corrected_angle_error'])
          : null,
      correctedErrorMag: json['corrected_error_mag'] != null
          ? _toDoubleList(json['corrected_error_mag'])
          : null,
    );
  }
}
