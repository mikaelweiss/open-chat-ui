// L5: Android verification harness. Wires every opt-in capability into the chat UI and launches
// into deterministic scenarios from intent extras (`--es scenario <name>`). Zero business logic.
plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "dev.openchatui.harness"
    compileSdk = 37

    defaultConfig {
        applicationId = "dev.openchatui.harness"
        minSdk = 26
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
    }
}

dependencies {
    implementation(project(":openchat-ui"))
    implementation(project(":openchat-math"))
    implementation(project(":openchat-charts"))
    implementation(project(":openchat-maps"))
    implementation(project(":openchat-cards"))
    implementation(project(":openchat-artifacts"))
    implementation(project(":openchat-voice"))
    implementation(project(":openchat-reminders"))
    implementation(project(":openchat-calendar"))
    implementation(project(":openchat-location"))
    implementation(project(":openchat-health"))
    implementation(project(":openchat-mcp"))

    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons.extended)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.runtime.compose)

    testImplementation(platform(libs.junit.bom))
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.platform.launcher)
}
