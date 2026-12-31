import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// Opaque native handle representing `PsHandle` in `packetsteady-ffi`.
final class PsHandle extends Opaque {}

typedef PsCallbackNative = Void Function(Uint8 status, Pointer<Utf8> payload);
typedef PsCallbackPointer = Pointer<NativeFunction<PsCallbackNative>>;

typedef _PsInitNative = Pointer<PsHandle> Function(
  Pointer<Utf8> dbPath,
  Uint8 useExternalWifi,
  Pointer<Utf8> defaultGatewayOverride,
);
typedef PsInitDart = Pointer<PsHandle> Function(
  Pointer<Utf8> dbPath,
  int useExternalWifi,
  Pointer<Utf8> defaultGatewayOverride,
);

typedef _PsDestroyNative = Void Function(Pointer<PsHandle> handle);
typedef PsDestroyDart = void Function(Pointer<PsHandle> handle);

typedef _PsLastErrorNative = Pointer<Utf8> Function();
typedef PsLastErrorDart = Pointer<Utf8> Function();

typedef _PsFreeStringNative = Void Function(Pointer<Utf8> ptr);
typedef PsFreeStringDart = void Function(Pointer<Utf8> ptr);

typedef _PsSetWifiNative = Void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> wifiJson,
);
typedef PsSetWifiDart = void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> wifiJson,
);

typedef _PsSetGatewayNative = Void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> gateway,
);
typedef PsSetGatewayDart = void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> gateway,
);

typedef _PsInvokeAsyncNative = Void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> cmd,
  Pointer<Utf8> payloadJson,
  PsCallbackPointer callback,
);
typedef PsInvokeAsyncDart = void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> cmd,
  Pointer<Utf8> payloadJson,
  PsCallbackPointer callback,
);

typedef _PsSubscribeTestNative = Pointer<Utf8> Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> runId,
  Uint64 afterSeq,
  PsCallbackPointer callback,
);
typedef PsSubscribeTestDart = Pointer<Utf8> Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> runId,
  int afterSeq,
  PsCallbackPointer callback,
);

typedef _PsStreamBufferbloatNative = Pointer<Utf8> Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> target,
  PsCallbackPointer callback,
);
typedef PsStreamBufferbloatDart = Pointer<Utf8> Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> target,
  PsCallbackPointer callback,
);

typedef _PsUnsubscribeNative = Void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> subId,
);
typedef PsUnsubscribeDart = void Function(
  Pointer<PsHandle> handle,
  Pointer<Utf8> subId,
);

class PacketSteadyFfiBindings {
  PacketSteadyFfiBindings(DynamicLibrary lib)
      : psInit = lib.lookupFunction<_PsInitNative, PsInitDart>('ps_init'),
        psDestroy =
            lib.lookupFunction<_PsDestroyNative, PsDestroyDart>('ps_destroy'),
        psLastError = lib.lookupFunction<_PsLastErrorNative, PsLastErrorDart>(
            'ps_last_error'),
        psFreeString =
            lib.lookupFunction<_PsFreeStringNative, PsFreeStringDart>(
                'ps_free_string'),
        psSetWifiSnapshot =
            lib.lookupFunction<_PsSetWifiNative, PsSetWifiDart>(
                'ps_set_wifi_snapshot'),
        psSetDefaultGateway =
            lib.lookupFunction<_PsSetGatewayNative, PsSetGatewayDart>(
                'ps_set_default_gateway'),
        psInvokeAsync =
            lib.lookupFunction<_PsInvokeAsyncNative, PsInvokeAsyncDart>(
                'ps_invoke_async'),
        psSubscribeTest =
            lib.lookupFunction<_PsSubscribeTestNative, PsSubscribeTestDart>(
                'ps_subscribe_test'),
        psStreamBufferbloat = lib.lookupFunction<_PsStreamBufferbloatNative,
            PsStreamBufferbloatDart>('ps_stream_bufferbloat'),
        psUnsubscribe =
            lib.lookupFunction<_PsUnsubscribeNative, PsUnsubscribeDart>(
                'ps_unsubscribe');

  final PsInitDart psInit;
  final PsDestroyDart psDestroy;
  final PsLastErrorDart psLastError;
  final PsFreeStringDart psFreeString;
  final PsSetWifiDart psSetWifiSnapshot;
  final PsSetGatewayDart psSetDefaultGateway;
  final PsInvokeAsyncDart psInvokeAsync;
  final PsSubscribeTestDart psSubscribeTest;
  final PsStreamBufferbloatDart psStreamBufferbloat;
  final PsUnsubscribeDart psUnsubscribe;

  /// Locates and loads `packetsteady_ffi` across Linux, Android, Windows, macOS, and iOS.
  static PacketSteadyFfiBindings load() {
    if (Platform.isIOS) {
      return PacketSteadyFfiBindings(DynamicLibrary.process());
    }

    if (Platform.isAndroid) {
      return PacketSteadyFfiBindings(
        DynamicLibrary.open('libpacketsteady_ffi.so'),
      );
    }

    final exeDir = p.dirname(Platform.resolvedExecutable);
    final cwd = Directory.current.path;

    final candidates = <String>[
      if (Platform.isLinux) ...[
        p.join(exeDir, 'lib', 'libpacketsteady_ffi.so'),
        p.join(exeDir, 'libpacketsteady_ffi.so'),
        p.normalize(
            p.join(cwd, '..', 'backend-rust', 'target', 'release', 'libpacketsteady_ffi.so')),
        p.normalize(
            p.join(cwd, '..', 'backend-rust', 'target', 'debug', 'libpacketsteady_ffi.so')),
        p.normalize(
            p.join(cwd, 'backend-rust', 'target', 'release', 'libpacketsteady_ffi.so')),
        'libpacketsteady_ffi.so',
      ],
      if (Platform.isMacOS) ...[
        p.join(exeDir, '..', 'Frameworks', 'libpacketsteady_ffi.dylib'),
        p.normalize(p.join(
            cwd, '..', 'backend-rust', 'target', 'release', 'libpacketsteady_ffi.dylib')),
        'libpacketsteady_ffi.dylib',
      ],
      if (Platform.isWindows) ...[
        p.join(exeDir, 'packetsteady_ffi.dll'),
        p.normalize(
            p.join(cwd, '..', 'backend-rust', 'target', 'release', 'packetsteady_ffi.dll')),
        'packetsteady_ffi.dll',
      ],
    ];

    Object? lastErr;
    for (final candidate in candidates) {
      try {
        // Check filesystem paths first to avoid noisy dlopen errors when probing dev paths.
        if (candidate.contains(Platform.pathSeparator) &&
            !File(candidate).existsSync()) {
          continue;
        }
        return PacketSteadyFfiBindings(DynamicLibrary.open(candidate));
      } catch (e) {
        lastErr = e;
      }
    }

    throw StateError(
      'Could not load native packetsteady_ffi library. '
      'Build it via `cargo build --release -p packetsteady-ffi` (or run scripts/build_linux_ffi.sh / scripts/build_android_ffi.sh). '
      'Last error: $lastErr',
    );
  }
}
