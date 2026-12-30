import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/component/canonical_host.dart';
import 'package:wasd/src/component/resource_host.dart';
import 'package:wasd/src/component/model.dart';

import 'support/component_fixtures.dart';

void main() {
  group('ComponentResourceHost', () {
    test('each binding of a canonical plan owns its resource types', () {
      final host = ComponentCanonicalHost();
      final plan = host.prepareComponent(
        Component.decode(_canonicalResourceProgramBytes()),
      );
      expect(plan.canBind, isTrue);
      final first = plan.bind();
      final second = plan.bind();
      final a = first.invoke(0, [11]);
      final b = second.invoke(0, [22]);

      expect(() => first.invoke(1, [b]), throwsStateError);
      expect(() => second.invoke(2, [a]), throwsStateError);
      expect(first.invoke(1, [a]), 11);
      expect(second.invoke(1, [b]), 22);
      first.invoke(2, [a]);
      second.invoke(2, [b]);
      expect(host.table.activeCount, 0);
    });

    test('binds resource.drop for imported abstract resources', () {
      final component = Component.decode(_importedResourceDropBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentCanonicalHost();
      final dropped = <int>[];
      final bindings = host.resourceHost.componentResourceBindings(component);

      expect(bindings, hasLength(1));
      expect(bindings.single.componentTypeIndex, 0);
      expect(bindings.single.name, 'resource[0]');
      expect(bindings.single.isAbstract, isTrue);
      expect(
        bindings.single.representation,
        ComponentResourceRepresentation.unconstrained,
      );

      final bound = host.resourceHost.createResourceBindingSet<int>(
        bindings,
        nameForBinding: (binding) => 'imported-${binding.name}',
        onDrop: (binding, resource) {
          expect(binding.componentTypeIndex, 0);
          dropped.add(resource);
        },
      );

      final types = bound.resourceTypes;
      expect(types.single.name, 'imported-resource[0]');

      final program = host.bindCanonicalDefinitions(
        component.canonicalDefinitions,
        resourceBindingSet: bound,
      );
      final handle = host.table.resourceNew(types.single, 55);

      expect(program.operations, hasLength(1));
      expect(host.table.resourceRep(types.single, handle), 55);
      expect(program.invoke(0, <Object?>[handle]), isNull);
      expect(dropped, [55]);
      expect(
        () => host.table.resourceRep(types.single, handle),
        throwsStateError,
      );
    });

    test('keeps imported abstract resource types nominally distinct', () {
      final component = Component.decode(_twoImportedResourceTypesBytes());

      expect(component.validate(), isEmpty);
      final definitions = component.componentTypeIndexDefinitions;
      expect(definitions, hasLength(2));
      expect(
        definitions.every((definition) => definition.resource!.isAbstract),
        isTrue,
      );
      expect(identical(definitions[0], definitions[1]), isFalse);
      expect(
        ComponentResourceHost()
            .componentResourceBindings(component)
            .map((binding) => binding.componentTypeIndex),
        [0, 1],
      );
    });

    test('plans and binds all decoded component resource types', () {
      final component = Component.decode(_canonicalResourceProgramBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentCanonicalHost();
      final bindings = host.resourceHost.componentResourceBindings(component);

      expect(bindings, hasLength(1));
      expect(bindings.single.componentTypeIndex, 0);
      expect(bindings.single.name, 'resource[0]');
      expect(bindings.single.isAbstract, isFalse);
      expect(
        bindings.single.representation,
        ComponentResourceRepresentation.i32,
      );
      expect(
        () => bindings.add(
          const ComponentResourceBinding(
            componentTypeIndex: 1,
            name: 'resource[1]',
            representation: ComponentResourceRepresentation.unconstrained,
            isAbstract: true,
          ),
        ),
        throwsUnsupportedError,
      );

      final dropped = <int>[];
      final bound = host.resourceHost.createResourceBindingSet<int>(
        bindings,
        onDrop: (binding, resource) {
          expect(binding.representation, ComponentResourceRepresentation.i32);
          dropped.add(resource);
        },
      );

      final types = bound.resourceTypes;
      expect(types.single.name, 'resource[0]');

      final program = host.bindCanonicalDefinitions(
        component.canonicalDefinitions,
        resourceBindingSet: bound,
      );
      final handle = program.invoke(0, <Object?>[123]);

      expect(program.invoke(1, <Object?>[handle]), 123);
      expect(program.invoke(2, <Object?>[handle]), isNull);
      expect(dropped, [123]);
    });

    test('reports canonical lift resource handle uses', () {
      final component = Component.decode(canonicalResourceLiftComponentBytes());
      expect(component.validate(), isEmpty);
      final uses = ComponentResourceHost().componentCanonicalResourceUses(
        component,
      );

      expect(uses, hasLength(3));
      expect(() => uses.clear(), throwsUnsupportedError);
      expect(uses.map((use) => use.canonicalIndex), [0, 0, 0]);
      expect(uses.map((use) => use.canonicalKind), [
        ComponentCanonicalKind.lift,
        ComponentCanonicalKind.lift,
        ComponentCanonicalKind.lift,
      ]);
      expect(uses.map((use) => use.path), [
        'canonical[0].param[0].owned',
        'canonical[0].param[1].borrowed',
        'canonical[0].result',
      ]);
      expect(uses.map((use) => use.handleKind), [
        ComponentResourceHandleKind.own,
        ComponentResourceHandleKind.borrow,
        ComponentResourceHandleKind.own,
      ]);
      expect(uses.map((use) => use.resourceTypeIndex), [0, 0, 0]);
      expect(uses.map((use) => use.binding?.componentTypeIndex), [0, 0, 0]);
      expect(uses.map((use) => use.binding?.representation), [
        ComponentResourceRepresentation.i32,
        ComponentResourceRepresentation.i32,
        ComponentResourceRepresentation.i32,
      ]);
      expect(uses.every((use) => use.binding?.isAbstract == false), isTrue);
    });

    test('does not report resource operations as adapter handle uses', () {
      final component = Component.decode(_canonicalResourceProgramBytes());
      expect(
        ComponentResourceHost().componentCanonicalResourceUses(component),
        isEmpty,
      );
    });

    test(
      'rejects duplicate prepared bindings before defining resource types',
      () {
        final host = ComponentResourceHost();
        final bindings = const [
          ComponentResourceBinding(
            componentTypeIndex: 0,
            name: 'first',
            representation: ComponentResourceRepresentation.unconstrained,
            isAbstract: true,
          ),
          ComponentResourceBinding(
            componentTypeIndex: 0,
            name: 'duplicate',
            representation: ComponentResourceRepresentation.unconstrained,
            isAbstract: true,
          ),
        ];

        expect(
          () => host.createResourceBindingSet<int>(bindings),
          throwsStateError,
        );
        expect(
          host
              .createResourceBindingSet<int>([bindings.first])
              .resourceTypes
              .single
              .id,
          0,
        );
      },
    );

    test('rejects duplicate resolved resource names before defining types', () {
      final component = Component.decode(_twoImportedResourceTypesBytes());
      final host = ComponentResourceHost();
      final bindings = host.componentResourceBindings(component);

      expect(
        () => host.createResourceBindingSet<int>(
          bindings,
          nameForBinding: (_) => 'duplicate',
        ),
        throwsStateError,
      );

      final bindingSet = host.createResourceBindingSet<int>(bindings);
      expect(bindingSet.resourceTypes.map((type) => type.id), [0, 1]);
    });

    test(
      'binds canonical operations for aliased instance resource exports',
      () {
        final component = Component.decode(
          _aliasedInstanceResourceCanonicalProgramBytes(),
        );
        expect(component.validate(), isEmpty);
        final host = ComponentCanonicalHost();
        final dropped = <int>[];
        final bound = host.resourceHost.createResourceBindingSet<int>(
          host.resourceHost.componentResourceBindings(component),
          onDrop: (_, v) => dropped.add(v),
        );

        final program = host.bindCanonicalDefinitions(
          component.canonicalDefinitions,
          resourceBindingSet: bound,
        );
        final handle = program.invoke(0, <Object?>[89]);

        expect(program.invoke(1, <Object?>[handle]), 89);
        expect(program.invoke(2, <Object?>[handle]), isNull);
        expect(dropped, [89]);
      },
    );

    test('binds resource.drop for instantiated component resource aliases', () {
      final component = Component.decode(
        _instantiatedComponentResourceAliasDropBytes(),
      );
      expect(component.validate(), isEmpty);
      final host = ComponentCanonicalHost();
      final dropped = <int>[];
      final bound = host.resourceHost.createResourceBindingSet<int>(
        host.resourceHost.componentResourceBindings(component),
        onDrop: (_, v) => dropped.add(v),
      );

      final program = host.bindCanonicalDefinitions(
        component.canonicalDefinitions,
        resourceBindingSet: bound,
      );
      final type = bound.resourceTypes.single;
      final handle = host.table.resourceNew(type, 144);

      expect(program.operations, hasLength(1));
      expect(host.table.resourceRep(type, handle), 144);
      expect(program.invoke(0, <Object?>[handle]), isNull);
      expect(dropped, [144]);
      expect(() => host.table.resourceRep(type, handle), throwsStateError);
    });

    test('invokes decoded canonical resource program operations by index', () {
      final component = Component.decode(_canonicalResourceProgramBytes());
      final host = ComponentCanonicalHost();
      final dropped = <int>[];
      final bound = host.resourceHost.createResourceBindingSet<int>(
        host.resourceHost.componentResourceBindings(component),
        onDrop: (_, v) => dropped.add(v),
      );
      final program = host.bindCanonicalDefinitions(
        component.canonicalDefinitions,
        resourceBindingSet: bound,
      );

      final handle = program.invoke(0, <Object?>[34]);

      expect(handle, isA<int>());
      expect(program.invoke(1, <Object?>[handle]), 34);
      expect(program.invoke(2, <Object?>[handle]), isNull);
      expect(dropped, [34]);
      expect(() => program.invoke(3, const <Object?>[]), throwsStateError);
      expect(() => program.invoke(0, const <Object?>[]), throwsStateError);
      expect(() => program.invoke(1, const <Object?>['bad']), throwsStateError);
    });

    test('rejects values outside decoded i32 resource representation', () {
      final component = Component.decode(_canonicalResourceNewBytes());
      final host = ComponentCanonicalHost();

      final bound = host.resourceHost.createResourceBindingSet<int>(
        host.resourceHost.componentResourceBindings(component),
      );
      final type = bound.resourceTypes.single;
      final program = host.bindCanonicalDefinitions(
        component.canonicalDefinitions,
        resourceBindingSet: bound,
      );
      final maxHandle = program.invoke(0, [0x7fffffff]) as int;
      final minHandle = program.invoke(0, [-0x80000000]) as int;
      expect(() => program.invoke(0, [0x80000000]), throwsStateError);
      expect(() => program.invoke(0, [-0x80000001]), throwsStateError);
      expect(() => program.invoke(0, ['bad']), throwsStateError);
      host.table.resourceDrop(type, maxHandle);
      host.table.resourceDrop(type, minHandle);
    });
  });
}

Uint8List _canonicalResourceNewBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x3f,
  0x7f,
  0x00,
  0x08,
  0x03,
  0x01,
  0x02,
  0x00,
]);

Uint8List _canonicalResourceProgramBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x3f,
  0x7f,
  0x00,
  0x08,
  0x07,
  0x03,
  0x02,
  0x00,
  0x04,
  0x00,
  0x03,
  0x00,
]);

Uint8List _importedResourceDropBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x06,
  0x01,
  0x00,
  0x01,
  0x72,
  0x03,
  0x01,
  0x08,
  0x03,
  0x01,
  0x03,
  0x00,
]);

Uint8List _twoImportedResourceTypesBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x0b,
  0x02,
  0x00,
  0x01,
  0x61,
  0x03,
  0x01,
  0x00,
  0x01,
  0x62,
  0x03,
  0x01,
]);

Uint8List _aliasedInstanceResourceCanonicalProgramBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x04,
      0x01,
      0x3f,
      0x7f,
      0x00,
      0x05,
      0x08,
      0x01,
      0x01,
      0x01,
      0x00,
      0x01,
      0x72,
      0x03,
      0x00,
      0x06,
      0x06,
      0x01,
      0x03,
      0x00,
      0x00,
      0x01,
      0x72,
      0x08,
      0x07,
      0x03,
      0x02,
      0x01,
      0x04,
      0x01,
      0x03,
      0x01,
    ]);

Uint8List _instantiatedComponentResourceAliasDropBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x04,
      0x17,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x04,
      0x01,
      0x3f,
      0x7f,
      0x00,
      0x0b,
      0x07,
      0x01,
      0x00,
      0x01,
      0x72,
      0x03,
      0x00,
      0x00,
      0x05,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x06,
      0x06,
      0x01,
      0x03,
      0x00,
      0x00,
      0x01,
      0x72,
      0x08,
      0x03,
      0x01,
      0x03,
      0x00,
    ]);
