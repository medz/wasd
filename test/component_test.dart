import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/component/model.dart';
import 'package:wasd/wasm.dart' show CompileError, Module, Instance, FuncRef;

void main() {
  test('embedded modules use the component Core feature set', () {
    final bytes = _componentBytes([
      _componentSection(
        0x01,
        base64Decode(
          'AGFzbQEAAAABBwFgAn5+AX4DAgEABwgBBHdpZGUAAAoLAQkAIAAgAfwWfAs=',
        ),
      ),
    ]);
    final component = Component.decode(bytes);
    expect(component.validate(), isNotEmpty);
  });

  test('inline Core signatures reject reserved reference types', () {
    final bytes = _componentBytes([
      _componentSection(0x03, [1, 0x60, 1, 0x68, 0]),
    ]);
    expect(() => Component.decode(bytes), throwsFormatException);
  });

  for (final freshResource in [false, true]) {
    test(
      'imported component instantiation resource identity: fresh=$freshResource',
      () {
        final resourceName = _componentExternNameBytes('r', null);
        final signature = <int>[
          0x41,
          freshResource ? 0x01 : 0x02,
          if (!freshResource) ...[0x03, ...resourceName, 0x03, 0x01],
          0x04,
          ...resourceName,
          0x03,
          if (freshResource) 0x01 else ...[0x00, 0x00],
        ];
        final component = Component.decode(
          _componentBytes([
            _componentSection(0x07, [
              0x03,
              ...signature,
              0x3f,
              0x7f,
              0x00,
              0x3f,
              0x7f,
              0x00,
            ]),
            _componentSection(0x0a, [
              0x01,
              ..._componentExternNameBytes('factory', null),
              0x04,
              0x00,
            ]),
            _componentSection(0x05, [
              0x02,
              for (final resource in [0x01, 0x02]) ...[
                0x00,
                0x00,
                if (freshResource)
                  0x00
                else ...[
                  0x01,
                  ..._componentNameBytes('r'),
                  0x03,
                  resource,
                ],
              ],
            ]),
            _componentSection(0x06, [
              0x02,
              for (final instance in [0x00, 0x01]) ...[
                0x03,
                0x00,
                instance,
                ..._componentNameBytes('r'),
              ],
            ]),
          ]),
        );
        expect(component.validate(), isEmpty);
        final types = component.componentTypeIndexDefinitions;
        expect(types[3], isNot(same(types[4])));
        if (!freshResource) {
          expect(types[3], same(types[1]));
          expect(types[4], same(types[2]));
        }
      },
    );
  }

  for (final imported in [false, true]) {
    for (final matching in [false, true]) {
      test(
        'component argument signature imported=$imported matching=$matching',
        () {
          final functionType = <int>[
            0x40,
            if (matching)
              0x00
            else ...[
              0x01,
              ..._componentNameBytes('x'),
              0x79,
            ],
            0x01,
            0x00,
          ];
          List<int> signature(List<int> function) => [
            0x41,
            0x02,
            0x01,
            ...function,
            0x03,
            ..._componentFunctionImport('f'),
          ];
          final consumer = _componentBytes([
            _componentSection(0x07, [
              0x01,
              ...signature([0x40, 0x00, 0x01, 0x00]),
            ]),
            _componentSection(0x0a, [
              0x01,
              ..._componentExternNameBytes('factory', null),
              0x04,
              0x00,
            ]),
          ]);
          final bytes = _componentBytes([
            if (imported) ...[
              _componentSection(0x07, [0x01, ...signature(functionType)]),
              _componentSection(0x0a, [
                0x01,
                ..._componentExternNameBytes('supplied', null),
                0x04,
                0x00,
              ]),
            ] else
              _componentSection(
                0x04,
                _componentBytes([
                  _componentSection(0x07, [0x01, ...functionType]),
                  _componentSingleFunctionImportSection('f'),
                ]),
              ),
            _componentSection(0x04, consumer),
            _componentSection(0x05, [
              0x01,
              0x00,
              0x01,
              0x01,
              ..._componentNameBytes('factory'),
              0x04,
              0x00,
            ]),
          ]);
          expect(
            Component.decode(bytes).validate(),
            matching ? isEmpty : isNotEmpty,
          );
        },
      );
    }
  }

  group('resource destructor validation', () {
    test('uses core function indexes without component functions', () {
      expect(
        Component.decode(_resourceDestructorCoreFunctionBytes()).validate(),
        isEmpty,
      );
    });

    for (final params in [
      <int>[],
      [0x7e],
      [0x7f, 0x7f],
    ]) {
      test('rejects core destructor parameter codes $params', () {
        final component = Component.decode(
          _resourceDestructorCoreFunctionBytes(params: params, padding: true),
        );
        expect(
          component.validate().map((error) => error.message),
          contains(contains('destructor must have core type [i32] -> []')),
        );
      });
    }
    test('rejects a destructor returning a value', () {
      final component = Component.decode(
        _resourceDestructorCoreFunctionBytes(results: [0x7f], padding: true),
      );
      expect(
        component.validate().map((error) => error.message),
        contains(contains('destructor must have core type [i32] -> []')),
      );
    });
    test('resolves exported function indexes after Core imports', () {
      expect(
        Component.decode(
          _resourceDestructorCoreFunctionBytes(importedFunctionPrefix: true),
        ).validate(),
        isEmpty,
      );
      final wrong = Component.decode(
        _resourceDestructorCoreFunctionBytes(
          importedFunctionPrefix: true,
          params: [0x7e],
          padding: true,
        ),
      );
      expect(
        wrong.validate().map((error) => error.message),
        contains(contains('destructor must have core type [i32] -> []')),
      );
    });

    for (final imported in [false, true]) {
      test(
        'propagates inline instance destructor signatures (imported: $imported)',
        () {
          expect(
            Component.decode(
              _resourceDestructorCoreFunctionBytes(
                imported: imported,
                inlineAlias: true,
              ),
            ).validate(),
            isEmpty,
          );
          final wrong = Component.decode(
            _resourceDestructorCoreFunctionBytes(
              params: [0x7e],
              padding: true,
              imported: imported,
              inlineAlias: true,
            ),
          );
          expect(
            wrong.validate().map((error) => error.message),
            contains(contains('destructor must have core type [i32] -> []')),
          );
        },
      );
    }

    for (final depth in [0, 1]) {
      test('resolves imported module destructor type alias depth $depth', () {
        expect(
          Component.decode(
            _resourceDestructorCoreFunctionBytes(
              imported: true,
              typeAliasDepth: depth,
            ),
          ).validate(),
          isEmpty,
        );
        final wrong = Component.decode(
          _resourceDestructorCoreFunctionBytes(
            params: [0x7e],
            imported: true,
            typeAliasDepth: depth,
            padding: true,
          ),
        );
        expect(
          wrong.validate().map((error) => error.message),
          contains(contains('destructor must have core type [i32] -> []')),
        );
      });
    }
    test('rejects a module type outer alias to a future core type', () {
      final component = Component.decode(
        _resourceDestructorCoreFunctionBytes(
          imported: true,
          typeAliasDepth: 1,
          forwardTypeAlias: true,
        ),
      );
      expect(
        component.validate().map((error) => error.message),
        contains(contains('Unknown Wasm component core type index')),
      );
    });

    for (final (kind, name) in [(0x41, 'component'), (0x42, 'instance')]) {
      test('resolves module outer core aliases inside a $name type', () {
        expect(
          Component.decode(_moduleOuterAliasInTypeBytes(kind)).validate(),
          isEmpty,
        );
      });
      test('rejects module forward core aliases inside a $name type', () {
        expect(
          Component.decode(
            _moduleOuterAliasInTypeBytes(kind, forward: true),
          ).validate().map((error) => error.message),
          contains(contains('Unknown Wasm component core type index')),
        );
      });
      test('resolves recursive core type indexes inside a $name type', () {
        expect(
          Component.decode(
            _moduleOuterAliasInTypeBytes(kind, recursive: true),
          ).validate(),
          isEmpty,
        );
      });
      test('checks recursive core type kinds inside a $name type', () {
        expect(
          Component.decode(
            _moduleOuterAliasInTypeBytes(
              kind,
              recursive: true,
              wrongModuleType: true,
            ),
          ).validate().map((error) => error.message),
          contains(contains('core module type index')),
        );
      });
    }

    for (final (parameter, result, valid) in [
      (0x79, null, true),
      (0x77, null, false),
      (0x79, 0x79, false),
    ]) {
      test('validates a canonical lower destructor ($parameter, $result)', () {
        final component = Component.decode(
          _resourceDestructorLowerBytes(parameter, result),
        );
        if (valid) {
          expect(component.validate(), isEmpty);
        } else {
          expect(
            component.validate().map((error) => error.message),
            contains(contains('destructor must have core type [i32] -> []')),
          );
        }
      });
    }

    test('validates canonical builtin destructor signatures', () {
      for (final (opcode, valid) in [
        (3, true),
        (2, false),
        (4, false),
        (0x24, false),
      ]) {
        final component = Component.decode(
          _resourceDestructorBuiltinBytes(opcode),
        );
        if (valid) {
          expect(component.validate(), isEmpty);
        } else {
          expect(
            component.validate().map((error) => error.message),
            contains(contains('destructor must have core type [i32] -> []')),
          );
        }
      }
    });
  });

  group('component name attributes', () {
    const boundaries = [
      'import',
      'export',
      'inline export',
      'component type import',
      'component type export',
      'instance type export',
    ];

    test('decodes consecutive modern 0x01 names without suffixes', () {
      final component = Component.decode(
        _minimalFunctionComponentWithImports([
          [1, ..._componentNameBytes('a'), 1, 0],
          [1, ..._componentNameBytes('b'), 1, 0],
          [1, ..._componentNameBytes('c'), 1, 0],
        ]),
      );
      expect(component.imports.map((item) => item.name), ['a', 'b', 'c']);
      expect(
        component.imports.map((item) => item.versionSuffix),
        everyElement(isNull),
      );
      expect(component.validate(), isEmpty);
    });

    for (final boundary in boundaries) {
      test('decodes combined attributes on $boundary', () {
        final component = Component.decode(
          _nameAttributeComponent(boundary, 'primary', [
            (0, 'wasi:keyvalue/store@1.2.3'),
            (2, '用户数据库://region-a'),
          ]),
        );
        expect(component.validate(), isEmpty);
        expect(_decodedNameAttributes(component, boundary), (
          implementsInterface: 'wasi:keyvalue/store@1.2.3',
          externalId: '用户数据库://region-a',
          versionSuffix: null,
        ));
      });

      test('decodes both plain prefixes and empty attributes on $boundary', () {
        for (final tag in [0, 1, 2]) {
          final component = Component.decode(
            _nameAttributeComponent(boundary, 'primary', [], plainTag: tag),
          );
          expect(component.validate(), isEmpty);
          expect(_decodedNameAttributes(component, boundary), (
            implementsInterface: null,
            externalId: null,
            versionSuffix: null,
          ));
        }
      });

      test('validates implements sort and names on $boundary', () {
        for (final invalid in [
          (name: 'primary', interface: 'wasi:keyvalue/store', instance: false),
          (name: 'a:b/c', interface: 'wasi:keyvalue/store', instance: true),
          (name: 'primary', interface: 'not-valid', instance: true),
          (name: 'primary', interface: '', instance: true),
          (name: 'primary', interface: 'a:b/c@01.0.0', instance: true),
          (name: '[method]a.b', interface: 'a:b/c', instance: true),
          (name: 'a.b', interface: 'a:b/c', instance: true),
          (name: 'a-', interface: 'a:b/c', instance: true),
        ]) {
          final component = Component.decode(
            _nameAttributeComponent(boundary, invalid.name, [
              (0, invalid.interface),
            ], instance: invalid.instance),
          );
          expect(
            component.validate().map((error) => error.message),
            contains(contains('implements')),
            reason: '$boundary: $invalid',
          );
        }
      });

      test('allows arbitrary external IDs on $boundary', () {
        for (final id in [
          '',
          '☃︎',
          '\uFEFFid',
          'https://example.test/a?b=1',
          '\u0000',
        ]) {
          final component = Component.decode(
            _nameAttributeComponent(boundary, 'a:b/c', [
              (2, id),
            ], instance: false),
          );
          expect(component.validate(), isEmpty, reason: '$boundary: $id');
          expect(_decodedNameAttributes(component, boundary).externalId, id);
        }
      });

      test('requires explicit nested interface names on $boundary', () {
        for (final interface in [
          'ns:sub:pkg/iface/child@1.2.3',
          'ns:sub:pkg/iface/child@0.2',
        ]) {
          final bytes = _nameAttributeComponent(boundary, 'primary', [
            (0, interface),
          ]);
          expect(Component.decode(bytes).validate(), isNotEmpty);
          expect(
            Component.decode(bytes, allowNestedNames: true).validate(),
            isEmpty,
          );
        }
        for (final interface in [
          'ns::pkg/iface/child',
          'ns:pkg/iface//child',
          'ns:pkg/iface/',
        ]) {
          expect(
            Component.decode(
              _nameAttributeComponent(boundary, 'primary', [(0, interface)]),
              allowNestedNames: true,
            ).validate(),
            isNotEmpty,
          );
        }
      });

      test('validates version suffixes on $boundary', () {
        for (final (name, suffix) in [
          ('a:b/c@1', '.2.3'),
          ('ns:pkg/iface@0.2', '.12'),
          ('a:b/c@0.0.3', '-rc.1+build.9'),
          ('a:b/c@0.0.0', ''),
        ]) {
          expect(
            Component.decode(
              _nameAttributeComponent(boundary, name, [(1, suffix)]),
            ).validate(),
            isEmpty,
            reason: '$name + $suffix',
          );
        }
        for (final (name, suffix) in [
          ('primary', '.2.3'),
          ('store@1', '.2.3'),
          ('a:b/c@1.2.3', '.4'),
          ('a:b/c@1', '.02.3'),
          ('a:b/c@1', '☃'),
          ('a:b/c@1', ''),
          ('a:b/c@0.0', '.3'),
          ('a:b/c@1.2', '.3'),
        ]) {
          expect(
            Component.decode(
              _nameAttributeComponent(boundary, name, [(1, suffix)]),
            ).validate().map((error) => error.message),
            contains(contains('version suffix')),
            reason: '$name + $suffix',
          );
        }
      });
    }

    test('rejects duplicate attributes and unknown attribute tags', () {
      for (final kind in [0, 1, 2]) {
        expect(
          () => Component.decode(
            _nameAttributeComponent('import', 'primary', [
              (kind, 'a:b/c'),
              (kind, 'a:b/c'),
            ]),
          ),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('Duplicate Wasm component name attribute'),
            ),
          ),
        );
      }
      expect(
        () => Component.decode(
          _nameAttributeComponent('import', 'primary', [(3, 'x')]),
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Unsupported Wasm component name attribute'),
          ),
        ),
      );
    });

    test(
      'decodes attributes in either order and preserves version suffixes',
      () {
        final combined = Component.decode(
          _nameAttributeComponent('import', 'ABC-1', [
            (2, 'id'),
            (0, 'foo-bar:baz-qux/ABC-123@1.2.3-rc.1+build.01'),
          ]),
        );
        expect(combined.validate(), isEmpty);
        expect(combined.imports.single.externalId, 'id');
        expect(
          combined.imports.single.implementsInterface,
          'foo-bar:baz-qux/ABC-123@1.2.3-rc.1+build.01',
        );
        final versioned = Component.decode(
          _nameAttributeComponent('import', 'a:b/c@1', [
            (2, 'id'),
            (1, '.2.3'),
          ]),
        );
        expect(versioned.validate(), isEmpty);
        expect(versioned.imports.single.versionSuffix, '.2.3');
        expect(versioned.imports.single.externalId, 'id');
      },
    );

    test('rejects malformed UTF-8 and truncated attribute values', () {
      for (final bytes in [
        [2, 1, 0x61, 1, 2, 1, 0xff],
        [2, 1, 0x61, 1],
        [2, 1, 0x61, 1, 2, 2, 0x61],
      ]) {
        expect(
          () => Component.decode(
            _componentBytes([
              _componentSection(0x0a, [1, ...bytes]),
            ]),
          ),
          throwsFormatException,
        );
      }
    });

    test('attributes do not relax externname uniqueness', () {
      final component = Component.decode(
        _componentBytes([
          _typeSection([
            [0x42, 0],
          ]),
          _componentSection(0x0a, [
            2,
            ..._nameAttributeBytes('primary', [(0, 'a:b/c'), (2, 'one')]),
            5,
            0,
            ..._nameAttributeBytes('primary', [(0, 'd:e/f'), (2, 'two')]),
            5,
            0,
          ]),
        ]),
      );
      expect(
        component.validate().map((error) => error.message),
        contains(contains('conflicts with previous')),
      );
    });

    test('different externnames may share implements and external IDs', () {
      final component = Component.decode(
        _componentBytes([
          _typeSection([
            [0x42, 0],
          ]),
          _componentSection(0x0a, [
            2,
            ..._nameAttributeBytes('primary', [(0, 'a:b/c'), (2, 'same')]),
            5,
            0,
            ..._nameAttributeBytes('secondary', [(0, 'a:b/c'), (2, 'same')]),
            5,
            0,
          ]),
        ]),
      );
      expect(component.validate(), isEmpty);
      expect(component.imports.map((item) => item.name), [
        'primary',
        'secondary',
      ]);
    });

    test('instantiation arguments use externname and ignore attributes', () {
      for (final (name, attributes) in [
        ('primary', [(0, 'a:b/c')]),
        ('primary', [(2, 'the-id')]),
        ('a:b/c@1', [(1, '.2.3')]),
      ]) {
        expect(
          Component.decode(
            _attributeInstantiationComponent(name, name, attributes),
          ).validate(),
          isEmpty,
        );
        final errors = Component.decode(
          _attributeInstantiationComponent(
            name,
            attributes.single.$2,
            attributes,
          ),
        ).validate();
        expect(
          errors.map((error) => error.message),
          contains(contains('Missing Wasm component instantiation argument')),
        );
      }
    });

    test('nested instance attributes do not affect structural matching', () {
      final supplied = _attributeNestedInstanceType('a:b/c', 'supplied-id');
      final required = _attributeNestedInstanceType('d:e/f', 'required-id');
      final child = _componentBytes([
        _typeSection([required]),
        _componentSection(0x0a, [
          1,
          ..._nameAttributeBytes('i', [(0, 'x:y/z'), (2, 'child-id')]),
          5,
          0,
        ]),
      ]);
      final component = Component.decode(
        _componentBytes([
          _typeSection([supplied]),
          _componentSection(0x0a, [
            1,
            ..._nameAttributeBytes('supplied', [
              (0, 'x:y/z'),
              (2, 'parent-id'),
            ]),
            5,
            0,
          ]),
          _componentSection(0x04, child),
          _componentSection(0x05, [
            1,
            0,
            0,
            1,
            ..._componentNameBytes('i'),
            5,
            0,
          ]),
        ]),
      );
      expect(component.validate(), isEmpty);
    });

    test('shared attributes do not merge independent resource instances', () {
      for (final valueInstance in [0, 1]) {
        final component = Component.decode(
          _componentBytes([
            _typeSection([
              _mapFunctionAndValueInstanceType(withResource: true),
            ]),
            _componentSection(0x0a, [
              2,
              ..._nameAttributeBytes('primary', [(0, 'a:b/c'), (2, 'same')]),
              5,
              0,
              ..._nameAttributeBytes('secondary', [(0, 'a:b/c'), (2, 'same')]),
              5,
              0,
            ]),
            _componentSection(0x06, [
              2,
              1,
              0,
              0,
              1,
              0x66,
              2,
              0,
              valueInstance,
              1,
              0x76,
            ]),
            _componentSection(0x09, [0, 1, 0, 0]),
          ]),
        );
        final errors = component.validate();
        if (valueInstance == 0) {
          expect(errors, isEmpty);
        } else {
          expect(
            errors.map((error) => error.message),
            contains(contains('does not match function parameter type')),
          );
        }
      }
    });
  });

  group('component map types', () {
    // Component Model 0220da84209397d9067c19cac83dae969aa85a7b,
    // design/mvp/Binary.md: map = 0x63 key:<valtype> value:<valtype>.
    test('decodes map types from the official binary opcode', () {
      final component = Component.decode(
        _componentWithSingleTypeDefinitionBytes([0x63, 0x79, 0x73]),
      );

      expect(component.typeDefinitions.single.definedValue!.kind.name, 'map');
      expect(component.validate(), isEmpty);
    });

    test('rejects static empty maps with runtime-only value types', () {
      for (final valueType in [
        [0x69, 0],
        [0x68, 0],
        [0x66, 0],
        [0x65, 0],
        [0x64],
      ]) {
        final types = [
          [0x3f, 0x7f, 0],
          valueType,
          [0x63, 0x79, 1],
          [0x40, 1, 1, 0x78, 2, 1, 0],
        ];
        // The signature and empty encoding are valid independently. Static
        // value definitions reject runtime-only constructors in their type.
        expect(
          Component.decode(_typesComponentBytes(types)).validate(),
          isEmpty,
        );
        final component = _componentBytes([
          _typeSection(types),
          _componentSection(0x0a, [1, 0, 1, 0x66, 1, 3]),
          _componentSection(0x0c, [1, 2, 1, 0]),
          _componentSection(0x09, [0, 1, 0, 0]),
        ]);
        expect(
          Component.decode(component).validate().map((error) => error.message),
          contains(contains('static value type')),
          reason: 'map payload type $valueType',
        );
      }
    });

    test('resolves an aliased function parameter in its defining scope', () {
      final component = Component.decode(
        Uint8List.fromList([
          for (var i = 0; i < _wrongScopeMapStartHex.length; i += 2)
            int.parse(_wrongScopeMapStartHex.substring(i, i + 2), radix: 16),
        ]),
      );
      expect(
        component.validate().map((error) => error.message),
        contains(contains('start argument type')),
      );
    });

    test('rejects runtime-only map types hidden in an inactive option', () {
      final component = _componentBytes([
        _typeSection([
          [0x63, 0x79, 0x64],
          [0x6b, 0],
          [0x40, 1, 1, 0x78, 1, 1, 0],
        ]),
        _componentSection(0x0a, [1, 0, 1, 0x66, 1, 2]),
        _componentSection(0x0c, [1, 1, 1, 0]),
        _componentSection(0x09, [0, 1, 0, 0]),
      ]);
      expect(
        Component.decode(component).validate().map((error) => error.message),
        contains(contains('static value type')),
      );
    });

    test('accepts matching maps in different defining scopes', () {
      final component = _mapInstanceStartComponentBytes([
        [0x63, 0x79, 0x79],
        _mapFunctionAndValueInstanceType(),
      ], rootValueType: 0);
      expect(Component.decode(component).validate(), isEmpty);
    });

    test('retains the defining scope of an aliased composite value', () {
      final component = _mapInstanceStartComponentBytes([
        [0x79],
        _mapFunctionAndValueInstanceType(),
      ]);
      expect(Component.decode(component).validate(), isEmpty);
    });

    test('keeps resources distinct across imported instance scopes', () {
      final instance = _mapFunctionAndValueInstanceType(withResource: true);
      expect(
        Component.decode(
          _mapInstanceStartComponentBytes([instance]),
        ).validate(),
        isEmpty,
      );
      final different = Component.decode(
        _mapInstanceStartComponentBytes([instance], valueInstance: 1),
      ).validate();
      expect(different, hasLength(1));
      expect(different.single.message, contains('start argument type'));
    });

    test('accepts every permitted primitive map key and primitive aliases', () {
      for (final key in [
        0x7f,
        0x7e,
        0x7d,
        0x7c,
        0x7b,
        0x7a,
        0x79,
        0x78,
        0x77,
        0x74,
        0x73,
      ]) {
        expect(
          Component.decode(
            _componentWithSingleTypeDefinitionBytes([0x63, key, 0x79]),
          ).validate(),
          isEmpty,
          reason: 'key 0x${key.toRadixString(16)}',
        );
        expect(
          Component.decode(
            _componentWithTypeDefinitionsBytes([
              key,
              0x63,
              0x00,
              0x79,
            ], count: 2),
          ).validate(),
          isEmpty,
        );
      }
    });

    test('rejects floating point and composite map keys', () {
      for (final key in [0x76, 0x75, 0x64]) {
        final errors = Component.decode(
          _componentWithSingleTypeDefinitionBytes([0x63, key, 0x79]),
        ).validate();
        expect(
          errors.map((error) => error.message),
          contains(contains('map key')),
        );
      }
      final errors = Component.decode(
        _componentWithTypeDefinitionsBytes([
          0x70,
          0x79,
          0x63,
          0x00,
          0x79,
        ], count: 2),
      ).validate();
      expect(
        errors.map((error) => error.message),
        contains(contains('map key')),
      );
    });

    test('rejects unknown forward recursive and non-value map references', () {
      for (final types in [
        [0x63, 0x01, 0x79],
        [0x63, 0x79, 0x01],
        [0x63, 0x79, 0x00],
      ]) {
        final errors = Component.decode(
          _componentWithSingleTypeDefinitionBytes(types),
        ).validate();
        expect(
          errors.map((error) => error.message),
          contains(contains('value type index')),
        );
      }
      final errors = Component.decode(
        _componentWithTypeDefinitionsBytes([
          0x40,
          0x00,
          0x01,
          0x00,
          0x63,
          0x79,
          0x00,
        ], count: 2),
      ).validate();
      expect(
        errors.map((error) => error.message),
        contains(contains('does not refer to a value type')),
      );
    });

    test('decodes ordered map pairs without dropping duplicate keys', () {
      final component = Component.decode(
        _mapValueComponentBytes([0x63, 0x7d, 0x7d], [3, 7, 1, 7, 2, 8, 3]),
      );
      final map = component.valueDefinitions.single.value;
      expect(map.kind.name, 'map');
      expect(
        map.items.map((pair) => pair.kind),
        everyElement(ComponentValueDataKind.tuple),
      );
      expect(
        map.items.map(
          (pair) => pair.items.map((item) => item.integer).toList(),
        ),
        [
          [7, 1],
          [7, 2],
          [8, 3],
        ],
      );
      expect(map.rawBytes, [3, 7, 1, 7, 2, 8, 3]);
      expect(map.items.first.rawBytes, [7, 1]);
    });

    test('decodes empty maps and rejects truncated entries', () {
      final empty = Component.decode(
        _mapValueComponentBytes([0x63, 0x7d, 0x73], [0]),
      ).valueDefinitions.single.value;
      expect(empty.kind.name, 'map');
      expect(empty.items, isEmpty);
      expect(
        () => Component.decode(
          _mapValueComponentBytes([0x63, 0x7d, 0x73], [1, 7]),
        ),
        throwsFormatException,
      );
    });

    test(
      'compares maps structurally while keeping list tuple types distinct',
      () {
        final same = _mapStartComponentBytes(
          [
            [0x63, 0x79, 0x73],
            [0x63, 0x79, 0x73],
          ],
          0,
          1,
        );
        expect(Component.decode(same).validate(), isEmpty);

        for (final other in [
          [0x63, 0x7b, 0x73],
          [0x63, 0x79, 0x79],
        ]) {
          final different = _mapStartComponentBytes(
            [
              [0x63, 0x79, 0x73],
              other,
            ],
            0,
            1,
          );
          expect(
            Component.decode(
              different,
            ).validate().map((error) => error.message),
            contains(contains('start argument type')),
          );
        }
        final listTuple = Component.decode(
          _mapStartComponentBytes(
            [
              [0x63, 0x79, 0x73],
              [0x6f, 0x02, 0x79, 0x73],
              [0x70, 0x01],
            ],
            0,
            2,
          ),
        ).validate();
        expect(listTuple, hasLength(1));
        expect(listTuple.single.message, contains('start argument type'));
      },
    );

    test('compares nested maps through primitive and composite aliases', () {
      expect(
        Component.decode(
          _mapStartComponentBytes(
            [
              [0x79],
              [0x63, 0x00, 0x73],
              [0x63, 0x79, 0x73],
              [0x70, 0x01],
              [0x70, 0x02],
            ],
            3,
            4,
          ),
        ).validate(),
        isEmpty,
      );
    });

    test('finds borrowed map values in results and async payloads', () {
      for (final outer in [
        [0x40, 0x00, 0x00, 0x02],
        [0x66, 0x01, 0x02],
        [0x65, 0x01, 0x02],
      ]) {
        final errors = Component.decode(
          _typesComponentBytes([
            [0x3f, 0x7f, 0x00],
            [0x68, 0x00],
            [0x63, 0x79, 0x01],
            outer,
          ]),
        ).validate();
        expect(
          errors.map((error) => error.message),
          contains(contains('cannot contain borrow')),
        );
      }
    });

    test('finds nested async map values without claiming async execution', () {
      for (final inner in [0x66, 0x65]) {
        final declared = [
          [inner, 0x01, 0x79],
          [0x63, 0x79, 0x00],
        ];
        expect(
          Component.decode(_typesComponentBytes(declared)).validate(),
          isEmpty,
        );
        for (final outer in [0x66, 0x65]) {
          final errors = Component.decode(
            _typesComponentBytes([
              ...declared,
              [outer, 0x01, 0x01],
            ]),
          ).validate();
          expect(
            errors.map((error) => error.message),
            contains(contains('nested async')),
          );
        }
      }
    });

    test('requires memory for maps even with scalar keys and values', () {
      final component = _componentBytes([
        _typeSection([
          [0x63, 0x79, 0x79],
          [0x40, 0x01, 0x01, 0x78, 0x00, 0x01, 0x00],
        ]),
        _componentSection(0x0a, [1, 0, 1, 0x66, 1, 1]),
        _componentSection(0x08, [1, 1, 0, 0, 0]),
      ]);
      expect(
        Component.decode(component).validate().map((error) => error.message),
        contains(contains('requires a memory option')),
      );
    });

    test('finds resources behind maps in outer aliases', () {
      final nested = _componentBytes([
        _componentSection(0x06, [1, 0x03, 0x02, 1, 2]),
      ]);
      final component = _componentBytes([
        _typeSection([
          [0x3f, 0x7f, 0],
          [0x69, 0],
          [0x63, 0x79, 1],
        ]),
        _componentSection(0x04, nested),
      ]);
      expect(
        Component.decode(component).validate().map((error) => error.message),
        contains(contains('resource')),
      );
    });

    test('preserves resource identity during map type matching', () {
      for (final resource in [0, 1]) {
        final errors = Component.decode(
          _mapStartComponentBytes(
            [
              [0x69, 0],
              [0x69, resource],
              [0x63, 0x79, 2],
              [0x63, 0x79, 3],
            ],
            4,
            5,
            resources: 2,
          ),
        ).validate();
        if (resource == 0) {
          expect(errors, isEmpty);
        } else {
          expect(errors, hasLength(1));
          expect(errors.single.message, contains('start argument type'));
        }
      }
    });

    test('preserves invalid map value references for validation', () {
      final component = Component.decode(
        _mapValueComponentBytes([0x63, 0x7d, 0x01], [1, 7]),
      );
      expect(
        component.valueDefinitions.single.value.kind,
        ComponentValueDataKind.raw,
      );
      expect(
        component.validate().map((error) => error.message),
        contains(contains('Unknown Wasm component value type index')),
      );
    });
  });

  group('Component.decode', () {
    test('decodes an empty component', () {
      final component = Component.decode(_emptyComponentBytes());

      expect(component.sections, isEmpty);
    });

    test('decodes component section framing and custom section names', () {
      final component = Component.decode(_customSectionComponentBytes());

      expect(component.sections, hasLength(1));
      expect(component.imports, isEmpty);
      expect(component.exports, isEmpty);
      final section = component.sections.single;
      expect(section.id, 0);
      expect(section.offset, 8);
      expect(section.payloadOffset, 10);
      expect(section.payloadSize, 5);
      expect(section.customName, 'name');
    });

    test('decodes component imports', () {
      final component = Component.decode(_importComponentBytes());

      expect(component.imports, hasLength(1));
      expect(component.exports, isEmpty);
      final import = component.imports.single;
      expect(import.name, 'wasi:cli/run@0.3.0');
      expect(import.versionSuffix, isNull);
      expect(import.descriptor.kind, ComponentExternKind.function);
      expect(import.descriptor.typeIndex, 0);
    });

    test('decodes component names with version suffixes', () {
      final component = Component.decode(_versionedImportComponentBytes());

      final import = component.imports.single;
      expect(import.name, 'wasi:cli/run@0.3');
      expect(import.versionSuffix, '.0');
      expect(import.descriptor.kind, ComponentExternKind.function);
      expect(import.descriptor.typeIndex, 0);
    });

    test('compares normalized extern names within one scope', () {
      final bytes = _minimalFunctionComponentWithImports([
        _componentFunctionImport('foo-BAR'),
        _componentFunctionImport('FOOB-ar'),
        _componentFunctionImport('a:b/c@1.0.0'),
        _componentFunctionImport('a:b/c@2.0.0'),
      ]);
      expect(
        Component.decode(bytes).validate().single.message,
        contains(
          'import name FOOB-ar conflicts with previous import name foo-BAR',
        ),
      );
    });

    test('reports duplicate component import names', () {
      final errors = Component.decode(
        _duplicateImportNamesComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('import name a conflicts with previous import name a'),
      );

      final folded = Component.decode(
        _caseFoldedDuplicateImportNamesComponentBytes(),
      ).validate();
      expect(folded, hasLength(1));
      expect(
        folded.single.message,
        contains(
          'import name foo-BAR conflicts with previous import name foo-bar',
        ),
      );

      final versionedDuplicate = Component.decode(
        _versionedDuplicateImportNamesComponentBytes(),
      ).validate();
      expect(versionedDuplicate, hasLength(1));
      expect(
        versionedDuplicate.single.message,
        contains(
          'import name foo:bar/baz@1.2.0 conflicts with previous import name foo:bar/baz@1.0.0',
        ),
      );

      final structuredDuplicate = Component.decode(
        _structuredDuplicateImportNamesComponentBytes(),
      ).validate();
      expect(structuredDuplicate, hasLength(1));
      expect(
        structuredDuplicate.single.message,
        contains(
          'import name [method]foo.foo conflicts with previous import name foo',
        ),
      );
    });

    test('decodes value imports with direct value types', () {
      final component = Component.decode(_valueImportComponentBytes());

      final import = component.imports.single;
      expect(import.name, 'name');
      expect(import.descriptor.kind, ComponentExternKind.value);
      expect(import.descriptor.boundKind, ComponentExternBoundKind.valueType);
      expect(
        import.descriptor.valueType!.primitive,
        ComponentPrimitiveValueType.string,
      );
    });

    test('decodes modern 0x01 component import names', () {
      final component = Component.decode(_legacyPrefixedImportComponentBytes());

      final import = component.imports.single;
      expect(import.name, 'a');
      expect(import.versionSuffix, isNull);
      expect(import.descriptor.kind, ComponentExternKind.function);
      expect(import.descriptor.typeIndex, 0);
    });

    test('decodes component exports without explicit descriptors', () {
      final component = Component.decode(_exportComponentBytes());

      expect(component.imports, hasLength(1));
      expect(component.exports, hasLength(1));
      final export = component.exports.single;
      expect(export.name, 'host-func');
      expect(export.versionSuffix, isNull);
      expect(export.sort.kind, ComponentSortKind.function);
      expect(export.sort.index, 0);
      expect(export.descriptor, isNull);
    });

    test('decodes component exports with explicit descriptors', () {
      final component = Component.decode(_exportWithDescriptorComponentBytes());

      final export = component.exports.single;
      expect(export.name, 'host-func');
      expect(export.sort.kind, ComponentSortKind.function);
      expect(export.sort.index, 0);
      expect(export.descriptor, isNotNull);
      expect(export.descriptor!.kind, ComponentExternKind.function);
      expect(export.descriptor!.typeIndex, 0);
    });

    test('decodes nested components', () {
      final component = Component.decode(_nestedComponentBytes());

      expect(component.imports, isEmpty);
      expect(component.exports, isEmpty);
      expect(component.components, hasLength(1));
      final child = component.components.single;
      expect(child.sections.map((section) => section.id), [7, 10]);
      expect(child.imports.single.name, 'child-func');
      expect(
        child.imports.single.descriptor.kind,
        ComponentExternKind.function,
      );
      expect(child.imports.single.descriptor.typeIndex, 0);
    });

    test('validates unused Core definitions before running any start', () {
      // Change the exported function's index to one past the only function.
      final bytes = _coreModuleComponentBytes();
      bytes[bytes.length - 7] = 1;
      final component = Component.decode(bytes);
      expect(component.coreModuleCount, 1);
      final errors = component.validate();
      expect(errors, hasLength(1));
      expect(() => component.coreModuleAt(0), throwsA(isA<CompileError>()));
      expect(errors.single.path, 'coreModule[0]');
      expect(errors.single.message, contains('function'));
    });

    test('embedded modules support standalone public instantiation', () {
      final core = _coreModuleComponentBytes().sublist(10);
      final bytes = _componentBytes([
        _componentSection(1, [...core, 0, 3, 1, 0x78, 42]),
      ]);
      final component = Component.decode(bytes);
      bytes.fillRange(0, bytes.length, 0);
      final Module module = component.coreModuleAt(0);
      expect(component.coreModuleAt(0), same(module));
      expect(Module.customSections(module, 'x').single.asUint8List(), [42]);
      expect(Module.exports(module).single.name, 'run');
      final run = Instance(module).exports['run'] as FuncRef;
      expect(run([]), isNull);
    });

    test('decodes embedded core modules', () {
      final component = Component.decode(_coreModuleComponentBytes());

      final module = component.compiledCoreModule(0).module;
      expect(module.types, hasLength(1));
      expect(module.exports.single.name, 'run');
      expect(module.functionTypeIndices, [0]);
      expect(module.codes, hasLength(1));
      expect(
        () => module.codes.single.instructions[0] = 0,
        throwsUnsupportedError,
      );
      expect(() => module.codes.single.locals.clear(), throwsUnsupportedError);
    });

    test('decodes component core type sections', () {
      final component = Component.decode(_coreTypeComponentBytes());

      expect(component.coreTypes, hasLength(2));
      expect(component.coreTypes.first.kind, ComponentCoreTypeKind.function);

      final moduleType = component.coreTypes.last;
      expect(moduleType.kind, ComponentCoreTypeKind.module);
      expect(moduleType.declarations, hasLength(2));
      expect(
        moduleType.declarations.first.kind,
        ComponentCoreTypeDeclarationKind.type,
      );
      final export = moduleType.declarations.last;
      expect(export.kind, ComponentCoreTypeDeclarationKind.export);
      expect(export.name, 'run');
      expect(export.descriptor!.kind, ComponentCoreSortKind.function);
      expect(export.descriptor!.typeIndex, 0);
    });

    test('reports invalid core module type declaration indexes', () {
      final errors = Component.decode(
        _coreModuleTypeExportBeforeTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component core function type index'),
      );
    });

    test('reports duplicate core module type import and export names', () {
      final duplicateImport = Component.decode(
        _coreModuleTypeDuplicateImportComponentBytes(),
      ).validate();
      expect(duplicateImport, hasLength(1));
      expect(
        duplicateImport.single.message,
        contains('duplicate core module import name :a'),
      );

      final duplicateExport = Component.decode(
        _coreModuleTypeDuplicateExportComponentBytes(),
      ).validate();
      expect(duplicateExport, hasLength(1));
      expect(
        duplicateExport.single.message,
        contains('core module export name a already defined'),
      );
    });

    test('validates core module type declaration aliases', () {
      expect(
        Component.decode(_coreModuleTypeAliasComponentBytes()).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _coreModuleTypeAliasBeforeTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component core type index'),
      );
    });

    test('module type declarations require a complete Core recursive type', () {
      expect(
        () => Component.decode(_coreModuleTypeNestedModuleTypeComponentBytes()),
        throwsFormatException,
      );
    });

    test('decodes instantiated core instances', () {
      final component = Component.decode(
        _coreInstanceInstantiateComponentBytes(),
      );

      expect(component.coreInstances, hasLength(1));
      final instance = component.coreInstances.single;
      expect(instance.kind, ComponentCoreInstanceKind.instantiate);
      expect(instance.moduleIndex, 0);
      expect(instance.arguments, isEmpty);
    });

    test('decodes core instances with inline exports', () {
      final component = Component.decode(_coreInstanceInlineComponentBytes());

      expect(component.coreInstances, hasLength(2));
      final instance = component.coreInstances.last;
      expect(instance.kind, ComponentCoreInstanceKind.inlineExports);
      expect(instance.exports, hasLength(1));
      expect(instance.exports.single.name, 'mem');
      expect(instance.exports.single.sort.kind, ComponentCoreSortKind.memory);
      expect(instance.exports.single.sort.index, 0);
    });

    test('decodes core instantiation arguments', () {
      final component = Component.decode(_coreInstanceArgumentComponentBytes());

      final instance = component.coreInstances.single;
      expect(instance.kind, ComponentCoreInstanceKind.instantiate);
      expect(instance.moduleIndex, 0);
      expect(instance.arguments, hasLength(1));
      expect(instance.arguments.single.name, 'dep');
      expect(instance.arguments.single.instanceIndex, 0);
    });

    test('decodes inline component instances', () {
      final component = Component.decode(_inlineInstanceComponentBytes());

      expect(component.instances, hasLength(1));
      final instance = component.instances.single;
      expect(instance.kind, ComponentInstanceKind.inlineExports);
      expect(instance.exports, hasLength(1));
      expect(instance.exports.single.name, 'f');
      expect(instance.exports.single.sort.kind, ComponentSortKind.function);
      expect(instance.exports.single.sort.index, 0);
    });

    test('decodes component instantiation arguments', () {
      final component = Component.decode(_instantiateInstanceComponentBytes());

      expect(component.components, hasLength(1));
      expect(component.instances, hasLength(2));
      final instance = component.instances.last;
      expect(instance.kind, ComponentInstanceKind.instantiate);
      expect(instance.componentIndex, 0);
      expect(instance.arguments, hasLength(1));
      expect(instance.arguments.single.name, 'dep');
      expect(instance.arguments.single.sort.kind, ComponentSortKind.instance);
      expect(instance.arguments.single.sort.index, 0);
    });

    test('decodes component export aliases', () {
      final component = Component.decode(_exportAliasComponentBytes());

      expect(component.aliases, hasLength(1));
      final alias = component.aliases.single;
      expect(alias.sort.kind, ComponentSortKind.function);
      expect(alias.target.kind, ComponentAliasTargetKind.export);
      expect(alias.target.instanceIndex, 0);
      expect(alias.target.name, 'f');
    });

    test('decodes core export aliases', () {
      final component = Component.decode(_coreExportAliasComponentBytes());

      expect(component.aliases, hasLength(1));
      final alias = component.aliases.single;
      expect(alias.sort.kind, ComponentSortKind.core);
      expect(alias.sort.coreKind, ComponentCoreSortKind.memory);
      expect(alias.target.kind, ComponentAliasTargetKind.coreExport);
      expect(alias.target.coreInstanceIndex, 0);
      expect(alias.target.name, 'mem');
    });

    test('decodes core tag export aliases', () {
      final component = Component.decode(_coreTagExportAliasComponentBytes());

      final alias = component.aliases.single;
      expect(alias.sort.kind, ComponentSortKind.core);
      expect(alias.sort.coreKind, ComponentCoreSortKind.tag);
      expect(alias.target.kind, ComponentAliasTargetKind.coreExport);
      expect(alias.target.coreInstanceIndex, 0);
      expect(alias.target.name, 'e');
    });

    test('decodes outer aliases in nested components', () {
      final component = Component.decode(_outerAliasComponentBytes());

      expect(component.components, hasLength(2));
      expect(component.validate(), isEmpty);
      final child = component.components.last;
      expect(child.aliases, hasLength(1));
      final alias = child.aliases.single;
      expect(alias.sort.kind, ComponentSortKind.component);
      expect(alias.target.kind, ComponentAliasTargetKind.outer);
      expect(alias.target.componentDepth, 1);
      expect(alias.target.index, 0);
    });

    test('reports invalid outer alias component indexes', () {
      final errors = Component.decode(
        _outerAliasComponentIndexOutOfRangeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.path, 'component[1].alias[0].target');
      expect(
        errors.single.message,
        contains('Unknown Wasm component outer alias component index'),
      );
    });

    test('validates outer type aliases before nested component imports', () {
      expect(
        Component.decode(_outerTypeAliasImportComponentBytes()).validate(),
        isEmpty,
      );
    });

    test('decodes canonical lift and lower definitions', () {
      final component = Component.decode(_canonicalLiftLowerComponentBytes());

      expect(component.canonicalDefinitions, hasLength(2));
      final lift = component.canonicalDefinitions.first;
      expect(lift.kind, ComponentCanonicalKind.lift);
      expect(lift.coreFunctionIndex, 0);
      expect(lift.typeIndex, 0);
      expect(lift.options, hasLength(1));
      expect(lift.options.single.kind, ComponentCanonicalOptionKind.memory);
      expect(lift.options.single.index, 0);

      final lower = component.canonicalDefinitions.last;
      expect(lower.kind, ComponentCanonicalKind.lower);
      expect(lower.functionIndex, 0);
      expect(lower.options, isEmpty);
    });

    test('decodes current canonical thread scheduling opcodes', () {
      final definitions = Component.decode(
        _canonicalThreadSchedulingComponentBytes(),
      ).canonicalDefinitions;

      expect(definitions.map((definition) => definition.kind), [
        ComponentCanonicalKind.threadResumeLater,
        ComponentCanonicalKind.threadSuspend,
        ComponentCanonicalKind.threadSuspendThenResume,
        ComponentCanonicalKind.threadYieldThenResume,
        ComponentCanonicalKind.threadSuspendThenPromote,
        ComponentCanonicalKind.threadYieldThenPromote,
      ]);
    });

    test('rejects nonzero reserved canonical immediates', () {
      for (final kind in [0x0c, 0x20, 0x21, 0x29, 0x2a, 0x2b, 0x2c, 0x2d]) {
        final bytes = _componentBytes([
          _componentSection(0x08, [
            1,
            kind,
            1,
            if (kind == 0x20 || kind == 0x21) 0,
          ]),
        ]);
        expect(
          () => Component.decode(bytes),
          throwsFormatException,
          reason: 'opcode $kind',
        );
      }
    });

    test('rejects removed asynchronous resource types while decoding', () {
      final bytes = _componentWithSingleTypeDefinitionBytes([0x3e, 0x7f, 0, 0]);
      expect(() => Component.decode(bytes), throwsFormatException);
    });

    test('decodes component type definitions', () {
      final component = Component.decode(_typeDefinitionsComponentBytes());

      expect(component.typeDefinitions, hasLength(5));
      final tuple = component.typeDefinitions[0].definedValue!;
      expect(tuple.kind, ComponentDefinedValueTypeKind.tuple);
      expect(tuple.types.map((type) => type.primitive), [
        ComponentPrimitiveValueType.u8,
        ComponentPrimitiveValueType.u32,
      ]);

      final function = component.typeDefinitions[1].function!;
      expect(function.params.single.label, 'x');
      expect(
        function.params.single.type.primitive,
        ComponentPrimitiveValueType.string,
      );
      expect(function.result!.typeIndex, 0);

      final record = component.typeDefinitions[2].definedValue!;
      expect(record.kind, ComponentDefinedValueTypeKind.record);
      expect(record.fields.map((field) => field.label), ['a', 'b']);

      final variant = component.typeDefinitions[3].definedValue!;
      expect(variant.kind, ComponentDefinedValueTypeKind.variant);
      expect(variant.cases.map((case_) => case_.label), ['a', 'b']);

      final resource = component.typeDefinitions[4].resource!;
      expect(resource.representationTypeCode, 0x7f);
      expect(resource.destructorFunctionIndex, isNull);
    });

    test('decodes component and instance type declarations', () {
      final component = Component.decode(
        _componentInstanceTypesComponentBytes(),
      );

      expect(component.typeDefinitions, hasLength(2));
      final instance = component.typeDefinitions.first.instance!;
      expect(instance.declarations, hasLength(2));
      expect(
        instance.declarations.first.kind,
        ComponentTypeDeclarationKind.type,
      );
      final instanceExport = instance.declarations.last.export!;
      expect(instanceExport.name, 'a');
      expect(instanceExport.descriptor.kind, ComponentExternKind.function);

      final componentType = component.typeDefinitions.last.component!;
      expect(componentType.declarations, hasLength(4));
      expect(
        componentType.declarations.first.kind,
        ComponentTypeDeclarationKind.type,
      );
      final componentImport = componentType.declarations[1].import!;
      expect(componentImport.name, 'a');
      expect(componentImport.descriptor.kind, ComponentExternKind.function);
      final componentExport = componentType.declarations.last.export!;
      expect(componentExport.name, 'b');
      expect(componentExport.descriptor.kind, ComponentExternKind.function);
    });

    test('reports duplicate component type import names', () {
      final errors = Component.decode(
        _duplicateTypeDeclarationImportNamesComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('import name a conflicts with previous import name a'),
      );

      final folded = Component.decode(
        _caseFoldedDuplicateTypeDeclarationImportNamesComponentBytes(),
      ).validate();
      expect(folded, hasLength(1));
      expect(
        folded.single.message,
        contains(
          'import name foo-BAR conflicts with previous import name foo-bar',
        ),
      );

      final versionedDuplicate = Component.decode(
        _versionedDuplicateTypeDeclarationImportNamesComponentBytes(),
      ).validate();
      expect(versionedDuplicate, hasLength(1));
      expect(
        versionedDuplicate.single.message,
        contains(
          'import name foo:bar/baz@1.2.0 conflicts with previous import name foo:bar/baz@1.0.0',
        ),
      );

      final structuredDuplicate = Component.decode(
        _structuredDuplicateTypeDeclarationImportNamesComponentBytes(),
      ).validate();
      expect(structuredDuplicate, hasLength(1));
      expect(
        structuredDuplicate.single.message,
        contains(
          'import name [method]foo.foo conflicts with previous import name foo',
        ),
      );
    });

    test('reports invalid component type declaration indexes', () {
      final errors = Component.decode(
        _typeDeclarationExportBeforeTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component function type index'),
      );
    });

    test('validates local component type declaration value indexes', () {
      expect(
        Component.decode(
          _typeDeclarationLocalValueTypeComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('validates resource imports introduced by type declarations', () {
      expect(
        Component.decode(
          _typeDeclarationResourceImportComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('validates local core module type declaration indexes', () {
      expect(
        Component.decode(
          _typeDeclarationLocalCoreModuleImportComponentBytes(),
        ).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _typeDeclarationCoreModuleImportBeforeCoreTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component core module type index'),
      );
    });

    test('validates local type declaration aliases', () {
      expect(
        Component.decode(
          _typeDeclarationLocalTypeAliasComponentBytes(),
        ).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _typeDeclarationAliasBeforeTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component type index'),
      );
    });

    test('validates nested type declaration outer aliases', () {
      expect(
        Component.decode(
          _typeDeclarationNestedOuterAliasComponentBytes(),
        ).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _typeDeclarationOuterAliasDepthOutOfRangeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component type scope'),
      );
    });

    test(
      'validates type declaration aliases to containing component types',
      () {
        expect(
          Component.decode(
            _typeDeclarationContainingComponentOuterAliasComponentBytes(),
          ).validate(),
          isEmpty,
        );
      },
    );

    test('allows resource aliases across type declaration boundaries', () {
      expect(
        Component.decode(
          _typeDeclarationOuterResourceAliasComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('rejects resource aliases across nested component boundaries', () {
      for (final bytes in [
        _nestedComponentOuterResourceAliasComponentBytes(),
        _nestedComponentScopedResourceAliasComponentBytes(),
        _grandchildComponentOuterResourceAliasComponentBytes(),
        _nestedComponentTypeOuterResourceAliasComponentBytes(),
      ]) {
        final errors = Component.decode(bytes).validate();

        expect(errors, hasLength(1));
        expect(
          errors.single.message,
          contains('cannot alias resource-containing types'),
        );
      }
    });

    test('validating a child retains the resource identity of outer types', () {
      final parent = Component.decode(
        _nestedComponentScopedResourceAliasComponentBytes(),
      );
      final child = parent.nestedComponentInContext(0);
      final error = child.validate().single;
      expect(error.message, contains('cannot alias resource-containing types'));
      expect(parent.validate().single.path, 'component[0].${error.path}');
    });

    test('resolves actual component scopes through nested type aliases', () {
      expect(
        Component.decode(
          _nestedComponentTypeOuterPureAliasComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('reports out-of-range nested component type aliases', () {
      final errors = Component.decode(
        _nestedComponentOuterTypeAliasOutOfRangeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component outer alias type index'),
      );
    });

    test('resolves outer alias resources in the defining type scope', () {
      expect(
        Component.decode(
          _typeDeclarationOuterAliasScopedReferencesComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('preserves defining scopes through nested component aliases', () {
      expect(
        Component.decode(
          _nestedComponentOuterAliasScopedReferencesComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('rejects function outer aliases while decoding', () {
      expect(
        () => Component.decode(_typeDeclarationFunctionAliasComponentBytes()),
        throwsFormatException,
      );
    });

    test('does not introduce function type indexes from exports', () {
      final errors = Component.decode(
        _typeDeclarationFunctionExportDoesNotIntroduceTypeComponentBytes(),
      ).validate();
      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component function type index'),
      );

      final foldedDuplicate = Component.decode(
        _caseFoldedDuplicateTypeDeclarationExportNamesComponentBytes(),
      ).validate();
      expect(foldedDuplicate, hasLength(1));
      expect(
        foldedDuplicate.single.message,
        contains(
          'export name foo-BAR conflicts with previous export name foo-bar',
        ),
      );

      final versionedDuplicate = Component.decode(
        _versionedDuplicateTypeDeclarationExportNamesComponentBytes(),
      ).validate();
      expect(versionedDuplicate, hasLength(1));
      expect(
        versionedDuplicate.single.message,
        contains(
          'export name foo:bar/baz@1.2.0 conflicts with previous export name foo:bar/baz@1.0.0',
        ),
      );

      final structuredDuplicate = Component.decode(
        _structuredDuplicateTypeDeclarationExportNamesComponentBytes(),
      ).validate();
      expect(structuredDuplicate, hasLength(1));
      expect(
        structuredDuplicate.single.message,
        contains(
          'export name [method]foo.foo conflicts with previous export name foo',
        ),
      );
    });

    test('does not introduce component type indexes from exports', () {
      final component = Component.decode(
        _typeDeclarationComponentExportDoesNotIntroduceTypeComponentBytes(),
      ).validate();
      expect(component, hasLength(1));
      expect(
        component.single.message,
        contains('Unknown Wasm component component type index'),
      );

      final instance = Component.decode(
        _typeDeclarationInstanceExportDoesNotIntroduceTypeComponentBytes(),
      ).validate();
      expect(instance, hasLength(1));
      expect(
        instance.single.message,
        contains('Unknown Wasm component instance type index'),
      );
    });

    test('validates equality type indexes introduced by exports', () {
      expect(
        Component.decode(
          _typeDeclarationExportIntroducesEqualityTypeComponentBytes(),
        ).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _typeDeclarationEqualityTypeExportBeforeTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component type index'),
      );
    });

    test('validates fresh resource types introduced by exports', () {
      expect(
        Component.decode(
          _typeDeclarationExportIntroducesResourceTypeComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('rejects direct resource type declarations in component types', () {
      final errors = Component.decode(
        _typeDeclarationDirectResourceTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.message, contains('cannot define resource types'));
    });

    test('decodes component starts', () {
      final component = Component.decode(_startComponentBytes());

      expect(component.starts, hasLength(1));
      final start = component.starts.single;
      expect(start.functionIndex, 0);
      expect(start.arguments, isEmpty);
      expect(start.resultCount, 1);
    });

    test('decodes component start value arguments', () {
      final component = Component.decode(_startArgumentsComponentBytes());

      final start = component.starts.single;
      expect(start.functionIndex, 3);
      expect(start.arguments, [1, 2]);
      expect(start.resultCount, 4);
    });

    test('decodes component value definitions', () {
      final component = Component.decode(_valueDefinitionsComponentBytes());

      expect(component.valueDefinitions, hasLength(3));
      final boolean = component.valueDefinitions[0];
      expect(boolean.type.primitive, ComponentPrimitiveValueType.boolean);
      expect(boolean.value.kind, ComponentValueDataKind.boolean);
      expect(boolean.value.boolean, isTrue);

      final integer = component.valueDefinitions[1];
      expect(integer.type.primitive, ComponentPrimitiveValueType.u32);
      expect(integer.value.kind, ComponentValueDataKind.integer);
      expect(integer.value.integer, 3);

      final string = component.valueDefinitions[2];
      expect(string.type.primitive, ComponentPrimitiveValueType.string);
      expect(string.value.kind, ComponentValueDataKind.string);
      expect(string.value.string, 'hi');
    });

    test('resolves type-indexed component value definitions', () {
      final component = Component.decode(
        _typedValueDefinitionsComponentBytes(),
      );

      final value = component.valueDefinitions.single;
      expect(value.type.typeIndex, 0);
      expect(value.value.kind, ComponentValueDataKind.tuple);
      expect(value.value.items.map((item) => item.integer), [5, 0x1234]);
    });

    test('decodes variable-size typed component values', () {
      final component = Component.decode(
        _variableSizeValueDefinitionsComponentBytes(),
      );

      final value = component.valueDefinitions.single;
      expect(value.value.kind, ComponentValueDataKind.tuple);
      expect(value.value.items[0].integer, 5);
      expect(value.value.items[1].string, 'hi');
    });

    test('decodes fixed-list component value definitions', () {
      final component = Component.decode(
        _fixedListValueDefinitionsComponentBytes(),
      );

      final value = component.valueDefinitions.single;
      expect(value.value.kind, ComponentValueDataKind.fixedList);
      expect(value.value.items.map((item) => item.integer), [1, 2, 3]);
    });

    test('decodes enum and flags component value definitions', () {
      final component = Component.decode(
        _enumFlagsValueDefinitionsComponentBytes(),
      );

      final enumValue = component.valueDefinitions[0].value;
      expect(enumValue.kind, ComponentValueDataKind.enumeration);
      expect(enumValue.index, 2);
      expect(enumValue.label, 'c');

      final flagsValue = component.valueDefinitions[1].value;
      expect(flagsValue.kind, ComponentValueDataKind.flags);
      expect(flagsValue.labels, ['a', 'c']);
    });

    test('decodes option and result component value definitions', () {
      final component = Component.decode(
        _optionResultValueDefinitionsComponentBytes(),
      );

      final optionValue = component.valueDefinitions[0].value;
      expect(optionValue.kind, ComponentValueDataKind.option);
      expect(optionValue.isSome, isTrue);
      expect(optionValue.associatedValue!.string, 'hi');

      final okValue = component.valueDefinitions[1].value;
      expect(okValue.kind, ComponentValueDataKind.result);
      expect(okValue.isOk, isTrue);
      expect(okValue.associatedValue!.integer, 7);

      final errorValue = component.valueDefinitions[2].value;
      expect(errorValue.kind, ComponentValueDataKind.result);
      expect(errorValue.isOk, isFalse);
      expect(errorValue.associatedValue!.string, 'no');
    });

    test('decodes variant component value definitions', () {
      final component = Component.decode(
        _variantValueDefinitionsComponentBytes(),
      );

      final value = component.valueDefinitions.single.value;
      expect(value.kind, ComponentValueDataKind.variant);
      expect(value.index, 1);
      expect(value.label, 'num');
      expect(value.associatedValue!.integer, 9);
    });

    test('reports duplicate component defined value type labels', () {
      final invalidTypes = <Uint8List>[
        _duplicateRecordLabelsTypeComponentBytes(),
        _duplicateVariantLabelsTypeComponentBytes(),
        _duplicateFlagsLabelsTypeComponentBytes(),
        _duplicateEnumLabelsTypeComponentBytes(),
      ];

      for (final bytes in invalidTypes) {
        final errors = Component.decode(bytes).validate();
        expect(errors, hasLength(1));
        expect(errors.single.message, contains('Duplicate Wasm component'));
      }
    });

    test('reports empty component defined value type bodies', () {
      final invalidTypes = <(Uint8List, String)>[
        (
          _emptyRecordTypeComponentBytes(),
          'record type must have at least one field',
        ),
        (
          _emptyVariantTypeComponentBytes(),
          'variant type must have at least one case',
        ),
        (
          _emptyFlagsTypeComponentBytes(),
          'flags type must have at least one entry',
        ),
        (
          _emptyEnumTypeComponentBytes(),
          'enum type must have at least one variant',
        ),
        (
          _emptyTupleTypeComponentBytes(),
          'tuple type must have at least one type',
        ),
      ];

      for (final (bytes, message) in invalidTypes) {
        final errors = Component.decode(bytes).validate();
        expect(errors, hasLength(1));
        expect(errors.single.message, contains(message));
      }
    });

    test('reports too many component flags entries', () {
      final errors = Component.decode(
        _tooManyFlagsTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.message, contains('cannot have more than 32 flags'));
    });

    test('reports empty component function parameter names', () {
      final errors = Component.decode(
        _emptyFunctionParameterNameTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('function parameter name cannot be empty'),
      );
    });

    test('reports conflicting component function parameter names', () {
      final errors = Component.decode(
        _conflictingFunctionParameterNamesTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains(
          'function parameter name FOO conflicts with previous parameter name foo',
        ),
      );
    });

    test('reports invalid component value type indexes', () {
      final wrongSort = Component.decode(
        _functionResultWrongSortTypeIndexComponentBytes(),
      ).validate();
      expect(wrongSort, hasLength(1));
      expect(
        wrongSort.single.message,
        contains('does not refer to a value type'),
      );

      final outOfRange = Component.decode(
        _listElementOutOfRangeTypeIndexComponentBytes(),
      ).validate();
      expect(outOfRange, hasLength(1));
      expect(
        outOfRange.single.message,
        contains('Unknown Wasm component value type index'),
      );
    });

    test('reports invalid component value definition type indexes', () {
      final wrongSort = Component.decode(
        _valueDefinitionWrongSortTypeIndexComponentBytes(),
      ).validate();
      expect(wrongSort, hasLength(1));
      expect(
        wrongSort.single.message,
        contains('does not refer to a value type'),
      );

      final outOfRange = Component.decode(
        _valueDefinitionOutOfRangeTypeIndexComponentBytes(),
      ).validate();
      expect(outOfRange, hasLength(1));
      expect(
        outOfRange.single.message,
        contains('Unknown Wasm component value type index'),
      );
    });

    test('reports invalid component resource type indexes', () {
      expect(
        Component.decode(_ownedResourceTypeComponentBytes()).validate(),
        isEmpty,
      );
      expect(
        Component.decode(
          _resourceDestructorFunctionComponentBytes(),
        ).validate().map((error) => error.message),
        contains(contains('Unknown Wasm component core function index')),
      );
      final externrefRepresentation = Component.decode(
        _resourceExternrefRepresentationTypeComponentBytes(),
      ).validate();
      expect(externrefRepresentation, hasLength(1));
      expect(
        externrefRepresentation.single.message,
        contains('resource representation type'),
      );

      final refEqRepresentation = Component.decode(
        _resourceRefEqRepresentationTypeComponentBytes(),
      );
      final refEqErrors = refEqRepresentation.validate();
      expect(refEqErrors, hasLength(1));
      expect(
        refEqErrors.single.message,
        contains('resource representation type'),
      );
      expect(
        refEqRepresentation
            .typeDefinitions
            .single
            .resource!
            .representationTypeCode,
        0x64,
      );

      expect(
        () => Component.decode(
          _resourceInvalidRepresentationTypeComponentBytes(),
        ),
        throwsFormatException,
      );

      final wrongSort = Component.decode(
        _ownedWrongSortTypeIndexComponentBytes(),
      ).validate();
      expect(wrongSort, hasLength(1));
      expect(
        wrongSort.single.message,
        contains('does not refer to a resource type'),
      );

      final outOfRange = Component.decode(
        _borrowedOutOfRangeTypeIndexComponentBytes(),
      ).validate();
      expect(outOfRange, hasLength(1));
      expect(
        outOfRange.single.message,
        contains('Unknown Wasm component resource type index'),
      );

      final invalidDestructor = Component.decode(
        _resourceDestructorOutOfRangeFunctionComponentBytes(),
      ).validate();
      expect(invalidDestructor, hasLength(1));
      expect(
        invalidDestructor.single.message,
        contains('Unknown Wasm component core function index'),
      );
    });

    test('reports invalid component import descriptor type indexes', () {
      expect(Component.decode(_importComponentBytes()).validate(), isEmpty);

      final wrongSort = Component.decode(
        _functionImportWrongSortTypeIndexComponentBytes(),
      ).validate();
      expect(wrongSort, hasLength(1));
      expect(
        wrongSort.single.message,
        contains('does not refer to a function type'),
      );

      final invalidValueType = Component.decode(
        _valueImportOutOfRangeTypeIndexComponentBytes(),
      ).validate();
      expect(invalidValueType, hasLength(1));
      expect(
        invalidValueType.single.message,
        contains('Unknown Wasm component value type index'),
      );
    });

    test('validates component export sort indexes in definition order', () {
      expect(Component.decode(_exportComponentBytes()).validate(), isEmpty);
      expect(
        Component.decode(_exportFunctionAliasComponentBytes()).validate(),
        isEmpty,
      );
      expect(
        Component.decode(_exportTypeAliasImportComponentBytes()).validate(),
        isEmpty,
      );

      final beforeDefinition = Component.decode(
        _exportFunctionBeforeDefinitionComponentBytes(),
      ).validate();
      expect(beforeDefinition, hasLength(1));
      expect(
        beforeDefinition.single.message,
        contains('Unknown Wasm component function index'),
      );

      final valueBeforeDefinition = Component.decode(
        _exportValueBeforeDefinitionComponentBytes(),
      ).validate();
      expect(valueBeforeDefinition, hasLength(1));
      expect(
        valueBeforeDefinition.single.message,
        contains('Unknown Wasm component value index'),
      );

      final duplicateName = Component.decode(
        _duplicateExportNamesComponentBytes(),
      ).validate();
      expect(duplicateName, hasLength(1));
      expect(
        duplicateName.single.message,
        contains('export name host-func conflicts with previous export name'),
      );

      final foldedDuplicateName = Component.decode(
        _caseFoldedDuplicateExportNamesComponentBytes(),
      ).validate();
      expect(foldedDuplicateName, hasLength(1));
      expect(
        foldedDuplicateName.single.message,
        contains(
          'export name foo-BAR conflicts with previous export name foo-bar',
        ),
      );

      final versionedDuplicateName = Component.decode(
        _versionedDuplicateExportNamesComponentBytes(),
      ).validate();
      expect(versionedDuplicateName, hasLength(1));
      expect(
        versionedDuplicateName.single.message,
        contains(
          'export name foo:bar/baz@1.2.0 conflicts with previous export name foo:bar/baz@1.0.0',
        ),
      );

      final structuredDuplicateName = Component.decode(
        _structuredDuplicateExportNamesComponentBytes(),
      ).validate();
      expect(structuredDuplicateName, hasLength(1));
      expect(
        structuredDuplicateName.single.message,
        contains(
          'export name [method]foo.foo conflicts with previous export name foo',
        ),
      );
    });

    test('reports value import equality indexes before definition', () {
      final errors = Component.decode(
        _valueImportEqualityBeforeDefinitionComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component value index'),
      );
    });

    test('reports component value consumption errors', () {
      expect(
        Component.decode(_valueImportExportComponentBytes()).validate(),
        isEmpty,
      );

      final unconsumed = Component.decode(
        _valueImportComponentBytes(),
      ).validate();
      expect(unconsumed, hasLength(1));
      expect(unconsumed.single.message, contains('was not consumed'));

      final duplicate = Component.decode(
        _valueImportDuplicateExportComponentBytes(),
      ).validate();
      expect(duplicate, hasLength(1));
      expect(duplicate.single.message, contains('already consumed'));
    });

    test('validates component instantiation indexes and value arguments', () {
      expect(
        Component.decode(_instantiateValueArgumentComponentBytes()).validate(),
        isEmpty,
      );

      final beforeDefinition = Component.decode(
        _instantiateComponentBeforeDefinitionComponentBytes(),
      ).validate();
      expect(beforeDefinition, hasLength(1));
      expect(
        beforeDefinition.single.message,
        contains('Unknown Wasm component component index'),
      );

      final missingCoreArgument = Component.decode(
        _instantiateMissingCoreArgumentComponentBytes(),
      ).validate();
      expect(
        missingCoreArgument.map((error) => error.message),
        contains(contains('Unknown Wasm component core memory index')),
      );

      final duplicate = Component.decode(
        _instantiateDuplicateValueArgumentComponentBytes(),
      ).validate();
      expect(
        duplicate.map((error) => error.message),
        contains(contains('already consumed')),
      );

      final duplicateName = Component.decode(
        _instantiateDuplicateArgumentNameComponentBytes(),
      ).validate();
      expect(
        duplicateName.map((error) => error.message),
        contains(
          contains('Duplicate Wasm component instantiation argument name'),
        ),
      );

      final mismatchedImportArgument = Component.decode(
        _instantiateMismatchedImportArgumentComponentBytes(),
      ).validate();
      expect(
        mismatchedImportArgument.map((error) => error.message),
        isNot(
          contains(
            contains('Unknown Wasm component instantiation argument "other"'),
          ),
        ),
      );
      expect(
        mismatchedImportArgument.map((error) => error.message),
        contains(
          contains(
            'Missing Wasm component instantiation argument for import "need"',
          ),
        ),
      );

      final wrongImportSort = Component.decode(
        _instantiateWrongSortArgumentComponentBytes(),
      ).validate();
      expect(
        wrongImportSort.map((error) => error.message),
        contains(contains('has sort component but import expects function')),
      );

      final duplicateInlineExportName = Component.decode(
        _inlineInstanceDuplicateExportNameComponentBytes(),
      ).validate();
      expect(duplicateInlineExportName, hasLength(1));
      expect(
        duplicateInlineExportName.single.message,
        contains('Duplicate Wasm component inline export name'),
      );

      final versionedDuplicateInlineExportName = Component.decode(
        _inlineInstanceVersionedDuplicateExportNameComponentBytes(),
      ).validate();
      expect(versionedDuplicateInlineExportName, hasLength(1));
      expect(
        versionedDuplicateInlineExportName.single.message,
        contains(
          'inline export name "foo:bar/baz@1.2.0" conflicts with "foo:bar/baz@1.0.0"',
        ),
      );

      final structuredDuplicateInlineExportName = Component.decode(
        _inlineInstanceStructuredDuplicateExportNameComponentBytes(),
      ).validate();
      expect(structuredDuplicateInlineExportName, hasLength(1));
      expect(
        structuredDuplicateInlineExportName.single.message,
        contains('inline export name "[method]foo.foo" conflicts with "foo"'),
      );
    });

    test('validates core instance indexes in definition order', () {
      expect(
        Component.decode(_coreInstanceInstantiateComponentBytes()).validate(),
        isEmpty,
      );
      expect(
        Component.decode(_coreInstanceInlineComponentBytes()).validate(),
        isEmpty,
      );
      expect(
        Component.decode(
          _coreModuleExportAliasInstantiateComponentBytes(),
        ).validate(),
        isEmpty,
      );

      final beforeModule = Component.decode(
        _coreInstanceBeforeModuleComponentBytes(),
      ).validate();
      expect(beforeModule, hasLength(1));
      expect(
        beforeModule.single.message,
        contains('Unknown Wasm component core module index'),
      );

      final undefinedArgument = Component.decode(
        _coreInstanceUndefinedArgumentComponentBytes(),
      ).validate();
      expect(undefinedArgument, hasLength(1));
      expect(
        undefinedArgument.single.message,
        contains('Unknown Wasm component core instance index'),
      );

      final undefinedInlineExport = Component.decode(
        _coreInlineInstanceUndefinedMemoryComponentBytes(),
      ).validate();
      expect(undefinedInlineExport, hasLength(1));
      expect(
        undefinedInlineExport.single.message,
        contains('Unknown Wasm component core memory index'),
      );

      final duplicateArgumentName = Component.decode(
        _coreInstanceDuplicateArgumentNameComponentBytes(),
      ).validate();
      expect(duplicateArgumentName, hasLength(1));
      expect(
        duplicateArgumentName.single.message,
        contains('Duplicate Wasm component core instantiation argument name'),
      );

      final duplicateInlineExportName = Component.decode(
        _coreInstanceDuplicateInlineExportNameComponentBytes(),
      ).validate();
      expect(duplicateInlineExportName, hasLength(1));
      expect(
        duplicateInlineExportName.single.message,
        contains('Duplicate Wasm component core inline export name'),
      );
    });

    test('reports invalid canonical result value type indexes', () {
      final errors = Component.decode(
        _canonicalResultOutOfRangeTypeIndexComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(
        errors.single.message,
        contains('Unknown Wasm component value type index'),
      );
    });

    test('reports invalid canonical resource type indexes', () {
      expect(
        Component.decode(_canonicalResourceTypeComponentBytes()).validate(),
        isEmpty,
      );
      for (final bytes in [
        _importedResourceCanonicalProgramComponentBytes(),
        _instantiatedComponentResourceAliasCanonicalProgramComponentBytes(),
      ]) {
        final errors = Component.decode(bytes).validate();
        expect(errors, hasLength(2));
        expect(
          errors.map((error) => error.message),
          everyElement(contains('requires a locally-defined resource type')),
        );
      }
      expect(
        Component.decode(
          _aliasedInstanceResourceCanonicalProgramComponentBytes(),
        ).validate(),
        isEmpty,
      );

      final wrongSort = Component.decode(
        _canonicalResourceWrongSortTypeIndexComponentBytes(),
      ).validate();
      expect(wrongSort, hasLength(1));
      expect(
        wrongSort.single.message,
        contains('does not refer to a resource type'),
      );

      final outOfRange = Component.decode(
        _canonicalResourceOutOfRangeTypeIndexComponentBytes(),
      ).validate();
      expect(outOfRange, hasLength(1));
      expect(
        outOfRange.single.message,
        contains('Unknown Wasm component resource type index'),
      );
    });

    test('counts canonical builtins in the core function index space', () {
      expect(
        Component.decode(
          _canonicalResourceCoreFunctionComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('validates types against the materialized type index space', () {
      expect(
        Component.decode(_materializedTypeAliasComponentBytes()).validate(),
        isEmpty,
      );
    });

    test('materializes nested instance type index spaces', () {
      expect(
        Component.decode(
          _nestedMaterializedTypeAliasComponentBytes(),
        ).validate(),
        isEmpty,
      );
    });

    test('reports invalid canonical lift function type indexes', () {
      final wrongSort = Component.decode(
        _canonicalLiftWrongSortTypeIndexComponentBytes(),
      ).validate();
      expect(
        wrongSort.any(
          (error) =>
              error.message.contains('does not refer to a function type'),
        ),
        isTrue,
      );

      final outOfRange = Component.decode(
        _canonicalLiftOutOfRangeTypeIndexComponentBytes(),
      ).validate();
      expect(
        outOfRange.any(
          (error) => error.message.contains(
            'Unknown Wasm component function type index',
          ),
        ),
        isTrue,
      );
    });

    test('reports duplicate and conflicting canonical options', () {
      final conflictingStringEncoding = Component.decode(
        _canonicalConflictingStringEncodingComponentBytes(),
      ).validate();
      expect(
        conflictingStringEncoding.any(
          (error) => error.message.contains(
            'Conflicting Wasm component canonical string encoding option',
          ),
        ),
        isTrue,
      );

      final duplicateMemory = Component.decode(
        _canonicalDuplicateMemoryOptionComponentBytes(),
      ).validate();
      expect(
        duplicateMemory.any(
          (error) => error.message.contains(
            'Duplicate Wasm component canonical option',
          ),
        ),
        isTrue,
      );
    });

    test('validates canonical option placements', () {
      final lower = Component.decode(
        _canonicalLowerWithPostReturnComponentBytes(),
      ).validate();

      expect(
        lower.any(
          (error) => error.message.contains(
            'canon lower cannot use postReturn option',
          ),
        ),
        isTrue,
      );

      final streamRead = Component.decode(
        _canonicalStreamReadWithAsyncComponentBytes(),
      );

      expect(streamRead.validate(), isEmpty);
      expect(streamRead.canonicalDefinitions.single.isAsync, isTrue);

      final asyncPostReturn = Component.decode(
        _canonicalAsyncLiftWithPostReturnComponentBytes(),
      ).validate();
      expect(
        asyncPostReturn.map((error) => error.message),
        contains(contains('cannot use async with postReturn option')),
      );
    });

    test('decodes async stream and future copy options', () {
      final cases = <(String, int, int, ComponentCanonicalKind)>[
        ('stream.read', 0x66, 0x0f, ComponentCanonicalKind.streamRead),
        ('stream.write', 0x66, 0x10, ComponentCanonicalKind.streamWrite),
        ('future.read', 0x65, 0x16, ComponentCanonicalKind.futureRead),
        ('future.write', 0x65, 0x17, ComponentCanonicalKind.futureWrite),
      ];

      for (final (name, typeLead, opcode, kind) in cases) {
        final component = Component.decode(
          _canonicalAsyncCopyComponentBytes(typeLead, opcode),
        );

        expect(component.validate(), isEmpty, reason: name);
        expect(component.canonicalDefinitions.single.kind, kind, reason: name);
        expect(
          component.canonicalDefinitions.single.isAsync,
          isTrue,
          reason: name,
        );
      }
    });

    test('validates stream and future dynamic copy options by direction', () {
      final streamReadWithRealloc = Component.decode(
        _canonicalStreamReadWithReallocComponentBytes(),
      ).validate();
      expect(streamReadWithRealloc, isEmpty);

      final streamReadReallocWithoutMemory = Component.decode(
        _canonicalStreamReadWithReallocWithoutMemoryComponentBytes(),
      ).validate();
      expect(
        streamReadReallocWithoutMemory.any(
          (error) =>
              error.message.contains('realloc option requires a memory option'),
        ),
        isTrue,
      );

      final streamWriteWithoutRealloc = Component.decode(
        _canonicalStringStreamWriteWithoutReallocComponentBytes(),
      ).validate();
      expect(streamWriteWithoutRealloc, isEmpty);

      final futureWriteWithoutRealloc = Component.decode(
        _canonicalStringFutureWriteWithoutReallocComponentBytes(),
      ).validate();
      expect(futureWriteWithoutRealloc, isEmpty);

      final streamReadWithoutRealloc = Component.decode(
        _canonicalStringStreamReadWithoutReallocComponentBytes(),
      ).validate();
      expect(streamReadWithoutRealloc, hasLength(1));
      expect(
        streamReadWithoutRealloc.single.message,
        contains('requires a realloc option'),
      );

      final futureReadWithoutRealloc = Component.decode(
        _canonicalStringFutureReadWithoutReallocComponentBytes(),
      ).validate();
      expect(futureReadWithoutRealloc, hasLength(1));
      expect(
        futureReadWithoutRealloc.single.message,
        contains('requires a realloc option'),
      );
    });

    test('reports invalid canonical context indexes', () {
      final errors = Component.decode(
        _canonicalContextGetOutOfRangeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.message, contains('context index'));
      expect(errors.single.message, contains('less than 2'));
    });

    test('reports missing canonical option requirements', () {
      final asyncLower = Component.decode(
        _canonicalLowerAsyncWithoutMemoryComponentBytes(),
      ).validate();

      expect(
        asyncLower.single.message,
        contains('requires an async function type'),
      );
      expect(
        Component.decode(
          _canonicalLowerAsyncWithoutMemoryComponentBytes(isAsync: true),
        ).validate(),
        isEmpty,
      );

      final stream = Component.decode(
        _canonicalStreamReadWithoutMemoryComponentBytes(),
      ).validate();

      expect(
        stream.any(
          (error) => error.message.contains('requires a memory option'),
        ),
        isTrue,
      );

      final errorContext = Component.decode(
        _canonicalErrorContextNewWithoutMemoryComponentBytes(),
      ).validate();

      expect(errorContext, hasLength(1));
      expect(errorContext.single.message, contains('requires a memory option'));

      final debugMessage = Component.decode(
        _canonicalErrorContextDebugMessageWithoutReallocComponentBytes(),
      ).validate();

      expect(debugMessage, hasLength(1));
      expect(
        debugMessage.single.message,
        contains('requires a realloc option'),
      );

      final asyncErrorContext = Component.decode(
        _canonicalErrorContextNewWithAsyncComponentBytes(),
      ).validate();

      expect(asyncErrorContext, hasLength(1));
      expect(asyncErrorContext.single.message, contains('cannot use async'));

      final taskReturn = Component.decode(
        _canonicalTaskReturnWithAsyncComponentBytes(),
      ).validate();

      expect(taskReturn, hasLength(1));
      expect(taskReturn.single.message, contains('cannot use async option'));

      final stringTaskReturn = Component.decode(
        _canonicalTaskReturnStringWithoutMemoryComponentBytes(),
      ).validate();

      expect(stringTaskReturn, hasLength(1));
      expect(
        stringTaskReturn.single.message,
        contains('requires a memory option'),
      );

      final lowerParam = Component.decode(
        _canonicalLowerStringParamWithoutMemoryComponentBytes(),
      ).validate();

      expect(lowerParam, hasLength(1));
      expect(lowerParam.single.message, contains('requires a memory option'));

      final lowerResult = Component.decode(
        _canonicalLowerStringResultWithoutReallocComponentBytes(),
      ).validate();

      expect(
        lowerResult.any(
          (error) => error.message.contains('requires a realloc option'),
        ),
        isTrue,
      );

      final liftParam = Component.decode(
        _canonicalLiftStringParamWithoutReallocComponentBytes(),
      ).validate();

      expect(
        liftParam.any(
          (error) => error.message.contains('requires a realloc option'),
        ),
        isTrue,
      );

      final liftResult = Component.decode(
        _canonicalLiftStringResultWithoutMemoryComponentBytes(),
      ).validate();

      expect(
        liftResult.any(
          (error) => error.message.contains('requires a memory option'),
        ),
        isTrue,
      );
    });

    test('reports task.return result types containing borrow', () {
      final errors = Component.decode(
        _canonicalTaskReturnBorrowResultComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.message, contains('task.return result type'));
      expect(errors.single.message, contains('borrow'));
    });

    test('reports invalid canonical option core indexes', () {
      final errors = Component.decode(
        _canonicalMemoryOptionOutOfRangeComponentBytes(),
      ).validate();

      expect(
        errors.any(
          (error) => error.message.contains(
            'Unknown Wasm component core memory index',
          ),
        ),
        isTrue,
      );
    });

    test('reports invalid canonical direct core indexes', () {
      final memory = Component.decode(
        _canonicalWaitableSetWaitMemoryOutOfRangeComponentBytes(),
      ).validate();
      expect(memory, hasLength(1));
      expect(
        memory.single.message,
        contains('Unknown Wasm component core memory index'),
      );

      final table = Component.decode(
        _canonicalThreadNewIndirectTableOutOfRangeComponentBytes(),
      ).validate();
      expect(
        table.any(
          (error) =>
              error.message.contains('Unknown Wasm component core table index'),
        ),
        isTrue,
      );
    });

    test('reports invalid canonical direct type indexes', () {
      expect(
        Component.decode(_canonicalStreamNewComponentBytes()).validate(),
        isEmpty,
      );

      final stream = Component.decode(
        _canonicalStreamNewTypeOutOfRangeComponentBytes(),
      ).validate();
      expect(stream, hasLength(1));
      expect(
        stream.single.message,
        contains('Unknown Wasm component stream type index'),
      );

      final future = Component.decode(
        _canonicalFutureNewWrongSortTypeComponentBytes(),
      ).validate();
      expect(future, hasLength(1));
      expect(
        future.single.message,
        contains('does not refer to a future type'),
      );
    });

    test('reports invalid component start indexes', () {
      expect(
        Component.decode(_startNoResultComponentBytes()).validate(),
        isEmpty,
      );

      final invalidFunction = Component.decode(
        _startOutOfRangeFunctionIndexComponentBytes(),
      ).validate();
      expect(invalidFunction, hasLength(1));
      expect(
        invalidFunction.single.message,
        contains('Unknown Wasm component function index'),
      );

      final invalidArgument = Component.decode(
        _startOutOfRangeValueArgumentComponentBytes(),
      ).validate();
      expect(invalidArgument, hasLength(1));
      expect(
        invalidArgument.single.message,
        contains('Unknown Wasm component value index'),
      );
    });

    test('reports component index references before definition', () {
      final startBeforeValue = Component.decode(
        _startArgumentDefinedAfterStartComponentBytes(),
      ).validate();
      expect(startBeforeValue, hasLength(1));
      expect(
        startBeforeValue.single.message,
        contains('Unknown Wasm component value index'),
      );

      final lowerBeforeFunction = Component.decode(
        _canonicalLowerFunctionDefinedAfterComponentBytes(),
      ).validate();
      expect(lowerBeforeFunction, hasLength(1));
      expect(
        lowerBeforeFunction.single.message,
        contains('Unknown Wasm component function index'),
      );

      final aliasBeforeInstance = Component.decode(
        _aliasTargetInstanceDefinedAfterComponentBytes(),
      ).validate();
      expect(aliasBeforeInstance, hasLength(1));
      expect(
        aliasBeforeInstance.single.message,
        contains('Unknown Wasm component instance index'),
      );
    });

    test('validates inline instance export aliases', () {
      final missingName = Component.decode(
        _exportAliasMissingNameComponentBytes(),
      ).validate();
      expect(missingName, hasLength(1));
      expect(
        missingName.single.message,
        contains('Unknown Wasm component instance export'),
      );

      final wrongSort = Component.decode(
        _exportAliasWrongSortComponentBytes(),
      ).validate();
      expect(wrongSort, hasLength(1));
      expect(
        wrongSort.single.message,
        contains('does not refer to a value export'),
      );
    });

    test('reports component start signature mismatches', () {
      final argumentCount = Component.decode(
        _startArgumentCountMismatchComponentBytes(),
      ).validate();
      expect(argumentCount, hasLength(1));
      expect(argumentCount.single.message, contains('start argument count'));

      final argumentType = Component.decode(
        _startArgumentTypeMismatchComponentBytes(),
      ).validate();
      expect(argumentType, hasLength(1));
      expect(argumentType.single.message, contains('start argument type'));

      final resultCount = Component.decode(
        _startResultCountMismatchComponentBytes(),
      ).validate();
      expect(resultCount, hasLength(1));
      expect(resultCount.single.message, contains('start result count'));

      final aliasedFunctionArgumentCount = Component.decode(
        _startAliasedFunctionArgumentCountMismatchComponentBytes(),
      ).validate();
      expect(aliasedFunctionArgumentCount, hasLength(1));
      expect(
        aliasedFunctionArgumentCount.single.message,
        contains('start argument count'),
      );

      final instantiatedFunctionArgumentCount = Component.decode(
        _startInstantiatedFunctionArgumentCountMismatchComponentBytes(),
      ).validate();
      expect(
        instantiatedFunctionArgumentCount.map((error) => error.message),
        contains(contains('start argument count')),
      );

      final aliasedValueArgumentType = Component.decode(
        _startAliasedValueArgumentTypeMismatchComponentBytes(),
      ).validate();
      expect(aliasedValueArgumentType, hasLength(1));
      expect(
        aliasedValueArgumentType.single.message,
        contains('start argument type'),
      );

      final instantiatedValueArgumentType = Component.decode(
        _startInstantiatedValueArgumentTypeMismatchComponentBytes(),
      ).validate();
      expect(
        instantiatedValueArgumentType.map((error) => error.message),
        contains(contains('start argument type')),
      );
    });

    test('reports invalid component stream char element types', () {
      expect(
        Component.decode(_streamStringTypeComponentBytes()).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _streamCharTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.message, contains('stream element type'));
      expect(errors.single.message, contains('char'));
    });

    test('stream char validation follows type indices only to the element', () {
      final aliases = _componentWithTypeDefinitionsBytes([
        0x74, // type 0 = char
        0x6b, 0, // type 1 = option<char>
        0x66, 1, 1, // stream<option<char>>
        0x65, 1, 0, // future<char>
        0x66, 1, 0, // stream<char>
      ], count: 5);
      final error = Component.decode(aliases).validate().single;
      expect(error.path, 'type[4].stream');
      expect(error.message, contains('char'));
    });

    test('component value types use signed indices after primitive tags', () {
      Component decode(List<int> index) => Component.decode(
        _typesComponentBytes([
          for (var i = 0; i <= 64; i++) [0x7f],
          [0x6b, ...index],
        ]),
      );
      expect(decode([0xc0, 0]).validate(), isEmpty);
      expect(() => decode([0x40]), throwsFormatException);
      expect(() => decode([0xff, 0x7f]), throwsFormatException);
    });

    test('exports cannot leak a borrow through an option', () {
      final resource = [..._componentExternNameBytes('r', null), 3, 1];
      final value = _valueImport('v', 2);
      for (final borrowed in [true, false]) {
        final handle = [borrowed ? 0x68 : 0x69, 0];
        final option = [0x6b, 1];
        final component = _componentBytes([
          _componentSection(10, [1, ...resource]),
          _typeSection([handle, option]),
          _componentSection(10, [1, ...value]),
          _componentSection(11, [1, ..._valueExport('out', 0)]),
        ]);
        final signature = _componentTypeWithDeclarations([
          [3, ...resource],
          [1, ...handle],
          [1, ...option],
          [4, ...value],
        ]);
        for (final bytes in [component, signature]) {
          final errors = Component.decode(bytes).validate();
          if (borrowed) {
            expect(
              errors.single.message,
              contains('exported value type cannot contain borrow'),
            );
          } else {
            expect(errors, isEmpty);
          }
        }
      }
    });

    test('component signatures resolve equality in the value index space', () {
      List<ComponentValidationError> check(int handle, int index) =>
          Component.decode(
            _componentTypeWithDeclarations([
              [3, ..._componentExternNameBytes('r', null), 3, 1],
              [1, handle, 0],
              [3, ..._valueImport('v', 1)],
              [4, ..._componentExternNameBytes('out', null), 2, 0, index],
            ]),
          ).validate();

      expect(check(0x69, 0), isEmpty);
      expect(check(0x68, 0).single.message, contains('cannot contain borrow'));
      expect(check(0x69, 1).single.message, contains('value index'));
    });

    test('value export ascriptions check both type and identity', () {
      List<ComponentValidationError> check(List<int> bound) => Component.decode(
        _componentBytes([
          _componentSection(10, [
            2,
            ..._valueImport('x', 0x79),
            ..._valueImport('y', 0x79),
          ]),
          _componentSection(11, [
            2,
            ..._valueExport('out', 0, bound),
            ..._valueExport('other', 1),
          ]),
        ]),
      ).validate();
      expect(check([1, 0x79]), isEmpty);
      expect(check([1, 0x73]).single.message, contains('ascribed type'));
      expect(check([0, 0]), isEmpty);
      expect(check([0, 1]).single.message, contains('ascribed type'));
      expect(check([0, 2]).single.message, contains('value index'));
    });

    test('reports stream and future element types containing borrow', () {
      expect(
        Component.decode(_streamOwnTypeComponentBytes()).validate(),
        isEmpty,
      );

      final stream = Component.decode(
        _streamBorrowTypeComponentBytes(),
      ).validate();
      expect(stream, hasLength(1));
      expect(stream.single.message, contains('stream element type'));
      expect(stream.single.message, contains('borrow'));

      final future = Component.decode(
        _futureBorrowTypeComponentBytes(),
      ).validate();
      expect(future, hasLength(1));
      expect(future.single.message, contains('future element type'));
      expect(future.single.message, contains('borrow'));
    });

    test('reports nested stream and future element types', () {
      final stream = Component.decode(
        _nestedStreamTypeComponentBytes(),
      ).validate();
      expect(stream, hasLength(1));
      expect(stream.single.message, contains('nested async'));
      expect(stream.single.message, contains('stream element type'));

      final future = Component.decode(
        _futureStreamTypeComponentBytes(),
      ).validate();
      expect(future, hasLength(1));
      expect(future.single.message, contains('nested async'));
      expect(future.single.message, contains('future element type'));
    });

    test('reports function result types containing borrow', () {
      expect(
        Component.decode(_functionOwnResultTypeComponentBytes()).validate(),
        isEmpty,
      );

      final errors = Component.decode(
        _functionBorrowResultTypeComponentBytes(),
      ).validate();

      expect(errors, hasLength(1));
      expect(errors.single.message, contains('function result type'));
      expect(errors.single.message, contains('borrow'));
    });

    test('rejects core module binaries as components', () {
      expect(
        () => Component.decode(_emptyCoreModuleBytes()),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects truncated component sections', () {
      expect(
        () => Component.decode(_truncatedSectionComponentBytes()),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

({String? implementsInterface, String? externalId, String? versionSuffix})
_decodedNameAttributes(Component component, String boundary) {
  final item = switch (boundary) {
    'import' => component.imports.single,
    'export' => component.exports.single,
    'inline export' => component.instances.single.exports.single,
    'component type import' =>
      component.typeDefinitions.single.component!.declarations.last.import!,
    'component type export' =>
      component.typeDefinitions.single.component!.declarations.last.export!,
    'instance type export' =>
      component.typeDefinitions.single.instance!.declarations.last.export!,
    _ => throw ArgumentError(boundary),
  };
  return switch (item) {
    ComponentImport() => (
      implementsInterface: item.implementsInterface,
      externalId: item.externalId,
      versionSuffix: item.versionSuffix,
    ),
    ComponentExport() => (
      implementsInterface: item.implementsInterface,
      externalId: item.externalId,
      versionSuffix: item.versionSuffix,
    ),
    ComponentInlineExport() => (
      implementsInterface: item.implementsInterface,
      externalId: item.externalId,
      versionSuffix: item.versionSuffix,
    ),
    ComponentTypeExport() => (
      implementsInterface: item.implementsInterface,
      externalId: item.externalId,
      versionSuffix: item.versionSuffix,
    ),
    _ => throw StateError('Unexpected name boundary.'),
  };
}

List<int> _nameAttributeBytes(String name, List<(int, String)> attributes) => [
  2,
  ..._componentNameBytes(name),
  ..._varUint32(attributes.length),
  for (final (kind, value) in attributes) ...[
    kind,
    ..._componentNameBytes(value),
  ],
];

Uint8List _nameAttributeComponent(
  String boundary,
  String name,
  List<(int, String)> attributes, {
  bool instance = true,
  int plainTag = 2,
}) {
  final named = plainTag == 2
      ? _nameAttributeBytes(name, attributes)
      : [plainTag, ..._componentNameBytes(name)];
  final descriptor = instance ? [5, 0] : [1, 1];
  final localTypes = [
    [0x42, 0],
    [0x40, 0, 1, 0],
  ];
  if (boundary == 'component type import' ||
      boundary == 'component type export' ||
      boundary == 'instance type export') {
    return _componentBytes([
      _typeSection([
        [
          boundary == 'instance type export' ? 0x42 : 0x41,
          3,
          for (final type in localTypes) ...[1, ...type],
          boundary == 'component type import' ? 3 : 4,
          ...named,
          ...descriptor,
        ],
      ]),
    ]);
  }
  return _componentBytes([
    _typeSection(localTypes),
    if (boundary == 'import')
      _componentSection(0x0a, [1, ...named, ...descriptor])
    else ...[
      _componentSection(0x0a, [
        1,
        0,
        ..._componentNameBytes('supplied'),
        ...descriptor,
      ]),
      if (boundary == 'export')
        _componentSection(0x0b, [1, ...named, instance ? 5 : 1, 0, 0])
      else
        _componentSection(0x05, [1, 1, 1, ...named, instance ? 5 : 1, 0]),
    ],
  ]);
}

Uint8List _attributeInstantiationComponent(
  String name,
  String argument,
  List<(int, String)> attributes,
) {
  final child = _componentBytes([
    _typeSection([
      [0x42, 0],
    ]),
    _componentSection(0x0a, [
      1,
      ..._nameAttributeBytes(name, attributes),
      5,
      0,
    ]),
  ]);
  return _componentBytes([
    _typeSection([
      [0x42, 0],
    ]),
    _componentSection(0x0a, [1, 0, ..._componentNameBytes('supplied'), 5, 0]),
    _componentSection(0x04, child),
    _componentSection(0x05, [
      1,
      0,
      0,
      1,
      ..._componentNameBytes(argument),
      5,
      0,
    ]),
  ]);
}

List<int> _attributeNestedInstanceType(String interface, String externalId) => [
  0x42,
  2,
  1,
  0x42,
  0,
  4,
  ..._nameAttributeBytes('e', [(0, interface), (2, externalId)]),
  5,
  0,
];

Uint8List _emptyComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
]);

Uint8List _mapValueComponentBytes(List<int> type, List<int> value) =>
    _componentBytes([
      _componentSection(0x07, [1, ...type]),
      _componentSection(0x0c, [1, 0, ..._varUint32(value.length), ...value]),
    ]);

const _wrongScopeMapStartHex =
    '0061736d0d00010007170379794203016379790140010178000100040001660101'
    '0a0c0200016905020001760201010606010100000166090400010000';

List<int> _mapFunctionAndValueInstanceType({bool withResource = false}) {
  final declarations = <List<int>>[
    if (withResource) ...[
      [4, 0, 1, 0x72, 3, 1], // export r: fresh abstract resource at local 0.
      [1, 0x69, 0],
    ],
    [1, 0x63, 0x79, withResource ? 1 : 0x79],
    [1, 0x40, 1, 1, 0x78, withResource ? 2 : 0, 1, 0],
    [4, 0, 1, 0x66, 1, withResource ? 3 : 1],
    [4, 0, 1, 0x76, 2, 1, withResource ? 2 : 0],
  ];
  return [
    0x42,
    declarations.length,
    for (final declaration in declarations) ...declaration,
  ];
}

Uint8List _mapInstanceStartComponentBytes(
  List<List<int>> types, {
  int? rootValueType,
  int valueInstance = 0,
}) {
  final instanceCount = valueInstance + 1;
  return _componentBytes([
    _typeSection(types),
    _componentSection(0x0a, [
      instanceCount + (rootValueType == null ? 0 : 1),
      for (var i = 0; i < instanceCount; i++) ...[
        0,
        1,
        0x69 + i,
        5,
        types.length - 1,
      ],
      if (rootValueType != null) ...[0, 1, 0x76, 2, 1, rootValueType],
    ]),
    _componentSection(0x06, [
      rootValueType == null ? 2 : 1,
      1,
      0,
      0,
      1,
      0x66,
      if (rootValueType == null) ...[2, 0, valueInstance, 1, 0x76],
    ]),
    _componentSection(0x09, [0, 1, 0, 0]),
  ]);
}

List<int> _typeSection(List<List<int>> types) => _componentSection(0x07, [
  ..._varUint32(types.length),
  for (final type in types) ...type,
]);

Uint8List _typesComponentBytes(List<List<int>> types) =>
    _componentBytes([_typeSection(types)]);

Uint8List _mapStartComponentBytes(
  List<List<int>> types,
  int expected,
  int actual, {
  int resources = 0,
}) => _componentBytes([
  if (resources != 0)
    _componentSection(0x0a, [
      resources,
      for (var i = 0; i < resources; i++) ...[0, 1, 0x61 + i, 3, 1],
    ]),
  _typeSection([
    ...types,
    [0x40, 1, 1, 0x78, expected, 1, 0],
  ]),
  _componentSection(0x0a, [
    2,
    0,
    1,
    0x66,
    1,
    types.length + resources,
    0,
    1,
    0x76,
    2,
    1,
    actual,
  ]),
  _componentSection(0x09, [0, 1, 0, 0]),
]);

Uint8List _minimalFunctionComponentWithImports(List<List<int>> imports) {
  return _componentBytes([
    _componentFunctionTypeSection(),
    _componentSection(0x0a, [
      ..._varUint32(imports.length),
      for (final import in imports) ...import,
    ]),
  ]);
}

Uint8List _minimalFunctionComponentWithExports(List<List<int>> exports) {
  return _componentBytes([
    _componentFunctionTypeSection(),
    _componentSingleFunctionImportSection('host-func'),
    _componentSection(0x0b, [
      ..._varUint32(exports.length),
      for (final export in exports) ...export,
    ]),
  ]);
}

Uint8List _minimalFunctionComponentWithInlineExports(List<List<int>> exports) {
  return _componentBytes([
    _componentFunctionTypeSection(),
    _componentSingleFunctionImportSection('f'),
    _componentSection(0x05, [
      0x01,
      0x01,
      ..._varUint32(exports.length),
      for (final export in exports) ...export,
    ]),
  ]);
}

Uint8List _componentTypeWithDeclarations(List<List<int>> declarations) {
  return _componentBytes([
    _componentSection(0x07, [
      0x01,
      0x41,
      ..._varUint32(declarations.length),
      for (final declaration in declarations) ...declaration,
    ]),
  ]);
}

Uint8List _componentInstanceTypeWithFunctionExportDeclarations(
  List<List<int>> exports,
) {
  return _componentBytes([
    _componentSection(0x07, [
      0x01,
      0x42,
      ..._varUint32(exports.length + 1),
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      for (final export in exports) ...export,
    ]),
  ]);
}

Uint8List _componentBytes(List<List<int>> sections) {
  return Uint8List.fromList([
    0x00,
    0x61,
    0x73,
    0x6d,
    0x0d,
    0x00,
    0x01,
    0x00,
    for (final section in sections) ...section,
  ]);
}

List<int> _componentFunctionTypeSection() {
  return _componentSection(0x07, [0x01, 0x40, 0x00, 0x01, 0x00]);
}

List<int> _componentSingleFunctionImportSection(String name) {
  return _componentSection(0x0a, [0x01, ..._componentFunctionImport(name)]);
}

List<int> _componentFunctionImport(String name, {String? versionSuffix}) {
  return [..._componentExternNameBytes(name, versionSuffix), 0x01, 0x00];
}

List<int> _componentFunctionExport(String name, {String? versionSuffix}) {
  return [..._componentExternNameBytes(name, versionSuffix), 0x01, 0x00, 0x00];
}

List<int> _componentInlineFunctionExport(String name, {String? versionSuffix}) {
  return [..._componentExternNameBytes(name, versionSuffix), 0x01, 0x00];
}

List<int> _valueImport(String name, int type) => [
  ..._componentExternNameBytes(name, null),
  2,
  1,
  type,
];

List<int> _valueExport(String name, int index, [List<int>? bound]) => [
  ..._componentExternNameBytes(name, null),
  2,
  index,
  if (bound == null) 0 else ...[1, 2, ...bound],
];

List<int> _componentTypeValueImportDeclaration(
  String name, {
  String? versionSuffix,
}) {
  return [0x03, ..._componentExternNameBytes(name, versionSuffix), 0x02, 0x73];
}

List<int> _componentTypeFunctionExportDeclaration(
  String name,
  int functionTypeIndex, {
  String? versionSuffix,
}) {
  return [
    0x04,
    ..._componentExternNameBytes(name, versionSuffix),
    0x01,
    ..._varUint32(functionTypeIndex),
  ];
}

List<int> _componentSection(int id, List<int> payload) {
  return [id, ..._varUint32(payload.length), ...payload];
}

List<int> _componentExternNameBytes(String name, String? versionSuffix) {
  if (versionSuffix == null) {
    return [0x00, ..._componentNameBytes(name)];
  }
  return [
    0x02,
    ..._componentNameBytes(name),
    0x01,
    0x01,
    ..._componentNameBytes(versionSuffix),
  ];
}

List<int> _componentNameBytes(String name) {
  final bytes = utf8.encode(name);
  return [..._varUint32(bytes.length), ...bytes];
}

List<int> _varUint32(int value) {
  final bytes = <int>[];
  var remaining = value;
  do {
    var byte = remaining & 0x7f;
    remaining >>= 7;
    if (remaining != 0) {
      byte |= 0x80;
    }
    bytes.add(byte);
  } while (remaining != 0);
  return bytes;
}

Uint8List _customSectionComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x04,
  0x6e,
  0x61,
  0x6d,
  0x65,
]);

Uint8List _importComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x17,
  0x01,
  0x00,
  0x12,
  0x77,
  0x61,
  0x73,
  0x69,
  0x3a,
  0x63,
  0x6c,
  0x69,
  0x2f,
  0x72,
  0x75,
  0x6e,
  0x40,
  0x30,
  0x2e,
  0x33,
  0x2e,
  0x30,
  0x01,
  0x00,
]);

Uint8List _versionedImportComponentBytes() => _componentBytes([
  _componentSection(0x0a, [
    1,
    ..._componentFunctionImport('wasi:cli/run@0.3', versionSuffix: '.0'),
  ]),
]);

Uint8List _duplicateImportNamesComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0b,
      0x02,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
    ]);

Uint8List _caseFoldedDuplicateImportNamesComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x17,
      0x02,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x62,
      0x61,
      0x72,
      0x01,
      0x00,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x42,
      0x41,
      0x52,
      0x01,
      0x00,
    ]);

Uint8List _versionedDuplicateImportNamesComponentBytes() =>
    _minimalFunctionComponentWithImports([
      _componentFunctionImport('foo:bar/baz@1', versionSuffix: '.0.0'),
      _componentFunctionImport('foo:bar/baz@1', versionSuffix: '.2.0'),
    ]);

Uint8List _structuredDuplicateImportNamesComponentBytes() =>
    _minimalFunctionComponentWithImports([
      _componentFunctionImport('foo'),
      _componentFunctionImport('[method]foo.foo'),
    ]);

Uint8List _valueImportComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x09,
  0x01,
  0x00,
  0x04,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x02,
  0x73,
  0x00,
  0x19,
  0x0e,
  0x63,
  0x6f,
  0x6d,
  0x70,
  0x6f,
  0x6e,
  0x65,
  0x6e,
  0x74,
  0x2d,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x01,
  0x08,
  0x02,
  0x01,
  0x00,
  0x04,
  0x6e,
  0x61,
  0x6d,
  0x65,
]);

Uint8List _legacyPrefixedImportComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x01,
      0x01,
      0x61,
      0x01,
      0x00,
    ]);

Uint8List _functionImportWrongSortTypeIndexComponentBytes() =>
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
      0x02,
      0x01,
      0x7f,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _valueImportOutOfRangeTypeIndexComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x07,
      0x01,
      0x00,
      0x01,
      0x76,
      0x02,
      0x01,
      0x00,
    ]);

Uint8List _valueImportEqualityBeforeDefinitionComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x07,
      0x01,
      0x00,
      0x01,
      0x76,
      0x02,
      0x00,
      0x00,
    ]);

Uint8List _valueImportExportComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x09,
  0x01,
  0x00,
  0x04,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x02,
  0x73,
  0x0b,
  0x07,
  0x01,
  0x00,
  0x01,
  0x76,
  0x02,
  0x00,
  0x00,
]);

Uint8List _instantiateComponentBeforeDefinitionComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x05,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x04,
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
    ]);

Uint8List _instantiateValueArgumentComponentBytes() =>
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
      0x2e,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x08,
      0x01,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x01,
      0x00,
      0x00,
      0x13,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x00,
      0x02,
      0x01,
      0x43,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x08,
      0x01,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x01,
      0x00,
      0x05,
      0x0a,
      0x01,
      0x00,
      0x00,
      0x01,
      0x03,
      0x64,
      0x65,
      0x70,
      0x01,
      0x00,
      0x00,
      0x1f,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x01,
      0x07,
      0x01,
      0x01,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x01,
      0x05,
      0x04,
      0x01,
      0x00,
      0x01,
      0x43,
    ]);

Uint8List _instantiateMismatchedImportArgumentComponentBytes() =>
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
      0x2f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x09,
      0x01,
      0x00,
      0x04,
      0x6e,
      0x65,
      0x65,
      0x64,
      0x01,
      0x00,
      0x00,
      0x13,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x00,
      0x02,
      0x01,
      0x43,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0a,
      0x01,
      0x00,
      0x05,
      0x6f,
      0x74,
      0x68,
      0x65,
      0x72,
      0x01,
      0x00,
      0x05,
      0x0c,
      0x01,
      0x00,
      0x00,
      0x01,
      0x05,
      0x6f,
      0x74,
      0x68,
      0x65,
      0x72,
      0x01,
      0x00,
      0x00,
      0x21,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x01,
      0x09,
      0x01,
      0x01,
      0x00,
      0x05,
      0x6f,
      0x74,
      0x68,
      0x65,
      0x72,
      0x01,
      0x05,
      0x04,
      0x01,
      0x00,
      0x01,
      0x43,
    ]);

Uint8List _instantiateWrongSortArgumentComponentBytes() =>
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
      0x2e,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x08,
      0x01,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x01,
      0x00,
      0x00,
      0x13,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x00,
      0x02,
      0x01,
      0x43,
      0x04,
      0x1d,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x00,
      0x13,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x00,
      0x02,
      0x01,
      0x44,
      0x05,
      0x0a,
      0x01,
      0x00,
      0x00,
      0x01,
      0x03,
      0x64,
      0x65,
      0x70,
      0x04,
      0x01,
      0x00,
      0x19,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x01,
      0x08,
      0x04,
      0x02,
      0x00,
      0x01,
      0x43,
      0x01,
      0x01,
      0x44,
    ]);

Uint8List _instantiateDuplicateValueArgumentComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x09,
      0x01,
      0x00,
      0x04,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x02,
      0x73,
      0x04,
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x05,
      0x10,
      0x01,
      0x00,
      0x00,
      0x02,
      0x03,
      0x64,
      0x65,
      0x70,
      0x02,
      0x00,
      0x03,
      0x64,
      0x75,
      0x70,
      0x02,
      0x00,
    ]);

Uint8List _instantiateDuplicateArgumentNameComponentBytes() =>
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
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x05,
      0x12,
      0x02,
      0x01,
      0x00,
      0x00,
      0x00,
      0x02,
      0x03,
      0x64,
      0x65,
      0x70,
      0x05,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x05,
      0x00,
    ]);

Uint8List _valueImportDuplicateExportComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x09,
      0x01,
      0x00,
      0x04,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x02,
      0x73,
      0x0b,
      0x0d,
      0x02,
      0x00,
      0x01,
      0x76,
      0x02,
      0x00,
      0x00,
      0x00,
      0x01,
      0x77,
      0x02,
      0x00,
      0x00,
    ]);

Uint8List _exportComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x0e,
  0x01,
  0x00,
  0x09,
  0x68,
  0x6f,
  0x73,
  0x74,
  0x2d,
  0x66,
  0x75,
  0x6e,
  0x63,
  0x01,
  0x00,
  0x0b,
  0x0f,
  0x01,
  0x00,
  0x09,
  0x68,
  0x6f,
  0x73,
  0x74,
  0x2d,
  0x66,
  0x75,
  0x6e,
  0x63,
  0x01,
  0x00,
  0x00,
]);

Uint8List _duplicateExportNamesComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0e,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x0b,
      0x1d,
      0x02,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x00,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _caseFoldedDuplicateExportNamesComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0e,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x0b,
      0x19,
      0x02,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x62,
      0x61,
      0x72,
      0x01,
      0x00,
      0x00,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x42,
      0x41,
      0x52,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _versionedDuplicateExportNamesComponentBytes() =>
    _minimalFunctionComponentWithExports([
      _componentFunctionExport('foo:bar/baz@1', versionSuffix: '.0.0'),
      _componentFunctionExport('foo:bar/baz@1', versionSuffix: '.2.0'),
    ]);

Uint8List _structuredDuplicateExportNamesComponentBytes() =>
    _minimalFunctionComponentWithExports([
      _componentFunctionExport('foo'),
      _componentFunctionExport('[method]foo.foo'),
    ]);

Uint8List _exportFunctionAliasComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0e,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x0b,
      0x0d,
      0x02,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x62,
      0x01,
      0x01,
      0x00,
    ]);

Uint8List _exportTypeAliasImportComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0b,
      0x07,
      0x01,
      0x00,
      0x01,
      0x74,
      0x03,
      0x00,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x01,
    ]);

Uint8List _exportFunctionBeforeDefinitionComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x0b,
      0x0f,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x00,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0e,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
    ]);

Uint8List _exportValueBeforeDefinitionComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x0b,
      0x07,
      0x01,
      0x00,
      0x01,
      0x76,
      0x02,
      0x00,
      0x00,
      0x0a,
      0x09,
      0x01,
      0x00,
      0x04,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x02,
      0x73,
    ]);

Uint8List _exportWithDescriptorComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x0e,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x0b,
      0x11,
      0x01,
      0x00,
      0x09,
      0x68,
      0x6f,
      0x73,
      0x74,
      0x2d,
      0x66,
      0x75,
      0x6e,
      0x63,
      0x01,
      0x00,
      0x01,
      0x01,
      0x00,
    ]);

Uint8List _nestedComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x04,
  0x20,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x0f,
  0x01,
  0x00,
  0x0a,
  0x63,
  0x68,
  0x69,
  0x6c,
  0x64,
  0x2d,
  0x66,
  0x75,
  0x6e,
  0x63,
  0x01,
  0x00,
]);

Uint8List _coreModuleComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x01,
  0x21,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x04,
  0x01,
  0x60,
  0x00,
  0x00,
  0x03,
  0x02,
  0x01,
  0x00,
  0x07,
  0x07,
  0x01,
  0x03,
  0x72,
  0x75,
  0x6e,
  0x00,
  0x00,
  0x0a,
  0x04,
  0x01,
  0x02,
  0x00,
  0x0b,
]);

Uint8List _coreTypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x03,
  0x11,
  0x02,
  0x60,
  0x00,
  0x00,
  0x50,
  0x02,
  0x01,
  0x60,
  0x00,
  0x00,
  0x03,
  0x03,
  0x72,
  0x75,
  0x6e,
  0x00,
  0x00,
  0x00,
  0x1a,
  0x0e,
  0x63,
  0x6f,
  0x6d,
  0x70,
  0x6f,
  0x6e,
  0x65,
  0x6e,
  0x74,
  0x2d,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x01,
  0x09,
  0x00,
  0x10,
  0x02,
  0x00,
  0x01,
  0x66,
  0x01,
  0x01,
  0x6d,
]);

Uint8List _coreModuleTypeExportBeforeTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x03,
      0x0e,
      0x01,
      0x50,
      0x02,
      0x03,
      0x03,
      0x72,
      0x75,
      0x6e,
      0x00,
      0x00,
      0x01,
      0x60,
      0x00,
      0x00,
    ]);

Uint8List _coreModuleTypeDuplicateImportComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x03,
      0x13,
      0x01,
      0x50,
      0x03,
      0x01,
      0x60,
      0x00,
      0x00,
      0x00,
      0x00,
      0x01,
      0x61,
      0x00,
      0x00,
      0x00,
      0x00,
      0x01,
      0x61,
      0x00,
      0x00,
    ]);

Uint8List _coreModuleTypeDuplicateExportComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x03,
      0x11,
      0x01,
      0x50,
      0x03,
      0x01,
      0x60,
      0x00,
      0x00,
      0x03,
      0x01,
      0x61,
      0x00,
      0x00,
      0x03,
      0x01,
      0x61,
      0x00,
      0x00,
    ]);

Uint8List _coreModuleTypeAliasComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x03,
      0x13,
      0x01,
      0x50,
      0x03,
      0x01,
      0x60,
      0x00,
      0x00,
      0x02,
      0x10,
      0x01,
      0x00,
      0x00,
      0x03,
      0x03,
      0x72,
      0x75,
      0x6e,
      0x00,
      0x01,
    ]);

Uint8List _coreModuleTypeAliasBeforeTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x03,
      0x08,
      0x01,
      0x50,
      0x01,
      0x02,
      0x10,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _coreModuleTypeNestedModuleTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x03,
      0x06,
      0x01,
      0x50,
      0x01,
      0x01,
      0x50,
      0x00,
    ]);

Uint8List _coreInstanceInstantiateComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _coreInstanceInlineComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x01,
  0x16,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x01,
  0x00,
  0x00,
  0x00,
  0x05,
  0x03,
  0x01,
  0x00,
  0x01,
  0x07,
  0x07,
  0x01,
  0x03,
  0x6d,
  0x65,
  0x6d,
  0x02,
  0x00,
  0x02,
  0x04,
  0x01,
  0x00,
  0x00,
  0x00,
  0x06,
  0x09,
  0x01,
  0x00,
  0x02,
  0x01,
  0x00,
  0x03,
  0x6d,
  0x65,
  0x6d,
  0x02,
  0x09,
  0x01,
  0x01,
  0x01,
  0x03,
  0x6d,
  0x65,
  0x6d,
  0x02,
  0x00,
]);

Uint8List _coreInstanceArgumentComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x02,
      0x0a,
      0x01,
      0x00,
      0x00,
      0x01,
      0x03,
      0x64,
      0x65,
      0x70,
      0x12,
      0x00,
    ]);

Uint8List _coreInstanceDuplicateArgumentNameComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x02,
      0x12,
      0x02,
      0x01,
      0x00,
      0x00,
      0x00,
      0x02,
      0x03,
      0x64,
      0x65,
      0x70,
      0x12,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x12,
      0x00,
    ]);

Uint8List _coreInstanceDuplicateInlineExportNameComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x02,
      0x0b,
      0x01,
      0x01,
      0x02,
      0x01,
      0x6d,
      0x11,
      0x00,
      0x01,
      0x6d,
      0x11,
      0x00,
    ]);

Uint8List _coreModuleExportAliasInstantiateComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x0b,
      0x08,
      0x01,
      0x00,
      0x01,
      0x6d,
      0x00,
      0x11,
      0x00,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x01,
      0x00,
    ]);

Uint8List _coreInstanceBeforeModuleComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
    ]);

Uint8List _coreInstanceUndefinedArgumentComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x02,
      0x0a,
      0x01,
      0x00,
      0x00,
      0x01,
      0x03,
      0x64,
      0x65,
      0x70,
      0x12,
      0x00,
    ]);

Uint8List _coreInlineInstanceUndefinedMemoryComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x02,
      0x09,
      0x01,
      0x01,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
    ]);

Uint8List _instantiateMissingCoreArgumentComponentBytes() =>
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
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x05,
      0x0b,
      0x01,
      0x00,
      0x00,
      0x01,
      0x03,
      0x64,
      0x65,
      0x70,
      0x00,
      0x02,
      0x00,
    ]);

Uint8List _inlineInstanceComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x06,
  0x01,
  0x00,
  0x01,
  0x66,
  0x01,
  0x00,
  0x05,
  0x08,
  0x01,
  0x01,
  0x01,
  0x00,
  0x01,
  0x66,
  0x01,
  0x00,
]);

Uint8List _inlineInstanceDuplicateExportNameComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x05,
      0x0d,
      0x01,
      0x01,
      0x02,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _inlineInstanceVersionedDuplicateExportNameComponentBytes() =>
    _minimalFunctionComponentWithInlineExports([
      _componentInlineFunctionExport('foo:bar/baz@1', versionSuffix: '.0.0'),
      _componentInlineFunctionExport('foo:bar/baz@1', versionSuffix: '.2.0'),
    ]);

Uint8List _inlineInstanceStructuredDuplicateExportNameComponentBytes() =>
    _minimalFunctionComponentWithInlineExports([
      _componentInlineFunctionExport('foo'),
      _componentInlineFunctionExport('[method]foo.foo'),
    ]);

Uint8List _instantiateInstanceComponentBytes() =>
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
      0x2c,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x03,
      0x01,
      0x42,
      0x00,
      0x0a,
      0x08,
      0x01,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
      0x05,
      0x00,
      0x00,
      0x13,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x00,
      0x02,
      0x01,
      0x63,
      0x05,
      0x0c,
      0x02,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x03,
      0x64,
      0x65,
      0x70,
      0x05,
      0x00,
      0x00,
      0x1f,
      0x0e,
      0x63,
      0x6f,
      0x6d,
      0x70,
      0x6f,
      0x6e,
      0x65,
      0x6e,
      0x74,
      0x2d,
      0x6e,
      0x61,
      0x6d,
      0x65,
      0x01,
      0x05,
      0x04,
      0x01,
      0x00,
      0x01,
      0x63,
      0x01,
      0x07,
      0x05,
      0x01,
      0x00,
      0x03,
      0x64,
      0x65,
      0x70,
    ]);

Uint8List _exportAliasComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x06,
  0x01,
  0x00,
  0x01,
  0x66,
  0x01,
  0x00,
  0x05,
  0x08,
  0x01,
  0x01,
  0x01,
  0x00,
  0x01,
  0x66,
  0x01,
  0x00,
  0x06,
  0x06,
  0x01,
  0x01,
  0x00,
  0x00,
  0x01,
  0x66,
]);

Uint8List _exportAliasMissingNameComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x05,
      0x08,
      0x01,
      0x01,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x06,
      0x06,
      0x01,
      0x01,
      0x00,
      0x00,
      0x01,
      0x67,
    ]);

Uint8List _exportAliasWrongSortComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x05,
      0x08,
      0x01,
      0x01,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x06,
      0x06,
      0x01,
      0x02,
      0x00,
      0x00,
      0x01,
      0x66,
    ]);

Uint8List _aliasTargetInstanceDefinedAfterComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x06,
      0x01,
      0x01,
      0x00,
      0x00,
      0x01,
      0x66,
      0x05,
      0x08,
      0x01,
      0x01,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _coreExportAliasComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x01,
  0x16,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x01,
  0x00,
  0x00,
  0x00,
  0x05,
  0x03,
  0x01,
  0x00,
  0x01,
  0x07,
  0x07,
  0x01,
  0x03,
  0x6d,
  0x65,
  0x6d,
  0x02,
  0x00,
  0x02,
  0x04,
  0x01,
  0x00,
  0x00,
  0x00,
  0x06,
  0x09,
  0x01,
  0x00,
  0x02,
  0x01,
  0x00,
  0x03,
  0x6d,
  0x65,
  0x6d,
]);

Uint8List _coreTagExportAliasComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x01,
  0x1a,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x04,
  0x01,
  0x60,
  0x00,
  0x00,
  0x0d,
  0x03,
  0x01,
  0x00,
  0x00,
  0x07,
  0x05,
  0x01,
  0x01,
  0x65,
  0x04,
  0x00,
  0x02,
  0x04,
  0x01,
  0x00,
  0x00,
  0x00,
  0x06,
  0x07,
  0x01,
  0x00,
  0x04,
  0x01,
  0x00,
  0x01,
  0x65,
]);

Uint8List _outerAliasComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x04,
  0x08,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x04,
  0x0f,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x06,
  0x05,
  0x01,
  0x04,
  0x02,
  0x01,
  0x00,
]);

Uint8List _outerAliasComponentIndexOutOfRangeComponentBytes() =>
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
      0x08,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x04,
      0x0f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x05,
      0x01,
      0x04,
      0x02,
      0x01,
      0x01,
    ]);

Uint8List _outerTypeAliasImportComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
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
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _canonicalLiftLowerComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x01,
  0x38,
  0x00,
  0x61,
  0x73,
  0x6d,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x05,
  0x01,
  0x60,
  0x00,
  0x01,
  0x7f,
  0x03,
  0x02,
  0x01,
  0x00,
  0x05,
  0x03,
  0x01,
  0x00,
  0x01,
  0x07,
  0x0b,
  0x02,
  0x01,
  0x66,
  0x00,
  0x00,
  0x03,
  0x6d,
  0x65,
  0x6d,
  0x02,
  0x00,
  0x0a,
  0x06,
  0x01,
  0x04,
  0x00,
  0x41,
  0x01,
  0x0b,
  0x00,
  0x09,
  0x04,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x00,
  0x02,
  0x01,
  0x6d,
  0x02,
  0x04,
  0x01,
  0x00,
  0x00,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x00,
  0x7a,
  0x06,
  0x0f,
  0x02,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x66,
  0x00,
  0x02,
  0x01,
  0x00,
  0x03,
  0x6d,
  0x65,
  0x6d,
  0x08,
  0x0c,
  0x02,
  0x00,
  0x00,
  0x00,
  0x01,
  0x03,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x34,
  0x0e,
  0x63,
  0x6f,
  0x6d,
  0x70,
  0x6f,
  0x6e,
  0x65,
  0x6e,
  0x74,
  0x2d,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x01,
  0x0c,
  0x00,
  0x00,
  0x01,
  0x01,
  0x07,
  0x6c,
  0x6f,
  0x77,
  0x65,
  0x72,
  0x65,
  0x64,
  0x01,
  0x06,
  0x00,
  0x11,
  0x01,
  0x00,
  0x01,
  0x6d,
  0x01,
  0x06,
  0x00,
  0x12,
  0x01,
  0x00,
  0x01,
  0x6d,
  0x01,
  0x05,
  0x01,
  0x01,
  0x00,
  0x01,
  0x66,
]);

Uint8List _canonicalThreadSchedulingComponentBytes() => _componentBytes([
  _componentSection(0x08, [
    0x06,
    0x28,
    0x29,
    0x00,
    0x2a,
    0x00,
    0x2b,
    0x00,
    0x2c,
    0x00,
    0x2d,
    0x00,
  ]),
]);

Uint8List _canonicalAsyncLiftWithPostReturnComponentBytes() => _componentBytes([
  _componentSection(0x07, [0x01, 0x43, 0x00, 0x01, 0x00]),
  _componentSection(0x08, [
    0x01,
    0x00,
    0x00,
    0x00,
    0x02,
    0x06,
    0x05,
    0x00,
    0x00,
  ]),
]);

Uint8List _canonicalResultOutOfRangeTypeIndexComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x05,
      0x01,
      0x09,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalResourceTypeComponentBytes() =>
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
      0x08,
      0x03,
      0x01,
      0x02,
      0x00,
    ]);

Uint8List _canonicalResourceCoreFunctionComponentBytes() =>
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
      0x08,
      0x03,
      0x01,
      0x02,
      0x00,
      0x02,
      0x09,
      0x01,
      0x01,
      0x01,
      0x03,
      0x6e,
      0x65,
      0x77,
      0x00,
      0x00,
    ]);

Uint8List _materializedTypeAliasComponentBytes() =>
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
      0x09,
      0x01,
      0x42,
      0x01,
      0x04,
      0x00,
      0x01,
      0x72,
      0x03,
      0x01,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x69,
      0x05,
      0x00,
      0x06,
      0x06,
      0x01,
      0x03,
      0x00,
      0x00,
      0x01,
      0x72,
      0x07,
      0x08,
      0x02,
      0x6a,
      0x00,
      0x00,
      0x40,
      0x00,
      0x00,
      0x02,
    ]);

Uint8List _nestedMaterializedTypeAliasComponentBytes() =>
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
      0x09,
      0x01,
      0x42,
      0x01,
      0x04,
      0x00,
      0x01,
      0x72,
      0x03,
      0x01,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x69,
      0x05,
      0x00,
      0x06,
      0x06,
      0x01,
      0x03,
      0x00,
      0x00,
      0x01,
      0x72,
      0x07,
      0x2b,
      0x01,
      0x42,
      0x07,
      0x02,
      0x03,
      0x02,
      0x01,
      0x01,
      0x01,
      0x69,
      0x00,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x01,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x66,
      0x01,
      0x02,
      0x01,
      0x70,
      0x7d,
      0x01,
      0x40,
      0x01,
      0x02,
      0x78,
      0x73,
      0x03,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x67,
      0x01,
      0x04,
    ]);

Uint8List _importedResourceCanonicalProgramComponentBytes() =>
    Uint8List.fromList(const <int>[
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
      0x07,
      0x03,
      0x02,
      0x00,
      0x04,
      0x00,
      0x03,
      0x00,
    ]);

Uint8List _aliasedInstanceResourceCanonicalProgramComponentBytes() =>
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

Uint8List _instantiatedComponentResourceAliasCanonicalProgramComponentBytes() =>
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
      0x07,
      0x03,
      0x02,
      0x00,
      0x04,
      0x00,
      0x03,
      0x00,
    ]);

Uint8List _canonicalResourceWrongSortTypeIndexComponentBytes() =>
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
      0x02,
      0x01,
      0x7f,
      0x08,
      0x03,
      0x01,
      0x02,
      0x00,
    ]);

Uint8List _canonicalResourceOutOfRangeTypeIndexComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x03,
      0x01,
      0x02,
      0x00,
    ]);

Uint8List _canonicalLiftWrongSortTypeIndexComponentBytes() =>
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
      0x02,
      0x01,
      0x7f,
      0x08,
      0x06,
      0x01,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalLiftOutOfRangeTypeIndexComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x06,
      0x01,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalConflictingStringEncodingComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x08,
      0x07,
      0x01,
      0x01,
      0x00,
      0x00,
      0x02,
      0x00,
      0x01,
    ]);

Uint8List _canonicalDuplicateMemoryOptionComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x08,
      0x09,
      0x01,
      0x01,
      0x00,
      0x00,
      0x02,
      0x03,
      0x00,
      0x03,
      0x01,
    ]);

Uint8List _canonicalLowerWithPostReturnComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x08,
      0x07,
      0x01,
      0x01,
      0x00,
      0x00,
      0x01,
      0x05,
      0x00,
    ]);

Uint8List _canonicalStreamReadWithAsyncComponentBytes() =>
    _canonicalAsyncCopyComponentBytes(0x66, 0x0f);

Uint8List _canonicalAsyncCopyComponentBytes(int typeLead, int opcode) =>
    Uint8List.fromList(<int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x03,
      0x01,
      typeLead,
      0x00,
      0x08,
      0x05,
      0x01,
      opcode,
      0x00,
      0x01,
      0x06,
    ]);

Uint8List _canonicalMemoryOptionOutOfRangeComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x08,
      0x07,
      0x01,
      0x01,
      0x00,
      0x00,
      0x01,
      0x03,
      0x00,
    ]);

Uint8List _canonicalLowerAsyncWithoutMemoryComponentBytes({
  bool isAsync = false,
}) => _componentBytes([
  _componentSection(0x07, [1, isAsync ? 0x43 : 0x40, 0, 1, 0]),
  _componentSection(0x0a, [1, 0, 1, 0x66, 1, 0]),
  _componentSection(0x08, [1, 1, 0, 0, 1, 0x06]),
]);

Uint8List _canonicalErrorContextNewWithoutMemoryComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x03,
      0x01,
      0x1c,
      0x00,
    ]);

Uint8List _canonicalErrorContextDebugMessageWithoutReallocComponentBytes() =>
    Uint8List.fromList(<int>[
      ..._coreExportAliasComponentBytes(),
      0x08,
      0x05,
      0x01,
      0x1d,
      0x01,
      0x03,
      0x00,
    ]);

Uint8List _canonicalErrorContextNewWithAsyncComponentBytes() =>
    Uint8List.fromList(<int>[
      ..._coreExportAliasComponentBytes(),
      0x08,
      0x06,
      0x01,
      0x1c,
      0x02,
      0x03,
      0x00,
      0x06,
    ]);

Uint8List _canonicalTaskReturnWithAsyncComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x06,
      0x01,
      0x09,
      0x01,
      0x00,
      0x01,
      0x06,
    ]);

Uint8List _canonicalContextGetOutOfRangeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x04,
      0x01,
      0x0a,
      0x7f,
      0x02,
    ]);

Uint8List _canonicalTaskReturnStringWithoutMemoryComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x05,
      0x01,
      0x09,
      0x00,
      0x73,
      0x00,
    ]);

Uint8List _canonicalTaskReturnBorrowResultComponentBytes() =>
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
      0x06,
      0x02,
      0x3f,
      0x7f,
      0x00,
      0x68,
      0x00,
      0x08,
      0x06,
      0x01,
      0x09,
      0x00,
      0x01,
      0x01,
      0x00,
    ]);

Uint8List _canonicalLowerStringParamWithoutMemoryComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x73,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x08,
      0x05,
      0x01,
      0x01,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalLowerStringResultWithoutReallocComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x08,
      0x05,
      0x01,
      0x01,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalLiftStringParamWithoutReallocComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x73,
      0x01,
      0x00,
      0x08,
      0x06,
      0x01,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalLiftStringResultWithoutMemoryComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x08,
      0x06,
      0x01,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _canonicalWaitableSetWaitMemoryOutOfRangeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x04,
      0x01,
      0x20,
      0x00,
      0x00,
    ]);

Uint8List _canonicalThreadNewIndirectTableOutOfRangeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x04,
      0x01,
      0x27,
      0x00,
      0x00,
    ]);

Uint8List _canonicalStreamNewComponentBytes() => Uint8List.fromList(const <int>[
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
  0x66,
  0x01,
  0x73,
  0x08,
  0x03,
  0x01,
  0x0e,
  0x00,
]);

Uint8List _canonicalStreamReadWithoutMemoryComponentBytes() =>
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
      0x66,
      0x01,
      0x73,
      0x08,
      0x04,
      0x01,
      0x0f,
      0x00,
      0x00,
    ]);

Uint8List _canonicalStreamReadWithReallocComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x37,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x09,
      0x01,
      0x60,
      0x04,
      0x7f,
      0x7f,
      0x7f,
      0x7f,
      0x01,
      0x7f,
      0x03,
      0x02,
      0x01,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x11,
      0x02,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x07,
      0x72,
      0x65,
      0x61,
      0x6c,
      0x6c,
      0x6f,
      0x63,
      0x00,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x04,
      0x00,
      0x41,
      0x00,
      0x0b,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x06,
      0x15,
      0x02,
      0x00,
      0x02,
      0x01,
      0x00,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x00,
      0x00,
      0x01,
      0x00,
      0x07,
      0x72,
      0x65,
      0x61,
      0x6c,
      0x6c,
      0x6f,
      0x63,
      0x07,
      0x04,
      0x01,
      0x66,
      0x01,
      0x73,
      0x08,
      0x08,
      0x01,
      0x0f,
      0x00,
      0x02,
      0x03,
      0x00,
      0x04,
      0x00,
    ]);

Uint8List _canonicalStreamReadWithReallocWithoutMemoryComponentBytes() =>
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
      0x66,
      0x01,
      0x73,
      0x08,
      0x06,
      0x01,
      0x0f,
      0x00,
      0x01,
      0x04,
      0x00,
    ]);

Uint8List _canonicalStringStreamReadWithoutReallocComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x06,
      0x09,
      0x01,
      0x00,
      0x02,
      0x01,
      0x00,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x07,
      0x04,
      0x01,
      0x66,
      0x01,
      0x73,
      0x08,
      0x06,
      0x01,
      0x0f,
      0x00,
      0x01,
      0x03,
      0x00,
    ]);

Uint8List _canonicalStringStreamWriteWithoutReallocComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x06,
      0x09,
      0x01,
      0x00,
      0x02,
      0x01,
      0x00,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x07,
      0x04,
      0x01,
      0x66,
      0x01,
      0x73,
      0x08,
      0x06,
      0x01,
      0x10,
      0x00,
      0x01,
      0x03,
      0x00,
    ]);

Uint8List _canonicalStringFutureReadWithoutReallocComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x06,
      0x09,
      0x01,
      0x00,
      0x02,
      0x01,
      0x00,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x07,
      0x04,
      0x01,
      0x65,
      0x01,
      0x73,
      0x08,
      0x06,
      0x01,
      0x16,
      0x00,
      0x01,
      0x03,
      0x00,
    ]);

Uint8List _canonicalStringFutureWriteWithoutReallocComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x01,
      0x16,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x01,
      0x00,
      0x00,
      0x00,
      0x05,
      0x03,
      0x01,
      0x00,
      0x01,
      0x07,
      0x07,
      0x01,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x02,
      0x00,
      0x02,
      0x04,
      0x01,
      0x00,
      0x00,
      0x00,
      0x06,
      0x09,
      0x01,
      0x00,
      0x02,
      0x01,
      0x00,
      0x03,
      0x6d,
      0x65,
      0x6d,
      0x07,
      0x04,
      0x01,
      0x65,
      0x01,
      0x73,
      0x08,
      0x06,
      0x01,
      0x17,
      0x00,
      0x01,
      0x03,
      0x00,
    ]);

Uint8List _canonicalStreamNewTypeOutOfRangeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x03,
      0x01,
      0x0e,
      0x00,
    ]);

Uint8List _canonicalFutureNewWrongSortTypeComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x08,
      0x03,
      0x01,
      0x15,
      0x00,
    ]);

Uint8List _typeDefinitionsComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x22,
  0x05,
  0x6f,
  0x02,
  0x7d,
  0x79,
  0x40,
  0x01,
  0x01,
  0x78,
  0x73,
  0x00,
  0x00,
  0x72,
  0x02,
  0x01,
  0x61,
  0x73,
  0x01,
  0x62,
  0x79,
  0x71,
  0x02,
  0x01,
  0x61,
  0x01,
  0x73,
  0x00,
  0x01,
  0x62,
  0x00,
  0x00,
  0x3f,
  0x7f,
  0x00,
]);

Uint8List _componentInstanceTypesComponentBytes() =>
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
      0x26,
      0x02,
      0x42,
      0x02,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
      0x41,
      0x04,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x03,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x62,
      0x01,
      0x01,
    ]);

Uint8List _duplicateTypeDeclarationImportNamesComponentBytes() =>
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
      0x0f,
      0x01,
      0x41,
      0x02,
      0x03,
      0x00,
      0x01,
      0x61,
      0x02,
      0x73,
      0x03,
      0x00,
      0x01,
      0x61,
      0x02,
      0x73,
    ]);

Uint8List _caseFoldedDuplicateTypeDeclarationImportNamesComponentBytes() =>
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
      0x1b,
      0x01,
      0x41,
      0x02,
      0x03,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x62,
      0x61,
      0x72,
      0x02,
      0x73,
      0x03,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x42,
      0x41,
      0x52,
      0x02,
      0x73,
    ]);

Uint8List _versionedDuplicateTypeDeclarationImportNamesComponentBytes() =>
    _componentTypeWithDeclarations([
      _componentTypeValueImportDeclaration(
        'foo:bar/baz@1',
        versionSuffix: '.0.0',
      ),
      _componentTypeValueImportDeclaration(
        'foo:bar/baz@1',
        versionSuffix: '.2.0',
      ),
    ]);

Uint8List _structuredDuplicateTypeDeclarationImportNamesComponentBytes() =>
    _componentTypeWithDeclarations([
      _componentTypeValueImportDeclaration('foo'),
      _componentTypeValueImportDeclaration('[method]foo.foo'),
    ]);

Uint8List _typeDeclarationExportBeforeTypeComponentBytes() =>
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
      0x0e,
      0x01,
      0x42,
      0x02,
      0x04,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
    ]);

Uint8List _typeDeclarationLocalValueTypeComponentBytes() =>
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
      0x0a,
      0x01,
      0x42,
      0x02,
      0x01,
      0x73,
      0x01,
      0x40,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _typeDeclarationResourceImportComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x41,
      0x02,
      0x03,
      0x00,
      0x01,
      0x72,
      0x03,
      0x01,
      0x01,
      0x68,
      0x00,
    ], count: 1);

Uint8List _typeDeclarationLocalCoreModuleImportComponentBytes() =>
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
      0x0d,
      0x01,
      0x41,
      0x02,
      0x00,
      0x50,
      0x00,
      0x03,
      0x00,
      0x01,
      0x6d,
      0x00,
      0x11,
      0x00,
    ]);

Uint8List _typeDeclarationCoreModuleImportBeforeCoreTypeComponentBytes() =>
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
      0x0a,
      0x01,
      0x41,
      0x01,
      0x03,
      0x00,
      0x01,
      0x6d,
      0x00,
      0x11,
      0x00,
    ]);

Uint8List _typeDeclarationLocalTypeAliasComponentBytes() =>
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
      0x13,
      0x01,
      0x42,
      0x03,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x02,
      0x03,
      0x02,
      0x00,
      0x00,
      0x04,
      0x00,
      0x01,
      0x61,
      0x01,
      0x01,
    ]);

Uint8List _typeDeclarationAliasBeforeTypeComponentBytes() =>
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
      0x08,
      0x01,
      0x42,
      0x01,
      0x02,
      0x03,
      0x02,
      0x00,
      0x00,
    ]);

Uint8List _typeDeclarationNestedOuterAliasComponentBytes() =>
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
      0x16,
      0x01,
      0x42,
      0x02,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x01,
      0x42,
      0x02,
      0x02,
      0x03,
      0x02,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
    ]);

Uint8List _typeDeclarationOuterAliasDepthOutOfRangeComponentBytes() =>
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
      0x0b,
      0x01,
      0x42,
      0x01,
      0x01,
      0x42,
      0x01,
      0x02,
      0x03,
      0x02,
      0x03,
      0x00,
    ]);

Uint8List _typeDeclarationContainingComponentOuterAliasComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x73,
      0x42,
      0x01,
      0x02,
      0x03,
      0x02,
      0x01,
      0x00,
    ], count: 2);

Uint8List _typeDeclarationOuterResourceAliasComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x3f,
      0x7f,
      0x00,
      0x42,
      0x01,
      0x02,
      0x03,
      0x02,
      0x01,
      0x00,
    ], count: 2);

Uint8List _nestedComponentOuterResourceAliasComponentBytes() =>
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
      0x04,
      0x0f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x01,
      0x00,
    ]);

Uint8List _nestedComponentScopedResourceAliasComponentBytes() =>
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
      0x25,
      0x02,
      0x42,
      0x04,
      0x04,
      0x00,
      0x01,
      0x72,
      0x03,
      0x01,
      0x01,
      0x69,
      0x00,
      0x01,
      0x71,
      0x01,
      0x06,
      0x66,
      0x61,
      0x69,
      0x6c,
      0x65,
      0x64,
      0x01,
      0x01,
      0x00,
      0x04,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x03,
      0x00,
      0x02,
      0x73,
      0x0a,
      0x0a,
      0x01,
      0x00,
      0x05,
      0x74,
      0x79,
      0x70,
      0x65,
      0x73,
      0x05,
      0x00,
      0x06,
      0x0a,
      0x01,
      0x03,
      0x00,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x04,
      0x0f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x01,
      0x02,
    ]);

Uint8List _grandchildComponentOuterResourceAliasComponentBytes() =>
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
      0x04,
      0x19,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x04,
      0x0f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x02,
      0x00,
    ]);

Uint8List _nestedComponentTypeOuterPureAliasComponentBytes() =>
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
      0x02,
      0x01,
      0x73,
      0x04,
      0x12,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x08,
      0x01,
      0x41,
      0x01,
      0x02,
      0x03,
      0x02,
      0x02,
      0x00,
    ]);

Uint8List _nestedComponentTypeOuterResourceAliasComponentBytes() =>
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
      0x04,
      0x12,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x08,
      0x01,
      0x41,
      0x01,
      0x02,
      0x03,
      0x02,
      0x02,
      0x00,
    ]);

Uint8List _nestedComponentOuterTypeAliasOutOfRangeComponentBytes() =>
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
      0x02,
      0x01,
      0x73,
      0x04,
      0x0f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x01,
      0x01,
    ]);

Uint8List _typeDeclarationOuterAliasScopedReferencesComponentBytes() =>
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
      0x2b,
      0x01,
      0x42,
      0x04,
      0x01,
      0x6b,
      0x73,
      0x04,
      0x00,
      0x08,
      0x72,
      0x65,
      0x73,
      0x6f,
      0x75,
      0x72,
      0x63,
      0x65,
      0x03,
      0x01,
      0x01,
      0x71,
      0x01,
      0x06,
      0x66,
      0x61,
      0x69,
      0x6c,
      0x65,
      0x64,
      0x01,
      0x00,
      0x00,
      0x04,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x03,
      0x00,
      0x02,
      0x0a,
      0x0a,
      0x01,
      0x00,
      0x05,
      0x74,
      0x79,
      0x70,
      0x65,
      0x73,
      0x05,
      0x00,
      0x06,
      0x16,
      0x02,
      0x03,
      0x00,
      0x00,
      0x08,
      0x72,
      0x65,
      0x73,
      0x6f,
      0x75,
      0x72,
      0x63,
      0x65,
      0x03,
      0x00,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x07,
      0x13,
      0x01,
      0x42,
      0x02,
      0x02,
      0x03,
      0x02,
      0x01,
      0x02,
      0x04,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x03,
      0x00,
      0x00,
    ]);

Uint8List _nestedComponentOuterAliasScopedReferencesComponentBytes() =>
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
      0x2b,
      0x01,
      0x42,
      0x04,
      0x01,
      0x6b,
      0x73,
      0x04,
      0x00,
      0x08,
      0x72,
      0x65,
      0x73,
      0x6f,
      0x75,
      0x72,
      0x63,
      0x65,
      0x03,
      0x01,
      0x01,
      0x71,
      0x01,
      0x06,
      0x66,
      0x61,
      0x69,
      0x6c,
      0x65,
      0x64,
      0x01,
      0x00,
      0x00,
      0x04,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x03,
      0x00,
      0x02,
      0x0a,
      0x0a,
      0x01,
      0x00,
      0x05,
      0x74,
      0x79,
      0x70,
      0x65,
      0x73,
      0x05,
      0x00,
      0x06,
      0x0a,
      0x01,
      0x03,
      0x00,
      0x00,
      0x05,
      0x65,
      0x72,
      0x72,
      0x6f,
      0x72,
      0x04,
      0x28,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x06,
      0x02,
      0x3f,
      0x7f,
      0x00,
      0x69,
      0x00,
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x01,
      0x01,
      0x04,
      0x0f,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x06,
      0x05,
      0x01,
      0x03,
      0x02,
      0x01,
      0x02,
    ]);

Uint8List _typeDeclarationFunctionAliasComponentBytes() =>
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
      0x08,
      0x01,
      0x42,
      0x01,
      0x02,
      0x01,
      0x02,
      0x00,
      0x00,
    ]);

Uint8List _typeDeclarationFunctionExportDoesNotIntroduceTypeComponentBytes() =>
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
      0x14,
      0x01,
      0x42,
      0x03,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x61,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x62,
      0x01,
      0x01,
    ]);

Uint8List _caseFoldedDuplicateTypeDeclarationExportNamesComponentBytes() =>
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
      0x20,
      0x01,
      0x42,
      0x03,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x04,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x62,
      0x61,
      0x72,
      0x01,
      0x00,
      0x04,
      0x00,
      0x07,
      0x66,
      0x6f,
      0x6f,
      0x2d,
      0x42,
      0x41,
      0x52,
      0x01,
      0x00,
    ]);

Uint8List _versionedDuplicateTypeDeclarationExportNamesComponentBytes() =>
    _componentInstanceTypeWithFunctionExportDeclarations([
      _componentTypeFunctionExportDeclaration(
        'foo:bar/baz@1',
        0,
        versionSuffix: '.0.0',
      ),
      _componentTypeFunctionExportDeclaration(
        'foo:bar/baz@1',
        0,
        versionSuffix: '.2.0',
      ),
    ]);

Uint8List _structuredDuplicateTypeDeclarationExportNamesComponentBytes() =>
    _componentInstanceTypeWithFunctionExportDeclarations([
      _componentTypeFunctionExportDeclaration('foo', 0),
      _componentTypeFunctionExportDeclaration('[method]foo.foo', 0),
    ]);

Uint8List _typeDeclarationComponentExportDoesNotIntroduceTypeComponentBytes() =>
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
      0x12,
      0x01,
      0x42,
      0x03,
      0x01,
      0x41,
      0x00,
      0x04,
      0x00,
      0x01,
      0x61,
      0x04,
      0x00,
      0x04,
      0x00,
      0x01,
      0x62,
      0x04,
      0x01,
    ]);

Uint8List _typeDeclarationInstanceExportDoesNotIntroduceTypeComponentBytes() =>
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
      0x12,
      0x01,
      0x42,
      0x03,
      0x01,
      0x42,
      0x00,
      0x04,
      0x00,
      0x01,
      0x61,
      0x05,
      0x00,
      0x04,
      0x00,
      0x01,
      0x62,
      0x05,
      0x01,
    ]);

Uint8List _typeDeclarationExportIntroducesEqualityTypeComponentBytes() =>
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
      0x15,
      0x01,
      0x42,
      0x03,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x04,
      0x00,
      0x01,
      0x74,
      0x03,
      0x00,
      0x00,
      0x04,
      0x00,
      0x01,
      0x66,
      0x01,
      0x01,
    ]);

Uint8List _typeDeclarationEqualityTypeExportBeforeTypeComponentBytes() =>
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
      0x0a,
      0x01,
      0x42,
      0x01,
      0x04,
      0x00,
      0x01,
      0x74,
      0x03,
      0x00,
      0x00,
    ]);

Uint8List _typeDeclarationExportIntroducesResourceTypeComponentBytes() =>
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
      0x0c,
      0x01,
      0x42,
      0x02,
      0x04,
      0x00,
      0x01,
      0x72,
      0x03,
      0x01,
      0x01,
      0x69,
      0x00,
    ]);

Uint8List _typeDeclarationDirectResourceTypeComponentBytes() =>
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
      0x07,
      0x01,
      0x42,
      0x01,
      0x01,
      0x3f,
      0x7f,
      0x00,
    ]);

Uint8List _startComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x00,
  0x73,
  0x0a,
  0x06,
  0x01,
  0x00,
  0x01,
  0x66,
  0x01,
  0x00,
  0x09,
  0x03,
  0x00,
  0x00,
  0x01,
  0x00,
  0x16,
  0x0e,
  0x63,
  0x6f,
  0x6d,
  0x70,
  0x6f,
  0x6e,
  0x65,
  0x6e,
  0x74,
  0x2d,
  0x6e,
  0x61,
  0x6d,
  0x65,
  0x01,
  0x05,
  0x01,
  0x01,
  0x00,
  0x01,
  0x66,
]);

Uint8List _startArgumentsComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x09,
  0x05,
  0x03,
  0x02,
  0x01,
  0x02,
  0x04,
]);

Uint8List _startNoResultComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x05,
  0x01,
  0x40,
  0x00,
  0x01,
  0x00,
  0x0a,
  0x06,
  0x01,
  0x00,
  0x01,
  0x66,
  0x01,
  0x00,
  0x09,
  0x03,
  0x00,
  0x00,
  0x00,
]);

Uint8List _startOutOfRangeFunctionIndexComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x09,
      0x03,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _startAliasedFunctionArgumentCountMismatchComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x7f,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x05,
      0x08,
      0x01,
      0x01,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x06,
      0x06,
      0x01,
      0x01,
      0x00,
      0x00,
      0x01,
      0x66,
      0x09,
      0x03,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _startInstantiatedFunctionArgumentCountMismatchComponentBytes() =>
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
      0x23,
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x7f,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x0b,
      0x07,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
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
      0x01,
      0x00,
      0x00,
      0x01,
      0x66,
      0x09,
      0x03,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _startOutOfRangeValueArgumentComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x7f,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x09,
      0x04,
      0x00,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _startArgumentDefinedAfterStartComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x7f,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x09,
      0x04,
      0x00,
      0x01,
      0x00,
      0x00,
      0x0c,
      0x04,
      0x01,
      0x7f,
      0x01,
      0x01,
    ]);

Uint8List _canonicalLowerFunctionDefinedAfterComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x05,
      0x01,
      0x01,
      0x00,
      0x00,
      0x00,
      0x07,
      0x05,
      0x01,
      0x40,
      0x00,
      0x00,
      0x73,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _startArgumentCountMismatchComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x79,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x09,
      0x03,
      0x00,
      0x00,
      0x00,
    ]);

Uint8List _startArgumentTypeMismatchComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x79,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x76,
      0x02,
      0x73,
      0x09,
      0x04,
      0x00,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _startAliasedValueArgumentTypeMismatchComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x79,
      0x01,
      0x00,
      0x0a,
      0x0b,
      0x02,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x00,
      0x01,
      0x76,
      0x02,
      0x73,
      0x05,
      0x08,
      0x01,
      0x01,
      0x01,
      0x00,
      0x01,
      0x76,
      0x02,
      0x00,
      0x06,
      0x06,
      0x01,
      0x02,
      0x00,
      0x00,
      0x01,
      0x76,
      0x09,
      0x04,
      0x00,
      0x01,
      0x01,
      0x00,
    ]);

Uint8List _startInstantiatedValueArgumentTypeMismatchComponentBytes() =>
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
      0x08,
      0x01,
      0x40,
      0x01,
      0x01,
      0x78,
      0x79,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x04,
      0x19,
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
      0x76,
      0x02,
      0x73,
      0x0b,
      0x07,
      0x01,
      0x00,
      0x01,
      0x76,
      0x02,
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
      0x02,
      0x00,
      0x00,
      0x01,
      0x76,
      0x09,
      0x04,
      0x00,
      0x01,
      0x00,
      0x00,
    ]);

Uint8List _startResultCountMismatchComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x09,
      0x03,
      0x00,
      0x00,
      0x01,
    ]);

Uint8List _valueDefinitionsComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x0c,
  0x0f,
  0x03,
  0x7f,
  0x01,
  0x01,
  0x79,
  0x04,
  0x03,
  0x00,
  0x00,
  0x00,
  0x73,
  0x03,
  0x02,
  0x68,
  0x69,
]);

Uint8List _valueDefinitionWrongSortTypeIndexComponentBytes() =>
    _componentBytes([
      _componentFunctionTypeSection(),
      _componentSection(0x0c, const <int>[0x01, 0x00, 0x00]),
    ]);

Uint8List _valueDefinitionOutOfRangeTypeIndexComponentBytes() =>
    _componentBytes([
      _componentSection(0x0c, const <int>[0x01, 0x00, 0x00]),
    ]);

Uint8List _typedValueDefinitionsComponentBytes() =>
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
      0x05,
      0x01,
      0x6f,
      0x02,
      0x7d,
      0x7b,
      0x0c,
      0x06,
      0x01,
      0x00,
      0x03,
      0x05,
      0x34,
      0x12,
    ]);

Uint8List _variableSizeValueDefinitionsComponentBytes() =>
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
      0x05,
      0x01,
      0x6f,
      0x02,
      0x7d,
      0x73,
      0x0c,
      0x07,
      0x01,
      0x00,
      0x04,
      0x05,
      0x02,
      0x68,
      0x69,
    ]);

Uint8List _fixedListValueDefinitionsComponentBytes() =>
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
      0x67,
      0x7d,
      0x03,
      0x0c,
      0x06,
      0x01,
      0x00,
      0x03,
      0x01,
      0x02,
      0x03,
    ]);

Uint8List _enumFlagsValueDefinitionsComponentBytes() =>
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
      0x11,
      0x02,
      0x6d,
      0x03,
      0x01,
      0x61,
      0x01,
      0x62,
      0x01,
      0x63,
      0x6e,
      0x03,
      0x01,
      0x61,
      0x01,
      0x62,
      0x01,
      0x63,
      0x0c,
      0x0a,
      0x02,
      0x00,
      0x04,
      0x02,
      0x00,
      0x00,
      0x00,
      0x01,
      0x01,
      0x05,
    ]);

Uint8List _optionResultValueDefinitionsComponentBytes() =>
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
      0x08,
      0x02,
      0x6b,
      0x73,
      0x6a,
      0x01,
      0x7d,
      0x01,
      0x73,
      0x0c,
      0x11,
      0x03,
      0x00,
      0x04,
      0x01,
      0x02,
      0x68,
      0x69,
      0x01,
      0x02,
      0x00,
      0x07,
      0x01,
      0x04,
      0x01,
      0x02,
      0x6e,
      0x6f,
    ]);

Uint8List _variantValueDefinitionsComponentBytes() =>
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
      0x11,
      0x01,
      0x71,
      0x02,
      0x04,
      0x6e,
      0x6f,
      0x6e,
      0x65,
      0x00,
      0x00,
      0x03,
      0x6e,
      0x75,
      0x6d,
      0x01,
      0x7d,
      0x00,
      0x0c,
      0x08,
      0x01,
      0x00,
      0x05,
      0x01,
      0x00,
      0x00,
      0x00,
      0x09,
    ]);

Uint8List _duplicateRecordLabelsTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x72,
      0x02,
      0x01,
      0x61,
      0x7d,
      0x01,
      0x61,
      0x7b,
    ]);

Uint8List _duplicateVariantLabelsTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x71,
      0x02,
      0x01,
      0x61,
      0x00,
      0x00,
      0x01,
      0x61,
      0x00,
      0x00,
    ]);

Uint8List _duplicateFlagsLabelsTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x6e,
      0x02,
      0x01,
      0x61,
      0x01,
      0x61,
    ]);

Uint8List _duplicateEnumLabelsTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x6d,
      0x02,
      0x01,
      0x61,
      0x01,
      0x61,
    ]);

Uint8List _emptyRecordTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x72, 0x00]);

Uint8List _emptyVariantTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x71, 0x00]);

Uint8List _emptyFlagsTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x6e, 0x00]);

Uint8List _emptyEnumTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x6d, 0x00]);

Uint8List _emptyTupleTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x6f, 0x00]);

Uint8List _tooManyFlagsTypeComponentBytes() {
  final typeBytes = <int>[0x6e, 0x21];
  for (var i = 1; i <= 33; i++) {
    final label = 'f$i'.codeUnits;
    typeBytes
      ..add(label.length)
      ..addAll(label);
  }
  return _componentWithSingleTypeDefinitionBytes(typeBytes);
}

Uint8List _emptyFunctionParameterNameTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x40,
      0x01,
      0x00,
      0x73,
      0x01,
      0x00,
    ]);

Uint8List _conflictingFunctionParameterNamesTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x40,
      0x02,
      0x03,
      0x66,
      0x6f,
      0x6f,
      0x73,
      0x03,
      0x46,
      0x4f,
      0x4f,
      0x79,
      0x01,
      0x00,
    ]);

Uint8List _functionResultWrongSortTypeIndexComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x42,
      0x00,
      0x40,
      0x00,
      0x00,
      0x00,
    ], count: 2);

Uint8List _listElementOutOfRangeTypeIndexComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x70, 0x01]);

Uint8List _ownedResourceTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x3f,
      0x7f,
      0x00,
      0x69,
      0x00,
    ], count: 2);

Uint8List _resourceDestructorFunctionComponentBytes() =>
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
      0x05,
      0x01,
      0x40,
      0x00,
      0x01,
      0x00,
      0x0a,
      0x06,
      0x01,
      0x00,
      0x01,
      0x66,
      0x01,
      0x00,
      0x07,
      0x05,
      0x01,
      0x3f,
      0x7f,
      0x01,
      0x00,
    ]);

// Core module: one function with an unreachable body, valid for every tested
// signature. The component aliases it, optionally through an inline instance,
// and declares resource (rep i32) (dtor <core function index>).
Uint8List _resourceDestructorCoreFunctionBytes({
  List<int> params = const [0x7f],
  List<int> results = const [],
  bool imported = false,
  bool inlineAlias = false,
  bool padding = false,
  int? typeAliasDepth,
  bool forwardTypeAlias = false,
  bool importedFunctionPrefix = false,
}) {
  final signature = [
    0x60,
    params.length,
    ...params,
    results.length,
    ...results,
  ];
  final name = _componentNameBytes('dtor');
  final module = [
    0,
    97,
    115,
    109,
    1,
    0,
    0,
    0,
    ..._componentSection(1, [
      importedFunctionPrefix ? 2 : 1,
      ...signature,
      if (importedFunctionPrefix) ...[0x60, 1, 0x7e, 0],
    ]),
    if (importedFunctionPrefix)
      ..._componentSection(2, [
        1,
        ..._componentNameBytes('h'),
        ..._componentNameBytes('unused'),
        0,
        1,
      ]),
    ..._componentSection(3, [1, 0]),
    ..._componentSection(7, [1, ...name, 0, importedFunctionPrefix ? 1 : 0]),
    ..._componentSection(10, [1, 3, 0, 0, 0x0b]),
  ];
  return _componentBytes([
    if (padding) ...[
      _componentFunctionTypeSection(),
      _componentSingleFunctionImportSection('padding'),
    ],
    if (importedFunctionPrefix) ...[
      _componentSection(1, [
        0,
        97,
        115,
        109,
        1,
        0,
        0,
        0,
        ..._componentSection(1, [1, 0x60, 1, 0x7e, 0]),
        ..._componentSection(3, [1, 0]),
        ..._componentSection(7, [1, ..._componentNameBytes('unused'), 0, 0]),
        ..._componentSection(10, [1, 2, 0, 0x0b]),
      ]),
      _componentSection(2, [1, 0, 0, 0]),
    ],
    if (imported) ...[
      if (typeAliasDepth == 1 && !forwardTypeAlias)
        _componentSection(3, [1, ...signature]),
      _componentSection(3, [
        1,
        0x50,
        typeAliasDepth == 0 ? 3 : 2,
        if (typeAliasDepth != 1) ...[1, ...signature],
        if (typeAliasDepth != null) ...[
          2,
          0x10,
          1,
          typeAliasDepth,
          forwardTypeAlias ? 1 : 0,
        ],
        3,
        ...name,
        0,
        typeAliasDepth == 0 ? 1 : 0,
      ]),
      if (forwardTypeAlias) _componentSection(3, [1, ...signature]),
      _componentSection(10, [
        1,
        0,
        ..._componentNameBytes('m'),
        0,
        0x11,
        typeAliasDepth == 1 && !forwardTypeAlias ? 1 : 0,
      ]),
    ] else
      _componentSection(1, module),
    _componentSection(2, [
      1,
      0,
      importedFunctionPrefix ? 1 : 0,
      importedFunctionPrefix ? 1 : 0,
      if (importedFunctionPrefix) ...[..._componentNameBytes('h'), 0x12, 0],
    ]),
    _componentSection(6, [1, 0, 0, 1, importedFunctionPrefix ? 1 : 0, ...name]),
    if (inlineAlias) ...[
      _componentSection(2, [1, 1, 1, ...name, 0, 0]),
      _componentSection(6, [1, 0, 0, 1, 1, ...name]),
    ],
    _componentSection(7, [1, 0x3f, 0x7f, 1, inlineAlias ? 1 : 0]),
  ]);
}

Uint8List _moduleOuterAliasInTypeBytes(
  int kind, {
  bool forward = false,
  bool recursive = false,
  bool wrongModuleType = false,
}) {
  final function = [
    0x00,
    if (recursive) ...[0x4e, 0x02, 0x60, 0x00, 0x00],
    0x60,
    0x01,
    0x7f,
    0x00,
  ];
  final module = [
    0x00,
    0x50,
    0x02,
    0x02,
    0x10,
    0x01,
    0x01,
    forward || recursive ? 1 : 0,
    0x03,
    ..._componentNameBytes('dtor'),
    0x00,
    0x00,
  ];
  return _componentBytes([
    _componentSection(0x07, [
      0x01,
      kind,
      recursive ? 0x03 : 0x02,
      if (!forward) ...function,
      ...module,
      if (forward) ...function,
      if (recursive) ...[
        0x04,
        ..._componentExternNameBytes('m', null),
        0x00,
        0x11,
        wrongModuleType ? 0x01 : 0x02,
      ],
    ]),
  ]);
}

Uint8List _resourceDestructorLowerBytes(int parameter, int? result) =>
    _componentBytes([
      _componentSection(7, [
        1,
        0x40,
        1,
        ..._componentNameBytes('rep'),
        parameter,
        if (result == null) ...[1, 0] else ...[0, result],
      ]),
      _componentSingleFunctionImportSection('dtor'),
      _componentSection(8, [1, 1, 0, 0, 0]),
      _componentSection(7, [1, 0x3f, 0x7f, 1, 0]),
    ]);

Uint8List _resourceDestructorBuiltinBytes(int opcode) => _componentBytes([
  _componentSection(7, [1, 0x3f, 0x7f, 0]),
  _componentFunctionTypeSection(),
  _componentSection(10, [
    1,
    ..._componentExternNameBytes('padding', null),
    1,
    1,
  ]),
  _componentSection(8, [1, opcode, if (opcode >= 2 && opcode <= 4) 0]),
  _componentSection(7, [1, 0x3f, 0x7f, 1, 0]),
]);

Uint8List _resourceExternrefRepresentationTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x3f, 0x6f, 0x00]);

Uint8List _resourceRefEqRepresentationTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x3f,
      0x64,
      0x6d,
      0x00,
    ]);

Uint8List _resourceInvalidRepresentationTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x3f, 0x00, 0x00]);

Uint8List _resourceDestructorOutOfRangeFunctionComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[
      0x3f,
      0x7f,
      0x01,
      0x00,
    ]);

Uint8List _ownedWrongSortTypeIndexComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[0x7f, 0x69, 0x00], count: 2);

Uint8List _borrowedOutOfRangeTypeIndexComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x68, 0x01]);

Uint8List _streamStringTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x66, 0x01, 0x73]);

Uint8List _streamCharTypeComponentBytes() =>
    _componentWithSingleTypeDefinitionBytes(const <int>[0x66, 0x01, 0x74]);

Uint8List _streamOwnTypeComponentBytes() => _componentWithTypeDefinitionsBytes(
  const <int>[0x3f, 0x7f, 0x00, 0x69, 0x00, 0x66, 0x01, 0x01],
  count: 3,
);

Uint8List _streamBorrowTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x3f,
      0x7f,
      0x00,
      0x68,
      0x00,
      0x66,
      0x01,
      0x01,
    ], count: 3);

Uint8List _futureBorrowTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x3f,
      0x7f,
      0x00,
      0x68,
      0x00,
      0x65,
      0x01,
      0x01,
    ], count: 3);

Uint8List _nestedStreamTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x66,
      0x01,
      0x73,
      0x66,
      0x01,
      0x00,
    ], count: 2);

Uint8List _futureStreamTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x66,
      0x01,
      0x73,
      0x65,
      0x01,
      0x00,
    ], count: 2);

Uint8List _functionOwnResultTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x3f,
      0x7f,
      0x00,
      0x69,
      0x00,
      0x40,
      0x00,
      0x00,
      0x01,
    ], count: 3);

Uint8List _functionBorrowResultTypeComponentBytes() =>
    _componentWithTypeDefinitionsBytes(const <int>[
      0x3f,
      0x7f,
      0x00,
      0x68,
      0x00,
      0x40,
      0x00,
      0x00,
      0x01,
    ], count: 3);

Uint8List _componentWithSingleTypeDefinitionBytes(List<int> typeBytes) =>
    _componentWithTypeDefinitionsBytes(typeBytes, count: 1);

Uint8List _componentWithTypeDefinitionsBytes(
  List<int> typeBytes, {
  required int count,
}) => _componentBytes([
  _componentSection(7, [..._varUint32(count), ...typeBytes]),
]);

Uint8List _truncatedSectionComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x04,
  0x6e,
]);

Uint8List _emptyCoreModuleBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x01,
  0x00,
  0x00,
  0x00,
]);
