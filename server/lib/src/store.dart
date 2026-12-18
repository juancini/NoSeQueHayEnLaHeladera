import 'dart:convert';

import 'package:googleapis/androidpublisher/v3.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;

import 'plans.dart';

/// A subscription, as the store says that it is now.
class StorePurchase {
  const StorePurchase({
    required this.tag,
    required this.kind,
    required this.until,
    required this.renews,
    this.isAccepted = true,
  });

  /// Whose it is: what the app said when it was bought. See [Plans.tagOf].
  final String? tag;
  final PlanKind kind;

  /// Null while the payment is on its way, like one in cash.
  final DateTime? until;

  /// Whether it will be charged again.
  final bool renews;

  /// Whether [Store.accept] was called.
  final bool isAccepted;
}

/// Who charges. It only knows about purchases: what they are for is for [Plans].
abstract interface class Store {
  /// What was bought with [token], or null when it is of nothing.
  Future<StorePurchase?> check(String token);

  /// Says that the person got what they paid for. Without this, the store gives
  /// the money back after some days.
  Future<void> accept(String token);
}

/// For trying it without money: it believes any purchase of the app's pretend
/// store. Whoever reads this can have a plan, so it is never for a server online.
class PretendStore implements Store {
  const PretendStore({DateTime Function() now = DateTime.now}) : _now = now;

  static const _trial = Duration(days: 7);

  final DateTime Function() _now;

  /// The token has it all: `pretend:month:<when, in milliseconds>:<tag>`.
  @override
  Future<StorePurchase?> check(String token) async {
    if (token.split(':')
        case ['pretend', final name && ('month' || 'year'), final millis, final tag]
        when int.tryParse(millis) != null) {
      final start = DateTime.fromMillisecondsSinceEpoch(int.parse(millis));
      var until = start.add(_trial);
      if (_now().isBefore(until)) {
        return StorePurchase(
          tag: tag,
          kind: PlanKind.trial,
          until: until,
          renews: true,
        );
      }
      final months = name == 'year' ? 12 : 1;
      final first = until;
      for (var i = 1; !_now().isBefore(until); i++) {
        until = DateTime(
          first.year,
          first.month + i * months,
          first.day,
          first.hour,
          first.minute,
        );
      }
      return StorePurchase(
        tag: tag,
        kind: PlanKind.values.byName(name),
        until: until,
        renews: true,
      );
    }
    return null;
  }

  @override
  Future<void> accept(String token) async {}
}

/// Google Play.
///
/// There has to be one subscription there, [productId], with two base plans,
/// `month` and `year`.
class GooglePlay implements Store {
  /// [connect] is called the first time that it is needed, so that the server can
  /// start even if Google doesn't answer.
  GooglePlay(this._connect);

  /// With the key of a service account that can see the purchases, in JSON.
  factory GooglePlay.withKey(String key) {
    final credentials =
        ServiceAccountCredentials.fromJson(jsonDecode(key) as Object);
    return GooglePlay(
      () => clientViaServiceAccount(
        credentials,
        [AndroidPublisherApi.androidpublisherScope],
      ),
    );
  }

  static const packageName = 'com.heladerapp';
  static const productId = 'plan';

  /// A trial is a week. Anything that ends later than this was paid.
  static const _longestTrial = Duration(days: 8);

  final Future<http.Client> Function() _connect;
  AndroidPublisherApi? _api;

  Future<PurchasesResource> get _purchases async =>
      (_api ??= AndroidPublisherApi(await _connect())).purchases;

  @override
  Future<StorePurchase?> check(String token) async {
    final SubscriptionPurchaseV2 purchase;
    try {
      purchase =
          await (await _purchases).subscriptionsv2.get(packageName, token);
    } on DetailedApiRequestError catch (error) {
      // It was never one, or it is so old that Google forgot it.
      if (error.status case 400 || 404 || 410) return null;
      rethrow;
    }
    final item = purchase.lineItems
        ?.where((item) => item.productId == productId)
        .firstOrNull;
    final kind = switch (item?.offerDetails?.basePlanId) {
      'month' => PlanKind.month,
      'year' => PlanKind.year,
      _ => null,
    };
    if (item == null || kind == null) return null;
    final isPending = switch (purchase.subscriptionState) {
      'SUBSCRIPTION_STATE_PENDING' => true,
      'SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED' => null,
      _ => false,
    };
    if (isPending == null) return null;
    final until = isPending ? null : DateTime.tryParse(item.expiryTime ?? '');
    final start = DateTime.tryParse(purchase.startTime ?? '');
    final isTrial = item.offerDetails?.offerId != null &&
        until != null &&
        start != null &&
        until.difference(start) <= _longestTrial;
    return StorePurchase(
      tag: purchase.externalAccountIdentifiers?.obfuscatedExternalAccountId,
      kind: isTrial ? PlanKind.trial : kind,
      until: until,
      renews: item.autoRenewingPlan?.autoRenewEnabled ?? false,
      isAccepted: purchase.acknowledgementState ==
          'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED',
    );
  }

  @override
  Future<void> accept(String token) async =>
      (await _purchases).subscriptions.acknowledge(
            SubscriptionPurchasesAcknowledgeRequest(),
            packageName,
            productId,
            token,
          );
}
