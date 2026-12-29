import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../wasm/host_control_flow.dart';
import '../../../wasm/instance.dart' as wasm;
import '../../../wasm/memory.dart' as wasm;
import '../../../wasm/module.dart' as wasm;
import '../../wasi.dart' as wasi_iface;
import 'constants.dart' as wasi_common;
import 'fd_syscalls.dart' as wasi_fd;
import 'socket_syscalls.dart' as wasi_socket;
import 'vfs.dart' as wasi_vfs;
import '../socket.dart';

import '../native/platform.dart'
    if (dart.library.js_interop) '../js/platform.dart'
    as platform;
import 'host.dart';

final class WASI implements wasi_iface.WASI {
  WASI({
    List<String> args = const [],
    Map<String, String> env = const {},
    Map<String, String> preopens = const {},
    Map<String, Uint8List> files = const {},
    bool returnOnExit = true,
    int stdin = 0,
    List<int> stdinData = const <int>[],
    int stdout = 1,
    int stderr = 2,
    Map<int, WASIPreview1Socket> sockets = const <int, WASIPreview1Socket>{},
    wasi_iface.WASIOutputSink? stdoutSink,
    wasi_iface.WASIOutputSink? stderrSink,
    wasi_iface.WASIProcRaiseHandler? procRaiseHandler,
    int? maxDescriptors,
    bool canMutatePreopens = true,
  }) : _returnOnExit = returnOnExit,
       _procRaiseHandler = procRaiseHandler,
       _stdoutSink = stdoutSink,
       _stderrSink = stderrSink,
       _argsData = [for (final arg in args) wasi_vfs.nulTerminated(arg)],
       _envData = [
         for (final entry in env.entries)
           wasi_vfs.nulTerminated('${entry.key}=${entry.value}'),
       ],
       _vfs = wasi_vfs.Preview1VirtualFileSystem(
         preopens: preopens,
         files: files,
         stdinFd: stdin,
         stdoutFd: stdout,
         stderrFd: stderr,
         sockets: sockets,
         maxDescriptors: maxDescriptors,
         canMutatePreopens: canMutatePreopens,
       ),
       _stdinInput = wasi_vfs.Preview1VirtualOpenFile.fromBytes(
         Uint8List.fromList(stdinData),
       ) {
    _host = platform.Host(_vfs, preopens);
  }

  late final platform.Host _host;
  final bool _returnOnExit;
  final wasi_iface.WASIProcRaiseHandler? _procRaiseHandler;
  final wasi_iface.WASIOutputSink? _stdoutSink;
  final wasi_iface.WASIOutputSink? _stderrSink;
  final List<Uint8List> _argsData;
  final List<Uint8List> _envData;
  final wasi_vfs.Preview1VirtualFileSystem _vfs;
  final wasi_vfs.Preview1OpenFile _stdinInput;
  final Stopwatch _monotonicClock = Stopwatch()..start();
  ByteBuffer? _cachedMemoryBuffer;
  _MemoryView? _cachedMemoryView;
  wasm.Memory? _boundMemory;
  late final wasm.FunctionImportExportValue _nosysImport = wasm
      .ImportExportKind.function((List<Object?> _) => wasi_common.errnoNosys);

  @override
  wasm.Imports get imports {
    final preview1 = <String, wasm.ImportValue>{
      for (final name in wasi_common.preview1NosysImports) name: _nosysImport,
      'proc_exit': _procExitImport,
      'proc_raise': _procRaiseImport,
      'args_sizes_get': _argsSizesGetImport,
      'args_get': _argsGetImport,
      'environ_sizes_get': _environSizesGetImport,
      'environ_get': _environGetImport,
      'random_get': _randomGetImport,
      'sock_accept': _sockAcceptImport,
      'sock_recv': _sockRecvImport,
      'sock_send': _sockSendImport,
      'sock_shutdown': _sockShutdownImport,
      'clock_res_get': _clockResGetImport,
      'fd_read': _fdReadImport,
      'fd_write': _fdWriteImport,
      'fd_advise': _fdAdviseImport,
      'fd_datasync': _fdDatasyncImport,
      'fd_pread': _fdPreadImport,
      'fd_pwrite': _fdPwriteImport,
      'fd_readdir': _fdReaddirImport,
      'fd_renumber': _fdRenumberImport,
      'fd_sync': _fdSyncImport,
      'fd_allocate': _fdAllocateImport,
      'fd_fdstat_get': _fdFdstatGetImport,
      'fd_fdstat_set_flags': _fdFdstatSetFlagsImport,
      'fd_fdstat_set_rights': _fdFdstatSetRightsImport,
      'fd_filestat_get': _fdFilestatGetImport,
      'fd_filestat_set_size': _fdFilestatSetSizeImport,
      'fd_filestat_set_times': _fdFilestatSetTimesImport,
      'fd_close': _fdCloseImport,
      'fd_seek': _fdSeekImport,
      'fd_tell': _fdTellImport,
      'clock_time_get': _clockTimeGetImport,
      'sched_yield': _schedYieldImport,
      'fd_prestat_get': _fdPrestatGetImport,
      'fd_prestat_dir_name': _fdPrestatDirNameImport,
      'path_create_directory': _pathCreateDirectoryImport,
      'path_filestat_get': _pathFilestatGetImport,
      'path_filestat_set_times': _pathFilestatSetTimesImport,
      'path_link': _pathLinkImport,
      'path_open': _pathOpenImport,
      'path_readlink': _pathReadlinkImport,
      'path_remove_directory': _pathRemoveDirectoryImport,
      'path_rename': _pathRenameImport,
      'path_symlink': _pathSymlinkImport,
      'path_unlink_file': _pathUnlinkFileImport,
      'poll_oneoff': _pollOneoffImport,
    };
    return {'wasi_snapshot_preview1': preview1};
  }

  wasm.FunctionImportExportValue get _procExitImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        throw _WasiExit(args.isEmpty ? 0 : platform.asInt(args.first));
      });

  wasm.FunctionImportExportValue get _procRaiseImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.isEmpty) {
          return wasi_common.errnoInval;
        }
        final signal = wasi_iface.WASIProcessSignal.fromPreview1Code(
          platform.asInt(args.first),
        );
        if (signal == null || signal == wasi_iface.WASIProcessSignal.none) {
          return wasi_common.errnoInval;
        }

        final handler = _procRaiseHandler;
        if (handler != null) {
          handler(signal);
          return wasi_common.errnoSuccess;
        }
        return platform.raiseProcessSignal(signal);
      });

  wasm.FunctionImportExportValue get _fdWriteImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 4) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final iovs = platform.asInt(args[1]);
        final iovsLen = platform.asInt(args[2]);
        final nwrittenPtr = platform.asInt(args[3]);

        final opened = _vfs.openFileForFd(fd);
        final socket = _vfs.socketForFd(fd);
        final stdioKind = _vfs.stdioKindForFd(fd);
        final isOutput =
            stdioKind == wasi_vfs.Preview1StdioDescriptorKind.stdout ||
            stdioKind == wasi_vfs.Preview1StdioDescriptorKind.stderr;
        if (!isOutput) {
          if (_vfs.descriptorKindForFd(fd) == null) {
            return wasi_common.errnoBadf;
          }
          final right = _vfs.checkDescriptorRight(fd, wasi_common.rightFdWrite);
          if (right != wasi_common.errnoSuccess) {
            return right;
          }
          if (opened == null && socket == null) {
            return wasi_common.errnoBadf;
          }
          if (socket != null) {
            final view = _memoryView();
            if (view == null) {
              return wasi_common.errnoInval;
            }
            return wasi_vfs.writeSocketFromIov(
              socket: socket,
              bytes: view.bytes,
              data: view.data,
              iovs: iovs,
              iovsLen: iovsLen,
              nwrittenPtr: nwrittenPtr,
            );
          }
          return _writeOpenFileFromIov(
            opened: opened!,
            iovs: iovs,
            iovsLen: iovsLen,
            nwrittenPtr: nwrittenPtr,
          );
        }
        final right = _vfs.checkDescriptorRight(fd, wasi_common.rightFdWrite);
        if (right != wasi_common.errnoSuccess) {
          return right;
        }

        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        final data = view.data;
        if (iovs < 0 ||
            iovsLen < 0 ||
            !_isU32InBounds(nwrittenPtr, bytes.length)) {
          return wasi_common.errnoInval;
        }
        int totalBytes = 0;
        final output = BytesBuilder();

        for (var index = 0; index < iovsLen; index++) {
          final entry = iovs + index * wasi_common.iovecEntrySize;
          if (entry + wasi_common.iovecEntrySize > bytes.length) {
            return wasi_common.errnoInval;
          }

          final buf = data.getUint32(entry, Endian.little);
          final len = data.getUint32(entry + 4, Endian.little);
          if (len > 0) {
            if (buf + len > bytes.length) {
              return wasi_common.errnoInval;
            }
            output.add(Uint8List.sublistView(bytes, buf, buf + len));
          }

          totalBytes += len;
        }

        if (totalBytes > 0) {
          _writeStdio(stdioKind!, output.takeBytes());
        }

        data.setUint32(nwrittenPtr, totalBytes, Endian.little);
        return wasi_common.errnoSuccess;
      });

  void _writeStdio(
    wasi_vfs.Preview1StdioDescriptorKind stdioKind,
    Uint8List output,
  ) {
    final sink = stdioKind == wasi_vfs.Preview1StdioDescriptorKind.stdout
        ? _stdoutSink
        : _stderrSink;
    if (sink != null) {
      sink(output);
      return;
    }
    platform.writeStdio(stdioKind, output);
  }

  wasm.FunctionImportExportValue
  get _argsSizesGetImport => wasm.ImportExportKind.function((
    List<Object?> args,
  ) {
    if (args.length < 2) {
      return wasi_common.errnoInval;
    }
    final argcPtr = platform.asInt(args[0]);
    final argvBufSizePtr = platform.asInt(args[1]);

    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }

    final bytes = view.bytes;
    final data = view.data;
    if (!_isU32InBounds(argcPtr, bytes.length) ||
        !_isU32InBounds(argvBufSizePtr, bytes.length)) {
      return wasi_common.errnoInval;
    }

    data.setUint32(argcPtr, _argsData.length, Endian.little);
    data.setUint32(
      argvBufSizePtr,
      _argsData.fold<int>(0, (sum, arg) => sum + arg.length),
      Endian.little,
    );
    if (platform.traceSyscalls) {
      platform.trace(
        '[wasi:args_sizes_get] argc=${_argsData.length} argvBufSize=${_argsData.fold<int>(0, (sum, arg) => sum + arg.length)}',
      );
    }
    return wasi_common.errnoSuccess;
  });

  wasm.FunctionImportExportValue get _argsGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final argvPtr = platform.asInt(args[0]);
        final argvBufPtr = platform.asInt(args[1]);
        final result = _writeStringVector(
          strings: _argsData,
          ptrTable: argvPtr,
          ptrBuffer: argvBufPtr,
        );
        if (platform.traceSyscalls && result == wasi_common.errnoSuccess) {
          final view = _memoryView();
          if (view != null) {
            final guestArgs = <String>[];
            for (var i = 0; i < _argsData.length; i++) {
              final ptrEntry = argvPtr + i * 4;
              if (!_isU32InBounds(ptrEntry, view.bytes.length)) {
                continue;
              }
              final ptr = view.data.getUint32(ptrEntry, Endian.little);
              guestArgs.add(_readCString(view.bytes, ptr));
            }
            platform.trace(
              '[wasi:args_get:guest] args=${guestArgs.join(' | ')}',
            );
          }
        }
        return result;
      });

  wasm.FunctionImportExportValue
  get _environSizesGetImport => wasm.ImportExportKind.function((
    List<Object?> args,
  ) {
    if (args.length < 2) {
      return wasi_common.errnoInval;
    }
    final environCountPtr = platform.asInt(args[0]);
    final environBufSizePtr = platform.asInt(args[1]);

    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }

    final bytes = view.bytes;
    final data = view.data;
    if (!_isU32InBounds(environCountPtr, bytes.length) ||
        !_isU32InBounds(environBufSizePtr, bytes.length)) {
      return wasi_common.errnoInval;
    }

    data.setUint32(environCountPtr, _envData.length, Endian.little);
    data.setUint32(
      environBufSizePtr,
      _envData.fold<int>(0, (sum, env) => sum + env.length),
      Endian.little,
    );
    if (platform.traceSyscalls) {
      platform.trace(
        '[wasi:environ_sizes_get] count=${_envData.length} environBufSize=${_envData.fold<int>(0, (sum, env) => sum + env.length)}',
      );
    }
    return wasi_common.errnoSuccess;
  });

  wasm.FunctionImportExportValue get _environGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final environPtr = platform.asInt(args[0]);
        final environBufPtr = platform.asInt(args[1]);
        return _writeStringVector(
          strings: _envData,
          ptrTable: environPtr,
          ptrBuffer: environBufPtr,
        );
      });

  wasm.FunctionImportExportValue get _randomGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final bufPtr = platform.asInt(args[0]);
        final len = platform.asInt(args[1]);

        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        if (bufPtr < 0 || len < 0 || bufPtr + len > view.bytes.length) {
          return wasi_common.errnoInval;
        }

        _host.fillSecureRandom(view.bytes, start: bufPtr, length: len);
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _sockAcceptImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final view = _memoryView();
        return wasi_socket.preview1SockAccept(
          vfs: _vfs,
          fd: platform.asInt(args[0]),
          flags: platform.asInt(args[1]),
          acceptedFdPtr: platform.asInt(args[2]),
          bytes: view?.bytes,
          data: view?.data,
        );
      });

  wasm.FunctionImportExportValue get _sockRecvImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 6) {
          return wasi_common.errnoInval;
        }
        final view = _memoryView();
        return wasi_socket.preview1SockRecv(
          vfs: _vfs,
          fd: platform.asInt(args[0]),
          iovs: platform.asInt(args[1]),
          iovsLen: platform.asInt(args[2]),
          flags: platform.asInt(args[3]),
          nreadPtr: platform.asInt(args[4]),
          roFlagsPtr: platform.asInt(args[5]),
          bytes: view?.bytes,
          data: view?.data,
        );
      });

  wasm.FunctionImportExportValue get _sockSendImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 5) {
          return wasi_common.errnoInval;
        }
        final view = _memoryView();
        return wasi_socket.preview1SockSend(
          vfs: _vfs,
          fd: platform.asInt(args[0]),
          iovs: platform.asInt(args[1]),
          iovsLen: platform.asInt(args[2]),
          flags: platform.asInt(args[3]),
          nwrittenPtr: platform.asInt(args[4]),
          bytes: view?.bytes,
          data: view?.data,
        );
      });

  wasm.FunctionImportExportValue get _sockShutdownImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        return wasi_socket.preview1SockShutdown(
          vfs: _vfs,
          fd: platform.asInt(args[0]),
          how: platform.asInt(args[1]),
        );
      });

  wasm.FunctionImportExportValue get _fdReadImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 4) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final iovs = platform.asInt(args[1]);
        final iovsLen = platform.asInt(args[2]);
        final nreadPtr = platform.asInt(args[3]);
        final opened = _vfs.openFileForFd(fd);
        final socket = _vfs.socketForFd(fd);
        final input =
            _vfs.stdioKindForFd(fd) ==
                wasi_vfs.Preview1StdioDescriptorKind.stdin
            ? _stdinInput
            : opened;
        final isDirectory = _vfs.isOpenDirectoryFd(fd);
        if (_vfs.descriptorKindForFd(fd) == null) {
          return wasi_common.errnoBadf;
        }
        if (isDirectory) {
          return wasi_common.errnoBadf;
        }
        final right = _vfs.checkDescriptorRight(fd, wasi_common.rightFdRead);
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        if (input == null && socket == null) {
          return wasi_common.errnoBadf;
        }
        if (socket != null) {
          final view = _memoryView();
          if (view == null) {
            return wasi_common.errnoInval;
          }
          return wasi_vfs.readSocketIntoIov(
            socket: socket,
            bytes: view.bytes,
            data: view.data,
            iovs: iovs,
            iovsLen: iovsLen,
            flags: 0,
            nreadPtr: nreadPtr,
            roFlagsPtr: null,
          );
        }

        return _readOpenFileIntoIov(
          opened: input!,
          iovs: iovs,
          iovsLen: iovsLen,
          nreadPtr: nreadPtr,
        );
      });

  wasm.FunctionImportExportValue get _fdAdviseImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 4) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final offset = platform.asInt64(args[1]);
        final len = platform.asInt64(args[2]);
        final advice = platform.asInt(args[3]);
        final right = _vfs.checkDescriptorRight(fd, wasi_common.rightFdAdvise);
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        if (offset < 0 || len < 0 || advice < 0 || advice > 5) {
          return wasi_common.errnoInval;
        }
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _fdDatasyncImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.isEmpty) {
          return wasi_common.errnoInval;
        }
        return wasi_fd.preview1FdDatasync(
          vfs: _vfs,
          fd: platform.asInt(args[0]),
        );
      });

  wasm.FunctionImportExportValue get _fdPreadImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 5) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final iovs = platform.asInt(args[1]);
        final iovsLen = platform.asInt(args[2]);
        final offset = platform.asInt64(args[3]);
        final nreadPtr = platform.asInt(args[4]);
        final view = _memoryView();

        return wasi_fd.preview1FdPread(
          vfs: _vfs,
          fd: fd,
          bytes: view?.bytes,
          data: view?.data,
          iovs: iovs,
          iovsLen: iovsLen,
          offset: offset,
          nreadPtr: nreadPtr,
        );
      });

  wasm.FunctionImportExportValue get _fdPwriteImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 5) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final iovs = platform.asInt(args[1]);
        final iovsLen = platform.asInt(args[2]);
        final offset = platform.asInt64(args[3]);
        final nwrittenPtr = platform.asInt(args[4]);
        final view = _memoryView();

        return wasi_fd.preview1FdPwrite(
          vfs: _vfs,
          fd: fd,
          bytes: view?.bytes,
          data: view?.data,
          iovs: iovs,
          iovsLen: iovsLen,
          offset: offset,
          nwrittenPtr: nwrittenPtr,
        );
      });

  wasm.FunctionImportExportValue get _fdReaddirImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 5) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final bufferPtr = platform.asInt(args[1]);
        final bufferLength = platform.asInt(args[2]);
        final cookie = platform.asInt64(args[3]);
        final bufferUsedPtr = platform.asInt(args[4]);
        final directoryPath = _vfs.directoryPathForFd(fd);
        if (directoryPath == null) {
          return wasi_common.errnoBadf;
        }
        final right = _vfs.checkDescriptorRight(fd, wasi_common.rightFdReaddir);
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        if (cookie < 0) {
          return wasi_common.errnoInval;
        }

        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        final data = view.data;
        if (bufferPtr < 0 ||
            bufferLength < 0 ||
            bufferPtr + bufferLength > bytes.length ||
            bufferUsedPtr < 0 ||
            bufferUsedPtr + 4 > bytes.length) {
          return wasi_common.errnoInval;
        }

        final entriesResult = _directoryEntriesForFd(fd, directoryPath);
        if (entriesResult.errno != wasi_common.errnoSuccess) {
          return entriesResult.errno;
        }
        final entries = entriesResult.entries;
        if (entries == null) {
          return wasi_common.errnoBadf;
        }

        final written = wasi_vfs.writeDirectoryEntries(
          entries: entries,
          bytes: bytes,
          data: data,
          bufferPtr: bufferPtr,
          bufferLength: bufferLength,
          cookie: cookie,
        );
        data.setUint32(bufferUsedPtr, written, Endian.little);
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _fdSyncImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.isEmpty) {
          return wasi_common.errnoInval;
        }
        return wasi_fd.preview1FdSync(vfs: _vfs, fd: platform.asInt(args[0]));
      });

  wasm.FunctionImportExportValue get _fdAllocateImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final offset = platform.asInt64(args[1]);
        final len = platform.asInt64(args[2]);
        return wasi_fd.preview1FdAllocate(
          vfs: _vfs,
          fd: fd,
          offset: offset,
          length: len,
        );
      });

  wasm.FunctionImportExportValue
  get _fdFdstatGetImport => wasm.ImportExportKind.function((
    List<Object?> args,
  ) {
    if (args.length < 2) {
      return wasi_common.errnoInval;
    }
    final fd = platform.asInt(args[0]);
    final fdstatPtr = platform.asInt(args[1]);
    final descriptorKind = _vfs.descriptorKindForFd(fd);
    final isStdio =
        descriptorKind == wasi_vfs.Preview1DescriptorKind.stdin ||
        descriptorKind == wasi_vfs.Preview1DescriptorKind.stdout ||
        descriptorKind == wasi_vfs.Preview1DescriptorKind.stderr;
    final isDir = _vfs.isDirectoryFd(fd);
    final isFile = _vfs.openFileForFd(fd) != null;
    final socket = _vfs.socketForFd(fd);
    final isSocket = socket != null;
    if (platform.traceSyscalls) {
      platform.trace(
        '[wasi:fd_fdstat_get] fd=$fd isStdio=$isStdio isDir=$isDir isFile=$isFile isSocket=$isSocket',
      );
    }
    if (!isStdio && !isDir && !isFile && !isSocket) {
      return wasi_common.errnoBadf;
    }

    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }
    final bytes = view.bytes;
    final data = view.data;
    if (fdstatPtr < 0 || fdstatPtr + wasi_common.fdstatSize > bytes.length) {
      return wasi_common.errnoInval;
    }

    bytes.fillRange(fdstatPtr, fdstatPtr + wasi_common.fdstatSize, 0);
    bytes[fdstatPtr] = isFile
        ? wasi_common.filetypeRegularFile
        : isSocket
        ? socket.fileType
        : isDir
        ? wasi_common.filetypeDirectory
        : wasi_common.filetypeCharacterDevice;
    data.setUint16(
      fdstatPtr + 2,
      _vfs.descriptorFlagsForFd(fd) ?? 0,
      Endian.little,
    );
    final rights = _vfs.descriptorRightsForFd(fd);
    if (rights == null) {
      return wasi_common.errnoBadf;
    }
    final rightsBase = rights.base;
    final rightsInheriting = rights.inheriting;
    platform.setUint64(data, fdstatPtr + 8, rightsBase);
    platform.setUint64(data, fdstatPtr + 16, rightsInheriting);
    return wasi_common.errnoSuccess;
  });

  wasm.FunctionImportExportValue get _fdFdstatSetFlagsImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        return wasi_fd.preview1FdFdstatSetFlags(
          vfs: _vfs,
          fd: platform.asInt(args[0]),
          flags: platform.asInt(args[1]),
        );
      });

  wasm.FunctionImportExportValue get _fdFdstatSetRightsImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        return _errnoFromFdRightsResult(
          _vfs.setDescriptorRights(
            fd: platform.asInt(args[0]),
            rightsBase: platform.asInt64(args[1]),
            rightsInheriting: platform.asInt64(args[2]),
          ),
        );
      });

  wasm.FunctionImportExportValue get _fdFilestatGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final bufPtr = platform.asInt(args[1]);

        final opened = _vfs.openFileForFd(fd);
        if (opened is platform.HostOpenFile) {
          opened.refreshMetadata();
        }
        final view = _memoryView();
        return wasi_fd.preview1FdFilestatGet(
          vfs: _vfs,
          fd: fd,
          bytes: view?.bytes,
          data: view?.data,
          filestatPtr: bufPtr,
        );
      });

  wasm.FunctionImportExportValue get _fdFilestatSetSizeImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final size = platform.asInt64(args[1]);
        return wasi_fd.preview1FdFilestatSetSize(vfs: _vfs, fd: fd, size: size);
      });

  wasm.FunctionImportExportValue get _fdFilestatSetTimesImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 4) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final metadata = _vfs.metadataForFd(fd);
        if (metadata == null) {
          return wasi_common.errnoBadf;
        }
        final right = _vfs.checkDescriptorRight(
          fd,
          wasi_common.rightFdFilestatSetTimes,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        final opened = _vfs.openFileForFd(fd);
        if (opened is platform.HostOpenFile) {
          return _host.applyFileFilestatTimes(
            opened,
            accessTimeNanos: platform.asInt64(args[1]),
            modificationTimeNanos: platform.asInt64(args[2]),
            flags: platform.asInt(args[3]),
          );
        }
        return _applyFilestatTimes(
          metadata: metadata,
          accessTimeNanos: platform.asInt64(args[1]),
          modificationTimeNanos: platform.asInt64(args[2]),
          flags: platform.asInt(args[3]),
        );
      });

  wasm.FunctionImportExportValue get _fdCloseImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.isEmpty) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args.first);
        if (_vfs.close(fd)) {
          return wasi_common.errnoSuccess;
        }
        return wasi_common.errnoBadf;
      });

  wasm.FunctionImportExportValue get _fdRenumberImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        return switch (_vfs.renumberDescriptor(
          fromFd: platform.asInt(args[0]),
          toFd: platform.asInt(args[1]),
        )) {
          wasi_vfs.Preview1FdRenumberResult.success => wasi_common.errnoSuccess,
          wasi_vfs.Preview1FdRenumberResult.invalid => wasi_common.errnoInval,
          wasi_vfs.Preview1FdRenumberResult.badf => wasi_common.errnoBadf,
        };
      });

  wasm.FunctionImportExportValue get _fdSeekImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 4) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final offset = platform.asInt64(args[1]);
        final whence = platform.asInt(args[2]);
        final newOffsetPtr = platform.asInt(args[3]);

        final view = _memoryView();
        return wasi_fd.preview1FdSeek(
          vfs: _vfs,
          fd: fd,
          offset: offset,
          whence: whence,
          bytes: view?.bytes,
          data: view?.data,
          newOffsetPtr: newOffsetPtr,
        );
      });

  wasm.FunctionImportExportValue get _fdTellImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final offsetPtr = platform.asInt(args[1]);

        final view = _memoryView();
        return wasi_fd.preview1FdTell(
          vfs: _vfs,
          fd: fd,
          bytes: view?.bytes,
          data: view?.data,
          offsetPtr: offsetPtr,
        );
      });

  wasm.FunctionImportExportValue get _clockTimeGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final clockId = platform.asInt(args[0]);
        final timePtr = platform.asInt(args[2]);
        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        if (timePtr < 0 || timePtr + 8 > view.bytes.length) {
          return wasi_common.errnoInval;
        }

        if (clockId == wasi_common.clockProcessCpuTimeId ||
            clockId == wasi_common.clockThreadCpuTimeId) {
          final cpuNanos = platform.cpuClockNanos(clockId);
          if (cpuNanos == null) return wasi_common.errnoInval;
          platform.writeCpuNanos(view.data, timePtr, cpuNanos);
        } else {
          if (clockId != wasi_common.clockRealtime &&
              clockId != wasi_common.clockMonotonic) {
            return wasi_common.errnoInval;
          }
          platform.setUint64(view.data, timePtr, _clockNowNanos(clockId));
        }
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _clockResGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final clockId = platform.asInt(args[0]);
        final resolutionPtr = platform.asInt(args[1]);
        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        if (resolutionPtr < 0 || resolutionPtr + 8 > view.bytes.length) {
          return wasi_common.errnoInval;
        }

        final resolutionNanos = _clockResolutionNanos(clockId);
        if (resolutionNanos == null) return wasi_common.errnoInval;
        platform.setUint64(view.data, resolutionPtr, resolutionNanos);
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _schedYieldImport =>
      wasm.ImportExportKind.function(
        (List<Object?> _) => wasi_common.errnoSuccess,
      );

  wasm.FunctionImportExportValue get _fdPrestatGetImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 2) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final prestatPtr = platform.asInt(args[1]);
        if (platform.traceSyscalls) {
          platform.trace('[wasi:fd_prestat_get] fd=$fd');
        }
        final path = _vfs.preopenPathBytesForFd(fd);
        if (path == null) {
          return wasi_common.errnoBadf;
        }

        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        final data = view.data;
        if (prestatPtr < 0 ||
            prestatPtr + wasi_common.prestatSize > bytes.length) {
          return wasi_common.errnoInval;
        }

        bytes.fillRange(prestatPtr, prestatPtr + wasi_common.prestatSize, 0);
        bytes[prestatPtr] = wasi_common.preopenTypeDir;
        data.setUint32(prestatPtr + 4, path.length, Endian.little);
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _fdPrestatDirNameImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final fd = platform.asInt(args[0]);
        final pathPtr = platform.asInt(args[1]);
        final pathLen = platform.asInt(args[2]);
        if (platform.traceSyscalls) {
          platform.trace('[wasi:fd_prestat_dir_name] fd=$fd pathLen=$pathLen');
        }
        final path = _vfs.preopenPathBytesForFd(fd);
        if (path == null) {
          return wasi_common.errnoBadf;
        }

        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        if (pathPtr < 0 ||
            pathLen < path.length ||
            pathPtr + pathLen > bytes.length) {
          return wasi_common.errnoInval;
        }

        bytes.setRange(pathPtr, pathPtr + path.length, path);
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _pathCreateDirectoryImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final resolved = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[1]),
          pathLen: platform.asInt(args[2]),
        );
        if (resolved.errno != wasi_common.errnoSuccess) {
          return resolved.errno;
        }
        final right = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathCreateDirectory,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        final hostPath = _host.pathForGuestPath(resolved.path!);
        if (hostPath != null) {
          return _errnoFromPathMutationResult(_host.createDirectory(hostPath));
        }
        return _errnoFromPathMutationResult(
          _vfs.createDirectory(resolved.path!),
        );
      });

  wasm.FunctionImportExportValue
  get _pathOpenImport => wasm.ImportExportKind.function((List<Object?> args) {
    if (args.length < 9) {
      return wasi_common.errnoInval;
    }
    final dirFd = platform.asInt(args[0]);
    final lookupFlags = platform.asInt(args[1]);
    final pathPtr = platform.asInt(args[2]);
    final pathLen = platform.asInt(args[3]);
    final oflags = platform.asInt(args[4]);
    final openedFdPtr = platform.asInt(args[8]);
    if ((lookupFlags & ~_lookupflagKnownMask) != 0 ||
        (oflags & ~wasi_common.oflagKnownMask) != 0) {
      return wasi_common.errnoInval;
    }
    final directoryFd = _checkDirectoryFd(dirFd);
    if (directoryFd != wasi_common.errnoSuccess) {
      return directoryFd;
    }
    final right = _vfs.checkDescriptorRight(dirFd, wasi_common.rightPathOpen);
    if (right != wasi_common.errnoSuccess) {
      return right;
    }
    if (_vfs.isDetachedOpenDirectoryFd(dirFd)) {
      return wasi_common.errnoNoent;
    }
    final baseDirectory = _vfs.directoryPathForFd(dirFd)!;

    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }
    final bytes = view.bytes;
    final data = view.data;
    if (pathPtr < 0 ||
        pathLen < 0 ||
        pathPtr + pathLen > bytes.length ||
        openedFdPtr < 0 ||
        openedFdPtr + 4 > bytes.length) {
      return wasi_common.errnoInval;
    }

    final guestPath = wasi_vfs.resolveGuestPathInfo(
      bytes: bytes,
      preopenPath: baseDirectory,
      pathPtr: pathPtr,
      pathLen: pathLen,
    );
    if (platform.traceSyscalls) {
      platform.trace(
        '[wasi:path_open] dirFd=$dirFd preopen=$baseDirectory path=$guestPath len=$pathLen',
      );
    }
    if (guestPath == null) {
      return wasi_common.errnoInval;
    }
    final pathErrno = wasi_vfs.errnoForResolvedGuestPathInfo(guestPath);
    if (pathErrno != null) {
      return pathErrno;
    }
    final normalizedPath = wasi_vfs.normalizeGuestPath(guestPath.path);
    final openPath = (lookupFlags & wasi_common.lookupflagSymlinkFollow) == 0
        ? _vfs.resolveParentSymlinkPath(normalizedPath)
        : _vfs.resolveSymlinkPath(normalizedPath);
    if (openPath == null) {
      return wasi_common.errnoNoent;
    }
    if (platform.traceSyscalls) {
      final fileBytes = _vfs.lookupFile(openPath);
      platform.trace(
        '[wasi:path_open] guest=$normalizedPath open=$openPath found=${fileBytes != null}',
      );
    }
    final requestedRightsBase = platform.asInt64(args[5]);
    final requestedRightsInheriting = platform.asInt64(args[6]);
    final descriptorFlags = platform.asInt(args[7]);
    if ((descriptorFlags & ~wasi_common.fdflagKnownMask) != 0 ||
        requestedRightsBase < 0 ||
        requestedRightsInheriting < 0 ||
        (requestedRightsBase & ~wasi_common.rightsKnownMask) != 0 ||
        (requestedRightsInheriting & ~wasi_common.rightsKnownMask) != 0) {
      return wasi_common.errnoInval;
    }
    final parentRights = _vfs.descriptorRightsForFd(dirFd);
    if (parentRights == null) {
      return wasi_common.errnoBadf;
    }
    if ((oflags & wasi_common.oflagCreat) != 0) {
      final createRight = _vfs.checkDescriptorRight(
        dirFd,
        wasi_common.rightPathCreateFile,
      );
      if (createRight != wasi_common.errnoSuccess) {
        return createRight;
      }
    }
    if ((oflags & wasi_common.oflagTrunc) != 0) {
      final truncateRight = _vfs.checkDescriptorRight(
        dirFd,
        wasi_common.rightPathFilestatSetSize,
      );
      if (truncateRight != wasi_common.errnoSuccess) {
        return truncateRight;
      }
    }
    if (requestedRightsBase != 0 &&
            (requestedRightsBase | parentRights.inheriting) !=
                parentRights.inheriting ||
        requestedRightsInheriting != 0 &&
            (requestedRightsInheriting | parentRights.inheriting) !=
                parentRights.inheriting) {
      return wasi_common.errnoNotcapable;
    }
    if (_vfs.descriptorsFull) return wasi_common.errnoMfile;
    final existing = _vfs.pathEntry(openPath, followSymlinks: false);
    final create = (oflags & wasi_common.oflagCreat) != 0;
    final hostPath = _host.pathForGuestPath(openPath);
    final useHost =
        hostPath != null &&
        (create
            ? existing == null
            : existing?.kind ==
                      wasi_vfs.Preview1VirtualPathEntryKind.directory &&
                  _host.isDirectory(hostPath));
    wasi_vfs.Preview1VirtualOpenResult openHost() => _host.openPreopenPath(
      openPath,
      rightsBase: requestedRightsBase,
      rightsInheriting: requestedRightsInheriting,
      descriptorFlags: descriptorFlags,
      oflags: oflags,
      hasTrailingSeparator: guestPath.hasTrailingSeparator,
      followSymlinks: (lookupFlags & wasi_common.lookupflagSymlinkFollow) != 0,
    );
    var opened = useHost
        ? openHost()
        : _vfs.openPath(
            openPath,
            rightsBase: requestedRightsBase,
            rightsInheriting: requestedRightsInheriting,
            descriptorFlags: descriptorFlags,
            oflags: oflags,
            hasTrailingSeparator: guestPath.hasTrailingSeparator,
          );
    if (!create &&
        !useHost &&
        hostPath != null &&
        opened.kind == wasi_vfs.Preview1VirtualOpenKind.missing) {
      opened = openHost();
    }
    switch (opened.kind) {
      case wasi_vfs.Preview1VirtualOpenKind.file:
      case wasi_vfs.Preview1VirtualOpenKind.directory:
        data.setUint32(openedFdPtr, opened.fd!, Endian.little);
        return wasi_common.errnoSuccess;
      case wasi_vfs.Preview1VirtualOpenKind.missing:
        return wasi_common.errnoNoent;
      case wasi_vfs.Preview1VirtualOpenKind.exists:
        return wasi_common.errnoExist;
      case wasi_vfs.Preview1VirtualOpenKind.isDirectory:
        return wasi_common.errnoIsdir;
      case wasi_vfs.Preview1VirtualOpenKind.notDirectory:
        return wasi_common.errnoNotdir;
      case wasi_vfs.Preview1VirtualOpenKind.symlinkLoop:
        return wasi_common.errnoLoop;
      case wasi_vfs.Preview1VirtualOpenKind.notCapable:
        return wasi_common.errnoNotcapable;
      case wasi_vfs.Preview1VirtualOpenKind.notSupported:
        return wasi_common.errnoNotsup;
    }
  });

  wasm.FunctionImportExportValue get _pathRemoveDirectoryImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final resolved = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[1]),
          pathLen: platform.asInt(args[2]),
        );
        if (resolved.errno != wasi_common.errnoSuccess) {
          return resolved.errno;
        }
        final right = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathRemoveDirectory,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        final hostPath = _host.pathForGuestPath(resolved.path!);
        if (hostPath != null) {
          final hostResult = _host.preopens.containsKey(resolved.path!)
              ? wasi_vfs.Preview1PathMutationResult.notEmpty
              : _host.removeDirectory(hostPath);
          if (hostResult == wasi_vfs.Preview1PathMutationResult.success) {
            _vfs.detachOpenDirectoryFdsForPath(resolved.path!);
          }
          if (hostResult != wasi_vfs.Preview1PathMutationResult.noEntry ||
              _vfs.pathEntry(resolved.path!, followSymlinks: false) == null) {
            return _errnoFromPathMutationResult(hostResult);
          }
        }
        return _errnoFromPathMutationResult(
          _vfs.removeDirectory(resolved.path!),
        );
      });

  wasm.FunctionImportExportValue get _pathRenameImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 6) {
          return wasi_common.errnoInval;
        }
        final oldPath = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[1]),
          pathLen: platform.asInt(args[2]),
        );
        if (oldPath.errno != wasi_common.errnoSuccess) {
          return oldPath.errno;
        }
        final newPath = _resolvePath(
          dirFd: platform.asInt(args[3]),
          pathPtr: platform.asInt(args[4]),
          pathLen: platform.asInt(args[5]),
        );
        if (newPath.errno != wasi_common.errnoSuccess) {
          return newPath.errno;
        }
        final oldRight = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathRenameSource,
        );
        if (oldRight != wasi_common.errnoSuccess) {
          return oldRight;
        }
        final newRight = _vfs.checkDescriptorRight(
          platform.asInt(args[3]),
          wasi_common.rightPathRenameTarget,
        );
        if (newRight != wasi_common.errnoSuccess) {
          return newRight;
        }

        final oldHostPath = _host.pathForGuestPath(oldPath.path!);
        final newHostPath = _host.pathForGuestPath(newPath.path!);
        if (oldHostPath != null && newHostPath != null) {
          final hostResult = _host.renamePath(
            oldGuestPath: oldPath.path!,
            newGuestPath: newPath.path!,
            oldHostPath: oldHostPath,
            newHostPath: newHostPath,
          );
          if (hostResult == wasi_vfs.Preview1PathMutationResult.success) {
            _vfs.renameOpenDirectoryFdsForHostRename(
              oldGuestPath: oldPath.path!,
              newGuestPath: newPath.path!,
              oldHostPath: oldHostPath,
              newHostPath: newHostPath,
            );
          }
          if (hostResult != wasi_vfs.Preview1PathMutationResult.noEntry ||
              _vfs.pathEntry(oldPath.path!, followSymlinks: false) == null) {
            return _errnoFromPathMutationResult(hostResult);
          }
        }
        return _errnoFromPathMutationResult(
          _vfs.renamePath(oldPath: oldPath.path!, newPath: newPath.path!),
        );
      });

  wasm.FunctionImportExportValue get _pathLinkImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 7) {
          return wasi_common.errnoInval;
        }
        final lookupFlags = platform.asInt(args[1]);
        if ((lookupFlags & ~_lookupflagKnownMask) != 0) {
          return wasi_common.errnoInval;
        }
        final oldPathFollowSymlinks =
            (lookupFlags & wasi_common.lookupflagSymlinkFollow) != 0;
        final oldPath = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[2]),
          pathLen: platform.asInt(args[3]),
        );
        if (oldPath.errno != wasi_common.errnoSuccess) {
          return oldPath.errno;
        }
        final oldRight = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathLinkSource,
        );
        if (oldRight != wasi_common.errnoSuccess) {
          return oldRight;
        }
        final newPath = _resolvePath(
          dirFd: platform.asInt(args[4]),
          pathPtr: platform.asInt(args[5]),
          pathLen: platform.asInt(args[6]),
        );
        if (newPath.errno != wasi_common.errnoSuccess) {
          return newPath.errno;
        }
        final newRight = _vfs.checkDescriptorRight(
          platform.asInt(args[4]),
          wasi_common.rightPathLinkTarget,
        );
        if (newRight != wasi_common.errnoSuccess) {
          return newRight;
        }

        final oldHostPreopen = _host.preopenForGuestPath(oldPath.path!);
        final newHostPath = _host.pathForGuestPath(newPath.path!);
        if (oldHostPreopen != null && newHostPath != null) {
          final hostResult = _host.linkPath(
            oldHostPath: oldHostPreopen.hostPath,
            oldHostRoot: oldHostPreopen.hostRoot,
            oldPathFollowSymlinks: oldPathFollowSymlinks,
            newHostPath: newHostPath,
            newPathHasTrailingSeparator: newPath.hasTrailingSeparator,
          );
          if (hostResult != wasi_vfs.Preview1PathMutationResult.noEntry ||
              _vfs.pathEntry(
                    oldPath.path!,
                    followSymlinks: oldPathFollowSymlinks,
                  ) ==
                  null) {
            return _errnoFromPathMutationResult(hostResult);
          }
        }

        return _errnoFromPathMutationResult(
          _vfs.linkPath(
            oldPath: oldPath.path!,
            newPath: newPath.path!,
            oldPathFollowSymlinks: oldPathFollowSymlinks,
            newPathHasTrailingSeparator: newPath.hasTrailingSeparator,
          ),
        );
      });

  wasm.FunctionImportExportValue get _pathReadlinkImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 6) {
          return wasi_common.errnoInval;
        }
        final resolved = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[1]),
          pathLen: platform.asInt(args[2]),
        );
        if (resolved.errno != wasi_common.errnoSuccess) {
          return resolved.errno;
        }
        final right = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathReadlink,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }

        final bufferPtr = platform.asInt(args[3]);
        final bufferLength = platform.asInt(args[4]);
        final bufferUsedPtr = platform.asInt(args[5]);
        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        final data = view.data;
        if (bufferPtr < 0 ||
            bufferLength < 0 ||
            bufferPtr + bufferLength > bytes.length ||
            bufferUsedPtr < 0 ||
            bufferUsedPtr + 4 > bytes.length) {
          return wasi_common.errnoInval;
        }

        final symlink = _vfs.symlinkForPath(resolved.path!);
        final hostPath = _host.pathForGuestPath(resolved.path!);
        if (hostPath != null) {
          final hostSymlink = _host.readSymlink(hostPath);
          if (hostSymlink.errno == wasi_common.errnoSuccess) {
            final targetBytes = hostSymlink.targetBytes!;
            final bytesToWrite = math.min(bufferLength, targetBytes.length);
            if (bytesToWrite > 0) {
              bytes.setRange(bufferPtr, bufferPtr + bytesToWrite, targetBytes);
            }
            data.setUint32(bufferUsedPtr, bytesToWrite, Endian.little);
            return wasi_common.errnoSuccess;
          }
          if (hostSymlink.errno != wasi_common.errnoNoent || symlink == null) {
            return hostSymlink.errno;
          }
        }
        if (symlink == null) {
          return _vfs.pathEntry(resolved.path!) == null
              ? wasi_common.errnoNoent
              : wasi_common.errnoInval;
        }

        final bytesToWrite = math.min(bufferLength, symlink.targetBytes.length);
        if (bytesToWrite > 0) {
          bytes.setRange(
            bufferPtr,
            bufferPtr + bytesToWrite,
            symlink.targetBytes,
          );
        }
        data.setUint32(bufferUsedPtr, bytesToWrite, Endian.little);
        return wasi_common.errnoSuccess;
      });

  wasm.FunctionImportExportValue get _pathSymlinkImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 5) {
          return wasi_common.errnoInval;
        }
        final targetPtr = platform.asInt(args[0]);
        final targetLength = platform.asInt(args[1]);
        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        if (targetPtr < 0 ||
            targetLength < 0 ||
            targetPtr + targetLength > bytes.length) {
          return wasi_common.errnoInval;
        }
        final targetInfo = wasi_vfs.resolveSymlinkTargetInfo(
          bytes: bytes,
          targetPtr: targetPtr,
          targetLen: targetLength,
        );
        if (targetInfo == null) {
          return wasi_common.errnoInval;
        }
        final targetErrno = wasi_vfs.errnoForSymlinkTargetInfo(targetInfo);
        if (targetErrno != null) {
          return targetErrno;
        }
        final target = targetInfo.target;

        final linkPath = _resolvePath(
          dirFd: platform.asInt(args[2]),
          pathPtr: platform.asInt(args[3]),
          pathLen: platform.asInt(args[4]),
        );
        if (linkPath.errno != wasi_common.errnoSuccess) {
          return linkPath.errno;
        }
        final right = _vfs.checkDescriptorRight(
          platform.asInt(args[2]),
          wasi_common.rightPathSymlink,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        final hostPath = _host.pathForGuestPath(linkPath.path!);
        if (hostPath != null) {
          return _errnoFromPathMutationResult(
            _host.createSymlink(
              target: target,
              linkHostPath: hostPath,
              hasTrailingSeparator: linkPath.hasTrailingSeparator,
            ),
          );
        }
        return _errnoFromPathMutationResult(
          _vfs.createSymlink(
            target: target,
            linkPath: linkPath.path!,
            hasTrailingSeparator: linkPath.hasTrailingSeparator,
          ),
        );
      });

  wasm.FunctionImportExportValue get _pathUnlinkFileImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 3) {
          return wasi_common.errnoInval;
        }
        final resolved = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[1]),
          pathLen: platform.asInt(args[2]),
        );
        if (resolved.errno != wasi_common.errnoSuccess) {
          return resolved.errno;
        }
        final right = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathUnlinkFile,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        final hostPath = _host.pathForGuestPath(resolved.path!);
        if (hostPath != null) {
          final hostResult = _host.unlinkFile(
            hostPath,
            hasTrailingSeparator: resolved.hasTrailingSeparator,
          );
          if (hostResult != wasi_vfs.Preview1PathMutationResult.noEntry ||
              _vfs.pathEntry(resolved.path!, followSymlinks: false) == null) {
            return _errnoFromPathMutationResult(hostResult);
          }
        }
        return _errnoFromPathMutationResult(
          _vfs.unlinkFile(
            resolved.path!,
            hasTrailingSeparator: resolved.hasTrailingSeparator,
          ),
        );
      });

  wasm.FunctionImportExportValue
  get _pathFilestatGetImport => wasm.ImportExportKind.function((
    List<Object?> args,
  ) {
    if (args.length < 5) {
      return wasi_common.errnoInval;
    }
    final dirFd = platform.asInt(args[0]);
    final lookupFlags = platform.asInt(args[1]);
    final pathPtr = platform.asInt(args[2]);
    final pathLen = platform.asInt(args[3]);
    final filestatPtr = platform.asInt(args[4]);
    if ((lookupFlags & ~_lookupflagKnownMask) != 0) {
      return wasi_common.errnoInval;
    }
    final directoryFd = _checkDirectoryFd(dirFd);
    if (directoryFd != wasi_common.errnoSuccess) {
      return directoryFd;
    }
    final baseDirectory = _vfs.directoryPathForFd(dirFd)!;
    final right = _vfs.checkDescriptorRight(
      dirFd,
      wasi_common.rightPathFilestatGet,
    );
    if (right != wasi_common.errnoSuccess) {
      return right;
    }

    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }
    final bytes = view.bytes;
    final data = view.data;
    if (filestatPtr < 0 ||
        filestatPtr + wasi_common.filestatSize > bytes.length) {
      return wasi_common.errnoInval;
    }
    final guestPath = wasi_vfs.resolveGuestPathInfo(
      bytes: bytes,
      preopenPath: baseDirectory,
      pathPtr: pathPtr,
      pathLen: pathLen,
    );
    if (platform.traceSyscalls) {
      platform.trace(
        '[wasi:path_filestat_get] dirFd=$dirFd preopen=$baseDirectory path=$guestPath len=$pathLen',
      );
    }
    if (guestPath == null) {
      return wasi_common.errnoInval;
    }
    final pathErrno = wasi_vfs.errnoForResolvedGuestPathInfo(guestPath);
    if (pathErrno != null) {
      return pathErrno;
    }

    final normalizedPath = wasi_vfs.normalizeGuestPath(guestPath.path);
    final statPath = (lookupFlags & wasi_common.lookupflagSymlinkFollow) == 0
        ? _vfs.resolveParentSymlinkPath(normalizedPath)
        : _vfs.resolveSymlinkPath(normalizedPath);
    if (statPath == null) {
      return wasi_common.errnoNoent;
    }
    final entry = _vfs.pathEntry(statPath, followSymlinks: false);
    if (entry == null) {
      final hostEntry = _host.pathEntry(
        statPath,
        followSymlinks:
            (lookupFlags & wasi_common.lookupflagSymlinkFollow) != 0,
      );
      if (hostEntry.errno != wasi_common.errnoSuccess) {
        return hostEntry.errno;
      }
      return _writeFilestatEntry(
        bytes: bytes,
        data: data,
        filestatPtr: filestatPtr,
        entry: hostEntry.entry!,
      );
    }

    return _writeFilestatEntry(
      bytes: bytes,
      data: data,
      filestatPtr: filestatPtr,
      entry: entry,
    );
  });

  int _writeFilestatEntry({
    required Uint8List bytes,
    required ByteData data,
    required int filestatPtr,
    required wasi_vfs.Preview1VirtualPathEntry entry,
  }) {
    bytes.fillRange(filestatPtr, filestatPtr + wasi_common.filestatSize, 0);
    bytes[filestatPtr + 16] = entry.fileType;
    platform.setUint64(data, filestatPtr + 32, entry.size);
    wasi_vfs.writeFilestatMetadata(
      data: data,
      filestatPtr: filestatPtr,
      metadata: entry.metadata,
    );
    return wasi_common.errnoSuccess;
  }

  wasm.FunctionImportExportValue get _pathFilestatSetTimesImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 7) {
          return wasi_common.errnoInval;
        }
        final lookupFlags = platform.asInt(args[1]);
        if ((lookupFlags & ~_lookupflagKnownMask) != 0) {
          return wasi_common.errnoInval;
        }
        final resolved = _resolvePath(
          dirFd: platform.asInt(args[0]),
          pathPtr: platform.asInt(args[2]),
          pathLen: platform.asInt(args[3]),
        );
        if (resolved.errno != wasi_common.errnoSuccess) {
          return resolved.errno;
        }
        final right = _vfs.checkDescriptorRight(
          platform.asInt(args[0]),
          wasi_common.rightPathFilestatSetTimes,
        );
        if (right != wasi_common.errnoSuccess) {
          return right;
        }
        final followSymlinks =
            (lookupFlags & wasi_common.lookupflagSymlinkFollow) != 0;
        final entry = _vfs.pathEntry(
          resolved.path!,
          followSymlinks: followSymlinks,
        );
        if (entry != null) {
          return _applyFilestatTimes(
            metadata: entry.metadata,
            accessTimeNanos: platform.asInt64(args[4]),
            modificationTimeNanos: platform.asInt64(args[5]),
            flags: platform.asInt(args[6]),
          );
        }
        final hostPreopen = _host.preopenForGuestPath(resolved.path!);
        if (hostPreopen == null) {
          return wasi_common.errnoNoent;
        }
        return _host.applyPathFilestatTimes(
          hostPath: hostPreopen.hostPath,
          hostRoot: hostPreopen.hostRoot,
          followSymlinks: followSymlinks,
          accessTimeNanos: platform.asInt64(args[4]),
          modificationTimeNanos: platform.asInt64(args[5]),
          flags: platform.asInt(args[6]),
        );
      });

  wasm.FunctionImportExportValue get _pollOneoffImport =>
      wasm.ImportExportKind.function((List<Object?> args) {
        if (args.length < 4) {
          return wasi_common.errnoInval;
        }
        final inPtr = platform.asInt(args[0]);
        final outPtr = platform.asInt(args[1]);
        final nsubscriptions = platform.asInt(args[2]);
        final neventsPtr = platform.asInt(args[3]);

        final view = _memoryView();
        if (view == null) {
          return wasi_common.errnoInval;
        }
        final bytes = view.bytes;
        final data = view.data;
        if (nsubscriptions < 0 ||
            neventsPtr < 0 ||
            neventsPtr + 4 > bytes.length) {
          return wasi_common.errnoInval;
        }
        if (nsubscriptions == 0) {
          return wasi_common.errnoInval;
        }
        if (inPtr < 0 ||
            outPtr < 0 ||
            inPtr + nsubscriptions * wasi_common.subscriptionSize >
                bytes.length ||
            outPtr + nsubscriptions * wasi_common.eventSize > bytes.length) {
          return wasi_common.errnoInval;
        }

        final pollStartMonotonic = _clockNowNanos(wasi_common.clockMonotonic);
        var waitNanos = _writePollEvents(
          bytes: bytes,
          data: data,
          inPtr: inPtr,
          outPtr: outPtr,
          nsubscriptions: nsubscriptions,
          neventsPtr: neventsPtr,
          pollStartMonotonic: pollStartMonotonic,
        );
        // A synchronous sleep can return before its deadline.
        while (waitNanos > 0 && platform.sleepForNanos(waitNanos)) {
          waitNanos = _writePollEvents(
            bytes: bytes,
            data: data,
            inPtr: inPtr,
            outPtr: outPtr,
            nsubscriptions: nsubscriptions,
            neventsPtr: neventsPtr,
            pollStartMonotonic: pollStartMonotonic,
          );
        }
        return wasi_common.errnoSuccess;
      });

  int _checkDirectoryFd(int fd) {
    return switch (_vfs.descriptorKindForFd(fd)) {
      null => wasi_common.errnoBadf,
      wasi_vfs.Preview1DescriptorKind.openDirectory ||
      wasi_vfs.Preview1DescriptorKind.preopenDirectory =>
        wasi_common.errnoSuccess,
      _ => wasi_common.errnoNotdir,
    };
  }

  int _applyFilestatTimes({
    required wasi_vfs.Preview1VirtualNodeMetadata metadata,
    required int accessTimeNanos,
    required int modificationTimeNanos,
    required int flags,
  }) {
    final update = resolveFilestatTimeUpdate(
      accessTimeNanos: accessTimeNanos,
      modificationTimeNanos: modificationTimeNanos,
      flags: flags,
    );
    if (update.errno != wasi_common.errnoSuccess) {
      return update.errno;
    }
    _applyResolvedFilestatTimes(metadata: metadata, update: update);
    return wasi_common.errnoSuccess;
  }

  void _applyResolvedFilestatTimes({
    required wasi_vfs.Preview1VirtualNodeMetadata metadata,
    required ({int errno, int? accessTimeNanos, int? modificationTimeNanos})
    update,
  }) {
    final accessTimeNanos = update.accessTimeNanos;
    final modificationTimeNanos = update.modificationTimeNanos;
    if (accessTimeNanos != null) {
      metadata.accessTimeNanos = accessTimeNanos;
    }
    if (modificationTimeNanos != null) {
      metadata.modificationTimeNanos = modificationTimeNanos;
    }
  }

  _ResolvedPath _resolvePath({
    required int dirFd,
    required int pathPtr,
    required int pathLen,
  }) {
    final directoryFd = _checkDirectoryFd(dirFd);
    if (directoryFd != wasi_common.errnoSuccess) {
      return _ResolvedPath.error(directoryFd);
    }
    if (_vfs.isDetachedOpenDirectoryFd(dirFd)) {
      return const _ResolvedPath.error(wasi_common.errnoNoent);
    }
    final baseDirectory = _vfs.directoryPathForFd(dirFd)!;

    final view = _memoryView();
    if (view == null) {
      return const _ResolvedPath.error(wasi_common.errnoInval);
    }
    final bytes = view.bytes;
    if (pathPtr < 0 || pathLen < 0 || pathPtr + pathLen > bytes.length) {
      return const _ResolvedPath.error(wasi_common.errnoInval);
    }

    final guestPath = wasi_vfs.resolveGuestPathInfo(
      bytes: bytes,
      preopenPath: baseDirectory,
      pathPtr: pathPtr,
      pathLen: pathLen,
    );
    if (guestPath == null) {
      return const _ResolvedPath.error(wasi_common.errnoInval);
    }
    final pathErrno = wasi_vfs.errnoForResolvedGuestPathInfo(guestPath);
    if (pathErrno != null) {
      return _ResolvedPath.error(pathErrno);
    }
    final resolvedPath = _vfs.resolveParentSymlinkPath(guestPath.path);
    if (resolvedPath == null) {
      return const _ResolvedPath.error(wasi_common.errnoNoent);
    }
    return _ResolvedPath.path(
      resolvedPath,
      hasTrailingSeparator: guestPath.hasTrailingSeparator,
    );
  }

  int _writePollEvents({
    required Uint8List bytes,
    required ByteData data,
    required int inPtr,
    required int outPtr,
    required int nsubscriptions,
    required int neventsPtr,
    required int pollStartMonotonic,
  }) {
    var eventCount = 0;
    var earliestWaitNanos = 0;
    final nowMonotonic = _clockNowNanos(wasi_common.clockMonotonic);
    for (var index = 0; index < nsubscriptions; index++) {
      final subscriptionPtr = inPtr + index * wasi_common.subscriptionSize;

      final tag = bytes[subscriptionPtr + wasi_common.subscriptionTagOffset];
      var errno = wasi_common.errnoSuccess;
      var nbytes = 0;
      var flags = 0;
      var isReady = true;
      var remainingNanos = 0;
      if (tag == wasi_common.eventTypeClock) {
        final clockWaitNanos = _clockSubscriptionWaitNanos(
          data: data,
          subscriptionPtr: subscriptionPtr,
          nowMonotonic: nowMonotonic,
          pollStartMonotonic: pollStartMonotonic,
        );
        if (clockWaitNanos == _clockSubscriptionInvalid) {
          errno = wasi_common.errnoInval;
        } else {
          remainingNanos = clockWaitNanos;
        }
      } else if (tag != wasi_common.eventTypeFdRead &&
          tag != wasi_common.eventTypeFdWrite) {
        errno = wasi_common.errnoInval;
      }
      if (remainingNanos > 0) {
        if (earliestWaitNanos == 0 || remainingNanos < earliestWaitNanos) {
          earliestWaitNanos = remainingNanos;
        }
        continue;
      }
      if (tag == wasi_common.eventTypeFdRead ||
          tag == wasi_common.eventTypeFdWrite) {
        final readiness = _vfs.pollFdReadWrite(
          fd: data.getUint32(
            subscriptionPtr + wasi_common.subscriptionFdReadwriteFdOffset,
            Endian.little,
          ),
          eventType: tag,
          stdinInput: _stdinInput,
        );
        isReady = readiness.ready;
        errno = readiness.errno;
        nbytes = readiness.nbytes;
        flags = readiness.flags;
      }
      if (!isReady) {
        continue;
      }

      final eventPtr = outPtr + eventCount * wasi_common.eventSize;
      bytes.fillRange(eventPtr, eventPtr + wasi_common.eventSize, 0);
      eventCount++;
      data.setUint32(
        eventPtr,
        data.getUint32(subscriptionPtr, Endian.little),
        Endian.little,
      );
      data.setUint32(
        eventPtr + 4,
        data.getUint32(subscriptionPtr + 4, Endian.little),
        Endian.little,
      );
      bytes[eventPtr + wasi_common.eventTypeOffset] = tag;
      data.setUint16(
        eventPtr + wasi_common.eventErrorOffset,
        errno,
        Endian.little,
      );
      if (tag == wasi_common.eventTypeFdRead ||
          tag == wasi_common.eventTypeFdWrite) {
        platform.setUint64(
          data,
          eventPtr + wasi_common.eventFdReadwriteNbytesOffset,
          nbytes,
        );
        data.setUint16(
          eventPtr + wasi_common.eventFdReadwriteFlagsOffset,
          flags,
          Endian.little,
        );
      }
    }

    data.setUint32(neventsPtr, eventCount, Endian.little);
    return eventCount == 0 ? earliestWaitNanos : 0;
  }

  int _clockSubscriptionWaitNanos({
    required ByteData data,
    required int subscriptionPtr,
    required int nowMonotonic,
    required int pollStartMonotonic,
  }) {
    final clockId = data.getUint32(
      subscriptionPtr + _subscriptionClockIdOffset,
      Endian.little,
    );
    final timeout = platform.getUint64(
      data,
      subscriptionPtr + _subscriptionClockTimeoutOffset,
    );
    final flags = data.getUint16(
      subscriptionPtr + _subscriptionClockFlagsOffset,
      Endian.little,
    );
    // CPU counters can be read, but this host does not schedule CPU timers.
    if ((clockId != wasi_common.clockRealtime &&
            clockId != wasi_common.clockMonotonic) ||
        (flags & ~_subscriptionClockAbstime) != 0) {
      return _clockSubscriptionInvalid;
    }
    if ((flags & _subscriptionClockAbstime) == 0) {
      final deadline = pollStartMonotonic + timeout;
      final remaining = deadline - nowMonotonic;
      return remaining > 0 ? remaining : 0;
    }

    final now = _clockNowNanos(clockId);
    final deadline = timeout;
    final remaining = deadline - now;
    if (clockId == wasi_common.clockMonotonic) {
      return remaining > 0 ? remaining : 0;
    }
    final adjustedDeadline = nowMonotonic + remaining;
    return adjustedDeadline > nowMonotonic
        ? adjustedDeadline - nowMonotonic
        : 0;
  }

  ({int errno, List<wasi_vfs.Preview1DirectoryEntry>? entries})
  _directoryEntriesForFd(int fd, String directoryPath) {
    final opened = _vfs.openDirectoryHostPathForFd(fd);
    final path = opened ?? _host.pathForGuestPath(directoryPath);
    if (path != null) {
      final result = _host.readDirectoryEntries(
        path,
        followSymlinks: opened == null,
      );
      if (opened == null) return result;
      if (result.errno != wasi_common.errnoNoent) {
        if (result.entries != null) {
          _vfs.refreshOpenDirectoryEntriesForFd(fd, result.entries!);
        }
        return result;
      }
      _vfs.detachOpenDirectoryFd(fd);
    }
    return (
      errno: wasi_common.errnoSuccess,
      entries: _vfs.directoryEntriesForFd(fd),
    );
  }

  int _writeStringVector({
    required List<Uint8List> strings,
    required int ptrTable,
    required int ptrBuffer,
  }) {
    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }

    final bytes = view.bytes;
    final data = view.data;
    if (ptrTable < 0 || ptrBuffer < 0) {
      return wasi_common.errnoInval;
    }
    final tableEnd = ptrTable + strings.length * 4;
    if (tableEnd > bytes.length) {
      return wasi_common.errnoInval;
    }

    var writeOffset = ptrBuffer;
    for (var i = 0; i < strings.length; i++) {
      final entry = strings[i];
      final ptrEntry = ptrTable + i * 4;
      if (!_isU32InBounds(ptrEntry, bytes.length) ||
          writeOffset < 0 ||
          writeOffset + entry.length > bytes.length) {
        return wasi_common.errnoInval;
      }

      data.setUint32(ptrEntry, writeOffset, Endian.little);
      bytes.setRange(writeOffset, writeOffset + entry.length, entry);
      writeOffset += entry.length;
    }

    return wasi_common.errnoSuccess;
  }

  int _readOpenFileIntoIov({
    required wasi_vfs.Preview1OpenFile opened,
    required int iovs,
    required int iovsLen,
    required int nreadPtr,
    int? fileOffset,
  }) {
    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }
    final bytes = view.bytes;
    final data = view.data;
    return wasi_vfs.readOpenFileIntoIov(
      opened: opened,
      bytes: bytes,
      data: data,
      iovs: iovs,
      iovsLen: iovsLen,
      nreadPtr: nreadPtr,
      fileOffset: fileOffset,
    );
  }

  int _writeOpenFileFromIov({
    required wasi_vfs.Preview1OpenFile opened,
    required int iovs,
    required int iovsLen,
    required int nwrittenPtr,
    int? fileOffset,
  }) {
    final view = _memoryView();
    if (view == null) {
      return wasi_common.errnoInval;
    }
    final bytes = view.bytes;
    final data = view.data;
    return wasi_vfs.writeOpenFileFromIov(
      opened: opened,
      bytes: bytes,
      data: data,
      iovs: iovs,
      iovsLen: iovsLen,
      nwrittenPtr: nwrittenPtr,
      fileOffset: fileOffset,
    );
  }

  _MemoryView? _memoryView() {
    final memory = _boundMemory;
    if (memory == null) {
      return null;
    }
    final buffer = memory.buffer;
    final cachedBuffer = _cachedMemoryBuffer;
    var cachedView = _cachedMemoryView;
    if (!identical(cachedBuffer, buffer) || cachedView == null) {
      cachedView = _MemoryView(Uint8List.view(buffer), ByteData.view(buffer));
      _cachedMemoryBuffer = buffer;
      _cachedMemoryView = cachedView;
    }
    return cachedView;
  }

  @override
  int start(wasm.Instance instance) {
    finalizeBindings(instance);
    final startExport = instance.exports['_start'];
    if (startExport is! wasm.FunctionImportExportValue) {
      throw StateError('WASI start target _start is missing.');
    }
    try {
      startExport.ref(const []);
      return 0;
    } on _WasiExit catch (error) {
      if (_returnOnExit) {
        return error.exitCode;
      }
      rethrow;
    }
  }

  @override
  void initialize(wasm.Instance instance) {
    finalizeBindings(instance);
    final initializeExport = instance.exports['_initialize'];
    if (initializeExport is! wasm.FunctionImportExportValue) {
      throw StateError('WASI initialize target _initialize is missing.');
    }
    initializeExport.ref(const []);
  }

  @override
  void finalizeBindings(wasm.Instance instance, {wasm.Memory? memory}) {
    if (memory != null) {
      _boundMemory = memory;
      _cachedMemoryBuffer = null;
      _cachedMemoryView = null;
      return;
    }

    final exportedMemory = instance.exports['memory'];
    if (exportedMemory is wasm.MemoryImportExportValue) {
      _boundMemory = exportedMemory.ref;
      _cachedMemoryBuffer = null;
      _cachedMemoryView = null;
      return;
    }

    if (_boundMemory != null) {
      return;
    }

    throw StateError(
      'WASI finalizeBindings requires a memory export or an explicit memory.',
    );
  }

  String _readCString(Uint8List bytes, int ptr) {
    if (ptr < 0 || ptr >= bytes.length) {
      return '';
    }
    final collected = <int>[];
    for (var index = ptr; index < bytes.length; index++) {
      final value = bytes[index];
      if (value == 0) {
        break;
      }
      collected.add(value);
    }
    return utf8.decode(collected, allowMalformed: true);
  }

  int _clockNowNanos(int clockId) {
    return switch (clockId) {
      wasi_common.clockMonotonic => _monotonicClock.elapsedMicroseconds * 1000,
      wasi_common.clockRealtime => DateTime.now().microsecondsSinceEpoch * 1000,
      _ => throw ArgumentError.value(clockId, 'clockId'),
    };
  }

  int? _clockResolutionNanos(int clockId) {
    return switch (clockId) {
      wasi_common.clockRealtime || wasi_common.clockMonotonic => 1000,
      wasi_common.clockProcessCpuTimeId ||
      wasi_common.clockThreadCpuTimeId => platform.cpuClockResolution(clockId),
      _ => null,
    };
  }
}

const int _subscriptionClockIdOffset = 16;
const int _subscriptionClockTimeoutOffset = 24;
const int _subscriptionClockFlagsOffset = 40;
const int _subscriptionClockAbstime = 1;
const int _clockSubscriptionInvalid = -1;
const int _lookupflagKnownMask = wasi_common.lookupflagSymlinkFollow;
bool _isU32InBounds(int ptr, int length) => ptr >= 0 && ptr + 4 <= length;

int _errnoFromPathMutationResult(
  wasi_vfs.Preview1PathMutationResult result,
) => switch (result) {
  wasi_vfs.Preview1PathMutationResult.success => wasi_common.errnoSuccess,
  wasi_vfs.Preview1PathMutationResult.invalid => wasi_common.errnoInval,
  wasi_vfs.Preview1PathMutationResult.noEntry => wasi_common.errnoNoent,
  wasi_vfs.Preview1PathMutationResult.exists => wasi_common.errnoExist,
  wasi_vfs.Preview1PathMutationResult.isDirectory => wasi_common.errnoIsdir,
  wasi_vfs.Preview1PathMutationResult.notDirectory => wasi_common.errnoNotdir,
  wasi_vfs.Preview1PathMutationResult.notEmpty => wasi_common.errnoNotempty,
  wasi_vfs.Preview1PathMutationResult.notCapable => wasi_common.errnoNotcapable,
  wasi_vfs.Preview1PathMutationResult.symlinkLoop => wasi_common.errnoLoop,
  wasi_vfs.Preview1PathMutationResult.permissionDenied => wasi_common.errnoPerm,
};

int _errnoFromFdRightsResult(wasi_vfs.Preview1FdRightsResult result) =>
    switch (result) {
      wasi_vfs.Preview1FdRightsResult.success => wasi_common.errnoSuccess,
      wasi_vfs.Preview1FdRightsResult.invalid => wasi_common.errnoInval,
      wasi_vfs.Preview1FdRightsResult.badf => wasi_common.errnoBadf,
      wasi_vfs.Preview1FdRightsResult.notCapable => wasi_common.errnoNotcapable,
    };

final class _MemoryView {
  _MemoryView(this.bytes, this.data);

  final Uint8List bytes;
  final ByteData data;
}

final class _ResolvedPath {
  const _ResolvedPath.path(this.path, {this.hasTrailingSeparator = false})
    : errno = wasi_common.errnoSuccess;

  const _ResolvedPath.error(this.errno)
    : path = null,
      hasTrailingSeparator = false;

  final String? path;
  final int errno;
  final bool hasTrailingSeparator;
}

final class _WasiExit extends Error implements WasmHostControlFlowException {
  _WasiExit(this.exitCode);

  final int exitCode;
}
