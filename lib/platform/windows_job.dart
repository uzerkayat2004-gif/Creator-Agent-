import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows x64 job attached to the specific process we launched, never the
/// Flutter host, the desktop shell or a preexisting provider process.
class WindowsJob {
  int _handle = 0;
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _create = _kernel
      .lookupFunction<
        IntPtr Function(Pointer<Void>, Pointer<Utf16>),
        int Function(Pointer<Void>, Pointer<Utf16>)
      >('CreateJobObjectW');
  static final _set = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32),
        int Function(int, int, Pointer<Uint8>, int)
      >('SetInformationJobObject');
  static final _open = _kernel
      .lookupFunction<
        IntPtr Function(Uint32, Int32, Uint32),
        int Function(int, int, int)
      >('OpenProcess');
  static final _assign = _kernel
      .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
        'AssignProcessToJobObject',
      );
  static final _close = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  bool attach(Process process) {
    if (!Platform.isWindows || sizeOf<IntPtr>() != 8) return false;
    if (_handle != 0) throw StateError('Job already in use');
    final job = _create(nullptr, nullptr);
    if (job == 0) return false;
    final child = _open(0x101, 0, process.pid); // SET_QUOTA | TERMINATE
    // JOBOBJECT_EXTENDED_LIMIT_INFORMATION, x64. Only LimitFlags is set.
    final limits = calloc<Uint8>(144);
    try {
      limits.cast<Uint32>()[4] = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
      if (child == 0 ||
          _set(job, 9, limits, 144) == 0 ||
          _assign(job, child) == 0) {
        return false;
      }
      _handle = job;
      return true;
    } finally {
      if (child != 0) _close(child);
      if (_handle == 0) _close(job);
      calloc.free(limits);
    }
  }

  void close() {
    if (_handle != 0) _close(_handle);
    _handle = 0;
  }
}
