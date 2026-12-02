// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/reading.dart';

/// Talks to admt4000_bridge.py over HTTP/WebSocket. No hardware access
/// happens in Dart — the Python bridge owns the libiio connection.
class BridgeClient {
  final String host;
  final int port;

  WebSocketChannel? _channel;
  StreamController<Reading>? _controller;
  StreamController<String>? _errorController;

  BridgeClient({required this.host, required this.port});

  Uri get _wsUri => Uri.parse('ws://$host:$port/stream?interval_ms=200');

  /// One-shot status check, e.g. before connecting the live stream.
  Future<Map<String, dynamic>> fetchStatus() async {
    final resp = await http
        .get(Uri.http('$host:$port', '/status'))
        .timeout(const Duration(seconds: 5));
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  /// Ask the bridge to (re)connect to a different IIO URI (e.g. a COM port).
  Future<Map<String, dynamic>> connectDevice(String uri) async {
    final resp = await http
        .post(
          Uri.http('$host:$port', '/connect'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'uri': uri}),
        )
        .timeout(const Duration(seconds: 10));
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  /// Live reading stream. Errors from the bridge (e.g. device not
  /// connected) are surfaced on [errors] rather than closing the stream.
  Stream<Reading> get readings {
    _controller ??= StreamController<Reading>.broadcast(
      onListen: _connect,
      onCancel: dispose,
    );
    return _controller!.stream;
  }

  Stream<String> get errors {
    _errorController ??= StreamController<String>.broadcast();
    return _errorController!.stream;
  }

  void _connect() {
    _channel = WebSocketChannel.connect(_wsUri);
    _channel!.stream.listen(
      (event) {
        final data = jsonDecode(event as String) as Map<String, dynamic>;
        if (data.containsKey('error')) {
          _errorController?.add(data['error'] as String);
        } else {
          _controller?.add(Reading.fromJson(data));
        }
      },
      onError: (Object e) => _errorController?.add(e.toString()),
      onDone: () => _errorController?.add('Disconnected from bridge'),
    );
  }

  /// Closes the WebSocket without tearing down the readings/errors streams,
  /// so [resume] can reopen it later. Use this when the Live tab becomes
  /// hidden (e.g. the user switched to an action tab) so the bridge's
  /// device isn't being polled while a job needs exclusive access to it.
  void pause() {
    _channel?.sink.close();
    _channel = null;
  }

  /// Reopens the WebSocket after [pause], if the readings stream still has
  /// listeners. No-op if already connected or never started.
  void resume() {
    if (_channel == null && _controller != null) {
      _connect();
    }
  }

  /// Full teardown — closes the WebSocket and releases the streams. Use
  /// when the owning widget itself is being destroyed, not just hidden.
  void dispose() {
    _channel?.sink.close();
    _channel = null;
    _controller?.close();
    _controller = null;
    _errorController?.close();
    _errorController = null;
  }
}
