// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import '../services/action_client.dart';
import '../widgets/action_form.dart';
import '../widgets/live_chart.dart';

class MotorMoveScreen extends StatelessWidget {
  final ActionClient client;
  final bool locked;
  final String? lockedMessage;

  const MotorMoveScreen({
    super.key,
    required this.client,
    this.locked = false,
    this.lockedMessage,
  });

  @override
  Widget build(BuildContext context) {
    return ActionForm(
      title: 'Motor Move',
      locked: locked,
      lockedMessage: lockedMessage ?? ActionForm.defaultLockedMessage,
      description:
          'Runs the TMC5240 basic motor move demo: a sequence of absolute '
          'and relative position moves. Pauses the live dashboard while '
          'running.',
      client: client,
      fields: const [
        ActionField(
          key: 'direction',
          label: 'Direction (1 = CW, -1 = CCW)',
          type: ActionFieldType.number,
          defaultValue: -1,
        ),
      ],
      onRun: (c, params) => c.startTmc5240Move(params),
      resultsBuilder: (results) => LiveChart(
        samples: results.map((r) => (r as num).toDouble() % 360).toList(),
        title: 'Motor Position (degrees)',
        minY: 0,
        maxY: 360,
      ),
    );
  }
}
