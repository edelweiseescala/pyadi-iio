// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import '../models/calibration_result.dart';
import '../services/action_client.dart';
import '../widgets/action_form.dart';
import '../widgets/calibration_charts.dart';

class CalibrationScreen extends StatelessWidget {
  final ActionClient client;
  final bool locked;
  final String? lockedMessage;

  const CalibrationScreen({
    super.key,
    required this.client,
    this.locked = false,
    this.lockedMessage,
  });

  @override
  Widget build(BuildContext context) {
    return ActionForm(
      title: 'Calibration',
      locked: locked,
      lockedMessage: lockedMessage ?? ActionForm.defaultLockedMessage,
      description:
          'Runs the harmonic calibration routine: rotates the motor through '
          'full turns, captures sensor angles, and computes correction '
          'coefficients. Pauses the live dashboard while running.',
      client: client,
      fields: const [
        ActionField(
          key: 'use_factory_correction',
          label: 'Use factory correction',
          type: ActionFieldType.checkbox,
          defaultValue: false,
        ),
        ActionField(
          key: 'no_re_run',
          label: 'No re-run after calibration',
          type: ActionFieldType.checkbox,
          defaultValue: false,
        ),
        ActionField(
          key: 'no_calibrate',
          label: 'Skip calibration (no-calibrate)',
          type: ActionFieldType.checkbox,
          defaultValue: false,
        ),
        ActionField(
          key: 'zero_correction',
          label: 'Zero correction before running',
          type: ActionFieldType.checkbox,
          defaultValue: true,
        ),
        ActionField(
          key: 'reversed_shaft',
          label: 'Reversed shaft',
          type: ActionFieldType.checkbox,
          defaultValue: false,
        ),
        ActionField(
          key: 'cw_steps',
          label: 'CW steps',
          type: ActionFieldType.checkbox,
          defaultValue: false,
        ),
        ActionField(
          key: 'full_step_angle',
          label: 'Full step angle (deg)',
          type: ActionFieldType.number,
          defaultValue: 0.9,
        ),
        ActionField(
          key: 'samples_size',
          label: 'Samples size',
          type: ActionFieldType.number,
          defaultValue: 256,
        ),
        ActionField(
          key: 'cycles',
          label: 'Cycles',
          type: ActionFieldType.number,
          defaultValue: 11,
        ),
        ActionField(
          key: 'starting_turn',
          label: 'Starting turn',
          type: ActionFieldType.number,
          defaultValue: 12,
        ),
        ActionField(
          key: 'starting_angle',
          label: 'Starting angle (deg)',
          type: ActionFieldType.number,
          defaultValue: 0.0,
        ),
      ],
      onRun: (c, params) => c.startCalibration(params),
      resultsBuilder: (results) => CalibrationCharts(
        results: results
            .map(
              (r) => CalibrationPhaseResult.fromJson(r as Map<String, dynamic>),
            )
            .toList(),
      ),
    );
  }
}
