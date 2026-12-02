import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/supabase_provider.dart';
import 'gemini_client.dart';

/// App-wide Gemini client that goes through the `gemini` Edge Function with
/// the signed-in user's session.
final geminiClientProvider = Provider<GeminiClient>((ref) {
  final config = ref.watch(environmentConfigProvider);
  final supabase = ref.watch(supabaseClientProvider);
  return GeminiClient.forSupabase(
    supabaseUrl: config.supabaseUrl,
    publishableKey: config.supabaseAnonKey,
    accessToken: () => supabase?.auth.currentSession?.accessToken,
  );
});
