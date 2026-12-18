import 'package:flutter/widgets.dart';

/// A way of paying for the plan, as the store sells it.
class PlanOffer {
  const PlanOffer({
    required this.kind,
    required this.price,
    required this.amount,
    this.trialDays = 0,
  });

  /// `month` or `year`.
  final String kind;

  /// As the store writes it, with its currency.
  final String price;

  /// The same as a number, only to compare one with the other.
  final double amount;

  /// None for who already had their trial.
  final int trialDays;
}

enum StoreEventKind {
  bought,

  /// The payment is on its way, like one in cash.
  pending,
  cancelled,
  failed,
}

/// What happened with a purchase. Only what was bought has a [token].
typedef StoreEvent = ({StoreEventKind kind, String? token});

/// Who charges, seen from the app: Google Play, or a pretend one.
///
/// The window to pay is theirs, and so is everything about the card. The app only
/// gets a token, that means nothing until the server asks the store about it.
abstract interface class PlanStore {
  Future<List<PlanOffer>> offers();

  /// Opens their window. What happens arrives in [events], maybe much later. The
  /// store keeps [tag] with the purchase, to know whose it is.
  Future<void> buy(
    BuildContext context,
    PlanOffer offer, {
    required String tag,
  });

  Stream<StoreEvent> get events;

  /// Says again, in [events], what was bought and never reached [finish].
  Future<void> repeat();

  /// Once the server has it, there is nothing left to do with [token].
  Future<void> finish(String token);

  /// Opens where a subscription is cancelled or changed.
  Future<void> manage(BuildContext context);
}
