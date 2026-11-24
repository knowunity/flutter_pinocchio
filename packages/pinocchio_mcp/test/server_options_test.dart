import 'package:args/args.dart';
import 'package:pinocchio_mcp/src/server_options.dart';
import 'package:test/test.dart';

ServerConfig _resolve(List<String> args, [Map<String, String> env = const {}]) {
  final parser = ArgParser();
  addServerOptions(parser);
  return ServerConfig.fromArgs(parser.parse(args), environment: env);
}

void main() {
  test('defaults: text output, no archive, INFO logging', () {
    final config = _resolve([]);
    expect(config.jsonMode, isFalse);
    expect(config.screenshotDir, isNull);
    expect(config.logLevel, 'INFO');
    expect(config.logFile, isNull);
  });

  test('log options are read and the level is upper-cased', () {
    final config = _resolve(['-l', 'fine', '--log-file', '/tmp/p.log']);
    expect(config.logLevel, 'FINE');
    expect(config.logFile, '/tmp/p.log');
  });

  group('json', () {
    test('--json turns it on', () {
      expect(_resolve(['--json']).jsonMode, isTrue);
    });

    for (final value in ['1', 'true']) {
      test('falls back to $jsonEnvVar=$value', () {
        expect(_resolve([], {jsonEnvVar: value}).jsonMode, isTrue);
      });
    }

    for (final value in ['0', 'false', 'yes', '']) {
      test('treats $jsonEnvVar="$value" as off', () {
        expect(_resolve([], {jsonEnvVar: value}).jsonMode, isFalse);
      });
    }

    test('--no-json beats the env var', () {
      expect(_resolve(['--no-json'], {jsonEnvVar: '1'}).jsonMode, isFalse);
    });
  });

  group('screenshot-dir', () {
    test('--screenshot-dir sets the archive root', () {
      expect(
        _resolve(['--screenshot-dir', '/tmp/shots']).screenshotDir,
        '/tmp/shots',
      );
    });

    test('falls back to $screenshotDirEnvVar', () {
      expect(
        _resolve([], {screenshotDirEnvVar: '/tmp/env'}).screenshotDir,
        '/tmp/env',
      );
    });

    test('the flag beats the env var', () {
      expect(
        _resolve(
          ['--screenshot-dir', '/tmp/flag'],
          {screenshotDirEnvVar: '/tmp/env'},
        ).screenshotDir,
        '/tmp/flag',
      );
    });

    test('a blank env var means off', () {
      expect(_resolve([], {screenshotDirEnvVar: '  '}).screenshotDir, isNull);
    });

    test('an empty flag turns the archive off despite the env var', () {
      expect(
        _resolve(
          ['--screenshot-dir='],
          {screenshotDirEnvVar: '/tmp/env'},
        ).screenshotDir,
        isNull,
      );
    });
  });
}
