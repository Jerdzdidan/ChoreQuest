import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

/// One camera frame as an Android phone camera delivers it: YUV 4:2:0, a
/// full-size luma plane and two quarter-size chroma planes, each with its
/// own row stride, the chroma with a pixel stride (1 for planar, 2 for
/// interleaved).
class YuvFrame {
  const YuvFrame({
    required this.width,
    required this.height,
    required this.y,
    required this.u,
    required this.v,
    required this.yRowStride,
    required this.uvRowStride,
    required this.uvPixelStride,
    this.rotation = 0,
  });

  final int width;
  final int height;
  final Uint8List y;
  final Uint8List u;
  final Uint8List v;
  final int yRowStride;
  final int uvRowStride;
  final int uvPixelStride;

  /// Degrees clockwise the frame must turn to be upright: the sensor's own
  /// orientation, and a quarter more for each the phone is turned, as on a
  /// head strap.
  final int rotation;
}

/// MobileNetV2's input from a frame (LS-3): the centre square, turned
/// upright, resized to [size] x [size], RGB scaled from 0..255 to -1..1. Row
/// by row from the top, three values a pixel. ml/pipeline.py prepare.
///
/// Each pixel is the mean of the ones it stands for. Picking one of them
/// instead, as this did before, throws away five in six of a 480-line
/// frame: thin things flicker, a dim room's noise stays, and the model sees
/// pictures unlike the smooth ones it learned from.
///
/// Pure, with no Flutter in it, so it runs in a background isolate and in a
/// plain test alike.
Float32List prepareYuv(YuvFrame frame, int size) {
  final side = frame.width < frame.height ? frame.width : frame.height;
  final left = (frame.width - side) ~/ 2;
  final top = (frame.height - side) ~/ 2;
  final rotation = frame.rotation % 360;
  // Where each small pixel's share of the square starts; the last entry is
  // where the last share ends.
  final starts = [for (var i = 0; i <= size; i++) (i * side) ~/ size];
  final out = Float32List(size * size * 3);
  var o = 0;

  for (var oy = 0; oy < size; oy++) {
    final uy0 = starts[oy];
    final uy1 = starts[oy + 1] > uy0 ? starts[oy + 1] : uy0 + 1;
    for (var ox = 0; ox < size; ox++) {
      final ux0 = starts[ox];
      final ux1 = starts[ox + 1] > ux0 ? starts[ox + 1] : ux0 + 1;
      // The share in the upright square, then the same share in the
      // sensor's square before turning: from x0, y0 up to x1, y1.
      final (x0, x1, y0, y1) = switch (rotation) {
        90 => (uy0, uy1, side - ux1, side - ux0),
        180 => (side - ux1, side - ux0, side - uy1, side - uy0),
        270 => (side - uy1, side - uy0, ux0, ux1),
        _ => (ux0, ux1, uy0, uy1),
      };

      var luma = 0, cb = 0, cr = 0;
      for (var y = top + y0; y < top + y1; y++) {
        final row = y * frame.yRowStride;
        final chromaRow = (y >> 1) * frame.uvRowStride;
        for (var x = left + x0; x < left + x1; x++) {
          final chroma = chromaRow + (x >> 1) * frame.uvPixelStride;
          luma += frame.y[row + x];
          cb += frame.u[chroma];
          cr += frame.v[chroma];
        }
      }
      final count = (x1 - x0) * (y1 - y0);
      final light = luma / count;
      final blue = cb / count - 128;
      final red = cr / count - 128;
      out[o++] = _scaled(light + 1.402 * red);
      out[o++] = _scaled(light - 0.344136 * blue - 0.714136 * red);
      out[o++] = _scaled(light + 1.772 * blue);
    }
  }
  return out;
}

double _scaled(double channel) {
  final clamped = channel < 0 ? 0.0 : (channel > 255 ? 255.0 : channel);
  return clamped / 127.5 - 1;
}

/// A small grey picture of a frame, [side] x [side], for telling whether
/// the camera is being held still.
Uint8List lumaThumbnail(YuvFrame frame, {int side = 16}) {
  final out = Uint8List(side * side);
  for (var ty = 0; ty < side; ty++) {
    for (var tx = 0; tx < side; tx++) {
      final x = (tx * frame.width) ~/ side;
      final y = (ty * frame.height) ~/ side;
      out[ty * side + tx] = frame.y[y * frame.yRowStride + x];
    }
  }
  return out;
}

/// Tells when the picture has been steady long enough for the Before photo
/// (LS-7): every change between one thumbnail and the next small, for
/// [steadyFor] together.
class SteadyWatch {
  SteadyWatch({this.steadyFor = const Duration(seconds: 2), this.threshold = 6});

  final Duration steadyFor;

  /// The largest mean change per pixel, out of 255, that still counts as
  /// still.
  final double threshold;

  Uint8List? _last;
  Duration? _stillSince;

  /// Takes one thumbnail at [at]; true once the picture has been steady for
  /// [steadyFor].
  bool add(Uint8List thumbnail, Duration at) {
    final last = _last;
    _last = thumbnail;
    if (last == null || last.length != thumbnail.length) {
      _stillSince = at;
      return false;
    }
    var total = 0;
    for (var i = 0; i < thumbnail.length; i++) {
      total += (thumbnail[i] - last[i]).abs();
    }
    if (total / thumbnail.length > threshold) {
      _stillSince = at;
      return false;
    }
    return at - (_stillSince ?? at) >= steadyFor;
  }
}

/// Prepares frames in one background isolate, so the preview never
/// stutters (LS-3). A frame that arrives while the last is still being
/// prepared is dropped, never queued: the model wants the newest frame, not
/// a backlog.
class FramePrepWorker {
  FramePrepWorker({required this.size});

  final int size;
  SendPort? _send;
  Isolate? _isolate;
  final _replies = ReceivePort();
  Completer<Float32List>? _pending;

  bool get busy => _pending != null;

  Future<void> start() async {
    final ready = Completer<SendPort>();
    _replies.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is TransferableTypedData) {
        final done = _pending;
        _pending = null;
        done?.complete(message.materialize().asFloat32List());
      }
    });
    _isolate = await Isolate.spawn(_work, (_replies.sendPort, size));
    _send = await ready.future;
  }

  /// The prepared frame, or null when the worker was busy and dropped it.
  Future<Float32List?> prepare(YuvFrame frame) {
    final send = _send;
    if (send == null || busy) return Future.value(null);
    final done = _pending = Completer<Float32List>();
    send.send([
      frame.width,
      frame.height,
      TransferableTypedData.fromList([frame.y]),
      TransferableTypedData.fromList([frame.u]),
      TransferableTypedData.fromList([frame.v]),
      frame.yRowStride,
      frame.uvRowStride,
      frame.uvPixelStride,
      frame.rotation,
    ]);
    return done.future;
  }

  void stop() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _replies.close();
    _pending = null;
  }

  static void _work((SendPort, int) setup) {
    final (reply, size) = setup;
    final inbox = ReceivePort();
    reply.send(inbox.sendPort);
    inbox.listen((message) {
      final m = message as List;
      final frame = YuvFrame(
        width: m[0] as int,
        height: m[1] as int,
        y: (m[2] as TransferableTypedData).materialize().asUint8List(),
        u: (m[3] as TransferableTypedData).materialize().asUint8List(),
        v: (m[4] as TransferableTypedData).materialize().asUint8List(),
        yRowStride: m[5] as int,
        uvRowStride: m[6] as int,
        uvPixelStride: m[7] as int,
        rotation: m[8] as int,
      );
      final prepared = prepareYuv(frame, size);
      reply.send(TransferableTypedData.fromList([prepared.buffer.asUint8List()]));
    });
  }
}
