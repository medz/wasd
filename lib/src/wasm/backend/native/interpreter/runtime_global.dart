// ignore_for_file: public_member_api_docs

import 'module.dart';
import 'value.dart';

final class RuntimeGlobal {
  RuntimeGlobal({
    this.types = const [],
    required this.type,
    required WasmValue value,
  }) : _value = value.castTo(type.valueType);

  final List<WasmFunctionType> types;
  final WasmGlobalType type;
  WasmValue _value;

  WasmValue get value => _value;

  void setValue(WasmValue value) {
    _value = value.castTo(type.valueType);
  }
}
