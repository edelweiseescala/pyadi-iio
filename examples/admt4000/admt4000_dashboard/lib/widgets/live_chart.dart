// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// Live-scrolling line chart of angle samples, styled like a dark
/// oscilloscope/ECG trace.
class LiveChart extends StatelessWidget {
  final List<double> samples;
  final String title;
  final Color lineColor;
  final double? minY;
  final double? maxY;
  final int? windowSize;

  const LiveChart({
    super.key,
    required this.samples,
    this.title = 'Angle (degrees)',
    this.lineColor = AppColors.accentBlue,
    this.minY,
    this.maxY,
    this.windowSize,
  });

  @override
  Widget build(BuildContext context) {
    final spots = <FlSpot>[
      for (var i = 0; i < samples.length; i++) FlSpot(i.toDouble(), samples[i]),
    ];

    return Container(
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
                      maxX: (windowSize ?? samples.length - 1).toDouble(),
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
                          color: lineColor,
                          barWidth: 2,
                          dotData: const FlDotData(show: false),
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
