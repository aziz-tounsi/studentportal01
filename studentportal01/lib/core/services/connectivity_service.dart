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

  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _periodicTimer;

  NetworkState _state = NetworkState.online;
  bool _isRecentlyRestored = false;
  bool _isChecking = false;
  DateTime? _lastOnlineTime;

  NetworkState get state => _state;
  bool get isOffline => _state != NetworkState.online;
  bool get isServerDown => _state == NetworkState.offlineServerDown;
  bool get isRecentlyRestored => _isRecentlyRestored;
  bool get isChecking => _isChecking;
  DateTime? get lastOnlineTime => _lastOnlineTime;

  ConnectivityService._() {
    _init();
  }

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
      _updateState(NetworkState.offlineNoInternet);
      return;
    }
    checkConnection();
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
        _updateState(NetworkState.offlineServerDown);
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
      _updateState(target);
      if (notifyCheckingProgress && !stateChanged) {
        notifyListeners();
      }
      return false;
    }
  }

  /// Call this when any Supabase or API call succeeds
  void reportNetworkSuccess() {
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
      _updateState(NetworkState.offlineServerDown);
    } else if (isClientOfflineIssue) {
      debugPrint('ConnectivityService: Network offline error detected -> $error');
      _updateState(NetworkState.offlineNoInternet);
    }
  }

  void _updateState(NetworkState newState) {
    if (_state == newState) return;

    final wasOffline = _state != NetworkState.online;
    _state = newState;

    if (wasOffline && newState == NetworkState.online) {
      _isRecentlyRestored = true;
      Timer(const Duration(milliseconds: 2600), () {
        _isRecentlyRestored = false;
        notifyListeners();
      });
    }

    _schedulePeriodicCheck();
    notifyListeners();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    _periodicTimer?.cancel();
    super.dispose();
  }
}
