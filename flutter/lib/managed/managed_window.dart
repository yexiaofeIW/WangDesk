import 'dart:ui' show Size;

import 'package:window_manager/window_manager.dart';

const Size kManagedCompactWindowSize = Size(380, 680);
const Size kManagedSettingsWindowSize = Size(900, 700);

Future<void> enterManagedSettingsWindow() async {
  await windowManager.setSize(kManagedSettingsWindowSize,
      ignoreDevicePixelRatio: true);
  await windowManager.center();
}

Future<void> leaveManagedSettingsWindow() async {
  await windowManager.setSize(kManagedCompactWindowSize,
      ignoreDevicePixelRatio: true);
  await windowManager.center();
}
