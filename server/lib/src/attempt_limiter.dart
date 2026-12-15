/// Stops whoever keeps trying codes, by network address.
class AttemptLimiter {
  AttemptLimiter({DateTime Function() now = DateTime.now}) : _now = now;

  static const maxFailures = 20;
  static const window = Duration(minutes: 10);

  final DateTime Function() _now;
  final Map<String, List<DateTime>> _failures = {};

  bool isBlocked(String address) {
    _forgetOld();
    return (_failures[address]?.length ?? 0) >= maxFailures;
  }

  void addFailure(String address) =>
      _failures.putIfAbsent(address, () => []).add(_now());

  void _forgetOld() {
    final start = _now().subtract(window);
    for (final times in _failures.values) {
      times.removeWhere((time) => time.isBefore(start));
    }
    _failures.removeWhere((_, times) => times.isEmpty);
  }
}
