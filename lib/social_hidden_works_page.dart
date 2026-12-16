// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'library.dart';
import 'social_hidden_works.dart';

/// Memory owned by the parent profile, never persisted across sessions.
class HiddenWorksCache {
  (String, DateTime, Set<String>)? _value;

  Set<String>? read(String user) {
    final value = _value;
    if (value == null ||
        value.$1 != user ||
        DateTime.now().difference(value.$2) >= const Duration(minutes: 2)) {
      clear();
      return null;
    }
    return Set.of(value.$3);
  }

  void store(String user, Set<String> keys) {
    _value = (user, DateTime.now(), Set.of(keys));
  }

  void clear() => _value = null;
}

class SocialHiddenWorksPage extends StatefulWidget {
  const SocialHiddenWorksPage({
    super.key,
    required this.expectedUser,
    required this.entries,
    this.cache,
    this.onChanged,
    this.clientFactory,
  });

  final HiddenWorksCache? cache;
  final VoidCallback? onChanged;
  final http.Client Function()? clientFactory;

  final String expectedUser;
  final List<MediaEntry> entries;

  @override
  State<SocialHiddenWorksPage> createState() => _SocialHiddenWorksPageState();
}

class _SocialHiddenWorksPageState extends State<SocialHiddenWorksPage> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _service = SocialHiddenWorks(_cloud);
  late final _cache = widget.cache ?? HiddenWorksCache();
  Set<String>? _hidden;
  String _query = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load(useCache: true);
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _load({bool useCache = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cloud.requireAccount(expectedUser: widget.expectedUser);
      if (!mounted) return;
      final cached = _cache.read(widget.expectedUser);
      if (useCache && cached != null) {
        setState(() => _hidden = cached);
        return;
      }
      final keys = await _service.read(expectedUser: widget.expectedUser);
      if (!mounted) return;
      _cache.store(widget.expectedUser, keys);
      setState(() => _hidden = keys);
    } catch (error) {
      _cache.clear();
      if (mounted) {
        setState(() {
          _hidden = null;
          _error = AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change(MediaEntry entry, bool hidden) async {
    if (_busy || _hidden == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.setHidden(
        entry,
        expectedUser: widget.expectedUser,
        hidden: hidden,
      );
      if (!mounted) return;
      setState(() {
        if (hidden) {
          _hidden!.add(socialWorkKey(entry));
        } else {
          _hidden!.remove(socialWorkKey(entry));
        }
      });
      _cache.store(widget.expectedUser, _hidden!);
      widget.onChanged?.call();
    } catch (error) {
      _cache.clear();
      if (mounted) {
        setState(() {
          _hidden = null;
          _error = AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries
        .where((entry) => entry.title.toLowerCase().contains(_query))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Obras ocultas'),
        actions: [
          IconButton(
            tooltip: 'Atualizar',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Ocultar uma obra impede que ela, suas avaliações e atividades '
              'apareçam no perfil social. Seus registros locais são preservados.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'Buscar na biblioteca',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
            ),
          ),
          if (_busy && _hidden == null) const LinearProgressIndicator(),
          if (_error != null) ...[
            Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
            TextButton(
              onPressed: _busy ? null : _load,
              child: const Text('Tentar novamente'),
            ),
          ],
          if (_hidden != null)
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('Nenhuma obra encontrada.'))
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        final hidden = _hidden!.contains(socialWorkKey(entry));
                        return SwitchListTile(
                          title: Text(entry.title),
                          subtitle: Text(
                            entry.source.isEmpty
                                ? entry.kind.name
                                : entry.source,
                          ),
                          value: hidden,
                          onChanged: _busy
                              ? null
                              : (value) => _change(entry, value),
                          secondary: Icon(
                            hidden
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                        );
                      },
                    ),
            ),
        ],
      ),
    );
  }
}
