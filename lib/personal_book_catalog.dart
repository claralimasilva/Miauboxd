// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'miau_spacing.dart';

const personalBookCatalogKey = 'device_personal_book_catalog_v1';
const _titleToken = '{titulo}';
const _titleTokens = [_titleToken, '{title}'];

bool _hasTitleToken(String value) => _titleTokens.any(value.contains);

/// Generates a parameterized search template (`/search?q={titulo}`) from a
/// user-configured catalog base URL without inferring availability.
String? personalBookCatalogSearchTemplate(
  String address, {
  String searchPath = '/search',
  String parameter = 'q',
}) {
  final input = address.trim();
  if (input.isEmpty) return null;
  if (_hasTitleToken(input)) {
    return personalBookCatalogUri(input, 'Livro') == null ? null : input;
  }
  final base = personalBookCatalogUri(input, 'Livro');
  if (base == null || base.hasQuery) return null;
  final cleanPath = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  final normalizedSearch = searchPath.startsWith('/')
      ? searchPath
      : '/$searchPath';
  final fullPath = cleanPath.endsWith(normalizedSearch)
      ? cleanPath
      : '$cleanPath$normalizedSearch';
  final built = base.replace(path: fullPath, query: null);
  final template = '${built.toString()}?$parameter=$_titleToken';
  return personalBookCatalogUri(template, 'Livro') == null ? null : template;
}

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
  if (_hasTitleToken(input)) {
    final query = input.indexOf('?');
    if (query < 0 ||
        _hasTitleToken(input.substring(0, query)) ||
        !input.substring(query + 1).split('&').every((field) {
          final equals = field.indexOf('=');
          return !_hasTitleToken(field) ||
              (equals > 0 && !_hasTitleToken(field.substring(0, equals)));
        })) {
      return null;
    }
  }
  try {
    final encoded = Uri.encodeQueryComponent(title.trim());
    var resolved = input;
    for (final token in _titleTokens) {
      resolved = resolved.replaceAll(token, encoded);
    }
    final uri = Uri.tryParse(resolved);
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
  Widget build(BuildContext context) {
    final suggested = !_hasTitleToken(_address.text)
        ? personalBookCatalogSearchTemplate(_address.text)
        : null;
    final preview = _hasTitleToken(_address.text)
        ? personalBookCatalogUri(_address.text, 'Coração de Aço')
        : null;
    return AlertDialog(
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
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Endereço do catálogo',
                  hintText: 'https://catalogo.exemplo/search?q={titulo}',
                  counterText: '',
                ),
                validator: (value) =>
                    personalBookCatalogUri(value ?? '', 'Livro') == null
                    ? 'Informe um endereço HTTP ou HTTPS válido.'
                    : null,
              ),
              const Text(
                'Para abrir resultados direto pelo título, use {titulo} na busca '
                '(por exemplo, /search?q={titulo}). O link apenas abre a pesquisa '
                'e não confirma disponibilidade.',
              ),
              if (suggested != null) ...[
                const SizedBox(height: MiauSpacing.buttonGap),
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    _address.text = suggested;
                  }),
                  icon: const Icon(Icons.search_rounded),
                  label: const Text('Usar /search?q={titulo}'),
                ),
              ],
              if (preview != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Exemplo: $preview',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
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
        if (!_hasTitleToken(address!))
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
