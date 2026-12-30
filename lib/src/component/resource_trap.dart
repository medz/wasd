// Internal canonical ABI faults; deliberately absent from package entrypoints.
// ignore_for_file: public_member_api_docs

enum ComponentResourceTrapKind { unknownHandle, wrongType, borrowed }

final class ComponentResourceTrap extends StateError {
  ComponentResourceTrap.unknownHandle(this.handle)
    : kind = ComponentResourceTrapKind.unknownHandle,
      super('Unknown component handle index: $handle.');

  ComponentResourceTrap.wrongEndpoint(this.handle, String type)
    : kind = ComponentResourceTrapKind.wrongType,
      super('Component resource handle $handle does not contain $type.');

  ComponentResourceTrap.wrongKind(this.handle)
    : kind = ComponentResourceTrapKind.wrongType,
      super('Component handle $handle has a different kind.');

  ComponentResourceTrap.wrongType(this.handle)
    : kind = ComponentResourceTrapKind.wrongType,
      super('Component resource handle $handle has a different resource type.');

  ComponentResourceTrap.borrowed(this.handle)
    : kind = ComponentResourceTrapKind.borrowed,
      super('Cannot release lent component resource: $handle.');

  final ComponentResourceTrapKind kind;
  final int handle;
}
