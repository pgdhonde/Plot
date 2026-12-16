import 'dart:js_interop';

@JS('window.open')
external JSAny? _windowOpen(JSString url, JSString target, JSString features);

/// Web pages open in a new tab, cut off from this one (noopener), and are
/// not told which page sent them (noreferrer). An email link stays in this
/// tab: the browser hands it to the mail app without leaving Tijori.
void openLink(String url) {
  final email = url.startsWith('mailto:');
  _windowOpen(url.toJS, (email ? '_self' : '_blank').toJS,
      (email ? '' : 'noopener,noreferrer').toJS);
}
