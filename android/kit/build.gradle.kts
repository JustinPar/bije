plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "com.riento.bije.kit"
    compileSdk = 37
    defaultConfig {
        minSdk = 26
        // Applied by R8 when the app is minified (#289).
        consumerProguardFiles("consumer-rules.pro")
    }
    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            // Shared API examples, read in place (docs: contract/README.md).
            it.systemProperty("bije.contractFixtures", rootProject.file("../contract/fixtures").absolutePath)
            // The server's description, generated from its code: ContractRequestsTest checks every request against it.
            it.systemProperty("bije.openapi", rootProject.file("../contract/openapi.json").absolutePath)
        }
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.okhttp)
    implementation(libs.exifinterface)
    // Opens the push relay's sealed boxes (#13), testable on the JVM.
    implementation(libs.bouncycastle.prov)

    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}
