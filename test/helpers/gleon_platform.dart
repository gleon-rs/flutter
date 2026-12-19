import 'package:gleon/src/core/hook/native_target.dart';

/// The platforms of the gleon engine.
extension GleonPlatform on NativeTarget {
  /// The OS and architecture gleon names this target by (Rust's
  /// `std::env::consts` names), e.g. `macos-aarch64`; the key of a platform
  /// adds the OS version between them (`macos-27-aarch64`).
  String get gleonPlatform => switch (rustTriple.split('-')) {
    [final rustArch, ...] => '$os-$rustArch',
    _ => key,
  };
}
