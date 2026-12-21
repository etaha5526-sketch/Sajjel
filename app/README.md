# app — Flutter client (`centers_app`)

Two flavors from one codebase (ADR-0004):

| Flavor | Entrypoint | Audience |
|---|---|---|
| `public` | `lib/main_public.dart` | Students, teachers, centers (store builds) |
| `admin` | `lib/main_admin.dart` | Platform admin only (private distribution) |

Run (after creating `env/dev.env.json` from `env/example.env.json`):

```bash
flutter run --flavor public -t lib/main_public.dart --dart-define-from-file=env/dev.env.json
```

Checks before every commit:

```bash
dart format --set-exit-if-changed . && flutter analyze && flutter test
```

Layout: `lib/core/` (config, theme, money, errors), `lib/app/` (root widget, routers, bootstrap), `lib/features/<feature>/{data,domain,presentation}`, `lib/l10n/` (Arabic first).
