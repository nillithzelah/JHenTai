import 'dart:async';

import 'package:executor/executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/exception/cancel_exception.dart';
import 'package:jhentai/src/utils/eh_executor.dart';

/// The download watchdog asks the executor whether a gallery's tracked tasks
/// are actually running or merely queued. 2026-12-25, real device: two
/// galleries looked "in flight" at 0 B/s while every task of theirs was
/// waiting for a slot a third gallery held.
void main() {
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('tasks report waiting until they start and running until they finish', () async {
    final EHExecutor executor = EHExecutor(concurrency: 2);
    final Completer<void> gate = Completer<void>();
    final List<AsyncTask<void>> tasks = <AsyncTask<void>>[];

    for (int i = 0; i < 4; i++) {
      final AsyncTask<void> task = () => gate.future;
      tasks.add(task);
      executor.scheduleTask(0, task);
    }
    await settle();

    expect(tasks.map(executor.isRunning).toList(), <bool>[true, true, false, false]);
    expect(tasks.map(executor.isWaiting).toList(), <bool>[false, false, true, true]);
    expect(executor.runningCount, 2);
    expect(executor.waitingCount, 2);

    gate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(tasks.map(executor.isRunning).toList(), <bool>[false, false, false, false]);
    expect(tasks.map(executor.isWaiting).toList(), <bool>[false, false, false, false]);
    await executor.close();
  });

  test('a queued task cancelled from the waiting list is neither waiting nor running', () async {
    final EHExecutor executor = EHExecutor(concurrency: 1);
    final Completer<void> gate = Completer<void>();
    final AsyncTask<void> running = () => gate.future;
    final AsyncTask<void> queued = () async {};
    executor.scheduleTask(0, running);
    final Future<void> queuedResult = executor.scheduleTask(1, queued);
    await settle();

    /// Listen before cancelling: an error nobody is waiting for is reported
    /// as uncaught. The app's `_submitTask` (`.then().onError()`) listens up
    /// front, which is why cancellations never surface there.
    final Future<void> cancelled = expectLater(queuedResult, throwsA(isA<CancelException>()));
    executor.cancelTask(queued);
    await settle();

    expect(executor.isWaiting(queued), isFalse);
    expect(executor.isRunning(queued), isFalse);
    expect(executor.waitingCount, 0);
    expect(executor.runningCount, 1, reason: 'the running task keeps its slot');
    await cancelled;

    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(executor.isRunning(running), isFalse);
    await executor.close();
  });

  test('a task that throws leaves no running state behind', () async {
    final EHExecutor executor = EHExecutor(concurrency: 1);
    final AsyncTask<void> failing = () => throw StateError('boom');

    await expectLater(executor.scheduleTask(0, failing), throwsStateError);
    await settle();

    expect(executor.isRunning(failing), isFalse);
    expect(executor.isWaiting(failing), isFalse);
    expect(executor.runningCount, 0);
    await executor.close();
  });

  test('a task never handed to the executor is in neither state', () {
    final EHExecutor executor = EHExecutor(concurrency: 1);
    final AsyncTask<void> stranger = () async {};

    expect(executor.isWaiting(stranger), isFalse);
    expect(executor.isRunning(stranger), isFalse);
  });
}
