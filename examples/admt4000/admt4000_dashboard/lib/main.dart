// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

import 'screens/connection_screen.dart';
import 'theme.dart';

void main() {
  runApp(const Admt4000DashboardApp());
}

class Admt4000DashboardApp extends StatelessWidget {
  const Admt4000DashboardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ADMT4000 Dashboard',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const ConnectionScreen(),
    );
  }
}
