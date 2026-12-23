// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'miau_spacing.dart';

const personalBookCatalogKey = 'device_personal_book_catalog_v1';
const _titleToken = '{titulo}';

/// Accepts a browser URL, optionally with the title in a query value.
/// Never contacts the catalog from app code, and never sends account data.
Uri? personalBookCatalogUri(String address, String title) {
  final input = address.trim();
  if (input.isEmpty ||
      input.contains(RegExp(r'[\s\\]')) ||
      input.contains('#') ||
      input.contains(RegExp(r'%(?![0-9a-fA-F]{2})'))) {
    return null;
  }
  if (input.contains(_titleToken)) {
    final query = input.indexOf('?');
    if (query < 0 ||
        input.substring(0, query).contains(_titleToken) ||
        !input.substring(query + 1).split('&').every((field) {
          final equals = field.indexOf('=');
          return !field.contains(_titleToken) ||
              (equals > 0 && !field.substring(0, equals).contains(_titleToken));
        })) {
      return null;
    }
  }
  try {
    final uri = Uri.tryParse(
      input.replaceAll(_titleToken, Uri.encodeQueryComponent(title.trim())),
    );
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.port < 1 ||
        uri.port > 65535) {
      return null;
    }
    return uri;
  } on FormatException {
    return null;
  }
}

/// The account backup may contain the catalog address, never URL credentials.
bool personalBookCatalogCanSync(String value) {
  // Deliberate clearing, distinct from legacy absence.
  if (value.isEmpty) return true;
  if (value.length > 2048) return false;
  final uri = personalBookCatalogUri(value, 'Livro');
  if (uri == null) return false;
  final sensitive = RegExp(
    r'token|secret|password|passwd|credential|signature|authorization|session|apikey|accesskey|bearer|^auth$|^key$|^pass$',
    caseSensitive: false,
  );
  return !uri.queryParametersAll.keys.any(
    (key) => sensitive.hasMatch(key.replaceAll(RegExp(r'[-_]'), '')),
  );
}

class PersonalBookCatalogSettings extends StatefulWidget {
  const PersonalBookCatalogSettings({
    super.key,
    required this.prefs,
    this.onChanged,
  });

  final SharedPreferences prefs;
  final VoidCallback? onChanged;

  @override
  State<PersonalBookCatalogSettings> createState() =>
      _PersonalBookCatalogSettingsState();
}

class _PersonalBookCatalogSettingsState
    extends State<PersonalBookCatalogSettings> {
  Future<void> _edit() async {
    final prefs = widget.prefs;
    final current = prefs.getString(personalBookCatalogKey) ?? '';
    final address = await showDialog<String>(
      context: context,
      builder: (context) => _PersonalBookCatalogForm(initialAddress: current),
    );
    if (address == null || !mounted) return;
    // Keep the explicit empty value so clearing the link can sync too.
    final saved = await prefs.setString(personalBookCatalogKey, address);
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar o endereço.')),
      );
      return;
    }
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.travel_explore_outlined),
    title: const Text('Meu catálogo de livros'),
    subtitle: Text(
      !prefsAddressIsSet
          ? 'Adicionar endereço'
          : personalBookCatalogCanSync(
              widget.prefs.getString(personalBookCatalogKey) ?? '',
            )
          ? 'Configurado • sincronizável pela Conta Miau'
          : 'Configurado apenas neste aparelho (endereço sensível)',
    ),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: _edit,
  );

  bool get prefsAddressIsSet =>
      (widget.prefs.getString(personalBookCatalogKey) ?? '').isNotEmpty;
}

class _PersonalBookCatalogForm extends StatefulWidget {
  const _PersonalBookCatalogForm({required this.initialAddress});

  final String initialAddress;

  @override
  State<_PersonalBookCatalogForm> createState() =>
      _PersonalBookCatalogFormState();
}

class _PersonalBookCatalogFormState extends State<_PersonalBookCatalogForm> {
  final _form = GlobalKey<FormState>();
  late final _address = TextEditingController(text: widget.initialAddress);

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Meu catálogo de livros'),
    content: Form(
      key: _form,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Use um endereço acessível deste aparelho, pela sua rede '
              'ou VPN privada. Não coloque senha nem token no link; endereços sem credenciais podem acompanhar a Conta Miau.',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 2048,
              decoration: const InputDecoration(
                labelText: 'Endereço do catálogo',
                hintText: 'http://192.168.1.10:8743/',
                counterText: '',
              ),
              validator: (value) =>
                  personalBookCatalogUri(value ?? '', 'Livro') == null
                  ? 'Informe um endereço HTTP ou HTTPS válido.'
                  : null,
            ),
            const Text(
              'Se o catálogo aceitar busca pelo link, use {titulo} como '
              'valor do parâmetro de pesquisa.',
            ),
          ],
        ),
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      if (widget.initialAddress.isNotEmpty)
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Remover'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState?.validate() ?? false) {
            Navigator.pop(context, _address.text.trim());
          }
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}

class PersonalBookCatalogActions extends StatelessWidget {
  const PersonalBookCatalogActions({
    super.key,
    required this.prefs,
    required this.title,
  });

  final SharedPreferences? prefs;
  final String title;

  @override
  Widget build(BuildContext context) {
    final address = prefs?.getString(personalBookCatalogKey);
    final uri = address == null ? null : personalBookCatalogUri(address, title);
    if (uri == null) return const SizedBox.shrink();
    return Wrap(
      spacing: MiauSpacing.buttonGap,
      runSpacing: MiauSpacing.buttonGap,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          onPressed: () async {
            var opened = false;
            try {
              opened = await launchUrl(
                uri,
                mode: LaunchMode.externalApplication,
                webOnlyWindowName: '_blank',
              );
            } catch (_) {
              // The browser or platform may not allow opening the URL.
            }
            if (!opened && context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(
                  content: Text('Não foi possível abrir o catálogo.'),
                ),
              );
            }
          },
          icon: const Icon(Icons.travel_explore_outlined),
          label: const Text('Buscar no meu catálogo'),
        ),
        if (!address!.contains(_titleToken))
          IconButton(
            tooltip: 'Copiar título para pesquisar',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: title));
                if (!context.mounted) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(content: Text('Título copiado.')),
                );
              } catch (_) {
                if (!context.mounted) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(content: Text('Não foi possível copiar.')),
                );
              }
            },
          ),
      ],
    );
  }
}
