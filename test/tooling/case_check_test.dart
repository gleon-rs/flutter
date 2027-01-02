import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../bin/src/case_check.dart';

void main() {
  const golden = 'test/goldens/a.png';

  /// A case report of the golden `test/goldens/a` as JSON text.
  String report({
    String? recorded,
    String os = 'macos',
    String osVersion = '27',
    bool hasOsVersion = true,
    String arch = 'aarch64',
    double text = CaseCheck.ownText,
    bool hasText = true,
    String outcome = 'match',
    String? runId,
    int version = CaseCheck.schemaVersion,
  }) => json.encode({
    'comparison': {'text_tolerance': ?(hasText ? text : null)},
    'golden': {'path': golden, 'platform': ?recorded},
    'name': 'test/goldens/a',
    'outcome': outcome,
    'platform': {
      'arch': arch,
      'os': os,
      'os_version': ?(hasOsVersion ? osVersion : null),
    },
    'run_id': ?runId,
    'schema_version': version,
  });

  /// `<os>-<os_version>-<arch>` of a report's [platform], without the version
  /// when it names none.
  String platformKey(Map<String, Object?> platform) =>
      [platform['os'], ?platform['os_version'], platform['arch']].join('-');

  /// The problems of [content] filed at [location] (relative to `cases/`),
  /// by default where it belongs: `<os>-<os_version>-<arch>/<name>.json`.
  List<String> problemsOf(CaseCheck check, String content, {String? location}) {
    final belongs = switch (json.decode(content)) {
      {
        'name': final String name,
        'platform': final Map<String, Object?> platform,
      } =>
        '${platformKey(platform)}/$name.json',
      _ => 'a.json',
    };

    return check.problemsOfReport(content, location: location ?? belongs);
  }

  group('with a fallback platform', () {
    const check = CaseCheck(fallbackPlatform: 'macos-27-aarch64');

    test('it compares its goldens with text', () {
      expect(problemsOf(check, report()), isEmpty);
      expect(problemsOf(check, report(recorded: 'macos-27-aarch64')), isEmpty);
      expect(problemsOf(check, report(text: 1)), [
        'text tolerance 1.0, expected 0.05',
      ]);
      expect(problemsOf(check, report(hasText: false)), [
        'text tolerance none, expected 0.05',
      ]);
    });

    test('another platform compares them with text ignored', () {
      String linux({String? recorded, double? text}) => report(
        recorded: recorded,
        os: 'linux',
        osVersion: 'ubuntu26.04',
        arch: 'x86_64',
        text: text ?? 0,
        hasText: text != null,
      );

      expect(problemsOf(check, linux(text: 1)), isEmpty);
      expect(
        problemsOf(check, linux(recorded: 'macos-27-aarch64', text: 1)),
        isEmpty,
      );
      expect(problemsOf(check, linux()), ['text tolerance none, expected 1.0']);
    });

    test('another version of its OS compares them with text ignored', () {
      expect(problemsOf(check, report(osVersion: '26', text: 1)), isEmpty);
      expect(problemsOf(check, report(osVersion: '26')), [
        'text tolerance 0.05, expected 1.0',
      ]);
    });

    test('a golden recorded on another platform is a problem', () {
      const linux = 'linux-ubuntu26.04-x86_64';
      expect(problemsOf(check, report(recorded: linux)), [
        'golden recorded on $linux, expected macos-27-aarch64',
      ]);
      expect(problemsOf(check, report(recorded: 'macos-26-aarch64')), [
        'golden recorded on macos-26-aarch64, expected macos-27-aarch64',
      ]);
    });

    test('a platform without an OS version is a problem', () {
      expect(problemsOf(check, report(hasOsVersion: false, text: 1)), [
        'the platform macos-aarch64 names no OS version',
      ]);
    });
  });

  test('--canonical: every report ran on the fallback platform', () {
    const check = CaseCheck(
      fallbackPlatform: 'macos-27-aarch64',
      isCanonical: true,
    );

    expect(problemsOf(check, report()), isEmpty);
    expect(problemsOf(check, report(osVersion: '28', text: 1)), [
      'ran on macos-28-aarch64, expected macos-27-aarch64 (--canonical)',
    ]);
  });

  test('a file that is no case report is a problem, not a crash', () {
    const check = CaseCheck(fallbackPlatform: 'macos-27-aarch64');

    expect(
      check.problemsOfReport('{"golden": ', location: 'a.json'),
      allOf(hasLength(1), everyElement(startsWith('invalid JSON ('))),
    );
    for (final other in ['[1, 2]', '{}', '"report"', '{"golden": {}}']) {
      final problems = check.problemsOfReport(other, location: 'a.json');
      expect(problems, ['not a case report'], reason: other);
    }
  });

  test('the run id, outcome and schema version must match', () {
    const check = CaseCheck(
      fallbackPlatform: 'macos-27-aarch64',
      outcomes: {'identical'},
      runId: 'run-1',
    );

    expect(
      problemsOf(check, report(outcome: 'identical', runId: 'run-1')),
      isEmpty,
    );
    expect(problemsOf(check, report(runId: 'run-2', version: 2)), [
      'schema_version 2, expected ${CaseCheck.schemaVersion}',
      'outcome match, expected one of identical',
      'run_id run-2, expected run-1',
    ]);
    expect(problemsOf(check, report(outcome: 'identical')), [
      'run_id none, expected run-1',
    ]);
  });

  test('a report lies at cases/<platform key>/<name>.json', () {
    const check = CaseCheck(fallbackPlatform: 'macos-27-aarch64');

    for (final misplaced in [
      'test/goldens/a.json',
      'macos-aarch64/test/goldens/a.json',
      'macos-26-aarch64/test/goldens/a.json',
      'macos-27-aarch64/test/goldens/b.json',
    ]) {
      expect(problemsOf(check, report(), location: misplaced), [
        'lies at $misplaced, expected macos-27-aarch64/test/goldens/a.json',
      ]);
    }
  });

  test('a run needs at least --min-cases reports', () {
    const check = CaseCheck(fallbackPlatform: 'macos-27-aarch64', minCases: 2);

    expect(check.tooFew(1), '1 case reports, expected at least 2.');
    expect(check.tooFew(2), isNull);
    expect(
      const CaseCheck(fallbackPlatform: 'macos-27-aarch64').tooFew(0),
      isNotNull,
    );
  });
}
