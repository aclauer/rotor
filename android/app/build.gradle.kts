plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.andrewlauer.rotor"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.andrewlauer.rotor"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Two side-by-side apps: "dev" (Rotor Dev) for test builds, "prod" (Rotor).
    buildFeatures {
        resValues = true
    }
    flavorDimensions += "app"
    productFlavors {
        create("dev") {
            dimension = "app"
            applicationIdSuffix = ".dev"
            resValue("string", "app_name", "Rotor Dev")
            // Login and App Remote callback scheme (rotor-dev://callback). Must
            // match SpotifyConfig.callbackSchemeFor in spotify_config.dart.
            manifestPlaceholders["appUrlScheme"] = "rotor-dev"
        }
        create("prod") {
            dimension = "app"
            resValue("string", "app_name", "Rotor")
            // Login and App Remote callback scheme (rotor://callback). Must
            // match SpotifyConfig.callbackSchemeFor in spotify_config.dart.
            manifestPlaceholders["appUrlScheme"] = "rotor"
        }
    }

    buildTypes {
        release {
            // Debug keys until release signing is set up.
            signingConfig = signingConfigs.getByName("debug")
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
