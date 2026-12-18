import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/sticker_svg.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_drawing.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/providers/grocery_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_shine.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_view.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/member.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/repositories/household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/widgets/member_avatar.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/widgets/people_section.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/presentation/providers/sync_providers.dart';

final _face = StickerDrawing([
  StickerShape.fromPoints(
    const [Offset(50, 50), Offset(250, 50), Offset(250, 250), Offset(50, 250)],
    color: const Color(0xFFE53935),
    strokeWidth: 6,
    filled: true,
  ),
]);

class _Households implements HouseholdRepository {
  final List<Uint8List> drawings = [];
  final List<String> removed = [];

  @override
  Future<void> updateMyDrawing(Uint8List stickerSvg) async =>
      drawings.add(stickerSvg);

  @override
  Future<void> removeMember(String id) async => removed.add(id);

  @override
  Future<Household?> current() async =>
      const Household(id: 'home', name: 'Casa');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Account implements AccountSync {
  _Account(this.state);

  final List<(String, String)> removed = [];

  /// Thrown by the next request, if any.
  Object? problem;

  @override
  final AccountState state;

  @override
  Future<void> removeFromHome(String homeId, String memberId) async {
    if (problem case final problem?) throw problem;
    removed.add((homeId, memberId));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Server implements ServerSync {
  _Server(this.state);

  @override
  final ServerState state;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Has the drawing of Ana, without files.
class _Drawings implements DrawingImageStorage {
  @override
  Future<Uint8List?> read(String? imageSrc) async => switch (imageSrc) {
        'ana' => StickerSvg.encode(_face),
        'shiny' => StickerSvg.encode(
            _face.withEffects(StickerEffects.standard),
          ),
        _ => null,
      };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const ana = Member(id: 'a', name: 'Ana', imageSrc: 'ana', isMe: true);
  const anaUndrawn = Member(id: 'a', name: 'Ana', isMe: true);
  const beto = Member(id: 'b', name: 'Beto');

  Future<(_Households, List<String>)> open(
    WidgetTester tester,
    List<Member> members, {
    Size size = const Size(400, 900),
    AccountSync? account,
    ServerPhase? server,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final households = _Households();
    final invites = <String>[];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(households),
          drawingImageStorageProvider.overrideWithValue(_Drawings()),
          membersProvider.overrideWith((ref) => Stream.value(members)),
          accountSyncProvider.overrideWithValue(account),
          serverSyncProvider.overrideWithValue(
            server == null ? null : _Server(ServerState(server)),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PeopleSection(onInvite: () => invites.add('invite')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (households, invites);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('shows everyone with their drawing, or their initial',
      (tester) async {
    final (_, invites) = await open(tester, const [ana, beto]);
    expect(find.byType(MemberAvatar), findsNWidgets(2));
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('(vos)'), findsOneWidget);
    expect(find.text('Beto'), findsOneWidget);
    final shown = tester
        .widgetList<StickerView>(find.byType(StickerView))
        .map((view) => view.imageSrc);
    expect(shown, ['ana', null]);
    // Ana has a drawing, so only Beto shows an initial.
    expect(find.text('A'), findsNothing);
    expect(find.text('B'), findsOneWidget);
    expect(find.textContaining('para dibujarte'), findsNothing);

    await tap(tester, find.text('Invitar a alguien'));
    expect(invites, ['invite']);
  });

  testWidgets('glitter and shine show if they were chosen', (tester) async {
    await open(tester, const [
      ana,
      Member(id: 'c', name: 'Caro', imageSrc: 'shiny'),
    ]);
    // Images and shaders are made for real.
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.byType(StickerShine).evaluate().isNotEmpty) break;
    }
    final shine = tester.widget<StickerShine>(find.byType(StickerShine));
    expect(shine.effects, StickerEffects.standard);
  });

  testWidgets('tapping yourself draws you, starting from what there was',
      (tester) async {
    final (households, _) = await open(tester, const [ana, beto]);
    await tap(tester, find.text('Ana'));
    expect(find.text('Tu dibujo'), findsOneWidget);
    await tap(tester, find.text('Cancelar'));
    expect(households.drawings, isEmpty);

    await tap(tester, find.text('Ana'));
    final canvas = find.byKey(const ValueKey('sticker-canvas'));
    await tester.dragFrom(tester.getCenter(canvas), const Offset(60, 0));
    await tester.pump();
    await tap(tester, find.text('Usar dibujo'));
    final drawn = StickerSvg.decode(households.drawings.single);
    expect(drawn.shapes, hasLength(2));
    expect(drawn.shapes.first, _face.shapes.single);
    expect(find.byType(PeopleSection), findsOneWidget);
  });

  testWidgets('who has no drawing is told how to make one', (tester) async {
    await open(tester, const [beto, anaUndrawn]);
    expect(find.textContaining('para dibujarte'), findsOneWidget);
    await tap(tester, find.text('Ana'));
    expect(find.text('Tu dibujo'), findsOneWidget);
  });

  testWidgets('someone else can be taken off the list, after asking',
      (tester) async {
    final (households, _) = await open(tester, const [ana, beto]);
    await tap(tester, find.text('Beto'));
    await tap(tester, find.text('Cerrar'));
    expect(households.removed, isEmpty);
    await tap(tester, find.text('Beto'));
    await tap(tester, find.text('Quitar de la lista'));
    expect(households.removed, ['b']);
  });

  testWidgets('the owner takes them out of the home, phone included',
      (tester) async {
    final account = _Account(
      const AccountState(
        email: 'ana@example.com',
        homes: [(id: 'home', name: 'Casa')],
      ),
    );
    final (households, _) = await open(
      tester,
      const [ana, beto],
      account: account,
      server: ServerPhase.synced,
    );
    await tap(tester, find.text('Beto'));
    expect(find.text('¿Quitar a Beto?'), findsOneWidget);
    expect(find.textContaining('por internet y por wifi'), findsOneWidget);
    await tap(tester, find.text('Cerrar'));
    expect(account.removed, isEmpty);

    // Without a connection nothing changes, not even the list.
    account.problem = const ServerRefusal(404, 'home_unknown');
    await tap(tester, find.text('Beto'));
    await tap(tester, find.text('Quitar del hogar'));
    expect(find.textContaining('ya no está a tu nombre'), findsOneWidget);
    expect(households.removed, isEmpty);
    ScaffoldMessenger.of(tester.element(find.byType(PeopleSection)))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();

    account.problem = null;
    await tap(tester, find.text('Beto'));
    await tap(tester, find.text('Quitar del hogar'));
    expect(account.removed, [('home', 'b')]);
    expect(households.removed, ['b']);
    expect(find.text('Beto ya no está en el hogar.'), findsOneWidget);
  });

  testWidgets('who is not the owner is told who can', (tester) async {
    for (final (homes, server, says) in [
      (const <ServerHome>[], ServerPhase.synced, true),
      (const [(id: 'other', name: 'Playa')], ServerPhase.retrying, true),
      (null, ServerPhase.disconnected, false),
    ]) {
      final account =
          _Account(AccountState(email: 'beto@example.com', homes: homes));
      final (households, _) = await open(
        tester,
        const [ana, beto],
        account: account,
        server: server,
      );
      await tap(tester, find.text('Beto'));
      expect(
        find.textContaining('quien tiene el hogar a su nombre'),
        says ? findsOneWidget : findsNothing,
      );
      await tap(tester, find.text('Quitar de la lista'));
      expect(account.removed, isEmpty);
      expect(households.removed, ['b']);
    }
  });

  testWidgets('a big household fits a narrow phone with large text',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(
      tester,
      [
        ana,
        for (var i = 0; i < 19; i++)
          Member(id: '$i', name: 'Maximiliano Bartolomé $i'),
      ],
      size: const Size(320, 700),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(MemberAvatar), findsNWidgets(20));
  });
}
