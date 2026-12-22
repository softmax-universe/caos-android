plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "dev.caos.demo.hello"
    compileSdk = 35

    defaultConfig {
        applicationId = "dev.caos.demo.hello"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        // The caos rules pass -PcaosInputHash, the content hash of the project.
        versionName = "1.0-" + ((findProperty("caosInputHash") as String?) ?: "local")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin { jvmToolchain(17) }
