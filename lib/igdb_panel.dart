// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'igdb.dart';
import 'miau_spacing.dart';
import 'shared_catalog.dart';
import 'library.dart';

class IgdbSettings extends StatefulWidget {
  const IgdbSettings({super.key});
  @override
  State<IgdbSettings> createState() => _IgdbSettingsState();
}

class _IgdbSettingsState extends State<IgdbSettings> {
  final storage = const FlutterSecureStorage();
  Future<void> configure() async {
    if (kIsWeb) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('IGDB na versão web'),
          content: const Text(
            'A IGDB não aceita consultas diretas de navegadores. O Miauboxd usa o catálogo compartilhado na web quando disponível. Suas credenciais pessoais continuam disponíveis no Android.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Entendi'),
            ),
          ],
        ),
      );
      return;
    }
    final id = TextEditingController(
      text: await storage.read(key: IgdbClient.clientIdKey),
    );
    final secret = TextEditingController(
      text: await storage.read(key: IgdbClient.secretKey),
    );
    if (!mounted) {
      id.dispose();
      secret.dispose();
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('IGDB — tempo estimado de jogo'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sharedCatalogEnabled)
                const Text(
                  'O tempo estimado usa o catálogo Miau automaticamente. Credenciais próprias são opcionais e têm prioridade; ao atingir seu limite, o app tenta o catálogo compartilhado.',
                ),
              const Text(
                '1. Crie uma conta Twitch e habilite a autenticação em dois fatores.\n2. No console de desenvolvedor, registre uma aplicação do tipo confidencial, com categoria Application Integration e URL de redirecionamento http://localhost.\n3. Copie o Client ID e gere um Client Secret. Cole os dois abaixo. Use credenciais próprias e não as compartilhe.',
              ),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.https('dev.twitch.tv', '/console/apps'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('Abrir Twitch Developer Console'),
              ),
              const SizedBox(height: MiauSpacing.buttonGap),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.https('api-docs.igdb.com', '/'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('Documentação oficial da IGDB'),
              ),
              TextField(
                controller: id,
                decoration: const InputDecoration(labelText: 'Client ID'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: secret,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Client Secret'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Os tempos são estimativas da comunidade, não horas efetivamente jogadas. As credenciais ficam no armazenamento seguro deste dispositivo.',
              ),
            ],
          ),
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'disconnect'),
            child: const Text('Remover credenciais pessoais'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'save'),
            child: const Text('Salvar e testar'),
          ),
        ],
      ),
    );
    final clientId = id.text.trim();
    final clientSecret = secret.text.trim();
    id.dispose();
    secret.dispose();
    if (!mounted || action == null) return;
    if (action == 'save' && (clientId.isEmpty || clientSecret.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Preencha as duas credenciais.')),
      );
      return;
    }
    for (final key in [IgdbClient.tokenKey, IgdbClient.expiryKey]) {
      await storage.delete(key: key);
    }
    if (action == 'disconnect') {
      await storage.delete(key: IgdbClient.clientIdKey);
      await storage.delete(key: IgdbClient.secretKey);
      if (mounted) setState(() {});
      return;
    }
    await storage.write(key: IgdbClient.clientIdKey, value: clientId);
    await storage.write(key: IgdbClient.secretKey, value: clientSecret);
    final client = http.Client();
    String message;
    try {
      await IgdbClient(
        client,
        await SharedPreferences.getInstance(),
      ).testConnection();
      message = 'IGDB conectada!';
    } catch (_) {
      message = 'Não foi possível conectar à IGDB. Confira as credenciais.';
    } finally {
      client.close();
    }
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.timer_outlined),
    title: const Text('IGDB — tempo estimado de jogo'),
    subtitle: Text(
      kIsWeb
          ? 'Catálogo compartilhado na web'
          : 'Credenciais pessoais · configuração e teste de conexão',
    ),
    onTap: configure,
  );
}

class GameEstimatePanel extends StatefulWidget {
  const GameEstimatePanel({
    super.key,
    required this.entry,
    this.compact = false,
  });
  final MediaEntry entry;
  final bool compact;
  @override
  State<GameEstimatePanel> createState() => _GameEstimatePanelState();
}

class _GameEstimatePanelState extends State<GameEstimatePanel> {
  final client = http.Client();
  late Future<({bool? configured, GameEstimate? estimate})> pending = load();

  Future<({bool? configured, GameEstimate? estimate})> load() async {
    bool? configured;
    try {
      final igdb = IgdbClient(client, await SharedPreferences.getInstance());
      configured = await igdb.configured();
      if (!configured) return (configured: false, estimate: null);
      final estimate = await igdb.estimate(
        widget.entry,
        cacheOnly: widget.compact,
      );
      return (configured: true, estimate: estimate);
    } catch (_) {
      return (configured: configured, estimate: null);
    }
  }

  @override
  void didUpdateWidget(covariant GameEstimatePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.entry.title != widget.entry.title ||
        oldWidget.entry.releaseYear != widget.entry.releaseYear) {
      pending = load();
    }
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<({bool? configured, GameEstimate? estimate})>(
    future: pending,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return widget.compact
            ? const SizedBox.shrink()
            : const LinearProgressIndicator();
      }
      final value = snapshot.data?.estimate;
      if (value == null) {
        return widget.compact
            ? const SizedBox.shrink()
            : Text(
                snapshot.data?.configured == false
                    ? 'Tempo estimado indisponível. Configure a IGDB nos Ajustes.'
                    : 'Tempo estimado indisponível.',
              );
      }
      if (widget.compact) {
        return Text(
          'História: ${formatGameSeconds(value.main)} · IGDB',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tempo estimado de jogo',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text('História principal: ${formatGameSeconds(value.main)}'),
          Text('História + extras: ${formatGameSeconds(value.extras)}'),
          Text('Completar 100%: ${formatGameSeconds(value.complete)}'),
          TextButton(
            onPressed: () => launchUrl(
              Uri.https('www.igdb.com', '/'),
              mode: LaunchMode.externalApplication,
            ),
            child: Text(
              'Fonte: IGDB${value.count == null ? "" : " · ${value.count} contribuições"}',
            ),
          ),
        ],
      );
    },
  );
}
