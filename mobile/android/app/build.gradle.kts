import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Upload key for Google Play (android/key.properties, never committed); see docs/STORE.md.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val hasUploadKey = keystoreProperties.getProperty("storeFile") != null

android {
    namespace = "uz.fitnessformulasi.fitness_formulasi"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Same identifier as the iOS bundle. Never change it after the first Google Play release.
        applicationId = "uz.fitnessformulasi"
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
        // Plain HTTP stays off in store builds (the API is HTTPS); see buildTypes below.
        manifestPlaceholders["cleartext"] = "false"
    }

    signingConfigs {
        if (hasUploadKey) {
            create("upload") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without key.properties the release build is signed with the debug key: fine for
            // `flutter run --release` on a phone, but Google Play rejects such a bundle.
            signingConfig = signingConfigs.getByName(if (hasUploadKey) "upload" else "debug")
            // ORG_GRADLE_PROJECT_allowCleartext=true builds a release APK for a phone that talks to a development
            // API over plain HTTP in the local network. Never set it for Google Play builds.
            if (project.findProperty("allowCleartext") == "true") manifestPlaceholders["cleartext"] = "true"
        }
        getByName("debug") {
            // The local development API (10.0.2.2 on the emulator, the Mac's address on a phone) is plain HTTP.
            manifestPlaceholders["cleartext"] = "true"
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
