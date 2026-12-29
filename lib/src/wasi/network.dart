/// Network capabilities of the built-in WASI component hosts.
///
/// Access is opt-in on the Dart VM. A grant cannot add networking to a JS
/// runtime. Explicitly supplied hosts and callbacks retain their own policy.
enum WASINetworkAccess {
  /// System DNS lookups and TCP/UDP operations, including listening.
  sockets,

  /// Outgoing HTTP and HTTPS requests through the system HTTP client.
  http,
}
