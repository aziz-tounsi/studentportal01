import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import '../config/supabase_config.dart';

enum NetworkState {
  online,
  offlineNoInternet,
  offlineServerDown,
}

/// Service to monitor network connectivity and server reachability across mobile, desktop, and web.
class ConnectivityService extends ChangeNotifier with WidgetsBindingObserver {
  static ConnectivityService? _instance;
  static ConnectivityService get instance => _instance ??= ConnectivityService._();

  static const Duration offlineDebounceDuration = Duration(milliseconds: 3500);
  static const Duration restoredBannerDuration = Duration(milliseconds: 2400);

  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _periodicTimer;
  Timer? _offlineDebounceTimer;
  Timer? _restoredBannerTimer;

  NetworkState _state = NetworkState.online;
  NetworkState? _pendingOfflineState;
  bool _isRecentlyRestored = false;
  bool _isChecking = false;
  DateTime? _lastOnlineTime;

  NetworkState get state => _state;
  bool get isOffline => _state != NetworkState.online;
  bool get isServerDown => _state == NetworkState.offlineServerDown;
  bool get isRecentlyRestored => _isRecentlyRestored;
  bool get isChecking => _isChecking;
  DateTime? get lastOnlineTime => _lastOnlineTime;

  ConnectivityService._({bool autoInit = true}) : _autoInitRegistered = autoInit {
    if (autoInit) {
      _init();
    }
  }

  /// Exposed for unit tests to verify debounced state transitions without timers/HTTP.
  @visibleForTesting
  factory ConnectivityService.createForTest() =>
      ConnectivityService._(autoInit: false);

  void _init() {
    WidgetsBinding.instance.addObserver(this);
    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      _handleConnectivityResults(results);
    });

    // Initial check
    checkConnection();
    _schedulePeriodicCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      checkConnection();
    }
  }

  void _schedulePeriodicCheck() {
    _periodicTimer?.cancel();
    final interval = isOffline ? const Duration(seconds: 10) : const Duration(seconds: 30);
    _periodicTimer = Timer.periodic(interval, (_) {
      checkConnection();
    });
  }

  void _handleConnectivityResults(List<ConnectivityResult> results) {
    if (results.isNotEmpty && results.every((r) => r == ConnectivityResult.none)) {
      _scheduleOfflineTransition(NetworkState.offlineNoInternet);
      return;
    }
    checkConnection();
  }

  void _scheduleOfflineTransition(
    NetworkState target, {
    Duration? delay,
  }) {
    if (target == NetworkState.online) {
      _updateState(NetworkState.online);
      return;
    }
    if (_state == target) {
      _offlineDebounceTimer?.cancel();
      _offlineDebounceTimer = null;
      _pendingOfflineState = null;
      return;
    }
    // If already offline (e.g. switching between noInternet and serverDown), update directly.
    if (_state != NetworkState.online) {
      _updateState(target);
      return;
    }

    _pendingOfflineState = target;
    if (_offlineDebounceTimer?.isActive ?? false) {
      return;
    }
    _offlineDebounceTimer = Timer(delay ?? offlineDebounceDuration, () {
      final pending = _pendingOfflineState;
      _pendingOfflineState = null;
      _offlineDebounceTimer = null;
      if (pending != null && pending != NetworkState.online) {
        _updateState(pending);
      }
    });
  }

  void _cancelPendingOfflineTransition() {
    _offlineDebounceTimer?.cancel();
    _offlineDebounceTimer = null;
    _pendingOfflineState = null;
  }

  /// Exposed for unit testing of debounce & restored transitions.
  @visibleForTesting
  void scheduleOfflineForTest(
    NetworkState target, {
    Duration delay = offlineDebounceDuration,
  }) {
    _scheduleOfflineTransition(target, delay: delay);
  }

  /// Actively tests HTTP reachability to Supabase / internet
  Future<bool> checkConnection() async {
    if (_isChecking) return !isOffline;
    final notifyCheckingProgress = isOffline;
    _isChecking = true;
    if (notifyCheckingProgress) {
      notifyListeners();
    }

    try {
      final healthUri = Uri.parse('${SupabaseConfig.url}/auth/v1/health');
      final response = await http
          .get(
            healthUri,
            headers: {'apikey': SupabaseConfig.anonKey},
          )
          .timeout(const Duration(seconds: 4));

      if (response.statusCode < 500) {
        _isChecking = false;
        _cancelPendingOfflineTransition();
        _lastOnlineTime = DateTime.now();
        final stateChanged = _state != NetworkState.online;
        _updateState(NetworkState.online);
        if (notifyCheckingProgress && !stateChanged) {
          notifyListeners();
        }
        return true;
      } else {
        _isChecking = false;
        final stateChanged = _state != NetworkState.offlineServerDown;
        _scheduleOfflineTransition(NetworkState.offlineServerDown);
        if (notifyCheckingProgress && !stateChanged) {
          notifyListeners();
        }
        return false;
      }
    } catch (_) {
      NetworkState target = NetworkState.offlineNoInternet;
      try {
        final probe = await http
            .get(Uri.parse('https://1.1.1.1/cdn-cgi/trace'))
            .timeout(const Duration(seconds: 3));
        if (probe.statusCode >= 200 && probe.statusCode < 500) {
          target = NetworkState.offlineServerDown;
        }
      } catch (_) {}

      _isChecking = false;
      final stateChanged = _state != target;
      _scheduleOfflineTransition(target);
      if (notifyCheckingProgress && !stateChanged) {
        notifyListeners();
      }
      return false;
    }
  }

  /// Call this when any Supabase or API call succeeds
  void reportNetworkSuccess() {
    _cancelPendingOfflineTransition();
    if (_state != NetworkState.online) {
      _updateState(NetworkState.online);
    }
    _lastOnlineTime = DateTime.now();
  }

  /// Call this when an API call throws an error
  void reportNetworkError(dynamic error) {
    if (error == null) return;
    final errStr = error.toString().toLowerCase();

    final isServerDownIssue = errStr.contains('http status: 500') ||
        errStr.contains('http status: 502') ||
        errStr.contains('http status: 503') ||
        errStr.contains('http status: 504') ||
        errStr.contains('status code 5') ||
        errStr.contains('500 internal server error');

    final isClientOfflineIssue = errStr.contains('socketexception') ||
        errStr.contains('failed host lookup') ||
        errStr.contains('network is unreachable') ||
        errStr.contains('connection refused') ||
        errStr.contains('connection timed out') ||
        errStr.contains('timeoutexception') ||
        errStr.contains('handshakeexception') ||
        errStr.contains('connection reset') ||
        errStr.contains('connection abort');

    if (isServerDownIssue) {
      debugPrint('ConnectivityService: Server down error detected -> $error');
      _scheduleOfflineTransition(NetworkState.offlineServerDown);
    } else if (isClientOfflineIssue) {
      debugPrint('ConnectivityService: Network offline error detected -> $error');
      _scheduleOfflineTransition(NetworkState.offlineNoInternet);
    }
  }

  void _updateState(NetworkState newState) {
    if (_state == newState) return;

    final wasOffline = _state != NetworkState.online;
    _state = newState;

    if (newState != NetworkState.online) {
      _restoredBannerTimer?.cancel();
      _restoredBannerTimer = null;
      _isRecentlyRestored = false;
    } else if (wasOffline && newState == NetworkState.online) {
      _restoredBannerTimer?.cancel();
      _isRecentlyRestored = true;
      _restoredBannerTimer = Timer(restoredBannerDuration, () {
        _isRecentlyRestored = false;
        notifyListeners();
      });
    }

    _schedulePeriodicCheck();
    notifyListeners();
  }

  @override
  void dispose() {
    if (_autoInitRegistered) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _subscription?.cancel();
    _periodicTimer?.cancel();
    _offlineDebounceTimer?.cancel();
    _restoredBannerTimer?.cancel();
    super.dispose();
  }

  final bool _autoInitRegistered;
}
