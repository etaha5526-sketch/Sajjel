import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/domain/catalog_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

/// Overridden in `main_public.dart`, and in tests with a fake.
final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

final FutureProvider<Result<List<Subject>>> subjectsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(catalogRepositoryProvider).subjects(),
    );

final FutureProviderFamily<Result<Subject>, String> subjectProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(catalogRepositoryProvider).subject(id),
    );

final FutureProvider<Result<List<TeacherOption>>> centerTeachersProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(catalogRepositoryProvider).teachers(),
    );

final FutureProvider<Result<List<Package>>> packagesProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(catalogRepositoryProvider).packages(),
    );

/// The loaded list, or empty while loading or after a failure.
List<T> loadedOrEmpty<T>(AsyncValue<Result<List<T>>> value) =>
    switch (value.value) {
      Ok(:final value) => value,
      _ => const [],
    };
