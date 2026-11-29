import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    // W40.e8 — screenshot recording/verification for the Robolectric screen tests (see app/src/test/.../ui/).
    id("io.github.takahirom.roborazzi")
}

// The Google OAuth client for the Drive cloud relay is per-installation, not per-project: it is bound to
// this app's package name + signing SHA-1, so a fork's build MUST use its own. It therefore lives in the
// gitignored `local.properties` rather than in git. Absent it, the app builds and every non-Drive
// transport (LAN, USB) works normally; only Drive sign-in fails, with a message pointing here.
// Setup: ArchiveProcessor/ArchiveCapture/README-oauth.md
// Trimmed on read: java.util.Properties preserves a trailing space (verified), and an untrimmed value
// yields both a broken redirect scheme (removeSuffix misses) and an `invalid_client` from Google, while
// still looking configured. The Mac side trims its pasted id/secret for exactly this reason.
val driveOAuthClientId: String =
    (Properties().apply {
        rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
    }.getProperty("driveOAuthClientId")
        ?: (project.findProperty("driveOAuthClientId") as String?)
        ?: "").trim()

// AppAuth binds its RedirectUriReceiverActivity to the reversed-client-ID scheme, which is just the client
// ID with the domain reversed and the `.apps.googleusercontent.com` suffix dropped.
val driveOAuthRedirectScheme: String =
    if (driveOAuthClientId.isEmpty()) "com.googleusercontent.apps.invalid-unconfigured"
    else "com.googleusercontent.apps." + driveOAuthClientId.removeSuffix(".apps.googleusercontent.com")

// The release script provides all four signing fields through the environment. Keep the existing
// local keystore.properties workflow for direct Gradle builds.
val signingVariables = mapOf(
    "storeFile" to "ARCHIVE_ANDROID_KEYSTORE",
    "storePassword" to "ARCHIVE_ANDROID_STORE_PASSWORD",
    "keyAlias" to "ARCHIVE_ANDROID_KEY_ALIAS",
    "keyPassword" to "ARCHIVE_ANDROID_KEY_PASSWORD",
)
val releaseSigning: Properties? = if (providers.environmentVariable("ARCHIVE_ANDROID_KEYSTORE").isPresent) {
    Properties().apply {
        for ((field, variable) in signingVariables) {
            val value = providers.environmentVariable(variable).orNull
            require(!value.isNullOrEmpty()) { "Missing Android signing variable: $variable" }
            setProperty(field, value)
        }
    }
} else {
    rootProject.file("keystore.properties").takeIf { it.exists() }?.let { file ->
        Properties().apply { file.inputStream().use { load(it) } }
    }
}

android {
    namespace = "com.archiveprocessor.capture"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.archiveprocessor.capture"
        minSdk = 26
        targetSdk = 36
        versionCode = providers.gradleProperty("archiveVersionCode").orElse("1").get().toInt()
        versionName = providers.gradleProperty("archiveVersionName").orElse("1.0.0").get()

        // AppAuth redirect: the reversed-client-ID custom scheme for the Android OAuth client. AppAuth's
        // library manifest binds its RedirectUriReceiverActivity to this scheme via the placeholder.
        manifestPlaceholders["appAuthRedirectScheme"] = driveOAuthRedirectScheme

        buildConfigField("String", "DRIVE_OAUTH_CLIENT_ID", "\"$driveOAuthClientId\"")
        buildConfigField("String", "DRIVE_OAUTH_REDIRECT_URI", "\"$driveOAuthRedirectScheme:/oauth2redirect\"")
    }

    signingConfigs {
        if (releaseSigning != null) {
            create("release") {
                storeFile = rootProject.file(releaseSigning.getProperty("storeFile").trim())
                storePassword = releaseSigning.getProperty("storePassword")
                keyAlias = releaseSigning.getProperty("keyAlias").trim()
                keyPassword = releaseSigning.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            if (releaseSigning != null) signingConfig = signingConfigs.getByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    testOptions {
        // W40.e8 — Robolectric needs the merged resources and manifest to inflate a real ComponentActivity.
        unitTests.isIncludeAndroidResources = true
    }
    buildFeatures {
        compose = true
        buildConfig = true   // exposes BuildConfig.DEBUG for the debug-only deterministic capture-inject test seam
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.09.02")
    implementation(composeBom)

    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-compose:1.9.2")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    debugImplementation("androidx.compose.ui:ui-tooling")

    // Lifecycle + viewmodel (Compose)
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.6")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.6")

    // CameraX
    val camerax = "1.3.4"
    implementation("androidx.camera:camera-core:$camerax")
    implementation("androidx.camera:camera-camera2:$camerax")
    implementation("androidx.camera:camera-lifecycle:$camerax")
    implementation("androidx.camera:camera-view:$camerax")

    // QR pairing (bundled model, no Play Services required)
    implementation("com.google.mlkit:barcode-scanning:17.3.0")

    // Networking + coroutines
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")

    // On-device Google OAuth for the Drive cloud relay (Custom Tabs + PKCE, RFC 8252).
    implementation("net.openid:appauth:0.11.1")

    // Plain-JVM unit tests (RelayObjectFormat golden byte-check; no emulator/Robolectric).
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")   // org.json for JVM tests (android.jar's is device-only)

    // W40.e8 — the screens tested without an emulator: Compose UI tests on Robolectric, run by the same
    // testDebugUnitTest task, with Roborazzi screenshots compared against the committed goldens.
    testImplementation(composeBom)
    testImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("io.github.takahirom.roborazzi:roborazzi:1.32.2")
    testImplementation("io.github.takahirom.roborazzi:roborazzi-compose:1.32.2")
}

// W40.e8 — goldens live in the source tree so they are committed; record with -Proborazzi.test.record=true.
roborazzi {
    // A failed comparison writes <name>_actual.png and <name>_compare.png beside the goldens (1.32 has no separate
    // compare dir); src/test/screenshots/.gitignore keeps them out of git.
    outputDir.set(file("src/test/screenshots"))
}
