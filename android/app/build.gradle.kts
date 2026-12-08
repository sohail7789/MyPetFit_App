import java.io.FileInputStream
import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
}

// ─── Release signing ────────────────────────────────────────────────────────

val keystorePropertiesFile: File = rootProject.file("key.properties")

val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { load(it) }
    }
}

val hasReleaseKeystore: Boolean = keystorePropertiesFile.exists() &&
    (keystoreProperties["storeFile"] as String?)?.isNotBlank() == true

// A release build without the upload keystore used to fall back to the debug
// key silently, producing an artefact Play rejects and nobody notices until
// upload. It now stops instead, unless debug signing is asked for explicitly
// for a local test: `-PallowDebugSignedRelease=true` on the Gradle command, or
// in ~/.gradle/gradle.properties. Debug builds are unaffected.
val allowDebugSignedRelease: Boolean =
    (findProperty("allowDebugSignedRelease") as String?)?.toBoolean() == true

android {
    namespace = "com.mypetfit"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.mypetfit.in"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKeystore) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// Checked when a release artefact is actually packaged, not at configuration
// time, so `flutter build apk --debug` and `flutter run` never trip it.
val releaseSigningMissing = !hasReleaseKeystore && !allowDebugSignedRelease
tasks.configureEach {
    if (name == "packageRelease" || name == "signReleaseBundle") {
        doFirst {
            if (releaseSigningMissing) {
                throw GradleException(
                    "Release signing is not configured: android/key.properties " +
                        "or its storeFile is missing, and this build would be " +
                        "signed with the debug key. Restore the upload keystore " +
                        "configuration, or pass -PallowDebugSignedRelease=true " +
                        "for a local, non-distributable test build."
                )
            }
        }
    }
}

// ─── Kotlin compiler configuration ─────────────────────────────────────────

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
