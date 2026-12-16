import 'package:flutter/foundation.dart';

import 'open_link_stub.dart'
    if (dart.library.js_interop) 'open_link_web.dart' as impl;

/// Tests set this to see which links were opened.
@visibleForTesting
void Function(String url)? debugOpenLink;

/// Opens a fixed public link (tijori.ai, the privacy policy, Google Play,
/// an email address) from the website. Only ever called with constants:
/// never with text from the user or the server. Does nothing outside the web.
void openLink(String url) => (debugOpenLink ?? impl.openLink)(url);
