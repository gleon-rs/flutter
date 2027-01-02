import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../compare/golden_tolerance.dart';
import '../compare/pixel_region.dart';
import '../config/gleon_session.dart';
import 'gleon_ffi.dart';
import 'native_outcome.dart';

/// The gleon engine behind the native `gleon-ffi` library.
///
/// The engine does the whole job of a golden (rule resolution, comparison,
/// failure artifacts, case reports, updates); this side passes facts and
/// shows the texts it gets back. Calls are synchronous leaf calls (see
/// `gleon_ffi.dart` for why).
abstract final class NativeEngine {
  /// C contract version this Dart code understands (`ABI_VERSION` in
  /// `gleon-ffi`). Keep both in lockstep.
  static const expectedAbiVersion = 14;

  /// Asked once per process, on the first call.
  // ignore: avoid-explicit-type-declaration, not obvious from the initializer.
  static final int _abiVersion = loadAbiVersion(GleonFfi.abiVersion);

  /// Asked once per process, after the ABI check.
  // ignore: avoid-explicit-type-declaration, not obvious from the initializer.
  static final String _hostPlatform = _text(GleonFfi.hostPlatform());

  /// `gleon_golden` mode: compare the candidate with the golden.
  static const _compareMode = 0;

  /// `gleon_golden` mode: write the candidate as the golden.
  static const _updateMode = 1;

  /// `gleon_golden` candidate format: PNG bytes.
  static const _pngFormat = 0;

  /// `gleon_golden` candidate format: raw straight RGBA8 pixels.
  static const _rawFormat = 1;

  /// `gleon_session_new` flag: each golden belongs to the nearest directory
  /// above it with `.gleon/gleon.yaml`.
  static const _workspacesFlag = 1;

  /// `gleon_session_new` flag: take `GLEON_METRICS`, `GLEON_ARTIFACTS_DIR`,
  /// `GLEON_RUN_ID` and `GLEON_REQUIRE_CANONICAL` from the packed strings
  /// instead of the process environment.
  static const _environmentFlag = 2;

  /// The key of this process's platform, e.g. `macos-27-aarch64`: its OS, the
  /// version of that OS and its architecture. The engine stamps the goldens
  /// it records with it and keeps the case reports of the platform under it;
  /// it is read from the library, never built here, so both always agree.
  ///
  /// Throws a [StateError] when the library is missing or speaks another ABI.
  static String get hostPlatform {
    checkAbiVersion(_abiVersion);

    return _hostPlatform;
  }

  /// Opens a native session: with [hasWorkspaces], each golden belongs to
  /// the nearest directory above it with `.gleon/gleon.yaml`. [environment]
  /// gives the engine's environment variables; when null the native code
  /// reads the process environment.
  ///
  /// Throws a [StateError] when the library is missing or speaks another ABI.
  static Pointer<GleonSessionHandle> openSession({
    required bool hasWorkspaces,
    required GleonEnvironment? environment,
    required GleonIntegration integration,
  }) {
    checkAbiVersion(_abiVersion);
    final GleonIntegration(
      :candidateArtifact,
      :diffArtifact,
      :goldenArtifact,
      :renderer,
      :tool,
      :toolVersion,
    ) = integration;
    final (strings, lengths) = _pack([
      environment?.metrics,
      environment?.artifactsDir,
      environment?.runId,
      environment?.requireCanonical,
      tool,
      toolVersion,
      renderer,
      goldenArtifact,
      candidateArtifact,
      diffArtifact,
    ]);

    return GleonFfi.sessionNew(
      (hasWorkspaces ? _workspacesFlag : 0) |
          (environment == null ? 0 : _environmentFlag),
      strings.address,
      strings.length,
      lengths.address,
      lengths.length,
    );
  }

  /// Compares [candidate] with the golden file at [goldenPath] in [session],
  /// or writes it there when [isUpdate]. The candidate is PNG bytes, or the
  /// raw straight RGBA8 pixels of an image of [rawSize] (never for an
  /// update). [tolerance] null uses the golden's `.gleon/gleon.yaml` rule,
  /// else exact; [masks] add to the rule's. [textRegions] (pixels of a raw
  /// candidate) are compared under [textTolerance] (a share of a tile), null
  /// the rule's, else the golden's default (see `matchesGoldenFile`). An
  /// update writes the golden stamped with this platform, unless one recorded
  /// on another platform still passes. Failure artifacts go to
  /// [failuresDir]; [goldenUri] names the golden in messages.
  ///
  /// The candidate is read in place by the native code; nothing is copied in.
  static NativeOutcome golden(
    GleonSession session, {
    required String goldenPath,
    required String goldenUri,
    required String failuresDir,
    required Uint8List candidate,
    ({int height, int width})? rawSize,
    bool isUpdate = false,
    String? testName,
    GoldenTolerance? tolerance,
    List<PixelRegion> masks = const [],
    List<PixelRegion> textRegions = const [],
    double? textTolerance,
  }) {
    if (session.isDisposed) {
      throw StateError('gleon: the session was disposed.');
    }
    final (strings, lengths) = _pack([
      goldenPath,
      goldenUri,
      failuresDir,
      testName,
    ]);
    final flatMasks = _flat(masks);
    final flatTextRegions = _flat(textRegions);
    final call = Struct.create<GleonCall>()
      ..mode = isUpdate ? _updateMode : _compareMode
      ..candidateFormat = rawSize == null ? _pngFormat : _rawFormat
      ..candidateWidth = rawSize?.width ?? 0
      ..candidateHeight = rawSize?.height ?? 0
      ..textTolerance = textTolerance ?? .nan;
    _writeTolerance(call, tolerance);
    final summary = Struct.create<GleonSummary>();
    GleonFfi.golden(
      session.handle,
      call.address,
      summary.address,
      strings.address,
      strings.length,
      lengths.address,
      lengths.length,
      candidate.address,
      candidate.length,
      flatMasks.address,
      masks.length,
      flatTextRegions.address,
      textRegions.length,
    );

    return _outcome(summary);
  }

  /// The outcome of [summary], its texts copied out and released. A pass
  /// owns no texts: nothing to copy, nothing to free.
  static NativeOutcome _outcome(GleonSummary summary) {
    final GleonSummary(
      :console,
      :errorKind,
      :message,
      :texts,
      :verdict,
      :warning,
    ) = summary;
    if (texts == nullptr) {
      final outcome = NativeVerdict.of(verdict);

      // Every failure has a message: a textless one is a summary the library
      // never wrote (all zeros, verdict `error`).
      return outcome.isPass
          ? NativeOutcome(outcome)
          : const NativeOutcome(
              .error,
              errorKind: .internal,
              message: 'gleon: the native library wrote no result.',
            );
    }
    try {
      return NativeOutcome(
        NativeVerdict.of(verdict),
        errorKind: NativeErrorKind.of(errorKind),
        message: _text(message),
        console: _text(console),
        warning: _text(warning),
      );
    } finally {
      GleonFfi.textsFree(texts);
    }
  }

  /// The ABI version reported by [read], the first native call of a process
  /// (every other call needs a session, which checks it first).
  ///
  /// Throws a [StateError] saying what to do when the library is not there:
  /// `dart:ffi` itself only reports an unresolved symbol. A library that is
  /// there but cannot be loaded by this host (an older glibc, musl) is told
  /// apart from one the build hook never provided (a device, the web).
  @visibleForTesting
  static int loadAbiVersion(int Function() read) {
    try {
      return read();
      // ignore: avoid_catching_errors, dart:ffi reports a missing asset so.
    } on ArgumentError catch (error, stackTrace) {
      Error.throwWithStackTrace(
        StateError(describeLoadError(error)),
        stackTrace,
      );
    }
  }

  /// The signs of a library the dynamic loader of the host refused: a glibc
  /// older than the one it was built against, a C library it does not link
  /// (musl), a missing dependency.
  static const _loaderFailures = [
    'GLIBC_',
    'cannot open shared object',
    'dlopen',
    'image not found',
    'LoadLibrary',
    'is not a valid Win32',
  ];

  /// The signs of a library file that is not there (any more): the loader
  /// of macOS, Linux and Windows. Checked first: on Linux it also says
  /// "cannot open shared object". Linux and Windows word a missing
  /// dependency alike, so the library file itself is looked at too.
  static const _missingFile = [
    '(no such file)',
    'No such file or directory',
    'The specified module could not be found',
  ];

  /// The file `dart:ffi` names in its error.
  static final _libraryPath = RegExp(
    "Failed to load dynamic library '([^']+)'",
  );

  /// What to do about a library the host cannot load.
  static const _hostAdvice =
      'The released Linux libraries are built on Ubuntu 26.04 and need its '
      'glibc or a newer one (the notes of the release name the exact '
      'version); musl (Alpine) is not supported; macOS needs 11 or newer. Run '
      'the tests on a supported host, or build the library for this one with '
      'the `gleon_repo` user-define and point `ffi_path` at it (see the '
      'package README).';

  /// The message for the [error] `dart:ffi` raised loading the library.
  @visibleForTesting
  static String describeLoadError(ArgumentError error) {
    final text = '$error';
    if (_missingFile.any(text.contains)) {
      final library = _libraryPath.firstMatch(text)?.group(1);

      return library == null || !File(library).existsSync()
          ? 'gleon: the native library file is missing ($error). The build '
                'output it was loaded from was removed after the build: run '
                '`flutter test` again (after `flutter clean` if it persists), '
                'and the build hook provides it again.'
          : 'gleon: the native library could not be loaded on this host: a '
                'library it needs is missing ($error). $_hostAdvice';
    }

    return _loaderFailures.any(text.contains)
        ? 'gleon: the native library could not be loaded on this host '
              '($error). $_hostAdvice'
        : 'gleon: the native library was not loaded ($error). The build '
              'hook of the gleon package provides it for host `flutter test` '
              'on macOS arm64, Linux x64/arm64 and Windows x64 only: app '
              'builds for devices (Android, iOS) and other targets get none, '
              'and web cannot load it. Run golden tests with `flutter test` '
              'on such a host, and see the package README for the `ffi_path` '
              'and `gleon_repo` user-defines.';
  }

  /// Throws a [StateError] unless [abiVersion] is [expectedAbiVersion].
  @visibleForTesting
  static void checkAbiVersion(int abiVersion) {
    if (abiVersion != expectedAbiVersion) {
      throw StateError(
        'gleon: native library ABI version $abiVersion does not match this '
        'version of the package (ABI $expectedAbiVersion). The library comes '
        'from the `ffi_path` user-define, a `release_url` mirror, a '
        '`gleon_repo` checkout or `native/<target>/` of the package: point '
        'the user-define at the library of this package version, or rebuild '
        'it (`dart bin/build_native.dart`).',
      );
    }
  }

  /// Writes the `GleonCall` fields of [tolerance] into [call], whose fields
  /// start at 0 (`Struct.create`): kind 0 uses the `.gleon/gleon.yaml` rule,
  /// and the fields of other kinds stay 0.
  ///
  /// [call] is written in place: it is the struct the native call reads.
  static void _writeTolerance(GleonCall call, GoldenTolerance? tolerance) {
    switch (tolerance) {
      case null:
        // ignore: avoid-mutating-parameters, the struct the native call reads.
        call.toleranceKind = 0;

      case ExactTolerance():
        // ignore: avoid-mutating-parameters, the struct the native call reads.
        call.toleranceKind = 1;

      case PixelTolerance(
        :final antiAlias,
        :final channelTolerance,
        :final edgeThreshold,
        :final maxDiffRatio,
      ):
        // ignore: avoid-mutating-parameters, the struct the native call reads.
        call
          ..toleranceKind = 2
          ..maxDiffRatio = maxDiffRatio
          ..channelTolerance = channelTolerance
          ..antiAlias = antiAlias ? 1 : 0
          ..edgeThreshold = edgeThreshold;

      case SsimTolerance(:final colorTolerance, :final minSimilarity):
        // ignore: avoid-mutating-parameters, the struct the native call reads.
        call
          ..toleranceKind = 3
          ..minSimilarity = minSimilarity
          ..colorTolerance = colorTolerance;
    }
  }

  /// [regions] as `[x, y, width, height]` quadruples.
  static Uint32List _flat(List<PixelRegion> regions) {
    final flat = Uint32List(regions.length * 4);
    for (final (index, PixelRegion(:height, :width, :x, :y))
        in regions.indexed) {
      final offset = index * 4;
      flat[offset] = x;
      flat[offset + 1] = y;
      flat[offset + 2] = width;
      flat[offset + 3] = height;
    }

    return flat;
  }

  /// [strings] packed as `gleon-ffi` expects: their UTF-8 bytes back to back
  /// and each one's byte length; an absent string is empty.
  static (Uint8List, Uint32List) _pack(List<String?> strings) {
    final bytes = BytesBuilder(copy: false);
    final lengths = Uint32List(strings.length);
    for (final (index, text) in strings.indexed) {
      final encoded = text == null ? Uint8List(0) : utf8.encode(text);
      bytes.add(encoded);
      lengths[index] = encoded.length;
    }

    return (bytes.takeBytes(), lengths);
  }

  /// A UTF-8 slice borrowed from the texts of a summary, copied out as a
  /// string. An empty slice has a dangling pointer that is never touched.
  static String _text(GleonSlice slice) => slice.len == 0
      ? _noText
      : utf8.decode(slice.ptr.asTypedList(slice.len), allowMalformed: true);

  static const _noText = '';
}
