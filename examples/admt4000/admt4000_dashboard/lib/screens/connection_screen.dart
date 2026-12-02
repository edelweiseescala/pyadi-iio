// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/bridge_client.dart';
import '../services/bridge_process.dart';
import '../theme.dart';
import 'main_screen.dart';

const _prefsUriKey = 'bridge_uri';
const _prefsModeKey = 'bridge_mode';

/// First-run launch screen: configures the IIO URI and connection mode,
/// then spawns the bundled bridge.exe (admt4000_bridge.py, frozen by
/// scripts/build_bridge.ps1) locally on 127.0.0.1 -- the whole app ships
/// as one Release\ folder, so there's no separate bridge process for the
/// user to start by hand and no remote host/port to configure.
class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({super.key});

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen>
    with WidgetsBindingObserver {
  final _uriController = TextEditingController(
    text: 'serial:COM10,230400,8n1',
  );
  // Only no-OS boards are in use for now, so the buffered/polling selector
  // is hidden and the bridge always runs in buffered mode. Flip to true to
  // bring back Zephyr polling mode.
  static const _showModeSelector = false;

  String _mode = 'buffered';
  bool _loading = true;
  bool _starting = false;
  String? _error;

  // Ownership transfers to MainScreen once _start() succeeds and navigates
  // there (MainScreen takes over calling stop() on its own dispose) -- this
  // flag stops this screen's own cleanup from killing a bridge MainScreen
  // now owns.
  final _bridgeProcess = BridgeProcess();
  var _ownsBridgeProcess = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSavedConnection();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Best-effort safety net for an abrupt window close while still on this
    // screen (e.g. the user closes the app instead of retrying after a
    // failed connection attempt) -- without this, a bridge.exe left running
    // from a prior attempt can outlive the whole app (PyInstaller --onefile
    // spawns a bootloader + child process; see BridgeProcess.stop()).
    if (state == AppLifecycleState.detached && _ownsBridgeProcess) {
      _bridgeProcess.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsBridgeProcess) {
      _bridgeProcess.stop();
    }
    _uriController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedConnection() async {
    final prefs = await SharedPreferences.getInstance();
    final uri = prefs.getString(_prefsUriKey);
    final mode = prefs.getString(_prefsModeKey);
    setState(() {
      if (uri != null) _uriController.text = uri;
      if (_showModeSelector && (mode == 'buffered' || mode == 'polling')) {
        _mode = mode!;
      }
      _loading = false;
    });
  }

  Future<void> _start() async {
    final uri = _uriController.text.trim();
    if (uri.isEmpty) {
      setState(
          () => _error = 'Enter an IIO URI (e.g. serial:COM10,230400,8n1).');
      return;
    }

    setState(() {
      _starting = true;
      _error = null;
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsUriKey, uri);
    await prefs.setString(_prefsModeKey, _mode);

    try {
      await _bridgeProcess.start(uri: uri, mode: _mode);
      await _bridgeProcess.waitUntilReady();
      // The bridge serves /status even when it couldn't reach the board
      // (it starts without a device and logs a warning), so "ready" isn't
      // "connected" -- don't open the dashboard on a bridge with no device,
      // or the first action (e.g. Calibration) is what fails.
      final client = BridgeClient(
        host: _bridgeProcess.host,
        port: _bridgeProcess.port,
      );
      final Map<String, dynamic> status;
      try {
        status = await client.fetchStatus();
      } finally {
        client.dispose();
      }
      if (status['connected'] != true) {
        throw BridgeProcessException(
          'The bridge started but could not connect to $uri:\n'
          '${status['error'] ?? 'unknown error'}\n\n'
          'If the board was just used by another session, it may still be '
          'holding that connection -- wait a few seconds and retry, or '
          'reset the board.',
        );
      }
    } catch (e) {
      await _bridgeProcess.stop();
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = e is BridgeProcessException ? e.toString() : e.toString();
      });
      return;
    }

    if (!mounted) return;
    // MainScreen now owns this BridgeProcess's lifecycle (stops it on its
    // own dispose / detach) -- this screen's dispose() must not also stop
    // it, or it would kill the bridge MainScreen is actively using.
    _ownsBridgeProcess = false;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => MainScreen(
          host: _bridgeProcess.host,
          port: _bridgeProcess.port,
          bridgeProcess: _bridgeProcess,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'ADMT4000 Dashboard',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Configure the device connection, then start the dashboard.'
                  ' The bundled bridge starts automatically.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _uriController,
                  enabled: !_starting,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'IIO context URI',
                    helperText:
                        "e.g. serial:COM10,230400,8n1 or ip:192.168.2.1",
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_showModeSelector) ...[
                  const SizedBox(height: 16),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Connection mode',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'buffered',
                        label: Text('Buffered (no-OS)'),
                        icon: Icon(Icons.stacked_line_chart),
                      ),
                      ButtonSegment(
                        value: 'polling',
                        label: Text('Polling (Zephyr)'),
                        icon: Icon(Icons.timer_outlined),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _starting
                        ? null
                        : (selection) =>
                            setState(() => _mode = selection.first),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _mode == 'buffered'
                        ? 'For boards with admt_evb/TMC5240 present (no-OS'
                            ' firmware). Enables Calibration, Magnetic Reset,'
                            ' Motor Move, and Power-down.'
                        : 'For bare admt4000 devices with no buffer support'
                            ' (Zephyr firmware). Live monitoring only --'
                            ' action tabs are unavailable.',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.accentRed.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: AppColors.accentRed,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                FilledButton(
                  onPressed: _starting ? null : _start,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: _starting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Start Dashboard'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
