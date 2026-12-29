import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> readFixture(String path) => File(path).readAsBytes();
