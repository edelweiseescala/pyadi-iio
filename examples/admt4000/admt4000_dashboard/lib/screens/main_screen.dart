// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'dart:async';

import 'package:flutter/material.dart';

import '../services/action_client.dart';
import '../services/bridge_client.dart';
import '../services/bridge_process.dart';
import '../theme.dart';
import '../widgets/action_form.dart';
import 'calibration_screen.dart';
import 'connection_screen.dart';
import 'dashboard_screen.dart';
import 'magnetic_reset_screen.dart';
import 'motor_move_screen.dart';
import 'powerdown_screen.dart';

/// Hosts the Live dashboard plus the 4 action tabs (Calibration, Magnetic
/// Reset, Motor Move, Power-down) behind a shared bottom navigation bar,
/// mirroring the Tkinter app's tab layout.
class MainScreen extends StatefulWidget {
  final String host;
  final int port;

  /// The bundled bridge.exe process this screen's session owns -- stopped
  /// when this screen is disposed (app closed, or "Change connection"
  /// navigates back to ConnectionScreen to spawn a new one).
  final BridgeProcess bridgeProcess;

  const MainScreen({
    super.key,
    required this.host,
    required this.port,
    required this.bridgeProcess,
  });

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  int _index = 0;
  late final ActionClient _actionClient;
  late final BridgeClient _bridgeClient;
  final _dashboardKey = GlobalKey<DashboardScreenState>();

  // The bridge's own connected URI, used to re-open a fresh connection on
  // reconnect. Seeded from /status alongside _controlDeviceLocked; falls
  // back to this value if /status is unreachable when Reconnect is used.
  String? _connectedUri;
  bool _reconnecting = false;

  // Confirmed by direct hardware testing: once live monitoring's rx() has
  // run on the bridge's connection, writes to the admt_evb control device
  // permanently fail -- which only affects Magnetic Reset and Power-down
  // (Calibration and Motor Move only touch .sensor/.motor and stay
  // available). _controlDeviceLocked tracks this so those 2 tabs can show
  // a clear "unavailable" message instead of letting the user hit a
  // confusing hardware error. Seeded from the bridge's own /status
  // (rx_started) in case some other client already started live
  // monitoring on this bridge before this app session connected.
  bool _controlDeviceLocked = false;
  bool _statusChecked = false;
  List<Widget>? _screens;

  // The bridge's connection mode, from /status ("buffered" | "polling").
  // "polling" means the bridge connected via the plain admt4000 driver (no
  // admt_evb/motor device exists at all -- e.g. the Zephyr backend), so
  // Calibration, Magnetic Reset, Motor Move, and Power-down can never work
  // regardless of rx_started. Live auto-starts in this mode instead of
  // requiring the opt-in button, since there's no control-device lockout
  // risk to warn about.
  String? _mode;
  bool get _isPollingMode => _mode == 'polling';
  static const _pollingLockedMessage =
      'Unavailable in Zephyr polling mode: this bridge connection has no '
      'admt_evb/motor device, so calibration and motor/coil actions cannot '
      'run. Use Live monitoring instead.';

  // From /status (has_motor). Some no-OS firmwares (e.g. the ADIN1110
  // Ethernet build) expose a buffer-capable admt4000 but no TMC5240 motor
  // controller. Every action tab drives the motor, so they're all locked,
  // structurally like polling mode. Defaults to true for older bridges
  // that don't report it.
  bool _hasMotor = true;
  static const _noMotorLockedMessage =
      'Unavailable: this board has no TMC5240 motor controller, and '
      'calibration, magnetic reset, motor move and power-down all drive the '
      'motor. Use Live monitoring instead.';

  // Lockouts that reconnecting can never clear.
  bool get _actionsUnsupported => _isPollingMode || !_hasMotor;

  static const _titles = [
    'Live',
    'Calibration',
    'Magnetic Reset',
    'Motor Move',
    'Power-down',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _actionClient = ActionClient(host: widget.host, port: widget.port);
    _bridgeClient = BridgeClient(host: widget.host, port: widget.port);
    _checkInitialStatus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Best-effort extra safety net alongside dispose() below -- on an
    // abrupt window close, Flutter's engine detaching may not always run
    // the widget tree's dispose() in time to stop the child process.
    if (state == AppLifecycleState.detached) {
      widget.bridgeProcess.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bridgeClient.dispose();
    // Fire-and-forget: this screen owns the bundled bridge.exe process for
    // its whole lifetime, so it must not be left running after the window
    // closes or the user navigates back to ConnectionScreen to reconfigure.
    widget.bridgeProcess.stop();
    super.dispose();
  }

  Future<void> _checkInitialStatus() async {
    var alreadyStarted = false;
    try {
      final status = await _bridgeClient.fetchStatus();
      alreadyStarted = status['rx_started'] == true;
      _connectedUri = status['uri'] as String?;
      _mode = status['mode'] as String?;
      _hasMotor = status['has_motor'] != false;
    } catch (_) {
      // Bridge unreachable right now -- fall through with actions
      // unlocked; the Live tab's own connection attempt will surface the
      // error, and /actions/* will fail on its own if the bridge really is
      // unreachable.
    }
    setState(() {
      _controlDeviceLocked = alreadyStarted || _actionsUnsupported;
      _statusChecked = true;
      _buildScreens();
    });
  }

  /// Opens a brand-new connection on the bridge (same URI) -- the only
  /// thing confirmed by hardware testing to actually clear the rx()
  /// poisoning, since stopping the live stream alone leaves the old,
  /// already-damaged connection in place. Resets the Live tab to its
  /// pre-start state and unlocks Magnetic Reset/Power-down on success.
  Future<void> _reconnect() async {
    final uri = _connectedUri;
    if (uri == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No known device URI to reconnect to.')),
      );
      return;
    }
    setState(() => _reconnecting = true);
    try {
      final status = await _bridgeClient.connectDevice(uri);
      if (status['error'] != null) {
        throw Exception(status['error']);
      }
      _dashboardKey.currentState?.resetToNotStarted();
      setState(() {
        _controlDeviceLocked = status['rx_started'] == true;
        _reconnecting = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Reconnected -- actions are available again.'),
          ),
        );
      }
    } catch (e) {
      setState(() => _reconnecting = false);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Reconnect failed: $e')));
      }
    }
  }

  void _buildScreens() {
    // In polling mode, no admt_evb/motor device exists at all -- all 4
    // action tabs are unavailable regardless of rx_started, and Live
    // auto-starts since there's no rx()-poisoning risk to opt into.
    final actionsLocked = _controlDeviceLocked;
    final lockedMessage = _isPollingMode
        ? _pollingLockedMessage
        : !_hasMotor
            ? _noMotorLockedMessage
            : ActionForm.defaultLockedMessage;

    _screens = [
      DashboardScreen(
        key: _dashboardKey,
        host: widget.host,
        port: widget.port,
        alreadyStarted: _controlDeviceLocked,
        // DashboardScreen auto-starts (alreadyStarted) when _controlDeviceLocked
        // is already true -- e.g. polling mode -- which fires this callback
        // synchronously from initState() while MainScreen.build() (which
        // calls _buildScreens()) is still running. setState() during build
        // is illegal, so skip it when the flag is already set; only the
        // not-already-locked opt-in path needs to trigger a rebuild here.
        onLiveStarted: _controlDeviceLocked
            ? null
            : () => setState(() => _controlDeviceLocked = true),
      ),
      CalibrationScreen(
        client: _actionClient,
        locked: actionsLocked,
        lockedMessage: lockedMessage,
      ),
      MagneticResetScreen(
        client: _actionClient,
        locked: actionsLocked,
        lockedMessage: lockedMessage,
      ),
      MotorMoveScreen(
        client: _actionClient,
        locked: actionsLocked,
        lockedMessage: lockedMessage,
      ),
      PowerdownScreen(
        client: _actionClient,
        locked: actionsLocked,
        lockedMessage: lockedMessage,
      ),
    ];
  }

  void _onDestinationSelected(int newIndex) {
    if (newIndex == _index) return;
    // The Live tab's device connection must be fully closed while any
    // action tab is active -- the bridge's device handle is shared, and a
    // job (e.g. Magnetic Reset) needs exclusive access to the serial port
    // for its whole duration, not just while it's "paused" server-side.
    if (_index == 0) {
      _dashboardKey.currentState?.pauseStream();
    }
    if (newIndex == 0) {
      _dashboardKey.currentState?.resumeStream();
    }
    setState(() => _index = newIndex);
  }

  @override
  Widget build(BuildContext context) {
    if (!_statusChecked) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // _controlDeviceLocked may have changed (via onLiveStarted) since
    // _screens was built -- rebuild the locked flag into each action
    // screen without losing DashboardScreen's live state (IndexedStack
    // keeps it mounted).
    _buildScreens();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'ADMT4000 — ${_titles[_index]} — ${widget.host}:${widget.port}',
        ),
        backgroundColor: AppColors.background,
        actions: [
          // Reconnect only helps the rx()-poisoning lockout; in polling
          // mode or without a motor the lockout is structural, so
          // reconnecting can never re-enable the action tabs.
          if (_controlDeviceLocked && !_actionsUnsupported)
            IconButton(
              icon: _reconnecting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.lock_open, color: AppColors.accentOrange),
              tooltip: 'Reconnect (opens a fresh connection and re-enables'
                  ' Magnetic Reset / Power-down)',
              onPressed: _reconnecting ? null : _reconnect,
            ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Change connection',
            onPressed: () async {
              // Stop this session's bridge.exe before navigating away --
              // ConnectionScreen will spawn a new one, and two bridges
              // can't share the same port or serial connection.
              await widget.bridgeProcess.stop();
              if (!context.mounted) return;
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const ConnectionScreen()),
              );
            },
          ),
        ],
      ),
      body: IndexedStack(index: _index, children: _screens!),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onDestinationSelected,
        backgroundColor: AppColors.panel,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.speed), label: 'Live'),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Calibrate'),
          NavigationDestination(
            icon: Icon(Icons.refresh),
            label: 'Mag. Reset',
          ),
          NavigationDestination(
            icon: Icon(Icons.rotate_right),
            label: 'Motor Move',
          ),
          NavigationDestination(
            icon: Icon(Icons.power_settings_new),
            label: 'Power-down',
          ),
        ],
      ),
    );
  }
}
