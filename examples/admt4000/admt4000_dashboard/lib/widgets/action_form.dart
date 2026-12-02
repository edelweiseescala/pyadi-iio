// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import '../services/action_client.dart';
import '../theme.dart';

enum ActionFieldType { text, number, checkbox }

/// Declarative description of one input field on an action screen, mirroring
/// a single option in the equivalent Tkinter tab.
class ActionField {
  final String key;
  final String label;
  final ActionFieldType type;
  final Object defaultValue;

  const ActionField({
    required this.key,
    required this.label,
    required this.type,
    required this.defaultValue,
  });
}

/// Reusable scaffold for the 4 action screens (Calibration, Magnetic Reset,
/// Motor Move, Power-down): renders [fields] as a form, a Run button that
/// starts a job via [onRun], and a live-scrolling log panel fed by the
/// job's WebSocket stream.
class ActionForm extends StatefulWidget {
  /// Default [lockedMessage] -- the rx()-poisoning explanation. Action
  /// screens that need a different lock reason (e.g. Zephyr polling mode,
  /// where no admt_evb/motor device exists at all) pass their own message.
  static const defaultLockedMessage =
      'Live monitoring has already run on this bridge connection, which '
      'permanently breaks control-device writes (confirmed on this '
      'hardware). Restart the bridge to reconnect and re-enable actions.';

  final String title;
  final String description;
  final List<ActionField> fields;
  final ActionClient client;
  final Future<String> Function(
      ActionClient client, Map<String, dynamic> params) onRun;
  final Widget Function(List<dynamic> results)? resultsBuilder;

  /// When true, renders a persistent explanatory message ([lockedMessage])
  /// instead of the form/Run button.
  final bool locked;

  /// Explanation shown under "<title> is unavailable" when [locked] is true.
  final String lockedMessage;

  const ActionForm({
    super.key,
    required this.title,
    required this.description,
    required this.fields,
    required this.client,
    required this.onRun,
    this.resultsBuilder,
    this.locked = false,
    this.lockedMessage = defaultLockedMessage,
  });

  @override
  State<ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<ActionForm> {
  final Map<String, dynamic> _values = {};
  final Map<String, TextEditingController> _controllers = {};
  final List<String> _log = [];
  bool _running = false;
  String? _lastStatus;
  final List<dynamic> _results = [];
  bool _logExpanded = true;

  @override
  void initState() {
    super.initState();
    for (final field in widget.fields) {
      _values[field.key] = field.defaultValue;
      if (field.type != ActionFieldType.checkbox) {
        _controllers[field.key] = TextEditingController(
          text: field.defaultValue.toString(),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _collectParams() {
    final params = <String, dynamic>{};
    for (final field in widget.fields) {
      switch (field.type) {
        case ActionFieldType.checkbox:
          params[field.key] = _values[field.key];
        case ActionFieldType.number:
          final text = _controllers[field.key]!.text;
          params[field.key] =
              field.defaultValue is int ? int.parse(text) : double.parse(text);
        case ActionFieldType.text:
          params[field.key] = _controllers[field.key]!.text;
      }
    }
    return params;
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _log.clear();
      _lastStatus = null;
      _results.clear();
    });

    try {
      final params = _collectParams();
      final jobId = await widget.onRun(widget.client, params);
      widget.client.tailJob(jobId).listen(
        (event) {
          if (!mounted) return;
          setState(() {
            if (event.line != null) {
              _log.add(event.line!);
            }
            if (event.hasResult) {
              _results.add(event.result);
            }
            if (event.done) {
              _running = false;
              _lastStatus = event.status;
              if (event.error != null) {
                _log.add('ERROR: ${event.error}');
              }
              // Live `result` events already cover every entry in practice,
              // but fall back to the done event's full list in case any
              // were missed (e.g. a result added between the final poll and
              // job completion).
              if (event.results != null &&
                  event.results!.length > _results.length) {
                _results
                  ..clear()
                  ..addAll(event.results!);
              }
            }
          });
        },
        onError: (Object e) {
          if (!mounted) return;
          setState(() {
            _running = false;
            _log.add('ERROR: $e');
          });
        },
      );
    } catch (e) {
      setState(() {
        _running = false;
        _log.add('ERROR: $e');
      });
    }
  }

  Widget _buildField(ActionField field) {
    switch (field.type) {
      case ActionFieldType.checkbox:
        return CheckboxListTile(
          title: Text(field.label,
              style: const TextStyle(color: AppColors.textPrimary)),
          value: _values[field.key] as bool,
          onChanged: _running
              ? null
              : (v) => setState(() => _values[field.key] = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
        );
      case ActionFieldType.number:
      case ActionFieldType.text:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: TextField(
            controller: _controllers[field.key],
            enabled: !_running,
            keyboardType: field.type == ActionFieldType.number
                ? const TextInputType.numberWithOptions(
                    decimal: true, signed: true)
                : TextInputType.text,
            style: const TextStyle(color: AppColors.textPrimary),
            decoration: InputDecoration(
              labelText: field.label,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        );
    }
  }

  Widget _buildLogHeader() {
    return Row(
      children: [
        Expanded(
          child: Text(
            _logExpanded ? 'Log' : 'Log (minimized, ${_log.length} lines)',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
        ),
        IconButton(
          icon: Icon(
            _logExpanded ? Icons.unfold_less : Icons.unfold_more,
            color: AppColors.textSecondary,
            size: 18,
          ),
          tooltip: _logExpanded
              ? 'Minimize log (more space for graphs)'
              : 'Expand log',
          onPressed: () => setState(() => _logExpanded = !_logExpanded),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.locked) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock, size: 48, color: AppColors.accentRed),
                const SizedBox(height: 16),
                Text(
                  '${widget.title} is unavailable',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  widget.lockedMessage,
                  style: const TextStyle(color: AppColors.textSecondary),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.description,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 12),
          Expanded(
            flex: 2,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.fields.map(_buildField).toList(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _running ? null : _run,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_running ? 'Running…' : 'Run ${widget.title}'),
            ),
          ),
          const SizedBox(height: 12),
          _logExpanded
              ? Expanded(
                  flex: 3,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.panel,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildLogHeader(),
                        if (_lastStatus != null)
                          Text(
                            'Status: $_lastStatus',
                            style: TextStyle(
                              color: _lastStatus == 'done'
                                  ? AppColors.accentGreen
                                  : AppColors.accentRed,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        Expanded(
                          child: ListView.builder(
                            itemCount: _log.length,
                            itemBuilder: (context, i) => Text(
                              _log[i],
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.panel,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: _buildLogHeader(),
                ),
          if (widget.resultsBuilder != null && _results.isNotEmpty) ...[
            const SizedBox(height: 12),
            Expanded(
              flex: _logExpanded ? 4 : 7,
              child: widget.resultsBuilder!(_results),
            ),
          ],
        ],
      ),
    );
  }
}
