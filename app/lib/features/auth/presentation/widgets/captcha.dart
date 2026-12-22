import 'dart:async';

import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Holds the current Turnstile token. Tokens work once, so a form calls
/// [reset] after every submission.
class CaptchaController extends ChangeNotifier {
  String? _token;
  int _round = 0;

  String? get token => _token;

  /// Changes with every [reset]; the widget then asks for a new token.
  int get round => _round;

  void solved(String token) {
    _token = token;
    notifyListeners();
  }

  void expired() {
    _token = null;
    notifyListeners();
  }

  void reset() {
    _token = null;
    _round++;
    notifyListeners();
  }
}

/// Cloudflare Turnstile inside a small web view. Shows nothing when the build
/// has no site key (local stack, where the server does not ask for a token).
class CaptchaBox extends StatefulWidget {
  const new({required this.controller, required this.env, super.key});

  final CaptchaController controller;
  final AppEnv env;

  @override
  State<CaptchaBox> createState() => _CaptchaBoxState();
}

class _CaptchaBoxState extends State<CaptchaBox> {
  WebViewController? _web;
  bool _failed = false;
  late int _round;

  @override
  void initState() {
    super.initState();
    _round = widget.controller.round;
    widget.controller.addListener(_onChange);
    if (widget.env.captchaEnabled) unawaited(_start());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (widget.controller.round != _round) {
      _round = widget.controller.round;
      unawaited(_load());
    }
    setState(() {});
  }

  Future<void> _start() async {
    final web = WebViewController();
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await web.setBackgroundColor(Colors.transparent);
    await web.addJavaScriptChannel(
      'Captcha',
      onMessageReceived: (m) => _onMessage(m.message),
    );
    await web.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (r) => captchaMayOpen(r.url, widget.env)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) _fail('load_${e.errorCode}');
        },
      ),
    );
    if (!mounted) return;
    setState(() => _web = web);
    await _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    await _web?.loadHtmlString(
      captchaPage(widget.env.turnstileSiteKey),
      baseUrl: widget.env.turnstileOrigin,
    );
  }

  void _onMessage(String message) {
    if (!mounted) return;
    if (message.startsWith('token:')) {
      widget.controller.solved(message.substring(6));
    } else if (message == 'expired') {
      widget.controller.expired();
    } else {
      _fail(message.replaceFirst('error:', ''));
    }
  }

  void _fail(String code) {
    if (!mounted) return;
    AppLog.warning(LogEvent.captchaError, code: code);
    widget.controller.expired();
    setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.env.captchaEnabled) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final web = _web;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _failed
          ? Row(
              children: [
                Expanded(child: Text(l10n.captchaLoadFailed)),
                TextButton(onPressed: _load, child: Text(l10n.retry)),
              ],
            )
          : SizedBox(
              height: 72,
              child: web == null ? null : WebViewWidget(controller: web),
            ),
    );
  }
}

/// Only the page itself and Cloudflare's challenge frame may load.
@visibleForTesting
bool captchaMayOpen(String url, AppEnv env) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme == 'about' || uri.scheme == 'data') return true;
  return uri.scheme == 'https' &&
      (uri.host == 'challenges.cloudflare.com' ||
          uri.host == Uri.parse(env.turnstileOrigin).host);
}

/// [siteKey] is checked by [AppEnv.validate] to hold only safe characters.
@visibleForTesting
String captchaPage(String siteKey) =>
    '''
<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{margin:0;display:flex;justify-content:center}</style>
<script>
function ready(){turnstile.render('#c',{sitekey:'$siteKey',language:'ar',theme:'light',
callback:function(t){Captcha.postMessage('token:'+t)},
'expired-callback':function(){Captcha.postMessage('expired')},
'error-callback':function(e){Captcha.postMessage('error:'+e);return true}})}
</script>
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js?onload=ready&render=explicit" async defer
 onerror="Captcha.postMessage('error:script')"></script></head><body><div id="c"></div></body></html>
''';
