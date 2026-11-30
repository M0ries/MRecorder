import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/bangumi.dart';
import 'package:memory_taker/data/bangumi_error.dart';
import 'package:memory_taker/data/bangumi_personal_sync.dart';

void main() {
  late HttpServer server;
  late Uri base;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
  });
  tearDown(() => server.close(force: true));

  test(
    'search falls back to official legacy API without sending token',
    () async {
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.path);
        if (request.uri.path.startsWith('/v0/')) {
          expect(request.headers.value('authorization'), 'Bearer secret');
          request.response.statusCode = 502;
        } else {
          expect(request.headers.value('authorization'), isNull);
          request.response.write(
            jsonEncode({
              'list': [
                {
                  'id': request.uri.queryParameters['type'] == '2' ? 42 : 43,
                  'type': int.parse(request.uri.queryParameters['type']!),
                  'name': 'Example',
                  'name_cn': '示例',
                  'eps': 12,
                  'images': {'large': 'http://lain.bgm.tv/cover.jpg'},
                },
              ],
            }),
          );
        }
        await request.response.close();
      });
      final result = await BangumiClient(
        token: 'secret',
        apiBase: base,
      ).searchFresh('示例');
      expect(result.length, 2);
      expect(requests.length, 3);
      final subject = BangumiSubject.fromJson(
        Map<String, dynamic>.from(result.first as Map),
      );
      expect(subject.episodeCount, 12);
      expect(subject.coverUrl, startsWith('https://lain.bgm.tv/'));
    },
  );

  test('detail falls back on 502 and retains subject fields', () async {
    server.listen((request) async {
      if (request.uri.path.startsWith('/v0/')) {
        request.response.statusCode = 502;
      } else {
        request.response.write(
          jsonEncode({
            'id': 42,
            'type': 2,
            'name': 'Original',
            'name_cn': '作品',
            'summary': '简介',
            'eps': 12,
            'images': {'large': 'https://lain.bgm.tv/cover.jpg'},
          }),
        );
      }
      await request.response.close();
    });
    final result = await BangumiClient(apiBase: base).detailFresh(42);
    final subject = BangumiSubject.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
    expect(subject.summary, '简介');
    expect(subject.episodeCount, 12);
  });

  test('personal collection GET retries 502, but POST does not', () async {
    var gets = 0;
    var posts = 0;
    server.listen((request) async {
      if (request.method == 'GET') {
        gets++;
        request.response.statusCode = gets == 1 ? 502 : 200;
        if (gets > 1) request.response.write('{"username":"tester"}');
      } else {
        posts++;
        request.response.statusCode = 502;
      }
      await request.response.close();
    });
    final api = BangumiPersonalClient('secret', apiBase: base);
    expect(await api.username(), 'tester');
    expect(gets, 2);
    await expectLater(
      api.update(42, {'type': 2}),
      throwsA(isA<BangumiRequestException>()),
    );
    expect(posts, 1);
  });
}
