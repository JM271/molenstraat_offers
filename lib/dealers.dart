import 'package:flutter/material.dart';

import 'app_locale.dart';

/// A dealer from the Molenstraat CRM app, stored in
/// `workshops/molenstraat/crmContacts`. This app only reads them; dealers
/// are added and edited in the CRM.
class CrmDealer {
  const CrmDealer({
    required this.id,
    required this.name,
    this.contactPerson = '',
    this.phone = '',
    this.email = '',
    this.street = '',
    this.postalCode = '',
    this.city = '',
  });

  factory CrmDealer.fromJson(Map<String, dynamic> json) {
    String text(String key) => (json[key] as String? ?? '').trim();
    return CrmDealer(
      id: text('id'),
      name: text('name'),
      contactPerson: text('contactPerson'),
      phone: text('phone'),
      email: text('email'),
      street: text('street'),
      postalCode: text('postalCode'),
      city: text('city'),
    );
  }

  final String id;
  final String name;
  final String contactPerson;
  final String phone;
  final String email;
  final String street;
  final String postalCode;
  final String city;

  /// "8400 Winterthur"
  String get place => [postalCode, city].where((s) => s.isNotEmpty).join(' ');

  /// One line under the name in the list: person, place, phone.
  String get details =>
      [contactPerson, place, phone].where((s) => s.isNotEmpty).join(' · ');

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '$name $contactPerson $city $postalCode $email $phone'
        .toLowerCase()
        .contains(q);
  }
}

/// Lets the user search the CRM dealers and pick one; null if cancelled.
Future<CrmDealer?> pickDealer(BuildContext context, List<CrmDealer> dealers) =>
    showModalBottomSheet<CrmDealer>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _DealerSheet(dealers: dealers),
    );

class _DealerSheet extends StatefulWidget {
  const _DealerSheet({required this.dealers});

  final List<CrmDealer> dealers;

  @override
  State<_DealerSheet> createState() => _DealerSheetState();
}

class _DealerSheetState extends State<_DealerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final found = widget.dealers.where((d) => d.matches(_query)).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                key: const Key('dealer-search'),
                decoration: InputDecoration(
                  labelText: tr(context, 'Händler suchen'),
                  hintText: tr(context, 'Name, Ort oder Telefon'),
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            Expanded(
              child: found.isEmpty
                  ? Center(child: Text(tr(context, 'Kein Händler gefunden.')))
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, i) {
                        final dealer = found[i];
                        return ListTile(
                          leading: const Icon(Icons.storefront_outlined),
                          title: Text(dealer.name),
                          subtitle: dealer.details.isEmpty
                              ? null
                              : Text(dealer.details),
                          onTap: () => Navigator.pop(context, dealer),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
