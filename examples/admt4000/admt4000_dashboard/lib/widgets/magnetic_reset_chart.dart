// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/magnetic_reset_step.dart';
import '../theme.dart';

/// Renders the magnetic-reset verification sweep natively, mirroring the 3
/// stacked matplotlib subplots (Turn Count / Angle / Absolute Angle, red =
/// fault) from magnetic_reset_example.py.
class MagneticResetChart extends StatelessWidget {
  final List<MagneticResetStep> steps;

  const MagneticResetChart({super.key, required this.steps});

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        _FaultScatter(
          title: 'Turn Count (red = fault)',
          values: steps.map((s) => s.turns).toList(),
          faults: steps.map((s) => s.fault != 0).toList(),
        ),
        const SizedBox(height: 12),
        _FaultScatter(
          title: 'Angle (red = fault)',
          values: steps.map((s) => s.angle).toList(),
          faults: steps.map((s) => s.fault != 0).toList(),
          minY: 0,
          maxY: 360,
        ),
        const SizedBox(height: 12),
        _FaultScatter(
          title: 'Absolute Angle (red = fault)',
          values: steps.map((s) => s.absoluteAngle).toList(),
          faults: steps.map((s) => s.fault != 0).toList(),
        ),
      ],
    );
  }
}

class _FaultScatter extends StatelessWidget {
  final String title;
  final List<double> values;
  final List<bool> faults;
  final double? minY;
  final double? maxY;

  const _FaultScatter({
    required this.title,
    required this.values,
    required this.faults,
    this.minY,
    this.maxY,
  });

  @override
  Widget build(BuildContext context) {
    final spots = <FlSpot>[
      for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i]),
    ];

    return Container(
      height: 180,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.panel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: spots.isEmpty
                ? const Center(
                    child: Text(
                      'Waiting for data...',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                : LineChart(
                    duration: Duration.zero,
                    LineChartData(
                      minX: 0,
                      maxX: (values.length - 1).toDouble(),
                      minY: minY,
                      maxY: maxY,
                      gridData: FlGridData(
                        show: true,
                        getDrawingHorizontalLine: (value) => const FlLine(
                          color: AppColors.gridLine,
                          strokeWidth: 1,
                        ),
                        getDrawingVerticalLine: (value) => const FlLine(
                          color: AppColors.gridLine,
                          strokeWidth: 1,
                        ),
                      ),
                      titlesData: const FlTitlesData(show: false),
                      borderData: FlBorderData(show: false),
                      lineBarsData: [
                        LineChartBarData(
                          spots: spots,
                          isCurved: false,
                          barWidth: 0,
                          color: Colors.transparent,
                          dotData: FlDotData(
                            show: true,
                            getDotPainter: (spot, percent, bar, index) {
                              final isFault =
                                  index < faults.length ? faults[index] : false;
                              return FlDotCirclePainter(
                                radius: 3,
                                color: isFault
                                    ? AppColors.accentRed
                                    : AppColors.accentGreen,
                                strokeWidth: 0,
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
