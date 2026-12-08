import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "vpn.frieren.app"
    compileSdk = flutter.compileSdkVersion
    val sdkRoot = System.getenv("ANDROID_HOME")
        ?: System.getenv("ANDROID_SDK_ROOT")
        ?: System.getenv("LOCALAPPDATA")?.let { "$it\\Android\\Sdk" }
    val installedNdk = sdkRoot?.let { File(it, "ndk") }
        ?.listFiles()?.filter { it.isDirectory }?.maxByOrNull { it.name }?.name
    ndkVersion = installedNdk ?: flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "vpn.frieren.app"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
    }

    signingConfigs {
        create("release") {
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
            enableV4Signing = false

            val envStore = System.getenv("ANDROID_KEYSTORE_PATH")
            val envPass = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            val envAlias = System.getenv("ANDROID_KEY_ALIAS") ?: "frieren"
            val envKeyPass = System.getenv("ANDROID_KEY_PASSWORD") ?: envPass

            val propsFile = rootProject.file("key.properties")
            val props = Properties()
            if (propsFile.exists()) {
                propsFile.inputStream().use { props.load(it) }
            }

            if (!envStore.isNullOrBlank() && !envPass.isNullOrBlank() && file(envStore).exists()) {
                storeFile = file(envStore)
                storePassword = envPass
                keyAlias = envAlias
                keyPassword = envKeyPass
            } else if (propsFile.exists() && !props.getProperty("storeFile").isNullOrBlank()) {
                storeFile = file(props.getProperty("storeFile"))
                storePassword = props.getProperty("storePassword")
                keyAlias = props.getProperty("keyAlias")
                keyPassword = props.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            val relSigning = signingConfigs.getByName("release")
            signingConfig = if (relSigning.storeFile != null) {
                relSigning
            } else {
                signingConfigs.getByName("debug")
            }
        }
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

dependencies {
    implementation(files("libs/libfrierencore.aar"))
}
