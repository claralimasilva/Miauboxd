import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Messages are controlled locally, never taken from response bodies or URLs.
enum FailureKind {
  connection,
  timeout,
  credentials,
  authentication,
  forbidden,
  rateLimited,
  unavailable,
  invalidData,
  invalidFile,
  storage,
  conflict,
  unknown,
}

class AppFailure implements Exception {
  const AppFailure(this.kind);
  final FailureKind kind;

  static FailureKind fromStatus(int status, {bool account = false}) {
    return switch (status) {
      401 => account ? FailureKind.authentication : FailureKind.credentials,
      403 => FailureKind.forbidden,
      408 || 504 => FailureKind.timeout,
      409 => FailureKind.conflict,
      429 => FailureKind.rateLimited,
      _ => FailureKind.unavailable,
    };
  }

  static FailureKind classify(
    Object error, {
    FailureKind fallback = FailureKind.unknown,
  }) {
    if (error is AppFailure) return error.kind;
    if (error is TimeoutException) return FailureKind.timeout;
    if (error is SocketException || error is http.ClientException) {
      return FailureKind.connection;
    }
    if (error is FormatException) return FailureKind.invalidData;
    if (error is FileSystemException) return FailureKind.storage;
    return fallback;
  }

  static const storageMessage =
      'Não foi possível salvar os dados. Confira o armazenamento e tente novamente.';

  static String message(FailureKind kind) => switch (kind) {
    FailureKind.connection =>
      'Não foi possível conectar. Verifique sua internet e tente novamente.',
    FailureKind.timeout => 'A consulta demorou demais. Tente novamente.',
    FailureKind.credentials => 'Verifique a chave da API nos Ajustes.',
    FailureKind.authentication =>
      'Não foi possível autenticar. Confira os dados da conta e tente novamente.',
    FailureKind.forbidden =>
      'Acesso não autorizado. Confira as permissões e credenciais.',
    FailureKind.rateLimited =>
      'Limite de consultas atingido. Tente novamente mais tarde.',
    FailureKind.unavailable =>
      'Serviço temporariamente indisponível. Tente novamente mais tarde.',
    FailureKind.invalidData =>
      'O serviço retornou dados inválidos. Tente novamente.',
    FailureKind.invalidFile =>
      'Arquivo inválido ou incompatível. Confira o formato e tente novamente.',
    FailureKind.storage => storageMessage,
    FailureKind.conflict =>
      'Os dados mudaram. Atualize a consulta antes de tentar novamente.',
    FailureKind.unknown =>
      'Não foi possível concluir a operação. Tente novamente.',
  };

  static String describe(
    Object error, {
    FailureKind fallback = FailureKind.unknown,
  }) => message(classify(error, fallback: fallback));
}
