import 'dart:io' show Platform;

class DeviceRuntimeInfo {
  final bool isDesktopApp;
  final String desktopName;
  final String? windowsUser;
  final String deviceLabel;
  final String appMode; // 'desktop_app', 'pwa', 'web'
  final String osName;
  final String browserName;

  const DeviceRuntimeInfo({
    required this.isDesktopApp,
    required this.desktopName,
    this.windowsUser,
    required this.deviceLabel,
    required this.appMode,
    required this.osName,
    required this.browserName,
  });
}

DeviceRuntimeInfo readDeviceRuntimeInfo() {
  var host = '';
  try {
    host = Platform.localHostname.trim();
  } catch (_) {}
  final os = () {
    try {
      return Platform.operatingSystem;
    } catch (_) {
      return 'desktop';
    }
  }();
  final desktopName = host.isNotEmpty ? host : 'Poste Local';
  final isWin = os.toLowerCase() == 'windows';
  return DeviceRuntimeInfo(
    isDesktopApp: isWin,
    desktopName: desktopName,
    windowsUser: null,
    deviceLabel: isWin ? '$desktopName (Talim)' : '$desktopName ($os)',
    appMode: isWin ? 'desktop_app' : 'web',
    osName: os,
    browserName: 'Native',
  );
}

void configureWebSessionLifecycleBeacon({
  String? url,
  String? anonKey,
  String? accessToken,
  String? sessionId,
}) {}
