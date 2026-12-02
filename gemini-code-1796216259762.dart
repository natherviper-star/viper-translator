import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ViperTranslatorApp());
}

enum CaptureMode { none, systemAudio, microphone, both }

class LanguageItem {
  final String nameAr;
  final String code;
  const LanguageItem(this.nameAr, this.code);
}

const List<LanguageItem> kLanguages = [
  LanguageItem('العربية', 'ar'),
  LanguageItem('الهنجارية (المجرية)', 'hu'),
  LanguageItem('الإنجليزية', 'en'),
  LanguageItem('الألمانية', 'de'),
  LanguageItem('الفرنسية', 'fr'),
  LanguageItem('الإسبانية', 'es'),
  LanguageItem('الإيطالية', 'it'),
  LanguageItem('التركية', 'tr'),
  LanguageItem('الروسية', 'ru'),
  LanguageItem('الهندية', 'hi'),
  LanguageItem('الصينية', 'zh'),
  LanguageItem('اليابانية', 'ja'),
  LanguageItem('الكورية', 'ko'),
  LanguageItem('البرتغالية', 'pt'),
  LanguageItem('الهولندية', 'nl'),
  LanguageItem('البولندية', 'pl'),
  LanguageItem('الرومانية', 'ro'),
  LanguageItem('التشيكية', 'cs'),
  LanguageItem('السويدية', 'sv'),
  LanguageItem('النرويجية', 'no'),
  LanguageItem('الدنماركية', 'da'),
  LanguageItem('الفنلندية', 'fi'),
  LanguageItem('اليونانية', 'el'),
  LanguageItem('البلغارية', 'bg'),
  LanguageItem('الكرواتية', 'hr'),
  LanguageItem('الصربية', 'sr'),
  LanguageItem('السلوفاكية', 'sk'),
  LanguageItem('السلوفينية', 'sl'),
  LanguageItem('الأوكرانية', 'uk'),
  LanguageItem('الفارسية', 'fa'),
  LanguageItem('الأردية', 'ur'),
  LanguageItem('الإندونيسية', 'id'),
  LanguageItem('الماليزية', 'ms'),
  LanguageItem('التايلاندية', 'th'),
  LanguageItem('الفيتنامية', 'vi'),
  LanguageItem('العبرية', 'he'),
  LanguageItem('الأفريقانية', 'af'),
  LanguageItem('الألبانية', 'sq'),
  LanguageItem('الأمهرية', 'am'),
  LanguageItem('الأرمنية', 'hy'),
  LanguageItem('الأذرية', 'az'),
  LanguageItem('البنغالية', 'bn'),
  LanguageItem('البوسنية', 'bs'),
  LanguageItem('الكتالانية', 'ca'),
  LanguageItem('الإستونية', 'et'),
  LanguageItem('الفلبينية', 'tl'),
  LanguageItem('الجورجية', 'ka'),
  LanguageItem('الغوجاراتية', 'gu'),
  LanguageItem('الأيسلندية', 'is'),
  LanguageItem('الأيرلندية', 'ga'),
  LanguageItem('الكانادا', 'kn'),
  LanguageItem('الكازاخية', 'kk'),
  LanguageItem('اللاتفية', 'lv'),
  LanguageItem('الليتوانية', 'lt'),
  LanguageItem('المقدونية', 'mk'),
  LanguageItem('المالايالامية', 'ml'),
  LanguageItem('المالطية', 'mt'),
  LanguageItem('الماراثية', 'mr'),
  LanguageItem('المنغولية', 'mn'),
  LanguageItem('النيبالية', 'ne'),
  LanguageItem('البنجابية', 'pa'),
  LanguageItem('السنهالية', 'si'),
  LanguageItem('السواحلية', 'sw'),
  LanguageItem('التاميلية', 'ta'),
  LanguageItem('التيلوغوية', 'te'),
  LanguageItem('الأوزبكية', 'uz'),
  LanguageItem('الويلزية', 'cy'),
  LanguageItem('الزولو', 'zu'),
];

class ViperTranslatorApp extends StatelessWidget {
  const ViperTranslatorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VIPER مترجم الصوت',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0F766E),
        brightness: Brightness.dark,
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const TranslatorHomePage(),
    );
  }
}

class TranslatorHomePage extends StatefulWidget {
  const TranslatorHomePage({super.key});

  @override
  State<TranslatorHomePage> createState() => _TranslatorHomePageState();
}

class _TranslatorHomePageState extends State<TranslatorHomePage> {
  static const MethodChannel _channel = MethodChannel('viper/audio_capture');
  static const EventChannel _events = EventChannel('viper/audio_events');

  CaptureMode _mode = CaptureMode.none;
  LanguageItem _sourceLang = kLanguages[1]; // الهنجارية افتراضيًا
  LanguageItem _targetLang = kLanguages[0]; // العربية افتراضيًا

  String _transcript = '';
  String _translation = '';
  String _statusText = 'جاهز للعمل';
  String _apiKey = '';
  bool _isTranslating = false;
  StreamSubscription<dynamic>? _eventSub;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _eventSub = _events.receiveBroadcastStream().listen(
      _onNativeEvent,
      onError: (err) {
        if (!mounted) return;
        setState(() {
          _statusText = 'تعذر قراءة بث الصوت: $err';
          _mode = CaptureMode.none;
        });
      },
    );
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _apiKey = prefs.getString('gemini_api_key') ?? '';
      final srcCode = prefs.getString('src_lang') ?? 'hu';
      final dstCode = prefs.getString('dst_lang') ?? 'ar';
      _sourceLang = kLanguages.firstWhere((e) => e.code == srcCode, orElse: () => kLanguages[1]);
      _targetLang = kLanguages.firstWhere((e) => e.code == dstCode, orElse: () => kLanguages[0]);
    });
  }

  Future<void> _saveLangs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('src_lang', _sourceLang.code);
    await prefs.setString('dst_lang', _targetLang.code);
  }

  Future<void> _saveApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_api_key', key.trim());
    if (!mounted) return;
    setState(() => _apiKey = key.trim());
  }

  void _onNativeEvent(dynamic event) {
    if (!mounted || event is! Map) return;
    final type = event['type']?.toString() ?? '';
    if (type == 'status') {
      setState(() => _statusText = event['message']?.toString() ?? '');
    } else if (type == 'error') {
      setState(() {
        _statusText = event['message']?.toString() ?? 'حدث خطأ في الالتقاط';
        _mode = CaptureMode.none;
      });
    } else if (type == 'audio_chunk') {
      final base64Pcm = event['data']?.toString() ?? '';
      final mimeType = event['mimeType']?.toString() ?? 'audio/pcm;rate=16000';
      if (base64Pcm.isNotEmpty) {
        _processAudioChunk(base64Pcm, mimeType);
      }
    }
  }

  Future<void> _toggleMode(CaptureMode targetMode) async {
    if (_mode == targetMode) {
      await _stopCapture();
      return;
    }

    if (_apiKey.isEmpty) {
      _showApiKeyDialog();
      return;
    }

    final needsMic = targetMode == CaptureMode.microphone || targetMode == CaptureMode.both;
    if (needsMic) {
      final micStatus = await Permission.microphone.request();
      if (!micStatus.isGranted) {
        setState(() => _statusText = 'يلزم منح صلاحية المايكروفون');
        return;
      }
    }

    await _stopCapture();

    try {
      final modeName = switch (targetMode) {
        CaptureMode.systemAudio => 'system',
        CaptureMode.microphone => 'mic',
        CaptureMode.both => 'both',
        CaptureMode.none => 'none',
      };
      await _channel.invokeMethod('startCapture', {
        'mode': modeName,
        'langCode': _sourceLang.code,
      });
      if (!mounted) return;
      setState(() {
        _mode = targetMode;
        _statusText = 'جاري الاستماع والترجمة...';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _mode = CaptureMode.none;
        _statusText = e.message ?? 'فشل تشغيل الالتقاط';
      });
    }
  }

  Future<void> _stopCapture() async {
    try {
      await _channel.invokeMethod('stopCapture');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _mode = CaptureMode.none;
      _statusText = 'متوقف';
    });
  }

  Future<void> _processAudioChunk(String base64Audio, String mimeType) async {
    if (_isTranslating || _apiKey.isEmpty) return;
    _isTranslating = true;
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$_apiKey',
      );
      final prompt =
          'Transcribe the spoken audio (expected language: ${_sourceLang.nameAr}) and translate it into ${_targetLang.nameAr}. '
          'Return strictly JSON with keys "transcript" and "translation". If silence or unintelligible noise, return empty strings.';

      final resp = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt},
                    {
                      'inlineData': {
                        'mimeType': mimeType,
                        'data': base64Audio,
                      }
                    }
                  ]
                }
              ],
              'generationConfig': {
                'responseMimeType': 'application/json',
              }
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode == 200 && mounted) {
        final decoded = jsonDecode(resp.body);
        final rawText = decoded['candidates']?[0]?['content']?['parts']?[0]?['text']?.toString() ?? '{}';
        final parsed = jsonDecode(rawText);
        final trn = (parsed['transcript'] ?? '').toString().trim();
        final out = (parsed['translation'] ?? '').toString().trim();
        if (trn.isNotEmpty || out.isNotEmpty) {
          setState(() {
            if (trn.isNotEmpty) _transcript = trn;
            if (out.isNotEmpty) _translation = out;
            _statusText = 'تمت الترجمة';
          });
        }
      } else if (mounted) {
        setState(() => _statusText = 'خطأ من خدمة الترجمة (${resp.statusCode})');
      }
    } on TimeoutException {
      if (mounted) setState(() => _statusText = 'انتهت مهلة الاتصال بالترجمة');
    } catch (_) {
      if (mounted) setState(() => _statusText = 'تحقق من الاتصال بالإنترنت ومفتاح API');
    } finally {
      _isTranslating = false;
    }
  }

  void _showApiKeyDialog() {
    final controller = TextEditingController(text: _apiKey);
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('مفتاح خدمة الترجمة (API Key)'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'أدخل مفتاح Gemini API هنا',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                _saveApiKey(controller.text);
                Navigator.pop(ctx);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _channel.invokeMethod('stopCapture').catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('VIPER مترجم الصوت الفوري'),
        actions: [
          IconButton(
            icon: const Icon(Icons.key),
            tooltip: 'مفتاح API',
            onPressed: _showApiKeyDialog,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _LangDropdown(
                      label: 'لغة الصوت',
                      value: _sourceLang,
                      onChanged: (val) {
                        if (val == null) return;
                        setState(() => _sourceLang = val);
                        _saveLangs();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _LangDropdown(
                      label: 'لغة الترجمة',
                      value: _targetLang,
                      onChanged: (val) {
                        if (val == null) return;
                        setState(() => _targetLang = val);
                        _saveLangs();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _ModeButton(
                      label: 'صوت النظام',
                      icon: Icons.volume_up,
                      active: _mode == CaptureMode.systemAudio,
                      onTap: () => _toggleMode(CaptureMode.systemAudio),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ModeButton(
                      label: 'المايك',
                      icon: Icons.mic,
                      active: _mode == CaptureMode.microphone,
                      onTap: () => _toggleMode(CaptureMode.microphone),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ModeButton(
                      label: 'كلاهما معًا',
                      icon: Icons.graphic_eq,
                      active: _mode == CaptureMode.both,
                      onTap: () => _toggleMode(CaptureMode.both),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('الحالة: $_statusText', style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _ResultCard(
                  title: 'النص الملتقط (${_sourceLang.nameAr})',
                  content: _transcript.isEmpty ? 'سيظهر النص المسموع هنا...' : _transcript,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _ResultCard(
                  title: 'الترجمة (${_targetLang.nameAr})',
                  content: _translation.isEmpty ? 'ستظهر الترجمة هنا...' : _translation,
                  highlight: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LangDropdown extends StatelessWidget {
  final String label;
  final LanguageItem value;
  final ValueChanged<LanguageItem?> onChanged;

  const _LangDropdown({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<LanguageItem>(
          isExpanded: true,
          value: value,
          items: kLanguages
              .map((lang) => DropdownMenuItem(
                    value: lang,
                    child: Text(lang.nameAr, overflow: TextOverflow.ellipsis),
                  ))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _ModeButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton.tonalIcon(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: active ? Theme.of(context).colorScheme.primary : null,
        foregroundColor: active ? Theme.of(context).colorScheme.onPrimary : null,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final String title;
  final String content;
  final bool highlight;

  const _ResultCard({
    required this.title,
    required this.content,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlight
            ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35)
            : Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const Divider(height: 14),
          Expanded(
            child: SingleChildScrollView(
              child: Text(content, style: const TextStyle(fontSize: 16, height: 1.5)),
            ),
          ),
        ],
      ),
    );
  }
}