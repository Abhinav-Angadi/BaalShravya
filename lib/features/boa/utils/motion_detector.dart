import 'dart:typed_data';
import 'dart:ui';                        // ← for Rect and Size
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

class MotionResult {
  final bool motionDetected;
  final double motionScore;
  final String responseType;
  final bool faceFound;
  final Rect? faceRect;

  const MotionResult({
    required this.motionDetected,
    required this.motionScore,
    required this.responseType,
    required this.faceFound,
    this.faceRect,
  });
}

class MotionDetector {
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.fast,
      enableContours: false,
      enableClassification: false,
      enableTracking: true,
      minFaceSize: 0.1,
    ),
  );

  img.Image? _previousFaceFrame;
  int _motionFrameCount = 0;
  double _peakMotionScore = 0.0;
  int _framesWithFace = 0;

  // throttle — skip frames to avoid overloading
  int _frameSkipCounter = 0;
  static const int _processEveryNthFrame = 3;

  static const double _motionThreshold = 0.05; // 5%  — ignore noise
  static const double _startleThreshold = 0.35; // 35% — large sudden jerk
  static const double _headTurnThreshold = 0.20; // 20% — head rotates
  static const double _eyeBlinkThreshold = 0.05; // 5%  — small eye movement

  void reset() {
    _previousFaceFrame = null;
    _motionFrameCount = 0;
    _peakMotionScore = 0.0;
    _framesWithFace = 0;
    _frameSkipCounter = 0;
  }

  Future<MotionResult?> processFrame(CameraImage frame) async {
    // skip frames to keep processing fast
    _frameSkipCounter++;
    if (_frameSkipCounter % _processEveryNthFrame != 0) return null;

    try {
      // convert to NV21 bytes — the format ML Kit needs on Android
      final inputImage = _buildInputImageNV21(frame);
      if (inputImage == null) return null;

      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        return MotionResult(
          motionDetected: false,
          motionScore: 0.0,
          responseType: 'none',
          faceFound: false,
        );
      }

      _framesWithFace++;

      final largestFace = faces.reduce(
          (a, b) => _area(a) > _area(b) ? a : b);

      // convert to RGB for cropping
      final fullFrame = _yuv420ToRgb(frame);
      if (fullFrame == null) return null;

      final faceFrame =
          _cropToFace(fullFrame, largestFace.boundingBox);
      if (faceFrame == null) return null;

      final faceResized =
          img.copyResize(faceFrame, width: 48, height: 48);

      if (_previousFaceFrame == null) {
        _previousFaceFrame = faceResized;
        return MotionResult(
          motionDetected: false,
          motionScore: 0.0,
          responseType: 'none',
          faceFound: true,
          faceRect: largestFace.boundingBox,
        );
      }

      final score =
          _pixelDiff(_previousFaceFrame!, faceResized);

      if (score > _motionThreshold) {
        _motionFrameCount++;
        if (score > _peakMotionScore) _peakMotionScore = score;
      }

      _previousFaceFrame = faceResized;

      return MotionResult(
        motionDetected: score > _motionThreshold,
        motionScore: score,
        responseType: _classify(score),
        faceFound: true,
        faceRect: largestFace.boundingBox,
      );
    } catch (e) {
      debugPrint('MotionDetector error: $e');
      return null;
    }
  }

  MotionResult getFinalResult() {
    final detected = _motionFrameCount >= 5;// require motion in 5+ frames to confirm
    return MotionResult(
      motionDetected: detected,
      motionScore: _peakMotionScore,
      responseType: detected ? _classify(_peakMotionScore) : 'none',
      faceFound: _framesWithFace > 0,
    );
  }

  String _classify(double score) {
    if (score >= _startleThreshold)  return 'startle';
    if (score >= _headTurnThreshold) return 'head_turn';
    if (score >= _eyeBlinkThreshold) return 'eye_blink';
    return 'none';
  }

  double _pixelDiff(img.Image prev, img.Image curr) {
    int changed = 0;
    final total = prev.width * prev.height;
    for (int y = 0; y < prev.height; y++) {
      for (int x = 0; x < prev.width; x++) {
        final p1 = prev.getPixel(x, y);
        final p2 = curr.getPixel(x, y);
        final lum1 = 0.299 * p1.r + 0.587 * p1.g + 0.114 * p1.b;
        final lum2 = 0.299 * p2.r + 0.587 * p2.g + 0.114 * p2.b;
        if ((lum1 - lum2).abs() > 35) changed++;  //changed from 20 to 35 to reduce noise sensitivity
      }
    }
    return changed / total;
  }

  double _area(Face f) =>
      f.boundingBox.width * f.boundingBox.height;

  img.Image? _cropToFace(img.Image frame, Rect faceRect) {
    final padX = (faceRect.width * 0.2).round();
    final padY = (faceRect.height * 0.2).round();

    final x = (faceRect.left.toInt() - padX).clamp(0, frame.width - 1);
    final y = (faceRect.top.toInt() - padY).clamp(0, frame.height - 1);
    final w = (faceRect.width.toInt() + padX * 2)
        .clamp(1, frame.width - x);
    final h = (faceRect.height.toInt() + padY * 2)
        .clamp(1, frame.height - y);

    return img.copyCrop(frame, x: x, y: y, width: w, height: h);
  }

  // ─── NV21 conversion for ML Kit ───────────────────────────────
  // ML Kit on Android requires NV21 (Y plane + interleaved VU)
  // YUV420 from camera has separate Y, U, V planes
  // we convert by interleaving V and U into a single VU plane

  InputImage? _buildInputImageNV21(CameraImage frame) {
    try {
      final nv21Bytes = _yuv420ToNV21(frame);
      if (nv21Bytes == null) return null;

      final metadata = InputImageMetadata(
        size: Size(
            frame.width.toDouble(), frame.height.toDouble()),
        // back camera on Android is typically rotated 90 degrees
        rotation: InputImageRotation.rotation90deg,
        format: InputImageFormat.nv21,
        bytesPerRow: frame.width,
      );

      return InputImage.fromBytes(
          bytes: nv21Bytes, metadata: metadata);
    } catch (e) {
      debugPrint('NV21 build error: $e');
      return null;
    }
  }

  Uint8List? _yuv420ToNV21(CameraImage frame) {
    try {
      final width  = frame.width;
      final height = frame.height;

      final yPlane = frame.planes[0];
      final uPlane = frame.planes[1];
      final vPlane = frame.planes[2];

      // NV21 layout: Y plane (width×height) then interleaved VU
      final nv21 = Uint8List(width * height + width * height ~/ 2);

      // copy Y plane row by row
      // (bytesPerRow may be padded so we copy only width bytes)
      int nv21Index = 0;
      for (int row = 0; row < height; row++) {
        final rowStart = row * yPlane.bytesPerRow;
        nv21.setRange(
            nv21Index, nv21Index + width, yPlane.bytes, rowStart);
        nv21Index += width;
      }

      // interleave V and U into VU plane
      final uvHeight = height ~/ 2;
      final uvWidth  = width  ~/ 2;
      final uvPixelStride = uPlane.bytesPerPixel ?? 1;
      final uvRowStride   = uPlane.bytesPerRow;

      for (int row = 0; row < uvHeight; row++) {
        for (int col = 0; col < uvWidth; col++) {
          final uvIndex = row * uvRowStride + col * uvPixelStride;
          // NV21 is VU order (V first then U)
          nv21[nv21Index++] = vPlane.bytes[uvIndex];
          nv21[nv21Index++] = uPlane.bytes[uvIndex];
        }
      }

      return nv21;
    } catch (e) {
      debugPrint('YUV420→NV21 error: $e');
      return null;
    }
  }

  // ─── RGB conversion for cropping ──────────────────────────────

  img.Image? _yuv420ToRgb(CameraImage camera) {
    try {
      final width  = camera.width;
      final height = camera.height;
      final image  = img.Image(width: width, height: height);

      final yPlane = camera.planes[0].bytes;
      final uPlane = camera.planes[1].bytes;
      final vPlane = camera.planes[2].bytes;

      final uvRowStride   = camera.planes[1].bytesPerRow;
      final uvPixelStride = camera.planes[1].bytesPerPixel ?? 1;

      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final uvIndex =
              uvPixelStride * (x ~/ 2) + uvRowStride * (y ~/ 2);

          final yVal = yPlane[y * camera.planes[0].bytesPerRow + x];
          final uVal = uPlane[uvIndex];
          final vVal = vPlane[uvIndex];

          final r =
              (yVal + 1.402 * (vVal - 128)).clamp(0, 255).toInt();
          final g = (yVal -
                  0.344136 * (uVal - 128) -
                  0.714136 * (vVal - 128))
              .clamp(0, 255)
              .toInt();
          final b =
              (yVal + 1.772 * (uVal - 128)).clamp(0, 255).toInt();

          image.setPixelRgb(x, y, r, g, b);
        }
      }
      return image;
    } catch (e) {
      debugPrint('YUV→RGB error: $e');
      return null;
    }
  }

  Future<void> dispose() async {
    await _faceDetector.close();
  }
}