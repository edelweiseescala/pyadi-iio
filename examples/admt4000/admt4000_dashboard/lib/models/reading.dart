/// Copyright (C) 2026 Analog Devices, Inc.
///
/// SPDX short identifier: ADIBSD
library;

/// One snapshot of ADMT4000 data as served by admt4000_bridge.py's
/// /reading endpoint and /stream WebSocket.
class Reading {
  final double angleDeg;
  final double turns;
  final List<double> angleSamples;
  final List<double> turnsSamples;
  final double tempC;
  final int? faults;
  final String? faultsHex;
  final double absAngleDeg;
  final DateTime receivedAt;

  Reading({
    required this.angleDeg,
    required this.turns,
    required this.angleSamples,
    required this.turnsSamples,
    required this.tempC,
    required this.faults,
    required this.faultsHex,
    required this.absAngleDeg,
    required this.receivedAt,
  });

  static List<double> _toDoubleList(dynamic value) {
    return (value as List).map((e) => (e as num).toDouble()).toList();
  }

  factory Reading.fromJson(Map<String, dynamic> json) {
    final angleDeg = (json['angle_deg'] as num).toDouble();
    final turns = (json['turns'] as num).toDouble();
    return Reading(
      angleDeg: angleDeg,
      turns: turns,
      angleSamples: json['angle_samples'] != null
          ? _toDoubleList(json['angle_samples'])
          : [angleDeg],
      turnsSamples: json['turns_samples'] != null
          ? _toDoubleList(json['turns_samples'])
          : [turns],
      tempC: (json['temp_c'] as num).toDouble(),
      // Omitted/null in polling mode -- the Zephyr admt4000 device doesn't
      // expose a faults attribute.
      faults: (json['faults'] as num?)?.toInt(),
      faultsHex: json['faults_hex'] as String?,
      absAngleDeg: (json['abs_angle_deg'] as num).toDouble(),
      receivedAt: DateTime.now(),
    );
  }
}
