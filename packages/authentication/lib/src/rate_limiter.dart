/// Sliding-window rate limiter with temporary lockout after repeated
/// failures. Used to slow down brute force attempts on pairing and auth.
class RateLimiter {
  RateLimiter({
    this.maxAttempts = 10,
    this.window = const Duration(minutes: 1),
    this.lockout = const Duration(minutes: 5),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final int maxAttempts;
  final Duration window;
  final Duration lockout;
  final DateTime Function() _now;

  final Map<String, List<DateTime>> _attempts = {};
  final Map<String, DateTime> _lockedUntil = {};

  bool isBlocked(String key) {
    final until = _lockedUntil[key];
    if (until == null) return false;
    if (_now().isBefore(until)) return true;
    _lockedUntil.remove(key);
    _attempts.remove(key);
    return false;
  }

  Duration? retryAfter(String key) {
    final until = _lockedUntil[key];
    if (until == null) return null;
    final remaining = until.difference(_now());
    return remaining.isNegative ? null : remaining;
  }

  /// Records one attempt. Returns false when the attempt must be rejected
  /// because the key is blocked or just hit the limit.
  bool tryAcquire(String key) {
    if (isBlocked(key)) return false;
    final now = _now();
    final list = _attempts.putIfAbsent(key, () => []);
    list.removeWhere((t) => now.difference(t) > window);
    if (list.length >= maxAttempts) {
      _lockedUntil[key] = now.add(lockout);
      return false;
    }
    list.add(now);
    return true;
  }

  void recordFailure(String key) {
    final now = _now();
    final list = _attempts.putIfAbsent(key, () => []);
    list.removeWhere((t) => now.difference(t) > window);
    list.add(now);
    if (list.length >= maxAttempts) {
      _lockedUntil[key] = now.add(lockout);
    }
  }

  void reset(String key) {
    _attempts.remove(key);
    _lockedUntil.remove(key);
  }

  void clear() {
    _attempts.clear();
    _lockedUntil.clear();
  }

  int _prune() {
    final now = _now();
    _lockedUntil.removeWhere((_, until) => !now.isBefore(until));
    _attempts.removeWhere((_, list) {
      list.removeWhere((t) => now.difference(t) > window);
      return list.isEmpty;
    });
    return _attempts.length;
  }

  /// Drops stale entries. Call periodically to bound memory.
  void prune() {
    _prune();
  }
}
