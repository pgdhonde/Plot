# Release code shrinking (R8) rules.

# The ML Kit text-recognition plugin references the Chinese, Japanese and
# Korean models. Tijori bundles only Latin and Devanagari (ADR-002), so those
# classes are absent on purpose; the plugin never loads them.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
