import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:molenstraat_offers/dealers.dart';
import 'package:molenstraat_offers/main.dart';
import 'package:molenstraat_offers/offer_page.dart';
import 'package:molenstraat_offers/offer_store.dart';

/// Dealers as the CRM app stores them.
Future<void> addDealers(FakeFirebaseFirestore db) async {
  final dealers = db.collection('workshops/molenstraat/crmContacts');
  await dealers.doc('c-1').set({
    'id': 'c-1',
    'name': 'Velo Winterthur',
    'type': 'ebike',
    'contactPerson': 'Anna Keller',
    'street': 'Marktgasse 1',
    'postalCode': '8400',
    'city': 'Winterthur',
    'email': 'info@velo-winterthur.ch',
    'phone': '052 123 45 67',
    'website': 'https://www.velo-winterthur.ch/',
    'status': 'klant',
    'createdAt': '2026-07-22T13:08:40.311',
    'notes': '',
  });
  await dealers.doc('c-2').set({
    'id': 'c-2',
    'name': 'Alpen Scooter',
    'city': 'Chur',
    'phone': '',
    'email': '',
  });
}

void main() {
  test('reads the CRM dealers sorted by name', () async {
    final db = FakeFirebaseFirestore();
    await addDealers(db);
    final store = OfferStore(db, 'u1');
    await store.loaded;
    await Future<void>.delayed(Duration.zero);
    expect(store.dealers.map((d) => d.name), [
      'Alpen Scooter',
      'Velo Winterthur',
    ]);
    final velo = store.dealers.last;
    expect(velo.details, 'Anna Keller · 8400 Winterthur · 052 123 45 67');
    expect(velo.matches('winterthur'), isTrue);
    expect(velo.matches('chur'), isFalse);
  });

  testWidgets('fill the customer of an offer from a CRM dealer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = FakeFirebaseFirestore();
    await addDealers(db);
    final store = OfferStore(db, 'u1');
    await tester.runAsync(() => store.loaded);
    await tester.pumpWidget(OffersApp(store: store));
    await tester.tap(find.text('Neues Angebot'));
    await tester.pumpAndSettle();

    final name = find.widgetWithText(TextField, 'Name');
    await tester.enterText(name, 'Someone else');
    await tester.enterText(find.widgetWithText(TextField, 'Telefon'), '079');
    await tester.tap(find.text('Händler aus dem CRM'));
    await tester.pumpAndSettle();
    expect(find.text('Alpen Scooter'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('dealer-search')), 'wint');
    await tester.pumpAndSettle();
    expect(find.text('Alpen Scooter'), findsNothing);
    await tester.tap(find.text('Velo Winterthur'));
    await tester.pumpAndSettle();

    String text(String label) => tester
        .widget<TextField>(find.widgetWithText(TextField, label))
        .controller!
        .text;
    expect(find.byType(OfferPage), findsOneWidget);
    expect(text('Name'), 'Velo Winterthur');
    expect(text('Telefon'), '052 123 45 67');
    expect(text('E-Mail'), 'info@velo-winterthur.ch');
    expect(text('Strasse und Nr.'), 'Marktgasse 1');
    expect(text('PLZ'), '8400');
    expect(text('Ort'), 'Winterthur');

    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(store.offers.single.customerName, 'Velo Winterthur');
    expect(store.offers.single.customerEmail, 'info@velo-winterthur.ch');
    expect(
      store.offers.single.customerAddress,
      'Marktgasse 1\n8400 Winterthur',
    );
  });

  testWidgets('a new offer customer goes to the CRM with the address', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = FakeFirebaseFirestore();
    final store = OfferStore(db, 'u1');
    await tester.runAsync(() => store.loaded);
    await tester.pumpWidget(OffersApp(store: store));
    await tester.tap(find.text('Neues Angebot'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Lea Roth');
    await tester.enterText(
      find.widgetWithText(TextField, 'Strasse und Nr.'),
      'Grand-Rue 5',
    );
    await tester.enterText(find.widgetWithText(TextField, 'PLZ'), '1630');
    await tester.enterText(find.widgetWithText(TextField, 'Ort'), 'Bulle');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final contacts = await tester.runAsync(
      () => db.collection('workshops/molenstraat/crmContacts').get(),
    );
    final contact = contacts!.docs.single.data();
    expect(contact['name'], 'Lea Roth');
    expect(contact['street'], 'Grand-Rue 5');
    expect(contact['postalCode'], '1630');
    expect(contact['city'], 'Bulle');
  });

  testWidgets('no CRM button without dealers', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = OfferStore(FakeFirebaseFirestore(), 'u1');
    await tester.runAsync(() => store.loaded);
    await tester.pumpWidget(OffersApp(store: store));
    await tester.tap(find.text('Neues Angebot'));
    await tester.pumpAndSettle();
    expect(find.text('Händler aus dem CRM'), findsNothing);
    expect(CrmDealer.fromJson({'name': ' X '}).name, 'X');
  });
}
