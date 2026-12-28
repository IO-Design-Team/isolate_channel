import 'dart:async';
import 'dart:isolate';

import 'package:isolate_channel/isolate_channel.dart';
import 'package:test/test.dart';

import 'common.dart';
import 'entrypoint/method_channel.dart';

void main() async {
  await testIsolateConnection(isolateEntryPoint, 'method_channel.dart',
      (connection) {
    final channel = IsolateMethodChannel('test', connection);

    group('method channel', () {
      test('invoke method', () async {
        final result = await channel.invokeMethod('invokeMethod', 'Hello');
        expect(result, 'Hello');
      });

      test('invoke list method', () async {
        final result = await channel.invokeListMethod('invokeListMethod', [
          1,
          2,
          3,
        ]);
        expect(result, [1, 2, 3]);
      });

      test('invoke map method', () async {
        final result = await channel.invokeMapMethod('invokeMapMethod', {
          'a': 1,
          'b': 2,
          'c': 3,
        });
        expect(result, {'a': 1, 'b': 2, 'c': 3});
      });

      test('unexpected result', () {
        expect(channel.invokeMethod<Object?>('return_null'), completes);
        expect(
          channel.invokeMethod<Object>('return_null'),
          throwsIsolateException(code: 'unexpected_result'),
        );
      });

      test('error result', () {
        expect(
          channel.invokeMethod('return_error'),
          throwsIsolateException(
            code: 'code',
            message: 'message',
            details: 'details',
          ),
        );
      });

      test('not implemented', () {
        expect(
          channel.invokeMethod('not_implemented'),
          throwsIsolateException(
            code: 'not_implemented',
            message: contains('not_implemented'),
          ),
        );
      });

      test('multiple channels', () async {
        final other = IsolateMethodChannel('other', connection);
        final results = await Future.wait([
          for (var i = 0; i < 10; i++) ...[
            channel.invokeMethod('invokeMethod', 'test'),
            other.invokeMethod('invokeMethod', 'test'),
          ],
        ]);
        expect(results, [
          for (var i = 0; i < 10; i++) ...['test', 'other']
        ]);
      });

      test('multiple connections', () {
        IsolateMethodChannel createChannel(int connections) {
          return IsolateMethodChannel(
            '',
            createConnection(connections: connections),
          );
        }

        expect(() => createChannel(1).invokeMethod('', ''), returnsNormally);

        expect(
          () => createChannel(2).invokeMethod('', ''),
          throwsIsolateException(code: 'multiple_connections'),
        );
      });
    });

    test('method throws exception', () {
      expect(
        channel.invokeMethod('throw_exception'),
        throwsIsolateException(
          code: 'unhandled_exception',
          message: contains('test#throw_exception'),
          details: contains('oops'),
        ),
      );
    });
  });

  group('isolate exits', () {
    final throwsIsolateExited = throwsIsolateException(
      code: 'isolate_exited',
      message: contains('test#'),
    );

    test('before responding', () async {
      final exited = Completer<void>();
      final connection =
          await spawnIsolate(exitingEntryPoint, onExit: exited.complete);
      final channel = IsolateMethodChannel('test', connection);

      final pending = channel.invokeMethod('never_responds');
      final exit = channel.invokeMethod('exit');
      await Future.wait([
        expectLater(pending, throwsIsolateExited),
        expectLater(exit, throwsIsolateExited),
      ]);

      await exited.future;
      await expectLater(channel.invokeMethod('exit'), throwsIsolateExited);
    });

    test('because the connection is closed', () async {
      final connection = await spawnIsolate(exitingEntryPoint);
      final channel = IsolateMethodChannel('test', connection);

      final pending = channel.invokeMethod('never_responds');
      connection.close();
      await expectLater(pending, throwsIsolateExited);
    });

    test('after another isolate connected to it', () async {
      late final SendPort send;
      await spawnIsolate(exitingEntryPoint, onConnect: (port) => send = port);
      final connection = await connectToIsolate(send);
      final channel = IsolateMethodChannel('test', connection);

      await expectLater(channel.invokeMethod('exit'), throwsIsolateExited);
    });
  });

  test('response after closing a connection to a running isolate', () async {
    late final SendPort send;
    final spawned =
        await spawnIsolate(isolateEntryPoint, onConnect: (port) => send = port);
    addTearDown(spawned.close);
    final connection = await connectToIsolate(send);
    final channel = IsolateMethodChannel('test', connection);

    final result = channel.invokeMethod('invokeMethod', 'Hello');
    connection.close();
    expect(await result, 'Hello');
  });
}

void exitingEntryPoint(SendPort? send) {
  final channel = IsolateMethodChannel('test', setupIsolate(send));
  channel.setMethodCallHandler((call) {
    if (call.method == 'exit') Isolate.exit();
    return Completer<void>().future;
  });
}
