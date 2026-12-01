import 'package:flutter/services.dart';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'brand.dart';
import 'format.dart';
import 'models.dart';

final _ink = PdfColor.fromHex('#111111');
final _grey = PdfColor.fromHex('#666666');

String _pdfTr(String german, String languageCode) => languageCode == 'fr'
    ? {
            'Reparaturangebot': 'Offre de réparation',
            'Datum': 'Date',
            'Gültig bis': 'Valable jusqu’au',
            'Kunde': 'Client',
            'Fahrrad': 'Vélo',
            'Befund': 'Diagnostic',
            'Befund / Auftrag': 'Diagnostic / commande',
            'gratis': 'offert',
            'Gratis': 'Offert',
            'Summe Positionen': 'Total des éléments',
            'Zwischensumme': 'Sous-total',
            'MwSt': 'TVA',
            'Total': 'Total',
            'inkl.': 'dont',
            'Seite': 'Page',
            'Beschreibung': 'Description',
            'Menge': 'Quantité',
            'Einzelpreis': 'Prix unitaire',
            'Betrag': 'Montant',
            'Material': 'Matériel',
            'Arbeit': 'Main-d’œuvre',
            'Bemerkungen': 'Remarques',
            'Ort, Datum': 'Lieu, date',
            'Auftrag erteilt (Unterschrift)': 'Commande validée (signature)',
            'Teil': 'Pièce',
            'Pauschale': 'Forfait',
            'Platten beheben, Schlauch ersetzen':
                'Réparer une crevaison, remplacer la chambre à air',
            'Reifen ersetzen': 'Remplacer le pneu',
            'Bremsbeläge ersetzen (pro Rad)':
                'Remplacer les plaquettes de frein (par roue)',
            'Bremsscheibe ersetzen': 'Remplacer le disque de frein',
            'Bremse entlüften': 'Purger le frein',
            'Kette ersetzen': 'Remplacer la chaîne',
            'Schaltung einstellen': 'Régler le dérailleur',
            'Schaltzug ersetzen': 'Remplacer le câble de dérailleur',
            'Speiche ersetzen': 'Remplacer un rayon',
            'Laufrad zentrieren': 'Centrer la roue',
            'Licht reparieren': 'Réparer l’éclairage',
            'Elektrik-/Akku-Diagnose': 'Diagnostic électrique / batterie',
            'Service komplett': 'Service complet',
            'Kleine Reparatur': 'Petite réparation',
            'Mittlere Reparatur': 'Réparation moyenne',
            'Grosse Reparatur': 'Grande réparation',
            'Umfangreiche Reparatur': 'Réparation importante',
            'Fatbike-Schlauch': 'Chambre à air de fatbike',
            'Fatbike-Reifen': 'Pneu de fatbike',
            'Bremsbeläge (Paar)': 'Plaquettes de frein (paire)',
            'Kette': 'Chaîne',
            'Schaltzug': 'Câble de dérailleur',
            'Speiche': 'Rayon',
            'Dieses Angebot basiert auf einer Sichtprüfung. Zeigen sich bei der Reparatur weitere Schäden, melden wir uns vor zusätzlichen Arbeiten.': 'Cette offre se base sur une inspection visuelle. Si d’autres dommages sont constatés pendant la réparation, nous vous contacterons avant tout travail supplémentaire.',
            'Platten beheben, Schlauch ersetzen':
                'Réparer une crevaison, remplacer la chambre à air',
            'Reifen ersetzen': 'Remplacer le pneu',
            'Bremsbeläge ersetzen (pro Rad)':
                'Remplacer les plaquettes de frein (par roue)',
            'Bremsscheibe ersetzen': 'Remplacer le disque de frein',
            'Bremse entlüften': 'Purger le frein',
            'Kette ersetzen': 'Remplacer la chaîne',
            'Schaltung einstellen': 'Régler le dérailleur',
            'Schaltzug ersetzen': 'Remplacer le câble de dérailleur',
            'Speiche ersetzen': 'Remplacer un rayon',
            'Laufrad zentrieren': 'Centrer la roue',
            'Licht reparieren': 'Réparer l’éclairage',
            'Elektrik-/Akku-Diagnose': 'Diagnostic électrique / batterie',
            'Service komplett': 'Service complet',
            'Kleine Reparatur': 'Petite réparation',
            'Mittlere Reparatur': 'Réparation moyenne',
            'Grosse Reparatur': 'Grande réparation',
            'Umfangreiche Reparatur': 'Réparation importante',
            'Fatbike-Schlauch': 'Chambre à air de fatbike',
            'Fatbike-Reifen': 'Pneu de fatbike',
            'Bremsbeläge (Paar)': 'Plaquettes de frein (paire)',
            'Bremsscheibe': 'Disque de frein',
            'Kette': 'Chaîne',
            'Schaltzug': 'Câble de dérailleur',
            'Speiche': 'Rayon',
            'Dieses Angebot basiert auf einer Sichtprüfung. Zeigen sich bei der Reparatur weitere Schäden, melden wir uns vor zusätzlichen Arbeiten.': 'Cette offre se base sur une inspection visuelle. Si d’autres dommages sont constatés pendant la réparation, nous vous contacterons avant tout travail supplémentaire.',
          }[german] ??
          german
    : german;

String offerFileName(Offer offer) =>
    'Reparaturangebot_${offer.number}.pdf'.replaceAll(RegExp(r'[^\w.-]'), '_');

/// Plain-text version of the offer, for pasting into messages or e-mails.
String offerText(
  Offer offer,
  ShopSettings settings, {
  String languageCode = 'de',
}) {
  final totals = offer.totals(settings);
  String money(int cents) => formatMoney(cents, settings.currency);
  final b = StringBuffer()
    ..writeln(
      '${settings.companyName} – ${_pdfTr('Reparaturangebot', languageCode)} ${offer.number}',
    )
    ..writeln(defaultShopAddress)
    ..writeln(
      '${_pdfTr('Datum', languageCode)}: ${formatDate(offer.createdAt)}',
    )
    ..writeln(
      '${_pdfTr('Gültig bis', languageCode)}: ${formatDate(offer.validUntil)}',
    );
  if (offer.customerName.isNotEmpty)
    b.writeln('${_pdfTr('Kunde', languageCode)}: ${offer.customerName}');
  final bike = [
    offer.bikeModel,
    if (offer.frameNumber.isNotEmpty) 'Rahmen-Nr. ${offer.frameNumber}',
  ].where((s) => s.isNotEmpty).join(', ');
  if (bike.isNotEmpty) b.writeln('${_pdfTr('Fahrrad', languageCode)}: $bike');
  if (offer.problem.isNotEmpty) {
    b
      ..writeln()
      ..writeln('${_pdfTr('Befund', languageCode)}: ${offer.problem}');
  }
  b.writeln();
  for (final line in offer.lines) {
    final price =
        '${formatLineQuantity(line, languageCode: languageCode)} × ${money(line.unitPriceCents)}';
    b.writeln(
      '- ${line.description}'
      '${line.sku.isEmpty ? '' : ' (Art.-Nr. ${line.sku})'}: '
      '${line.isFree
          ? '$price, ${_pdfTr('gratis', languageCode)}'
          : line.hasDiscount
          ? '$price = ${money(line.grossCents)}, '
                '${formatLineDiscount(line, languageCode: languageCode)} = ${money(line.totalCents)}'
          : '$price = ${money(line.totalCents)}'}',
    );
  }
  b.writeln();
  if (offer.discount case final discount? when totals.discountCents > 0) {
    b
      ..writeln(
        '${_pdfTr('Summe Positionen', languageCode)}: ${money(totals.itemsCents)}',
      )
      ..writeln(
        '${formatOfferDiscount(discount, languageCode: languageCode)}: ${money(-totals.discountCents)}',
      );
  }
  if (totals.vatRate > 0 && !totals.pricesIncludeVat) {
    b
      ..writeln(
        '${_pdfTr('Zwischensumme', languageCode)}: ${money(totals.linesCents)}',
      )
      ..writeln(
        '${_pdfTr('MwSt', languageCode)} ${formatVatRate(totals.vatRate)}%: ${money(totals.vatCents)}',
      );
  }
  b.writeln('${_pdfTr('Total', languageCode)}: ${money(totals.totalCents)}');
  if (totals.vatRate > 0 && totals.pricesIncludeVat) {
    b.writeln(
      '${_pdfTr('inkl.', languageCode)} ${formatVatRate(totals.vatRate)}% ${_pdfTr('MwSt', languageCode)}: ${money(totals.vatCents)}',
    );
  }
  if (offer.notes.isNotEmpty) {
    b
      ..writeln()
      ..writeln(offer.notes);
  }
  if (settings.footer.isNotEmpty) {
    b
      ..writeln()
      ..writeln(_pdfTr(settings.footer, languageCode));
  }
  return b.toString().trimRight();
}

Future<Uint8List> buildOfferPdf(
  Offer offer,
  ShopSettings settings, {
  String languageCode = 'de',
}) async {
  final totals = offer.totals(settings);
  String money(int cents) => formatMoney(cents, settings.currency);
  final logo = pw.MemoryImage(
    (await rootBundle.load(logoAsset)).buffer.asUint8List(),
  );
  // The logo already reads "Molenstraat Fatbikes"; only a different company
  // name (e.g. the legal entity) is printed underneath.
  final showCompanyName =
      settings.companyName.trim().isNotEmpty &&
      settings.companyName.trim().toLowerCase() != 'molenstraat fatbikes';
  // Noto Sans covers umlauts, €, dashes and typographic quotes, which the
  // built-in PDF fonts cannot render.
  final doc = pw.Document(
    title: '${_pdfTr('Reparaturangebot', languageCode)} ${offer.number}',
    author: settings.companyName,
    theme: pw.ThemeData.withFont(
      base: pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
      ),
      bold: pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
      ),
    ),
  );

  pw.Widget label(String text) => pw.Text(
    text.toUpperCase(),
    style: pw.TextStyle(fontSize: 8, color: _grey, letterSpacing: 0.6),
  );

  pw.Widget infoBlock(String title, List<String> rows) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      label(title),
      pw.SizedBox(height: 3),
      for (final row in rows.where((r) => r.trim().isNotEmpty))
        pw.Text(row, style: const pw.TextStyle(fontSize: 10)),
    ],
  );

  pw.Widget sumRow(String name, String value, {bool bold = false}) => pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.end,
    children: [
      pw.SizedBox(
        width: 160,
        child: pw.Text(
          name,
          style: pw.TextStyle(
            fontSize: bold ? 12 : 10,
            fontWeight: bold ? pw.FontWeight.bold : null,
          ),
        ),
      ),
      pw.SizedBox(
        width: 100,
        child: pw.Text(
          value,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            fontSize: bold ? 12 : 10,
            fontWeight: bold ? pw.FontWeight.bold : null,
          ),
        ),
      ),
    ],
  );

  final cellStyle = const pw.TextStyle(fontSize: 9.5);
  final headerStyle = pw.TextStyle(
    fontSize: 9,
    fontWeight: pw.FontWeight.bold,
    color: PdfColors.white,
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 36),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          '${offer.number} · ${_pdfTr('Seite', languageCode)} ${context.pageNumber}/${context.pagesCount}',
          style: pw.TextStyle(fontSize: 8, color: _grey),
        ),
      ),
      build: (context) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Image(logo, height: 30),
                  pw.SizedBox(height: 8),
                  if (showCompanyName)
                    pw.Text(
                      settings.companyName,
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  for (final row in [
                    ...defaultShopAddress.split('\n'),
                    settings.phone,
                    settings.email,
                  ].where((r) => r.trim().isNotEmpty))
                    pw.Text(
                      row,
                      style: pw.TextStyle(fontSize: 9, color: _grey),
                    ),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(
                  _pdfTr('Reparaturangebot', languageCode),
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'Nr. ${offer.number}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  '${_pdfTr('Datum', languageCode)}: ${formatDate(offer.createdAt)}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  '${_pdfTr('Gültig bis', languageCode)}: ${formatDate(offer.validUntil)}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.Divider(color: _ink, thickness: 1.2),
        pw.SizedBox(height: 10),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: infoBlock(_pdfTr('Kunde', languageCode), [
                offer.customerName,
                offer.customerStreet,
                offer.customerPlace,
                offer.customerPhone,
                offer.customerEmail,
              ]),
            ),
            pw.Expanded(
              child: infoBlock(_pdfTr('Fahrrad', languageCode), [
                offer.bikeModel,
                if (offer.frameNumber.isNotEmpty)
                  'Rahmen-Nr. ${offer.frameNumber}',
              ]),
            ),
          ],
        ),
        if (offer.problem.trim().isNotEmpty) ...[
          pw.SizedBox(height: 12),
          infoBlock(_pdfTr('Befund / Auftrag', languageCode), [offer.problem]),
        ],
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          headers: [
            'Pos.',
            _pdfTr('Beschreibung', languageCode),
            _pdfTr('Menge', languageCode),
            _pdfTr('Einzelpreis', languageCode),
            _pdfTr('Betrag', languageCode),
          ],
          data: [
            for (var i = 0; i < offer.lines.length; i++)
              [
                '${i + 1}',
                '${_pdfTr(offer.lines[i].kind.label, languageCode)}: ${offer.lines[i].description}'
                    '${offer.lines[i].sku.isEmpty ? '' : '\nArt.-Nr. ${offer.lines[i].sku}'}'
                    '${offer.lines[i].hasDiscount && !offer.lines[i].isFree ? '\n${formatLineDiscount(offer.lines[i], languageCode: languageCode)} '
                              '(${money(-offer.lines[i].discountCents)})' : ''}',
                formatLineQuantity(offer.lines[i], languageCode: languageCode),
                money(offer.lines[i].unitPriceCents),
                offer.lines[i].isFree
                    ? _pdfTr('Gratis', languageCode)
                    : money(offer.lines[i].totalCents),
              ],
          ],
          headerStyle: headerStyle,
          headerDecoration: pw.BoxDecoration(color: _ink),
          cellStyle: cellStyle,
          cellPadding: const pw.EdgeInsets.symmetric(
            horizontal: 5,
            vertical: 4,
          ),
          columnWidths: {
            0: const pw.FixedColumnWidth(28),
            1: const pw.FlexColumnWidth(),
            2: const pw.FixedColumnWidth(52),
            3: const pw.FixedColumnWidth(76),
            4: const pw.FixedColumnWidth(76),
          },
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
          },
          border: null,
          rowDecoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
            ),
          ),
        ),
        pw.SizedBox(height: 10),
        if (totals.partsCents > 0 && totals.labourCents > 0) ...[
          sumRow(_pdfTr('Material', languageCode), money(totals.partsCents)),
          sumRow(_pdfTr('Arbeit', languageCode), money(totals.labourCents)),
        ] else if (totals.discountCents > 0)
          sumRow(
            _pdfTr('Summe Positionen', languageCode),
            money(totals.itemsCents),
          ),
        if (offer.discount case final discount? when totals.discountCents > 0)
          sumRow(
            formatOfferDiscount(discount, languageCode: languageCode),
            money(-totals.discountCents),
          ),
        if (totals.vatRate > 0 && !totals.pricesIncludeVat) ...[
          sumRow(
            _pdfTr('Zwischensumme', languageCode),
            money(totals.linesCents),
          ),
          sumRow(
            '${_pdfTr('MwSt', languageCode)} ${formatVatRate(totals.vatRate)}%',
            money(totals.vatCents),
          ),
        ],
        pw.SizedBox(height: 4),
        sumRow(
          _pdfTr('Total', languageCode),
          money(totals.totalCents),
          bold: true,
        ),
        if (totals.vatRate > 0 && totals.pricesIncludeVat)
          sumRow(
            '${_pdfTr('inkl.', languageCode)} ${formatVatRate(totals.vatRate)}% ${_pdfTr('MwSt', languageCode)}',
            money(totals.vatCents),
          ),
        if (offer.notes.trim().isNotEmpty) ...[
          pw.SizedBox(height: 16),
          infoBlock(_pdfTr('Bemerkungen', languageCode), [offer.notes]),
        ],
        if (settings.footer.trim().isNotEmpty) ...[
          pw.SizedBox(height: 16),
          pw.Text(
            _pdfTr(settings.footer, languageCode),
            style: pw.TextStyle(fontSize: 9, color: _grey),
          ),
        ],
        pw.SizedBox(height: 36),
        pw.Row(
          children: [
            pw.Expanded(
              child: _signatureLine(_pdfTr('Ort, Datum', languageCode)),
            ),
            pw.SizedBox(width: 30),
            pw.Expanded(
              child: _signatureLine(
                _pdfTr('Auftrag erteilt (Unterschrift)', languageCode),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  return doc.save();
}

pw.Widget _signatureLine(String caption) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  children: [
    pw.Container(height: 0.6, color: PdfColors.grey600),
    pw.SizedBox(height: 3),
    pw.Text(caption, style: pw.TextStyle(fontSize: 8, color: _grey)),
  ],
);
