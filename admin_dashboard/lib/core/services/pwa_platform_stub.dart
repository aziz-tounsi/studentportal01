import 'package:flutter/foundation.dart';

bool canInstallPwa() => false;

bool isStandalonePwa() => false;

Future<String> promptPwaInstall() async => 'unavailable';

Future<void> reloadForPwaUpdate() async {}

void registerPwaListener(VoidCallback onChanged) {}

void registerFocusOrWakeListener(VoidCallback onWake) {}
