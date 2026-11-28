import 'dart:async';

typedef SaveReaderPage<T> = Future<bool> Function(T page);

final class ReaderProgressDebouncer<T> {
  ReaderProgressDebouncer({
    required SaveReaderPage<T> onSave,
    this.delay = const Duration(seconds: 2),
  }) : _onSave = onSave;

  final Duration delay;
  SaveReaderPage<T> _onSave;
  Timer? _timer;
  T? _pendingPage;
  Future<void> _saveChain = Future.value();
  bool _closed = false;

  set onSave(SaveReaderPage<T> callback) => _onSave = callback;

  void schedule(T page) {
    if (_closed) return;
    _timer?.cancel();
    _pendingPage = page;
    _timer = Timer(delay, () => unawaited(flush()));
  }

  Future<bool> saveNow(T page) async {
    if (_closed) return false;
    _timer?.cancel();
    _pendingPage = null;
    return _enqueue(page);
  }

  Future<void> flush() async {
    _timer?.cancel();
    final page = _pendingPage;
    _pendingPage = null;
    if (page != null) {
      await _enqueue(page);
    } else {
      await _saveChain;
    }
  }

  Future<void> flushAndClose() async {
    _closed = true;
    await flush();
  }

  Future<bool> _enqueue(T page) {
    final save = _onSave;
    final operation = _saveChain.then((_) => save(page));
    _saveChain = operation.then<void>(
      (_) {},
      onError: (_, __) {},
    );
    return operation;
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    _pendingPage = null;
  }
}
