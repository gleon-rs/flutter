import 'package:flutter_test/flutter_test.dart';

import '../../bin/src/case_check.dart';
import '../helpers/workspace_sandbox.dart';

void main() {
  final skip = caseSchema == null
      ? 'needs a gleon checkout at ../gleon with the pinned commit $gleonPin'
      : null;
  // ignore: missing-test-assertion, the assertions live in the helper below.
  test(
    'the committed schema rejects an off-contract case',
    _expectSchemaRejectsOffContractCases,
    skip: skip,
  );

  // ignore: missing-test-assertion, the assertions live in the helper below.
  test(
    'the committed schema bounds the clusters of a mismatch',
    _expectSchemaBoundsClusters,
    skip: skip,
  );
}

void _expectSchemaBoundsClusters() {
  const cluster = {
    'pixels': 2,
    'rect': {'height': 1, 'width': 2, 'x': 0, 'y': 0},
  };
  const withoutRect = {'pixels': 2};
  bool isValid(Map<String, Object> clusters) =>
      caseSchema?.validate(_mismatchWith(clusters)).isValid ?? false;

  expect(
    isValid({
      'count': 1,
      'largest': const [cluster],
    }),
    isTrue,
  );
  expect(
    isValid({'count': 9, 'largest': List.filled(8, cluster)}),
    isTrue,
    reason: 'all are counted, 8 are listed',
  );
  for (final broken in [
    {'count': 0, 'largest': const <Object>[]},
    {'count': 1, 'largest': const <Object>[]},
    {'count': 9, 'largest': List.filled(9, cluster)},
    {
      'count': 1,
      'largest': const [cluster],
      'total': 1,
    },
    {
      'count': 1,
      'largest': [
        {...cluster, 'pixels': 0},
      ],
    },
    {
      'count': 1,
      'largest': const [withoutRect],
    },
    {
      'count': 1,
      'largest': [
        {...cluster, 'ratio': 0.5},
      ],
    },
    {
      'count': 1,
      'largest': const [
        {
          'pixels': 1,
          'rect': {'depth': 1, 'height': 1, 'width': 1, 'x': 0, 'y': 0},
        },
      ],
    },
  ]) {
    expect(isValid(broken), isFalse, reason: '$broken');
  }
}

/// A mismatch of an exact comparison that failed in [clusters].
Map<String, Object> _mismatchWith(Map<String, Object> clusters) => {
  'candidate': {'sha256': '1' * 64},
  'clusters': clusters,
  'comparison': {
    'masks': <Object>[],
    'policy_version': 4,
    'tolerance': {'kind': 'exact'},
  },
  'golden': {'path': 'a.png', 'sha256': '0' * 64},
  'metrics': {
    'diff_pixels': 20,
    'diff_ratio': 0.2,
    'headroom': -0.2,
    'kind': 'pixel',
    'total_pixels': 100,
  },
  'name': 'a',
  'outcome': 'mismatch',
  'platform': {'arch': 'aarch64', 'os': 'macos', 'os_version': '27'},
  'recorded_at': '2026-09-27T12:00:00.000Z',
  'regions': <Object>[],
  'schema_version': CaseCheck.schemaVersion,
  'source': {'tool': 'gleon_flutter', 'tool_version': '0.1.0'},
  'timings_ms': {'total': 1.5},
};

void _expectSchemaRejectsOffContractCases() {
  final valid = {
    'candidate': {'sha256': '0' * 64},
    'comparison': {
      'masks': <Object>[],
      'policy_version': 2,
      'tolerance': {'kind': 'exact'},
    },
    'golden': {'path': 'a.png', 'sha256': '0' * 64},
    'name': 'a',
    'outcome': 'identical',
    'platform': {'arch': 'aarch64', 'os': 'macos', 'os_version': '27'},
    'recorded_at': '2026-09-27T12:00:00.000Z',
    'regions': <Object>[],
    'schema_version': CaseCheck.schemaVersion,
    'source': {'tool': 'gleon_flutter', 'tool_version': '0.1.0'},
    'timings_ms': {'total': 1.5},
  };
  final failed = {
    ...valid,
    'artifacts': {
      'candidate':
          '.gleon/runs/latest/artifacts/macos-27-aarch64/a/candidate.png',
    },
    'error_kind': 'image',
    'golden': {'blob': 'sha256:${'0' * 64}', 'path': 'a.png'},
    'outcome': 'error',
    'run_id': '12345',
  };
  final schema = caseSchema;

  final recorded = {
    ...valid,
    'golden': {
      'path': 'a.png',
      'platform': 'linux-ubuntu26.04-x86_64',
      'sha256': '0' * 64,
    },
  };

  expect(schema?.validate(valid).isValid, isTrue);
  expect(schema?.validate(failed).isValid, isTrue);
  expect(schema?.validate(recorded).isValid, isTrue);
  for (final broken in [
    {...valid, 'schema_version': 2},
    {...valid, 'schema_version': CaseCheck.schemaVersion + 1},
    {
      ...valid,
      'golden': {'path': 'a.png', 'platform': 'Linux x86', 'sha256': '0' * 64},
    },
    {
      ...valid,
      'golden': {'fallback': 'a.png', 'path': 'a.png', 'sha256': '0' * 64},
    },
    {
      ...failed,
      'artifacts': {
        'candidate': '.gleon/runs/latest/artifacts/a/candidate.png',
      },
    },
    {...valid, 'outcome': 'passed'},
    {...valid, 'name': 'Upper/Case'},
    {...valid, 'extra': 1},
    {...failed, 'error_kind': 'disk'},
    {...failed, 'run_id': 'run 1'},
    {
      ...failed,
      'artifacts': {'image': 'a.png'},
    },
    {
      ...valid,
      'comparison': {
        'masks': <Object>[],
        'policy_version': 2,
        'tolerance': {'kind': 'exact', 'max_diff_ratio': 0.1},
      },
    },
  ]) {
    expect(schema?.validate(broken).isValid, isFalse, reason: '$broken');
  }
}
