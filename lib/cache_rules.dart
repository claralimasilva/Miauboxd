/// Regras puras do cache de catálogo, sem rede, banco ou Flutter.
library;

/// Une chamadas iguais em andamento feitas por donos diferentes.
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
