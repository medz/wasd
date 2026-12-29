// ignore_for_file: public_member_api_docs

part of 'module.dart';

/// A type index has meaning only within the module that declared it.
final class TypeRelation {
  const TypeRelation(this.source, this.target);
  const TypeRelation.within(List<WasmFunctionType> types) : this(types, types);

  final List<WasmFunctionType> source;
  final List<WasmFunctionType> target;

  bool matchesValue(String actual, String expected, {bool invariant = false}) {
    if (actual == expected && identical(source, target)) return true;
    final a = WasmModule.parseReferenceSignature(actual);
    final b = WasmModule.parseReferenceSignature(expected);
    if (a == null || b == null) return actual == expected;
    if (invariant) {
      return a.nullable == b.nullable &&
          a.exact == b.exact &&
          equivalent(a.heapType, b.heapType);
    }
    if (a.nullable && !b.nullable) return false;
    if (b.exact && !a.exact && !_isBottom(a.heapType)) return false;
    return subtype(a.heapType, b.heapType, exact: b.exact && a.exact);
  }

  bool subtype(int actual, int expected, {bool exact = false}) {
    if (exact) return equivalent(actual, expected);
    if (expected < 0) {
      if (actual >= source.length) return false;
      final base = actual < 0 ? actual : _abstractType(source[actual]);
      if (base == expected) return true;
      return switch (base) {
        HeapType.none =>
          expected == HeapType.struct ||
              expected == HeapType.array ||
              expected == HeapType.eq ||
              expected == HeapType.any,
        HeapType.struct ||
        HeapType.array ||
        HeapType.i31 ||
        HeapType.eq => expected == HeapType.eq || expected == HeapType.any,
        HeapType.nofunc => expected == HeapType.func,
        HeapType.noextern => expected == HeapType.extern,
        HeapType.noexn => expected == HeapType.exn,
        _ => false,
      };
    }
    if (expected >= target.length || actual >= source.length) return false;
    if (actual < 0) {
      return actual ==
          (target[expected].isFunctionType ? HeapType.nofunc : HeapType.none);
    }
    if (equivalent(actual, expected)) return true;
    if (source[actual].superTypeIndices.isEmpty) return false;
    final pending = [...source[actual].superTypeIndices];
    final seen = {actual};
    while (pending.isNotEmpty) {
      final parent = pending.removeLast();
      if (!seen.add(parent)) continue;
      if (equivalent(parent, expected)) return true;
      pending.addAll(source[parent].superTypeIndices);
    }
    return false;
  }

  static bool _isBottom(int type) =>
      type == HeapType.none ||
      type == HeapType.nofunc ||
      type == HeapType.noextern ||
      type == HeapType.noexn;

  static int _abstractType(WasmFunctionType type) => switch (type.kind) {
    WasmCompositeTypeKind.function => HeapType.func,
    WasmCompositeTypeKind.struct => HeapType.struct,
    WasmCompositeTypeKind.array => HeapType.array,
  };

  // Compare whole recursion groups. Local references are bound by position,
  // while references to an earlier group require a separate comparison.
  bool equivalent(int actual, int expected) {
    if (actual < 0 || expected < 0) return actual == expected;
    if (identical(source, target) && actual == expected) return true;
    final pending = [(actual, expected)];
    final visited = <(int, int)>{};
    while (pending.isNotEmpty) {
      final (x, y) = pending.removeLast();
      if (x >= source.length || y >= target.length) return false;
      final left = source[x];
      final right = target[y];
      final size = left.recGroupSize;
      if (left.recGroupPosition != right.recGroupPosition ||
          size != right.recGroupSize) {
        return false;
      }
      final start = x - left.recGroupPosition;
      final other = y - right.recGroupPosition;
      if (!visited.add((start, other))) continue;

      bool indices(int? a, int? b) {
        if (a == null || b == null || a < 0 || b < 0) return a == b;
        final first = a - start;
        final second = b - other;
        if ((first >= 0 && first < size) || (second >= 0 && second < size)) {
          return first == second;
        }
        if (a != b || !identical(source, target)) pending.add((a, b));
        return true;
      }

      bool values(String a, String b) {
        final l = WasmModule.parseReferenceSignature(a);
        if (l == null) return a == b;
        final r = WasmModule.parseReferenceSignature(b);
        return r != null &&
            l.nullable == r.nullable &&
            l.exact == r.exact &&
            indices(l.heapType, r.heapType);
      }

      bool fields(String a, String b) =>
          a.codeUnitAt(a.length - 1) == b.codeUnitAt(b.length - 1) &&
          values(a.substring(0, a.length - 2), b.substring(0, b.length - 2));

      for (var k = 0; k < size; k++) {
        final a = source[start + k];
        final b = target[other + k];
        if (a.kind != b.kind ||
            (a.declaresSubtype && !a.subtypeFinal) !=
                (b.declaresSubtype && !b.subtypeFinal) ||
            !_match(a.superTypeIndices, b.superTypeIndices, indices) ||
            !indices(a.descriptorTypeIndex, b.descriptorTypeIndex) ||
            !indices(a.describesTypeIndex, b.describesTypeIndex) ||
            !_match(a.paramTypeSignatures, b.paramTypeSignatures, values) ||
            !_match(a.resultTypeSignatures, b.resultTypeSignatures, values) ||
            !_match(a.fieldSignatures, b.fieldSignatures, fields)) {
          return false;
        }
      }
    }
    return true;
  }

  static bool _match<T>(List<T> a, List<T> b, bool Function(T, T) compare) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!compare(a[i], b[i])) return false;
    }
    return true;
  }
}

abstract final class HeapType {
  static const func = -16;
  static const extern = -17;
  static const any = -18;
  static const eq = -19;
  static const i31 = -20;
  static const struct = -21;
  static const array = -22;
  static const exn = -23;
  static const noexn = -12;
  static const none = -15;
  static const nofunc = -13;
  static const noextern = -14;

  static int canonical(int heapType) => switch (heapType) {
    -11 => noexn,
    -24 => noexn,
    -25 => nofunc,
    -26 => noextern,
    _ => heapType,
  };
}
