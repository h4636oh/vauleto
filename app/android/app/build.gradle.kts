import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing. Sources, in order (see RELEASING.md):
//   1. android/key.properties (local builds): storeFile, storePassword, keyAlias, keyPassword.
//   2. Environment variables (CI): VAULETO_KEYSTORE_PATH, VAULETO_KEYSTORE_PASSWORD,
//      VAULETO_KEY_ALIAS, VAULETO_KEY_PASSWORD.
// -PvauletoSigning=file|env forces one source (default: auto, key.properties first).
// With neither, a release build fails instead of quietly shipping a debug-signed APK;
// pass -PallowDebugSigning=true (flutter: --android-project-arg=allowDebugSigning=true)
// to sign a local release build with the debug key on purpose.
val keystorePropertiesFile = rootProject.file("key.properties")
val signingMode = (findProperty("vauletoSigning") as String?)?.lowercase() ?: "auto"
val allowDebugSigning = (findProperty("allowDebugSigning") as String?)?.toBoolean() ?: false
require(signingMode in setOf("auto", "file", "env")) {
    "vauletoSigning must be auto, file or env (got '$signingMode')"
}

data class ReleaseKey(val storeFile: String, val storePassword: String, val keyAlias: String, val keyPassword: String)

fun keyFromFile(): ReleaseKey? {
    if (!keystorePropertiesFile.exists()) return null
    val p = Properties()
    FileInputStream(keystorePropertiesFile).use { p.load(it) }
    fun req(k: String) = p.getProperty(k)?.takeIf { it.isNotBlank() }
        ?: throw GradleException("android/key.properties is missing '$k'")
    return ReleaseKey(req("storeFile"), req("storePassword"), req("keyAlias"), req("keyPassword"))
}

fun keyFromEnv(): ReleaseKey? {
    val names = listOf("VAULETO_KEYSTORE_PATH", "VAULETO_KEYSTORE_PASSWORD", "VAULETO_KEY_ALIAS", "VAULETO_KEY_PASSWORD")
    val values = names.map { System.getenv(it)?.takeIf { v -> v.isNotEmpty() } }
    if (values.all { it == null }) return null
    val missing = names.filterIndexed { i, _ -> values[i] == null }
    if (missing.isNotEmpty()) throw GradleException("Release signing env incomplete, missing: ${missing.joinToString()}")
    return ReleaseKey(values[0]!!, values[1]!!, values[2]!!, values[3]!!)
}

val releaseKey: ReleaseKey? = when (signingMode) {
    "file" -> keyFromFile() ?: throw GradleException("vauletoSigning=file but android/key.properties does not exist")
    "env" -> keyFromEnv() ?: throw GradleException("vauletoSigning=env but VAULETO_KEYSTORE_* variables are not set")
    else -> keyFromFile() ?: keyFromEnv()
}

android {
    namespace = "com.h4636oh.vauleto"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        
        applicationId = "com.h4636oh.vauleto"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Release workflow: one APK per ABI, all with the same versionCode
        // (--split-per-abi would add a different offset per ABI). Flutter's
        // --target-platform only limits Flutter's own code, so also keep
        // just this ABI's plugin libraries: -PvauletoAbi=arm64-v8a.
        (project.findProperty("vauletoAbi") as String?)?.let { abi ->
            ndk {
                abiFilters.clear()
                abiFilters += abi
            }
        }
    }

    signingConfigs {
        if (releaseKey != null) {
            create("release") {
                keyAlias = releaseKey.keyAlias
                keyPassword = releaseKey.keyPassword
                storeFile = file(releaseKey.storeFile)
                storePassword = releaseKey.storePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                releaseKey != null -> signingConfigs.getByName("release")
                allowDebugSigning -> signingConfigs.getByName("debug")
                // Unsigned; the preReleaseBuild check below stops the build first.
                else -> null
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

dependencies {
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    // Extra OCR scripts, downloaded by Play services instead of bundled.
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-devanagari:16.0.1")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-chinese:16.0.1")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-japanese:16.0.1")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-korean:16.0.1")
    // Live QR scanning for Browser link pairing (Play services viewfinder, no camera permission).
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Fail only when a release variant is actually built, so debug builds, `flutter run`
// and IDE sync keep working on machines without the release key.
if (releaseKey == null && !allowDebugSigning) {
    val msg = "No release signing key: create android/key.properties (see key.properties.example) " +
        "or set VAULETO_KEYSTORE_PATH/_PASSWORD, VAULETO_KEY_ALIAS, VAULETO_KEY_PASSWORD. " +
        "To sign a local release build with the debug key on purpose, pass -PallowDebugSigning=true " +
        "(flutter build ... --android-project-arg=allowDebugSigning=true)."
    tasks.matching { it.name == "preReleaseBuild" }.configureEach {
        doFirst { throw GradleException(msg) }
    }
}
