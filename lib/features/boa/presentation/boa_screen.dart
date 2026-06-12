import 'dart:async';
import 'package:camera/camera.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:baalshravya_app/l10n/app_localizations.dart';
import '../../../core/constants/app_colors.dart';
import '../domain/boa_model.dart';
import '../utils/tone_generator.dart';
import '../utils/motion_detector.dart';
import 'boa_provider.dart';

class _Stimulus {
  final int frequencyHz;
  final int intensityDb;
  const _Stimulus({required this.frequencyHz, required this.intensityDb});
}

const List<_Stimulus> _stimulusSequence = [
  _Stimulus(frequencyHz: 500, intensityDb: 65),
  _Stimulus(frequencyHz: 1000, intensityDb: 65),
  _Stimulus(frequencyHz: 2000, intensityDb: 65),
  _Stimulus(frequencyHz: 4000, intensityDb: 65),
];

const Map<String, String> _responseTypeLabels = {
  'startle': 'Startle',
  'eye_blink': 'Eye Blink',
  'head_turn': 'Head Turn',
  'arousal': 'Arousal',
  'none': 'No Response',
};

const Map<String, String> _responseTypeEmojis = {
  'startle': '😮',
  'eye_blink': '👁️',
  'head_turn': '↩️',
  'arousal': '😯',
  'none': '😐',
};

class BoaScreen extends ConsumerStatefulWidget {
  final String sessionId;
  const BoaScreen({super.key, required this.sessionId});

  @override
  ConsumerState<BoaScreen> createState() => _BoaScreenState();
}

class _BoaScreenState extends ConsumerState<BoaScreen>
    with TickerProviderStateMixin {
  // camera
  CameraController? _cameraController;
  bool _cameraInitialized = false;
  bool _isRecording = false;

  // motion detector
  final MotionDetector _motionDetector = MotionDetector();
  MotionResult? _liveMotionResult; // updates in real time during playback
  MotionResult? _finalMotionResult; // final result after playback ends

  // audio
  final AudioPlayer _audioPlayer = AudioPlayer();

  // screening state
  int _currentIndex = 0;
  final List<StimulusResultModel?> _results =
      List.filled(_stimulusSequence.length, null);

  // step: ready → playing → result → (next or summary)
  String _step = 'ready';

  // ANM can override the auto-detected result
  bool? _responseObserved;
  String? _responseType;
  bool _autoDetected = false; // was this result auto-detected?

  // timer
  Timer? _playTimer;
  int _secondsRemaining = 6;

  // animation
  late AnimationController _waveController;
  late Animation<double> _waveAnimation;

  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);
    _waveAnimation =
        Tween<double>(begin: 0.85, end: 1.15).animate(
      CurvedAnimation(
          parent: _waveController, curve: Curves.easeInOut),
    );
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;

     final backCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

     _cameraController = CameraController(
        backCamera, // ← changed from frontCamera
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      await _cameraController!.initialize();
      if (mounted) setState(() => _cameraInitialized = true);
    } catch (e) {
      debugPrint('Camera init error: $e');
    }
  }

  Future<void> _startPlaying() async {
    _motionDetector.reset();
    setState(() {
      _step = 'playing';
      _secondsRemaining = 6;
      _liveMotionResult = null;
      _finalMotionResult = null;
    });

    // start processing camera frames for motion
 _cameraController?.startImageStream((frame) async {
  if (_step != 'playing') return;
  final result = await _motionDetector.processFrame(frame);
  if (result != null && mounted) {
    setState(() => _liveMotionResult = result);
  }
});

    // play the tone
    final stimulus = _stimulusSequence[_currentIndex];
    final toneBytes = ToneGenerator.generateTone(
      frequencyHz: stimulus.frequencyHz,
      durationSeconds: 6,
    );
    await _audioPlayer.play(BytesSource(toneBytes));

    // countdown
    _playTimer =
        Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _secondsRemaining--);
      if (_secondsRemaining <= 0) {
        timer.cancel();
        _onPlaybackFinished();
      }
    });
  }

  Future<void> _onPlaybackFinished() async {
    await _audioPlayer.stop();

    // stop frame processing
    try {
      await _cameraController?.stopImageStream();
    } catch (_) {}

    // get final motion result
    final finalResult = _motionDetector.getFinalResult();

    setState(() {
      _step = 'result';
      _finalMotionResult = finalResult;
      // auto-fill based on CV result — ANM can override
      _responseObserved = finalResult.motionDetected;
      _responseType = finalResult.responseType;
      _autoDetected = true;
    });
  }

  void _saveAndNext() {
    final stimulus = _stimulusSequence[_currentIndex];

    _results[_currentIndex] = StimulusResultModel(
      frequencyHz: stimulus.frequencyHz,
      intensityDb: stimulus.intensityDb,
      responseObserved: _responseObserved ?? false,
      responseType: _responseType ?? 'none',
    );

    if (_currentIndex < _stimulusSequence.length - 1) {
      setState(() {
        _currentIndex++;
        _step = 'ready';
        _responseObserved = null;
        _responseType = null;
        _autoDetected = false;
        _liveMotionResult = null;
        _finalMotionResult = null;
        _secondsRemaining = 6;
      });
    } else {
      setState(() => _step = 'summary');
    }
  }

  Future<void> _submit() async {
    final validResults =
        _results.whereType<StimulusResultModel>().toList();

    final success = await ref
        .read(submitBoaProvider.notifier)
        .submit(
          sessionId: widget.sessionId,
          stimulusResults: validResults,
          notes: _notesController.text.isNotEmpty
              ? _notesController.text
              : null,
          ref: ref,
        );

    if (!mounted) return;

    if (success) {
      final result = ref.read(submitBoaProvider).result;
      _showResultDialog(result!.boaOutcome);
    } else {
      final error = ref.read(submitBoaProvider).error;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error ?? 'Failed to submit BOA'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  void _showResultDialog(String outcome) {
    final isRefer = outcome == 'refer';
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: isRefer
                    ? AppColors.referSurface
                    : AppColors.passSurface,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(isRefer ? '⚠️' : '✅',
                    style: const TextStyle(fontSize: 36)),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              isRefer ? 'REFER' : 'PASS',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: isRefer ? AppColors.refer : AppColors.pass,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isRefer
                  ? 'No motion detected during stimuli.\nRefer for clinical diagnosis.'
                  : 'Motion detected — infant responded.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.5),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pop(context);
                  context.pop();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      isRefer ? AppColors.refer : AppColors.pass,
                ),
                child: const Text('Continue'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    _waveController.dispose();
    _notesController.dispose();
    _audioPlayer.dispose();
    _cameraController?.stopImageStream().catchError((_) {});
    _cameraController?.dispose();
    _motionDetector.dispose(); // releases ML Kit face detector
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final submitState = ref.watch(submitBoaProvider);

    if (_step == 'summary') {
      return _buildSummaryScreen(l10n, submitState);
    }
    return _buildStimulusScreen(l10n);
  }

  Widget _buildStimulusScreen(AppLocalizations l10n) {
    final stimulus = _stimulusSequence[_currentIndex];
    final isPlaying = _step == 'playing';
    final isResult = _step == 'result';

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(
          l10n.stimulusProgress(
              _currentIndex + 1, _stimulusSequence.length),
          style: const TextStyle(color: Colors.white),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => context.pop(),
        ),
      ),
      body: Column(
        children: [

          // camera feed
          Expanded(
            flex: 3,
            child: Stack(
              children: [
                _cameraInitialized && _cameraController != null
                    ? SizedBox.expand(
                        child:
                            CameraPreview(_cameraController!),
                      )
                    : Container(
                        color: const Color(0xFF1A1A2E),
                        child: const Center(
                          child: CircularProgressIndicator(
                              color: AppColors.primary),
                        ),
                      ),

                // stimulus tag
                Positioned(
                  top: 16,
                  left: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.6),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${stimulus.frequencyHz} Hz · ${stimulus.intensityDb} dB',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),

                // live motion indicator during playback
                if (isPlaying && _liveMotionResult != null)
                  Positioned(
                    top: 16,
                    right: 16,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // face detection status
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _liveMotionResult!.faceFound
                                ? Colors.blue.withOpacity(0.85)
                                : Colors.orange.withOpacity(0.85),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _liveMotionResult!.faceFound
                                    ? Icons.face
                                    : Icons.face_retouching_off,
                                color: Colors.white,
                                size: 12,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                _liveMotionResult!.faceFound
                                    ? 'Face detected'
                                    : 'No face',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        // motion status
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _liveMotionResult!.motionDetected
                                ? Colors.green.withOpacity(0.85)
                                : Colors.red.withOpacity(0.85),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _liveMotionResult!.motionDetected
                                    ? Icons.directions_run
                                    : Icons.accessibility_new,
                                color: Colors.white,
                                size: 12,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                _liveMotionResult!.motionDetected
                                    ? 'Motion'
                                    : 'Still',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                // motion score bar during playback
                if (isPlaying && _liveMotionResult != null)
                  Positioned(
                    bottom: 40,
                    left: 16,
                    right: 16,
                    child: Column(
                      children: [
                        Text(
                          'Motion score: ${(_liveMotionResult!.motionScore * 100).toStringAsFixed(1)}%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius:
                              BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (_liveMotionResult!.motionScore *
                                    5)
                                .clamp(0.0, 1.0),
                            backgroundColor:
                                Colors.white.withOpacity(0.2),
                            color: _liveMotionResult!
                                        .motionScore >
                                    0.15
                                ? Colors.green
                                : _liveMotionResult!
                                            .motionScore >
                                        0.05
                                    ? Colors.orange
                                    : Colors.red,
                            minHeight: 6,
                          ),
                        ),
                      ],
                    ),
                  ),

                // sound wave overlay when playing
                if (isPlaying)
                  Center(
                    child: AnimatedBuilder(
                      animation: _waveAnimation,
                      builder: (context, child) =>
                          Transform.scale(
                        scale: _waveAnimation.value,
                        child: Container(
                          width: 90,
                          height: 90,
                          decoration: BoxDecoration(
                            color: AppColors.primary
                                .withOpacity(0.75),
                            shape: BoxShape.circle,
                          ),
                          child: Column(
                            mainAxisAlignment:
                                MainAxisAlignment.center,
                            children: [
                              const Text('🔊',
                                  style:
                                      TextStyle(fontSize: 30)),
                              Text(
                                '${_secondsRemaining}s',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // result overlay after playback
                if (isResult && _finalMotionResult != null)
                  Positioned(
                    top: 60,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 10),
                        decoration: BoxDecoration(
                          color: _finalMotionResult!
                                  .motionDetected
                              ? Colors.green.withOpacity(0.85)
                              : Colors.red.withOpacity(0.85),
                          borderRadius:
                              BorderRadius.circular(20),
                        ),
                        child: Text(
                          _finalMotionResult!.motionDetected
                              ? '✅ Motion Detected — ${_responseTypeLabels[_finalMotionResult!.responseType] ?? ''}'
                              : '❌ No Motion Detected',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),

                // progress bar
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    value: (_currentIndex + 1) /
                        _stimulusSequence.length,
                    backgroundColor:
                        Colors.white.withOpacity(0.2),
                    color: AppColors.primary,
                    minHeight: 3,
                  ),
                ),
              ],
            ),
          ),

          // bottom controls panel
          Expanded(
            flex: 2,
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: _buildControlPanel(l10n, stimulus),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlPanel(
      AppLocalizations l10n, _Stimulus stimulus) {
    // ready state
    if (_step == 'ready') {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'Stimulus ${_currentIndex + 1} of ${_stimulusSequence.length}',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Place phone 30cm from infant. Ensure room is quiet.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _startPlaying,
              icon: const Icon(Icons.play_arrow_rounded, size: 22),
              label: Text(
                'Play ${stimulus.frequencyHz} Hz',
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ),
        ],
      );
    }

    // playing state
    if (_step == 'playing') {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '🔊 Playing ${stimulus.frequencyHz} Hz...',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'CV model is analyzing infant movement',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(6, (i) {
              final filled = i < (6 - _secondsRemaining);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: 32,
                height: 8,
                margin:
                    const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color:
                      filled ? AppColors.primary : AppColors.border,
                  borderRadius: BorderRadius.circular(4),
                ),
              );
            }),
          ),
          const SizedBox(height: 6),
          Text(
            '$_secondsRemaining seconds remaining',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      );
    }

    // result state — show auto-detected result with override option
    if (_step == 'result' && _finalMotionResult != null) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [

            // auto-detected result banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _finalMotionResult!.motionDetected
                    ? AppColors.passSurface
                    : AppColors.referSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _finalMotionResult!.motionDetected
                      ? AppColors.pass
                      : AppColors.refer,
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.smart_toy_outlined,
                        color: _finalMotionResult!.motionDetected
                            ? AppColors.pass
                            : AppColors.refer,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'CV Model Result',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _finalMotionResult!.motionDetected
                              ? AppColors.pass
                              : AppColors.refer,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _finalMotionResult!.motionDetected
                        ? '✅ ${_responseTypeLabels[_finalMotionResult!.responseType] ?? 'Response'} detected (${(_finalMotionResult!.motionScore * 100).toStringAsFixed(1)}% motion)'
                        : '❌ No response detected',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 10),

            // ANM override
            Row(
              children: [
                const Icon(Icons.edit_outlined,
                    size: 14, color: AppColors.textSecondary),
                const SizedBox(width: 4),
                const Text(
                  'Override if incorrect:',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            // YES/NO override buttons
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() {
                      _responseObserved = true;
                      _autoDetected = false;
                      if (_responseType == 'none')
                        _responseType = null;
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding:
                          const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _responseObserved == true
                            ? AppColors.pass
                            : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.pass,
                          width:
                              _responseObserved == true ? 2 : 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '👍 ${l10n.yes}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _responseObserved == true
                                ? Colors.white
                                : AppColors.pass,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() {
                      _responseObserved = false;
                      _responseType = 'none';
                      _autoDetected = false;
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding:
                          const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _responseObserved == false
                            ? AppColors.refer
                            : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.refer,
                          width:
                              _responseObserved == false ? 2 : 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '👎 ${l10n.no}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _responseObserved == false
                                ? Colors.white
                                : AppColors.refer,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // response type override
            if (_responseObserved == true) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _responseTypeLabels.entries
                      .where((e) => e.key != 'none')
                      .map((e) => GestureDetector(
                            onTap: () => setState(
                                () => _responseType = e.key),
                            child: AnimatedContainer(
                              duration: const Duration(
                                  milliseconds: 150),
                              margin: const EdgeInsets.only(
                                  right: 6),
                              padding:
                                  const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: _responseType == e.key
                                    ? AppColors.primary
                                    : Colors.white,
                                borderRadius:
                                    BorderRadius.circular(16),
                                border: Border.all(
                                  color: _responseType == e.key
                                      ? AppColors.primary
                                      : AppColors.border,
                                ),
                              ),
                              child: Text(
                                '${_responseTypeEmojis[e.key] ?? ''} ${e.value}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: _responseType == e.key
                                      ? Colors.white
                                      : AppColors.textPrimary,
                                  fontWeight:
                                      _responseType == e.key
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                ),
                              ),
                            ),
                          ))
                      .toList(),
                ),
              ),
            ],

            const SizedBox(height: 10),

            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                onPressed: (_responseObserved != null &&
                        (_responseObserved == false ||
                            _responseType != null))
                    ? _saveAndNext
                    : null,
                child: Text(
                  _currentIndex <
                          _stimulusSequence.length - 1
                      ? 'Next Stimulus →'
                      : 'View Summary',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildSummaryScreen(
      AppLocalizations l10n, SubmitBoaState submitState) {
    final anyResponse = _results
        .whereType<StimulusResultModel>()
        .any((r) => r.responseObserved);
    final previewOutcome = anyResponse ? 'pass' : 'refer';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('BOA Summary'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => setState(() {
            _currentIndex = _stimulusSequence.length - 1;
            _step = 'result';
          }),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [

            // outcome preview
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: previewOutcome == 'pass'
                    ? AppColors.passSurface
                    : AppColors.referSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: previewOutcome == 'pass'
                      ? AppColors.pass
                      : AppColors.refer,
                ),
              ),
              child: Column(
                children: [
                  Text(
                    previewOutcome == 'pass' ? '✅' : '⚠️',
                    style: const TextStyle(fontSize: 40),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    previewOutcome == 'pass' ? 'PASS' : 'REFER',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: previewOutcome == 'pass'
                          ? AppColors.pass
                          : AppColors.refer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.smart_toy_outlined,
                          size: 14,
                          color: AppColors.textSecondary),
                      const SizedBox(width: 4),
                      const Text(
                        'Detected by CV model',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // stimulus results
            ...List.generate(_results.length, (i) {
              final result = _results[i];
              final stimulus = _stimulusSequence[i];
              if (result == null) return const SizedBox.shrink();

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppColors.border, width: 0.5),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: result.responseObserved
                            ? AppColors.passSurface
                            : AppColors.referSurface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(
                        child: Text(
                          result.responseObserved ? '✅' : '❌',
                          style:
                              const TextStyle(fontSize: 18),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${stimulus.frequencyHz} Hz · ${stimulus.intensityDb} dB',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            result.responseObserved
                                ? _responseTypeLabels[
                                        result.responseType] ??
                                    ''
                                : 'No response',
                            style: TextStyle(
                              fontSize: 12,
                              color: result.responseObserved
                                  ? AppColors.pass
                                  : AppColors.refer,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.smart_toy_outlined,
                        size: 14,
                        color: AppColors.textSecondary),
                  ],
                ),
              );
            }),

            const SizedBox(height: 12),

            TextFormField(
              controller: _notesController,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Notes (optional)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: Colors.white,
              ),
            ),

            const SizedBox(height: 16),

            if (submitState.error != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.referSurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  submitState.error!,
                  style: const TextStyle(
                      color: AppColors.refer, fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),
            ],

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed:
                    submitState.isLoading ? null : _submit,
                child: submitState.isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(l10n.submitBoa,
                        style: const TextStyle(fontSize: 15)),
              ),
            ),

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}