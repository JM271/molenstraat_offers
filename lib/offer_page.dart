import 'package:cloud_functions/cloud_functions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import 'app_locale.dart';
import 'bexio.dart';
import 'catalog.dart';
import 'dealers.dart';
import 'dialogs.dart';
import 'firebase_gate.dart';
import 'format.dart';
import 'models.dart';
import 'offer_pdf.dart';
import 'offer_store.dart';
import 'pdf_preview_page.dart';

class OfferPage extends StatefulWidget {
  const OfferPage({super.key, required this.store, required this.offer});

  final OfferStore store;

  /// A working copy; it is only written to the store on save.
  final Offer offer;

  @override
  State<OfferPage> createState() => _OfferPageState();
}

enum _Action { preview, share, download, print, copy, bexio, delete }

class _OfferPageState extends State<OfferPage> {
  late final Offer _offer = widget.offer;
  bool get _isNew => !widget.store.offers.any((o) => o.id == _offer.id);
  late final _customerName = _controller(_offer.customerName);
  late final _customerPhone = _controller(_offer.customerPhone);
  late final _customerEmail = _controller(_offer.customerEmail);
  late final _customerStreet = _controller(_offer.customerStreet);
  late final _customerPostalCode = _controller(_offer.customerPostalCode);
  late final _customerCity = _controller(_offer.customerCity);
  late final _bikeModel = _controller(_offer.bikeModel);
  late final _frameNumber = _controller(_offer.frameNumber);
  late final _problem = _controller(_offer.problem);
  late final _notes = _controller(_offer.notes);
  bool _dirty = false;
  bool _saving = false;
  bool _transferring = false;
  bool _routing = false;

  ShopSettings get _settings => widget.store.settings;

  TextEditingController _controller(String text) =>
      TextEditingController(text: text)..addListener(() {
        if (!_dirty) setState(() => _dirty = true);
      });

  @override
  void dispose() {
    for (final c in [
      _customerName,
      _customerPhone,
      _customerEmail,
      _customerStreet,
      _customerPostalCode,
      _customerCity,
      _bikeModel,
      _frameNumber,
      _problem,
      _notes,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _change(VoidCallback fn) => setState(() {
    fn();
    _dirty = true;
  });

  /// Fills the customer from a dealer of the CRM app.
  Future<void> _pickDealer() async {
    final dealer = await pickDealer(context, widget.store.dealers);
    if (dealer == null || !mounted) return;
    // Replace everything, so nothing of a previously entered customer stays.
    _customerName.text = dealer.name;
    _customerPhone.text = dealer.phone;
    _customerEmail.text = dealer.email;
    _customerStreet.text = dealer.street;
    _customerPostalCode.text = dealer.postalCode;
    _customerCity.text = dealer.city;
  }

  Offer _collect() => _offer
    ..customerName = _customerName.text.trim()
    ..customerPhone = _customerPhone.text.trim()
    ..customerEmail = _customerEmail.text.trim()
    ..customerStreet = _customerStreet.text.trim()
    ..customerPostalCode = _customerPostalCode.text.trim()
    ..customerCity = _customerCity.text.trim()
    ..bikeModel = _bikeModel.text.trim()
    ..frameNumber = _frameNumber.text.trim()
    ..problem = _problem.text.trim()
    ..notes = _notes.text.trim();

  void _snack(String text) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr(context, text))));

  /// Saves to the shared database. Returns false (and says why) on failure.
  Future<bool> _save({bool close = true}) async {
    if (_saving) return false;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await widget.store.saveOffer(_collect().copy());
      var crmCreated = false;
      Object? crmError;
      try {
        crmCreated = await widget.store.saveCustomerToCrm(saved);
      } catch (e) {
        // The offer is already saved. Keep it saved and tell the user that
        // the CRM update needs attention.
        crmError = e;
      }
      // A new offer gets its final number on save; someone else may have
      // taken the provisional one meanwhile.
      final renumbered = saved.number != _offer.number;
      _offer.number = saved.number;
      if (saved.lines.any((l) => l.sku.isNotEmpty)) {
        await widget.store.rememberPartPrices(
          saved.lines,
          hasListPrice: widget.store.hasListPrice,
        );
      }
      if (!mounted) return true;
      setState(() => _dirty = false);
      if (renumbered) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('${tr(context, 'Gespeichert als')} ${saved.number}'),
          ),
        );
      }
      if (crmCreated) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr(context, 'Kunde im CRM gespeichert.'))),
        );
      }
      if (crmError != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${tr(context, 'Angebot gespeichert, aber Kunde konnte nicht im CRM gespeichert werden.')}: ${tr(context, cloudError(crmError))}',
            ),
          ),
        );
      }
      if (close) Navigator.of(context).pop();
      return true;
    } catch (e) {
      if (mounted) _snack(tr(context, cloudError(e)));
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addLine(LineKind kind) async {
    final line = await showLineDialog(
      context,
      kind: kind,
      hourlyRateCents: _settings.hourlyRateCents,
      currency: _settings.currency,
    );
    if (line != null) _change(() => _offer.lines.add(line));
  }

  Future<void> _editLine(int index) async {
    final line = await showLineDialog(
      context,
      line: _offer.lines[index],
      hourlyRateCents: _settings.hourlyRateCents,
      currency: _settings.currency,
    );
    if (line == null) return;
    // The dialog makes a new line; keep it marked as the travel line.
    final travel = _offer.lines[index].travel;
    _change(() => _offer.lines[index] = line.copyWith(travel: travel));
  }

  /// Prices the travel to the customer by the driving distance from the
  /// shop, and adds the travel line or updates the existing one.
  Future<void> _addTravel() async {
    final address = _collect().customerAddress;
    if (_offer.customerPlace.isEmpty) {
      _snack('Bitte zuerst PLZ und Ort des Kunden eingeben.');
      return;
    }
    final languageCode = Localizations.localeOf(context).languageCode;
    setState(() => _routing = true);
    try {
      final route = await widget.store.routeToCustomer(address);
      if (!mounted) return;
      final zones = _settings.travelZones;
      final line = travelLine(route.km, zones, languageCode: languageCode);
      final index = _offer.travelLineIndex;
      _change(() {
        if (index < 0) {
          _offer.lines.add(line);
        } else {
          // Keep a discount given on the travel.
          _offer.lines[index] = line.copyWith(
            discountPercent: _offer.lines[index].discountPercent,
          );
        }
      });
      final zone = travelZoneFor(route.km, zones);
      _snack(
        [
          trParams(context, '{km} km bis {place}', {
            'km': route.km.round(),
            'place': route.to,
          }),
          if (!route.precise)
            tr(context, 'Strasse nicht gefunden, nur der Ort'),
          if (zone != null)
            '${tr(context, 'Zone')} ${zone.number}: ${formatMoney(zone.zone.priceCents, _settings.currency)}'
          else
            tr(context, 'Weiter als die letzte Zone, bitte Preis eintragen'),
        ].join(' · '),
      );
    } catch (e) {
      if (mounted) _snack(routeError(e));
    } finally {
      if (mounted) setState(() => _routing = false);
    }
  }

  Future<void> _addFromPriceList() async {
    final presets = await showPresetPicker(
      context,
      widget.store.presets,
      hourlyRateCents: _settings.hourlyRateCents,
      currency: _settings.currency,
    );
    if (presets == null || presets.isEmpty) return;
    _change(() {
      for (final p in presets) {
        _offer.lines.addAll(
          p
              .toLines(_settings.hourlyRateCents)
              .map(
                (line) =>
                    line.copyWith(description: tr(context, line.description)),
              ),
        );
      }
    });
  }

  Future<void> _addFromCatalog() async {
    final store = widget.store;
    final product = await showCatalogPicker(
      context,
      products: store.catalog,
      priceOf: store.priceFor,
      currency: _settings.currency,
      extraProducts: store.customProducts,
      stockOf: store.stockFor,
    );
    if (product == null || !mounted) return;
    final line = await showLineDialog(
      context,
      isNew: true,
      priceNote: store.priceFor(product) > 0
          ? null
          : tr(context, 'Nicht in der Produktliste, bitte Preis eintragen'),
      line: OfferLine(
        kind: LineKind.part,
        description: product.name,
        quantity: 1,
        unitPriceCents: store.priceFor(product),
        sku: product.sku,
      ),
      hourlyRateCents: _settings.hourlyRateCents,
      currency: _settings.currency,
    );
    if (line != null) _change(() => _offer.lines.add(line));
  }

  Future<void> _editDiscount() async {
    final discount = await showDiscountDialog(
      context,
      discount: _offer.discount,
      currency: _settings.currency,
    );
    if (discount == null) return;
    _change(() => _offer.discount = discount.isEmpty ? null : discount);
  }

  Future<void> _pickValidUntil() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _offer.validUntil,
      firstDate: DateTime(_offer.createdAt.year - 1),
      lastDate: DateTime(_offer.createdAt.year + 2),
    );
    if (picked != null) _change(() => _offer.validUntil = picked);
  }

  /// Saves the offer PDF where the user picks: Files on iPhone, a folder
  /// on Android, the downloads folder in the browser.
  Future<void> _downloadPdf(Offer offer) async {
    final messenger = ScaffoldMessenger.of(context);
    final languageCode = Localizations.localeOf(context).languageCode;
    try {
      final bytes = await buildOfferPdf(
        offer,
        _settings,
        languageCode: languageCode,
      );
      final saved = await FilePicker.saveFile(
        fileName: offerFileName(offer),
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'PDF speichern',
      );
      if (saved != null) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr(context, 'PDF gespeichert'))),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${tr(context, 'PDF konnte nicht gespeichert werden')}: $e',
          ),
        ),
      );
    }
  }

  Future<void> _onAction(_Action action) async {
    // Anything handed out must be saved, with its final number.
    if (action != _Action.delete &&
        (_dirty || _isNew) &&
        !await _save(close: false)) {
      return;
    }
    if (!mounted) return;
    final offer = _collect();
    switch (action) {
      case _Action.preview:
        final shared = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => OfferPdfPreviewPage(
              offer: offer.copy(),
              settings: _settings,
              languageCode: Localizations.localeOf(context).languageCode,
            ),
          ),
        );
        if (shared == true) await _askMarkSent();
      case _Action.share:
        final bytes = await buildOfferPdf(
          offer,
          _settings,
          languageCode: Localizations.localeOf(context).languageCode,
        );
        await Printing.sharePdf(bytes: bytes, filename: offerFileName(offer));
        await _askMarkSent();
      case _Action.download:
        await _downloadPdf(offer);
      case _Action.print:
        await Printing.layoutPdf(
          name: offerFileName(offer),
          onLayout: (_) => buildOfferPdf(
            offer,
            _settings,
            languageCode: Localizations.localeOf(context).languageCode,
          ),
        );
      case _Action.copy:
        await Clipboard.setData(
          ClipboardData(
            text: offerText(
              offer,
              _settings,
              languageCode: Localizations.localeOf(context).languageCode,
            ),
          ),
        );
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr(context, 'Text kopiert'))));
        }
      case _Action.bexio:
        await _transferToBexio(offer);
      case _Action.delete:
        final ok = await confirm(
          context,
          title: tr(context, 'Angebot löschen?'),
          message:
              '${tr(context, 'Angebot')} ${offer.number} ${tr(context, 'wird endgültig gelöscht.')}',
          action: tr(context, 'Löschen'),
        );
        if (!ok) return;
        try {
          await widget.store.deleteOffer(offer.id);
          if (mounted) Navigator.of(context).pop();
        } catch (e) {
          if (mounted) _snack(tr(context, cloudError(e)));
        }
    }
  }

  BexioLink? get _bexio => widget.store.bexioLink(_offer.id);

  /// Creates the saved offer as a quote in bexio, or copies the bexio number
  /// if it is there already.
  Future<void> _transferToBexio(Offer offer) async {
    final link = _bexio;
    if (link != null && link.isDone) {
      await Clipboard.setData(ClipboardData(text: link.number));
      if (mounted)
        _snack('${tr(context, 'bexio-Nr. kopiert')}: ${link.number}');
      return;
    }
    if (offer.customerName.isEmpty) {
      _snack('Bitte zuerst den Namen des Kunden eingeben.');
      return;
    }
    if (offer.lines.isEmpty || offer.lines.any((l) => l.missingPrice)) {
      _snack('Alle Positionen brauchen einen Preis.');
      return;
    }
    final ok = await confirm(
      context,
      title: tr(context, 'In bexio anlegen?'),
      message: trParams(
        context,
        'Angebot {number} wird in bexio als Offerte angelegt. Der Kunde wird über E-Mail oder Telefon in bexio gesucht und sonst neu erfasst. Spätere Änderungen hier werden nicht übertragen.',
        {'number': offer.number},
      ),
      action: tr(context, 'Anlegen'),
    );
    if (!ok || !mounted) return;
    setState(() => _transferring = true);
    try {
      final result = await widget.store.transferToBexio(offer.id);
      if (!mounted) return;
      final missing = result.missingArticles.length;
      _snack(
        [
          result.existing
              ? '${tr(context, 'Bereits in bexio als')} ${result.number}'
              : '${tr(context, 'In bexio angelegt als')} ${result.number}',
          if (missing == 1)
            tr(
              context,
              '1 Teil ist in bexio kein Artikel und wurde als freie Position übertragen',
            ),
          if (missing > 1)
            trCount(
              context,
              '{count} Teile sind in bexio keine Artikel und wurden als freie Positionen übertragen',
              missing,
            ),
        ].join('. '),
      );
    } catch (e) {
      if (mounted) _snack(bexioError(e));
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  /// After a draft was shared, offers to set its status to "Gesendet".
  Future<void> _askMarkSent() async {
    if (_offer.status != OfferStatus.draft || !mounted) return;
    final markSent = await confirm(
      context,
      title: tr(context, 'Als gesendet markieren?'),
      message: tr(
        context,
        'Angebot wurde geteilt. Status auf „Gesendet“ setzen?',
      ),
      action: tr(context, 'Gesendet'),
    );
    if (!markSent) return;
    _change(() => _offer.status = OfferStatus.sent);
    await _save(close: false);
  }

  @override
  Widget build(BuildContext context) {
    final totals = _offer.totals(_settings);
    final missingPrices = _offer.lines.where((l) => l.missingPrice).length;
    String money(int cents) => formatMoney(cents, _settings.currency);
    final theme = Theme.of(context);

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await confirm(
          context,
          title: tr(context, 'Änderungen verwerfen?'),
          message: tr(context, 'Das Angebot hat ungespeicherte Änderungen.'),
          action: tr(context, 'Verwerfen'),
        );
        if (discard && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_offer.number),
          actions: [
            IconButton(
              tooltip: tr(context, 'PDF-Vorschau'),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: () => _onAction(_Action.preview),
            ),
            PopupMenuButton<_Action>(
              onSelected: _onAction,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _Action.preview,
                  child: ListTile(
                    leading: Icon(Icons.picture_as_pdf_outlined),
                    title: Text(tr(context, 'PDF-Vorschau')),
                  ),
                ),
                PopupMenuItem(
                  value: _Action.share,
                  child: ListTile(
                    leading: Icon(Icons.share),
                    title: Text(tr(context, 'PDF teilen')),
                  ),
                ),
                PopupMenuItem(
                  value: _Action.download,
                  child: ListTile(
                    leading: Icon(Icons.download),
                    title: Text(tr(context, 'PDF speichern')),
                  ),
                ),
                PopupMenuItem(
                  value: _Action.print,
                  child: ListTile(
                    leading: Icon(Icons.print),
                    title: Text(tr(context, 'Drucken')),
                  ),
                ),
                PopupMenuItem(
                  value: _Action.copy,
                  child: ListTile(
                    leading: Icon(Icons.copy),
                    title: Text(tr(context, 'Als Text kopieren')),
                  ),
                ),
                PopupMenuItem(
                  value: _Action.bexio,
                  enabled: !_transferring && !(_bexio?.isPending ?? false),
                  child: ListTile(
                    leading: const Icon(Icons.cloud_upload_outlined),
                    title: Text(
                      _bexio?.isDone ?? false
                          ? tr(context, 'bexio-Nr. kopieren')
                          : tr(context, 'In bexio anlegen'),
                    ),
                  ),
                ),
                if (!_isNew)
                  PopupMenuItem(
                    value: _Action.delete,
                    child: ListTile(
                      leading: Icon(Icons.delete_outline),
                      title: Text(tr(context, 'Löschen')),
                    ),
                  ),
              ],
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 100),
          children: [
            _Section(
              title: tr(context, 'Status'),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final s in OfferStatus.values)
                      ChoiceChip(
                        label: Text(tr(context, s.label)),
                        selected: _offer.status == s,
                        onSelected: (_) => _change(() => _offer.status = s),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${tr(context, 'Erstellt')} ${formatDate(_offer.createdAt)}',
                    ),
                    TextButton.icon(
                      onPressed: _pickValidUntil,
                      icon: const Icon(Icons.event, size: 18),
                      label: Text(
                        '${tr(context, 'Gültig bis')} ${formatDate(_offer.validUntil)}',
                      ),
                    ),
                  ],
                ),
                ListenableBuilder(
                  listenable: widget.store,
                  builder: (context, _) => _BexioStatus(
                    link: _bexio,
                    transferring: _transferring,
                    onTransfer: () => _onAction(_Action.bexio),
                  ),
                ),
              ],
            ),
            _Section(
              title: tr(context, 'Kunde'),
              children: [
                ListenableBuilder(
                  listenable: widget.store,
                  builder: (context, _) => widget.store.dealers.isEmpty
                      ? const SizedBox.shrink()
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _pickDealer,
                            icon: const Icon(Icons.storefront_outlined),
                            label: Text(tr(context, 'Händler aus dem CRM')),
                          ),
                        ),
                ),
                TextField(
                  controller: _customerName,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr(context, 'Name')),
                ),
                TextField(
                  controller: _customerPhone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Telefon'),
                  ),
                ),
                TextField(
                  controller: _customerEmail,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(labelText: tr(context, 'E-Mail')),
                ),
                TextField(
                  controller: _customerStreet,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Strasse und Nr.'),
                  ),
                ),
                Row(
                  children: [
                    SizedBox(
                      width: 96,
                      child: TextField(
                        controller: _customerPostalCode,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tr(context, 'PLZ'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _customerCity,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(
                          labelText: tr(context, 'Ort'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            _Section(
              title: tr(context, 'Fahrrad'),
              children: [
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _bikeModel,
                  builder: (context, value, _) => Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final model in bikeModels)
                        ChoiceChip(
                          label: Text(model),
                          selected: value.text.trim() == model,
                          // Tapping the selected model clears it again.
                          onSelected: (on) => _bikeModel.text = on ? model : '',
                        ),
                    ],
                  ),
                ),
                TextField(
                  controller: _bikeModel,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Modell'),
                    hintText: tr(context, 'oder anderes Modell eingeben'),
                  ),
                ),
                TextField(
                  controller: _frameNumber,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Rahmennummer'),
                  ),
                ),
                TextField(
                  controller: _problem,
                  minLines: 2,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: tr(context, 'Befund / Kundenwunsch'),
                    hintText: tr(
                      context,
                      'z.B. Bremse hinten schleift, Kette rostig',
                    ),
                  ),
                ),
              ],
            ),
            _Section(
              title: tr(context, 'Positionen'),
              children: [
                if (_offer.lines.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      tr(
                        context,
                        'Noch keine Positionen. Reparaturen aus der Preisliste '
                        'oder Teile aus dem Katalog wählen, oder Teile und '
                        'Arbeit einzeln erfassen.',
                      ),
                    ),
                  ),
                for (var i = 0; i < _offer.lines.length; i++)
                  _LineTile(
                    line: _offer.lines[i],
                    stock: _offer.lines[i].sku.isEmpty
                        ? null
                        : widget.store.stockFor(_offer.lines[i].sku),
                    currency: _settings.currency,
                    onTap: () => _editLine(i),
                    onDelete: () => _change(() => _offer.lines.removeAt(i)),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _addFromPriceList,
                      icon: const Icon(Icons.list_alt),
                      label: Text(tr(context, 'Aus Preisliste')),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _addFromCatalog,
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: Text(tr(context, 'Teil aus Katalog')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _addLine(LineKind.part),
                      icon: const Icon(Icons.settings_outlined),
                      label: Text(tr(context, 'Teil')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _addLine(LineKind.labour),
                      icon: const Icon(Icons.build_outlined),
                      label: Text(tr(context, 'Arbeit')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _addLine(LineKind.flat),
                      icon: const Icon(Icons.sell_outlined),
                      label: Text(tr(context, 'Pauschale')),
                    ),
                    OutlinedButton.icon(
                      key: const Key('add-travel'),
                      onPressed: _routing ? null : _addTravel,
                      icon: _routing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.directions_car_outlined),
                      label: Text(
                        tr(
                          context,
                          _offer.travelLineIndex < 0
                              ? 'Anfahrt berechnen'
                              : 'Anfahrt neu berechnen',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            _Section(
              title: tr(context, 'Summe'),
              children: [
                if (missingPrices > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      missingPrices == 1
                          ? tr(context, '1 Position hat noch keinen Preis.')
                          : trCount(
                              context,
                              '{count} Positionen haben noch keinen Preis.',
                              missingPrices,
                            ),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                _SumRow(tr(context, 'Material'), money(totals.partsCents)),
                _SumRow(tr(context, 'Arbeit'), money(totals.labourCents)),
                if (_offer.discount case final discount?)
                  InkWell(
                    onTap: _editDiscount,
                    child: _SumRow(
                      formatOfferDiscount(
                        discount,
                        languageCode: Localizations.localeOf(context)
                            .languageCode,
                      ),
                      money(-totals.discountCents),
                    ),
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _editDiscount,
                      icon: const Icon(Icons.percent, size: 18),
                      label: Text(tr(context, 'Rabatt auf das Angebot')),
                    ),
                  ),
                if (totals.vatRate > 0 && !totals.pricesIncludeVat)
                  _SumRow(
                    '${tr(context, 'MwSt')} ${formatVatRate(totals.vatRate)}%',
                    money(totals.vatCents),
                  ),
                const Divider(),
                _SumRow(
                  tr(context, 'Total'),
                  money(totals.totalCents),
                  bold: true,
                ),
                if (totals.vatRate > 0 && totals.pricesIncludeVat)
                  _SumRow(
                    '${tr(context, 'inkl.')} ${formatVatRate(totals.vatRate)}% ${tr(context, 'MwSt')}',
                    money(totals.vatCents),
                  ),
              ],
            ),
            _Section(
              title: tr(context, 'Bemerkungen'),
              children: [
                TextField(
                  controller: _notes,
                  minLines: 2,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: tr(
                      context,
                      'z.B. Teile bestellt, Lieferzeit ca. 1 Woche',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _saving ? null : () => _save(),
          icon: const Icon(Icons.check),
          label: Text(tr(context, 'Speichern')),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 6),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          ...children,
        ],
      ),
    ),
  );
}

class _LineTile extends StatelessWidget {
  const _LineTile({
    required this.line,
    required this.stock,
    required this.currency,
    required this.onTap,
    required this.onDelete,
  });

  final OfferLine line;

  /// Stock in the shared inventory, null for parts not stocked there.
  final StockLevel? stock;
  final String currency;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    final stock = this.stock;
    final shortage = stock != null && stock.total < line.quantity;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: Icon(
        line.travel
            ? Icons.directions_car_outlined
            : switch (line.kind) {
                LineKind.labour => Icons.build_outlined,
                LineKind.flat => Icons.sell_outlined,
                LineKind.part => Icons.settings_outlined,
              },
      ),
      title: Text(tr(context, line.description)),
      subtitle: Text(
        [
          if (line.sku.isNotEmpty) '${tr(context, 'Art.-Nr.')} ${line.sku}',
          if (stock != null)
            stockLabel(stock, context) +
                (shortage ? ' (${tr(context, 'zu wenig')})' : ''),
          line.missingPrice
              ? '${formatLineQuantity(line, languageCode: Localizations.localeOf(context).languageCode)} · ${tr(context, 'Preis fehlt')}'
              : '${formatLineQuantity(line, languageCode: Localizations.localeOf(context).languageCode)} × ${formatMoney(line.unitPriceCents, currency)}',
          if (line.hasDiscount && !line.missingPrice)
            formatLineDiscount(
              line,
              languageCode: Localizations.localeOf(context).languageCode,
            ),
        ].join(' · '),
        style: line.missingPrice || shortage ? TextStyle(color: error) : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            line.isFree && !line.missingPrice
                ? tr(context, 'Gratis')
                : formatMoney(line.totalCents, currency),
          ),
          IconButton(
            tooltip: tr(context, 'Position entfernen'),
            icon: const Icon(Icons.close),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _SumRow extends StatelessWidget {
  const _SumRow(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = bold
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(value, style: style),
        ],
      ),
    );
  }
}

/// Message for a failed call of the bexio Cloud Function.
String bexioError(Object error) {
  if (error is FirebaseFunctionsException) {
    return switch (error.code) {
      'not-found' => 'Die bexio-Anbindung ist noch nicht eingerichtet.',
      'unavailable' || 'deadline-exceeded' =>
        'Keine Verbindung zu bexio. Bitte erneut versuchen.',
      'unauthenticated' ||
      'permission-denied' => error.message ?? 'Keine Berechtigung.',
      _ => error.message ?? 'Übertragung an bexio fehlgeschlagen.',
    };
  }
  return cloudError(error);
}

String routeError(Object error) {
  if (error is FirebaseFunctionsException) {
    return switch (error.code) {
      'not-found' => 'Die Routenberechnung ist noch nicht eingerichtet.',
      'deadline-exceeded' =>
        'Keine Verbindung zur Routenberechnung. Bitte erneut versuchen.',
      'internal' =>
        'Die Strecke konnte nicht berechnet werden. Bitte erneut versuchen.',
      _ => error.message ?? 'Die Strecke konnte nicht berechnet werden. Bitte erneut versuchen.',
    };
  }
  return cloudError(error);
}

/// The offer's bexio number, a running transfer or the last error.
class _BexioStatus extends StatelessWidget {
  const _BexioStatus({
    required this.link,
    required this.transferring,
    required this.onTransfer,
  });

  final BexioLink? link;
  final bool transferring;
  final VoidCallback onTransfer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final link = this.link;
    if (transferring || (link?.isPending ?? false)) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        title: Text(tr(context, 'Wird an bexio übertragen …')),
      );
    }
    if (link == null) return const SizedBox.shrink();
    if (link.isDone) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.cloud_done_outlined),
        title: Text('bexio ${link.number}'),
        subtitle: Text(
          tr(context, 'Änderungen hier werden nicht nach bexio übertragen.'),
        ),
        trailing: IconButton(
          tooltip: tr(context, 'bexio-Nr. kopieren'),
          icon: const Icon(Icons.copy, size: 20),
          onPressed: onTransfer,
        ),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.cloud_off_outlined, color: theme.colorScheme.error),
      title: Text(tr(context, 'bexio-Übertragung fehlgeschlagen')),
      subtitle: Text(link.error),
      trailing: TextButton(
        onPressed: onTransfer,
        child: Text(tr(context, 'Erneut')),
      ),
    );
  }
}
