import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:miauboxd/app_failure.dart';

void main() {
  test(
    'HTTP errors distinguish credentials, permissions, timeout, conflicts and limits',
    () {
      expect(AppFailure.fromStatus(401), FailureKind.credentials);
      expect(
        AppFailure.fromStatus(401, account: true),
        FailureKind.authentication,
      );
      expect(AppFailure.fromStatus(403), FailureKind.forbidden);
      expect(AppFailure.fromStatus(408), FailureKind.timeout);
      expect(AppFailure.fromStatus(504), FailureKind.timeout);
      expect(AppFailure.fromStatus(409), FailureKind.conflict);
      expect(AppFailure.fromStatus(429), FailureKind.rateLimited);
      expect(AppFailure.fromStatus(503), FailureKind.unavailable);
    },
  );

  test('local messages never expose raw exceptions or credentials', () {
    const secret = 'private-token';
    final errors = <Object>[
      TimeoutException(secret),
      const SocketException(secret),
      http.ClientException(
        secret,
        Uri.https('example.test', '/', {'key': secret}),
      ),
      const FormatException(secret),
      const FileSystemException(secret),
      StateError(secret),
    ];
    final expected = [
      FailureKind.timeout,
      FailureKind.connection,
      FailureKind.connection,
      FailureKind.invalidData,
      FailureKind.storage,
      FailureKind.unknown,
    ];
    for (var i = 0; i < errors.length; i++) {
      expect(AppFailure.classify(errors[i]), expected[i]);
      expect(AppFailure.describe(errors[i]), isNot(contains(secret)));
      expect(AppFailure.describe(errors[i]), isNot(contains('example.test')));
    }
    expect(
      AppFailure.describe(const AppFailure(FailureKind.storage)),
      AppFailure.storageMessage,
    );
  });
}
