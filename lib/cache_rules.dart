/// Regras puras do cache de catálogo, sem rede, banco ou Flutter.
library;

import 'package:miau_core/miau_core.dart';

/// Une chamadas iguais em andamento feitas por donos diferentes.
///
/// Complementa o `InFlight` do miau_core, que vale dentro de um cliente e
/// repassa o erro a todos: aqui fechar uma tela não pode derrubar outra.
///
/// Quem acompanha só aproveita uma resposta utilizável. Se o dono falhar ou
/// for encerrado, [join] devolve null e quem esperava faz a própria consulta.
class CallSharing<T> {
  final _running = <String, (Object, Future<T>)>{};

  Future<T?> join(
    String key,
    Object owner, {
    required bool Function(T) usable,
  }) async {
    final current = _running[key];
    // Um dono nunca espera por si mesmo (ex.: tentativa pela chave Miau).
    if (current == null || identical(current.$1, owner)) return null;
    try {
      final value = await current.$2;
      return usable(value) ? value : null;
    } catch (_) {
      return null;
    }
  }

  Future<T> run(String key, Object owner, Future<T> Function() call) async {
    final future = call();
    final entry = (owner, future);
    _running[key] = entry;
    try {
      return await future;
    } finally {
      if (identical(_running[key]?.$2, future)) _running.remove(key);
    }
  }
}

final _validImdbIdRe = RegExp(r'^tt[0-9]{1,12}$');

/// Returns true only for syntactically valid IMDb identifiers (`tt...`).
bool isValidImdbId(String? value) =>
    value != null && _validImdbIdRe.hasMatch(value.trim());

final _omdbMissing = RegExp(
  r'^(?:(?:movie|series|season|episode|game)(?: or (?:season|episode))? not found|incorrect imdb id)[!.]?$',
  caseSensitive: false,
);

/// Lê o que cada catálogo informa no corpo e classifica pela regra comum.
///
/// [json] é o corpo já decodificado; [invalidJson] avisa que não foi possível.
/// Em [shared], só o erro próprio `not_found` vale como "não existe": a
/// plataforma também responde 404 quando a função não está publicada.
ResponseOutcome catalogOutcome(
  int status,
  Object? json, {
  bool invalidJson = false,
  bool shared = false,
}) {
  final body = json is Map ? json : null;
  // Uma página 404 qualquer não prova que a obra não existe.
  if ((status == 404 || status == 410) &&
      (body == null || (shared && body['error'] != 'not_found'))) {
    return ResponseOutcome.rejected;
  }
  final refused = status == 200 && body?['Response'] == 'False';
  final error = refused ? '${body?['Error'] ?? ''}'.trim().toLowerCase() : '';
  final outcome = classifyResponse(
    status,
    quotaInBody: const [
      'request limit',
      'rate limit',
      'daily limit',
      'quota exceeded',
    ].any(error.contains),
    notFoundInBody: _omdbMissing.hasMatch(error),
    invalidBody: status == 200 && invalidJson,
  );
  // Recusa informada com status 200: chave inválida, por exemplo. Não é
  // defeito do provedor, então não pode contar para a pausa.
  return outcome == ResponseOutcome.success &&
          (refused || (status == 200 && body?['errors'] != null))
      ? ResponseOutcome.rejected
      : outcome;
}
