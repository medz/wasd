import 'dart:io' as io;

/// Whether native stdin is attached to a terminal.
bool isNativeStdinTerminal() => io.stdin.hasTerminal;

/// Whether native stdout is attached to a terminal.
bool isNativeStdoutTerminal() =>
    io.stdioType(io.stdout) == io.StdioType.terminal;

/// Whether native stderr is attached to a terminal.
bool isNativeStderrTerminal() =>
    io.stdioType(io.stderr) == io.StdioType.terminal;
