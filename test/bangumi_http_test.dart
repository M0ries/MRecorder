import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/bangumi_error.dart';
import 'package:memory_taker/data/bangumi_personal_sync.dart';

void main() {
  test('personal collection write sends fixed-length JSON', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final received = <String, Object?>{};
    server.listen((request) async {
      received['method'] = request.method;
      received['path'] = request.uri.path;
      received['contentType'] = request.headers.value('content-type');
      received['contentLength'] = request.contentLength;
      received['chunked'] = request.headers.chunkedTransferEncoding;
      received['body'] = await utf8.decodeStream(request);
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
    });
    final client = BangumiPersonalClient(
      'test-token',
      apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    await client.update(42, {'type': 2, 'private': true});
    expect(received['method'], 'POST');
    expect(received['path'], '/v0/users/-/collections/42');
    expect(received['contentType'], 'application/json');
    expect(received['chunked'], false);
    expect(received['contentLength'], (received['body'] as String).length);
    expect(received['body'], '{"type":2,"private":true}');
  });

  test('HTTP 415 identifies the failed collection operation', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = HttpStatus.unsupportedMediaType;
      await request.response.close();
    });
    final client = BangumiPersonalClient(
      'test-token',
      apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    await expectLater(
      client.update(42, {'type': 2}),
      throwsA(
        isA<BangumiRequestException>().having(
          (error) => error.toString(),
          'message',
          contains('POST /v0/users/-/collections/42'),
        ),
      ),
    );
  });
}
