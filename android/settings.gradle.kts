pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.1" apply false
    // Required while android.builtInKotlin=false (see gradle.properties).
    // Flutter 3.50 minimum is 2.4.10; 2.4.20 matches the Flutter template.
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
    id("org.gradle.toolchains.foojay-resolver-convention") version "0.10.0"
    // Reads android/app/google-services.json into the build.
    id("com.google.gms.google-services") version "4.4.2" apply false
    // Uploads the mapping/symbol files Crashlytics needs to make release
    // stack traces readable. Must be applied after google-services.
    id("com.google.firebase.crashlytics") version "3.0.7" apply false
}

include(":app")
