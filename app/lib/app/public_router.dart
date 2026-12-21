import 'package:centers_app/features/home/presentation/welcome_screen.dart';
import 'package:go_router/go_router.dart';

/// Routes of the public flavor (students, teachers, centers).
GoRouter buildPublicRouter() => GoRouter(
  routes: [
    GoRoute(path: '/', builder: (context, state) => const WelcomeScreen()),
  ],
);
