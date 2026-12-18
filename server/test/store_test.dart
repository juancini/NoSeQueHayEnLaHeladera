import 'dart:convert';

import 'package:heladera_server/heladera_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('Google Play', () {
    late List<http.Request> asked;
    late http.Response Function(http.Request request) answer;
    late int connections;

    GooglePlay play() => GooglePlay(() async {
          connections++;
          return MockClient((request) async {
            asked.add(request);
            return answer(request);
          });
        });

    http.Response json(Object data, [int status = 200]) => http.Response(
          jsonEncode(data),
          status,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );

    /// As in Google's documentation of `purchases.subscriptionsv2`.
    Map<String, Object?> purchase({
      String state = 'SUBSCRIPTION_STATE_ACTIVE',
      String product = 'plan',
      String base = 'month',
      String? offer,
      String start = '2026-12-18T10:00:00.123Z',
      String? expiry = '2027-01-18T10:00:00.123Z',
      bool renews = true,
      bool accepted = true,
    }) =>
        {
          'kind': 'androidpublisher#subscriptionPurchaseV2',
          'startTime': start,
          'subscriptionState': state,
          'acknowledgementState': accepted
              ? 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED'
              : 'ACKNOWLEDGEMENT_STATE_PENDING',
          'externalAccountIdentifiers': {'obfuscatedExternalAccountId': 'tag'},
          'lineItems': [
            {
              'productId': product,
              if (expiry != null) 'expiryTime': expiry,
              'autoRenewingPlan': {if (renews) 'autoRenewEnabled': true},
              'offerDetails': {
                'basePlanId': base,
                if (offer != null) 'offerId': offer,
              },
            },
          ],
        };

    setUp(() {
      asked = [];
      connections = 0;
    });

    test('says what was bought, until when, and whose it is', () async {
      answer = (_) => json(purchase());
      final store = play();
      final bought = (await store.check('the token'))!;
      expect(bought.tag, 'tag');
      expect(bought.kind, PlanKind.month);
      expect(bought.until, DateTime.utc(2027, 1, 18, 10, 0, 0, 123));
      expect((bought.renews, bought.isAccepted), (true, true));
      expect(
        asked.single.url.path,
        '/androidpublisher/v3/applications/com.heladerapp/purchases/'
        'subscriptionsv2/tokens/the%20token',
      );
      await store.check('another');
      // Once is enough.
      expect(connections, 1);
    });

    test('tells apart a trial, a year, and what will not renew', () async {
      Future<StorePurchase> check(Map<String, Object?> data) async {
        answer = (_) => json(data);
        return (await play().check('token'))!;
      }

      final trial = await check(
        purchase(offer: 'trial', expiry: '2026-12-25T10:00:00Z'),
      );
      expect(trial.kind, PlanKind.trial);
      // The same purchase, once it was charged.
      expect((await check(purchase(offer: 'trial'))).kind, PlanKind.month);
      expect(
        (await check(purchase(base: 'year', accepted: false))).kind,
        PlanKind.year,
      );
      final cancelled = await check(
        purchase(state: 'SUBSCRIPTION_STATE_CANCELED', renews: false),
      );
      expect(cancelled.renews, isFalse);
      expect(cancelled.until, isNotNull);
      expect((await check(purchase(accepted: false))).isAccepted, isFalse);
    });

    test('a payment that has not arrived gives nothing yet', () async {
      answer = (_) =>
          json(purchase(state: 'SUBSCRIPTION_STATE_PENDING', expiry: null));
      expect((await play().check('token'))!.until, isNull);
      answer = (_) => json(
            purchase(state: 'SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED'),
          );
      expect(await play().check('token'), isNull);
    });

    test('what is not ours is nothing', () async {
      for (final data in [
        purchase(product: 'other'),
        purchase(base: 'week'),
        <String, Object?>{},
      ]) {
        answer = (_) => json(data);
        expect(await play().check('token'), isNull, reason: '$data');
      }
      for (final status in [400, 404, 410]) {
        answer = (_) => json({'error': {'code': status, 'message': 'x'}}, status);
        expect(await play().check('token'), isNull);
      }
      // But this says nothing about the purchase.
      for (final status in [401, 403, 429, 500, 503]) {
        answer = (_) => json({'error': {'code': status, 'message': 'x'}}, status);
        await expectLater(play().check('token'), throwsException);
      }
    });

    test('accepts it', () async {
      answer = (_) => http.Response('', 204, headers: {
            'content-type': 'application/json',
          });
      await play().accept('token');
      expect(asked.single.method, 'POST');
      expect(
        asked.single.url.path,
        '/androidpublisher/v3/applications/com.heladerapp/purchases/'
        'subscriptions/plan/tokens/token:acknowledge',
      );
    });
  });

  test('the pretend store gives a week, and then renews', () async {
    final start = DateTime(2026, 12, 18, 10);
    var now = start;
    final store = PretendStore(now: () => now);
    Future<(PlanKind, DateTime?)> check(String kind) async {
      final purchase = (await store.check(
        'pretend:$kind:${start.millisecondsSinceEpoch}:tag',
      ))!;
      expect((purchase.tag, purchase.renews), ('tag', true));
      return (purchase.kind, purchase.until);
    }

    final first = DateTime(2026, 12, 25, 10);
    expect(await check('month'), (PlanKind.trial, first));
    now = first;
    expect(await check('month'), (PlanKind.month, DateTime(2027, 1, 25, 10)));
    expect(await check('year'), (PlanKind.year, DateTime(2027, 12, 25, 10)));
    now = DateTime(2027, 3, 1);
    expect(await check('month'), (PlanKind.month, DateTime(2027, 3, 25, 10)));

    for (final token in ['', 'x', 'pretend:week:1:tag', 'pretend:month:x:tag']) {
      expect(await store.check(token), isNull, reason: token);
    }
  });
}
