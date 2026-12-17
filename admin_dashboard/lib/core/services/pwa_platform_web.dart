import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:flutter/foundation.dart';

bool _readBoolGlobal(String fnName) {
  try {
    if (!globalContext.has(fnName)) return false;
    final res = globalContext.callMethod<JSAny?>(fnName.toJS);
    if (res != null && res.isA<JSBoolean>()) {
      return (res as JSBoolean).toDart;
    }
  } catch (_) {}
  return false;
}

bool canInstallPwa() => _readBoolGlobal('__canInstallPwa');

bool isStandalonePwa() => _readBoolGlobal('__isStandalonePwa');

Future<String> promptPwaInstall() async {
  try {
    if (!globalContext.has('__promptPwaInstall')) return 'unavailable';
    final promise = globalContext.callMethod<JSPromise<JSString>>('__promptPwaInstall'.toJS);
    final result = await promise.toDart;
    return result.toDart;
  } catch (_) {
    return 'dismissed';
  }
}

Future<void> reloadForPwaUpdate() async {
  try {
    if (globalContext.has('__reloadForPwaUpdate')) {
      final promise = globalContext.callMethod<JSPromise<JSAny?>>('__reloadForPwaUpdate'.toJS);
      await promise.toDart;
    }
  } catch (_) {}
}

void registerPwaListener(VoidCallback onChanged) {
  try {
    if (globalContext.has('__onPwaChange')) {
      globalContext.callMethod<JSAny?>('__onPwaChange'.toJS, (() => onChanged()).toJS);
    }
  } catch (_) {}
}

void registerFocusOrWakeListener(VoidCallback onWake) {
  try {
    if (globalContext.has('__onAppFocusOrWake')) {
      globalContext.callMethod<JSAny?>('__onAppFocusOrWake'.toJS, (() => onWake()).toJS);
    }
  } catch (_) {}
}
