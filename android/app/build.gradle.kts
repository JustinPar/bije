plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    // Reads google-services.json (Firebase project bije-870eb) for Firebase Cloud Messaging (#74).
    alias(libs.plugins.google.services)
}

android {
    namespace = "com.riento.bije"
    compileSdk = 37
    defaultConfig {
        applicationId = "com.riento.bije"
        minSdk = 26
        targetSdk = 36
        // CI: the workflow run number, so each published APK installs over the previous one.
        versionCode = System.getenv("BIJE_VERSION_CODE")?.toIntOrNull() ?: 1
        versionName = "1.0.${System.getenv("BIJE_VERSION_CODE") ?: "0"}"
    }
    signingConfigs {
        // Release signing only when the CI (or a developer) provides the key; never in the repo.
        val keystore = System.getenv("BIJE_KEYSTORE_FILE")
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("BIJE_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("BIJE_KEY_ALIAS")
                keyPassword = System.getenv("BIJE_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            // R8 (#289): shrinks and obfuscates the code, then drops unused resources. Rules: proguard-rules.pro (app)
            // and consumer-rules.pro (kit); kotlinx.serialization, OkHttp, Coil, Media3 and Firebase bring their own.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
        }
    }
    buildFeatures {
        compose = true
    }
    testOptions {
        unitTests.isIncludeAndroidResources = true
    }
}

dependencies {
    implementation(project(":kit"))
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons)
    implementation(libs.coil.compose)
    implementation(libs.emoji2.emojipicker)
    implementation(libs.coil.network.okhttp)
    implementation(libs.coil.gif)
    implementation(libs.okhttp)
    implementation(libs.media3.exoplayer)
    // Videos (2026-11-12): the player's controls, and the compression before the send.
    implementation(libs.media3.ui)
    implementation(libs.media3.transformer)
    implementation(libs.media3.effect)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.messaging)
    debugImplementation(libs.compose.ui.tooling)
    debugImplementation(libs.compose.ui.test.manifest)

    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.compose.ui.test.junit4)
}
