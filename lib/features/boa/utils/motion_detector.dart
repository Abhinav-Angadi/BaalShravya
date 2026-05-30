import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:camera/camera.dart';

class MotionResult {
  final bool motionDetected;
  final double motionScore;  // 0.0 to 1.0
  final String responseType; // startle, head_turn, eye_blink, none

  const MotionResult({
    required this.motionDetected,
    required this.motionScore,
    required this.responseType,
  });
}

class MotionDetector {
  // stores the previous frame for comparison
  img.Image? _previousFrame;

  // how many frames showed motion
  int _motionFrameCount = 0;
  double _peakMotionScore = 0.0;

  // thresholds — tune these based on testing
  static const double _motionThreshold = 0.02;   // 2% pixels changed
  static const double _startleThreshold = 0.15;  // 15% = startle
  static const double _headTurnThreshold = 0.08; // 8% = head turn
  static const double _eyeBlinkThreshold = 0.02; // 2% = eye blink

  void reset() {
    _previousFrame = null;
    _motionFrameCount = 0;
    _peakMotionScore = 0.0;
  }

  // call this for each camera frame during playback
  MotionResult? processFrame(CameraImage frame) {
    try {
      // convert CameraImage (YUV420) to RGB image
      final currentFrame = _convertCameraImage(frame);
      if (currentFrame == null) return null;

      // first frame — just store it
      if (_previousFrame == null) {
        _previousFrame = currentFrame;
        return null;
      }

      // calculate pixel difference between frames
      final score = _calculateMotionScore(
          _previousFrame!, currentFrame);

      // update tracking
      if (score > _motionThreshold) {
        _motionFrameCount++;
        if (score > _peakMotionScore) _peakMotionScore = score;
      }

      _previousFrame = currentFrame;

      return MotionResult(
        motionDetected: score > _motionThreshold,
        motionScore: score,
        responseType: _classifyMotion(score),
      );
    } catch (e) {
      return null;
    }
  }

  // call this after playback ends to get final result
  MotionResult getFinalResult() {
    final detected = _motionFrameCount > 3; // at least 3 frames
    return MotionResult(
      motionDetected: detected,
      motionScore: _peakMotionScore,
      responseType: detected
          ? _classifyMotion(_peakMotionScore)
          : 'none',
    );
  }

  // classify motion magnitude into response type
  String _classifyMotion(double score) {
    if (score >= _startleThreshold) return 'startle';
    if (score >= _headTurnThreshold) return 'head_turn';
    if (score >= _eyeBlinkThreshold) return 'eye_blink';
    return 'none';
  }

  // calculate what fraction of pixels changed between frames
  double _calculateMotionScore(
      img.Image prev, img.Image current) {
    // resize to small size for fast processing
    final prevSmall =
        img.copyResize(prev, width: 64, height: 48);
    final currSmall =
        img.copyResize(current, width: 64, height: 48);

    int changedPixels = 0;
    final totalPixels = 64 * 48;

    for (int y = 0; y < 48; y++) {
      for (int x = 0; x < 64; x++) {
        final p1 = prevSmall.getPixel(x, y);
        final p2 = currSmall.getPixel(x, y);

        // calculate luminance difference
        final diff = (p1.r - p2.r).abs() +
            (p1.g - p2.g).abs() +
            (p1.b - p2.b).abs();

        // threshold — ignore tiny lighting changes
        if (diff > 30) changedPixels++;
      }
    }

    return changedPixels / totalPixels;
  }

  // convert CameraImage YUV420 format to RGB
  img.Image? _convertCameraImage(CameraImage cameraImage) {
    try {
      if (cameraImage.format.group ==
          ImageFormatGroup.yuv420) {
        return _convertYUV420(cameraImage);
      } else if (cameraImage.format.group ==
          ImageFormatGroup.bgra8888) {
        return _convertBGRA8888(cameraImage);
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  img.Image _convertYUV420(CameraImage camera) {
    final width = camera.width;
    final height = camera.height;
    final image = img.Image(width: width, height: height);

    final yPlane = camera.planes[0].bytes;
    final uPlane = camera.planes[1].bytes;
    final vPlane = camera.planes[2].bytes;

    final uvRowStride = camera.planes[1].bytesPerRow;
    final uvPixelStride = camera.planes[1].bytesPerPixel ?? 1;

    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final uvIndex =
            uvPixelStride * (x ~/ 2) + uvRowStride * (y ~/ 2);

        final yVal = yPlane[y * camera.planes[0].bytesPerRow + x];
        final uVal = uPlane[uvIndex];
        final vVal = vPlane[uvIndex];

        // YUV to RGB conversion
        final r = (yVal + 1.402 * (vVal - 128)).clamp(0, 255).toInt();
        final g = (yVal - 0.344136 * (uVal - 128) -
                0.714136 * (vVal - 128))
            .clamp(0, 255)
            .toInt();
        final b = (yVal + 1.772 * (uVal - 128)).clamp(0, 255).toInt();

        image.setPixelRgb(x, y, r, g, b);
      }
    }

    return image;
  }

  img.Image _convertBGRA8888(CameraImage camera) {
    return img.Image.fromBytes(
      width: camera.width,
      height: camera.height,
      bytes: camera.planes[0].bytes.buffer,
      format: img.Format.uint8,
      order: img.ChannelOrder.bgra,
    );
  }
}