import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import 'bexio.dart';
import 'dealers.dart';
import 'models.dart';

/// Stock of one SKU in the shared inventory of the Inventory app (Spoke).
class StockLevel {
  const StockLevel({this.workshop = 0, this.car = 0});

  final int workshop;
  final int car;

  int get total => workshop + car;

  StockLevel operator +(StockLevel other) =>
      StockLevel(workshop: workshop + other.workshop, car: car + other.car);
}

String offerNumber(int year, int sequence) =>
    'A-$year-${sequence.toString().padLeft(3, '0')}';

/// Offers, price list, shop settings and own part prices, stored in the
/// Firestore database shared with the Inventory app under
/// `workshops/molenstraat`. That app's stock (`parts`) and custom catalogue
/// products (`catalog`) are only read, never written.
class OfferStore extends ChangeNotifier {
  OfferStore(this.db, this.uid, {FirebaseFunctions? functions}) {
    _functions = functions;
    _listen();
    _listenToBexio();
    _listenToDealers();
  }

  final FirebaseFirestore db;
  final String uid;

  /// Region of the Cloud Functions in `functions/` (Zurich).
  static const functionsRegion = 'europe-west6';
  FirebaseFunctions? _functions;
  FirebaseFunctions get functions =>
      _functions ??= FirebaseFunctions.instanceFor(region: functionsRegion);

  static const workshopId = 'molenstraat';

  DocumentReference<Map<String, dynamic>> get workshop =>
      db.collection('workshops').doc(workshopId);
  CollectionReference<Map<String, dynamic>> get _offersRef =>
      workshop.collection('offers');
  CollectionReference<Map<String, dynamic>> get _countersRef =>
      workshop.collection('offerCounters');
  DocumentReference<Map<String, dynamic>> get _settingsRef =>
      workshop.collection('offerConfig').doc('settings');
  DocumentReference<Map<String, dynamic>> get _presetsRef =>
      workshop.collection('offerConfig').doc('presets');
  CollectionReference<Map<String, dynamic>> get _partPricesRef =>
      workshop.collection('partPrices');
  CollectionReference<Map<String, dynamic>> get _productsRef =>
      workshop.collection('products');
  CollectionReference<Map<String, dynamic>> get _crmContactsRef =>
      workshop.collection('crmContacts');

  /// The products' pictures, one document per file name of an imageAsset.
  /// Saved by tool/product_images in the Inventory repo; only read here.
  CollectionReference<Map<String, dynamic>> get productImages =>
      workshop.collection('productImages');

  final List<Offer> _offers = [];
  List<RepairPreset> _presets = defaultPresets();
  ShopSettings _settings = const ShopSettings();
  final Map<String, int> _partPrices = {};

  /// Inventory parts by document ID, and their IDs by every number they are
  /// known under (SKU, own product number, supplier order number).
  final Map<String, _StockedPart> _stockParts = {};
  final Map<String, Set<String>> _stockPartsByNumber = {};

  /// The shared product catalogue in the database.
  final List<CatalogProduct> _sharedProducts = [];
  final List<CatalogProduct> _customProducts = [];
  final Map<String, int> _lastNumbers = {};
  final Map<String, BexioLink> _bexioLinks = {};
  final List<CrmDealer> _dealers = [];

  final _subscriptions = <StreamSubscription<Object?>>[];
  final _waitingFor = <String>{};
  final _loaded = Completer<void>();
  Object? _error;

  List<Offer> get offers => List.unmodifiable(_offers);
  List<RepairPreset> get presets => List.unmodifiable(_presets);
  ShopSettings get settings => _settings;

  /// The product catalogue shared with the Inventory app. It lives only in
  /// the database (kept in sync with bexio by Inventory's tool/bexio_sync);
  /// the app bundles no copy.
  List<CatalogProduct> get catalog => List.unmodifiable(_sharedProducts);

  /// True if [sku] (or a supplier number of it) is a catalogue product with
  /// a price; that price applies and is not overwritten from offers.
  bool hasListPrice(String sku) {
    final key = _skuKey(sku);
    return catalog.any(
      (p) =>
          p.priceCents > 0 &&
          (_skuKey(p.sku) == key || _skuKey(p.supplierSku) == key),
    );
  }

  /// Products added in Spoke before the shared catalogue existed.
  List<CatalogProduct> get customProducts => List.unmodifiable(_customProducts);

  /// True once every collection has delivered its first snapshot.
  bool get isLoaded => _waitingFor.isEmpty;
  Future<void> get loaded => _loaded.future;

  /// Last error of a listener, e.g. missing permission; null when all is well.
  Object? get error => _error;

  /// Encodes any SKU or ID as a safe document ID (same scheme as Inventory).
  static String documentId(String id) =>
      base64Url.encode(utf8.encode(id)).replaceAll('=', '');

  static String _skuKey(String sku) => sku.trim().toUpperCase();

  void _listen() {
    void watch<T>(String name, Stream<T> stream, void Function(T) apply) {
      _waitingFor.add(name);
      _subscriptions.add(
        stream.listen(
          (value) {
            apply(value);
            _error = null;
            if (_waitingFor.remove(name) &&
                _waitingFor.isEmpty &&
                !_loaded.isCompleted) {
              _loaded.complete();
            }
            notifyListeners();
          },
          onError: (Object error) {
            _error = error;
            notifyListeners();
          },
        ),
      );
    }

    watch('offers', _offersRef.snapshots(), (
      QuerySnapshot<Map<String, dynamic>> s,
    ) {
      _offers
        ..clear()
        ..addAll([
          for (final doc in s.docs)
            ?_tryParse(() => Offer.fromJson(doc.data())),
        ])
        ..sort(_newestFirst);
    });
    watch('counters', _countersRef.snapshots(), (
      QuerySnapshot<Map<String, dynamic>> s,
    ) {
      _lastNumbers
        ..clear()
        ..addAll({
          for (final doc in s.docs)
            doc.id: (doc.data()['last'] as num?)?.toInt() ?? 0,
        });
    });
    watch('settings', _settingsRef.snapshots(), (
      DocumentSnapshot<Map<String, dynamic>> s,
    ) {
      final data = s.data();
      _settings = data == null
          ? const ShopSettings()
          : ShopSettings.fromJson(data);
    });
    watch('presets', _presetsRef.snapshots(), (
      DocumentSnapshot<Map<String, dynamic>> s,
    ) {
      _presets = _presetsFrom(s);
    });
    watch('partPrices', _partPricesRef.snapshots(), (
      QuerySnapshot<Map<String, dynamic>> s,
    ) {
      _partPrices
        ..clear()
        ..addAll({
          for (final doc in s.docs)
            if (doc.data()['sku'] case final String sku)
              _skuKey(sku): (doc.data()['priceCents'] as num?)?.toInt() ?? 0,
        });
    });
    watch('parts', workshop.collection('parts').snapshots(), (
      QuerySnapshot<Map<String, dynamic>> s,
    ) {
      _stockParts.clear();
      _stockPartsByNumber.clear();
      for (final doc in s.docs) {
        final data = doc.data();
        String number(String field) =>
            data[field] is String ? _skuKey(data[field] as String) : '';
        final numbers = {
          number('sku'),
          number('productNumber'),
          number('orderNumber'),
        }..remove('');
        if (numbers.isEmpty) continue;
        _stockParts[doc.id] = _StockedPart(
          productNumber: number('productNumber'),
          level: StockLevel(
            workshop: (data['quantity'] as num?)?.toInt() ?? 0,
            car: (data['carQuantity'] as num?)?.toInt() ?? 0,
          ),
        );
        for (final n in numbers) {
          (_stockPartsByNumber[n] ??= {}).add(doc.id);
        }
      }
    });
    watch('products', _productsRef.snapshots(), (
      QuerySnapshot<Map<String, dynamic>> s,
    ) {
      _sharedProducts
        ..clear()
        ..addAll([
          for (final doc in s.docs)
            if (_tryParse(() => CatalogProduct.fromJson(doc.data()))
                case final p? when p.sku.isNotEmpty && p.name.isNotEmpty)
              p,
        ])
        ..sort(_catalogOrder);
    });
    watch('catalog', workshop.collection('catalog').snapshots(), (
      QuerySnapshot<Map<String, dynamic>> s,
    ) {
      _customProducts
        ..clear()
        ..addAll([
          for (final doc in s.docs)
            if (_tryParse(() => CatalogProduct.fromJson(doc.data()))
                case final p? when p.sku.isNotEmpty && p.name.isNotEmpty)
              p,
        ]);
    });
  }

  /// Links to bexio quotes. Kept apart from [_listen]: until the database
  /// rules allow reading them, the app works as before, just without bexio
  /// numbers.
  void _listenToBexio() {
    _subscriptions.add(
      workshop.collection('bexioOffers').snapshots().listen(
        (s) {
          _bexioLinks
            ..clear()
            ..addAll({
              for (final doc in s.docs)
                doc.id: ?_tryParse(() => BexioLink.fromJson(doc.data())),
            });
          notifyListeners();
        },
        onError: (Object error) =>
            debugPrint('bexio links not readable: $error'),
      ),
    );
  }

  /// CRM contacts sorted by name, to fill in an offer's customer. Empty when
  /// there are none or they cannot be read.
  List<CrmDealer> get dealers => List.unmodifiable(_dealers);

  /// CRM contacts are kept apart from [_listen] like the bexio links.
  void _listenToDealers() {
    _subscriptions.add(
      _crmContactsRef.snapshots().listen(
        (s) {
          _dealers
            ..clear()
            ..addAll([
              for (final doc in s.docs)
                if (_tryParse(() => CrmDealer.fromJson(doc.data()))
                    case final d? when d.name.isNotEmpty)
                  d,
            ])
            ..sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            );
          notifyListeners();
        },
        onError: (Object error) =>
            debugPrint('CRM dealers not readable: $error'),
      ),
    );
  }

  /// Saves an offer customer to the CRM, updating a matching contact instead
  /// of creating a duplicate. Returns true when a new contact was created.
  Future<bool> saveCustomerToCrm(Offer offer) async {
    final name = offer.customerName.trim();
    if (name.isEmpty) return false;

    String normalized(String value) =>
        value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    String digits(String value) => value.replaceAll(RegExp(r'\D'), '');
    final email = offer.customerEmail.trim();
    final phone = offer.customerPhone.trim();
    final street = offer.customerStreet.trim();
    final postalCode = offer.customerPostalCode.trim();
    final city = offer.customerCity.trim();
    final nameKey = normalized(name);
    final emailKey = normalized(email);
    final phoneKey = digits(phone);

    final contacts = await _crmContactsRef.get();
    QueryDocumentSnapshot<Map<String, dynamic>>? match;
    for (final doc in contacts.docs) {
      final data = doc.data();
      final existingEmail = normalized(data['email'] as String? ?? '');
      final existingPhone = digits(data['phone'] as String? ?? '');
      final existingName = normalized(data['name'] as String? ?? '');
      final sameEmail = emailKey.isNotEmpty && emailKey == existingEmail;
      final samePhone = phoneKey.length >= 7 && phoneKey == existingPhone;
      final sameName =
          nameKey == existingName &&
          (emailKey.isEmpty ||
              existingEmail.isEmpty ||
              emailKey == existingEmail) &&
          (phoneKey.isEmpty ||
              existingPhone.isEmpty ||
              phoneKey == existingPhone);
      if (sameEmail || samePhone || sameName) {
        match = doc;
        break;
      }
    }

    if (match != null) {
      await match.reference.set({
        'id': match.id,
        'name': name,
        if (email.isNotEmpty) 'email': email,
        if (phone.isNotEmpty) 'phone': phone,
        if (street.isNotEmpty) 'street': street,
        if (postalCode.isNotEmpty) 'postalCode': postalCode,
        if (city.isNotEmpty) 'city': city,
      }, SetOptions(merge: true));
      return false;
    }

    final ref = _crmContactsRef.doc();
    await ref.set({
      'id': ref.id,
      'kind': 'person',
      'name': name,
      'type': 'unknown',
      'contactPerson': '',
      'street': street,
      'postalCode': postalCode,
      'city': city,
      'email': email,
      'phone': phone,
      'website': '',
      'status': 'lead',
      'createdAt': DateTime.now().toIso8601String(),
      'notes': '',
    });
    return true;
  }

  /// The bexio quote of an offer, null if it was never transferred.
  BexioLink? bexioLink(String offerId) => _bexioLinks[offerId];

  /// Creates the offer as a quote in bexio (Cloud Function
  /// `createBexioOffer`), from the offer as saved in the database. Calling
  /// it again returns the existing quote.
  Future<BexioTransfer> transferToBexio(String offerId) async {
    final result = await functions
        .httpsCallable('createBexioOffer')
        .call<Map<String, dynamic>>({'offerId': offerId});
    return BexioTransfer.fromJson(Map<String, dynamic>.from(result.data));
  }

  /// One-way driving distance from the shop to [address] (Cloud Function
  /// `routeToCustomer`).
  Future<TravelRoute> routeToCustomer(String address) async {
    final result = await functions
        .httpsCallable('routeToCustomer')
        .call<Map<String, dynamic>>({'address': address});
    return TravelRoute.fromJson(Map<String, dynamic>.from(result.data));
  }

  /// Fatbikes, spare parts and accessories first, then by SKU.
  static int _catalogOrder(CatalogProduct a, CatalogProduct b) {
    const groups = ['Fatbikes', 'Spare Parts', 'Accessoires'];
    int rank(CatalogProduct p) {
      final i = groups.indexOf(p.category);
      return i < 0 ? groups.length : i;
    }

    final byGroup = rank(a).compareTo(rank(b));
    return byGroup != 0 ? byGroup : a.sku.compareTo(b.sku);
  }

  static int _newestFirst(Offer a, Offer b) {
    final byDate = b.createdAt.compareTo(a.createdAt);
    return byDate != 0 ? byDate : b.number.compareTo(a.number);
  }

  static T? _tryParse<T>(T Function() parse) {
    try {
      return parse();
    } catch (_) {
      // Skip malformed documents instead of hiding all others.
      return null;
    }
  }

  static List<RepairPreset> _presetsFrom(
    DocumentSnapshot<Map<String, dynamic>> s,
  ) {
    final items = s.data()?['items'];
    if (items is! List) return defaultPresets();
    return presetsFromStored(items);
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  /// Stock of a SKU in the Inventory app, null if it is not stocked there.
  /// A part counts if the SKU is its SKU, own product number or supplier
  /// order number. For a Molenstraat product, parts under its supplier
  /// number count too, unless the Inventory app assigned them to another
  /// product number. Each part counts once.
  StockLevel? stockFor(String sku) {
    final key = _skuKey(sku);
    final ids = {...?_stockPartsByNumber[key]};
    final supplier = [
      for (final p in catalog)
        if (_skuKey(p.sku) == key && p.supplierSku.isNotEmpty)
          _skuKey(p.supplierSku),
    ].firstOrNull;
    if (supplier != null) {
      for (final id in _stockPartsByNumber[supplier] ?? const <String>{}) {
        final assigned = _stockParts[id]!.productNumber;
        if (assigned.isEmpty || assigned == supplier || assigned == key) {
          ids.add(id);
        }
      }
    }
    if (ids.isEmpty) return null;
    return ids.map((id) => _stockParts[id]!.level).reduce((a, b) => a + b);
  }

  /// Creates an unsaved offer. Its number is provisional: saving reserves the
  /// next free number, which may differ if someone else saved one meanwhile.
  Offer newOffer({DateTime? now}) {
    final date = now ?? DateTime.now();
    final next = (_lastNumbers['${date.year}'] ?? 0) + 1;
    return Offer(
      id: '${date.microsecondsSinceEpoch}-${uid.hashCode.toRadixString(36)}',
      number: offerNumber(date.year, next),
      createdAt: date,
      validUntil: DateTime(
        date.year,
        date.month,
        date.day,
      ).add(Duration(days: _settings.validityDays)),
    );
  }

  /// Saves the offer and returns what was stored. A new offer gets the next
  /// number of its year in the same transaction, so numbers are never
  /// handed out twice, even with several devices.
  Future<Offer> saveOffer(Offer offer) {
    final ref = _offersRef.doc(offer.id);
    final counterRef = _countersRef.doc('${offer.createdAt.year}');
    return db.runTransaction((tx) async {
      final existing = await tx.get(ref);
      final saved = offer.copy();
      if (existing.exists) {
        saved.number = existing.data()?['number'] as String? ?? saved.number;
      } else {
        final counter = await tx.get(counterRef);
        final next = ((counter.data()?['last'] as num?)?.toInt() ?? 0) + 1;
        saved.number = offerNumber(offer.createdAt.year, next);
        tx.set(counterRef, {'last': next});
      }
      tx.set(ref, {
        ...saved.toJson(),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': uid,
      });
      return saved;
    });
  }

  Future<void> deleteOffer(String id) => _offersRef.doc(id).delete();

  Future<void> saveSettings(ShopSettings settings) =>
      _settingsRef.set(settings.toJson());

  Future<void> savePreset(RepairPreset preset) => _updatePresets((presets) {
    final index = presets.indexWhere((p) => p.id == preset.id);
    if (index >= 0) {
      presets[index] = preset;
    } else {
      presets.add(preset);
    }
  });

  Future<void> deletePreset(String id) =>
      _updatePresets((presets) => presets.removeWhere((p) => p.id == id));

  /// Read-modify-write so concurrent edits on other devices are not lost.
  Future<void> _updatePresets(void Function(List<RepairPreset>) change) =>
      db.runTransaction((tx) async {
        final presets = _presetsFrom(await tx.get(_presetsRef));
        change(presets);
        tx.set(_presetsRef, {
          'items': [for (final p in presets) p.toJson()],
        });
      });

  /// Price of a catalogue part stored in the shared database (imported or
  /// remembered from an offer), 0 if there is none.
  int savedPartPrice(String sku) => _partPrices[_skuKey(sku)] ?? 0;

  /// Number of SKUs with a price in the shared database.
  int get savedPartPriceCount => _partPrices.length;

  /// Price to offer for a catalogue part: the list price of the Molenstraat
  /// product list, otherwise the price in the shared database, 0 if there is
  /// none.
  int priceFor(CatalogProduct product) =>
      product.hasListPrice ? product.priceCents : savedPartPrice(product.sku);

  /// Saves prices of catalogue parts used in an offer to the shared
  /// database, so every device fills them in next time. Parts with a list
  /// price ([hasListPrice]) keep it: a price changed on the offer applies to
  /// that offer only. Lines without SKU or without price are ignored.
  Future<void> rememberPartPrices(
    Iterable<OfferLine> lines, {
    bool Function(String sku) hasListPrice = _never,
  }) => _writePartPrices({
    for (final line in lines)
      if (line.kind == LineKind.part &&
          line.sku.isNotEmpty &&
          line.unitPriceCents > 0 &&
          !hasListPrice(line.sku))
        _skuKey(line.sku): line.unitPriceCents,
  });

  /// Imports a price list (SKU or supplier number → price in cents): prices
  /// of catalogue products are written into the shared catalogue, others
  /// into `partPrices`. Returns how many prices changed.
  /// Supplier numbers shared by several products are skipped: they would
  /// price an arbitrary one of them.
  Future<int> importPartPrices(Map<String, int> prices) async {
    final shared = sharedSupplierNumbers(catalog);
    final byNumber = <String, CatalogProduct>{
      for (final p in catalog) ...{
        if (p.supplierSku.isNotEmpty) _skuKey(p.supplierSku): p,
        _skuKey(p.sku): p,
      },
    };
    final products = <String, CatalogProduct>{};
    final others = <String, int>{};
    for (final MapEntry(:key, :value) in prices.entries) {
      if (value <= 0) continue;
      final owners = shared[_skuKey(key)];
      if (owners != null && !owners.any((o) => _skuKey(o) == _skuKey(key))) {
        continue;
      }
      final product = byNumber[_skuKey(key)];
      if (product == null) {
        others[_skuKey(key)] = value;
      } else if (product.priceCents != value) {
        products[_skuKey(product.sku)] = product.withPrice(value);
      }
    }
    if (products.isNotEmpty) {
      final batch = db.batch();
      for (final MapEntry(:key, :value) in products.entries) {
        batch.set(_productsRef.doc(documentId(key)), value.toJson());
      }
      await batch.commit();
    }
    return products.length + await _writePartPrices(others);
  }

  static bool _never(String sku) => false;

  /// Updates a stored price list once: replaces the old demo part prices
  /// (see [presetsFromStored]) and adds the [servicePreset]. Only while it
  /// still has demo prices, so entries deleted later stay deleted.
  Future<void> migratePresets() async {
    final stored = (await _presetsRef.get()).data()?['items'];
    if (stored is List && storedPresetsHaveDemoPrices(stored)) {
      // _presetsFrom replaces the demo prices; writing back stores that.
      await _updatePresets((presets) {
        final service = servicePreset();
        if (!presets.any((p) => p.id == service.id)) presets.add(service);
      });
    }
  }

  Future<int> _writePartPrices(Map<String, int> prices) async {
    final changed = {
      for (final MapEntry(:key, :value) in prices.entries)
        if (key.isNotEmpty && _partPrices[key] != value) key: value,
    };
    if (changed.isEmpty) return 0;
    // Firestore allows at most 500 writes per batch.
    final entries = changed.entries.toList();
    for (var i = 0; i < entries.length; i += 400) {
      final batch = db.batch();
      for (final e in entries.skip(i).take(400)) {
        batch.set(_partPricesRef.doc(documentId(e.key)), {
          'sku': e.key,
          'priceCents': e.value,
        });
      }
      await batch.commit();
    }
    _partPrices.addAll(changed);
    notifyListeners();
    return changed.length;
  }
}

class _StockedPart {
  const _StockedPart({required this.productNumber, required this.level});

  /// Own product number stored by the Inventory app, empty if none.
  final String productNumber;
  final StockLevel level;
}
