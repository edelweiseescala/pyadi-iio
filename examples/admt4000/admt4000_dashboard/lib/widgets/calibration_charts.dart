// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import '../models/calibration_result.dart';
import '../theme.dart';
import 'live_chart.dart';

const _phaseTitles = {'pre': 'Pre-Calibration', 'post': 'Post-Calibration'};

/// Renders the pre/post-calibration plots (primary angles, angle error,
/// FFT error magnitude, corrected error) natively, mirroring the stacked
/// matplotlib subplots from cal_utils.print_cal_plots but themed to match
/// the rest of the dashboard. Pre and post phases are laid out side by side
/// so they're easy to compare directly.
class CalibrationCharts extends StatelessWidget {
  final List<CalibrationPhaseResult> results;

  const CalibrationCharts({super.key, required this.results});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < results.length; i++) ...[
          if (i > 0) const SizedBox(width: 12),
          Expanded(child: _PhaseColumn(result: results[i])),
        ],
      ],
    );
  }
}

class _PhaseColumn extends StatelessWidget {
  final CalibrationPhaseResult result;

  const _PhaseColumn({required this.result});

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        Text(
          _phaseTitles[result.phase] ?? result.phase,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 160,
          child: LiveChart(
            samples: result.primaryAngles,
            title: 'Primary Angles (degrees)',
            lineColor: AppColors.accentBlue,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 160,
          child: LiveChart(
            samples: result.angleError,
            title: 'Angle Error (degrees)',
            lineColor: AppColors.accentOrange,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 160,
          child: LiveChart(
            samples: result.errorMag,
            title: 'FFT Angle Error Magnitude',
            lineColor: AppColors.accentPurple,
          ),
        ),
        if (result.correctedAngleError != null) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 160,
            child: LiveChart(
              samples: result.correctedAngleError!,
              title: 'Corrected Error (degrees)',
              lineColor: AppColors.accentGreen,
            ),
          ),
        ],
        if (result.correctedErrorMag != null) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 160,
            child: LiveChart(
              samples: result.correctedErrorMag!,
              title: 'Corrected FFT Angle Error Magnitude',
              lineColor: AppColors.accentGreen,
            ),
          ),
        ],
      ],
    );
  }
}
