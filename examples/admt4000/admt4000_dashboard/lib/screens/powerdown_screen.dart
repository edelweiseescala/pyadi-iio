// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import '../services/action_client.dart';
import '../widgets/action_form.dart';

class PowerdownScreen extends StatelessWidget {
  final ActionClient client;
  final bool locked;
  final String? lockedMessage;

  const PowerdownScreen({
    super.key,
    required this.client,
    this.locked = false,
    this.lockedMessage,
  });

  @override
  Widget build(BuildContext context) {
    return ActionForm(
      title: 'Power-down',
      locked: locked,
      lockedMessage: lockedMessage ?? ActionForm.defaultLockedMessage,
      description:
          'Moves the motor while the ADMT4000 is powered on, then powered '
          'off, then back on, verifying true power-down behavior. Pauses '
          'the live dashboard while running.',
      client: client,
      fields: const [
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
      ],
      onRun: (c, params) => c.startPowerdown(params),
    );
  }
}
