// Flutter glue: pointer events + frame timings, read-only observers.
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';

import 'probe_socket.dart';

ProbeSocket? probe;

/// Call once from main() after WidgetsFlutterBinding.ensureInitialized().
///   ProbeFlutter.start();
/// Nothing else in the app has to change.
void startProbeFlutter({String host = '127.0.0.1', int port = 9999, String tag = 'app'}) {
  final ProbeSocket socket = ProbeSocket(host: host, port: port, tag: tag);
  probe = socket;
  socket.start();

  GestureBinding.instance.pointerRouter.addGlobalRoute((PointerEvent e) {
    socket.emit('ptr', <String, Object?>{
      'cls': e.runtimeType.toString(),
      'id': e.pointer,
      'kind': e.kind.name,
      'ts_us': e.timeStamp.inMicroseconds,
      'x': e.position.dx,
      'y': e.position.dy,
      'syn': e.synthesized,
    });
  });

  SchedulerBinding.instance.addTimingsCallback((List<FrameTiming> timings) {
    for (final FrameTiming t in timings) {
      socket.emit('ft', <String, Object?>{
        'build_us': t.buildDuration.inMicroseconds,
        'raster_us': t.rasterDuration.inMicroseconds,
      });
    }
  });
}

/// Optional: report anything app-specific.
void probeLog(String type, [Map<String, Object?> fields = const <String, Object?>{}]) {
  probe?.emit(type, fields);
}