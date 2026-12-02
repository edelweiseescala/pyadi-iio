// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Result of tailing a job's log stream: a new line, a new live result (e.g.
/// one sample of a growing chart), or the final done/error status.
class JobEvent {
  final String? line;
  final bool hasResult;
  final dynamic result;
  final bool done;
  final String? status;
  final String? error;
  final List<dynamic>? results;

  JobEvent.line(this.line)
      : hasResult = false,
        result = null,
        done = false,
        status = null,
        error = null,
        results = null;

  JobEvent.result(this.result)
      : hasResult = true,
        line = null,
        done = false,
        status = null,
        error = null,
        results = null;

  JobEvent.done(this.status, this.error, [this.results])
      : hasResult = false,
        result = null,
        done = true,
        line = null;
}

/// Starts and tails admt4000_bridge.py's long-running action jobs
/// (calibration, magnetic reset, motor move, power-down). Only one job
/// runs on the bridge at a time; starting a second while one is active
/// returns HTTP 409.
class ActionClient {
  final String host;
  final int port;

  ActionClient({required this.host, required this.port});

  Future<String> _startJob(String path, Map<String, dynamic> body) async {
    final resp = await http
        .post(
          Uri.http('$host:$port', path),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 10));

    if (resp.statusCode == 409) {
      throw Exception('Another action is already running on the bridge');
    }
    if (resp.statusCode >= 400) {
      throw Exception('Failed to start job: ${resp.body}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return data['job_id'] as String;
  }

  Future<String> startCalibration(Map<String, dynamic> params) =>
      _startJob('/actions/calibration', params);

  Future<String> startMagneticReset(Map<String, dynamic> params) =>
      _startJob('/actions/magnetic_reset', params);

  Future<String> startTmc5240Move(Map<String, dynamic> params) =>
      _startJob('/actions/tmc5240_move', params);

  Future<String> startPowerdown(Map<String, dynamic> params) =>
      _startJob('/actions/powerdown', params);

  /// Tails a job's log lines, emitting a final done/error event when the
  /// bridge reports the job has finished.
  Stream<JobEvent> tailJob(String jobId) {
    final controller = StreamController<JobEvent>();
    final channel = WebSocketChannel.connect(
      Uri.parse('ws://$host:$port/jobs/$jobId/stream'),
    );

    channel.stream.listen(
      (event) {
        final data = jsonDecode(event as String) as Map<String, dynamic>;
        if (data.containsKey('line')) {
          controller.add(JobEvent.line(data['line'] as String));
        } else if (data.containsKey('result')) {
          controller.add(JobEvent.result(data['result']));
        } else if (data['done'] == true) {
          controller.add(
            JobEvent.done(
              data['status'] as String?,
              data['error'] as String?,
              data['results'] as List<dynamic>?,
            ),
          );
          controller.close();
        } else if (data.containsKey('error')) {
          controller.add(JobEvent.done('error', data['error'] as String?));
          controller.close();
        }
      },
      onError: (Object e) {
        controller.add(JobEvent.done('error', e.toString()));
        controller.close();
      },
      onDone: () => controller.close(),
    );

    return controller.stream;
  }
}
