// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import '../models/magnetic_reset_step.dart';
import '../services/action_client.dart';
import '../widgets/action_form.dart';
import '../widgets/magnetic_reset_chart.dart';

class MagneticResetScreen extends StatelessWidget {
  final ActionClient client;
  final bool locked;
  final String? lockedMessage;

  const MagneticResetScreen({
    super.key,
    required this.client,
    this.locked = false,
    this.lockedMessage,
  });

  @override
  Widget build(BuildContext context) {
    return ActionForm(
      title: 'Magnetic Reset',
      locked: locked,
      lockedMessage: lockedMessage ?? ActionForm.defaultLockedMessage,
      description:
          'Triggers a true magnetic reset and optionally verifies turn '
          'counting with a quarter-turn sweep. Pauses the live dashboard '
          'while running.',
      client: client,
      fields: const [
        ActionField(
          key: 'run_sweep',
          label: 'Run verification sweep',
          type: ActionFieldType.checkbox,
          defaultValue: true,
        ),
        ActionField(
          key: 'disable_dc_dc_after_reset',
          label: 'Disable DC-DC after reset',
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
          key: 'log_to_file',
          label: 'Log results to file',
          type: ActionFieldType.checkbox,
          defaultValue: false,
        ),
        ActionField(
          key: 'dc_dc_charge_time_ms',
          label: 'DC-DC charge time (ms)',
          type: ActionFieldType.number,
          defaultValue: 300,
        ),
        ActionField(
          key: 'reset_duration_ms',
          label: 'Reset pulse duration (ms)',
          type: ActionFieldType.number,
          defaultValue: 1,
        ),
        ActionField(
          key: 'starting_turn',
          label: 'Starting turn',
          type: ActionFieldType.number,
          defaultValue: 35,
        ),
        ActionField(
          key: 'full_step_angle',
          label: 'Full step angle (deg)',
          type: ActionFieldType.number,
          defaultValue: 0.9,
        ),
      ],
      onRun: (c, params) => c.startMagneticReset(params),
      resultsBuilder: (results) => MagneticResetChart(
        steps: results
            .map(
              (r) => MagneticResetStep.fromJson(r as Map<String, dynamic>),
            )
            .toList(),
      ),
    );
  }
}
