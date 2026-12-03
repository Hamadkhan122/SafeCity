import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/aive_service.dart';
import '../services/tflite_image_classifier.dart';
import '../widgets/photo_check_indicator.dart';

/// Local photo diagnostics only. No Firestore writes, uploads or strikes.
class AiTestLabScreen extends StatefulWidget {
  const AiTestLabScreen({super.key});

  @override
  State<AiTestLabScreen> createState() => _AiTestLabScreenState();
}

class _AiTestLabScreenState extends State<AiTestLabScreen> {
  static const _categories = <(String, IconData)>[
    ('Accident', Icons.car_crash),
    ('Fire', Icons.local_fire_department),
    ('Road Damage', Icons.construction),
    ('Fight', Icons.front_hand),
    ('Harassment', Icons.person_off),
  ];
  final _picker = ImagePicker();
  File? _image;
  String _category = 'Accident';
  bool _checking = false;
  bool _capturing = false;
  bool _dark = false;
  ImageAnalysis? _analysis;
  String? _error;
  Duration? _elapsed;
  bool get _busy => _checking || _capturing;
  Color get _bg => _dark ? const Color(0xff0B1425) : const Color(0xffF3F6FB);
  Color get _card => _dark ? const Color(0xff142238) : Colors.white;
  Color get _ink => _dark ? const Color(0xffF1F5F9) : const Color(0xff081B35);
  Color get _muted => _dark ? const Color(0xffB1C2D8) : const Color(0xff52647B);
  Color get _border =>
      _dark ? const Color(0xff34465E) : const Color(0xffE0E7F0);
  Color get _blue => _dark ? const Color(0xff93C5FD) : const Color(0xff2563EB);

  Future<void> _capture() async {
    if (_busy) return;
    setState(() => _capturing = true);
    try {
      final f = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 70,
      );
      if (!mounted || f == null) return;
      final file = File(f.path);
      final bytes = await file.length();
      if (!mounted) return;
      if (bytes <= 0 || bytes > 5 * 1024 * 1024) {
        setState(() => _error = 'Capture a valid photo up to 5 MB.');
        return;
      }
      setState(() {
        _image = file;
        _analysis = null;
        _elapsed = null;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = 'Camera unavailable. Check permissions and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
    if (mounted && _image != null && _error == null) await _check();
  }

  Future<void> _check() async {
    final file = _image;
    if (!mounted || _busy || file == null) return;
    final category = _category;
    final clock = Stopwatch()..start();
    setState(() {
      _checking = true;
      _analysis = null;
      _error = null;
      _elapsed = null;
    });
    try {
      final result = await const TfliteImageClassifier().analyze(
        category,
        file,
      );
      if (!mounted) return;
      setState(() {
        _analysis = result;
        _elapsed = clock.elapsed;
        if (result == null || result.categoryScore == null) {
          _error = 'No usable model output. Retake the photo or retry.';
        }
      });
    } catch (e) {
      debugPrint('AI lab inference failed: ${e.runtimeType}');
      if (mounted) {
        setState(() {
          _elapsed = clock.elapsed;
          _error = 'Inference unavailable. Check model assets and retry.';
        });
      }
    } finally {
      clock.stop();
      if (mounted) setState(() => _checking = false);
    }
  }

  void _select(String category) {
    if (_busy || category == _category) return;
    setState(() {
      _category = category;
      _analysis = null;
      _elapsed = null;
      _error = null;
    });
    if (_image != null) _check();
  }

  Widget _panel(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _border),
    ),
    child: child,
  );

  Widget _heading(String title, String detail) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: TextStyle(
          color: _ink,
          fontSize: 17,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 4),
      Text(detail, style: TextStyle(color: _muted, fontSize: 12, height: 1.4)),
      const SizedBox(height: 14),
    ],
  );

  String _percent(double? score) => score == null || !score.isFinite
      ? 'Unavailable'
      : '${(score * 100).round()}%';

  Widget _metric(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: _muted, fontSize: 12)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final a = _analysis;
    final usable = a != null && a.categoryScore != null && _error == null;
    final verdict = usable ? AiveService.photoVerdict(_category, a) : null;
    final entries =
        a?.probabilities.entries.where((e) => e.value.isFinite).toList() ??
        <MapEntry<String, double>>[];
    entries.sort((x, y) => y.value.compareTo(x.value));
    final theme = ThemeData.from(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff2563EB),
        brightness: _dark ? Brightness.dark : Brightness.light,
      ),
    );
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: _card,
          foregroundColor: _ink,
          surfaceTintColor: Colors.transparent,
          systemOverlayStyle: _dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          title: const Text(
            'AI Test Lab',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          actions: [
            IconButton(
              tooltip: _dark ? 'Light mode' : 'Dark mode',
              onPressed: () => setState(() => _dark = !_dark),
              icon: Icon(
                _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xff081B35),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.science_outlined,
                      color: Color(0xff93C5FD),
                      size: 30,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'On-device diagnostics',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Test photo evidence locally. No public incident, upload, or account warning is created.',
                      style: TextStyle(
                        color: Color(0xffC7D7EC),
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _heading(
                      '01 · Incident category',
                      'Choose the category to test against a camera photo.',
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (name, icon) in _categories)
                          ChoiceChip(
                            avatar: Icon(icon, size: 17),
                            label: Text(name),
                            selected: name == _category,
                            onSelected: _busy ? null : (_) => _select(name),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _heading(
                      '02 · Camera evidence',
                      'Use safe, staged test scenes. Never put yourself in danger.',
                    ),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: _image == null
                          ? Container(
                              height: 170,
                              color: _bg,
                              child: Icon(
                                Icons.add_a_photo_outlined,
                                color: _blue,
                                size: 46,
                              ),
                            )
                          : Image.file(
                              _image!,
                              height: 220,
                              width: double.infinity,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox(
                                height: 160,
                                child: Center(
                                  child: Text('Photo unavailable. Retake it.'),
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _busy ? null : _capture,
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: Text(
                        _capturing
                            ? 'Opening camera...'
                            : _image == null
                            ? 'Capture photo'
                            : 'Retake photo',
                      ),
                    ),
                    if (_image != null) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _check,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Run photo check again'),
                      ),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: theme.colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (_image != null) ...[
                const SizedBox(height: 14),
                _panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _heading(
                        '03 · Photo check',
                        'Preliminary photo decision, not a full incident verification.',
                      ),
                      PhotoCheckIndicator(
                        checking: _checking,
                        verdict: verdict,
                        unavailable: !_checking && !usable,
                      ),
                      if (_elapsed != null)
                        _metric(
                          'Processing time',
                          '${_elapsed!.inMilliseconds} ms',
                        ),
                      if (a != null && verdict != null) ...[
                        _metric(
                          'Top incident label',
                          a.topLabel.isEmpty ? 'Unknown' : a.topLabel,
                        ),
                        _metric('Top label score', _percent(a.topProbability)),
                        _metric(
                          'Effective photo score',
                          _percent(verdict.score),
                        ),
                        _metric(
                          'Photo contribution',
                          '${(verdict.score * AiveService.maxPhotoPoints).round()} / 40',
                        ),
                        _metric(
                          'Screen decision score',
                          _percent(a.screenProbability),
                        ),
                        if (a.screenEvidence.isNotEmpty)
                          _metric('Screen evidence', a.screenEvidence),
                      ],
                      if (_category == 'Harassment')
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            'People or violence cues alone cannot prove harassment.',
                            style: TextStyle(color: _muted, fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (!_checking && entries.isNotEmpty) ...[
                const SizedBox(height: 14),
                _panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _heading(
                        '04 · Model outputs',
                        'Individual model and heuristic scores. They are not measured model accuracy or the full AIVE score.',
                      ),
                      for (final e in entries)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      e.key,
                                      style: TextStyle(
                                        color: _muted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    _percent(e.value),
                                    style: TextStyle(
                                      color: _ink,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: LinearProgressIndicator(
                                  value: e.value.clamp(0.0, 1.0).toDouble(),
                                  minHeight: 6,
                                  backgroundColor: _border,
                                  color: _blue,
                                ),
                              ),
                            ],
                          ),
                        ),
                      Text(
                        'A zero auxiliary score can also mean that detector was unavailable. This is not a model validation dataset.',
                        style: TextStyle(
                          color: _muted,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
