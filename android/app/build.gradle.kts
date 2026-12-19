import java.security.KeyStore
import java.security.MessageDigest
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeyFile = rootProject.file("key.properties")
val releaseKeys = Properties().apply {
    if (releaseKeyFile.isFile) releaseKeyFile.inputStream().use { load(it) }
}
val unsignedStaging = providers.gradleProperty("arcReaderUnsignedStaging").orNull == "true"
val readerPreview = providers.gradleProperty("wenkuReaderPreview").orNull == "true"

android {
    namespace = "org.mewx.wenku8_flutter"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    packaging.resources.merges += "META-INF/DEPENDENCIES"

    defaultConfig {
        // Public source previews must not replace an installed distribution.
        applicationId = "com.c666249.arc_reader"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["wenkuAppLabel"] = "Arc Reader"
        // AGP otherwise builds upstream desktop utilities too, including the
        // DRM tool whose encryption code is intentionally disabled in this app.
        externalNativeBuild.cmake.targets.addAll(listOf("mobi", "wenku_mobi"))
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    if (releaseKeyFile.isFile) {
        signingConfigs.create("distribution") {
            keyAlias = releaseKeys.getProperty("keyAlias")
            keyPassword = releaseKeys.getProperty("keyPassword")
            storeFile = rootProject.file(requireNotNull(releaseKeys.getProperty("storeFile")))
            storePassword = releaseKeys.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            proguardFile(file("document-import.pro"))
            if (readerPreview) {
                applicationIdSuffix = ".reader_preview"
            }
            // Local previews remain install-compatible. Public distributions
            // use an owner's untracked key.properties, never an embedded key.
            signingConfig = when {
                readerPreview -> signingConfigs.getByName("debug")
                unsignedStaging -> null
                else -> signingConfigs.findByName("distribution")
            }
        }
    }

    // Match native document import libraries to the selected Flutter targets.
    val targets = project.findProperty("target-platform")?.toString()
    if (targets != null && project.findProperty("split-per-abi")?.toString()?.toBoolean() != true) {
        val targetAbis = targets.split(",").map { platform ->
            when (platform) {
                "android-arm" -> "armeabi-v7a"
                "android-arm64" -> "arm64-v8a"
                "android-x64" -> "x86_64"
                else -> error("Unsupported Flutter target platform: $platform")
            }
        }
        buildTypes.configureEach {
            ndk.abiFilters.clear()
            ndk.abiFilters.addAll(targetAbis)
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        if (!readerPreview && !unsignedStaging) {
            check(releaseKeyFile.isFile) {
                "Arc Reader release signing requires android/key.properties"
            }
            val store = KeyStore.getInstance(
                rootProject.file(releaseKeys.getProperty("storeFile")),
                releaseKeys.getProperty("storePassword").toCharArray(),
            )
            val certificate = requireNotNull(store.getCertificate(releaseKeys.getProperty("keyAlias")))
            val fingerprint = MessageDigest.getInstance("SHA-256")
                .digest(certificate.encoded)
                .joinToString("") { "%02x".format(it) }
            val pin = rootProject.file("release-cert.sha256")
            check(pin.isFile) { "Permanent Arc Reader signing certificate is not configured" }
            val expected = pin.readText().trim().lowercase()
            check(Regex("[0-9a-f]{64}").matches(expected) && fingerprint == expected) {
                "Release signing key differs from the Arc Reader upgrade certificate"
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("org.apache.poi:poi-scratchpad:5.5.1")
    implementation("com.github.albfernandez:juniversalchardet:2.0.4")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
    implementation("org.jsoup:jsoup:1.23.2")
    implementation("org.commonmark:commonmark:0.30.1")
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
    // Keep the media host classes available to the app's shared-engine wiring.
    implementation("androidx.media:media:1.7.0")
}
