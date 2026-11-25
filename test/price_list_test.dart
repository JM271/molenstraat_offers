import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:molenstraat_offers/offer_store.dart';
import 'package:molenstraat_offers/price_list_page.dart';

void main() {
  Future<OfferStore> pumpPriceList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = OfferStore(FakeFirebaseFirestore(), 'u1');
    await tester.runAsync(() => store.loaded);
    await tester.pumpWidget(MaterialApp(home: PriceListPage(store: store)));
    await tester.pumpAndSettle();
    return store;
  }

  /// Types into the field that has the keyboard focus.
  Future<void> type(WidgetTester tester, String text) async {
    tester.testTextInput.enterText(text);
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, TextInputAction action) async {
    await tester.testTextInput.receiveAction(action);
    await tester.pumpAndSettle();
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('add an entry with the keyboard only', (tester) async {
    final store = await pumpPriceList(tester);
    final before = store.presets.length;

    await ctrl(tester, LogicalKeyboardKey.keyN);
    expect(find.text('Neuer Eintrag'), findsWidgets);
    await type(tester, 'Pedale ersetzen');
    await press(tester, TextInputAction.next); // → Pauschalpreis
    await press(tester, TextInputAction.next); // → Arbeitszeit
    await type(tester, '15');
    await press(tester, TextInputAction.next); // → Ersatzteil
    await type(tester, 'Pedale');
    await press(tester, TextInputAction.next); // → Teilepreis
    await type(tester, '39.90');
    await press(tester, TextInputAction.done); // saves
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(store.presets, hasLength(before + 1));
    final added = store.presets.last;
    expect(added.name, 'Pedale ersetzen');
    expect(added.labourMinutes, 15);
    expect(added.partName, 'Pedale');
    expect(added.partPriceCents, 3990);
    expect(find.text('Pedale ersetzen'), findsOneWidget);
  });

  testWidgets('"Speichern & neu" adds several entries in a row', (
    tester,
  ) async {
    final store = await pumpPriceList(tester);
    final before = store.presets.length;

    await tester.tap(find.text('Neuer Eintrag'));
    await tester.pumpAndSettle();
    await type(tester, 'Sattel montieren');
    await tester.tap(find.text('Speichern & neu'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    // The next empty entry is open, with the cursor in the name.
    expect(find.byType(AlertDialog), findsOneWidget);
    await type(tester, 'Griffe ersetzen');
    await ctrl(tester, LogicalKeyboardKey.enter);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(store.presets.map((p) => p.name).skip(before), [
      'Sattel montieren',
      'Griffe ersetzen',
    ]);
  });

  testWidgets('edit an entry', (tester) async {
    final store = await pumpPriceList(tester);
    final count = store.presets.length;

    await tester.tap(find.text('Kette ersetzen'));
    await tester.pumpAndSettle();
    expect(find.text('Eintrag bearbeiten'), findsOneWidget);
    expect(find.text('Speichern & neu'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Arbeitszeit (Minuten)'),
      '20',
    );
    await ctrl(tester, LogicalKeyboardKey.enter);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(store.presets, hasLength(count));
    expect(
      store.presets
          .singleWhere((p) => p.name == 'Kette ersetzen')
          .labourMinutes,
      20,
    );
  });

  testWidgets('a new entry needs a name', (tester) async {
    final store = await pumpPriceList(tester);
    final before = store.presets.length;
    await tester.tap(find.text('Neuer Eintrag'));
    await tester.pumpAndSettle();
    await ctrl(tester, LogicalKeyboardKey.enter);
    expect(find.text('Namen eingeben'), findsOneWidget);
    expect(store.presets, hasLength(before));
  });
}
