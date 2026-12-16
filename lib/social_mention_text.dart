import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:http/http.dart' as http;
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';

/// Exact handle tokens only; do not interpret email addresses as mentions.
Iterable<RegExpMatch> socialMentions(String body) => RegExp(
  r'(?<![a-zA-Z0-9_@.])@([a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])',
).allMatches(body);

class SocialMentionText extends StatefulWidget {
  const SocialMentionText({
    super.key,
    required this.body,
    required this.user,
    this.cloud,
    required this.source,
    required this.scope,
  });
  final String source;
  final int scope;
  final String body, user;
  final MiauCloud? cloud;
  @override
  State<SocialMentionText> createState() => _SocialMentionTextState();
}

class _SocialMentionTextState extends State<SocialMentionText> {
  final _recognizers = <TapGestureRecognizer>[];
  bool _busy = false;

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  Future<void> _open(String handle) async {
    if (_busy) return;
    _busy = true;
    final client = widget.cloud == null ? http.Client() : null;
    try {
      final cloud = widget.cloud ?? MiauCloud(client!);
      final headers = await cloud.headers(expectedUser: widget.user);
      final response =
          await IntegrationHttp(cloud.client, const Duration(seconds: 20)).post(
            Uri.parse('$cloudUrl/rest/v1/rpc/miauboxd_social_resolve_mention'),
            headers: headers,
            body: jsonEncode({
              'scope': widget.scope,
              'source_id': widget.source,
              'mentioned_handle': handle,
            }),
          );
      await cloud.requireAccount(expectedUser: widget.user);
      final target = response.statusCode == 200
          ? jsonDecode(response.body)
          : null;
      final profile = target is String
          ? await SocialConnections(
              cloud,
            ).profile(target, expectedUser: widget.user)
          : null;
      if (!mounted) return;
      if (profile == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Perfil indisponível.')));
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => VisitorSocialProfilePage(
            profileId: profile.id,
            expectedUser: widget.user,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível abrir o perfil.')),
        );
      }
    } finally {
      client?.close();
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    final spans = <InlineSpan>[];
    var start = 0;
    for (final match in socialMentions(widget.body)) {
      if (match.start > start) {
        spans.add(TextSpan(text: widget.body.substring(start, match.start)));
      }
      final handle = match.group(1)!.toLowerCase();
      final recognizer = TapGestureRecognizer()..onTap = () => _open(handle);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: match.group(0),
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
          recognizer: recognizer,
        ),
      );
      start = match.end;
    }
    if (start < widget.body.length) {
      spans.add(TextSpan(text: widget.body.substring(start)));
    }
    return Text.rich(TextSpan(children: spans));
  }
}
