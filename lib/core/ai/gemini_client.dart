import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Raised when the Gemini API cannot produce a usable answer.
final class GeminiException implements Exception {
  const GeminiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Calls Gemini through the `gemini` Supabase Edge Function, so the Gemini
/// API key stays on the server instead of shipping inside the app.
///
/// The function returns Gemini's generateContent response unchanged.
final class GeminiClient {
  GeminiClient({
    required Uri? endpoint,
    required String? publishableKey,
    required String? Function() accessToken,
    http.Client? client,
  }) : _endpoint = endpoint,
       _publishableKey = publishableKey,
       _accessToken = accessToken,
       _client = client ?? http.Client();

  /// Points the client at the `gemini` function of the project at
  /// [supabaseUrl].
  factory GeminiClient.forSupabase({
    required String? supabaseUrl,
    required String? publishableKey,
    required String? Function() accessToken,
    http.Client? client,
  }) {
    final base = supabaseUrl == null ? null : Uri.tryParse(supabaseUrl);
    return GeminiClient(
      endpoint: base == null || !base.hasAuthority
          ? null
          : base.replace(path: '/functions/v1/gemini'),
      publishableKey: publishableKey,
      accessToken: accessToken,
      client: client,
    );
  }

  final Uri? _endpoint;
  final String? _publishableKey;
  final String? Function() _accessToken;
  final http.Client _client;

  /// Sends [prompt] (plus an optional image) and returns the response text.
  Future<String> generateJson({
    required String prompt,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
  }) async {
    final endpoint = _endpoint;
    final publishableKey = _publishableKey;
    if (endpoint == null || publishableKey == null || publishableKey.isEmpty) {
      throw const GeminiException(
        'Fitur AI butuh Supabase. Isi SUPABASE_URL dan SUPABASE_ANON_KEY di '
        'file .env lalu build ulang aplikasi.',
      );
    }
    final token = _accessToken();
    if (token == null || token.isEmpty) {
      throw const GeminiException(
        'Masuk ke akun Anda dulu untuk memakai fitur AI.',
      );
    }

    final body = jsonEncode({
      'prompt': prompt,
      if (imageBytes != null) ...{
        'image': base64Encode(imageBytes),
        'mimeType': imageMimeType,
      },
    });

    final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'apikey': publishableKey,
            },
            body: body,
          )
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw const GeminiException(
        'Layanan AI tidak merespons. Periksa koneksi lalu coba lagi.',
      );
    } on http.ClientException {
      throw const GeminiException(
        'Tidak bisa terhubung ke layanan AI. Periksa koneksi lalu coba lagi.',
      );
    }

    if (response.statusCode != 200) {
      throw GeminiException(_errorMessage(response));
    }
    return _extractText(response.body);
  }

  static String _errorMessage(http.Response response) {
    String? code;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['error'] is String) {
        code = decoded['error'] as String;
      }
    } on FormatException {
      code = null;
    }
    return switch ((response.statusCode, code)) {
      (401, _) => 'Sesi Anda berakhir. Masuk ulang lalu coba lagi.',
      (404, _) =>
        'Fitur AI belum aktif di server: Edge Function "gemini" belum '
            'di-deploy.',
      (503, 'ai_not_configured') =>
        'Fitur AI belum aktif di server: secret GEMINI_API_KEY belum diatur.',
      (413, _) => 'Foto terlalu besar. Coba foto dengan resolusi lebih kecil.',
      (429, 'daily_limit_reached') =>
        'Batas pemakaian AI hari ini sudah tercapai. Coba lagi besok.',
      (429, _) =>
        'Kuota Gemini habis sementara. Tunggu sebentar lalu coba lagi.',
      (final status, _) => 'Layanan AI bermasalah (kode $status). Coba lagi.',
    };
  }

  String _extractText(String responseBody) {
    final Object? decoded;
    try {
      decoded = jsonDecode(responseBody);
    } on FormatException {
      throw const GeminiException('Respons AI tidak dapat dibaca. Coba lagi.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const GeminiException('Respons AI tidak dapat dibaca. Coba lagi.');
    }
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const GeminiException(
        'AI tidak mengembalikan hasil. Coba lagi dengan input yang lebih jelas.',
      );
    }
    final content = (candidates.first as Map<String, dynamic>)['content'];
    if (content is! Map<String, dynamic>) {
      throw const GeminiException(
        'AI tidak mengembalikan hasil. Coba lagi dengan input yang lebih jelas.',
      );
    }
    final parts = content['parts'];
    if (parts is! List) {
      throw const GeminiException(
        'AI tidak mengembalikan hasil. Coba lagi dengan input yang lebih jelas.',
      );
    }
    final text = parts
        .whereType<Map<String, dynamic>>()
        .map((part) => part['text'])
        .whereType<String>()
        .join();
    if (text.isEmpty) {
      throw const GeminiException(
        'AI tidak mengembalikan hasil. Coba lagi dengan input yang lebih jelas.',
      );
    }
    return text;
  }

  /// Removes a leading/trailing markdown code fence if present.
  static String stripCodeFence(String text) {
    final trimmed = text.trim();
    if (!trimmed.startsWith('```')) {
      return trimmed;
    }
    return trimmed
        .replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '')
        .replaceFirst(RegExp(r'```\s*$'), '');
  }
}
