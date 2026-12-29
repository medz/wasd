@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:wasd/src/wasm/backend/native/global.dart' as native;
import 'package:wasd/src/wasm/backend/native/reference_values.dart';
import 'package:wasd/wasm.dart';

import 'support/host_global_fixtures.dart';

void main() {
  test('record callback roundtrip preserves the original guest reference', () {
    final record = (value: Object());
    final source = Instance(
      Module(hostGlobalFixture('externref_owned').buffer),
    );
    final exported = source.exports['value']! as GlobalImportExportValue;
    exported.ref.value = record;
    final consumer = Instance(
      Module(hostGlobalFixture('reference_record_callback').buffer),
      {
        'host': {
          'value': exported,
          'echo': ImportExportKind.function((args) => args.single),
        },
      },
    );
    (consumer.exports['run']! as FunctionImportExportValue).ref([]);
    final copied = consumer.exports['copy']! as GlobalImportExportValue;
    expect(
      (copied.ref as native.Global).host.value.raw,
      (exported.ref as native.Global).host.value.raw,
    );
    expect((copied.ref.value as ({Object value})).value, same(record.value));
  });

  test('externref preserves host identity and distinguishes null', () {
    final record = (value: Object());
    final encoded = ReferenceValues.encode('6f', record);
    final decoded = ReferenceValues.decode('6f', encoded);
    expect(ReferenceValues.encode('6f', decoded), encoded);
    expect((decoded as ({Object value})).value, same(record.value));
    expect(ReferenceValues.encode('6f', (value: Object())), isNot(encoded));
    expect(ReferenceValues.encode('6f', null), -1);
    expect(ReferenceValues.decode('6f', -1), isNull);
  });
}
