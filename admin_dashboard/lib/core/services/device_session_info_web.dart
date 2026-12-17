import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'device_session_info_stub.dart';

String _readJsString(JSObject obj, String key) {
  try {
    if (!obj.has(key)) return '';
    final val = obj[key];
    if (val != null && val.isA<JSString>()) {
      return (val as JSString).toDart;
    }
  } catch (_) {}
  return '';
}

bool _readJsBool(JSObject obj, String key) {
  try {
    if (!obj.has(key)) return false;
    final val = obj[key];
    if (val != null && val.isA<JSBoolean>()) {
      return (val as JSBoolean).toDart;
    }
  } catch (_) {}
  return false;
}

DeviceRuntimeInfo readDeviceRuntimeInfo() {
  try {
    if (globalContext.has('__getTalimDeviceInfo')) {
      final raw = globalContext.callMethod<JSAny?>('__getTalimDeviceInfo'.toJS);
      if (raw != null && raw.isA<JSObject>()) {
        final obj = raw as JSObject;
        final isDesktop = _readJsBool(obj, 'isDesktopApp');
        final desktopName = _readJsString(obj, 'desktopName');
        final windowsUser = _readJsString(obj, 'windowsUser');
        final deviceLabel = _readJsString(obj, 'deviceLabel');
        final appMode = _readJsString(obj, 'appMode');
        final osName = _readJsString(obj, 'osName');
        final browserName = _readJsString(obj, 'browserName');
        return DeviceRuntimeInfo(
          isDesktopApp: isDesktop,
          desktopName: desktopName.isNotEmpty ? desktopName : 'Poste Web',
          windowsUser: windowsUser.isNotEmpty ? windowsUser : null,
          deviceLabel: deviceLabel.isNotEmpty ? deviceLabel : desktopName,
          appMode: appMode.isNotEmpty ? appMode : 'web',
          osName: osName.isNotEmpty ? osName : 'Web',
          browserName: browserName.isNotEmpty ? browserName : 'Navigateur',
        );
      }
    }
  } catch (_) {}

  return const DeviceRuntimeInfo(
    isDesktopApp: false,
    desktopName: 'Navigateur Web',
    deviceLabel: 'Navigateur Web',
    appMode: 'web',
    osName: 'Web',
    browserName: 'Navigateur',
  );
}

void configureWebSessionLifecycleBeacon({
  String? url,
  String? anonKey,
  String? accessToken,
  String? sessionId,
}) {
  try {
    if (!globalContext.has('__configureSessionLifecycle')) return;
    if (url == null ||
        anonKey == null ||
        accessToken == null ||
        sessionId == null) {
      globalContext.callMethod<JSAny?>(
        '__configureSessionLifecycle'.toJS,
        null,
      );
      return;
    }
    final payload = <String, Object?>{
      'url': url,
      'anonKey': anonKey,
      'accessToken': accessToken,
      'sessionId': sessionId,
    }.jsify();
    globalContext.callMethod<JSAny?>(
      '__configureSessionLifecycle'.toJS,
      payload,
    );
  } catch (_) {}
}
