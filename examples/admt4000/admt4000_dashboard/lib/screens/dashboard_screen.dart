// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'dart:async';

import 'package:flutter/material.dart';

import '../models/reading.dart';
import '../services/bridge_client.dart';
import '../theme.dart';
import '../widgets/live_chart.dart';
import '../widgets/stat_tile.dart';

const _maxChartSamples = 400;

class DashboardScreen extends StatefulWidget {
  final String host;
  final int port;

  /// Called the first time live monitoring is started. Confirmed by direct
  /// hardware testing: once the bridge's connection has had rx() called on
  /// it (which live monitoring requires), all action jobs permanently fail
  /// for the rest of that connection's lifetime -- so MainScreen uses this
  /// to lock out the other 4 tabs the moment the user opts in here.
  final VoidCallback? onLiveStarted;

  /// Whether live monitoring has already been started -- e.g. the bridge
  /// itself reported rx_started: true on a prior /status check, meaning
  /// some other client already started it. Skips the opt-in button and
  /// goes straight to streaming.
  final bool alreadyStarted;

  const DashboardScreen({
    super.key,
    required this.host,
    required this.port,
    this.onLiveStarted,
    this.alreadyStarted = false,
  });

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

/// Public so MainScreen can reach into this screen (kept alive inside an
/// IndexedStack) via a GlobalKey to pause/resume its live connection when
/// the tab is hidden/shown, without rebuilding the widget.
class DashboardScreenState extends State<DashboardScreen> {
  late final BridgeClient _client;
  StreamSubscription<Reading>? _readingSub;
  StreamSubscription<String>? _errorSub;

  bool _started = false;
  Reading? _latest;
  String? _lastError;
  List<double> _angleSamples = [];

  @override
  void initState() {
    super.initState();
    _client = BridgeClient(host: widget.host, port: widget.port);
    if (widget.alreadyStarted) {
      _start();
    }
  }

  void _start() {
    if (_started) return;
    _started = true;
    _readingSub = _client.readings.listen((reading) {
      setState(() {
        _latest = reading;
        _lastError = null;
        _angleSamples = [..._angleSamples, ...reading.angleSamples];
        if (_angleSamples.length > _maxChartSamples) {
          _angleSamples = _angleSamples.sublist(
            _angleSamples.length - _maxChartSamples,
          );
        }
      });
    });
    _errorSub = _client.errors.listen((error) {
      setState(() => _lastError = error);
    });
    widget.onLiveStarted?.call();
  }

  @override
  void dispose() {
    _readingSub?.cancel();
    _errorSub?.cancel();
    _client.dispose();
    super.dispose();
  }

  /// Closes the live WebSocket so the bridge's device isn't being polled
  /// while an action job needs exclusive access to it. Call when this tab
  /// becomes hidden.
  void pauseStream() {
    if (_started) _client.pause();
  }

  /// Reopens the live WebSocket. Call when this tab becomes visible again.
  void resumeStream() {
    if (_started) _client.resume();
  }

  /// Tears down the live connection and returns this tab to its pre-start
  /// state, as if the app had just opened. Called after a successful
  /// reconnect (a fresh bridge-side admt4000ard1z connection, which clears
  /// rx_started) so the user can opt back into Live monitoring from
  /// scratch rather than being stuck on stale data from the old connection.
  void resetToNotStarted() {
    _readingSub?.cancel();
    _readingSub = null;
    _errorSub?.cancel();
    _errorSub = null;
    _client.dispose();
    setState(() {
      _started = false;
      _latest = null;
      _lastError = null;
      _angleSamples = [];
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.speed, size: 48, color: AppColors.accentBlue),
                const SizedBox(height: 16),
                const Text(
                  'Live monitoring is not running',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Starting live monitoring will permanently disable '
                  'Calibration, Magnetic Reset, Motor Move, and Power-down '
                  'for the rest of this bridge session (confirmed hardware '
                  'limitation). Restart the bridge to re-enable them.',
                  style: TextStyle(color: AppColors.textSecondary),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => setState(_start),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12, horizontal: 24),
                    child: Text('Start Live Monitoring'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final latest = _latest;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_lastError != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.accentRed.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _lastError!,
                style: const TextStyle(color: AppColors.accentRed),
              ),
            ),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 4.2,
            children: [
              StatTile(
                icon: Icons.rotate_right,
                accentColor: AppColors.accentBlue,
                label: 'Angle',
                value: latest == null
                    ? '--'
                    : '${latest.angleDeg.toStringAsFixed(2)}°',
                subtitle: latest == null
                    ? null
                    : 'Absolute: ${latest.absAngleDeg.toStringAsFixed(2)}°',
              ),
              StatTile(
                icon: Icons.sync,
                accentColor: AppColors.accentOrange,
                label: 'Turns',
                value: latest == null ? '--' : latest.turns.toStringAsFixed(2),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: LiveChart(
              samples: _angleSamples,
              title: 'Angle (degrees)',
              minY: 0,
              maxY: 360,
            ),
          ),
        ],
      ),
    );
  }
}
