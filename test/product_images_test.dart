import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:molenstraat_offers/catalog.dart';
import 'package:molenstraat_offers/models.dart';
import 'package:molenstraat_offers/product_images.dart';

/// A 1×1 PNG.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// A supplier product whose picture is not bundled with this app.
CatalogProduct product(String imageAsset) => CatalogProduct(
  sku: 'V20EB-36',
  name: 'V20 Brake disc 160/2.3mm',
  category: 'Brakes',
  imageAsset: imageAsset,
);

Future<void> show(WidgetTester tester, CatalogProduct product) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: ProductImage(product: product, size: 64)),
    ),
  );
  await tester.runAsync(() => ProductImages.load(product.imageAsset));
  await tester.pump();
}

ImageProvider shownPicture(WidgetTester tester) =>
    tester.widget<Image>(find.byType(Image)).image;

void main() {
  late CollectionReference<Map<String, dynamic>> pictures;
  setUp(() {
    pictures = FakeFirebaseFirestore().collection(
      'workshops/molenstraat/productImages',
    );
    ProductImages.use(pictures);
  });
  tearDown(() => ProductImages.use(null));

  testWidgets('a product shows its picture from the database', (tester) async {
    await pictures.doc('v20eb-36.png').set({
      'bytes': Blob(png),
      'contentType': 'image/png',
      'sha256': 'abc',
    });
    await show(tester, product('assets/products/v20eb-36.png'));
    final picture = shownPicture(tester);
    expect(picture, isA<MemoryImage>());
    expect((picture as MemoryImage).bytes, png);
  });

  testWidgets('without a picture in the database the bundled one is shown', (
    tester,
  ) async {
    await show(tester, product('assets/products/oxv8-05.png'));
    final picture = shownPicture(tester);
    expect(picture, isA<AssetImage>());
    expect((picture as AssetImage).assetName, 'assets/products/oxv8-05.png');
  });

  testWidgets('without Firebase the bundled picture is shown at once', (
    tester,
  ) async {
    ProductImages.use(null);
    await tester.pumpWidget(
      MaterialApp(
        home: ProductImage(product: product('assets/products/oxv8-05.png')),
      ),
    );
    expect(shownPicture(tester), isA<AssetImage>());
  });

  testWidgets('a product without a picture shows the placeholder', (
    tester,
  ) async {
    await show(tester, product(''));
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
  });
}
