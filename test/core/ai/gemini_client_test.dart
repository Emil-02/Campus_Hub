import 'dart:convert';
import 'dart:typed_data';

import 'package:campusmate/core/ai/gemini_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _geminiOk =
    '{"candidates":[{"content":{"parts":[{"text":"{\\"ok\\":true}"}]}}]}';

GeminiClient _client(
  MockClientHandler handler, {
  String? supabaseUrl = 'https://demo.supabase.co',
  String? publishableKey = 'sb_publishable_demo',
  String? token = 'user-jwt',
}) {
  return GeminiClient.forSupabase(
    supabaseUrl: supabaseUrl,
    publishableKey: publishableKey,
    accessToken: () => token,
    client: MockClient(handler),
  );
}

Future<String> _errorFor(int status, [Object? body]) async {
  final client = _client(
    (_) async => http.Response(body == null ? '' : jsonEncode(body), status),
  );
  try {
    await client.generateJson(prompt: 'x');
  } on GeminiException catch (error) {
    return error.message;
  }
  fail('expected a GeminiException for $status');
}

void main() {
  test('calls the gemini Edge Function with the user session', () async {
    late http.Request sent;
    final client = _client((request) async {
      sent = request;
      return http.Response(_geminiOk, 200);
    });

    final text = await client.generateJson(
      prompt: 'Baca KRS',
      imageBytes: Uint8List.fromList([1, 2, 3]),
      imageMimeType: 'image/png',
    );

    expect(text, '{"ok":true}');
    expect(sent.method, 'POST');
    expect(sent.url.toString(), 'https://demo.supabase.co/functions/v1/gemini');
    expect(sent.headers['Authorization'], 'Bearer user-jwt');
    expect(sent.headers['apikey'], 'sb_publishable_demo');
    expect(jsonDecode(sent.body), {
      'prompt': 'Baca KRS',
      'image': base64Encode([1, 2, 3]),
      'mimeType': 'image/png',
    });
  });

  test('sends text-only prompts without image fields', () async {
    late http.Request sent;
    final client = _client((request) async {
      sent = request;
      return http.Response(_geminiOk, 200);
    });

    await client.generateJson(prompt: 'Pesan dosen');

    expect(jsonDecode(sent.body), {'prompt': 'Pesan dosen'});
  });

  test('never sends a Gemini API key from the app', () async {
    late http.Request sent;
    final client = _client((request) async {
      sent = request;
      return http.Response(_geminiOk, 200);
    });

    await client.generateJson(prompt: 'x');

    expect(sent.url.host, isNot(contains('googleapis')));
    expect(sent.headers.keys, isNot(contains('x-goog-api-key')));
  });

  test('requires Supabase to be configured', () async {
    for (final client in [
      _client((_) async => fail('no request expected'), supabaseUrl: null),
      _client((_) async => fail('no request expected'), supabaseUrl: 'nope'),
      _client((_) async => fail('no request expected'), publishableKey: ''),
    ]) {
      await expectLater(
        client.generateJson(prompt: 'x'),
        throwsA(
          isA<GeminiException>().having(
            (e) => e.message,
            'message',
            contains('SUPABASE_URL'),
          ),
        ),
      );
    }
  });

  test('requires a signed-in user', () async {
    final client = _client(
      (_) async => fail('no request expected'),
      token: null,
    );

    await expectLater(
      client.generateJson(prompt: 'x'),
      throwsA(
        isA<GeminiException>().having(
          (e) => e.message,
          'message',
          contains('Masuk'),
        ),
      ),
    );
  });

  test('explains server-side errors', () async {
    expect(await _errorFor(401), contains('Masuk ulang'));
    expect(await _errorFor(404), contains('belum di-deploy'));
    expect(
      await _errorFor(503, {'error': 'ai_not_configured'}),
      contains('GEMINI_API_KEY'),
    );
    expect(await _errorFor(413), contains('terlalu besar'));
    expect(
      await _errorFor(429, {'error': 'daily_limit_reached'}),
      contains('hari ini'),
    );
    expect(
      await _errorFor(429, {'error': 'upstream_quota'}),
      contains('Kuota Gemini'),
    );
    expect(await _errorFor(502, 'not an object'), contains('kode 502'));
  });

  test('turns connection failures into a readable error', () async {
    final client = _client(
      (_) async => throw http.ClientException('connection refused'),
    );

    await expectLater(
      client.generateJson(prompt: 'x'),
      throwsA(
        isA<GeminiException>().having(
          (e) => e.message,
          'message',
          contains('Tidak bisa terhubung'),
        ),
      ),
    );
  });

  test('still reports an empty Gemini answer', () async {
    final client = _client(
      (_) async => http.Response('{"candidates":[]}', 200),
    );

    await expectLater(
      client.generateJson(prompt: 'x'),
      throwsA(isA<GeminiException>()),
    );
  });

  test('stripCodeFence removes a markdown fence', () {
    expect(jsonDecode(GeminiClient.stripCodeFence('```json\n{"a":1}\n```')), {
      'a': 1,
    });
    expect(GeminiClient.stripCodeFence(' {"a":1} '), '{"a":1}');
  });
}
