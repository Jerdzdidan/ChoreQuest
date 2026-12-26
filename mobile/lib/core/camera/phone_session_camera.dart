import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../quest_session/frame_prep.dart';
import 'phone_tilt.dart';
import 'session_camera.dart';

/// The phone's back camera for a quest session (CAM-3), on a strap. A phone
/// with no back camera opens whichever it has, and the session falls back to
/// the Before and After photos. No audio is asked for, ever: the microphone
/// permission stays out of the app.
///
/// On a head strap the phone lies on its side while the screen stays locked
/// upright. The model learned from upright pictures, so every frame says how
/// far it must turn, from the way the phone is held, and the photos are
/// turned the same way for the grown-up who looks at them.
class PhoneSessionCamera implements SessionCamera {
  PhoneSessionCamera({Stream<int> Function() tilt = phoneTilt}) : _readTilt = tilt;

  final Stream<int> Function() _readTilt;
  StreamSubscription<int>? _tilt;
  final _held = QuarterTurns();

  CameraController? _controller;
  var _isBack = true;

  @override
  String get label => _isBack ? 'phone_back' : 'phone_front';

  @override
  bool get isBack => _isBack;

  @override
  bool get isOpen => _controller?.value.isInitialized ?? false;

  /// The camera to open: the back one, or the first there is.
  @protected
  Future<CameraDescription> lens() async {
    final cameras = await availableCameras().timeout(const Duration(seconds: 10));
    if (cameras.isEmpty) throw CameraException('NoCamera', 'This phone has no camera.');
    final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back);
    _isBack = back.isNotEmpty;
    return back.isNotEmpty ? back.first : cameras.first;
  }

  /// Opens the camera, letting go of any connection already open first:
  /// Android refuses a second one while the first is held, so Try again
  /// after a failed photo would only fail again (QA, 6 December 2026).
  @override
  Future<void> open() async {
    await close();
    final controller = CameraController(
      await lens(),
      // Medium is plenty for a model that looks at 192 x 192, and keeps a
      // low-end phone cool.
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    try {
      await controller.initialize();
    } on Object {
      // A camera that would not start is not held on to either.
      await controller.dispose();
      rethrow;
    }
    _controller = controller;
    // A phone that cannot say how it is held counts as upright.
    _tilt = _readTilt().listen(_held.add, onError: (_) {});
  }

  @override
  Widget preview() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return const SizedBox.shrink();
    return CameraPreview(controller);
  }

  @override
  Future<void> startFrames(void Function(YuvFrame frame) onFrame) async {
    final controller = _controller;
    if (controller == null || controller.value.isStreamingImages) return;
    final sensor = controller.description.sensorOrientation;
    final mirrored = controller.description.lensDirection == CameraLensDirection.front;
    await controller.startImageStream((image) {
      if (image.planes.length < 3) return;
      final (y, u, v) = (image.planes[0], image.planes[1], image.planes[2]);
      onFrame(YuvFrame(
        width: image.width,
        height: image.height,
        y: y.bytes,
        u: u.bytes,
        v: v.bytes,
        yRowStride: y.bytesPerRow,
        uvRowStride: u.bytesPerRow,
        uvPixelStride: u.bytesPerPixel ?? 1,
        rotation: (sensor + (mirrored ? -90 : 90) * _held.turns) % 360,
      ));
    });
  }

  @override
  Future<void> stopFrames() async {
    final controller = _controller;
    if (controller != null && controller.value.isStreamingImages) await controller.stopImageStream();
  }

  @override
  Future<String> takeStill() async {
    final controller = _controller;
    if (controller == null) throw CameraException('NotOpen', 'The camera is not open.');
    final turns = _held.turns;
    if (turns == 0) return (await controller.takePicture()).path;
    // The camera turns a photo by the screen, which is locked upright; told
    // how the phone really is, it saves the photo upright too.
    await controller.lockCaptureOrientation(switch (turns) {
      1 => DeviceOrientation.landscapeRight,
      2 => DeviceOrientation.portraitDown,
      _ => DeviceOrientation.landscapeLeft,
    });
    try {
      return (await controller.takePicture()).path;
    } finally {
      await controller.unlockCaptureOrientation();
    }
  }

  @override
  Future<void> close() async {
    final tilt = _tilt;
    _tilt = null;
    unawaited(tilt?.cancel());
    final controller = _controller;
    _controller = null;
    await controller?.dispose();
  }
}
