import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:molenstraat_offers/models.dart';
import 'package:molenstraat_offers/offer_store.dart';
import 'package:molenstraat_offers/settings_page.dart';

void main() {
  const zones = [
    TravelZone(maxKm: 25, priceCents: 5000),
    TravelZone(maxKm: 10, priceCents: 3000),
    TravelZone(maxKm: 50, priceCents: 8000),
  ];

  test('picks the nearest zone that covers the distance', () {
    expect(travelZoneFor(0, zones)?.number, 1);
    expect(travelZoneFor(10, zones)?.zone.priceCents, 3000);
    expect(travelZoneFor(10.1, zones)?.number, 2);
    expect(travelZoneFor(49.9, zones)?.zone.priceCents, 8000);
    expect(travelZoneFor(50.1, zones), isNull);
    expect(travelZoneFor(5, const []), isNull);
  });

  test('makes a travel line with the zone price, or without price', () {
    final near = travelLine(17.6, zones);
    expect(near.description, 'Anfahrt Zone 2 (18 km)');
    expect(near.unitPriceCents, 5000);
    expect(near.kind, LineKind.flat);
    expect(near.travel, isTrue);
    expect(near.missingPrice, isFalse);

    final far = travelLine(62.4, zones, languageCode: 'fr');
    expect(far.description, 'Déplacement (62 km)');
    expect(far.missingPrice, isTrue);
    expect(far.travel, isTrue);
  });

  test('keeps the travel mark through copies and saving', () {
    final line = travelLine(8, zones).copyWith(discountPercent: 100);
    expect(line.travel, isTrue);
    expect(line.copyWith(travel: false).travel, isFalse);
    final saved = OfferLine.fromJson(line.toJson());
    expect(saved.travel, isTrue);
    expect(saved.isFree, isTrue);
    expect(
      OfferLine.fromJson({'kind': 'flat'}).toJson(),
      isNot(contains('travel')),
    );
  });

  test('saves the customer address only when it is set', () {
    final offer = Offer(
      id: 'o1',
      number: 'A-2026-001',
      createdAt: DateTime(2026, 12, 1),
      validUntil: DateTime(2026, 12, 31),
      customerStreet: 'Grand-Rue 5',
      customerPostalCode: '1630',
      customerCity: 'Bulle',
      lines: [travelLine(31.5, zones)],
    );
    expect(offer.customerAddress, 'Grand-Rue 5\n1630 Bulle');
    expect(offer.travelLineIndex, 0);
    final copy = offer.copy();
    expect(copy.customerPlace, '1630 Bulle');
    expect(copy.lines.single.travel, isTrue);

    final empty = Offer(
      id: 'o2',
      number: 'A-2026-002',
      createdAt: DateTime(2026, 12, 1),
      validUntil: DateTime(2026, 12, 31),
    );
    expect(empty.customerAddress, '');
    expect(empty.travelLineIndex, -1);
    expect(empty.toJson().keys, isNot(anyElement(startsWith('customerS'))));
    expect(empty.toJson(), isNot(contains('customerCity')));
  });

  test('reads travel zones from the settings, sorted, with defaults', () {
    expect(ShopSettings.fromJson({}).travelZones, defaultTravelZones);
    final settings = ShopSettings.fromJson({
      'travelZones': [
        {'maxKm': 30, 'priceCents': 6000},
        {'maxKm': 15, 'priceCents': 4000},
        {'maxKm': 0, 'priceCents': 100},
        'junk',
      ],
    });
    expect(settings.travelZones, const [
      TravelZone(maxKm: 15, priceCents: 4000),
      TravelZone(maxKm: 30, priceCents: 6000),
    ]);
    expect(ShopSettings.fromJson({'travelZones': []}).travelZones, isEmpty);
    expect(
      ShopSettings.fromJson(settings.toJson()).travelZones,
      settings.travelZones,
    );
  });

  test('reads the route the function returns', () {
    final route = TravelRoute.fromJson({
      'km': 31.5,
      'minutes': 32,
      'from': 'Avenue du Général-Guisan 1 1700 Fribourg',
      'to': 'Bulle (FR)',
      'precise': false,
    });
    expect(route.km, 31.5);
    expect(route.to, 'Bulle (FR)');
    expect(route.precise, isFalse);
  });

  testWidgets('edits the travel zones in the settings', (tester) async {
    tester.view.physicalSize = const Size(1080, 4800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = OfferStore(FakeFirebaseFirestore(), 'u1');
    await tester.runAsync(() => store.loaded);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de', 'CH'),
        supportedLocales: const [Locale('de', 'CH'), Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsPage(store: store),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Stundensatz Werkstatt'),
      '90',
    );

    expect(find.text('Zone 3'), findsOneWidget);
    await tester.tap(find.text('Zone hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.text('Zone 4'), findsOneWidget);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    // A new zone needs a price.
    expect(find.text('Betrag eingeben'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Preis').last,
      '120',
    );
    await tester.tap(find.byTooltip('Zone entfernen').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    expect(store.settings.travelZones, const [
      TravelZone(maxKm: 25, priceCents: 5000),
      TravelZone(maxKm: 50, priceCents: 8000),
      TravelZone(maxKm: 60, priceCents: 12000),
    ]);
  });
}
