import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.lotterfriends.tarnolink"
    // Von flutter_local_notifications verlangt; danach wieder flutter.compileSdkVersion.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Von flutter_local_notifications verlangt.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.lotterfriends.tarnolink"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release-Signatur aus android/key.properties (nicht eingecheckt). Fehlt die
    // Datei, wird mit dem Debug-Schlüssel signiert.
    val keyFile = rootProject.file("key.properties")
    if (keyFile.exists()) {
        val key = Properties().apply { keyFile.inputStream().use { load(it) } }
        signingConfigs.create("release") {
            keyAlias = key.getProperty("keyAlias")
            keyPassword = key.getProperty("keyPassword")
            storeFile = file(key.getProperty("storeFile"))
            storePassword = key.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keyFile.exists()) "release" else "debug")
        }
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

dependencies {
    // FileProvider (AppUpdate.kt)
    implementation("androidx.core:core-ktx:1.13.1")
    // Abgleich im Hintergrund (BackgroundSync.kt)
    implementation("androidx.work:work-runtime:2.10.0")
    implementation("androidx.concurrent:concurrent-futures:1.2.0")
    // Passkeys (Passkeys.kt); play-services-auth für Geräte vor Android 14
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
