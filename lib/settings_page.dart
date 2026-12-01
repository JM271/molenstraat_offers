import 'package:flutter/material.dart';

import 'app_locale.dart';
import 'catalog.dart';
import 'dialogs.dart';
import 'firebase_gate.dart';
import 'format.dart';
import 'models.dart';
import 'offer_store.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store});

  final OfferStore store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _form = GlobalKey<FormState>();
  late final ShopSettings _s = widget.store.settings;
  late final _companyName = TextEditingController(text: _s.companyName);
  late final _address = TextEditingController(text: _s.address);
  late final _phone = TextEditingController(text: _s.phone);
  late final _email = TextEditingController(text: _s.email);
  late final _hourlyRate = TextEditingController(
    text: moneyInput(_s.hourlyRateCents),
  );
  late final _vatRate = TextEditingController(text: formatVatRate(_s.vatRate));
  late final _validityDays = TextEditingController(text: '${_s.validityDays}');
  late final _currency = TextEditingController(text: _s.currency);
  late final _footer = TextEditingController(text: _s.footer);
  late bool _pricesIncludeVat = _s.pricesIncludeVat;

  /// One row per travel zone: up to km, price.
  late final List<(TextEditingController, TextEditingController)> _zones = [
    for (final z in _s.travelZones) _zoneRow(z.maxKm, z.priceCents),
  ];

  (TextEditingController, TextEditingController) _zoneRow(int km, int cents) =>
      (
        TextEditingController(text: km > 0 ? '$km' : ''),
        TextEditingController(text: moneyInput(cents)),
      );

  @override
  void dispose() {
    for (final c in [
      _companyName,
      _address,
      _phone,
      _email,
      _hourlyRate,
      _vatRate,
      _validityDays,
      _currency,
      _footer,
      for (final (km, price) in _zones) ...[km, price],
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    try {
      await widget.store.saveSettings(
        _s.copyWith(
          companyName: _companyName.text.trim(),
          address: _address.text.trim(),
          phone: _phone.text.trim(),
          email: _email.text.trim(),
          hourlyRateCents: parseMoney(_hourlyRate.text),
          vatRate: double.parse(_vatRate.text.trim().replaceAll(',', '.')),
          pricesIncludeVat: _pricesIncludeVat,
          validityDays: int.parse(_validityDays.text.trim()),
          currency: _currency.text.trim(),
          footer: _footer.text.trim(),
          travelZones: sortedZones([
            for (final (km, price) in _zones)
              TravelZone(
                maxKm: int.parse(km.text.trim()),
                priceCents: parseMoney(price.text) ?? 0,
              ),
          ]),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr(context, cloudError(e)))));
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _importPrices() async {
    final store = widget.store;
    final prices = await showPriceImportDialog(
      context,
      knownSkus: {
        for (final p in store.catalog) ...[
          p.sku,
          if (p.supplierSku.isNotEmpty) p.supplierSku,
        ],
        for (final p in store.customProducts) p.sku,
      },
      currency: store.settings.currency,
      shared: sharedSupplierNumbers(store.catalog),
    );
    if (prices == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final changed = await store.importPartPrices(prices);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            changed == 0
                ? 'Alle Preise waren schon gespeichert'
                : trCount(context, '{count} Preise gespeichert', changed),
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr(context, cloudError(e)))),
      );
    }
  }

  /// Prices of the shared catalogue: they apply in both apps at once.
  Widget _catalogPrices() => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final products = widget.store.catalog;
      final priced = products.where((p) => p.priceCents > 0).length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            trParams(
              context,
              '{priced} von {total} Katalogprodukten haben einen Preis. Importierte Preise gelten sofort auf allen Geräten.',
              {'priced': priced, 'total': products.length},
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _importPrices,
            icon: const Icon(Icons.upload_outlined),
            label: Text(tr(context, 'Katalogpreise importieren')),
          ),
        ],
      );
    },
  );

  /// Travel prices by distance from the shop, edited as rows.
  List<Widget> _travelZones() => [
    const SizedBox(height: 24),
    Text(
      tr(context, 'Anfahrt'),
      style: Theme.of(context).textTheme.titleMedium,
    ),
    const SizedBox(height: 4),
    Text(
      tr(
        context,
        'Preis nach Fahrstrecke ab der Adresse oben (einfach, Strassenroute). Weiter als die letzte Zone: Preis von Hand eintragen.',
      ),
    ),
    for (var i = 0; i < _zones.length; i++)
      Row(
        key: ObjectKey(_zones[i]),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: TextFormField(
              controller: _zones[i].$1,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: '${tr(context, 'Zone')} ${i + 1}',
                prefixText: '${tr(context, 'bis')} ',
                suffixText: 'km',
              ),
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                if (n == null || n < 1) return tr(context, 'km eingeben');
                final duplicate = _zones.any(
                  (z) => z != _zones[i] && z.$1.text.trim() == '$n',
                );
                return duplicate ? tr(context, 'Doppelt') : null;
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: _zones[i].$2,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: tr(context, 'Preis'),
                suffixText: _currency.text.trim(),
              ),
              validator: (v) =>
                  validateMoney(v, required: true, context: context),
            ),
          ),
          IconButton(
            tooltip: tr(context, 'Zone entfernen'),
            padding: const EdgeInsets.only(top: 12),
            icon: const Icon(Icons.close),
            onPressed: () => setState(() {
              final (km, price) = _zones.removeAt(i);
              km.dispose();
              price.dispose();
            }),
          ),
        ],
      ),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () => setState(() {
          final last = _zones.isEmpty
              ? 0
              : int.tryParse(_zones.last.$1.text.trim()) ?? 0;
          _zones.add(_zoneRow(last + 10, 0));
        }),
        icon: const Icon(Icons.add),
        label: Text(tr(context, 'Zone hinzufügen')),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'Einstellungen'))),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey(Localizations.localeOf(context).languageCode),
            initialValue: Localizations.localeOf(context).languageCode,
            decoration: InputDecoration(labelText: tr(context, 'Sprache')),
            items: [
              DropdownMenuItem(
                value: 'de',
                child: Text(tr(context, 'Deutsch')),
              ),
              DropdownMenuItem(
                value: 'fr',
                child: Text(tr(context, 'Français')),
              ),
            ],
            onChanged: (value) {
              if (value != null) {
                appLocale.value = value == 'fr'
                    ? const Locale('fr')
                    : const Locale('de', 'CH');
              }
            },
          ),
          const SizedBox(height: 20),
          Text(
            tr(context, 'Betrieb'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextFormField(
            controller: _companyName,
            decoration: InputDecoration(labelText: tr(context, 'Firmenname')),
            validator: (v) => (v ?? '').trim().isEmpty
                ? tr(context, 'Firmennamen eingeben')
                : null,
          ),
          TextFormField(
            controller: _address,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: tr(context, 'Adresse'),
              hintText: tr(context, 'Strasse Nr.\nPLZ Ort'),
            ),
          ),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: tr(context, 'Telefon')),
          ),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: tr(context, 'E-Mail')),
          ),
          const SizedBox(height: 24),
          Text(
            tr(context, 'Preise'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextFormField(
            controller: _currency,
            decoration: InputDecoration(labelText: tr(context, 'Währung')),
          ),
          TextFormField(
            controller: _hourlyRate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr(context, 'Stundensatz Werkstatt'),
            ),
            validator: (v) =>
                validateMoney(v, required: true, context: context),
          ),
          TextFormField(
            controller: _vatRate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr(context, 'MwSt-Satz (%)'),
              helperText: tr(context, '0, wenn nicht mehrwertsteuerpflichtig'),
            ),
            validator: (v) {
              final n = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
              return n == null || n < 0 || n >= 100 ? 'Satz eingeben' : null;
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr(context, 'Preise inkl. MwSt')),
            subtitle: Text(
              tr(
                context,
                _pricesIncludeVat
                    ? 'Eingegebene Preise enthalten die MwSt bereits'
                    : 'MwSt wird zu den Preisen addiert',
              ),
            ),
            value: _pricesIncludeVat,
            onChanged: (v) => setState(() => _pricesIncludeVat = v),
          ),
          ..._travelZones(),
          const SizedBox(height: 16),
          Text(
            tr(context, 'Katalogpreise'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          _catalogPrices(),
          const SizedBox(height: 24),
          Text(
            tr(context, 'Angebot'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextFormField(
            controller: _validityDays,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: tr(context, 'Gültigkeit neuer Angebote (Tage)'),
            ),
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return n == null || n < 1
                  ? tr(context, 'Anzahl Tage eingeben')
                  : null;
            },
          ),
          TextFormField(
            controller: _footer,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: tr(context, 'Hinweis unten im Angebot'),
            ),
          ),
        ],
      ),
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _save,
      icon: const Icon(Icons.check),
      label: Text(tr(context, 'Speichern')),
    ),
  );
}
