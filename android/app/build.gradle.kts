plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.kevin_the_llm.kevintexts"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.github.kevin_the_llm.kevintexts"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // The picture-text library needs Android 8.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Two kinds of phone chip: arm64 (nearly every phone) and
        // x86_64 (the emulator that opens each release on the server before it ships).
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    buildTypes {
        release {
            // No signing here, on purpose. Gradle builds an UNSIGNED APK;
            // scripts/build-apk.sh signs it with a key from the CI secrets.
            signingConfig = null
            // Keep what the secure chat library needs (see the file).
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

// Secure chat's MLS engine is the app's own Rust (native/secure_mls, on
// OpenMLS). cargo-ndk builds it for both phone chips into the APK's native libraries.
val secureMlsSource = rootProject.file("../native/secure_mls")

/** Runs cargo-ndk; its output folder becomes the APK's native libraries. */
abstract class CargoNdkBuild : Exec() {
    @get:OutputDirectory
    abstract val outputDirectory: DirectoryProperty
}

val buildSecureMls = tasks.register<CargoNdkBuild>("buildSecureMls") {
    workingDir = secureMlsSource
    inputs.dir(secureMlsSource.resolve("src"))
    inputs.dir(secureMlsSource.resolve("patched"))
    inputs.file(secureMlsSource.resolve("Cargo.toml"))
    inputs.file(secureMlsSource.resolve("Cargo.lock"))
    outputDirectory.set(layout.buildDirectory.dir("secureMls/jniLibs"))
    environment("ANDROID_NDK_HOME", android.ndkDirectory.path)
    // The output folder is read when the task runs, not while Gradle configures.
    argumentProviders.add(CommandLineArgumentProvider {
        listOf(
            "ndk",
            "--target", "arm64-v8a",
            "--target", "x86_64",
            "--platform", "26",
            "--output-dir", outputDirectory.get().asFile.path,
            "build", "--release", "--locked",
        )
    })
    executable = "cargo"
}

androidComponents {
    onVariants { variant ->
        variant.sources.jniLibs?.addGeneratedSourceDirectory(buildSecureMls, CargoNdkBuild::outputDirectory)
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

// The lock file lists every library that ships in the release APK, with its
// exact version, so the dependency scan in security.yml can check them all.
// Build tools are left out: they never reach a phone.
configurations.matching { it.name == "releaseRuntimeClasspath" }.configureEach {
    resolutionStrategy.activateDependencyLocking()
}

// CI runs this on every PR. The "dependencies" report prints
// FAILED for a library that does not match the lock, but still passes.
tasks.register("checkLockedLibraries") {
    val shipped = configurations.named("releaseRuntimeClasspath")
    doLast { shipped.get().resolvedConfiguration.rethrowFailure() }
}

dependencies {
    // Notifications with a Reply box, the same on every Android version.
    implementation("androidx.core:core-ktx:1.13.1")
    // Picture and group texts (MMS): the tested code that Fossify Messages
    // uses to build, send, fetch and store them. Apache-2.0.
    implementation("org.fossify:mmslib:1.0.1")
    // Secure chat: the Kotlin side of the MLS engine (uniffi/secure_mls)
    // calls the Rust library through JNA. The @aar copy carries JNA's own
    // native part for Android.
    implementation("net.java.dev.jna:jna:5.18.1@aar")
    // mmslib's old OkHttp 2.5 pulls in okio 1.6.0, which has a known hole
    // (GHSA-w33c-445m-f8w7). 1.17.6 is the fixed one, same 1.x calls.
    implementation("com.squareup.okio:okio:1.17.6")
    // Secure chat's background work runs in Kotlin coroutines.
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    // A photo's "this side up" mark, so pictures are not shown sideways.
    implementation("androidx.exifinterface:exifinterface:1.3.7")
    // A video made small enough for a picture text, on the phone (Videos.kt).
    // Google's media library, Apache-2.0.
    implementation("androidx.media3:media3-transformer:1.11.1")
    implementation("androidx.media3:media3-effect:1.11.1")
    implementation("androidx.media3:media3-common:1.11.1")
    // media3 pulls in guava 33.3.1, which has a known hole
    // (GHSA-xxph-c9ww-hj94). 33.7.2 is the fixed one, same calls.
    implementation("com.google.guava:guava:33.7.2-android")
    // Safety numbers as a QR code: drawing one and reading one from the
    // camera, all on the phone. Plain Java with no libraries of its own. Apache-2.0.
    implementation("com.google.zxing:core:3.5.4")
    // Plain unit tests for Logic.kt.
    testImplementation("junit:junit:4.13.2")
}
