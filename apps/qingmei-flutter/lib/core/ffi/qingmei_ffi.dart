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

/// Worker-isolate-backed native FFI transport so the Flutter 120Hz UI thread never blocks
/// on either native calls or large JSON payload encoding/decoding.
class NativeFfiTransport implements QingMeiTransport {
  Isolate? _isolate;
  SendPort? _workerSendPort;
  ReceivePort? _mainReceivePort;
  ReceivePort? _exitReceivePort;
  int _nextId = 1;
  final Map<int, Completer<List<dynamic>>> _pending = {};
  final StreamController<SyncQueueSummary> _syncController =
      StreamController<SyncQueueSummary>.broadcast();
  Timer? _syncPollTimer;
  Future<void>? _startFuture;
  Future<void>? _initFuture;
  Completer<void> _initGate = _createGate();
  bool _initialized = false;
  bool _isPollingSync = false;
  bool _disposed = false;

  static Completer<void> _createGate() {
    final completer = Completer<void>();
    // Prevent unhandled zone errors if the gate fails before any caller awaits it.
    completer.future.ignore();
    return completer;
  }

  @override
  Stream<SyncQueueSummary> get syncEvents => _syncController.stream;

  /// Signals to any pending [invoke] callers waiting on initialization that
  /// startup bootstrap (such as resolving the data directory) failed.
  void failInitialization(Object error, [StackTrace? stackTrace]) {
    if (_initialized || _disposed) return;
    final gate = _initGate;
    _initGate = _createGate();
    if (!gate.isCompleted) {
      gate.completeError(error, stackTrace);
    }
  }

  Future<void> _ensureWorkerStarted() {
    if (_disposed) {
      return Future<void>.error(
        const ApiErrorDto(
          code: 'FFI_DISPOSED',
          message: 'FFI transport has been disposed',
        ),
      );
    }
    return _startFuture ??= _startWorker().catchError((Object err, StackTrace st) {
      _startFuture = null;
      _mainReceivePort?.close();
      _mainReceivePort = null;
      _exitReceivePort?.close();
      _exitReceivePort = null;
      _workerSendPort = null;
      _isolate?.kill(priority: Isolate.immediate);
      _isolate = null;
      Error.throwWithStackTrace(err, st);
    });
  }

  Future<void> _startWorker() async {
    final readyCompleter = Completer<SendPort>();
    final mainPort = ReceivePort();
    final exitPort = ReceivePort();
    _mainReceivePort = mainPort;
    _exitReceivePort = exitPort;

    mainPort.listen((dynamic message) {
      if (message is SendPort) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message);
        }
        return;
      }
      if (message is List && message.length == 3 && message[0] is int) {
        final id = message[0] as int;
        final completer = _pending.remove(id);
        if (completer != null && !completer.isCompleted) {
          completer.complete(message);
        }
      }
    });

    final isolate = await Isolate.spawn(
      _workerEntryPoint,
      mainPort.sendPort,
      onExit: exitPort.sendPort,
    );
    _isolate = isolate;
    _workerSendPort = await readyCompleter.future;
  }

  static void _sendDecodedEnvelope(SendPort mainPort, int id, String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        mainPort.send([
          id,
          false,
          const {
            'code': 'FFI_DECODE_ERROR',
            'message': 'FFI returned non-object JSON envelope',
            'sessionExpired': false,
            'riskControlRequired': false,
          },
        ]);
        return;
      }
      if (decoded['ok'] == true) {
        mainPort.send([id, true, decoded['data']]);
        return;
      }
      final errMap = decoded['error'];
      if (errMap is Map) {
        mainPort.send([id, false, Map<String, dynamic>.from(errMap)]);
      } else {
        mainPort.send([
          id,
          false,
          const {
            'code': 'FFI_UNKNOWN_ERROR',
            'message': 'FFI returned failure envelope without error detail',
            'sessionExpired': false,
            'riskControlRequired': false,
          },
        ]);
      }
    } catch (e) {
      mainPort.send([
        id,
        false,
        {
          'code': 'FFI_DECODE_ERROR',
          'message': e.toString(),
          'sessionExpired': false,
          'riskControlRequired': false,
        },
      ]);
    }
  }

  static void _workerEntryPoint(SendPort mainPort) {
    final receivePort = ReceivePort();
    mainPort.send(receivePort.sendPort);

    _FfiNativeBindings? bindings;
    Map<String, dynamic>? loadErrorMap;

    _FfiNativeBindings? ensureLoaded() {
      if (bindings != null) return bindings;
      try {
        bindings = _FfiNativeBindings(_FfiNativeBindings.openLibrary());
        return bindings;
      } catch (e) {
        loadErrorMap = {
          'code': 'FFI_LOAD_ERROR',
          'message': e.toString(),
          'sessionExpired': false,
          'riskControlRequired': false,
        };
        return null;
      }
    }

    receivePort.listen((dynamic rawMsg) {
      if (rawMsg is! List || rawMsg.length < 2 || rawMsg[0] is! int) return;
      final id = rawMsg[0] as int;
      final op = rawMsg[1]?.toString() ?? '';

      try {
        if (op == 'shutdown') {
          receivePort.close();
          if (id >= 0) {
            mainPort.send([id, true, null]);
          }
          return;
        }

        final native = ensureLoaded();
        if (native == null) {
          mainPort.send([id, false, loadErrorMap!]);
          return;
        }

        if (op == 'init') {
          Pointer<Utf8>? dirPtr;
          try {
            final dir = rawMsg[2] as String;
            dirPtr = dir.toNativeUtf8();
            final resPtr = native.init(dirPtr);
            _sendDecodedEnvelope(mainPort, id, native.takeOwnedUtf8(resPtr));
          } finally {
            if (dirPtr != null) {
              malloc.free(dirPtr);
            }
          }
        } else if (op == 'invoke') {
          Pointer<Utf8>? mPtr;
          Pointer<Utf8>? pPtr;
          try {
            final method = rawMsg[2] as String;
            final params = rawMsg[3] as Map<String, dynamic>?;
            final paramsJson = FfiCodec.encodeParams(params);
            mPtr = method.toNativeUtf8();
            pPtr = paramsJson.toNativeUtf8();
            final resPtr = native.invoke(mPtr, pPtr);
            _sendDecodedEnvelope(mainPort, id, native.takeOwnedUtf8(resPtr));
          } finally {
            if (pPtr != null) {
              malloc.free(pPtr);
            }
            if (mPtr != null) {
              malloc.free(mPtr);
            }
          }
        } else if (op == 'poll_sync') {
          final evPtr = native.takeSyncEvent();
          if (evPtr == nullptr) {
            mainPort.send([id, true, null]);
          } else {
            final rawEvent = native.takeOwnedUtf8(evPtr);
            if (rawEvent.isEmpty) {
              mainPort.send([id, true, null]);
            } else {
              try {
                final map = jsonDecode(rawEvent) as Map<String, dynamic>;
                mainPort.send([id, true, map]);
              } catch (_) {
                mainPort.send([id, true, null]);
              }
            }
          }
        } else {
          mainPort.send([
            id,
            false,
            {
              'code': 'FFI_UNKNOWN_OP',
              'message': 'Unknown FFI worker operation: $op',
              'sessionExpired': false,
              'riskControlRequired': false,
            },
          ]);
        }
      } catch (e) {
        mainPort.send([
          id,
          false,
          {
            'code': 'FFI_WORKER_ERROR',
            'message': e.toString(),
            'sessionExpired': false,
            'riskControlRequired': false,
          },
        ]);
      }
    });
  }

  Future<dynamic> _sendToWorker(List<dynamic> args) async {
    if (_disposed) {
      throw const ApiErrorDto(
        code: 'FFI_DISPOSED',
        message: 'FFI transport has been disposed',
      );
    }
    await _ensureWorkerStarted();
    if (_disposed || _workerSendPort == null) {
      throw const ApiErrorDto(
        code: 'FFI_DISPOSED',
        message: 'FFI transport has been disposed',
      );
    }
    final id = _nextId++;
    final completer = Completer<List<dynamic>>();
    _pending[id] = completer;
    _workerSendPort!.send([id, ...args]);
    final reply = await completer.future;
    final ok = reply[1] == true;
    if (ok) {
      return reply[2];
    }
    final errMap = reply[2];
    if (errMap is Map) {
      throw ApiErrorDto.fromJson(Map<String, dynamic>.from(errMap));
    }
    throw const ApiErrorDto(
      code: 'FFI_UNKNOWN_ERROR',
      message: 'FFI worker returned unknown error',
    );
  }

  @override
  Future<void> initialize(String appDataDir) {
    if (_disposed) {
      return Future<void>.error(
        const ApiErrorDto(
          code: 'FFI_DISPOSED',
          message: 'FFI transport has been disposed',
        ),
      );
    }
    if (_initialized) return Future<void>.value();
    return _initFuture ??= _doInitialize(appDataDir);
  }

  Future<void> _doInitialize(String appDataDir) async {
    try {
      await _sendToWorker(['init', appDataDir]);
      if (_disposed) return;
      _initialized = true;
      if (!_initGate.isCompleted) {
        _initGate.complete();
      }
      _syncPollTimer?.cancel();
      _syncPollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (_disposed || _syncController.isClosed || _isPollingSync) return;
        _isPollingSync = true;
        try {
          final map = await _sendToWorker(['poll_sync']);
          if (!_disposed && !_syncController.isClosed && map is Map<String, dynamic>) {
            _syncController.add(SyncQueueSummary.fromJson(map));
          }
        } catch (_) {
        } finally {
          _isPollingSync = false;
        }
      });
    } catch (e, st) {
      _initFuture = null;
      final gate = _initGate;
      _initGate = _createGate();
      if (!gate.isCompleted) {
        gate.completeError(e, st);
      }
      rethrow;
    }
  }

  @override
  Future<dynamic> invoke(String method, [Map<String, dynamic>? params]) async {
    if (_disposed) {
      throw const ApiErrorDto(
        code: 'FFI_DISPOSED',
        message: 'FFI transport has been disposed',
      );
    }
    if (!_initialized) {
      await _initGate.future;
    }
    return _sendToWorker(['invoke', method, params]);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _syncPollTimer?.cancel();
    _syncPollTimer = null;

    const disposedErr = ApiErrorDto(
      code: 'FFI_DISPOSED',
      message: 'FFI transport has been disposed',
    );

    if (!_initGate.isCompleted) {
      _initGate.completeError(disposedErr);
    }

    if (_pending.isNotEmpty) {
      final pendingCopy = _pending.values.toList(growable: false);
      _pending.clear();
      for (final completer in pendingCopy) {
        if (!completer.isCompleted) {
          completer.completeError(disposedErr);
        }
      }
    }

    final workerPort = _workerSendPort;
    final isolate = _isolate;
    final exitPort = _exitReceivePort;
    _workerSendPort = null;
    _isolate = null;
    _exitReceivePort = null;
    _startFuture = null;
    _initFuture = null;

    if (workerPort != null && isolate != null && exitPort != null) {
      try {
        workerPort.send(const [-1, 'shutdown']);
        await exitPort.first.timeout(const Duration(milliseconds: 500));
      } catch (_) {
        isolate.kill(priority: Isolate.beforeNextEvent);
      } finally {
        exitPort.close();
      }
    } else {
      exitPort?.close();
      isolate?.kill(priority: Isolate.beforeNextEvent);
    }

    _mainReceivePort?.close();
    _mainReceivePort = null;
    if (!_syncController.isClosed) {
      await _syncController.close();
    }
  }
}
