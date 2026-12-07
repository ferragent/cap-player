/// Shared language table used by every provider.
class Lang {
  const Lang(this.code, this.name, this.native, this.locale);

  /// ISO 639-1 (or BCP-47 for regional variants such as pt-BR, zh-TW).
  final String code;
  final String name;
  final String native;

  /// Default BCP-47 locale for speech (e.g. ml-IN).
  final String locale;

  String get label => name == native ? name : '$name · $native';

  @override
  String toString() => code;
}

const languages = <Lang>[
  Lang('ml', 'Malayalam', 'മലയാളം', 'ml-IN'),
  Lang('en', 'English', 'English', 'en-US'),
  Lang('ta', 'Tamil', 'தமிழ்', 'ta-IN'),
  Lang('hi', 'Hindi', 'हिन्दी', 'hi-IN'),
  Lang('te', 'Telugu', 'తెలుగు', 'te-IN'),
  Lang('kn', 'Kannada', 'ಕನ್ನಡ', 'kn-IN'),
  Lang('bn', 'Bengali', 'বাংলা', 'bn-IN'),
  Lang('mr', 'Marathi', 'मराठी', 'mr-IN'),
  Lang('gu', 'Gujarati', 'ગુજરાતી', 'gu-IN'),
  Lang('pa', 'Punjabi', 'ਪੰਜਾਬੀ', 'pa-IN'),
  Lang('or', 'Odia', 'ଓଡ଼ିଆ', 'or-IN'),
  Lang('ur', 'Urdu', 'اردو', 'ur-IN'),
  Lang('si', 'Sinhala', 'සිංහල', 'si-LK'),
  Lang('ne', 'Nepali', 'नेपाली', 'ne-NP'),
  Lang('ar', 'Arabic', 'العربية', 'ar-SA'),
  Lang('fa', 'Persian', 'فارسی', 'fa-IR'),
  Lang('he', 'Hebrew', 'עברית', 'he-IL'),
  Lang('tr', 'Turkish', 'Türkçe', 'tr-TR'),
  Lang('es', 'Spanish', 'Español', 'es-ES'),
  Lang('fr', 'French', 'Français', 'fr-FR'),
  Lang('de', 'German', 'Deutsch', 'de-DE'),
  Lang('it', 'Italian', 'Italiano', 'it-IT'),
  Lang('pt', 'Portuguese', 'Português', 'pt-PT'),
  Lang('pt-BR', 'Portuguese (Brazil)', 'Português (Brasil)', 'pt-BR'),
  Lang('nl', 'Dutch', 'Nederlands', 'nl-NL'),
  Lang('pl', 'Polish', 'Polski', 'pl-PL'),
  Lang('ru', 'Russian', 'Русский', 'ru-RU'),
  Lang('uk', 'Ukrainian', 'Українська', 'uk-UA'),
  Lang('el', 'Greek', 'Ελληνικά', 'el-GR'),
  Lang('ro', 'Romanian', 'Română', 'ro-RO'),
  Lang('hu', 'Hungarian', 'Magyar', 'hu-HU'),
  Lang('cs', 'Czech', 'Čeština', 'cs-CZ'),
  Lang('sv', 'Swedish', 'Svenska', 'sv-SE'),
  Lang('da', 'Danish', 'Dansk', 'da-DK'),
  Lang('no', 'Norwegian', 'Norsk', 'nb-NO'),
  Lang('fi', 'Finnish', 'Suomi', 'fi-FI'),
  Lang('zh', 'Chinese (Simplified)', '简体中文', 'zh-CN'),
  Lang('zh-TW', 'Chinese (Traditional)', '繁體中文', 'zh-TW'),
  Lang('ja', 'Japanese', '日本語', 'ja-JP'),
  Lang('ko', 'Korean', '한국어', 'ko-KR'),
  Lang('th', 'Thai', 'ไทย', 'th-TH'),
  Lang('vi', 'Vietnamese', 'Tiếng Việt', 'vi-VN'),
  Lang('id', 'Indonesian', 'Bahasa Indonesia', 'id-ID'),
  Lang('ms', 'Malay', 'Bahasa Melayu', 'ms-MY'),
  Lang('tl', 'Filipino', 'Filipino', 'fil-PH'),
  Lang('sw', 'Swahili', 'Kiswahili', 'sw-KE'),
];

Lang langByCode(String code) => languages.firstWhere(
      (l) => l.code.toLowerCase() == code.toLowerCase(),
      orElse: () => languages.firstWhere(
        (l) => l.code == code.split(RegExp('[-_]')).first.toLowerCase(),
        orElse: () => Lang(code, code, code, code),
      ),
    );

/// The 11 languages Sarvam AI (Indian) supports for translate & TTS.
const sarvamLanguages = {'bn', 'en', 'gu', 'hi', 'kn', 'ml', 'mr', 'or', 'pa', 'ta', 'te'};

/// Sarvam uses "od-IN" for Odia and "<code>-IN" for the rest.
String sarvamCode(String code) => code == 'or' ? 'od-IN' : '$code-IN';
