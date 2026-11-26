import 'package:flutter/material.dart';

import 'app_locale.dart';

import 'package:flutter/services.dart';

import 'dialogs.dart';
import 'firebase_gate.dart';
import 'offer_store.dart';

class PriceListPage extends StatelessWidget {
  const PriceListPage({super.key, required this.store});

  final OfferStore store;

  /// Edits an entry, or adds new ones while the user picks
  /// "Speichern & neu".
  Future<void> _edit(BuildContext context, [int? index]) async {
    final preset = index == null ? null : store.presets[index];
    while (true) {
      if (!context.mounted) return;
      final result = await showPresetDialog(
        context,
        preset: preset,
        currency: store.settings.currency,
      );
      if (result == null || !context.mounted) return;
      final saved = await _guard(
        context,
        () => store.savePreset(result.preset),
      );
      if (!saved || !result.addAnother) return;
    }
  }

  /// Runs a write to the shared database and reports a failure. Returns
  /// true if it was saved.
  Future<bool> _guard(
    BuildContext context,
    Future<void> Function() write,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await write();
      return true;
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr(context, cloudError(e)))),
      );
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    // Ctrl/Cmd+N adds an entry.
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
          _edit(context),
      const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () =>
          _edit(context),
    },
    child: Focus(autofocus: true, child: _page(context)),
  );

  Widget _page(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'Preisliste'))),
    body: ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final presets = store.presets;
        final s = store.settings;
        return ListView(
          padding: const EdgeInsets.only(bottom: 100),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                tr(
                  context,
                  'Häufige Reparaturen mit Arbeitszeit und Ersatzteil. '
                  'Die Arbeitszeiten sind Richtwerte – an die eigene Werkstatt '
                  'anpassen und Teilepreise eintragen. Einen Eintrag antippen '
                  'zum Ändern, mit „Neuer Eintrag“ (Ctrl/Cmd+N) hinzufügen.',
                ),
              ),
            ),
            if (presets.isEmpty)
              Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                  child: Text(tr(context, 'Die Preisliste ist leer.')),
                ),
              ),
            for (var i = 0; i < presets.length; i++)
              Dismissible(
                key: ValueKey(presets[i].id),
                direction: DismissDirection.endToStart,
                background: Container(
                  color: Theme.of(context).colorScheme.errorContainer,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: const Icon(Icons.delete_outline),
                ),
                confirmDismiss: (_) => confirm(
                  context,
                  title: tr(context, 'Reparatur löschen?'),
                  message: Localizations.localeOf(context).languageCode == 'fr'
                      ? 'Retirer « ${tr(context, presets[i].name)} » de la liste de prix ?'
                      : '„${presets[i].name}“ aus der Preisliste entfernen?',
                  action: tr(context, 'Löschen'),
                ),
                onDismissed: (_) =>
                    _guard(context, () => store.deletePreset(presets[i].id)),
                child: ListTile(
                  title: Text(tr(context, presets[i].name)),
                  subtitle: Text(
                    presetSummary(
                      presets[i],
                      s.hourlyRateCents,
                      s.currency,
                      context,
                    ),
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => _edit(context, i),
                ),
              ),
          ],
        );
      },
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => _edit(context),
      tooltip: tr(context, 'Neuer Eintrag (Ctrl/Cmd+N)'),
      icon: const Icon(Icons.add),
      label: Text(tr(context, 'Neuer Eintrag')),
    ),
  );
}
