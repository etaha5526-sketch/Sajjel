import 'dart:io';

import 'package:centers_app/core/offline/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  final key = 'a' * 64;

  setUp(() => dir = Directory.systemTemp.createTempSync('store'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('is encrypted on disk and opens again with its key', () {
    final path = '${dir.path}/offline.db';
    var store = LocalStore(LocalStore.openDatabase(path, key), () => 'u1')
      ..write('k', const {'name': 'very private name'});
    store.db.close();
    for (final f in dir.listSync().whereType<File>()) {
      final text = String.fromCharCodes(f.readAsBytesSync());
      expect(text, isNot(contains('very private name')));
      expect(text, isNot(contains('SQLite format')));
    }
    store = LocalStore(LocalStore.openDatabase(path, key), () => 'u1');
    expect(store.read('k'), {'name': 'very private name'});
    store.db.close();
  });

  test('a file with another key is replaced', () {
    final path = '${dir.path}/offline.db';
    LocalStore(LocalStore.openDatabase(path, key), () => 'u1')
      ..write('k', const {})
      ..db.close();
    final store = LocalStore(
      LocalStore.openDatabase(path, 'b' * 64),
      () => 'u1',
    );
    expect(store.read('k'), null);
    store.db.close();
  });

  test('users do not see each other, and signing out forgets', () {
    String? user = 'u1';
    final store = LocalStore(
      LocalStore.openDatabase('${dir.path}/a.db', key),
      () => user,
    )..write('k', const {'n': 1});
    user = 'u2';
    expect(store.read('k'), null);
    user = null;
    expect(store.read('k'), null);
    store.write('k', const {'n': 2});
    user = 'u1';
    expect(store.read('k'), {'n': 1});
    user = null;
    store.forgetOthers();
    user = 'u1';
    expect(store.read('k'), null);
    store.db.close();
  });
}
