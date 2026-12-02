// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Spawns and owns the bundled admt4000_bridge.py, frozen to bridge.exe by
/// scripts/build_bridge.ps1 and copied next to admt4000_dashboard.exe (see
/// windows/CMakeLists.txt) -- so the whole app, bridge included, ships as
/// one Release\ folder with no separate Python install required.
///
/// Windows only: bridge.exe is a native Windows binary, and this is the
/// only platform this app currently targets for the bundled-bridge flow.
class BridgeProcess {
  static const _host = '127.0.0.1';
  static const _port = 8765;

  Process? _process;
  final _stderrLines = <String>[];
  StreamSubscription<String>? _stderrSub;
  StreamSubscription<String>? _stdoutSub;

  String get host => _host;
  int get port => _port;

  /// Lines captured from bridge.exe's stderr, most recent last -- surfaced
  /// to the user if startup fails (e.g. "No device found with name
  /// admt_evb" for a wrong --mode/--uri combination).
  List<String> get stderrTail => List.unmodifiable(_stderrLines);

  String _resolveBridgeExe() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return '$exeDir${Platform.pathSeparator}bridge${Platform.pathSeparator}bridge.exe';
  }

  /// Starts bridge.exe with the given IIO URI and mode ("buffered" |
  /// "polling"), always bound to 127.0.0.1 -- the Flutter app only ever
  /// talks to its own locally-spawned bridge, never a remote one.
  ///
  /// Throws if bridge.exe can't be found or fails to start as a process.
  /// Does NOT wait for the bridge to be ready to serve requests -- call
  /// [waitUntilReady] after this returns.
  Future<void> start({required String uri, required String mode}) async {
    await stop();
    _stderrLines.clear();

    final exePath = _resolveBridgeExe();
    if (!File(exePath).existsSync()) {
      throw BridgeProcessException(
        'Bundled bridge.exe not found at:\n$exePath\n\n'
        'Run scripts\\build_bridge.ps1 and rebuild the Flutter app.',
      );
    }

    _process = await Process.start(exePath, [
      '--uri',
      uri,
      '--mode',
      mode,
      '--host',
      _host,
      '--port',
      '$_port',
    ]);

    _stdoutSub = _process!.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((_) {}); // Bridge logs go to stdout; nothing to surface here.

    _stderrSub = _process!.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      _stderrLines.add(line);
      if (_stderrLines.length > 200) {
        _stderrLines.removeAt(0);
      }
    });
  }

  /// Polls the bridge's /status endpoint until it responds or [timeout]
  /// elapses. Returns once the bridge is reachable; throws
  /// [BridgeProcessException] (including the captured stderr tail) if the
  /// process exits before becoming ready, or if the timeout is hit.
  ///
  /// 45s default: on a machine where matplotlib has never run before (a
  /// fresh user profile, or right after distributing this app), bridge.exe
  /// blocks on a one-time "Matplotlib is building the font cache" step
  /// during its own startup imports (admt4000_app.py imports
  /// matplotlib.pyplot for the Tkinter app's plotting, even though the
  /// headless bridge never plots) before it even reaches Uvicorn -- this
  /// was observed taking long enough to blow through a 15s timeout while
  /// the bridge was, in fact, starting up successfully.
  Future<void> waitUntilReady({
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final process = _process;
    if (process == null) {
      throw BridgeProcessException('Bridge process was not started.');
    }

    final deadline = DateTime.now().add(timeout);
    final exitFuture = process.exitCode;

    while (DateTime.now().isBefore(deadline)) {
      // If the process has already exited, stop polling and report why.
      final exited = await exitFuture.timeout(
        const Duration(milliseconds: 1),
        onTimeout: () => -1,
      );
      if (exited != -1) {
        throw BridgeProcessException(
          'bridge.exe exited early (code $exited).',
          stderrTail: stderrTail,
        );
      }

      if (await _probeStatus()) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    throw BridgeProcessException(
      'Timed out waiting for the bridge to start.',
      stderrTail: stderrTail,
    );
  }

  Future<bool> _probeStatus() async {
    try {
      final client = HttpClient();
      final req = await client
          .getUrl(Uri.http('$_host:$_port', '/status'))
          .timeout(const Duration(seconds: 2));
      final resp = await req.close().timeout(const Duration(seconds: 2));
      await resp.drain<void>();
      client.close();
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _requestShutdown() async {
    try {
      final client = HttpClient();
      final req = await client
          .postUrl(Uri.http('$_host:$_port', '/shutdown'))
          .timeout(const Duration(seconds: 2));
      // /shutdown may wait up to 5s for a running job to release the device.
      final resp = await req.close().timeout(const Duration(seconds: 7));
      await resp.drain<void>();
      client.close();
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Terminates the bridge process, if running. Safe to call multiple times
  /// or when no process was ever started.
  Future<void> stop() async {
    final process = _process;
    _process = null;
    try {
      await _terminate(process);
    } finally {
      // Only stop draining stdout/stderr once the process is gone, so a
      // shutting-down bridge never blocks writing logs to a full pipe.
      await _stdoutSub?.cancel();
      await _stderrSub?.cancel();
      _stdoutSub = null;
      _stderrSub = null;
    }
  }

  Future<void> _terminate(Process? process) async {
    if (process != null) {
      // Ask the bridge to close its device connection and exit on its own
      // first. Force-killing it leaves the board (confirmed on the ADIN1110
      // Ethernet firmware) holding the dead connection, so the next bridge
      // fails with "No device found" -- e.g. Change connection, then
      // Calibration fails.
      if (await _requestShutdown()) {
        final code = await process.exitCode.timeout(
          const Duration(seconds: 8),
          onTimeout: () => -1,
        );
        if (code != -1) return;
      }
      // Fallback: bridge.exe is a PyInstaller --onefile binary: the PID Process.start
      // returns is a bootloader that unpacks itself and launches the real
      // interpreter as a CHILD process. process.kill() only terminates that
      // bootloader -- the actual bridge (holding the serial port and the
      // HTTP/WebSocket server) survives as an orphan, confirmed via
      // Get-CimInstance Win32_Process showing two bridge.exe PIDs in a
      // parent-child relationship. `taskkill /T` kills the whole tree.
      try {
        final result = await Process.run('taskkill', [
          '/T',
          '/F',
          '/PID',
          '${process.pid}',
        ]);
        if (result.exitCode != 0) {
          process.kill(ProcessSignal.sigkill);
        }
      } catch (_) {
        process.kill(ProcessSignal.sigkill);
      }
      await process.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () => -1,
      );
    }
  }
}

class BridgeProcessException implements Exception {
  final String message;
  final List<String> stderrTail;

  BridgeProcessException(this.message, {this.stderrTail = const []});

  @override
  String toString() {
    if (stderrTail.isEmpty) return message;
    return '$message\n\n${stderrTail.join('\n')}';
  }
}
