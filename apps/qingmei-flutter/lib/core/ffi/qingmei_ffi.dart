import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../models/common_models.dart';

/// Encodes and decodes the JSON-RPC envelope shared with `crates/qingmei-ffi`.
abstract final class FfiCodec {
  static String encodeParams(Map<String, dynamic>? params) {
    if (params == null || params.isEmpty) return '{}';
    return jsonEncode(params);
  }

  static dynamic decodeEnvelope(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const ApiErrorDto(
        code: 'FFI_DECODE_ERROR',
        message: 'FFI returned non-object JSON envelope',
      );
    }
    final ok = decoded['ok'] == true;
    if (ok) {
      return decoded['data'];
    }
    final errMap = decoded['error'];
    if (errMap is Map) {
      throw ApiErrorDto.fromJson(Map<String, dynamic>.from(errMap));
    }
    throw const ApiErrorDto(
      code: 'FFI_UNKNOWN_ERROR',
      message: 'FFI returned failure envelope without error detail',
    );
  }
}

/// Abstract transport allowing production FFI Isolate execution and test fakes.
abstract class QingMeiTransport {
  Future<void> initialize(String appDataDir);
  Future<dynamic> invoke(String method, [Map<String, dynamic>? params]);
  Stream<SyncQueueSummary> get syncEvents;
  Future<void> dispose();
}

// Native C function signatures exported by `crates/qingmei-ffi`.
typedef _NativeInit = Pointer<Utf8> Function(Pointer<Utf8> appDataDir);
typedef _DartInit = Pointer<Utf8> Function(Pointer<Utf8> appDataDir);

typedef _NativeInvoke = Pointer<Utf8> Function(
    Pointer<Utf8> method, Pointer<Utf8> paramsJson);
typedef _DartInvoke = Pointer<Utf8> Function(
    Pointer<Utf8> method, Pointer<Utf8> paramsJson);

typedef _NativeTakeSyncEvent = Pointer<Utf8> Function();
typedef _DartTakeSyncEvent = Pointer<Utf8> Function();

typedef _NativeFreeString = Void Function(Pointer<Utf8> ptr);
typedef _DartFreeString = void Function(Pointer<Utf8> ptr);

class _FfiNativeBindings {
  _FfiNativeBindings(DynamicLibrary lib)
      : init = lib.lookupFunction<_NativeInit, _DartInit>('qingmei_ffi_init'),
        invoke = lib.lookupFunction<_NativeInvoke, _DartInvoke>('qingmei_ffi_invoke'),
        takeSyncEvent = lib.lookupFunction<_NativeTakeSyncEvent, _DartTakeSyncEvent>(
            'qingmei_ffi_take_sync_event'),
        freeString =
            lib.lookupFunction<_NativeFreeString, _DartFreeString>('qingmei_ffi_free_string');

  final _DartInit init;
  final _DartInvoke invoke;
  final _DartTakeSyncEvent takeSyncEvent;
  final _DartFreeString freeString;

  static DynamicLibrary openLibrary() {
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libqingmei_ffi.so');
    }
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = <String>[
        '$exeDir${Platform.pathSeparator}qingmei_ffi.dll',
        'qingmei_ffi.dll',
        'windows${Platform.pathSeparator}native${Platform.pathSeparator}qingmei_ffi.dll',
        '..${Platform.pathSeparator}..${Platform.pathSeparator}target${Platform.pathSeparator}release${Platform.pathSeparator}qingmei_ffi.dll',
      ];
      Object? lastErr;
      for (final candidate in candidates) {
        try {
          if (candidate == 'qingmei_ffi.dll' || File(candidate).existsSync()) {
            return DynamicLibrary.open(candidate);
          }
        } catch (e) {
          lastErr = e;
        }
      }
      throw ApiErrorDto(
        code: 'FFI_LOAD_ERROR',
        message: '无法加载 qingmei_ffi.dll（$lastErr）',
      );
    }
    return DynamicLibrary.process();
  }

  String takeOwnedUtf8(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return '';
    try {
      return ptr.toDartString();
    } finally {
      freeString(ptr);
    }
  }
}

/// Worker-isolate-backed native FFI transport so the Flutter 120Hz UI thread never blocks.
class NativeFfiTransport implements QingMeiTransport {
  Isolate? _isolate;
  SendPort? _workerSendPort;
  ReceivePort? _mainReceivePort;
  int _nextId = 1;
  final Map<int, Completer<String>> _pending = {};
  final StreamController<SyncQueueSummary> _syncController =
      StreamController<SyncQueueSummary>.broadcast();
  Timer? _syncPollTimer;
  Future<void>? _startFuture;
  bool _initialized = false;

  @override
  Stream<SyncQueueSummary> get syncEvents => _syncController.stream;

  Future<void> _ensureWorkerStarted() {
    return _startFuture ??= _startWorker();
  }

  Future<void> _startWorker() async {
    final readyCompleter = Completer<SendPort>();
    _mainReceivePort = ReceivePort();
    _mainReceivePort!.listen((dynamic message) {
      if (message is SendPort) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message);
        }
        return;
      }
      if (message is List && message.length == 2 && message[0] is int) {
        final id = message[0] as int;
        final payload = message[1] as String;
        final completer = _pending.remove(id);
        completer?.complete(payload);
      }
    });

    _isolate = await Isolate.spawn(_workerEntryPoint, _mainReceivePort!.sendPort);
    _workerSendPort = await readyCompleter.future;
  }

  static void _workerEntryPoint(SendPort mainPort) {
    final receivePort = ReceivePort();
    mainPort.send(receivePort.sendPort);

    _FfiNativeBindings? bindings;
    String? loadErrorJson;

    _FfiNativeBindings? ensureLoaded() {
      if (bindings != null) return bindings;
      try {
        bindings = _FfiNativeBindings(_FfiNativeBindings.openLibrary());
        return bindings;
      } catch (e) {
        loadErrorJson = jsonEncode({
          'ok': false,
          'error': {
            'code': 'FFI_LOAD_ERROR',
            'message': e.toString(),
            'sessionExpired': false,
            'riskControlRequired': false,
          },
        });
        return null;
      }
    }

    receivePort.listen((dynamic rawMsg) {
      if (rawMsg is! List || rawMsg.isEmpty) return;
      final id = rawMsg[0] as int;
      final op = rawMsg[1] as String;

      final native = ensureLoaded();
      if (native == null) {
        mainPort.send([id, loadErrorJson!]);
        return;
      }

      if (op == 'init') {
        final dir = rawMsg[2] as String;
        final dirPtr = dir.toNativeUtf8();
        try {
          final resPtr = native.init(dirPtr);
          mainPort.send([id, native.takeOwnedUtf8(resPtr)]);
        } finally {
          malloc.free(dirPtr);
        }
      } else if (op == 'invoke') {
        final method = rawMsg[2] as String;
        final paramsJson = rawMsg[3] as String;
        final mPtr = method.toNativeUtf8();
        final pPtr = paramsJson.toNativeUtf8();
        try {
          final resPtr = native.invoke(mPtr, pPtr);
          mainPort.send([id, native.takeOwnedUtf8(resPtr)]);
        } finally {
          malloc.free(mPtr);
          malloc.free(pPtr);
        }
      } else if (op == 'poll_sync') {
        final evPtr = native.takeSyncEvent();
        if (evPtr == nullptr) {
          mainPort.send([id, '']);
        } else {
          mainPort.send([id, native.takeOwnedUtf8(evPtr)]);
        }
      }
    });
  }

  Future<String> _sendToWorker(List<dynamic> args) async {
    await _ensureWorkerStarted();
    final id = _nextId++;
    final completer = Completer<String>();
    _pending[id] = completer;
    _workerSendPort!.send([id, ...args]);
    return completer.future;
  }

  @override
  Future<void> initialize(String appDataDir) async {
    if (_initialized) return;
    final raw = await _sendToWorker(['init', appDataDir]);
    FfiCodec.decodeEnvelope(raw);
    _initialized = true;
    _syncPollTimer?.cancel();
    _syncPollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (_syncController.isClosed) return;
      try {
        final rawEvent = await _sendToWorker(['poll_sync']);
        if (rawEvent.isNotEmpty) {
          final map = jsonDecode(rawEvent) as Map<String, dynamic>;
          _syncController.add(SyncQueueSummary.fromJson(map));
        }
      } catch (_) {}
    });
  }

  @override
  Future<dynamic> invoke(String method, [Map<String, dynamic>? params]) async {
    final raw = await _sendToWorker([
      'invoke',
      method,
      FfiCodec.encodeParams(params),
    ]);
    return FfiCodec.decodeEnvelope(raw);
  }

  @override
  Future<void> dispose() async {
    _syncPollTimer?.cancel();
    await _syncController.close();
    _mainReceivePort?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }
}
