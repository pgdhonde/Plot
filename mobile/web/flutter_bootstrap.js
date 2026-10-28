{{flutter_js}}
{{flutter_build_config}}

// ADR-008: the website runs only Tijori's own files. The graphics engine is
// bundled (built with --no-web-resources-cdn) and fonts come with the app, so
// Flutter's fallback-font download points at our own site, never Google.
_flutter.loader.load({
  config: {
    fontFallbackBaseUrl: "assets/fonts/fallback/",
  },
});
