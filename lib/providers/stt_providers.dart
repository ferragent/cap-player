import 'provider_base.dart';

/// Speech-to-text services (OpenAI-compatible /audio/transcriptions).
/// Used only for videos that have no subtitles at all (desktop).
class SttProvider extends ServiceProvider {
  SttProvider({
    required this.id,
    required this.name,
    required this.freeTier,
    required this.baseUrl,
    required this.model,
    this.signupUrl,
    this.keyOptional = false,
  });

  @override
  final String id, name, freeTier;
  @override
  final String? signupUrl;
  final String baseUrl, model;
  final bool keyOptional;

  @override
  List<ProviderField> get fields => [
        ProviderField('url', 'API base URL', fallback: baseUrl),
        ProviderField('key', 'API key', secret: true, optional: keyOptional),
        ProviderField('model', 'Model', fallback: model),
      ];
}

final sttProviders = <SttProvider>[
  SttProvider(
      id: 'groq', name: 'Groq Whisper', freeTier: 'Free tier with a Groq key (rate-limited)',
      signupUrl: 'https://console.groq.com/keys',
      baseUrl: 'https://api.groq.com/openai/v1', model: 'whisper-large-v3'),
  SttProvider(
      id: 'local-whisper', name: 'Local Whisper server (offline)',
      freeTier: 'Completely free · e.g. faster-whisper-server / Speaches on your PC',
      signupUrl: 'https://github.com/speaches-ai/speaches',
      baseUrl: 'http://localhost:8000/v1', model: 'Systran/faster-whisper-small', keyOptional: true),
  SttProvider(
      id: 'openai-stt', name: 'OpenAI Whisper', freeTier: 'Paid (pay per minute)',
      signupUrl: 'https://platform.openai.com/api-keys',
      baseUrl: 'https://api.openai.com/v1', model: 'whisper-1'),
  SttProvider(
      id: 'custom-stt', name: 'Custom (any OpenAI-compatible)', freeTier: 'Bring your own service',
      baseUrl: '', model: '', keyOptional: true),
];

SttProvider sttProviderById(String id) =>
    sttProviders.firstWhere((p) => p.id == id, orElse: () => sttProviders.first);
