import 'package:centers_app/core/json.dart';

/// Server answers of the signed-in user, kept on the phone.
abstract interface class JsonCache {
  Json? read(String key);
  void write(String key, Json value);
}
