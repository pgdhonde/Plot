import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing with the Play upload key. android/key.properties (never in
// git) names the keystore: storeFile, keyAlias, and storePassword/keyPassword
// unless TIJORI_KEYSTORE_PASSWORD is set in the environment instead.
val keyProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
val keystorePassword: String? = keyProperties.getProperty("storePassword")
    ?: System.getenv("TIJORI_KEYSTORE_PASSWORD")
val hasUploadKey = keyProperties.getProperty("storeFile") != null && keystorePassword != null

android {
    namespace = "ai.tijori.tijori"
    // flutter_secure_storage 11 requires 37 (Flutter defaults to 36).
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications (scheduled reminders).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ai.tijori.tijori"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Android 9+ for now (ADR-016 addendum, 2026-11-21): testers on
        // Android 9. Planned to go back to Android 10 (29) later.
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasUploadKey) {
            create("upload") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keystorePassword
                keyAlias = keyProperties.getProperty("keyAlias") ?: "upload"
                keyPassword = keyProperties.getProperty("keyPassword") ?: keystorePassword
            }
        }
    }

    buildTypes {
        release {
            // Never the debug key: Play rejects it, and a debug-signed upload
            // must not happen by accident. Without the upload key the release
            // build stops (see below).
            if (hasUploadKey) signingConfig = signingConfigs.getByName("upload")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

// Every native library must be a real library (ELF) after stripping. A
// damaged one (e.g. a half-written compile output reused by a later build)
// fails to load at startup, and every plugin registered after it is missing.
val strippedReleaseLibs = layout.buildDirectory.dir("intermediates/stripped_native_libs/release")
tasks.matching { it.name == "stripReleaseDebugSymbols" }.configureEach {
    doLast {
        val elf = byteArrayOf(0x7f, 'E'.code.toByte(), 'L'.code.toByte(), 'F'.code.toByte())
        val broken = strippedReleaseLibs.get().asFile.walkTopDown()
            .filter { it.isFile && it.name.endsWith(".so") }
            .filter { f ->
                val head = ByteArray(4)
                val n = f.inputStream().use { it.read(head) }
                n < 4 || !head.contentEquals(elf)
            }
            .toList()
        if (broken.isNotEmpty()) {
            throw GradleException(
                "Broken native libraries after stripping (not ELF): " +
                    broken.joinToString { it.relativeTo(strippedReleaseLibs.get().asFile).path },
            )
        }
    }
}

// Fail release builds early, with a clear message, when the key is missing.
gradle.taskGraph.whenReady {
    val releaseTask = allTasks.any { it.project == project && it.name.contains("Release") }
    if (releaseTask && !hasUploadKey) {
        throw GradleException(
            "Release signing: android/key.properties needs storeFile and keyAlias, " +
                "plus storePassword (or set TIJORI_KEYSTORE_PASSWORD).",
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Push notifications (Firebase). Download google-services.json from the
// Firebase console into android/app/ to turn them on; without it the app
// builds and runs with push disabled.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // On-device OCR for Hindi and Marathi (Devanagari), alongside the Latin
    // model the plugin bundles. Same version as the plugin's (ADR-002).
    implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")
}
