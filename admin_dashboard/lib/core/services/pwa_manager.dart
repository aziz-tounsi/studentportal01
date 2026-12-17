import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'pwa_platform_stub.dart' if (dart.library.js_interop) 'pwa_platform_web.dart' as pwa_impl;

class PwaState {
  final String? currentVersion;
  final String? latestVersion;
  final bool updateAvailable;
  final bool canInstall;
  final bool isStandalone;
  final bool isChecking;

  const PwaState({
    this.currentVersion,
    this.latestVersion,
    this.updateAvailable = false,
    this.canInstall = false,
    this.isStandalone = false,
    this.isChecking = false,
  });

  PwaState copyWith({
    String? currentVersion,
    String? latestVersion,
    bool? updateAvailable,
    bool? canInstall,
    bool? isStandalone,
    bool? isChecking,
  }) {
    return PwaState(
      currentVersion: currentVersion ?? this.currentVersion,
      latestVersion: latestVersion ?? this.latestVersion,
      updateAvailable: updateAvailable ?? this.updateAvailable,
      canInstall: canInstall ?? this.canInstall,
      isStandalone: isStandalone ?? this.isStandalone,
      isChecking: isChecking ?? this.isChecking,
    );
  }
}

final pwaManagerProvider = NotifierProvider<PwaManager, PwaState>(PwaManager.new);

class PwaManager extends Notifier<PwaState> {
  Timer? _pollTimer;
  PwaState _current = const PwaState();

  void _emit(PwaState next) {
    _current = next;
    try {
      state = next;
    } catch (_) {}
  }

  @override
  PwaState build() {
    _current = PwaState(
      canInstall: kIsWeb && pwa_impl.canInstallPwa(),
      isStandalone: kIsWeb && pwa_impl.isStandalonePwa(),
    );

    if (kIsWeb) {
      pwa_impl.registerPwaListener(() {
        _emit(_current.copyWith(
          canInstall: pwa_impl.canInstallPwa(),
          isStandalone: pwa_impl.isStandalonePwa(),
        ));
      });
      pwa_impl.registerFocusOrWakeListener(() {
        unawaited(checkForUpdates(silent: true));
      });
      Future.microtask(() => checkForUpdates(silent: true));
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(
        const Duration(minutes: 3),
        (_) => checkForUpdates(silent: true),
      );
      ref.onDispose(() => _pollTimer?.cancel());
    }

    return _current;
  }

  Future<bool> checkForUpdates({bool silent = false}) async {
    if (!kIsWeb) return false;
    if (!silent) {
      _emit(_current.copyWith(isChecking: true));
    }
    try {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final uri = Uri.base.resolve('version.json?ts=$ts');
      final response = await http.get(
        uri,
        headers: const {'Cache-Control': 'no-cache'},
      );
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final v = decoded['version']?.toString() ?? '1.0.0';
          final b = decoded['build_number']?.toString() ?? '1';
          final tag = '$v+$b';
          final baseline = _current.currentVersion;
          if (baseline == null) {
            _emit(_current.copyWith(
              currentVersion: tag,
              latestVersion: tag,
              updateAvailable: false,
              isChecking: false,
              canInstall: pwa_impl.canInstallPwa(),
              isStandalone: pwa_impl.isStandalonePwa(),
            ));
            return false;
          }
          final hasUpdate = tag != baseline;
          _emit(_current.copyWith(
            latestVersion: tag,
            updateAvailable: hasUpdate,
            isChecking: false,
            canInstall: pwa_impl.canInstallPwa(),
            isStandalone: pwa_impl.isStandalonePwa(),
          ));
          return hasUpdate;
        }
      }
    } catch (_) {}
    _emit(_current.copyWith(isChecking: false));
    return false;
  }

  Future<String> installOnPc() async {
    if (!kIsWeb) return 'unavailable';
    final outcome = await pwa_impl.promptPwaInstall();
    _emit(_current.copyWith(
      canInstall: pwa_impl.canInstallPwa(),
      isStandalone: pwa_impl.isStandalonePwa(),
    ));
    return outcome;
  }

  Future<void> applyUpdateNow() async {
    if (!kIsWeb) return;
    await pwa_impl.reloadForPwaUpdate();
  }
}
