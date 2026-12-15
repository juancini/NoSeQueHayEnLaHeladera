/// A request the server understood but won't do. The app explains [reason] to
/// the person, so it isn't a sentence.
class Refusal implements Exception {
  const Refusal(this.status, this.reason);

  final int status;
  final String reason;

  @override
  String toString() => 'Refusal($status, $reason)';
}
