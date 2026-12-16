// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:http/http.dart' as http;
import 'cloud_backup.dart';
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
  });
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
      final profile = await SocialConnections(
        cloud,
      ).find(handle, expectedUser: widget.user);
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
