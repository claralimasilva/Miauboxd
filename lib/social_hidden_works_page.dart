// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'library.dart';
import 'social_hidden_works.dart';

class SocialHiddenWorksPage extends StatefulWidget {
  const SocialHiddenWorksPage({
    super.key,
    required this.expectedUser,
    required this.entries,
  });

  final String expectedUser;
  final List<MediaEntry> entries;

  @override
  State<SocialHiddenWorksPage> createState() => _SocialHiddenWorksPageState();
}

class _SocialHiddenWorksPageState extends State<SocialHiddenWorksPage> {
  final _client = http.Client();
  late final _service = SocialHiddenWorks(MiauCloud(_client));
  Set<String>? _hidden;
  String _query = '';
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
      _hidden = null;
    });
    try {
      final keys = await _service.read(expectedUser: widget.expectedUser);
      if (mounted) setState(() => _hidden = keys);
    } catch (error) {
      if (mounted) setState(() => _error = AppFailure.describe(error));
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
    } catch (error) {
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
      appBar: AppBar(title: const Text('Obras ocultas')),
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
          if (_busy) const LinearProgressIndicator(),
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
