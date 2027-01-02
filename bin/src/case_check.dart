import 'dart:convert';

/// What the case reports of a run must show: that each golden was compared
/// the way the workspace's `fallback_platform` says (the CI proof of
/// platform-aware goldens, `bin/check_cases.dart`).
///
/// Every golden was recorded on [fallbackPlatform] (its `golden.platform`
/// names it, or no other platform: no golden of another platform crept in).
/// Reports of [fallbackPlatform] compared it with text (the default text
/// tolerance of the platform a golden was recorded on), reports of every
/// other platform with text ignored. Expects unset text tolerances (the
/// defaults). Every report names the OS version of its platform; with
/// [isCanonical] every report ran on [fallbackPlatform] itself, so a runner
/// that moved to another version of its OS fails instead of quietly
/// ignoring text.
///
/// Plain Dart (no Flutter imports): maintainer tooling, tested directly.
final class CaseCheck {
  /// Checks reports against [fallbackPlatform]; [minCases] is 1 and
  /// [outcomes] are [defaultOutcomes] unless given.
  const new({
    required this.fallbackPlatform,
    int? minCases,
    Set<String>? outcomes,
    this.runId,
    this.isCanonical = false,
  }) : minCases = minCases ?? 1,
       outcomes = outcomes ?? defaultOutcomes;

  /// The platform key of the canonical platform (e.g. `macos-27-aarch64`),
  /// the name of the directory gleon files its case reports under.
  final String fallbackPlatform;

  /// Whether every report must come from [fallbackPlatform].
  final bool isCanonical;

  /// The fewest reports.
  final int minCases;

  /// The allowed outcomes.
  final Set<String> outcomes;

  /// The run id of every report, if given.
  final String? runId;

  /// The outcomes allowed unless others are given: passes.
  static const defaultOutcomes = {'identical', 'match'};

  /// The default text tolerance on the platform a golden was recorded on
  /// (`TextTolerance::OWN_PLATFORM` in gleon-model's `src/tolerance.rs`).
  static const ownText = 0.05;

  /// The default text tolerance on any other platform
  /// (`TextTolerance::DEFAULT` in gleon-model's `src/tolerance.rs`).
  static const otherText = 1.0;

  /// The case report schema version gleon writes (`CASE_SCHEMA_VERSION` in
  /// gleon-model's `src/case.rs`).
  static const schemaVersion = 6;

  /// What the report [content] (JSON text of one case report file at
  /// [location], `/`-separated and relative to `cases/`) shows that it
  /// should not; empty: as expected. A report lies at
  /// `<platform key>/<name>.json`, like the gleon CLI reads it.
  List<String> problemsOfReport(String content, {required String location}) {
    final Object? decoded;
    try {
      decoded = json.decode(content);
    } on FormatException catch (error) {
      return ['invalid JSON (${error.message})'];
    }
    if (decoded case {
      'comparison': final Map<String, Object?> comparison,
      'golden': final Map<String, Object?> golden,
      'name': final String name,
      'outcome': final String outcome,
      'platform': {'arch': final String arch, 'os': final String os},
      'schema_version': final int version,
    }) {
      // `<os>-<os_version>-<arch>`, or `<os>-<arch>` on an OS gleon names no
      // version of: the forms of `PlatformInfo::key` (gleon-model's
      // `src/platform.rs`) a gleon-ffi report has, since gleon-ffi records
      // the host, whose OS, OS version and architecture contain no `-`.
      final osVersion = _osVersionOf(decoded['platform']);
      final platformKey = osVersion == null
          ? '$os-$arch'
          : '$os-$osVersion-$arch';
      final recorded = golden['platform']?.toString();
      final reportRunId = decoded['run_id']?.toString();
      final text = switch (comparison['text_tolerance']) {
        final num share => share.toDouble(),
        _ => null,
      };
      final belongs = '$platformKey/$name.json';
      final expectedText = platformKey == fallbackPlatform
          ? ownText
          : otherText;

      return [
        if (osVersion == null) 'the platform $platformKey names no OS version',
        if (isCanonical && platformKey != fallbackPlatform)
          'ran on $platformKey, expected $fallbackPlatform (--canonical)',
        if (location != belongs) 'lies at $location, expected $belongs',
        if (version != schemaVersion)
          'schema_version $version, expected $schemaVersion',
        if (!outcomes.contains(outcome))
          'outcome $outcome, expected one of ${outcomes.join(', ')}',
        if (runId case final expected? when reportRunId != expected)
          'run_id ${reportRunId ?? 'none'}, expected $expected',
        if (recorded case final origin? when origin != fallbackPlatform)
          'golden recorded on $origin, expected $fallbackPlatform',
        if (text != expectedText)
          'text tolerance ${text ?? 'none'}, expected $expectedText',
      ];
    }

    return const ['not a case report'];
  }

  /// The OS version a report's [platform] names, if any.
  static String? _osVersionOf(Object? platform) => switch (platform) {
    {'os_version': final String named} => named,
    _ => null,
  };

  /// The problem of a run with [count] reports, if it has too few.
  String? tooFew(int count) => count < minCases
      ? '$count case reports, expected at least $minCases.'
      : null;
}
