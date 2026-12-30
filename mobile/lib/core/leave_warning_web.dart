import 'dart:js_interop';

@JS('window.addEventListener')
external void _addEventListener(JSString type, JSFunction listener);

@JS('window.removeEventListener')
external void _removeEventListener(JSString type, JSFunction listener);

extension type _BeforeUnloadEvent(JSObject _) implements JSObject {
  external void preventDefault();
  external set returnValue(JSAny value);
}

JSFunction? _listener;

/// The browser asks "Leave site?" while a listener for "beforeunload" asks
/// it to (preventDefault; returnValue for older browsers).
void setLeaveWarning(bool on) {
  final current = _listener;
  if (on && current == null) {
    final listener = ((_BeforeUnloadEvent event) {
      event.preventDefault();
      event.returnValue = true.toJS;
    }).toJS;
    _listener = listener;
    _addEventListener('beforeunload'.toJS, listener);
  } else if (!on && current != null) {
    _removeEventListener('beforeunload'.toJS, current);
    _listener = null;
  }
}
