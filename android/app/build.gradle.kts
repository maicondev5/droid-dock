plugins {
    // AGP 9 já compila Kotlin (built-in Kotlin); sem plugin do Kotlin à parte.
    id("com.android.application") version "9.2.0"
}

android {
    namespace = "app.droiddock"
    compileSdk = 36

    defaultConfig {
        applicationId = "app.droiddock"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "0.0.1"
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
